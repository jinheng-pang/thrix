import Foundation
import Security

/// What's kept on the phone so people stay signed in.
struct SavedSession: Codable, Equatable {
    let account: Account
    var tokens: Cognito.Tokens
}

/// Keeps the signed-in session between launches.
@MainActor
protocol SessionKeychain {
    func load() -> SavedSession?
    func save(_ session: SavedSession)
    func clear()
}

/// The phone's real Keychain, where iOS keeps secrets encrypted.
struct PhoneKeychain: SessionKeychain {
    private var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.thrix.app",
            kSecAttrAccount: "session",
        ]
    }

    func load() -> SavedSession? {
        var data: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess,
            let data = data as? Data
        else { return nil }
        return try? JSONDecoder().decode(SavedSession.self, from: data)
    }

    func save(_ session: SavedSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        clear()
        let new: [CFString: Any] = [
            kSecValueData: data,
            // Never copied to another phone through a backup.
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(item.merging(new) { $1 } as CFDictionary, nil)
        assert(status == errSecSuccess, "Couldn't save to the Keychain: \(status)")
    }

    func clear() {
        SecItemDelete(item as CFDictionary)
    }
}
