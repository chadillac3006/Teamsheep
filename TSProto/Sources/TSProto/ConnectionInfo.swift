import Foundation

/// What a client reports about its own line, as the server relays it (`getconnectioninfo` and its `notifyconnectioninfo`).
/// What we report about ours is in `ConnectionStats`.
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
        func whole(_ k: String) -> Int? { num(k).flatMap { Int(exactly: $0.rounded()) } }
        i.pingMs = num("connection_ping")
        i.pingDeviationMs = num("connection_ping_deviation")
        // Loss is a fraction (0.02 = 2 %), one each way: the worse one is what people notice
        let ways = ["connection_client2server_packetloss_total", "connection_server2client_packetloss_total", "connection_packetloss_total"].compactMap(num)
        i.lossPercent = ways.max().map { min(100, max(0, $0 * 100)) }
        i.connectedSeconds = whole("connection_connected_time").map { $0 / 1000 }
        // Counted by kind of packet (some servers give the sum as well)
        func sum(_ field: String) -> Int? {
            if let all = whole("connection_\(field)_total") { return all }
            let parts = ["speech", "keepalive", "control"].compactMap { whole("connection_\(field)_\($0)") }
            return parts.isEmpty ? nil : parts.reduce(0, +)
        }
        i.bytesSent = sum("bytes_sent")
        i.bytesReceived = sum("bytes_received")
        i.bandwidthSentPerSecond = sum("bandwidth_sent_last_second")
        i.bandwidthReceivedPerSecond = sum("bandwidth_received_last_second")
        return i
    }
}
