import CryptoKit
import Foundation

/// Talks to Cognito, AWS's sign-in service.
struct Cognito: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Ways Cognito says no, by its own names for them.
    enum Failure: String, Error {
        case accountExists = "UsernameExistsException"
        case accountNotConfirmed = "UserNotConfirmedException"
        case wrongCode = "CodeMismatchException"
        case codeExpired = "ExpiredCodeException"
        case notAuthorized = "NotAuthorizedException"
        /// They pressed Cancel on Google's own page.
        case googleCancelled = "access_denied"
        case other

        init(name: String?) {
            self = name.flatMap(Self.init(rawValue:)) ?? .other
        }
    }

    struct Tokens: Codable, Equatable {
        var access: String
        var refresh: String
    }

    /// What Cognito gives back while signing in: tokens once it's done, or a session
    /// string that ties the next step to this one.
    struct Reply: Decodable {
        struct Result: Decodable {
            let accessToken: String
            let refreshToken: String?

            enum CodingKeys: String, CodingKey {
                case accessToken = "AccessToken", refreshToken = "RefreshToken"
            }
        }

        let session: String?
        let challenge: String?
        let result: Result?

        enum CodingKeys: String, CodingKey {
            case session = "Session", challenge = "ChallengeName", result = "AuthenticationResult"
        }

        func tokens() throws -> Tokens {
            guard let result, let refresh = result.refreshToken else {
                throw Failure.other
            }
            return Tokens(access: result.accessToken, refresh: refresh)
        }
    }

    let clientID: String
    /// Where Cognito's sign-in pages live.
    let domain: String
    let send: Send

    /// Throws if the sign-in service can't be reached.
    func checkReachable() async throws {
        _ = try await send(URLRequest(url: Self.api, timeoutInterval: 10))
    }

    // MARK: Google

    static let callbackScheme = "com.thrix.app"
    private static let callback = "\(callbackScheme)://signed-in"

    /// One trip to Google's sign-in page and back.
    struct GoogleVisit {
        let url: URL
        /// Comes back from Google unchanged, to prove the reply is for this visit.
        fileprivate let state: String
        /// Proves to Cognito that the app asking for tokens is the one that started (PKCE).
        fileprivate let verifier: String
    }

    func startGoogleVisit() -> GoogleVisit {
        let state = Self.randomText(), verifier = Self.randomText()
        var url = URLComponents(string: "https://\(domain)/oauth2/authorize")!
        url.queryItems = Self.queryItems([
            "identity_provider": "Google",
            "response_type": "code",
            "client_id": clientID,
            "redirect_uri": Self.callback,
            "scope": "openid email",
            "state": state,
            "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL,
            "code_challenge_method": "S256",
        ])
        return GoogleVisit(url: url.url!, state: state, verifier: verifier)
    }

    /// Swaps Google's reply for tokens and the email they signed in with.
    func finishGoogleVisit(
        _ visit: GoogleVisit, reply: URL
    ) async throws -> (tokens: Tokens, email: String) {
        let items = URLComponents(url: reply, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let code = value("code"), value("state") == visit.state else {
            throw Failure(name: value("error"))
        }

        var form = URLComponents()
        form.queryItems = Self.queryItems([
            "grant_type": "authorization_code",
            "client_id": clientID,
            "code": code,
            "redirect_uri": Self.callback,
            "code_verifier": visit.verifier,
        ])
        var request = URLRequest(
            url: URL(string: "https://\(domain)/oauth2/token")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue(
            "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure.other
        }
        struct TokenReply: Decodable { let id_token, access_token, refresh_token: String }
        let tokens = try JSONDecoder().decode(TokenReply.self, from: data)
        return (
            Tokens(access: tokens.access_token, refresh: tokens.refresh_token),
            try Self.email(inIDToken: tokens.id_token)
        )
    }

    /// The token comes straight from Cognito over HTTPS, so there's no signature to check.
    private static func email(inIDToken token: String) throws -> String {
        struct Claims: Decodable { let email: String }
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3, let payload = Data(base64URL: parts[1]) else {
            throw Failure.other
        }
        return try JSONDecoder().decode(Claims.self, from: payload).email
    }

    private static func queryItems(_ values: [String: String]) -> [URLQueryItem] {
        values.map { URLQueryItem(name: $0.key, value: $0.value) }
    }

    private static func randomText() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL
    }

    // MARK: Email codes

    /// Creates an account and emails it a code.
    func signUp(email: String) async throws {
        try await call("SignUp", [
            "Username": email,
            "UserAttributes": [["Name": "email", "Value": email]],
        ])
    }

    func resendSignUpCode(email: String) async throws {
        try await call("ResendConfirmationCode", ["Username": email])
    }

    /// Confirms a new account with its first code, then signs in to it.
    func confirmSignUp(email: String, code: String) async throws -> Tokens {
        let confirmed = try await call(
            "ConfirmSignUp", ["Username": email, "ConfirmationCode": code])
        // Passing the session on means they don't need a second code.
        return try await call("InitiateAuth", [
            "AuthFlow": "USER_AUTH",
            "AuthParameters": ["USERNAME": email, "PREFERRED_CHALLENGE": "EMAIL_OTP"],
            "Session": confirmed.session ?? "",
        ]).tokens()
    }

    /// Emails a code to an existing account, and returns the session to answer it with.
    func sendCode(email: String) async throws -> String {
        let reply = try await call("InitiateAuth", [
            "AuthFlow": "USER_AUTH",
            "AuthParameters": ["USERNAME": email, "PREFERRED_CHALLENGE": "EMAIL_OTP"],
        ])
        guard reply.challenge == "EMAIL_OTP", let session = reply.session else {
            throw Failure.other
        }
        return session
    }

    func answerCode(email: String, code: String, session: String) async throws -> Tokens {
        try await call("RespondToAuthChallenge", [
            "ChallengeName": "EMAIL_OTP",
            "ChallengeResponses": ["USERNAME": email, "EMAIL_OTP_CODE": code],
            "Session": session,
        ]).tokens()
    }

    // MARK: Staying signed in

    /// Gets a new access token. Throws `notAuthorized` once the session is over.
    func refresh(_ tokens: Tokens) async throws -> Tokens {
        let reply = try await call("InitiateAuth", [
            "AuthFlow": "REFRESH_TOKEN_AUTH",
            "AuthParameters": ["REFRESH_TOKEN": tokens.refresh],
        ])
        guard let result = reply.result else { throw Failure.other }
        return Tokens(
            access: result.accessToken, refresh: result.refreshToken ?? tokens.refresh)
    }

    /// Ends a session, so its refresh token stops working everywhere.
    func revoke(_ tokens: Tokens) async throws {
        try await call("RevokeToken", ["Token": tokens.refresh])
    }

    // MARK: Requests

    @discardableResult
    private func call(_ action: String, _ body: [String: Any]) async throws -> Reply {
        var request = URLRequest(url: Self.api, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-amz-json-1.1", forHTTPHeaderField: "Content-Type")
        request.setValue(
            "AWSCognitoIdentityProviderService.\(action)", forHTTPHeaderField: "X-Amz-Target")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body.merging(["ClientId": clientID]) { $1 })

        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            struct ErrorReply: Decodable { let __type: String }
            let name = try? JSONDecoder().decode(ErrorReply.self, from: data).__type
            // The name can come with a prefix, as in "com.amazonaws.cognito#Name".
            throw Failure(name: name?.components(separatedBy: "#").last)
        }
        return try JSONDecoder().decode(Reply.self, from: data)
    }

    private static let api = URL(string: "https://cognito-idp.ap-southeast-2.amazonaws.com/")!
}

/// Base64 as used in URLs and tokens: "-" and "_" for "+" and "/", and no "=" at the end.
extension Data {
    fileprivate var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    fileprivate init?(base64URL text: String) {
        let base64 = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64 + padding)
    }
}
