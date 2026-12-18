import Foundation
import CryptoKit

/// A TeamSpeak identity: a P-256 key pair plus the "key offset" that sets its security level. The same identity is
/// the same user to the server (its unique id, permissions and groups), so it's created once and kept.
public final class Identity {
    /// The private key's number: unsigned, big-endian, without leading zeros.
    public let privateScalar: Bytes
    public let keyOffset: Int64

    /// The public key as an uncompressed point (0x04, x, y).
    public let publicKeyX963: Bytes

    /// The public key as the server expects it ("omega"): base64 of a small DER structure.
    public let publicKeyString: String

    /// The unique id the server and other clients see.
    public let uid: String

    public let hwid: String

    private let signingKey: P256.Signing.PrivateKey
    private let agreementKey: P256.KeyAgreement.PrivateKey

    public convenience init(privateScalar: Bytes, keyOffset: Int64) throws {
        let norm = stripLeadingZeros(privateScalar)
        guard !norm.isEmpty, norm.count <= 32 else { throw TSProtoError("Invalid private key") }
        let padded = Data(Bytes(repeating: 0, count: 32 - norm.count) + norm)
        do {
            let signing = try P256.Signing.PrivateKey(rawRepresentation: padded)
            let agreement = try P256.KeyAgreement.PrivateKey(rawRepresentation: padded)
            self.init(scalar: norm, offset: keyOffset, signing: signing, agreement: agreement)
        } catch {
            throw TSProtoError("Invalid private key")
        }
    }

    private init(scalar: Bytes, offset: Int64, signing: P256.Signing.PrivateKey, agreement: P256.KeyAgreement.PrivateKey) {
        privateScalar = scalar
        keyOffset = offset
        signingKey = signing
        agreementKey = agreement
        let x963 = Bytes(signing.publicKey.x963Representation)
        publicKeyX963 = x963
        let x = Array(x963[1..<33])
        let y = Array(x963[33..<65])
        let keyString = B64.encode(Der.sequence([Der.bitString(0x00), Der.integer(32), Der.integer(x), Der.integer(y)]))
        publicKeyString = keyString
        let id = B64.encode(Crypto.sha1(Array(keyString.utf8)))
        uid = id
        hwid = String(Hex.encode(Crypto.sha1(Array((id + "teamsheep").utf8))).prefix(32))
    }

    public var securityLevel: Int { Identity.securityLevel(publicKeyString: publicKeyString, offset: keyOffset) }

    /// An ECDSA signature (SHA-256) of [data], in DER form.
    public func sign(_ data: Bytes) throws -> Bytes {
        Bytes(try signingKey.signature(for: Data(data)).derRepresentation)
    }

    /// The older handshake's shared secret: SHA-1 of the ECDH x coordinate with the server's key.
    public func sharedSecret(serverPublicKeyDer: Bytes) throws -> Bytes {
        let parts = try Der.parseSequence(serverPublicKeyDer)
        guard parts.count >= 4, case .integer(let x) = parts[2], case .integer(let y) = parts[3],
              x.count <= 32, y.count <= 32 else { throw TSProtoError("Invalid server key") }
        var point = Bytes([0x04])
        point += Bytes(repeating: 0, count: 32 - x.count)
        point += x
        point += Bytes(repeating: 0, count: 32 - y.count)
        point += y
        do {
            let pub = try P256.KeyAgreement.PublicKey(x963Representation: Data(point))
            let secret = try agreementKey.sharedSecretFromKeyAgreement(with: pub)
            let x = secret.withUnsafeBytes { Bytes($0) } // the x coordinate, 32 bytes
            return Crypto.sha1(x)
        } catch {
            throw TSProtoError("Invalid server key")
        }
    }

    // MARK: Raising the security level

    private final class LevelSearch {
        private let lock = NSLock()
        private var best: Int
        private var bestOffset: Int64
        private var next: Int64
        private var stopped = false

        init(best: Int, bestOffset: Int64) {
            self.best = best
            self.bestOffset = bestOffset
            self.next = bestOffset + 1
        }

        func takeChunk(_ n: Int64) -> Int64 {
            lock.lock(); defer { lock.unlock() }
            let start = next
            next += n
            return start
        }

        var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        func stop() { lock.lock(); stopped = true; lock.unlock() }

