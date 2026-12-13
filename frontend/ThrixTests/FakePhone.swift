import Foundation
@testable import Thrix

/// A phone with Thrix on it. Each `launchApp()` is like opening the app afresh.
@MainActor
final class FakePhone {
    let server = FakeCognito()
    let s3 = FakeS3()
    let api: FakeBackend
    /// A folder where the app keeps things other than the session.
    let folder: URL

    private let keychain = FakeKeychain()
    private let settings: UserDefaults

    init() throws {
        api = FakeBackend(s3: s3)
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

    /// Where the app keeps items, on the fake backend and S3.
    func itemStorage(for session: Session) -> ItemStorage {
        ItemStorage(backend: backend(for: session)) { try await self.s3.answer($0) }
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
