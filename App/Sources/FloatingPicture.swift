import SwiftUI
import AVKit
import AVFoundation
import CoreMedia
import WebRTC

/// The floating picture (Picture in Picture) of a stream being watched: the stream's pictures go to a display layer
/// that iOS can lift into a small window above other apps, so the stream goes on while you use something else.
/// The stream's sound already plays in the background (the app has the audio background mode).
final class FloatingPicture: NSObject, RTCVideoRenderer, AVPictureInPictureSampleBufferPlaybackDelegate, AVPictureInPictureControllerDelegate {
    let layer = AVSampleBufferDisplayLayer()
    private var controller: AVPictureInPictureController?
    private let lock = NSLock()
    private var _enqueued = 0
    private var _skipped = 0

    /// Pictures shown (and ones skipped for being in a form this can't show), for the tests.
    var enqueued: Int { lock.lock(); defer { lock.unlock() }; return _enqueued }
    var skipped: Int { lock.lock(); defer { lock.unlock() }; return _skipped }
    /// Called on the main thread when the floating window opens or closes.
    var onActive: ((Bool) -> Void)?

    static var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    override init() {
        super.init()
        layer.videoGravity = .resizeAspect
        if Self.supported {
            let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
            let c = AVPictureInPictureController(contentSource: source)
            c.delegate = self
            // Leaving the app while a stream is on lifts the picture out by itself
            if #available(iOS 14.2, *) { c.canStartPictureInPictureAutomaticallyFromInline = true }
            controller = c
        }
    }

    var isActive: Bool { controller?.isPictureInPictureActive ?? false }

    func start() {
        guard let c = controller, c.isPictureInPicturePossible, !c.isPictureInPictureActive else { return }
        c.startPictureInPicture()
    }

    func stop() { if isActive { controller?.stopPictureInPicture() } }

    // MARK: Pictures in

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame = frame else { return }
        guard let pixels = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer, let sample = Self.sampleBuffer(from: pixels) else {
            lock.lock(); _skipped += 1; lock.unlock()   // a software-decoded picture (I420): not shown floating
            return
        }
        if layer.status == .failed { layer.flush() }
        layer.enqueue(sample)
        lock.lock(); _enqueued += 1; lock.unlock()
    }

    /// A picture as a sample the layer shows at once.
    static func sampleBuffer(from pixels: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format) == noErr,
              let desc = format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: desc,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let s = sample else { return nil }
        if let list = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true) as? [NSMutableDictionary], let a = list.first {
            a[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return s
    }

    // MARK: AVPictureInPictureSampleBufferPlaybackDelegate (a live stream: always playing, no time line)

    func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion: @escaping () -> Void) { completion() }

    // MARK: Window events

    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        DebugLog.shared.add("Floating picture on")
        DispatchQueue.main.async { self.onActive?(true) }
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        DebugLog.shared.add("Floating picture off")
        DispatchQueue.main.async { self.onActive?(false) }
    }
    func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        DebugLog.shared.add("Floating picture failed: \(LogPrivacy.text("\(error)"))")
    }
}

/// Hosts the floating picture's display layer (behind the stream's own view: it has to be on screen for iOS to lift it).
struct FloatingLayerView: UIViewRepresentable {
    let picture: FloatingPicture

    final class Host: UIView {
        var hosted: AVSampleBufferDisplayLayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            hosted?.frame = bounds
        }
    }

    func makeUIView(context: Context) -> Host {
        let v = Host()
        v.backgroundColor = .black
        v.layer.addSublayer(picture.layer)
        v.hosted = picture.layer
        return v
    }

    func updateUIView(_ view: Host, context: Context) {}
}
