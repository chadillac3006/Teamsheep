import Foundation
import Network
import BigInt

/// What a `TsClient` tells its owner. Everything is called on the connection's own queue.
public protocol TsClientListener: AnyObject {
    func onConnected(clientId: Int)
    func onCommand(_ cmd: Command)
    /// A voice packet: who is talking, the codec (4 Opus Voice, 5 Opus Music), and the frame (empty = stopped).
    func onVoice(_ voice: TsClient.Voice)
    /// The connection ended: [reason] is nil when we left ourselves.
    func onDisconnected(reason: String?)
    /// How the line is doing, each second: the round trip of the last ping in milliseconds (nil: no answer yet), and
    /// the share of recent pings that went unanswered (0 - 100).
    func onLineQuality(pingMs: Int?, lossPercent: Int)
    /// Whether nothing is heard from the server just now (said when it changes): the connection may still come back by itself.
    func onLineDown(_ down: Bool)
}

public extension TsClientListener {
    func onConnected(clientId: Int) {}
    func onCommand(_ cmd: Command) {}
    func onVoice(_ voice: TsClient.Voice) {}
    func onDisconnected(reason: String?) {}
    func onLineQuality(pingMs: Int?, lossPercent: Int) {}
    func onLineDown(_ down: Bool) {}
}

/**
 One connection to a TeamSpeak server over UDP: the handshake, encryption, acknowledgements and resending, pings,
 commands in and out (in order, without duplicates) and voice packets.

 Everything runs on one serial queue of its own; the listener is called on that queue. The listener is held weakly,
 so whoever creates the client must keep it alive.
 */
public final class TsClient {

    public struct Voice {
        public let packetId: Int
        public let clientId: Int
        public let codec: Int
        public let data: Bytes
        public let whisper: Bool

        public init(packetId: Int, clientId: Int, codec: Int, data: Bytes, whisper: Bool) {
            self.packetId = packetId
            self.clientId = clientId
            self.codec = codec
            self.data = data
            self.whisper = whisper
        }
    }

    public struct Options {
        public let host: String
        public let port: Int
        public let identity: Identity
        public let nickname: String
        public let serverPassword: String
        public let defaultChannel: String
        public let defaultChannelPassword: String

        public init(
            host: String, port: Int = 9987, identity: Identity, nickname: String,
            serverPassword: String = "", defaultChannel: String = "", defaultChannelPassword: String = ""
        ) {
            self.host = host
            self.port = port
            self.identity = identity
            self.nickname = nickname
            self.serverPassword = serverPassword
            self.defaultChannel = defaultChannel
            self.defaultChannelPassword = defaultChannelPassword
        }
    }

    public enum State { case disconnected, connecting, connected, disconnecting }

    /**
     How a connection ends, so the app can say it in its user's language (`onDisconnected` says it in
     English, for logs). `endDetail` goes with it: the server's message, the address, or the error.
     */
    public enum End {
        case noAnswer, noSuchHost, cantConnect, networkError, networkGone, serverSilent, serverStopped, lost
        case kickedChannel, kicked, banned, shutDown, byServer, refused, handshake
    }

    private enum PacketType {
        static let voice = 0
        static let voiceWhisper = 1
        static let command = 2
        static let commandLow = 3
        static let ping = 4
        static let pong = 5
        static let ack = 6
        static let ackLow = 7
        static let initial = 8
        static let count = 9
    }

    static let flagFragmented = 0x10
    static let flagNewProtocol = 0x20
    static let flagCompressed = 0x40
    static let flagUnencrypted = 0x80

    static let mac = Crypto.macLen
    static let c2sHeader = 5 // packet id (2), client id (2), type and flags (1)
    static let s2cHeader = 3 // packet id (2), type and flags (1)
    static let maxPacket = 500
    static let maxContent = maxPacket - mac - c2sHeader
    static let receiveWindow: Int64 = 1024

    static let resendAfterMs: Int64 = 1000
    static let giveUpMs: Int64 = 30_000
    public static let silenceMs: Int64 = 10_000 // while connecting; pings go every second, and the server answers each
    /// Once connected. A TeamSpeak 6 server keeps someone it doesn't hear for about 25 seconds and goes on with them when they
    /// are back, also from another address (measured, see ServerMannersTests). A new connection before that is refused.
    public static let connectedSilenceMs: Int64 = 24_000
    static let lineDownMs: Int64 = 4000

    /// The server's puzzle takes a number of squarings it names itself; this stops a made-up huge one from hanging us.
    static let maxPuzzleLevel = 1_000_000

    /// Nothing ever came back from the address: most likely a wrong address or port, or the server is down.
    public static let noAnswer = "Couldn't connect: no answer from the server. Check the address and port."

    // A client version the servers accept: the signature belongs to exactly this version and platform text.
    static let version = "3.?.? [Build: 5680278000]"
    static let platform = "Linux"
    static let versionSign = "Hjd+N58Gv3ENhoKmGYy2bNRBsNNgm5kpiaQWxOj5HN2DXttG6REjymSwJtpJ8muC2gSwRuZi0R+8Laan5ts5CQ=="

    /// At most this many channels, and as many people, in one whisper (each count is one byte).
    public static let whisperMax = 255

    /**
     A whisper packet's contents: room for the packet id (2), the codec, how many channels and people, the
     channels (8 bytes each), the people (2 bytes each), then the frame.
     */
    public static func whisperPacket(codec: Int, opus: Bytes, channels: [Int], clients: [Int]) -> Bytes {
        let ch = Array(channels.prefix(whisperMax))
        let cl = Array(clients.prefix(whisperMax))
        var b = Bytes(repeating: 0, count: 2)
        b.append(UInt8(truncatingIfNeeded: codec))
        b.append(UInt8(ch.count))
        b.append(UInt8(cl.count))
        for c in ch {
            let v = UInt64(UInt32(truncatingIfNeeded: c))
            for shift in stride(from: 56, through: 0, by: -8) { b.append(UInt8(truncatingIfNeeded: v >> UInt64(shift))) }
        }
        for c in cl {
            let v = UInt16(truncatingIfNeeded: c)
            b.append(UInt8(truncatingIfNeeded: v >> 8))
            b.append(UInt8(truncatingIfNeeded: v))
        }
        b.append(contentsOf: opus)
        return b
    }

