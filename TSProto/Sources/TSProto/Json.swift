import Foundation

/// A JSON value. Objects keep their keys in the order they were written (the signalling messages are small).
public enum JSON: Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSON])
    case object([(String, JSON)])

    public static func == (a: JSON, b: JSON) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case let (.bool(x), .bool(y)): return x == y
        case let (.int(x), .int(y)): return x == y
        case let (.double(x), .double(y)): return x == y
        case let (.string(x), .string(y)): return x == y
        case let (.array(x), .array(y)): return x == y
        case let (.object(x), .object(y)):
            return x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }

    /// The value of a key, if this is an object that has it.
    public subscript(key: String) -> JSON? {
        if case let .object(pairs) = self { return pairs.first(where: { $0.0 == key })?.1 }
        return nil
    }

    public var string: String? { if case let .string(s) = self { return s }; return nil }
    public var isObject: Bool { if case .object = self { return true }; return false }

    /// A whole number, if this is one.
    public var intValue: Int? {
        switch self {
        case let .int(i): return Int(exactly: i)
        case let .double(d): return Int(exactly: d.rounded(.towardZero))
        default: return nil
        }
    }

    /// As text: strings as they are, numbers and booleans as written (like Kotlin's toString on the value).
    public var text: String {
        switch self {
        case let .string(s): return s
        case .null: return "null"
        default: return Json.write(self)
        }
    }
}

/// A small JSON reader and writer, for the stream signalling messages (no library needed for that much).
public enum Json {
    public static func parse(_ s: String) throws -> JSON {
        var r = Reader(Array(s.utf16))
        let v = try r.value()
        r.ws()
        guard r.i == r.s.count else { throw TSProtoError("Trailing data in JSON") }
        return v
    }

    public static func write(_ v: JSON) -> String {
        var out = ""
        write(&out, v)
        return out
    }

    private static func write(_ out: inout String, _ v: JSON) {
        switch v {
        case .null: out += "null"
        case let .bool(b): out += b ? "true" : "false"
        case let .int(i): out += String(i)
        case let .double(d):
            if d == d.rounded(.down) && !d.isInfinite && abs(d) < 9.2e18 { out += String(Int64(d)) } else { out += "\(d)" }
        case let .string(s): writeString(&out, s)
        case let .object(pairs):
            out += "{"
            for (i, (k, value)) in pairs.enumerated() {
                if i > 0 { out += "," }
                writeString(&out, k)
                out += ":"
                write(&out, value)
            }
            out += "}"
        case let .array(items):
            out += "["
            for (i, x) in items.enumerated() {
                if i > 0 { out += "," }
                write(&out, x)
            }
            out += "]"
        }
    }

    private static func writeString(_ out: inout String, _ s: String) {
        var scalars = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            switch c {
            case "\"": scalars.append(contentsOf: "\\\"".unicodeScalars)
            case "\\": scalars.append(contentsOf: "\\\\".unicodeScalars)
            case "\n": scalars.append(contentsOf: "\\n".unicodeScalars)
            case "\r": scalars.append(contentsOf: "\\r".unicodeScalars)
            case "\t": scalars.append(contentsOf: "\\t".unicodeScalars)
            default:
                if c.value < 0x20 {
                    let h = String(c.value, radix: 16)
                    scalars.append(contentsOf: ("\\u" + String(repeating: "0", count: 4 - h.count) + h).unicodeScalars)
                } else {
                    scalars.append(c)
                }
            }
        }
        out += "\"" + String(scalars) + "\""
    }

    private struct Reader {
        let s: [UInt16]
        var i = 0
        init(_ s: [UInt16]) { self.s = s }

        private func u(_ c: Character) -> UInt16 { c.utf16.first! }
        private func bad(_ at: Int) -> TSProtoError { TSProtoError("Bad JSON at \(at)") }
        private func at(_ k: Int) throws -> UInt16 {
            guard k >= 0 && k < s.count else { throw TSProtoError("Unexpected end of JSON") }
            return s[k]
        }

        mutating func ws() {
            while i < s.count, s[i] == 0x20 || s[i] == 0x09 || s[i] == 0x0a || s[i] == 0x0d || s[i] == 0x0b || s[i] == 0x0c { i += 1 }
        }

        mutating func value() throws -> JSON {
            ws()
            let c = try at(i)
            switch c {
            case u("{"): return try obj()
            case u("["): return try arr()
            case u("\""): return .string(try str())
            case u("t"): try lit("true"); return .bool(true)
            case u("f"): try lit("false"); return .bool(false)
            case u("n"): try lit("null"); return .null
            default:
                if c == u("-") || (c >= 0x30 && c <= 0x39) { return try num() }
                throw bad(i)
            }
        }

        mutating func lit(_ word: String) throws {
            let w = Array(word.utf16)
            guard i + w.count <= s.count, Array(s[i..<i + w.count]) == w else { throw bad(i) }
            i += w.count
        }

        mutating func obj() throws -> JSON {
            var pairs = [(String, JSON)]()
            i += 1; ws()
            if try at(i) == u("}") { i += 1; return .object(pairs) }
            while true {
                ws()
                let k = try str()
                ws()
                guard try at(i) == u(":") else { throw bad(i) }
                i += 1
                let v = try value()
                // A key that comes again replaces the first one's value and keeps its place
                if let idx = pairs.firstIndex(where: { $0.0 == k }) { pairs[idx].1 = v } else { pairs.append((k, v)) }
                ws()
                let c = try at(i)
                i += 1
                if c == u("}") { return .object(pairs) }
                if c != u(",") { throw bad(i - 1) }
            }
        }

        mutating func arr() throws -> JSON {
            var items = [JSON]()
            i += 1; ws()
            if try at(i) == u("]") { i += 1; return .array(items) }
            while true {
                items.append(try value())
                ws()
                let c = try at(i)
                i += 1
                if c == u("]") { return .array(items) }
                if c != u(",") { throw bad(i - 1) }
            }
        }

        mutating func str() throws -> String {
            guard try at(i) == u("\"") else { throw bad(i) }
            var out = [UInt16]()
            i += 1
            while true {
                let c = try at(i)
                i += 1
                if c == u("\"") { return String(decoding: out, as: UTF16.self) }
                if c == u("\\") {
                    let e = try at(i)
                    i += 1
                    switch e {
                    case u("n"): out.append(0x0a)
                    case u("t"): out.append(0x09)
                    case u("r"): out.append(0x0d)
                    case u("b"): out.append(0x08)
                    case u("f"): out.append(0x0c)
                    case u("u"):
                        guard i + 4 <= s.count, let code = UInt16(String(decoding: s[i..<i + 4], as: UTF16.self), radix: 16) else { throw bad(i) }
                        out.append(code)
                        i += 4
                    default: out.append(e)
                    }
                } else {
                    out.append(c)
                }
            }
        }

        mutating func num() throws -> JSON {
            let start = i
            while i < s.count, s[i] == u("-") || s[i] == u("+") || s[i] == u(".") || s[i] == u("e") || s[i] == u("E") || (s[i] >= 0x30 && s[i] <= 0x39) { i += 1 }
            let t = String(decoding: s[start..<i], as: UTF16.self)
            if let n = Int64(t) { return .int(n) }
            guard let d = Double(t) else { throw bad(start) }
            return .double(d)
        }
    }
}
