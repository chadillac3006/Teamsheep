import Foundation
import SwiftUI
import TSProto
import WebRTC
import AVFoundation

/// Watching someone's screen or camera share and sharing our own (TeamSpeak 6 streams over WebRTC).
/// All state changes happen on the main queue; WebRTC's callbacks are moved there.
final class StreamEngine: NSObject, ObservableObject, RTCPeerConnectionDelegate {
    @Published var watching = 0 { didSet { keepAwake() } }           // client id being watched (0 = none)
    @Published var status = "" { didSet { if !status.isEmpty, status != oldValue { DebugLog.shared.add("Stream: \(status)") } } }
    @Published var videoTrack: RTCVideoTrack?
    @Published var videoAspect: CGFloat = 16 / 9     // width / height of the picture being watched
    @Published var soundOn = false
    @Published var sharing = false { didSet { keepAwake() } }         // a share is being set up or is running
    @Published var shareLive = false        // the server has our stream going
    @Published var viewerCount = 0
    @Published var shareNote: String? { didSet { if let n = shareNote { if n != oldValue { DebugLog.shared.add("Share: \(n)") }; noteGoes(n) } } }
    /// What is said about a share that is over goes by itself after a while.
    private func noteGoes(_ note: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self = self, self.shareNote == note, !self.sharing { self.shareNote = nil }
        }
    }

    /// The screen doesn't lock while a stream is on.
    var keepAwakeAlways = false { didSet { keepAwake() } }
    private func keepAwake() { UIApplication.shared.isIdleTimerDisabled = watching != 0 || sharing || keepAwakeAlways }

    /// Sends a command to the server.
    var send: ((String) -> Void)?

    static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        // WebRTC's own audio unit stays off: it would fight our microphone and speaker code for the audio session
        // (a watched stream's sound is played by our own: `speaker`)
        let audio = RTCAudioSession.sharedInstance()
        audio.useManualAudio = true
        audio.isAudioEnabled = false
        return RTCPeerConnectionFactory(encoderFactory: ShareEncoders(), decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    /// Watching: its own factory, whose sound card is the app's own audio engine.
    static let speaker = StreamSpeaker()
    static let watchFactory: RTCPeerConnectionFactory = {
        _ = factory   // SSL and the audio session settings first
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory(),
                                        audioDevice: speaker)
    }()

    /// The phone's sound for screen shares: its own factory, whose sound card is fed by the broadcast extension.
    /// Shares without sound keep the plain factory above.
    static let audioDevice = AppAudioDevice()
    static let shareFactory: RTCPeerConnectionFactory = {
        _ = factory   // SSL and the audio session settings first
        return RTCPeerConnectionFactory(encoderFactory: ShareEncoders(), decoderFactory: RTCDefaultVideoDecoderFactory(),
                                        audioDevice: audioDevice)
    }()

    /// The factory this share's pieces come from, and its sound (nil: no sound line carries anything).
    private var shareFactory = StreamEngine.factory
    private var shareSound: RTCAudioTrack?
    var sharesSound: Bool { shareSound != nil }
    var watchAudioTrack: RTCAudioTrack? { watch?.audio }

    /// How many bytes of sound have been sent to the viewers so far (for the tests and the share's own check).
    func soundBytesSent(_ done: @escaping (Int) -> Void) {
        let pcs = viewers.values.map { $0.pc }
        guard !pcs.isEmpty else { return done(0) }
        var total = 0, left = pcs.count
        for pc in pcs {
            pc.statistics { report in
                for stat in report.statistics.values where stat.type == "outbound-rtp" && (stat.values["kind"] as? String) == "audio" {
                    total += (stat.values["bytesSent"] as? NSNumber)?.intValue ?? 0
                }
                DispatchQueue.main.async {
                    left -= 1
                    if left == 0 { done(total) }
                }
            }
        }
    }

    private final class Watch {
        let streamerId: Int
        var streamId: String?
        var pc: RTCPeerConnection?
        var paused = false
        var pending = [RTCIceCandidate]()
        var original = [String: String]()
        var audio: RTCAudioTrack?
        var seen = false            // a picture has come
        var waited = 0              // seconds connected without one
        var useless = 0             // seconds in which packets came that make no picture
        var tries = 0               // how often it was started over because of that
        var notH264 = false         // the phone can't show H.264 just now: another codec first
        lazy var first = FirstPicture { [weak self] in self?.onSeen?() }
        var onSeen: (() -> Void)?
        init(streamerId: Int, streamId: String?) { self.streamerId = streamerId; self.streamId = streamId }
    }

    /// Tells when a track's first picture is there to be shown.
    private final class FirstPicture: NSObject, RTCVideoRenderer {
        private let lock = NSLock()
        private var told = false
        private let tell: () -> Void
        init(_ tell: @escaping () -> Void) { self.tell = tell }
        func setSize(_ size: CGSize) {}
        func renderFrame(_ frame: RTCVideoFrame?) {
            guard frame != nil, StreamEngine.debugBlind == 0 else { return }
            lock.lock(); let first = !told; told = true; lock.unlock()
            if first { DispatchQueue.main.async(execute: tell) }
        }
    }

    private final class Viewer {
        let id: Int
        let pc: RTCPeerConnection
        var pending = [RTCIceCandidate]()
        var outgoing = [RTCIceCandidate]()
        var answered = false
        var offerSent = false
        var toldPaused = false    // what our last offer said
        var taken = -1, made = -1   // pictures that went into the encoder and came out of it, at the last look
        var stuck = 0               // looks in a row at which none had come out
        var seconds = 0             // since it is connected
        var software = false        // the phone's encoder gave nothing: this viewer gets a stream made without it
        var original = [String: String]()
        init(id: Int, pc: RTCPeerConnection) { self.id = id; self.pc = pc }
    }

    /// The last session descriptions we sent (for the tests to look at).
    private(set) var debugOffer: String?
    private(set) var debugAnswer: String?

    private var watch: Watch?
    private var shareId: String?
    private var sharePending = false
    private var viewers = [Int: Viewer]()
    private var shareSource: RTCVideoSource?
    private var shareCapturer: RTCVideoCapturer?
    private var shareTrack: RTCVideoTrack?
    private let receiver = FrameReceiver()
    private var feed: ScreenFeed?
    private var shareName = "Screen"
    private var shareKind: Streams.Kind = .screen
    private var cameraCapturer: RTCCameraVideoCapturer?
    @Published var options = ShareOptions.load() { didSet { options.save() } }
    @Published var cameraOn = false
    @Published var cameraFront = true
    // Camera controls (the share's own camera; nothing here when no camera is shared)
    @Published var torchOn = false
    @Published var torchAvailable = false
    @Published var zoom: Double = 1
    @Published var zoomMax: Double = 1
    @Published var lenses: [CameraControls.Lens] = []
    @Published var lensIndex = 0
    @Published var focusLocked = false
    private var cameraDevice: AVCaptureDevice?
    private var cameraTurn: TurnLock?     // the capturer holds it weakly
    @Published private(set) var turnLocked = false

    /// A bright white frame round the screen lights your face for the front camera (the back one has the flashlight).
    @Published var ringLight = false {
        didSet {
            guard ringLight != oldValue else { return }
            if ringLight { brightnessBefore = UIScreen.main.brightness; UIScreen.main.brightness = 1 }
            else if let b = brightnessBefore { UIScreen.main.brightness = b; brightnessBefore = nil }
        }
    }
    private var brightnessBefore: CGFloat?

    /// Keeps the picture the way up it is now, however the phone is turned (or lets it follow the phone again).
    func setTurnLocked(_ on: Bool) {
        guard let turn = cameraTurn else { return }
        turn.lock(on)
        turnLocked = on
    }
    var cameraSession: AVCaptureSession? { cameraCapturer?.captureSession }
    private var shareBitrateKbps: Int { options.bitrateKbps }
    private var sourceShortSide = 0
    private var counter = 0
    private func rc(_ what: String) -> String { counter += 1; return "stream-\(what)-\(counter)" }

    // MARK: Actions

    func watch(streamerId: Int, streamId: String?) {
        closeWatch(sendLeave: true)
        begin(Watch(streamerId: streamerId, streamId: streamId))
        watching = streamerId
        soundOn = true
        status = "Requesting access…"
        onWantsSpeaker?(true)
        tellVolume()
        if let id = streamId { send?(Streams.join(streamId: id, streamerId: streamerId, returnCode: rc("join"))) }
        else { send?(Streams.requestInfo(clientId: streamerId, returnCode: rc("info"))) }
    }

    func stopWatching() { closeWatch(sendLeave: true) }

    private func begin(_ w: Watch) {
        watch = w
        w.onSeen = { [weak self, weak w] in
            guard let self = self, let w = w, self.watch === w, !w.seen else { return }
            w.seen = true
            self.status = self.watchStatus(w)
        }
        watchClock?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.watchTick() }
        RunLoop.main.add(t, forMode: .common)
        watchClock = t
    }
    private var watchClock: Timer?

    /// Connected and yet no picture: the figures go to the debug log, and after a while it is started over (the streamer
    /// begins with a whole picture then).
    private func watchTick() {
        guard let w = watch, let pc = w.pc, !w.seen, !w.paused, !pausedByCall, pc.connectionState == .connected else { return }
        w.waited += 1
        if w.waited == 4 || w.waited == 9 { figures(pc, "Stream") }
        guard w.tries < 3 else { return }
        pc.statistics { [weak self, weak w] report in
            func sum(_ key: String) -> Int {
                report.statistics.values.filter { $0.type == "inbound-rtp" && ($0.values["kind"] as? String) == "video" }
                    .compactMap { ($0.values[key] as? NSNumber)?.intValue }.reduce(0, +)
            }
            let packets = sum("packetsReceived"), frames = sum("framesReceived")
            DispatchQueue.main.async {
                guard let self = self, let w = w, self.watch === w, !w.seen else { return }
                if packets > 30, frames == 0 { w.useless += 1 } else { w.useless = 0 }
                // Plenty has been coming for seconds and not one whole picture: no use in waiting any longer
                if w.waited >= 10 || w.useless >= 4 { self.startOver(w, somethingCame: packets > 10) }
            }
        }
    }

    /// So many tries at watching see nothing (for the tests).
    static var debugBlind = 0

    private func startOver(_ old: Watch, somethingCame: Bool) {
        guard let id = old.streamId else { return }
        if StreamEngine.debugBlind > 0 { StreamEngine.debugBlind -= 1 }
        let w = Watch(streamerId: old.streamerId, streamId: id)
        w.tries = old.tries + 1
        w.notH264 = old.notH264 || somethingCame       // it came and couldn't be shown
        DebugLog.shared.add("Stream: no picture for \(old.waited) seconds: starting over" + (w.notH264 ? ", with another codec first" : ""))
        send?(Streams.leave(streamId: id, streamerId: old.streamerId, returnCode: rc("leave")))
        old.pc?.close()
        videoTrack = nil
        begin(w)
        status = "Connecting…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self = self, self.watch === w else { return }
            self.send?(Streams.join(streamId: id, streamerId: w.streamerId, returnCode: self.rc("join")))
        }
    }

    /// What a connection's video is doing, for the debug log: figures only.
    private func figures(_ pc: RTCPeerConnection, _ what: String) {
        pc.statistics { report in
            let all = report.statistics
            var out = [String]()
            for s in all.values where (s.values["kind"] as? String) == "video" && ["inbound-rtp", "outbound-rtp", "media-source"].contains(s.type) {
                let codec = (s.values["codecId"] as? String).flatMap { all[$0]?.values["mimeType"] as? String } ?? ""
                let named = ["packetsReceived", "packetsLost", "framesReceived", "framesDecoded", "keyFramesDecoded", "framesDropped", "decoderImplementation",
                             "frames", "framesEncoded", "keyFramesEncoded", "packetsSent", "encoderImplementation", "qualityLimitationReason", "frameWidth", "frameHeight",
                             "pliCount", "firCount", "nackCount"].compactMap { k in s.values[k].map { "\(k) \($0)" } }
                out.append("[\(s.type) \(codec) \(named.joined(separator: ", "))]")
            }
            for s in all.values where s.type == "candidate-pair" && (s.values["nominated"] as? NSNumber)?.boolValue == true {
                let rate = (s.values["availableOutgoingBitrate"] as? NSNumber).map { "\($0.intValue / 1000) kbit/s" } ?? "-", trip = s.values["currentRoundTripTime"].map { "\($0)" } ?? "-"
                out.append("[line \(rate), round trip \(trip) s]")
            }
            DebugLog.shared.add("\(what) figures: \(out.joined(separator: " "))")
        }
    }

    /// A stream is being watched (true) or not any more: its sound goes through the app's audio engine.
    var onWantsSpeaker: ((Bool) -> Void)?
    /// How loud it should be now, 0 to 1.
    var onVolume: ((Float) -> Void)?
    /// The watched stream's volume, 0 to 1.
    @Published private(set) var watchVolume: Float = 1

    func setSound(_ on: Bool) {
        soundOn = on
        watch?.audio?.isEnabled = on && !pausedByCall
        tellVolume()
    }

    /// Moving the slider also turns the sound on.
    func setWatchVolume(_ v: Float) {
        watchVolume = max(0, min(1, v))
        if soundOn { tellVolume() } else { setSound(true) }
    }

    private func tellVolume() { onVolume?(soundOn ? watchVolume : 0) }

    /// A phone call has the audio: the stream being watched is switched off (no picture decoded, no sound) and
    /// comes back when the call ends. The connection stays, so it resumes at once.
    @Published private(set) var pausedByCall = false

    func setPausedByCall(_ on: Bool) {
        guard on != pausedByCall else { return }
        pausedByCall = on
        guard let w = watch else { return }
        videoTrack?.isEnabled = !on
        w.audio?.isEnabled = soundOn && !on
        DebugLog.shared.add(on ? "Watching paused: a call has the audio" : "Watching resumed")
    }

    private func closeWatch(sendLeave: Bool) {
        guard let w = watch else { return }
        watch = nil
        watchClock?.invalidate(); watchClock = nil
        if sendLeave, let id = w.streamId { send?(Streams.leave(streamId: id, streamerId: w.streamerId, returnCode: rc("leave"))) }
        w.pc?.close()
        onWantsSpeaker?(false)
        soundOn = false
        watching = 0
        status = ""
        videoTrack = nil
    }

    private func endWatch(_ message: String) {
        guard let w = watch else { return }
        status = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.watch === w { self?.closeWatch(sendLeave: false) }
        }
    }

    // MARK: Sharing the screen

    /// Gets ready to share: listens for the broadcast extension; the stream is announced once its first picture arrives.
    /// [listen] false (tests): no socket; pictures come from `shareFrame`.
    /// [sound]: with the phone's sound (default: as the share options say, and only for a real share).
    func prepareShare(name: String, listen: Bool = true, sound: Bool? = nil) {
        guard !sharing else { return }
        shareName = name
        shareKind = .screen
        cameraOn = false
        sourceShortSide = 0
        let withSound = sound ?? (options.shareAudio && listen)
        shareFactory = withSound ? StreamEngine.shareFactory : StreamEngine.factory
        let source = shareFactory.videoSource(forScreenCast: true)
        let feed = ScreenFeed(source)
        self.feed = feed
        shareSource = source
        shareTrack = shareFactory.videoTrack(with: source, trackId: "share")
        if withSound {
            makeShareSound()
            receiver.onAudio = { samples, rate in StreamEngine.audioDevice.feed.push(samples, rate: rate) }
        }
        if listen {
            receiver.onConnected = { [weak self] in DispatchQueue.main.async { self?.shareNote = "Starting…" } }
            receiver.onFrame = { [weak self] picture in
                if feed.show(picture) { DispatchQueue.main.async { self?.firstPicture(feed) } }
            }
            receiver.onEnded = { [weak self] in DispatchQueue.main.async { self?.stopShare(note: "Sharing stopped") } }
            do { try receiver.start() } catch {
                endShare()
                shareNote = "The share couldn't start."
                DebugLog.shared.add("Couldn't get ready to share: \(error)")
                return
            }
        }
        sharing = true
        startClock()
        shareLive = false
        announced = false
        shareNote = listen ? "Now choose “Teamsheep Screen” and tap Start Broadcast" : nil
    }

    /// One picture of the screen into the stream (the tests' way in; else the broadcast's pictures go straight to the feed).
    func shareFrame(_ picture: CVPixelBuffer) {
        guard let feed = feed, feed.show(picture) else { return }
        DispatchQueue.main.async { self.firstPicture(feed) }
    }

    /// The stream is announced to the server once there is something to see.
    private func firstPicture(_ of: ScreenFeed) {
        guard feed === of, !announced else { return }
        announced = true
        sourceShortSide = of.shortSide
        announceShare()
    }

    /// How often the last picture was sent again because the screen stood still (for the tests).
    var picturesSentAgain: Int { feed?.sentAgain ?? 0 }

    // MARK: Looking after our share

    private var clock: Timer?
    private var ticks = 0

    private func startClock() {
        clock?.invalidate()
        ticks = 0
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    private func tick() {
        guard shareLive, !sharePaused else { return }
        feed?.again(after: 0.9)
        ticks += 1
        if ticks % 3 == 0 { viewers.values.forEach(look) }
        for v in viewers.values where v.pc.connectionState == .connected {
            v.seconds += 1
            if v.seconds == 5 || v.seconds == 20 { figures(v.pc, "Share") }
        }
    }

    /// The phone's H.264 encoder can stop giving anything (iOS may take it away while another app is in front): pictures go
    /// in and none come out. Then this viewer's stream goes on as VP8, which the app encodes itself.
    private func look(at v: Viewer) {
        guard v.answered, !v.software, v.pc.connectionState == .connected else { v.stuck = 0; return }
        v.pc.statistics { [weak self] report in
            var taken = 0, made = 0
            for s in report.statistics.values where (s.values["kind"] as? String) == "video" {
                if s.type == "media-source" { taken += (s.values["frames"] as? NSNumber)?.intValue ?? 0 }
                if s.type == "outbound-rtp" { made += (s.values["framesEncoded"] as? NSNumber)?.intValue ?? 0 }
            }
            DispatchQueue.main.async {
                guard let self = self, self.viewers[v.id] === v, !self.sharePaused else { return }
                v.stuck = v.taken >= 0 && taken > v.taken + 1 && made <= v.made ? v.stuck + 1 : 0
                v.taken = taken; v.made = made
                if v.stuck >= 2, v.answered, !v.software { self.goOnInSoftware(v) }
            }
        }
    }

    private var softwareFrom = false    // this share's later viewers get the software stream from the start

    private func goOnInSoftware(_ v: Viewer) {
        DebugLog.shared.add("The phone's video encoder gives nothing: the share goes on as VP8")
        v.software = true
        softwareFrom = true
        for t in v.pc.transceivers where t.mediaType == .video { try? t.setCodecPreferences(codecs(software: true)) }
        offerAgain(v)
    }

    /// The codecs we offer, the one we want first: H.264 (what the TeamSpeak app prefers), or VP8 when the phone's encoder
    /// doesn't work.
    private func codecs(software: Bool) -> [RTCRtpCodecCapability] {
        let order = software ? ["vp8", "h264", "vp9", "av1"] : ["h264", "vp8", "vp9", "av1"]
        let caps = shareFactory.rtpSenderCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
        return caps.enumerated().sorted { a, b in
            let x = order.firstIndex(of: a.element.name.lowercased()) ?? order.count
            let y = order.firstIndex(of: b.element.name.lowercased()) ?? order.count
            return x != y ? x < y : a.offset < b.offset
        }.map { $0.element }
    }

    // MARK: Sharing the camera

    /// Shares the phone's camera (front or back). Pictures are sent upright: the TeamSpeak app doesn't rotate them.
    func prepareCamera(name: String, _ camera: CameraChoice = .front) {
        guard !sharing else { return }
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                guard ok else { self.shareNote = "Allow the camera in Settings to share it"; return }
                self.startCamera(name: name, camera)
            }
        }
    }

    /// Asks for the microphone's sound (true) for a camera stream, or lets go of it.
    var onWantsMicrophone: ((Bool) -> Void)?

    /// The sound line of a share, fed through `audioDevice`.
    private func makeShareSound() {
        // The sound is ready as it is: WebRTC's echo, noise and gain processing would spoil it
        var c = [String: String]()
        for k in ["googEchoCancellation", "googAutoGainControl", "googNoiseSuppression", "googHighpassFilter",
                  "echoCancellation", "autoGainControl", "noiseSuppression"] { c[k] = "false" }
        let src = shareFactory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: c))
        shareSound = shareFactory.audioTrack(with: src, trackId: "shareaudio")
        StreamEngine.audioDevice.feed.clear()
    }

    private func startCamera(name: String, _ camera: CameraChoice) {
        guard !sharing else { return }
        shareName = name
        shareKind = .camera
        sourceShortSide = 0   // the camera is asked for the chosen size, so nothing is left to scale
        shareFactory = options.cameraSound ? StreamEngine.shareFactory : StreamEngine.factory
        let source = shareFactory.videoSource()
        shareSource = source
        shareTrack = shareFactory.videoTrack(with: source, trackId: "share")
        if options.cameraSound {
            makeShareSound()
            onWantsMicrophone?(true)
        }
        if camera == .both { startBoth(source); return }
        let front = camera == .front
        let turn = TurnLock(to: source)
        cameraTurn = turn
        turnLocked = false
        let cap = RTCCameraVideoCapturer(delegate: turn)
        shareCapturer = cap
        cameraCapturer = cap
        sharing = true
        shareLive = false
        announced = false
        cameraOn = true
        cameraFront = front
        startClock()
        shareNote = "Starting…"
        watchCamera(cap.captureSession)
        beginCapture(front: front)
    }

    // MARK: The camera taken away

    private let cameraWatch = CameraWatch()

    /// iOS takes the camera when you leave the app (unless it may float: `FloatingCamera`), during a call and when another app uses it, and gives it back
    /// afterwards. Meanwhile the stream is paused, so viewers aren't left with a frozen picture.
    private func watchCamera(_ session: AVCaptureSession) {
        FloatingCamera.allow(session)
        cameraWatch.start(session) { [weak self] event in
            guard let self = self, self.cameraOn else { return }
            switch event {
            case .away: self.setSharePaused(true, .camera)
            case .back: self.setSharePaused(false, .camera)
            case .lost: self.stopShare(note: "The camera stopped: a call, another app or the phone took it.")
            }
        }
    }

    // MARK: Both cameras

    private var dual: DualCamera?
    /// Both cameras are in the picture being shared.
    @Published private(set) var dualCamera = false
    /// Our own picture, to look at while sharing (both cameras: there is no single camera to preview).
    var ownTrack: RTCVideoTrack? { shareTrack }

    private func startBoth(_ source: RTCVideoSource) {
        let cameras = DualCamera()
        dual = cameras
        let capturer = RTCVideoCapturer(delegate: source)
        shareCapturer = capturer
        sourceShortSide = Int(DualCamera.size.width)
        sharing = true
        shareLive = false
        announced = false
        cameraOn = true
        cameraFront = false
        dualCamera = true
        startClock()
        shareNote = "Starting…"
        cameras.onPicture = { picture in
            source.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: picture), rotation: ._0,
                                                                timeStampNs: Int64(CACurrentMediaTime() * 1_000_000_000)))
        }
        watchCamera(cameras.session)
        cameras.start(fps: options.fps) { [weak self] ok in
            guard let self = self, self.dual === cameras else { return }
            guard ok else { self.stopShare(note: "This phone can't use both cameras at the same time."); return }
            self.announced = true
            self.announceShare()
        }
    }

    private func beginCapture(front: Bool, lens: AVCaptureDevice.DeviceType? = nil) {
        guard let cap = cameraCapturer else { return }
        let position: AVCaptureDevice.Position = front ? .front : .back
        let devices = CameraControls.cameras()
        let found = lens.flatMap { t in devices.first(where: { $0.position == position && $0.deviceType == t }) }
            ?? devices.first(where: { $0.position == position && $0.deviceType == .builtInWideAngleCamera })
            ?? devices.first(where: { $0.position == position })
            ?? devices.first
        guard let device = found else {
            stopShare(note: "The share couldn't start.")
            return
        }
        cameraDevice = device
        torchOn = false; focusLocked = false; zoom = 1
        torchAvailable = device.hasTorch && device.isTorchAvailable
        zoomMax = CameraControls.maxZoom(device.maxAvailableVideoZoomFactor)
        lenses = CameraControls.lenses(in: devices.filter { $0.position == position }.map { $0.deviceType })
        lensIndex = lenses.firstIndex { $0.type == device.deviceType } ?? 0
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let wanted = options
        guard let format = formats.min(by: { CameraControls.Form($0).cost(wanted) < CameraControls.Form($1).cost(wanted) }) else { stopShare(note: "The share couldn't start."); return }
        let maxFps = Int(format.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 30)
        let fps = max(1, min(options.fps, maxFps))
        cap.startCapture(with: device, format: format, fps: fps) { [weak self] error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let error = error { DebugLog.shared.add("Camera failed: \((error as NSError).code)"); self.stopShare(note: "The share couldn't start."); return }
                if !self.announced { self.announced = true; self.announceShare() }
            }
        }
    }

    // MARK: Camera controls

    /// Runs [change] with the camera locked for configuration (the phone refuses changes without it).
    private func configure(_ change: (AVCaptureDevice) -> Void) {
        guard let d = cameraDevice else { return }
        do { try d.lockForConfiguration() } catch { return }
        change(d)
        d.unlockForConfiguration()
    }

    func setTorch(_ on: Bool) {
        guard torchAvailable else { return }
        configure { d in
            if on { try? d.setTorchModeOn(level: 1) } else { d.torchMode = .off }
        }
        torchOn = on
    }

    func setZoom(_ factor: Double) {
        let z = CameraControls.clampZoom(factor, max: zoomMax)
        configure { $0.videoZoomFactor = CGFloat(z) }
        zoom = z
    }

    /// Focus and exposure on a point of the picture ([point]: 0...1 each way, in the camera's own orientation).
    func focus(at point: CGPoint) {
        guard !focusLocked else { return }
        configure { d in
            if d.isFocusPointOfInterestSupported, d.isFocusModeSupported(.autoFocus) {
                d.focusPointOfInterest = point; d.focusMode = .autoFocus
            }
            if d.isExposurePointOfInterestSupported, d.isExposureModeSupported(.autoExpose) {
                d.exposurePointOfInterest = point; d.exposureMode = .autoExpose
            }
        }
        // The scene moves on: after a few seconds the camera follows it again
        focusRound += 1
        let mine = focusRound
        DispatchQueue.main.asyncAfter(deadline: .now() + StreamEngine.focusStays) { [weak self] in
            guard let self = self, self.focusRound == mine, self.cameraOn, !self.focusLocked else { return }
            self.setFocusLocked(false)
        }
    }

    static let focusStays = 5.0
    private var focusRound = 0

    /// Keeps the focus and exposure where they are (or lets the camera follow the scene again).
    func setFocusLocked(_ on: Bool) {
        configure { d in
            if on {
                if d.isFocusModeSupported(.locked) { d.focusMode = .locked }
                if d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
            } else {
                let middle = CGPoint(x: 0.5, y: 0.5)
                if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = middle }
                if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = middle }
                if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            }
        }
        focusLocked = on
    }

    /// Switches to another lens of the camera in use (ultra wide, wide, telephoto).
    func selectLens(_ index: Int) {
        guard cameraOn, lenses.indices.contains(index), index != lensIndex, let cap = cameraCapturer else { return }
        let type = lenses[index].type
        if torchOn { setTorch(false) }
        cap.stopCapture { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.cameraOn else { return }
                self.beginCapture(front: self.cameraFront, lens: type)
            }
        }
    }

    func flipCamera() {
        if let dual = dual {
            // Which one is big; the ring light goes with the front camera
            cameraFront.toggle()
            if !cameraFront { ringLight = false }
            dual.setFrontBig(cameraFront)
            return
        }
        guard cameraOn, let cap = cameraCapturer else { return }
        if torchOn { setTorch(false) }
        cap.stopCapture { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.cameraOn else { return }
                self.ringLight = false
                self.setTurnLocked(false)   // the other camera sits the other way round
                self.cameraFront.toggle()
                self.beginCapture(front: self.cameraFront)
            }
        }
    }

    private var announced = false

    private func announceShare() {
        guard sharing, shareId == nil else { return }
        sharePending = true
        send?(Streams.setup(name: shareName, kind: shareKind, bitrateKbps: shareBitrateKbps, audio: shareSound != nil, viewerLimit: options.viewerLimit, returnCode: rc("setup")))
        shareNote = "Starting…"
    }

    func stopShare(note: String? = nil) {
        if let id = shareId { send?(Streams.stop(streamId: id)) }
        endShare()
        shareNote = note
    }

    private func endShare() {
        receiver.onFrame = nil; receiver.onEnded = nil; receiver.onConnected = nil; receiver.onAudio = nil
        receiver.stop()
        viewers.values.forEach { $0.pc.close() }
        viewers.removeAll()
        shareId = nil
        sharePending = false
        announced = false
        if torchOn { configure { $0.torchMode = .off } }
        cameraCapturer?.stopCapture()
        cameraCapturer = nil
        dual?.stop()
        dual = nil
        dualCamera = false
        feed = nil
        clock?.invalidate(); clock = nil
        softwareFrom = false
        cameraDevice = nil
        cameraTurn = nil
        turnLocked = false
        ringLight = false
        torchOn = false; torchAvailable = false; lenses = []; zoom = 1; zoomMax = 1; focusLocked = false
        cameraOn = false
        shareTrack = nil; shareSource = nil; shareCapturer = nil
        shareSound = nil
        onWantsMicrophone?(false)
        shareFactory = StreamEngine.factory
        sharing = false
        shareLive = false
        pauseReasons.removeAll()
        sharePaused = false
        cameraWatch.stop()
        viewerCount = 0
    }

    private func addViewer(_ clid: Int) {
        guard let id = shareId, viewers[clid] == nil, let track = shareTrack else { return }
        let config = StreamEngine.configuration(relay)
        let delegate = ViewerDelegate(self, clid)
        guard let pc = shareFactory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: delegate) else { return }
        let v = Viewer(id: clid, pc: pc)
        viewers[clid] = v
        delegates[clid] = delegate

        // Someone who comes while the stream is paused is told so from the start
        v.toldPaused = sharePaused
        let videoInit = RTCRtpTransceiverInit()
        videoInit.direction = sharePaused ? .inactive : .sendOnly
        videoInit.streamIds = ["share"]
        guard let video = pc.addTransceiver(with: track, init: videoInit) else { dropViewer(clid); return }
        v.software = softwareFrom
        try? video.setCodecPreferences(codecs(software: softwareFrom))
        // The sound line: the TeamSpeak app never answers an offer with video only. Ours sends nothing.
        let audioInit = RTCRtpTransceiverInit()
        audioInit.direction = sharePaused ? .inactive : .sendOnly
        if let sound = shareSound {
            // The phone's sound (a screen share's), in the same stream as the picture
            audioInit.streamIds = ["share"]
            _ = pc.addTransceiver(with: sound, init: audioInit)
        } else {
            let quiet = RTCRtpEncodingParameters()
            quiet.isActive = false
            audioInit.sendEncodings = [quiet]
            _ = pc.addTransceiver(of: .audio, init: audioInit)
        }

        pc.offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { [weak self] sdp, error in
            DispatchQueue.main.async {
                guard let self = self, self.viewers[clid] === v else { return }
                guard let sdp = sdp, error == nil else { return self.dropViewer(clid) }
                pc.setLocalDescription(sdp) { error in
                    DispatchQueue.main.async {
                        guard self.viewers[clid] === v else { return }
                        if error != nil { return self.dropViewer(clid) }
                        self.applyLimits(pc)
                        let local = pc.localDescription?.sdp ?? sdp.sdp
                        let relabel = Streams.relabelShareOfferH264(Streams.withoutVideoOrientation(Streams.withoutStrayPayloadLines(local)))
                        v.original = relabel.original
                        self.debugOffer = relabel.sdp
                        self.send?(Streams.accept(streamId: id, viewerId: clid, offer: relabel.sdp, returnCode: self.rc("accept")))
                        v.offerSent = true
                        for c in v.outgoing { self.sendCandidate(id, clid, c) }
                        v.outgoing.removeAll()
                        self.viewerCount = self.viewers.count
                    }
                }
            }
        }
    }

    // MARK: Pausing our share

    /// Why our share is paused; it goes on when no reason is left.
    enum PauseReason { case call, camera }
    private var pauseReasons = Set<PauseReason>()
    /// Our stream is paused as the TeamSpeak app pauses one: nothing is sent and viewers are told.
    @Published private(set) var sharePaused = false

    func setSharePaused(_ on: Bool, _ why: PauseReason) {
        if on { guard sharing else { return }; pauseReasons.insert(why) } else { pauseReasons.remove(why) }
        let paused = !pauseReasons.isEmpty
        guard paused != sharePaused else { return }
        sharePaused = paused
        DebugLog.shared.add(paused ? "Share paused" : "Share going on")
        for v in viewers.values { tellPause(v) }
    }

    /// A new offer to a viewer with every line `inactive` (paused) or `sendonly` (going on). One who hasn't answered the
    /// last offer yet is told once they have.
    private func tellPause(_ v: Viewer) {
        guard v.answered, v.toldPaused != sharePaused else { return }
        v.toldPaused = sharePaused
        for t in v.pc.transceivers { t.setDirection(sharePaused ? .inactive : .sendOnly, error: nil) }
        offerAgain(v)
    }

    /// Another offer on a viewer's running connection, with what has changed.
    private func offerAgain(_ v: Viewer) {
        guard let id = shareId else { return }
        v.answered = false
        v.pc.offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { [weak self] sdp, error in
            DispatchQueue.main.async {
                guard let self = self, self.viewers[v.id] === v else { return }
                guard let sdp = sdp, error == nil else { return self.dropViewer(v.id) }
                v.pc.setLocalDescription(sdp) { error in
                    DispatchQueue.main.async {
                        guard self.viewers[v.id] === v else { return }
                        if error != nil { return self.dropViewer(v.id) }
                        self.applyLimits(v.pc)
                        let relabel = Streams.relabelShareOfferH264(Streams.withoutVideoOrientation(Streams.withoutStrayPayloadLines(v.pc.localDescription?.sdp ?? sdp.sdp)))
                        v.original = relabel.original
                        self.debugOffer = relabel.sdp
                        self.send?(Streams.renegotiateOffer(streamId: id, viewerId: v.id, sdp: relabel.sdp, rc: self.rc("pause")))
                    }
                }
            }
        }
    }

    private func applyLimits(_ pc: RTCPeerConnection) {
        for t in pc.transceivers where t.mediaType == .video {
            let p = t.sender.parameters
            for e in p.encodings {
                e.maxBitrateBps = NSNumber(value: shareBitrateKbps * 1000)
                e.maxFramerate = NSNumber(value: options.fps)
                if options.height > 0, sourceShortSide > options.height {
                    e.scaleResolutionDownBy = NSNumber(value: Double(sourceShortSide) / Double(options.height))
                }
            }
            t.sender.parameters = p
        }
    }

    private func sendCandidate(_ id: String, _ clid: Int, _ c: RTCIceCandidate) {
        send?(Streams.candidate(streamId: id, otherId: clid, candidate: c.sdp, mid: c.sdpMid, mLine: Int(c.sdpMLineIndex), rc: rc("ice")))
    }

    private var delegates = [Int: ViewerDelegate]()

    private func dropViewer(_ clid: Int) {
        viewers.removeValue(forKey: clid)?.pc.close()
        delegates.removeValue(forKey: clid)
        viewerCount = viewers.count
    }

    fileprivate func viewerCandidate(_ clid: Int, _ c: RTCIceCandidate) {
        DispatchQueue.main.async {
            guard let v = self.viewers[clid], let id = self.shareId else { return }
            // TeamSpeak refuses a viewer's addresses sent before our offer let them in: they wait until it's gone
            if v.offerSent { self.sendCandidate(id, clid, c) } else { v.outgoing.append(c) }
        }
    }

    /// A connection's state in the debug log.
    private static func name(_ s: RTCPeerConnectionState) -> String {
        switch s {
        case .new: return "new"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .disconnected: return "interrupted"
        case .failed: return "failed"
        case .closed: return "closed"
        @unknown default: return "?"
        }
    }

    fileprivate func viewerState(_ clid: Int, _ state: RTCPeerConnectionState) {
        DispatchQueue.main.async {
            if self.viewers[clid] != nil { DebugLog.shared.add("Share: a viewer's connection is \(Self.name(state))") }
            guard let v = self.viewers[clid], state == .failed else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                if self.viewers[clid] === v, v.pc.connectionState == .failed { self.dropViewer(clid) }
            }
        }
    }

    private func onShareSignal(_ s: Streams.Signal) {
        guard let v = viewers[s.from], let id = shareId else { return }
        switch s.cmd {
        case "answer":
            guard let sdp = s.sdp else { return }
            let remote = Streams.withShareSendLevel(Streams.restoreH264(sdp, v.original))
            v.pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: remote)) { error in
                DispatchQueue.main.async {
                    guard self.viewers[s.from] === v else { return }
                    if error != nil { return self.dropViewer(s.from) }
                    v.answered = true
                    v.pending.forEach { v.pc.add($0) { _ in } }
                    v.pending.removeAll()
                    self.tellPause(v)     // paused or going on while the answer was on its way
                }
            }
        case "iceCandidate":
            guard let line = s.candidate else { return }
            let c = RTCIceCandidate(sdp: line, sdpMLineIndex: Int32(s.mLine ?? 0), sdpMid: s.mid ?? "0")
            if v.answered { v.pc.add(c) { _ in } } else { v.pending.append(c) }
        case "reconnect":
            v.offerSent = false
            let options = RTCMediaConstraints(mandatoryConstraints: ["IceRestart": "true"], optionalConstraints: nil)
            v.pc.offer(for: options) { sdp, error in
                DispatchQueue.main.async {
                    guard self.viewers[s.from] === v, let sdp = sdp, error == nil else { return }
                    v.pc.setLocalDescription(sdp) { error in
                        DispatchQueue.main.async {
                            guard self.viewers[s.from] === v, error == nil else { return }
                            self.applyLimits(v.pc)
                            let local = v.pc.localDescription?.sdp ?? sdp.sdp
                            let relabel = Streams.relabelShareOfferH264(Streams.withoutVideoOrientation(Streams.withoutStrayPayloadLines(local)))
                            v.original = relabel.original
                            v.answered = false
                            self.send?(Streams.reconnectOffer(streamId: id, viewerId: s.from, sdp: relabel.sdp, rc: self.rc("reoffer")))
                            v.offerSent = true
                            for c in v.outgoing { self.sendCandidate(id, s.from, c) }
                            v.outgoing.removeAll()
                        }
                    }
                }
            }
        default: break
        }
    }

    // MARK: Server commands (call on the main queue)

    func onCommand(_ cmd: Command, ownId: Int, ownChannel: Int, channelOf: (Int) -> Int?) {
        let g = cmd.params
        switch cmd.name {
        case "notifystreaminfo", "notifystreamstarted":
            guard let id = g["id"] ?? g["stream_id"], let clid = Int(g["clid"] ?? "") else { return }
            if cmd.name == "notifystreamstarted", clid == ownId, sharePending {
                sharePending = false
                shareId = id
                shareLive = true
                shareNote = nil       // the row says what is shared and how many watch
            }
            if let w = watch, w.streamerId == clid, w.streamId == nil {
                w.streamId = id
                send?(Streams.join(streamId: id, streamerId: clid, returnCode: rc("join")))
            }
        case "notifystreamstopped":
            let id = g["id"] ?? g["stream_id"]
            let clid = Int(g["clid"] ?? "") ?? 0
            if let id = id, id == shareId { endShare(); shareNote = "Sharing stopped" }
            if let w = watch, (id != nil && id == w.streamId) || clid == w.streamerId { endWatch("Stream ended.") }
        case "notifyrespondjoinstreamrequest":
            guard let w = watch else { return }
            if g["decision"] == "1", let offer = g["offer"], !offer.isEmpty, let id = g["id"] ?? g["stream_id"] ?? w.streamId {
                onOffer(id, offer)
            } else {
                let msg = g["msg"] ?? ""
                endWatch(msg.isEmpty ? "The stream request was denied." : msg)
            }
        case "notifystreamsignaling":
            guard let s = Streams.readSignal(cmd) else { return }
            if let id = shareId, s.streamId == id { return onShareSignal(s) }
            guard let w = watch else { return }
            let streamId = s.streamId.isEmpty ? (w.streamId ?? "") : s.streamId
            if streamId.isEmpty { return }
            switch s.cmd {
            case "offer", "reconnectOffer":
                if let sdp = s.sdp { onOffer(streamId, sdp) }
            case "joinResponse":
                if s.args["decision"] != .bool(false), let sdp = s.args["offer"]?.string { onOffer(streamId, sdp) }
            case "iceCandidate":
                guard let line = s.candidate else { return }
                let c = RTCIceCandidate(sdp: line, sdpMLineIndex: Int32(s.mLine ?? 0), sdpMid: s.mid ?? "0")
                if let pc = w.pc, pc.remoteDescription != nil { pc.add(c) { _ in } } else { w.pending.append(c) }
            default: break
            }
        case "notifyjoinstreamrequest":
            guard let clid = Int(g["clid"] ?? ""), let id = shareId, g["id"] == id else { return }
            if g["is_remove"] == "1" { dropViewer(clid) } else { addViewer(clid) }
        case "notifystreamclientleft":
            if let id = shareId, g["id"] == id, let clid = Int(g["clid"] ?? "") { dropViewer(clid) }
        case "notifyclientmoved", "notifyclientleftview":
            // Like the desktop app: watching ends when you and the streamer are no longer in the same channel
            guard let w = watch else { return }
            if ownChannel > 0, channelOf(w.streamerId) != ownChannel { endWatch("Stream ended (you are no longer in the same channel).") }
        case "error":
            let code = g["return_code"] ?? ""
            if g["id"] == "0" || !code.hasPrefix("stream-") || code.hasPrefix("stream-leave") { return }
            if code.hasPrefix("stream-setup") {
                endShare()
                shareNote = "TeamSpeak refused the share: " + (g["msg"].flatMap { $0.isEmpty ? nil : $0 } ?? "error \(g["id"] ?? "?")")
                return
            }
            if watch != nil { endWatch(g["msg"].flatMap { $0.isEmpty ? nil : $0 } ?? "The stream can't be watched") }
        default: break
        }
    }

    // MARK: WebRTC

    /// The streamer's offer: answered, on a new connection or (a further offer) the same one.
    private func onOffer(_ streamId: String, _ offerSdp: String) {
        guard let w = watch else { return }
        if let known = w.streamId, known != streamId { return }
        w.streamId = streamId
        // TeamSpeak's H.264 is Constrained High (640c): shown to the decoder as a profile it lists, and put back in the answer
        let supported = RTCDefaultVideoDecoderFactory().supportedCodecs()
        let profiles = supported.filter { $0.name.lowercased() == "h264" }.compactMap { $0.parameters["profile-level-id"]?.prefix(4).lowercased() }
        let profile: String? = profiles.contains("640c") ? nil : ["6400", "42e0", "4200"].first(where: { profiles.contains($0) })
        let relabel = Streams.relabelOfferH264(offerSdp, profile: profile, otherPlayable: Streams.offerHasOther(offerSdp, playable: supported.map { $0.name }))
        w.original = relabel.original
        guard let pc = w.pc ?? makeConnection(w) else { endWatch("The stream couldn't be opened."); return }
        pc.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: relabel.sdp)) { [weak self, weak w] error in
            DispatchQueue.main.async {
                guard let self = self, let w = w, self.watch === w else { return }
                if error != nil { return self.endWatch("The stream couldn't be opened.") }
                w.pending.forEach { pc.add($0) { _ in } }
                w.pending.removeAll()
                if w.notH264 {
                    let order = ["vp8": 0, "vp9": 1, "av1": 2, "h264": 3]
                    let caps = StreamEngine.watchFactory.rtpReceiverCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
                    let sorted = caps.enumerated().sorted { a, b in
                        let x = order[a.element.name.lowercased()] ?? 9, y = order[b.element.name.lowercased()] ?? 9
                        return x != y ? x < y : a.offset < b.offset
                    }.map { $0.element }
                    for t in pc.transceivers where t.mediaType == .video { try? t.setCodecPreferences(sorted) }
                }
                pc.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { local, error in
                    DispatchQueue.main.async {
                        guard self.watch === w else { return }
                        guard let local = local, error == nil else { return self.endWatch("The stream couldn't be opened.") }
                        pc.setLocalDescription(local) { error in
                            DispatchQueue.main.async {
                                guard self.watch === w else { return }
                                if error != nil { return self.endWatch("The stream couldn't be opened.") }
                                let ours = pc.localDescription?.sdp ?? local.sdp
                                let sdp = Streams.withOfferSessionVersion(Streams.restoreH264(ours, w.original), offerSdp)
                                self.debugAnswer = sdp
                                self.send?(Streams.answer(streamId: streamId, streamerId: w.streamerId, sdp: sdp, rc: self.rc("answer")))
                                // A new offer on a running stream is the streamer pausing or going on
                                w.paused = Streams.isPausedOffer(offerSdp)
                                self.status = self.watchStatus(w)
                            }
                        }
                    }
                }
            }
        }
    }

    /// What the player says over the picture: paused, connecting, waiting for the picture, or nothing. Worked out from how
    /// things are, since a stream going on after a pause is connected already and sends no news of it.
    private func watchStatus(_ w: Watch) -> String {
        if w.paused { return "Paused" }
        if videoTrack == nil || !w.seen { return w.pc?.connectionState == .connected ? "Connected, waiting for the picture…" : "Connecting…" }
        return w.pc?.connectionState == .connected ? "" : "Connecting…"
    }

    /// The person's own relay for networks that direct connections don't get through (nil: none).
    var relay: Relay?

    static func configuration(_ relay: Relay?) -> RTCConfiguration {
        let config = RTCConfiguration()
        config.iceServers = Streams.stun.map { RTCIceServer(urlStrings: [$0]) }
        if let r = relay, let url = r.address {
            config.iceServers.append(RTCIceServer(urlStrings: [url], username: r.user, credential: r.password))
            if r.only { config.iceTransportPolicy = .relay }
        }
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        return config
    }

    private func makeConnection(_ w: Watch) -> RTCPeerConnection? {
        let config = StreamEngine.configuration(relay)
        let pc = StreamEngine.watchFactory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: self)
        w.pc = pc
        return pc
    }

    // MARK: RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        DispatchQueue.main.async {
            guard let w = self.watch, w.pc === peerConnection, let id = w.streamId else { return }
            self.send?(Streams.candidate(streamId: id, otherId: w.streamerId, candidate: candidate.sdp, mid: candidate.sdpMid, mLine: Int(candidate.sdpMLineIndex), rc: self.rc("ice")))
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async {
            guard let w = self.watch, w.pc === peerConnection else { return }
            DebugLog.shared.add("Stream: the connection is \(Self.name(newState))")
            switch newState {
            case .connected: self.status = self.watchStatus(w)
            case .failed:
                self.status = "Connection problem, still trying…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                    if self.watch === w, w.pc?.connectionState == .failed { self.endWatch("Connection lost") }
                }
            default: break
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        DispatchQueue.main.async {
            guard let w = self.watch, w.pc === peerConnection else { return }
            if let v = transceiver.receiver.track as? RTCVideoTrack {
                self.videoTrack = v
                v.add(w.first)
                self.status = self.watchStatus(w)
            } else if let a = transceiver.receiver.track as? RTCAudioTrack {
                w.audio = a
                a.isEnabled = self.soundOn
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

/// Shows a WebRTC video track.
struct VideoView: UIViewRepresentable {
    let track: RTCVideoTrack?
    /// Told the picture's size when it is known and when it changes (on the main thread).
    var onSize: ((CGSize) -> Void)?

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let v = RTCMTLVideoView()
        v.videoContentMode = .scaleAspectFit
        v.delegate = context.coordinator
        return v
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        context.coordinator.onSize = onSize
        if context.coordinator.track === track { return }
        context.coordinator.track?.remove(view)
        track?.add(view)
        context.coordinator.track = track
    }

    /// The track lets go of the view, or it would go on drawing pictures nobody sees.
    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.track?.remove(view)
        coordinator.track = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, RTCVideoViewDelegate {
        var track: RTCVideoTrack?
        var onSize: ((CGSize) -> Void)?
        func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
            DispatchQueue.main.async { [weak self] in self?.onSize?(size) }
        }
    }
}

/// Receives one viewer's connection events for a share.
final class ViewerDelegate: NSObject, RTCPeerConnectionDelegate {
    private weak var engine: StreamEngine?
    private let id: Int
    init(_ engine: StreamEngine, _ id: Int) { self.engine = engine; self.id = id }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) { engine?.viewerCandidate(id, candidate) }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) { engine?.viewerState(id, newState) }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}


