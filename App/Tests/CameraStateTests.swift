import XCTest
import AVFoundation
import WebRTC
import CryptoKit
import ActivityKit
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
        for e in SoundEvent.allCases where !e.packOnly {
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
        let media = VoiceEngine.session(for: .init(mode: .media), capture: false)
        XCTAssertEqual(media.0, .playback)
        let call = VoiceEngine.session(for: .init(mode: .call), capture: true)
        XCTAssertEqual(call.1, .voiceChat)
        XCTAssertTrue(call.2.contains(.defaultToSpeaker))
        let ear = VoiceEngine.session(for: .init(mode: .ear, headphones: false), capture: true)
        XCTAssertFalse(ear.2.contains(.defaultToSpeaker))
        XCTAssertFalse(ear.2.contains(.allowBluetooth))
    }
    func testSettingsDecodeOlder() throws {
        let v = try JSONDecoder().decode(VoiceSettings.self, from: Data("{\"tailMs\":300}".utf8))
        XCTAssertEqual(v.playAs, .call, "without echo, as PocketTS")
        XCTAssertTrue(v.useHeadphones)
        XCTAssertFalse(v.noiseRemoval)
        // Up to test52 "Media" was what you got without choosing; "At your ear" somebody chose
        XCTAssertEqual(try JSONDecoder().decode(VoiceSettings.self, from: Data("{\"playbackMode\":\"Media\"}".utf8)).playAs, .call)
        XCTAssertEqual(try JSONDecoder().decode(VoiceSettings.self, from: Data("{\"playbackMode\":\"At your ear\"}".utf8)).playAs, .ear)
        var w = VoiceSettings(); w.playAs = .ear
        let r = try JSONDecoder().decode(VoiceSettings.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(r.playAs, .ear)
    }

    /// Another app's sound (a game, a video) must not take the audio from a call, or iOS puts the app to sleep with it.
    func testOtherAppsSoundGoesOnBesideOurs() {
        for mode in VoiceEngine.PlaybackMode.allCases {
            for capture in [true, false] {
                XCTAssertTrue(VoiceEngine.session(for: .init(mode: mode), capture: capture).2.contains(.mixWithOthers), "\(mode) \(capture)")
                XCTAssertFalse(VoiceEngine.session(for: .init(mode: mode, mixing: false), capture: capture).2.contains(.mixWithOthers), "the headset's button")
            }
        }
    }

    /// Out of the loudspeaker the others would hear themselves: the phone takes the echo out unless voices play as media.
    func testTheMicrophoneIsCleanedLikeInAPhoneCall() {
        XCTAssertTrue(VoiceEngine.Setup().cleansMicrophone)
        XCTAssertTrue(VoiceEngine.Setup(mode: .ear).cleansMicrophone)
        XCTAssertFalse(VoiceEngine.Setup(mode: .media).cleansMicrophone)
        XCTAssertTrue(VoiceEngine.Setup(mode: .media, noiseRemoval: true).cleansMicrophone)
        XCTAssertEqual(VoiceEngine.session(for: .init(mode: .media, noiseRemoval: true), capture: true).1, .voiceChat)
        XCTAssertEqual(VoiceEngine.session(for: .init(mode: .media), capture: true).1, .default)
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

final class DraftsAndLogTests: XCTestCase {
    func testDraftsStayWithTheirChat() {
        var d = Drafts()
        // Typing in the channel, then opening a private chat: the box empties, the draft waits
        XCTAssertEqual(d.switchChat(from: nil, to: "uid-anna", current: "hello everyone"), "")
        // Typing to Anna, back to the channel: the channel's text returns
        XCTAssertEqual(d.switchChat(from: "uid-anna", to: nil, current: "hi Anna"), "hello everyone")
        XCTAssertEqual(d.switchChat(from: nil, to: "uid-anna", current: "hello everyone"), "hi Anna")
        d.sent(in: "uid-anna")
        XCTAssertEqual(d.switchChat(from: "uid-anna", to: nil, current: ""), "hello everyone")
        XCTAssertEqual(d.switchChat(from: nil, to: "uid-anna", current: ""), "")
    }

    func testDebugLogKeepsPeopleOut() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let log = DebugLog(directory: dir)
        log.add("Joined \(LogPrivacy.server("example.org:9987")) as \(LogPrivacy.person("Alice")) said \(LogPrivacy.message("secret words"))")
        log.add("Plain line with 203.0.113.9 and a link https://example.org/x")
        let t = log.text()
        XCTAssertTrue(t.contains("build"), "the first line names the build")
        XCTAssertFalse(t.contains("example.org"))
        XCTAssertFalse(t.contains("Alice"))
        XCTAssertFalse(t.contains("secret words"))
        XCTAssertFalse(t.contains("203.0.113.9"))
        XCTAssertTrue(t.contains("[server 1]") || t.contains("server 1"), t)
        // It was written to the file as it went: a second log (the next run) finds it as the run before
        _ = log.text()
        let next = DebugLog(directory: dir)
        XCTAssertTrue(next.previousText().contains("[server 1]") || next.previousText().contains("server 1"))
        XCTAssertFalse(next.previousText().contains("Alice"))
    }
}

final class ServerLinkTests: XCTestCase {
    func testLinks() {
        let a = ServerLink.from(URL(string: "ts3server://ts.example.com?port=9988&nickname=Sheep&password=pw%20x")!)
        XCTAssertEqual(a, JoinLink(address: "ts.example.com:9988", nickname: "Sheep", password: "pw x"))
        XCTAssertEqual(ServerLink.from(URL(string: "teamspeak://ts.example.com")!)?.address, "ts.example.com")
        XCTAssertNil(ServerLink.from(URL(string: "https://ts.example.com")!))
        XCTAssertNil(ServerLink.from(URL(string: "ts3server://")!))
    }

    func testAChannelByItsId() {
        let games = ServerModel.Channel(id: 12, parent: 0, order: 0, name: "Games")
        XCTAssertEqual(ChannelMatch.find("/12", in: [games])?.id, 12)
        XCTAssertNil(ChannelMatch.find("/13", in: [games]))
        XCTAssertEqual(ChannelMatch.find("games", in: [games])?.id, 12)
    }
}

final class ChannelSearchTests: XCTestCase {
    func testSearch() {
        let lobby = ServerModel.Channel(id: 1, parent: 0, order: 0, name: "Lobby")
        let games = ServerModel.Channel(id: 2, parent: 0, order: 1, name: "Café Games")
        let anna = ServerModel.Client(id: 10, channel: 1, nickname: "Anna")
        let bob = ServerModel.Client(id: 11, channel: 2, nickname: "Bob")
        let rows = [ServerView.Row(channel: lobby, clients: [anna], depth: 0), ServerView.Row(channel: games, clients: [bob], depth: 0)]
        XCTAssertEqual(ChannelSearch.filter(rows, query: "").count, 2)
        XCTAssertEqual(ChannelSearch.filter(rows, query: "cafe").map { $0.channel.id }, [2])          // by channel name, accents ignored
        XCTAssertEqual(ChannelSearch.filter(rows, query: "cafe").first?.clients.map { $0.id }, [11])  // with everyone in it
        XCTAssertEqual(ChannelSearch.filter(rows, query: "ann").map { $0.channel.id }, [1])           // by person
        XCTAssertEqual(ChannelSearch.filter(rows, query: "zzz").count, 0)
    }
}

final class ChannelInfoTests: XCTestCase {
    func testRows() {
        var ch = ServerModel.Channel(id: 9, parent: 0, order: 0, name: "Lobby")
        ch.maxClients = 5; ch.hasPassword = true; ch.isDefault = true; ch.codec = 5; ch.codecQuality = 8; ch.neededTalkPower = 20
        let r = Dictionary(uniqueKeysWithValues: ChannelInfo.rows(ch, people: 2).map { ($0.0, $0.1) })
        XCTAssertEqual(r["People"], "2 / 5")
        XCTAssertEqual(r["Password"], "Yes")
        XCTAssertEqual(r["Sound"], "Opus Music, Quality: 8")
        XCTAssertEqual(r["Type"], "Permanent")
        XCTAssertNotNil(r["Default"]); XCTAssertEqual(r["Needed talk power"], "20"); XCTAssertEqual(r["Number"], "9")
        ch.maxClients = -1
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: ChannelInfo.rows(ch, people: 3).map { ($0.0, $0.1) })["People"], "3")
    }
}

final class IdentityBookTests: XCTestCase {
    private final class Memory: SecretStore {
        var items = [String: String]()
        func get(_ a: String) -> String? { items[a] }
        func set(_ a: String, _ v: String?) { items[a] = v }
    }

    private func book() -> (IdentityBook, Memory) {
        let mem = Memory()
        let d = UserDefaults(suiteName: "idbook-\(UUID().uuidString)")!
        return (IdentityBook(secrets: mem, defaults: d), mem)
    }

    func testTheOldIdentityIsTheFirst() throws {
        let (b, mem) = book()
        // An identity made by an earlier version sits under "identity"
        let old = try Identity.generate(securityLevel: 0)
        mem.items["identity"] = old.export()
        XCTAssertEqual(b.entries.map { $0.id }, [IdentityBook.legacyId])
        XCTAssertEqual(try b.active().export(), old.export())
    }

    func testAddSwitchDelete() throws {
        let (b, _) = book()
        let first = try b.active()
        let e = try b.add(name: "  Work  ", level: 0)
        XCTAssertEqual(e.name, "Work")
        XCTAssertEqual(b.entries.count, 2)
        XCTAssertEqual(try b.active().export(), first.export())            // still the first
        b.activeId = e.id
        XCTAssertNotEqual(try b.active().export(), first.export())
        XCTAssertFalse(b.delete(e.id), "the identity in use can't be deleted")
        b.activeId = IdentityBook.legacyId
        XCTAssertTrue(b.delete(e.id))
        XCTAssertEqual(b.entries.count, 1)
        XCTAssertFalse(b.delete(IdentityBook.legacyId), "the last one stays")
    }

    func testImportExportAndRename() throws {
        let (b, _) = book()
        let other = try Identity.generate(securityLevel: 0)
        let e = try b.importText(name: "", text: other.export())
        XCTAssertEqual(e.name, "Imported identity")
        XCTAssertEqual(b.exportText(e.id), other.export())
        b.rename(e.id, to: "Friend's")
        XCTAssertEqual(b.entries.last?.name, "Friend's")
        XCTAssertThrowsError(try b.importText(name: "x", text: "not an identity"))
        XCTAssertEqual(b.entries.count, 2)
    }
}

