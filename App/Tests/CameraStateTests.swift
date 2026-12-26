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
