import AVFoundation
import TSProto
import WebRTC
import XCTest
@testable import Teamsheep

/// Things that happen to a call on a real phone, acted out: a phone call, headphones, a network that stands still.
final class CallOnAPhoneTests: XCTestCase {
    private func packets(_ count: Int, loud: Double = 12000) throws -> [[UInt8]] {
        let enc = try Opus.Encoder(bitrate: 32000)
        return try (0..<count).map { f in
            try enc.encode((0..<Opus.frameSamples).map { i in Int16(loud * sin(2 * Double.pi * 440 * Double(f * Opus.frameSamples + i) / Opus.sampleRate)) })
        }
    }
    /// The next [frames] pieces of 20 ms. They are made far quicker than they would play, so the players, which begin and end
    /// on threads of their own, are given a moment now and then.
    private func hear(_ e: VoiceEngine, frames: Int) throws -> [Float] {
        Thread.sleep(forTimeInterval: 0.2)
        var out = [Float]()
        for _ in 0..<frames { out += try e.render(frames: 960); Thread.sleep(forTimeInterval: 0.003) }
        return out
    }
    private func loud(_ s: [Float]) -> Int { s.filter { abs($0) > 0.05 }.count }
    private func strength(_ s: [Float]) -> Float {
        let part = s.filter { abs($0) > 0.001 }.dropFirst(2000).prefix(9600)
        return (part.map { $0 * $0 }.reduce(0, +) / Float(max(1, part.count))).squareRoot()
    }

