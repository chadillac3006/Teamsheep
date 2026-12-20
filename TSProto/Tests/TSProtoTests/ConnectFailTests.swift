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
        let done: XCTestExpectation

        init(_ done: XCTestExpectation) { self.done = done }

        func onDisconnected(reason: String?) {
            self.reason = reason ?? "(none)"
            end = client?.end
            detail = client?.endDetail ?? ""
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