    private final class Pending {
        let raw: Bytes
        var first: Int64
        var last: Int64
        init(raw: Bytes, first: Int64, last: Int64) {
            self.raw = raw
            self.first = first
            self.last = last
        }
    }

    private let queue = DispatchQueue(label: "ts-connection")
    private weak var listener: TsClientListener?
    private let log: (String) -> Void

    // What other threads may read: guarded by a lock
    private let lock = NSLock()
    private var _state = State.disconnected
    private var _clientId = 0
    private var _lostConnection = false
    private var _refusal: String?
    private var _end: End?
    private var _endDetail = ""
    private var _refusalExtra = ""
    private var _serverAddress: String?

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public private(set) var state: State {
        get { locked { _state } }
        set { locked { _state = newValue } }
    }
    public private(set) var clientId: Int {
        get { locked { _clientId } }
        set { locked { _clientId = newValue } }
    }
    /// The last end was the network's (no answer, network error), not the server's (kick, ban, refusal) nor ours.
    public private(set) var lostConnection: Bool {
        get { locked { _lostConnection } }
        set { locked { _lostConnection = newValue } }
    }
    /// The server's error number when it refused the connection (such as "521": this identity is already on).
    public private(set) var refusal: String? {
        get { locked { _refusal } }
        set { locked { _refusal = newValue } }
    }
    /// How the last connection ended (nil when we left, or while it's on).
    public private(set) var end: End? {
        get { locked { _end } }
        set { locked { _end = newValue } }
    }
    /// What the server added to its refusal (for 519: the security level it wants).
    public private(set) var refusalExtra: String {
        get { locked { _refusalExtra } }
        set { locked { _refusalExtra = newValue } }
    }

    /// Refused because there were many connections from here in a short time. It says "you are banned", but that is over
    /// after half a minute without a try.
    public var refusedForFlooding: Bool { refusal == "3329" && refusalExtra.lowercased().contains("flood") }

    public private(set) var endDetail: String {
        get { locked { _endDetail } }
        set { locked { _endDetail = newValue } }
    }
    /// How far connecting got, step by step with the milliseconds since it began. For bug reports: only kinds of packets, no
    /// names, addresses or anything the server said.
    public private(set) var steps: String {
        get { locked { _steps } }
        set { locked { _steps = newValue } }
    }
    private var _steps = ""
    private var stepsFrom: Int64 = 0

    private func step(_ what: String) {
        guard state == .connecting else { return }
        let so = steps
        if so.count < 1500 { steps = so + (so.isEmpty ? "" : " ") + what + "@\(now() - stepsFrom)" }
    }

    /// The server's numeric address (for file transfers), once connecting has got that far.
    public private(set) var serverAddress: String? {
        get { locked { _serverAddress } }
        set { locked { _serverAddress = newValue } }
    }

    private var opts: Options?
    private var connection: NWConnection?

    // Over to another network while the old one still works: the new socket is asked beside the one in use, and taken when
    // the server answers there. A TeamSpeak 6 server follows a client to another address only once in ten seconds and hears
    // nothing from a third one till then: going over at once could mean silence for that long.
    private var next: NWConnection?
    private var nextWanted = false
    private var nextSince: Int64 = 0
    private var nextAsked: Int64 = 0
    static let askNextMs: Int64 = 500
    private var left: NWConnection?     // read a moment longer: some of the server's packets are still on their way
    private var awaySince: Int64 = 0    // no network since then
    private var attempt = 0
    private var ticker: DispatchSourceTimer?
    private var pinger: DispatchSourceTimer?
    private var lastPingSent: Date?
    private let stats = ConnectionStats()
    private var lastPingMs: Int?
    private var pingWindow = [Bool]()   // the recent pings: answered (true) or not
    static let pingWindowSize = 30
    private var drainLater: DispatchWorkItem?

    // Outgoing packet ids and generations (the generation counts the 16-bit id's wraps)
    private var outId = [Int](repeating: 0, count: PacketType.count)
    private var outGen = [Int64](repeating: 0, count: PacketType.count)
    // Incoming generation per type
    private var inGen = [Int64](repeating: 0, count: PacketType.count)
    // Commands in, in order: the next expected sequence number (generation * 65536 + id; -1 until the first one)
    // and those that came early
    private var nextIn = [Int64](repeating: -1, count: PacketType.count)
    private var early = [[Int64: (Bytes, Int)]](repeating: [:], count: PacketType.count)

    private var pending = [Int: Pending]() // (type << 16) | id -> packet waiting for its ack
    private var initPending: Pending?
    private var lastHeard: Int64 = 0
    private var heardAny = false // anything from the server since this connection started

    // Crypto
    private var cryptoReady = false
    private var ivStruct: Bytes?
    private var fakeSignature = Bytes(repeating: 0, count: Crypto.macLen)
    private var alpha: Bytes?

    // Fragment reassembly
    private var fragments: [Bytes]?
    private var fragmentFlags = 0

    private var disconnectReason: String?

    // Commands out, kept under the server's flood limit
    private let pacer = CommandPacer()

    public init(listener: TsClientListener, log: @escaping (String) -> Void = { _ in }) {
        self.listener = listener
        self.log = log
    }

    // ====== API (any thread) ======

    public func connect(_ options: Options) {
        queue.async { self.startConnect(options) }
    }

    public func disconnect(message: String = "leaving") {
        queue.async {
            switch self.state {
            case .connected:
                self.state = .disconnecting
                self.sendCommandNow(Commands.build("clientdisconnect", ("reasonid", 8), ("reasonmsg", message)))
                let mine = self.attempt
                self.queue.asyncAfter(deadline: .now() + .milliseconds(1500)) {
                    if self.attempt == mine { self.finish(nil) }
                }
            case .connecting:
                self.finish(nil)
            default:
                break
            }
        }
    }

