import Foundation

/// Icons and avatars in the server's files, named as TeamSpeak and WebTS name them.
///
/// - Icons (channels, groups, people, the server) are "/icon_<id>" in the server's own files (channel 0). Ids under
///   1000 are TeamSpeak's built-in icons: no file exists, the app draws them.
/// - Avatars are "/avatar_<name>" there, the name being the identity's bytes written as letters a-p.
public enum Pictures {
    public static let builtinIconMax: Int64 = 999
    public static let iconMaxBytes: Int64 = 1024 * 1024
    public static let avatarMaxBytes: Int64 = 4 * 1024 * 1024

    public static func iconFileName(_ id: Int64) -> String? {
        id > builtinIconMax && id <= 0xffff_ffff ? "/icon_\(id)" : nil
    }

    private static func matches(_ pattern: String, _ s: String) -> Bool { Rx.first(Rx.make(pattern), in: s) != nil }

    static func letters(_ bytes: Bytes) -> String {
        var out = ""
        out.reserveCapacity(bytes.count * 2)
        for b in bytes {
            out.append(Character(UnicodeScalar(UInt8(97) + (b >> 4))))
            out.append(Character(UnicodeScalar(UInt8(97) + (b & 15))))
        }
        return out
    }

    /// The possible files of someone's avatar, best guess first (a name the server gave wins).
    public static func avatarFileNames(uid: String, serverName: String = "") -> [String] {
        var names = [String]()
        func add(_ n: String) { if !names.contains(n) { names.append(n) } }
        if matches("^[a-p]{32,128}$", serverName) { add("/avatar_\(serverName)") }
        if matches("^[A-Za-z0-9+/]{20,88}={0,2}$", uid), let raw = B64.decode(uid) {
            if raw.count >= 16 { add("/avatar_\(letters(raw))") }
            add("/avatar_\(letters(Crypto.sha256(Array(uid.utf8))))")
            if raw.count >= 16 { add("/avatar_\(letters(Crypto.sha256(raw)))") }
        }
        return names
    }

    public enum Kind: String { case jpg, png, gif, webp, svg, bmp, ico }

    /// What the bytes really are (never the name); SVG, BMP and ICO only where [extra] (icons and avatars).
    public static func kind(_ b: Bytes, extra: Bool = false) -> Kind? {
        func at(_ i: Int, _ bytes: [UInt8]) -> Bool { b.count >= i + bytes.count && Array(b[i..<(i + bytes.count)]) == bytes }
        func ascii(_ i: Int, _ s: String) -> Bool { at(i, Array(s.utf8)) }
        if at(0, [0xff, 0xd8, 0xff]) { return .jpg }
        if at(0, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { return .png }
        if ascii(0, "GIF87a") || ascii(0, "GIF89a") { return .gif }
        if ascii(0, "RIFF") && ascii(8, "WEBP") { return .webp }
        guard extra else { return nil }
        if ascii(0, "BM") && b.count > 26 { return .bmp }
        if at(0, [0, 0, 1, 0]) && b.count > 22 { return .ico }
        let head = String(decoding: b.prefix(4096), as: UTF8.self)
        if head.range(of: "<svg[\\s>]", options: [.regularExpression, .caseInsensitive]) != nil { return .svg }
        return nil
    }
}

extension Pictures {
    /// Where a profile picture is uploaded to (the server's own files).
    public static let avatarUploadName = "/avatar"
}

// MARK: Pictures in a channel's files, shown in the chat

extension Pictures {
    public static let pictureMaxBytes: Int64 = 16 * 1024 * 1024
    public static let pictureUploadMaxBytes: Int64 = 15 * 1024 * 1024
    public static let pictureFolder = "/Teamsheep" // where pictures sent from the app go in a channel's files

    /// A picture in a channel's files.
    public struct ChannelPicture: Equatable {
        public let cid: Int
        public let folder: String
        public let name: String
        public var path: String { (folder.hasSuffix("/") ? String(folder.dropLast()) : folder) + "/" + name }
    }

    private static let img = Rx.make(#"\[img\]\s*ts3image://([^\[\]?]+)\?([^\[\]]*)\s*\[/img\]"#, [.caseInsensitive])

    private static func decode(_ s: String) -> String { s.removingPercentEncoding ?? s }

    private static func validName(_ n: String) -> Bool {
        !n.isEmpty && n.count <= 150 && !n.contains("/") && !n.contains("\\") && n != "." && n != ".."
            && !n.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    private static func validFolder(_ f: String) -> Bool {
        f.count <= 200 && f.hasPrefix("/") && !f.contains("\\") && !f.split(separator: "/").contains { $0 == "." || $0 == ".." }
            && !f.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    /// The channel pictures in a message, and the message's text without them.
    public static func channelPictures(_ msg: String) -> (pictures: [ChannelPicture], text: String) {
        var found = [ChannelPicture]()
        let rest = Rx.replace(img, in: msg) { whole, g in
            let name = decode(g[1].trimmingCharacters(in: .whitespaces))
            var q = [String: String]()
            for kv in g[2].split(separator: "&") {
                let p = kv.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if p.count == 2 { q[String(p[0])] = decode(String(p[1])) }
            }
            let folder = (q["path"] ?? "").isEmpty ? "/" : q["path"]!
            if let cid = Int(q["channel"] ?? ""), cid > 0, validName(name), validFolder(folder) {
                found.append(ChannelPicture(cid: cid, folder: folder, name: name))
                return ""
            }
            return whole
        }
        return (found, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The chat line the TeamSpeak app shows as the picture.
    public static func pictureMessage(name: String, cid: Int, folder: String = pictureFolder) -> String {
        "[img]ts3image://\(name)?channel=\(cid)&path=\(folder)[/img]"
    }

    /// A new picture's file name: the local time and a random part, e.g. 2026-10-12_18-35-01_a7k3f9.jpg.
    public static func pictureName(ext: String, random: String, now: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let r = random.filter { $0.isLetter || $0.isNumber }.lowercased()
        return "\(f.string(from: now))_\(r).\(ext)"
    }
}
