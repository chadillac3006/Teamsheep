import Foundation
import AVFoundation
import TSProto

/// The sounds that tell you what happened (Settings, Playback, Sound notifications). They are made here, as PocketTS
/// makes its own (its tones, ported): low and round, so the app needs no sound files.
enum SoundEvent: String, CaseIterable {
    case connected, disconnected, connectionLost, reconnected, kicked, kickedServer, banned
    case channelSwitched, moved, joined, someoneConnected, left, someoneDisconnected, someoneLostConnection, someoneKicked, someoneKickedServer, someoneBanned
    case message, privateMessage, messageSent, poke
    case micMuted, micUnmuted, soundMuted, soundUnmuted, whisperOn, whisperOff
    case streamStarted, streamStopped
    // Only a sound pack has sounds for these
    case whisperReceived, awayOn, awayOff, talkPowerGranted, talkPowerRevoked, serverGroupAdded, serverGroupRemoved, channelGroupChanged, permissionRefused
    case channelCreated, channelDeleted, channelEdited, yourChannelEdited, channelMoved

    /// The tones have none for these.
    var packOnly: Bool { notes.isEmpty }

    enum Category: String, CaseIterable {
        case connection = "Connection", people = "People in your channel", chat = "Chat and pokes"
        case buttons = "Your buttons and status", streams = "Streams", channels = "Channels and groups"
    }

    var category: Category {
        switch self {
        case .connected, .disconnected, .connectionLost, .reconnected, .kicked, .kickedServer, .banned:
            return .connection
        case .channelSwitched, .moved, .joined, .someoneConnected, .left, .someoneDisconnected, .someoneLostConnection, .someoneKicked, .someoneKickedServer, .someoneBanned:
            return .people
        case .message, .privateMessage, .messageSent, .poke, .whisperReceived:
            return .chat
        case .micMuted, .micUnmuted, .soundMuted, .soundUnmuted, .whisperOn, .whisperOff, .awayOn, .awayOff, .talkPowerGranted, .talkPowerRevoked, .serverGroupAdded, .serverGroupRemoved, .channelGroupChanged, .permissionRefused:
            return .buttons
        case .streamStarted, .streamStopped:
            return .streams
        case .channelCreated, .channelDeleted, .channelEdited, .yourChannelEdited, .channelMoved:
            return .channels
        }
    }

    var title: String {
        switch self {
        case .connected: return "You connected"
        case .disconnected: return "You disconnected"
        case .connectionLost: return "Your connection was lost"
        case .reconnected: return "Reconnected"
        case .kicked: return "You were kicked from the channel"
        case .kickedServer: return "You were kicked from the server"
        case .banned: return "You were banned"
        case .channelSwitched: return "You switched channel"
        case .moved: return "You were moved"
        case .joined: return "Someone joined your channel"
        case .someoneConnected: return "Someone connected to your channel"
        case .left: return "Someone left your channel"
        case .someoneDisconnected: return "Someone in your channel disconnected"
        case .someoneLostConnection: return "Someone in your channel lost the connection"
        case .someoneKicked: return "Someone was kicked from your channel"
        case .someoneKickedServer: return "Someone in your channel was kicked from the server"
        case .someoneBanned: return "Someone in your channel was banned"
        case .message: return "A message arrived"
        case .privateMessage: return "Private message"
        case .messageSent: return "You sent a message"
        case .poke: return "You were poked"
        case .micMuted: return "Microphone off"
        case .micUnmuted: return "Microphone on"
        case .soundMuted: return "Sound off"
        case .soundUnmuted: return "Sound on"
        case .whisperOn: return "Whisper on"
        case .whisperOff: return "Whisper off"
        case .streamStarted: return "A stream started"
        case .streamStopped: return "A stream stopped"
        case .whisperReceived: return "Someone whispers to you"
        case .awayOn: return "You set Away"
        case .awayOff: return "You're back from Away"
        case .talkPowerGranted: return "You were given talk power"
        case .talkPowerRevoked: return "Your talk power was taken"
        case .serverGroupAdded: return "You were put in a server group"
        case .serverGroupRemoved: return "You were taken out of a server group"
        case .channelGroupChanged: return "Your channel group changed"
        case .permissionRefused: return "Permission refused"
        case .channelCreated: return "A channel was created"
        case .channelDeleted: return "A channel was deleted"
        case .channelEdited: return "A channel was edited"
        case .yourChannelEdited: return "Your channel was edited"
        case .channelMoved: return "A channel was moved"
        }
    }

