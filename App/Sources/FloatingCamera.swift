import SwiftUI
import AVKit
import AVFoundation
import WebRTC

/// Keeps your shared camera going while you use other apps: iOS lets a calling app do so as long as its picture is in a
/// small floating window (iOS 18 and later; some iPads from iOS 16). The window opens by itself when you leave the app.
/// Where iOS doesn't allow it, or when you close the window, the stream is paused instead (`CameraWatch`).
final class FloatingCamera: NSObject, RTCVideoRenderer, AVPictureInPictureControllerDelegate {
    /// Asks for the camera to stay on in other apps; false: this iPhone doesn't allow it.
    @discardableResult
    static func allow(_ session: AVCaptureSession) -> Bool {
        guard #available(iOS 16.0, *), session.isMultitaskingCameraAccessSupported else { return false }
        session.isMultitaskingCameraAccessEnabled = true
        return true
    }

    /// Whether this iPhone allows it at all.
    static let supported: Bool = {
        guard #available(iOS 16.0, *) else { return false }
        return AVPictureInPictureController.isPictureInPictureSupported() && AVCaptureSession().isMultitaskingCameraAccessSupported
    }()

    /// The window's content: the pictures as viewers get them, turned upright.
    final class PictureView: UIView {
        let picture: AVSampleBufferDisplayLayer
        var turn = RTCVideoRotation._0 { didSet { if turn != oldValue { setNeedsLayout() } } }

        init(_ picture: AVSampleBufferDisplayLayer, frame: CGRect) {
            self.picture = picture
            super.init(frame: frame)
            backgroundColor = .black
            picture.videoGravity = .resizeAspect
            layer.addSublayer(picture)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.setAffineTransform(.identity)
            picture.bounds = CGRect(origin: .zero, size: Self.size(bounds.size, turn))
            picture.position = CGPoint(x: bounds.midX, y: bounds.midY)
            picture.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(turn.rawValue) * .pi / 180))
            CATransaction.commit()
        }

        /// The layer's own size, so that it fills [size] once it is turned.
        static func size(_ size: CGSize, _ turn: RTCVideoRotation) -> CGSize {
            turn == ._90 || turn == ._270 ? CGSize(width: size.height, height: size.width) : size
        }
    }

    private let picture = AVSampleBufferDisplayLayer()
    private var view: PictureView?
    private var controller: AVPictureInPictureController?
    private let lock = NSLock()
    private var _open = false
    private var _shown = 0
    /// Pictures shown in the window (for the tests).
    var shown: Int { lock.lock(); defer { lock.unlock() }; return _shown }

    /// Whether the window is open (or opening): only then pictures are drawn for it.
    var open: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _open }
        set { lock.lock(); _open = newValue; lock.unlock() }
    }

    /// Gets the window ready; it opens out of [source], the place of the camera's picture in the app.
    func attach(to source: UIView) {
        guard Self.supported, controller == nil else { return }
        let content = AVPictureInPictureVideoCallViewController()
        content.preferredContentSize = CGSize(width: 720, height: 1280)
        let view = PictureView(picture, frame: content.view.bounds)
        self.view = view
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.view.addSubview(view)
        let c = AVPictureInPictureController(contentSource: .init(activeVideoCallSourceView: source, contentViewController: content))
        c.canStartPictureInPictureAutomaticallyFromInline = true
        c.delegate = self
        controller = c
    }

    func close() {
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
        controller = nil
        open = false
    }

    // MARK: Pictures

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard open, let frame = frame, let pixels = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
              let sample = FloatingPicture.sampleBuffer(from: pixels) else { return }
        let turn = frame.rotation
        DispatchQueue.main.async { self.view?.turn = turn }
        if picture.status == .failed { picture.flush() }
        picture.enqueue(sample)
        lock.lock(); _shown += 1; lock.unlock()
    }

    // MARK: Window events

    func pictureInPictureControllerWillStartPictureInPicture(_ c: AVPictureInPictureController) { open = true }
    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) { DebugLog.shared.add("Floating camera on") }
    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        open = false
        DebugLog.shared.add("Floating camera off")
    }
    func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        open = false
        DebugLog.shared.add("Floating camera failed to start")
    }
    func pictureInPictureController(_ c: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) { done(true) }
}

/// Sits behind the camera's preview: the place the floating window opens out of.
struct FloatingCameraSource: UIViewRepresentable {
    let track: RTCVideoTrack?

    final class Holder {
        let camera = FloatingCamera()
        var track: RTCVideoTrack?
        func use(_ new: RTCVideoTrack?) {
            guard new !== track else { return }
            track?.remove(camera)
            track = new
            new?.add(camera)
        }
    }

    func makeCoordinator() -> Holder { Holder() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        context.coordinator.camera.attach(to: v)
        return v
    }

    func updateUIView(_ v: UIView, context: Context) { context.coordinator.use(track) }

    static func dismantleUIView(_ v: UIView, coordinator: Holder) {
        coordinator.use(nil)
        coordinator.camera.close()
    }
}
