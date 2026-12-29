import CryptoKit
import Foundation
import Security
import TSProto

/// The chat kept between connections, with PocketTS's rules: per server, each channel's chat and each private chat with
/// the join and leave lines, at most 90 days and 300 lines a conversation. Pokes aren't kept.
enum ChatHistory {
    static let days = 90, lines = 300, conversations = 100   // per server: the ones quiet the longest go first

    typealias Kept = [(Chat.Key, [Chat.Entry])]

    /// Which server a history belongs to: the address without what doesn't change the server (case, a prefix, the usual port).
    static func serverKey(_ address: String) -> String? {
        guard let a = ServerAddress.parse(address) else { return nil }
        var host = a.host.lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        guard let port = a.port, port != ServerAddress.defaultPort else { return host }
        return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    static func trim(_ history: Kept, now: Int64) -> Kept {
        let from = now - Int64(days) * 86_400_000
        var out: Kept = []
        for (key, list) in history {
            let fresh = Array(list.filter { $0.time >= from }.suffix(lines))
            if !fresh.isEmpty { out.append((key, fresh)) }
        }
        out.sort { ($0.1.last?.time ?? 0) > ($1.1.last?.time ?? 0) }
        return Array(out.prefix(conversations))
    }

    // How it is written: who sent a line is kept by name and identity, not by today's id
    private struct Line: Codable {
        var time: Int64
        var name: String?
        var uid: String?
        var text: String?
        var outgoing: Bool?
        var event: [Piece]?
    }
    private struct Piece: Codable { var text: String; var bold: Bool }
    private struct Conversation: Codable { var channel: Int?; var person: String?; var lines: [Line] }
    private struct File: Codable { var version: Int; var conversations: [Conversation] }

    static func encode(_ history: Kept) throws -> Data {
        var out = [Conversation]()
        for (key, list) in history {
            let written = list.map { e -> Line in
                if let event = e.event { return Line(time: e.time, event: event.map { Piece(text: $0.text, bold: $0.bold) }) }
                return Line(time: e.time, name: e.senderName, uid: e.senderUid, text: e.text, outgoing: e.outgoing ? true : nil)
            }
            switch key {
            case .channel(let id): out.append(Conversation(channel: id, person: nil, lines: written))
            case .privateChat(let uid): out.append(Conversation(channel: nil, person: uid, lines: written))
            }
        }
        return try JSONEncoder().encode(File(version: 1, conversations: out))
    }

    static func decode(_ data: Data) throws -> Kept {
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.version == 1 else { throw TSProtoError("Unknown chat history version") }
        var out: Kept = []
        for c in file.conversations {
            let key: Chat.Key
            if let id = c.channel, id > 0 { key = .channel(id) } else if let uid = c.person, !uid.isEmpty { key = .privateChat(uid) } else { continue }
            let list = c.lines.map { l -> Chat.Entry in
                if let event = l.event { return Chat.Entry(id: 0, time: l.time, event: event.map { Chat.Part(text: $0.text, bold: $0.bold) }) }
                return Chat.Entry(id: 0, time: l.time, senderName: l.name ?? "", senderUid: l.uid ?? "", text: l.text ?? "", outgoing: l.outgoing ?? false)
            }
            if !list.isEmpty { out.append((key, list)) }
        }
        return out
    }
}

/// The histories on this phone: a file per server, encrypted (AES-GCM) with a key that only the Keychain has, left out of
/// backups. When the Keychain can't keep a key nothing is saved. A file that can't be opened is removed: that server's
/// history starts over.
final class ChatHistoryStore {
    private let directory: URL
    private let key: () -> SymmetricKey?
    private let work = DispatchQueue(label: "teamsheep.chat-history", qos: .utility)

    init(directory: URL? = nil, key: @escaping () -> SymmetricKey? = ChatHistoryStore.keychainKey) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("chat", isDirectory: true)
        self.key = key
    }

    // The address isn't in the file's name
    private func file(_ server: String) -> URL {
        let hash = SHA256.hash(data: Data(server.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(String(hash.prefix(32)) + ".chat")
    }

    /// The server is sealed in with its lines, so one server's file can't be passed off as another's.
    private func label(_ server: String) -> Data { Data("chat/\(server)".utf8) }

    func load(_ server: String, now: Int64) -> ChatHistory.Kept {
        work.sync { () -> ChatHistory.Kept in
            sweep(now)
            let url = file(server)
            guard let stored = try? Data(contentsOf: url), let secret = self.key() else { return [] }
            do {
                let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: stored), using: secret, authenticating: label(server))
                return ChatHistory.trim(try ChatHistory.decode(plain), now: now)
            } catch {
                DebugLog.shared.add("A server's chat history couldn't be opened: it starts over")
                try? FileManager.default.removeItem(at: url)
                return []
            }
        }
    }

    func save(_ server: String, _ history: ChatHistory.Kept, now: Int64) {
        work.async { [self] in
            let kept = ChatHistory.trim(history, now: now)
            let url = file(server)
            if kept.isEmpty { try? FileManager.default.removeItem(at: url); return }
            guard let secret = self.key() else { return }
            do {
                let sealed = try AES.GCM.seal(ChatHistory.encode(kept), using: secret, authenticating: label(server))
                guard let bytes = sealed.combined else { return }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var folder = directory
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? folder.setResourceValues(values)
                try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                DebugLog.shared.add("The chat history couldn't be saved")
            }
        }
    }

    /// Every server's history.
    func clear() { work.async { [self] in try? FileManager.default.removeItem(at: directory) } }

    /// Waits until everything asked for so far is written.
    func finish() { work.sync {} }

    /// A server not connected to for 90 days has nothing left to keep.
    private func sweep(_ now: Int64) {
        let limit = Date(timeIntervalSince1970: Double(now) / 1000 - Double(ChatHistory.days) * 86_400)
        for f in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < limit { try? FileManager.default.removeItem(at: f) }
        }
    }

    /// The key from the Keychain, made on first use; nil when the Keychain doesn't keep it.
    static func keychainKey() -> SymmetricKey? {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.teamsheep.app.chat",
                                   kSecAttrAccount as String: "key"]
        var ask = item
        ask[kSecReturnData as String] = true
        ask[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(ask as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data, d.count == 32 { return SymmetricKey(data: d) }
        guard status == errSecItemNotFound else { return nil }   // locked, or not allowed: never replace a key that may be there
        let made = SymmetricKey(size: .bits256)
        var add = item
        add[kSecValueData as String] = made.withUnsafeBytes { Data($0) }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? made : nil
    }
}
