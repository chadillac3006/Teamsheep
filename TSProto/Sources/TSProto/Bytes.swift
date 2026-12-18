import Foundation

public typealias Bytes = [UInt8]

/// What the protocol code throws when data is malformed or a request can't be made.
public struct TSProtoError: Error, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

enum Hex {
    static func decode(_ s: String) -> Bytes {
        let chars = Array(s.utf8)
        var out = Bytes()
        out.reserveCapacity(chars.count / 2)
        var i = 0
        while i + 1 < chars.count {
            out.append(nibble(chars[i]) << 4 | nibble(chars[i + 1]))
            i += 2
        }
        return out
    }

    private static func nibble(_ c: UInt8) -> UInt8 {
        switch c {
        case 48...57: return c - 48
        case 97...102: return c - 87
        case 65...70: return c - 55
        default: return 0
        }
    }

    static func encode(_ b: Bytes) -> String {
        b.map { String(format: "%02x", $0) }.joined()
    }
}

enum B64 {
    static func encode(_ b: Bytes) -> String { Data(b).base64EncodedString() }

    /// Like Java's basic decoder: the padding is optional.
    static func decode(_ s: String) -> Bytes? {
        var t = s
        while t.utf8.count % 4 != 0 { t += "=" }
        guard let d = Data(base64Encoded: t) else { return nil }
        return Bytes(d)
    }
}

func stripLeadingZeros(_ b: Bytes) -> Bytes {
    Array(b.drop(while: { $0 == 0 }))
}

/// [b] cut or zero-padded to [n] bytes (as Kotlin's copyOf).
func resized(_ b: Bytes, _ n: Int) -> Bytes {
    if b.count >= n { return Array(b[0..<n]) }
    return b + Bytes(repeating: 0, count: n - b.count)
}