        /// Takes a candidate; the best level so far is returned.
        func offer(level: Int, offset: Int64, target: Int, progress: (Int) -> Void) -> Int {
            lock.lock(); defer { lock.unlock() }
            if level > best {
                best = level
                bestOffset = offset
                progress(level)
                if level >= target { stopped = true }
            }
            return best
        }

        var result: Int64 { lock.lock(); defer { lock.unlock() }; return bestOffset }
    }

    /// Offsets each raising thread takes at a time (it checks for being stopped between them).
    static let chunk: Int64 = 65_536

    /**
     A higher security level, up to [level]: keeps trying key offsets on [threads] threads (CPU work: reaching a
     level takes about 2^level tries, so each level about doubles the time). [progress] hears each better level as
     it's found. When [cancelled], the best level found so far is kept.
     */
    public func improvedTo(
        _ level: Int,
        cancelled: @escaping () -> Bool = { false },
        threads: Int = 1,
        progress: @escaping (Int) -> Void = { _ in }
    ) -> Identity {
        let current = securityLevel
        if current >= level { return self }
        let prefix = Array(publicKeyString.utf8)
        let search = LevelSearch(best: current, bestOffset: keyOffset)
        let group = DispatchGroup()
        for n in 0..<max(1, threads) {
            group.enter()
            let worker = Thread {
                defer { group.leave() }
                var digits = Bytes(repeating: 0, count: 20)
                var localBest = current
                while !search.isStopped {
                    let start = search.takeChunk(Identity.chunk)
                    var offset = start
                    while offset < start + Identity.chunk {
                        var sha1 = Insecure.SHA1()
                        sha1.update(data: prefix)
                        let from = Identity.writeDecimal(offset, into: &digits)
                        sha1.update(data: digits[from...])
                        let l = Identity.zeroBits(Array(sha1.finalize()))
                        if l > localBest {
                            localBest = search.offer(level: l, offset: offset, target: level, progress: progress)
                        }
                        offset += 1
                    }
                    if cancelled() { search.stop() }
                }
            }
            worker.name = "identity-level-\(n)"
            worker.start()
        }
        group.wait()
        return Identity(scalar: privateScalar, offset: search.result, signing: signingKey, agreement: agreementKey)
    }

    // MARK: Export

    /// The format TeamSpeak clients export and import identities in ("<offset>V<data>").
    public func export() -> String {
        let x = Array(publicKeyX963[1..<33])
        let y = Array(publicKeyX963[33..<65])
        var inner = Array(B64.encode(Der.sequence([
            Der.bitString(0x80), Der.integer(32), Der.integer(x), Der.integer(y), Der.integer(privateScalar),
        ])).utf8)
        let scrambled = min(100, inner.count)
        Crypto.xorInto(&inner, Identity.obfuscationKey, len: scrambled)
        let check = Crypto.sha1(Identity.hashedPart(inner))
        Crypto.xorInto(&inner, check, len: 20)
        return "\(keyOffset)V" + B64.encode(inner)
    }

    /// The .ini file TeamSpeak apps save and open: this identity under [name], with the [nickname] used with it.
    public func exportIni(name: String, nickname: String) -> String {
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "[\r\n\"]", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "[Identity]\r\nid=\(clean(name))\r\nidentity=\"\(export())\"\r\nnickname=\(clean(nickname))\r\nphonetic_nickname=\r\n"
    }

    // MARK: Static helpers

    // The export format's scrambling key: these characters as text (not as hex), of which the first 100 are used.
    private static let obfuscationKey: Bytes = Array((
        "b9dfaa7bee6ac57ac7b65f1094a1c155e747327bc2fe5d51c512023fe54a2802" +
            "01004e90ad1daaae1075d53b7d571c30e063b5a62a4a017bb394833aa0983e6e"
    ).utf8)

    public static func generate(securityLevel: Int = 8) throws -> Identity {
        let key = P256.Signing.PrivateKey()
        let id = try Identity(privateScalar: Bytes(key.rawRepresentation), keyOffset: 0)
        return securityLevel > 0 ? id.improvedTo(securityLevel) : id
    }