final class FavouritesTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "fav-\(UUID().uuidString)")! }

    func testOldFavouritesStillLoad() throws {
        let d = defaults()
        d.set(Data("[{\"address\":\"a.example\",\"nickname\":\"Me\"}]".utf8), forKey: "recentServers")
        let l = RecentServers.load(d)
        XCTAssertEqual(l.first?.address, "a.example"); XCTAssertEqual(l.first?.folder, ""); XCTAssertEqual(l.first?.channel, "")
    }

    func testRememberKeepsFolderAndChannelAndGroups() {
        let d = defaults()
        RecentServers.remember(RecentServer(address: "a.example", nickname: "Me"), in: d)
        RecentServers.remember(RecentServer(address: "b.example", nickname: "Me"), in: d)
        RecentServers.update(address: "a.example", folder: " Friends ", channel: "Games/Chess", channelPassword: nil, in: d)
        RecentServers.remember(RecentServer(address: "A.example", nickname: "Other"), in: d)     // connected again
        let l = RecentServers.load(d)
        XCTAssertEqual(l.first?.folder, "Friends"); XCTAssertEqual(l.first?.channel, "Games/Chess"); XCTAssertEqual(l.first?.nickname, "Other")
        XCTAssertEqual(l.count, 2)
        let g = RecentServers.grouped(l)
        XCTAssertEqual(g.map { $0.folder }, ["", "Friends"])      // no folder first
        XCTAssertEqual(g[1].servers.count, 1)
    }

    func testTheStartChannelIsFoundWhereItIsNow() {
        func channels(_ list: [(Int, Int, String)]) -> OrderedDict<Int, ServerModel.Channel> {
            var all = OrderedDict<Int, ServerModel.Channel>()
            for (id, parent, name) in list { all[id] = ServerModel.Channel(id: id, parent: parent, order: 0, name: name) }
            return all
        }
        let start = StartChannel(path: "Games/Lobby", id: 5)
        XCTAssertEqual(start.among(channels([(2, 0, "Games"), (5, 2, "Lobby")])), start)
        XCTAssertEqual(start.among(channels([(2, 0, "Games"), (5, 2, "Hall")])), StartChannel(path: "Games/Hall", id: 5), "renamed")
        XCTAssertEqual(start.among(channels([(2, 0, "Games"), (5, 0, "Lobby")])), StartChannel(path: "Lobby", id: 5), "moved")
        XCTAssertEqual(start.among(channels([(2, 0, "Games"), (9, 2, "Lobby"), (5, 0, "Music")])), StartChannel(path: "Games/Lobby", id: 9), "made anew, and its old id is another's")
        XCTAssertEqual(StartChannel(path: "games/lobby").among(channels([(2, 0, "Games"), (5, 2, "Lobby")])), start, "typed")
        XCTAssertEqual(StartChannel(path: "/5").among(channels([(2, 0, "Games"), (5, 2, "Lobby")])), start, "by its id, as links name it")
        XCTAssertNil(start.among(channels([(2, 0, "Games")])), "gone")
    }

    func testTheStartChannelIsKeptForEachServer() {
        let d = defaults()
        for a in ["a.example", "b.example"] { RecentServers.remember(RecentServer(address: a, nickname: "Me"), in: d) }
        func a() -> RecentServer? { RecentServers.load(d).first { $0.address.lowercased() == "a.example" } }
        RecentServers.setStart(StartChannel(path: "Games/Lobby", id: 5), for: "A.example", in: d)
        RecentServers.setLast(StartChannel(path: "Music", id: 7), for: "a.example", in: d)
        XCTAssertEqual(a()?.start, StartChannel(path: "Games/Lobby", id: 5))
        XCTAssertEqual(a()?.channel, "Games/Lobby", "the favourite shows it")
        XCTAssertNil(RecentServers.load(d).first { $0.address == "b.example" }?.start, "another server")
        RecentServers.remember(RecentServer(address: "a.example", nickname: "Me"), in: d)     // connected again
        XCTAssertEqual(a()?.start?.id, 5); XCTAssertEqual(a()?.last?.path, "Music")
        // The favourite edited: the same channel keeps its id, another one's isn't known yet
        RecentServers.update(address: "a.example", folder: "Friends", channel: "Games/Lobby", channelPassword: nil, in: d)
        XCTAssertEqual(a()?.channelId, 5)
        RecentServers.update(address: "a.example", folder: "Friends", channel: "Music", channelPassword: nil, in: d)
        XCTAssertEqual(a()?.start, StartChannel(path: "Music", id: 0))
        RecentServers.setStart(nil, for: "a.example", in: d)
        XCTAssertNil(a()?.start); XCTAssertEqual(a()?.folder, "Friends")
        RecentServers.forgetLast(in: d)
        XCTAssertNil(a()?.last)
    }

    func testChannelMatch() {
        let games = ServerModel.Channel(id: 1, parent: 0, order: 0, name: "Games")
        let chess = ServerModel.Channel(id: 2, parent: 1, order: 0, name: "Chess")
        let other = ServerModel.Channel(id: 3, parent: 0, order: 1, name: "Chess")
        let all = [games, chess, other]
        XCTAssertEqual(ChannelMatch.find("games", in: all)?.id, 1)
        XCTAssertEqual(ChannelMatch.find("Games/Chess", in: all)?.id, 2)         // the one inside Games
        XCTAssertEqual(ChannelMatch.find("Chess", in: all)?.id, 2)               // first by name
        XCTAssertNil(ChannelMatch.find("Lobby/Chess", in: all))
        XCTAssertNil(ChannelMatch.find("", in: all))
    }
}

final class CallPauseTests: XCTestCase {
    func testPauseFlagAndSettings() throws {
        let s = StreamEngine()
        XCTAssertFalse(s.pausedByCall)
        s.setPausedByCall(true); XCTAssertTrue(s.pausedByCall)
        s.setPausedByCall(true)
        s.setPausedByCall(false); XCTAssertFalse(s.pausedByCall)
        let v = try JSONDecoder().decode(VoiceSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(v.pauseStreamsInCalls)
        XCTAssertEqual(try Commands.parse(Commands.build("tokenuse", ("token", "ab+cd/ef"), ("return_code", "token-use"))).params["token"], "ab+cd/ef")
    }
}

final class LineQualityTests: XCTestCase {
    func testText() {
        XCTAssertEqual(LineQuality.text(pingMs: 34, lossPercent: 0), "34 ms")
        XCTAssertEqual(LineQuality.text(pingMs: 80, lossPercent: 7), "80 ms · Packet loss 7 %")
        XCTAssertEqual(LineQuality.text(pingMs: nil, lossPercent: 20), "No answer")
        XCTAssertNil(LineQuality.text(pingMs: nil, lossPercent: 0))
    }
}

final class NoiseRemoverTests: XCTestCase {
    private func noise(_ n: Int, amplitude: Int32, seed: UInt64) -> [Int16] {
        var x = seed
        var out = [Int16]()
        for _ in 0..<n {
            x = x &* 6364136223846793005 &+ 1442695040888963407
            let v = Int32(truncatingIfNeeded: (x >> 33) % UInt64(2 * amplitude + 1)) - amplitude
            out.append(Int16(v))
        }
        return out
    }

    private func energy(_ s: ArraySlice<Int16>) -> Double { s.reduce(0) { $0 + Double($1) * Double($1) } }

    func testSteadyNoiseIsTakenOut() throws {
        let remover = try XCTUnwrap(NoiseRemover())
        var samples = noise(480 * 200, amplitude: 3000, seed: 7)       // two seconds of hiss
        let before = energy(samples[(480 * 100)...])
        remover.process(&samples, from: 0, count: samples.count)
        let after = energy(samples[(480 * 100)...])
        XCTAssertLessThan(after, before * 0.25, "the hiss should be mostly gone (\(after / before))")
    }

    func testSilenceStaysSilentAndOnlyWholePiecesAreTouched() throws {
        let remover = try XCTUnwrap(NoiseRemover())
        var quiet = [Int16](repeating: 0, count: 480 * 4 + 100)
        remover.process(&quiet, from: 0, count: quiet.count)
        XCTAssertTrue(quiet.allSatisfy { abs(Int($0)) < 50 })
        var tail = noise(480 + 200, amplitude: 1000, seed: 3)
        let last = Array(tail[480...])
        remover.process(&tail, from: 0, count: tail.count)
        XCTAssertEqual(Array(tail[480...]), last, "a part-piece is left for the next call")
    }

    func testSettingDecodes() throws {
        XCTAssertFalse(try JSONDecoder().decode(VoiceSettings.self, from: Data("{}".utf8)).aiNoiseRemoval)
    }
}

final class CommunityTests: XCTestCase {
    func testEveryEntryIsATypedAddress() {
        XCTAssertEqual(CommunityServers.list.count, 6)
        for s in CommunityServers.list { XCTAssertNotNil(ServerAddress.parse(s.address), s.address) }
        XCTAssertEqual(Set(CommunityServers.list.map { $0.address }).count, 6)
    }
}

final class FloatingPictureTests: XCTestCase {
    func testPicturesBecomeSamplesAndReachTheLayer() throws {
        let f = FloatingPicture()
        let px = makeNV12(width: 320, height: 180, step: 1)
        let sample = try XCTUnwrap(FloatingPicture.sampleBuffer(from: px))
        XCTAssertTrue(CMSampleBufferIsValid(sample))
        let dims = CMVideoFormatDescriptionGetDimensions(try XCTUnwrap(CMSampleBufferGetFormatDescription(sample)))
        XCTAssertEqual(Int(dims.width), 320); XCTAssertEqual(Int(dims.height), 180)
        for i in 0..<5 {
            f.renderFrame(RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: makeNV12(width: 320, height: 180, step: i)), rotation: ._0, timeStampNs: Int64(i) * 33_000_000))
        }
        XCTAssertEqual(f.enqueued, 5)
        XCTAssertEqual(f.skipped, 0)
        XCTAssertNotEqual(f.layer.status, .failed)
        f.renderFrame(nil)
        XCTAssertEqual(f.enqueued, 5)
    }
}

final class ServerIdentityTests: XCTestCase {
    private final class Mem: SecretStore {
        var items = [String: String]()
        func get(_ account: String) -> String? { items[account] }
        func set(_ account: String, _ value: String?) { items[account] = value }
    }

    func testServerUsesItsOwnIdentityOrTheActiveOne() throws {
        let d = UserDefaults(suiteName: "srvid-\(UUID().uuidString)")!
        let b = IdentityBook(secrets: Mem(), defaults: d)
        let other = try b.add(name: "Second", level: 0)
        let first = try b.forServer("")
        let second = try b.forServer(other.id)
        XCTAssertNotEqual(first.export(), second.export())
        // Deleted or unknown ids fall back to the active identity
        let unknown = try b.forServer("gone")
        XCTAssertEqual(unknown.export(), first.export())
    }

    func testFavouriteKeepsItsIdentity() {
        let d = UserDefaults(suiteName: "srvid2-\(UUID().uuidString)")!
        RecentServers.remember(RecentServer(address: "a.example", nickname: "Me"), in: d)
        XCTAssertEqual(RecentServers.identity(for: "a.example", in: d), "")
        RecentServers.update(address: "a.example", folder: "", channel: "", channelPassword: nil, identity: "abc", in: d)
        XCTAssertEqual(RecentServers.identity(for: "A.example", in: d), "abc")
        // Connecting again keeps the choice
        RecentServers.remember(RecentServer(address: "a.example", nickname: "Me"), in: d)
        XCTAssertEqual(RecentServers.identity(for: "a.example", in: d), "abc")
    }
}


