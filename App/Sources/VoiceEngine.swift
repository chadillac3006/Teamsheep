import AVFoundation
import Foundation
import TSProto
import UIKit

/// The microphone and speaker side of a call: our voice out as Opus frames, other people's voices in.
///
/// Three kinds of threads meet here. The engine and everything attached to it belong to `audioQueue`; what turns the
/// microphone into frames is behind `micLock`; the rest is `Guarded` or behind `lock`.
final class VoiceEngine {
    /// Called for each Opus frame to send (on an audio thread).
    @Guarded var onFrame: (([UInt8]) -> Void)? = nil
    /// Called once when talking stops.
    @Guarded var onStopped: (() -> Void)? = nil
    /// A phone call (or Siri, an alarm) took the audio (true), or gave it back (false). On the main thread.
    @Guarded var onInterruption: ((Bool) -> Void)? = nil
    /// The audio, or only the microphone, couldn't be had (it is tried again), or all is well (nil). On the main thread.
    @Guarded var onTrouble: ((Trouble?) -> Void)? = nil
    enum Trouble: Equatable { case audio(String), microphone(String) }

    private var engine = AVAudioEngine()
    /// Everyone's voices together: "sound off" is for them, not for a stream being watched.
    private var voices = AVAudioMixerNode()
    private let audioQueue = DispatchQueue(label: "voice-audio")
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Opus.sampleRate, channels: 1, interleaved: false)!

    // Capture (behind micLock)
    private let micLock = NSLock()
    private var encoder: Opus.Encoder?
    private var converter: AVAudioConverter?
    private var pending = [Int16]()
    private var cleaned = 0               // how much of `pending` the noise removal has been through
    private var denoiser: NoiseRemover?
    private var wasTransmitting = false
    /// RNNoise on the microphone (in addition to the phone's own noise removal).
    var aiNoiseRemoval = false {
        didSet {
            guard aiNoiseRemoval != oldValue else { return }
            let made = aiNoiseRemoval ? NoiseRemover() : nil
            micLock.lock(); denoiser = made; cleaned = 0; micLock.unlock()
            DebugLog.shared.add("AI noise removal \(aiNoiseRemoval ? (made == nil ? "couldn't start" : "on") : "off")")
        }
    }
    private let lock = NSLock()

    // Playback (on audioQueue)
    private final class Speaker {
        let node = AVAudioPlayerNode()
        let decoder: Opus.Decoder
        var lastPacket = -1
        var queued = 0          // frames given to the node and not played yet
        var round = 0           // goes up when the node is emptied: news about older frames doesn't count
        var behind = false      // too far behind: frames are left out until it has caught up
        var heard = Date()
        init(decoder: Opus.Decoder) { self.decoder = decoder }
    }
    private var speakers = [Int: Speaker]()
    @Guarded private(set) var running = false
    private var manual = false          // the tests' engine, without audio hardware
    private var tapped = false
    private var tapFormat: AVAudioFormat?
    private var wantsMicrophone = false
    private var interrupted = false     // something else has the audio
    private var tries = 0               // how often bringing the audio back failed in a row
    private var retry: DispatchWorkItem?
    private var trouble: Trouble?
    private var microphoneTries = 0

    var outputMuted = false { didSet { let on = !outputMuted; audioQueue.async { self.voices.outputVolume = on ? 1 : 0; self.heardAtAll = on } } }
    private var heardAtAll = true

    /// Where voices play: as media (loudspeaker, follows the volume buttons), like a phone call (echo-cancelled), or
    /// held at your ear (the earpiece).
    enum PlaybackMode: String, Codable, CaseIterable { case media = "Media", call = "Phone call", ear = "At your ear" }

    /// How the phone's audio is set up.
    struct Setup: Equatable {
        var mode = PlaybackMode.call
        /// Headphones and Bluetooth are used when connected (off: always the phone's own speaker or earpiece).
        var headphones = true
        /// The phone's own noise removal, echo cancellation and gain control also while voices play as media.
        var noiseRemoval = false
        /// Other apps' sound goes on beside ours. Without it a game or a video would take the audio from us, and iOS
        /// would put the app to sleep: the voices and a screen being shared would stop.
        var mixing = true

        /// Whether the phone cleans the microphone: always when voices play like a phone call, or the others would hear
        /// themselves out of the loudspeaker.
        var cleansMicrophone: Bool { noiseRemoval || mode != .media }
    }
    @Guarded private(set) var setup = Setup()

    /// The category, mode and options for [setup] (also used by the tests).
    static func session(for setup: Setup, capture: Bool) -> (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions) {
        var o: AVAudioSession.CategoryOptions = setup.mixing ? [.mixWithOthers] : []
        switch setup.mode {
        case .media:
            if !capture { return (.playback, .default, o) }
            if setup.headphones { o.insert(.allowBluetoothA2DP) }
            o.insert(.defaultToSpeaker)
            return (.playAndRecord, setup.cleansMicrophone ? .voiceChat : .default, o)
        case .call:
            if setup.headphones { o.insert(.allowBluetooth) }
            o.insert(.defaultToSpeaker)
            return (.playAndRecord, .voiceChat, o)
        case .ear:
            if setup.headphones { o.insert(.allowBluetooth) }
            return (.playAndRecord, .voiceChat, o)
        }
    }

    /// Before the first call: sounds the app makes don't stop another app's music.
    static func prepareSession() { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers]) }

    /// How talking starts: by the voice itself (with a level and a hang time), by holding the button, or always.
    enum Activation: String, Codable { case voice, push, always }

    private var allowed = false      // not muted, not deafened
    private var held = false         // the push-to-talk button is down
    private var activation = Activation.voice
    private var threshold: Float = 0.01
    private var tailSeconds = 0.6
    private var micGain: Float = 1
    private var lastLoud = Date.distantPast
    @Guarded private(set) var level: Float = 0

    /// Allowed (the microphone isn't muted) and held (the talk button is down).
    func setGate(allowed: Bool, held: Bool) {
        lock.lock(); self.allowed = allowed; self.held = held; lock.unlock()
    }

    func configure(activation: Activation, threshold: Float, tailMs: Int, micGain: Float) {
        lock.lock()
        self.activation = activation; self.threshold = threshold; tailSeconds = Double(tailMs) / 1000; self.micGain = micGain
        lock.unlock()
    }

    private var volumes = [Int: Float]()

    /// How loud one person is (1 = as sent, up to 2).
    func setVolume(clientId: Int, volume: Float) { lock.lock(); volumes[clientId] = volume; lock.unlock() }

    /// Used by the tests: sending on or off, whatever the mode.
    func setTransmitting(_ on: Bool) { setGate(allowed: on, held: on) }

    /// Everyone's voices, 1 = as sent.
    @Guarded var voiceVolume: Float = 1

    /// A sample [gain] times as loud; what would be too loud for the speaker is rounded off instead of cut.
    static func louder(_ x: Float, _ gain: Float) -> Float {
        let y = x * gain, size = abs(y)
        if size <= 0.8 { return y }
        return (y < 0 ? -1 : 1) * (0.8 + 0.2 * tanhf((size - 0.8) / 0.2))
    }

    // MARK: Start and stop

    func requestPermission(_ done: @escaping (Bool) -> Void) {
        AVAudioSession.sharedInstance().requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
    }

    /// [capture] false: listening only (no microphone access). The engine still runs, which also keeps the app alive
    /// in the background while a call is on. iOS can take a second or more to switch the audio on, so nothing waits for it.
    /// What doesn't work at first (a phone call has the audio) is tried again, see `onTrouble`.
    func start(capture: Bool = true) {
        started = true
        wish += 1
        let mine = wish
        watchAudioChanges()
        // Taken back before its turn came (someone tapped twice): nothing to do
        audioQueue.async { if self.wish == mine { try? self.begin(capture) } }
    }

    /// The same, waiting for it (for the tests); throws when it didn't work at once.
    func startNow(capture: Bool = true) throws {
        started = true
        wish += 1
        watchAudioChanges()
        try audioQueue.sync { try begin(capture) }
    }

    private var started = false     // start was asked for, and stop wasn't yet (main thread)
    @Guarded private var wish = 0   // counts starts and stops: which is the last one asked for

    /// (On audioQueue.)
    private func begin(_ capture: Bool) throws {
        if running { return }
        wantsMicrophone = capture
        interrupted = false; tries = 0; microphoneTries = 0; trouble = nil
        running = true
        do { try bringUp() } catch {
            takeDown()
            later("the start", error)
            throw error
        }
        let s = setup
        DebugLog.shared.add("Audio started: \(s.mode.rawValue), capture \(capture), headphones \(s.headphones), cleaned \(s.cleansMicrophone), mixing \(s.mixing), output \(Self.outputs)")
        updateScreenAtEar()
    }

    private static var outputs: [String] { AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue } }

    /// Runs what may end in an error of Swift's or an exception of the audio engine's: either is thrown.
    private func careful(_ what: () throws -> Void) throws {
        var failed: Error?
        if let why = TSCareful({ do { try what() } catch let e { failed = e } }) { throw TSProtoError(why) }
        if let e = failed { throw e }
    }

    /// Everything from the beginning: the phone's audio session, a new engine, the microphone. (On audioQueue.)
    private func bringUp() throws {
        takeDown()
        let session = AVAudioSession.sharedInstance()
        let now = setup
        let wanted = Self.session(for: now, capture: wantsMicrophone || now.mode == .ear)
        try session.setCategory(wanted.0, mode: wanted.1, options: wanted.2)
        try? session.setPreferredSampleRate(48000)
        try session.setActive(true)
        applyOutputPort()
        guard wantsMicrophone else { try newEngine(microphone: false); tell(nil); return }
        var failed: Error
        do { try newEngine(microphone: true, cleaned: now.cleansMicrophone); microphoneTries = 0; tell(nil); return } catch { failed = error }
        takeDown()
        if now.cleansMicrophone {
            // The phone's own cleaning can't start: the plain microphone then
            DebugLog.shared.add("The phone's noise and echo removal couldn't start: \(failed)")
            do { try newEngine(microphone: true); microphoneTries = 0; tell(nil); return } catch { failed = error }
            takeDown()
        }
        // The others can be heard at least. The microphone may only be missing for a moment (headphones coming or going)
        try newEngine(microphone: false)
        tell(.microphone(Self.words(failed)))
        microphoneLater()
    }

    /// Listening only, though the microphone is wanted: it is tried again. (On audioQueue.)
    private func microphoneLater() {
        guard wantsMicrophone, !tapped, microphoneTries < 6 else { return }
        microphoneTries += 1
        let job = DispatchWorkItem { [weak self] in
            guard let self = self, self.running, !self.interrupted, !self.tapped else { return }
            self.again(fresh: true, "the microphone once more")
        }
        retry?.cancel(); retry = job
        audioQueue.asyncAfter(deadline: .now() + min(30, pow(2, Double(microphoneTries))), execute: job)
    }

    private static func words(_ error: Error) -> String { (error as? TSProtoError).map { "\($0)" } ?? error.localizedDescription }

    /// Says what doesn't work, once for each change. (On audioQueue.)
    private func tell(_ now: Trouble?) {
        guard now != trouble else { return }
        trouble = now
        DebugLog.shared.add("Audio trouble: \(now.map { "\($0)" } ?? "over")")
        DispatchQueue.main.async { [weak self] in if let self = self, self.started { self.onTrouble?(now) } }
    }

    /// Whether the engine in use has the phone clean the microphone (that can't be changed later), and how many there have
    /// been. Every one is work for iOS's audio service, and when that doesn't answer in time, iOS ends the app: no more of
    /// them than it takes.
    private var engineCleans = false
    private(set) var enginesMade = 0

    private func newEngine(microphone: Bool, cleaned: Bool = false) throws {
        engineCleans = microphone && cleaned
        enginesMade += 1
        engine = AVAudioEngine()
        voices = AVAudioMixerNode()
        if microphone {
            if cleaned {
                let input = engine.inputNode
                try careful { try input.setVoiceProcessingEnabled(true) }
                // It turns other apps' sound down while someone talks: as little as it can, for games and videos
                if #available(iOS 17.0, *) { input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min) }
            }
            try listen()
        }
        try careful {
            wire()
            engine.prepare()
            try engine.start()
        }
    }

    /// Hears the microphone, in whatever form it comes. (On audioQueue.)
    private func listen() throws {
        let input = engine.inputNode
        if tapped { _ = TSCareful { input.removeTap(onBus: 0) }; tapped = false }
        let heard = input.outputFormat(forBus: 0)
        try configureCapture(inputFormat: heard)
        // No form is asked for: one that isn't the microphone's just then (headphones coming or going) would be an error
        try careful { input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in self?.captured(buffer) } }
        tapped = true
        tapFormat = heard
    }

    /// Lets go of everything in the engine. (On audioQueue.)
    private func takeDown() {
        let old = engine
        _ = TSCareful {
            if tapped { old.inputNode.removeTap(onBus: 0) }
            for s in speakers.values { s.node.stop(); old.detach(s.node) }
            if let n = streamNode { old.detach(n) }
            old.stop()
        }
        // The players still tell, on a thread of their own, what they had been given: they are let go of a little later
        let gone: [AnyObject] = [old, voices] + speakers.values.map { $0.node }
        audioQueue.asyncAfter(deadline: .now() + 2) { withExtendedLifetime(gone) {} }
        tapped = false; tapFormat = nil
        speakers.removeAll()
        streamNode = nil    // `wire` puts it back
    }

    /// Without headphones: the loudspeaker (media, call) or the earpiece (at your ear), whatever is connected.
    func applyOutputPort() {
        let session = AVAudioSession.sharedInstance()
        guard session.category == .playAndRecord else { return }
        let connected = session.currentRoute.outputs.contains {
            [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio, .airPlay, .carAudio].contains($0.portType)
        }
        let now = setup
        if connected && now.headphones { try? session.overrideOutputAudioPort(.none); return }
        try? session.overrideOutputAudioPort(now.mode == .ear ? .none : .speaker)
    }

    /// The screen goes off at the ear only while the earpiece plays, so a cheek can't press anything.
    static func screenOffAtEar(running: Bool, mode: PlaybackMode, outputs: [AVAudioSession.Port]) -> Bool {
        running && mode == .ear && outputs.contains(.builtInReceiver)
    }

    /// Always decided on the main thread from how things are then: the sound stops and the route changes on others.
    private func updateScreenAtEar() {
        DispatchQueue.main.async { [weak self] in
            let on = self.map { e in
                Self.screenOffAtEar(running: e.running, mode: e.setup.mode, outputs: AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType })
            } ?? false
            if UIDevice.current.isProximityMonitoringEnabled != on { UIDevice.current.isProximityMonitoringEnabled = on }
        }
    }

    /// A new way takes effect at once while a call is on.
    func change(to new: Setup) {
        guard new != setup else { return }
        setup = new
        audioQueue.async { [weak self] in
            // Changed again meanwhile: the last change does it all
            guard let self = self, self.running, !self.manual, !self.interrupted, new == self.setup else { return }
            let wanted = Self.session(for: new, capture: self.wantsMicrophone || new.mode == .ear)
            if self.engineCleans == (self.wantsMicrophone && new.cleansMicrophone),
               (try? AVAudioSession.sharedInstance().setCategory(wanted.0, mode: wanted.1, options: wanted.2)) != nil {
                // The same engine will do; if iOS has stopped it over this, it goes on
                self.applyOutputPort()
                self.updateScreenAtEar()
                self.again("new settings")
            } else { self.again(fresh: true, "new settings") }
        }
    }

    // MARK: Phone calls, headphones, Siri

    private var observers = [NSObjectProtocol]()

    private func watchAudioChanges() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        // Not with "queue: .main": whoever tells us would wait until the main thread has been here. When that is waiting for
        // the audio just then (leaving a call as headphones connect), neither would ever go on
        func on(_ name: Notification.Name, _ what: @escaping (VoiceEngine, Notification) -> Void) {
            observers.append(nc.addObserver(forName: name, object: nil, queue: nil) { [weak self] n in
                DispatchQueue.main.async { if let self = self, self.running { what(self, n) } }
            })
        }
        on(AVAudioSession.interruptionNotification) { e, n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            e.interruption(type == .began)
        }
        // Headphones plugged or pulled, Bluetooth on or off: the engine stops itself and needs a restart
        on(.AVAudioEngineConfigurationChange) { e, n in
            let which = n.object as? AVAudioEngine
            e.audioQueue.async { if which === e.engine, !e.interrupted { e.again("the engine changed") } }
        }
        on(AVAudioSession.routeChangeNotification) { e, n in
            e.updateScreenAtEar()
            let why = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            if why == .newDeviceAvailable || why == .oldDeviceUnavailable { e.audioQueue.async { if !e.interrupted { e.applyOutputPort() } } }
        }
        // iOS's audio service began anew: everything made before is dead
        on(AVAudioSession.mediaServicesWereResetNotification) { e, _ in e.audioQueue.async { e.again(fresh: true, "the audio service started again") } }
        // iOS doesn't promise to tell when an interruption is over: looking at the app is as good a sign
        on(UIApplication.didBecomeActiveNotification) { e, _ in e.audioQueue.async {
            if e.interrupted || !e.engine.isRunning { e.again("the app is open") } else if e.wantsMicrophone, !e.tapped { e.again(fresh: true, "the app is open") }
        } }
    }

    private func unwatchAudioChanges() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    /// Something took the audio, or gave it back (also used by the tests).
    func interruption(_ began: Bool) {
        DebugLog.shared.add("Audio interruption \(began ? "began" : "ended")")
        if began { onInterruption?(true) }
        audioQueue.async { [weak self] in
            guard let self = self, self.running else { return }
            if began { self.interrupted = true; self.retry?.cancel() } else { self.again("the interruption is over") }
        }
    }

    /// Brings the audio back after something stopped it; when iOS doesn't let us yet, again a little later. [fresh]: with a
    /// new engine, else with the same one if it will. (On audioQueue.)
    private func again(fresh: Bool = false, _ why: String) {
        guard running, !manual else { return }
        retry?.cancel(); retry = nil
        // It runs as it should: a restart would only be a gap in the sound
        if !fresh, !interrupted, engine.isRunning, !tapped || engine.inputNode.outputFormat(forBus: 0) == tapFormat { return }
        do {
            onRestart?()
            if fresh { try bringUp() } else {
                try AVAudioSession.sharedInstance().setActive(true)
                applyOutputPort()
                do { try sameEngine() } catch { try bringUp() }
                // What has changed may have brought a microphone
                if wantsMicrophone, !tapped { microphoneTries = min(microphoneTries, 3); microphoneLater() }
            }
        } catch { return later(why, error) }
        DebugLog.shared.add("Audio back (\(why)): output \(Self.outputs)")
        tries = 0
        let was = interrupted
        interrupted = false
        updateScreenAtEar()
        if was { DispatchQueue.main.async { [weak self] in if let self = self, self.running { self.onInterruption?(false) } } }
    }

    /// iOS doesn't let us have the audio yet: again a little later, for as long as the connection is wanted. (On audioQueue.)
    private func later(_ why: String, _ error: Error) {
        tries += 1
        let wait = min(15, pow(2, Double(tries - 1)))
        DebugLog.shared.add("No audio (\(why)): \((error as NSError).code), again in \(Int(wait)) s")
        if !interrupted { tell(.audio(Self.words(error))) }
        let job = DispatchWorkItem { [weak self] in self?.again(fresh: true, why) }
        retry?.cancel(); retry = job
        audioQueue.asyncAfter(deadline: .now() + wait, execute: job)
    }

    private func sameEngine() throws {
        // The players stop with the engine: they begin again with the next packets
        for s in speakers.values { empty(s) }
        if tapped { try listen() }
        try careful { engine.prepare(); try engine.start() }
    }

    private func empty(_ s: Speaker) {
        _ = TSCareful { s.node.stop() }
        s.round += 1; s.queued = 0; s.lastPacket = -1; s.behind = false
    }

    /// Sets up turning microphone buffers of [inputFormat] into Opus frames (also used by the tests).
    func configureCapture(inputFormat: AVAudioFormat) throws {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { throw TSProtoError("The microphone isn't available") }
        let made = try Opus.Encoder(bitrate: 32000)
        micLock.lock()
        encoder = made
        converter = nil      // made for the first buffer, whatever form it comes in
        pending.removeAll(); cleaned = 0
        micLock.unlock()
    }

    /// Runs the engine without any audio hardware, rendering on request (for the tests); see `render`.
    func startManualRendering() throws {
        if running { return }
        manual = true; started = true
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        // The mixer must be wired to the output before the engine starts, or players attached later have no chain to run in
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)
        audioQueue.sync { wire() }
        engine.prepare()
        try engine.start()
        running = true
    }

    /// Pulls [frames] samples of what would be played (manual rendering only).
    func render(frames: Int) throws -> [Float] {
        guard let buf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(frames)) else { return [] }
        let status = try engine.renderOffline(AVAudioFrameCount(frames), to: buf)
        guard status == .success || status == .insufficientDataFromInputNode, let ch = buf.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: ch, count: Int(buf.frameLength)))
    }

    /// Waits until the playback queue has handled everything sent so far (for the tests).
    func drain() { audioQueue.sync {} }

    /// How many people have a player of their own now (for the tests).
    var playerCount: Int { audioQueue.sync { speakers.count } }

    /// The engine stops as it does when something takes the audio (for the tests).
    func debugStopEngine() { audioQueue.sync { engine.stop() } }
    func debugStartEngine() throws { try audioQueue.sync { for s in speakers.values { empty(s) }; try engine.start() } }

    /// The server is gone for now: nobody is heard and nothing is sent. The audio itself stays on, or iOS would put the app
    /// to sleep in the background before it has connected again.
    func hold() {
        setGate(allowed: false, held: false)
        lock.lock(); volumes.removeAll(); lock.unlock()    // people come back with new numbers
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            for s in self.speakers.values { self.empty(s); _ = TSCareful { self.engine.detach(s.node) } }
            self.speakers.removeAll()
        }
    }

    func stop() {
        guard started else { return }
        started = false
        wish += 1
        unwatchAudioChanges()
        running = false
        lock.lock(); volumes.removeAll(); lock.unlock()
        // In its turn: a start that is still under way ends first, and the main thread doesn't wait for either
        audioQueue.async {
            self.running = false
            self.retry?.cancel(); self.retry = nil
            self.interrupted = false
            self.takeDown()
            self.micLock.lock(); self.pending.removeAll(); self.cleaned = 0; self.wasTransmitting = false; self.micLock.unlock()
            self.updateScreenAtEar()
            if self.manual { return }
            // Letting go of the audio at once would cut off the sound that says you left
            self.audioQueue.asyncAfter(deadline: .now() + 1.2) {
                if self.running { return }
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                Self.prepareSession()
            }
        }
    }

    // MARK: Microphone

    func captured(_ buffer: AVAudioPCMBuffer) {
        // Level of what the microphone hears (also for the settings' meter)
        var peak: Float = 0
        if let ch = buffer.floatChannelData?[0] {
            var sum: Float = 0
            let n = Int(buffer.frameLength), step = buffer.stride
            for i in 0..<n { sum += ch[i * step] * ch[i * step] }
            peak = n > 0 ? (sum / Float(n)).squareRoot() : 0
        }
        lock.lock()
        let level = peak * micGain
        let now = Date()
        if level >= threshold { lastLoud = now }
        let on: Bool
        switch activation {
        case .always: on = allowed
        case .push: on = allowed && held
        case .voice: on = allowed && (held || now.timeIntervalSince(lastLoud) < tailSeconds)
        }
        let gain = micGain
        let mayStream = allowed
        lock.unlock()
        self.level = level
        let toStream = mayStream ? onMicrophone : nil

        var frames = [[UInt8]](), stopped = false, forStream: [Int16]?
        micLock.lock()
        if on {
            wasTransmitting = true
            frames = encode(buffer, gain: gain)
        } else {
            if wasTransmitting { wasTransmitting = false; pending.removeAll(); cleaned = 0; stopped = true }
            // Not talking in the channel: a camera stream with sound hears the microphone instead (never both)
            if toStream != nil { forStream = samples(of: buffer, gain: gain) }
        }
        micLock.unlock()
        // Told outside the lock: they may ask something of us
        if stopped { onStopped?() }
        if let heard = forStream { toStream?(heard) }
        if let send = onFrame { frames.forEach(send) }
    }

    /// What a microphone buffer completes of 20 ms Opus frames. (Behind micLock.)
    private func encode(_ buffer: AVAudioPCMBuffer, gain: Float) -> [[UInt8]] {
        guard let encoder = encoder, let fresh = samples(of: buffer, gain: gain) else { return [] }
        pending.append(contentsOf: fresh)
        // The AI noise removal works through what has come in, 10 ms at a time, before it is encoded
        if let remover = denoiser {
            let whole = (pending.count - cleaned) / NoiseRemover.frame * NoiseRemover.frame
            if whole > 0 { remover.process(&pending, from: cleaned, count: whole); cleaned += whole }
        } else {
            cleaned = pending.count
        }
        var out = [[UInt8]]()
        while pending.count >= Opus.frameSamples, cleaned >= Opus.frameSamples {
            let frame = Array(pending.prefix(Opus.frameSamples))
            pending.removeFirst(Opus.frameSamples)
            cleaned -= Opus.frameSamples
            if let packet = try? encoder.encode(frame), !packet.isEmpty { out.append(packet) }
        }
        return out
    }

    /// What the microphone hears (48 kHz) while it is on but we aren't talking in the channel, for a camera stream with
    /// sound. Called on the audio thread.
    @Guarded var onMicrophone: (([Int16]) -> Void)? = nil

    /// A phone that cleans the microphone can hand over more than two channels: the voice is the first.
    private static func voice(in buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format.channelCount > 2 else { return buffer }
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: max(1, buffer.frameLength)),
              let from = buffer.floatChannelData?[0], let to = out.floatChannelData?[0] else { return nil }
        out.frameLength = buffer.frameLength
        let step = buffer.stride
        for i in 0..<Int(buffer.frameLength) { to[i] = from[i * step] }
        return out
    }

    /// A microphone buffer as 48 kHz samples, [gain] times as loud. (Behind micLock.)
    private func samples(of buffer: AVAudioPCMBuffer, gain: Float) -> [Int16]? {
        guard let buffer = Self.voice(in: buffer), buffer.frameLength > 0 else { return nil }
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let conv = converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        conv.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let ch = out.floatChannelData?[0] else { return nil }
        var result = [Int16]()
        result.reserveCapacity(Int(out.frameLength))
        for i in 0..<Int(out.frameLength) { result.append(Int16(max(-1, min(1, ch[i] * gain)) * 32767)) }
        return result
    }

    /// The voices' mixer in its place, and a watched stream's sound when there is one. (On audioQueue.)
    private func wire() {
        if voices.engine == nil {
            engine.attach(voices)
            engine.connect(voices, to: engine.mainMixerNode, format: format)
            voices.outputVolume = heardAtAll ? 1 : 0
        }
        if let fill = streamFill, streamNode == nil { attachStream(fill) }
    }

    // MARK: A watched stream's sound

    /// Writes the next [Int] samples (mono, 48 kHz) to the pointer; false: there is nothing to play.
    typealias Fill = (UnsafeMutablePointer<Int16>, Int) -> Bool
    private var streamFill: Fill?
    private var streamNode: AVAudioSourceNode?
    private var streamLoud: Float = 1

    /// How loud the stream is, 0 to 1 (0: silent, but it keeps up with the picture).
    var streamVolume: Float = 1 { didSet { let v = streamVolume; audioQueue.async { self.streamLoud = v; self.streamNode?.volume = v } } }
    /// Called when the audio was interrupted and starts again, perhaps on another thread.
    @Guarded var onRestart: (() -> Void)? = nil

    /// Plays a stream's sound with the voices, through the one engine: a second one in the app would fight it for the
    /// microphone and the speaker, and echo cancellation wouldn't know the stream's sound. nil: no stream any more.
    func playStream(_ fill: Fill?) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            if let old = self.streamNode { _ = TSCareful { self.engine.detach(old) }; self.streamNode = nil }
            self.streamFill = fill
            if let fill = fill, self.running, let why = TSCareful({ self.attachStream(fill) }) { DebugLog.shared.add("Stream sound: \(why)") }
        }
    }

    /// Room for a piece of sound, made once: the audio thread mustn't ask for memory.
    private final class Room {
        static let most = 8192
        let samples = UnsafeMutablePointer<Int16>.allocate(capacity: most)
        deinit { samples.deallocate() }
    }

    private func attachStream(_ fill: @escaping Fill) {
        let room = Room()
        let node = AVAudioSourceNode(format: format) { silent, _, frames, list in
            let n = Int(frames)
            let out = UnsafeMutableAudioBufferListPointer(list)
            let real = n <= Room.most && fill(room.samples, n)
            for buffer in out {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                if real { for i in 0..<n { data[i] = Float(room.samples[i]) / 32768 } } else { for i in 0..<n { data[i] = 0 } }
            }
            if !real { silent.pointee = true }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        node.volume = streamLoud
        streamNode = node
    }

    // MARK: Other people

    /// A short head start (two frames = 40 ms) smooths out the network's uneven arrival.
    private static let headStart = 2
    /// Sound that comes in one go after the network stood still would leave us behind for good: past `mostWaiting` frames
    /// (0.6 s) new ones are left out until only `caughtUp` wait.
    static let mostWaiting = 30, caughtUp = 6
    /// Someone not heard for this long gives their player back.
    private static let quietFor: TimeInterval = 120

    /// A voice packet from [clientId]; an empty one means they stopped.
    func play(clientId: Int, packetId: Int, opus: [UInt8]) {
        audioQueue.async { [weak self] in
            guard let self = self, self.running else { return }
            // A phone call has the audio: a player started now would end the app, and sound kept for later would pile up
            guard self.engine.isRunning, !self.interrupted else {
                if !self.interrupted, self.retry == nil { self.again("the engine stood still") }
                return
            }
            if opus.isEmpty {
                if let s = self.speakers[clientId] { s.lastPacket = -1; if s.queued > 0 { self.begin(s) } }
                return
            }
            guard let speaker = self.speakers[clientId] ?? self.newSpeaker(clientId) else { return }
            speaker.heard = Date()
            // Packets that come late or twice are dropped (the numbers wrap at 65536)
            if speaker.lastPacket >= 0 {
                let diff = (packetId - speaker.lastPacket) & 0xffff
                if diff == 0 || diff > 0x8000 { return }
            }
            speaker.lastPacket = packetId
            guard let samples = try? speaker.decoder.decode(opus), !samples.isEmpty else { return }
            if speaker.queued >= Self.mostWaiting { speaker.behind = true } else if speaker.queued <= Self.caughtUp { speaker.behind = false }
            if speaker.behind { return }
            guard let buf = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(samples.count)), let out = buf.floatChannelData?[0] else { return }
            buf.frameLength = AVAudioFrameCount(samples.count)
            self.lock.lock(); let own = self.volumes[clientId] ?? 1; self.lock.unlock()
            let gain = own * self.voiceVolume
            if gain == 1 { samples.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: samples.count) } }
            else { for i in 0..<samples.count { out[i] = Self.louder(samples[i], gain) } }
            speaker.queued += 1
            let round = speaker.round
            speaker.node.scheduleBuffer(buf, completionCallbackType: .dataRendered) { [weak self, weak speaker] _ in
                self?.audioQueue.async {
                    guard let s = speaker, s.round == round else { return }
                    s.queued = max(0, s.queued - 1)
                    if s.queued == 0 { s.node.pause() }    // the next words get their head start again
                }
            }
            if speaker.queued >= Self.headStart { self.begin(speaker) }
        }
    }

    private func begin(_ s: Speaker) {
        guard !s.node.isPlaying else { return }
        if let why = TSCareful({ s.node.play() }) { DebugLog.shared.add("A voice couldn't start: \(why)"); empty(s) }
    }

    private func newSpeaker(_ clientId: Int) -> Speaker? {
        for (id, s) in speakers where s.queued == 0 && Date().timeIntervalSince(s.heard) > Self.quietFor {
            _ = TSCareful { engine.detach(s.node) }
            speakers[id] = nil
        }
        guard let d = try? Opus.Decoder() else { return nil }
        let s = Speaker(decoder: d)
        if let why = TSCareful({ self.engine.attach(s.node); self.engine.connect(s.node, to: self.voices, format: self.format) }) {
            DebugLog.shared.add("No player for a voice: \(why)")
            return nil
        }
        speakers[clientId] = s
        return s
    }
}