    /// One note: `from` Hz gliding to `to`, `ms` long, starting at `at` ms; `decay`: how fast it fades.
    struct Note: Equatable {
        var at: Int
        var from: Double
        var to: Double
        var ms: Int
        var level: Double
        var decay: Double

        init(_ at: Int, _ from: Double, to: Double? = nil, ms: Int, level: Double = 0.5, decay: Double = 4) {
            self.at = at; self.from = from; self.to = to ?? from; self.ms = ms; self.level = level; self.decay = decay
        }
    }

    var notes: [Note] {
        // Notes in Hz
        let f3 = 174.6, g3 = 196.0, a3 = 220.0, b3 = 246.9, c4 = 261.6, d4 = 293.7, e4 = 329.6, g4 = 392.0, a4 = 440.0, c5 = 523.3, e5 = 659.3
        switch self {
        // A soft chord rising: you're in. The same falling: you left
        case .connected: return [Note(0, c4, ms: 380), Note(110, e4, ms: 380), Note(220, g4, ms: 520)]
        case .disconnected: return [Note(0, g4, ms: 380), Note(110, e4, ms: 380), Note(220, c4, ms: 520)]
        // Slow and sinking; and back up when the connection is there again
        case .connectionLost: return [Note(0, e4, ms: 320), Note(200, c4, ms: 320), Note(400, a3, to: a3 * 0.97, ms: 560)]
        case .reconnected: return [Note(0, a3, ms: 260), Note(140, c4, ms: 260), Note(280, g4, ms: 480)]
        // Two low notes
        case .kicked, .kickedServer, .banned:
            return [Note(0, a3, ms: 360, level: 0.6, decay: 3), Note(240, f3, ms: 560, level: 0.6, decay: 3)]
        // Two soft notes up: you're in your new channel. Up, down and up again: someone moved you
        case .channelSwitched: return [Note(0, c4, ms: 180, level: 0.42, decay: 6), Note(110, g4, ms: 300, level: 0.36, decay: 5)]
        case .moved:
            return [Note(0, g4, ms: 150, level: 0.4, decay: 6), Note(110, c4, ms: 150, level: 0.4, decay: 6), Note(220, g4, ms: 260, level: 0.34, decay: 5)]
        // A soft step up or down: someone came into or left your channel
        case .joined, .someoneConnected: return [Note(0, a3, ms: 140, level: 0.38, decay: 7), Note(100, e4, ms: 240, level: 0.36, decay: 6)]
        case .left, .someoneDisconnected, .someoneLostConnection, .someoneKicked, .someoneKickedServer, .someoneBanned:
            return [Note(0, e4, ms: 140, level: 0.38, decay: 7), Note(100, a3, ms: 260, level: 0.36, decay: 6)]
        // A soft two-note pluck for a message in (a third note when it is to you alone), a quiet low tap for one sent
        case .message: return [Note(0, e4, ms: 150, level: 0.36, decay: 8), Note(80, a4, ms: 240, level: 0.32, decay: 7)]
        case .privateMessage:
            return [Note(0, e4, ms: 150, level: 0.36, decay: 8), Note(80, a4, ms: 200, level: 0.34, decay: 7), Note(180, c5, ms: 260, level: 0.32, decay: 6)]
        case .messageSent: return [Note(0, d4, ms: 110, level: 0.24, decay: 10)]
        // Two quick pairs: someone poked you
        case .poke:
            return [Note(0, c5, ms: 150, decay: 6), Note(110, e5, ms: 200, decay: 6), Note(330, c5, ms: 150, decay: 6), Note(440, e5, ms: 280, decay: 6)]
        // Low "thocks": down for off, up for on (the sound button lower than the microphone, whispering lowest)
        case .micMuted: return [Note(0, g4, ms: 90, level: 0.45, decay: 9), Note(80, d4, ms: 140, level: 0.45, decay: 9)]
        case .micUnmuted: return [Note(0, d4, ms: 90, level: 0.45, decay: 9), Note(80, g4, ms: 140, level: 0.45, decay: 9)]
        case .soundMuted: return [Note(0, e4, ms: 90, level: 0.45, decay: 9), Note(80, b3, ms: 150, level: 0.45, decay: 9)]
        case .soundUnmuted: return [Note(0, b3, ms: 90, level: 0.45, decay: 9), Note(80, e4, ms: 150, level: 0.45, decay: 9)]
        case .whisperOn: return [Note(0, g3, ms: 110, level: 0.4, decay: 8), Note(90, c4, ms: 160, level: 0.4, decay: 8)]
        case .whisperOff: return [Note(0, c4, ms: 110, level: 0.4, decay: 8), Note(90, g3, ms: 160, level: 0.4, decay: 8)]
        // Three notes rising when a stream starts, falling when it stops
        case .streamStarted:
            return [Note(0, g3, ms: 170, level: 0.36, decay: 6), Note(120, d4, ms: 170, level: 0.34, decay: 6), Note(240, g4, ms: 320, level: 0.3)]
        case .streamStopped:
            return [Note(0, g4, ms: 170, level: 0.34, decay: 6), Note(120, d4, ms: 170, level: 0.34, decay: 6), Note(240, g3, ms: 340, level: 0.32)]
        case .whisperReceived, .awayOn, .awayOff, .talkPowerGranted, .talkPowerRevoked, .serverGroupAdded, .serverGroupRemoved, .channelGroupChanged, .permissionRefused,
             .channelCreated, .channelDeleted, .channelEdited, .yourChannelEdited, .channelMoved:
            return []
        }
    }
}

