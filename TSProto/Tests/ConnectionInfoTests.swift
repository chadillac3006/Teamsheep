import XCTest
@testable import TSProto

final class ConnectionInfoTests: XCTestCase {
    func testRequestAndReport() throws {
        let r = try Commands.parse(ConnectionInfo.request(clientId: 9))
        XCTAssertEqual(r.name, "getconnectioninfo"); XCTAssertEqual(r["clid"], "9")
        let s = try Commands.parse(ConnectionInfo.report(pingMs: 42, lossPercent: 3))
        XCTAssertEqual(s.name, "setconnectioninfo")
        XCTAssertEqual(s["connection_ping"], "42")
        XCTAssertEqual(s["connection_packetloss_total"], "0.0300")
        let none = try Commands.parse(ConnectionInfo.report(pingMs: nil, lossPercent: 0))
        XCTAssertNil(none["connection_ping"])
    }

    func testParse() throws {
        let c = try Commands.parse("notifyconnectioninfo clid=9 connection_ping=31.5 connection_ping_deviation=2 connection_packetloss_total=0.025 connection_connected_time=125000 connection_bytes_sent_total=1000 connection_bytes_received_total=2000 connection_bandwidth_sent_last_second_total=300 connection_bandwidth_received_last_second_total=400")
        let i = try XCTUnwrap(ConnectionInfo.parse(c))
        XCTAssertEqual(i.clientId, 9)
        XCTAssertEqual(i.pingMs, 31.5)
        XCTAssertEqual(try XCTUnwrap(i.lossPercent), 2.5, accuracy: 0.001)
        XCTAssertEqual(i.connectedSeconds, 125)
        XCTAssertEqual(i.bytesSent, 1000); XCTAssertEqual(i.bytesReceived, 2000)
        XCTAssertEqual(i.bandwidthSentPerSecond, 300); XCTAssertEqual(i.bandwidthReceivedPerSecond, 400)
        XCTAssertFalse(i.isEmpty)
    }

    func testOtherCommandsAndEmpty() throws {
        XCTAssertNil(ConnectionInfo.parse(try Commands.parse("notifytextmessage clid=1")))
        let bare = try XCTUnwrap(ConnectionInfo.parse(try Commands.parse("notifyconnectioninfo clid=4")))
        XCTAssertTrue(bare.isEmpty)
        XCTAssertTrue(ConnectionInfo.isAsking(try Commands.parse("getconnectioninfo clid=2")))
    }
}
