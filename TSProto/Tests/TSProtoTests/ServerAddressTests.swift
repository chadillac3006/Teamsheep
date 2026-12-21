import XCTest
@testable import TSProto

final class ServerAddressTests: XCTestCase {
    typealias Typed = ServerAddress.Typed
    typealias Srv = ServerAddress.Srv
    typealias Resolved = ServerAddress.Resolved

    private let noDns: ServerAddress.SrvLookup = { _ in XCTFail("no lookups expected"); return [] }

    func testParsing() {
        XCTAssertEqual(ServerAddress.parse(" ts.example.com "), Typed("ts.example.com", nil))
        XCTAssertEqual(ServerAddress.parse("ts.example.com:9988"), Typed("ts.example.com", 9988))
        XCTAssertEqual(ServerAddress.parse("ts3server://10.0.0.5:9987?nickname=x"), Typed("10.0.0.5", 9987))
        XCTAssertEqual(ServerAddress.parse("2001:db8::1"), Typed("2001:db8::1", nil))
        XCTAssertEqual(ServerAddress.parse("[2001:db8::1]:9000"), Typed("2001:db8::1", 9000))
        XCTAssertEqual(ServerAddress.parse("ts3server://ts.example.com?port=9988&nickname=Lee"), Typed("ts.example.com", 9988))
        XCTAssertEqual(ServerAddress.parse("ts3server://ts.example.com:9000?port=9988"), Typed("ts.example.com", 9000))
        XCTAssertEqual(ServerAddress.parse("ts3server://[2001:db8::1]?port=9988"), Typed("2001:db8::1", 9988))
        XCTAssertEqual(ServerAddress.parse("ts3server://ts.example.com?nickname=Lee"), Typed("ts.example.com", nil))
        XCTAssertNil(ServerAddress.parse("ts3server://ts.example.com?port=abc"))
        XCTAssertNil(ServerAddress.parse(""))
        XCTAssertNil(ServerAddress.parse("host:abc"))
        XCTAssertNil(ServerAddress.parse("host:70000"))
        XCTAssertNil(ServerAddress.parse("two words"))
    }

    func testWebAddress() {
        XCTAssertEqual(ServerAddress.parse("https://ts.example.com"), Typed("ts.example.com", nil))
        XCTAssertEqual(ServerAddress.parse("http://ts.example.com/"), Typed("ts.example.com", nil))
        XCTAssertEqual(ServerAddress.parse("HTTPS://ts.example.com/teamspeak#join"), Typed("ts.example.com", nil))
        XCTAssertEqual(ServerAddress.parse("https://ts.example.com:9988/"), Typed("ts.example.com", 9988))
        XCTAssertEqual(ServerAddress.parse("https://[2001:db8::1]:9000"), Typed("2001:db8::1", 9000))
        XCTAssertEqual(ServerAddress.parse("TS3SERVER://ts.example.com?port=9988"), Typed("ts.example.com", 9988))
        XCTAssertNil(ServerAddress.parse("https://"))
    }

    func testIpSkipsLookups() {
        XCTAssertEqual(ServerAddress.resolve(Typed("10.0.0.5", nil), dns: noDns).host, "10.0.0.5")
        XCTAssertEqual(ServerAddress.resolve(Typed("10.0.0.5", 9000), dns: noDns), Resolved("10.0.0.5", 9000, "as typed"))
    }

    func testNameWithPortAsksOnlyTsdns() {
        var asked = [String]()
        let r = ServerAddress.resolve(Typed("ts.example.com", 9000), dns: { asked.append($0); return [] })
        XCTAssertEqual(r, Resolved("ts.example.com", 9000, "as typed"))
        XCTAssertEqual(asked, ["_tsdns._tcp.ts.example.com", "_tsdns._tcp.example.com"])
    }

