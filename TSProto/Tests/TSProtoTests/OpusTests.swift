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
        for f in 0..<50 {
            let packet = try enc.encode(sine(frame: f))
            sizes.append(packet.count)
            XCTAssertFalse(packet.isEmpty, "frame \(f) gave no packet")
            decoded += try dec.decode(packet)
        }
        print("OPUS packet sizes: min \(sizes.min()!) max \(sizes.max()!); decoded samples \(decoded.count)")
        XCTAssertEqual(decoded.count, 50 * Opus.frameSamples)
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
