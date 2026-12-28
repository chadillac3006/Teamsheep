import XCTest
import AVFoundation
import TSProto
@testable import Teamsheep

final class CameraStateTests: XCTestCase {
    func testCameraStartsOff() {
        let e = StreamEngine()
        XCTAssertFalse(e.cameraOn)
        XCTAssertTrue(e.cameraFront)
        e.flipCamera() // does nothing while the camera is off
        XCTAssertTrue(e.cameraFront)
    }

    func testCameraStreamCommandCarriesKind() {
        let cmd = Streams.setup(name: "cam", kind: .camera, bitrateKbps: 2000, audio: false, returnCode: "rc")
        XCTAssertTrue(cmd.contains("type=1"), cmd)
    }
}

final class ShareOptionsTests: XCTestCase {
    func testSetupCarriesViewerLimit() {
        let cmd = Streams.setup(name: "s", kind: .screen, bitrateKbps: 6500, audio: false, viewerLimit: 5, returnCode: "rc")
        XCTAssertTrue(cmd.contains("viewer_limit=5"), cmd)
        XCTAssertTrue(cmd.contains("bitrate=6500"), cmd)
    }

    func testOptionsRoundTrip() {
        let d = UserDefaults(suiteName: "opts-test")!
        d.removePersistentDomain(forName: "opts-test")
        var o = ShareOptions(); o.height = 1080; o.fps = 60; o.bitrateKbps = 8000
        o.save(d)
        XCTAssertEqual(ShareOptions.load(d), o)
    }

    func testSuggestedBitrateGrowsWithQuality() {
        XCTAssertLessThan(ShareOptions.suggestedKbps(height: 480, fps: 30), ShareOptions.suggestedKbps(height: 1080, fps: 30))
        XCTAssertGreaterThan(ShareOptions.suggestedKbps(height: 720, fps: 60), ShareOptions.suggestedKbps(height: 720, fps: 30))
    }
}

final class AvatarPrepTests: XCTestCase {
    func testVersionsAreSmallSquareJpegs() {
        let size = CGSize(width: 1200, height: 800)
        let img = UIGraphicsImageRenderer(size: size).image { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(origin: .zero, size: size))
        }
        let v = AvatarPicker.versions(of: img)
        XCTAssertEqual(v.count, 4)
        for d in v {
            XCTAssertEqual(Array(d.prefix(3)), [0xff, 0xd8, 0xff])
            XCTAssertLessThan(d.count, 200_000)
        }
        XCTAssertLessThanOrEqual(v.last!.count, v.first!.count)
        let first = UIImage(data: v[0])!
        XCTAssertEqual(first.size.width * first.scale, 320, accuracy: 1)
        XCTAssertEqual(first.size.height * first.scale, 320, accuracy: 1)
    }
}

final class SoundTests: XCTestCase {
    func testEveryEventMakesAValidWav() {
        for e in SoundEvent.allCases {
            let d = SoundPlayer.wav(e.notes)
            XCTAssertEqual(String(decoding: d.prefix(4), as: UTF8.self), "RIFF")
            XCTAssertEqual(String(decoding: d[8..<12], as: UTF8.self), "WAVE")
            XCTAssertGreaterThan(d.count, 1000, e.title)
            XCTAssertNotNil(try? AVAudioPlayer(data: d), e.title)
        }
    }

    func testCategoriesSwitchEventsOff() {
        var s = VoiceSettings()
        XCTAssertTrue(s.wants(.poke))
        s.soundsOff = [SoundEvent.Category.chat.rawValue]
        XCTAssertFalse(s.wants(.poke))
        XCTAssertFalse(s.wants(.message))
        XCTAssertTrue(s.wants(.joined))
        s.soundsOn = false
        XCTAssertFalse(s.wants(.joined))
    }

