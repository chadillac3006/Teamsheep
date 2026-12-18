import Foundation
import CryptoKit
import CommonCrypto

/// The packet encryption: AES-128 in EAX mode, and the hashes and constants around it.
public enum Crypto {
    public static let macLen = 8
    static let blockSize = 16
    static let zeroBlock = Bytes(repeating: 0, count: 16)

    public static let initMac: Bytes = Array("TS3INIT1".utf8)

    // The key and nonce used until the connection's own ones are agreed ("c:\windows\system\firewall32.cpl").
    public static let dummyKey: Bytes = Array("c:\\windows\\syste".utf8)
    public static let dummyNonce: Bytes = Array("m\\firewall32.cpl".utf8)

    public static let initVersion: Int64 = 1566914096 // 3.5.0 [Stable]

    public static func sha1(_ data: Bytes) -> Bytes { Array(Insecure.SHA1.hash(data: data)) }
    public static func sha256(_ data: Bytes) -> Bytes { Array(SHA256.hash(data: data)) }
    public static func sha512(_ data: Bytes) -> Bytes { Array(SHA512.hash(data: data)) }

    /// How passwords are sent: base64 of their SHA-1.
    public static func hashPassword(_ password: String) -> String {
        password.isEmpty ? "" : B64.encode(sha1(Array(password.utf8)))
    }

    /// One AES-128 block, encrypted (the building block of everything below).
    static func aesBlock(_ key: Bytes, _ block: Bytes) -> Bytes {
        precondition(key.count == 16 && block.count == 16, "AES-128 takes a 16-byte key and block")
        var out = Bytes(repeating: 0, count: 16)
        var moved = 0
        let capacity = 16
        let status = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
            key, 16, nil, block, 16, &out, capacity, &moved
        )
        precondition(status == CCCryptorStatus(kCCSuccess), "AES failed")
        return out
    }

    /// AES in counter mode, the 16-byte counter counting up as one big-endian number.
    static func ctr(_ key: Bytes, _ iv: Bytes, _ data: Bytes) -> Bytes {
        if data.isEmpty { return [] }
        var counter = iv
        var out = data
        var offset = 0
        while offset < data.count {
            let stream = aesBlock(key, counter)
            let n = min(blockSize, data.count - offset)
            for i in 0..<n { out[offset + i] ^= stream[i] }
            offset += n
            var i = blockSize - 1
            while i >= 0 {
                counter[i] = counter[i] &+ 1
                if counter[i] != 0 { break }
                i -= 1
            }
        }
        return out
    }

    private static func doubleBlock(_ b: Bytes) -> Bytes {
        var out = Bytes(repeating: 0, count: blockSize)
        var carry: UInt8 = 0
        var i = blockSize - 1
        while i >= 0 {
            let v = b[i]
            out[i] = (v << 1) | carry
            carry = (v >> 7) & 1
            i -= 1
        }
        if carry != 0 { out[blockSize - 1] ^= 0x87 }
        return out
    }

    /// AES-CMAC (OMAC1).
    public static func cmac(key: Bytes, data: Bytes) -> Bytes {
        let l = aesBlock(key, zeroBlock)
        let k1 = doubleBlock(l)
        let k2 = doubleBlock(k1)
        let n = data.count
        let blocks = n == 0 ? 1 : (n + blockSize - 1) / blockSize
        let lastComplete = n > 0 && n % blockSize == 0

        var x = Bytes(repeating: 0, count: blockSize)
        for i in 0..<(blocks - 1) {
            x = aesBlock(key, xor(x, Array(data[(i * blockSize)..<((i + 1) * blockSize)])))
        }
        let rest = Array(data[((blocks - 1) * blockSize)..<n])
        let last: Bytes
        if lastComplete {
            last = xor(rest, k1)
        } else {
            var padded = Bytes(repeating: 0, count: blockSize)
            for (i, b) in rest.enumerated() { padded[i] = b }
            padded[rest.count] = 0x80
            last = xor(padded, k2)
        }
        return aesBlock(key, xor(x, last))
    }

    private static func omac(_ key: Bytes, _ tag: Int, _ data: Bytes) -> Bytes {
        var input = Bytes(repeating: 0, count: blockSize)
        input[blockSize - 1] = UInt8(truncatingIfNeeded: tag)
        input += data
        return cmac(key: key, data: input)
    }

    public struct Sealed {
        public let ciphertext: Bytes
        public let mac: Bytes
    }

    public static func eaxEncrypt(key: Bytes, nonce: Bytes, header: Bytes, plain: Bytes, macLen: Int = Crypto.macLen) -> Sealed {
        let n = omac(key, 0, nonce)
        let h = omac(key, 1, header)
        let ct = ctr(key, n, plain)
        let c = omac(key, 2, ct)
        let tag = xor(xor(n, h), c)
        return Sealed(ciphertext: ct, mac: resized(tag, macLen))
    }

    /// The plaintext, or nil when the MAC doesn't match.
    public static func eaxDecrypt(key: Bytes, nonce: Bytes, header: Bytes, ciphertext ct: Bytes, mac: Bytes, macLen: Int = Crypto.macLen) -> Bytes? {
        let n = omac(key, 0, nonce)
        let h = omac(key, 1, header)
        let c = omac(key, 2, ct)
        let tag = xor(xor(n, h), c)
        guard constantTimeEqual(resized(tag, macLen), resized(mac, macLen)) else { return nil }
        return ctr(key, n, ct)
    }

    static func constantTimeEqual(_ a: Bytes, _ b: Bytes) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    public struct KeyNonce {
        public let key: Bytes
        public let nonce: Bytes
    }

    /// Each packet's own key and nonce, from the connection's shared secret (ivStruct).
    public static func deriveKeyNonce(fromServer: Bool, packetId: Int, generation: Int64, packetType: Int, ivStruct: Bytes) -> KeyNonce {
        var tmp = Bytes(repeating: 0, count: ivStruct.count == 20 ? 26 : 70)
        precondition(6 + ivStruct.count <= tmp.count, "Unexpected shared secret size")
        tmp[0] = fromServer ? 0x30 : 0x31
        tmp[1] = UInt8(truncatingIfNeeded: packetType)
        let g = UInt32(truncatingIfNeeded: generation)
        tmp[2] = UInt8(truncatingIfNeeded: g >> 24)
        tmp[3] = UInt8(truncatingIfNeeded: g >> 16)
        tmp[4] = UInt8(truncatingIfNeeded: g >> 8)
        tmp[5] = UInt8(truncatingIfNeeded: g)
        for (i, b) in ivStruct.enumerated() { tmp[6 + i] = b }
        let kn = sha256(tmp)
        var key = Array(kn[0..<16])
        let nonce = Array(kn[16..<32])
        key[0] ^= UInt8(truncatingIfNeeded: packetId >> 8)
        key[1] ^= UInt8(truncatingIfNeeded: packetId)
        return KeyNonce(key: key, nonce: nonce)
    }

    public static func xor(_ a: Bytes, _ b: Bytes) -> Bytes {
        let len = min(a.count, b.count)
        var out = Bytes(repeating: 0, count: len)
        for i in 0..<len { out[i] = a[i] ^ b[i] }
        return out
    }

    /// XOR the first [len] bytes of [b] into [a], starting at [aOffset].
    public static func xorInto(_ a: inout Bytes, _ b: Bytes, len: Int, aOffset: Int = 0) {
        for i in 0..<len { a[aOffset + i] ^= b[i] }
    }
}
