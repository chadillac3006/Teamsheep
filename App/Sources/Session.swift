import Foundation
import SwiftUI
import Network
import CryptoKit
import TSProto

/// One connection to a server, as the screens see it. The model and chat are only touched on the main queue.
final class Session: ObservableObject {
    enum Phase { case idle, connecting, connected }

    @Published var phase = Phase.idle { didSet { if phase != oldValue { DebugLog.shared.add("Connection: \(phase)"); updateHeadsetButton(); stayAwake() } } }
    @Published var status = ""
    @Published var serverName = ""
    @Published var tree: [ServerModel.Node] = []
    @Published var ownChannelId = 0
    @Published var chat: [Chat.Entry] = []
    @Published var error: String?

    private var client: TsClient? { didSet { let c = client; _outlet.change { $0.client = c } } }
    private var link: Link? // the client holds its listener weakly
    private var files: FileTransfer?
    private let model = ServerModel()
    private let chatLog = Chat()
    private let history = ChatHistoryStore()
    private var historyServer: String?           // whose history is loaded (nil: none is, so nothing is saved)
    private var historySave: DispatchWorkItem?
    private(set) var ownId = 0
    let streams = StreamEngine()
    private let voice = VoiceEngine()
    private var lastHeard = [Int: Date]()
    private var talkTimer: Timer?

    init() {
        applyLook()
        applyRelay()
        SoundPlayer.shared.usePack(settings.soundPack)
        Notices.shared.start()
        Notices.shared.onOpen = { [weak self] uid in
            guard let self = self, let uid = uid, self.privateTabs.contains(where: { $0.uid == uid }) else { return }
            self.selectConversation(uid)
            self.chatWanted += 1
        }
        streams.onWantsSpeaker = { [weak self] on in self?.voice.playStream(on ? { StreamEngine.speaker.fetch($0, $1) } : nil) }
        streams.onVolume = { [weak self] v in self?.voice.streamVolume = v }
        voice.onRestart = { StreamEngine.speaker.interrupted() }
        streams.onWantsMicrophone = { [weak self] on in
            self?.voice.onMicrophone = on ? { StreamEngine.audioDevice.feed.push($0, rate: AudioFeed.rate) } : nil
        }
    }

    static let relayPasswordKey = "streams#relay"

    /// The relay from the settings goes to the stream engine (for connections made from now on).
    func applyRelay() {
        let r = Relay(url: settings.relayUrl, user: settings.relayUser,
                      password: settings.relayUrl.isEmpty ? "" : RecentServers.password(for: Self.relayPasswordKey), only: settings.relayOnly)
        streams.relay = r.address == nil ? nil : r
    }

    @Published var inputMuted = false   // the microphone button: off, nothing is sent
    @Published var settings = VoiceSettings.load() {
        didSet {
            settings.save(); applyLook(); applyVoiceSettings()
            if settings.lastChannel != oldValue.lastChannel { if settings.lastChannel { keepLastChannel() } else { RecentServers.forgetLast() } }
        }
    }
    /// The theme, background picture and size in use (the screens are drawn again when it changes).
    @Published private(set) var look = Look()
    private var phoneDark = UIScreen.main.traitCollection.userInterfaceStyle != .light
    @Published var pushing = false      // push-to-talk held
    @Published var deafened = false
    @Published var pingMs: Int?                 // the line to the server: round trip of the last ping
    @Published var lossPercent = 0              // ... and the share of recent pings unanswered
    @Published var incomingLink: JoinLink?   // a TeamSpeak link was opened (the connect screen takes it)
    @Published var voiceNote: String? { didSet { if let n = voiceNote { DebugLog.shared.add("Voice: \(LogPrivacy.text(n))") } } }
    /// Nothing is heard from the server just now; the connection goes on by itself when it is.
    @Published var lineDown = false { didSet { if lineDown != oldValue { DebugLog.shared.add(lineDown ? "Nothing heard from the server" : "The server is heard again") } } }
    @Published var reconnecting = 0     // > 0: the connection dropped and we are trying again (the try's number)
    @Published var waitingForOld = false // ... because the server still has our old connection
    @Published var conversation: String?  // nil: the channel's chat; else the other person's identity (private chat)
    @Published var privateTabs: [PrivateTab] = []
    @Published var unread = [String: Int]()
    static let channelKey = "#"          // the channel's chat in `unread`; the others are there by identity
    /// The chat is on the screen (not the channels).
    var chatOpen = false { didSet { if chatOpen { readChat() } } }
    private var chatSeen: Bool { chatOpen && UIApplication.shared.applicationState == .active }
    func readChat() { if chatOpen, unread[conversation ?? Self.channelKey] != nil { unread[conversation ?? Self.channelKey] = nil } }
    /// Pokes not dismissed yet, the newest last (at most five).
    @Published var pokes = [Poke]()
    struct Poke: Identifiable, Equatable { let id = UUID(); let text: String }
    /// Counts up when a tapped notification wants the chat shown.
    @Published var chatWanted = 0
    @Published var whisperList: [Int] = []      // client ids my whisper goes to
    @Published var whisperChannels: [Int] = []  // ... and channel ids: everyone in them
    @Published var whispering = false           // the whisper button is held
    @Published var whisperedBy: [String] = []   // who whispers to me now
    @Published var away = false
    @Published var retryPassword = 0            // a channel whose password was refused (asked again)
    private var lastJoin = 0
    private var lastChannel = 0                 // where we are, or were when the connection went
    private var typedPasswords = [Int: String]()   // the channels' passwords used in this connection
    private var whisperFrom = [Int: Date]()
    /// Where our voice goes. The audio thread reads it, so it holds copies: the model is the main thread's.
    private struct Outlet { var client: TsClient?; var codec = 4; var whisper = false; var clients = [Int](); var channels = [Int](); var lastWasWhisper = false }
    @Guarded private var outlet = Outlet()
    /// Something to know for a moment: the server refused what we asked (no permission...), or a privilege key worked.
    @Published var notice: String? { didSet { if notice != nil { noticeGoes() } } }
    private var noticeCount = 0
    /// Those that aren't about something going wrong.
    static let goodNews: Set<String> = ["Privilege key used: your new rights are on.", "Key sent: the server decides whether it works"]

