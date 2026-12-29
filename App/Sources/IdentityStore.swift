import Foundation
import Security
import TSProto

/// Where identities' secrets are kept: the Keychain on the phone, memory in the tests.
protocol SecretStore {
    func get(_ account: String) -> String?
    func set(_ account: String, _ value: String?)
    /// Something is kept there, or may be, that can't be read just now.
    func locked(_ account: String) -> Bool
}
extension SecretStore { func locked(_ account: String) -> Bool { false } }

struct KeychainSecrets: SecretStore {
    private let service = "dev.teamsheep.app"
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    private func fallback(_ account: String) -> String { "identityFallback." + account }

    func get(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data, let text = String(data: data, encoding: .utf8) { return text }
        // Where the Keychain refuses (some unsigned or re-signed installs) the identity was kept beside the settings
        if account == "identity" { return UserDefaults.standard.string(forKey: "identityFallback") }
        return UserDefaults.standard.string(forKey: fallback(account))
    }

    /// The phone hasn't been unlocked since it started, or its Keychain is busy: not the same as "nothing there".
    func locked(_ account: String) -> Bool {
        let status = SecItemCopyMatching(query(account) as CFDictionary, nil)
        return ![errSecSuccess, errSecItemNotFound, errSecMissingEntitlement, errSecParam].contains(status)
    }

    func set(_ account: String, _ value: String?) {
        SecItemDelete(query(account) as CFDictionary)
        let key = account == "identity" ? "identityFallback" : fallback(account)
        guard let value = value else { UserDefaults.standard.removeObject(forKey: key); return }
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(q as CFDictionary, nil) == errSecSuccess { UserDefaults.standard.removeObject(forKey: key) }
        else { UserDefaults.standard.set(value, forKey: key) }
    }
}

struct IdentityEntry: Codable, Equatable, Identifiable {
    var id: String
    var name: String
}

/// The identities on this phone (a name each; the secret in the Keychain) and which one connects. The first one is
/// the identity earlier versions made, kept under its old name, so nobody loses theirs.
final class IdentityBook {
    static let shared = IdentityBook()
    static let legacyId = "default"

    private let secrets: SecretStore
    private let defaults: UserDefaults
    private let listKey = "identityList", activeKey = "identityActive"

    init(secrets: SecretStore = KeychainSecrets(), defaults: UserDefaults = .standard) {
        self.secrets = secrets
        self.defaults = defaults
    }

    private func account(_ id: String) -> String { id == Self.legacyId ? "identity" : "identity-" + id }

    var entries: [IdentityEntry] {
        get {
            if let d = defaults.data(forKey: listKey), let l = try? JSONDecoder().decode([IdentityEntry].self, from: d), !l.isEmpty { return l }
            return [IdentityEntry(id: Self.legacyId, name: "Default")]
        }
        set { if let d = try? JSONEncoder().encode(newValue) { defaults.set(d, forKey: listKey) } }
    }

    var activeId: String {
        get {
            let id = defaults.string(forKey: activeKey) ?? Self.legacyId
            return entries.contains { $0.id == id } ? id : entries[0].id
        }
        set { defaults.set(newValue, forKey: activeKey) }
    }

    func identity(_ id: String) -> Identity? { secrets.get(account(id)).flatMap { try? Identity.import($0) } }

    /// The identity a server is set to use, or the active one when none is set (or the set one was deleted).
    func forServer(_ chosen: String) throws -> Identity {
        guard !chosen.isEmpty, entries.contains(where: { $0.id == chosen }) else { return try active() }
        return try identity(of: chosen)
    }

    /// The identity that connects (made on first use).
    func active() throws -> Identity { try identity(of: activeId) }

    private func identity(of id: String) throws -> Identity {
        if let i = identity(id) { return i }
        // A new one would take the old one's place, and every server would see a stranger
        if secrets.locked(account(id)) { throw TSProtoError("The phone's Keychain can't be read right now. Unlock the phone and try again.") }
        let made = try Identity.generate()
        secrets.set(account(id), made.export())
        return made
    }

    @discardableResult
    func add(name: String, level: Int = 8) throws -> IdentityEntry {
        let entry = IdentityEntry(id: UUID().uuidString, name: Self.clean(name, fallback: "Identity \(entries.count + 1)"))
        let made = try Identity.generate(securityLevel: level)
        secrets.set(account(entry.id), made.export())
        entries = entries + [entry]
        return entry
    }

    /// An identity exported by a TeamSpeak app (or by Teamsheep).
    @discardableResult
    func importText(name: String, text: String) throws -> IdentityEntry {
        let imported = try Identity.import(text)
        let entry = IdentityEntry(id: UUID().uuidString, name: Self.clean(name, fallback: "Imported identity"))
        secrets.set(account(entry.id), imported.export())
        entries = entries + [entry]
        return entry
    }

    func exportText(_ id: String) -> String? { identity(id)?.export() }

    func rename(_ id: String, to name: String) {
        entries = entries.map { $0.id == id ? IdentityEntry(id: id, name: Self.clean(name, fallback: $0.name)) : $0 }
    }

    /// Deleting the one in use isn't allowed (there must always be one to connect with).
    @discardableResult
    func delete(_ id: String) -> Bool {
        guard id != activeId, entries.count > 1 else { return false }
        secrets.set(account(id), nil)
        entries = entries.filter { $0.id != id }
        return true
    }

    func replace(_ id: String, with identity: Identity) { secrets.set(account(id), identity.export()) }

    private static func clean(_ name: String, fallback: String) -> String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : String(t.prefix(40))
    }
}