/// Which sounds a command from the server brings. Read before the model takes the command in: it still knows where
/// everyone was. Reasons: 0 by themselves, 1 moved, 3 lost the connection, 4 kicked from the channel, 5 kicked from the
/// server, 6 banned, 8 left the server.
enum SoundCues {
    static func of(_ cmd: Command, _ model: ServerModel) -> [SoundEvent] {
        let me = model.ownClientId
        let here = model.ownClient?.channel ?? 0
        var out = [SoundEvent]()
        var reason = 0
        func person(_ id: Int) -> ServerModel.Client? { model.clients[id].flatMap { $0.type == 0 ? $0 : nil } }
        func number(_ s: String?) -> Int? { s.flatMap { Int($0) } }
        switch cmd.name {
        case "notifyclientmoved":
            var to = 0
            for g in cmd.groups {
                reason = number(g["reasonid"]) ?? reason
                to = number(g["ctid"]) ?? to
                guard let id = number(g["clid"]), to > 0 else { continue }
                if id == me {
                    out.append(reason == 1 ? .moved : (reason == 4 ? .kicked : .channelSwitched))
                } else if let p = person(id) {
                    if to == here, here > 0 { out.append(.joined) } else if p.channel == here { out.append(reason == 4 ? .someoneKicked : .left) }
                }
            }
        case "notifycliententerview":
            var to = 0
            for g in cmd.groups {
                reason = number(g["reasonid"]) ?? reason
                to = number(g["ctid"]) ?? to
                guard let id = number(g["clid"]), id != me, g["client_type"] != "1", to == here, here > 0 else { continue }
                out.append(reason == 0 ? .someoneConnected : .joined)
            }
        case "notifyclientleftview":
            for g in cmd.groups {
                reason = number(g["reasonid"]) ?? reason
                guard let id = number(g["clid"]) else { continue }
                if id == me {
                    if reason == 5 { out.append(.kickedServer) }
                    if reason == 6 { out.append(.banned) }
                } else if let p = person(id), p.channel == here, here > 0 {
                    switch reason {
                    case 8: out.append(.someoneDisconnected)
                    case 3: out.append(.someoneLostConnection)
                    case 5: out.append(.someoneKickedServer)
                    case 6: out.append(.someoneBanned)
                    default: out.append(.left)
                    }
                }
            }
        case "notifyclientupdated":
            for g in cmd.groups where number(g["clid"]) == me {
                guard let talker = g["client_is_talker"].map({ $0 == "1" }), let own = model.ownClient, talker != own.isTalker else { continue }
                out.append(talker ? .talkPowerGranted : .talkPowerRevoked)
            }
        case "notifyservergroupclientadded", "notifyservergroupclientdeleted":
            for g in cmd.groups where number(g["clid"]) == me {
                out.append(cmd.name == "notifyservergroupclientadded" ? .serverGroupAdded : .serverGroupRemoved)
            }
        case "notifyclientchannelgroupchanged":
            for g in cmd.groups where number(g["clid"]) == me && number(g["cid"]) == here {
                if let group = number(g["cgid"]), group != model.ownClient?.channelGroup { out.append(.channelGroupChanged) }
            }
        case "notifychannelcreated": out.append(.channelCreated)
        case "notifychanneldeleted": out.append(.channelDeleted)
        case "notifychannelmoved": out.append(.channelMoved)
        case "notifychanneledited":
            // The server also answers a description asked for with an edit, without anyone behind it
            if cmd["invokerid"] != nil { out.append(number(cmd["cid"]) == here ? .yourChannelEdited : .channelEdited) }
        default: break
        }
        // A crowd coming at once is one sound, not twenty
        var once = [SoundEvent]()
        for e in out where !once.contains(e) { once.append(e) }
        return once
    }
}

