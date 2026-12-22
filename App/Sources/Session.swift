import Foundation
import SwiftUI
import TSProto

/// One connection to a server, as the screens see it. The model and chat are only touched on the main queue.
final class Session: ObservableObject, TsClientListener {
    enum Phase { case idle, connecting, connected }

    @Published var phase = Phase.idle
    @Published var status = ""
    @Published var serverName = ""
    @Published var tree: [ServerModel.Node] = []
    @Published var ownChannelId = 0
    @Published var chat: [Chat.Entry] = []
    @Published var error: String?

    private var client: TsClient?
    private let model = ServerModel()
    private let chatLog = Chat()
    private(set) var ownId = 0
    let streams = StreamEngine()
    private let voice = VoiceEngine()
    private var lastHeard = [Int: Date]()
    private var talkTimer: Timer?

    @Published var micOpen = false      // always sending (voice on)
    @Published var pushing = false      // push-to-talk held
    @Published var deafened = false
    @Published var voiceNote: String?

    // MARK: Connecting

    func connect(address: String, nickname: String, password: String) {
        guard phase == .idle else { return }
        guard let typed = ServerAddress.parse(address) else {
            error = "That doesn't look like a server address."
            return
        }
        error = nil
        phase = .connecting
        status = "Looking up the server…"
        let name = nickname.trimmingCharacters(in: .whitespaces).isEmpty ? "Teamsheep" : nickname.trimmingCharacters(in: .whitespaces)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let identity = try IdentityStore.loadOrCreate()
                let found = ServerAddress.resolve(typed, dns: DnsClient.srv, nicknames: ServerAddress.myTeamSpeakNicknames)
                DispatchQueue.main.async {
                    guard let self = self, self.phase == .connecting else { return }
                    self.status = "Connecting…"
                    let c = TsClient(listener: self)
                    self.client = c
                    self.streams.send = { [weak c] cmd in c?.sendCommand(cmd) }
                    c.connect(TsClient.Options(host: found.host, port: found.port, identity: identity, nickname: name, serverPassword: password))
                }
            } catch {
                DispatchQueue.main.async { self?.fail("Couldn't start: \(error)") }
            }
        }
    }

    func disconnect() {
        client?.disconnect()
        reset()
    }

    private func fail(_ message: String) {
        error = message
        reset()
    }

    /// Starts watching someone's share.
    func watch(_ clientId: Int) {
        streams.watch(streamerId: clientId, streamId: model.streams[clientId])
    }

    /// Starts getting ready to share the screen (the person then starts the broadcast from the system's picker).
    func prepareShare() { streams.prepareShare(name: "\(model.ownClient?.nickname ?? "My") screen") }

    private func reset() {
        streams.stopShare()
        streams.stopWatching()
        voice.stop()
        talkTimer?.invalidate(); talkTimer = nil
        lastHeard.removeAll()
        micOpen = false; pushing = false
        client = nil
        model.clear()
        chatLog.clear()
        tree = []
        chat = []
        serverName = ""
        ownChannelId = 0
        phase = .idle
        status = ""
    }

    // MARK: Actions

    func join(_ channelId: Int) {
        guard let c = client else { return }
        c.sendCommand(Commands.build("clientmove", ("cid", channelId), ("clid", ownId)))
    }

    func send(_ text: String) {
        let msg = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1024))
        guard !msg.isEmpty, let c = client, ownChannelId != 0 else { return }
        c.sendCommand(Commands.build("sendtextmessage", ("targetmode", 2), ("target", ownChannelId), ("msg", msg)))
    }

    // MARK: Voice

    private func startVoice() {
        voice.onFrame = { [weak self] packet in
            guard let self = self, let c = self.client else { return }
            c.sendVoice(codec: self.sendCodec, opus: packet)
        }
        voice.onStopped = { [weak self] in
            guard let self = self, let c = self.client else { return }
            c.sendVoiceStop(codec: self.sendCodec)
        }
        voice.requestPermission { [weak self] ok in
            guard let self = self, self.phase == .connected else { return }
            guard ok else { self.voiceNote = "Microphone access is off: you can listen but not talk. Turn it on in Settings."; return }
            do { try self.voice.start() } catch { self.voiceNote = "Audio couldn't start: \(error)" }
        }
        talkTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.clearStaleTalking() }
    }

    /// The codec of the channel we are in (4 voice, 5 music).
    private var sendCodec: Int { model.ownChannel?.codec ?? 4 }

    private func updateTransmitting() {
        voice.setTransmitting((micOpen || pushing) && !deafened)
    }

    func setMicOpen(_ on: Bool) { micOpen = on; updateTransmitting() }
    func setPushing(_ on: Bool) { pushing = on; updateTransmitting() }

    func setDeafened(_ on: Bool) {
        deafened = on
        voice.outputMuted = on
        updateTransmitting()
        client?.sendCommand(Commands.build("clientupdate", ("client_output_muted", on)))
    }

    private func clearStaleTalking() {
        let now = Date()
        var changed = false
        for (id, at) in lastHeard where now.timeIntervalSince(at) > 0.4 {
            lastHeard.removeValue(forKey: id)
            if model.setTalking(id, false) { changed = true }
        }
        if changed { refresh() }
    }

    // MARK: From the connection (its own queue; the work moves to the main queue in order)

    func onConnected(clientId: Int) {
        DispatchQueue.main.async {
            self.ownId = clientId
            self.phase = .connected
            self.status = "Connected"
            self.startVoice()
            for (i, cmd) in ["servergrouplist", "channelgrouplist", "servergetvariables"].enumerated() {
                self.client?.sendCommand(Commands.build(cmd, ("return_code", "quiet-\(i)")))
            }
        }
    }

    func onCommand(_ cmd: Command) {
        DispatchQueue.main.async {
            let changed = self.model.apply(cmd)
            self.streams.onCommand(cmd, ownId: self.ownId, ownChannel: self.model.ownClient?.channel ?? 0, channelOf: { self.model.clients[$0]?.channel })
            let result = self.chatLog.handle(cmd, self.model)
            if changed { self.refresh() }
            if !result.changed.isEmpty { self.refreshChat() }
        }
    }

    func onVoice(_ v: TsClient.Voice) {
        voice.play(clientId: v.clientId, packetId: v.packetId, opus: v.data)
        DispatchQueue.main.async {
            if v.data.isEmpty {
                self.lastHeard.removeValue(forKey: v.clientId)
                if self.model.setTalking(v.clientId, false) { self.refresh() }
            } else {
                self.lastHeard[v.clientId] = Date()
                if self.model.setTalking(v.clientId, true) { self.refresh() }
            }
        }
    }

    func onDisconnected(reason: String?) {
        DispatchQueue.main.async {
            guard self.phase != .idle else { return }
            if let reason = reason { self.fail(reason) } else { self.reset() }
        }
    }

    private func refresh() {
        tree = model.tree()
        serverName = model.serverName
        ownChannelId = model.ownClient?.channel ?? 0
        refreshChat()
    }

    private func refreshChat() {
        chat = ownChannelId == 0 ? [] : chatLog.entries(.channel(ownChannelId))
    }
}
