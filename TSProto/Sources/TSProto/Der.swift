import Foundation

/// One item of a parsed DER sequence.
enum DerItem {
    /// A bit string's flag byte
    case flags(Int)
    /// An integer: unsigned, big-endian, without leading zeros
    case integer(Bytes)
}

/// Just enough DER for the key formats TeamSpeak uses.
enum Der {
    private static func length(_ len: Int) -> Bytes {
        if len < 0x80 { return [UInt8(len)] }
        if len < 0x100 { return [0x81, UInt8(len)] }
        return [0x82, UInt8(truncatingIfNeeded: len >> 8), UInt8(truncatingIfNeeded: len)]
    }

    /// An unsigned big-endian number as a DER integer: shortest form, with a leading 0 when the top bit is set.
    static func integer(_ unsigned: Bytes) -> Bytes {
        var b = stripLeadingZeros(unsigned)
        if b.isEmpty { b = [0] }
        if b[0] & 0x80 != 0 { b.insert(0, at: 0) }
        return [0x02] + length(b.count) + b
    }

    static func integer(_ value: Int) -> Bytes {
        var b = Bytes()
        var v = value
        while v > 0 { b.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
        return integer(b)
    }

    static func bitString(_ flags: Int) -> Bytes { [0x03, 0x02, 0x07, UInt8(flags)] }

    static func sequence(_ parts: [Bytes]) -> Bytes {
        let content = parts.reduce(Bytes()) { $0 + $1 }
        return [0x30] + length(content.count) + content
    }

    /// The items of a SEQUENCE: a bit string's flag byte as `.flags`, integers as `.integer`.
    static func parseSequence(_ data: Bytes) throws -> [DerItem] {
        var out = [DerItem]()
        guard let first = data.first, first == 0x30 else { throw TSProtoError("Expected SEQUENCE") }
        var pos = 1
        let (seqLen, n) = try readLength(data, pos)
        pos += n
        let end = pos + seqLen
        guard end <= data.count else { throw TSProtoError("DER ends early") }
        while pos < end {
            let tag = Int(data[pos])
            pos += 1
            let (len, ln) = try readLength(data, pos)
            pos += ln
            guard pos + len <= data.count else { throw TSProtoError("DER ends early") }
            switch tag {
            case 0x03:
                guard len >= 2 else { throw TSProtoError("Invalid bit string") }
                out.append(.flags(Int(data[pos + 1])))
            case 0x02:
                out.append(.integer(stripLeadingZeros(Array(data[pos..<(pos + len)]))))
            default:
                break
            }
            pos += len
        }
        return out
    }

    private static func readLength(_ data: Bytes, _ pos: Int) throws -> (Int, Int) {
        guard pos < data.count else { throw TSProtoError("DER ends early") }
        let first = Int(data[pos])
        if first < 0x80 { return (first, 1) }
        let count = first & 0x7f
        guard count <= 4, pos + 1 + count <= data.count else { throw TSProtoError("Invalid DER length") }
        var len = 0
        for i in 0..<count { len = (len << 8) | Int(data[pos + 1 + i]) }
        return (len, 1 + count)
    }
}
