import XCTest
@testable import Teamsheep

final class SessionTests: XCTestCase {
    func testABadAddressIsRefusedAtOnce() {
        let s = Session()
        s.connect(address: "two words", nickname: "x", password: "")
        XCTAssertEqual(s.phase, .idle)
        XCTAssertNotNil(s.error)
    }

    func testLeavingWhileConnectingResetsEverything() {
        let s = Session()
        s.connect(address: "127.0.0.1:9", nickname: "x", password: "")
        XCTAssertEqual(s.phase, .connecting)
        s.disconnect()
        XCTAssertEqual(s.phase, .idle)
        XCTAssertEqual(s.reconnecting, 0)
    }

    func testAFirstConnectionThatFailsIsReportedNotRetried() {
        let s = Session()
        // Nothing listens on this port: the first try fails, and a first try is never repeated
        s.connect(address: "127.0.0.1:9", nickname: "x", password: "")
        XCTAssertTrue(waitUntil(60) { s.phase == .idle && s.error != nil }, "phase \(s.phase), reconnecting \(s.reconnecting), error \(String(describing: s.error))")
        XCTAssertEqual(s.reconnecting, 0)
    }
}