    /// Starting a player while the engine stands still ends the whole app. Nothing is kept for later either: after a long
    /// phone call it would all be played, or fill the memory.
    func testVoicesDuringAPhoneCall() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        let all = try packets(60)
        for i in 0..<10 { e.play(clientId: 1, packetId: i, opus: all[i]) }
        e.drain()
        e.debugStopEngine()
        for i in 10..<40 { e.play(clientId: 1, packetId: i, opus: all[i]); e.play(clientId: 2, packetId: i, opus: all[i]) }
        e.play(clientId: 1, packetId: 40, opus: [])
        e.drain()
        XCTAssertEqual(e.playerCount, 1, "nobody new gets a player meanwhile")
        try e.debugStartEngine()
        for i in 41..<51 { e.play(clientId: 1, packetId: i, opus: all[i]) }
        e.drain()
        let n = loud(try hear(e, frames: 30))
        XCTAssertGreaterThan(n, 7 * 960, "heard again afterwards")
        XCTAssertLessThan(n, 12 * 960, "and only what was said since")
    }

    /// Two seconds of voice arriving in one go don't leave the call two seconds behind.
    func testAfterTheNetworkStoodStill() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        let all = try packets(160)
        for i in 0..<100 { e.play(clientId: 1, packetId: i, opus: all[i]) }
        e.drain()
        XCTAssertLessThan(loud(try hear(e, frames: 110)), (VoiceEngine.mostWaiting + 2) * 960)
        Thread.sleep(forTimeInterval: 0.3)      // the player tells what it has played
        for i in 100..<120 { e.play(clientId: 1, packetId: i, opus: all[i]) }
        e.drain()
        XCTAssertGreaterThan(loud(try hear(e, frames: 40)), 15 * 960, "what comes then is heard whole")
    }

    /// After a pause the first words wait for a little head start again, or the network's unevenness chops them up.
    func testEveryBeginningHasItsHeadStart() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        let all = try packets(40)
        for i in 0..<8 { e.play(clientId: 1, packetId: i, opus: all[i]) }
        e.play(clientId: 1, packetId: 8, opus: [])
        e.drain()
        XCTAssertGreaterThan(loud(try hear(e, frames: 20)), 5 * 960)
        Thread.sleep(forTimeInterval: 0.3)      // the player tells that it is empty
        e.play(clientId: 1, packetId: 20, opus: all[20])
        e.drain()
        XCTAssertEqual(loud(try hear(e, frames: 3)), 0, "one frame alone waits")
        e.play(clientId: 1, packetId: 21, opus: all[21])
        e.play(clientId: 1, packetId: 22, opus: all[22])
        e.drain()
        XCTAssertGreaterThan(loud(try hear(e, frames: 10)), 960)
    }

    func testLouderAndQuieter() throws {
        func heard(own: Float, all: Float, loud: Double = 6000) throws -> [Float] {
            let e = VoiceEngine()
            try e.startManualRendering()
            defer { e.stop() }
            e.setVolume(clientId: 5, volume: own)
            e.voiceVolume = all
            for (i, p) in try packets(25, loud: loud).enumerated() { e.play(clientId: 5, packetId: i, opus: p) }
            e.drain()
            return try hear(e, frames: 30)
        }
        let plain = strength(try heard(own: 1, all: 1))
        XCTAssertEqual(strength(try heard(own: 2, all: 1)) / plain, 2, accuracy: 0.2)
        XCTAssertEqual(strength(try heard(own: 0.5, all: 1)) / plain, 0.5, accuracy: 0.1)
        XCTAssertEqual(strength(try heard(own: 1, all: 0.25)) / plain, 0.25, accuracy: 0.1)
        let most = try heard(own: 2, all: 4, loud: 20000).map { abs($0) }.max() ?? 0
        XCTAssertGreaterThan(most, 0.9); XCTAssertLessThanOrEqual(most, 1.0, "never past what a speaker can do")
    }

    /// A new connection gives everyone new numbers: nobody inherits another's volume or player.
    func testTheServerGoneForAWhile() throws {
        let e = VoiceEngine()
        try e.startManualRendering()
        defer { e.stop() }
        e.setVolume(clientId: 5, volume: 0)
        for (i, p) in try packets(5).enumerated() { e.play(clientId: 5, packetId: i, opus: p) }
        e.drain()
        XCTAssertEqual(e.playerCount, 1)
        e.hold()
        XCTAssertEqual(e.playerCount, 0)
        XCTAssertTrue(e.running, "the audio stays on, or iOS would put the app to sleep before it has connected again")
        for (i, p) in try packets(15).enumerated() { e.play(clientId: 5, packetId: i, opus: p) }
        e.drain()
        XCTAssertGreaterThan(loud(try hear(e, frames: 25)), 10 * 960)
    }

    // MARK: The microphone

    private func buffer(_ format: AVAudioFormat, from t: Int, count: Int = 1024) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        b.frameLength = AVAudioFrameCount(count)
        for c in 0..<Int(format.channelCount) {
            for i in 0..<count { b.floatChannelData![c][i] = c == 0 ? Float(0.4 * sin(2 * Double.pi * 440 * Double(t + i) / format.sampleRate)) : 0 }
        }
        return b
    }

    /// Bluetooth headphones coming on in the middle of a word: the microphone has another form from one moment to the next.
    func testTheMicrophoneChangesItsForm() throws {
        let engine = VoiceEngine()
        let phone = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
        let headset = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        try engine.configureCapture(inputFormat: phone)
        var frames = 0
        engine.onFrame = { _ in frames += 1 }
        engine.setTransmitting(true)
        for i in 0..<47 { engine.captured(buffer(phone, from: i * 1024)) }          // one second
        XCTAssertEqual(Double(frames), 50, accuracy: 4)
        for i in 0..<16 { engine.captured(buffer(headset, from: i * 1024)) }        // and another
        XCTAssertEqual(Double(frames), 100, accuracy: 8)
    }

    /// With the phone's own cleaning the microphone can come as several channels: the voice is the first, at its full level.
    func testSeveralMicrophonesAtOnce() throws {
        let layout = try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 5))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, interleaved: false, channelLayout: layout)
        let engine = VoiceEngine()
        try engine.configureCapture(inputFormat: format)
        var out = [Float]()
        let dec = try Opus.Decoder()
        engine.onFrame = { out += (try? dec.decode($0)) ?? [] }
        engine.setTransmitting(true)
        for i in 0..<47 { engine.captured(buffer(format, from: i * 1024)) }
        let part = out.suffix(9600)
        XCTAssertGreaterThan((part.map { $0 * $0 }.reduce(0, +) / Float(max(1, part.count))).squareRoot(), 0.2)
    }

    // MARK: With the simulator's own audio

    /// A phone call comes and goes: said both times, silent in between, and the voices are back.
    func testTheAudioIsTakenAndGivenBack() throws {
        let e = VoiceEngine()
        do { try e.startNow(capture: false) } catch { throw XCTSkip("this Mac has no audio: \(error)") }
        defer { e.stop() }
        var told = [Bool]()
        e.onInterruption = { told.append($0) }
        let all = try packets(20)
        e.interruption(true)
        for i in 0..<5 { e.play(clientId: 1, packetId: i, opus: all[i]) }
        XCTAssertEqual(e.playerCount, 0, "silent during the call")
        XCTAssertEqual(told, [true])
        e.interruption(false)
        XCTAssertTrue(waitUntil(20) { told == [true, false] }, "\(told)")
        for i in 5..<10 { e.play(clientId: 1, packetId: i, opus: all[i]) }
        XCTAssertEqual(e.playerCount, 1)
        // Another way of playing takes effect at once, with a new engine
        e.change(to: .init(mode: .media))
        e.drain()
        XCTAssertTrue(e.running)
        for i in 10..<15 { e.play(clientId: 1, packetId: i, opus: all[i]) }
        XCTAssertTrue(waitUntil(5) { e.playerCount == 1 })
        e.stop()
        XCTAssertFalse(e.running)
        try e.startNow(capture: false)      // and again: nothing is left over that would be in the way
        XCTAssertTrue(e.running)
    }

    /// Switching the audio on can take iOS seconds. Nothing waits for it: neither connecting nor leaving meanwhile.
    func testTheScreenNeverWaitsForTheAudio() throws {
        let e = VoiceEngine()
        var longest = 0.0
        for _ in 0..<5 {
            let from = Date()
            e.start(capture: false)
            e.change(to: .init(mode: .media))
            e.stop()
            e.start(capture: false)
            e.change(to: .init(mode: .call))
            e.stop()
            longest = max(longest, Date().timeIntervalSince(from))
        }
        XCTAssertLessThan(longest, 0.25)
        e.drain()
        // What was taken back at once costs nothing: each engine is work for iOS's audio service, which can choke on it
        XCTAssertLessThanOrEqual(e.enginesMade, 3)
        XCTAssertFalse(e.running, "left last")
        e.start(capture: false)
        XCTAssertTrue(waitUntil(60) { e.running }, "and in again")
        e.drain()
        let made = e.enginesMade
        for mode in [VoiceEngine.PlaybackMode.ear, .call, .media, .call] { e.change(to: .init(mode: mode)); e.drain() }
        XCTAssertEqual(e.enginesMade, made, "listening only, the same engine plays every way")
        e.stop()
        e.drain()
        XCTAssertFalse(e.running)
    }
}