final class ConnectionRowsTests: XCTestCase {
    func testRows() {
        var i = ConnectionInfo(clientId: 1)
        XCTAssertTrue(ConnectionRows.rows(i).isEmpty)
        i.pingMs = 31.6; i.lossPercent = 2.5; i.connectedSeconds = 3725; i.bytesSent = 1500
        let r = ConnectionRows.rows(i)
        XCTAssertEqual(r.map { $0.0 }, ["Ping", "Packet loss", "Connected for", "Sent in total"])
        XCTAssertEqual(r[0].1, "32 ms")
        XCTAssertEqual(r[1].1, "2.5 %")
        XCTAssertEqual(r[2].1, "1 h 2 min")
        XCTAssertEqual(r[3].1, "1.5 kB")
        XCTAssertEqual(ConnectionRows.duration(75), "1 min 15 s")
        XCTAssertEqual(ConnectionRows.rate(12), "12 B/s")
    }
}


final class MoreSoundTests: XCTestCase {
    /// We (5) are in channel 1 with Alex (6); Sam (7) is in channel 2.
    private func model() throws -> ServerModel {
        let m = ServerModel()
        for line in ["initserver virtualserver_name=Demo aclid=5",
                     "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby|cid=2 cpid=0 channel_order=1 channel_name=Gaming",
                     "notifycliententerview ctid=1 clid=5 client_nickname=Me client_type=0|clid=6 client_nickname=Alex client_type=0",
                     "notifycliententerview ctid=2 clid=7 client_nickname=Sam client_type=0"] {
            _ = m.apply(try Commands.parse(line))
        }
        XCTAssertEqual(m.ownClient?.channel, 1)
        return m
    }

    private func cues(_ line: String) throws -> [SoundEvent] { SoundCues.of(try Commands.parse(line), try model()) }

    func testMoves() throws {
        XCTAssertEqual(try cues("notifyclientmoved ctid=2 reasonid=0 clid=5"), [.channelSwitched])
        XCTAssertEqual(try cues("notifyclientmoved ctid=2 reasonid=1 clid=5"), [.moved])
        XCTAssertEqual(try cues("notifyclientmoved ctid=2 reasonid=4 clid=5"), [.kicked])
        XCTAssertEqual(try cues("notifyclientmoved ctid=1 reasonid=0 clid=7"), [.joined])
        XCTAssertEqual(try cues("notifyclientmoved ctid=2 reasonid=0 clid=6"), [.left])
        XCTAssertEqual(try cues("notifyclientmoved ctid=2 reasonid=4 clid=6"), [.someoneKicked])
    }

    func testComingAndGoing() throws {
        XCTAssertEqual(try cues("notifycliententerview ctid=1 reasonid=0 clid=9 client_nickname=New client_type=0"), [.someoneConnected])
        XCTAssertEqual(try cues("notifycliententerview ctid=2 reasonid=0 clid=9 client_nickname=New client_type=0"), [], "another channel")
        XCTAssertEqual(try cues("notifycliententerview ctid=1 reasonid=0 clid=9 client_nickname=Query client_type=1"), [], "a server query")
        XCTAssertEqual(try cues("notifyclientleftview ctid=0 reasonid=8 clid=6"), [.someoneDisconnected])
        XCTAssertEqual(try cues("notifyclientleftview ctid=0 reasonid=3 clid=6"), [.someoneLostConnection])
        XCTAssertEqual(try cues("notifyclientleftview ctid=0 reasonid=5 clid=6"), [.someoneKickedServer])
        XCTAssertEqual(try cues("notifyclientleftview ctid=0 reasonid=6 clid=6"), [.someoneBanned])
        XCTAssertEqual(try cues("notifyclientleftview ctid=0 reasonid=8 clid=7"), [], "another channel")
        XCTAssertEqual(try cues("notifyclientleftview ctid=0 reasonid=5 clid=5"), [.kickedServer])
        XCTAssertEqual(try cues("notifyclientleftview ctid=0 reasonid=6 clid=5"), [.banned])
    }

    func testEventsOnlyAPackHasSoundsFor() throws {
        XCTAssertEqual(try cues("notifychannelcreated cid=9 cpid=0 channel_name=New invokerid=6"), [.channelCreated])
        XCTAssertEqual(try cues("notifychanneledited cid=1 channel_topic=x invokerid=6"), [.yourChannelEdited])
        XCTAssertEqual(try cues("notifychanneledited cid=2 channel_topic=x invokerid=6"), [.channelEdited])
        XCTAssertEqual(try cues("notifychanneledited cid=2 channel_description=x"), [], "an answer to a question, nobody's edit")
        XCTAssertEqual(try cues("notifychanneldeleted cid=2 invokerid=6"), [.channelDeleted])
        XCTAssertEqual(try cues("notifyservergroupclientadded sgid=6 clid=5"), [.serverGroupAdded])
        XCTAssertEqual(try cues("notifyservergroupclientadded sgid=6 clid=6"), [], "someone else's")
        XCTAssertEqual(try cues("notifyclientupdated clid=5 client_is_talker=1"), [.talkPowerGranted])
        XCTAssertEqual(try cues("notifyclientupdated clid=5 client_is_talker=0"), [], "no change")
    }

    func testACrowdIsOneSound() throws {
        let line = "notifycliententerview ctid=1 reasonid=0 clid=9 client_nickname=A client_type=0|clid=10 client_nickname=B client_type=0"
        XCTAssertEqual(try cues(line), [.someoneConnected])
    }

    func testTonesAreHeardAndDontClip() {
        XCTAssertEqual(SoundEvent.allCases.count, 43)
        XCTAssertEqual(SoundEvent.allCases.filter { $0.packOnly }.count, 14)
        XCTAssertEqual(Set(SoundEvent.allCases.map { $0.title }).count, 43, "every title is different")
        for e in SoundEvent.allCases where !e.packOnly {
            let s = SoundPlayer.render(e.notes)
            var peak = 0.0
            for v in s { peak = max(peak, abs(v)) }
            XCTAssertGreaterThan(peak, 0.04, e.title)   // "message sent" is a quiet tap on purpose
            XCTAssertLessThanOrEqual(peak, 0.7001, e.title)
            XCTAssertLessThan(s.count, SoundPlayer.rate * 3 / 2, e.title)
        }
    }

    func testOneEventCanBeSwitchedOff() {
        var v = VoiceSettings()
        v.eventsOff = [SoundEvent.someoneDisconnected.rawValue]
        XCTAssertFalse(v.wants(.someoneDisconnected))
        XCTAssertTrue(v.wants(.someoneConnected))
    }
}

final class SettingsSearchTests: XCTestCase {
    func testFindsByTitleWordsAndTab() {
        XCTAssertEqual(SettingsIndex.search("noise").map { $0.title }, ["Remove background noise", "AI noise removal"])
        XCTAssertEqual(SettingsIndex.search("BLUETOOTH").first?.tab, .playback)
        XCTAssertTrue(SettingsIndex.search("push talk").contains { $0.title == "Activation" })
        XCTAssertTrue(SettingsIndex.search("   ").isEmpty)
        XCTAssertTrue(SettingsIndex.search("zzzz").isEmpty)
        XCTAssertGreaterThan(SettingsIndex.search("advanced").count, 3, "a tab's name finds its settings")
    }

    func testEveryItemIsFoundByItsOwnTitle() {
        for item in SettingsIndex.items {
            XCTAssertTrue(SettingsIndex.search(item.title).contains(item), item.title)
        }
    }
}


final class WatchInAppTests: XCTestCase {
    func testHeightOfTheStreamBox() {
        // A wide picture fits whole; a tall one takes 40 % of the screen until it is dragged
        XCTAssertEqual(WatchHeight.shown(chosen: 0, width: 320, aspect: 16.0 / 9, screen: 852), 180, accuracy: 0.5)
        XCTAssertEqual(WatchHeight.shown(chosen: 0, width: 320, aspect: 0.5, screen: 852), 340.8, accuracy: 0.5)
        XCTAssertEqual(WatchHeight.shown(chosen: 600, width: 320, aspect: 0.5, screen: 852), 600, accuracy: 0.5)
        XCTAssertEqual(WatchHeight.shown(chosen: 900, width: 320, aspect: 0.5, screen: 852), 639, accuracy: 0.5)
        XCTAssertEqual(WatchHeight.shown(chosen: 10, width: 320, aspect: 1, screen: 852), WatchHeight.least)
        // A height from a tall stream doesn't leave black bars round a wide one
        XCTAssertEqual(WatchHeight.shown(chosen: 600, width: 320, aspect: 16.0 / 9, screen: 852), 180, accuracy: 0.5)
    }

    func testZoomInAndOutAndTurning() {
        let z = ZoomScroll(UIView(), frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        z.layoutIfNeeded()
        XCTAssertEqual(z.content.frame.size, CGSize(width: 400, height: 800))
        z.toggleZoom(at: CGPoint(x: 100, y: 200), animated: false)
        XCTAssertEqual(z.zoomScale, 2.5, accuracy: 0.01)
        z.toggleZoom(at: .zero, animated: false)
        XCTAssertEqual(z.zoomScale, 1, accuracy: 0.01)
        z.toggleZoom(at: CGPoint(x: 100, y: 200), animated: false)
        z.frame = CGRect(x: 0, y: 0, width: 800, height: 400)
        z.layoutIfNeeded()
        XCTAssertEqual(z.zoomScale, 1, accuracy: 0.01)
        XCTAssertEqual(z.content.frame.size, CGSize(width: 800, height: 400))
    }

    func testScreenGoesOffOnlyAtTheEar() {
        XCTAssertTrue(VoiceEngine.screenOffAtEar(running: true, mode: .ear, outputs: [.builtInReceiver]))
        XCTAssertFalse(VoiceEngine.screenOffAtEar(running: false, mode: .ear, outputs: [.builtInReceiver]))
        XCTAssertFalse(VoiceEngine.screenOffAtEar(running: true, mode: .ear, outputs: [.bluetoothHFP]))
        XCTAssertFalse(VoiceEngine.screenOffAtEar(running: true, mode: .call, outputs: [.builtInReceiver]))
    }
}

final class VersionTests: XCTestCase {
    /// Builds up to test30 all called themselves 1.0 (build 1), so nobody could tell which one was installed.
    func testTheAppKnowsItsOwnVersion() throws {
        let info = try XCTUnwrap(Bundle(for: StreamEngine.self).infoDictionary)
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, "0.3.\(info["CFBundleVersion"] as? String ?? "?")")
        let build = try XCTUnwrap(Int(info["CFBundleVersion"] as? String ?? ""))
        XCTAssertGreaterThanOrEqual(build, 32)
    }
}


final class LookTests: XCTestCase {
    override func tearDown() { Ts.look = Look(); super.tearDown() }

    func testThemes() {
        XCTAssertFalse(Look.isLight(.dark, phoneDark: false))
        XCTAssertTrue(Look.isLight(.light, phoneDark: true))
        XCTAssertFalse(Look.isLight(.auto, phoneDark: true))
        XCTAssertTrue(Look.isLight(.auto, phoneDark: false))
    }

    func testColoursFollowTheLook() {
        Ts.look = Look()
        XCTAssertEqual(Ts.colors, TsColors.dark)
        Ts.look = Look(light: true)
        XCTAssertEqual(Ts.colors, TsColors.light)
        Ts.look = Look(light: true, picture: 5, show: 0.9)
        XCTAssertEqual(Ts.colors.page >> 24, 0, "the page is clear over a picture")
        XCTAssertEqual(Ts.colors.panel >> 24, 179, "never more than 30 per cent through")
        XCTAssertEqual(Ts.colors.text, TsColors.light.text)
    }

