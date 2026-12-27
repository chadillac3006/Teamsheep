import Foundation
import AudioToolbox
import WebRTC

/// Collects the phone's sound as it arrives (mono 16-bit at whatever rate the phone plays at) and hands it out as
/// 10 ms pieces at 48 kHz, which is what WebRTC takes. Short of sound it hands out silence, so the stream keeps
/// its time.
final class AudioFeed {
    static let rate = 48000
    static let frame = 480
    /// More than this waiting (half a second) means the stream is behind: the oldest is dropped down to a quarter second.
    private let tooMuch = 24000, keep = 12000
    private let lock = NSLock()
    private var ready = [Int16]()
    // Resampling state: the last sample of the previous piece, and the position in the next one
    private var sourceRate = 0
    private var prev: Float = 0
    private var t = 0.0

    var queued: Int { lock.lock(); defer { lock.unlock() }; return ready.count }

    func push(_ samples: [Int16], rate: Int) {
        guard !samples.isEmpty, rate > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        if rate == Self.rate {
            ready.append(contentsOf: samples)
        } else {
            if rate != sourceRate { sourceRate = rate; t = 0; prev = Float(samples[0]) }
            let step = Double(rate) / Double(Self.rate)
            let n = samples.count
            // Linear interpolation over [prev] + samples
            while t < Double(n) {
                let i = Int(t), f = Float(t - Double(i))
                let a = i == 0 ? prev : Float(samples[i - 1])
                let b = Float(samples[i])
                ready.append(Int16(max(-32768, min(32767, a * (1 - f) + b * f))))
                t += step
            }
            t -= Double(n)
            prev = Float(samples[n - 1])
        }
        if ready.count > tooMuch { ready.removeFirst(ready.count - keep) }
    }

    /// Fills [frames] samples; returns how many of them are real sound (the rest is silence).
    @discardableResult
    func pull(into out: UnsafeMutablePointer<Int16>, frames: Int) -> Int {
        lock.lock(); defer { lock.unlock() }
        let n = min(frames, ready.count)
        for i in 0..<n { out[i] = ready[i] }
        if n > 0 { ready.removeFirst(n) }
        for i in n..<frames { out[i] = 0 }
        return n
    }

    func clear() { lock.lock(); ready.removeAll(); sourceRate = 0; lock.unlock() }
}

/// The sound card WebRTC uses for a screen share with the phone's sound: it "records" what the broadcast extension
/// sends instead of a microphone, and plays nothing (a share only sends). The audio session stays with VoiceEngine.
final class AppAudioDevice: NSObject, RTCAudioDevice {
    let feed = AudioFeed()
    /// How many 10 ms pieces were handed to WebRTC (for the tests).
    var delivered: Int { lock.lock(); defer { lock.unlock() }; return _delivered }
    var realFrames: Int { lock.lock(); defer { lock.unlock() }; return _real }
    private var _delivered = 0, _real = 0

    private var delegate: RTCAudioDeviceDelegate?
    private var thread: Thread?
    private let lock = NSLock()
    private var generation = 0   // each start and stop makes a new one; a delivery loop of an older one ends

    var deviceInputSampleRate: Double { Double(AudioFeed.rate) }
    var inputIOBufferDuration: TimeInterval { 0.01 }
    var inputNumberOfChannels: Int { 1 }
    var inputLatency: TimeInterval { 0 }
    var deviceOutputSampleRate: Double { Double(AudioFeed.rate) }
    var outputIOBufferDuration: TimeInterval { 0.01 }
    var outputNumberOfChannels: Int { 1 }
    var outputLatency: TimeInterval { 0 }

    private(set) var isInitialized = false
    private(set) var isPlayoutInitialized = false
    private(set) var isPlaying = false
    private(set) var isRecordingInitialized = false
    private(set) var isRecording = false

    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        self.delegate = delegate
        isInitialized = true
        return true
    }

    func terminateDevice() -> Bool {
        _ = stopRecording()
        delegate = nil
        isInitialized = false
        isPlayoutInitialized = false
        isRecordingInitialized = false
        return true
    }

    func initializePlayout() -> Bool { isPlayoutInitialized = true; return true }
    func startPlayout() -> Bool { isPlaying = true; return true }
    func stopPlayout() -> Bool { isPlaying = false; return true }
    func initializeRecording() -> Bool { isRecordingInitialized = true; return true }

    func startRecording() -> Bool {
        guard isInitialized, !isRecording else { return isRecording }
        isRecording = true
        lock.lock(); generation += 1; let mine = generation; lock.unlock()
        let t = Thread { [weak self] in self?.run(mine) }
        t.name = "teamsheep-app-audio"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
        return true
    }

    func stopRecording() -> Bool {
        lock.lock(); generation += 1; lock.unlock()
        thread = nil
        isRecording = false
        return true
    }

    /// Every 10 ms: the next piece of the phone's sound (or silence) goes to WebRTC.
    private func run(_ mine: Int) {
        var buffer = [Int16](repeating: 0, count: AudioFeed.frame)
        var next = DispatchTime.now()
        var sampleTime = 0.0
        while true {
            lock.lock(); let done = generation != mine; lock.unlock()
            if done { return }
            guard let delegate = delegate else { return }
            let real = buffer.withUnsafeMutableBufferPointer { feed.pull(into: $0.baseAddress!, frames: AudioFeed.frame) }
            buffer.withUnsafeMutableBytes { raw in
                var abl = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 1, mDataByteSize: UInt32(AudioFeed.frame * 2), mData: raw.baseAddress))
                var flags = AudioUnitRenderActionFlags()
                var stamp = AudioTimeStamp()
                stamp.mSampleTime = sampleTime
                stamp.mFlags = .sampleTimeValid
                _ = delegate.deliverRecordedData(&flags, &stamp, 0, UInt32(AudioFeed.frame), &abl, nil, nil)
            }
            sampleTime += Double(AudioFeed.frame)
            lock.lock(); _delivered += 1; if real > 0 { _real += 1 }; lock.unlock()
            next = next + .milliseconds(10)
            let nowN = DispatchTime.now().uptimeNanoseconds
            if next.uptimeNanoseconds > nowN {
                Thread.sleep(forTimeInterval: Double(next.uptimeNanoseconds - nowN) / 1e9)
            } else if nowN - next.uptimeNanoseconds > 200_000_000 {
                next = .now()   // far behind (the phone was busy): start the clock again
            }
        }
    }
}
