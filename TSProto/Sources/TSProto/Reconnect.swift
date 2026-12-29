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

    public static let maxFirstAgain = 2
    public private(set) var firstAgain = 0

    /// The very first try ended before the connection was up. True: have another go at once, without a word. That is for
    /// the network's hiccups (Wi-Fi waking up, a name that couldn't be looked up yet), which are over a second later. A
    /// server that doesn't answer at all, or refuses, is told right away.
    public mutating func firstTryAgain(_ end: TsClient.End?) -> Bool {
        guard firstAgain < Reconnect.maxFirstAgain else { return false }
        switch end {
        case .networkGone, .networkError, .noSuchHost, .serverSilent, .lost, .handshake:
            firstAgain += 1
            return true
        default:
            return false
        }
    }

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