    /// The app is being closed: says goodbye and waits until the server has heard it, but not longer than [seconds].
    /// Without a goodbye the others would see us there for another half a minute.
    public func leaveNow(seconds: Double = 1) {
        disconnect()
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, queue.sync(execute: { state }) != .disconnected { Thread.sleep(forTimeInterval: 0.02) }
    }

    /// The phone has another network now (Wi-Fi to mobile data...), or one again after having none. A connection goes on over
    /// it: the server knows us by our keys, not by where we are. One that is only being made starts anew.
    public func networkChanged() {
        queue.async {
            switch self.state {
            case .connected:
                self.log("Another network: going on over it")
                self.awaySince = 0
                if self.connection == nil { self.newSocket() } else { self.tryNext() }
            case .connecting: self.fail("The network changed", .networkGone, "The network changed")
            default: break
            }
        }
    }

    /// The phone has no network at the moment. A connection waits for one, as long as the server does.
    public func networkAway() {
        queue.async {
            switch self.state {
            case .connected: self.log("No network: waiting for one"); self.awaySince = self.now(); self.sayLineDown(true)
            case .connecting: self.fail("The network went away", .networkGone, "The network went away")
            default: break
            }
        }
    }

    /// The connection is over now, whatever the server thinks (not after the silence runs out).
    public func networkGone(_ reason: String) {
        queue.async {
            if self.state == .connecting || self.state == .connected { self.fail(reason, .networkGone, reason) }
        }
    }

    /// Runs [block] on the connection's queue (where the listener is called), after what was asked before.
    public func post(_ block: @escaping () -> Void) {
        queue.async(execute: block)
    }

    public func sendCommand(_ cmd: String) {
        queue.async {
            guard self.state == .connected else { return }
            self.pacer.add(cmd)
            self.drain()
        }
    }

    /// One Opus frame; [codec] should be the channel's (4 Opus Voice or 5 Opus Music).
    public func sendVoice(codec: Int, opus: Bytes) {
        queue.async {
            guard self.state == .connected else { return }
            var buf = Bytes(repeating: 0, count: 3)
            buf[2] = UInt8(truncatingIfNeeded: codec)
            buf.append(contentsOf: opus)
            self.sendOutgoing(buf, PacketType.voice)
        }
    }

    /// The end of talking: an empty voice packet.
    public func sendVoiceStop(codec: Int) { sendVoice(codec: codec, opus: []) }

    /**
     One Opus frame whispered: only [clients] (by client id) and everyone in [channels] hear it, wherever they are.
     An empty frame ends it, as with `sendVoice`. The server drops it for whoever we may not whisper to.
     */
    public func sendWhisper(codec: Int, opus: Bytes, channels: [Int], clients: [Int]) {
        queue.async {
            guard self.state == .connected else { return }
            self.sendOutgoing(TsClient.whisperPacket(codec: codec, opus: opus, channels: channels, clients: clients), PacketType.voiceWhisper)
        }
    }

    // ====== Connecting ======

