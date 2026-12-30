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
    func createEncoder(_ info: RTCVideoCodecInfo) -> RTCVideoEncoder? {
        if let other = Self.instead?(info) { return other }
        guard let encoder = own.createEncoder(info) else { return nil }
        return info.name.uppercased() == "H264" ? SpreadingEncoder(encoder) as RTCVideoEncoder : encoder
    }
    func supportedCodecs() -> [RTCVideoCodecInfo] { own.supportedCodecs() }
}

/// The phone's H.264 encoder, whose pictures are put right for the viewers (see `PictureParts`).
final class SpreadingEncoder: NSObject, RTCVideoEncoder {
    private let own: RTCVideoEncoder
    init(_ own: RTCVideoEncoder) { self.own = own }
    func setCallback(_ callback: RTCVideoEncoderCallback?) {
        guard let callback = callback else { return own.setCallback(nil) }
        own.setCallback { image, info in
            if let better = PictureParts.spread(image.buffer) { image.buffer = better }
            return callback(image, info)
        }
    }
    func startEncode(with settings: RTCVideoEncoderSettings, numberOfCores: Int32) -> Int { own.startEncode(with: settings, numberOfCores: numberOfCores) }
    func release() -> Int { own.release() }
    func encode(_ frame: RTCVideoFrame, codecSpecificInfo info: RTCCodecSpecificInfo?, frameTypes: [NSNumber]) -> Int {
        own.encode(frame, codecSpecificInfo: info, frameTypes: frameTypes)
    }
    func setBitrate(_ bitrateKbit: UInt32, framerate: UInt32) -> Int32 { own.setBitrate(bitrateKbit, framerate: framerate) }
    func implementationName() -> String { own.implementationName() }
    func scalingSettings() -> RTCVideoEncoderQpThresholds? { own.scalingSettings() }
    var resolutionAlignment: Int { own.resolutionAlignment }
    var applyAlignmentToAllSimulcastLayers: Bool { own.applyAlignmentToAllSimulcastLayers }
    var supportsNativeHandle: Bool { own.supportsNativeHandle }
}

/// Apple's encoder cuts an H.264 picture into up to a dozen parts. When the picture is a plain one (a dark screen, a page of
/// one colour) they all fit into one packet, and a viewer's WebRTC throws away a packet with ten parts or more, without a
/// word and each time: the stream stays black. So such a picture is spread over more packets, by something between the parts
/// that is as big as a packet and that every decoder skips.
enum PictureParts {
    /// So many parts may share a packet, and more bytes than this never do.
    static let most = 9, packet = 1250

    /// The picture put right; nil: it is fine as it is.
    static func spread(_ picture: Data) -> Data? {
        let all = parts(picture)
        guard crowded(all.map { $0.bytes.count }) else { return nil }
        // Without the notes for the decoder (SEI), which it doesn't need
        let kept = all.filter { $0.type != 6 }
        var out = Data(capacity: picture.count + 3 * packet), since = [Int](), begun = false
        func add(_ d: Data) { out.append(contentsOf: [0, 0, 0, 1]); out.append(d) }
        for (i, p) in kept.enumerated() {
            let slice = (1...5).contains(p.type)
            if slice, !begun {
                begun = true
                // Before the picture itself only a note may stand
                if i > 0, crowded(kept.map { $0.bytes.count }) { add(note); since = [] }
            } else if slice, since.count >= most, since.suffix(most).reduce(0, +) < packet {
                add(filler); since = []
            }
            add(p.bytes); since.append(p.bytes.count)
        }
        return out
    }

    /// Could more than `most` parts in a row share a packet?
    static func crowded(_ sizes: [Int]) -> Bool {
        guard sizes.count > most else { return false }
        return (most..<sizes.count).contains { sizes[($0 - most)..<$0].reduce(0, +) < packet }
    }

    /// The parts of a picture as the encoder gives it (Annex B: each after 0 0 1 or 0 0 0 1).
    static func parts(_ d: Data) -> [(type: UInt8, bytes: Data)] {
        var starts = [(code: Int, body: Int)]()
        d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            var i = 0
            while i + 3 < b.count {
                if b[i + 2] > 1 { i += 3; continue }
                if b[i + 2] == 1 {
                    if b[i] == 0, b[i + 1] == 0 { starts.append((i > 0 && b[i - 1] == 0 ? i - 1 : i, i + 3)) }
                    i += 3; continue
                }
                i += 1
            }
        }
        return starts.enumerated().map { n, s in
            let end = n + 1 < starts.count ? starts[n + 1].code : d.count
            let body = d.subdata(in: (d.startIndex + s.body)..<(d.startIndex + max(end, s.body)))
            return ((body.first ?? 0) & 31, body)
        }
    }

    /// A note without a meaning ("user data": SEI 5), 1300 bytes long.
    static let note: Data = Data([6, 5] + [UInt8](repeating: 255, count: 5) + [25] + [UInt8](repeating: 0x54, count: 1300) + [0x80])
    /// What the standard has for filling up, allowed between the parts of a picture.
    static let filler: Data = Data([12] + [UInt8](repeating: 255, count: 1300) + [0x80])
}
