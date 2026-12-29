import SwiftUI
import WebRTC

/// How tall the stream's box is above the channels: at first at most 40 % of the screen, so the channels and the chat
/// stay in view; then as the handle was dragged, never taller than the picture needs.
enum WatchHeight {
    static let least: CGFloat = 96

    /// The handle is so far above the smallest height that the stream is meant to go out of the way.
    static func pastTop(_ height: CGFloat) -> Bool { height < least - 50 }

    static func most(width: CGFloat, aspect: CGFloat, screen: CGFloat) -> CGFloat {
        let natural = width / max(0.1, aspect)
        return max(least, min(natural, screen * 0.75))
    }

    /// [chosen]: the height from the last drag (0: never dragged).
    static func shown(chosen: CGFloat, width: CGFloat, aspect: CGFloat, screen: CGFloat) -> CGFloat {
        let highest = most(width: width, aspect: aspect, screen: screen)
        let wanted = chosen > 0 ? chosen : min(width / max(0.1, aspect), screen * 0.4)
        return min(max(wanted, least), highest)
    }
}

/// A stream inside the app, above the channels: its sound, the floating window, full screen and close, and a handle
/// under it that sets the height (remembered).
struct WatchCard: View {
    @ObservedObject var streams: StreamEngine
    let title: String
    let onFullScreen: () -> Void
    /// The handle was pulled up past the top: the stream becomes a small picture over the app.
    var onSmall: () -> Void = {}
    /// False while the full screen shows the stream (one place at a time draws it).
    let drawing: Bool

    @AppStorage("watchHeight") private var chosen = 0.0
    @StateObject private var floating = FloatingPicture()
    @State private var width: CGFloat = UIScreen.main.bounds.width - 54
    @State private var dragFrom: CGFloat?
    @State private var pastTop = false

    private var screen: CGFloat { UIScreen.main.bounds.height }
    @Environment(\.verticalSizeClass) private var tall
    /// Held sideways there is less height: the picture takes what it can get of it.
    private var highest: CGFloat { WatchHeight.most(width: width, aspect: streams.videoAspect, screen: tall == .compact ? screen * 0.6 : screen) }
    private var height: CGFloat {
        if tall == .compact { return chosen > 0 ? min(max(CGFloat(chosen), WatchHeight.least), highest) : highest }
        return WatchHeight.shown(chosen: CGFloat(chosen), width: width, aspect: streams.videoAspect, screen: screen)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Color.black
                if drawing { StreamPicture(streams: streams, floating: floating, zoomable: false).allowsHitTesting(false) }
            }
            .frame(height: height)
            .opacity(pastTop ? 0.5 : 1)      // letting go here makes it small
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .background(GeometryReader { g in
                Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { width = $0 }
            })
            .onTapGesture(count: 2, perform: onFullScreen)
            handle
            HStack(spacing: 4) {
                Circle().fill(Ts.red).frame(width: 8, height: 8)
                Text(title).font(.ts(14, weight: .semibold)).foregroundColor(Ts.title).lineLimit(1)
                Spacer(minLength: 4)
                button(streams.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", streams.soundOn ? "Stream sound off" : "Stream sound on") {
                    streams.setSound(!streams.soundOn)
                }
                if FloatingPicture.supported { button("pip.enter", "Small window") { floating.start() } }
                button("arrow.up.left.and.arrow.down.right", "Full screen", onFullScreen)
                button("xmark", "Stop watching") { streams.stopWatching() }
            }
            StreamVolume(streams: streams)
        }
        .padding(12)
        .tsCard(Ts.accent.opacity(0.12), border: Ts.accent.opacity(0.8))
    }

    private var handle: some View {
        Capsule().fill(Ts.muted).frame(width: 40, height: 4)
            .frame(maxWidth: .infinity).frame(height: 18)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { d in
                    let from = dragFrom ?? height
                    dragFrom = from
                    pastTop = WatchHeight.pastTop(from + d.translation.height)
                    chosen = Double(min(max(from + d.translation.height, WatchHeight.least), highest))
                }
                .onEnded { _ in
                    // Made small: the box comes back as tall as it was before the drag
                    if pastTop { pastTop = false; if let was = dragFrom { chosen = Double(was) }; onSmall() }
                    dragFrom = nil
                })
            .accessibilityLabel(tr("Drag to change the stream's size"))
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.ts(16, weight: .semibold)).foregroundColor(Ts.text).frame(width: 38, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr(label))
    }
}

