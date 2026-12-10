import Foundation

extension Cognito {
    /// Thrix's own sign-in service. Neither of these values is a secret.
    static let live: Cognito = {
        // Ephemeral, so nothing about signing in is left in a cache on the phone.
        let network = URLSession(configuration: .ephemeral)
        return Cognito(
            // The "ClientId" that `npm run deploy` prints. Sign-in won't work until it's here.
            clientID: "SET-AFTER-FIRST-DEPLOY",
            domain: "thrix-app.auth.ap-southeast-2.amazoncognito.com",
            send: { try await network.data(for: $0) })
    }()
}
