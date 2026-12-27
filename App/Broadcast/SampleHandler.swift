import ReplayKit
import CoreVideo
import Darwin
import ImageIO

/// Runs while the screen is being broadcast: takes each screen picture, shrinks it, and hands it to the app.
final class SampleHandler: RPBroadcastSampleHandler {
    private var fd: Int32 = -1
    private let converter = FrameConverter()
    private var lastSent: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 1.0 / 24

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = FrameBridge.loopbackAddress()
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if ok != 0 {
            close(fd); fd = -1
            finishBroadcastWithError(NSError(domain: "Teamsheep", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Open Teamsheep and tap “Share my screen” there first.",
            ]))
        }
    }

    override func broadcastFinished() {
        if fd >= 0 { close(fd); fd = -1 }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        if sampleBufferType == .audioApp, fd >= 0 {
            // The phone's own sound (the microphone's isn't sent: the app has its own for talking)
            guard let bytes = AppAudioPacket.packet(from: sampleBuffer) else { return }
            if !bytes.withUnsafeBytes({ FrameBridge.writeAll(fd, $0) }) {
                close(fd); fd = -1
                finishBroadcastWithError(NSError(domain: "Teamsheep", code: 2, userInfo: [NSLocalizedDescriptionKey: "Sharing has stopped."]))
            }
            return
        }
        guard sampleBufferType == .video, fd >= 0, let source = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CACurrentMediaTime()
        if now - lastSent < minInterval { return }
        lastSent = now

        var orientation: CGImagePropertyOrientation?
        if let raw = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber {
            orientation = CGImagePropertyOrientation(rawValue: raw.uint32Value)
        }
        guard let packet = converter.packet(from: source, orientation: orientation) else { return }
        let sent = packet.bytes.withUnsafeBytes { FrameBridge.writeAll(fd, $0) }
        if !sent {
            close(fd); fd = -1
            finishBroadcastWithError(NSError(domain: "Teamsheep", code: 2, userInfo: [NSLocalizedDescriptionKey: "Sharing has stopped."]))
        }
    }
}
