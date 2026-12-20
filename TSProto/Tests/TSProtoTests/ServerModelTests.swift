import XCTest
@testable import TSProto

final class ServerModelTests: XCTestCase {
    func testChannelOrder() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("channellist cid=1 cpid=0 channel_order=0 channel_name=First|cid=3 cpid=0 channel_order=2 channel_name=Third|cid=2 cpid=0 channel_order=1 channel_name=Second|cid=4 cpid=2 channel_order=0 channel_name=Sub"))
        m.apply(try Commands.parse("notifycliententerview ctid=4 clid=7 client_nickname=Someone client_type=0|clid=8 client_nickname=Other client_type=0"))
        let tree = m.tree()
        XCTAssertEqual(tree.map { $0.channel.name }, ["First", "Second", "Third"])
        XCTAssertEqual(tree[1].children.first?.channel.name, "Sub")
        XCTAssertEqual(tree[1].children.count, 1)
        XCTAssertEqual(tree[1].children[0].clients.map { $0.nickname }, ["Other", "Someone"])
    }

    func testPeopleWhoSortTheSameKeepTheServersOrder() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby"))
        m.apply(try Commands.parse("notifycliententerview ctid=1 clid=9 client_nickname=Sam client_type=0 client_unique_identifier=a|clid=3 client_nickname=sam client_type=0 client_unique_identifier=b"))
        XCTAssertEqual(m.tree()[0].clients.map { $0.id }, [9, 3])
    }

    func testSpacers() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("channellist cid=1 cpid=0 channel_order=0 channel_name=[cspacer9]Games|cid=2 cpid=1 channel_order=0 channel_name=Sub|cid=3 cpid=0 channel_order=1 channel_name=[spacer0]---|cid=4 cpid=0 channel_order=3 channel_name=[*spacer1]x|cid=5 cpid=0 channel_order=4 channel_name=Plain"))
        let ch = { (id: Int) in m.channels[id]! }
        XCTAssertEqual(ch(1).spacer, ServerModel.Spacer(align: .center, text: "Games", repeats: false, line: nil))
        XCTAssertEqual(ch(1).displayName, "Games")
        XCTAssertNil(ch(2).spacer) // not at the top
        XCTAssertEqual(ch(3).spacer, ServerModel.Spacer(align: .left, text: "", repeats: false, line: .dashed))
        XCTAssertEqual(ch(4).spacer?.repeats, true)
        XCTAssertNil(ch(5).spacer)
        XCTAssertEqual(ch(5).displayName, "Plain")
    }

    func testChannelMovesAndDeletes() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("channellist cid=1 cpid=0 channel_order=0 channel_name=A|cid=2 cpid=0 channel_order=1 channel_name=B|cid=3 cpid=0 channel_order=2 channel_name=C|cid=4 cpid=3 channel_order=0 channel_name=C1"))
        // C moves to the front: A now follows it
        m.apply(try Commands.parse("notifychannelmoved cid=3 cpid=0 order=0"))
        XCTAssertEqual(m.tree().map { $0.channel.name }, ["C", "A", "B"])
        // Deleting a channel closes the gap, and takes its sub-channels
        m.apply(try Commands.parse("notifychanneldeleted cid=3"))
        XCTAssertEqual(m.tree().map { $0.channel.name }, ["A", "B"])
        XCTAssertNil(m.channels[4])
    }

    func testIconIdsAreUnsigned() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("channellist cid=1 cpid=0 channel_order=0 channel_name=A channel_icon_id=-1294967296"))
        XCTAssertEqual(m.channels[1]?.iconId, 3_000_000_000)
    }

    func testBannerOnlyFromTheAllowedKinds() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("channellist cid=1 cpid=0 channel_order=0 channel_name=A channel_banner_gfx_url=https://example.com/a.png|cid=2 cpid=0 channel_order=1 channel_name=B channel_banner_gfx_url=javascript:alert"))
        XCTAssertEqual(m.channels[1]?.bannerUrl, "https://example.com/a.png")
        XCTAssertEqual(m.channels[2]?.bannerUrl, "")
    }

    func testStreamsAndTalking() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("notifycliententerview ctid=1 clid=2 client_nickname=A client_type=0"))
        m.apply(try Commands.parse("notifystreamstarted id=abc clid=2"))
        XCTAssertEqual(m.streams[2], "abc")
        XCTAssertEqual(m.clients[2]?.streaming, true)
        m.apply(try Commands.parse("notifytalkstatuschange clid=2 status=1"))
        XCTAssertEqual(m.clients[2]?.talking, true)
        m.apply(try Commands.parse("notifystreamstopped id=abc"))
        XCTAssertNil(m.streams[2])
        XCTAssertEqual(m.clients[2]?.streaming, false)
        XCTAssertFalse(m.apply(try Commands.parse("somethingelse a=1")))
    }
}