    func testSize() {
        Ts.look = Look(scale: 1.25)
        XCTAssertEqual(Ts.size(16), 20, accuracy: 0.001)
    }

    func testSettingsKeepTheLookAndOldOnesLoad() throws {
        var v = VoiceSettings()
        v.theme = .auto; v.uiScale = 115; v.picture = 7; v.pictureShow = 80
        let back = try JSONDecoder().decode(VoiceSettings.self, from: JSONEncoder().encode(v))
        XCTAssertEqual(back, v)
        let look = back.look(phoneDark: false)
        XCTAssertTrue(look.light)
        XCTAssertEqual(look.scale, 1.15, accuracy: 0.001)
        XCTAssertEqual(look.show, 0.3, accuracy: 0.001)
        let old = try JSONDecoder().decode(VoiceSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old.theme, .dark)
        XCTAssertEqual(old.uiScale, 100)
    }

    /// Text has to read on its box in both themes (4.5 : 1, the usual measure for small text).
    func testTextReadsOnItsBox() {
        func light(_ c: UInt32) -> Double {
            func part(_ shift: UInt32) -> Double {
                let v = Double((c >> shift) & 0xff) / 255
                return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            let r = 0.2126 * part(16)
            let g = 0.7152 * part(8)
            return r + g + 0.0722 * part(0)
        }
        func contrast(_ a: UInt32, _ b: UInt32) -> Double {
            let x = light(a), y = light(b)
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        for t in [TsColors.dark, TsColors.light] {
            for box in [t.page, t.header, t.panel, t.card] {
                XCTAssertGreaterThan(contrast(t.text, box), 4.5)
                XCTAssertGreaterThan(contrast(t.title, box), 4.5)
                XCTAssertGreaterThan(contrast(t.muted, box), 4.5)
            }
            XCTAssertGreaterThan(contrast(t.typed, t.input), 4.5)
            XCTAssertGreaterThan(contrast(t.errorText, t.errorBg), 4.5)
        }
    }

    func testWallpaperFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wall-\(UUID().uuidString)/b.jpg")
        XCTAssertNil(Wallpaper.image(3, at: url))
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 40)).image { c in
            UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
        }
        XCTAssertTrue(Wallpaper.save(try XCTUnwrap(picture.jpegData(compressionQuality: 0.9)), at: url))
        XCTAssertNotNil(Wallpaper.image(3, at: url))
        XCTAssertNil(Wallpaper.image(0, at: url))
        Wallpaper.remove(at: url)
        XCTAssertNil(Wallpaper.image(3, at: url))
    }
}


final class RelayTests: XCTestCase {
    func testAddresses() {
        XCTAssertEqual(Relay(url: " relay.example.com:3478 ").address, "turn:relay.example.com:3478")
        XCTAssertEqual(Relay(url: "TURN:relay.example.com").address, "turn:relay.example.com")
        XCTAssertEqual(Relay(url: "turns:relay.example.com:5349?transport=tcp").address, "turns:relay.example.com:5349?transport=tcp")
        XCTAssertEqual(Relay(url: "turn:[2001:db8::1]:3478").address, "turn:[2001:db8::1]:3478")
        for bad in ["", "  ", "https://example.com", "turn:", "turn:host name:3478", "stun:x:1"] {
            XCTAssertNil(Relay(url: bad).address, bad)
        }
    }

    func testTheRelayReachesWebRTC() {
        let plain = StreamEngine.configuration(nil)
        XCTAssertEqual(plain.iceTransportPolicy, .all)
        let r = Relay(url: "relay.example.com:3478", user: "me", password: "secret", only: true)
        let c = StreamEngine.configuration(r)
        XCTAssertEqual(c.iceServers.count, plain.iceServers.count + 1)
        XCTAssertEqual(c.iceServers.last?.urlStrings, ["turn:relay.example.com:3478"])
        XCTAssertEqual(c.iceServers.last?.username, "me")
        XCTAssertEqual(c.iceTransportPolicy, .relay)
        // An address WebRTC can't read is left out, and "always" with it, or no stream would connect
        let bad = StreamEngine.configuration(Relay(url: "not an address", only: true))
        XCTAssertEqual(bad.iceServers.count, plain.iceServers.count)
        XCTAssertEqual(bad.iceTransportPolicy, .all)
        let pc = StreamEngine.factory.peerConnection(with: c, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: nil)
        XCTAssertNotNil(pc, "WebRTC takes the relay")
        pc?.close()
    }
}

final class ServerInfoTests: XCTestCase {
    func testRows() {
        let v = ["virtualserver_maxclients": "32", "virtualserver_uptime": "90000", "virtualserver_created": "1700000000",
                 "virtualserver_version": "6.0.0-beta3 [Build: 1735000000]", "virtualserver_platform": "Linux", "received_at": "1000000"]
        let rows = ServerInfo.rows(v, people: 4, channels: 7, pingMs: 25, now: Date(timeIntervalSince1970: 1000 + 3600))
        let by = Dictionary(uniqueKeysWithValues: rows.map { ($0.0, $0.1) })
        XCTAssertEqual(by["Users"], "4 / 32")
        XCTAssertEqual(by["Channels"], "7")
        XCTAssertEqual(by["Uptime"], "1 d 2 h")
        XCTAssertEqual(by["Version"], "6.0.0-beta3, Linux")
        XCTAssertEqual(by["Ping"], "25 ms")
        XCTAssertNotNil(by["Created"])
        XCTAssertEqual(ServerInfo.rows([:], people: 1, channels: 2, pingMs: nil).map { $0.0 }, ["Users", "Channels"])
    }
}

final class WhisperAndSpacerTests: XCTestCase {
    private func session() -> Session {
        let s = Session()
        s.debugLoad(["initserver virtualserver_name=Demo aclid=5",
                     "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby|cid=2 cpid=0 channel_order=1 channel_name=[cspacer]News",
                     "notifycliententerview ctid=1 clid=5 client_nickname=Me client_type=0"])
        return s
    }

    func testWhisperToAChannel() throws {
        let s = session()
        let lobby = try XCTUnwrap(s.channel(1))
        XCTAssertFalse(s.canWhisper)
        s.setWhispering(true)
        XCTAssertFalse(s.whispering, "nobody to whisper to")
        s.toggleWhisperChannel(lobby)
        XCTAssertTrue(s.canWhisper)
        XCTAssertEqual(s.whisperNames, ["# Lobby"])
        s.setWhispering(true)
        XCTAssertTrue(s.whispering)
        s.clearWhisperList()
        XCTAssertFalse(s.canWhisper)
        XCTAssertFalse(s.whispering)
    }

    func testAStrayTapDoesntJoinASpacer() throws {
        let s = session()
        let old = s.settings
        defer { s.settings = old }
        s.settings.joinSpacers = false
        let spacer = try XCTUnwrap(s.channel(2))
        XCTAssertNotNil(spacer.spacer)
        XCTAssertFalse(s.mayJoin(spacer))
        s.settings.joinSpacers = true
        XCTAssertTrue(s.mayJoin(spacer))
        XCTAssertTrue(s.mayJoin(try XCTUnwrap(s.channel(1))))
    }
}