    func testOldSettingsStillLoad() throws {
        let old = #"{"threshold":0.02,"tailMs":500}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(VoiceSettings.self, from: old)
        XCTAssertEqual(s.tailMs, 500)
        XCTAssertTrue(s.soundsOn)
        XCTAssertEqual(s.soundVolume, 0.6, accuracy: 0.001)
    }
}

final class PlaybackModeTests: XCTestCase {
    func testSessionSetup() {
        let media = VoiceEngine.sessionSetup(mode: .media, capture: false, headphones: true, noiseRemoval: false)
        XCTAssertEqual(media.0, .playback)
        let call = VoiceEngine.sessionSetup(mode: .call, capture: true, headphones: true, noiseRemoval: false)
        XCTAssertEqual(call.1, .voiceChat)
        XCTAssertTrue(call.2.contains(.defaultToSpeaker))
        let ear = VoiceEngine.sessionSetup(mode: .ear, capture: true, headphones: false, noiseRemoval: false)
        XCTAssertFalse(ear.2.contains(.defaultToSpeaker))
        XCTAssertFalse(ear.2.contains(.allowBluetooth))
    }
    func testSettingsDecodeOlder() throws {
        let v = try JSONDecoder().decode(VoiceSettings.self, from: Data("{\"tailMs\":300}".utf8))
        XCTAssertEqual(v.playbackMode, .media)
        XCTAssertTrue(v.useHeadphones)
        XCTAssertFalse(v.noiseRemoval)
        var w = VoiceSettings(); w.playbackMode = .ear
        let r = try JSONDecoder().decode(VoiceSettings.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(r.playbackMode, .ear)
    }
}

final class PhoneSoundTests: XCTestCase {
    /// [count] samples of a sine at 44.1 kHz.
    static func sine(hz: Double, amplitude: Double, count: Int) -> [Int16] {
        var out = [Int16]()
        out.reserveCapacity(count)
        let step: Double = 2.0 * Double.pi * hz / 44100.0
        for i in 0..<count {
            let v: Double = sin(Double(i) * step) * amplitude
            out.append(Int16(v))
        }
        return out
    }