    private func now() -> Int64 { Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000) }

    private func makeTimer(initialMs: Int, everyMs: Int, _ block: @escaping () -> Void) -> DispatchSourceTimer {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(initialMs), repeating: .milliseconds(everyMs))
        t.setEventHandler(handler: block)
        t.resume()
        return t
    }

    private func startConnect(_ options: Options) {
        guard state == .disconnected else { return }
        opts = options
        state = .connecting
        stats.reset()
        steps = ""
        stepsFrom = now()
        lostConnection = false
        clientId = 0
        cryptoReady = false
        ivStruct = nil
        fakeSignature = Bytes(repeating: 0, count: Crypto.macLen)
        alpha = nil
        outId = [Int](repeating: 0, count: PacketType.count)
        outGen = [Int64](repeating: 0, count: PacketType.count)
        inGen = [Int64](repeating: 0, count: PacketType.count)
        nextIn = [Int64](repeating: -1, count: PacketType.count)
        early = [[Int64: (Bytes, Int)]](repeating: [:], count: PacketType.count)
        pending.removeAll()
        initPending = nil
        fragments = nil
        disconnectReason = nil
        refusalExtra = ""
        saidDown = false
        heardAny = false
        end = nil
        endDetail = ""
        serverAddress = nil
        addresses = []
        attempt += 1
        let mine = attempt

        guard (1...65535).contains(options.port) else {
            return couldNotConnect(options, end: .cantConnect, detail: "Invalid port \(options.port)", reason: "Couldn't connect: invalid port \(options.port)")
        }
        // Looking the name up can take a while: not on the connection's queue
        DispatchQueue.global(qos: .userInitiated).async {
            let all = TsClient.inOrder(TsClient.resolve(options.host))
            self.queue.async {
                guard self.state == .connecting, self.attempt == mine else { return }
                if !all.isEmpty {
                    self.connected(to: all, options)
                } else {
                    self.couldNotConnect(
                        options, end: .noSuchHost, detail: options.host,
                        reason: "Couldn't connect: no server found at \"\(options.host)\". Check the address."
                    )
                }
            }
        }
    }

    private func couldNotConnect(_ options: Options, end kind: End, detail: String, reason: String) {
        log("Can't reach \(LogPrivacy.server(options.host)):\(options.port): \(LogPrivacy.text(detail))")
        state = .disconnected
        end = kind
        endDetail = detail
        listener?.onDisconnected(reason: reason)
    }

    /// The addresses in the order they are tried: the one the phone likes best, then one of the other kind (IPv4 or IPv6), as
    /// it is mostly a whole kind that doesn't get through. No more than four.
    static func inOrder(_ all: [String]) -> [String] {
        var left = [String]()
        for a in all where !left.contains(a) { left.append(a) }
        guard let first = left.first else { return [] }
        let v6 = first.contains(":")
        let other = left.first { $0.contains(":") != v6 }
        let start = [first] + (other.map { [$0] } ?? [])
        return Array((start + left.filter { !start.contains($0) }).prefix(4))
    }

    /// The addresses the name stands for, as numbers.
    private static func resolve(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, result != nil else { return [] }
        defer { freeaddrinfo(result) }
        var out = [String]()
        var next = result
        while let one = next {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(one.pointee.ai_addr, one.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
            next = one.pointee.ai_next
        }
        return out
    }

    /// The server's other addresses, tried when nothing at all comes back from the one in use.
    private var addresses = [String]()
    private var addressSince: Int64 = 0
    static let nextAddressMs: Int64 = 3000

    private func connected(to all: [String], _ options: Options) {
        guard let port = NWEndpoint.Port(rawValue: UInt16(options.port)) else {
            return couldNotConnect(options, end: .cantConnect, detail: "Invalid port", reason: "Couldn't connect: invalid port \(options.port)")
        }
        addresses = Array(all.dropFirst())
        step("found")
        // The first command (clientinitiv) travels inside the handshake, but still uses up command id 0.
        _ = nextOutId(PacketType.command)
        open(all[0], port)
        ticker = makeTimer(initialMs: 100, everyMs: 100) { [weak self] in self?.tick() }
    }

    /// False: there is no other address, or the server has been heard already.
    private func tryNextAddress() -> Bool {
        guard state == .connecting, !heardAny, !addresses.isEmpty, let o = opts, let port = NWEndpoint.Port(rawValue: UInt16(o.port)) else { return false }
        step("next-address")
        log("Nothing came back: trying the server's next address")
        open(addresses.removeFirst(), port)
        return true
    }

    private func open(_ ip: String, _ port: NWEndpoint.Port) {
        serverAddress = ip
        connection?.cancel()
        start(NWConnection(host: NWEndpoint.Host(ip), port: port, using: .udp))

        lastHeard = now()
        lastTick = lastHeard
        addressSince = lastHeard
        sendInit(init0())
    }

    /// Nothing gets out or in, as in a tunnel (for the tests).
    func debugTunnel(_ on: Bool) { queue.async { self.tunnel = on } }
    private var tunnel = false
    /// How long the server may be silent before the connection counts as lost.
    var patienceMs: Int64?
    /// The port of the new sockets, when it is another way to the same server (for the tests).
    var debugPort: Int?

    private var ready = false     // the socket can send
    private var saidDown = false

    private func sayLineDown(_ down: Bool) {
        guard down != saidDown else { return }
        saidDown = down
        listener?.onLineDown(down)
    }

    private func start(_ conn: NWConnection) {
        connection = conn
        ready = false
        run(conn)
    }

    private func run(_ conn: NWConnection) {
        // The connection keeps this handler: holding on to it from in here would keep both for good
        conn.stateUpdateHandler = { [weak self, weak conn] st in
            guard let self = self, let conn = conn else { return }
            if self.next === conn {
                if case .failed = st { self.nextFailed() }
                return
            }
            guard self.connection === conn else { return }
            switch st {
            case .ready: self.ready = true
            case .failed(let error): self.networkError(error)
            case .waiting where self.next != nil: self.takeNext()   // the old network is gone
            default: self.ready = false
            }
        }
        conn.start(queue: queue)
        receiveNext(conn)
    }

    private func tryNext() {
        guard let ip = serverAddress, let o = opts, let port = NWEndpoint.Port(rawValue: UInt16(debugPort ?? o.port)) else { return }
        next?.cancel()
        if !nextWanted { nextSince = now() }
        nextWanted = true
        let conn = NWConnection(host: NWEndpoint.Host(ip), port: port, using: .udp)
        next = conn
        run(conn)
        askNext()
    }

    private func nextFailed() {
        next?.cancel(); next = nil
        queue.asyncAfter(deadline: .now() + 1) { if self.state == .connected, self.nextWanted, self.next == nil { self.tryNext() } }
    }

    private func askNext() {
        nextAsked = now()
        sendOutgoing([], PacketType.ping, over: next)
    }

    /// The new socket is the one in use from now on.
    private func takeNext() {
        guard let new = next else { return }
        log("On the new network after \(now() - nextSince) ms")
        left?.cancel()
        left = connection
        connection = new
        ready = new.state == .ready
        next = nil
        nextWanted = false
        let old = left
        queue.asyncAfter(deadline: .now() + 1) {
            old?.cancel()
            if self.left === old { self.left = nil }
        }
    }

    /// The same connection over a new socket.
    private func newSocket() {
        guard let ip = serverAddress, let o = opts, let port = NWEndpoint.Port(rawValue: UInt16(debugPort ?? o.port)) else { return }
        connection?.cancel()
        start(NWConnection(host: NWEndpoint.Host(ip), port: port, using: .udp))
        sendOutgoing([], PacketType.ping)
    }

    private func receiveNext(_ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self = self, self.connection === conn || self.next === conn || self.left === conn else { return }
            if let error = error {
                if self.next === conn { self.nextFailed() } else if self.connection === conn { self.networkError(error) }
                return
            }
            if let data = data, !data.isEmpty {
                if self.next === conn, !self.tunnel { self.takeNext() }
                self.handlePacket(Bytes(data))
            }
            guard self.connection === conn || self.next === conn || self.left === conn else { return }
            self.receiveNext(conn)
        }
    }

    private func networkError(_ error: NWError) {
        if next != nil { return takeNext() }
        if tryNextAddress() { return }
        // Nothing listens on that port (the computer said so before the server ever answered)
        var noServer = false
        if case .posix(let code) = error, code == .ECONNREFUSED { noServer = true }
        if state == .connected, !noServer {
            // The phone's network, not the server: tried again until the silence has lasted too long
            log("The socket failed (\(error)): another one in a moment")
            let broken = connection
            queue.asyncAfter(deadline: .now() + 1) { if self.state == .connected, self.connection === broken { self.newSocket() } }
            return
        }
        if noServer && !heardAny {
            fail(TsClient.noAnswer, .noAnswer)
        } else {
            let message = error.localizedDescription
            fail("Network error: \(message)", .networkError, message)
        }
    }

    private func fail(_ reason: String, _ kind: End, _ detail: String = "", network: Bool = true) {
        // A refusal's words can be someone's (a ban reason)
        log("Disconnected (\(kind)): \(kind == .refused ? LogPrivacy.message(reason) : LogPrivacy.text(reason))")
        if state == .connecting { log("Connecting got as far as: \(steps)") }
        lostConnection = network
        end = kind
        endDetail = detail
        finish(reason)
    }

    private func finish(_ reason: String?) {
        if state == .disconnected { return }
        state = .disconnected
        attempt += 1
        ticker?.cancel(); ticker = nil
        pinger?.cancel(); pinger = nil
        drainLater?.cancel(); drainLater = nil
        pacer.clear()
        connection?.cancel(); connection = nil
        next?.cancel(); next = nil
        left?.cancel(); left = nil
        nextWanted = false
        awaySince = 0
        listener?.onDisconnected(reason: reason ?? disconnectReason)
    }

    /// How much of the time between two looks (they come ten times a second) was a pause of our own: the phone was busy, or
    /// working out the connection's keys. After a long one (the app was asleep) things are taken as they are.
    static func ownPause(_ sinceLast: Int64) -> Int64 { sinceLast >= 1000 && sinceLast < 20_000 ? sinceLast : 0 }
    private var lastTick: Int64 = 0

    private func tick() {
        let t = now()
        // While we weren't looking, the server's answers waited: that isn't silence
        let pause = TsClient.ownPause(t - lastTick)
        lastTick = t
        if pause > 0 {
            step("busy\(pause)")
            lastHeard += pause
            addressSince += pause
            initPending?.first += pause
            for p in pending.values { p.first += pause }
        }
        if t - addressSince > TsClient.nextAddressMs, tryNextAddress() { return }
        if let p = initPending {
            if t - p.first > TsClient.giveUpMs {
                if heardAny { fail("The server didn't answer", .serverSilent) } else { fail(TsClient.noAnswer, .noAnswer) }
                return
            }
            if t - p.last > TsClient.resendAfterMs { p.last = t; step("init-again"); sendRaw(p.raw) }
        }
        for p in Array(pending.values) {
            if t - p.first > TsClient.giveUpMs {
                fail("The server stopped answering", .serverStopped)
                return
            }
            if t - p.last > TsClient.resendAfterMs {
                p.last = t
                step("again\((Int(p.raw[TsClient.mac]) << 8) | Int(p.raw[TsClient.mac + 1]))")
                sendRaw(p.raw)
            }
        }
        // Silence before the server ever answered isn't a lost connection: there never was one
        if state == .connected {
            // Without a network it's down at once; what comes in the first second after was still on its way
            sayLineDown(t - lastHeard > TsClient.lineDownMs || (awaySince != 0 && lastHeard < awaySince + 1000))
            if next != nil, t - nextAsked >= TsClient.askNextMs { askNext() }
        }
        if t - lastHeard > patienceMs ?? (state == .connected ? TsClient.connectedSilenceMs : TsClient.silenceMs) {
            if heardAny { fail("Connection lost", .lost) } else { fail(TsClient.noAnswer, .noAnswer) }
        }
    }

    // ====== Sending ======

    private func nextOutId(_ type: Int) -> (Int, Int64) {
        let id = outId[type]
        let gen = outGen[type]
        outId[type] = (id + 1) & 0xffff
        if outId[type] == 0 { outGen[type] += 1 }
        return (id, gen)
    }

    private func init0() -> Bytes {
        var b = Bytes()
        b += be32(UInt32(truncatingIfNeeded: Crypto.initVersion))
        b.append(0)
        b += be32(UInt32(truncatingIfNeeded: Int64(Date().timeIntervalSince1970)))
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<4 { b.append(UInt8.random(in: 0...255, using: &generator)) }
        b += Bytes(repeating: 0, count: 21 - b.count)
        return b
    }

    private func be32(_ v: UInt32) -> Bytes {
        [UInt8(truncatingIfNeeded: v >> 24), UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)]
    }

    private func sendInit(_ data: Bytes) {
        var raw = rawPacket(data, PacketType.initial, 101, TsClient.flagUnencrypted)
        raw.replaceSubrange(0..<TsClient.mac, with: Crypto.initMac)
        let t = now()
        initPending = Pending(raw: raw, first: t, last: t)
        sendRaw(raw)
    }

    /// Sends the commands that may go now, and comes back when the next one may.
    private func drain() {
        guard state == .connected else { return }
        for cmd in pacer.take(now()) { sendCommandNow(cmd) }
        guard let wait = pacer.waitMs(now()) else { return }
        if drainLater != nil { return }
        let item = DispatchWorkItem { [weak self] in
            self?.drainLater = nil
            self?.drain()
        }
        drainLater = item
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(wait)), execute: item)
    }

    private func sendCommandNow(_ cmd: String, _ type: Int = PacketType.command) {
        let data = Bytes(cmd.utf8)
        if data.count <= TsClient.maxContent {
            sendOutgoing(data, type)
            return
        }
        // Too big for one packet: fragments, flagged on the first and the last
        var chunks = [Bytes]()
        var i = 0
        while i < data.count {
            chunks.append(Array(data[i..<min(i + TsClient.maxContent, data.count)]))
            i += TsClient.maxContent
        }
        for (n, chunk) in chunks.enumerated() {
            sendOutgoing(chunk, type, extraFlags: (n == 0 || n == chunks.count - 1) ? TsClient.flagFragmented : 0)
        }
    }

    private func sendOutgoing(_ payload: Bytes, _ type: Int, extraFlags: Int = 0, over: NWConnection? = nil) {
        var data = payload
        let (id, gen) = nextOutId(type)
        var flags = extraFlags
        switch type {
        case PacketType.voice, PacketType.voiceWhisper:
            data[0] = UInt8(truncatingIfNeeded: id >> 8)
            data[1] = UInt8(truncatingIfNeeded: id)
        case PacketType.command, PacketType.commandLow:
            flags |= TsClient.flagNewProtocol
        case PacketType.ping, PacketType.pong:
            flags |= TsClient.flagUnencrypted
        default:
            break
        }
        var raw = rawPacket(data, type, id, flags)
        if flags & TsClient.flagUnencrypted != 0 {
            raw.replaceSubrange(0..<TsClient.mac, with: fakeSignature)
        } else {
            let kn = cryptoReady ? keyNonce(false, id, gen, type) : Crypto.KeyNonce(key: Crypto.dummyKey, nonce: Crypto.dummyNonce)
            let header = Array(raw[TsClient.mac..<(TsClient.mac + TsClient.c2sHeader)])
            let sealed = Crypto.eaxEncrypt(key: kn.key, nonce: kn.nonce, header: header, plain: data)
            raw.replaceSubrange(0..<TsClient.mac, with: sealed.mac)
            raw.replaceSubrange((TsClient.mac + TsClient.c2sHeader)..<raw.count, with: sealed.ciphertext)
        }
        if type == PacketType.command || type == PacketType.commandLow {
            let t = now()
            pending[(type << 16) | id] = Pending(raw: raw, first: t, last: t)
        }
        sendRaw(raw, over: over)
    }

    private func rawPacket(_ data: Bytes, _ type: Int, _ id: Int, _ flags: Int) -> Bytes {
        var raw = Bytes(repeating: 0, count: TsClient.mac + TsClient.c2sHeader)
        raw[TsClient.mac] = UInt8(truncatingIfNeeded: id >> 8)
        raw[TsClient.mac + 1] = UInt8(truncatingIfNeeded: id)
        raw[TsClient.mac + 2] = UInt8(truncatingIfNeeded: clientId >> 8)
        raw[TsClient.mac + 3] = UInt8(truncatingIfNeeded: clientId)
        raw[TsClient.mac + 4] = UInt8(truncatingIfNeeded: (flags & 0xf0) | (type & 0x0f))
        raw.append(contentsOf: data)
        return raw
    }

    /// Over the socket in use, or [over] that one.
    private func sendRaw(_ raw: Bytes, over: NWConnection? = nil) {
        guard let conn = over ?? connection, !tunnel else { return }
        // Leaving in the middle of going over to another network: the server hears it at one of the two
        if state == .disconnecting, over == nil, let other = next { sendRaw(raw, over: other) }
        // Voice isn't kept for a network that comes later: it would all be heard at once
        if !ready, state == .connected, Int(raw[TsClient.mac + 4] & 0x0f) <= PacketType.voiceWhisper { return }
        // Every datagram that leaves counts, the resends too (they cost the same on the wire)
        stats.outgoing(type: Int(raw[TsClient.mac + 4] & 0x0f), bytes: raw.count)
        conn.send(content: Data(raw), completion: .contentProcessed { [weak self] error in
            if let error = error { self?.log("Send failed: \(error)") }
        })
    }

    private func keyNonce(_ fromServer: Bool, _ id: Int, _ gen: Int64, _ type: Int) -> Crypto.KeyNonce {
        guard let iv = ivStruct else { return Crypto.KeyNonce(key: Crypto.dummyKey, nonce: Crypto.dummyNonce) }
        return Crypto.deriveKeyNonce(fromServer: fromServer, packetId: id, generation: gen, packetType: type, ivStruct: iv)
    }

    // ====== Receiving ======

    private func handlePacket(_ raw: Bytes) {
        let mac = TsClient.mac
        if raw.count < mac + TsClient.s2cHeader || tunnel { return }
        let id = (Int(raw[mac]) << 8) | Int(raw[mac + 1])
        let typeByte = Int(raw[mac + 2])
        let type = typeByte & 0x0f
        let flags = typeByte & 0xf0
        if type > PacketType.initial { return }

        // The server's generation goes up when its 16-bit id wraps. Rather than guess that from ids (reordering
        // would fool it), a packet that doesn't decrypt is tried with the next generation; the MAC proves it right.
        var gen = inGen[type]
        var decrypted = decrypt(raw, type, id, gen, flags)
        if decrypted == nil && flags & TsClient.flagUnencrypted == 0 && type != PacketType.initial {
            decrypted = decrypt(raw, type, id, gen + 1, flags)
            if decrypted != nil { gen += 1; inGen[type] = gen }
        }
        guard let data = decrypted else {
            step("unreadable\(type)")
            log("Dropped a packet that didn't decrypt (type \(type) id \(id))")
            return
        }
        lastHeard = now()
        heardAny = true
        stats.incoming(type: type, id: id, gen: gen, bytes: raw.count)

        switch type {
        case PacketType.initial:
            handleInit(data)
        case PacketType.command, PacketType.commandLow:
            let ack: Bytes = [UInt8(truncatingIfNeeded: id >> 8), UInt8(truncatingIfNeeded: id)]
            step("command\(id)")
            sendOutgoing(ack, type == PacketType.command ? PacketType.ack : PacketType.ackLow)
            receiveInOrder(type, gen * 65536 + Int64(id), data, flags)
        case PacketType.ack, PacketType.ackLow:
            if data.count >= 2 {
                let acked = (Int(data[0]) << 8) | Int(data[1])
                let ackedType = type == PacketType.ack ? PacketType.command : PacketType.commandLow
                step("ack\(acked)")
                // A first-try ack tells the round trip; a resent packet's would flatter it
                if let p = pending.removeValue(forKey: (ackedType << 16) | acked), p.last == p.first { stats.addRtt(Double(now() - p.first)) }
            }
        case PacketType.pong:
            if let sent = lastPingSent {
                let ms = Int(Date().timeIntervalSince(sent) * 1000)
                if ms >= 0 && ms < 10_000 { lastPingMs = ms; stats.addRtt(Double(ms)) }
                lastPingSent = nil
                pingWindow.append(true)
            }
        case PacketType.ping:
            sendOutgoing([UInt8(truncatingIfNeeded: id >> 8), UInt8(truncatingIfNeeded: id)], PacketType.pong)
        case PacketType.voice, PacketType.voiceWhisper:
            if data.count >= 5 {
                listener?.onVoice(Voice(
                    packetId: (Int(data[0]) << 8) | Int(data[1]),
                    clientId: (Int(data[2]) << 8) | Int(data[3]),
                    codec: Int(data[4]),
                    data: Array(data[5...]),
                    whisper: type == PacketType.voiceWhisper
                ))
            }
        default:
            break
        }
    }

    private func decrypt(_ raw: Bytes, _ type: Int, _ id: Int, _ gen: Int64, _ flags: Int) -> Bytes? {
        let mac = TsClient.mac
        let payloadStart = mac + TsClient.s2cHeader
        if type == PacketType.initial {
            guard Array(raw[0..<mac]) == Crypto.initMac else { return nil }
            return Array(raw[payloadStart...])
        }
        if flags & TsClient.flagUnencrypted != 0 {
            if cryptoReady && Array(raw[0..<mac]) != fakeSignature { return nil }
            return Array(raw[payloadStart...])
        }
        // Around the switch to the connection's own keys a packet may still use the other ones: try both.
        return tryDecrypt(raw, type, id, gen, dummy: !cryptoReady) ?? tryDecrypt(raw, type, id, gen, dummy: cryptoReady)
    }

    private func tryDecrypt(_ raw: Bytes, _ type: Int, _ id: Int, _ gen: Int64, dummy: Bool) -> Bytes? {
        let mac = TsClient.mac
        let kn = dummy ? Crypto.KeyNonce(key: Crypto.dummyKey, nonce: Crypto.dummyNonce) : keyNonce(true, id, gen, type)
        let header = Array(raw[mac..<(mac + TsClient.s2cHeader)])
        return Crypto.eaxDecrypt(
            key: kn.key, nonce: kn.nonce, header: header,
            ciphertext: Array(raw[(mac + TsClient.s2cHeader)...]), mac: Array(raw[0..<mac])
        )
    }

    /// Commands are handled in the order the server sent them, each once (a resend of one we have is dropped).
    private func receiveInOrder(_ type: Int, _ seq: Int64, _ data: Bytes, _ flags: Int) {
        if nextIn[type] < 0 { nextIn[type] = seq }
        let next = nextIn[type]
        if seq < next || seq >= next + TsClient.receiveWindow { return }
        early[type][seq] = (data, flags)
        while let (d, f) = early[type].removeValue(forKey: nextIn[type]) {
            nextIn[type] += 1
            receiveCommandPart(d, f)
            if state == .disconnected { return }
        }
    }

    private func receiveCommandPart(_ data: Bytes, _ flags: Int) {
        if flags & TsClient.flagFragmented != 0 {
            if var parts = fragments {
                parts.append(data)
                fragments = nil
                processCommand(parts.reduce(Bytes()) { $0 + $1 }, fragmentFlags)
            } else {
                fragments = [data]
                fragmentFlags = flags
            }
            return
        }
        if fragments != nil {
            fragments?.append(data)
            return
        }
        processCommand(data, flags)
    }

    private func processCommand(_ raw: Bytes, _ flags: Int) {
        var data = raw
        if flags & TsClient.flagCompressed != 0 {
            do {
                data = try QuickLz.decompress(raw)
            } catch {
                log("Couldn't decompress a command: \(error)")
                return
            }
        }
        let cmd: Command
        do {
            cmd = try Commands.parse(String(decoding: data, as: UTF8.self))
        } catch {
            log("Couldn't read a command: \(error)")
            return
        }

        // "Client is flooding": the pacer sends that command again after the wait the server asked for
        if cmd.name == "error" && state == .connected && pacer.onError(cmd, now()) {
            log("Flood limit: a command goes again shortly")
            drainLater?.cancel()
            drainLater = nil
            drain()
            return
        }

        let ownDeparture = cmd.name == "notifyclientleftview" && cmd.groups.contains { Int($0["clid"] ?? "") == clientId }
        switch cmd.name {
        case "initivexpand": initIvExpand(cmd)
        case "initivexpand2": initIvExpand2(cmd)
        case "initserver": initServer(cmd)
        case "notifyconnectioninforequest":
            // Someone looks at this client's connection info: the server asks for our figures, and the answer goes out
            // right away on the low channel, the way the official client sends it
            sendCommandNow(stats.setConnectionInfo(), PacketType.commandLow)
        case "notifyclientleftview":
            if ownDeparture { noteDeparture(cmd) }
        case "error":
            if state == .connecting && cmd["id"] != "0" {
                // While connecting, an error answers clientinit: wrong password, banned, and so on.
                refusal = cmd["id"]
                refusalExtra = cmd["extra_msg"] ?? ""
                listener?.onCommand(cmd)
                let said = cmd["msg"] ?? ""
                let reason = said.isEmpty ? "The server refused the connection (\(cmd["id"] ?? "?"))" : said
                return fail(reason, .refused, said, network: false)
            }
        default:
            break
        }
        listener?.onCommand(cmd)
        if ownDeparture { finish(disconnectReason) }
    }

    /// We were removed from the server's view: kicked, banned, or it shut down.
    private func noteDeparture(_ cmd: Command) {
        let msg = cmd["reasonmsg"] ?? ""
        func with(_ text: String) -> String { msg.isEmpty ? text : "\(text): \(msg)" }
        switch cmd["reasonid"] {
        case "4": end = .kickedChannel; disconnectReason = with("Kicked from the channel")
        case "5": end = .kicked; disconnectReason = with("Kicked from the server")
        case "6": end = .banned; disconnectReason = with("Banned from the server")
        case "11": end = .shutDown; disconnectReason = with("The server shut down")
        default:
            end = state == .disconnecting ? nil : .byServer
            disconnectReason = state == .disconnecting ? nil : (msg.isEmpty ? "Disconnected by the server" : msg)
        }
        endDetail = msg
    }

    // ====== Handshake ======

    private func handleInit(_ data: Bytes) {
        // Once the connection is encrypted this part is over: a straggler mustn't start it again
        guard let part = data.first else { return }
        step("init\(part)")
        guard state == .connecting, !cryptoReady else { return }
        switch part {
        case 1:
            if data.count < 21 { return }
            var b = be32(UInt32(truncatingIfNeeded: Crypto.initVersion))
            b.append(2)
            b += Array(data[1..<21])
            sendInit(b)
        case 3:
            if data.count < 1 + 64 + 64 + 4 + 100 { return }
            let x = Array(data[1..<65])
            let n = Array(data[65..<129])
            let level = Int(Int32(bitPattern: (UInt32(data[129]) << 24) | (UInt32(data[130]) << 16) | (UInt32(data[131]) << 8) | UInt32(data[132])))
            let serverData = Array(data[133..<233])
            if level > TsClient.maxPuzzleLevel { return fail("Bad handshake", .handshake) }

            // The server's puzzle: y = x^(2^level) mod n
            let nBig = BigUInt(Data(n))
            if nBig == 0 { return fail("Bad handshake", .handshake) }
            var y = BigUInt(Data(x)) % nBig
            if level > 0 { for _ in 0..<level { y = (y * y) % nBig } }
            let yBytes = toFixed(y, 64)

            // The puzzle can come twice, when we asked again because the first was slow. The connection's keys are made
            // from the number in the answer the server took, and we can't tell which: so it is the same in all of them.
            var generator = SystemRandomNumberGenerator()
            let a = alpha ?? (0..<10).map { _ in UInt8.random(in: 0...255, using: &generator) }
            alpha = a
            guard let identity = opts?.identity else { return }
            let initiv = Bytes(Commands.build(
                "clientinitiv",
                ("alpha", B64.encode(a)),
                ("omega", identity.publicKeyString),
                ("ot", 1),
                ("ip", "")
            ).utf8)

            var b = be32(UInt32(truncatingIfNeeded: Crypto.initVersion))
            b.append(4)
            b += x
            b += n
            b += be32(UInt32(bitPattern: Int32(level)))
            b += serverData
            b += yBytes
            b += initiv
            sendInit(b)
        case 0x7f:
            sendInit(init0()) // the server wants to start over
        default:
            break
        }
    }

    /// The older handshake: the secret comes from ECDH with the server's key.
    private func initIvExpand(_ cmd: Command) {
        guard !cryptoReady, let a = alpha, let identity = opts?.identity else { return }
        initPending = nil
        guard let betaText = cmd["beta"], let beta = B64.decode(betaText),
              let omegaText = cmd["omega"], let omega = B64.decode(omegaText) else {
            return fail("Bad handshake", .handshake)
        }
        do {
            let shared = try identity.sharedSecret(serverPublicKeyDer: omega)
            guard beta.count <= shared.count - 10 else { return fail("Bad handshake", .handshake) }
            var iv = Bytes(repeating: 0, count: 10 + beta.count)
            for i in 0..<10 { iv[i] = shared[i] ^ a[i] }
            for i in 0..<beta.count { iv[10 + i] = shared[10 + i] ^ beta[i] }
            startEncryption(iv)
        } catch {
            fail("Handshake failed: \(error)", .handshake, "\(error)", network: false)
        }
    }

    /// The newer handshake: the server's key comes from its license chain, ours is a one-time key.
    private func initIvExpand2(_ cmd: Command) {
        guard !cryptoReady, let a = alpha, let identity = opts?.identity else { return }
        initPending = nil
        guard let license = cmd["l"], !license.isEmpty, let betaText = cmd["beta"], !betaText.isEmpty,
              let omega = cmd["omega"], !omega.isEmpty else {
            return fail("Bad handshake", .handshake)
        }
        do {
            guard let beta = B64.decode(betaText), let licenseBytes = B64.decode(license), beta.count <= 54 else {
                return fail("Bad handshake", .handshake)
            }
            let serverKey = try License.deriveKey(try License.parse(licenseBytes))
            let temp = try License.temporaryKey()
            let proof = try identity.sign(temp.publicKey + beta)
            sendCommandNow(Commands.build("clientek", ("ek", B64.encode(temp.publicKey)), ("proof", B64.encode(proof))))
            var iv = try License.sharedSecret(serverKey: serverKey, tempPrivate: temp.privateKey)
            Crypto.xorInto(&iv, a, len: 10)
            Crypto.xorInto(&iv, beta, len: beta.count, aOffset: 10)
            startEncryption(iv)
        } catch {
            fail("Handshake failed: \(error)", .handshake, "\(error)", network: false)
        }
    }

    private func startEncryption(_ iv: Bytes) {
        guard let o = opts else { return }
        ivStruct = iv
        fakeSignature = Array(Crypto.sha1(iv)[0..<TsClient.mac])
        cryptoReady = true
        alpha = nil
        sendCommandNow(Commands.build(
            "clientinit",
            ("client_nickname", o.nickname),
            ("client_version", TsClient.version),
            ("client_platform", TsClient.platform),
            ("client_input_hardware", 1),
            ("client_output_hardware", 1),
            ("client_default_channel", o.defaultChannel),
            ("client_default_channel_password", Crypto.hashPassword(o.defaultChannelPassword)),
            ("client_server_password", Crypto.hashPassword(o.serverPassword)),
            ("client_meta_data", ""),
            ("client_version_sign", TsClient.versionSign),
            ("client_key_offset", o.identity.keyOffset),
            ("client_nickname_phonetic", ""),
            ("client_default_token", ""),
            ("hwid", o.identity.hwid)
        ))
    }

    private func initServer(_ cmd: Command) {
        clientId = Int(cmd["aclid"] ?? "") ?? 0
        state = .connected
        log("Connected, client id \(clientId)")
        pinger = makeTimer(initialMs: 1000, everyMs: 1000) { [weak self] in
            guard let self = self, self.state == .connected else { return }
            self.stats.secondPassed()
            // An unanswered ping (none came back within the second) counts as lost
            if self.lastPingSent != nil { self.pingWindow.append(false); self.lastPingMs = nil }
            if self.pingWindow.count > TsClient.pingWindowSize { self.pingWindow.removeFirst(self.pingWindow.count - TsClient.pingWindowSize) }
            self.lastPingSent = Date()
            self.sendOutgoing([], PacketType.ping)
            let lost = self.pingWindow.filter { !$0 }.count
            self.listener?.onLineQuality(pingMs: self.lastPingMs, lossPercent: self.pingWindow.isEmpty ? 0 : lost * 100 / self.pingWindow.count)
        }
        listener?.onConnected(clientId: clientId)
    }

    private func toFixed(_ v: BigUInt, _ size: Int) -> Bytes {
        let b = Bytes(v.serialize())
        if b.count == size { return b }
        if b.count > size { return Array(b.suffix(size)) }
        return Bytes(repeating: 0, count: size - b.count) + b
    }
}
