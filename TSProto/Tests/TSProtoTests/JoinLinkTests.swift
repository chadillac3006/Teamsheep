import XCTest
@testable import TSProto

final class JoinLinkTests: XCTestCase {
    func testTeamSpeak3Links() {
        XCTAssertEqual(JoinLink.parse("ts3server://ts.example.com"), JoinLink(address: "ts.example.com"))
        XCTAssertEqual(
            JoinLink.parse("ts3server://ts.example.com?port=9988&nickname=Lee&password=s3cr+t&channel=Games%2FRaid&channelpassword=x%20y&token=ABC%3D"),
            JoinLink(address: "ts.example.com:9988", nickname: "Lee", password: "s3cr+t", channel: "Games/Raid", channelPassword: "x y", token: "ABC="))
        XCTAssertEqual(JoinLink.parse("ts3server://ts.example.com:9000?port=9988")?.address, "ts.example.com:9000")
        XCTAssertNil(JoinLink.parse("ts3server://ts.example.com?port=abc"))
        XCTAssertEqual(JoinLink.parse("ts3server://ts.example.com?cid=12")?.channel, "/12")
        XCTAssertEqual(JoinLink.parse("ts3server://[2001:db8::1]?port=9988")?.address, "[2001:db8::1]:9988")
        XCTAssertEqual(JoinLink.parse("ts3server://myclan/")?.address, "myclan")
    }

    func testTeamSpeakLinks() {
        XCTAssertEqual(JoinLink.parse("teamspeak://connect?address=ts.example.com:9987&nickname=Lee")?.address, "ts.example.com:9987")
        XCTAssertEqual(JoinLink.parse("TeamSpeak://ts.example.com")?.address, "ts.example.com")
    }

    func testTmspkLinks() {
        let invite = JoinLink(address: "", invite: "Ab3dE9xY")
        XCTAssertEqual(JoinLink.parse("https://tmspk.gg/Ab3dE9xY"), invite)
        XCTAssertEqual(JoinLink.parse("tmspk.gg/Ab3dE9xY/"), invite)
        XCTAssertEqual(JoinLink.parse("teamspeak://invite=Ab3dE9xY"), invite)
        XCTAssertTrue(JoinLink.isLink("https://tmspk.gg/Ab3dE9xY"))
        XCTAssertNil(JoinLink.parse("teamspeak://invite=no spaces"))
        XCTAssertNil(JoinLink.parse("https://tmspk.gg/"))
        XCTAssertEqual(JoinLink.parse("https://tmspk.gg/s=ts.example.com?port=9988&nickname=Lee")?.address, "ts.example.com:9988")
        XCTAssertFalse(JoinLink.isLink("https://tmspk.gg.example.com/x"))
    }

    func testNotLinks() {
        XCTAssertNil(JoinLink.parse("https://ts.example.com"))
        XCTAssertNil(JoinLink.parse("ts3server://"))
        XCTAssertNil(JoinLink.parse("ts3server://two words"))
        XCTAssertTrue(JoinLink.isLink(" ts3server://x"))
        XCTAssertFalse(JoinLink.isLink("http://x"))
        XCTAssertEqual(JoinLink.parse("ts3server://x?nickname=" + String(repeating: "a", count: 50))?.nickname.count, 30)
    }
}

final class InvitesTests: XCTestCase {
    private let now = 1_800_000_000
    // As the invite service answers (made-up server)
    private func answer(_ address: String = "ts.example.com:9987", type: String = "server", channel: String = "5", expires: Int? = nil) -> String {
        "{\"id\":\"Ab3dE9xY\",\"type\":\"\(type)\",\"expires\":\(expires ?? now + 86_400),\"address\":\"\(address)\",\"name\":\"Friends\",\"channel_id\":\"\(channel)\",\"channel_name\":\"[cspacer1]Games\"}"
    }

    func testParsing() {
        XCTAssertEqual(Invites.parse(answer(), now: now), Invites.Invite(address: "ts.example.com", name: "Friends", channelId: 5, channelName: "Games"))
        XCTAssertEqual(Invites.parse(answer("203.0.113.5:9987"), now: now)?.address, "203.0.113.5:9987")
        XCTAssertEqual(Invites.parse(answer("ts.example.com:9988"), now: now)?.address, "ts.example.com:9988")
        XCTAssertNil(Invites.parse(answer(channel: "0"), now: now)?.channelId)
        XCTAssertNil(Invites.parse(answer(), now: now + 2 * 86_400), "expired")
        XCTAssertNil(Invites.parse(answer(type: "contact"), now: now))
        XCTAssertNil(Invites.parse(answer(""), now: now))
        XCTAssertNil(Invites.parse("<html>", now: now))
    }

    func testResolving() throws {
        let link = try XCTUnwrap(JoinLink.parse("https://tmspk.gg/Ab3dE9xY"))
        var asked = [String]()
        let found = try Invites.resolve(link) { asked.append($0); return self.answer(expires: 0) }
        XCTAssertEqual(asked, ["Ab3dE9xY"])
        XCTAssertEqual(found, JoinLink(address: "ts.example.com", channel: "/5", serverName: "Friends", channelName: "Games"))
        XCTAssertNil(try Invites.resolve(link) { _ in nil })
        XCTAssertThrowsError(try Invites.resolve(link) { _ in throw TSProtoError("offline") })
        let plain = JoinLink(address: "ts.example.com")
        XCTAssertEqual(try Invites.resolve(plain) { _ in XCTFail("not asked"); return nil }, plain)
    }
}
