import Foundation

/**
 The commands that add, change and delete channels (the server decides who may), as checked against a TeamSpeak 6
 server: the order is a channel property ("comes after"), a new parent is a `channelmove`, and a password goes
 hashed, like a join's.
 */
public enum ChannelEdits {
    public enum Kind { case permanent, semiPermanent, temporary }

    /// A channel as the settings window shows it.
    public struct Settings: Equatable {
        public var name: String
        public var description = ""
        public var kind = Kind.permanent
        public var password = false
        public var newPassword = "" // "" with `password` on an existing channel: its password stays
        public var codec = 4 // 4 = Opus Voice, 5 = Opus Music
        public var quality = 6 // 0 - 10
        public var maxClients = -1 // -1 = unlimited
        public var parent = 0
        public var after = 0 // the channel it comes after (0 = first); -1: a new one goes last

        public init(name: String, description: String = "", kind: Kind = .permanent, password: Bool = false, newPassword: String = "",
                    codec: Int = 4, quality: Int = 6, maxClients: Int = -1, parent: Int = 0, after: Int = 0) {
            self.name = name; self.description = description; self.kind = kind; self.password = password; self.newPassword = newPassword
            self.codec = codec; self.quality = quality; self.maxClients = maxClients; self.parent = parent; self.after = after
        }
    }

    /// A command to send.
    public struct Edit: Equatable {
        public let name: String
        public let line: String
    }

    private static func edit(_ name: String, _ params: [(String, Any?)]) -> Edit { Edit(name: name, line: Commands.build(name, params)) }

    public static func kind(of ch: ServerModel.Channel) -> Kind { ch.permanent ? .permanent : (ch.semiPermanent ? .semiPermanent : .temporary) }

    public static func settings(of ch: ServerModel.Channel) -> Settings {
        Settings(name: ch.name, description: ch.description, kind: kind(of: ch), password: ch.hasPassword, codec: ch.codec,
                 quality: ch.codecQuality, maxClients: ch.maxClients, parent: ch.parent, after: ch.order)
    }

    private static func flags(_ kind: Kind, both: Bool = false) -> [(String, Any?)] {
        switch kind {
        case .permanent: return [("channel_flag_permanent", 1)] + (both ? [("channel_flag_semi_permanent", 0)] : [])
        case .semiPermanent: return [("channel_flag_semi_permanent", 1)] + (both ? [("channel_flag_permanent", 0)] : [])
        case .temporary: return both ? [("channel_flag_permanent", 0), ("channel_flag_semi_permanent", 0)] : []
        }
    }

    private static func maxClients(_ n: Int) -> [(String, Any?)] {
        n < 0 ? [("channel_flag_maxclients_unlimited", 1)] : [("channel_flag_maxclients_unlimited", 0), ("channel_maxclients", n)]
    }

    public static func create(_ s: Settings) -> Edit {
        let desc = s.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let params: [(String, Any?)] = [
            ("channel_name", s.name.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("cpid", s.parent != 0 ? s.parent : nil),
            // Asking for a place needs its own permission: without it the server puts the channel last
            ("channel_order", s.after >= 0 ? s.after : nil),
            ("channel_description", desc.isEmpty ? nil : desc),
            ("channel_codec", s.codec),
            ("channel_codec_quality", s.quality),
            ("channel_password", s.password && !s.newPassword.isEmpty ? Crypto.hashPassword(s.newPassword) : nil),
        ]
        return edit("channelcreate", params + flags(s.kind) + maxClients(s.maxClients))
    }

    /// What to send to make [ch] like [s]: a `channeledit` with what changed, and a `channelmove` for a new parent.
    public static func edits(_ ch: ServerModel.Channel, _ s: Settings) -> [Edit] {
        var out = [Edit]()
        var p = [(String, Any?)]()
        let name = s.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let desc = s.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != ch.name { p.append(("channel_name", name)) }
        if desc != ch.description.trimmingCharacters(in: .whitespacesAndNewlines) { p.append(("channel_description", desc)) }
        if s.kind != kind(of: ch) { p += flags(s.kind, both: true) }
        if !s.password && ch.hasPassword { p.append(("channel_password", "")) }
        else if s.password && !s.newPassword.isEmpty { p.append(("channel_password", Crypto.hashPassword(s.newPassword))) }
        if s.codec != ch.codec { p.append(("channel_codec", s.codec)) }
        if s.quality != ch.codecQuality { p.append(("channel_codec_quality", s.quality)) }
        if s.maxClients != ch.maxClients { p += maxClients(s.maxClients) }
        if !p.isEmpty { out.append(edit("channeledit", [("cid", ch.id)] + p)) }
        if s.parent != ch.parent { out.append(edit("channelmove", [("cid", ch.id), ("cpid", s.parent), ("order", s.after)])) }
        return out
    }

    /// [ch] to come after [after] (0 = first) among its siblings.
    public static func reorder(_ ch: ServerModel.Channel, after: Int) -> Edit { edit("channeledit", [("cid", ch.id), ("channel_order", after)]) }

    /// [ch] into another parent (a channelmove can't stay in the same one), after [after] there.
    public static func move(_ ch: ServerModel.Channel, parent: Int, after: Int) -> Edit {
        edit("channelmove", [("cid", ch.id), ("cpid", parent), ("order", after)])
    }

    /// Deleted, with its sub-channels; the people in them go to the default channel.
    public static func delete(_ ch: ServerModel.Channel) -> Edit { edit("channeldelete", [("cid", ch.id), ("force", 1)]) }

    /// Asks the server for a channel's description (it comes as an edit).
    public static func description(_ id: Int) -> Edit { edit("channelgetdescription", [("cid", id)]) }
}
