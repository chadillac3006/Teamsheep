import XCTest
import AVFoundation
import TSProto
@testable import Teamsheep

/// The microphone side: buffers of whatever shape the phone gives become 20 ms Opus frames at 48 kHz.
final class VoiceCaptureTests: XCTestCase {
    private func run(sampleRate: Double, channels: AVAudioChannelCount, seconds: Double) throws -> (frames: [[UInt8]], stopped: Int) {
        let engine = VoiceEngine()
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false)!
        try engine.configureCapture(inputFormat: format)
        var frames = [[UInt8]]()
        var stopped = 0
        engine.onFrame = { frames.append($0) }
        engine.onStopped = { stopped += 1 }
        engine.setTransmitting(true)
        let per = 1024
        var t = 0
        for _ in 0..<Int(seconds * sampleRate / Double(per)) {
            let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(per))!
            buf.frameLength = AVAudioFrameCount(per)
            for ch in 0..<Int(channels) {
                for i in 0..<per { buf.floatChannelData![ch][i] = Float(0.4 * sin(2 * Double.pi * 440 * Double(t + i) / sampleRate)) }
            }
            t += per
            engine.captured(buf)
        }
        engine.setTransmitting(false)
        let tail = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64)!
        tail.frameLength = 64
        engine.captured(tail)
        return (frames, stopped)
    }

    private func pitch(_ frames: [[UInt8]]) throws -> (hz: Double, rms: Float) {
        let dec = try Opus.Decoder()
        var out = [Float]()
        for f in frames { out += try dec.decode(f) }
        let tail = Array(out.suffix(9600))
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        var crossings = 0
        for i in 1..<tail.count where (tail[i - 1] < 0) != (tail[i] < 0) { crossings += 1 }
        return (Double(crossings) / 2 / 0.2, rms)
    }

    func testFortyFourOneMono() throws {
        let r = try run(sampleRate: 44100, channels: 1, seconds: 1.5)
        XCTAssertEqual(Double(r.frames.count), 75, accuracy: 6, "20 ms frames in 1.5 s")
        XCTAssertEqual(r.stopped, 1)
        let p = try pitch(r.frames)
        XCTAssertEqual(p.hz, 440, accuracy: 30); XCTAssertGreaterThan(p.rms, 0.1)
    }

    func testFortyEightMono() throws {
        let r = try run(sampleRate: 48000, channels: 1, seconds: 1.5)
        XCTAssertEqual(Double(r.frames.count), 75, accuracy: 6)
        let p = try pitch(r.frames)
        XCTAssertEqual(p.hz, 440, accuracy: 30)
    }

    func testStereoInputIsMixedDown() throws {
        let r = try run(sampleRate: 48000, channels: 2, seconds: 1.0)
        XCTAssertGreaterThan(r.frames.count, 40)
        XCTAssertEqual(try pitch(r.frames).hz, 440, accuracy: 30)
    }

    func testNothingIsSentWhileNotTalking() throws {
        let engine = VoiceEngine()
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
        try engine.configureCapture(inputFormat: format)
        engine.onFrame = { _ in XCTFail("sent while not talking") }
        engine.onStopped = { XCTFail("stopped without having started") }
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
        buf.frameLength = 960
        for _ in 0..<10 { engine.captured(buf) }
    }

    /// A camera stream with sound hears the microphone only while we aren't talking in the channel and it isn't muted.
    func testTheMicrophoneGoesToTheStreamOrTheChannelNeverBoth() throws {
        let engine = VoiceEngine()
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
        try engine.configureCapture(inputFormat: format)
        engine.configure(activation: .push, threshold: 0.01, tailMs: 0, micGain: 1)
        var toStream = 0, toChannel = 0
        engine.onMicrophone = { toStream += $0.count }
        engine.onFrame = { _ in toChannel += 1 }
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
        buf.frameLength = 960
        for i in 0..<960 { buf.floatChannelData![0][i] = 0.3 }
        func hear() { for _ in 0..<10 { engine.captured(buf) } }

        engine.setGate(allowed: true, held: false)
        hear()
        XCTAssertGreaterThan(toStream, 8000)
        XCTAssertEqual(toChannel, 0)
        let before = toStream
        engine.setGate(allowed: true, held: true)
        hear()
        XCTAssertEqual(toStream, before)
        XCTAssertGreaterThan(toChannel, 5)
        engine.setGate(allowed: false, held: false)
        hear()
        XCTAssertEqual(toStream, before, "muted: the stream hears nothing")
    }
}
