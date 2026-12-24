import XCTest
import CoreVideo
import Darwin
@testable import Teamsheep

final class FrameBridgeTests: XCTestCase {
    func testHeaderRoundTripAndChecks() {
        let h = FrameBridge.header(width: 640, height: 360, count: 640 * 360 * 3 / 2)
        let p = FrameBridge.parseHeader(h)
        XCTAssertEqual(p?.width, 640); XCTAssertEqual(p?.height, 360); XCTAssertEqual(p?.count, 640 * 360 * 3 / 2)
        XCTAssertNil(FrameBridge.parseHeader(FrameBridge.header(width: 641, height: 360, count: 641 * 360 * 3 / 2)), "odd width")
        XCTAssertNil(FrameBridge.parseHeader(FrameBridge.header(width: 640, height: 360, count: 5)), "wrong size")
        XCTAssertNil(FrameBridge.parseHeader(FrameBridge.header(width: 8000, height: 360, count: 8000 * 360 * 3 / 2)), "too large")
        var bad = h; bad[0] = 0
        XCTAssertNil(FrameBridge.parseHeader(bad), "wrong magic")
        XCTAssertNil(FrameBridge.parseHeader([1, 2, 3]))
    }

    private func connect() -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = FrameBridge.loopbackAddress()
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        XCTAssertEqual(ok, 0, "connect to the receiver")
        return fd
    }

    func testPicturesCrossTheBridgeIntact() throws {
        let receiver = FrameReceiver()
        let got = expectation(description: "frames")
        got.expectedFulfillmentCount = 2
        let ended = expectation(description: "ended")
        var sizes = [(Int, Int)]()
        var samples = [(UInt8, UInt8, UInt8)]()
        let lock = NSLock()
        receiver.onFrame = { buf in
            CVPixelBufferLockBaseAddress(buf, .readOnly)
            let y = CVPixelBufferGetBaseAddressOfPlane(buf, 0)!.assumingMemoryBound(to: UInt8.self)
            let uv = CVPixelBufferGetBaseAddressOfPlane(buf, 1)!.assumingMemoryBound(to: UInt8.self)
            let ys = CVPixelBufferGetBytesPerRowOfPlane(buf, 0), us = CVPixelBufferGetBytesPerRowOfPlane(buf, 1)
            let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf)
            lock.lock()
            sizes.append((w, h))
            // the last pixel of each plane: luma, then the last pair of chroma
            samples.append((y[(h - 1) * ys + (w - 1)], uv[(h / 2 - 1) * us + w - 2], uv[(h / 2 - 1) * us + w - 1]))
            lock.unlock()
            CVPixelBufferUnlockBaseAddress(buf, .readOnly)
            got.fulfill()
        }
        receiver.onEnded = { ended.fulfill() }
        try receiver.start()
        defer { receiver.stop() }

        let fd = connect()
        for (w, h, y, u, v) in [(64, 48, UInt8(90), UInt8(60), UInt8(200)), (128, 72, UInt8(30), UInt8(100), UInt8(110))] {
            var bytes = FrameBridge.header(width: w, height: h, count: w * h * 3 / 2)
            bytes += [UInt8](repeating: y, count: w * h)
            for _ in 0..<(w * h / 4) { bytes += [u, v] }
            XCTAssertTrue(bytes.withUnsafeBytes { FrameBridge.writeAll(fd, $0) })
        }
        wait(for: [got], timeout: 5)
        close(fd)
        wait(for: [ended], timeout: 5)
        XCTAssertTrue(sizes[0] == (64, 48) && sizes[1] == (128, 72))
        XCTAssertTrue(samples[0] == (90, 60, 200) && samples[1] == (30, 100, 110), "\(samples)")
    }

    func testAGarbledStreamEndsTheConnection() throws {
        let receiver = FrameReceiver()
        let ended = expectation(description: "ended")
        receiver.onEnded = { ended.fulfill() }
        receiver.onFrame = { _ in XCTFail("no picture expected") }
        try receiver.start()
        defer { receiver.stop() }
        let fd = connect()
        let junk = [UInt8](repeating: 0x41, count: 64)
        _ = junk.withUnsafeBytes { FrameBridge.writeAll(fd, $0) }
        wait(for: [ended], timeout: 5)
        close(fd)
    }
}