    /// A TSDNS server on this machine giving [answer] for any name, and DNS pointing example.com's TSDNS to it.
    private func withTsdns(_ answer: String, _ check: (@escaping ServerAddress.SrvLookup) -> Void) throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(listen(fd, 5), 0)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        let port = Int(UInt16(bigEndian: addr.sin_port))
        let thread = Thread {
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { return }
                var buf = [UInt8](repeating: 0, count: 256)
                _ = recv(c, &buf, buf.count, 0)
                let bytes = Array(answer.utf8)
                _ = send(c, bytes, bytes.count, 0)
                close(c)
            }
        }
        thread.start()
        check { name in name == "_tsdns._tcp.example.com" ? [Srv(0, 5, port, "127.0.0.1")] : [] }
        shutdown(fd, SHUT_RDWR)
        close(fd)
    }

    func testTsdnsWithTypedPort() throws {
        try withTsdns("203.0.113.7:$PORT") { dns in
            XCTAssertEqual(ServerAddress.resolve(Typed("ts.example.com", 9270), dns: dns), Resolved("203.0.113.7", 9270, "TSDNS"))
        }
        try withTsdns("203.0.113.8:8019") { dns in
            XCTAssertEqual(ServerAddress.resolve(Typed("ts.example.com", 9270), dns: dns), Resolved("203.0.113.8", 8019, "TSDNS"))
        }
        try withTsdns("404") { dns in
            XCTAssertEqual(ServerAddress.resolve(Typed("ts.example.com", 9270), dns: dns), Resolved("ts.example.com", 9270, "as typed"))
        }
    }

    func testTsdnsPortPlaceholderWithoutTypedPort() throws {
        try withTsdns("203.0.113.7:$PORT") { dns in
            XCTAssertEqual(ServerAddress.resolve(Typed("ts.example.com", nil), dns: dns), Resolved("203.0.113.7", 9987, "TSDNS"))
        }
    }

    func testDnsEntryWins() {
        let dns: ServerAddress.SrvLookup = { name in
            name == "_ts3._udp.example.com" ? [Srv(10, 0, 9999, "backup.example.com."), Srv(0, 5, 10001, "voice.example.com.")] : []
        }
        let r = ServerAddress.resolve(Typed("Example.com", nil), dns: dns)
        XCTAssertEqual(r.host, "voice.example.com")
        XCTAssertEqual(r.port, 10001)
    }

    func testPlainNameLast() {
        var asked = [String]()
        let r = ServerAddress.resolve(Typed("ts.example.com", nil), dns: { asked.append($0); return [] })
        XCTAssertEqual(r, Resolved("ts.example.com", 9987, "name"))
        XCTAssertEqual(asked, ["_ts3._udp.ts.example.com", "_tsdns._tcp.ts.example.com", "_tsdns._tcp.example.com"])
    }

    func testNicknameFound() {
        var asked = [String]()
        let r = ServerAddress.resolve(Typed("MyClan", nil), dns: noDns, nicknames: { asked.append($0); return "203.0.113.7:10075" })
        XCTAssertEqual(r, Resolved("203.0.113.7", 10075, "nickname"))
        XCTAssertEqual(asked, ["MyClan"])
    }

    func testNicknameWithSeveralAddresses() {
        XCTAssertEqual(
            ServerAddress.resolve(Typed("clan", nil), dns: noDns, nicknames: { _ in "203.0.113.7\n2001:db8:1::64" }),
            Resolved("203.0.113.7", 9987, "nickname"))
        XCTAssertEqual(
            ServerAddress.resolve(Typed("clan", nil), dns: noDns, nicknames: { _ in "[2001:db8::1]:10075\r\n203.0.113.7:10075\n" }),
            Resolved("203.0.113.7", 10075, "nickname"))
        XCTAssertEqual(
            ServerAddress.resolve(Typed("clan", nil), dns: noDns, nicknames: { _ in "not an address!\n2001:db8:1::64" }),
            Resolved("2001:db8:1::64", 9987, "nickname"))
    }

    func testNicknameToANameGoesOnThroughDns() {
        let dns: ServerAddress.SrvLookup = { name in name == "_ts3._udp.ts.example.com" ? [Srv(0, 0, 9987, "vpn.example.com.")] : [] }
        XCTAssertEqual(
            ServerAddress.resolve(Typed("myclan", nil), dns: dns, nicknames: { _ in "ts.example.com" }),
            Resolved("vpn.example.com", 9987, "nickname, then DNS entry"))
        XCTAssertEqual(
            ServerAddress.resolve(Typed("myclan", nil), dns: { _ in [] }, nicknames: { _ in "voice.example.com" }),
            Resolved("voice.example.com", 9987, "nickname, then name"))
        var asked = [String]()
        _ = ServerAddress.resolve(Typed("myclan", nil), dns: { _ in [] }, nicknames: { asked.append($0); return "otherclan" })
        XCTAssertEqual(asked, ["myclan"])
    }

    func testUnknownOrBrokenNicknameGoesOnAsAName() {
        var asked = [String]()
        let dns: ServerAddress.SrvLookup = { asked.append($0); return [] }
        XCTAssertEqual(ServerAddress.resolve(Typed("nas", nil), dns: dns, nicknames: { _ in nil }), Resolved("nas", 9987, "name"))
        XCTAssertEqual(asked, ["_ts3._udp.nas", "_tsdns._tcp.nas"])
        XCTAssertEqual(ServerAddress.resolve(Typed("nas", nil), dns: dns, nicknames: { _ in throw TSProtoError("timed out") }).how, "name")
        XCTAssertEqual(ServerAddress.resolve(Typed("nas", nil), dns: dns, nicknames: { _ in "<html>oops</html>" }).how, "name")
    }

    func testOnlyNicknamesAreAsked() {
        let never: ServerAddress.NicknameLookup = { XCTFail("the nickname service mustn't be asked about \($0)"); return nil }
        let dns: ServerAddress.SrvLookup = { _ in [] }
        _ = ServerAddress.resolve(Typed("ts.example.com", nil), dns: dns, nicknames: never)
        _ = ServerAddress.resolve(Typed("myclan", 9987), dns: dns, nicknames: never)
        _ = ServerAddress.resolve(Typed("10.0.0.5", nil), dns: dns, nicknames: never)
        _ = ServerAddress.resolve(Typed("2001:db8::1", nil), dns: dns, nicknames: never)
        _ = ServerAddress.resolve(Typed("localhost", nil), dns: dns, nicknames: never)
    }

    func testDnsMessages() throws {
        let query = DnsMessage.srvQuery("_ts3._udp.example.com")
        var answer = Array(query[0..<2])
        answer += [0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0]
        answer += query[12...]
        answer += [0xc0, 12, 0, 33, 0, 1, 0, 0, 0x0e, 0x10]
        let target: [UInt8] = [5] + Array("voice".utf8) + [0xc0, 22]
        let rdata: [UInt8] = [0, 1, 0, 5, 0x27, 0x11] + target
        answer += [0, UInt8(rdata.count)]
        answer += rdata
        XCTAssertEqual(try DnsMessage.parseSrv(answer), [Srv(1, 5, 10001, "voice.example.com")])
        XCTAssertThrowsError(try DnsMessage.parseSrv(Array(answer.prefix(answer.count - 4))))
    }
}
