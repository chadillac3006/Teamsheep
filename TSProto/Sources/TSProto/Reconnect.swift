import Foundation

/// When a dropped connection is tried again, and after how long (the same rules as PocketTS).
public struct Reconnect {
    /// The server says "too many clones": our identity is still on from the connection that just dropped.
    public static let cloneStillOn = "521"
    public static let maxRetries = 20
    public static let maxOldWaits = 40

    public private(set) var retries = 0
    public private(set) var oldWaits = 0

    public init() {}

    public enum Decision: Equatable {
        /// Try again after [seconds]; [waitingForOld]: the server still has our old connection.
        case retry(seconds: Int, attempt: Int, waitingForOld: Bool)
        case giveUp
    }

    /// Connected: the count starts over.
    public mutating func connected() { retries = 0; oldWaits = 0 }

    /// A connection ended. [lost]: the network's doing (not a kick, ban or our own leaving) or a failed try while
    /// already reconnecting; [wasConnected]: it had been up; [refusal]: the server's error id if it refused us.
    public mutating func ended(lost: Bool, wasConnected: Bool, refusal: String?) -> Decision {
        let oldStillThere = refusal == Reconnect.cloneStillOn && oldWaits < Reconnect.maxOldWaits
        let wantsRetry = (lost || oldStillThere) && (wasConnected || oldStillThere)
        guard wantsRetry, retries < Reconnect.maxRetries || oldStillThere else { return .giveUp }
        if oldStillThere {
            oldWaits += 1
            if retries == 0 { retries = 1 }
            return .retry(seconds: 3, attempt: retries, waitingForOld: true)
        }
        retries += 1
        return .retry(seconds: min(30, 2 * retries), attempt: retries, waitingForOld: false)
    }
}
