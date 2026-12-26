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
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
           let text = String(data: data, encoding: .utf8), let id = try? Identity.import(text) { return id }
        // Where the Keychain refuses (some unsigned or re-signed installs) the identity was kept beside the settings
        if let text = UserDefaults.standard.string(forKey: fallbackKey) { return try? Identity.import(text) }
        return nil
    }

    static func save(_ identity: Identity) {
        let data = Data(identity.export().utf8)
        SecItemDelete(query() as CFDictionary)
        var q = query()
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(q as CFDictionary, nil) == errSecSuccess {
            UserDefaults.standard.removeObject(forKey: fallbackKey)
        } else {
            UserDefaults.standard.set(identity.export(), forKey: fallbackKey)
        }
    }

    private static let fallbackKey = "identityFallback"

    /// The saved identity, or a new one (saved).
    static func loadOrCreate() throws -> Identity {
        if let id = load() { return id }
        let id = try Identity.generate()
        save(id)
        return id
    }
}
