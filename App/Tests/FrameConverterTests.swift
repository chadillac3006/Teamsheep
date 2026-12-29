import XCTest
import CoreVideo
import ImageIO
@testable import Teamsheep

final class FrameConverterTests: XCTestCase {
    private func planes(_ bytes: [UInt8], _ w: Int, _ h: Int) -> (y: ArraySlice<UInt8>, uv: ArraySlice<UInt8>) {
        (bytes[16..<(16 + w * h)], bytes[(16 + w * h)...])
    }

    func testBGRAScreenBecomesNV12OfTheSameSize() throws {
        let c = FrameConverter()
        let r = try XCTUnwrap(c.packet(from: makeBGRA(width: 200, height: 400, b: 0, g: 0, r: 255), orientation: nil))
        XCTAssertEqual(r.width, 200); XCTAssertEqual(r.height, 400)
        XCTAssertEqual(r.bytes.count, 16 + 200 * 400 * 3 / 2)
        let h = try XCTUnwrap(FrameBridge.parseHeader(Array(r.bytes[0..<16])))
        XCTAssertEqual(h.count, 200 * 400 * 3 / 2)
        let p = planes(r.bytes, 200, 400)
        // red: some luma, little blue (U low), lots of red (V high)
        XCTAssertTrue((40...120).contains(Int(p.y.first!)), "luma \(p.y.first!)")
        XCTAssertLessThan(Int(p.uv.first!), 120, "U")
        XCTAssertGreaterThan(Int(p.uv.dropFirst().first!), 180, "V")
    }

    func testNV12ScreenAndShrinking() throws {
        let c = FrameConverter(shortSide: 1280, longSide: 1280)
        let r = try XCTUnwrap(c.packet(from: makeNV12(width: 3000, height: 2000, y: 100), orientation: nil))
        XCTAssertEqual(r.width, 1280)
        XCTAssertEqual(r.height, 852)  // 2000 * 1280/3000 = 853.3, rounded down to even
        XCTAssertEqual(r.bytes.count, 16 + 1280 * 852 * 3 / 2)
        let p = planes(r.bytes, 1280, 852)
        XCTAssertTrue(p.y.allSatisfy { abs(Int($0) - 100) <= 2 }, "flat luma stays flat")
    }

    /// An iPhone 16's screen, both ways round, comes out 720 across.
    func testAPhonesScreen() throws {
        let up = try XCTUnwrap(FrameConverter().packet(from: makeNV12(width: 1178, height: 2556, y: 90), orientation: .up))
        XCTAssertEqual(up.width, 720)
        XCTAssertEqual(up.height, 1562)
        XCTAssertNotNil(FrameBridge.parseHeader(Array(up.bytes[0..<16])), "the app takes it")
        let side = try XCTUnwrap(FrameConverter().packet(from: makeNV12(width: 1178, height: 2556, y: 90), orientation: .right))
        XCTAssertEqual(side.width, 1562); XCTAssertEqual(side.height, 720)
    }

    func testTurningUpright() throws {
        let c = FrameConverter()
        let source = makeNV12(width: 400, height: 200, y: 80)
        let right = try XCTUnwrap(c.packet(from: source, orientation: .right))
        XCTAssertEqual(right.width, 200); XCTAssertEqual(right.height, 400)
        let same = try XCTUnwrap(c.packet(from: source, orientation: .up))
        XCTAssertEqual(same.width, 400); XCTAssertEqual(same.height, 200)
    }

    func testOddSizesAreMadeEven() throws {
        let r = try XCTUnwrap(FrameConverter().packet(from: makeBGRA(width: 301, height: 203, b: 9, g: 9, r: 9), orientation: nil))
        XCTAssertEqual(r.width % 2, 0); XCTAssertEqual(r.height % 2, 0)
        XCTAssertNotNil(FrameBridge.parseHeader(Array(r.bytes[0..<16])))
    }
}