/// Where the small picture is: anywhere on the screen, but always wholly on it.
enum SmallPlace {
    static func size(aspect: CGFloat) -> CGSize {
        aspect >= 1 ? CGSize(width: 168, height: 168 / aspect) : CGSize(width: 150 * max(0.4, aspect), height: 150)
    }

    /// [p] (the picture's middle) moved so that the picture stays inside [area].
    static func inside(_ p: CGPoint, _ size: CGSize, _ area: CGSize) -> CGPoint {
        let gap: CGFloat = 8
        func fit(_ v: CGFloat, _ s: CGFloat, _ whole: CGFloat) -> CGFloat { max(s / 2 + gap, min(whole - s / 2 - gap, v)) }
        return CGPoint(x: fit(p.x, size.width, area.width), y: fit(p.y, size.height, area.height))
    }
}

/// The stream as a small picture over the app: drag it anywhere; a tap brings its box back.
struct SmallWatch: View {
    @ObservedObject var streams: StreamEngine
    let onBack: () -> Void
    @StateObject private var floating = FloatingPicture()
    @State private var place: CGPoint?
    @GestureState private var moved = CGSize.zero

    var body: some View {
        GeometryReader { g in
            let size = SmallPlace.size(aspect: streams.videoAspect)
            let from = place ?? CGPoint(x: g.size.width, y: g.size.height * 0.3)
            StreamPicture(streams: streams, floating: floating, zoomable: false).allowsHitTesting(false)
                .frame(width: size.width, height: size.height)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Ts.accent, lineWidth: 1))
                .shadow(radius: 6)
                .contentShape(Rectangle())
                .onTapGesture(perform: onBack)
                .gesture(DragGesture(coordinateSpace: .global)
                    .updating($moved) { v, state, _ in state = v.translation }
                    .onEnded { v in place = SmallPlace.inside(CGPoint(x: from.x + v.translation.width, y: from.y + v.translation.height), size, g.size) })
                .accessibilityLabel(tr("Small stream: tap to make it bigger, drag to move it"))
                .accessibilityAddTraits(.isButton)
                .position(SmallPlace.inside(CGPoint(x: from.x + moved.width, y: from.y + moved.height), size, g.size))
        }
        .environment(\.layoutDirection, .leftToRight)   // the finger's way is the same in every language
    }
}

/// How loud the stream is (at the left end while its sound is off; moving it turns it on).
struct StreamVolume: View {
    @ObservedObject var streams: StreamEngine

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.ts(13)).foregroundColor(Ts.muted)
            Slider(value: Binding(get: { Double(streams.soundOn ? streams.watchVolume : 0) }, set: { streams.setWatchVolume(Float($0)) }), in: 0...1)
                .tint(Ts.accent)
                .accessibilityLabel(tr("Stream volume"))
            Image(systemName: "speaker.wave.3.fill").font(.ts(13)).foregroundColor(Ts.muted)
        }
    }
}

/// The stream over the whole screen: pinch or double-tap to zoom in, drag to move about; a tap hides the buttons.
/// It has its own microphone and talk buttons, as it covers the app's.
struct WatchView: View {
    @EnvironmentObject var session: Session
    @ObservedObject var streams: StreamEngine
    var onSmaller: () -> Void = {}
    @StateObject private var floating = FloatingPicture()
    @State private var buttons = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            StreamPicture(streams: streams, floating: floating, zoomable: true) { buttons.toggle() }.ignoresSafeArea()
            if buttons {
                VStack {
                    HStack(spacing: 10) {
                        chip("arrow.down.right.and.arrow.up.left", "Smaller", onSmaller)
                        Spacer()
                        if FloatingPicture.supported { chip("pip.enter", "Small window") { floating.start() } }
                        chip(streams.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", streams.soundOn ? "Stream sound off" : "Stream sound on") {
                            streams.setSound(!streams.soundOn)
                        }
                        chip("xmark", "Stop watching") { streams.stopWatching() }
                    }
                    Spacer()
                    StreamVolume(streams: streams).padding(10).background(Color.black.opacity(0.6)).cornerRadius(10).frame(maxWidth: 420)
                    HStack(spacing: 24) {
                        Button(action: { session.setInputMuted(!session.inputMuted) }) {
                            RoundButton(icon: session.inputMuted ? "mic.slash.fill" : "mic.fill", label: "Microphone",
                                        fill: session.inputMuted ? Ts.redButton : Ts.button, tint: session.inputMuted ? .white : Ts.text)
                        }
                        if session.canWhisper { WhisperButton() }
                        TalkButton()
                    }
                }
                .padding()
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { ScreenTurn.show(aspect: streams.videoAspect) }
        .onDisappear { ScreenTurn.back() }
    }

