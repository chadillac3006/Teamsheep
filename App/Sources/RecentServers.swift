import Foundation
import Security
import TSProto

/// Servers used before (address and nickname in the app's settings, the password in the Keychain).
struct RecentServer: Codable, Equatable, Identifiable {
    var address: String
    var nickname: String
    var folder = ""      // the favourites folder it is listed under ("" = none)
    var channel = ""     // the channel to join after connecting (its name, or "Parent/Child"); "" = the default one
    var identity = ""    // the identity to connect with (an IdentityBook id); "" = whichever one is active
    var name = ""        // what the lists call it ("" = its address)
    var auto = false     // connects when the app opens (one at most)
    var filePort: Int?   // the server's file transfer port, when it isn't the one the server tells
    var channelId = 0    // that channel's id, learned there: it's found again once it's renamed or moved
    var last: StartChannel?   // the channel we were in last (kept only while the setting for it is on)
    /// The channel chosen to join when connecting.
    var start: StartChannel? { channel.isEmpty ? nil : StartChannel(path: channel, id: channelId) }
    var id: String { address }
    var title: String { name.isEmpty ? address : name }

    init(address: String, nickname: String, folder: String = "", channel: String = "", identity: String = "", name: String = "", auto: Bool = false) {
        self.address = address; self.nickname = nickname; self.folder = folder; self.channel = channel; self.identity = identity
        self.name = name; self.auto = auto
    }

    // Favourites saved by an earlier version have no folder or channel
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decode(String.self, forKey: .address)
        nickname = try c.decodeIfPresent(String.self, forKey: .nickname) ?? ""
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        channel = try c.decodeIfPresent(String.self, forKey: .channel) ?? ""
        identity = try c.decodeIfPresent(String.self, forKey: .identity) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? false
        filePort = try c.decodeIfPresent(Int.self, forKey: .filePort)
        channelId = try c.decodeIfPresent(Int.self, forKey: .channelId) ?? 0
        last = try c.decodeIfPresent(StartChannel.self, forKey: .last)
    }
}

/// A channel to be in when connecting: its path ("Games/Lobby") and its id.
struct StartChannel: Codable, Equatable {
    var path: String
    var id = 0

    static func path(of id: Int, in channels: OrderedDict<Int, ServerModel.Channel>) -> String {
        var names = [String](), at = channels[id]
        while let ch = at { names.insert(ch.name, at: 0); at = channels[ch.parent] }
        return names.joined(separator: "/")
    }

    /// This channel among the server's, as it's called now; nil when it isn't there.
    func among(_ channels: OrderedDict<Int, ServerModel.Channel>) -> StartChannel? {
        // Most often it's where it was: then no other path is put together
        if channels[id] != nil, Self.path(of: id, in: channels) == path { return self }
        guard let found = channels.keys.first(where: { Self.path(of: $0, in: channels) == path }) ?? (channels[id] != nil ? id : nil)
                ?? ChannelMatch.find(path, in: channels.values)?.id else { return nil }
        return StartChannel(path: Self.path(of: found, in: channels), id: found)
    }
}

/// Which channel of a server a favourite means.
enum ChannelMatch {
    /// [wanted] is a channel's name, or a path "Parent/Child" (names compared without case or accents).
    static func find(_ wanted: String, in channels: [ServerModel.Channel]) -> ServerModel.Channel? {
        // "/12": by its id, as links and invites name it
        if wanted.hasPrefix("/"), let id = Int(wanted.dropFirst()) { return channels.first { $0.id == id } }
        let parts = wanted.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let last = parts.last else { return nil }
        func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        let byId = Dictionary(uniqueKeysWithValues: channels.map { ($0.id, $0) })
        for ch in channels where same(ch.displayName, last) {
            // The parents must match the rest of the path, nearest first
            var ok = true, at = ch
            for name in parts.dropLast().reversed() {
                guard let p = byId[at.parent], same(p.displayName, name) else { ok = false; break }
                at = p
            }
            if ok { return ch }
        }
        return nil
    }
}

enum RecentServers {
    private static let key = "recentServers"
    private static let service = "dev.teamsheep.app.passwords"

    static func load(_ defaults: UserDefaults = .standard) -> [RecentServer] {
        guard let data = defaults.data(forKey: key), let list = try? JSONDecoder().decode([RecentServer].self, from: data) else { return [] }
        return list
    }

