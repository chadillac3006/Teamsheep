import Foundation

/// The commands that put people in server groups and take them out, and give them a channel group in a channel
/// (the server decides who may: see `ServerModel.groupPowers`).
public enum GroupEdits {
    public static func addToServerGroup(groupId: Int, databaseId: Int) -> String {
        Commands.build("servergroupaddclient", ("sgid", groupId), ("cldbid", databaseId))
    }

    public static func removeFromServerGroup(groupId: Int, databaseId: Int) -> String {
        Commands.build("servergroupdelclient", ("sgid", groupId), ("cldbid", databaseId))
    }

    public static func setChannelGroup(groupId: Int, channelId: Int, databaseId: Int) -> String {
        Commands.build("setclientchannelgroup", ("cgid", groupId), ("cid", channelId), ("cldbid", databaseId))
    }
}