    private func chip(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.ts(17, weight: .semibold)).foregroundColor(.white)
                .frame(width: 44, height: 44).background(Color.black.opacity(0.6)).cornerRadius(10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr(label))
    }
}

/// The stream's picture with what it says about itself, also fed to the floating window.
struct StreamPicture: View {
    @ObservedObject var streams: StreamEngine
    let floating: FloatingPicture
    let zoomable: Bool
    var onTap: () -> Void = {}
    @State private var floatingTrack: RTCVideoTrack?

    var body: some View {
        ZStack {
            // Behind the picture: it has to be on screen for iOS to lift it out
            if FloatingPicture.supported { FloatingLayerView(picture: floating) }
            if zoomable {
                ZoomableVideoView(track: streams.videoTrack, onTap: onTap)
            } else {
                VideoView(track: streams.videoTrack) { size in
                    if size.width > 0, size.height > 0 { streams.videoAspect = size.width / size.height }
                }
            }
            if !streams.status.isEmpty {
                Text(tr(streams.status)).foregroundColor(.white).padding(10).background(Color.black.opacity(0.6)).cornerRadius(8)
                    .allowsHitTesting(false)
            }
        }
        .onAppear(perform: attach)
        .onChange(of: streams.videoTrack) { _ in attach() }
        .onDisappear { floatingTrack?.remove(floating); floatingTrack = nil; floating.stop() }
    }

    /// The floating picture gets the same pictures as the screen.
    private func attach() {
        guard FloatingPicture.supported, floatingTrack !== streams.videoTrack else { return }
        floatingTrack?.remove(floating)
        floatingTrack = streams.videoTrack
        floatingTrack?.add(floating)
    }
}

/// A stream's picture that can be pinched larger and dragged about.
struct ZoomableVideoView: UIViewRepresentable {
    let track: RTCVideoTrack?
    var onTap: () -> Void = {}

    final class Coordinator { var track: RTCVideoTrack? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ZoomScroll {
        let video = RTCMTLVideoView(frame: .zero)
        video.videoContentMode = .scaleAspectFit
        return ZoomScroll(video)
    }

    func updateUIView(_ view: ZoomScroll, context: Context) {
        view.onTap = onTap
        guard context.coordinator.track !== track, let video = view.content as? RTCMTLVideoView else { return }
        context.coordinator.track?.remove(video)
        track?.add(video)
        context.coordinator.track = track
    }

    static func dismantleUIView(_ view: ZoomScroll, coordinator: Coordinator) {
        if let video = view.content as? RTCMTLVideoView { coordinator.track?.remove(video) }
        coordinator.track = nil
    }
}

/// Something that can be pinched larger, double-tapped and dragged about.
final class ZoomScroll: UIScrollView, UIScrollViewDelegate {
    static let doubleTapZoom: CGFloat = 2.5
    let content: UIView
    var onTap: (() -> Void)?
    private var laidOut = CGSize.zero

    init(_ content: UIView, frame: CGRect = .zero) {
        self.content = content
        super.init(frame: frame)
        backgroundColor = .black
        minimumZoomScale = 1
        maximumZoomScale = 5
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        delegate = self
        addSubview(content)
        let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice(_:)))
        twice.numberOfTapsRequired = 2
        let once = UITapGestureRecognizer(target: self, action: #selector(tappedOnce))
        once.require(toFail: twice)
        addGestureRecognizer(twice)
        addGestureRecognizer(once)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// A new size (the phone was turned) starts again with the whole picture.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOut, bounds.width > 0, bounds.height > 0 else { return }
        laidOut = bounds.size
        zoomScale = 1
        content.frame = CGRect(origin: .zero, size: laidOut)
        contentSize = laidOut
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    /// In to the place [p] (in the picture's own coordinates), or back to the whole picture.
    func toggleZoom(at p: CGPoint, animated: Bool = true) {
        if zoomScale > 1.01 { setZoomScale(1, animated: animated); return }
        let size = CGSize(width: bounds.width / Self.doubleTapZoom, height: bounds.height / Self.doubleTapZoom)
        zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: animated)
    }

    @objc private func tappedTwice(_ g: UITapGestureRecognizer) { toggleZoom(at: g.location(in: content)) }
    @objc private func tappedOnce() { onTap?() }
}
