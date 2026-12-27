import Foundation
import CoreVideo
import Darwin

/// Takes the screen pictures the broadcast extension sends (see FrameBridge) while a share is being set up or running.
final class FrameReceiver {
    /// A picture arrived (on the receiving thread). The buffer is NV12.
    var onFrame: ((CVPixelBuffer) -> Void)?
    /// Some of the phone's sound arrived: mono 16-bit samples at [rate] (on the receiving thread).
    var onAudio: (([Int16], Int) -> Void)?
    /// The extension connected (first) or went away (second).
    var onConnected: (() -> Void)?
    var onEnded: (() -> Void)?

    private var listener: Int32 = -1
    private var active: Int32 = -1
    private let lock = NSLock()
    private var running = false

    func start() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "Teamsheep", code: 1) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = FrameBridge.loopbackAddress()
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 1) == 0 else { close(fd); throw NSError(domain: "Teamsheep", code: 2) }
        let done = DispatchSemaphore(value: 0)
        lock.lock(); listener = fd; running = true; loopDone = done; lock.unlock()
        Thread.detachNewThread { [weak self] in
            guard let self = self else { close(fd); done.signal(); return }
            self.acceptLoop(fd, done)
        }
    }

    func stop() {
        lock.lock()
        running = false
        let a = active
        listener = -1; active = -1
        let wait = loopDone
        loopDone = nil
        lock.unlock()
        if a >= 0 { shutdown(a, SHUT_RDWR); close(a) }
        // The accepting thread closes the listening socket itself (within a fraction of a second); waiting for it
        // means the port is free again when a new share starts straight away
        _ = wait?.wait(timeout: .now() + 2)
    }

    private var loopDone: DispatchSemaphore?

    private func acceptLoop(_ l: Int32, _ done: DispatchSemaphore) {
        defer { close(l); done.signal() }
        while true {
            lock.lock(); let go = running && listener == l; lock.unlock()
            if !go { return }
            var p = pollfd(fd: l, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 200) <= 0 { continue }
            let c = accept(l, nil, nil)
            if c < 0 { continue }
            lock.lock()
            let still = running && listener == l
            let old = active
            if still { active = c }
            lock.unlock()
            if !still { close(c); return }
            if old >= 0 { shutdown(old, SHUT_RDWR); close(old) }
            onConnected?()
            read(c)
            lock.lock(); let current = active == c; if current { active = -1 }; lock.unlock()
            if current { close(c); onEnded?() }
        }
    }

    private func read(_ fd: Int32) {
        var header = [UInt8](repeating: 0, count: 16)
        var pool: CVPixelBufferPool?
        var poolSize = (w: 0, h: 0)
        var scratch = [UInt8]()
        while true {
            guard header.withUnsafeMutableBytes({ FrameBridge.readAll(fd, $0.baseAddress!, 16) }) else { return }
            if FrameBridge.isAudio(header) {
                guard let a = FrameBridge.parseAudioHeader(header) else { return }
                var raw = [UInt8](repeating: 0, count: a.count)
                guard raw.withUnsafeMutableBytes({ FrameBridge.readAll(fd, $0.baseAddress!, a.count) }) else { return }
                var samples = [Int16](repeating: 0, count: a.count / 2)
                for i in 0..<samples.count { samples[i] = Int16(bitPattern: UInt16(raw[2 * i]) | UInt16(raw[2 * i + 1]) << 8) }
                if a.channels == 2 { samples = stride(from: 0, to: samples.count - 1, by: 2).map { Int16((Int32(samples[$0]) + Int32(samples[$0 + 1])) / 2) } }
                onAudio?(samples, a.sampleRate)
                continue
            }
            guard let h = FrameBridge.parseHeader(header) else { return }
            if scratch.count < h.count { scratch = [UInt8](repeating: 0, count: h.count) }
            guard scratch.withUnsafeMutableBytes({ FrameBridge.readAll(fd, $0.baseAddress!, h.count) }) else { return }
            if pool == nil || poolSize != (h.width, h.height) {
                let attrs: [String: Any] = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                    kCVPixelBufferWidthKey as String: h.width, kCVPixelBufferHeightKey as String: h.height,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                ]
                CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
                poolSize = (h.width, h.height)
            }
            var buf: CVPixelBuffer?
            guard let p = pool, CVPixelBufferPoolCreatePixelBuffer(nil, p, &buf) == kCVReturnSuccess, let out = buf else { continue }
            CVPixelBufferLockBaseAddress(out, [])
            scratch.withUnsafeBytes { src in
                var offset = 0
                for plane in 0..<2 {
                    guard let base = CVPixelBufferGetBaseAddressOfPlane(out, plane) else { continue }
                    let rows = CVPixelBufferGetHeightOfPlane(out, plane)
                    let stride = CVPixelBufferGetBytesPerRowOfPlane(out, plane)
                    for r in 0..<rows {
                        memcpy(base + r * stride, src.baseAddress! + offset, h.width)
                        offset += h.width
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(out, [])
            onFrame?(out)
        }
    }
}
