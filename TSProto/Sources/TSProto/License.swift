import Foundation

/// The server's license chain (newer handshake): it yields the server key the connection's secret is agreed with.
public enum License {
    private static let rootKey: Bytes = [
        0xcd, 0x0d, 0xe2, 0xae, 0xd4, 0x63, 0x45, 0x50, 0x9a, 0x7e, 0x3c, 0xfd,
        0x8f, 0x68, 0xb3, 0xdc, 0x75, 0x55, 0xb2, 0x9d, 0xcc, 0xec, 0x73, 0xcd,
        0x18, 0x75, 0x0f, 0x99, 0x38, 0x12, 0x40, 0x8a,
    ]

    public struct Block {
        public let key: Bytes
        public let hash: Bytes
        public let type: Int
    }

    private static func u8(_ b: Bytes, _ i: Int) throws -> Int {
        guard i >= 0 && i < b.count else { throw TSProtoError("License too short") }
        return Int(b[i])
    }

    public static func parse(_ data: Bytes) throws -> [Block] {
        guard !data.isEmpty else { throw TSProtoError("License too short") }
        guard data[0] == 1 else { throw TSProtoError("Unsupported license version") }
        var blocks = [Block]()
        var pos = 1
        while pos < data.count {
            guard data.count - pos >= 42 else { throw TSProtoError("License block too short") }
            guard data[pos] == 0 else { throw TSProtoError("Wrong key kind \(data[pos])") }
            let key = Array(data[(pos + 1)..<(pos + 33)])
            let type = try u8(data, pos + 33)
            let extra: Int
            switch type {
            case 0: extra = try nullTerminator(data, pos + 46) + 5 // intermediate
            case 2: extra = try nullTerminator(data, pos + 47) + 6 // server
            case 8: // newer server
                var p = pos + 44
                let props = try u8(data, pos + 43)
                for _ in 0..<props { p += 1 + (try u8(data, p)) }
                extra = p - (pos + 42)
            case 32: extra = 0 // ephemeral
            default: throw TSProtoError("Invalid license block type \(type)")
            }
            let len = 42 + extra
            guard pos + len <= data.count else { throw TSProtoError("License block too short") }
            let hash = Array(Crypto.sha512(Array(data[(pos + 1)..<(pos + len)]))[0..<32])
            blocks.append(Block(key: key, hash: hash, type: type))
            pos += len
        }
        return blocks
    }

    private static func nullTerminator(_ data: Bytes, _ start: Int) throws -> Int {
        var i = start
        while i < data.count {
            if data[i] == 0 { return i - start }
            i += 1
        }
        throw TSProtoError("Non-null-terminated string in license")
    }

    public static func deriveKey(_ blocks: [Block]) throws -> Bytes {
        var parent = rootKey
        for b in blocks {
            var scalar = b.hash
            scalar[0] &= 0xf8
            scalar[31] = (scalar[31] & 0x3f) | 0x40
            parent = try Ed25519.add(try Ed25519.scalarMul(scalar, b.key), parent)
        }
        return parent
    }

    public static func sharedSecret(serverKey: Bytes, tempPrivate: Bytes) throws -> Bytes {
        var k = tempPrivate
        guard k.count == 32 else { throw TSProtoError("A private key is 32 bytes") }
        k[31] &= 0x7f
        return Crypto.sha512(try Ed25519.scalarMul(k, serverKey))
    }

    public struct TempKey {
        public let publicKey: Bytes
        public let privateKey: Bytes
    }

    public static func temporaryKey() throws -> TempKey {
        var generator = SystemRandomNumberGenerator()
        var priv = (0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }
        priv[0] &= 248
        priv[31] = (priv[31] & 127) | 64
        return TempKey(publicKey: try Ed25519.scalarMulBase(priv), privateKey: priv)
    }
}
