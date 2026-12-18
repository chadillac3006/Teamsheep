import Foundation

/// QuickLZ level 1 decompression: the server compresses large commands (long channel and client lists).
public enum QuickLz {
    private static let tableSize = 4096
    private static let maxSize = 1024 * 1024

    // Reads are checked: the data comes from the network, and a short one must be an error, not a crash.
    private static func u8(_ b: Bytes, _ i: Int) throws -> Int {
        guard i >= 0 && i < b.count else { throw TSProtoError("QuickLZ data ends early") }
        return Int(b[i])
    }

    private static func le32(_ b: Bytes, _ i: Int) throws -> Int {
        try u8(b, i) | (u8(b, i + 1) << 8) | (u8(b, i + 2) << 16) | (u8(b, i + 3) << 24)
    }

    private static func read24(_ b: Bytes, _ i: Int) throws -> Int {
        try u8(b, i) | (u8(b, i + 1) << 8) | (u8(b, i + 2) << 16)
    }

    private static func hash(_ v: Int) -> Int { ((v >> 12) ^ v) & 0xfff }

    public static func decompressedSize(_ data: Bytes) throws -> Int {
        try (u8(data, 0) & 0x02 != 0) ? le32(data, 5) : u8(data, 2)
    }

    public static func decompress(_ data: Bytes) throws -> Bytes {
        let flags = try u8(data, 0)
        let level = (flags >> 2) & 0x03
        guard level == 1 else { throw TSProtoError("QuickLZ level \(level) not supported") }
        let headerLen = flags & 0x02 != 0 ? 9 : 3
        let size = try decompressedSize(data)
        guard size >= 0 && size <= maxSize else { throw TSProtoError("Decompressed size \(size) exceeds max") }
        var dest = Bytes(repeating: 0, count: size)

        if flags & 0x01 == 0 {
            guard data.count >= headerLen + size else { throw TSProtoError("QuickLZ data ends early") }
            return Array(data[headerLen..<(headerLen + size)])
        }

        var table = [Int](repeating: 0, count: tableSize)
        var control = 1 // 32 bits of flags, with a 1 above them marking where they end
        var src = headerLen
        var dst = 0
        var nextHashed = 0

        // Remembers where each 3-byte run in [from, end) of the output starts (what back-references point to)
        func hashRuns(from start: Int, to end: Int) throws {
            guard start < end else { return }
            var nxt = try read24(dest, start)
            table[hash(nxt)] = start
            var i = start + 1
            while i < end {
                let b = try u8(dest, i + 2)
                nxt = (nxt >> 8) | (b << 16)
                table[hash(nxt)] = i
                i += 1
            }
        }

        while true {
            if control == 1 {
                control = try le32(data, src) & 0xffff_ffff
                src += 4
            }
            if control & 1 != 0 {
                // A back-reference to earlier output
                control >>= 1
                let next = try u8(data, src)
                src += 1
                let second = try u8(data, src)
                src += 1
                let hashIdx = (next >> 4) | (second << 4)
                var matchLen = next & 0x0f
                if matchLen != 0 {
                    matchLen += 2
                } else {
                    matchLen = try u8(data, src)
                    src += 1
                }
                let offset = table[hashIdx]
                guard dst + matchLen <= size else { throw TSProtoError("QuickLZ reference past the end") }
                for i in 0..<matchLen { dest[dst + i] = dest[offset + i] } // may overlap: byte by byte
                dst += matchLen

                let end = dst + 1 - matchLen
                try hashRuns(from: nextHashed, to: end)
                nextHashed = dst
            } else if dst >= max(size, 10) - 10 {
                // The last bytes are always literals
                while dst < size {
                    if control == 1 { src += 4 }
                    control >>= 1
                    dest[dst] = UInt8(try u8(data, src))
                    dst += 1
                    src += 1
                }
                break
            } else {
                dest[dst] = UInt8(try u8(data, src))
                dst += 1
                src += 1
                control >>= 1
                let end = max(dst - 2, 0)
                try hashRuns(from: nextHashed, to: end)
                nextHashed = max(nextHashed, end)
            }
        }
        return dest
    }
}
