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
    private var ownClientId = 0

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

    private func reset() {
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
        c.sendCommand(Commands.build("clientmove", ("cid", channelId), ("clid", ownClientId)))
    }

    func send(_ text: String) {
        let msg = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1024))
        guard !msg.isEmpty, let c = client, ownChannelId != 0 else { return }
        c.sendCommand(Commands.build("sendtextmessage", ("targetmode", 2), ("target", ownChannelId), ("msg", msg)))
    }

    // MARK: From the connection (its own queue; the work moves to the main queue in order)

    func onConnected(clientId: Int) {
        DispatchQueue.main.async {
            self.ownClientId = clientId
            self.phase = .connected
            self.status = "Connected"
            for (i, cmd) in ["servergrouplist", "channelgrouplist", "servergetvariables"].enumerated() {
                self.client?.sendCommand(Commands.build(cmd, ("return_code", "quiet-\(i)")))
            }
        }
    }

    func onCommand(_ cmd: Command) {
        DispatchQueue.main.async {
            let changed = self.model.apply(cmd)
            let result = self.chatLog.handle(cmd, self.model)
            if changed { self.refresh() }
            if !result.changed.isEmpty { self.refreshChat() }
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
