import ReplayKit
import CoreImage
import CoreVideo
import Darwin

/// Runs while the screen is being broadcast: takes each screen picture, shrinks it, and hands it to the app.
final class SampleHandler: RPBroadcastSampleHandler {
    private var fd: Int32 = -1
    private let context = CIContext(options: [.useSoftwareRenderer: false])
    private var pool: CVPixelBufferPool?
    private var poolSize = (w: 0, h: 0)
    private var lastSent: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 1.0 / 24
    private let longSide: CGFloat = 1280

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = FrameBridge.loopbackAddress()
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if ok != 0 {
            close(fd); fd = -1
            finishBroadcastWithError(NSError(domain: "Teamsheep", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Open Teamsheep and start sharing from there first.",
            ]))
        }
    }

    override func broadcastFinished() {
        if fd >= 0 { close(fd); fd = -1 }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, fd >= 0, let source = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CACurrentMediaTime()
        if now - lastSent < minInterval { return }
        lastSent = now

        var image = CIImage(cvPixelBuffer: source)
        if let raw = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
           let o = CGImagePropertyOrientation(rawValue: raw.uint32Value) {
            image = image.oriented(o)
        }
        let size = image.extent.size
        let scale = min(1, longSide / max(size.width, size.height))
        let w = max(2, Int(size.width * scale) / 2 * 2)
        let h = max(2, Int(size.height * scale) / 2 * 2)
        image = image.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / size.width, y: CGFloat(h) / size.height))

        guard let out = buffer(w, h) else { return }
        context.render(image, to: out)

        CVPixelBufferLockBaseAddress(out, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
        var packet = FrameBridge.header(width: w, height: h, count: w * h * 3 / 2)
        packet.reserveCapacity(16 + w * h * 3 / 2)
        for plane in 0..<2 {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(out, plane) else { return }
            let rows = CVPixelBufferGetHeightOfPlane(out, plane)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(out, plane)
            let rowBytes = plane == 0 ? w : w // chroma: w/2 pairs of 2 bytes
            for r in 0..<rows {
                packet.append(contentsOf: UnsafeRawBufferPointer(start: base + r * stride, count: rowBytes))
            }
        }
        let sent = packet.withUnsafeBytes { FrameBridge.writeAll(fd, $0) }
        if !sent {
            close(fd); fd = -1
            finishBroadcastWithError(NSError(domain: "Teamsheep", code: 2, userInfo: [NSLocalizedDescriptionKey: "Sharing has stopped."]))
        }
    }

    private func buffer(_ w: Int, _ h: Int) -> CVPixelBuffer? {
        if pool == nil || poolSize != (w, h) {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p)
            pool = p; poolSize = (w, h)
        }
        var b: CVPixelBuffer?
        if let pool = pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b) }
        return b
    }
}