/// How a share is sent (the PC app's Go Live settings). Kept on the phone.
/// Between the camera and the stream: passes the pictures on, turned as the phone is held, or as it was held when locked.
final class TurnLock: NSObject, RTCVideoCapturerDelegate {
    private let target: RTCVideoCapturerDelegate
    private let mutex = NSLock()
    private var kept: RTCVideoRotation?
    private var latest = RTCVideoRotation._90   // upright, until the first picture says otherwise

    init(to target: RTCVideoCapturerDelegate) { self.target = target }

    func lock(_ on: Bool) { mutex.lock(); kept = on ? latest : nil; mutex.unlock() }

    func capturer(_ capturer: RTCVideoCapturer, didCapture frame: RTCVideoFrame) {
        mutex.lock()
        latest = frame.rotation
        let turn = kept ?? latest
        mutex.unlock()
        target.capturer(capturer, didCapture: turn == frame.rotation ? frame
                        : RTCVideoFrame(buffer: frame.buffer, rotation: turn, timeStampNs: frame.timeStampNs))
    }
}

/// A TURN server for streams (Settings, Advanced).
struct Relay: Equatable {
    var url: String
    var user = ""
    var password = ""
    var only = false       // streams only through the relay

    /// The address as WebRTC takes it ("turn:" put in front when it's missing); nil when it can't be one, as WebRTC
    /// refuses to connect at all with an address it can't read.
    var address: String? {
        var a = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return nil }
        let lower = a.lowercased()
        if lower.hasPrefix("turn:") { a = "turn:" + a.dropFirst(5) }
        else if lower.hasPrefix("turns:") { a = "turns:" + a.dropFirst(6) }
        else { a = "turn:" + a }
        let shape = #"^turns?:(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9._-]+)(:[0-9]{1,5})?(\?transport=(udp|tcp))?$"#
        return a.range(of: shape, options: .regularExpression) == nil ? nil : a
    }
}

