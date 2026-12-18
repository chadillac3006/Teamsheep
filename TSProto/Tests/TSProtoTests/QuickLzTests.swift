import XCTest
@testable import TSProto

/// Compressed commands (the server packs long ones): packed here as QuickLZ level 1 does, then unpacked.
final class QuickLzTests: XCTestCase {
    func testChannelListRoundTrip() throws {
        // Long lists repeat themselves: most of it becomes references back
        let text = (1...60).map { "cid=\($0) cpid=0 channel_order=\($0 - 1) channel_name=Room\\s\($0) channel_flag_permanent=1" }.joined(separator: "|")
        let cmd = "channellist \(text)"
        let packed = pack(Array(cmd.utf8))
        XCTAssertLessThan(packed.count, cmd.utf8.count / 2, "packed \(packed.count) of \(cmd.utf8.count)")
        XCTAssertEqual(packed[0] & 0x01, 1) // compressed
        XCTAssertEqual(packed[0] & 0x02, 0x02) // long header (over 255 bytes)
        let back = try QuickLz.decompress(packed)
        XCTAssertEqual(String(decoding: back, as: UTF8.self), cmd)
        XCTAssertEqual(try Commands.parse(String(decoding: back, as: UTF8.self)).groups.count, 60)
    }

    func testShapes() throws {
        var random = SplitMix64(state: 7)
        var noise = Bytes()
        for _ in 0..<2000 { noise.append(UInt8(truncatingIfNeeded: random.next())) }
        let abcd = Array("abcd".utf8)
        var few = Bytes()
        for _ in 0..<700 { few.append(abcd[Int(random.next() % 4)]) }
        let inputs: [Bytes] = [
            Array(String(repeating: "a", count: 600).utf8), // overlapping copies, the long (3-byte) length
            Array(String(repeating: "abc", count: 5).utf8), // a short one, with the short header
            Array("notifycliententerview clid=5 client_nickname=Alex".utf8),
            Array(String(decoding: noise, as: UTF8.self).utf8), // little to repeat
            few, // many short matches
            Array("short".utf8),
        ]
        for raw in inputs {
            XCTAssertEqual(try QuickLz.decompress(pack(raw)), raw, "input of \(raw.count) bytes")
        }
    }

    // ====== A QuickLZ level 1 packer, keeping the same table of earlier positions as the unpacker ======

    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func pack(_ input: Bytes) -> Bytes {
        let size = input.count
        var table = [Int](repeating: 0, count: 4096)
        var tokens = [(isReference: Bool, bytes: Bytes)]()
        var pos = 0
        var nextHashed = 0
        func u8(_ i: Int) -> Int { Int(input[i]) }
        func read24(_ i: Int) -> Int { u8(i) | (u8(i + 1) << 8) | (u8(i + 2) << 16) }
        func hash(_ v: Int) -> Int { ((v >> 12) ^ v) & 0xfff }
        func hashUpTo(_ end: Int) {
            var i = nextHashed
            while i < end {
                table[hash(read24(i))] = i
                i += 1
            }
        }
        while pos < size {
            if pos < max(size, 10) - 10 && pos + 3 <= size {
                let h = hash(read24(pos))
                let from = table[h]
                if from < pos && (0..<3).allSatisfy({ input[from + $0] == input[pos + $0] }) {
                    var len = 3
                    while len < 255 && pos + len < size && input[from + len] == input[pos + len] { len += 1 }
                    if len <= 17 {
                        tokens.append((true, [UInt8((len - 2) | ((h & 0x0f) << 4)), UInt8(h >> 4)]))
                    } else {
                        tokens.append((true, [UInt8((h & 0x0f) << 4), UInt8(h >> 4), UInt8(len)]))
                    }
                    hashUpTo(pos + 1)
                    nextHashed = pos + len
                    pos += len
                    continue
                }
            }
            tokens.append((false, [input[pos]]))
            pos += 1
            let end = max(pos - 2, 0)
            if nextHashed < end { hashUpTo(end) }
            nextHashed = max(nextHashed, end)
        }
        // Each control word flags the next 31 tokens (lowest bit first) under a top bit that marks its end
        var body = Bytes()
        var index = 0
        while index < tokens.count {
            let group = Array(tokens[index..<min(index + 31, tokens.count)])
            index += 31
            var control: UInt32 = 1 << 31
            for (i, t) in group.enumerated() where t.isReference { control |= 1 << UInt32(i) }
            for k in 0..<4 { body.append(UInt8(truncatingIfNeeded: control >> UInt32(8 * k))) }
            for t in group { body += t.bytes }
        }
        let long = size > 255 || body.count + 3 > 255
        if long {
            return [0x07] + le32(body.count + 9) + le32(size) + body
        }
        return [0x05, UInt8(body.count + 3), UInt8(size)] + body
    }

    private func le32(_ v: Int) -> Bytes {
        (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }
    }
}