final class ButtonsPlaceTests: XCTestCase {
    func testTheOldSwitchIsKept() throws {
        let old = try JSONDecoder().decode(VoiceSettings.self, from: Data(#"{"buttonsAtBottom":true}"#.utf8))
        XCTAssertEqual(old.buttons, .bottom)
        XCTAssertEqual(try JSONDecoder().decode(VoiceSettings.self, from: Data(#"{"buttonsAtBottom":false}"#.utf8)).buttons, .underHeader)
        var v = old
        v.buttons = .allBottom
        XCTAssertEqual(try JSONDecoder().decode(VoiceSettings.self, from: JSONEncoder().encode(v)).buttons, .allBottom)
    }
}

final class TurnLockTests: XCTestCase {
    private final class Sink: NSObject, RTCVideoCapturerDelegate {
        var turns = [RTCVideoRotation]()
        func capturer(_ capturer: RTCVideoCapturer, didCapture frame: RTCVideoFrame) { turns.append(frame.rotation) }
    }

    func testThePictureStaysTheWayItWasLocked() {
        let sink = Sink()
        let turn = TurnLock(to: sink)
        let capturer = RTCVideoCapturer(delegate: turn)
        let buffer = RTCCVPixelBuffer(pixelBuffer: makeNV12(width: 64, height: 64, step: 0))
        func take(_ r: RTCVideoRotation) { turn.capturer(capturer, didCapture: RTCVideoFrame(buffer: buffer, rotation: r, timeStampNs: 1)) }
        take(._90)
        take(._0)
        turn.lock(true)
        take(._90)
        take(._180)
        turn.lock(false)
        take(._180)
        XCTAssertEqual(sink.turns, [._90, ._0, ._0, ._0, ._180])
    }
}

final class PictureFileTests: XCTestCase {
    func testEndings() {
        XCTAssertEqual(PictureFile.ending(Data([0x89, 0x50, 0x4E, 0x47, 0x0D])), "png")
        XCTAssertEqual(PictureFile.ending(Data("GIF89a".utf8)), "gif")
        XCTAssertEqual(PictureFile.ending(Data("RIFF....WEBPVP8 ".utf8)), "webp")
        XCTAssertEqual(PictureFile.ending(Data([0xFF, 0xD8, 0xFF, 0xE0])), "jpg")
        XCTAssertEqual(PictureFile.ending(Data()), "jpg")
    }

    /// Without this text iOS closes the app when someone taps Save Image in the share sheet.
    func testSavingAPictureMayAsk() {
        XCTAssertNotNil(Bundle(for: StreamEngine.self).object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription"))
    }
}


final class SoundPackTests: XCTestCase {
    private var made = [URL]()
    override func tearDown() { for u in made { try? FileManager.default.removeItem(at: u) }; made = []; super.tearDown() }

    private func folder(_ name: String = "pack") throws -> URL {
        let top = FileManager.default.temporaryDirectory.appendingPathComponent("sp-\(UUID().uuidString)", isDirectory: true)
        made.append(top)
        let u = top.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func sound() -> Data { SoundPlayer.wav(SoundEvent.poke.notes) }

    func testSettingsIni() {
        let text = "[info]\r\nname = \"My pack\"\r\n[soundfiles]\r\n; a note\r\nCONNECTION_CONNECTED = play(\"sub\\\\Connected.wav\")\r\nCONNECTION_DISCONNECTED = say(\"bye\")\r\nCLIENT_CONNECTION_CONNECTED_CURRENT_CHANNEL = play(\"${clientType}_in.wav\")"
        let ini = SoundPackFiles.parseIni(text)
        XCTAssertEqual(ini.name, "My pack")
        XCTAssertEqual(ini.files["CONNECTION_CONNECTED"], "connected.wav")
        XCTAssertEqual(ini.files["CONNECTION_DISCONNECTED"], "", "spoken text is a silent event")
        XCTAssertEqual(ini.files["CLIENT_CONNECTION_CONNECTED_CURRENT_CHANNEL"], "neutral_in.wav")
        let m = SoundPackFiles.match(["connected.wav", "neutral_in.wav"], ini)
        XCTAssertEqual(m[.connected], "connected.wav")
        XCTAssertNil(m[.disconnected])
        XCTAssertEqual(m[.someoneConnected], "neutral_in.wav")
        XCTAssertNil(m[.joined])
    }

    func testFilesNamedAfterEvents() {
        let m = SoundPackFiles.match(["connected.ogg", "connected.wav", "client_left.wav", "you_were_poked.mp3", "readme.wav"], nil)
        XCTAssertEqual(m[.connected], "connected.wav", "the kind every phone plays")
        XCTAssertEqual(m[.left], "client_left.wav")
        XCTAssertEqual(m[.someoneBanned], "client_left.wav", "falls back to the broader event")
        XCTAssertEqual(m[.poke], "you_were_poked.mp3")
        XCTAssertNil(m[.message])
    }

    func testImportAFolderThenAZipThenRemove() throws {
        let source = try folder("Beeps")
        try sound().write(to: source.appendingPathComponent("Connected.wav"))
        try sound().write(to: source.appendingPathComponent("client_joined.wav"))
        try Data("not a sound".utf8).write(to: source.appendingPathComponent("you_were_poked.wav"))
        try Data("hello".utf8).write(to: source.appendingPathComponent("readme.txt"))
        let home = try folder("kept")
        let packs = SoundPack(directory: home)
        let p = try packs.importPack(from: source)
        XCTAssertEqual(p.name, "Beeps")
        XCTAssertEqual(p.file(.connected), "connected.wav")
        XCTAssertEqual(p.file(.someoneConnected), "client_joined.wav")
        XCTAssertNil(p.file(.poke), "a file that can't be played is left out")
        XCTAssertNotNil(try AVAudioPlayer(contentsOf: XCTUnwrap(packs.url(.connected))))
        // Another start of the app finds it again
        XCTAssertEqual(SoundPack(directory: home).pack, p)

        // The same folder as iOS itself zips it (deflated)
        var zipped: URL?
        var problem: NSError?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .forUploading, error: &problem) { u in
            let copy = source.deletingLastPathComponent().appendingPathComponent("Zipped.zip")
            try? FileManager.default.copyItem(at: u, to: copy)
            zipped = copy
        }
        XCTAssertNil(problem)
        let z = try packs.importPack(from: XCTUnwrap(zipped))
        XCTAssertEqual(z.name, "Zipped")
        XCTAssertEqual(z.file(.joined), "client_joined.wav")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(packs.url(.joined))), sound())

        packs.remove()
        XCTAssertNil(packs.pack)
        XCTAssertNil(SoundPack(directory: home).pack)
    }

    func testBadPacksSayWhyAndKeepTheOldOne() throws {
        let home = try folder("kept")
        let packs = SoundPack(directory: home)
        let good = try folder("Good")
        try sound().write(to: good.appendingPathComponent("connected.wav"))
        let kept = try packs.importPack(from: good)

        let empty = try folder("Empty")
        XCTAssertThrowsError(try packs.importPack(from: empty)) { XCTAssertEqual(($0 as? SoundPack.Failed)?.why, "No sound files were found there.") }
        let odd = try folder("Odd")
        try sound().write(to: odd.appendingPathComponent("something.wav"))
        XCTAssertThrowsError(try packs.importPack(from: odd))
        let text = odd.appendingPathComponent("a.zip")
        try Data("this is no zip, only text that goes on for a while".utf8).write(to: text)
        XCTAssertThrowsError(try packs.importPack(from: text)) { XCTAssertEqual(($0 as? SoundPack.Failed)?.why, "That file can't be opened.") }
        XCTAssertEqual(packs.pack, kept)
    }

    func testDamagedZipsAreRefusedNotCrashed() {
        XCTAssertNil(ZipFile(Data()))
        XCTAssertNil(ZipFile(Data(repeating: 0, count: 100)))
        // An end record that points past the end of the file
        var d = Data([0x50, 0x4B, 0x05, 0x06, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0])
        d.append(contentsOf: [0xFF, 0xFF, 0xFF, 0x7F, 0, 0])
        XCTAssertNil(ZipFile(d))
    }

    func testWhatHasASound() {
        let p = SoundPack.Pack(name: "x", files: [SoundEvent.awayOn.rawValue: "a.wav"])
        XCTAssertTrue(SoundPlayer.hasSound(.awayOn, pack: p))
        XCTAssertFalse(SoundPlayer.hasSound(.poke, pack: p))
        XCTAssertFalse(SoundPlayer.hasSound(.awayOn, pack: nil))
        XCTAssertTrue(SoundPlayer.hasSound(.poke, pack: nil))
    }
}


final class ChatHistoryTests: XCTestCase {
    private let day: Int64 = 86_400_000
    private func line(_ text: String, _ time: Int64) -> Chat.Entry { Chat.Entry(id: 1, time: time, senderId: 4, senderName: "Alex", senderUid: "a", text: text) }
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("chat-\(UUID().uuidString)") }

    func testServerKeys() {
        XCTAssertEqual(ChatHistory.serverKey("TS.Example.com"), "ts.example.com")
        XCTAssertEqual(ChatHistory.serverKey("ts.example.com:9987"), "ts.example.com")
        XCTAssertEqual(ChatHistory.serverKey("ts.example.com:9990"), "ts.example.com:9990")
    }

    func testTrim() {
        let now = 1000 * day
        let old = line("old", now - 91 * day)
        var many = [Chat.Entry]()
        for i in 0..<310 { many.append(line("\(i)", now - Int64(310 - i))) }
        let kept = ChatHistory.trim([(.channel(1), [old]), (.channel(2), many), (.privateChat("a"), [old, line("new", now)])], now: now)
        XCTAssertEqual(kept.count, 2)
        XCTAssertEqual(kept[0].0, .privateChat("a"), "the latest first")
        XCTAssertEqual(kept[0].1.map { $0.text }, ["new"])
        XCTAssertEqual(kept[1].1.count, 300)
        XCTAssertEqual(kept[1].1.first?.text, "10")
    }

    func testSavedEncryptedAndReadBack() throws {
        let secret = SymmetricKey(size: .bits256)
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ChatHistoryStore(directory: dir, key: { secret })
        let now = 1000 * day
        var mine = line("hello there", now)
        mine.outgoing = true
        let event = Chat.Entry(id: 2, time: now, event: [Chat.Part(text: "Alex", bold: true), Chat.Part(text: " connected")])
        store.save("ts.example.com", [(.channel(3), [mine, event])], now: now)
        store.finish()

        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let bytes = try Data(contentsOf: files[0])
        XCTAssertNil(bytes.range(of: Data("hello".utf8)), "the text isn't readable in the file")
        XCTAssertFalse(files[0].lastPathComponent.contains("example"), "nor is the server in its name")

        let back = store.load("ts.example.com", now: now)
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].0, .channel(3))
        XCTAssertEqual(back[0].1[0].text, "hello there")
        XCTAssertTrue(back[0].1[0].outgoing)
        XCTAssertEqual(back[0].1[1].event, event.event)
        XCTAssertTrue(store.load("other.example.com", now: now).isEmpty)

        // Another key can't open it, and the file is let go
        let stranger = ChatHistoryStore(directory: dir, key: { SymmetricKey(size: .bits256) })
        XCTAssertTrue(stranger.load("ts.example.com", now: now).isEmpty)
        XCTAssertTrue(store.load("ts.example.com", now: now).isEmpty)
    }

    func testNothingIsSavedWithoutAKeyAndClearRemovesAll() {
        let dir = folder()
        let none = ChatHistoryStore(directory: dir, key: { nil })
        none.save("a", [(.channel(1), [line("x", 5)])], now: 5)
        none.finish()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        let secret = SymmetricKey(size: .bits256)
        let store = ChatHistoryStore(directory: dir, key: { secret })
        store.save("a", [(.channel(1), [line("x", 5)])], now: 5)
        store.clear()
        store.finish()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
}

final class UpdateCheckTests: XCTestCase {
    func testNewer() {
        XCTAssertTrue(UpdateCheck.newer("v0.3.0-test38", "v0.3.0-test37"))
        XCTAssertTrue(UpdateCheck.newer("v0.3.0-test100", "v0.3.0-test99"))
        XCTAssertFalse(UpdateCheck.newer("v0.3.0-test37", "v0.3.0-test37"))
        XCTAssertFalse(UpdateCheck.newer("v0.3.0-test9", "v0.3.0-test37"))
        XCTAssertTrue(UpdateCheck.newer("v0.3.0", "v0.3.0-test37"), "the finished version comes after its tests")
        XCTAssertTrue(UpdateCheck.newer("v0.4.0-test1", "v0.3.0"))
        XCTAssertFalse(UpdateCheck.newer("nonsense", "v0.3.0"))
        XCTAssertFalse(UpdateCheck.newer("v0.3.0-test38", ""), "a build that doesn't know itself offers nothing")
    }

    func testAnswerOfferAndNotNow() throws {
        let page = "https://github.com/chadillac3006/Teamsheep/releases/tag/v0.3.0-test40"
        let r = try XCTUnwrap(UpdateCheck.read(Data("[{\"tag_name\":\"v0.3.0-test40\",\"html_url\":\"\(page)\"}]".utf8)))
        XCTAssertEqual(r.page, page)
        XCTAssertEqual(UpdateCheck.read(Data(#"[{"tag_name":"v1.0.0","html_url":"https://evil.example/x"}]"#.utf8))?.page, "https://github.com/chadillac3006/Teamsheep/releases")
        XCTAssertNil(UpdateCheck.read(Data("{}".utf8)))
        let d = UserDefaults(suiteName: "upd-\(UUID().uuidString)")!
        let c = UpdateCheck(defaults: d, own: "v0.3.0-test37")
        c.took(r, now: Date())
        XCTAssertEqual(c.available, r)
        c.dismiss()
        XCTAssertNil(c.available)
        c.took(r, now: Date())
        XCTAssertNil(c.available, "not offered again")
    }

    func testTheWindowComesOnceForEachOpeningAndVersion() throws {
        let page = "https://github.com/chadillac3006/Teamsheep/releases"
        let d = UserDefaults(suiteName: "upd-\(UUID().uuidString)")!
        let c = UpdateCheck(defaults: d, own: "v0.3.0-test58")
        XCTAssertNil(c.toTell, "nothing newer, nothing to say")
        c.took(.init(tag: "v0.3.0-test58", page: page), now: Date())
        XCTAssertNil(c.toTell, "this very version")
        c.took(.init(tag: "v0.3.0-test59", page: page), now: Date())
        XCTAssertEqual(c.toTell?.tag, "v0.3.0-test59")
        c.tell()
        XCTAssertNil(c.toTell, "closed: not again while the app is open")
        XCTAssertEqual(c.available?.tag, "v0.3.0-test59", "the card on the connect screen stays")
        c.took(.init(tag: "v0.3.0-test60", page: page), now: Date())
        XCTAssertEqual(c.toTell?.tag, "v0.3.0-test60", "a still later one is news")
        // Opened anew: the last answer is told at once, without asking again so soon
        let again = UpdateCheck(defaults: d, own: "v0.3.0-test58")
        again.start()
        XCTAssertEqual(again.toTell?.tag, "v0.3.0-test60")
        again.dismiss()
        XCTAssertNil(again.toTell)
        let updated = UpdateCheck(defaults: d, own: "v0.3.0-test60")
        updated.start()
        XCTAssertNil(updated.toTell, "installed")
    }

    func testTheWindowSaysWhatIsOutAndGoes() throws {
        let c = UpdateCheck(defaults: UserDefaults(suiteName: "upd-\(UUID().uuidString)")!, own: "v0.3.0-test58"), w = UpdateWindow()
        w.start(c)
        XCTAssertNil(w.window)
        c.took(.init(tag: "v0.3.0-test59", page: "https://github.com/chadillac3006/Teamsheep/releases"), now: Date())
        let there = expectation(description: "the window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { there.fulfill() }
        wait(for: [there], timeout: 10)
        guard UIApplication.shared.applicationState == .active else { throw XCTSkip("the app isn't in front") }
        let question = try XCTUnwrap(w.window?.rootViewController?.presentedViewController as? UIAlertController)
        XCTAssertTrue(question.title?.contains("v0.3.0-test59") == true, question.title ?? "")
        XCTAssertEqual(question.actions.count, 2)
        w.look()
        w.close()
        XCTAssertNil(w.window)
        w.look()
        XCTAssertNil(w.window, "closed: not again while the app is open")
        XCTAssertNotNil(c.available, "the card stays")
    }

    func testAskedAtEachOpeningButNotOverAndOver() {
        let d = UserDefaults(suiteName: "upd-\(UUID().uuidString)")!
        let c = UpdateCheck(defaults: d, own: "v0.3.0-test58")
        let now = Date()
        XCTAssertTrue(c.due(UpdateCheck.pause, now: now), "never asked")
        c.took(.init(tag: "v0.3.0-test58", page: ""), now: now)
        XCTAssertFalse(c.due(UpdateCheck.pause, now: now.addingTimeInterval(60)))
        XCTAssertTrue(c.due(UpdateCheck.pause, now: now.addingTimeInterval(601)))
        XCTAssertFalse(c.due(UpdateCheck.longAway, now: now.addingTimeInterval(3600)), "only back for a moment")
        XCTAssertTrue(c.due(UpdateCheck.longAway, now: now.addingTimeInterval(7 * 3600)))
        XCTAssertTrue(c.due(UpdateCheck.pause, now: now.addingTimeInterval(-86_400)), "the clock was set back")
    }

    func testTheButtonSaysHowItWent() {
        let page = "https://github.com/chadillac3006/Teamsheep/releases"
        let c = UpdateCheck(defaults: UserDefaults(suiteName: "upd-\(UUID().uuidString)")!, own: "v0.3.0-test59")
        XCTAssertEqual(c.asked, .not)
        c.answered(nil, now: Date())
        XCTAssertEqual(c.asked, .failed)
        XCTAssertTrue(c.due(UpdateCheck.pause, now: Date()), "asked again at the next opening")
        c.answered(.init(tag: "v0.3.0-test59", page: page), now: Date())
        XCTAssertEqual(c.asked, .newest)
        XCTAssertNil(c.toTell)
        c.forgetAsked()
        XCTAssertEqual(c.asked, .not)
    }

    func testTheButtonTellsAgainAfterNotNow() {
        let new = UpdateCheck.Release(tag: "v0.3.0-test60", page: "https://github.com/chadillac3006/Teamsheep/releases")
        let c = UpdateCheck(defaults: UserDefaults(suiteName: "upd-\(UUID().uuidString)")!, own: "v0.3.0-test59")
        c.answered(new, now: Date())
        XCTAssertEqual(c.toTell, new)
        XCTAssertEqual(c.asked, .not, "the window says it, not the button")
        c.tell()
        XCTAssertNil(c.toTell)
        c.answered(new, now: Date())
        XCTAssertEqual(c.toTell, new, "closed before, and asked for")
        c.dismiss()
        XCTAssertNil(c.available)
        c.answered(new, now: Date())
        XCTAssertEqual(c.toTell, new, "not wanted before, and asked for")
    }

    func testTheAppKnowsItsRelease() {
        XCTAssertTrue(UpdateCheck.ownTag.hasPrefix("v0."), UpdateCheck.ownTag)
    }
}

final class FavouriteNameTests: XCTestCase {
    func testNameNicknameAndOnlyOneAutomatic() {
        let d = UserDefaults(suiteName: "favname-\(UUID().uuidString)")!
        for a in ["a.example", "b.example"] { RecentServers.remember(RecentServer(address: a, nickname: "Me"), in: d) }
        XCTAssertEqual(RecentServers.load(d)[0].title, "b.example")
        RecentServers.update(address: "a.example", folder: "", channel: "", channelPassword: nil, name: " Friends ", nickname: "Al", auto: true, in: d)
        RecentServers.update(address: "b.example", folder: "", channel: "", channelPassword: nil, auto: true, in: d)
        var a = RecentServers.load(d).first { $0.address == "a.example" }
        XCTAssertEqual(a?.title, "Friends")
        XCTAssertEqual(a?.nickname, "Al")
        XCTAssertEqual(RecentServers.load(d).filter { $0.auto }.map { $0.address }, ["b.example"])
        RecentServers.remember(RecentServer(address: "a.example", nickname: "Al"), in: d)
        a = RecentServers.load(d).first
        XCTAssertEqual(a?.title, "Friends", "connecting keeps its name")
    }
}


final class PlacePictureTests: XCTestCase {
    /// Red on the left half, blue on the right.
    private func picture() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format).image { c in
            UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            UIColor.blue.setFill(); c.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        }
    }

    private func colour(_ image: UIImage) -> (r: Int, b: Int) {
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(px[0]), Int(px[2]))
    }

    func testTheMiddleFirstThenWhereItIsDragged() {
        let s = CropScroll()
        s.frame = CGRect(x: 0, y: 0, width: 100, height: 200)
        s.show(picture())
        s.layoutIfNeeded()
        XCTAssertEqual(s.part.width, 0.25, accuracy: 0.01)
        XCTAssertEqual(s.part.height, 1, accuracy: 0.01)
        XCTAssertEqual(s.part.minX, 0.375, accuracy: 0.01)
        s.contentOffset = CGPoint(x: 0, y: 0)
        let left = PlacePictureView.cut(picture(), s.part)
        XCTAssertEqual(left.size.width, 100, accuracy: 1)
        XCTAssertEqual(left.size.height, 200, accuracy: 1)
        XCTAssertGreaterThan(colour(left).r, 200)
        XCTAssertLessThan(colour(left).b, 60)
        s.contentOffset = CGPoint(x: 300, y: 0)
        let right = PlacePictureView.cut(picture(), s.part)
        XCTAssertGreaterThan(colour(right).b, 200)
        XCTAssertLessThan(colour(right).r, 60)
    }
}

final class HeadsetBannerPortTests: XCTestCase {
    func testTheHeadsetButtonIsTakenOnlyWhenWanted() {
        XCTAssertTrue(HeadsetButton.wanted(setting: true, activation: .push, connected: true))
        XCTAssertFalse(HeadsetButton.wanted(setting: true, activation: .voice, connected: true))
        XCTAssertFalse(HeadsetButton.wanted(setting: true, activation: .push, connected: false))
        XCTAssertFalse(HeadsetButton.wanted(setting: false, activation: .push, connected: true))
        let b = HeadsetButton()
        b.set(true)
        XCTAssertTrue(b.isOn)
        b.set(true)
        b.set(false)
        XCTAssertFalse(b.isOn)
    }

    func testBanners() {
        let web = ServerBanner.from(["virtualserver_hostbanner_gfx_url": "https://example.com/b.png", "virtualserver_hostbanner_url": "https://example.com"])
        XCTAssertEqual(web?.source, .web(URL(string: "https://example.com/b.png")!))
        XCTAssertEqual(web?.link, URL(string: "https://example.com"))
        XCTAssertNil(ServerBanner.from(["virtualserver_hostbanner_gfx_url": "http://example.com/b.png"]), "not over plain http")
        XCTAssertNil(ServerBanner.from(["virtualserver_hostbanner_gfx_url": ""]))
        XCTAssertNil(ServerBanner.from([:]))
        let own = ServerBanner.from(["virtualserver_hostbanner_gfx_url": "ts3image://banner.png?channel=3&path=/"])
        guard case .file(let p)? = own?.source else { return XCTFail("a picture in the server's own files") }
        XCTAssertEqual(p.cid, 3)
    }

    func testFilePort() {
        let d = UserDefaults(suiteName: "port-\(UUID().uuidString)")!
        RecentServers.remember(RecentServer(address: "a.example", nickname: "Me"), in: d)
        XCTAssertNil(RecentServers.filePort(for: "a.example", in: d))
        RecentServers.setFilePort(" 30034 ", for: "a.example", in: d)
        XCTAssertEqual(RecentServers.filePort(for: "A.example", in: d), 30034)
        RecentServers.remember(RecentServer(address: "a.example", nickname: "Me"), in: d)
        XCTAssertEqual(RecentServers.filePort(for: "a.example", in: d), 30034)
        RecentServers.setFilePort("70000", for: "a.example", in: d)
        XCTAssertNil(RecentServers.filePort(for: "a.example", in: d))
    }
}


final class MoveChannelTests: XCTestCase {
    /// Lobby (1), Gaming (2) with Squad A (3) and Squad B (4) in it, Movies (5).
    private func session() -> Session {
        let s = Session()
        s.debugLoad(["initserver virtualserver_name=Demo aclid=9",
                     "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby|cid=2 cpid=0 channel_order=1 channel_name=Gaming|cid=3 cpid=2 channel_order=0 channel_name=Squad\\sA|cid=4 cpid=2 channel_order=3 channel_name=Squad\\sB|cid=5 cpid=0 channel_order=2 channel_name=Movies",
                     "notifycliententerview ctid=1 clid=9 client_nickname=Me client_type=0"])
        return s
    }

    private func place(_ spot: ChannelMove.Spot, _ id: Int, _ s: Session) throws -> [Int]? {
        let ch = try XCTUnwrap(s.channel(id))
        return ChannelMove.place(spot, of: ch, in: s.tree).map { [$0.parent, $0.after] }
    }

    func testPlaces() throws {
        let s = session()
        XCTAssertEqual(try place(.top, 5, s), [0, 0])
        XCTAssertEqual(try place(.below(1), 5, s), [0, 1])
        XCTAssertNil(try place(.below(2), 5, s), "it is there already")
        XCTAssertEqual(try place(.inside(2), 5, s), [2, 4], "last in it")
        XCTAssertEqual(try place(.inside(1), 5, s), [1, 0])
        XCTAssertEqual(try place(.below(3), 5, s), [2, 3])
        XCTAssertNil(try place(.inside(3), 2, s), "not into its own sub-channel")
        XCTAssertNil(try place(.inside(2), 2, s))
        XCTAssertNil(try place(.below(4), 2, s))
    }

    func testRowsShutItselfAndWhatIsInIt() {
        let rows = ChannelMove.rows(session().tree, moving: 2)
        XCTAssertEqual(rows.map { $0.id }, [1, 2, 3, 4, 5])
        XCTAssertEqual(rows.filter { $0.open }.map { $0.id }, [1, 5])
        XCTAssertEqual(rows.map { $0.depth }, [0, 0, 1, 1, 0])
    }

    func testCommands() throws {
        let s = session()
        let movies = try XCTUnwrap(s.channel(5))
        XCTAssertEqual(ChannelEdits.reorder(movies, after: 1).line, "channeledit cid=5 channel_order=1")
        XCTAssertEqual(ChannelEdits.move(movies, parent: 2, after: 4).line, "channelmove cid=5 cpid=2 order=4")
    }
}

final class SvgPictureTests: XCTestCase {
    private func draw(_ svg: String) -> UIImage? {
        var out: UIImage?
        let done = expectation(description: "drawn")
        SvgPicture.shared.draw(Data(svg.utf8)) { out = $0; done.fulfill() }
        wait(for: [done], timeout: 20)
        return out
    }

    /// Red, green, blue and alpha at a point (0 - 1 each way).
    private func pixel(_ image: UIImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        guard let cg = image.cgImage else { return [] }
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        ctx?.draw(cg, in: CGRect(x: -x * w, y: -(1 - y) * h, width: w, height: h))
        return px.map { Int($0) }
    }

    func testDrawsAnIconWithClearCorners() throws {
        let circle = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><circle cx='8' cy='8' r='6' fill='#ff0000'/></svg>"
        let image = try XCTUnwrap(draw(circle) ?? draw(circle))      // the first page a slow Mac loads can take too long
        let middle = pixel(image, 0.5, 0.5)
        XCTAssertGreaterThan(middle[0], 200, "\(middle)")
        XCTAssertLessThan(middle[1], 60, "\(middle)")
        XCTAssertGreaterThan(middle[3], 200, "\(middle)")
        let corner = pixel(image, 0.02, 0.02)
        XCTAssertLessThan(corner[3], 20, "the corner is clear: \(corner)")
    }

    func testOneAfterAnother() {
        for colour in ["#00ff00", "#0000ff"] {
            let image = draw("<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16'><rect width='16' height='16' fill='\(colour)'/></svg>")
            XCTAssertNotNil(image)
            if let i = image { XCTAssertGreaterThan(pixel(i, 0.5, 0.5)[colour == "#00ff00" ? 1 : 2], 200) }
        }
    }
}


final class LanguageTests: XCTestCase {
    override func tearDown() { Tr.use("en"); super.tearDown() }

    /// %1$@ and so on, sorted: a translation has to use the same ones.
    private func places(_ s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: "%[0-9]\\$@")
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }.sorted()
    }

    func testEveryLanguageIsThereAndFits() {
        for l in Tr.languages where l.code != "en" {
            let t = Tr.load(l.code)
            XCTAssertGreaterThan(t.count, 480, l.name)
            for (english, there) in t {
                XCTAssertEqual(places(english), places(there), "\(l.code): \(english)")
                XCTAssertFalse(there.isEmpty, "\(l.code): \(english)")
            }
        }
        XCTAssertTrue(Tr.load("en").isEmpty)
        XCTAssertTrue(Tr.load("xx").isEmpty)
    }

    func testThePhonesLanguage() {
        XCTAssertEqual(Tr.match(["de-AT", "en-US"]), "de")
        XCTAssertEqual(Tr.match(["pt-PT"]), "pt")
        XCTAssertEqual(Tr.match(["zh-Hans-CN"]), "zh-Hans")
        XCTAssertEqual(Tr.match(["zh-Hant-TW", "fi-FI"]), "fi")
        XCTAssertEqual(Tr.match(["ja-JP"]), "en")
        XCTAssertEqual(Tr.match([]), "en")
    }

    func testTextsAndValues() {
        Tr.use("de")
        XCTAssertEqual(tr("Settings"), "Einstellungen")
        XCTAssertEqual(tr("%1$@ poked you", "Lee"), "Lee hat dich angestupst")
        XCTAssertEqual(tr("Nobody ever translated this"), "Nobody ever translated this")
        XCTAssertFalse(Tr.rightToLeft)
        Tr.use("ar")
        XCTAssertTrue(Tr.rightToLeft)
        Tr.use("", phone: ["en-GB"])
        XCTAssertEqual(tr("Settings"), "Settings")
        XCTAssertEqual(tr("%1$@ poked you", "100% Lee"), "100% Lee poked you", "a name is never read as a format")
    }

    func testMessagesWithValuesInThem() {
        XCTAssertEqual(Tr.said("Kicked from the server: spam"), "Kicked from the server: spam")
        for l in Tr.languages where l.code != "en" {
            Tr.use(l.code)
            for p in Tr.patterns { XCTAssertNotNil(Tr.table[p], "\(l.code): \(p)") }
        }
        Tr.use("de")
        XCTAssertEqual(Tr.said("Audio couldn't start: 7"), "Der Ton konnte nicht starten: 7")
        XCTAssertEqual(Tr.said("The microphone couldn't start (x: y): you can listen but not talk."),
                       "Das Mikrofon konnte nicht starten (x: y): Du kannst zuhören, aber nicht sprechen.")
        XCTAssertEqual(Tr.said("Sharing stopped"), "Teilen beendet")
        XCTAssertEqual(Tr.said("a server's own words: 100%"), "a server's own words: 100%")
        XCTAssertTrue(Tr.said("Kicked from the server: 100% spam").hasSuffix("100% spam"))
        XCTAssertNotEqual(Tr.said("Couldn't connect: no server found at \"x.example\". Check the address."),
                          tr("Couldn't connect: %1$@", "no server found at \"x.example\". Check the address."), "the particular one first")
        XCTAssertNotEqual(Tr.said("Handshake failed: x"), "Handshake failed: x")
    }

    /// Who came and went, in the language: the names still in their (bold) places.
    func testTheChatsEventLines() {
        let before = Chat.words
        defer { Chat.words = before }
        for l in Tr.languages where l.code != "en" {
            Tr.use(l.code)
            let w = Tr.chatWords(), e = Chat.Words()
            for (there, english) in [(w.connected, e.connected), (w.joinedFrom, e.joinedFrom), (w.movedTo, e.movedTo), (w.kickedFrom, e.kickedFrom),
                                     (w.leftTo, e.leftTo), (w.lostConnection, e.lostConnection), (w.banned, e.banned), (w.disconnected, e.disconnected)] {
                XCTAssertNotEqual(there, english, l.code)
                for place in ["%1$s", "%2$s"] { XCTAssertEqual(there.contains(place), english.contains(place), "\(l.code): \(english)") }
                XCTAssertFalse(there.contains("$@"), l.code)
            }
        }
        Tr.use("en")
        XCTAssertEqual(Tr.chatWords().joinedFrom, "%1$s joined coming from %2$s")
    }

    func testSettingsAreFoundByTheirNameInTheLanguage() {
        Tr.use("de")
        XCTAssertTrue(SettingsIndex.search(tr("Identities")).contains { $0.title == "Identities" })
        XCTAssertTrue(SettingsIndex.search("noise").contains { $0.title == "AI noise removal" }, "and by the English words")
    }
}


final class DualCameraTests: XCTestCase {
    /// The brightness (Y) at a point, counted from the top left.
    private func bright(_ b: CVPixelBuffer, _ x: Int, _ y: Int) -> Int {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let base = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
        return Int(base[y * CVPixelBufferGetBytesPerRowOfPlane(b, 0) + x])
    }

