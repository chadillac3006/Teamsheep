import XCTest
import TSProto
@testable import Teamsheep

/// Against the real server named by TS_TEST_SERVER (nothing is printed that could name it). Skipped without it.
final class LiveSessionTests: XCTestCase {
    func testConnectThenSurviveADroppedConnection() throws {
        guard let address = ProcessInfo.processInfo.environment["TS_TEST_SERVER"], !address.isEmpty else {
            throw XCTSkip("TS_TEST_SERVER isn't set")
        }
        let s = Session()
        s.connect(address: address, nickname: "Teamsheep test", password: "")
        XCTAssertTrue(waitUntil(45) { s.phase == .connected }, "never connected; phase \(s.phase), error present: \(s.error != nil)")
        XCTAssertTrue(waitUntil(15) { !s.tree.isEmpty }, "no channels arrived")
        XCTAssertGreaterThan(s.ownChannelId, 0)
        func count(_ n: [ServerModel.Node]) -> Int { n.reduce(0) { $0 + 1 + count($1.children) } }
        print("LIVE connected: channels=\(count(s.tree)) ownId>0=\(s.ownId > 0) nameKnown=\(!s.serverName.isEmpty)")

        // The network fails: the app must notice, say so, and come back by itself
        s.debugDropConnection()
        XCTAssertTrue(waitUntil(20) { s.reconnecting > 0 }, "the drop wasn't noticed")
        XCTAssertTrue(waitUntil(120) { s.phase == .connected && s.reconnecting == 0 }, "never reconnected; reconnecting=\(s.reconnecting) old=\(s.waitingForOld)")
        XCTAssertTrue(waitUntil(15) { !s.tree.isEmpty }, "no channels after reconnecting")
        print("LIVE reconnected: channels=\(count(s.tree))")

        // And leaving on purpose is not undone
        s.disconnect()
        XCTAssertEqual(s.phase, .idle)
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        XCTAssertEqual(s.phase, .idle)
        XCTAssertEqual(s.reconnecting, 0)
    }
}