/// The way a call really starts: with the microphone, cleaned by the phone. The simulator has to be given the permission first
/// (the deep workflow does).
final class CallWithAMicrophoneTests: XCTestCase {
    func testEveryWayOfPlayingWithTheMicrophoneOn() throws {
        guard AVAudioSession.sharedInstance().recordPermission == .granted else { throw XCTSkip("no permission for the microphone") }
        // The test before lets go of the audio a little after its end
        _ = waitUntil(2) { false }
        let e = VoiceEngine()
        e.onTrouble = { print("MICROPHONE trouble: \($0.map { "\($0)" } ?? "over")") }
        let frames = Guarded(wrappedValue: 0)
        e.configure(activation: .always, threshold: 0, tailMs: 0, micGain: 1)
        e.setGate(allowed: true, held: false)
        e.onFrame = { _ in frames.change { $0 += 1 } }
        func more(_ what: String) {
            let from = frames.wrappedValue
            XCTAssertTrue(waitUntil(15) { frames.wrappedValue > from + 25 }, "\(what): \(frames.wrappedValue - from) frames")
        }
        for setup in [VoiceEngine.Setup(mode: .call), .init(mode: .media), .init(mode: .media, noiseRemoval: true), .init(mode: .ear), .init(mode: .call, mixing: false)] {
            e.change(to: setup)
            do { try e.startNow() } catch { print("MICROPHONE \(setup.mode) cleaned \(setup.cleansMicrophone): \(error)"); XCTFail("\(setup): \(error)"); continue }
            more("\(setup)")
            e.interruption(true)
            e.interruption(false)
            more("\(setup) after a phone call")
            e.stop()
            print("MICROPHONE \(setup.mode) cleaned \(setup.cleansMicrophone) mixing \(setup.mixing): works")
        }
        // Changed while it runs
        try e.startNow()
        for mode in [VoiceEngine.PlaybackMode.media, .ear, .call] { e.change(to: .init(mode: mode)); e.drain(); more("changed to \(mode)") }
        e.stop()
    }
}

