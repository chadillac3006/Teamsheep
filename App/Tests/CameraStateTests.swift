import XCTest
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
