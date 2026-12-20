import Foundation

/**
 Keeps the debug log free of what identifies anyone, by removing it (not hiding or hashing it: nothing of it is left).

 A log line marks its private parts (server, person, channel, folder, message, text). The debug log gets
 them as running numbers, "[server 1]", "[person 3]", which only say that two lines mean the same one; which real
 value a number stands for is kept in memory only (`Redactor`), never written, and starts over with each run. A
 person's own words (message) go altogether. Then a pattern net (`scrub`) takes out anything with a recognisable
 shape that a line didn't mark: addresses, host names, email addresses, links, keys.
 */
public enum LogPrivacy {
    // Private-use characters that frame a marked part (the same ones PocketTS uses)
    private static let start = "\u{E000}"
    private static let sep = "\u{E001}"
    private static let end = "\u{E002}"

    public enum Kind: Int, CaseIterable {
        case server, person, channel, folder, message, text

        var label: String {
            switch self {
            case .server: return "server"
            case .person: return "person"
            case .channel: return "channel"
            case .folder: return "folder"
            case .message: return "message"
            case .text: return ""
            }
        }
    }

    private static func describe(_ value: Any?) -> String {
        guard let v = value else { return "" }
        return "\(v)"
    }

    private static func mark(_ kind: Kind, _ value: Any?) -> String { "\(start)\(kind.rawValue)\(sep)\(describe(value))\(end)" }

    /// A server: its address, host name or nickname.
    public static func server(_ value: Any?) -> String { mark(.server, value) }
    /// Someone's nickname (or another identifying name, such as a device's).
    public static func person(_ value: Any?) -> String { mark(.person, value) }
    public static func channel(_ value: Any?) -> String { mark(.channel, value) }
    /// A path or file name in a channel's files or the server's.
    public static func folder(_ value: Any?) -> String { mark(.folder, value) }
    /// Someone's own words (a kick reason, say): never in the debug log.
    public static func message(_ value: Any?) -> String { mark(.message, value) }
    /// Text from elsewhere (an error, a server's answer) that may hold an address: kept, through the pattern net.
    public static func text(_ value: Any?) -> String { mark(.text, value) }

    private static let marked = Rx.make("\(start)([0-9])\(sep)([^\(end)]*)\(end)")

    /// The line as it was: the marked parts as they are.
    public static func plain(_ line: String) -> String {
        Rx.replace(marked, in: line) { _, g in g[2] }
    }

    /// Running numbers per kind, for one run of the app: the same value keeps its number.
    public final class Redactor {
        private struct Key: Hashable {
            let kind: Kind
            let value: String
        }

        private let lock = NSLock()
        private var numbers = [Key: Int]()
        private var counts = [Kind: Int]()

        public init() {}

        /// The line for the debug log: marked parts as numbers (or gone), then `scrub` over all of it.
        public func redact(_ line: String) -> String {
            lock.lock()
            defer { lock.unlock() }
            let replaced = Rx.replace(LogPrivacy.marked, in: line) { _, g in
                let kind = Kind(rawValue: Int(g[1]) ?? Kind.text.rawValue) ?? .text
                let value = g[2]
                switch kind {
                case .text:
                    return value
                case .message:
                    return value.isEmpty ? "" : "[message]"
                default:
                    if value.isEmpty { return "[\(kind.label)]" }
                    let key = Key(kind: kind, value: value.lowercased())
                    let n: Int
                    if let existing = numbers[key] {
                        n = existing
                    } else {
                        n = (counts[kind] ?? 0) + 1
                        counts[kind] = n
                        numbers[key] = n
                    }
                    return "[\(kind.label) \(n)]"
                }
            }
            return LogPrivacy.scrub(replaced)
        }
    }

    // Java's \w and \d are ASCII only; ICU's are Unicode, so the classes are spelled out to behave the same.
    private static let w = "A-Za-z0-9_"

    // A link: everything up to a space or a quote
    private static let link = Rx.make(#"\b(?:https?|ts3server|teamspeak|ts)://[^\s"'<>]+"#, [.caseInsensitive])
    private static let email = Rx.make("[\(w).+-]+@[\(w)-]+(?:\\.[\(w)-]+)+")
    private static let ipv4 = Rx.make("(?<![\(w).])(?:[0-9]{1,3}\\.){3}[0-9]{1,3}(?![\(w).])")
    // Hex groups with colons, standing alone; whether it's really an address (not a time) is checked after
    private static let ipv6 = Rx.make("(?<![\(w):.])[0-9a-f]{0,4}(?::[0-9a-f]{0,4}){2,7}(?![\(w):.])", [.caseInsensitive])
    // Lower-case dotted names ending in letters, as host names are written; names that start like Java packages or
    // Android's codecs (stack traces, "c2.exynos.h264.encoder") are code, not hosts
    private static let host = Rx.make(
        "(?<![\(w).-])[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*\\.[a-z]{2,24}(?![\(w)-])(?!\\.[\(w)])"
    )
    private static let code: Set<String> = ["java", "javax", "jdk", "sun", "kotlin", "kotlinx", "android", "androidx", "dalvik", "libcore", "io", "org", "com", "c2", "omx"]
    // Keys, identities, long ids: a long run of base64 or hex
    private static let key = Rx.make("(?<![\(w)+/=-])[A-Za-z0-9+/=_-]{32,}(?![\(w)+/=-])")

    /// Takes out what has a recognisable shape: links, email addresses, IP addresses, host names, keys.
    public static func scrub(_ text: String) -> String {
        var s = Rx.replace(link, in: text, with: "[link]")
        s = Rx.replace(email, in: s, with: "[email]")
        s = Rx.replace(ipv4, in: s, with: "[address]")
        s = Rx.replace(ipv6, in: s) { whole, _ in
            // "::" or six and more groups: an address; "14:30:27" is a time
            if whole.contains("::") || whole.filter({ $0 == ":" }).count >= 5 { return "[address]" }
            return whole
        }
        s = Rx.replace(host, in: s) { whole, _ in
            let first = whole.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return code.contains(first) ? whole : "[host]"
        }
        s = Rx.replace(key, in: s, with: "[key]")
        return s
    }
}
