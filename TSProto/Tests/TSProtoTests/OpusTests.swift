import XCTest
@testable import TSProto

final class OpusTests: XCTestCase {
    private func sine(frame: Int, freq: Double = 440) -> [Int16] {
        (0..<Opus.frameSamples).map { i in
            let t = Double(frame * Opus.frameSamples + i) / Opus.sampleRate
            return Int16(12000 * sin(2 * Double.pi * freq * t))
        }
    }

    func testRoundTripKeepsTheTone() throws {
        let enc = try Opus.Encoder(bitrate: 32000)
        let dec = try Opus.Decoder()
        var decoded = [Float]()
        var sizes = [Int]()
        var counts = [Int]()
        for f in 0..<50 {
            let packet = try enc.encode(sine(frame: f))
            sizes.append(packet.count)
            let d = try dec.decode(packet)
            counts.append(d.count)
            decoded += d
        }
        let report = "OPUS sizes \(sizes.prefix(8)) decodedCounts \(counts.prefix(8)) total \(decoded.count)"
        guard decoded.count >= 9600 else { return XCTFail(report) }
        XCTAssertEqual(decoded.count, 50 * Opus.frameSamples - 120) // the codec drops 120 start-up samples
        // After the codec's start-up, the output is a loud tone at the right pitch: count its zero crossings
        let tail = Array(decoded[(decoded.count - 9600)...]) // the last 200 ms
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        XCTAssertGreaterThan(rms, 0.1)
        var crossings = 0
        for i in 1..<tail.count where (tail[i - 1] < 0) != (tail[i] < 0) { crossings += 1 }
        let hz = Double(crossings) / 2 / 0.2
        XCTAssertEqual(hz, 440, accuracy: 25)
        XCTAssertLessThan(sizes.max()!, 400)
    }

    func testSilenceIsSmall() throws {
        let enc = try Opus.Encoder()
        var last = 0
        for _ in 0..<10 { last = try enc.encode([Int16](repeating: 0, count: Opus.frameSamples)).count }
        XCTAssertLessThan(last, 40)
    }

    func testWrongFrameSizeIsRefused() throws {
        XCTAssertThrowsError(try Opus.Encoder().encode([1, 2, 3]))
    }
}
