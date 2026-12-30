import SwiftUI
import XCTest
import TSProto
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
        XCTAssertEqual(s.pokes.map { $0.text }, ["Alex poked you: wake up"])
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

    func testARefusedCommandIsShownButQuietOnesAreNot() {
        let s = Session()
        s.debugLoad(["initserver virtualserver_name=Demo aclid=5"])
        s.debugLoad(["error id=0 msg=ok"])
        XCTAssertNil(s.notice)
        s.debugLoad(["error id=2568 msg=insufficient\\sclient\\spermissions return_code=quiet-1"])
        XCTAssertNil(s.notice)
        s.debugLoad(["error id=2568 msg=insufficient\\sclient\\spermissions"])
        XCTAssertEqual(s.notice, "The server refused that: insufficient client permissions")
    }

    func testRecentServersKeepOrderAndPasswords() throws {
        let d = UserDefaults(suiteName: "teamsheep-test-\(UUID().uuidString)")!
        RecentServers.remember(RecentServer(address: "a.example:9987", nickname: "x"), in: d)
        RecentServers.remember(RecentServer(address: "b.example", nickname: "y"), in: d)
        RecentServers.remember(RecentServer(address: "A.example:9987", nickname: "z"), in: d)
        XCTAssertEqual(RecentServers.load(d).map { $0.address }, ["A.example:9987", "b.example"])
        let host = "pw-test-\(UUID().uuidString)"
        RecentServers.setPassword("secret", for: host)
        // The simulator's unsigned test host may have no Keychain: the check only means something where it works
        try XCTSkipIf(RecentServers.password(for: host).isEmpty, "no Keychain here")
        XCTAssertEqual(RecentServers.password(for: host), "secret")
        RecentServers.setPassword(nil, for: host)
        XCTAssertEqual(RecentServers.password(for: host), "")
    }

    func testChannelPasswordWhisperAndAway() {
        let s = Session()
        s.debugLoad([
            "initserver virtualserver_name=Demo aclid=5",
            "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby|cid=2 cpid=0 channel_order=1 channel_name=Vault channel_flag_password=1",
            "notifycliententerview ctid=1 clid=5 client_nickname=Me client_type=0 client_unique_identifier=me|clid=6 client_nickname=Alex client_type=0 client_unique_identifier=alexuid",
        ])
        let vault = s.channel(2)!, lobby = s.channel(1)!
        XCTAssertTrue(vault.hasPassword)
        XCTAssertTrue(s.tapChannel(vault), "a protected channel is tried without its password first")
        XCTAssertEqual(s.retryPassword, 0)
        s.debugLoad(["error id=781 msg=invalid\\schannel\\spassword"])
        XCTAssertEqual(s.retryPassword, vault.id, "refused: now it is asked for")
        XCTAssertFalse(s.tapChannel(lobby), "the channel we are in does nothing")
        s.join(2, password: "wrong")
        s.debugLoad(["error id=781 msg=invalid\\schannel\\spassword"])
        XCTAssertEqual(s.retryPassword, 2, "a refused password asks again")
        XCTAssertNil(s.notice)

        let alex = s.tree[0].clients.first { $0.nickname == "Alex" }!
        s.toggleWhisperTarget(alex)
        XCTAssertEqual(s.whisperNames, ["Alex"])
        s.setWhispering(true)
        XCTAssertTrue(s.whispering)
        s.toggleWhisperTarget(alex)
        s.setWhispering(true)
        XCTAssertFalse(s.whispering, "no list, no whisper")
        s.setAway(true)
        XCTAssertTrue(s.away)
    }
}


/// The network changing while the app connects for the first time (Wi-Fi waking up): it tries again by itself.
final class FirstTryTests: XCTestCase {
    /// An address set aside for documents (RFC 5737): nothing answers there.
    private let nowhere = "192.0.2.1:9987"

    func testANetworkChangeWhileConnectingIsNotTheEnd() {
        let s = Session()
        s.connect(address: nowhere, nickname: "Test", password: "")
        let first = s.attempt
        for round in 1...2 {
            // Until this try has got as far as a connection to cut
            XCTAssertTrue(waitUntil(40) { s.debugDropConnection(); return s.attempt == first + round }, "round \(round): phase \(s.phase)")
            XCTAssertEqual(s.phase, .connecting, "round \(round)")
            XCTAssertNil(s.error, "round \(round)")
        }
        XCTAssertTrue(waitUntil(40) { s.debugDropConnection(); return s.phase == .idle }, "the third time it is told")
        XCTAssertNotNil(s.error)
        XCTAssertEqual(s.reconnecting, 0)
    }

    func testCancellingBetweenTwoTriesStays() {
        let s = Session()
        s.connect(address: nowhere, nickname: "Test", password: "")
        let first = s.attempt
        XCTAssertTrue(waitUntil(40) { s.debugDropConnection(); return s.attempt == first + 1 })
        s.disconnect()
        _ = waitUntil(2) { false }
        XCTAssertEqual(s.phase, .idle)
        XCTAssertNil(s.error)
    }
}

/// Found by using the finished app against a real server (see App/UITests).
final class AfterTheWalkTests: XCTestCase {
    private func onAServer() -> Session {
        let s = Session()
        s.debugLoad([
            "initserver virtualserver_name=Demo aclid=5",
            "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby|cid=2 cpid=0 channel_order=1 channel_name=Gaming",
            "notifycliententerview ctid=1 clid=5 client_nickname=Me client_type=0 client_unique_identifier=me|clid=6 client_nickname=Alex client_type=0 client_unique_identifier=alex|clid=7 client_nickname=Sam client_type=0 client_unique_identifier=sam",
        ])
        return s
    }
    private func person(_ s: Session, _ id: Int) throws -> ServerModel.Client { try XCTUnwrap(s.liveClient(id)) }

