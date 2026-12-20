import XCTest
@testable import TSProto

/**
 Connects to a real TeamSpeak server, looks at what it sends and leaves. Skipped unless TS_TEST_SERVER ("host:port")
 is set, so it never runs by accident. The address is never written to the output: the log goes through the privacy
 filter, and only counts are printed.
 */
final class LiveServerTests: XCTestCase {
    private final class Collector: TsClientListener {
        private let lock = NSLock()
        private var _connectedId: Int?
        private var _commands = [String: Int]()
        private var _groups = [String: Int]()
        private var _reason: String?
        private var _ended = false

        let connected = DispatchSemaphore(value: 0)
        let channelListDone = DispatchSemaphore(value: 0)
        let disconnected = DispatchSemaphore(value: 0)

        var connectedId: Int? { lock.lock(); defer { lock.unlock() }; return _connectedId }
        var commands: [String: Int] { lock.lock(); defer { lock.unlock() }; return _commands }
        var groups: [String: Int] { lock.lock(); defer { lock.unlock() }; return _groups }
        var reason: String? { lock.lock(); defer { lock.unlock() }; return _reason }
        var ended: Bool { lock.lock(); defer { lock.unlock() }; return _ended }

        func onConnected(clientId: Int) {
            lock.lock(); _connectedId = clientId; lock.unlock()
            connected.signal()
        }

        func onCommand(_ cmd: Command) {
            lock.lock()
            _commands[cmd.name, default: 0] += 1
            _groups[cmd.name, default: 0] += cmd.groups.count
            lock.unlock()
            if cmd.name == "channellistfinished" { channelListDone.signal() }
        }

        func onDisconnected(reason: String?) {
            lock.lock(); _reason = reason; _ended = true; lock.unlock()
            connected.signal() // a connection that failed must not leave the test waiting
            channelListDone.signal()
            disconnected.signal()
        }
    }

    func testConnectsListsChannelsAndLeaves() throws {
        guard let target = ProcessInfo.processInfo.environment["TS_TEST_SERVER"], !target.isEmpty else {
            throw XCTSkip("TS_TEST_SERVER isn't set")
        }
        let parts = target.split(separator: ":", maxSplits: 1).map(String.init)
        let host = parts[0]
        let port = parts.count > 1 ? Int(parts[1]) ?? 9987 : 9987

        let redactor = LogPrivacy.Redactor()
        let collector = Collector()
        let client = TsClient(listener: collector, log: { print("  log: \(redactor.redact($0))") })
        let identity = try Identity.generate(securityLevel: 8)
        client.connect(TsClient.Options(host: host, port: port, identity: identity, nickname: "Teamsheep test"))

        _ = collector.connected.wait(timeout: .now() + 30)
        guard let id = collector.connectedId else {
            let why = LogPrivacy.scrub(collector.reason ?? "no answer within 30 s")
            print("  did not connect: \(why); end = \(String(describing: client.end)); refusal = \(client.refusal ?? "-")")
            return XCTFail("Didn't connect: \(why)")
        }
        print("  connected as client \(id)")

        _ = collector.channelListDone.wait(timeout: .now() + 20)
        client.sendCommand("channelsubscribeall")
        Thread.sleep(forTimeInterval: 3)

        let summary = collector.commands.keys.sorted().map { "\($0)×\(collector.commands[$0]!) (\(collector.groups[$0]!) items)" }
        print("  received: \(summary.joined(separator: ", "))")

        XCTAssertGreaterThan(collector.groups["channellist"] ?? 0, 0, "the server sent no channels")
        XCTAssertNotNil(collector.commands["initserver"])

        client.disconnect()
        XCTAssertEqual(collector.disconnected.wait(timeout: .now() + 10), .success, "didn't leave in time")
        XCTAssertNil(collector.reason)
        XCTAssertNil(client.end)
    }
}