/// The screen on its way from the part that records it.
final class ScreenRoadTests: XCTestCase {
    /// AltStore and Sideloadly rename the parts of an app: the picker is given the name the part really has.
    func testTheRecordingPartIsFoundByItsRealName() throws {
        XCTAssertEqual(ScreenPart.identifier(), "dev.teamsheep.app.broadcast")
        XCTAssertNil(ScreenPart.identifier(in: Bundle(for: Self.self)), "left out")
        // As an installer leaves it
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("Renamed-\(UUID().uuidString).app")
        let part = app.appendingPathComponent("PlugIns/TeamsheepBroadcast.appex"), other = app.appendingPathComponent("PlugIns/A.appex")
        defer { try? FileManager.default.removeItem(at: app) }
        func plist(_ id: String, _ kind: String) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "XPC!", "NSExtension": ["NSExtensionPointIdentifier": kind]], format: .xml, options: 0)
        }
        for (url, id, kind) in [(other, "dev.teamsheep.app.ABCDE12345.widgets", "com.apple.widgetkit-extension"),
                                (part, "dev.teamsheep.app.ABCDE12345.broadcast", "com.apple.broadcast-services-upload")] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try plist(id, kind).write(to: url.appendingPathComponent("Info.plist"))
        }
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "dev.teamsheep.app.ABCDE12345"], format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        XCTAssertEqual(ScreenPart.identifier(in: try XCTUnwrap(Bundle(url: app))), "dev.teamsheep.app.ABCDE12345.broadcast")
    }

    func testAboutThirtyPicturesASecond() {
        for hz in [60.0, 120.0] {
            let pace = FramePace()
            var taken = 0
            for i in 0..<Int(hz) { if pace.takes(100 + Double(i) / hz + (i % 2 == 0 ? 0.001 : -0.001)) { taken += 1 } }
            XCTAssertEqual(Double(taken), 30, accuracy: 2, "\(hz) Hz")
        }
        let slow = FramePace()
        XCTAssertEqual((0..<10).filter { slow.takes(Double($0) / 24) }.count, 10, "slower ones all go")
    }

    /// Pictures and sound come on two threads, and each packet still arrives whole.
    func testPicturesAndSoundAtOnce() throws {
        let receiver = FrameReceiver()
        let lock = NSLock()
        var pictures = 0, sounds = 0, wrong = 0
        receiver.onFrame = { b in
            CVPixelBufferLockBaseAddress(b, .readOnly)
            let y = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
            let ok = CVPixelBufferGetWidth(b) == 640 && y[0] == 77 && y[639] == 77
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            lock.lock(); pictures += 1; if !ok { wrong += 1 }; lock.unlock()
        }
        receiver.onAudio = { s, rate in lock.lock(); sounds += 1; if s.count != 500 || rate != 44100 || s.contains(where: { $0 != 5 }) { wrong += 1 }; lock.unlock() }
        try receiver.start()
        defer { receiver.stop() }
        let sender = FrameSender()
        XCTAssertTrue(sender.connect())
        let picture = FrameBridge.header(width: 640, height: 360, count: 640 * 360 * 3 / 2) + [UInt8](repeating: 77, count: 640 * 360 * 3 / 2)
        let sound = AppAudioPacket.packet([Int16](repeating: 5, count: 500), sampleRate: 44100)
        DispatchQueue.concurrentPerform(iterations: 2) { which in
            for _ in 0..<60 { XCTAssertEqual(sender.send(which == 0 ? picture : sound), .sent) }
        }
        XCTAssertTrue(waitUntil(10) { lock.lock(); defer { lock.unlock() }; return pictures == 60 && sounds == 60 }, "\(pictures) pictures, \(sounds) sounds")
        XCTAssertEqual(wrong, 0)
        sender.close()
    }

    /// The app stops the share (or is gone): the recording part finds out once, and lives to say so.
    func testTheAppIsGone() throws {
        let receiver = FrameReceiver()
        try receiver.start()
        let sender = FrameSender()
        XCTAssertTrue(sender.connect())
        XCTAssertTrue(sender.isOpen)
        let sound = AppAudioPacket.packet([Int16](repeating: 5, count: 5000), sampleRate: 44100)
        XCTAssertEqual(sender.send(sound), .sent)
        receiver.stop()
        var ended = 0
        for _ in 0..<50 where ended == 0 { if sender.send(sound) == .ended { ended += 1 }; Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(sender.send(sound), .closed)
        XCTAssertFalse(sender.isOpen)
        XCTAssertFalse(FrameSender().connect(), "nobody waits for a share")
    }
}