    /// Puts a server first (once), keeping the last thirty; its folder and channel stay as they were.
    static func remember(_ s: RecentServer, in defaults: UserDefaults = .standard) {
        let old = load(defaults)
        var entry = s
        if let before = old.first(where: { $0.address.lowercased() == s.address.lowercased() }) {
            entry.folder = before.folder; entry.channel = before.channel; entry.identity = before.identity
            entry.name = before.name; entry.auto = before.auto; entry.filePort = before.filePort
            entry.channelId = before.channelId; entry.last = before.last
        }
        var list = old.filter { $0.address.lowercased() != s.address.lowercased() }
        list.insert(entry, at: 0)
        save(Array(list.prefix(30)), defaults)
    }

    /// Changes a favourite's folder and channel (the channel's password goes to the Keychain).
    static func update(address: String, folder: String, channel: String, channelPassword: String?, identity: String? = nil,
                       name: String? = nil, nickname: String? = nil, auto: Bool? = nil, in defaults: UserDefaults = .standard) {
        var list = load(defaults)
        guard let i = list.firstIndex(where: { $0.address == address }) else { return }
        list[i].folder = folder.trimmingCharacters(in: .whitespaces)
        let wanted = channel.trimmingCharacters(in: .whitespaces)
        if wanted != list[i].channel { list[i].channelId = 0 }   // another one typed: its id is learned again
        list[i].channel = wanted
        if let identity = identity { list[i].identity = identity }
        if let name = name { list[i].name = name.trimmingCharacters(in: .whitespaces) }
        if let nickname = nickname { list[i].nickname = nickname.trimmingCharacters(in: .whitespaces) }
        if let auto = auto {
            if auto { for j in list.indices { list[j].auto = false } }   // only one can be first
            list[i].auto = auto
        }
        save(list, defaults)
        if let p = channelPassword { setPassword(p.isEmpty ? nil : p, for: favouriteChannelKey(address)) }
    }

    /// The channel to join from now on when connecting to this server (nil: its default one). Its password stays with it.
    static func setStart(_ start: StartChannel?, for address: String, in defaults: UserDefaults = .standard) {
        var list = load(defaults)
        guard let i = list.firstIndex(where: { $0.address.lowercased() == address.lowercased() }) else { return }
        let before = list[i].start
        let same = before != nil && start != nil && (before?.id == 0 || before?.id == start?.id)
        list[i].channel = start?.path ?? ""
        list[i].channelId = start?.id ?? 0
        save(list, defaults)
        if !same { setPassword(nil, for: favouriteChannelKey(list[i].address)) }
    }

    /// Where we were last on this server.
    static func setLast(_ last: StartChannel?, for address: String, in defaults: UserDefaults = .standard) {
        var list = load(defaults)
        guard let i = list.firstIndex(where: { $0.address.lowercased() == address.lowercased() }), list[i].last != last else { return }
        list[i].last = last
        save(list, defaults)
    }

    /// The setting was turned off: where we were last is forgotten.
    static func forgetLast(in defaults: UserDefaults = .standard) {
        var list = load(defaults)
        for i in list.indices { list[i].last = nil }
        save(list, defaults)
    }

    /// The identity a server is set to connect with ("" = the active one).
    static func identity(for address: String, in defaults: UserDefaults = .standard) -> String {
        load(defaults).first { $0.address.lowercased() == address.lowercased() }?.identity ?? ""
    }

    /// A server's own file transfer port ([text]: what was typed; anything but a port means the server's).
    static func setFilePort(_ text: String, for address: String, in defaults: UserDefaults = .standard) {
        var list = load(defaults)
        guard let i = list.firstIndex(where: { $0.address == address }) else { return }
        list[i].filePort = Int(text.trimmingCharacters(in: .whitespaces)).flatMap { (1...65535).contains($0) ? $0 : nil }
        save(list, defaults)
    }

    static func filePort(for address: String, in defaults: UserDefaults = .standard) -> Int? {
        load(defaults).first { $0.address.lowercased() == address.lowercased() }?.filePort
    }

    static func favouriteChannelKey(_ address: String) -> String { address + "#favourite-channel" }

    /// The favourites by folder (those without one first), each keeping its order.
    static func grouped(_ list: [RecentServer]) -> [(folder: String, servers: [RecentServer])] {
        var order = [String]()
        for r in list where !order.contains(r.folder) { order.append(r.folder) }
        order.sort { a, b in a.isEmpty != b.isEmpty ? a.isEmpty : a.localizedCaseInsensitiveCompare(b) == .orderedAscending }
        return order.map { f in (f, list.filter { $0.folder == f }) }
    }

    private static func save(_ list: [RecentServer], _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: key) }
    }

    static func forget(_ address: String, in defaults: UserDefaults = .standard) {
        let list = load(defaults).filter { $0.address != address }
        save(list, defaults)
        setPassword(nil, for: address)
        setPassword(nil, for: favouriteChannelKey(address))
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
