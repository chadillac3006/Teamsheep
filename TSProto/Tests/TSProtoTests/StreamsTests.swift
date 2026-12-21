import XCTest
@testable import TSProto

/// The stream description changes must match WebTS's page script (the same vectors PocketTS's tests use).
final class StreamsTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "webts-vectors", withExtension: "json"))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        v = try XCTUnwrap(all["sdp"] as? [String: Any])
    }

    private func s(_ k: String) -> String { v[k] as! String }

    func testSameAsWebTs() {
        XCTAssertEqual(s("answerWithVersion"), Streams.withOfferSessionVersion(s("answer"), s("offer")))
        let share = Streams.relabelShareOfferH264(s("offer"))
        XCTAssertEqual(s("shareRelabelled"), share.sdp)
        XCTAssertEqual(v["shareOriginal"] as! [String: String], share.original)
        XCTAssertEqual(s("restored"), Streams.restoreH264(share.sdp, share.original))
        XCTAssertEqual(s("sendLevel"), Streams.withShareSendLevel(s("offer")))
        XCTAssertEqual(s("withoutStray"), Streams.withoutStrayPayloadLines(s("offer")))
        XCTAssertEqual(s("candidate"), Streams.lowerProtocol("candidate:1 1 UDP 2122260223 192.0.2.10 50000 typ host"))
    }

    func testPausedOffers() throws {
        func offer(_ video: String?, _ audio: String?) -> String {
            ["v=0", "o=- 1 3 IN IP4 127.0.0.1", "s=-", "t=0 0",
             "m=video 9 UDP/TLS/RTP/SAVPF 96", "a=mid:0", video, "a=rtpmap:96 H264/90000",
             "m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=mid:1", audio, "a=rtpmap:111 opus/48000/2", ""]
                .compactMap { $0 }.joined(separator: "\r\n")
        }
        XCTAssertTrue(Streams.isPausedOffer(offer("a=inactive", "a=inactive")))
        XCTAssertFalse(Streams.isPausedOffer(offer("a=sendonly", "a=sendonly")))
        XCTAssertFalse(Streams.isPausedOffer(offer("a=inactive", "a=sendonly")))
        XCTAssertFalse(Streams.isPausedOffer(offer(nil, nil)))
        XCTAssertFalse(Streams.isPausedOffer("v=0\r\ns=-\r\n"))
        let cmd = try Commands.parse(Streams.renegotiateOffer(streamId: "abc", viewerId: 5, sdp: "v=0", rc: "rc"))
        let sig = try XCTUnwrap(Streams.readSignal(cmd))
        XCTAssertEqual(sig.cmd, "offer")
        XCTAssertEqual(sig.sdp, "v=0")
    }

    func testNoVideoOrientation() {
        let sdp = ["v=0", "m=video 9 UDP/TLS/RTP/SAVPF 96", "a=extmap:3 urn:3gpp:video-orientation",
                   "a=extmap:4 http://www.webrtc.org/experiments/rtp-hdrext/abs-send-time", "a=rtpmap:96 H264/90000", ""]
        var expected = sdp
        expected.remove(at: 2)
        XCTAssertEqual(expected.joined(separator: "\r\n"), Streams.withoutVideoOrientation(sdp.joined(separator: "\r\n")))
    }

    func testViewerRelabel() {
        let offer = s("offer")
        XCTAssertEqual(offer, Streams.relabelOfferH264(offer, profile: "42e0", otherPlayable: Streams.offerHasOther(offer, playable: ["VP8"])).sdp)
        let r = Streams.relabelOfferH264(offer, profile: "42e0", otherPlayable: false)
        XCTAssertTrue(r.sdp.contains("a=fmtp:103 packetization-mode=1;profile-level-id=42e01f"))
        XCTAssertEqual(r.original, ["103": "640c1f"])
        XCTAssertEqual(offer, Streams.restoreH264(r.sdp, r.original))
    }

    func testSignalling() throws {
        let raw = Streams.signal(
            streamId: "s1", otherId: 7, cmd: "iceCandidate",
            args: [("sdp", .string("candidate:1 1 UDP 1 192.0.2.1 5 typ host")), ("mid", .string("0")), ("mLine", .int(0))],
            returnCode: "rc-1"
        ).replacingOccurrences(of: "streamsignaling", with: "notifystreamsignaling")
        let sig = try XCTUnwrap(Streams.readSignal(try Commands.parse(raw)))
        XCTAssertEqual(sig.streamId, "s1")
        XCTAssertEqual(sig.from, 7)
        XCTAssertEqual(sig.cmd, "iceCandidate")
        XCTAssertEqual(sig.mid, "0")
        XCTAssertEqual(sig.mLine, 0)
        XCTAssertEqual(sig.candidate, "candidate:1 1 UDP 1 192.0.2.1 5 typ host")

        let value = JSON.object([("cmd", .string("answer")), ("args", .object([("answer", .string("v=0\r\na=x \"q\"\n"))]))])
        XCTAssertEqual(try Json.parse(Json.write(value)), value)
    }

    func testJsonEdges() throws {
        XCTAssertEqual(try Json.parse(" [1, 2.5, -3, true, null, \"\\u00e9\\n\"] "), .array([.int(1), .double(2.5), .int(-3), .bool(true), .null, .string("é\n")]))
        XCTAssertEqual(Json.write(.double(3.0)), "3")
        XCTAssertEqual(Json.write(.string("\u{01}")), "\"\\u0001\"")
        XCTAssertThrowsError(try Json.parse("{\"a\":"))
        XCTAssertThrowsError(try Json.parse("[1,]x"))
        XCTAssertThrowsError(try Json.parse("{} extra"))
        XCTAssertThrowsError(try Json.parse("\"abc"))
    }

    func testStreamsInTheModel() throws {
        let m = ServerModel()
        m.apply(try Commands.parse("notifycliententerview ctid=1 clid=5 client_nickname=A client_is_streaming=1"))
        m.apply(try Commands.parse("notifystreaminfo id=abc clid=5 type=2"))
        XCTAssertEqual(m.streams[5], "abc")
        XCTAssertTrue(m.clients[5]!.streaming)
        m.apply(try Commands.parse("notifystreamstopped id=abc clid=5"))
        XCTAssertNil(m.streams[5])
        m.apply(try Commands.parse("sgid=6 name=Admin iconid=100 sortid=1|sgid=8 name=Guest iconid=0"))
        XCTAssertEqual(m.serverGroups[6]?.name, "Admin")
        XCTAssertEqual(m.serverGroups[8]?.name, "Guest")
    }
}