/**
 Server groups as a TeamSpeak 6 server tells them (these lines are from one, shortened): only groups for people are
 offered, in the server's order; which ones we may change follows our own powers, which the server sends again
 whole when they change; the default group is never changed by hand; and a person's groups follow what the server says.
 */
final class ServerGroupsTests: XCTestCase {
    private func model() throws -> ServerModel {
        let m = ServerModel()
        func cmd(_ s: String) throws { m.apply(try Commands.parse(s)) }
        try cmd("initserver virtualserver_name=Test aclid=2 virtualserver_default_server_group=8")
        try cmd(
            "notifyservergrouplist sgid=1 name=Guest\\sServer\\sQuery type=2 iconid=0 sortid=0 n_member_addp=0 n_member_removep=0" +
                "|sgid=3 name=Server\\sAdmin type=0 iconid=300 sortid=0 n_member_addp=75 n_member_removep=75" +
                "|sgid=6 name=Server\\sAdmin type=1 iconid=300 sortid=0 n_member_addp=75 n_member_removep=75" +
                "|sgid=7 name=Normal type=1 iconid=0 sortid=0 n_member_addp=60 n_member_removep=60" +
                "|sgid=8 name=Guest type=1 iconid=0 sortid=0 n_member_addp=0 n_member_removep=0"
        )
        try cmd(
            "notifycliententerview cfid=0 ctid=1 reasonid=0 clid=2 client_nickname=Jamie client_database_id=233 client_servergroups=8 client_type=0" +
                "|clid=3 client_nickname=Lee client_database_id=234 client_servergroups=8 client_type=0"
        )
        try cmd(
            "notifychannelgrouplist cgid=1 name=Channel\\sAdmin type=0 iconid=100 sortid=0 n_member_addp=50 n_member_removep=50" +
                "|cgid=5 name=Channel\\sAdmin type=1 iconid=100 sortid=0 n_member_addp=50 n_member_removep=50" +
                "|cgid=6 name=Operator type=1 iconid=200 sortid=0 n_member_addp=30 n_member_removep=30" +
                "|cgid=7 name=Voice type=1 iconid=600 sortid=0 n_member_addp=25 n_member_removep=25" +
                "|cgid=8 name=Guest type=1 iconid=0 sortid=0 n_member_addp=0 n_member_removep=0"
        )
        try cmd("notifyclientneededpermissions permid=182 permvalue=200000|permid=248 permvalue=25")
        return m
    }

    func testOnlyGroupsForPeopleInTheServersOrder() throws {
        XCTAssertEqual(try model().serverGroupChoices().map { $0.group.id }, [6, 7, 8])
    }

    func testAGuestCanChangeNone() throws {
        XCTAssertEqual(try model().serverGroupChoices().filter { $0.canAdd || $0.canRemove }, [])
    }

    func testAnAdminsPowersReachTheirGroupsButNotTheDefaultOne() throws {
        let m = try model()
        // Made an admin: the server sends what changed
        m.apply(try Commands.parse("notifyclientneededpermissions permid=170 permvalue=75|permid=172 permvalue=75|permid=248 permvalue=75"))
        var choices = [Int: ServerModel.GroupChoice]()
        for c in m.serverGroupChoices() { choices[c.group.id] = c }
        XCTAssertTrue(choices[6]!.canAdd && choices[6]!.canRemove)
        XCTAssertTrue(choices[7]!.canAdd && choices[7]!.canRemove)
        XCTAssertTrue(!choices[8]!.canAdd && !choices[8]!.canRemove)
        // And no longer: the powers come back as 0
        m.apply(try Commands.parse("notifyclientneededpermissions permid=170 permvalue=0|permid=172 permvalue=0|permid=248 permvalue=25"))
        XCTAssertEqual(m.serverGroupChoices().filter { $0.canAdd || $0.canRemove }, [])
    }

    func testAPowerBelowTheNeededOneIsntEnough() throws {
        let m = try model()
        m.apply(try Commands.parse("notifyclientneededpermissions permid=170 permvalue=60|permid=172 permvalue=50"))
        let normal = m.serverGroupChoices().first { $0.group.id == 7 }!
        XCTAssertTrue(normal.canAdd)
        XCTAssertFalse(normal.canRemove)
        XCTAssertFalse(m.serverGroupChoices().first { $0.group.id == 6 }!.canAdd)
    }

    func testChannelGroupsAreForPeopleOnly() throws {
        XCTAssertEqual(try model().channelGroupChoices().map { $0.id }, [5, 6, 7, 8])
    }

