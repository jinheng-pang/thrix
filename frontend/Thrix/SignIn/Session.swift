import AuthenticationServices
import Foundation
import Observation

/// Who is signed in on this phone, and the ways in and out.
@MainActor @Observable
final class Session {
    /// The signed-in account, or nil when signed out.
    var account: Account? { saved?.account }

    /// What proves to our backend who's signed in, for about an hour.
    var accessToken: String? { saved?.tokens.access }

    /// The last sign-in method used on this phone, even after signing out.
    private(set) var lastUsed: SignInMethod?

    /// True when they were signed out because their session ran out.
    private(set) var hasEnded: Bool {
        didSet { settings.set(hasEnded, forKey: Self.hasEndedKey) }
    }

    private var saved: SavedSession?
    @ObservationIgnored private var codeSent: CodeSent?

    private let cognito: Cognito
    private let keychain: any SessionKeychain
    private let settings: UserDefaults
    private let folders: [URL]

    /// An emailed code we're waiting for.
    private struct CodeSent {
        let email: String
        /// Cognito's session string, or nil if the code is to confirm a new account.
        let session: String?
    }

    /// `folders` are where the app saves things, all wiped on sign out or when the
    /// session runs out.
    init(
        cognito: Cognito, keychain: any SessionKeychain, settings: UserDefaults, folders: [URL]
    ) {
        self.cognito = cognito
        self.keychain = keychain
        self.settings = settings
        self.folders = folders
        saved = keychain.load()
        lastUsed = settings.string(forKey: Self.lastUsedKey).flatMap(SignInMethod.init)
        hasEnded = settings.bool(forKey: Self.hasEndedKey)
    }

    private static let lastUsedKey = "lastUsedSignInMethod"
    private static let hasEndedKey = "sessionHasEnded"

    // MARK: Staying signed in

    /// Checks the session is still good. Offline, they stay signed in.
    func resume() async {
        // Offline, or Cognito is having trouble. Try again next time.
        _ = try? await refresh()
    }

    /// A new access token, once our backend has turned down `stale`. Nil once that
    /// account is signed out, which includes when its session has run out. Throws if
    /// Cognito can't be reached.
    func freshAccessToken(for account: Account, replacing stale: String) async throws -> String? {
        guard let current = saved, current.account == account else { return nil }
        // Another request may have got one already.
        if current.tokens.access != stale { return current.tokens.access }
        return try await refresh()?.access
    }

    /// Gets new tokens from Cognito, or ends the session if it's over.
    private func refresh() async throws -> Cognito.Tokens? {
        guard let current = saved else { return nil }
        do {
            let tokens = try await cognito.refresh(current.tokens)
            // They may have signed out, or another refresh got there first, while we waited.
            guard saved == current else { return tokensNow(for: current.account) }
            save(SavedSession(account: current.account, tokens: tokens))
            return tokens
        } catch Cognito.Failure.notAuthorized {
            guard saved == current else { return tokensNow(for: current.account) }
            forget()
            hasEnded = true
            return nil
        }
    }

    /// The tokens there are now, if this account is still the one signed in.
    private func tokensNow(for account: Account) -> Cognito.Tokens? {
        saved?.account == account ? saved?.tokens : nil
    }

    /// Signs out right away, then tells Cognito in the background.
    @discardableResult
    func signOut() -> Task<Void, Never>? {
        guard let ending = saved else { return nil }
        forget()
        return Task { [cognito] in try? await cognito.revoke(ending.tokens) }
    }

    private func signedIn(_ account: Account, _ tokens: Cognito.Tokens) {
        save(SavedSession(account: account, tokens: tokens))
        codeSent = nil
        hasEnded = false
        lastUsed = account.method
        settings.set(account.method.rawValue, forKey: Self.lastUsedKey)
    }

    private func save(_ session: SavedSession) {
        saved = session
        keychain.save(session)
    }

    /// Signs out on this phone, and wipes everything saved for the account, so the next
    /// person to sign in can't see it.
    private func forget() {
        saved = nil
        codeSent = nil
        keychain.clear()
        for folder in folders { Self.empty(folder) }
    }

    private static func empty(_ folder: URL) {
        let files = FileManager.default
        let contents = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for item in contents ?? [] { try? files.removeItem(at: item) }
    }

    // MARK: Google

    /// Signs in with Google. `open` shows a web page and returns the link that ends it.
    /// Does nothing if the person cancels.
    func signInWithGoogle(open: (URL) async throws -> URL) async throws(SignInProblem) {
        do {
            // Otherwise they'd get a browser error page instead of our message.
            try await cognito.checkReachable()
            let visit = cognito.startGoogleVisit()
            let reply = try await open(visit.url)
            let (tokens, email) = try await cognito.finishGoogleVisit(visit, reply: reply)
            signedIn(Account(method: .google, email: email), tokens)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch Cognito.Failure.googleCancelled {
            return
        } catch is URLError {
            throw .offline
        } catch {
            throw .googleFailed
        }
    }

    // MARK: Email

    /// Emails a sign-in code, creating the account first if it's new.
    func sendCode(to email: String) async throws(SignInProblem) {
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        try await reportingProblems {
            do {
                try await cognito.signUp(email: email)
                codeSent = CodeSent(email: email, session: nil)
            } catch Cognito.Failure.accountExists {
                codeSent = try await sendCode(toExisting: email)
            }
        }
    }

    private func sendCode(toExisting email: String) async throws -> CodeSent {
        do {
            return CodeSent(email: email, session: try await cognito.sendCode(email: email))
        } catch Cognito.Failure.accountNotConfirmed {
            // They asked for a code before but never entered it.
            try await cognito.resendSignUpCode(email: email)
            return CodeSent(email: email, session: nil)
        }
    }

    /// Signs in with the code that was emailed.
    func signIn(code: String) async throws(SignInProblem) {
        guard let codeSent else { throw .codeExpired }
        try await reportingProblems {
            let tokens = try await answer(codeSent, with: code)
            signedIn(Account(method: .email, email: codeSent.email), tokens)
        }
    }

    private func answer(_ codeSent: CodeSent, with code: String) async throws -> Cognito.Tokens {
        do {
            if let session = codeSent.session {
                return try await cognito.answerCode(
                    email: codeSent.email, code: code, session: session)
            }
            return try await cognito.confirmSignUp(email: codeSent.email, code: code)
        } catch Cognito.Failure.wrongCode {
            throw SignInProblem.wrongCode
        } catch Cognito.Failure.codeExpired, Cognito.Failure.notAuthorized {
            // Not authorized means Cognito has stopped waiting for this code.
            throw SignInProblem.codeExpired
        }
    }

    // MARK: Problems

    /// Runs a step of signing in, turning errors into something we can tell the person.
    private func reportingProblems(_ step: () async throws -> Void) async throws(SignInProblem) {
        do {
            try await step()
        } catch is URLError {
            throw .offline
        } catch let problem as SignInProblem {
            throw problem
        } catch {
            throw .somethingElse
        }
    }
}
