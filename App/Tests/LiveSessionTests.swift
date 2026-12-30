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
        let from = Date()
        s.connect(address: address, nickname: "Teamsheep test", password: "")
        _ = waitUntil(45) { s.phase == .connected || s.phase == .idle }
        guard s.phase == .connected else {
            return XCTFail("LIVE never connected: phase \(s.phase) after \(Int(Date().timeIntervalSince(from))) s, \(Self.kind(s.error))")
        }
        XCTAssertTrue(waitUntil(15) { !s.tree.isEmpty }, "no channels arrived")
        // The channels come first, who is in them a moment later
        XCTAssertTrue(waitUntil(15) { s.ownChannelId > 0 }, "we are in no channel")
        func count(_ n: [ServerModel.Node]) -> Int { n.reduce(0) { $0 + 1 + count($1.children) } }
        // The first one is 1; more means that the network cut a try short
        print("LIVE tries=\(s.earlierTries.count + 1)")
        for t in s.earlierTries { print("LIVE a try ended after: \(t)") }
        print("LIVE connected: channels=\(count(s.tree)) ownId>0=\(s.ownId > 0) nameKnown=\(!s.serverName.isEmpty)")

        // The network fails: the app must notice, say so, and come back by itself
        // (The first start of the audio on a fresh machine can take a while)
        print("LIVE audio started: \(waitUntil(40) { s.audioOn })")
        let sounding = s.audioOn
        s.debugDropConnection()
        XCTAssertTrue(waitUntil(20) { s.reconnecting > 0 }, "the drop wasn't noticed")
        XCTAssertEqual(s.audioOn, sounding, "the audio must stay on, or iOS puts the app to sleep before it is back")
        print("LIVE audio on while reconnecting: \(s.audioOn)")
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

    /// What kind of error it was, in words of our own: the text itself could name the server.
    static func kind(_ error: String?) -> String {
        guard let e = error?.lowercased() else { return "no error given" }
        let kinds = ["no answer from the server", "didn't answer", "stopped answering", "connection lost", "network error", "network went away",
                     "network changed", "bad handshake", "handshake failed", "couldn't start", "no server", "flood", "ban", "clone", "security level",
                     "invalid", "refused", "password"]
        let found = kinds.filter { e.contains($0) }
        return found.isEmpty ? "another error (\(e.count) letters)" : "error about: " + found.joined(separator: ", ")
    }
}
