import XCTest
import Darwin
@testable import TSProto

/// Connecting to an address where no TeamSpeak server answers says so, not that a connection was lost.
final class ConnectFailTests: XCTestCase {
    private final class Recorder: TsClientListener {
        weak var client: TsClient?
        var reason: String?
        var end: TsClient.End?
        var detail = ""
        var steps = ""
        let done: XCTestExpectation

        init(_ done: XCTestExpectation) { self.done = done }

        func onDisconnected(reason: String?) {
            self.reason = reason ?? "(none)"
            end = client?.end
            detail = client?.endDetail ?? ""
            steps = client?.steps ?? ""
            done.fulfill()
        }
    }

    private func endFor(host: String, port: Int) throws -> Recorder {
        let id = try Identity.generate(securityLevel: 8)
        let ended = expectation(description: "the connection ended")
        let recorder = Recorder(ended)
        let client = TsClient(listener: recorder)
        recorder.client = client
        client.connect(TsClient.Options(host: host, port: port, identity: id, nickname: "Teamsheep test"))
        wait(for: [ended], timeout: Double(TsClient.silenceMs) / 1000 + 10)
        return recorder
    }

    /// A UDP socket on the loopback address with a port of its own; [closed] gives the port back at once.
    private func loopbackPort(keepOpen: Bool) -> (fd: Int32, port: Int) {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(fd, $0, &length) }
        }
        let port = Int(UInt16(bigEndian: addr.sin_port))
        if !keepOpen { close(fd); return (-1, port) }
        return (fd, port)
    }

    func testASilentAddress() throws {
        // Something listens there but never answers
        let silent = loopbackPort(keepOpen: true)
        defer { close(silent.fd) }
        let e = try endFor(host: "127.0.0.1", port: silent.port)
        XCTAssertEqual(e.reason, TsClient.noAnswer)
        XCTAssertEqual(e.end, .noAnswer)
        XCTAssertTrue(e.steps.hasPrefix("found@"), e.steps)
        XCTAssertTrue(e.steps.contains("init-again@"), e.steps)
        XCTAssertFalse(e.steps.contains("127.0.0.1"))
    }

    func testAClosedPort() throws {
        let port = loopbackPort(keepOpen: false).port // free again
        let e = try endFor(host: "127.0.0.1", port: port)
        XCTAssertEqual(e.reason, TsClient.noAnswer)
        XCTAssertEqual(e.end, .noAnswer)
    }

    func testAnUnknownName() throws {
        let e = try endFor(host: "no-such-server.invalid", port: 9987)
        XCTAssertTrue(e.reason?.hasPrefix("Couldn't connect: no server found at \"no-such-server.invalid\"") ?? false, "was: \(e.reason ?? "nil")")
        XCTAssertEqual(e.end, .noSuchHost)
        XCTAssertEqual(e.detail, "no-such-server.invalid")
    }

    func testAnImpossiblePort() throws {
        let e = try endFor(host: "127.0.0.1", port: 70000)
        XCTAssertEqual(e.end, .cantConnect)
    }
}

/// Connecting over a slow network, against a stand-in server on this computer that speaks the older handshake.
final class SlowHandshakeTests: XCTestCase {
    private final class Nobody: TsClientListener {}

    /// What the stand-in server saw.
    private struct Seen {
        var answers = 0                 // answers to the puzzle
        var alphas = [String]()         // the random number in each
        var readable = false            // the client's first encrypted command, with the keys of its FIRST answer
        var answersAfterwards = 0       // answers to a puzzle that came once the connection was encrypted
    }

    private func words(_ text: String, _ key: String) -> String? {
        (try? Commands.parse(text))?[key]
    }

