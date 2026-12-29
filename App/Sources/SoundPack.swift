import AVFoundation
import Compression
import Foundation

/// Which file of a sound pack plays for which event (PocketTS's rules, ported). Two kinds of pack are read, both a folder
/// of sound files: a TeamSpeak 3 pack has a settings.ini where each event's line names its file; a TeamSpeak 5 or 6 pack
/// has none, and each file is named after its event. Files are known by their lower-case name without folders.
enum SoundPackFiles {
    static let endings = ["wav", "mp3", "m4a", "flac", "aiff", "opus", "ogg"]   // the first one wins when a sound comes in two

    /// An event's settings.ini keys (TeamSpeak 3), and its file names without ending (TeamSpeak 5 and 6), best first.
    struct Names {
        let keys: [String]
        let files: [String]
        init(_ keys: [String], _ files: [String]) { self.keys = keys; self.files = files }
    }

    static let names: [SoundEvent: Names] = [
        .connected: Names(["CONNECTION_CONNECTED"],
            ["connected"]),
        .disconnected: Names(["CONNECTION_DISCONNECTED"],
            ["disconnected"]),
        .connectionLost: Names(["CONNECTION_LOST_CONNECTION"],
            ["connection_lost"]),
        .kicked: Names(["YOU_WERE_KICKED_FROM_CHANNEL"],
            ["you_kicked_channel"]),
        .kickedServer: Names(["YOU_WERE_KICKED_FROM_SERVER"],
            ["you_kicked_server"]),
        .banned: Names(["YOU_WERE_BANNED"],
            ["you_were_banned"]),
        .channelSwitched: Names(["YOU_SWITCHED_CHANNEL"],
            ["channel_switched"]),
        .moved: Names(["YOU_WERE_MOVED_TO_DIFFERENT_CHANNEL"],
            ["you_were_moved"]),
        .joined: Names(["CLIENT_SWITCHED_TO_CURRENT_CHANNEL_STAYS", "CLIENT_SWITCHED_TO_CURRENT_CHANNEL_APPEARS", "CLIENT_MOVED_TO_CURRENT_CHANNEL_STAYS", "CLIENT_MOVED_TO_CURRENT_CHANNEL_APPEARS"],
            ["neutral_switched_tocurrentchannel", "neutral_moved_tocurrentchannel", "client_joined"]),
        .someoneConnected: Names(["CLIENT_CONNECTION_CONNECTED_CURRENT_CHANNEL"],
            ["neutral_connection_connected_currentchannel"]),
        .left: Names(["CLIENT_SWITCHED_FROM_CURRENT_CHANNEL_STAYS", "CLIENT_SWITCHED_FROM_CURRENT_CHANNEL_DISAPPEARS", "CLIENT_MOVED_FROM_CURRENT_CHANNEL_STAYS", "CLIENT_MOVED_FROM_CURRENT_CHANNEL_DISAPPEARS"],
            ["neutral_switched_awayfromcurrentchannel", "neutral_moved_awayfromcurrentchannel", "client_left"]),
        .someoneDisconnected: Names(["CLIENT_CONNECTION_DISCONNECTED_CURRENT_CHANNEL"],
            ["neutral_connection_disconnected_currentchannel"]),
        .someoneLostConnection: Names(["CLIENT_CONNECTION_LOST_CONNECTION_CURRENT_CHANNEL"],
            ["neutral_connection_connectionlost_currentchannel"]),
        .message: Names(["CHAT_RECEIVED_MESSAGE_CLIENT", "CHAT_RECEIVED_MESSAGE_CHANNEL"],
            ["chat_message_inbound", "chat_inbound"]),
        .messageSent: Names(["CHAT_SENT_MESSAGE_CLIENT", "CHAT_SENT_MESSAGE_CHANNEL"],
            ["chat_message_outbound", "chat_outbound"]),
        .poke: Names(["OTHER_RECEIVED_POKE"],
            ["you_were_poked"]),
        .micMuted: Names(["SOUND_CAPTURE_MUTED"],
            ["mic_muted"]),
        .micUnmuted: Names(["SOUND_CAPTURE_UNMUTED"],
            ["mic_activated"]),
        .soundMuted: Names(["SOUND_PLAYBACK_MUTED"],
            ["sound_muted"]),
        .soundUnmuted: Names(["SOUND_PLAYBACK_UNMUTED"],
            ["sound_resumed"]),
        .streamStarted: Names([],
            ["stream_started"]),
        .streamStopped: Names([],
            ["stream_stopped"]),
        .someoneKicked: Names(["CLIENT_WAS_KICKED_FROM_CHANNEL_FROM_CURRENT_CHANNEL_STAYS", "CLIENT_WAS_KICKED_FROM_CHANNEL_FROM_CURRENT_CHANNEL_DISAPPEARS"],
            ["neutral_kicked_channel_awayfromcurrentchannel"]),
        .someoneKickedServer: Names(["CLIENT_WAS_KICKED_FROM_SERVER_CURRENT_CHANNEL"],
            ["neutral_kicked_server_currentchannel"]),
        .someoneBanned: Names(["CLIENT_WAS_BANNED_CURRENT_CHANNEL"],
            ["neutral_banned_server_currentchannel"]),
        .whisperReceived: Names(["SPECIAL_WHISPER_NOTIFY"],
            ["whisper_received"]),
        .awayOn: Names(["STATUS_SET_AWAY"],
            ["away_activated"]),
        .awayOff: Names(["STATUS_SET_PRESENT"],
            ["away_deactivated"]),
        .talkPowerGranted: Names(["YOU_WERE_GRANTED_TALK_POWER"],
            ["talkpower_granted"]),
        .talkPowerRevoked: Names(["YOU_WERE_REVOKED_TALK_POWER"],
            ["talkpower_revoked"]),
        .serverGroupAdded: Names(["YOU_SERVERGROUP_ADDED_BY_USER", "YOU_SERVERGROUP_ADDED_BY_SERVER"],
            ["servergroup_assigned"]),
        .serverGroupRemoved: Names(["YOU_SERVERGROUP_REMOVED_BY_USER", "YOU_SERVERGROUP_REMOVED_BY_SERVER"],
            ["servergroup_revoked"]),
        .channelGroupChanged: Names(["YOU_CHANNELGROUP_CHANGED_BY_USER", "YOU_CHANNELGROUP_CHANGED_BY_SERVER"],
            ["channelgroup_changed"]),
        .permissionRefused: Names(["SERVER_INSUFFICIENT_PERMISSIONS"],
            ["insufficient_permissions"]),
        .channelCreated: Names(["CHANNEL_CREATED_BY_OTHER", "CHANNEL_CREATED_BY_YOU"],
            ["channel_created"]),
        .channelDeleted: Names(["CHANNEL_DELETED_BY_OTHER", "CHANNEL_DELETED_BY_YOU", "CHANNEL_DELETED_BY_SERVER"],
            ["channel_deleted"]),
        .channelEdited: Names(["CHANNEL_EDITED_OTHER_BY_OTHER", "CHANNEL_EDITED_OTHER_BY_YOU", "CHANNEL_EDITED_OTHER_BY_SERVER"],
            ["channel_edited"]),
        .yourChannelEdited: Names(["CHANNEL_EDITED_CURRENT_BY_OTHER", "CHANNEL_EDITED_CURRENT_BY_YOU"],
            ["your_channel_was_edited"]),
        .channelMoved: Names(["CHANNEL_MOVED_BY_OTHER", "CHANNEL_MOVED_BY_YOU"],
            ["channel_moved"]),
    ]