    func testSwitchingAChannelGroupNeedsBothPowers() throws {
        let m = try model()
        var groups = [Int: ServerModel.Group]()
        for g in m.channelGroupChoices() { groups[g.id] = g }
        // A channel's operator: enough for Voice (25), not to make anyone a channel admin (50)
        m.apply(try Commands.parse("notifyclientneededpermissions permid=170 permvalue=30|permid=172 permvalue=30"))
        let powers = m.groupPowers
        XCTAssertTrue(powers.canSwitch(from: groups[8], to: groups[7]!))
        XCTAssertFalse(powers.canSwitch(from: groups[8], to: groups[5]!))
        // Nor take it from one
        XCTAssertFalse(powers.canSwitch(from: groups[5], to: groups[8]!))
        // A guest's powers: none
        XCTAssertFalse(ServerModel.GroupPowers().canSwitch(from: groups[8], to: groups[7]!))
    }

    func testAChannelGroupInAnotherChannelIsntTheOneShown() throws {
        let m = try model()
        m.apply(try Commands.parse("notifyclientchannelgroupchanged invokerid=2 cgid=5 cid=9 clid=3 cgi=9"))
        XCTAssertEqual(m.clients[3]?.channelGroup, 0)
        let here = m.clients[3]!.channel
        m.apply(try Commands.parse("notifyclientchannelgroupchanged invokerid=2 cgid=7 cid=\(here) clid=3 cgi=\(here)"))
        XCTAssertEqual(m.clients[3]?.channelGroup, 7)
    }

    func testAPersonsGroupsFollowTheServer() throws {
        let m = try model()
        XCTAssertEqual(m.clients[3]?.databaseId, 234)
        m.apply(try Commands.parse("notifyservergroupclientadded invokerid=2 sgid=7 clid=3 name=Lee"))
        m.apply(try Commands.parse("notifyclientupdated clid=3 client_servergroups=7"))
        XCTAssertEqual(m.clients[3]?.serverGroups, [7])
        m.apply(try Commands.parse("notifyservergroupclientdeleted invokerid=2 sgid=7 clid=3 name=Lee"))
        m.apply(try Commands.parse("notifyclientupdated clid=3 client_servergroups=8"))
        XCTAssertEqual(m.clients[3]?.serverGroups, [8])
    }

    func testBadgesInTheAppsOrder() throws {
        let m = try model()
        m.apply(try Commands.parse("notifyclientupdated clid=3 client_servergroups=6,8 client_channel_group_id=7 client_icon_id=555"))
        XCTAssertEqual(m.badges(m.clients[3]!), [600, 300, 555])
    }

    /// Which channels we may create, from the permissions a TeamSpeak 6 server lists (only those we have).
    func testWhatChannelsWeMayCreate() throws {
        let m = ServerModel()
        XCTAssertEqual(m.channelCreatePowers, ServerModel.ChannelCreatePowers())
        XCTAssertTrue(m.channelCreatePowers.any) // not said yet: offered, the server decides
        // A guest on the test server: temporary channels only, last in their place
        m.apply(try Commands.parse("notifyclientneededpermissions permid=94 permvalue=1|permid=95 permvalue=1|permid=97 permvalue=1"))
        XCTAssertEqual(m.channelCreatePowers, ServerModel.ChannelCreatePowers(known: true, temporary: true))
        // Nothing to create: taken away (0)
        m.apply(try Commands.parse("notifyclientneededpermissions permid=94 permvalue=0"))
        XCTAssertFalse(m.channelCreatePowers.any)
        // An admin: everything
        m.apply(try Commands.parse("notifyclientneededpermissions permid=91 permvalue=1|permid=92 permvalue=1|permid=93 permvalue=1|permid=94 permvalue=1|permid=105 permvalue=1"))
        XCTAssertEqual(m.channelCreatePowers, ServerModel.ChannelCreatePowers(known: true, permanent: true, semiPermanent: true, temporary: true, child: true, sortOrder: true))
    }

    /**
     As a TeamSpeak 6 server tells it (seen on the test server): the whole set after connecting, then only what
     changed. Entering one's own new temporary channel gives the channel admin's powers, leaving takes them (0):
     creating channels, which the server group gives, stays.
     */
    func testLaterListsAreOnlyWhatChanged() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("notifyclientneededpermissions permid=94 permvalue=1|permid=95 permvalue=1|permid=248 permvalue=25"))
        m.apply(try Commands.parse("notifyclientneededpermissions permid=170 permvalue=50|permid=172 permvalue=50|permid=114 permvalue=1"))
        XCTAssertTrue(m.channelCreatePowers.temporary)
        XCTAssertEqual(m.groupPowers, ServerModel.GroupPowers(add: 50, remove: 50))
        m.apply(try Commands.parse("notifyclientneededpermissions permid=170 permvalue=0|permid=172 permvalue=0|permid=114 permvalue=0"))
        XCTAssertTrue(m.channelCreatePowers.temporary)
        XCTAssertEqual(m.groupPowers, ServerModel.GroupPowers(add: 0, remove: 0))
    }
}
