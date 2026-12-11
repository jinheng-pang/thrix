import Testing
@testable import Thrix

@MainActor
struct EmailSignInTests {
    let server: FakeCognito
    let session: Session

    init() throws {
        let phone = try FakePhone()
        server = phone.server
        session = phone.launchApp()
    }

    @Test func newPersonSignsInWithACode() async throws {
        try await session.sendCode(to: "mia@example.com")
        #expect(session.account == nil)

        try await session.signIn(code: FakeCognito.rightCode)
        #expect(session.account == Account(method: .email, email: "mia@example.com"))
    }

    @Test func returningPersonFollowsTheSameSteps() async throws {
        server.accounts = ["mia@example.com": true]

        try await session.sendCode(to: "mia@example.com")
        try await session.signIn(code: FakeCognito.rightCode)

        #expect(session.account == Account(method: .email, email: "mia@example.com"))
    }

    @Test func someoneWhoNeverEnteredTheirFirstCodeCanGetAnother() async throws {
        server.accounts = ["mia@example.com": false]

        try await session.sendCode(to: "mia@example.com")
        try await session.signIn(code: FakeCognito.rightCode)

        #expect(session.account == Account(method: .email, email: "mia@example.com"))
    }

    @Test func spacesAndCapitalsInTheEmailDontMatter() async throws {
        server.accounts = ["mia@example.com": true]

        try await session.sendCode(to: " Mia@Example.com ")
        try await session.signIn(code: FakeCognito.rightCode)

        #expect(session.account?.email == "mia@example.com")
    }

    @Test(arguments: [true, false])
    func wrongCodeCanBeCorrected(returning: Bool) async throws {
        if returning { server.accounts = ["mia@example.com": true] }
        try await session.sendCode(to: "mia@example.com")

        let problem = await #expect(throws: SignInProblem.self) {
            try await session.signIn(code: "00000000")
        }
        #expect(problem?.message == "That code isn't right. Check it and try again.")
        #expect(session.account == nil)

        try await session.signIn(code: FakeCognito.rightCode)
        #expect(session.account != nil)
    }

    @Test(arguments: [true, false])
    func expiredCodeCanBeReplaced(returning: Bool) async throws {
        if returning { server.accounts = ["mia@example.com": true] }
        try await session.sendCode(to: "mia@example.com")
        server.codesHaveExpired = true

        let problem = await #expect(throws: SignInProblem.self) {
            try await session.signIn(code: FakeCognito.rightCode)
        }
        #expect(problem?.message == "That code has expired.")

        try await session.sendCode(to: "mia@example.com")
        try await session.signIn(code: FakeCognito.rightCode)
        #expect(session.account != nil)
    }

    @Test func aCodeLeftTooLongHasExpired() async throws {
        server.accounts = ["mia@example.com": true]
        try await session.sendCode(to: "mia@example.com")
        server.signInTimedOut = true

        let problem = await #expect(throws: SignInProblem.self) {
            try await session.signIn(code: FakeCognito.rightCode)
        }
        #expect(problem?.message == "That code has expired.")
    }

    @Test func beingRefusedACodeIsntAnExpiredCode() async throws {
        server.refusesToSendCodes = true

        let problem = await #expect(throws: SignInProblem.self) {
            try await session.sendCode(to: "mia@example.com")
        }
        #expect(problem?.message == "Something went wrong. Try again.")
    }

    @Test func sendingACodeNeedsTheInternet() async throws {
        server.offline = true

        let problem = await #expect(throws: SignInProblem.self) {
            try await session.sendCode(to: "mia@example.com")
        }
        #expect(problem?.message == "You're offline. Connect and try again.")
    }
}