    func testTheSmallPictureIsInTheTopRightCorner() throws {
        let c = DualCamera.Composer()
        let dark = makeNV12(width: 720, height: 1280, y: 40)
        let light = makeNV12(width: 720, height: 1280, y: 200)
        let out = try XCTUnwrap(c.compose(big: dark, small: light))
        XCTAssertEqual(CVPixelBufferGetWidth(out), 720)
        XCTAssertEqual(CVPixelBufferGetHeight(out), 1280)
        XCTAssertEqual(Double(bright(out, 100, 1000)), 40, accuracy: 25)
        XCTAssertEqual(Double(bright(out, 600, 150)), 200, accuracy: 25)
        XCTAssertEqual(Double(bright(out, 100, 150)), 40, accuracy: 25, "not on the left")
        XCTAssertEqual(Double(bright(out, 600, 1100)), 40, accuracy: 25, "not at the bottom")
        let alone = try XCTUnwrap(c.compose(big: dark, small: nil))
        XCTAssertEqual(Double(bright(alone, 600, 150)), 40, accuracy: 25)
    }

    func testAWidePictureFillsTheFrame() throws {
        let out = try XCTUnwrap(DualCamera.Composer().compose(big: makeNV12(width: 1280, height: 720, y: 200), small: nil))
        XCTAssertEqual(Double(bright(out, 5, 5)), 200, accuracy: 25)
        XCTAssertEqual(Double(bright(out, 715, 1275)), 200, accuracy: 25)
    }
}


final class CameraWatchTests: XCTestCase {
    func testACameraTakenAwayAndGivenBack() {
        let session = AVCaptureSession(), other = AVCaptureSession()
        let watch = CameraWatch()
        var seen = [CameraWatch.Event]()
        watch.start(session) { seen.append($0) }
        let c = NotificationCenter.default
        c.post(name: .AVCaptureSessionWasInterrupted, object: session)
        c.post(name: .AVCaptureSessionWasInterrupted, object: other)
        c.post(name: .AVCaptureSessionInterruptionEnded, object: session)
        XCTAssertTrue(waitUntil(5) { seen.count >= 2 })
        XCTAssertEqual(seen, [.away, .back])
        c.post(name: .AVCaptureSessionRuntimeError, object: session)
        XCTAssertTrue(waitUntil(8) { seen.count >= 3 }, "a camera that stays off is lost")
        XCTAssertEqual(seen.last, .lost)
        watch.stop()
        c.post(name: .AVCaptureSessionWasInterrupted, object: session)
        _ = waitUntil(0.5) { false }
        XCTAssertEqual(seen.count, 3)
    }

