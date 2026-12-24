import XCTest
import CoreVideo
import WebRTC

/// A screen-like NV12 picture that changes with [step] (so the video encoder has something to encode).
func makeNV12(width: Int, height: Int, step: Int = 0, y: UInt8? = nil, u: UInt8 = 128, v: UInt8 = 128) -> CVPixelBuffer {
    var buf: CVPixelBuffer?
    let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attrs as CFDictionary, &buf)
    let b = buf!
    CVPixelBufferLockBaseAddress(b, [])
    let yBase = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
    let yStride = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
    for r in 0..<height { for c in 0..<width { yBase[r * yStride + c] = y ?? UInt8(truncatingIfNeeded: (c + r + step * 7) & 0xff) } }
    let uvBase = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self)
    let uvStride = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
    for r in 0..<(height / 2) { for c in 0..<(width / 2) { uvBase[r * uvStride + 2 * c] = u; uvBase[r * uvStride + 2 * c + 1] = v } }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

func makeBGRA(width: Int, height: Int, b: UInt8, g: UInt8, r: UInt8) -> CVPixelBuffer {
    var buf: CVPixelBuffer?
    let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buf)
    let px = buf!
    CVPixelBufferLockBaseAddress(px, [])
    let base = CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(px)
    for row in 0..<height { for col in 0..<width {
        let o = row * stride + col * 4
        base[o] = b; base[o + 1] = g; base[o + 2] = r; base[o + 3] = 255
    } }
    CVPixelBufferUnlockBaseAddress(px, [])
    return px
}

/// Counts the pictures a video track shows.
final class FrameCounter: NSObject, RTCVideoRenderer {
    private let lock = NSLock()
    private var n = 0
    private var w = 0, h = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    var size: (Int, Int) { lock.lock(); defer { lock.unlock() }; return (w, h) }
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame = frame else { return }
        lock.lock(); n += 1; w = Int(frame.width); h = Int(frame.height); lock.unlock()
    }
}

extension XCTestCase {
    /// Runs the main run loop until [done] is true or [seconds] pass.
    @discardableResult
    func waitUntil(_ seconds: TimeInterval, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }
}
