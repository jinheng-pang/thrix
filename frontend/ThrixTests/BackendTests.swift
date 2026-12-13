import Foundation
import Testing
@testable import Thrix

@MainActor
struct BackendTests {
    let phone: FakePhone

    init() throws {
        phone = try FakePhone()
    }

    @Test func callsAsTheSignedInAccount() async throws {
        let session = try await phone.launchAppSignedIn()

        let (data, response) = try await phone.backend(for: session).call("GET", "/me")

        #expect(response.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self) == #"{"account":"account-123"}"#)
    }

    @Test func sendsJSONAgainWithTheNewToken() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.api.acceptedTokens = ["newer-access"]

        _ = try await phone.backend(for: session).call("GET", "/me", json: ["notes": "Blue wool"])

        let sent = try #require(phone.api.answered.last)
        #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(try JSONDecoder().decode([String: String].self, from: sent.httpBody ?? Data()) == ["notes": "Blue wool"])
    }

    @Test func getsANewTokenOnceTheOldOneRunsOut() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.api.acceptedTokens = ["newer-access"]

        let (_, response) = try await phone.backend(for: session).call("GET", "/me")

        #expect(response.statusCode == 200)
    }

    @Test func keepsTheNewTokenForNextTime() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.api.acceptedTokens = ["newer-access"]
        _ = try await phone.backend(for: session).call("GET", "/me")
        // Cognito would refuse to refresh again, so only a kept token gets through.
        phone.server.refreshTokenIsValid = false

        let nextTime = phone.launchApp()
        let (_, response) = try await phone.backend(for: nextTime).call("GET", "/me")

        #expect(response.statusCode == 200)
    }

    @Test func twoCallsCanBothGetANewToken() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.api.acceptedTokens = ["newer-access"]
        // So both are waiting for Cognito at once.
        phone.server.answerTime = .milliseconds(100)
        let backend = phone.backend(for: session)

        async let one = backend.call("GET", "/me")
        async let other = backend.call("GET", "/me")

        #expect(try await one.response.statusCode == 200)
        #expect(try await other.response.statusCode == 200)
        #expect(session.account != nil)
    }

    @Test func endsTheSessionOnceItCantGetANewToken() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.api.acceptedTokens = []
        phone.server.refreshTokenIsValid = false

        await #expect(throws: Backend.Failure.signedOut) {
            try await phone.backend(for: session).call("GET", "/me")
        }
        #expect(session.account == nil)
        #expect(session.hasEnded)
    }

    @Test func saysWhenItsOffline() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.api.offline = true

        await #expect(throws: URLError.self) {
            try await phone.backend(for: session).call("GET", "/me")
        }
        #expect(session.account != nil)
    }

    @Test func staysSignedInWhenOfflineForANewToken() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.api.acceptedTokens = ["newer-access"]
        phone.server.offline = true

        await #expect(throws: URLError.self) {
            try await phone.backend(for: session).call("GET", "/me")
        }
        #expect(session.account != nil)
        #expect(!session.hasEnded)
    }

    @Test func sendsNothingWhenSignedOut() async throws {
        let session = try await phone.launchAppSignedIn()
        session.signOut()

        await #expect(throws: Backend.Failure.signedOut) {
            try await phone.backend(for: session).call("GET", "/me")
        }
        #expect(phone.api.answered.isEmpty)
    }

    @Test func dropsAReplyThatComesAfterSigningOut() async throws {
        let session = try await phone.launchAppSignedIn()
        // Someone else's items must never end up on the phone.
        phone.api.beforeAnswering = { session.signOut() }

        await #expect(throws: Backend.Failure.signedOut) {
            try await phone.backend(for: session).call("GET", "/me")
        }
    }

    @Test func stopsIfTheySignOutWhileItGetsANewToken() async throws {
        let session = try await phone.launchAppSignedIn()
        phone.api.acceptedTokens = ["newer-access"]
        phone.server.beforeAnswering = { session.signOut() }

        await #expect(throws: Backend.Failure.signedOut) {
            try await phone.backend(for: session).call("GET", "/me")
        }
        #expect(phone.api.answered.isEmpty)
    }
}
