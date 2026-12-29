import SwiftUI
import AVKit
import AVFoundation
import CoreMedia
import WebRTC

/// The floating picture (Picture in Picture) of a stream being watched: the stream's pictures go to a display layer
/// that iOS can lift into a small window above other apps, so the stream goes on while you use something else.
/// The stream's sound already plays in the background (the app has the audio background mode).
final class FloatingPicture: NSObject, ObservableObject, RTCVideoRenderer, AVPictureInPictureSampleBufferPlaybackDelegate, AVPictureInPictureControllerDelegate {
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

    /// The window is open or opening (asked on the decoder's thread).
    @Guarded var open = false

    var isActive: Bool { controller?.isPictureInPictureActive ?? false }

    func start() {
        guard let c = controller, c.isPictureInPicturePossible, !c.isPictureInPictureActive else { return }
        c.startPictureInPicture()
    }

    func stop() { if isActive { controller?.stopPictureInPicture() } }

    // MARK: Pictures in

    func setSize(_ size: CGSize) {}

    private let maker = PixelMaker()
    private var sinceMade = 0

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame = frame else { return }
        var pixels = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer
        if pixels == nil {
            // Made by the app itself (VP8, VP9, AV1): put into the form the window takes. While the window is closed one in
            // ten is enough, for it to open with a picture
            sinceMade += 1
            guard open || sinceMade >= 10 else { return }
            sinceMade = 0
            pixels = maker.pixels(from: frame.buffer.toI420())
        }
        guard let ready = pixels, let sample = Self.sampleBuffer(from: ready) else {
            lock.lock(); _skipped += 1; lock.unlock()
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

    func pictureInPictureControllerWillStartPictureInPicture(_ c: AVPictureInPictureController) { open = true }
    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        DebugLog.shared.add("Floating picture on")
        DispatchQueue.main.async { self.onActive?(true) }
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        open = false
        DebugLog.shared.add("Floating picture off")
        DispatchQueue.main.async { self.onActive?(false) }
    }
    func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        open = false
        DebugLog.shared.add("Floating picture failed to start")
    }
}

/// Turns pictures the app decoded itself (three planes) into the kind iOS's own layers show (two).
final class PixelMaker {
    private var pool: CVPixelBufferPool?
    private var size = (w: 0, h: 0)

    func pixels(from b: RTCI420BufferProtocol) -> CVPixelBuffer? {
        let w = Int(b.width) / 2 * 2, h = Int(b.height) / 2 * 2
        guard w > 0, h > 0 else { return nil }
        if pool == nil || size != (w, h) {
            let form: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                       kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                                       kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
            CVPixelBufferPoolCreate(nil, nil, form as CFDictionary, &pool)
            size = (w, h)
        }
        var made: CVPixelBuffer?
        guard let pool = pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let out = made,
              CVPixelBufferLockBaseAddress(out, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(out, []) }
        guard let y = CVPixelBufferGetBaseAddressOfPlane(out, 0), let uv = CVPixelBufferGetBaseAddressOfPlane(out, 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(out, 0), uvRow = CVPixelBufferGetBytesPerRowOfPlane(out, 1)
        for r in 0..<h { memcpy(y + r * yRow, b.dataY + r * Int(b.strideY), w) }
        for r in 0..<(h / 2) {
            let to = uv + r * uvRow, u = b.dataU + r * Int(b.strideU), v = b.dataV + r * Int(b.strideV)
            for c in 0..<(w / 2) { to[2 * c] = u[c]; to[2 * c + 1] = v[c] }
        }
        return out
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
