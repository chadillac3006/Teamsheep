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

    func testPrivateChatsAndPokes() {
        let s = Session()
        s.debugLoad([
            "initserver virtualserver_name=Demo aclid=5",
            "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby",
            "notifycliententerview ctid=1 clid=5 client_nickname=Me client_type=0 client_unique_identifier=me|clid=6 client_nickname=Alex client_type=0 client_unique_identifier=alexuid",
            "notifytextmessage targetmode=2 msg=hello invokerid=6 invokername=Alex invokeruid=alexuid",
            "notifytextmessage targetmode=1 target=5 msg=psst invokerid=6 invokername=Alex invokeruid=alexuid",
            "notifyclientpoke invokerid=6 invokername=Alex invokeruid=alexuid msg=wake\\sup",
        ])
        XCTAssertEqual(s.chat.map { $0.text }.filter { !$0.isEmpty }, ["hello"], "the channel chat shows only channel lines")
        XCTAssertEqual(s.privateTabs.map { $0.name }, ["Alex"])
        XCTAssertEqual(s.unread["alexuid"], 1)
        XCTAssertEqual(s.pokeText, "Alex poked you: wake up")
        s.selectConversation("alexuid")
        XCTAssertEqual(s.chat.map { $0.text }, ["psst"])
        XCTAssertNil(s.unread["alexuid"])
        s.selectConversation(nil)
        s.openPrivate(6)
        XCTAssertEqual(s.conversation, "alexuid")
        s.closePrivate("alexuid")
        XCTAssertNil(s.conversation)
        XCTAssertTrue(s.privateTabs.isEmpty)
    }
}
