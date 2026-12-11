import AuthenticationServices
import Testing
@testable import Thrix

@MainActor
struct GoogleSignInTests {
    let server: FakeCognito
    let session: Session

    init() throws {
        let phone = try FakePhone()
        server = phone.server
        session = phone.launchApp()
    }

    @Test func signsInWithTheEmailGoogleGives() async throws {
        try await session.signInWithGoogle { server.google(openedAt: $0, as: "mia@gmail.com") }

        #expect(session.account == Account(method: .google, email: "mia@gmail.com"))
    }

    @Test func cancellingGoogleDoesNothing() async throws {
        try await session.signInWithGoogle { _ in
            throw ASWebAuthenticationSessionError(.canceledLogin)
        }

        #expect(session.account == nil)
    }

    @Test func cancellingOnGooglesOwnPageDoesNothing() async throws {
        try await session.signInWithGoogle { _ in
            URL(string: "com.thrix.app://signed-in?error=access_denied")!
        }

        #expect(session.account == nil)
    }

    @Test(arguments: ["error=server_error", "code=not-a-real-code", "code=google-code&state=forged"])
    func googleFailing(callback: String) async throws {
        let problem = await #expect(throws: SignInProblem.self) {
            try await session.signInWithGoogle { _ in
                URL(string: "com.thrix.app://signed-in?\(callback)")!
            }
        }
        #expect(problem?.message == "Couldn't sign in with Google. Try again.")
        #expect(session.account == nil)
    }

    @Test func googleNeedsTheInternet() async throws {
        server.offline = true

        // Offline, Google's page never loads, so don't show it at all.
        let problem = await #expect(throws: SignInProblem.self) {
            try await session.signInWithGoogle { _ in
                throw ASWebAuthenticationSessionError(.canceledLogin)
            }
        }
        #expect(problem?.message == "You're offline. Connect and try again.")
    }
}
