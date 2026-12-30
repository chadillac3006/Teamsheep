import Foundation

/**
 The chat as WebTS and the TeamSpeak app keep it: a conversation per channel and one per person (private, kept by
 their identity so a reconnect continues it), with join and leave lines in the channel's. Messages to the whole
 server are left out, as the TeamSpeak 6 app has no server chat.

 `handle` must see each command before `ServerModel.apply` does: a move's line needs where the person was.
 */
public final class Chat {
    public enum Key: Hashable {
        case channel(Int)
        case privateChat(String)
    }

    /// A line's pieces: plain text, or a name or channel shown bold.
    public struct Part: Equatable {
        public var text: String
        public var bold = false

        public init(text: String, bold: Bool = false) {
            self.text = text
            self.bold = bold
        }
    }

    public struct Entry: Equatable {
        public var id: Int64
        public var time: Int64
        public var senderId = 0
        public var senderName = ""
        public var senderUid = ""
        public var text = "" // a message
        public var event: [Part]? // or a join/leave line
        public var outgoing = false

        public init(id: Int64, time: Int64, senderId: Int = 0, senderName: String = "", senderUid: String = "", text: String = "", event: [Part]? = nil, outgoing: Bool = false) {
            self.id = id
            self.time = time
            self.senderId = senderId
            self.senderName = senderName
            self.senderUid = senderUid
            self.text = text
            self.event = event
            self.outgoing = outgoing
        }
    }

    public struct Poke {
        public var id: Int64
        public var time: Int64
        public var fromId: Int
        public var fromName: String
        public var fromUid: String
        public var text: String
    }

    private let keep: Int
    private var nextId: Int64 = 1
    private var conversations = OrderedDict<Key, [Entry]>()
    /// Private conversations: their partner's latest name.
    public private(set) var privateNames = OrderedDict<String, String>()
    // Private messages we sent, oldest first, until the server echoes them back (it doesn't say to whom)
    private var sentPrivate = [(Int, String)]()