    func testAWhisperGoesToThePersonNotToTheirOldNumber() throws {
        let s = onAServer()
        s.toggleWhisperTarget(try person(s, 6))
        XCTAssertEqual(s.whisperList, [6]); XCTAssertEqual(s.whisperNames, ["Alex"])
        s.setWhispering(true)
        // Alex leaves: nobody is left to whisper to, and the button goes
        s.debugLoad(["notifyclientleftview cfid=1 ctid=0 reasonid=8 clid=6"])
        XCTAssertEqual(s.whisperList, []); XCTAssertFalse(s.canWhisper); XCTAssertFalse(s.whispering)
        // Someone else gets Alex's old number: not whispered to
        s.debugLoad(["notifycliententerview cfid=0 ctid=1 reasonid=0 clid=6 client_nickname=Mallory client_type=0 client_unique_identifier=mallory"])
        XCTAssertEqual(s.whisperList, [])
        // Alex is back under a new one
        s.debugLoad(["notifycliententerview cfid=0 ctid=1 reasonid=0 clid=9 client_nickname=Alex client_type=0 client_unique_identifier=alex"])
        XCTAssertEqual(s.whisperList, [9]); XCTAssertEqual(s.whisperNames, ["Alex"])
        s.toggleWhisperTarget(try person(s, 9))
        XCTAssertFalse(s.canWhisper)
    }

    func testTheNameIsTakenBackFromOurOldSelf() throws {
        let s = onAServer()
        s.debugLoad(["notifycliententerview cfid=0 ctid=1 reasonid=2 clid=8 client_nickname=Me1 client_type=0 client_unique_identifier=me"])
        let new = try person(s, 8), old = try person(s, 5), alex = try person(s, 6)
        XCTAssertEqual(Session.nameToTakeBack(leaving: [old], own: new, wanted: "Me"), "Me")
        // Someone else leaves, someone else had the name, or we have it already
        XCTAssertNil(Session.nameToTakeBack(leaving: [alex], own: new, wanted: "Me"))
        XCTAssertNil(Session.nameToTakeBack(leaving: [alex], own: new, wanted: "Alex"))
        XCTAssertNil(Session.nameToTakeBack(leaving: [old], own: new, wanted: "Me1"))
        XCTAssertNil(Session.nameToTakeBack(leaving: [old], own: nil, wanted: "Me"))
    }

    func testADeletedChannelIsNotWhisperedTo() throws {
        let s = onAServer()
        s.toggleWhisperChannel(try XCTUnwrap(s.channel(2)))
        XCTAssertTrue(s.canWhisper)
        s.debugLoad(["notifychanneldeleted cid=2 invokerid=7 invokername=Sam"])
        XCTAssertEqual(s.whisperChannels, []); XCTAssertFalse(s.canWhisper)
    }

    /// Each conversation has a list of its own: a short one opened after a long one isn't scrolled out of sight (as on iOS 27).
    func testAShortChatAfterALongOneIsSeen() throws {
        let s = onAServer()
        s.debugLoad((0..<60).map { "notifytextmessage targetmode=2 msg=line\\s\($0)\\sof\\sa\\slong\\stalk invokerid=6 invokername=Alex invokeruid=alex" })
        s.debugLoad(["notifytextmessage targetmode=1 target=5 msg=only\\sfor\\syou invokerid=7 invokername=Sam invokeruid=sam"])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene); window.frame = CGRect(x: 0, y: 0, width: 393, height: 700)
        let host = UIHostingController(rootView: ChatPane(message: .constant("")).environmentObject(s))
        window.rootViewController = host; window.makeKeyAndVisible(); defer { window.isHidden = true }
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        func list() -> UIScrollView? { all(host.view).compactMap { $0 as? UIScrollView }.first { $0.bounds.height > 200 } }
        guard waitUntil(10, { (list()?.contentOffset.y ?? 0) > 200 }) else { throw XCTSkip("no scroll view to look at: \(String(describing: list()?.contentOffset))") }
        s.openPrivate(7)
        XCTAssertEqual(s.chat.count, 1)
        waitUntil(2.5) { false }
        let l = try XCTUnwrap(list())
        print("LOOPBACK the short chat's place: \(l.contentOffset.y) of \(l.contentSize.height)")
        XCTAssertLessThan(l.contentOffset.y, 20, "the line is out of sight")
        XCTAssertLessThan(l.contentSize.height, 300)
    }

    func testAMessageThatCantBeSentIsKept() {
        let s = onAServer()      // made up: there is no connection behind it
        XCTAssertFalse(s.send("hello"))
        XCTAssertEqual(s.notice, "Not connected to the server.")
        XCTAssertTrue(s.send("   "), "nothing to send is nothing to keep")
        XCTAssertTrue(waitUntil(9) { s.notice == nil }, "a notice goes by itself")
    }

    func testOnlyNewsIsTold() {
        XCTAssertTrue(Session.worthTelling(2568, "pq-4"), "no permission")
        XCTAssertFalse(Session.worthTelling(0, "pq-4"))
        XCTAssertFalse(Session.worthTelling(1281, "ft-3"), "an empty folder is no error")
        XCTAssertFalse(Session.worthTelling(2568, "ft-3"), "the file browser says it itself")
        XCTAssertFalse(Session.worthTelling(2568, "quiet-1"))
    }

    func testGoodNewsStaysUntilItWasRead() {
        let s = onAServer()
        s.debugLoad(["error id=0 msg=ok return_code=token-use"])
        XCTAssertTrue(Session.goodNews.contains(s.notice ?? ""))
        XCTAssertTrue(waitUntil(9) { s.notice == nil })
    }
}
