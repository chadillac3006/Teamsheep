import Accelerate
import AVFoundation
import UIKit

/// Both cameras in one picture: one fills it, the other is small in the corner. They swap at a tap. Only newer iPhones
/// can run two cameras at once (`supported`).
final class DualCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static var supported: Bool { AVCaptureMultiCamSession.isMultiCamSupported }
    /// The finished picture, held upright.
    static let size = CGSize(width: 720, height: 1280)

    /// Each finished picture (on the cameras' own queue).
    var onPicture: ((CVPixelBuffer) -> Void)?

    let session = AVCaptureMultiCamSession()
    private let queue = DispatchQueue(label: "teamsheep.dual-camera", qos: .userInteractive)
    private let backOut = AVCaptureVideoDataOutput()
    private let frontOut = AVCaptureVideoDataOutput()
    private let composer = Composer()
    private var latestSmall: CVPixelBuffer?
    private var frontIsBig = false

    /// Puts the front camera's picture big, or back in the corner.
    func setFrontBig(_ on: Bool) { queue.async { self.frontIsBig = on; self.latestSmall = nil } }

    /// Sets both cameras up and starts them; [done] says (on the main thread) whether they run.
    func start(fps: Int, _ done: @escaping (Bool) -> Void) {
        queue.async {
            // The sound is the voice engine's: the cameras leave it alone
            self.session.automaticallyConfiguresApplicationAudioSession = false
            // More than the phone can carry at once (cost over 1): iOS would refuse to run it
            let ok = Self.supported && self.setUp(fps: fps) && self.session.hardwareCost <= 1
            if ok { self.session.startRunning() }
            let running = ok && self.session.isRunning
            DispatchQueue.main.async { done(running) }
        }
    }

    /// Starts it again after an error (the phone's media service restarting).
    private func startAgain() { queue.async { if self.onPicture != nil, !self.session.isRunning { self.session.startRunning() } } }

    override init() {
        super.init()
        again = NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: .main) { [weak self] _ in self?.startAgain() }
    }

    deinit { if let again = again { NotificationCenter.default.removeObserver(again) } }
    private var again: NSObjectProtocol?

    func stop() {
        onPicture = nil
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func setUp(fps: Int) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for (position, output) in [(AVCaptureDevice.Position.back, backOut), (.front, frontOut)] {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
                  let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return false }
            session.addInputWithNoConnections(input)
            guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: position).first else { return false }
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else { return false }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [port], output: output)
            guard session.canAddConnection(connection) else { return false }
            session.addConnection(connection)
            if connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
            choose(device, fps: fps)
        }
        return true
    }

    /// The smallest format two cameras may use together that is still sharp enough for the finished picture.
    private func choose(_ device: AVCaptureDevice, fps: Int) {
        let usable = device.formats.filter { $0.isMultiCamSupported }
        func height(_ f: AVCaptureDevice.Format) -> Int { Int(CMVideoFormatDescriptionGetDimensions(f.formatDescription).height) }
        let wanted = usable.filter { height($0) >= 720 }.min { height($0) < height($1) } ?? usable.max { height($0) < height($1) }
        guard let format = wanted, (try? device.lockForConfiguration()) != nil else { return }
        device.activeFormat = format
        let most = format.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 30
        let rate = max(1, min(Double(fps), min(30, most)))   // two cameras at more than 30 get the phone hot
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: CMTimeScale(rate))
        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: CMTimeScale(rate))
        device.unlockForConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let picture = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // The big one sets the pace; the small one waits for it
        if (output === frontOut) != frontIsBig { latestSmall = picture; return }
        if let done = composer.compose(big: picture, small: latestSmall) { onPicture?(done) }
    }

    /// Puts two pictures into one. Without the graphics chip: iOS keeps that from an app in the background, and the cameras
    /// go on there in the small floating window.
    final class Composer {
        private var pool: CVPixelBufferPool?
        static let margin = 24, edge = 4
        static let smallWidth = 200

        /// A part of a picture, counted from the top left. Even numbers: the colours are kept for every second point.
        struct Place: Equatable { var x: Int, y: Int, width: Int, height: Int }

        /// Where the small one goes: top right.
        static var small: Place {
            let height = smallWidth * Int(DualCamera.size.height) / Int(DualCamera.size.width) / 2 * 2
            return Place(x: Int(DualCamera.size.width) - smallWidth - margin, y: margin, width: smallWidth, height: height)
        }

        /// The middle part of a [width] x [height] picture that has the shape of [place] (what doesn't fit is cut off evenly).
        static func middle(width: Int, height: Int, for place: Place) -> Place {
            let k = max(Double(place.width) / Double(width), Double(place.height) / Double(height))
            let w = min(width, max(2, Int((Double(place.width) / k).rounded()))) / 2 * 2
            let h = min(height, max(2, Int((Double(place.height) / k).rounded()))) / 2 * 2
            return Place(x: (width - w) / 4 * 2, y: (height - h) / 4 * 2, width: w, height: h)
        }

        private func buffer() -> CVPixelBuffer? {
            if pool == nil {
                let form: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                           kCVPixelBufferWidthKey as String: Int(DualCamera.size.width), kCVPixelBufferHeightKey as String: Int(DualCamera.size.height),
                                           kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
                CVPixelBufferPoolCreate(nil, nil, form as CFDictionary, &pool)
            }
            var out: CVPixelBuffer?
            if let pool = pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) }
            return out
        }

        /// A plane's part as vImage takes it ([halved]: the colours, two bytes for every second point).
        private func part(_ b: CVPixelBuffer, _ plane: Int, _ p: Place) -> vImage_Buffer? {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(b, plane) else { return nil }
            let row = CVPixelBufferGetBytesPerRowOfPlane(b, plane)
            let y = plane == 0 ? p.y : p.y / 2, height = plane == 0 ? p.height : p.height / 2, width = plane == 0 ? p.width : p.width / 2
            // p.x bytes in both planes: x points of brightness, or x / 2 pairs of colour
            return vImage_Buffer(data: base + y * row + p.x, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: row)
        }

        private func draw(_ picture: CVPixelBuffer, _ out: CVPixelBuffer, _ place: Place) {
            guard CVPixelBufferGetPlaneCount(picture) == 2, CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess else { return }
            defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
            let from = Self.middle(width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture), for: place)
            for plane in 0..<2 {
                guard var a = part(picture, plane, from), var b = part(out, plane, place) else { return }
                if a.width == b.width, a.height == b.height {
                    for r in 0..<Int(a.height) { memcpy(b.data + r * b.rowBytes, a.data + r * a.rowBytes, place.width) }
                } else if plane == 0 {
                    vImageScale_Planar8(&a, &b, nil, vImage_Flags(kvImageNoFlags))
                } else {
                    vImageScale_CbCr8(&a, &b, nil, vImage_Flags(kvImageNoFlags))
                }
            }
        }

        private func white(_ out: CVPixelBuffer, _ place: Place) {
            for plane in 0..<2 {
                guard let b = part(out, plane, place) else { return }
                for r in 0..<Int(b.height) { memset(b.data + r * b.rowBytes, plane == 0 ? 255 : 128, place.width) }
            }
        }

        func compose(big: CVPixelBuffer, small: CVPixelBuffer?) -> CVPixelBuffer? {
            guard let out = buffer(), CVPixelBufferLockBaseAddress(out, []) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(out, []) }
            draw(big, out, Place(x: 0, y: 0, width: Int(DualCamera.size.width), height: Int(DualCamera.size.height)))
            if let small = small {
                let p = Self.small, e = Self.edge
                white(out, Place(x: p.x - e, y: p.y - e, width: p.width + 2 * e, height: p.height + 2 * e))
                draw(small, out, p)
            }
            return out
        }
    }
}
