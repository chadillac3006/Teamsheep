import Darwin
import Foundation

/// The broadcast extension's end of the road to the app (see FrameBridge). Pictures and sound may come on different
/// threads: each packet goes out whole.
final class FrameSender {
    enum Outcome { case sent, ended, closed }
    private let lock = NSLock()
    private var fd: Int32 = -1

    var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return fd >= 0 }

    /// False: the app isn't waiting for a share.
    func connect() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        FrameBridge.prepare(s)
        // An app that has stood still this long isn't coming back: better the share ends, with a message, than that it hangs
        var patience = timeval(tv_sec: 8, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        var addr = FrameBridge.loopbackAddress()
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard ok == 0 else { Darwin.close(s); return false }
        fd = s
        return true
    }

    /// `ended`: the app is gone (said once); `closed`: it was before.
    func send(_ bytes: [UInt8]) -> Outcome {
        lock.lock(); defer { lock.unlock() }
        guard fd >= 0 else { return .closed }
        if bytes.withUnsafeBytes({ FrameBridge.writeAll(fd, $0) }) { return .sent }
        Darwin.close(fd); fd = -1
        return .ended
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        if fd >= 0 { Darwin.close(fd); fd = -1 }
    }
}

/// Which screen pictures are sent: about 30 a second. iOS offers up to 60, or 120, at slightly uneven times.
final class FramePace {
    static let gap = 1.0 / 30 - 0.005
    private var last = -Double.infinity
    func takes(_ now: Double) -> Bool {
        if now - last < Self.gap { return false }
        last = now
        return true
    }
}
