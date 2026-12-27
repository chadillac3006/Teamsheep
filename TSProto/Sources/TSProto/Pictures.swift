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
