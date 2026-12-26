import Foundation
import Security

/// Servers used before (address and nickname in the app's settings, the password in the Keychain).
struct RecentServer: Codable, Equatable, Identifiable {
    var address: String
    var nickname: String
    var id: String { address }
}

enum RecentServers {
    private static let key = "recentServers"
    private static let service = "dev.teamsheep.app.passwords"

    static func load(_ defaults: UserDefaults = .standard) -> [RecentServer] {
        guard let data = defaults.data(forKey: key), let list = try? JSONDecoder().decode([RecentServer].self, from: data) else { return [] }
        return list
    }

    /// Puts a server first (once), keeping the last six.
    static func remember(_ s: RecentServer, in defaults: UserDefaults = .standard) {
        var list = load(defaults).filter { $0.address.lowercased() != s.address.lowercased() }
        list.insert(s, at: 0)
        if let data = try? JSONEncoder().encode(Array(list.prefix(6))) { defaults.set(data, forKey: key) }
    }

    static func forget(_ address: String, in defaults: UserDefaults = .standard) {
        let list = load(defaults).filter { $0.address != address }
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: key) }
        setPassword(nil, for: address)
    }

    /// Every saved password (servers and channels).
    static func forgetAllPasswords() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }

    private static func query(_ address: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: address.lowercased()]
    }

    static func password(for address: String) -> String {
        var q = query(address)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    static func setPassword(_ password: String?, for address: String) {
        SecItemDelete(query(address) as CFDictionary)
        guard let p = password, !p.isEmpty else { return }
        var q = query(address)
        q[kSecValueData as String] = Data(p.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
}