    /// A finer event without a sound of its own plays its broader one's.
    static let broader: [SoundEvent: SoundEvent] = [
        .kickedServer: .kicked, .banned: .kickedServer, .someoneConnected: .joined, .someoneDisconnected: .left,
        .someoneLostConnection: .someoneDisconnected, .someoneKicked: .left, .someoneKickedServer: .someoneDisconnected,
        .someoneBanned: .someoneKickedServer, .yourChannelEdited: .channelEdited,
        // Events of our own
        .reconnected: .connected, .privateMessage: .message,
    ]

    struct Ini: Equatable {
        var name: String?
        var files: [String: String]   // "" for an event that is silent on purpose
    }

    /// settings.ini: `KEY = play("file.wav")` per event (a key with no play(), such as say(), is a silent event).
    static func parseIni(_ text: String) -> Ini {
        var out = Ini(name: nil, files: [:])
        var section = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = line.dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
                continue
            }
            guard let eq = line.firstIndex(of: "="), eq != line.startIndex else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if section == "info" {
                let name = value.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                if key.lowercased() == "name", !name.isEmpty { out.name = name }
                continue
            }
            out.files[key.uppercased()] = played(value) ?? ""
        }
        return out
    }

    /// The file in `play("...")`. TeamSpeak 3 plays a friend's or a blocked person's own sound for `${clientType}`; there
    /// are no such lists here, so it is the neutral one.
    private static func played(_ value: String) -> String? {
        guard let r = value.range(of: #"play\(\s*"[^"]+"\s*\)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let quoted = value[r].components(separatedBy: "\"")
        guard quoted.count >= 3 else { return nil }
        return fileName(quoted[1].replacingOccurrences(of: "${clientType}", with: "neutral", options: .caseInsensitive))
    }

    static func fileName(_ path: String) -> String {
        let plain = path.replacingOccurrences(of: "\\", with: "/")
        return (plain.components(separatedBy: "/").last ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func ending(_ name: String) -> String { name.contains(".") ? (name.components(separatedBy: ".").last ?? "") : "" }

    /// Which of the pack's [files] (lower-case names) each event plays.
    static func match(_ files: Set<String>, _ ini: Ini?) -> [SoundEvent: String] {
        var byStem = [String: String]()
        func rank(_ n: String) -> Int { endings.firstIndex(of: ending(n)) ?? endings.count }
        for f in files.sorted() {
            let stem = String(f.dropLast(ending(f).count + 1))
            if let have = byStem[stem], rank(have) <= rank(f) { continue }
            byStem[stem] = f
        }
        var direct = [SoundEvent: String]()
        var silent = Set<SoundEvent>()   // a line without a file: it doesn't take a broader event's sound
        for (event, n) in names {
            if let ini = ini {
                let lines = n.keys.compactMap { ini.files[$0] }
                if let f = lines.first(where: { files.contains($0) }) { direct[event] = f } else if !lines.isEmpty { silent.insert(event) }
            } else if let f = n.files.compactMap({ byStem[$0] }).first {
                direct[event] = f
            }
        }
        var out = direct
        for e in SoundEvent.allCases where out[e] == nil && !silent.contains(e) {
            var up = broader[e]
            while let b = up, direct[b] == nil { up = broader[b] }
            if let b = up { out[e] = direct[b] }
        }
        return out
    }
}

/// Reads a .zip: the files in it, stored or deflated. Only what a sound pack needs (no passwords, no zip64).
struct ZipFile {
    struct Item { let name: String; let method: Int; let packed: Int; let size: Int; let offset: Int }
    let data: Data
    let items: [Item]

    init?(_ data: Data) {
        let d = Data(data)   // its indices start at 0
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        // The list of files is found from the end, behind a comment of at most 64 kB
        guard d.count >= 22 else { return nil }
        var end = d.count - 22
        let least = max(0, end - 65535)
        while end >= least, u32(end) != 0x06054b50 { end -= 1 }
        guard end >= least else { return nil }
        var at = u32(end + 16)
        var out = [Item]()
        for _ in 0..<u16(end + 10) {
            guard at + 46 <= d.count, u32(at) == 0x02014b50 else { return nil }
            let n = u16(at + 28)
            guard at + 46 + n <= d.count else { return nil }
            let name = String(decoding: d[(at + 46)..<(at + 46 + n)], as: UTF8.self)
            out.append(Item(name: name, method: u16(at + 10), packed: u32(at + 20), size: u32(at + 24), offset: u32(at + 42)))
            at += 46 + n + u16(at + 30) + u16(at + 32)
        }
        self.data = d
        items = out
    }

    /// One file's bytes; nil when it is larger than [most], damaged, or packed another way.
    func read(_ item: Item, most: Int) -> Data? {
        guard item.size <= most, item.offset + 30 <= data.count else { return nil }
        let names = Int(data[item.offset + 26]) | Int(data[item.offset + 27]) << 8
        let extra = Int(data[item.offset + 28]) | Int(data[item.offset + 29]) << 8
        let start = item.offset + 30 + names + extra
        guard start + item.packed <= data.count else { return nil }
        let packed = data.subdata(in: start..<(start + item.packed))
        if item.method == 0 { return packed.count == item.size ? packed : nil }
        guard item.method == 8, item.size > 0, !packed.isEmpty else { return item.size == 0 ? Data() : nil }
        // Never more than the size it says it has, whatever is inside
        var out = Data(count: item.size)
        let got = out.withUnsafeMutableBytes { o in
            packed.withUnsafeBytes { p in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, item.size,
                                          p.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_ZLIB)
            }
        }
        return got == item.size ? out : nil
    }
}

/// The person's own sound pack in place of the tones. Its files are copied into the app's own storage, one pack at a
/// time; none is part of the app, and nothing is fetched from anywhere.
final class SoundPack {
    static let shared = SoundPack()

    struct Pack: Codable, Equatable {
        var name: String
        var files: [String: String]   // SoundEvent raw value: file name
        func file(_ e: SoundEvent) -> String? { files[e.rawValue] }
    }

    struct Failed: Error, Equatable { let why: String }

    static let mostFiles = 300, mostPerFile = 5 << 20, mostBytes = 20 << 20

    private let directory: URL
    private(set) var pack: Pack?

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("soundpack", isDirectory: true)
        if let d = try? Data(contentsOf: self.directory.appendingPathComponent("pack.json")) { pack = try? JSONDecoder().decode(Pack.self, from: d) }
    }

    func url(_ e: SoundEvent) -> URL? { pack?.file(e).map { directory.appendingPathComponent($0) } }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
        pack = nil
    }

    /// Imports the pack in the folder or .zip at [url]; it replaces the one before.
    @discardableResult
    func importPack(from url: URL) throws -> Pack {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { throw Failed(why: "The file couldn't be opened.") }
        var found = [String: Data]()
        if isFolder.boolValue { try readFolder(url, into: &found) } else { try readZip(url, into: &found) }
        let title = isFolder.boolValue ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        return try keep(found, title: title)
    }

    private static let tooBig = Failed(why: "The pack is too big (at most 20 MB, and 5 MB a file).")

    private func wanted(_ name: String) -> Bool { name == "settings.ini" || SoundPackFiles.endings.contains(SoundPackFiles.ending(name)) }

    /// The same name twice (another folder in the pack): the first one stays.
    private func add(_ name: String, _ data: Data, to found: inout [String: Data]) throws {
        if found[name] != nil { return }
        found[name] = data
        if found.count > Self.mostFiles || found.values.reduce(0, { $0 + $1.count }) > Self.mostBytes { throw Self.tooBig }
    }

    private func readZip(_ url: URL, into found: inout [String: Data]) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        if size > 2 * Self.mostBytes { throw Self.tooBig }
        guard let data = try? Data(contentsOf: url), let zip = ZipFile(data) else { throw Failed(why: "That isn't a folder or a .zip file.") }
        for item in zip.items where !item.name.hasSuffix("/") {
            // Only the file's own name counts, so nothing lands outside the pack's folder
            let name = SoundPackFiles.fileName(item.name)
            guard wanted(name) else { continue }
            if item.size > Self.mostPerFile { throw Self.tooBig }
            if let bytes = zip.read(item, most: Self.mostPerFile) { try add(name, bytes, to: &found) }
        }
    }

    /// The folder's own files, and one level of folders under it.
    private func readFolder(_ url: URL, into found: inout [String: Data], deep: Bool = true) throws {
        let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])) ?? []
        for f in inside.sorted(by: { $0.path < $1.path }) {
            let v = try? f.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if v?.isDirectory == true { if deep { try readFolder(f, into: &found, deep: false) }; continue }
            let name = SoundPackFiles.fileName(f.lastPathComponent)
            guard wanted(name) else { continue }
            if (v?.fileSize ?? 0) > Self.mostPerFile { throw Self.tooBig }
            if let bytes = try? Data(contentsOf: f) { try add(name, bytes, to: &found) }
        }
    }

    private func keep(_ found: [String: Data], title: String) throws -> Pack {
        let ini = found["settings.ini"].map { SoundPackFiles.parseIni(String(decoding: $0, as: UTF8.self)) }
        let sounds = found.filter { $0.key != "settings.ini" }
        if sounds.isEmpty { throw Failed(why: "No sound files were found there.") }
        // Kinds of sound this phone can't play (some .ogg files) are left out, so their events fall back
        let playable = sounds.filter { (try? AVAudioPlayer(data: $0.value)) != nil }
        if playable.isEmpty { throw Failed(why: "This phone can't play the pack's sounds.") }
        let matched = SoundPackFiles.match(Set(playable.keys), ini)
        if matched.isEmpty { throw Failed(why: "None of the files is named after an event, and there's no settings.ini.") }
        var files = [String: String]()
        for (e, f) in matched { files[e.rawValue] = f }
        let made = Pack(name: ini?.name ?? title, files: files)
        do {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for name in Set(files.values) { try playable[name]?.write(to: directory.appendingPathComponent(name)) }
            try JSONEncoder().encode(made).write(to: directory.appendingPathComponent("pack.json"))
        } catch {
            remove()
            throw Failed(why: "The pack couldn't be saved.")
        }
        pack = made
        return made
    }
}
