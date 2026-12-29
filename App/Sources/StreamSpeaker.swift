import AudioToolbox
import Foundation
import WebRTC

/// The sound card WebRTC uses for a stream being watched: it only plays, and what it would play is fetched by the app's
/// own audio engine (`VoiceEngine.playStream`) each time the phone needs the next piece. WebRTC's own audio unit is
/// never started.
final class StreamSpeaker: NSObject, RTCAudioDevice {
    private let lock = NSLock()
    private var delegate: RTCAudioDeviceDelegate?
    private var playing = false
    private var time = 0.0

    let deviceInputSampleRate = 48000.0
    let inputIOBufferDuration: TimeInterval = 0.01
    let inputNumberOfChannels = 1
    let inputLatency: TimeInterval = 0
    let deviceOutputSampleRate = 48000.0
    let outputIOBufferDuration: TimeInterval = 0.01
    let outputNumberOfChannels = 1
    let outputLatency: TimeInterval = 0.02

    private(set) var isInitialized = false
    private(set) var isPlayoutInitialized = false
    private(set) var isRecordingInitialized = false
    var isPlaying: Bool { lock.lock(); defer { lock.unlock() }; return playing }
    let isRecording = false

    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        lock.lock(); self.delegate = delegate; lock.unlock()
        isInitialized = true
        return true
    }

    func terminateDevice() -> Bool {
        lock.lock(); delegate = nil; playing = false; lock.unlock()
        isInitialized = false; isPlayoutInitialized = false; isRecordingInitialized = false
        return true
    }

    func initializePlayout() -> Bool { isPlayoutInitialized = true; return true }
    func startPlayout() -> Bool { set(playing: true); return true }
    func stopPlayout() -> Bool { set(playing: false); isPlayoutInitialized = false; return true }
    // A viewer sends no sound
    func initializeRecording() -> Bool { isRecordingInitialized = true; return true }
    func startRecording() -> Bool { false }
    func stopRecording() -> Bool { true }

    private func set(playing on: Bool) { lock.lock(); playing = on; lock.unlock() }

    /// The next [frames] samples of the stream's sound (on the audio thread); false: no stream plays.
    func fetch(_ out: UnsafeMutablePointer<Int16>, _ frames: Int) -> Bool {
        lock.lock(); let d = playing ? delegate : nil; let at = time; time += Double(frames); lock.unlock()
        guard let d = d else { return false }
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 2), mData: UnsafeMutableRawPointer(out)))
        var flags = AudioUnitRenderActionFlags()
        var stamp = AudioTimeStamp()
        stamp.mSampleTime = at
        stamp.mHostTime = mach_absolute_time()
        stamp.mFlags = [.sampleTimeValid, .hostTimeValid]
        return d.getPlayoutData(&flags, &stamp, 0, UInt32(frames), &list) == noErr
    }

    /// The audio was interrupted: from here on another thread may fetch.
    func interrupted() {
        lock.lock(); let d = delegate; lock.unlock()
        d?.dispatchAsync { d?.notifyAudioOutputInterrupted() }
    }
}