/// An encoder that takes pictures and never gives any, as the phone's can when iOS has taken it away.
private final class SilentEncoder: NSObject, RTCVideoEncoder {
    @Guarded static var asked = 0
    func setCallback(_ callback: RTCVideoEncoderCallback?) {}
    func startEncode(with settings: RTCVideoEncoderSettings, numberOfCores: Int32) -> Int { 0 }
    func release() -> Int { 0 }
    func encode(_ frame: RTCVideoFrame, codecSpecificInfo info: RTCCodecSpecificInfo?, frameTypes: [NSNumber]) -> Int { Self.asked += 1; return 0 }
    func setBitrate(_ bitrateKbit: UInt32, framerate: UInt32) -> Int32 { 0 }
    func implementationName() -> String { "silent" }
    func scalingSettings() -> RTCVideoEncoderQpThresholds? { nil }
    var resolutionAlignment: Int { 1 }
    var applyAlignmentToAllSimulcastLayers: Bool { false }
    var supportsNativeHandle: Bool { true }
}

final class ShareCareTests: XCTestCase {
    /// Nothing moves on the screen, so iOS sends no new pictures: someone who starts watching sees it all the same.
    func testAStillScreenIsSeenByALateViewer() throws {
        let server = FakeServer()
        server.sharer.prepareShare(name: "Still", listen: false)
        server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: 3))
        XCTAssertTrue(waitUntil(10) { server.sharer.shareLive })
        waitUntil(3) { false }
        server.watcher.watch(streamerId: 1, streamId: server.streamId)
        XCTAssertTrue(waitUntil(30) { server.watcher.videoTrack != nil })
        let counter = FrameCounter()
        // A Mac's encoder can take long to begin: the stream is started over then, with a new track
        var track: RTCVideoTrack?
        func follow() { if let t = server.watcher.videoTrack, t !== track { track = t; t.add(counter) } }
        XCTAssertTrue(waitUntil(40) { follow(); return counter.count >= 2 }, "\(counter.count) pictures, sent again \(server.sharer.picturesSentAgain) times")
        XCTAssertGreaterThan(server.sharer.picturesSentAgain, 1)
        server.watcher.stopWatching()
        server.sharer.stopShare()
    }

    /// The phone's encoder gives nothing: the viewer's stream goes on without it.
    func testTheShareGoesOnWithoutThePhonesEncoder() throws {
        ShareEncoders.instead = { $0.name.uppercased() == "H264" ? SilentEncoder() : nil }
        defer { ShareEncoders.instead = nil }
        SilentEncoder.asked = 0
        let server = FakeServer()
        server.sharer.prepareShare(name: "Test screen", listen: false)
        var step = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            step += 1
            server.sharer.shareFrame(makeNV12(width: 640, height: 360, step: step))
        }
        defer { timer.invalidate() }
        XCTAssertTrue(waitUntil(10) { server.sharer.shareLive })
        server.watcher.watch(streamerId: 1, streamId: server.streamId)
        XCTAssertTrue(waitUntil(30) { server.watcher.videoTrack != nil })
        let counter = FrameCounter()
        // While nothing comes the watcher may start the stream over, with a new track
        var track: RTCVideoTrack?
        func follow() { if let t = server.watcher.videoTrack, t !== track { track = t; t.add(counter) } }
        XCTAssertTrue(waitUntil(45) { follow(); return counter.count >= 20 }, "\(counter.count) pictures; the silent encoder was asked \(SilentEncoder.asked) times")
        XCTAssertGreaterThan(SilentEncoder.asked, 0, "H.264 is still tried first")
        server.watcher.stopWatching()
        server.sharer.stopShare()
    }
}

