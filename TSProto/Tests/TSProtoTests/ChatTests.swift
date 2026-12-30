import XCTest
@testable import TSProto

final class ChatTests: XCTestCase {
    private func setup() throws -> (ServerModel, Chat) {
        let m = ServerModel()
        let chat = Chat()
        func feed(_ s: String) throws {
            let c = try Commands.parse(s)
            chat.handle(c, m)
            m.apply(c)
        }
        try feed("initserver virtualserver_name=Test aclid=1")
        try feed("channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby|cid=2 cpid=0 channel_order=1 channel_name=[cspacer9]Games|cid=3 cpid=0 channel_order=2 channel_name=Music")
        try feed("notifycliententerview ctid=1 reasonid=0 clid=1 client_nickname=Me client_type=0 client_unique_identifier=me=")
        try feed("notifycliententerview ctid=2 reasonid=0 clid=2 client_nickname=Alex client_type=0 client_unique_identifier=alex=")
        chat.clear()
        return (m, chat)
    }

    private func lines(_ chat: Chat, _ cid: Int) -> [String] {
        chat.entries(.channel(cid)).map { e in
            if let event = e.event { return event.map { $0.bold ? "<\($0.text)>" : $0.text }.joined() }
            return "\(e.senderName): \(e.text)"
        }
    }

    func testJoinAndLeaveLines() throws {
        let (m, chat) = try setup()
        func feed(_ s: String) throws {
            let c = try Commands.parse(s)
            chat.handle(c, m)
            m.apply(c)
        }
        try feed("notifyclientmoved ctid=1 reasonid=0 clid=2")
        try feed("notifycliententerview ctid=1 reasonid=0 cfid=0 clid=3 client_nickname=Sam client_type=0")
        try feed("notifyclientmoved ctid=3 reasonid=1 clid=3 invokername=Admin")
        try feed("notifyclientleftview cfid=1 ctid=0 reasonid=8 reasonmsg=bye clid=2")
        try feed("notifycliententerview ctid=1 reasonid=0 clid=4 client_nickname=Bot client_type=1")
        // There before us (reason 2): not "connected"
        try feed("notifycliententerview ctid=1 reasonid=2 cfid=0 clid=8 client_nickname=Early client_type=0")
        try feed("notifyclientmoved ctid=3 reasonid=1 clid=1 invokername=Admin")
        XCTAssertEqual(lines(chat, 1), [
            "<Alex> joined coming from <Games>",
            "<Sam> connected",
            "<Sam> was moved to <Music> by <Admin>",
            "<Alex> disconnected (bye)",
        ])
        XCTAssertEqual(lines(chat, 3), ["You were moved to <Music> by <Admin>"])
    }

    func testMessagesAndPrivateChats() throws {
        let (m, chat) = try setup()
        func feed(_ s: String) throws -> Chat.Result {
            let c = try Commands.parse(s)
            let r = chat.handle(c, m)
            m.apply(c)
            return r
        }
        _ = try feed("notifytextmessage targetmode=2 msg=Hello invokerid=2 invokername=Alex invokeruid=alex=")
        let pm = try feed("notifytextmessage targetmode=1 msg=Hi\\syou invokerid=2 invokername=Alex invokeruid=alex=")
        XCTAssertEqual(pm.message?.key, .privateChat("alex="))
        chat.sendingPrivate(2, "alex=")
        _ = try feed("notifytextmessage targetmode=1 msg=Hey target=2 invokerid=1 invokername=Me invokeruid=me=")
        _ = try feed("notifytextmessage targetmode=3 msg=Server\\swide invokerid=2 invokername=Alex")
        let poke = try feed("notifyclientpoke msg=Look invokerid=2 invokername=Alex invokeruid=alex=").poke
        XCTAssertEqual(lines(chat, 1), ["Alex: Hello"])
        XCTAssertEqual(chat.entries(.privateChat("alex=")).map { $0.text }, ["Hi you", "Hey"])
        XCTAssertTrue(chat.entries(.privateChat("alex=")).last?.outgoing ?? false)
        XCTAssertEqual(chat.privateNames["alex="], "Alex")
        XCTAssertEqual(chat.keys().count, 2) // the channel and the private chat: nothing for the whole server
        XCTAssertNotNil(poke)
        XCTAssertEqual(poke?.text, "Look")
    }

    func testOnlyTheLatestLinesAreKept() throws {
        let (m, _) = try setup()
        let chat = Chat(keep: 3)
        for n in 1...5 {
            chat.handle(try Commands.parse("notifytextmessage targetmode=2 msg=M\(n) invokerid=2 invokername=Alex"), m)
        }
        XCTAssertEqual(chat.entries(.channel(1)).map { $0.text }, ["M3", "M4", "M5"])
    }

    func testRestoredLinesComeFirst() throws {
        let (m, _) = try setup()
        let chat = Chat()
        chat.handle(try Commands.parse("notifytextmessage targetmode=2 msg=New invokerid=2 invokername=Alex"), m)
        chat.restore([(.channel(1), [Chat.Entry(id: 99, time: 1, senderId: 7, senderName: "Old", text: "Before")])])
        let entries = chat.entries(.channel(1))
        XCTAssertEqual(entries.map { $0.text }, ["Before", "New"])
        XCTAssertEqual(entries[0].senderId, 0) // yesterday's ids are someone else's
        XCTAssertNotEqual(entries[0].id, 99)
    }

    func testChannelLabelsLeaveOutSpacerTags() {
        XCTAssertEqual(Chat.channelLabel("[cspacer9]Games"), "Games")
        XCTAssertEqual(Chat.channelLabel("Lobby"), "Lobby")
        XCTAssertEqual(Chat.channelLabel(nil), "another channel")
        XCTAssertEqual(Chat.channelLabel("[spacer1]"), "[spacer1]")
    }

    func testMessageFormatting() {
        typealias Span = MessageText.Span
        XCTAssertEqual(
            MessageText.parse("See https://example.com/a."),
            [Span(text: "See "), Span(text: "https://example.com/a", link: "https://example.com/a"), Span(text: ".")]
        )
        XCTAssertEqual(
            MessageText.parse("[URL=https://example.com]site[/URL] and [URL]https://x.org[/URL]"),
            [Span(text: "site", link: "https://example.com"), Span(text: " and "), Span(text: "https://x.org", link: "https://x.org")]
        )
        XCTAssertEqual(
            MessageText.parse("a [b]bold[/b] *it* ++u++ [color=red]red[/color]"),
            [
                Span(text: "a "), Span(text: "bold", bold: true), Span(text: " "), Span(text: "it", italic: true),
                Span(text: " "), Span(text: "u", underline: true), Span(text: " red"),
            ]
        )
        XCTAssertEqual(MessageText.plain("[b]Hi[/b] there"), "Hi there")
    }

    func testMarksNestAndEmptyOnesAreText() {
        typealias Span = MessageText.Span
        XCTAssertEqual(
            MessageText.parse("**bold *and italic***"),
            [Span(text: "bold *and italic", bold: true), Span(text: "*")]
        )
        XCTAssertEqual(MessageText.parse("a ~~gone~~ b"), [Span(text: "a "), Span(text: "gone", strike: true), Span(text: " b")])
        XCTAssertEqual(MessageText.plain("2 * 3 = 6"), "2 * 3 = 6")
        XCTAssertEqual(MessageText.plain("****"), "****")
    }
}
