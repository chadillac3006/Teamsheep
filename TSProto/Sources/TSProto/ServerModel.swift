import Foundation

/// What we know about the server: channels, who is where, who is talking. Fed with every command (on one queue).
public final class ServerModel {
    // TeamSpeak's numbers for i_group_member_add_power and i_group_member_remove_power, as a TeamSpeak 6 server
    // tells them (in notifyclientneededpermissions, and as failed_permid when one falls short)
    static let groupMemberAddPower = 170
    static let groupMemberRemovePower = 172

    // Creating channels, numbered the same way (a TeamSpeak 6 server lists only the ones we have)
    static let channelCreateChild = 91
    static let channelCreatePermanent = 92
    static let channelCreateSemiPermanent = 93
    static let channelCreateTemporary = 94
    static let channelCreateWithSortOrder = 105

    // Java's \S, \d and \w are ASCII only; ICU's are Unicode, so the classes are spelled out to behave the same.
    fileprivate static let banner = Rx.make(#"\A(https|ts3image)://[^ \t\n\x0B\f\r]{1,500}\z"#, [.caseInsensitive])
    fileprivate static let mytsAvatar = Rx.make(#"\A(?:[0-9]+,)?(https://storage\.googleapis\.com/ts-sys-myts-avatars/[A-Za-z0-9-]{1,64}/[0-9]{1,20})\z"#)
    fileprivate static let spacerPattern = Rx.make(#"\A\[([^\]]*)spacer[^\]]*\](.*)\z"#)
    fileprivate static let spacerPrefix = Rx.make(#"\A\[.*spacer.*\]"#, [.caseInsensitive])
    fileprivate static let groupName = Rx.make(#"\A(sgid|cgid)=([0-9]+)\z"#)
    fileprivate static let avatarHash = Rx.make(#"\A[a-p]{32,128}\z"#)
    fileprivate static let lines: [String: Spacer.Line] = [
        "---": .dashed, "...": .dotted, "-.-": .dashed,
        "___": .solid, "-..": .dotted, "": .solid,
    ]

    public struct Channel: Equatable {
        public var id: Int
        public var parent: Int
        public var order: Int // the channel this one comes after among its siblings (0 = first)
        public var name: String
        public var topic = ""
        public var isDefault = false
        public var hasPassword = false
        public var codec = 4 // 4 = Opus Voice, 5 = Opus Music
        public var codecQuality = 6 // 0 - 10
        public var neededTalkPower = 0
        public var maxClients = -1 // -1 = unlimited
        public var permanent = true
        public var semiPermanent = false
        public var iconId: Int64 = 0
        public var description = ""
        public var bannerUrl = "" // https:// or ts3image:// ("" = none)
        public var bannerMode = 0

        public init(id: Int, parent: Int, order: Int, name: String) {
            self.id = id; self.parent = parent; self.order = order; self.name = name
        }

        /// A spacer as TeamSpeak decides it: a top-level permanent channel named `[<kind>spacer<anything>]<text>`.
        public var spacer: Spacer? {
            if parent != 0 || !permanent { return nil }
            guard let m = Rx.first(ServerModel.spacerPattern, in: name) else { return nil }
            let kind = m[1]
            let text = m[2]
            let align: Spacer.Align = kind == "c" ? .center : (kind == "r" ? .right : .left)
            let line = ServerModel.lines[text]
            return Spacer(align: align, text: line != nil ? "" : text, repeats: kind == "*" && line == nil, line: line)
        }

        /// The name without a spacer's [...spacer...] prefix.
        public var displayName: String { Rx.replace(ServerModel.spacerPrefix, in: name, with: "") }
    }

    /// How a spacer channel is drawn: text placed left/centre/right (or repeated across), or a line.
    public struct Spacer: Equatable {
        public enum Align { case left, center, right }
        public enum Line { case solid, dashed, dotted }
        public var align: Align
        public var text: String
        public var repeats: Bool
        public var line: Line?
    }

    public struct Client: Equatable {
        public var id: Int
        public var channel: Int
        public var nickname: String
        public var uid = ""

        public init(id: Int, channel: Int, nickname: String) {
            self.id = id; self.channel = channel; self.nickname = nickname
        }
        public var type = 0 // 1 = ServerQuery (not shown)
        public var away = false
        public var awayMessage = ""
        public var inputMuted = false
        public var outputMuted = false
        public var inputHardware = true
        public var outputHardware = true
        public var talkPower = 0
        public var isTalker = false
        public var prioritySpeaker = false
        public var talking = false
        public var serverGroups: [Int] = []
        public var databaseId = 0 // the server's lasting number for their identity: groups are given by it
        public var channelGroup = 0
        public var iconId: Int64 = 0
        public var avatar = "" // the avatar's hash ("" = none)
        public var avatarName = "" // the avatar file's name, when the server says it
        public var myTeamSpeakAvatar = "" // a myTeamSpeak picture's address ("" = none)
        public var streaming = false // sharing their screen or camera
        public var description = ""
        public var country = ""
        public var platform = ""
        public var version = ""
    }

    /**
     A server or channel group: its name and icon, and its place in the order. Its `type`: 0 a template, 1 a group
     for people, 2 one for query logins. The powers needed to put someone in it or take them out (TeamSpeak's
     i_group_needed_member_add_power and _remove_power).
     */
    public struct Group: Equatable {
        public var id: Int
        public var name: String
        public var iconId: Int64
        public var sortId: Int
        public var type = 1
        public var neededAddPower = 0
        public var neededRemovePower = 0
    }

    /// A server group as a person's groups can be changed: whether our permissions let us put someone in it, or take them out.
    public struct GroupChoice: Equatable {
        public var group: Group
        public var canAdd: Bool
        public var canRemove: Bool
    }

    /**
     Our powers to put people in groups and take them out (TeamSpeak's i_group_member_add_power and _remove_power),
     where we are now: a channel group can raise them in its channel. None (0) is never enough.
     */
    public struct GroupPowers: Equatable {
        public var add = 0
        public var remove = 0

        public init(add: Int = 0, remove: Int = 0) {
            self.add = add
            self.remove = remove
        }

        public func canAdd(_ g: Group) -> Bool { add > 0 && add >= g.neededAddPower }
        public func canRemove(_ g: Group) -> Bool { remove > 0 && remove >= g.neededRemovePower }

        /// Someone's channel group changed from [from] to [to]: the one is taken, the other given.
        public func canSwitch(from: Group?, to: Group) -> Bool {
            canAdd(to) && (from == nil || canRemove(from!))
        }
    }

    /**
     What kinds of channel we may create, and how (`known` false: the server hasn't said yet, so creating is offered
     and the server's answer decides). `child`: inside another channel; `sortOrder`: at a chosen place among its
     neighbours, else it goes last.
     */
    public struct ChannelCreatePowers: Equatable {
        public var known = false
        public var permanent = false
        public var semiPermanent = false
        public var temporary = false
        public var child = false
        public var sortOrder = false

        public init(known: Bool = false, permanent: Bool = false, semiPermanent: Bool = false, temporary: Bool = false, child: Bool = false, sortOrder: Bool = false) {
            self.known = known
            self.permanent = permanent
            self.semiPermanent = semiPermanent
            self.temporary = temporary
            self.child = child
            self.sortOrder = sortOrder
        }

        public var any: Bool { !known || permanent || semiPermanent || temporary }
    }

    /// A channel with its sub-channels and the people in it, in the server's order.
    public struct Node {
        public var channel: Channel
        public var clients: [Client]
        public var children: [Node]
    }

    public private(set) var serverName = ""
    public private(set) var welcomeMessage = ""
    public private(set) var ownClientId = 0

    /// Everything the server told about itself (virtualserver_*: welcome message, banner, version...).
    public var serverVars = [String: String]()

    public var channels = OrderedDict<Int, Channel>()
    public var serverGroups = [Int: Group]()
    /// Running streams: whose (client id) and its id.
    public var streams = [Int: String]()
    public var channelGroups = [Int: Group]()
    public var clients = OrderedDict<Int, Client>()

    /**
     Our own permissions the server tells (by number): the ones the app needs to know what it may do. A TeamSpeak 6
     server sends the whole set once, after connecting, and then only what changed (0 for one taken away, such as a
     channel group's powers when leaving its channel), so each list is merged into what's known. Absent is none.
     */
    public var ownPermissions = [Int: Int]()

    public init() {}

    public var ownClient: Client? { clients[ownClientId] }
    public var ownChannel: Channel? { ownClient.flatMap { channels[$0.channel] } }

    public func clear() {
        serverName = ""
        welcomeMessage = ""
        ownClientId = 0
        serverVars.removeAll()
        channels.removeAll()
        clients.removeAll()
        serverGroups.removeAll()
        channelGroups.removeAll()
        streams.removeAll()
        ownPermissions.removeAll()
    }

    private func nowMillisText() -> String { String(Int64(Date().timeIntervalSince1970 * 1000)) }

    private func takeServerVars(_ cmd: Command) {
        for (k, v) in cmd.params where k.hasPrefix("virtualserver_") { serverVars[k] = v }
        if cmd["virtualserver_uptime"] != nil { serverVars["received_at"] = nowMillisText() }
    }

    /// Returns true when something shown changed.
    @discardableResult
    public func apply(_ cmd: Command) -> Bool {
        if let m = Rx.first(ServerModel.groupName, in: cmd.name) {
            var first = cmd.groups.first ?? [:]
            first[m[1]] = m[2]
            let merged = Command(name: cmd.name, groups: [first] + Array(cmd.groups.dropFirst()))
            if m[1] == "sgid" {
                serverGroups = readGroups(serverGroups, "sgid", merged)
            } else {
                channelGroups = readGroups(channelGroups, "cgid", merged)
            }
            return true
        }
        switch cmd.name {
        case "initserver":
            ownClientId = Int(cmd["aclid"] ?? "") ?? 0
            serverName = cmd["virtualserver_name"] ?? ""
            welcomeMessage = cmd["virtualserver_welcomemessage"] ?? ""
            takeServerVars(cmd)
        case "notifyservergrouplist", "servergrouplist":
            serverGroups = readGroups(serverGroups, "sgid", cmd)
        case "notifychannelgrouplist", "channelgrouplist":
            channelGroups = readGroups(channelGroups, "cgid", cmd)
        case "notifyclientneededpermissions":
            for g in cmd.groups {
                guard let id = Int(g["permid"] ?? ""), let value = Int(g["permvalue"] ?? "") else { continue }
                ownPermissions[id] = value
            }
        case "notifyservergroupclientadded", "notifyservergroupclientdeleted":
            for g in cmd.groups {
                guard let id = Int(g["clid"] ?? ""), let sgid = Int(g["sgid"] ?? ""), var c = clients[id] else { continue }
                let others = c.serverGroups.filter { $0 != sgid }
                c.serverGroups = cmd.name == "notifyservergroupclientadded" ? others + [sgid] : others
                clients[id] = c
            }
        case "notifystreaminfo", "notifystreamstarted":
            guard let id = cmd["id"] ?? cmd["stream_id"], let clid = Int(cmd["clid"] ?? "") else { return false }
            streams[clid] = id
            if var c = clients[clid] { c.streaming = true; clients[clid] = c }
        case "notifystreamstopped":
            var found = Int(cmd["clid"] ?? "")
            if found == nil, let id = cmd["id"] { found = streams.first(where: { $0.value == id })?.key }
            guard let clid = found else { return false }
            streams.removeValue(forKey: clid)
            if var c = clients[clid] { c.streaming = false; clients[clid] = c }
        case "notifyclientchannelgroupchanged":
            for g in cmd.groups {
                guard let id = Int(g["clid"] ?? ""), var c = clients[id] else { continue }
                // Their group in another channel isn't the one shown
                if let cid = Int(g["cid"] ?? ""), cid != c.channel { continue }
                c.channelGroup = Int(g["cgid"] ?? "") ?? c.channelGroup
                clients[id] = c
            }
        case "notifyserverupdated":
            if let v = cmd["virtualserver_name"] { serverName = v }
            if let v = cmd["virtualserver_welcomemessage"] { welcomeMessage = v }
            takeServerVars(cmd)
        case "channellist":
            for g in cmd.groups {
                guard let id = Int(g["cid"] ?? "") else { continue }
                channels[id] = channelFrom(g, channels[id] ?? Channel(id: id, parent: 0, order: 0, name: "Channel \(id)"))
            }
        // A new channel: the one that came after its place now comes after it (the server doesn't say so)
        case "notifychannelcreated":
            for g in cmd.groups {
                guard let id = Int(g["cid"] ?? "") else { continue }
                let ch = channelFrom(g, channels[id] ?? Channel(id: id, parent: 0, order: 0, name: "Channel \(id)"))
                channels[id] = ch
                link(ch)
            }
        case "notifychanneledited":
            guard let id = Int(cmd["cid"] ?? ""), let old = channels[id] else { return false }
            place(old, channelFrom(cmd.params, old))
        case "notifychannelmoved":
            guard let id = Int(cmd["cid"] ?? ""), let old = channels[id] else { return false }
            var moved = old
            moved.parent = Int(cmd["cpid"] ?? "") ?? old.parent
            moved.order = Int(cmd["order"] ?? "") ?? old.order
            place(old, moved)
        // Its sub-channels go too (the server lists them, deepest first)
        case "notifychanneldeleted":
            for g in cmd.groups {
                guard let id = Int(g["cid"] ?? "") else { continue }
                if let ch = channels[id] { unlink(ch) }
                channels[id] = nil
                removeOrphans()
            }
        case "notifycliententerview":
            // In a list, the target channel may be given only once, in the first entry.
            var target = 0
            for g in cmd.groups {
                target = Int(g["ctid"] ?? "") ?? target
                guard let id = Int(g["clid"] ?? "") else { continue }
                var c = clientFrom(g, Client(id: id, channel: target, nickname: "Client \(id)"))
                c.channel = target
                clients[id] = c
            }
        case "notifyclientleftview":
            for g in cmd.groups {
                if let id = Int(g["clid"] ?? "") {
                    clients[id] = nil
                    streams.removeValue(forKey: id)
                }
            }
        case "notifyclientmoved":
            var target = 0
            for g in cmd.groups {
                target = Int(g["ctid"] ?? "") ?? target
                guard let id = Int(g["clid"] ?? ""), var c = clients[id] else { continue }
                c.channel = target
                c.talking = false
                clients[id] = c
            }
        case "notifyclientupdated":
            for g in cmd.groups {
                guard let id = Int(g["clid"] ?? ""), let c = clients[id] else { continue }
                clients[id] = clientFrom(g, c)
            }
        case "notifytalkstatuschange":
            guard let id = Int(cmd["clid"] ?? "") else { return false }
            if var c = clients[id] { c.talking = cmd["status"] == "1"; clients[id] = c }
        default:
            return false
        }
        return true
    }

    private func readGroups(_ existing: [Int: Group], _ idKey: String, _ cmd: Command) -> [Int: Group] {
        var into = existing
        for g in cmd.groups {
            guard let id = Int(g[idKey] ?? ""), id > 0 else { continue }
            into[id] = Group(
                id: id, name: g["name"] ?? "", iconId: g["iconid"].flatMap { unsignedId($0) } ?? 0, sortId: Int(g["sortid"] ?? "") ?? 0,
                type: Int(g["type"] ?? "") ?? 1, neededAddPower: Int(g["n_member_addp"] ?? "") ?? 0, neededRemovePower: Int(g["n_member_removep"] ?? "") ?? 0
            )
        }
        return into
    }

    /**
     The server groups people can be put in (not templates or query groups), in the server's order, each with whether
     our powers reach the power it needs. The server's default group is never given or taken by hand (the server
     refuses): it's what someone without other groups has.
     */
    public func serverGroupChoices() -> [GroupChoice] {
        let defaultGroup = Int(serverVars["virtualserver_default_server_group"] ?? "")
        let powers = groupPowers
        return forPeople(serverGroups).map { g in
            let own = g.id != defaultGroup
            return GroupChoice(group: g, canAdd: own && powers.canAdd(g), canRemove: own && powers.canRemove(g))
        }
    }

    /**
     The channel groups people can be given (not templates), in the server's order. Everyone has one in each channel
     (the server's default one unless given another), so giving one takes the other.
     */
    public func channelGroupChoices() -> [Group] { forPeople(channelGroups) }

    public var groupPowers: GroupPowers {
        GroupPowers(add: ownPermissions[ServerModel.groupMemberAddPower] ?? 0, remove: ownPermissions[ServerModel.groupMemberRemovePower] ?? 0)
    }

    public var channelCreatePowers: ChannelCreatePowers {
        func has(_ id: Int) -> Bool { (ownPermissions[id] ?? 0) > 0 }
        return ChannelCreatePowers(
            known: !ownPermissions.isEmpty,
            permanent: has(ServerModel.channelCreatePermanent), semiPermanent: has(ServerModel.channelCreateSemiPermanent),
            temporary: has(ServerModel.channelCreateTemporary), child: has(ServerModel.channelCreateChild),
            sortOrder: has(ServerModel.channelCreateWithSortOrder)
        )
    }

    private func forPeople(_ groups: [Int: Group]) -> [Group] {
        groups.values.filter { $0.type == 1 }.sorted { ($0.sortId, $0.id) < ($1.sortId, $1.id) }
    }

    /**
     A person's badges as the TeamSpeak app shows them: their channel group's icon, their server groups' icons (in the
     server's order), then their own icon. Icon ids; under 1000 are TeamSpeak's built-in ones.
     */
    public func badges(_ c: Client) -> [Int64] {
        var out = [Int64]()
        if let icon = channelGroups[c.channelGroup]?.iconId, icon > 0 { out.append(icon) }
        let own = c.serverGroups.compactMap { serverGroups[$0] }.sorted { ($0.sortId, $0.id) < ($1.sortId, $1.id) }
        for g in own where g.iconId > 0 { out.append(g.iconId) }
        if c.iconId > 0 { out.append(c.iconId) }
        var seen = Set<Int64>()
        return out.filter { seen.insert($0).inserted }
    }

    /// Talking as seen from the voice itself (some servers send no talk status).
    @discardableResult
    public func setTalking(_ clientId: Int, _ talking: Bool) -> Bool {
        guard var c = clients[clientId] else { return false }
        if c.talking == talking { return false }
        c.talking = talking
        clients[clientId] = c
        return true
    }

    /// Whether we can be heard in our channel.
    public func canTalk() -> Bool { canTalk(ownClient) }

    /// Whether [client] can be heard in their channel.
    public func canTalk(_ client: Client?) -> Bool {
        guard let c = client else { return false }
        guard let ch = channels[c.channel] else { return true }
        return c.isTalker || c.talkPower >= ch.neededTalkPower
    }

    public func tree() -> [Node] {
        var byParent = [Int: [Channel]]()
        for ch in channels.values { byParent[ch.parent, default: []].append(ch) }
        var byChannel = [Int: [Client]]()
        for c in clients.values where c.type == 0 { byChannel[c.channel, default: []].append(c) }

        func build(_ parent: Int, _ depth: Int) -> [Node] {
            if depth > 64 { return [] }
            return ordered(byParent[parent] ?? []).map { ch in
                Node(channel: ch, clients: sortedClients(byChannel[ch.id] ?? []), children: build(ch.id, depth + 1))
            }
        }
        return build(0, 0)
    }

    /// Most talk power first, then by name; people who sort the same stay in the order the server told them (a stable sort).
    private func sortedClients(_ list: [Client]) -> [Client] {
        list.enumerated().sorted { a, b in
            if a.element.talkPower != b.element.talkPower { return a.element.talkPower > b.element.talkPower }
            let x = a.element.nickname.lowercased()
            let y = b.element.nickname.lowercased()
            if x != y { return x < y }
            return a.offset < b.offset
        }.map { $0.element }
    }

    // Channels name the one they come after. The server tells only about the channel that moved, so its neighbours
    // follow here: the one after its old place now follows what it followed, and the one at its new place follows it.
    private func unlink(_ ch: Channel) {
        for var other in channels.values where other.id != ch.id && other.parent == ch.parent && other.order == ch.id {
            other.order = ch.order
            channels[other.id] = other
        }
    }

    private func link(_ ch: Channel) {
        for var other in channels.values where other.id != ch.id && other.parent == ch.parent && other.order == ch.order {
            other.order = ch.id
            channels[other.id] = other
        }
    }

    private func place(_ old: Channel, _ new: Channel) {
        if old.parent == new.parent && old.order == new.order {
            channels[new.id] = new
            return
        }
        unlink(old)
        channels[new.id] = new
        link(new)
    }

    private func removeOrphans() {
        while true {
            let orphans = channels.values.filter { $0.parent != 0 && !channels.containsKey($0.parent) }
            if orphans.isEmpty { return }
            for o in orphans { channels[o.id] = nil }
        }
    }

    /// Siblings follow each other: each names the one it comes after.
    private func ordered(_ siblings: [Channel]) -> [Channel] {
        var after = [Int: Channel]()
        for s in siblings { after[s.order] = s } // as with several of the same, the last one counts
        var out = [Channel]()
        var seen = Set<Int>()
        var cur = after[0]
        while let c = cur, seen.insert(c.id).inserted {
            out.append(c)
            cur = after[c.id]
        }
        out.append(contentsOf: siblings.filter { !seen.contains($0.id) }.sorted { $0.id < $1.id }) // anything left over
        return out
    }

    private func flag(_ g: [String: String], _ key: String, _ old: Bool) -> Bool {
        g[key].map { $0 == "1" } ?? old
    }

    private func channelFrom(_ g: [String: String], _ old: Channel) -> Channel {
        var c = old
        c.parent = Int(g["cpid"] ?? "") ?? Int(g["pid"] ?? "") ?? old.parent
        c.order = Int(g["channel_order"] ?? "") ?? old.order
        c.name = g["channel_name"] ?? old.name
        c.topic = g["channel_topic"] ?? old.topic
        c.isDefault = flag(g, "channel_flag_default", old.isDefault)
        c.hasPassword = flag(g, "channel_flag_password", old.hasPassword)
        c.codec = Int(g["channel_codec"] ?? "") ?? old.codec
        c.codecQuality = Int(g["channel_codec_quality"] ?? "") ?? old.codecQuality
        c.neededTalkPower = Int(g["channel_needed_talk_power"] ?? "") ?? old.neededTalkPower
        c.maxClients = g["channel_flag_maxclients_unlimited"] == "1" ? -1 : (Int(g["channel_maxclients"] ?? "") ?? old.maxClients)
        c.permanent = flag(g, "channel_flag_permanent", old.permanent)
        c.semiPermanent = flag(g, "channel_flag_semi_permanent", old.semiPermanent)
        c.iconId = g["channel_icon_id"].flatMap { unsignedId($0) } ?? old.iconId
        c.description = g["channel_description"] ?? old.description
        if let v = g["channel_banner_gfx_url"] {
            c.bannerUrl = Rx.first(ServerModel.banner, in: v) != nil ? v : ""
        }
        c.bannerMode = Int(g["channel_banner_mode"] ?? "") ?? old.bannerMode
        return c
    }

    /// Icon ids come as signed or unsigned 32-bit numbers; always unsigned here.
    private func unsignedId(_ s: String) -> Int64? {
        guard let v = Int64(s) else { return nil }
        return v < 0 ? v + (Int64(1) << 32) : v
    }

    private func clientFrom(_ g: [String: String], _ old: Client) -> Client {
        var c = old
        c.nickname = g["client_nickname"] ?? old.nickname
        c.uid = g["client_unique_identifier"] ?? old.uid
        c.type = Int(g["client_type"] ?? "") ?? old.type
        c.away = flag(g, "client_away", old.away)
        c.awayMessage = g["client_away_message"] ?? old.awayMessage
        c.inputMuted = flag(g, "client_input_muted", old.inputMuted)
        c.outputMuted = flag(g, "client_output_muted", old.outputMuted)
        c.inputHardware = flag(g, "client_input_hardware", old.inputHardware)
        c.outputHardware = flag(g, "client_output_hardware", old.outputHardware)
        c.talkPower = Int(g["client_talk_power"] ?? "") ?? old.talkPower
        c.isTalker = flag(g, "client_is_talker", old.isTalker)
        c.prioritySpeaker = flag(g, "client_is_priority_speaker", old.prioritySpeaker)
        c.streaming = flag(g, "client_is_streaming", old.streaming)
        if let list = g["client_servergroups"] {
            c.serverGroups = list.split(separator: ",", omittingEmptySubsequences: false).compactMap {
                Int($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        c.databaseId = Int(g["client_database_id"] ?? "") ?? old.databaseId
        c.channelGroup = Int(g["client_channel_group_id"] ?? "") ?? old.channelGroup
        c.iconId = g["client_icon_id"].flatMap { unsignedId($0) } ?? old.iconId
        c.avatar = g["client_flag_avatar"] ?? old.avatar
        c.description = g["client_description"] ?? old.description
        c.country = g["client_country"] ?? old.country
        c.platform = g["client_platform"] ?? old.platform
        c.version = g["client_version"] ?? old.version
        if let hash = g["client_base64HashClientUID"], Rx.first(ServerModel.avatarHash, in: hash) != nil { c.avatarName = hash }
        // Only the one place myTeamSpeak keeps pictures is accepted
        if let v = g["client_myteamspeak_avatar"] {
            c.myTeamSpeakAvatar = Rx.first(ServerModel.mytsAvatar, in: v.trimmingCharacters(in: .whitespacesAndNewlines))?[1] ?? ""
        }
        return c
    }
}
