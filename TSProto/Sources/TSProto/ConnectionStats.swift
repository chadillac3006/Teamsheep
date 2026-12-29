import Foundation

/// The connection's network figures, kept the way the official client reports them (PocketTS's, ported): when someone
/// looks at this client's connection info, the server asks for the figures (`notifyconnectioninforequest`) and they go out
/// as one `setconnectioninfo` command. From them the other person's client shows our ping and packet loss.
///
/// They come from what the connection does anyway: the round trip of pings and of commands that never had to be resent,
/// the gaps in the server's packet ids, and the size of every datagram. Only the connection's queue calls in here.
final class ConnectionStats {
    // Speech, keepalive (the pings) and control (commands, acks, the handshake): the three classes TeamSpeak counts
    private enum Class: Int, CaseIterable { case speech, keepalive, control }
    private static let names: [(String, Class)] = [("speech", .speech), ("keepalive", .keepalive), ("control", .control)]
    // The packet types whose id gaps say something about loss: voice, whisper, ping, pong, acks
    private static let tracked = [true, true, false, false, true, true, true, true, false]

    private struct Counts { var out = [0, 0, 0]; var into = [0, 0, 0] }
    private var packets = Counts()
    private var bytes = Counts()
    private var second = Counts()                                     // the one in progress
    private var minute = [Counts](repeating: Counts(), count: 60)     // the finished ones, going round
    private var next = 0

    private var rtt: Double?       // the round trip in milliseconds, smoothed
    private var swing = 0.0

    private var lastSeq = [Int64](repeating: -1, count: 9)
    private var lost = [Int64](repeating: 0, count: 9)
    private var sent = [Int64](repeating: 0, count: 9)

    private static func classOf(_ type: Int) -> Class {
        switch type {
        case 0, 1: return .speech
        case 4, 5: return .keepalive
        default: return .control
        }
    }

    /// The UDP and the IPv4 headers ride along on every datagram, and the official figures count them.
    private static let headers = 28

    /// A datagram went out, resends included; [type] is the wire's packet type number.
    func outgoing(type: Int, bytes n: Int) {
        let c = Self.classOf(type).rawValue
        packets.out[c] += 1
        bytes.out[c] += n + Self.headers
        second.out[c] += n + Self.headers
    }

    /// A datagram came in and decrypted; [id] and [gen] are its packet id and generation.
    func incoming(type: Int, id: Int, gen: Int64, bytes n: Int) {
        let c = Self.classOf(type).rawValue
        packets.into[c] += 1
        bytes.into[c] += n + Self.headers
        second.into[c] += n + Self.headers
        guard Self.tracked.indices.contains(type), Self.tracked[type] else { return }
        let seq = gen * 65536 + Int64(id)
        let last = lastSeq[type]
        if last < 0 {
            sent[type] += 1
        } else {
            let step = seq - last
            if step > 1 { lost[type] += step - 1 }
            sent[type] += step > 0 ? step : 1
        }
        lastSeq[type] = seq
    }

    /// The round trip of a ping that came back, or of a command acknowledged without ever being resent.
    func addRtt(_ ms: Double) {
        guard let now = rtt else { rtt = ms; return }
        swing = swing * 3 / 4 + abs(ms - now) / 4
        rtt = now / 2 + ms / 2
    }

    /// A second of traffic is over.
    func secondPassed() {
        minute[next] = second
        next = (next + 1) % minute.count
        second = Counts()
    }

    /// A new connection starts: nothing of the old one counts.
    func reset() {
        packets = Counts(); bytes = Counts(); second = Counts()
        minute = [Counts](repeating: Counts(), count: 60)
        next = 0
        rtt = nil; swing = 0
        lastSeq = [Int64](repeating: -1, count: 9)
        lost = [Int64](repeating: 0, count: 9)
        sent = [Int64](repeating: 0, count: 9)
    }

    /// The `setconnectioninfo` line, in the official field order.
    func setConnectionInfo() -> String {
        var p = [(String, Any?)]()
        if let r = rtt {
            p.append(("connection_ping", Self.figure(r)))
            p.append(("connection_ping_deviation", Self.figure(swing)))
        }
        func each(_ field: String, _ value: (Int) -> Int) {
            for (name, c) in Self.names { p.append(("connection_\(field)_\(name)", value(c.rawValue))) }
        }
        each("packets_sent") { packets.out[$0] }
        each("bytes_sent") { bytes.out[$0] }
        each("packets_received") { packets.into[$0] }
        each("bytes_received") { bytes.into[$0] }
        p.append(("connection_server2client_packetloss_speech", Self.figure(loss([0, 1]))))
        p.append(("connection_server2client_packetloss_keepalive", Self.figure(loss([4, 5]))))
        p.append(("connection_server2client_packetloss_control", Self.figure(loss([6, 7]))))
        p.append(("connection_server2client_packetloss_total", Self.figure(loss([0, 1, 4, 5, 6, 7]))))
        let latest = minute[(next + minute.count - 1) % minute.count]
        func perSecond(_ pick: (Counts) -> Int) -> Int { minute.reduce(0) { $0 + pick($1) } / 60 }
        each("bandwidth_sent_last_second") { latest.out[$0] }
        each("bandwidth_sent_last_minute") { c in perSecond { $0.out[c] } }
        each("bandwidth_received_last_second") { latest.into[$0] }
        each("bandwidth_received_last_minute") { c in perSecond { $0.into[c] } }
        return Commands.build("setconnectioninfo", p)
    }

    /// The lost ids over all the sent ones of these packet types (0 while nothing has come).
    private func loss(_ types: [Int]) -> Double {
        let all = types.reduce(Int64(0)) { $0 + sent[$1] }
        if all == 0 { return 0 }
        return Double(types.reduce(Int64(0)) { $0 + lost[$1] }) / Double(all)
    }

    private static func figure(_ v: Double) -> String { String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), v) }
}