final class CameraFormTests: XCTestCase {
    /// Among an iPhone's dozens of forms: the chosen size, enough pictures a second, the wide shape, 8 bits.
    func testTheRightFormIsTaken() {
        typealias F = CameraControls.Form
        let all = [F(width: 640, height: 480, fps: 30), F(width: 1280, height: 720, fps: 30), F(width: 1280, height: 720, fps: 60, plain: false),
                   F(width: 1280, height: 720, fps: 240), F(width: 1280, height: 720, fps: 60), F(width: 1920, height: 1080, fps: 30, plain: false),
                   F(width: 1920, height: 1080, fps: 30), F(width: 1920, height: 1080, fps: 60), F(width: 1920, height: 1440, fps: 30),
                   F(width: 3840, height: 2160, fps: 30), F(width: 4032, height: 3024, fps: 30)]
        func pick(_ height: Int, _ fps: Int) -> F {
            var o = ShareOptions(); o.height = height; o.fps = fps
            return all.min { $0.cost(o) < $1.cost(o) }!
        }
        XCTAssertEqual(pick(720, 30).fps, 30); XCTAssertEqual(pick(720, 30).height, 720)
        XCTAssertEqual(pick(720, 60).fps, 60); XCTAssertTrue(pick(720, 60).plain)
        XCTAssertEqual(pick(1080, 30).fps, 30); XCTAssertTrue(pick(1080, 30).plain)
        XCTAssertEqual(pick(1080, 60).fps, 60)
        XCTAssertEqual(pick(1440, 30).height, 1440)
        XCTAssertEqual(pick(0, 30).height, 2160, "Source is the largest video, not a photo")
        XCTAssertEqual(pick(480, 30).height, 480)
    }

    func testTheMiddleOfAPictureIsTaken() {
        typealias C = DualCamera.Composer
        let whole = C.Place(x: 0, y: 0, width: 720, height: 1280)
        XCTAssertEqual(C.middle(width: 720, height: 1280, for: whole), whole)
        XCTAssertEqual(C.middle(width: 1080, height: 1920, for: whole), C.Place(x: 0, y: 0, width: 1080, height: 1920))
        let wide = C.middle(width: 1280, height: 720, for: whole)
        XCTAssertEqual(wide.height, 720); XCTAssertEqual(wide.width, 404); XCTAssertEqual(wide.x, 438)
        for p in [C.small, wide] { XCTAssertTrue([p.x, p.y, p.width, p.height].allSatisfy { $0 % 2 == 0 }, "\(p)") }
    }

    /// A stream the app decodes itself (VP8, AV1) can be shown in the floating window too.
    func testPicturesOfThreePlanes() throws {
        let made = RTCI420Buffer(width: 64, height: 48)
        let mutable = RTCMutableI420Buffer(width: 64, height: 48)
        memset(mutable.mutableDataY, 90, Int(mutable.strideY) * 48)
        memset(mutable.mutableDataU, 40, Int(mutable.strideU) * 24)
        memset(mutable.mutableDataV, 210, Int(mutable.strideV) * 24)
        XCTAssertNotNil(PixelMaker().pixels(from: made))
        let out = try XCTUnwrap(PixelMaker().pixels(from: mutable))
        XCTAssertEqual(CVPixelBufferGetWidth(out), 64)
        CVPixelBufferLockBaseAddress(out, .readOnly)
        let y = CVPixelBufferGetBaseAddressOfPlane(out, 0)!.assumingMemoryBound(to: UInt8.self)
        let uv = CVPixelBufferGetBaseAddressOfPlane(out, 1)!.assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual([y[0], y[63], uv[0], uv[1], uv[62], uv[63]], [90, 90, 40, 210, 40, 210])
        CVPixelBufferUnlockBaseAddress(out, .readOnly)
        // And on its way to the window
        let floating = FloatingPicture()
        for _ in 0..<10 { floating.renderFrame(RTCVideoFrame(buffer: mutable, rotation: ._0, timeStampNs: 1)) }
        XCTAssertEqual(floating.enqueued, 1, "one in ten while the window is closed")
        floating.open = true
        for _ in 0..<3 { floating.renderFrame(RTCVideoFrame(buffer: mutable, rotation: ._0, timeStampNs: 1)) }
        XCTAssertEqual(floating.enqueued, 4)
    }
}