    func testPausingWithoutAShareDoesNothing() {
        let s = StreamEngine()
        s.setSharePaused(true, .call)
        XCTAssertFalse(s.sharePaused)
    }
}


final class FloatingCameraTests: XCTestCase {
    func testATurnedPictureFillsTheWindow() {
        let v = FloatingCamera.PictureView(AVSampleBufferDisplayLayer(), frame: CGRect(x: 0, y: 0, width: 90, height: 160))
        v.turn = ._90
        v.layoutIfNeeded()
        XCTAssertEqual(v.picture.bounds.size, CGSize(width: 160, height: 90))
        XCTAssertEqual(v.picture.frame.width, 90, accuracy: 0.01)
        XCTAssertEqual(v.picture.frame.height, 160, accuracy: 0.01)
        XCTAssertEqual(v.picture.frame.minX, 0, accuracy: 0.01)
        v.turn = ._0
        v.layoutIfNeeded()
        XCTAssertEqual(v.picture.bounds.size, CGSize(width: 90, height: 160))
    }

    func testPicturesAreOnlyDrawnWhileTheWindowIsOpen() {
        let c = FloatingCamera()
        let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: makeNV12(width: 64, height: 36, step: 1)), rotation: ._90, timeStampNs: 1)
        c.renderFrame(frame)
        XCTAssertEqual(c.shown, 0)
        c.open = true
        c.renderFrame(frame)
        XCTAssertEqual(c.shown, 1)
        c.close()
        c.renderFrame(frame)
        XCTAssertEqual(c.shown, 1)
    }

    func testTheAppMayRunAsACallingApp() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        XCTAssertEqual(Set(modes), ["audio", "voip"])
    }
}


