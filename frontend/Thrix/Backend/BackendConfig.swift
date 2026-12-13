import Foundation

extension Backend {
    /// Thrix's backend on AWS, called as `session`'s account.
    static func live(session: Session) -> Backend {
        // The "ApiUrl" that `npm run deploy` prints. It isn't a secret.
        Backend(
            url: URL(string: "https://9lac2t8536.execute-api.ap-southeast-2.amazonaws.com")!,
            session: session, send: { try await network.data(for: $0) })
    }

    /// Ephemeral, so nothing sent or received is left in a cache on the phone. Stopping
    /// a task stops its request too.
    fileprivate nonisolated static let network = URLSession(configuration: .ephemeral)
}

extension ItemStorage {
    /// Items kept on AWS, for `session`'s account.
    static func live(session: Session) -> ItemStorage {
        ItemStorage(backend: .live(session: session)) { try await Backend.network.data(for: $0) }
    }
}
