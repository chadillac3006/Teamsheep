import Foundation
import SwiftUI
import Network
import TSProto

/// One connection to a server, as the screens see it. The model and chat are only touched on the main queue.
final class Session: ObservableObject {
    enum Phase { case idle, connecting, connected }

    @Published var phase = Phase.idle
    @Published var status = ""
    @Published var serverName = ""
    @Published var tree: [ServerModel.Node] = []
    @Published var ownChannelId = 0
    @Published var chat: [Chat.Entry] = []
    @Published var error: String?

    private var client: TsClient?
    private var link: Link? // the client holds its listener weakly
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
    @Published var reconnecting = 0     // > 0: the connection dropped and we are trying again (the try's number)
    @Published var waitingForOld = false // ... because the server still has our old connection

    private struct Target { var address: String; var nickname: String; var password: String }
    private var target: Target?
    private var reconnect = Reconnect()
    private var wasConnected = false
    private var attempt = 0
    private var retryWork: DispatchWorkItem?
    private var monitor: NWPathMonitor?
    private var lastPath: (status: NWPath.Status, interface: String?)?

    // MARK: Connecting

    func connect(address: String, nickname: String, password: String) {
        guard phase == .idle else { return }
        guard ServerAddress.parse(address) != nil else {
            error = "That doesn't look like a server address."
            return
        }
        error = nil
        let name = nickname.trimmingCharacters(in: .whitespaces)
        target = Target(address: address, nickname: name.isEmpty ? "Teamsheep" : name, password: password)
        reconnect = Reconnect()
        wasConnected = false
        phase = .connecting
        watchNetwork()
        start()
    }

    /// One try at connecting to the target (also used to reconnect).
    private func start() {
        guard let t = target, let typed = ServerAddress.parse(t.address) else { return }
        status = reconnecting > 0 ? "Reconnecting…" : "Looking up the server…"
        attempt += 1
        let mine = attempt
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let identity = try IdentityStore.loadOrCreate()
                let found = ServerAddress.resolve(typed, dns: DnsClient.srv, nicknames: ServerAddress.myTeamSpeakNicknames)
                DispatchQueue.main.async {
                    guard let self = self, self.phase == .connecting, self.attempt == mine else { return }
                    self.status = self.reconnecting > 0 ? "Reconnecting…" : "Connecting…"
                    let l = Link(self, mine)
                    self.link = l
                    let c = TsClient(listener: l)
                    self.client = c
                    self.streams.send = { [weak c] cmd in c?.sendCommand(cmd) }
                    c.connect(TsClient.Options(host: found.host, port: found.port, identity: identity, nickname: t.nickname, serverPassword: t.password))
                }
            } catch {
                DispatchQueue.main.async { if self?.attempt == mine { self?.fail("Couldn't start: \(error)") } }
            }
        }
    }

    /// Passes one connection's events on, so a late word from an old connection is ignored.
    private final class Link: TsClientListener {
        private weak var session: Session?
        private let id: Int
        init(_ session: Session, _ id: Int) { self.session = session; self.id = id }
        func onConnected(clientId: Int) { session?.connected(id, clientId) }
        func onCommand(_ cmd: Command) { session?.handle(id, cmd) }
        func onVoice(_ voice: TsClient.Voice) { session?.heard(id, voice) }
        fileprivate func ended(_ id: Int, _ reason: String?) {
        DispatchQueue.main.async {
            guard id == self.attempt, self.phase != .idle else { return }
            let c = self.client
            let lost = (c?.lostConnection ?? false) || self.reconnecting > 0
            let decision = self.target == nil
                ? Reconnect.Decision.giveUp
                : self.reconnect.ended(lost: lost, wasConnected: self.wasConnected, refusal: c?.refusal)
            guard case let .retry(seconds, attempt, old) = decision else {
                if let reason = reason { self.fail(reason) } else { self.reset() }
                return
            }
            // The connection went away (Wi-Fi to mobile data, a tunnel...): everything of it is let go, then tried again
            self.attempt += 1
            self.client = nil
            self.streams.stopShare()
            self.streams.stopWatching()
            self.voice.stop()
            self.talkTimer?.invalidate(); self.talkTimer = nil
            self.lastHeard.removeAll()
            self.model.clear()   // people come back with new ids; the chat stays
            self.phase = .connecting
            self.reconnecting = attempt
            self.waitingForOld = old
            self.error = old ? nil : (reason ?? "The connection was lost")
            self.status = old ? "The server still has the old connection…" : "Connection lost. Trying again…"
            self.scheduleRetry(seconds)
        }
    }

    private func scheduleRetry(_ seconds: Int) {
        retryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.reconnecting > 0, self.client == nil, self.phase == .connecting else { return }
            self.start()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
    }

    /// The phone's network: when it goes or changes (Wi-Fi to mobile data, airplane mode) the connection is dropped at
    /// once instead of after the server's silence; a network coming back hurries a waiting reconnect.
    private func watchNetwork() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let interface = path.availableInterfaces.first.map { "\($0.type)-\($0.name)" }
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
            if before.status == .satisfied { client?.networkGone("The network went away") }
        } else if before.status != .satisfied {
            if reconnecting > 0, client == nil { scheduleRetry(1) }
        } else if before.interface != interface {
            // Another network took over: the connection went out the old one, and the server won't follow
            client?.networkGone("The network changed")
            if reconnecting > 0, client == nil { scheduleRetry(1) }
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