final class SmallWatchTests: XCTestCase {
    func testAPictureTurnsTheScreenItsWay() {
        XCTAssertEqual(ScreenTurn.wanted(aspect: 16.0 / 9), .landscape)
        XCTAssertEqual(ScreenTurn.wanted(aspect: 9.0 / 19.5), .portrait)
        XCTAssertNil(ScreenTurn.wanted(aspect: 1))
        XCTAssertEqual(ScreenTurn.allowed, .allButUpsideDown)
        XCTAssertTrue(ScreenTurn.upright)
        ScreenTurn.show(aspect: 16.0 / 9)
        XCTAssertEqual(ScreenTurn.allowed, .landscape)
        XCTAssertTrue(waitUntil(10) { !ScreenTurn.upright }, "the screen didn't turn")
        // Another stream size while it is full: the way before is remembered from the first
        ScreenTurn.show(aspect: 0.5)
        XCTAssertTrue(waitUntil(10) { ScreenTurn.upright }, "a tall picture didn't turn it upright")
        ScreenTurn.show(aspect: 16.0 / 9)
        XCTAssertTrue(waitUntil(10) { !ScreenTurn.upright })
        ScreenTurn.back()
        XCTAssertEqual(ScreenTurn.allowed, .allButUpsideDown)
        XCTAssertTrue(waitUntil(10) { ScreenTurn.upright }, "the screen didn't turn back")
    }

    func testTheSmallPictureStaysOnTheScreen() {
        let area = CGSize(width: 390, height: 800)
        let wide = SmallPlace.size(aspect: 16.0 / 9), tall = SmallPlace.size(aspect: 0.46)
        XCTAssertGreaterThan(wide.width, wide.height)
        XCTAssertGreaterThan(tall.height, tall.width)
        for p in [CGPoint(x: -500, y: -500), CGPoint(x: 900, y: 2000), CGPoint(x: 200, y: 300)] {
            for size in [wide, tall] {
                let at = SmallPlace.inside(p, size, area)
                let box = CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height)
                XCTAssertTrue(CGRect(origin: .zero, size: area).contains(box), "\(box)")
            }
        }
        XCTAssertEqual(SmallPlace.inside(CGPoint(x: 200, y: 300), wide, area), CGPoint(x: 200, y: 300))
        XCTAssertFalse(WatchHeight.pastTop(WatchHeight.least))
        XCTAssertTrue(WatchHeight.pastTop(0))
    }
}


final class NoticesTests: XCTestCase {
    private let people = [
        "initserver virtualserver_name=Demo aclid=5",
        "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby",
        "notifycliententerview ctid=1 clid=5 client_nickname=Me client_type=0 client_unique_identifier=me|clid=6 client_nickname=Alex client_type=0 client_unique_identifier=alexuid",
    ]

    func testMessagesAndPokesAreNotifiedOnlyWhenAway() {
        let n = Notices.shared
        let (away, post) = (n.away, n.post)
        defer { n.away = away; n.post = post }
        var got = [Notices.Note]()
        n.post = { got.append($0) }
        n.away = { false }
        let s = Session()
        s.debugLoad(people)
        let psst = "notifytextmessage targetmode=1 target=5 msg=[b]psst[\\/b] invokerid=6 invokername=Alex invokeruid=alexuid"
        s.debugLoad([psst])
        XCTAssertTrue(got.isEmpty, "on screen: no notification")
        n.away = { true }
        s.debugLoad([psst, "notifytextmessage targetmode=2 msg=hello invokerid=6 invokername=Alex invokeruid=alexuid",
                     "notifyclientpoke invokerid=6 invokername=Alex invokeruid=alexuid msg=wake\\sup",
                     "notifyclientpoke invokerid=6 invokername=Alex invokeruid=alexuid msg="])
        XCTAssertEqual(got, [.init(title: "Alex", text: "psst", chat: "alexuid"), .init(title: "Alex poked you", text: "wake up"), .init(title: "Alex poked you", text: "")])
        XCTAssertEqual(s.pokes.count, 2, "both stay until dismissed")

        n.onOpen?("alexuid")
        XCTAssertEqual(s.conversation, "alexuid")
        XCTAssertEqual(s.chatWanted, 1)
        n.onOpen?("somebody else")
        XCTAssertEqual(s.chatWanted, 1)
    }
}

final class PlainJPEGTests: XCTestCase {
    func testAColourProfileIsTakenOutAndThePictureStays() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.preferredRange = .extended
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40), format: format).image { c in
            UIColor(displayP3Red: 1, green: 0.1, blue: 0.1, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        }
        for jpeg in [PlainJPEG.data(wide, quality: 0.8), PhotoPicker.chatJPEG(wide)] + AvatarPicker.versions(of: wide).map(Optional.some) {
            let data = try XCTUnwrap(jpeg)
            XCTAssertNil(data.range(of: Data("ICC_PROFILE".utf8)))
            XCTAssertNotNil(UIImage(data: data))
        }
        XCTAssertEqual(PlainJPEG.withoutProfile(Data([1, 2, 3, 4, 5])), Data([1, 2, 3, 4, 5]))
        // A made-up one: start, profile, comment, picture data
        let piece: [UInt8] = [0xff, 0xe2, 0, 15] + Array("ICC_PROFILE".utf8) + [0, 1]
        let made = Data([0xff, 0xd8] + piece + [0xff, 0xfe, 0, 3, 7] + [0xff, 0xda, 0, 2, 9, 9])
        XCTAssertEqual(PlainJPEG.withoutProfile(made), Data([0xff, 0xd8, 0xff, 0xfe, 0, 3, 7, 0xff, 0xda, 0, 2, 9, 9]))
    }
}


/// The buttons outside the app: the lock screen, the Dynamic Island, Control Center, the Action button.
final class OutsideTests: XCTestCase {
    private var before = VoiceSettings.load()
    override func setUp() { super.setUp(); before = VoiceSettings.load() }
    override func tearDown() { before.save(); CallControls.answer = nil; super.tearDown() }

    private func connected() -> Session {
        let s = Session()
        s.settings.lockScreen = false
        s.settings.activation = .voice
        s.debugLoad([
            "initserver virtualserver_name=Demo aclid=5",
            "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby",
            "notifycliententerview ctid=1 clid=5 client_nickname=Me client_type=0 client_unique_identifier=me",
        ])
        return s
    }

    func testTheCardSaysHowThingsAre() throws {
        XCTAssertNil(Session().callState(), "not connected: no card")
        let s = connected()
        var c = try XCTUnwrap(s.callState())
        XCTAssertEqual(c.channel, "Lobby")
        XCTAssertEqual(c.line, "")
        XCTAssertFalse(c.micOff); XCTAssertFalse(c.soundOff)
        XCTAssertEqual(c.micLabel, "Microphone on")
        s.answer(.microphone)
        s.answer(.sound)
        c = try XCTUnwrap(s.callState())
        XCTAssertTrue(c.micOff); XCTAssertTrue(c.soundOff)
        XCTAssertEqual(c.micLabel, "Microphone off"); XCTAssertEqual(c.soundLabel, "Sound off")
        s.answer(.microphone)
        s.answer(.sound)
        XCTAssertFalse(s.inputMuted); XCTAssertFalse(s.deafened)
    }

    /// In push-to-talk mode one press starts talking and the next one stops; a muted microphone is unmuted first.
    func testTheActionButtonIsATalkButton() throws {
        let s = connected()
        s.settings.activation = .push
        XCTAssertTrue(try XCTUnwrap(s.callState()).micOff, "not talking")
        s.answer(.microphone)
        XCTAssertTrue(s.pushing)
        XCTAssertFalse(try XCTUnwrap(s.callState()).micOff)
        s.answer(.microphone)
        XCTAssertFalse(s.pushing)
        s.setInputMuted(true)
        s.answer(.microphone)
        XCTAssertFalse(s.inputMuted)
        XCTAssertFalse(s.pushing)
    }

    func testTheButtonsOnlyWorkWhileConnected() async throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("iOS 17") }
        let s = await MainActor.run { () -> Session in
            CallControls.answer = nil
            return connected()
        }
        do { _ = try await MicrophoneIntent().perform(); XCTFail("not connected yet") } catch { XCTAssertTrue(error is NotConnected) }
        await MainActor.run { s.tellOutside() }
        _ = try await MicrophoneIntent().perform()
        await MainActor.run { XCTAssertTrue(s.inputMuted) }
        _ = try await SoundIntent().perform()
        await MainActor.run { XCTAssertTrue(s.deafened) }
        _ = try await LeaveIntent().perform()
        await MainActor.run {
            XCTAssertEqual(s.phase, .idle)
            XCTAssertNil(CallControls.answer, "gone with the connection")
        }
    }

    /// A real card in the simulator: it comes, follows, and goes.
    func testACardComesFollowsAndGoes() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("iOS 17") }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw XCTSkip("this simulator shows no Live Activities") }
        XCTAssertTrue(waitUntil(10) { UIApplication.shared.applicationState == .active })
        let banner = CallBanner()
        var c = CallState(channel: "Lobby")
        banner.show(server: "Demo Server", c)
        XCTAssertTrue(waitUntil(10) { Activity<CallActivity>.activities.contains { $0.content.state.channel == "Lobby" } }, "no card")
        c.channel = "Gaming"; c.micOff = true
        banner.show(server: "Demo Server", c)
        XCTAssertTrue(waitUntil(10) { Activity<CallActivity>.activities.contains { $0.content.state == c } }, "it doesn't follow")
        XCTAssertEqual(Activity<CallActivity>.activities.filter { $0.activityState == .active }.count, 1)
        banner.show(server: "Demo Server", nil)
        XCTAssertTrue(waitUntil(10) { !Activity<CallActivity>.activities.contains { $0.activityState == .active } }, "it stays")
    }

    func testTheCardIsRenewedBeforeItCountsAsGone() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("iOS 17") }
        let c = CallState(channel: "Lobby"), now = Date()
        XCTAssertTrue(CallBanner.due(c, shown: nil, told: now, now: now))
        XCTAssertFalse(CallBanner.due(c, shown: c, told: now, now: now.addingTimeInterval(60)))
        XCTAssertTrue(CallBanner.due(c, shown: c, told: now, now: now.addingTimeInterval(CallBanner.renewAfter + 1)))
        XCTAssertLessThan(CallBanner.renewAfter * 2, CallBanner.holds)
    }

    func testTheWidgetPartIsInTheApp() throws {
        let parts = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widgets = try XCTUnwrap(Bundle(url: parts.appendingPathComponent("TeamsheepWidgets.appex")))
        XCTAssertEqual(widgets.object(forInfoDictionaryKey: "CFBundleVersion") as? String, Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool, true)
        for b in [Bundle.main, widgets] {
            let german = try XCTUnwrap(b.path(forResource: "de", ofType: "lproj").flatMap { Bundle(path: $0) })
            XCTAssertEqual(german.localizedString(forKey: "Microphone", value: nil, table: nil), "Mikrofon")
        }
    }
}
