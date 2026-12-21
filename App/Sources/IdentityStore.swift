import Foundation
import Security
import TSProto

/// Keeps the app's TeamSpeak identity in the Keychain (made on first use).
enum IdentityStore {
    private static let account = "identity"
    private static let service = "dev.teamsheep.app"

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func load() -> Identity? {
        var q = query()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return try? Identity.import(text)
    }

    static func save(_ identity: Identity) {
        let data = Data(identity.export().utf8)
        SecItemDelete(query() as CFDictionary)
        var q = query()
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    /// The saved identity, or a new one (saved).
    static func loadOrCreate() throws -> Identity {
        if let id = load() { return id }
        let id = try Identity.generate()
        save(id)
        return id
    }
}
