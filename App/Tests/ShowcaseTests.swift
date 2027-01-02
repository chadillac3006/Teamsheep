import XCTest
import SwiftUI
import WebRTC
import TSProto
@testable import Teamsheep

/// The pictures in the README: the app's own screens on a simulated iPhone, with a made-up gaming community whose squad
/// plays a made-up space game: Nova flies and covers the others on the ground, four of them stream. What they stream is drawn
/// for Teamsheep (Tests/Pictures): no real game, ship or place. The screenshots.yml workflow runs it and takes a picture of the simulator whenever a "<name>.want" file
/// appears in SHOWCASE_DIR. Skipped without that.
final class ShowcaseTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var window: UIWindow?

    // MARK: The made-up server

    private let people = ["Robin", "Alex", "Mia", "Sam", "Jo", "Nova", "Leo", "Kai", "Quinn", "Riley", "Jamie"]
    private func uid(_ n: Int) -> String { Data(repeating: UInt8(n), count: 20).base64EncodedString() }

    private var lines: [String] {
        let channels = [("1", "0", "Lobby"), ("8", "1", "[cspacer]Space Ops"), ("2", "8", "Frozen Gate"), ("3", "2", "Flight Wing"),
                        ("9", "3", "[cspacer1]More games"), ("4", "9", "Ranked"), ("5", "4", "Co-op night"), ("6", "5", "AFK")]
            .map { "cid=\($0.0) cpid=0 channel_order=\($0.1) channel_flag_permanent=1 channel_name=\($0.2.replacingOccurrences(of: " ", with: "\\s"))"
                + ($0.0 == "2" ? " channel_description=" + "Tonight at 9: the bunker run. Watch the pilot or the ground team live.".replacingOccurrences(of: " ", with: "\\s") : "") }
        func enters(_ n: Int, _ channel: Int, _ more: String = "") -> String {
            "notifycliententerview ctid=\(channel) clid=\(n) client_nickname=\(people[n - 1]) client_type=0 client_unique_identifier=\(uid(n)) client_flag_avatar=a\(n) client_platform=Windows \(more)"
        }
        let live = "client_is_streaming=1"
        // We come in last: who was there already doesn't fill the chat with "connected"
        return ["initserver virtualserver_name=Nightfall\\sGaming aclid=1 virtualserver_welcomemessage=Hi", "channellist " + channels.joined(separator: "|"),
                enters(6, 2, live), enters(4, 2, live), enters(2, 2, live), enters(3, 2, live), enters(7, 2), enters(5, 2, "client_input_muted=1"),
                enters(8, 3), enters(9, 4), enters(10, 4, live), enters(11, 6, "client_away=1 client_away_message=Food"), enters(1, 2)]
    }

    private func says(_ n: Int, _ text: String) -> String {
        Commands.build("notifytextmessage", ("targetmode", 2), ("msg", text), ("invokerid", n), ("invokername", people[n - 1]), ("invokeruid", uid(n)))
    }

    // MARK: Pictures

    private func picture(_ name: String) throws -> UIImage {
        let file = try XCTUnwrap(Bundle(for: ShowcaseTests.self).url(forResource: name, withExtension: "jpg"), "no \(name).jpg in the tests")
        return try XCTUnwrap(UIImage(contentsOfFile: file.path))
    }

    /// Each person's picture, side by side in one file.
    private func avatar(_ n: Int) throws -> UIImage {
        UIImage(cgImage: try XCTUnwrap(picture("squad-avatars").cgImage?.cropping(to: CGRect(x: (n - 1) * 192, y: 0, width: 192, height: 192))))
    }

    /// Puts a picture where the app keeps what it got from a server.
    private func keep(_ image: UIImage, as file: ServerFile) throws {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("server-files", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Crypto.sha256(Array("|\(file.key)".utf8)).prefix(20).map { String(format: "%02x", $0) }.joined()
        try XCTUnwrap(image.jpegData(compressionQuality: 0.92)).write(to: folder.appendingPathComponent(name))
    }

    /// A stream: a picture as a video track, as one from the server would come.
    private final class Film {
        let source = StreamEngine.watchFactory.videoSource()
        lazy var track = StreamEngine.watchFactory.videoTrack(with: source, trackId: "film")
        private lazy var capturer = RTCVideoCapturer(delegate: source)
        private var step = 0
        private var timer: Timer?

        func run(_ pictures: [UIImage]) throws {
            let frames = try pictures.map { p -> CVPixelBuffer in
                let cg = try XCTUnwrap(p.cgImage)
                let b = makeBGRA(width: cg.width, height: cg.height, b: 0, g: 0, r: 0)
                CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
                let c = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(b), width: cg.width, height: cg.height, bitsPerComponent: 8,
                                                bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
                c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                return b
            }
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.step += 1
                let now = Int64(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
                self.source.capturer(self.capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: frames[self.step % frames.count]), rotation: ._0, timeStampNs: now))
            }
        }
        func stop() { timer?.invalidate(); timer = nil }
    }

    // MARK: Taking the pictures

    /// The app's screen with one of its sheets open.
    private struct Opened<Page: View, Sheet: View>: View {
        let page: Page
        let sheet: Sheet
        @State private var open = false
        var body: some View {
            page.sheet(isPresented: $open) { sheet }
                .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { open = true } }
        }
    }

    private func show<V: View>(_ view: V, light: Bool = false) throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let w = UIWindow(windowScene: scene)
        w.overrideUserInterfaceStyle = light ? .light : .dark
        w.rootViewController = UIHostingController(rootView: view)
        w.makeKeyAndVisible()
        window = w
    }

    /// Opens the menu that holding a finger there would open. A test inside the app has no finger, so the menu is asked directly,
    /// in a way only tests may use.
    private func hold(at point: CGPoint) -> Bool {
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let ask = NSSelectorFromString("_presentMenuAtLocation:")
        guard let w = window else { return false }
        for v in all(w).reversed() where v.bounds.contains(v.convert(point, from: w)) {
            for menu in v.interactions.compactMap({ $0 as? UIContextMenuInteraction }) where menu.responds(to: ask) {
                typealias Ask = @convention(c) (AnyObject, Selector, CGPoint) -> Void
                unsafeBitCast(menu.method(for: ask), to: Ask.self)(menu, ask, v.convert(point, from: w))
                waitUntil(1.5) { false }
                // The menu opens in a layer of its own over the app
                if let scene = w.windowScene, scene.windows.contains(where: { all($0).contains { NSStringFromClass(type(of: $0)).contains("ContextMenu") } }) { return true }
            }
        }
        return false
    }

    private func take(_ name: String, after seconds: TimeInterval = 2.5) throws {
        waitUntil(seconds) { false }
        try Data().write(to: folder.appendingPathComponent(name + ".want"))
        XCTAssertTrue(waitUntil(60) { FileManager.default.fileExists(atPath: self.folder.appendingPathComponent(name + ".png").path) }, "no picture of \(name)")
    }

    func testTheReadmesPictures() throws {
        guard let to = ProcessInfo.processInfo.environment["SHOWCASE_DIR"], !to.isEmpty else { throw XCTSkip("SHOWCASE_DIR isn't set") }
        folder = URL(fileURLWithPath: to, isDirectory: true)
        let defaults = UserDefaults.standard
        let pilot = Film(), ground = Film()
        defer {
            pilot.stop(); ground.stop()
            window?.isHidden = true
            Wallpaper.remove()
            for key in ["recentServers", "nickname", "address"] { defaults.removeObject(forKey: key) }
        }
        try pilot.run([picture("stream-pilot")])
        try ground.run([picture("stream-ground")])

        let s = Session()
        s.settings = VoiceSettings()
        s.settings.language = "en"
        lines.forEach { s.debugLoad([$0]) }
        func each(_ nodes: [ServerModel.Node]) -> [ServerModel.Client] { nodes.flatMap { $0.clients + each($0.children) } }
        for c in each(s.tree) { try keep(avatar(c.id), as: XCTUnwrap(ServerFile.avatar(c), "no avatar for \(c.nickname)")) }
        XCTAssertEqual(each(s.tree).count, people.count)
        for i in s.tree.indices { for j in s.tree[i].clients.indices where ["Nova", "Sam"].contains(s.tree[i].clients[j].nickname) { s.tree[i].clients[j].talking = true } }
        let nova = try XCTUnwrap(each(s.tree).first { $0.nickname == "Nova" })
        let sam = try XCTUnwrap(each(s.tree).first { $0.nickname == "Sam" })

        // The channel to join when connecting: held in the list, before it's chosen; then the list with its pin
        try show(RootView().environmentObject(s))
        waitUntil(2) { false }
        if hold(at: CGPoint(x: 110, y: 425)) { try take("start-channel", after: 1.5) } else { print("SHOWCASE: no menu opened") }
        try show(Opened(page: RootView().environmentObject(s), sheet: ChannelInfoSheet(channelId: 2).environmentObject(s)))
        try take("start-info", after: 3.5)
        s.debugStart(StartChannel(path: "Frozen Gate", id: 2))
        XCTAssertEqual(s.startChannelId, 2)

        try show(RootView().environmentObject(s))
        try take("server")

        // Two of the squad's streams, each above the channels and over the whole screen: the pilot's, and the fight on the ground
        s.streams.videoAspect = 16 / 9
        for (who, film, name) in [(nova, pilot, ""), (sam, ground, "-ground")] {
            s.streams.videoTrack = film.track
            s.streams.watching = who.id
            s.streams.setSound(true)
            s.streams.setWatchVolume(0.7)
            try show(RootView().environmentObject(s))
            try take("stream" + name, after: 4)
            try show(WatchView(streams: s.streams).environmentObject(s))
            try take("fullscreen" + name, after: 6)
            ScreenTurn.back()
            XCTAssertTrue(waitUntil(20) { ScreenTurn.upright }, "the screen didn't turn back")
        }
        s.streams.watching = 0
        s.streams.videoTrack = nil

        // Going live, and being live
        try show(Opened(page: RootView().environmentObject(s), sheet: ShareSheet(what: .screen, options: .constant(ShareOptions())) { _, _ in }.environmentObject(s)))
        try take("golive", after: 3.5)
        s.streams.sharing = true; s.streams.shareLive = true; s.streams.viewerCount = 4; s.streams.shareNote = nil
        try show(RootView().environmentObject(s))
        try take("sharing")
        s.streams.sharing = false; s.streams.shareLive = false; s.streams.viewerCount = 0

        // The chat
        let photo = "2026-12-30_22-14-08_landing.jpg"
        try keep(picture("squad-photo"), as: .picture(XCTUnwrap(Pictures.channelPictures(Pictures.pictureMessage(name: photo, cid: 2)).pictures.first)))
        for l in [says(3, Pictures.pictureMessage(name: photo, cid: 2) + " clean landing last night"), says(4, "gate team is set. Nova, we need cover"),
                  says(6, "on my way in, heads down!"), says(1, "watching you both live, this is great"), says(2, "that strafing run!"),
                  says(7, "next one Friday at 9?")] { s.debugLoad([l]) }
        try show(RootView().environmentObject(s))
        waitUntil(1) { false }
        s.chatWanted += 1
        try take("chat")

        // One person
        var info = ConnectionInfo(clientId: nova.id)
        info.pingMs = 24; info.pingDeviationMs = 2; info.lossPercent = 0; info.connectedSeconds = 5130
        info.bytesSent = 48_300_000; info.bytesReceived = 61_700_000
        s.connectionInfo[nova.id] = info
        try show(Opened(page: RootView().environmentObject(s), sheet: PersonSheet(client: nova, openChat: {}).environmentObject(s)))
        try take("person", after: 3.5)

        // What's new, with the button that looks for a newer version
        try show(Opened(page: RootView().environmentObject(s), sheet: LongTextSheet(title: "What's new", under: "Teamsheep " + UpdateCheck.ownTag, link: ("Full changelog", AboutSection.page)) { CheckNowButton(); WhatsNewList() }))
        try take("whats-new", after: 3.5)

        // Settings, and other looks
        try show(Opened(page: RootView().environmentObject(s), sheet: SettingsView(tab: .capture).environmentObject(s)))
        try take("settings", after: 3.5)
        s.settings.lastChannel = true
        try show(Opened(page: RootView().environmentObject(s), sheet: SettingsView().environmentObject(s)))
        try take("last-channel", after: 3.5)
        s.settings.lastChannel = false
        s.settings.theme = .light
        try show(RootView().environmentObject(s), light: true)
        try take("light")
        s.settings.theme = .dark
        XCTAssertTrue(Wallpaper.save(try XCTUnwrap(picture("squad-background").jpegData(compressionQuality: 0.9))))
        s.settings.picture = 1
        s.settings.pictureShow = 30
        try show(RootView().environmentObject(s))
        try take("picture")
        s.settings = VoiceSettings()
        s.settings.language = "en"

        // The first screen, with favourites
        for (address, name, group) in [("ranked.example.com", "Ranked Nights", "Gaming"), ("coop.example.com", "Co-op Crew", "Gaming"), ("nightfall.example.com", "Nightfall Gaming", "")] {
            RecentServers.remember(RecentServer(address: address, nickname: "Robin", folder: group, name: name))
        }
        defaults.set("Robin", forKey: "nickname"); defaults.set("nightfall.example.com", forKey: "address")
        RecentServers.setStart(StartChannel(path: "Frozen Gate", id: 2), for: "nightfall.example.com")
        let idle = Session()
        try show(RootView().environmentObject(idle))
        try take("connect")
        let nightfall = try XCTUnwrap(RecentServers.load().first { $0.address == "nightfall.example.com" })
        try show(Opened(page: RootView().environmentObject(idle), sheet: FavouriteSheet(server: nightfall)))
        try take("start-favourite", after: 3.5)

        // The card on the lock screen (drawn here inside the app)
        if #available(iOS 17.0, *) {
            func card(_ c: CallState) -> some View {
                CallCard(server: "Nightfall Gaming", state: c, gone: false).background(Color(red: 0.07, green: 0.08, blue: 0.11)).cornerRadius(22).padding(.horizontal, 12)
            }
            let back = try picture("squad-background")
            try show(VStack(spacing: 14) {
                card(CallState(channel: "Frozen Gate"))
                card(CallState(channel: "Frozen Gate", line: tr("Sharing your screen"), micOff: true))
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Image(uiImage: back).resizable().scaledToFill().ignoresSafeArea()))
            try take("lockscreen")
        }
    }
}
