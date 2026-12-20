import Foundation

/**
 Keeps commands under a server's flood limit: a few go at once, the rest a little apart. When the server still
 says "client is flooding" (error 524), sending pauses for as long as it asks and the refused command goes again.

 Every command gets a return code (its own, or one added here) so a refusal can be matched to its command.
 Not thread-safe: [TsClient] uses it on its own queue. Times are in milliseconds.
 */
public final class CommandPacer {
    private let burst: Int
    private let perSecond: Double
    private var queue = [String]()
    private var credit: Double
    private var refilled = Int64.min
    private var pausedUntil = Int64.min
    private var nextCode = 0

    // What each sent command was (by its return code) until the server answers it; the oldest forgotten past 200
    private var sent = [String: String]()
    private var sentOrder = [String]()

    public init(burst: Int = 10, perSecond: Double = 4.0) {
        self.burst = burst
        self.perSecond = perSecond
        self.credit = Double(burst)
    }

    public func add(_ cmd: String) {
        if CommandPacer.returnCode(cmd) != nil {
            queue.append(cmd)
        } else {
            queue.append("\(cmd) return_code=pq-\(nextCode)")
            nextCode += 1
        }
    }

    /// The commands that may go [now], in order.
    public func take(_ now: Int64) -> [String] {
        refill(now)
        if now < pausedUntil { return [] }
        var out = [String]()
        while !queue.isEmpty && credit >= 1 {
            credit -= 1
            let cmd = queue.removeFirst()
            if let code = CommandPacer.returnCode(cmd) { remember(code, cmd) }
            out.append(cmd)
        }
        return out
    }

    /// How long until the next waiting command may go; nil when none is waiting.
    public func waitMs(_ now: Int64) -> Int64? {
        if queue.isEmpty { return nil }
        refill(now)
        let forCredit: Int64 = credit >= 1 ? 0 : Int64(((1 - credit) * 1000 / perSecond).rounded(.up))
        return max(forCredit, now < pausedUntil ? pausedUntil - now : 0, 1)
    }

    /**
     An "error" answer from the server. True when it was a flood refusal of a command sent here: that command
     waits to go again and nobody else needs to hear about it.
     */
    public func onError(_ cmd: Command, _ now: Int64) -> Bool {
        guard let code = cmd["return_code"], let original = forget(code) else { return false }
        if cmd["id"] != CommandPacer.flooding { return false }
        pausedUntil = now + CommandPacer.waitAsked(cmd["extra_msg"] ?? "") + 300
        queue.insert(original, at: 0)
        return true
    }

    public func clear() {
        queue.removeAll()
        sent.removeAll()
        sentOrder.removeAll()
    }

    private func remember(_ code: String, _ cmd: String) {
        // Putting a code again keeps its place in the order, as a LinkedHashMap does
        if sent[code] == nil { sentOrder.append(code) }
        sent[code] = cmd
        while sentOrder.count > 200 {
            let oldest = sentOrder.removeFirst()
            sent.removeValue(forKey: oldest)
        }
    }

    private func forget(_ code: String) -> String? {
        guard let cmd = sent.removeValue(forKey: code) else { return nil }
        if let i = sentOrder.firstIndex(of: code) { sentOrder.remove(at: i) }
        return cmd
    }

    private func refill(_ now: Int64) {
        if refilled != Int64.min { credit = min(Double(burst), credit + Double(now - refilled) * perSecond / 1000) }
        refilled = now
    }

    static let flooding = "524"

    private static let codePattern = Rx.make(#"(?:^| )return_code=(\S+)"#)
    private static let millis = Rx.make(#"([0-9]+)\s*ms"#)
    private static let seconds = Rx.make(#"([0-9]+)\s*s"#)

    public static func returnCode(_ cmd: String) -> String? {
        Rx.first(codePattern, in: cmd)?[1]
    }

    /// The wait in the server's message ("please wait 1500 ms" or "… 2 seconds"); 5 s when it doesn't say.
    public static func waitAsked(_ message: String) -> Int64 {
        if let g = Rx.first(millis, in: message), let n = Int64(g[1]) { return n }
        if let g = Rx.first(seconds, in: message), let n = Int64(g[1]) { return n * 1000 }
        return 5000
    }
}
