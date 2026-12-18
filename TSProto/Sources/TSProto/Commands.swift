import Foundation

/**
 A TeamSpeak command: `name key=value key=value|key=value ...`. The parts between `|` are [groups]
 (one per channel or client in a list); [params] is the first one.
 */
public struct Command {
    public let name: String
    public let groups: [[String: String]]

    public init(name: String, groups: [[String: String]]) {
        self.name = name
        self.groups = groups
    }

    public var params: [String: String] { groups.first ?? [:] }
    public subscript(key: String) -> String? { params[key] }
}

public enum Commands {
    // Characters are handled as Unicode scalars: Swift would treat "\r\n" as one character.
    private static let escapes: [Unicode.Scalar: String] = [
        "\\": "\\\\", "/": "\\/", " ": "\\s", "|": "\\p",
        "\u{0c}": "\\f", "\n": "\\n", "\r": "\\r", "\t": "\\t", "\u{0b}": "\\v",
    ]
    private static let unescapes: [Unicode.Scalar: Unicode.Scalar] = [
        "\\": "\\", "/": "/", "s": " ", "p": "|",
        "f": "\u{0c}", "n": "\n", "r": "\r", "t": "\t", "v": "\u{0b}",
    ]

    public static func escape(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for ch in s.unicodeScalars {
            if let e = escapes[ch] { out.append(contentsOf: e.unicodeScalars) } else { out.append(ch) }
        }
        return String(out)
    }

    public static func unescape(_ s: String) throws -> String {
        var out = String.UnicodeScalarView()
        var it = s.unicodeScalars.makeIterator()
        while let ch = it.next() {
            if ch == "\\" {
                guard let code = it.next() else { throw TSProtoError("Invalid escape sequence") }
                guard let real = unescapes[code] else { throw TSProtoError("Unknown escape: \\\(code)") }
                out.append(real)
            } else {
                out.append(ch)
            }
        }
        return String(out)
    }

    private static func isNil(_ v: Any) -> Bool {
        let m = Mirror(reflecting: v)
        return m.displayStyle == .optional && m.children.isEmpty
    }

    /// Builds a command; nil values are left out, booleans become 1/0.
    public static func build(_ name: String, _ params: [(String, Any?)]) -> String {
        var out = escape(name)
        for (k, value) in params {
            guard let v = value, !isNil(v) else { continue }
            let text: String
            if let b = v as? Bool { text = b ? "1" : "0" } else { text = "\(v)" }
            out += " \(k)=\(escape(text))"
        }
        return out
    }

    public static func build(_ name: String, _ params: (String, Any?)...) -> String { build(name, params) }

    public static func parse(_ raw: String) throws -> Command {
        let parts = raw.components(separatedBy: "|")
        let first = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: " ")
        let name = try unescape(first[0])
        var groups = [[String: String]]()
        groups.append(try parseTokens(Array(first.dropFirst())))
        for g in 1..<max(1, parts.count) {
            groups.append(try parseTokens(parts[g].trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: " ")))
        }
        return Command(name: name, groups: groups)
    }

    private static func parseTokens(_ tokens: [String]) throws -> [String: String] {
        var m = [String: String]()
        for t in tokens {
            if t.isEmpty { continue }
            if let eq = t.firstIndex(of: "=") {
                m[String(t[..<eq])] = try unescape(String(t[t.index(after: eq)...]))
            } else {
                m[t] = ""
            }
        }
        return m
    }
}
