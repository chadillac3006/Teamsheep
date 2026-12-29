import XCTest
@testable import TSProto

/// Checks against published values and hand-made cases (ported from PocketTS's BasicsTest).
final class BasicsTests: XCTestCase {
    private func hex(_ s: String) -> Bytes { Hex.decode(s) }

    func testEaxPublishedVectors() {
        // From the EAX paper (Bellare, Rogaway, Wagner), with the full 16-byte tag
        let sealed = Crypto.eaxEncrypt(
            key: hex("91945d3f4dcbee0bf45ef52255f095a4"), nonce: hex("becaf043b0a23d843194ba972c66debd"),
            header: hex("fa3bfd4806eb53fa"), plain: hex("f7fb"), macLen: 16
        )
        XCTAssertEqual(sealed.ciphertext, hex("19dd"))
        XCTAssertEqual(sealed.mac, hex("5c4c9331049d0bdab0277408f67967e5"))

        let empty = Crypto.eaxEncrypt(
            key: hex("233952dee4d5ed5f9b9c6d6ff80ff478"), nonce: hex("62ec67f9c3a4a407fcb2a8c49031a8b3"),
            header: hex("6bfb914fd07eae6b"), plain: [], macLen: 16
        )
        XCTAssertEqual(empty.mac, hex("e037830e8389f27b025a2d6527e79d01"))
    }

    func testEd25519BasePoint() throws {
        var one = Bytes(repeating: 0, count: 32)
        one[0] = 1
        XCTAssertEqual(try Ed25519.scalarMulBase(one), hex("5866666666666666666666666666666666666666666666666666666666666666"))
        var two = Bytes(repeating: 0, count: 32)
        two[0] = 2
        let b = Ed25519.encode(Ed25519.base)
        XCTAssertEqual(try Ed25519.add(b, b), try Ed25519.scalarMulBase(two))
        // Against plain adding, for numbers of every size
        var sum = b
        for n in 2...40 {
            sum = try Ed25519.add(sum, b)
            var k = Bytes(repeating: 0, count: 32)
            k[0] = UInt8(n)
            XCTAssertEqual(try Ed25519.scalarMulBase(k), sum, "\(n)")
        }
        // (a times b) times base is a times (b times base), for big numbers: both sides of a key agreement
        for _ in 0..<8 {
            let one = try License.temporaryKey(), other = try License.temporaryKey()
            XCTAssertEqual(try Ed25519.scalarMul(one.privateKey, other.publicKey), try Ed25519.scalarMul(other.privateKey, one.publicKey))
        }
    }

    func testCommandEscaping() throws {
        let text = "a b|c/d\\e\tf\ng"
        XCTAssertEqual(Commands.escape(text), "a\\sb\\pc\\/d\\\\e\\tf\\ng")
        XCTAssertEqual(try Commands.unescape(Commands.escape(text)), text)
        // Windows line ends are two characters to the protocol (Swift would count one)
        XCTAssertEqual(Commands.escape("a\r\nb"), "a\\r\\nb")
        XCTAssertThrowsError(try Commands.unescape("bad\\"))
        XCTAssertThrowsError(try Commands.unescape("bad\\q"))
    }

    func testCommandLists() throws {
        let c = try Commands.parse("notifycliententerview ctid=5 clid=1 client_nickname=A|clid=2 client_nickname=B\\sC")
        XCTAssertEqual(c.name, "notifycliententerview")
        XCTAssertEqual(c.groups.count, 2)
        XCTAssertEqual(c["ctid"], "5")
        XCTAssertEqual(c.groups[1]["client_nickname"], "B C")
        XCTAssertNil(c.groups[1]["ctid"])
    }

    func testBuildLeavesOutNilAndWritesBooleans() {
        let nothing: Int? = nil
        XCTAssertEqual(Commands.build("x", ("a", 1), ("b", true), ("c", false), ("d", nothing), ("e", "f g")), "x a=1 b=1 c=0 e=f\\sg")
    }

    func testQuickLzUncompressed() throws {
        // Flag 0x04 = level 1, not compressed; short header: flags, compressed size, size
        let payload = Array("channellist cid=1".utf8)
        let packed: Bytes = [0x04, UInt8(payload.count + 3), UInt8(payload.count)] + payload
        XCTAssertEqual(try QuickLz.decompress(packed), payload)
    }

    func testQuickLzRejectsShortData() {
        XCTAssertThrowsError(try QuickLz.decompress([]))
        XCTAssertThrowsError(try QuickLz.decompress([0x05, 0x10]))
        XCTAssertThrowsError(try QuickLz.decompress([0x05, 0x10, 0x40, 0x00]))
    }

    func testIdentityRoundTrip() throws {
        let id = try Identity.generate(securityLevel: 8)
        XCTAssertGreaterThanOrEqual(id.securityLevel, 8)
        let back = try Identity.import(id.export())
        XCTAssertEqual(back.uid, id.uid)
        XCTAssertEqual(back.keyOffset, id.keyOffset)
        XCTAssertEqual(back.privateScalar, id.privateScalar)
    }

    func testIdentityImportForms() throws {
        let id = try Identity.generate(securityLevel: 0)
        let exported = id.export()
        // A TeamSpeak app's .ini export (Windows line ends, a byte order mark, other fields around it)
        let ini = "\u{FEFF}[Identity]\r\nid=Main\r\nidentity=\"\(exported)\"\r\nnickname=Jamie\r\nphonetic_nickname=\r\n"
        let forms = [exported, "  \(exported)\n", "\"\(exported)\"", ini, ini.replacingOccurrences(of: "\r\n", with: "\n"), "IDENTITY = \(exported)"]
        for form in forms {
            let back = try Identity.import(form)
            XCTAssertEqual(back.uid, id.uid, form)
            XCTAssertEqual(back.keyOffset, id.keyOffset, form)
        }
        // Our own .ini file opens again (as it does in TeamSpeak apps)
        let own = id.exportIni(name: "Teamsheep", nickname: "Jamie \"J\"\nnext")
        XCTAssertEqual(try Identity.import(own).uid, id.uid)
        XCTAssertTrue(own.hasPrefix("[Identity]\r\nid=Teamsheep\r\n"), own)
        XCTAssertTrue(own.contains("nickname=Jamie  J  next\r\n"), own)
        for bad in ["", "[Identity]\nid=Main\nnickname=Jamie\n", "hello", "\"\"", "identity=\"\""] {
            XCTAssertThrowsError(try Identity.import(bad), bad)
        }
    }

    func testImportRejectsGarbageWithoutCrashing() {
        for bad in ["5Vaaaa", "5V" + String(repeating: "A", count: 40), "99999999999999999999999V" + String(repeating: "A", count: 40)] {
            XCTAssertThrowsError(try Identity.import(bad), bad)
        }
    }
}