final class SoundPlayer {
    static let shared = SoundPlayer()
    private var players = [SoundEvent: AVAudioPlayer]()
    private let queue = DispatchQueue(label: "teamsheep.sounds")
    static let rate = 48000

    /// The notes as samples (-1 to 1): mostly the pure note with a touch of its octaves, a soft start, a long fade and
    /// one short, quieter echo.
    static func render(_ notes: [SoundEvent.Note]) -> [Double] {
        let echoAt = rate * 90 / 1000
        let longest = notes.map { $0.at + $0.ms }.max() ?? 0
        let total = longest * rate / 1000 + echoAt + rate / 20
        var dry = [Double](repeating: 0, count: total)
        for n in notes {
            let start = n.at * rate / 1000
            let len = n.ms * rate / 1000
            var phase = 0.0
            for i in 0..<len where start + i < total {
                let t = Double(i) / Double(len)
                let glide = 1 - (1 - t) * (1 - t)   // an eased glide sounds softer than a straight one
                let hz = n.from + (n.to - n.from) * glide
                phase += 2 * Double.pi * hz / Double(rate)
                let attack = min(1, Double(i) / (Double(rate) * 0.012))   // 12 ms: no click, no snap
                let tail = min(1, Double(len - i) / (Double(rate) * 0.02))
                let loud = n.level * attack * tail * exp(-n.decay * t)
                let wave = sin(phase) + 0.10 * sin(2 * phase) + 0.12 * sin(phase / 2)
                dry[start + i] += loud * wave
            }
        }
        var mix = dry
        for i in echoAt..<total { mix[i] += 0.22 * dry[i - echoAt] }
        var peak = 1.0
        for s in mix { peak = max(peak, abs(s)) }
        return mix.map { $0 / peak * 0.7 }
    }

    /// The notes as a WAV file's bytes (16-bit mono).
    static func wav(_ notes: [SoundEvent.Note]) -> Data {
        let samples = render(notes)
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let bytes = samples.count * 2
        d.append(Data("RIFF".utf8)); u32(36 + bytes); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(bytes)
        for s in samples { var x = Int16(s * 32767).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        return d
    }

    /// Whether the event has a sound now: a pack only has some, the tones have none for `packOnly` events.
    static func hasSound(_ e: SoundEvent, pack: SoundPack.Pack?) -> Bool { pack != nil ? pack?.file(e) != nil : !e.packOnly }

    /// The pack's sounds instead of the tones (an event it has no sound for is quiet, as in TeamSpeak).
    func usePack(_ on: Bool) { queue.async { if on != self.fromPack { self.fromPack = on; self.players.removeAll() } } }
    /// Another pack was imported, or it was removed.
    func packChanged() { queue.async { self.players.removeAll() } }
    private var fromPack = false

    func play(_ event: SoundEvent, volume: Float) {
        queue.async {
            let player: AVAudioPlayer
            if let p = self.players[event] { player = p } else {
                let made: AVAudioPlayer?
                if self.fromPack, SoundPack.shared.pack != nil {
                    made = SoundPack.shared.url(event).flatMap { try? AVAudioPlayer(contentsOf: $0) }
                } else {
                    made = event.packOnly ? nil : (try? AVAudioPlayer(data: SoundPlayer.wav(event.notes)))
                }
                guard let p = made else { return }
                self.players[event] = p
                player = p
            }
            player.volume = max(0, min(1, volume))
            player.currentTime = 0
            player.play()
        }
    }
}
