import SwiftUI
import AVFoundation

/// Pure parts of the camera controls (kept apart so they can be tested without a camera).
enum CameraControls {
    struct Lens: Equatable {
        let type: AVCaptureDevice.DeviceType
        let label: String
    }

    /// The lenses to offer from the device types a side of the phone has: ultra wide, wide, telephoto. One lens: none to choose.
    static func lenses(in types: [AVCaptureDevice.DeviceType]) -> [Lens] {
        var out = [Lens]()
        if types.contains(.builtInUltraWideCamera) { out.append(Lens(type: .builtInUltraWideCamera, label: "0.5×")) }
        if types.contains(.builtInWideAngleCamera) { out.append(Lens(type: .builtInWideAngleCamera, label: "1×")) }
        if types.contains(.builtInTelephotoCamera) { out.append(Lens(type: .builtInTelephotoCamera, label: "Tele")) }
        return out.count > 1 ? out : []
    }

    /// Every camera there is with one lens. (WebRTC's own list has only the main one of each side.)
    static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    /// A form a camera can give its pictures in. An iPhone has dozens, several of every size.
    struct Form {
        var width = 0, height = 0
        var fps = 30.0
        var plain = true        // 8 bits a colour, which is what streams have

        init(width: Int, height: Int, fps: Double, plain: Bool = true) { self.width = width; self.height = height; self.fps = fps; self.plain = plain }

        init(_ f: AVCaptureDevice.Format) {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let kind = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            self.init(width: Int(d.width), height: Int(d.height), fps: f.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 30,
                      plain: kind == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || kind == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        }

        /// How badly it fits (the smallest is taken): the size chosen first (Source: the largest up to 4K, not the photo sizes),
        /// then as many pictures a second as chosen, then the wide shape, then nothing more than needed.
        func cost(_ o: ShareOptions) -> Double {
            let size = Double(abs(height - (o.height == 0 ? 2160 : o.height))) * 1000
            let slow = max(0, Double(o.fps) - fps) * 10
            let shape = width * 9 == height * 16 ? 0.0 : 100
            return size + slow + (plain ? 0 : 200) + shape + max(0, fps - Double(o.fps)) * 0.01
        }
    }

    /// Zoom stops at 10× however much the camera could (past that the picture is mush).
    static func maxZoom(_ available: CGFloat) -> Double { max(1, min(10, Double(available))) }