    /**
     Reads an identity exported by a TeamSpeak client (or by [export]): the bare "<offset>V<data>", the same in
     quotes, or the whole .ini file a TeamSpeak app saves (its identity="..." line).
     */
    public static func `import`(_ exported: String) throws -> Identity {
        guard let m = match(#"\A([0-9]+)V([A-Za-z0-9_/+=]+)\z"#, in: identityText(exported)),
              let offset = Int64(m[1]) else { throw TSProtoError("Not a TeamSpeak identity") }
        guard var data = B64.decode(m[2]) else { throw TSProtoError("Not a TeamSpeak identity") }
        guard data.count >= 20 else { throw TSProtoError("Identity too short") }
        let check = Crypto.sha1(hashedPart(data))
        Crypto.xorInto(&data, check, len: 20)
        let scrambled = min(100, data.count)
        Crypto.xorInto(&data, obfuscationKey, len: scrambled)
        let text = String(decoding: data, as: UTF8.self).components(separatedBy: "\u{0}")[0]
        guard let der = B64.decode(text) else { throw TSProtoError("Invalid key data") }
        return try fromDer(der, offset: offset)
    }

    /// The "<offset>V<data>" part of what was pasted or picked: an .ini file's identity line, or the text itself.
    private static func identityText(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("\u{FEFF}") { t.removeFirst() }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = match(#"^\s*identity\s*=\s*"?([0-9]+V[A-Za-z0-9_/+=]+)"?\s*$"#, in: t, options: [.caseInsensitive, .anchorsMatchLines]) {
            return m[1]
        }
        if t.count >= 2, t.hasPrefix("\""), t.hasSuffix("\"") { t = String(t.dropFirst().dropLast()) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The groups of the first match of [pattern] ([0] is the whole match), or nil.
    private static func match(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    private static func hashedPart(_ data: Bytes) -> Bytes {
        var end = data.count
        var i = 20
        while i < data.count {
            if data[i] == 0 { end = i; break }
            i += 1
        }
        return Array(data[20..<max(20, end)])
    }

    private static func fromDer(_ der: Bytes, offset: Int64) throws -> Identity {
        let parts = try Der.parseSequence(der)
        guard parts.count >= 3, case .flags(let kind) = parts[0] else { throw TSProtoError("Invalid key data") }
        var scalar: Bytes?
        switch kind {
        case 0x80:
            if parts.count > 4, case .integer(let s) = parts[4] { scalar = s }
        case 0xc0:
            if case .integer(let s) = parts[2] { scalar = s }
        case 0x00:
            scalar = nil
        default:
            throw TSProtoError("Unknown key type")
        }
        guard let s = scalar else { throw TSProtoError("The identity has no private key") }
        return try Identity(privateScalar: s, keyOffset: offset)
    }

    public static func securityLevel(publicKeyString: String, offset: Int64) -> Int {
        zeroBits(Crypto.sha1(Array((publicKeyString + String(offset)).utf8)))
    }

    private final class Counter {
        private let lock = NSLock()
        private var value: Int64 = 0
        func add(_ n: Int64) { lock.lock(); value += n; lock.unlock() }
        var total: Int64 { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// How many tries a second this machine makes on [threads] threads, measured for about [millis] ms.
    public static func triesPerSecond(millis: Int = 300, threads: Int = 1) throws -> Double {
        let id = try generate(securityLevel: 0)
        let end = DispatchTime.now().uptimeNanoseconds + UInt64(millis) * 1_000_000
        let tries = Counter()
        let start = DispatchTime.now().uptimeNanoseconds
        // Aims for a level nobody reaches, stopped by the clock; the tries are counted in whole chunks
        _ = id.improvedTo(160, cancelled: {
            tries.add(Identity.chunk)
            return DispatchTime.now().uptimeNanoseconds > end
        }, threads: threads)
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        return Double(tries.total) / seconds
    }

    /// The time [level] takes on average at [triesPerSecond], in seconds (about 2^level tries).
    public static func secondsFor(_ level: Int, triesPerSecond: Double) -> Double {
        pow(2.0, Double(level)) / triesPerSecond
    }

    // The offset's decimal digits at the end of [into]; returns where they start
    private static func writeDecimal(_ value: Int64, into: inout Bytes) -> Int {
        var v = value
        var i = into.count
        repeat {
            i -= 1
            into[i] = UInt8(48 + Int(v % 10))
            v /= 10
        } while v != 0
        return i
    }

    // The security level of a hash: its zero bits from the start, lowest bit of each byte first
    private static func zeroBits(_ hash: Bytes) -> Int {
        var count = 0
        for v in hash {
            if v == 0 { count += 8; continue }
            for bit in 0..<8 {
                if v & (1 << UInt8(bit)) == 0 { count += 1 } else { return count }
            }
        }
        return count
    }
}
