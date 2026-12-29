import AVFoundation
import Foundation
import TSProto
import UIKit

/// The microphone and speaker side of a call: our voice out as Opus frames, other people's voices in.
final class VoiceEngine {
    /// Called for each Opus frame to send (on an audio thread).
    var onFrame: (([UInt8]) -> Void)?
    /// Called once when talking stops.
    var onStopped: (() -> Void)?
    /// A phone call (or Siri, an alarm) took the audio (true), or gave it back (false).
    var onInterruption: ((Bool) -> Void)?

    private let engine = AVAudioEngine()
    /// Everyone's voices together: the voice volume and "sound off" are for them, not for a stream being watched.
    private let voices = AVAudioMixerNode()
    private let audioQueue = DispatchQueue(label: "voice-audio")
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Opus.sampleRate, channels: 1, interleaved: false)!

    // Capture
    private var encoder: Opus.Encoder?
    private var converter: AVAudioConverter?
    private var pending = [Int16]()
    private var cleaned = 0               // how much of `pending` the noise removal has been through
    private var denoiser: NoiseRemover?
    /// RNNoise on the microphone (in addition to the phone's own noise removal).
    var aiNoiseRemoval = false {
        didSet {
            guard aiNoiseRemoval != oldValue else { return }
            lock.lock(); denoiser = aiNoiseRemoval ? NoiseRemover() : nil; cleaned = 0; lock.unlock()
            DebugLog.shared.add("AI noise removal \(aiNoiseRemoval ? (denoiser == nil ? "couldn't start" : "on") : "off")")
        }
    }
    private let lock = NSLock()
    private var wasTransmitting = false

    // Playback
    private final class Speaker {
        let node = AVAudioPlayerNode()
        let decoder: Opus.Decoder
        var lastPacket = -1
        var queued = 0
        init(decoder: Opus.Decoder) { self.decoder = decoder }
    }
    private var speakers = [Int: Speaker]()
    private(set) var running = false
    private var tapped = false
    var outputMuted = false { didSet { voices.outputVolume = outputMuted ? 0 : voiceVolume } }

    /// Where voices play: as media (loudspeaker, follows the volume buttons), like a phone call (echo-cancelled), or
    /// held at your ear (the earpiece).
    enum PlaybackMode: String, Codable, CaseIterable { case media = "Media", call = "Phone call", ear = "At your ear" }

    var playbackMode = PlaybackMode.media
    /// Headphones and Bluetooth are used when connected (off: always the phone's own speaker or earpiece).
    var useHeadphones = true
    /// The phone's own noise removal, echo cancellation and gain control on the microphone.
    var noiseRemoval = false

    /// The category, mode and options for [mode] (also used by the tests).
    static func sessionSetup(mode: PlaybackMode, capture: Bool, headphones: Bool, noiseRemoval: Bool)
        -> (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions) {
        var o: AVAudioSession.CategoryOptions = []
        switch mode {
        case .media:
            if !capture { return (.playback, .default, []) }
            if headphones { o.insert(.allowBluetoothA2DP) }
            o.insert(.defaultToSpeaker)
            return (.playAndRecord, noiseRemoval ? .voiceChat : .default, o)
        case .call:
            if headphones { o.insert(.allowBluetooth) }
            o.insert(.defaultToSpeaker)
            return (.playAndRecord, .voiceChat, o)
        case .ear:
            if headphones { o.insert(.allowBluetooth) }
            return (.playAndRecord, .voiceChat, o)
        }
    }

    /// How talking starts: by the voice itself (with a level and a hang time), by holding the button, or always.
    enum Activation: String, Codable { case voice, push, always }

    private var allowed = false      // not muted, not deafened
    private var held = false         // the push-to-talk button is down
    private var activation = Activation.voice
    private var threshold: Float = 0.01
    private var tailSeconds = 0.6
    private var micGain: Float = 1
    private var lastLoud = Date.distantPast
    private(set) var level: Float = 0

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
    func setVolume(clientId: Int, volume: Float) {
        lock.lock(); volumes[clientId] = volume; lock.unlock()
        audioQueue.async { [weak self] in self?.speakers[clientId]?.node.volume = volume }
    }

    /// Used by the tests: sending on or off, whatever the mode.
    func setTransmitting(_ on: Bool) { setGate(allowed: on, held: on) }

    var voiceVolume: Float = 1 { didSet { voices.outputVolume = outputMuted ? 0 : voiceVolume } }

    // MARK: Start and stop

    func requestPermission(_ done: @escaping (Bool) -> Void) {
        AVAudioSession.sharedInstance().requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
    }

    /// [capture] false: listening only (no microphone access). The engine still runs, which also keeps the app alive
    /// in the background while a call is on.
    func start(capture: Bool = true) throws {
        if running { return }
        let session = AVAudioSession.sharedInstance()
        let setup = Self.sessionSetup(mode: playbackMode, capture: capture || playbackMode == .ear,
                                      headphones: useHeadphones, noiseRemoval: noiseRemoval)
        try session.setCategory(setup.0, mode: setup.1, options: setup.2)
        try session.setPreferredSampleRate(48000)
        try session.setActive(true)
        applyOutputPort()
        DebugLog.shared.add("Audio started: \(playbackMode.rawValue), capture \(capture), headphones \(useHeadphones), noise removal \(noiseRemoval), output \(session.currentRoute.outputs.map { $0.portType.rawValue })")

        if capture {
            let input = engine.inputNode
            // The phone's own noise removal, echo cancellation and gain control; if it can't start, the plain microphone is used
            if noiseRemoval { try? input.setVoiceProcessingEnabled(true) }
            let inFormat = input.outputFormat(forBus: 0)
            try configureCapture(inputFormat: inFormat)
            input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, _ in
                self?.captured(buffer)
            }
            tapped = true
        }
        audioQueue.sync { wire() }
        engine.prepare()
        try engine.start()
        running = true
        watchAudioChanges()
        updateScreenAtEar()
    }

    /// Without headphones: the loudspeaker (media, call) or the earpiece (at your ear), whatever is connected.
    func applyOutputPort() {
        let session = AVAudioSession.sharedInstance()
        guard session.category == .playAndRecord else { return }
        let connected = session.currentRoute.outputs.contains {
            [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio, .airPlay].contains($0.portType)
        }
        if connected && useHeadphones { try? session.overrideOutputAudioPort(.none); return }
        try? session.overrideOutputAudioPort(playbackMode == .ear ? .none : .speaker)
    }

    /// The screen goes off at the ear only while the earpiece plays, so a cheek can't press anything.
    static func screenOffAtEar(running: Bool, mode: PlaybackMode, outputs: [AVAudioSession.Port]) -> Bool {
        running && mode == .ear && outputs.contains(.builtInReceiver)
    }

    /// Always decided on the main thread from how things are then: the sound stops and the route changes on others.
    private func updateScreenAtEar() {
        DispatchQueue.main.async { [weak self] in
            let on = self.map { e in
                Self.screenOffAtEar(running: e.running, mode: e.playbackMode, outputs: AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType })
            } ?? false
            if UIDevice.current.isProximityMonitoringEnabled != on { UIDevice.current.isProximityMonitoringEnabled = on }
        }
    }

    /// A new mode takes effect at once while a call is on.
    func changePlayback(mode: PlaybackMode, headphones: Bool, noise: Bool) {
        let changed = mode != playbackMode || headphones != useHeadphones || noise != noiseRemoval
        playbackMode = mode; useHeadphones = headphones; noiseRemoval = noise
        guard changed, running, !engine.isInManualRenderingMode else { return }
        let setup = Self.sessionSetup(mode: mode, capture: tapped || mode == .ear, headphones: headphones, noiseRemoval: noise)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(setup.0, mode: setup.1, options: setup.2)
        applyOutputPort()
        updateScreenAtEar()
    }

    // MARK: Phone calls, headphones, Siri

    private var observers = [NSObjectProtocol]()

    private func watchAudioChanges() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self = self,
                  let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            DebugLog.shared.add("Audio interruption \(type == .began ? "began" : "ended")")
            self.onInterruption?(type == .began)
            guard self.running, type == .ended else { return }
            self.recover()   // the call (or Siri, or an alarm) is over: take the audio back
        })
        // Headphones plugged or pulled, Bluetooth on or off: the engine stops itself and needs a restart
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self = self, self.running else { return }
            DebugLog.shared.add("Audio route or engine changed: \(AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue })")
            self.recover()
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateScreenAtEar()
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.running else { return }
            self.recover()
        })
    }

    private func unwatchAudioChanges() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    /// Brings the audio back after something interrupted it. The speakers' players stop with the engine, so they
    /// start again on the next packet.
    func recover() {
        guard running else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        applyOutputPort()
        // A new microphone (headphones, Bluetooth) can have another sample rate; a tap made for the old one would crash
        if tapped {
            engine.inputNode.removeTap(onBus: 0)
            let inFormat = engine.inputNode.outputFormat(forBus: 0)
            lock.lock(); pending.removeAll(); cleaned = 0; lock.unlock()
            if (try? configureCapture(inputFormat: inFormat)) != nil {
                engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, _ in
                    self?.captured(buffer)
                }
            } else {
                tapped = false
            }
        }
        audioQueue.async { [weak self] in
            guard let self = self, self.running else { return }
            if !self.engine.isRunning {
                self.onRestart?()
                self.engine.prepare()
                try? self.engine.start()
            }
            for s in self.speakers.values { s.queued = 0; s.lastPacket = -1 }
        }
    }

    /// Sets up turning microphone buffers of [inputFormat] into Opus frames (also used by the tests).
    func configureCapture(inputFormat: AVAudioFormat) throws {
        encoder = try Opus.Encoder(bitrate: 32000)
        guard inputFormat.sampleRate > 0, let conv = AVAudioConverter(from: inputFormat, to: format) else {
            throw TSProtoError("The microphone isn't available")
        }
        converter = conv
        pending.removeAll(); cleaned = 0
    }

    /// Runs the engine without any audio hardware, rendering on request (for the tests); see `render`.
    func startManualRendering() throws {
        if running { return }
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

    func stop() {
        guard running else { return }
        unwatchAudioChanges()
        if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
        // On the queue that adds people to the engine, so the two never change it at once
        audioQueue.sync {
            for s in speakers.values { s.node.stop(); engine.detach(s.node) }
            speakers.removeAll()
            if let n = streamNode { engine.detach(n); streamNode = nil }   // `wire` puts it back
        }
        engine.stop()
        running = false
        updateScreenAtEar()
        pending.removeAll(); cleaned = 0
        wasTransmitting = false
        // Letting go of the audio at once would cut off the sound that says you left
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if let e = self, e.running { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: Microphone

    func captured(_ buffer: AVAudioPCMBuffer) {
        // Level of what the microphone hears (also for the settings' meter)
        var peak: Float = 0
        if let ch = buffer.floatChannelData?[0] {
            var sum: Float = 0
            let n = Int(buffer.frameLength)
            for i in 0..<n { sum += ch[i] * ch[i] }
            peak = n > 0 ? (sum / Float(n)).squareRoot() : 0
        }
        lock.lock()
        let level = peak * micGain
        self.level = level
        let now = Date()
        if level >= threshold { lastLoud = now }
        let on: Bool
        switch activation {
        case .always: on = allowed
        case .push: on = allowed && held
        case .voice: on = allowed && (held || now.timeIntervalSince(lastLoud) < tailSeconds)
        }
        let gain = micGain
        let toStream = allowed ? _onMicrophone : nil
        lock.unlock()
        if !on {
            if wasTransmitting { wasTransmitting = false; pending.removeAll(); cleaned = 0; onStopped?() }
            // Not talking in the channel: a camera stream with sound hears the microphone instead (never both)
            if let toStream = toStream, let heard = samples(of: buffer, gain: gain) { toStream(heard) }
            return
        }
        wasTransmitting = true
        guard let encoder = encoder, let fresh = samples(of: buffer, gain: gain) else { return }
        pending.append(contentsOf: fresh)
        // The AI noise removal works through what has come in, 10 ms at a time, before it is encoded
        lock.lock(); let remover = denoiser; lock.unlock()
        if let remover = remover {
            let whole = (pending.count - cleaned) / NoiseRemover.frame * NoiseRemover.frame
            if whole > 0 { remover.process(&pending, from: cleaned, count: whole); cleaned += whole }
        } else {
            cleaned = pending.count
        }
        while pending.count >= Opus.frameSamples, cleaned >= Opus.frameSamples {
            let frame = Array(pending.prefix(Opus.frameSamples))
            pending.removeFirst(Opus.frameSamples)
            cleaned -= Opus.frameSamples
            if let packet = try? encoder.encode(frame), !packet.isEmpty { onFrame?(packet) }
        }
    }

    private var _onMicrophone: (([Int16]) -> Void)?
    /// What the microphone hears (48 kHz) while it is on but we aren't talking in the channel, for a camera stream with
    /// sound. Called on the audio thread.
    var onMicrophone: (([Int16]) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _onMicrophone }
        set { lock.lock(); _onMicrophone = newValue; lock.unlock() }
    }

    /// A microphone buffer as 48 kHz samples, [gain] times as loud.
    private func samples(of buffer: AVAudioPCMBuffer, gain: Float) -> [Int16]? {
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

    /// The voices' mixer in its place, and a watched stream's sound when there is one.
    private func wire() {
        if voices.engine == nil {
            engine.attach(voices)
            engine.connect(voices, to: engine.mainMixerNode, format: format)
            voices.outputVolume = outputMuted ? 0 : voiceVolume
        }
        if let fill = streamFill, streamNode == nil { attachStream(fill) }
    }

    // MARK: A watched stream's sound

    /// Writes the next [Int] samples (mono, 48 kHz) to the pointer; false: there is nothing to play.
    typealias Fill = (UnsafeMutablePointer<Int16>, Int) -> Bool
    private var streamFill: Fill?
    private var streamNode: AVAudioSourceNode?

    /// How loud the stream is, 0 to 1 (0: silent, but it keeps up with the picture).
    var streamVolume: Float = 1 { didSet { let v = streamVolume; audioQueue.async { self.streamNode?.volume = v } } }
    /// Called when the audio was interrupted and starts again, perhaps on another thread.
    var onRestart: (() -> Void)?

    /// Plays a stream's sound with the voices, through the one engine: a second one in the app would fight it for the
    /// microphone and the speaker, and echo cancellation wouldn't know the stream's sound. nil: no stream any more.
    func playStream(_ fill: Fill?) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            if let old = self.streamNode { self.engine.detach(old); self.streamNode = nil }
            self.streamFill = fill
            if let fill = fill, self.running { self.attachStream(fill) }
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
        node.volume = streamVolume
        streamNode = node
    }

    // MARK: Other people

    /// A voice packet from [clientId]; an empty one means they stopped.
    func play(clientId: Int, packetId: Int, opus: [UInt8]) {
        audioQueue.async { [weak self] in
            guard let self = self, self.running else { return }
            if opus.isEmpty {
                if let s = self.speakers[clientId] { s.lastPacket = -1; if !s.node.isPlaying, s.queued > 0 { s.node.play() } }
                return
            }
            let speaker: Speaker
            if let s = self.speakers[clientId] { speaker = s } else {
                guard let d = try? Opus.Decoder() else { return }
                let s = Speaker(decoder: d)
                self.engine.attach(s.node)
                self.engine.connect(s.node, to: self.voices, format: self.format)
                self.speakers[clientId] = s
                self.lock.lock(); let v = self.volumes[clientId]; self.lock.unlock()
                if let v = v { s.node.volume = v }
                speaker = s
            }
            // Packets that come late or twice are dropped (the numbers wrap at 65536)
            if speaker.lastPacket >= 0 {
                let diff = (packetId - speaker.lastPacket) & 0xffff
                if diff == 0 || diff > 0x8000 { return }
            }
            speaker.lastPacket = packetId
            guard let samples = try? speaker.decoder.decode(opus), !samples.isEmpty,
                  let buf = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
            buf.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { src in buf.floatChannelData![0].update(from: src.baseAddress!, count: samples.count) }
            speaker.queued += 1
            speaker.node.scheduleBuffer(buf) { [weak self, weak speaker] in
                self?.audioQueue.async { if let sp = speaker { sp.queued = max(0, sp.queued - 1) } }
            }
            // A short head start (two frames = 40 ms) smooths out the network's uneven arrival
            if !speaker.node.isPlaying && speaker.queued >= 2 { speaker.node.play() }
        }
    }
}