struct ShareOptions: Codable, Equatable {
    var height = 720            // 0 = as captured
    var fps = 30
    var bitrateKbps = 4000
    var viewerLimit = 0         // 0 = no limit
    var shareAudio = true       // screen shares carry the phone's sound
    var cameraSound = false     // camera shares carry what the microphone hears

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ShareOptions()
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? d.height
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? d.fps
        bitrateKbps = try c.decodeIfPresent(Int.self, forKey: .bitrateKbps) ?? d.bitrateKbps
        viewerLimit = try c.decodeIfPresent(Int.self, forKey: .viewerLimit) ?? d.viewerLimit
        shareAudio = try c.decodeIfPresent(Bool.self, forKey: .shareAudio) ?? d.shareAudio
        cameraSound = try c.decodeIfPresent(Bool.self, forKey: .cameraSound) ?? d.cameraSound
    }

    static let heights = [480, 720, 1080, 1440, 0]
    static let rates = [5, 15, 30, 60]
    private static let key = "shareOptions"

    static func load(_ d: UserDefaults = .standard) -> ShareOptions {
        guard let data = d.data(forKey: key), let v = try? JSONDecoder().decode(ShareOptions.self, from: data) else { return ShareOptions() }
        return v
    }
    func save(_ d: UserDefaults = .standard) { if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.key) } }

    /// A sensible bitrate for a picture size and rate.
    static func suggestedKbps(height: Int, fps: Int) -> Int {
        let base: Int
        switch height { case 480: base = 1200; case 720: base = 2500; case 1080: base = 4500; case 1440: base = 7000; default: base = 6500 }
        return fps >= 60 ? min(10000, Int(Double(base) * 1.5)) : (fps <= 15 ? max(500, base / 2) : base)
    }
}
