import XCTest
import WebRTC
import TSProto
@testable import Teamsheep

/// A stand-in for the TeamSpeak server's part in a stream: hands each command to the right engine the way the
/// real server's notifications would. Two real WebRTC connections then talk to each other.
final class FakeServer {
    let sharer = StreamEngine()   // client 1
    let watcher = StreamEngine()  // client 2
    let streamId = "stream-1"
    private(set) var seen = [String]()

    init() {
        sharer.send = { [weak self] raw in self?.route(from: 1, raw) }
        watcher.send = { [weak self] raw in self?.route(from: 2, raw) }
    }

    private func engine(_ id: Int) -> StreamEngine { id == 1 ? sharer : watcher }

    private func deliver(to id: Int, _ command: String) {
        DispatchQueue.main.async {
            guard let cmd = try? Commands.parse(command) else { return XCTFail("unparseable: \(command.prefix(80))") }
            self.engine(id).onCommand(cmd, ownId: id, ownChannel: 1, channelOf: { _ in 1 })
        }
    }

    private func route(from: Int, _ raw: String) {
        DispatchQueue.main.async {
            guard let cmd = try? Commands.parse(raw) else { return XCTFail("our command doesn't parse: \(raw.prefix(80))") }
            self.seen.append(cmd.name)
            let g = cmd.params
            switch cmd.name {
            case "setupstream":
                self.deliver(to: from, Commands.build("notifystreamstarted", ("id", self.streamId), ("clid", from), ("type", 2)))
            case "joinstreamrequest":
                self.deliver(to: 1, Commands.build("notifyjoinstreamrequest", ("id", self.streamId), ("clid", from), ("is_remove", g["is_remove"] ?? "0")))
            case "respondjoinstreamrequest":
                guard let to = Int(g["clid"] ?? "") else { return XCTFail("no viewer") }
                self.deliver(to: to, Commands.build("notifyrespondjoinstreamrequest", ("id", self.streamId), ("clid", from), ("decision", g["decision"] ?? "1"), ("offer", g["offer"] ?? "")))
            case "streamsignaling":
                guard let to = Int(g["clid"] ?? "") else { return XCTFail("no target") }
                self.deliver(to: to, Commands.build("notifystreamsignaling", ("id", self.streamId), ("clid", from), ("json", g["json"] ?? "")))
            default: break
            }
        }
    }
}

