import XCTest
import CryptoKit
@testable import TSProto

/// The Swift code must give exactly what WebTS's library gives (the same vectors PocketTS's tests use).
final class WebTsVectorsTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "webts-vectors", withExtension: "json"))
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func s(_ d: [String: Any], _ k: String) -> String { d[k] as! String }
    private func b(_ d: [String: Any], _ k: String) -> Bytes { Hex.decode(d[k] as! String) }
    private func m(_ d: [String: Any], _ k: String) -> [String: Any] { d[k] as! [String: Any] }
    private func int(_ d: [String: Any], _ k: String) -> Int { (d[k] as! NSNumber).intValue }

    func testEax() {
        for e in v["eax"] as! [[String: Any]] {
            let sealed = Crypto.eaxEncrypt(key: b(e, "key"), nonce: b(e, "nonce"), header: b(e, "header"), plain: b(e, "plain"))
            XCTAssertEqual(sealed.ciphertext, b(e, "ciphertext"))
            XCTAssertEqual(sealed.mac, b(e, "mac"))
            XCTAssertEqual(
                Crypto.eaxDecrypt(key: b(e, "key"), nonce: b(e, "nonce"), header: b(e, "header"), ciphertext: sealed.ciphertext, mac: sealed.mac),
                b(e, "plain")
            )
            var wrongMac = sealed.mac
            wrongMac[0] = wrongMac[0] &+ 1
            XCTAssertNil(Crypto.eaxDecrypt(key: b(e, "key"), nonce: b(e, "nonce"), header: b(e, "header"), ciphertext: sealed.ciphertext, mac: wrongMac))
        }
    }

    func testKeyNonce() {
        for k in v["keyNonce"] as! [[String: Any]] {
            let kn = Crypto.deriveKeyNonce(
                fromServer: k["fromServer"] as! Bool, packetId: int(k, "packetId"),
                generation: Int64(int(k, "gen")), packetType: int(k, "type"), ivStruct: b(k, "iv")
            )
            XCTAssertEqual(kn.key, b(k, "key"))
            XCTAssertEqual(kn.nonce, b(k, "nonce"))
        }
    }

    private func identity(_ d: [String: Any]) throws -> Identity {
        try Identity(privateScalar: Hex.decode(s(d, "scalar")), keyOffset: Int64(s(d, "offset"))!)
    }

    func testIdentities() throws {
        let ids = m(v, "identities")
        for name in ["a", "b"] {
            let d = m(ids, name)
            let id = try identity(d)
            XCTAssertEqual(id.publicKeyString, s(d, "publicKeyString"))
            XCTAssertEqual(id.uid, s(d, "uid"))
            XCTAssertGreaterThanOrEqual(id.securityLevel, 8)
        }
        let a = try identity(m(ids, "a"))
        let other = try identity(m(ids, "b"))
        let otherKey = try XCTUnwrap(B64.decode(other.publicKeyString))
        XCTAssertEqual(try a.sharedSecret(serverPublicKeyDer: otherKey), b(ids, "sharedSecretAB"))

        // WebTS's signature checks out with our public key, and ours with the platform's verifier.
        let pub = try P256.Signing.PublicKey(x963Representation: Data(a.publicKeyX963))
        let signed = Data(b(ids, "signedData"))
        func verifies(_ der: Bytes) -> Bool {
            guard let sig = try? P256.Signing.ECDSASignature(derRepresentation: Data(der)) else { return false }
            return pub.isValidSignature(sig, for: signed)
        }
        XCTAssertTrue(verifies(b(ids, "signatureA")))
        XCTAssertTrue(verifies(try a.sign(Bytes(signed))))
    }

    func testTsExportFormat() throws {
        let t = m(v, "tsExport")
        let imported = try Identity.import(s(t, "exported"))
        XCTAssertEqual(imported.privateScalar, stripLeadingZeros(Hex.decode(s(t, "scalar"))))
        XCTAssertEqual(imported.uid, s(t, "uid"))
        XCTAssertEqual(imported.export(), s(t, "exported"))
        // The same in the .ini file a TeamSpeak app saves
        let ini = "[Identity]\nid=Main\nidentity=\"\(s(t, "exported"))\"\nnickname=Jamie\n"
        XCTAssertEqual(try Identity.import(ini).uid, s(t, "uid"))
    }

    func testLicense() throws {
        let l = m(v, "license")
        let serverKey = try License.deriveKey(License.parse(b(l, "license")))
        XCTAssertEqual(serverKey, b(l, "serverKey"))
        XCTAssertEqual(try Ed25519.scalarMulBase(b(l, "tempPrivate")), b(l, "tempPublic"))
        XCTAssertEqual(try License.sharedSecret(serverKey: serverKey, tempPrivate: b(l, "tempPrivate")), b(l, "sharedSecret"))
    }

    func testTemporaryKeyHasMatchingPublicHalf() throws {
        let k = try License.temporaryKey()
        XCTAssertEqual(try Ed25519.scalarMulBase(k.privateKey), k.publicKey)
    }

    func testCommands() throws {
        let c = m(v, "cmd")
        XCTAssertEqual(
            Commands.build("sendtextmessage", ("targetmode", 2), ("target", 1), ("msg", "Hei | maailma / \\ äö\n")),
            s(c, "built")
        )
        XCTAssertEqual(Crypto.hashPassword("salainen sana ä"), s(c, "hashedPassword"))
        let parsed = try Commands.parse(s(c, "built"))
        XCTAssertEqual(parsed.name, "sendtextmessage")
        XCTAssertEqual(parsed["msg"], "Hei | maailma / \\ äö\n")
        XCTAssertNotNil(parsed["target"])
    }
}
