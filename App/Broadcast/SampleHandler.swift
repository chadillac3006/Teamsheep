import CoreVideo
import ImageIO
import QuartzCore
import ReplayKit

/// Runs while the screen is being broadcast: takes each screen picture, shrinks it, and hands it to the app. iOS ends this
/// part when it uses more than about 50 MB, so nothing is kept from one picture to the next.
final class SampleHandler: RPBroadcastSampleHandler {
    private let sender = FrameSender()
    private let converter = FrameConverter()
    private let pace = FramePace()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        if !sender.connect() { end(1, NSLocalizedString("Open Teamsheep first and tap Go live there.", comment: "")) }
    }

    override func broadcastFinished() { sender.close() }

    private func end(_ code: Int, _ why: String) {
        finishBroadcastWithError(NSError(domain: "Teamsheep", code: code, userInfo: [NSLocalizedDescriptionKey: why]))
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        autoreleasepool {
            guard let bytes = packet(sampleBuffer, sampleBufferType) else { return }
            // Told once, by whichever thread finds out first: pictures and sound can come on two
            if sender.send(bytes) == .ended { end(2, NSLocalizedString("Sharing has stopped.", comment: "")) }
        }
    }

    private func packet(_ sample: CMSampleBuffer, _ type: RPSampleBufferType) -> [UInt8]? {
        guard sender.isOpen else { return nil }
        switch type {
        case .audioApp:
            // The phone's own sound (the microphone's isn't sent: the app has its own for talking)
            return AppAudioPacket.packet(from: sample)
        case .video:
            guard pace.takes(CACurrentMediaTime()), let source = CMSampleBufferGetImageBuffer(sample) else { return nil }
            var orientation: CGImagePropertyOrientation?
            if let raw = CMGetAttachment(sample, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber {
                orientation = CGImagePropertyOrientation(rawValue: raw.uint32Value)
            }
            return converter.packet(from: source, orientation: orientation)?.bytes
        default: return nil
        }
    }
}
