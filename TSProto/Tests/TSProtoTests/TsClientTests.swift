import XCTest
@testable import TSProto

final class TsClientTests: XCTestCase {
    func testWhisperPacket() {
        // Room for the packet id, the codec, 2 channels and 1 person (big-endian, 8 and 2 bytes), then the frame
        XCTAssertEqual(
            TsClient.whisperPacket(codec: 4, opus: Hex.decode("aabb"), channels: [5, 255], clients: [258]),
            Hex.decode("0000" + "04" + "02" + "01" + "0000000000000005" + "00000000000000ff" + "0102" + "aabb")
        )
        // The end of a whisper: the same, without a frame
        XCTAssertEqual(
            TsClient.whisperPacket(codec: 5, opus: [], channels: [], clients: [7]),
            Hex.decode("0000" + "05" + "00" + "01" + "0007")
        )
    }

    func testWhisperIsCappedAtWhatOneByteCounts() {
        let many = Array(0..<400)
        let packet = TsClient.whisperPacket(codec: 4, opus: [], channels: many, clients: many)
        XCTAssertEqual(packet[3], 255)
        XCTAssertEqual(packet[4], 255)
        XCTAssertEqual(packet.count, 5 + 255 * 8 + 255 * 2)
    }
}
