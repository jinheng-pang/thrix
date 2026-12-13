import Foundation
@testable import Thrix

/// A phone with Thrix on it. Each `launchApp()` is like opening the app afresh.
@MainActor
final class FakePhone {
    let server = FakeCognito()
    let api = FakeBackend()
    /// A folder where the app keeps things other than the session.
    let folder: URL

    private let keychain = FakeKeychain()
    private let settings: UserDefaults

    init() throws {
        let id = UUID().uuidString
        settings = UserDefaults(suiteName: id)!
        folder = FileManager.default.temporaryDirectory.appending(path: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func launchApp() -> Session {
        Session(cognito: server.cognito, keychain: keychain, settings: settings, folders: [folder])
    }

    /// Launches the app and signs in.
    func launchAppSignedIn() async throws -> Session {
        let session = launchApp()
        try await session.sendCode(to: "mia@example.com")
        try await session.signIn(code: FakeCognito.rightCode)
        return session
    }

    /// Thrix's backend, as the app reaches it with this session.
    func backend(for session: Session) -> Backend {
        Backend(url: URL(string: "https://api.example.com")!, session: session) {
            try await self.api.answer($0)
        }
    }
}

@MainActor
private final class FakeKeychain: SessionKeychain {
    private var saved: SavedSession?

    func load() -> SavedSession? { saved }
    func save(_ session: SavedSession) { saved = session }
    func clear() { saved = nil }
}
