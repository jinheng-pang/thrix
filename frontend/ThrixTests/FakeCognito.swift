import CryptoKit
import Foundation
@testable import Thrix

/// Stands in for Cognito: answers the app's requests the way the real service does.
@MainActor
final class FakeCognito {
    static let rightCode = "48201937"

    var offline = false
    var codesHaveExpired = false

    /// Cognito only waits so long for a code, however long the code itself lasts.
    var signInTimedOut = false

    /// As when an account has been disabled.
    var refusesToSendCodes = false

    /// A refresh token lasts a year, or until it's revoked by signing out.
    var refreshTokenIsValid = true

    /// Runs once, while the app waits for its next answer.
    var beforeAnswering: (() -> Void)?

    /// How long each answer takes to arrive.
    var answerTime = Duration.zero

    /// Emails that have an account, and whether their first code was ever entered.
    var accounts: [String: Bool] = [:]

    /// Who picked an account on Google's page, and the PKCE challenge the app sent there.
    private var googleVisit: (email: String, challenge: String)?

    var cognito: Cognito {
        Cognito(clientID: "test-client", domain: "test.example.com", send: { try await self.answer($0) })
    }

    private func answer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        beforeAnswering?()
        beforeAnswering = nil
        if answerTime > .zero { try await Task.sleep(for: answerTime) }
        if offline { throw URLError(.notConnectedToInternet) }

        if request.url!.path == "/oauth2/token" {
            let (status, reply) = exchangeGoogleCode(String(decoding: request.httpBody!, as: UTF8.self))
            return try respond(to: request, status, reply)
        }
        let action = request.value(forHTTPHeaderField: "X-Amz-Target")?
            .components(separatedBy: ".").last
        let (status, reply) = answer(action ?? "", Self.json(request.httpBody))
        return try respond(to: request, status, reply)
    }

    private func respond(
        to request: URLRequest, _ status: Int, _ reply: [String: Any]
    ) throws -> (Data, URLResponse) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (try JSONSerialization.data(withJSONObject: reply), response)
    }

    /// The person picks an account on Google's page, and is sent back to the app.
    func google(openedAt url: URL, as email: String) -> URL {
        let query = Self.query(url.query() ?? "")
        googleVisit = (email, query["code_challenge"] ?? "")
        return URL(string: "\(query["redirect_uri"]!)?code=google-code&state=\(query["state"]!)")!
    }

    private func exchangeGoogleCode(_ form: String) -> (Int, [String: Any]) {
        let form = Self.query(form)
        let proof = Self.base64URL(Data(SHA256.hash(data: Data((form["code_verifier"] ?? "").utf8))))
        guard form["code"] == "google-code", let googleVisit, googleVisit.challenge == proof else {
            return (400, ["error": "invalid_grant"])
        }
        return (200, [
            "id_token": Self.idToken(email: googleVisit.email),
            "access_token": "access",
            "refresh_token": "refresh",
        ])
    }

    private func answer(_ action: String, _ body: [String: Any]) -> (Int, [String: Any]) {
        let parameters = body["AuthParameters"] as? [String: String] ?? [:]
        let answers = body["ChallengeResponses"] as? [String: String] ?? [:]
        let email = body["Username"] as? String ?? parameters["USERNAME"] ?? answers["USERNAME"] ?? ""

        switch action {
        case "SignUp":
            if refusesToSendCodes { return error("NotAuthorizedException") }
            if accounts[email] != nil { return error("UsernameExistsException") }
            accounts[email] = false
            return (200, ["UserConfirmed": false])

        case "ResendConfirmationCode":
            codesHaveExpired = false
            return (200, [:])

        case "ConfirmSignUp":
            if let problem = check(body["ConfirmationCode"] as? String) { return problem }
            accounts[email] = true
            return (200, ["Session": "just-confirmed"])

        case "InitiateAuth" where body["AuthFlow"] as? String == "REFRESH_TOKEN_AUTH":
            guard refreshTokenIsValid, parameters["REFRESH_TOKEN"] == "refresh" else {
                return error("NotAuthorizedException")
            }
            return (200, ["AuthenticationResult": ["IdToken": "id", "AccessToken": "newer-access"]])

        case "RevokeToken":
            if body["Token"] as? String == "refresh" { refreshTokenIsValid = false }
            return (200, [:])

        case "InitiateAuth" where body["Session"] as? String == "just-confirmed":
            return signedIn(email)

        case "InitiateAuth":
            if accounts[email] != true { return error("UserNotConfirmedException") }
            codesHaveExpired = false
            return (200, ["ChallengeName": "EMAIL_OTP", "Session": "code-sent"])

        case "RespondToAuthChallenge":
            if signInTimedOut { return error("NotAuthorizedException") }
            if let problem = check(answers["EMAIL_OTP_CODE"]) { return problem }
            return signedIn(email)

        default:
            return error("UnknownOperationException")
        }
    }

    private func check(_ code: String?) -> (Int, [String: Any])? {
        if codesHaveExpired { return error("ExpiredCodeException") }
        return code == Self.rightCode ? nil : error("CodeMismatchException")
    }

    private func signedIn(_ email: String) -> (Int, [String: Any]) {
        (200, ["AuthenticationResult": [
            "IdToken": Self.idToken(email: email),
            "AccessToken": "access",
            "RefreshToken": "refresh",
        ]])
    }

    private func error(_ name: String) -> (Int, [String: Any]) {
        (400, ["__type": name, "message": "Something in Cognito's words"])
    }

    private static func json(_ data: Data?) -> [String: Any] {
        data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private static func idToken(email: String) -> String {
        let payload = base64URL(Data(#"{"sub":"account-123","email":"\#(email)"}"#.utf8))
        return "header.\(payload).signature"
    }

    private static func query(_ text: String) -> [String: String] {
        var parts = URLComponents()
        parts.percentEncodedQuery = text
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
