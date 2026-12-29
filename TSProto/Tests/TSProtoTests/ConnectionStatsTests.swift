import XCTest
@testable import TSProto

/// The figures that other people's clients show about us (the `setconnectioninfo` answer).
final class ConnectionStatsTests: XCTestCase {
    private func read(_ s: ConnectionStats) throws -> Command { try Commands.parse(s.setConnectionInfo()) }

    func testCountsEveryClassInAndOut() throws {
        let s = ConnectionStats()
        s.outgoing(type: 0, bytes: 100)
        s.outgoing(type: 4, bytes: 0)
        s.incoming(type: 2, id: 1, gen: 0, bytes: 80)
        let c = try read(s)
        XCTAssertEqual(c["connection_packets_sent_speech"], "1")
        XCTAssertEqual(c["connection_bytes_sent_speech"], "128")
        XCTAssertEqual(c["connection_bytes_sent_keepalive"], "28")
        XCTAssertEqual(c["connection_packets_received_control"], "1")
        XCTAssertEqual(c["connection_bytes_received_control"], "108")
        XCTAssertEqual(c["connection_packets_received_speech"], "0")
        XCTAssertNil(c["connection_ping"], "nothing has come back yet")
    }

    func testTheRoundTripSmooths() throws {
        let s = ConnectionStats()
        s.addRtt(10)
        XCTAssertEqual(try read(s)["connection_ping"], "10.0000")
        s.addRtt(20)
        XCTAssertEqual(try read(s)["connection_ping"], "15.0000")
        XCTAssertEqual(try read(s)["connection_ping_deviation"], "2.5000")
    }

    func testLossComesFromIdGaps() throws {
        let s = ConnectionStats()
        s.incoming(type: 0, id: 1, gen: 0, bytes: 100)
        s.incoming(type: 0, id: 2, gen: 0, bytes: 100)
        s.incoming(type: 1, id: 4, gen: 0, bytes: 100)
        s.incoming(type: 0, id: 5, gen: 0, bytes: 100)
        s.incoming(type: 5, id: 7, gen: 0, bytes: 0)
        s.incoming(type: 5, id: 8, gen: 0, bytes: 0)
        s.incoming(type: 5, id: 11, gen: 0, bytes: 0)
        let c = try read(s)
        XCTAssertEqual(c["connection_server2client_packetloss_speech"], "0.3333")
        XCTAssertEqual(c["connection_server2client_packetloss_keepalive"], "0.4000")
        XCTAssertEqual(c["connection_server2client_packetloss_control"], "0.0000")
        XCTAssertEqual(c["connection_server2client_packetloss_total"], "0.3636")
    }

    func testAGapThatReordersIsNoLoss() throws {
        let s = ConnectionStats()
        s.incoming(type: 0, id: 5, gen: 0, bytes: 100)
        s.incoming(type: 0, id: 4, gen: 0, bytes: 100)
        XCTAssertEqual(try read(s)["connection_server2client_packetloss_speech"], "0.0000")
    }

    func testBandwidth() throws {
        let s = ConnectionStats()
        s.outgoing(type: 0, bytes: 100)
        s.secondPassed()
        s.outgoing(type: 4, bytes: 0)
        s.secondPassed()
        s.outgoing(type: 0, bytes: 100)   // the second in progress doesn't count yet
        let c = try read(s)
        XCTAssertEqual(c["connection_bandwidth_sent_last_second_speech"], "0")
        XCTAssertEqual(c["connection_bandwidth_sent_last_second_keepalive"], "28")
        XCTAssertEqual(c["connection_bandwidth_sent_last_minute_speech"], "2")
        s.reset()
        XCTAssertEqual(try read(s)["connection_packets_sent_speech"], "0")
    }

    func testTheAnswerInTheOfficialOrder() {
        let s = ConnectionStats()
        s.addRtt(1)
        let keys = s.setConnectionInfo().components(separatedBy: " ").dropFirst().map { $0.components(separatedBy: "=")[0] }
        var want = ["connection_ping", "connection_ping_deviation"]
        for f in ["packets_sent", "bytes_sent", "packets_received", "bytes_received", "server2client_packetloss"] {
            for n in ["speech", "keepalive", "control"] { want.append("connection_\(f)_\(n)") }
        }
        want.append("connection_server2client_packetloss_total")
        for f in ["sent_last_second", "sent_last_minute", "received_last_second", "received_last_minute"] {
            for n in ["speech", "keepalive", "control"] { want.append("connection_bandwidth_\(f)_\(n)") }
        }
        XCTAssertEqual(Array(keys), want)
    }
}