    static func clampZoom(_ z: Double, max limit: Double) -> Double { min(max(1, z), max(1, limit)) }
}

/// A small live picture of the camera being shared; a tap focuses there.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession?
    let onTap: (CGPoint) -> Void
    /// A pinch: how much larger than when it started, and whether it just started.
    var onPinch: (CGFloat, Bool) -> Void = { _, _ in }
    var onDoubleTap: () -> Void = {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var layer_: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onTap: ((CGPoint) -> Void)?
        var onPinch: ((CGFloat, Bool) -> Void)?
        var onDoubleTap: (() -> Void)?
        @objc func pinched(_ g: UIPinchGestureRecognizer) { onPinch?(g.scale, g.state == .began) }
        @objc func tappedTwice() { onDoubleTap?() }

        /// A ring where the finger was, for a moment.
        func ring(at p: CGPoint) {
            let r = CAShapeLayer()
            r.path = UIBezierPath(ovalIn: CGRect(x: p.x - 28, y: p.y - 28, width: 56, height: 56)).cgPath
            r.fillColor = nil
            r.strokeColor = UIColor.systemYellow.cgColor
            r.lineWidth = 2
            r.opacity = 0
            layer.addSublayer(r)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1; fade.toValue = 0; fade.duration = 1.2
            r.add(fade, forKey: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { r.removeFromSuperlayer() }
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            // The preview layer knows the real mapping (rotation, mirroring, cropping)
            let p = layer_.captureDevicePointConverted(fromLayerPoint: g.location(in: self))
            ring(at: g.location(in: self))
            onTap?(p)
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.layer_.videoGravity = .resizeAspect
        v.backgroundColor = .black
        v.layer.cornerRadius = 12
        v.clipsToBounds = true
        let twice = UITapGestureRecognizer(target: v, action: #selector(PreviewView.tappedTwice))
        twice.numberOfTapsRequired = 2
        let once = UITapGestureRecognizer(target: v, action: #selector(PreviewView.tapped(_:)))
        once.require(toFail: twice)
        v.addGestureRecognizer(twice)
        v.addGestureRecognizer(once)
        v.addGestureRecognizer(UIPinchGestureRecognizer(target: v, action: #selector(PreviewView.pinched(_:))))
        return v
    }

    func updateUIView(_ v: PreviewView, context: Context) {
        v.onTap = onTap
        v.onPinch = onPinch
        v.onDoubleTap = onDoubleTap
        if v.layer_.session !== session { v.layer_.session = session }
        if let c = v.layer_.connection, c.isVideoOrientationSupported { c.videoOrientation = .portrait }
    }
}

/// The controls under the share bar while the camera is shared.
struct CameraBar: View {
    @ObservedObject var streams: StreamEngine
    @State private var big = false
    @State private var pinchFrom = 1.0
    var flip = false      // with a button for the other camera (when the buttons' own row has none)

    var body: some View {
        VStack(spacing: 10) {
            Group {
                if streams.dualCamera {
                    VideoView(track: streams.ownTrack).clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    CameraPreview(session: streams.cameraSession, onTap: { streams.focus(at: $0) }, onPinch: { scale, began in
                        if began { pinchFrom = streams.zoom }
                        streams.setZoom(pinchFrom * Double(scale))
                    }, onDoubleTap: { streams.setZoom(1) })
                }
            }
            .frame(height: big ? min(460, UIScreen.main.bounds.height * 0.5) : 200)
            .background(FloatingCameraSource(track: streams.ownTrack))
            .overlay(alignment: .topTrailing) {
                Button(action: { big.toggle() }) {
                    Image(systemName: big ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.ts(14, weight: .semibold)).foregroundColor(.white).frame(width: 40, height: 40)
                        .background(Color.black.opacity(0.5)).cornerRadius(10)
                }
                .buttonStyle(.plain).padding(6)
                .accessibilityLabel(tr(big ? "Make the preview small" : "Make the preview bigger"))
            }
            HStack(spacing: 10) {
                if streams.torchAvailable {
                    chip(streams.torchOn ? "flashlight.on.fill" : "flashlight.off.fill", streams.torchOn ? "Flashlight on" : "Flashlight", on: streams.torchOn) {
                        streams.setTorch(!streams.torchOn)
                    }
                }
                if streams.cameraFront {
                    chip(streams.ringLight ? "sun.max.fill" : "sun.max", "Ring light", on: streams.ringLight) { streams.ringLight.toggle() }
                }
                if !streams.dualCamera {
                    chip(streams.focusLocked ? "lock.fill" : "scope", streams.focusLocked ? "Focus locked" : "Auto focus", on: streams.focusLocked) {
                        streams.setFocusLocked(!streams.focusLocked)
                    }
                    chip(streams.turnLocked ? "lock.rotation" : "arrow.triangle.2.circlepath", streams.turnLocked ? "Turn locked" : "Turn follows the phone", on: streams.turnLocked) {
                        streams.setTurnLocked(!streams.turnLocked)
                    }
                }
                if flip { chip("arrow.triangle.2.circlepath.camera", streams.dualCamera ? "Swap the cameras" : "Switch camera", on: false) { streams.flipCamera() } }
                Spacer(minLength: 0)
            }
            if streams.lenses.count > 1 {
                HStack(spacing: 10) {
                    ForEach(Array(streams.lenses.enumerated()), id: \.offset) { i, lens in
                        Button(action: { streams.selectLens(i) }) {
                            Text(lens.label).font(.ts(14, weight: .bold))
                                .foregroundColor(i == streams.lensIndex ? .white : Ts.text)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 10).fill(i == streams.lensIndex ? Ts.share : Ts.button))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
            if streams.zoomMax > 1.01 {
                HStack(spacing: 10) {
                    Image(systemName: "minus.magnifyingglass").foregroundColor(Ts.muted)
                    Slider(value: Binding(get: { streams.zoom }, set: { streams.setZoom($0) }), in: 1...streams.zoomMax).tint(Ts.accent)
                    Image(systemName: "plus.magnifyingglass").foregroundColor(Ts.muted)
                    Text(String(format: "%.1f×", streams.zoom)).font(.ts(13, weight: .bold)).foregroundColor(Ts.title).frame(width: 44)
                }
            }
            if !streams.dualCamera { Text(tr("Tap the picture to focus there, pinch it to zoom.")).font(.ts(12)).foregroundColor(Ts.muted) }
        }
        .padding(12)
        .tsCard()
    }

    private func chip(_ icon: String, _ text: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(tr(text)).font(.ts(14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundColor(on ? .white : Ts.text)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Ts.share : Ts.button))
        }
        .buttonStyle(.plain)
    }
}

/// The ring light: a white frame over the edges of the screen (touches go through it).
struct RingLight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 44, style: .continuous).strokeBorder(Color.white, lineWidth: 34)
            .background(Rectangle().strokeBorder(Color.white, lineWidth: 20))
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