final class ShareWatchLoopbackTests: XCTestCase {
    func testASharedScreenReachesAViewer() throws {
        let server = FakeServer()
        server.sharer.prepareShare(name: "Test screen", listen: false)
        XCTAssertTrue(server.sharer.sharing)

        // A moving picture at about 20 pictures a second, until the test ends
        var step = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            step += 1
            server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: step))
        }
        defer { timer.invalidate() }

        XCTAssertTrue(waitUntil(10) { server.sharer.shareLive }, "the server never started our stream; saw \(server.seen)")

        server.watcher.watch(streamerId: 1, streamId: server.streamId)
        XCTAssertTrue(waitUntil(30) { server.watcher.videoTrack != nil }, "no video track arrived; saw \(server.seen); status \(server.watcher.status)")

        let counter = FrameCounter()
        server.watcher.videoTrack?.add(counter)
        let shown = waitUntil(30) { counter.count >= 20 }
        let offer = server.sharer.debugOffer ?? ""
        let answer = server.watcher.debugAnswer ?? ""
        let codecs = offer.components(separatedBy: "\n").filter { $0.hasPrefix("a=rtpmap") && !$0.contains("rtx") }.prefix(6).joined(separator: " | ")
        XCTAssertTrue(shown, "only \(counter.count) pictures arrived; offer codecs: \(codecs); saw \(server.seen); status \(server.watcher.status)")
        XCTAssertGreaterThan(counter.size.0, 0)
        print("LOOPBACK pictures=\(counter.count) size=\(counter.size) viewers=\(server.sharer.viewerCount) offerCodecs=\(codecs)")

        // What the TeamSpeak app is shown: H.264 as Constrained High (640c), an audio line, no stray lines
        if offer.contains("H264") { XCTAssertTrue(offer.lowercased().contains("profile-level-id=640c"), "H.264 not relabelled in the offer") }
        XCTAssertTrue(offer.contains("m=audio"), "the audio line the TeamSpeak app needs")
        XCTAssertFalse(offer.contains("urn:3gpp:video-orientation"))
        XCTAssertTrue(answer.hasPrefix("v=0"))

        // Stopping from either side ends it cleanly
        server.watcher.stopWatching()
        XCTAssertEqual(server.watcher.watching, 0)
        XCTAssertTrue(waitUntil(10) { server.sharer.viewerCount == 0 }, "the viewer's leaving wasn't noticed")
        server.sharer.stopShare()
        XCTAssertFalse(server.sharer.sharing)
    }

    /// A plain picture: its many parts fit into one packet, which WebRTC would throw away (see `PictureParts`).
    func testAPlainPictureArrivesAsH264() throws {
        for (w, h) in [(1280, 720), (720, 1560)] {
            let server = FakeServer()
            server.sharer.prepareShare(name: "Plain", listen: false)
            var step = 0
            let pictures = (0..<3).map { makeNV12(width: w, height: h, y: UInt8(60 + $0)) }     // slow to make in a test build
            let timer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { _ in
                step += 1
                server.sharer.shareFrame(pictures[step % 3])
            }
            defer { timer.invalidate() }
            XCTAssertTrue(waitUntil(10) { server.sharer.shareLive })
            server.watcher.watch(streamerId: 1, streamId: server.streamId)
            let t = Date(); func at() -> String { String(format: "%.1f", -t.timeIntervalSinceNow) }
            XCTAssertTrue(waitUntil(30) { server.watcher.videoTrack != nil }); let track = at()
            let counter = FrameCounter()
            server.watcher.videoTrack?.add(counter)
            waitUntil(20) { counter.count >= 1 }; let first = at(); let sent = step
            waitUntil(20) { counter.count >= 20 }
            print("LOOPBACK plain \(w)x\(h): track after \(track) s, first picture \(first) s, twenty \(at()) s for \(step - sent) given")
            XCTAssertTrue(waitUntil(20) { counter.count >= 20 }, "\(w)x\(h): only \(counter.count) pictures; status \(server.watcher.status)")
            XCTAssertEqual(server.seen.filter { $0 == "joinstreamrequest" }.count, 1, "\(w)x\(h): it had to start over")
            server.watcher.stopWatching(); server.sharer.stopShare()
        }
    }

    func testCrowdedPicturesAreSpread() {
        func part(_ type: UInt8, _ n: Int) -> [UInt8] { [0, 0, 0, 1, type] + [UInt8](repeating: 0x55, count: n - 1) }
        func shape(_ d: Data) -> [String] { PictureParts.parts(d).map { "\($0.type):\($0.bytes.count)" } }
        // As the encoder made it on a test Mac: headers, two notes, eight slices
        let key = Data(part(7, 22) + part(8, 4) + part(6, 12) + part(6, 21) + (0..<8).flatMap { _ in part(5, 110) })
        XCTAssertEqual(PictureParts.parts(key).count, 12)
        let put = PictureParts.spread(key)
        XCTAssertEqual(put.map(shape), ["7:22", "8:4", "6:1309"] + [String](repeating: "5:110", count: 8))
        // Few parts, or parts that need packets of their own: nothing to do
        XCTAssertNil(PictureParts.spread(Data(part(6, 21) + (0..<8).flatMap { _ in part(1, 60) })))
        XCTAssertNil(PictureParts.spread(Data(part(7, 22) + part(8, 4) + (0..<12).flatMap { _ in part(5, 900) })))
        // One note too many: without it, it fits
        XCTAssertEqual(PictureParts.spread(Data(part(6, 21) + (0..<9).flatMap { _ in part(1, 60) })).map(shape), [String](repeating: "1:60", count: 9))
        // Very many slices: something between them
        let many = PictureParts.spread(Data((0..<20).flatMap { _ in part(1, 30) }))
        XCTAssertEqual(many.map(shape), [String](repeating: "1:30", count: 9) + ["12:1302"] + [String](repeating: "1:30", count: 9) + ["12:1302"] + [String](repeating: "1:30", count: 2))
        // Three-byte start codes, and nothing at all
        XCTAssertEqual(shape(Data([0, 0, 1, 0x65, 9, 9, 0, 0, 1, 0x41, 8])), ["5:3", "1:2"])
        XCTAssertNil(PictureParts.spread(Data()))
        // No start code hides in what is put in
        XCTAssertEqual(PictureParts.parts(Data([0, 0, 0, 1]) + PictureParts.note + Data([0, 0, 0, 1]) + PictureParts.filler).count, 2)
    }

    /// Connected and no picture: the viewer is told so, and after ten seconds it is started over by itself, with another codec.
    func testAStreamWithoutAPictureIsStartedOver() throws {
        let server = FakeServer()
        server.sharer.prepareShare(name: "Test screen", listen: false)
        var step = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            step += 1
            server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: step))
        }
        StreamEngine.debugBlind = 1
        defer { timer.invalidate(); StreamEngine.debugBlind = 0 }
        XCTAssertTrue(waitUntil(10) { server.sharer.shareLive })
        server.watcher.watch(streamerId: 1, streamId: server.streamId)
        XCTAssertTrue(waitUntil(30) { server.watcher.status == "Connected, waiting for the picture…" }, "status \(server.watcher.status)")
        XCTAssertTrue(waitUntil(60) { server.seen.filter { $0 == "joinstreamrequest" }.count == 3 }, "joined, left, joined again: \(server.seen)")
        XCTAssertTrue(waitUntil(30) { server.watcher.status.isEmpty && server.watcher.videoTrack != nil }, "status \(server.watcher.status)")
        XCTAssertEqual(server.watcher.watching, 1)
        let counter = FrameCounter()
        server.watcher.videoTrack?.add(counter)
        XCTAssertTrue(waitUntil(30) { counter.count >= 10 }, "only \(counter.count) pictures")
        let codecs = (server.watcher.debugAnswer ?? "").components(separatedBy: "\r\n").filter { $0.hasPrefix("a=rtpmap") && $0.contains("90000") }
        XCTAssertTrue(codecs.first?.contains("VP8") == true, "the first codec is \(codecs.first ?? "none")")
        server.watcher.stopWatching(); server.sharer.stopShare()
    }

    /// A share paused and going on: the viewer is told both times, and the picture stops and comes back.
    func testPausingAShareAndGoingOn() throws {
        let server = FakeServer()
        server.sharer.prepareShare(name: "Test screen", listen: false)
        var step = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            step += 1
            server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: step))
        }
        defer { timer.invalidate() }
        XCTAssertTrue(waitUntil(10) { server.sharer.shareLive })
        XCTAssertEqual(ShareLine.text(server.sharer), "Sharing your screen · 0 watching")
        server.watcher.watch(streamerId: 1, streamId: server.streamId)
        XCTAssertTrue(waitUntil(30) { server.watcher.videoTrack != nil && server.watcher.status.isEmpty }, "status \(server.watcher.status)")
        let counter = FrameCounter()
        server.watcher.videoTrack?.add(counter)
        XCTAssertTrue(waitUntil(30) { counter.count >= 10 }, "only \(counter.count) pictures")
        XCTAssertEqual(ShareLine.text(server.sharer), "Sharing your screen · 1 watching")

        // Two reasons: it goes on only when both are over
        server.sharer.setSharePaused(true, .call)
        server.sharer.setSharePaused(true, .camera)
        XCTAssertTrue(waitUntil(15) { server.watcher.status == "Paused" }, "status \(server.watcher.status)")
        XCTAssertTrue(Streams.isPausedOffer(server.sharer.debugOffer ?? ""))
        XCTAssertEqual(ShareLine.text(server.sharer), "Sharing your screen · paused for viewers")
        _ = waitUntil(1) { false }        // what was still on its way
        let before = counter.count
        _ = waitUntil(2) { false }
        XCTAssertLessThanOrEqual(counter.count - before, 1, "pictures kept coming while paused")
        server.sharer.setSharePaused(false, .call)
        XCTAssertTrue(server.sharer.sharePaused)

        server.sharer.setSharePaused(false, .camera)
        XCTAssertTrue(waitUntil(15) { server.watcher.status.isEmpty }, "after going on the viewer still sees: \(server.watcher.status)")
        XCTAssertFalse(Streams.isPausedOffer(server.sharer.debugOffer ?? ""))
        let after = FrameCounter()
        server.watcher.videoTrack?.add(after)
        XCTAssertTrue(waitUntil(30) { after.count >= 10 }, "only \(after.count) pictures after going on")

        // Paused and going on at once, before the viewer can answer: they end up seeing it (as a new track, which the
        // app's views change to)
        server.sharer.setSharePaused(true, .call)
        server.sharer.setSharePaused(false, .call)
        _ = waitUntil(4) { false }
        XCTAssertFalse(Streams.isPausedOffer(server.sharer.debugOffer ?? ""))
        let again = FrameCounter()
        server.watcher.videoTrack?.add(again)
        XCTAssertTrue(waitUntil(30) { again.count >= 10 && server.watcher.status.isEmpty }, "\(again.count) pictures, status \(server.watcher.status)")
        server.sharer.stopShare()
        XCTAssertFalse(server.sharer.sharePaused)
    }

    /// The chosen quality counts for every share, not only the first one.
    func testASecondShareIsSentAtTheChosenSizeToo() throws {
        let server = FakeServer()
        server.sharer.options.height = 180
        for round in 1...2 {
            server.sharer.prepareShare(name: "Test screen", listen: false)
            var step = 0
            let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                step += 1
                server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: step))
            }
            defer { timer.invalidate() }
            XCTAssertTrue(waitUntil(10) { server.sharer.shareLive }, "round \(round)")
            server.watcher.watch(streamerId: 1, streamId: server.streamId)
            XCTAssertTrue(waitUntil(30) { server.watcher.videoTrack != nil }, "round \(round): no video")
            let counter = FrameCounter()
            server.watcher.videoTrack?.add(counter)
            XCTAssertTrue(waitUntil(30) { counter.count >= 10 }, "round \(round): only \(counter.count) pictures")
            XCTAssertLessThanOrEqual(min(counter.size.0, counter.size.1), 180, "round \(round): sent at \(counter.size)")
            server.watcher.stopWatching()
            server.sharer.stopShare()
            _ = waitUntil(1) { false }
        }
    }

    /// What one side shares is heard at the other: a tone through two real connections, WebRTC's decoder and the app's
    /// own audio engine (rendered without a loudspeaker).
    func testAWatchedStreamIsHeard() throws {
        let server = FakeServer()
        let voice = VoiceEngine()
        try voice.startManualRendering()
        defer { voice.stop() }
        server.watcher.onWantsSpeaker = { on in voice.playStream(on ? { StreamEngine.speaker.fetch($0, $1) } : nil) }
        server.watcher.onVolume = { voice.streamVolume = $0 }

        server.sharer.prepareShare(name: "Test screen", listen: false, sound: true)
        var step = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            step += 1
            server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: step))
        }
        var phase = 0.0
        let tone = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            var piece = [Int16]()
            for _ in 0..<960 { phase += 2.0 * Double.pi * 440.0 / 48000.0; piece.append(Int16(sin(phase) * 9000.0)) }
            StreamEngine.audioDevice.feed.push(piece, rate: 48000)
        }
        // The phone asking for the next 20 ms of sound, over and over
        var heard = [Float]()
        let ear = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            heard += (try? voice.render(frames: 960)) ?? []
            if heard.count > 48000 { heard.removeFirst(heard.count - 48000) }
        }
        defer { timer.invalidate(); tone.invalidate(); ear.invalidate() }
        func loudness() -> Float { let last = heard.suffix(9600); return sqrt(last.map { $0 * $0 }.reduce(0, +) / Float(max(1, last.count))) }

        XCTAssertTrue(waitUntil(10) { server.sharer.shareLive })
        server.watcher.watch(streamerId: 1, streamId: server.streamId)
        XCTAssertTrue(server.watcher.soundOn, "a stream starts with its sound on")
        XCTAssertTrue(waitUntil(40) { loudness() > 0.05 }, "not heard: \(loudness()), playing \(StreamEngine.speaker.isPlaying)")
        _ = waitUntil(1) { false }
        let full = loudness()
        let last = Array(heard.suffix(9600))
        // How long one wave takes, from its clear rises (a busy test machine leaves short gaps in the tone, so the middle
        // value counts): 48000 / 440 = 109 samples. Played too fast or too slow it would be another.
        var rises = [Int](), low = false
        for (i, v) in last.enumerated() {
            if v < -0.05 { low = true } else if v > 0.05, low { rises.append(i); low = false }
        }
        let waves = zip(rises.dropFirst(), rises).map { $0 - $1 }.sorted()
        XCTAssertGreaterThan(waves.count, 20)
        XCTAssertEqual(Double(waves[waves.count / 2]), 109, accuracy: 6, "waves \(waves.count)")
        print("LOOPBACK heard rms=\(full)")

        // Voices off leaves the stream on
        voice.outputMuted = true
        _ = waitUntil(1) { false }
        XCTAssertTrue(waitUntil(10) { loudness() > full * 0.5 }, "\(loudness()) of \(full)")
        server.watcher.setWatchVolume(0.25)
        XCTAssertTrue(waitUntil(10) { loudness() < full * 0.5 }, "\(loudness()) of \(full)")
        XCTAssertTrue(waitUntil(10) { loudness() > full * 0.05 }, "\(loudness()) of \(full)")
        server.watcher.setSound(false)
        XCTAssertTrue(waitUntil(10) { loudness() < 0.001 }, "\(loudness())")
        server.watcher.setWatchVolume(1)
        XCTAssertTrue(server.watcher.soundOn, "moving the slider turns the sound on")
        XCTAssertTrue(waitUntil(10) { loudness() > full * 0.5 })

        server.watcher.stopWatching()
        XCTAssertTrue(waitUntil(10) { loudness() < 0.001 }, "\(loudness())")
        server.sharer.stopShare()
    }

    func testTwoViewersAndOneLeaving() throws {
        // One viewer is enough to exercise the signalling; this checks a share keeps running after a viewer leaves
        let server = FakeServer()
        server.sharer.prepareShare(name: "Test screen", listen: false)
        var step = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            step += 1
            server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: step))
        }
        defer { timer.invalidate() }
        XCTAssertTrue(waitUntil(10) { server.sharer.shareLive })
        for round in 1...2 {
            server.watcher.watch(streamerId: 1, streamId: server.streamId)
            XCTAssertTrue(waitUntil(30) { server.watcher.videoTrack != nil }, "round \(round): no video")
            let counter = FrameCounter()
            server.watcher.videoTrack?.add(counter)
            XCTAssertTrue(waitUntil(30) { counter.count >= 10 }, "round \(round): only \(counter.count) pictures")
            server.watcher.stopWatching()
            XCTAssertTrue(waitUntil(10) { server.sharer.viewerCount == 0 }, "round \(round): leaving not noticed")
            XCTAssertTrue(server.sharer.shareLive, "the share ended when a viewer left")
        }
        server.sharer.stopShare()
    }

    /// A screen share with the phone's sound: the sound card is fed what the extension would send, and the sound must
    /// leave in the stream (WebRTC's own count of audio bytes sent) and reach the viewer as a sound track.
    func testAScreenShareCarriesThePhoneSound() throws {
        let server = FakeServer()
        server.sharer.prepareShare(name: "Test screen", listen: false, sound: true)
        XCTAssertTrue(server.sharer.sharesSound)
        var step = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            step += 1
            server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: step))
        }
        // 20 ms of a 440 Hz tone at 44.1 kHz every 20 ms, as the extension would send it
        var phase = 0.0
        let tone = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            var piece = [Int16]()
            for _ in 0..<882 {
                phase += 2.0 * Double.pi * 440.0 / 44100.0
                piece.append(Int16(sin(phase) * 9000.0))
            }
            StreamEngine.audioDevice.feed.push(piece, rate: 44100)
        }
        defer { timer.invalidate(); tone.invalidate() }
        XCTAssertTrue(waitUntil(10) { server.sharer.shareLive }, "the server never started our stream; saw \(server.seen)")

        server.watcher.watch(streamerId: 1, streamId: server.streamId)
        XCTAssertTrue(waitUntil(30) { server.watcher.videoTrack != nil }, "no video track arrived; saw \(server.seen)")
        XCTAssertTrue(waitUntil(30) { server.watcher.watchAudioTrack != nil }, "no sound track arrived at the viewer")

        let device = StreamEngine.audioDevice
        XCTAssertTrue(waitUntil(30) { device.isRecording }, "WebRTC never started the phone-sound device")
        XCTAssertTrue(waitUntil(30) { device.realFrames > 20 }, "the device got \(device.realFrames) real pieces of \(device.delivered)")

        var bytes = 0
        let ok = waitUntil(30) {
            var got: Int?
            server.sharer.soundBytesSent { got = $0 }
            _ = self.waitUntil(1) { got != nil }
            bytes = got ?? 0
            return bytes > 2000
        }
        XCTAssertTrue(ok, "only \(bytes) bytes of sound were sent; device delivered \(device.delivered), real \(device.realFrames)")
        let offer = server.sharer.debugOffer ?? ""
        let audioPart = offer.components(separatedBy: "m=audio").last ?? ""
        XCTAssertTrue(audioPart.contains("a=sendonly"), "the sound line isn't send-only")
        XCTAssertTrue(audioPart.lowercased().contains("opus"))
        print("LOOPBACK-SOUND bytes=\(bytes) delivered=\(device.delivered) real=\(device.realFrames)")

        server.watcher.stopWatching()
        server.sharer.stopShare()
        XCTAssertFalse(server.sharer.sharing)
        XCTAssertFalse(server.sharer.sharesSound)
    }
}