    func testAudioPacketRoundTrip() {
        let samples: [Int16] = [0, 1000, -1000, 32767, -32768, 5]
        let bytes = AppAudioPacket.packet(samples, sampleRate: 44100)
        XCTAssertTrue(FrameBridge.isAudio(Array(bytes.prefix(16))))
        let h = FrameBridge.parseAudioHeader(Array(bytes.prefix(16)))
        XCTAssertEqual(h?.sampleRate, 44100)
        XCTAssertEqual(h?.count, 12)
        XCTAssertNil(FrameBridge.parseHeader(Array(bytes.prefix(16))))
        XCTAssertNil(FrameBridge.parseAudioHeader(FrameBridge.header(width: 640, height: 360, count: 640 * 360 * 3 / 2)))
        let back = stride(from: 16, to: bytes.count, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
        XCTAssertEqual(back, samples)
    }

    func testMixdown() {
        let a: [Float] = [0.5, -0.5, 1], b: [Float] = [0.5, 0.5, 1]
        let out = a.withUnsafeBufferPointer { pa in b.withUnsafeBufferPointer { pb in
            AppAudioPacket.mono(floats: [pa.baseAddress!, pb.baseAddress!], frames: 3) } }
        XCTAssertEqual(out[0], Int16(0.5 * 32767)); XCTAssertEqual(out[1], 0); XCTAssertEqual(out[2], 32767)
        let il: [Int16] = [100, 300, -100, -300]
        let m = il.withUnsafeBufferPointer { AppAudioPacket.mono(interleavedInt16: $0.baseAddress!, channels: 2, frames: 2) }
        XCTAssertEqual(m, [200, -200])
    }

    func testFeedResamples441To48() {
        let feed = AudioFeed()
        // One second of a 440 Hz tone at 44.1 kHz
        let tone = PhoneSoundTests.sine(hz: 440, amplitude: 10000, count: 44100)
        feed.push(Array(tone.prefix(22050)), rate: 44100)
        feed.push(Array(tone.suffix(22050)), rate: 44100)
        // The queue keeps at most half a second, so what arrives is at most 24000 samples; the length follows the ratio
        XCTAssertLessThanOrEqual(feed.queued, 24000)
        let feed2 = AudioFeed()
        feed2.push(Array(tone.prefix(11025)), rate: 44100)
        XCTAssertEqual(Double(feed2.queued), 11025 * 48000.0 / 44100.0, accuracy: 3)
        // Silence when short, and the count of real samples is reported
        var out = [Int16](repeating: 7, count: 480)
        let real = out.withUnsafeMutableBufferPointer { feed2.pull(into: $0.baseAddress!, frames: 480) }
        XCTAssertEqual(real, 480)
        let empty = AudioFeed()
        let none = out.withUnsafeMutableBufferPointer { empty.pull(into: $0.baseAddress!, frames: 480) }
        XCTAssertEqual(none, 0)
        XCTAssertTrue(out.allSatisfy { $0 == 0 })
    }

    func testFeedKeepsToneContinuousAcrossPieces() {
        // Pushed in uneven pieces, the tone must have no jumps (a click would mean the resampler lost its place)
        let feed = AudioFeed()
        let tone = PhoneSoundTests.sine(hz: 300, amplitude: 8000, count: 44100)
        var at = 0
        for size in [441, 700, 123, 1000, 333, 2048] { feed.push(Array(tone[at..<(at + size)]), rate: 44100); at += size }
        var out = [Int16](repeating: 0, count: feed.queued)
        let n = out.count
        _ = out.withUnsafeMutableBufferPointer { feed.pull(into: $0.baseAddress!, frames: n) }
        var biggest = 0
        for i in 1..<n { biggest = max(biggest, abs(Int(out[i]) - Int(out[i - 1]))) }
        // A 300 Hz tone at 8000 changes by at most 2*pi*300/48000*8000 = about 315 per sample
        XCTAssertLessThan(biggest, 400, "a jump of \(biggest) between neighbouring samples")
    }

    func testShareOptionsKeepOlderSaves() throws {
        let v = try JSONDecoder().decode(ShareOptions.self, from: Data("{\"height\":1080,\"fps\":60,\"bitrateKbps\":5000,\"viewerLimit\":2}".utf8))
        XCTAssertEqual(v.height, 1080)
        XCTAssertTrue(v.shareAudio)
    }
}

final class CameraControlsTests: XCTestCase {
    func testLensChoice() {
        XCTAssertEqual(CameraControls.lenses(in: [.builtInWideAngleCamera]), [])
        let three = CameraControls.lenses(in: [.builtInTelephotoCamera, .builtInWideAngleCamera, .builtInUltraWideCamera])
        XCTAssertEqual(three.map { $0.label }, ["0.5×", "1×", "Tele"])
        XCTAssertEqual(CameraControls.lenses(in: [.builtInWideAngleCamera, .builtInUltraWideCamera]).map { $0.label }, ["0.5×", "1×"])
    }

    func testZoomLimits() {
        XCTAssertEqual(CameraControls.maxZoom(5), 5)
        XCTAssertEqual(CameraControls.maxZoom(120), 10)
        XCTAssertEqual(CameraControls.maxZoom(0.5), 1)
        XCTAssertEqual(CameraControls.clampZoom(0.2, max: 6), 1)
        XCTAssertEqual(CameraControls.clampZoom(9, max: 6), 6)
        XCTAssertEqual(CameraControls.clampZoom(2.5, max: 6), 2.5)
    }

    func testControlsDoNothingWithoutACamera() {
        let s = StreamEngine()
        s.setTorch(true); s.setZoom(3); s.focus(at: CGPoint(x: 0.5, y: 0.5)); s.setFocusLocked(true); s.selectLens(1)
        XCTAssertFalse(s.torchOn)
        XCTAssertFalse(s.cameraOn)
    }
}
