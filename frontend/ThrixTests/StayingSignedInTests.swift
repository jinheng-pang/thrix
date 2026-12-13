import Foundation
import Testing
@testable import Thrix

@MainActor
struct StayingSignedInTests {
    let phone: FakePhone

    init() throws {
        phone = try FakePhone()
    }

    @Test func startsSignedOut() {
        let session = phone.launchApp()

        #expect(session.account == nil)
        #expect(session.lastUsed == nil)
        #expect(!session.hasEnded)
    }

    @Test func staysSignedInNextTime() async throws {
        _ = try await phone.launchAppSignedIn()

        let session = phone.launchApp()
        await session.resume()

        #expect(session.account == Account(method: .email, email: "mia@example.com"))
    }

    @Test func opensOffline() async throws {
        _ = try await phone.launchAppSignedIn()
        phone.server.offline = true

        let session = phone.launchApp()
        await session.resume()

        #expect(session.account != nil)
    }

    @Test func isAskedToSignInAgainAfterAYear() async throws {
        _ = try await phone.launchAppSignedIn()
        phone.server.refreshTokenIsValid = false

        let session = phone.launchApp()
        await session.resume()

        #expect(session.account == nil)
        #expect(session.hasEnded)

        let nextTime = phone.launchApp()
        #expect(nextTime.account == nil)
        #expect(nextTime.hasEnded)
    }

    @Test func wipesEverythingSavedOnThePhoneWhenTheSessionRunsOut() async throws {
        let session = try await phone.launchAppSignedIn()
        let photo = phone.folder.appending(path: "photo.jpg")
        try Data("a photo".utf8).write(to: photo)
        phone.server.refreshTokenIsValid = false

        await session.resume()

        // Or the next person to sign in could see someone else's items.
        #expect(!FileManager.default.fileExists(atPath: photo.path))
    }

    @Test func wipesEverythingWhenTheBackendFindsTheSessionRanOut() async throws {
        let session = try await phone.launchAppSignedIn()
        let photo = phone.folder.appending(path: "photo.jpg")
        try Data("a photo".utf8).write(to: photo)
        phone.api.acceptedTokens = []
        phone.server.refreshTokenIsValid = false

        _ = try? await phone.backend(for: session).call("GET", "/me")

        #expect(!FileManager.default.fileExists(atPath: photo.path))
    }

    @Test func keepsWhatsSavedWhenOffline() async throws {
        let session = try await phone.launchAppSignedIn()
        let photo = phone.folder.appending(path: "photo.jpg")
        try Data("a photo".utf8).write(to: photo)
        phone.server.offline = true

        await session.resume()

        #expect(FileManager.default.fileExists(atPath: photo.path))
    }

    @Test func signingInAgainClearsTheReminder() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.server.refreshTokenIsValid = false
        await session.resume()

        try await session.sendCode(to: "mia@example.com")
        try await session.signIn(code: FakeCognito.rightCode)

        #expect(!session.hasEnded)
        #expect(!phone.launchApp().hasEnded)
    }

    @Test func rememberingTheLastMethodUsed() async throws {
        _ = try await phone.launchAppSignedIn()

        #expect(phone.launchApp().lastUsed == .email)
    }
}

@MainActor
struct SigningOutTests {
    let phone: FakePhone

    init() throws {
        phone = try FakePhone()
    }

    @Test func signsOutForGood() async throws {
        let session = try await phone.launchAppSignedIn()

        session.signOut()

        #expect(session.account == nil)
        #expect(phone.launchApp().account == nil)
    }

    @Test func wipesEverythingSavedOnThePhone() async throws {
        let session = try await phone.launchAppSignedIn()
        let photo = phone.folder.appending(path: "photo.jpg")
        try Data("a photo".utf8).write(to: photo)

        session.signOut()

        #expect(!FileManager.default.fileExists(atPath: photo.path))
    }

    @Test func keepsTheLastMethodUsed() async throws {
        let session = try await phone.launchAppSignedIn()

        session.signOut()

        #expect(session.lastUsed == .email)
        #expect(phone.launchApp().lastUsed == .email)
    }

    @Test func isNotASessionThatEnded() async throws {
        let session = try await phone.launchAppSignedIn()

        session.signOut()

        #expect(!session.hasEnded)
    }

    @Test func endsTheSessionWithCognito() async throws {
        let session = try await phone.launchAppSignedIn()

        await session.signOut()?.value

        #expect(!phone.server.refreshTokenIsValid)
    }

    @Test func worksWhileTheSessionIsBeingChecked() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.server.beforeAnswering = { session.signOut() }

        await session.resume()

        #expect(session.account == nil)
        #expect(phone.launchApp().account == nil)
    }
}