    private func noticeGoes() {
        noticeCount += 1
        let mine = noticeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if self?.noticeCount == mine { self?.notice = nil } }
    }

    struct PrivateTab: Identifiable, Equatable { let uid: String; let name: String; var id: String { uid } }

    private struct Target { var address: String; var nickname: String; var password: String }
    private var target: Target?
    /// The channel asked for when connecting, until we see where the server put us.
    private struct Wanted { let channel: StartChannel; var password = ""; var isStart = false; var isLast = false }
    private var wanted: Wanted?
    private var channelListDone = false
    private var startChannel: StartChannel?     // the channel chosen to join when connecting to this server
    @Published private(set) var startChannelId = 0   // ... in its list (0: none, or it isn't there)
    private var linkKey: String?    // a link's privilege key, used once after connecting
    private var reconnect = Reconnect()
    private var wasConnected = false
    /// How far the tries got that were made again without a word (for the tests).
    private(set) var earlierTries = [String]()
    private(set) var attempt = 0 { didSet { heardFrom = attempt } }
    /// The connection whose voices are heard (its own thread asks).
    @Guarded private var heardFrom = 0
    private var retryWork: DispatchWorkItem?
    private var monitor: NWPathMonitor?
    private var lastPath: (status: NWPath.Status, interface: String?)?

    // MARK: Connecting

    /// [link]: the link the form was filled in from, with its channel and privilege key (used only if the person said so).
    func connect(address: String, nickname: String, password: String, link: JoinLink? = nil, useKey: Bool = false) {
        guard phase == .idle else { return }
        guard ServerAddress.parse(address) != nil else {
            error = "That doesn't look like a server address"
            return
        }
        error = nil
        neededLevel = nil
        // The channel chosen for this server; else, if that's wanted, the one we were in last
        let known = RecentServers.load().first { $0.address.lowercased() == address.lowercased() }
        startChannel = known?.start
        wanted = nil
        if let begin = startChannel {
            wanted = Wanted(channel: begin, password: RecentServers.password(for: RecentServers.favouriteChannelKey(known?.address ?? address)), isStart: true)
        } else if settings.lastChannel, let last = known?.last { wanted = Wanted(channel: last, isLast: true) }
        linkKey = nil
        if let l = link, l.address.lowercased() == address.lowercased() {
            if !l.channel.isEmpty { wanted = Wanted(channel: StartChannel(path: l.channel), password: l.channelPassword) }
            if useKey, !l.token.isEmpty { linkKey = l.token }
        }
        let name = nickname.trimmingCharacters(in: .whitespaces)
        target = Target(address: address, nickname: name.isEmpty ? "Teamsheep" : name, password: password)
        reconnect = Reconnect()
        wasConnected = false
        phase = .connecting
        earlierTries = []
        watchNetwork()
        start()
    }

    /// One try at connecting to the target (also used to reconnect).
    private func start() {
        guard let t = target, let typed = ServerAddress.parse(t.address) else { return }
        status = "Connecting…"
        attempt += 1
        let mine = attempt
        // Connecting again: straight back to the channel we were in
        let back = wasConnected ? lastChannel : 0
        var channel = "", channelPassword = ""
        if back != 0 {
            channel = "/\(back)"; channelPassword = typedPasswords[back] ?? savedChannelPassword(back)
        } else if let w = wanted {
            // A channel chosen in the list has no password with it, but may have one remembered
            channel = w.channel.path; channelPassword = w.password.isEmpty && w.channel.id > 0 ? savedChannelPassword(w.channel.id) : w.password
        }
        channelListDone = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let identity = try IdentityBook.shared.forServer(RecentServers.identity(for: t.address))
                let found = ServerAddress.resolve(typed, dns: DnsClient.srv, nicknames: ServerAddress.myTeamSpeakNicknames)
                DispatchQueue.main.async {
                    guard let self = self, self.phase == .connecting, self.attempt == mine else { return }
                    self.status = "Connecting…"
                    let l = Link(self, mine)
                    self.link = l
                    let c = TsClient(listener: l, log: { DebugLog.shared.add($0) })
                    self.client = c
                    self.streams.send = { [weak c] cmd in c?.sendCommand(cmd) }
                    let ft = FileTransfer(host: c, portOverride: RecentServers.filePort(for: t.address))
                    l.files = ft
                    self.files = ft
                    ServerImages.shared.use(ft, server: t.address)
                    c.connect(TsClient.Options(host: found.host, port: found.port, identity: identity, nickname: t.nickname, serverPassword: t.password,
                                                 defaultChannel: channel, defaultChannelPassword: channelPassword))
                }
            } catch {
                DispatchQueue.main.async { if self?.attempt == mine { self?.fail("Couldn't connect: \(error)") } }
            }
        }
    }

    /// Passes one connection's events on, so a late word from an old connection is ignored.
    private final class Link: TsClientListener {
        private weak var session: Session?
        private let id: Int
        /// This connection's own transfers (set before it starts).
        var files: FileTransfer?
        init(_ session: Session, _ id: Int) { self.session = session; self.id = id }
        func onConnected(clientId: Int) { session?.connected(id, clientId) }
        func onCommand(_ cmd: Command) { files?.onCommand(cmd); session?.handle(id, cmd) }
        func onVoice(_ voice: TsClient.Voice) { session?.heard(id, voice) }
        func onDisconnected(reason: String?) { files?.onDisconnected(); session?.ended(id, reason) }
        func onLineDown(_ down: Bool) {
            DispatchQueue.main.async { [weak session, id] in if let s = session, id == s.attempt, s.phase == .connected { s.lineDown = down } }
        }
        func onLineQuality(pingMs: Int?, lossPercent: Int) {
            DispatchQueue.main.async { [weak session, id] in
                guard let s = session, id == s.attempt, s.phase == .connected else { return }
                if s.pingMs != pingMs { s.pingMs = pingMs }
                if s.lossPercent != lossPercent { s.lossPercent = lossPercent }
            }
        }
    }

    func disconnect() {
        keepLastChannel()
        target = nil
        client?.disconnect()
        reset()
    }

    /// The app is being closed (swiped away): the server is told, so nobody sees us there any longer.
    func leaveNow() {
        keepLastChannel()
        target = nil
        client?.leaveNow()
    }
    /// The app's own session, for what comes from iOS.
    static weak var main: Session?

    /// The server refused our identity's security level: the one it needs (the connect screen offers to raise it).
    @Published var neededLevel: Int?
    private var levelTarget: Target?

    /// The level is raised: to the server that asked for it.
    func connectAgain() {
        neededLevel = nil
        if let t = levelTarget { levelTarget = nil; connect(address: t.address, nickname: t.nickname, password: t.password) }
    }
    /// Which identity that is.
    var levelIdentity: String {
        let chosen = levelTarget.map { RecentServers.identity(for: $0.address) } ?? ""
        return chosen.isEmpty ? IdentityBook.shared.activeId : chosen
    }

    private func fail(_ message: String) {
        error = message
        reset()
    }

    /// Starts watching someone's share.
    func name(of clientId: Int) -> String { model.clients[clientId]?.nickname ?? "Stream" }

    func watch(_ clientId: Int) {
        streams.watch(streamerId: clientId, streamId: model.streams[clientId])
    }

    /// Starts getting ready to share the screen (the person then starts the broadcast from the system's picker).
    func prepareShare() { streams.prepareShare(name: "\(model.ownClient?.nickname ?? "My") screen") }

    func prepareCamera(_ camera: CameraChoice = .front) { streams.prepareCamera(name: "\(model.ownClient?.nickname ?? "My") camera", camera) }

    private func reset() {
        if phase == .connected, !wasKicked { sound(.disconnected) }
        wasKicked = false
        retryWork?.cancel(); retryWork = nil
        monitor?.cancel(); monitor = nil; lastPath = nil
        attempt += 1
        reconnecting = 0; waitingForOld = false
        wasConnected = false
        streams.stopShare()
        streams.stopWatching()
        streams.keepAwakeAlways = false
        voice.stop()
        saveHistory()
        historyServer = nil
        talkTimer?.invalidate(); talkTimer = nil
        lastHeard.removeAll()
        inputMuted = false; pushing = false
        voiceNote = nil; audioNote = nil
        mutedByCall = false; streams.setPausedByCall(false)    // nobody will tell us any more when the call ends
        client = nil
        model.clear()
        chatLog.clear()
        conversation = nil; privateTabs = []; unread = [:]; pokes = []; notice = nil
        whisperWho = []; whisperList = []; whisperChannels = []; whispering = false; whisperedBy = []; whisperFrom = [:]; syncWhisper(); retryPassword = 0; lastJoin = 0
        lastChannel = 0; typedPasswords = [:]; lineDown = false; waitForServer = false
        tree = []
        chat = []
        serverName = ""
        ownChannelId = 0
        startChannel = nil; startChannelId = 0; wanted = nil
        phase = .idle
        status = ""
    }

    // MARK: Actions

    func join(_ channelId: Int, password: String? = nil) {
        lastJoin = channelId
        guard let c = client else { return }
        if let pw = password, !pw.isEmpty {
            typedPasswords[channelId] = pw
            c.sendCommand(Commands.build("clientmove", ("cid", channelId), ("clid", ownId), ("cpw", Crypto.hashPassword(pw))))
        } else {
            c.sendCommand(Commands.build("clientmove", ("cid", channelId), ("clid", ownId)))
        }
    }

    private func passwordKey(_ channelId: Int) -> String { "\(target?.address ?? "")#channel\(channelId)" }
    func savedChannelPassword(_ channelId: Int) -> String { RecentServers.password(for: passwordKey(channelId)) }
    var fileTransfer: FileTransfer? { files }

    /// A channel's saved password, hashed for the file commands ("" when there is none).
    func channelFilePassword(_ cid: Int) -> String {
        let p = typedPasswords[cid] ?? savedChannelPassword(cid)
        return p.isEmpty ? "" : Crypto.hashPassword(p)
    }

    @Published var sendingPicture = false

    private func showNotice(_ text: String) { notice = text }

    /// Pictures into the channel's chat: each is uploaded to the channel's files, then a message points at it.
    func sendPictures(_ images: [Data], text: String = "") {
        guard let c = client, let ft = files, !images.isEmpty, ownChannelId > 0 else { return }
        let cid = ownChannelId
        let cpw = channelFilePassword(cid)
        sendingPicture = true
        DispatchQueue.global().async {
            var failure: String?
            do {
                try ft.createDirectory(cid: cid, dirname: Pictures.pictureFolder, cpw: cpw)
                for (i, data) in images.enumerated() {
                    let name = Pictures.pictureName(ext: "jpg", random: String(UUID().uuidString.prefix(6)))
                    try ft.upload(cid: cid, name: "\(Pictures.pictureFolder)/\(name)", data: [UInt8](data), cpw: cpw)
                    let picture = Pictures.pictureMessage(name: name, cid: cid)
                    let words = i == 0 ? String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max(0, 1000 - picture.count))) : ""
                    c.sendCommand(Commands.build("sendtextmessage", ("targetmode", 2), ("target", cid), ("msg", words.isEmpty ? picture : picture + "\n" + words)))
                }
            } catch let e as FileTransferError {
                failure = "The picture wasn't sent: \(e.message)"
            } catch { failure = "The picture wasn't sent: \(error)" }
            DispatchQueue.main.async {
                self.sendingPicture = false
                if let f = failure { self.showNotice(f) }
            }
        }
    }

    @Published var avatarStatus = ""
    var ownClient: ServerModel.Client? { model.ownClient }

    /// A new profile picture: uploaded as the server's /avatar, then everyone is told its MD5.
    func setAvatar(_ versions: [Data]) {
        guard let c = client, let ft = files, !versions.isEmpty else { return }
        avatarStatus = "Uploading…"
        DispatchQueue.global().async {
            var status = "This server allows only a very small profile picture, or none."
            for (i, data) in versions.enumerated() {
                do {
                    try ft.upload(cid: 0, name: Pictures.avatarUploadName, data: [UInt8](data), overwrite: true)
                    let flag = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    c.sendCommand(Commands.build("clientupdate", ("client_flag_avatar", flag)))
                    status = "Profile picture set."
                    break
                } catch let e as FileTransferError {
                    // too big for this server: the next smaller one
                    if i < versions.count - 1, e.code == 2565 { continue }
                    status = e.code == 2568 ? "This server doesn't allow you a profile picture." : "The profile picture wasn't set: \(e.message)"
                    break
                } catch { status = "The profile picture wasn't set: \(error)"; break }
            }
            DispatchQueue.main.async { self.avatarStatus = status }
        }
    }

    func removeAvatar() {
        client?.sendCommand(Commands.build("clientupdate", ("client_flag_avatar", "")))
        avatarStatus = "Profile picture removed."
    }

    func forgetSavedPasswords() { RecentServers.forgetAllPasswords() }
    func saveChannelPassword(_ pw: String?, _ channelId: Int) { RecentServers.setPassword(pw, for: passwordKey(channelId)) }

    /// A spacer is a line or a title, not a place to be, unless Settings says so.
    func mayJoin(_ ch: ServerModel.Channel) -> Bool { ch.spacer == nil || settings.joinSpacers }

    /// Tapping a channel. A protected one is tried with the saved password, or without any: some people may skip
    /// channel passwords (a server admin). Only when the server refuses is it asked for (`retryPassword`).
    @discardableResult
    func tapChannel(_ ch: ServerModel.Channel) -> Bool {
        if ch.id == ownChannelId { return false }
        if !mayJoin(ch) { return false }
        join(ch.id, password: ch.hasPassword ? savedChannelPassword(ch.id) : nil)
        return true
    }

    /// False: it wasn't sent (no connection just now, or they left), so what was typed should stay.
    @discardableResult func send(_ text: String) -> Bool {
        let msg = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1024))
        guard !msg.isEmpty else { return true }
        guard phase == .connected, !lineDown, let c = client else { notice = "Not connected to the server."; return false }
        if let uid = conversation {
            guard let who = model.clients.values.first(where: { $0.uid == uid }) else {
                notice = "They left the server"
                return false
            }
            chatLog.sendingPrivate(who.id, uid)
            c.sendCommand(Commands.build("sendtextmessage", ("targetmode", 1), ("target", who.id), ("msg", msg)))
        } else {
            guard ownChannelId != 0 else { return false }
            c.sendCommand(Commands.build("sendtextmessage", ("targetmode", 2), ("target", ownChannelId), ("msg", msg)))
        }
        return true
    }

    /// Opens a private chat with a person on the server.
    func openPrivate(_ clientId: Int) {
        guard let who = model.clients[clientId], !who.uid.isEmpty, clientId != ownId else { return }
        chatLog.open(who.uid, who.nickname)
        selectConversation(who.uid)
    }

    func closePrivate(_ uid: String) {
        chatLog.close(uid)
        unread[uid] = nil
        if conversation == uid { conversation = nil }
        refreshChat()
    }

    func selectConversation(_ uid: String?) {
        conversation = uid
        unread[uid ?? Self.channelKey] = nil
        refreshChat()
    }

    // MARK: Voice

    /// While connecting there may be no sound yet that keeps the app running: iOS is asked for a little time, so leaving the
    /// app at that moment doesn't end the try. (Connected, and while connecting again, the audio does it.)
    private var time = UIBackgroundTaskIdentifier.invalid
    private func stayAwake() {
        if phase == .connecting {
            guard time == .invalid else { return }
            time = UIApplication.shared.beginBackgroundTask(withName: "connecting") { [weak self] in self?.letSleep() }
        } else { DispatchQueue.main.async { [weak self] in if self?.phase != .connecting { self?.letSleep() } } }
    }
    private func letSleep() {
        guard time != .invalid else { return }
        UIApplication.shared.endBackgroundTask(time)
        time = .invalid
    }

    private var mutedByCall = false
    private var audioNote: String?      // what the note says about the audio, to take back once it works

    private func startVoice() {
        voice.onInterruption = { [weak self] began in
            guard let self = self, self.phase != .idle else { return }
            if self.settings.pauseStreamsInCalls || !began {
                self.streams.setPausedByCall(began)
                self.streams.setSharePaused(began, .call)
            }
            if began, self.settings.muteInCalls, !self.inputMuted {
                self.mutedByCall = true
                self.setInputMuted(true)
            } else if !began, self.mutedByCall {
                self.mutedByCall = false
                self.setInputMuted(false)
            }
        }
        voice.onTrouble = { [weak self] trouble in
            guard let self = self, self.phase != .idle else { return }
            if let shown = self.audioNote, self.voiceNote == shown { self.voiceNote = nil }
            switch trouble {
            case .microphone(let why)?: self.audioNote = "The microphone couldn't start (\(why)): you can listen but not talk."
            case .audio(let why)?: self.audioNote = "Audio couldn't start: \(why)"
            case nil: self.audioNote = nil
            }
            if let note = self.audioNote { self.voiceNote = note }
        }
        applyVoiceSettings()
        updateTransmitting()
        voice.onFrame = { [weak self] packet in
            guard let self = self else { return }
            let to = self.outlet
            guard let c = to.client else { return }
            if to.whisper != to.lastWasWhisper { self._outlet.change { $0.lastWasWhisper = to.whisper } }
            if to.whisper { c.sendWhisper(codec: to.codec, opus: packet, channels: to.channels, clients: to.clients) }
            else { c.sendVoice(codec: to.codec, opus: packet) }
        }
        voice.onStopped = { [weak self] in
            guard let self = self else { return }
            let to = self.outlet
            guard let c = to.client else { return }
            self._outlet.change { $0.lastWasWhisper = false }
            if to.lastWasWhisper { c.sendWhisper(codec: to.codec, opus: [], channels: to.channels, clients: to.clients) }
            else { c.sendVoiceStop(codec: to.codec) }
        }
        voice.requestPermission { [weak self] ok in
            Notices.shared.ask()      // after the microphone's question, not on top of it
            guard let self = self, self.phase == .connected else { return }
            if !ok { self.voiceNote = "Microphone access is off: you can listen but not talk. Turn it on in Settings → Teamsheep." }
            self.voice.start(capture: ok)
        }
        talkTimer?.invalidate()
        talkTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.clearStaleTalking() }
    }

    private func updateTransmitting() {
        voice.setGate(allowed: !inputMuted && !deafened, held: pushing || whispering)
    }

    var micLevel: Float { voice.level * settings.micVolume }

    @Published var volumes: [String: Float] = (UserDefaults.standard.dictionary(forKey: "personVolumes") as? [String: Float]) ?? [:]

    /// One person's volume (kept by their identity).
    func setVolume(_ v: Float, for c: ServerModel.Client) {
        volumes[c.uid] = abs(v - 1) < 0.01 ? nil : v
        UserDefaults.standard.set(volumes, forKey: "personVolumes")
        voice.setVolume(clientId: c.id, volume: v)
    }

    func setAway(_ on: Bool) {
        if on != away { sound(on ? .awayOn : .awayOff) }
        away = on
        client?.sendCommand(Commands.build("clientupdate", ("client_away", on), ("client_away_message", "")))
    }

    // MARK: Whisper

    func toggleWhisperTarget(_ c: ServerModel.Client) {
        if let i = whisperWho.firstIndex(of: c.uid) { whisperWho.remove(at: i) } else { whisperWho.append(c.uid) }
        matchWhisperList()
        sound(whisperList.contains(c.id) ? .whisperOn : .whisperOff)
    }

    /// Whom it goes to, by who they are: the server numbers people anew when they, or we, come back, and an old number can be
    /// someone else's by then. Those who aren't here are left out until they are.
    private var whisperWho = [String]()

    private func matchWhisperList() {
        let here = whisperWho.flatMap { uid in model.clients.values.filter { $0.uid == uid && $0.id != ownId }.map { $0.id } }
        if here != whisperList { whisperList = here }
        if whispering, !canWhisper { setWhispering(false) } else { syncWhisper() }
    }

    func toggleWhisperChannel(_ ch: ServerModel.Channel) {
        if let i = whisperChannels.firstIndex(of: ch.id) { whisperChannels.remove(at: i) } else { whisperChannels.append(ch.id) }
        syncWhisper()
        sound(whisperChannels.contains(ch.id) ? .whisperOn : .whisperOff)
    }

    var canWhisper: Bool { !whisperList.isEmpty || !whisperChannels.isEmpty }

    func clearWhisperList() { whisperWho = []; whisperList = []; whisperChannels = []; setWhispering(false); syncWhisper() }

    func setWhispering(_ on: Bool) {
        whispering = on && canWhisper
        syncWhisper()
        updateTransmitting()
    }

    private func syncWhisper() {
        let on = whispering, clients = whisperList, channels = whisperChannels
        _outlet.change { $0.whisper = on; $0.clients = clients; $0.channels = channels }
    }

    // MARK: Admin (the server decides who may)

    func moveHere(_ c: ServerModel.Client) {
        client?.sendCommand(Commands.build("clientmove", ("clid", c.id), ("cid", ownChannelId)))
    }
    func kick(_ c: ServerModel.Client, fromServer: Bool, reason: String) {
        client?.sendCommand(Commands.build("clientkick", ("clid", c.id), ("reasonid", fromServer ? 5 : 4), ("reasonmsg", String(reason.prefix(80)))))
    }
    func ban(_ c: ServerModel.Client, seconds: Int, reason: String) {
        client?.sendCommand(Commands.build("banclient", ("clid", c.id), ("time", seconds), ("banreason", String(reason.prefix(80)))))
    }

    // MARK: Channels (the server decides who may)

    func createChannel(_ s: ChannelEdits.Settings) { client?.sendCommand(ChannelEdits.create(s).line) }
    func editChannel(_ ch: ServerModel.Channel, _ s: ChannelEdits.Settings) { for e in ChannelEdits.edits(ch, s) { client?.sendCommand(e.line) } }
    func moveChannel(_ ch: ServerModel.Channel, to spot: ChannelMove.Spot) {
        guard let p = ChannelMove.place(spot, of: ch, in: tree) else { return }
        client?.sendCommand((p.parent == ch.parent ? ChannelEdits.reorder(ch, after: p.after) : ChannelEdits.move(ch, parent: p.parent, after: p.after)).line)
    }
    func deleteChannel(_ ch: ServerModel.Channel) { client?.sendCommand(ChannelEdits.delete(ch).line) }
    func peopleIn(_ channelId: Int) -> Int { model.clients.values.filter { $0.channel == channelId && $0.type != 1 }.count }

    /// A privilege key from the server (to become an administrator). The server's answer shows as a notice.
    func usePrivilegeKey(_ key: String) {
        let t = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        client?.sendCommand(Commands.build("tokenuse", ("token", t), ("return_code", "token-use")))
        DebugLog.shared.add("Used a privilege key")
        notice = "Key sent: the server decides whether it works"
    }

    // Groups
    func liveClient(_ id: Int) -> ServerModel.Client? { model.clients[id] }
    func serverGroupChoices() -> [ServerModel.GroupChoice] { model.serverGroupChoices() }
    func channelGroupChoices() -> [ServerModel.Group] { model.channelGroupChoices() }
    func channelGroupName(_ id: Int) -> String { model.channelGroups[id]?.name ?? "" }
    func serverGroupName(_ id: Int) -> String { model.serverGroups[id]?.name ?? "Group \(id)" }
    func canSwitchChannelGroup(from: Int, to: ServerModel.Group) -> Bool { model.groupPowers.canSwitch(from: model.channelGroups[from], to: to) }

    func setServerGroup(_ c: ServerModel.Client, _ groupId: Int, member: Bool) {
        guard c.databaseId != 0 else { notice = "This person's server number isn't known yet, so groups can't be changed."; return }
        client?.sendCommand(member ? GroupEdits.addToServerGroup(groupId: groupId, databaseId: c.databaseId)
                                   : GroupEdits.removeFromServerGroup(groupId: groupId, databaseId: c.databaseId))
    }

    func setChannelGroup(_ c: ServerModel.Client, _ groupId: Int) {
        guard c.databaseId != 0 else { notice = "This person's server number isn't known yet, so groups can't be changed."; return }
        client?.sendCommand(GroupEdits.setChannelGroup(groupId: groupId, channelId: c.channel, databaseId: c.databaseId))
    }

    func requestDescription(_ id: Int) { client?.sendCommand(ChannelEdits.description(id).line) }

    /// What each client last reported about its line (asked for from the person's sheet).
    @Published var connectionInfo = [Int: ConnectionInfo]()

    func requestConnectionInfo(_ clientId: Int) {
        client?.sendCommand(ConnectionInfo.request(clientId: clientId))
    }

    func poke(_ c: ServerModel.Client, _ text: String) {
        client?.sendCommand(Commands.build("clientpoke", ("clid", c.id), ("msg", String(text.prefix(100)))))
    }

    func channel(_ id: Int) -> ServerModel.Channel? { model.channels[id] }

    /// Every channel that can have files (spacers can't), by name.
    func allChannels() -> [ServerModel.Channel] {
        model.channels.values.filter { $0.spacer == nil }.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
    var whisperNames: [String] {
        whisperList.compactMap { model.clients[$0]?.nickname } + whisperChannels.compactMap { model.channels[$0].map { "# " + $0.displayName } }
    }

    /// The lines of the server's info window.
    var serverInfo: [(String, String)] { ServerInfo.rows(model.serverVars, people: model.clients.values.filter { $0.type == 0 }.count,
                                                                  channels: model.channels.count, pingMs: pingMs) }
    var welcomeMessage: String { model.welcomeMessage }
    var serverIcon: ServerFile? {
        guard let id = model.serverVars["virtualserver_icon_id"].flatMap({ Int64($0) }) else { return nil }
        return ServerFile.icon(id < 0 ? id + (1 << 32) : id)
    }
    /// The server's own button: a web page, and what it is called.
    var serverSite: (name: String, url: URL)? {
        let at = model.serverVars["virtualserver_hostbutton_url"] ?? "", name = model.serverVars["virtualserver_hostbutton_tooltip"] ?? ""
        guard at.lowercased().hasPrefix("https://") || at.lowercased().hasPrefix("http://"), let url = URL(string: at) else { return nil }
        return (name.isEmpty ? at : name, url)
    }
    var serverBanner: ServerBanner? { ServerBanner.from(model.serverVars) }

    func canTalk(_ c: ServerModel.Client) -> Bool { model.canTalk(c) }

    /// The icons beside a person: those of their server groups and their own.
    func badgeIds(_ c: ServerModel.Client) -> [Int64] {
        var ids = [Int64]()
        for g in c.serverGroups { if let icon = model.serverGroups[g]?.iconId, icon > 0 { ids.append(icon) } }
        if c.iconId > 0 { ids.append(c.iconId) }
        return ids
    }

    /// Another server from the star menu.
    func switchTo(_ r: RecentServer) {
        let pw = RecentServers.password(for: r.address)
        disconnect()
        connect(address: r.address, nickname: r.nickname, password: pw)
    }

    private func applyLook() {
        Tr.use(settings.language)
        Chat.words = Tr.chatWords()
        let now = settings.look(phoneDark: phoneDark)
        Ts.look = now
        if look != now { look = now }
    }

    /// Automatic theme: the phone's dark mode may have been switched while the app was away.
    func readPhoneTheme() {
        let dark = UIScreen.main.traitCollection.userInterfaceStyle != .light
        guard dark != phoneDark else { return }
        phoneDark = dark
        applyLook()
    }

    private let headset = HeadsetButton()

    private func updateHeadsetButton() {
        headset.onPress = { [weak self] in
            guard let self = self, self.phase == .connected else { return }
            self.setPushing(!self.pushing)
            self.sound(self.pushing ? .micUnmuted : .micMuted)   // the phone is likely in a pocket: say which it is now
        }
        let was = headset.isOn
        headset.set(HeadsetButton.wanted(setting: settings.headsetPtt, activation: settings.activation, connected: phase == .connected))
        if was, !headset.isOn, pushing { setPushing(false) }
    }

    func applyVoiceSettings() {
        updateHeadsetButton()
        SoundPlayer.shared.usePack(settings.soundPack)
        applyRelay()
        voice.configure(activation: settings.activation, threshold: settings.threshold, tailMs: settings.tailMs, micGain: settings.micVolume)
        voice.voiceVolume = settings.voiceGain
        voice.aiNoiseRemoval = settings.aiNoiseRemoval
        // iOS gives the headset's button only to an app that has the audio to itself
        voice.change(to: .init(mode: settings.playAs, headphones: settings.useHeadphones, noiseRemoval: settings.noiseRemoval, mixing: !headset.isOn))
        streams.keepAwakeAlways = settings.keepScreenOn && phase == .connected
    }

    /// The microphone button: muted, the server shows the crossed microphone beside our name.
    /// Quiet for the first seconds after connecting, while the server lists who is already there.
    private var soundsFrom = Date.distantPast
    private var ownNewChannel: (id: Int, until: Date, heard: Bool)?
    private var wasKicked = false   // from the server: its own sound plays, not "disconnected" on top

    private func eventSound(_ e: SoundEvent) { if Date() >= soundsFrom { sound(e) } }

    func sound(_ e: SoundEvent) {
        if settings.wants(e), !deafened || e == .soundMuted { SoundPlayer.shared.play(e, volume: settings.soundVolume) }
    }

    func setInputMuted(_ on: Bool) {
        sound(on ? .micMuted : .micUnmuted)
        inputMuted = on
        updateTransmitting()
        client?.sendCommand(Commands.build("clientupdate", ("client_input_muted", on)))
    }
    func setPushing(_ on: Bool) { pushing = on; updateTransmitting() }

    func setDeafened(_ on: Bool) {
        if !on { deafened = false }
        sound(on ? .soundMuted : .soundUnmuted)
        deafened = on
        voice.outputMuted = on
        updateTransmitting()
        client?.sendCommand(Commands.build("clientupdate", ("client_output_muted", on)))
    }

    private func clearStaleTalking() {
        if !whisperFrom.isEmpty { updateWhisperedBy() }
        let now = Date()
        var changed = false
        for (id, at) in lastHeard where now.timeIntervalSince(at) > 0.4 {
            lastHeard.removeValue(forKey: id)
            if model.setTalking(id, false) { changed = true }
        }
        if changed { refresh() }
    }

    // MARK: From the connection (its own queue; the work moves to the main queue in order)

    fileprivate func connected(_ id: Int, _ clientId: Int) {
        DispatchQueue.main.async {
            guard id == self.attempt else { return }
            self.ownId = clientId
            self.phase = .connected
            self.sound(self.reconnecting > 0 ? .reconnected : .connected)
            self.soundsFrom = Date().addingTimeInterval(3)
            self.wasKicked = false
            self.status = "Connected"
            self.wasConnected = true
            if let t = self.target { RecentServers.remember(RecentServer(address: t.address, nickname: t.nickname)) }
            self.reconnect.connected()
            self.reconnecting = 0
            self.waitingForOld = false; self.waitForServer = false; self.lineDown = false
            self.error = nil
            self.startVoice()
            self.restoreHistory()
            if let key = self.linkKey { self.linkKey = nil; self.usePrivilegeKey(key) }
            if self.deafened { self.client?.sendCommand(Commands.build("clientupdate", ("client_output_muted", true))) }
            if self.inputMuted { self.client?.sendCommand(Commands.build("clientupdate", ("client_input_muted", true))) }
            for (i, cmd) in ["servergrouplist", "channelgrouplist", "servergetvariables"].enumerated() {
                self.client?.sendCommand(Commands.build(cmd, ("return_code", "quiet-\(i)")))
            }
        }
    }

    // MARK: Chat history

    /// The lines from earlier connections to this server go ahead of today's (once: a reconnect keeps the chat).
    private func restoreHistory() {
        guard historyServer == nil, settings.keepHistory, let t = target, let server = ChatHistory.serverKey(t.address) else { return }
        let mine = attempt
        DispatchQueue.global(qos: .userInitiated).async { [weak self, history] in
            let kept = history.load(server, now: Int64(Date().timeIntervalSince1970 * 1000))
            DispatchQueue.main.async {
                guard let self = self, self.attempt == mine, self.phase == .connected, self.historyServer == nil else { return }
                self.chatLog.restore(kept)
                self.historyServer = server
                if !kept.isEmpty { self.refreshChat() }
            }
        }
    }

    private func saveHistorySoon() {
        guard historyServer != nil, historySave == nil else { return }
        let job = DispatchWorkItem { [weak self] in self?.saveHistory() }
        historySave = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: job)
    }

    /// Writes the chat as it is now (also when the app goes to the background: iOS may end it there).
    func saveHistory() {
        historySave?.cancel(); historySave = nil
        guard let server = historyServer, settings.keepHistory else { return }
        history.save(server, chatLog.keys().map { ($0, chatLog.entries($0)) }, now: Int64(Date().timeIntervalSince1970 * 1000))
    }

    /// Every server's saved chat, and the lines on screen now.
    func clearHistory() {
        historySave?.cancel(); historySave = nil
        history.clear()
        chatLog.clearLines()
        refreshChat()
    }

    // MARK: At the start

    var openedByLink = false
    private var startedUp = false

    /// When the app opens: the favourite marked for it connects by itself (not when a link opened the app).
    func startUp() {
        guard !startedUp, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        startedUp = true
        UpdateWindow.shared.start()
        if settings.checkUpdates { UpdateCheck.shared.start() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, !self.openedByLink, self.phase == .idle, let r = RecentServers.load().first(where: { $0.auto }) else { return }
            self.connect(address: r.address, nickname: r.nickname, password: RecentServers.password(for: r.address))
        }
    }

    /// Back on the screen: the phone may have kept the app for days.
    func cameBack() {
        guard startedUp else { return }
        if settings.checkUpdates { UpdateCheck.shared.start(after: UpdateCheck.longAway) }
        UpdateWindow.shared.look()
    }

    /// Where the server put us, against the channel asked for: it doesn't refuse a missing channel or a wrong password, it
    /// just puts us in its default one. Looked at once the whole list is in.
    private func channelReached() {
        guard let want = wanted, channelListDone, phase == .connected, let me = model.ownClient else { return }
        wanted = nil
        guard let found = want.channel.among(model.channels), let ch = model.channels[found.id] else {
            DebugLog.shared.add("The channel asked for isn't there")
            if !want.isLast { notice = tr("Couldn't join %1$@: there's no such channel, or its password is wrong. You're in the server's default channel.", want.channel.path) }
            return
        }
        if want.isStart, found != want.channel, let t = target {
            DebugLog.shared.add("The channel to join when connecting was remembered as it is now")
            RecentServers.setStart(found, for: t.address)
            startChannel = found; startChannelId = found.id
        }
        if ch.id == me.channel { return }
        let password = want.password.isEmpty ? savedChannelPassword(ch.id) : want.password
        // Where we were last isn't asked for: no window for its password either
        if want.isLast, ch.hasPassword, password.isEmpty { return }
        DebugLog.shared.add("Joining the channel asked for \(LogPrivacy.channel(ch.name))")
        join(ch.id, password: ch.hasPassword ? password : nil)
    }

    /// The channel we join from now on when connecting to this server (nil: the server's default one).
    func setStartChannel(_ ch: ServerModel.Channel?) {
        guard let t = target else { return }
        startChannel = ch.map { StartChannel(path: StartChannel.path(of: $0.id, in: model.channels), id: $0.id) }
        startChannelId = ch?.id ?? 0
        RecentServers.setStart(startChannel, for: t.address)
        DebugLog.shared.add(ch == nil ? "No channel chosen to join when connecting" : "Chosen to join when connecting: \(LogPrivacy.channel(ch?.name ?? ""))")
    }

    /// Where we are, for the next time we connect here (if that's wanted).
    private func keepLastChannel() {
        guard settings.lastChannel, phase == .connected, wanted == nil, ownChannelId != 0, let t = target else { return }
        RecentServers.setLast(StartChannel(path: StartChannel.path(of: ownChannelId, in: model.channels), id: ownChannelId), for: t.address)
    }

    fileprivate func handle(_ id: Int, _ cmd: Command) {
        DispatchQueue.main.async {
            guard id == self.attempt else { return }
            self.process(cmd)
        }
    }

    /// Whether an answer of the server's is news to the person: not that all is well or that there is nothing to list, and
    /// not what is said where it was asked for (the file browser, a stream that was left).
    static func worthTelling(_ id: Int, _ code: String) -> Bool {
        id != 0 && id != 1281 && !["quiet", "ft-", "stream-leave"].contains { code.hasPrefix($0) }
    }

    /// After a lost connection the server may still have our old self, and calls the new one "Robin1". The name to take back
    /// when the old one leaves; nil: nothing to do.
    static func nameToTakeBack(leaving: [ServerModel.Client], own: ServerModel.Client?, wanted: String) -> String? {
        guard let own = own, !own.uid.isEmpty, !wanted.isEmpty, own.nickname != wanted else { return nil }
        return leaving.contains { $0.id != own.id && $0.uid == own.uid && $0.nickname == wanted } ? wanted : nil
    }

    private func process(_ cmd: Command) {
        if cmd.name == "notifyclientleftview", let name = target?.nickname {
            let leaving = cmd.groups.compactMap { $0["clid"].flatMap { Int($0) } }.compactMap { model.clients[$0] }
            if let name = Self.nameToTakeBack(leaving: leaving, own: model.ownClient, wanted: name) {
                client?.sendCommand(Commands.build("clientupdate", ("client_nickname", name), ("return_code", "quiet-name")))
            }
        }
        // Everyone on the server is seen, not only those in our own channel; a new channel is asked for too
        if cmd.name == "channellistfinished" { channelListDone = true; client?.sendCommand("channelsubscribeall") }
        if cmd.name == "notifychannelcreated", let cid = cmd["cid"] { client?.sendCommand(Commands.build("channelsubscribe", ("cid", cid))) }
        if let info = ConnectionInfo.parse(cmd) {
            if !info.isEmpty { connectionInfo[info.clientId] = info }
            return
        }
        if cmd.name == "error", cmd["id"] == "781", lastJoin != 0 {
            saveChannelPassword(nil, lastJoin)
            typedPasswords[lastJoin] = nil
            retryPassword = lastJoin
            return
        }
        if cmd.name == "error", cmd["return_code"] == "token-use", cmd["id"] == "0" {
            notice = "Privilege key used: your new rights are on."
            return
        }
        if cmd.name == "error", let id = Int(cmd["id"] ?? ""), Self.worthTelling(id, cmd["return_code"] ?? ""), phase == .connected {   // (while connecting, `ended` tells)
            if id == 2568 { sound(.permissionRefused) }   // "insufficient client permissions"
            let said = cmd["msg"] ?? ""
            notice = said.isEmpty ? "The server refused that: error \(id)" : "The server refused that: \(said)"
        }
        let before = watched()
        if cmd.name == "notifychannelcreated", cmd["invokerid"].flatMap({ Int($0) }) == ownId, let id = cmd["cid"].flatMap({ Int($0) }) {
            // Yours: the move into it and your channel group there follow at once, and one sound is enough
            ownNewChannel = (id, Date().addingTimeInterval(5), settings.soundPack && SoundPack.shared.pack?.file(.channelCreated) != nil && settings.wants(.channelCreated))
        }
        for e in SoundCues.of(cmd, model) {
            if let own = ownNewChannel, own.until > Date(), (cmd["ctid"] ?? cmd["cid"]).flatMap({ Int($0) }) == own.id,
               e == .channelGroupChanged || (own.heard && (e == .channelSwitched || e == .moved)) { continue }
            if e == .kickedServer || e == .banned { wasKicked = true; sound(e) } else { eventSound(e) }
        }
        let changed = model.apply(cmd)
        if cmd.name == "notifychanneldeleted" { whisperChannels.removeAll { model.channels[$0] == nil } }
        channelReached()
        announce(before, watched())
        streams.onCommand(cmd, ownId: ownId, ownChannel: model.ownClient?.channel ?? 0, channelOf: { self.model.clients[$0]?.channel })
        let result = chatLog.handle(cmd, model)
        if changed { refresh() }
        if let m = result.message, !m.entry.outgoing, !m.entry.text.isEmpty {
            var key = Self.channelKey
            if case .privateChat(let uid) = m.key { key = uid }
            if !chatSeen || key != conversation ?? Self.channelKey { unread[key, default: 0] += 1 }
        }
        if let m = result.message, case .privateChat(let uid) = m.key, !m.entry.outgoing, !m.entry.text.isEmpty {
            Notices.shared.show(.init(title: chatLog.privateNames[uid] ?? tr("Private chat"), text: MessageText.plain(m.entry.text), chat: uid))
        }
        if let m = result.message, !m.entry.text.isEmpty {
            if m.entry.outgoing { sound(.messageSent) }
            else if case .privateChat = m.key { eventSound(.privateMessage) }
            else { eventSound(.message) }
        }
        if result.poke != nil { eventSound(.poke) }
        if let poke = result.poke {
            let who = tr("%1$@ poked you", poke.fromName), text = MessageText.plain(poke.text)
            pokes = Array((pokes + [Poke(text: who + (text.isEmpty ? "" : ": \(text)"))]).suffix(5))
            Notices.shared.show(.init(title: who, text: text))
        }
        if !result.changed.isEmpty { refreshChat(); saveHistorySoon() }
    }

    /// Who is in our channel, and who of them streams (to tell what changed).
    private struct Watched { var channel = 0; var people = Set<Int>(); var streaming = Set<Int>() }

    private func watched() -> Watched {
        let me = model.ownClient?.channel ?? 0
        var w = Watched(channel: me)
        guard me > 0 else { return w }
        for c in model.clients.values where c.channel == me && c.type == 0 && c.id != ownId {
            w.people.insert(c.id)
            if c.streaming { w.streaming.insert(c.id) }
        }
        return w
    }

    /// Streams that started or stopped in our channel (people coming and going: see `SoundCues`).
    private func announce(_ a: Watched, _ b: Watched) {
        guard phase == .connected, a.channel == b.channel, a.channel > 0 else { return }
        if !b.streaming.subtracting(a.streaming).isEmpty { eventSound(.streamStarted) }
        // Someone who left with their stream is heard leaving
        let ended = a.streaming.subtracting(b.streaming)
        if !ended.isDisjoint(with: b.people) { eventSound(.streamStopped) }
    }

    fileprivate func heard(_ id: Int, _ v: TsClient.Voice) {
        if id != heardFrom { return }
        voice.play(clientId: v.clientId, packetId: v.packetId, opus: v.data)
        DispatchQueue.main.async {
            if id != self.attempt { return }
            if v.data.isEmpty {
                self.lastHeard.removeValue(forKey: v.clientId)
                if self.model.setTalking(v.clientId, false) { self.refresh() }
            } else {
                self.lastHeard[v.clientId] = Date()
                if v.whisper {
                    if self.whisperFrom[v.clientId] == nil { self.eventSound(.whisperReceived) }
                    self.whisperFrom[v.clientId] = Date()
                }
                if self.model.setTalking(v.clientId, true) { self.refresh() }
            }
            self.updateWhisperedBy()
        }
    }

    private func updateWhisperedBy() {
        let now = Date()
        whisperFrom = whisperFrom.filter { now.timeIntervalSince($0.value) < 1.0 }
        let names = whisperFrom.keys.compactMap { model.clients[$0]?.nickname }.sorted()
        if names != whisperedBy { whisperedBy = names }
    }

    fileprivate func ended(_ id: Int, _ reason: String?) {
        DispatchQueue.main.async {
            guard id == self.attempt, self.phase != .idle else { return }
            let c = self.client
            let lost = (c?.lostConnection ?? false) || self.reconnecting > 0
            if self.target != nil, !self.wasConnected, self.reconnecting == 0, self.reconnect.firstTryAgain(c?.end) {
                DebugLog.shared.add("The first try ended early: once more")
                self.earlierTries.append(c?.steps ?? "")
                self.attempt += 1
                let mine = self.attempt
                self.client = nil
                self.model.clear()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    if self.attempt == mine, self.phase == .connecting { self.start() }
                }
                return
            }
            let decision = self.target == nil
                ? Reconnect.Decision.giveUp
                : self.reconnect.ended(lost: lost, wasConnected: self.wasConnected, refusal: c?.refusal, flooded: c?.refusedForFlooding ?? false)
            guard case let .retry(seconds, attempt, old) = decision else {
                if c?.refusal == "519", let level = c.flatMap({ Int($0.refusalExtra) }), let t = self.target {
                    self.reset()
                    self.levelTarget = t
                    self.neededLevel = level
                } else if c?.refusedForFlooding == true {
                    self.fail("The server wants a short pause: there were too many connections in a short time. Try again in half a minute.")
                } else if let reason = reason { self.fail(reason) } else { self.reset() }
                return
            }
            self.waitForServer = c?.refusal != nil
            // The connection went away (Wi-Fi to mobile data, a tunnel...): everything of it is let go, then tried again
            self.attempt += 1
            if self.wasConnected, self.reconnecting == 0 { self.sound(.connectionLost) }
            self.client = nil
            self.streams.stopShare()
            self.streams.stopWatching()
            self.voice.hold()
            self.talkTimer?.invalidate(); self.talkTimer = nil
            self.lastHeard.removeAll()
            self.model.clear()   // people come back with new ids; the chat stays
            self.matchWhisperList()
            self.lineDown = false
            self.phase = .connecting
            self.reconnecting = attempt
            self.waitingForOld = old
            self.error = old ? nil : (reason ?? "Connection lost")
            self.status = old ? "Reconnecting… The server still has your old connection: waiting for it to let go." : "Connection lost."
            self.scheduleRetry(seconds)
        }
    }

    /// Whether the phone's audio is on (for the tests).
    var audioOn: Bool { voice.running }

    /// Cuts the connection as if the network had failed (for the tests).
    func debugDropConnection() { client?.networkGone("test: network lost") }

    #if DEBUG
    /// Fills the screens with made-up server data (for the screenshot tests).
    func debugLoad(_ lines: [String]) {
        for l in lines {
            guard let cmd = try? Commands.parse(l) else { continue }
            if cmd.name == "initserver" { _ = model.apply(cmd); ownId = model.ownClientId; continue }
            process(cmd)
        }
        ownId = model.ownClientId
        phase = .connected
        refresh()
    }
    /// The channel to join when connecting, as if it had been chosen.
    func debugStart(_ start: StartChannel?) { startChannel = start; refresh() }
    #endif

    private func scheduleRetry(_ seconds: Int) {
        retryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.reconnecting > 0, self.client == nil, self.phase == .connecting else { return }
            self.start()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
    }

    /// The phone's network. When it changes (Wi-Fi to mobile data) or comes back, the connection goes on over it, and nobody
    /// notices much. Only when the server has been silent for too long is a new connection made; a network coming back
    /// hurries that, unless it is the server that wants the wait.
    private func watchNetwork() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            // Another Wi-Fi has the same name of interface, but another way out
            let interface = path.availableInterfaces.first.map { "\($0.type)-\($0.name) " + path.gateways.map { "\($0)" }.sorted().joined(separator: ",") }
            DispatchQueue.main.async { self?.pathChanged(path.status, interface) }
        }
        m.start(queue: DispatchQueue(label: "network-watch"))
        monitor = m
    }

    private func pathChanged(_ status: NWPath.Status, _ interface: String?) {
        let before = lastPath
        lastPath = (status, interface)
        guard let before = before, target != nil else { return }
        if status != .satisfied {
            if before.status == .satisfied { client?.networkAway() }
        } else if before.status != .satisfied || before.interface != interface {
            if let c = client { c.networkChanged() } else if reconnecting > 0, !waitForServer { scheduleRetry(1) }
        }
    }
    private var waitForServer = false   // it refused the last try for the time being

    private func refresh() {
        for c in model.clients.values { if let v = volumes[c.uid] { voice.setVolume(clientId: c.id, volume: v) } }
        let codec = model.ownChannel?.codec ?? 4     // of the channel we are in: 4 voice, 5 music
        if codec != outlet.codec { _outlet.change { $0.codec = codec } }
        tree = model.tree()
        if !whisperWho.isEmpty || !whisperChannels.isEmpty { matchWhisperList() }
        serverName = model.serverName
        let before = ownChannelId
        ownChannelId = model.ownClient?.channel ?? 0
        if ownChannelId != 0 { lastChannel = ownChannelId }
        if ownChannelId != before { keepLastChannel() }   // the app may be closed without leaving
        let begin = startChannel?.among(model.channels)?.id ?? 0
        if begin != startChannelId { startChannelId = begin }
        refreshChat()
    }

    private func refreshChat() {
        privateTabs = chatLog.privateNames.keys.map { PrivateTab(uid: $0, name: chatLog.privateNames[$0] ?? "Private chat") }
        if let uid = conversation {
            chat = chatLog.entries(.privateChat(uid))
        } else {
            chat = ownChannelId == 0 ? [] : chatLog.entries(.channel(ownChannelId))
        }
    }
}
