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
