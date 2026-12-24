import XCTest
import AVFoundation
import TSProto
@testable import Teamsheep

/// Other people's voices: Opus packets in, sound out (rendered without audio hardware).
final class VoicePlaybackTests: XCTestCase {
    private func packets(_ count: Int) throws -> [[UInt8]] {
        let enc = try Opus.Encoder(bitrate: 32000)
        return try (0..<count).map { f in
            try enc.encode((0..<Opus.frameSamples).map { i in
                Int16(12000 * sin(2 * Double.pi * 440 * Double(f * Opus.frameSamples + i) / Opus.sampleRate))
            })
        }
    }

    private func tone(_ samples: [Float]) -> (hz: Double, rms: Float) {
        let rms = sqrt(samples.map { $0 * $0 }.reduce(0, +) / Float(max(1, samples.count)))
        var crossings = 0
        for i in 1..<max(1, samples.count) where (samples[i - 1] < 0) != (samples[i] < 0) { crossings += 1 }
        return (Double(crossings) / 2 / (Double(samples.count) / 48000), rms)
    }

    func testAVoiceIsHeard() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        for (i, p) in try packets(40).enumerated() { e.play(clientId: 7, packetId: i, opus: p) }
        e.play(clientId: 7, packetId: 40, opus: [])
        e.drain()
        var heard = [Float]()
        for _ in 0..<50 { heard += try e.render(frames: 960) }
        XCTAssertEqual(heard.count, 50 * 960)
        let loud = heard.enumerated().filter { abs($0.element) > 0.05 }.map { $0.offset }
        XCTAssertGreaterThan(loud.count, 15000, "only \(loud.count) loud samples")
        // The middle of the sound is the tone
        let first = loud.first!
        let t = tone(Array(heard[(first + 4800)..<(first + 14400)]))
        XCTAssertEqual(t.hz, 440, accuracy: 25)
        XCTAssertGreaterThan(t.rms, 0.1)
    }

    func testLatePacketsAndRepeatsAreDropped() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        let all = try packets(10)
        e.play(clientId: 1, packetId: 100, opus: all[0])
        e.play(clientId: 1, packetId: 101, opus: all[1])
        e.play(clientId: 1, packetId: 101, opus: all[1])   // twice
        e.play(clientId: 1, packetId: 99, opus: all[2])    // late
        e.play(clientId: 1, packetId: 102, opus: all[3])
        e.drain()
        var n = 0
        for _ in 0..<10 { n += try e.render(frames: 960).filter { abs($0) > 0.05 }.count }
        // three packets played (100, 101, 102): about 3 x 960 samples of sound, not five
        XCTAssertLessThan(n, 4 * 960)
        XCTAssertGreaterThan(n, 2 * 960 - 800)
    }

    func testPacketNumbersWrapAround() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        let all = try packets(6)
        for (k, id) in [65534, 65535, 0, 1, 2, 3].enumerated() { e.play(clientId: 2, packetId: id, opus: all[k]) }
        e.drain()
        var n = 0
        for _ in 0..<12 { n += try e.render(frames: 960).filter { abs($0) > 0.05 }.count }
        XCTAssertGreaterThan(n, 4 * 960, "packets after the wrap were dropped (\(n) loud samples)")
    }

    func testTwoPeopleAtOnceAreMixed() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        let all = try packets(20)
        for (i, p) in all.enumerated() { e.play(clientId: 1, packetId: i, opus: p); e.play(clientId: 2, packetId: i, opus: p) }
        e.drain()
        var heard = [Float]()
        for _ in 0..<30 { heard += try e.render(frames: 960) }
        XCTAssertGreaterThan(heard.filter { abs($0) > 0.05 }.count, 8000)
    }

    func testDeafenSilencesOutput() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        e.outputMuted = true
        for (i, p) in try packets(20).enumerated() { e.play(clientId: 3, packetId: i, opus: p) }
        e.drain()
        var heard = [Float]()
        for _ in 0..<30 { heard += try e.render(frames: 960) }
        XCTAssertEqual(heard.filter { abs($0) > 0.01 }.count, 0)
    }
}