    public var now: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }

    public init(keep: Int = 300) { self.keep = keep }

    public func entries(_ key: Key) -> [Entry] { conversations[key] ?? [] }
    public func keys() -> [Key] { conversations.keys }

    public func clear() {
        conversations.removeAll()
        privateNames.removeAll()
        sentPrivate.removeAll()
    }

    /// A private conversation's tab closed: its lines stay (in the history too), and come back when it opens again.
    public func close(_ uid: String) {
        privateNames[uid] = nil
    }

    private func takeId() -> Int64 {
        let id = nextId
        nextId += 1
        return id
    }

    /// The lines kept from before (the history), oldest first and ahead of anything new; they get ids here.
    public func restore(_ history: [(Key, [Entry])]) {
        for (key, lines) in history {
            var list = conversations[key] ?? []
            var restored = [Entry]()
            for var e in lines {
                e.id = takeId()
                e.senderId = 0 // today's ids are someone else's
                restored.append(e)
            }
            list.insert(contentsOf: restored, at: 0)
            while list.count > keep { list.removeFirst() }
            conversations[key] = list
        }
    }

    /// Forgets every line (the history was cleared); open private tabs stay, empty.
    public func clearLines() {
        conversations.removeAll()
        for uid in privateNames.keys { conversations[.privateChat(uid)] = [] }
    }

    /// Opens (or keeps) a private conversation with someone.
    public func open(_ uid: String, _ name: String) {
        privateNames[uid] = name
        if conversations[.privateChat(uid)] == nil { conversations[.privateChat(uid)] = [] }
    }

    /// Before a private message goes out: whom it's for (the server's echo doesn't tell).
    public func sendingPrivate(_ clientId: Int, _ uid: String) {
        sentPrivate.append((clientId, uid))
        while sentPrivate.count > 20 { sentPrivate.removeFirst() }
    }

    @discardableResult
    private func add(_ key: Key, _ entry: Entry) -> Key {
        var list = conversations[key] ?? []
        list.append(entry)
        while list.count > keep { list.removeFirst() }
        conversations[key] = list
        return key
    }

    private func event(_ cid: Int, _ parts: [Part]?) -> Key? {
        guard let parts = parts, cid > 0 else { return nil }
        return add(.channel(cid), Entry(id: takeId(), time: now(), event: parts))
    }

    /// The results of one command: where lines went, and a poke if it was one.
    public struct Result {
        public var changed: Set<Key>
        public var poke: Poke?
        public var message: (key: Key, entry: Entry)?

        init(changed: Set<Key> = [], poke: Poke? = nil, message: (key: Key, entry: Entry)? = nil) {
            self.changed = changed
            self.poke = poke
            self.message = message
        }
    }

    @discardableResult
    public func handle(_ cmd: Command, _ model: ServerModel) -> Result {
        let me = model.ownClientId
        let here = model.ownClient?.channel ?? 0
        func label(_ cid: Int) -> String { Chat.channelLabel(model.channels[cid]?.name) }
        var changed = Set<Key>()

        switch cmd.name {
        case "notifytextmessage":
            let g = cmd.params
            let mode = Int(g["targetmode"] ?? "") ?? 2
            let from = Int(g["invokerid"] ?? "") ?? 0
            let fromName = g["invokername"] ?? "System"
            let fromUid = g["invokeruid"] ?? ""
            let outgoing = from == me
            let key: Key
            switch mode {
            case 1:
                var uid: String?
                if outgoing {
                    let target = Int(g["target"] ?? "")
                    let sent = sentPrivate.isEmpty ? nil : sentPrivate.removeFirst()
                    uid = target.flatMap { model.clients[$0]?.uid } ?? sent?.1
                } else {
                    uid = fromUid.isEmpty ? (model.clients[from]?.uid ?? "") : fromUid
                }
                guard let who = uid, !who.isEmpty else { return Result() }
                if !outgoing {
                    privateNames[who] = fromName
                } else if privateNames[who] == nil {
                    privateNames[who] = model.clients.values.first(where: { $0.uid == who })?.nickname ?? "Private chat"
                }
                key = .privateChat(who)
            case 3:
                return Result() // to the whole server: no such chat any more
            default:
                guard here > 0 else { return Result() }
                key = .channel(here)
            }
            let entry = Entry(id: takeId(), time: now(), senderId: from, senderName: fromName, senderUid: fromUid, text: g["msg"] ?? "", outgoing: outgoing)
            add(key, entry)
            return Result(changed: [key], message: (key, entry))

        case "notifyclientpoke":
            let g = cmd.params
            return Result(poke: Poke(
                id: takeId(), time: now(), fromId: Int(g["invokerid"] ?? "") ?? 0,
                fromName: g["invokername"] ?? "Someone", fromUid: g["invokeruid"] ?? "", text: g["msg"] ?? ""
            ))

        case "notifycliententerview":
            var target = 0
            var reason = 0
            for g in cmd.groups {
                target = Int(g["ctid"] ?? "") ?? target
                reason = Int(g["reasonid"] ?? "") ?? reason
                guard let id = Int(g["clid"] ?? "") else { continue }
                // Reason 2: they were there before; it is we who see them only now (after connecting, or coming in)
                if id == me || g["client_type"] == "1" || here <= 0 || target != here || reason == 2 { continue }
                let cfid = Int(g["cfid"] ?? "") ?? 0
                let who = g["client_nickname"] ?? "Client \(id)"
                if let k = event(here, Chat.enterEvent(who, cfid > 0 ? label(cfid) : nil)) { changed.insert(k) }
            }

        case "notifyclientleftview":
            var target = 0
            var reason = 0
            var invoker = ""
            var why = ""
            for g in cmd.groups {
                target = Int(g["ctid"] ?? "") ?? target
                reason = Int(g["reasonid"] ?? "") ?? reason
                if let v = g["invokername"] { invoker = v }
                if let v = g["reasonmsg"] { why = v }
                guard let id = Int(g["clid"] ?? "") else { continue }
                let gone = model.clients[id]
                if id == me {
                    if let k = event(here, Chat.leaveEvent("", true, reason, invoker, why)) { changed.insert(k) }
                } else if let gone = gone, gone.channel == here, gone.type == 0 {
                    let parts: [Part]?
                    if target > 0 && [0, 1, 4].contains(reason) {
                        parts = Chat.moveEvent(Move(who: gone.nickname, isSelf: false, intoHere: false, reason: reason, from: label(gone.channel), to: label(target), invoker: invoker, reasonMsg: why))
                    } else {
                        parts = Chat.leaveEvent(gone.nickname, false, reason, invoker, why)
                    }
                    if let k = event(here, parts) { changed.insert(k) }
                }
            }

        case "notifyclientmoved":
            var target = 0
            var reason = 0
            var invoker = ""
            var why = ""
            for g in cmd.groups {
                target = Int(g["ctid"] ?? "") ?? target
                reason = Int(g["reasonid"] ?? "") ?? reason
                if let v = g["invokername"] { invoker = v }
                if let v = g["reasonmsg"] { why = v }
                guard let id = Int(g["clid"] ?? ""), let mover = model.clients[id] else { continue }
                var m = Move(who: mover.nickname, isSelf: false, intoHere: false, reason: reason, from: label(mover.channel), to: label(target), invoker: invoker, reasonMsg: why)
                if id == me {
                    // Our own move goes into the new channel's chat
                    m.isSelf = true
                    if let k = event(target, Chat.moveEvent(m)) { changed.insert(k) }
                    continue
                }
                let parts: [Part]?
                if mover.type != 0 {
                    parts = nil
                } else if target == here {
                    m.intoHere = true
                    parts = Chat.moveEvent(m)
                } else if mover.channel == here {
                    parts = Chat.moveEvent(m)
                } else {
                    parts = nil
                }
                if let k = event(here, parts) { changed.insert(k) }
            }

        default:
            break
        }
        return Result(changed: changed)
    }

    public struct Move {
        public var who: String
        public var isSelf: Bool
        public var intoHere: Bool
        public var reason: Int
        public var from: String
        public var to: String
        public var invoker = ""
        public var reasonMsg = ""
    }

    /**
     How the chat words its event lines, in the app's language. Each is a sentence with the names as `%1$s` and
     `%2$s` (shown bold), so a language can put them where it wants. English is built in; the app passes its own.
     */
    public struct Words {
        public var connected = "%1$s connected"
        public var joinedFrom = "%1$s joined coming from %2$s"
        public var youMovedTo = "You were moved to %1$s"
        public var youKickedFrom = "You were kicked from %1$s"
        public var movedHereFrom = "%1$s was moved here from %2$s"
        public var kickedFrom = "%1$s was kicked from %2$s"
        public var movedTo = "%1$s was moved to %2$s"
        public var kickedFromChannel = "%1$s was kicked from the channel"
        public var leftTo = "%1$s left to %2$s"
        public var youKickedFromServer = "You were kicked from the server"
        public var youBanned = "You were banned"
        public var lostConnection = "%1$s lost connection"
        public var kickedFromServer = "%1$s was kicked from the server"
        public var banned = "%1$s was banned"
        public var disconnected = "%1$s disconnected"
        public var by = " by %1$s" // who did it, after the line
        public var because = " (%1$s)" // the reason they gave, after the line
        public var anotherChannel = "another channel" // a channel without a name

        public init() {}
    }

    private static let spacer = Rx.make(#"\A\[[^\]]*spacer[^\]]*\](.*)\z"#, [.caseInsensitive])
    private static let slot = Rx.make(#"%([0-9])\$s"#)

    /// The words lines are made with (set by the app for its language).
    public static var words = Words()

    /// A channel's name as the tree shows it (a spacer's tag left out).
    public static func channelLabel(_ name: String?) -> String {
        let raw = name ?? ""
        var shown = raw
        if let m = Rx.first(spacer, in: raw) { shown = m[1].trimmingCharacters(in: .whitespacesAndNewlines) }
        if shown.isEmpty { shown = raw }
        return shown.isEmpty ? words.anotherChannel : shown
    }

    // A sentence with its names filled in: the names bold, the rest plain
    private static func line(_ template: String, _ names: String...) -> [Part] {
        var out = [Part]()
        let ns = template as NSString
        var at = 0
        for m in slot.matches(in: template, options: [], range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > at { out.append(Part(text: ns.substring(with: NSRange(location: at, length: m.range.location - at)))) }
            if let n = Int(ns.substring(with: m.range(at: 1))), n >= 1, n <= names.count {
                out.append(Part(text: names[n - 1], bold: true))
            }
            at = m.range.location + m.range.length
        }
        if at < ns.length { out.append(Part(text: ns.substring(from: at))) }
        return out
    }

    private static func by(_ invoker: String) -> [Part] { invoker.isEmpty ? [] : line(words.by, invoker) }
    private static func why(_ msg: String) -> [Part] {
        msg.isEmpty ? [] : [Part(text: words.because.replacingOccurrences(of: "%1$s", with: msg))]
    }

    /// Someone appeared in our channel: connected, or came over from a channel we don't see.
    public static func enterEvent(_ who: String, _ from: String?) -> [Part] {
        if let from = from { return line(words.joinedFrom, who, from) }
        return line(words.connected, who)
    }

    /// A move between channels; nil when it needs no line (our own switch: we know).
    public static func moveEvent(_ m: Move) -> [Part]? {
        let w = words
        if m.isSelf {
            switch m.reason {
            case 1: return line(w.youMovedTo, m.to) + by(m.invoker)
            case 4: return line(w.youKickedFrom, m.from) + by(m.invoker) + why(m.reasonMsg)
            default: return nil
            }
        }
        if m.intoHere {
            switch m.reason {
            case 1: return line(w.movedHereFrom, m.who, m.from) + by(m.invoker)
            case 4: return line(w.kickedFrom, m.who, m.from) + by(m.invoker) + why(m.reasonMsg)
            default: return line(w.joinedFrom, m.who, m.from)
            }
        }
        switch m.reason {
        case 1: return line(w.movedTo, m.who, m.to) + by(m.invoker)
        case 4: return line(w.kickedFromChannel, m.who) + by(m.invoker) + why(m.reasonMsg)
        default: return line(w.leftTo, m.who, m.to)
        }
    }

    /// Someone left the server (3 lost, 5 kicked, 6 banned, 8 left, 11 shut down); nil when no line.
    public static func leaveEvent(_ who: String, _ isSelf: Bool, _ reason: Int, _ invoker: String = "", _ reasonMsg: String = "") -> [Part]? {
        let w = words
        if isSelf {
            switch reason {
            case 5: return line(w.youKickedFromServer) + by(invoker) + why(reasonMsg)
            case 6: return line(w.youBanned) + by(invoker) + why(reasonMsg)
            default: return nil
            }
        }
        switch reason {
        case 3: return line(w.lostConnection, who)
        case 5: return line(w.kickedFromServer, who) + by(invoker) + why(reasonMsg)
        case 6: return line(w.banned, who) + by(invoker) + why(reasonMsg)
        case 11: return nil
        default: return line(w.disconnected, who) + why(reasonMsg)
        }
    }
}
