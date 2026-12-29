import AVFoundation
import CoreImage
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

    /// Puts two pictures into one.
    final class Composer {
        private let context = CIContext(options: [.cacheIntermediates: false])
        private var pool: CVPixelBufferPool?
        static let margin: CGFloat = 24
        static let smallWidth: CGFloat = 200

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

        /// [picture] made to cover [frame] (what doesn't fit is cut off evenly).
        private func fill(_ picture: CVPixelBuffer, _ frame: CGRect) -> CIImage {
            let image = CIImage(cvPixelBuffer: picture)
            let k = max(frame.width / image.extent.width, frame.height / image.extent.height)
            let sized = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
            let moved = sized.transformed(by: CGAffineTransform(translationX: frame.midX - sized.extent.midX, y: frame.midY - sized.extent.midY))
            return moved.cropped(to: frame)
        }

        func compose(big: CVPixelBuffer, small: CVPixelBuffer?) -> CVPixelBuffer? {
            guard let out = buffer() else { return nil }
            let all = CGRect(origin: .zero, size: DualCamera.size)
            var image = fill(big, all)
            if let small = small {
                // Top right, with a thin white edge (Core Image counts from the bottom)
                let w = Self.smallWidth, h = w * DualCamera.size.height / DualCamera.size.width
                let place = CGRect(x: all.maxX - w - Self.margin, y: all.maxY - h - Self.margin, width: w, height: h)
                image = CIImage(color: .white).cropped(to: place.insetBy(dx: -3, dy: -3)).composited(over: image)
                image = fill(small, place).composited(over: image)
            }
            context.render(image, to: out, bounds: all, colorSpace: CGColorSpaceCreateDeviceRGB())
            return out
        }
    }
}
