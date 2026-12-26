import XCTest
@testable import TSProto

final class ChannelEditsTests: XCTestCase {
    private func channel() -> ServerModel.Channel {
        let m = ServerModel()
        _ = m.apply(try! Commands.parse("channellist cid=5 cpid=0 channel_order=2 channel_name=Room channel_flag_password=1 channel_codec=4 channel_codec_quality=6"))
        return m.channels[5]!
    }

    func testCreating() {
        let s = ChannelEdits.Settings(name: " Squad 3 ", description: "For [b]us[/b]", kind: .semiPermanent, password: true, newPassword: "pw",
                                      codec: 5, quality: 10, maxClients: 8, parent: 2, after: 7)
        XCTAssertEqual(ChannelEdits.create(s).line,
            "channelcreate channel_name=Squad\\s3 cpid=2 channel_order=7 channel_description=For\\s[b]us[\\/b] channel_codec=5"
            + " channel_codec_quality=10 channel_password=\(Commands.escape(Crypto.hashPassword("pw"))) channel_flag_semi_permanent=1"
            + " channel_flag_maxclients_unlimited=0 channel_maxclients=8")
        XCTAssertEqual(ChannelEdits.create(ChannelEdits.Settings(name: "T", kind: .temporary)).line,
            "channelcreate channel_name=T channel_order=0 channel_codec=4 channel_codec_quality=6 channel_flag_maxclients_unlimited=1")
        XCTAssertEqual(ChannelEdits.create(ChannelEdits.Settings(name: "T", kind: .temporary, after: -1)).line,
            "channelcreate channel_name=T channel_codec=4 channel_codec_quality=6 channel_flag_maxclients_unlimited=1")
    }

    func testEditingSendsOnlyWhatChanged() {
        let ch = channel()
        let same = ChannelEdits.settings(of: ch)
        XCTAssertTrue(ch.hasPassword)
        XCTAssertEqual(ChannelEdits.edits(ch, same), [])
        var blank = same; blank.newPassword = ""
        XCTAssertEqual(ChannelEdits.edits(ch, blank), [], "a blank password field keeps the password")
        var renamed = same; renamed.name = "Hall"; renamed.kind = .semiPermanent; renamed.password = false
        XCTAssertEqual(ChannelEdits.edits(ch, renamed).map { $0.line },
            ["channeledit cid=5 channel_name=Hall channel_flag_semi_permanent=1 channel_flag_permanent=0 channel_password="])
        var moved = same; moved.maxClients = 4; moved.parent = 9; moved.after = 12
        XCTAssertEqual(ChannelEdits.edits(ch, moved).map { $0.line },
            ["channeledit cid=5 channel_flag_maxclients_unlimited=0 channel_maxclients=4", "channelmove cid=5 cpid=9 order=12"])
    }

    func testDeleteAndDescription() {
        XCTAssertEqual(ChannelEdits.delete(channel()).line, "channeldelete cid=5 force=1")
        XCTAssertEqual(ChannelEdits.description(5).line, "channelgetdescription cid=5")
    }
}