    /// Plays the server: the puzzle is sent [puzzles] times in a row, as it is when the client asked again meanwhile.
    /// [garbage]: once the client's first command could be read, one packet nobody can, and nothing more.
    private func serve(_ fd: Int32, puzzles: Int, garbage: Bool = false, patience: Int = 3) throws -> Seen {
        var seen = Seen()
        let me = try Identity.generate(securityLevel: 0)
        var iv = Bytes()
        var wait = timeval(tv_sec: patience, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var from = sockaddr_in()
        var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)

        func send(_ raw: Bytes) {
            withUnsafePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = sendto(fd, raw, raw.count, 0, $0, fromLength) }
            }
        }
        func sendInit(_ data: Bytes) {
            var raw = Crypto.initMac
            raw += [0, 101, 0x88] as Bytes
            raw += data
            send(raw)
        }
        // y = x^(2^4) mod n, any numbers will do
        var puzzle: Bytes = [3]
        puzzle += Bytes(repeating: 5, count: 64)
        puzzle += Bytes(repeating: 0xf1, count: 64)
        puzzle += [0, 0, 0, 4] as Bytes
        puzzle += Bytes(repeating: 7, count: 100)

        let end = Date().addingTimeInterval(12)
        while Date() < end {
            var buffer = Bytes(repeating: 0, count: 2048)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &fromLength) }
            }
            if n < 13 { break }
            let raw = Array(buffer[0..<n])
            let type = Int(raw[12] & 0x0f)
            if type == 8 {
                let step = raw[17]
                if step == 0 {
                    var first: Bytes = [1]
                    first += Bytes(repeating: 9, count: 20)
                    sendInit(first)
                }
                if step == 2 { for _ in 0..<puzzles { sendInit(puzzle) } }
                guard step == 4 else { continue }
                if !iv.isEmpty { seen.answersAfterwards += 1; continue }
                let textAt = 314     // version, step, x, n, level, the server's data and y come first
                let text = String(decoding: raw[textAt...], as: UTF8.self)
                seen.answers += 1
                seen.alphas.append(words(text, "alpha") ?? "?")
                guard seen.answers == puzzles else { continue }
                // The server goes by the first answer it got
                guard let first = B64.decode(seen.alphas[0]), let omega = B64.decode(words(text, "omega") ?? "") else { return seen }
                let shared = try me.sharedSecret(serverPublicKeyDer: omega)
                let beta = Bytes(repeating: 3, count: 10)
                iv = Bytes(repeating: 0, count: 20)
                for i in 0..<10 {
                    iv[i] = shared[i] ^ first[i]
                    iv[10 + i] = shared[10 + i] ^ beta[i]
                }
                let hello = Bytes(Commands.build("initivexpand", ("alpha", seen.alphas[0]), ("beta", B64.encode(beta)), ("omega", me.publicKeyString)).utf8)
                let header: Bytes = [0, 0, 0x22]
                let sealed = Crypto.eaxEncrypt(key: Crypto.dummyKey, nonce: Crypto.dummyNonce, header: header, plain: hello)
                send(sealed.mac + header + sealed.ciphertext)
            } else if type == 2, !iv.isEmpty, !seen.readable {
                let id: Int = (Int(raw[8]) << 8) | Int(raw[9])
                let k = Crypto.deriveKeyNonce(fromServer: false, packetId: id, generation: 0, packetType: type, ivStruct: iv)
                if let plain = Crypto.eaxDecrypt(key: k.key, nonce: k.nonce, header: Array(raw[8..<13]), ciphertext: Array(raw[13...]), mac: Array(raw[0..<8])),
                   String(decoding: plain, as: UTF8.self).hasPrefix("clientinit ") {
                    seen.readable = true
                    if garbage {
                        var junk = Bytes(repeating: 1, count: 8)
                        junk += [0, 9, 0x22] as Bytes
                        junk += Bytes(repeating: 1, count: 20)
                        send(junk)
                        return seen
                    }
                    sendInit(puzzle)     // a straggler, now that everything is encrypted
                    wait = timeval(tv_sec: 2, tv_usec: 0)
                    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
                }
            }
            if seen.readable, Date().timeIntervalSince(end) > -6 { break }
        }
        return seen
    }

    private func open() -> (fd: Int32, port: Int) {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = Darwin.bind(fd, $0, length)
                _ = getsockname(fd, $0, &length)
            }
        }
        return (fd, Int(UInt16(bigEndian: addr.sin_port)))
    }

    private func connect(puzzles: Int) throws -> Seen {
        let (fd, port) = open()
        defer { close(fd) }
        let nobody = Nobody()
        let client = TsClient(listener: nobody)
        client.connect(TsClient.Options(host: "127.0.0.1", port: port,
                                        identity: try Identity.generate(securityLevel: 0), nickname: "Teamsheep test"))
        defer { client.disconnect() }
        return try serve(fd, puzzles: puzzles)
    }

    /// The phone is busy for longer than a server may be silent. What the server said meanwhile waits to be read, so the
    /// client mustn't hang up when it gets round to looking.
    func testABusyPhoneIsNotASilentServer() throws {
        let (fd, port) = open()
        defer { close(fd) }
        let nobody = Nobody()
        let over = expectation(description: "the client was busy")
        var busy = false
        let client = TsClient(listener: nobody, log: { line in
            // On the connection's own queue, like working out its keys
            guard line.contains("didn't decrypt"), !busy else { return }
            busy = true
            Thread.sleep(forTimeInterval: Double(TsClient.silenceMs) / 1000 + 1.5)
            over.fulfill()
        })
        client.connect(TsClient.Options(host: "127.0.0.1", port: port, identity: try Identity.generate(securityLevel: 0), nickname: "Teamsheep test"))
        defer { client.disconnect() }
        XCTAssertTrue(try serve(fd, puzzles: 1, garbage: true).readable)
        wait(for: [over], timeout: 20)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertNil(client.end, "it hung up: \(client.steps)")
        XCTAssertEqual(client.state, .connecting)
        XCTAssertTrue(client.steps.contains("busy"), client.steps)
    }

    func testWhichPausesAreOurs() {
        XCTAssertEqual(TsClient.ownPause(100), 0)
        XCTAssertEqual(TsClient.ownPause(999), 0)
        XCTAssertEqual(TsClient.ownPause(12_000), 12_000)
        XCTAssertEqual(TsClient.ownPause(20_000), 0, "asleep: the connection is most likely gone, and said to be at once")
    }

    /// The numbers behind a connection's keys: five multiplications, as for a real server.
    func testTheKeysTakeNoTime() throws {
        let from = Date()
        let other = try License.temporaryKey()
        for _ in 0..<4 { _ = try Ed25519.scalarMul(other.privateKey, other.publicKey) }
        let took = Date().timeIntervalSince(from)
        print("  KEYS took \(Int(took * 1000)) ms")
        XCTAssertLessThan(took, 4)
    }

    /// "localhost" is ::1 first and 127.0.0.1 second, and the stand-in server only has the second: as a server whose name has
    /// an IPv6 address that nobody opened a port for, which a phone on mobile data tries first.
    func testTheServersOtherAddress() throws {
        let (fd, port) = open()
        defer { close(fd) }
        let nobody = Nobody()
        let client = TsClient(listener: nobody)
        client.connect(TsClient.Options(host: "localhost", port: port, identity: try Identity.generate(securityLevel: 0), nickname: "Teamsheep test"))
        defer { client.disconnect() }
        XCTAssertTrue(try serve(fd, puzzles: 1, patience: 8).readable, client.steps)
        XCTAssertEqual(client.serverAddress, "127.0.0.1")
        print("  ADDRESS another one was tried: \(client.steps.contains("next-address"))")
    }

    func testTheOrderOfAddresses() {
        XCTAssertEqual(TsClient.inOrder([]), [])
        XCTAssertEqual(TsClient.inOrder(["1.1.1.1", "1.1.1.1"]), ["1.1.1.1"])
        XCTAssertEqual(TsClient.inOrder(["2001::1", "2001::2", "1.1.1.1", "2.2.2.2"]), ["2001::1", "1.1.1.1", "2001::2", "2.2.2.2"])
        XCTAssertEqual(TsClient.inOrder(["1.1.1.1", "2.2.2.2", "3.3.3.3", "4.4.4.4", "2001::1"]), ["1.1.1.1", "2001::1", "2.2.2.2", "3.3.3.3"])
    }

    func testAnOrdinaryHandshake() throws {
        let seen = try connect(puzzles: 1)
        XCTAssertEqual(seen.answers, 1)
        XCTAssertTrue(seen.readable, "the server can't read the client's first command")
    }

    /// The puzzle comes twice: both answers must hold the same random number. With another one the server, which goes by
    /// the first, could read nothing the client sent, and stayed silent until the client gave up.
    func testThePuzzleComingTwice() throws {
        let seen = try connect(puzzles: 2)
        XCTAssertEqual(seen.answers, 2)
        XCTAssertEqual(Set(seen.alphas).count, 1, "another random number in the second answer")
        XCTAssertTrue(seen.readable, "the server can't read the client's first command")
        XCTAssertEqual(seen.answersAfterwards, 0, "a late puzzle started the handshake over")
    }
}