final class PickedPhotoTests: XCTestCase {
    /// A 48 megapixel photo taken sideways comes small and upright, and several come in their order.
    func testBigPhotosComeSmall() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        func photo(_ w: CGFloat, _ h: CGFloat) -> NSItemProvider {
            let jpeg = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { c in
                UIColor.orange.setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            }.jpegData(compressionQuality: 0.5)!
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("photo-\(UUID().uuidString).jpg")
            try? jpeg.write(to: url)
            return NSItemProvider(contentsOf: url)!
        }
        let got = expectation(description: "photos")
        var out = [Data]()
        PhotoPicker.shrink([photo(8064, 6048), photo(900, 3000), photo(320, 200)]) { out = $0; got.fulfill() }
        wait(for: [got], timeout: 60)
        XCTAssertEqual(out.compactMap { UIImage(data: $0)?.size }, [CGSize(width: 1600, height: 1200), CGSize(width: 480, height: 1600), CGSize(width: 320, height: 200)])
    }

    func testNamesFromAServerStayInTheirFolder() {
        XCTAssertEqual(FileBrowserModel.ownName("notes.txt"), "notes.txt")
        XCTAssertEqual(FileBrowserModel.ownName("../../Library/Preferences/x.plist"), "x.plist")
        XCTAssertEqual(FileBrowserModel.ownName(".."), "file")
        XCTAssertEqual(FileBrowserModel.ownName("a\\b.png"), "b.png")
        XCTAssertEqual(FileBrowserModel.ownName(""), "file")
    }
}

final class InstalledAppTests: XCTestCase {
    /// iOS's questions for permission, and what it says when the recording stops, are in every language of the app.
    func testIOSAsksInTheLanguage() throws {
        let part = try XCTUnwrap(Bundle(url: try XCTUnwrap(Bundle.main.builtInPlugInsURL).appendingPathComponent("TeamsheepBroadcast.appex")))
        for l in Tr.languages {
            let folder = try XCTUnwrap(Bundle.main.url(forResource: l.code, withExtension: "lproj"), l.code)
            let texts = try XCTUnwrap(NSDictionary(contentsOf: folder.appendingPathComponent("InfoPlist.strings")) as? [String: String], l.code)
            for key in ["NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSLocalNetworkUsageDescription", "NSPhotoLibraryAddUsageDescription"] {
                let own = try XCTUnwrap(Bundle.main.infoDictionary?[key] as? String, key)
                let said = try XCTUnwrap(texts[key], "\(l.code) \(key)")
                if l.code == "en" { XCTAssertEqual(said, own) } else { XCTAssertNotEqual(said, own, l.code) }
            }
            let there = try XCTUnwrap(part.url(forResource: l.code, withExtension: "lproj"), l.code)
            let stopped = NSDictionary(contentsOf: there.appendingPathComponent("Localizable.strings")) as? [String: String]
            XCTAssertNotNil(stopped?["Sharing has stopped."], l.code)
        }
    }

    /// The Keychain can't be read for a moment: the identity isn't replaced by a new one (every server would see a stranger).
    func testAnIdentityOutOfReachIsNotReplaced() throws {
        final class Locked: SecretStore {
            var kept = [String: String](), shut = false
            func get(_ a: String) -> String? { shut ? nil : kept[a] }
            func set(_ a: String, _ v: String?) { kept[a] = v }
            func locked(_ a: String) -> Bool { shut }
        }
        let store = Locked()
        let d = try XCTUnwrap(UserDefaults(suiteName: "locked-\(UUID().uuidString)"))
        let book = IdentityBook(secrets: store, defaults: d)
        let first = try book.active().export()
        store.shut = true
        XCTAssertThrowsError(try book.active())
        store.shut = false
        XCTAssertEqual(try book.active().export(), first)
    }
}
