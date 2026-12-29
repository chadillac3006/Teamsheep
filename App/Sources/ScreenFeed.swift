import CoreVideo
import QuartzCore
import WebRTC

/// A screen share's pictures on their way into the stream. They come on the broadcast's thread; the last one is kept, as
/// iOS sends no new ones while nothing moves on the screen, and someone who starts watching then needs one.
final class ScreenFeed {
    private let source: RTCVideoSource
    private let capturer: RTCVideoCapturer
    private let lock = NSLock()
    private var last: CVPixelBuffer?
    private var lastAt = 0.0
    private var _shown = 0, _again = 0, _shortSide = 0

    /// Pictures from the screen, and how often the last one was sent again.
    var shown: Int { lock.lock(); defer { lock.unlock() }; return _shown }
    var sentAgain: Int { lock.lock(); defer { lock.unlock() }; return _again }
    /// The first picture's shorter side.
    var shortSide: Int { lock.lock(); defer { lock.unlock() }; return _shortSide }

    init(_ source: RTCVideoSource) { self.source = source; capturer = RTCVideoCapturer(delegate: source) }

    /// A new picture (NV12 or BGRA); true: it is the first.
    func show(_ picture: CVPixelBuffer) -> Bool {
        lock.lock(); defer { lock.unlock() }
        _shown += 1
        if _shown == 1 { _shortSide = min(CVPixelBufferGetWidth(picture), CVPixelBufferGetHeight(picture)) }
        last = picture
        give(picture)
        return _shown == 1
    }

    /// The last picture once more, when it is older than [age] seconds.
    func again(after age: Double) {
        lock.lock(); defer { lock.unlock() }
        guard let picture = last, CACurrentMediaTime() - lastAt >= age else { return }
        _again += 1
        give(picture)
    }

    private func give(_ picture: CVPixelBuffer) {
        lastAt = CACurrentMediaTime()
        source.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: picture), rotation: ._0, timeStampNs: Int64(lastAt * 1_000_000_000)))
    }
}

/// The part of the app that records the screen (its broadcast extension) as it is installed.
enum ScreenPart {
    /// Its identifier. An installer may have changed it: AltStore and Sideloadly put the Apple ID's team into every one, and
    /// iOS's picker only finds the part by its real name. nil: the installer left the part out.
    static func identifier(in bundle: Bundle = .main) -> String? {
        guard let folder = bundle.builtInPlugInsURL,
              let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        for url in all where url.pathExtension == "appex" {
            guard let part = Bundle(url: url), let kind = part.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  kind["NSExtensionPointIdentifier"] as? String == "com.apple.broadcast-services-upload" else { continue }
            return part.bundleIdentifier
        }
        return nil
    }
}

/// The encoders for our streams: WebRTC's own. The tests can put others in their place.
final class ShareEncoders: NSObject, RTCVideoEncoderFactory {
    static var instead: ((RTCVideoCodecInfo) -> RTCVideoEncoder?)?
    private let own = RTCDefaultVideoEncoderFactory()
    func createEncoder(_ info: RTCVideoCodecInfo) -> RTCVideoEncoder? { Self.instead?(info) ?? own.createEncoder(info) }
    func supportedCodecs() -> [RTCVideoCodecInfo] { own.supportedCodecs() }
}
