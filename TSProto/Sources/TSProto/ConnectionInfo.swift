import Foundation

/// What a client reports about its own line, as the server relays it (`getconnectioninfo` and its `notifyconnectioninfo`),
/// and what we report about ours when the server asks (`setconnectioninfo`).
public struct ConnectionInfo: Equatable {
    public var clientId: Int
    public var pingMs: Double?
    public var pingDeviationMs: Double?
    /// Share of packets lost, 0 - 100.
    public var lossPercent: Double?
    public var connectedSeconds: Int?
    public var bytesSent: Int?
    public var bytesReceived: Int?
    public var bandwidthSentPerSecond: Int?
    public var bandwidthReceivedPerSecond: Int?

    public init(clientId: Int) { self.clientId = clientId }

    /// True when the server sent nothing we can show.
    public var isEmpty: Bool {
        pingMs == nil && lossPercent == nil && connectedSeconds == nil && bytesSent == nil && bytesReceived == nil
            && bandwidthSentPerSecond == nil && bandwidthReceivedPerSecond == nil
    }

    /// The request for a client's connection details.
    public static func request(clientId: Int) -> String {
        Commands.build("getconnectioninfo", ("clid", clientId))
    }

    /// Reads a `notifyconnectioninfo`; nil for any other command.
    public static func parse(_ cmd: Command) -> ConnectionInfo? {
        guard cmd.name == "notifyconnectioninfo", let id = Int(cmd["clid"] ?? "") else { return nil }
        var i = ConnectionInfo(clientId: id)
        func num(_ k: String) -> Double? { cmd[k].flatMap { Double($0) } }
        func whole(_ k: String) -> Int? { num(k).map { Int($0) } }
        i.pingMs = num("connection_ping")
        i.pingDeviationMs = num("connection_ping_deviation")
        // The server gives loss as a fraction (0.02 = 2 %)
        i.lossPercent = num("connection_packetloss_total").map { min(100, max(0, $0 * 100)) }
        i.connectedSeconds = whole("connection_connected_time").map { $0 / 1000 }
        i.bytesSent = whole("connection_bytes_sent_total")
        i.bytesReceived = whole("connection_bytes_received_total")
        i.bandwidthSentPerSecond = whole("connection_bandwidth_sent_last_second_total")
        i.bandwidthReceivedPerSecond = whole("connection_bandwidth_received_last_second_total")
        return i
    }

    /// Our own details, for when the server asks for them.
    public static func report(pingMs: Int?, lossPercent: Int) -> String {
        var p = [(String, Any?)]()
        if let ping = pingMs { p.append(("connection_ping", ping)); p.append(("connection_ping_deviation", 0)) }
        p.append(("connection_packetloss_total", String(format: "%.4f", Double(lossPercent) / 100)))
        return Commands.build("setconnectioninfo", p)
    }

    /// Whether the server is asking us for our details.
    public static func isAsking(_ cmd: Command) -> Bool { cmd.name == "getconnectioninfo" }
}
