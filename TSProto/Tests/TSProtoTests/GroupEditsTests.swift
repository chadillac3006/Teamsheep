import XCTest
@testable import TSProto

final class GroupEditsTests: XCTestCase {
    func testCommands() throws {
        let add = try Commands.parse(GroupEdits.addToServerGroup(groupId: 7, databaseId: 42))
        XCTAssertEqual(add.name, "servergroupaddclient")
        XCTAssertEqual(add.params["sgid"], "7"); XCTAssertEqual(add.params["cldbid"], "42")
        let del = try Commands.parse(GroupEdits.removeFromServerGroup(groupId: 7, databaseId: 42))
        XCTAssertEqual(del.name, "servergroupdelclient")
        let cg = try Commands.parse(GroupEdits.setChannelGroup(groupId: 5, channelId: 3, databaseId: 42))
        XCTAssertEqual(cg.name, "setclientchannelgroup")
        XCTAssertEqual(cg.params["cgid"], "5"); XCTAssertEqual(cg.params["cid"], "3"); XCTAssertEqual(cg.params["cldbid"], "42")
    }
}
