import XCTest
import SwiftUI
import WebRTC
import TSProto
@testable import Teamsheep

/// The pictures in the README: the app's own screens on a simulated iPhone, with a made-up server, people and stream (all
/// drawn below). The screenshots.yml workflow runs it and takes a picture of the simulator whenever a "<name>.want" file
/// appears in SHOWCASE_DIR. Skipped without that.
final class ShowcaseTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var window: UIWindow?

    // MARK: The made-up server

    private let people = ["Robin", "Alex", "Mia", "Sam", "Jo", "Nova", "Leo"]
    private func uid(_ n: Int) -> String { Data(repeating: UInt8(n), count: 20).base64EncodedString() }

    private var lines: [String] {
        let channels = [("1", "0", "0", "Meadow Lounge"), ("2", "0", "1", "Gaming"), ("3", "2", "0", "Squad A"), ("4", "2", "3", "Squad B"),
                        ("5", "0", "2", "Movie night"), ("6", "0", "5", "Away")]
            .map { "cid=\($0.0) cpid=\($0.1) channel_order=\($0.2) channel_name=\($0.3.replacingOccurrences(of: " ", with: "\\s"))" }
        func enters(_ n: Int, _ channel: Int, _ more: String = "") -> String {
            "notifycliententerview ctid=\(channel) clid=\(n) client_nickname=\(people[n - 1]) client_type=0 client_unique_identifier=\(uid(n)) client_flag_avatar=a\(n) client_platform=Windows \(more)"
        }
        // We come in last: who was there already doesn't fill the chat with "connected"
        return ["initserver virtualserver_name=Sheep\\sMeadow aclid=1 virtualserver_welcomemessage=Hi", "channellist " + channels.joined(separator: "|"),
                enters(2, 1), enters(3, 1, "client_input_muted=1"), enters(4, 3, "client_is_streaming=1"), enters(5, 3), enters(6, 5),
                enters(7, 6, "client_away=1 client_away_message=Lunch"), enters(1, 1)]
    }

    private func says(_ n: Int, _ text: String) -> String {
        Commands.build("notifytextmessage", ("targetmode", 2), ("msg", text), ("invokerid", n), ("invokername", people[n - 1]), ("invokeruid", uid(n)))
    }

    // MARK: Drawings

    private func draw(_ w: CGFloat, _ h: CGFloat, _ what: @escaping (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { what($0.cgContext) }
    }

    private func sky(_ c: CGContext, _ size: CGSize, _ colours: [Int]) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours.map { colour($0).cgColor } as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
    }

    private func colour(_ hex: Int, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private func dot(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ fill: UIColor) {
        c.setFillColor(fill.cgColor); c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    /// Land up to a wavy line: [y] its middle, [up] how high the waves are.
    private func hills(_ c: CGContext, _ size: CGSize, y: CGFloat, up: CGFloat, long: CGFloat, from: CGFloat, _ fill: UIColor) {
        c.move(to: CGPoint(x: 0, y: size.height))
        for x in stride(from: CGFloat(0), through: size.width, by: 4) {
            c.addLine(to: CGPoint(x: x, y: y - up * (sin(x / long + from) + 0.4 * sin(x / long * 2.3 + from * 2))))
        }
        c.addLine(to: CGPoint(x: size.width, y: size.height)); c.closePath()
        c.setFillColor(fill.cgColor); c.fillPath()
    }

    private func peaks(_ c: CGContext, _ size: CGSize, foot: CGFloat, _ tops: [(CGFloat, CGFloat)], wide: CGFloat, _ fill: UIColor, snow: Bool = false) {
        for (x, y) in tops {
            let half = (foot - y) * wide
            c.move(to: CGPoint(x: x - half, y: foot)); c.addLine(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + half, y: foot)); c.closePath()
            c.setFillColor(fill.cgColor); c.fillPath()
            guard snow else { continue }
            let d = (foot - y) * 0.22
            c.move(to: CGPoint(x: x - d * wide, y: y + d)); c.addLine(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + d * wide, y: y + d))
            c.addLine(to: CGPoint(x: x + d * wide * 0.3, y: y + d * 0.75)); c.addLine(to: CGPoint(x: x - d * wide * 0.2, y: y + d * 1.15)); c.closePath()
            c.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor); c.fillPath()
        }
    }

    private func sheep(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {
        let dark = colour(0x2B2F3A)
        c.setFillColor(dark.cgColor)
        for dx in [-0.42, -0.2, 0.18, 0.4] { c.fill(CGRect(x: x + CGFloat(dx) * s - 0.05 * s, y: y + 0.2 * s, width: 0.1 * s, height: 0.42 * s)) }
        for (dx, dy, r) in [(-0.45, 0.02, 0.27), (-0.2, -0.18, 0.3), (0.12, -0.2, 0.3), (0.4, 0.0, 0.27), (0.1, 0.12, 0.3), (-0.2, 0.12, 0.3)] {
            dot(c, x + CGFloat(dx) * s, y + CGFloat(dy) * s, CGFloat(r) * s, colour(0xF7F5EF))
        }
        c.setFillColor(dark.cgColor)
        c.fillEllipse(in: CGRect(x: x + 0.5 * s, y: y - 0.3 * s, width: 0.36 * s, height: 0.44 * s))
        c.fillEllipse(in: CGRect(x: x + 0.38 * s, y: y - 0.24 * s, width: 0.24 * s, height: 0.12 * s))
        dot(c, x + 0.72 * s, y - 0.14 * s, 0.045 * s, .white)
    }

    private func words(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ c: UIColor = .white) {
        let base = UIFont.systemFont(ofSize: size, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: c])
    }

    /// What Sam streams: a little game about a sheep that jumps over fences.
    private func game(_ step: Int) -> UIImage {
        let size = CGSize(width: 1280, height: 720)
        return draw(size.width, size.height) { c in
            self.sky(c, size, [0x4AA8E8, 0xA9DCF5, 0xFDE8C4])
            self.dot(c, 1040, 150, 62, self.colour(0xFFF2B8))
            for (x, y, r) in [(210, 150, 34), (260, 135, 46), (315, 152, 34), (720, 95, 26), (762, 84, 36), (806, 97, 26)] as [(CGFloat, CGFloat, CGFloat)] {
                self.dot(c, x, y, r, UIColor.white.withAlphaComponent(0.92))
            }
            self.peaks(c, size, foot: 470, [(180, 250), (420, 200), (700, 270), (960, 215), (1200, 260)], wide: 0.95, self.colour(0x7FA6C9), snow: true)
            self.hills(c, size, y: 440, up: 28, long: 150, from: 0.4, self.colour(0x74B66B))
            self.hills(c, size, y: 520, up: 22, long: 210, from: 2.2, self.colour(0x4F9A50))
            c.setFillColor(self.colour(0x3C7F42).cgColor); c.fill(CGRect(x: 0, y: 600, width: 1280, height: 120))
            for x in stride(from: CGFloat(20), to: 1280, by: 64) { self.dot(c, x, 602, 9, self.colour(0x4F9A50)) }
            // The fence, stars to collect, and the sheep in the air above it
            c.setFillColor(self.colour(0xB07A45).cgColor)
            for x in [660, 720, 780] as [CGFloat] { c.fill(CGRect(x: x, y: 510, width: 18, height: 100)) }
            for y in [530, 570] as [CGFloat] { c.fill(CGRect(x: 640, y: y, width: 178, height: 14)) }
            for (x, y) in [(560, 380), (650, 330), (750, 318), (850, 345), (930, 400)] as [(CGFloat, CGFloat)] {
                self.dot(c, x, y, 17, self.colour(0xF2A63B)); self.dot(c, x, y, 11, self.colour(0xFFD66B))
            }
            self.sheep(c, 720, 425 + 6 * sin(CGFloat(step) / 4), 120)
            self.sheep(c, 190, 555, 84); self.sheep(c, 1110, 560, 76)
            c.setFillColor(UIColor.black.withAlphaComponent(0.35).cgColor)
            c.addPath(CGPath(roundedRect: CGRect(x: 32, y: 28, width: 330, height: 74), cornerWidth: 20, cornerHeight: 20, transform: nil)); c.fillPath()
            self.dot(c, 78, 65, 20, self.colour(0xF2A63B)); self.dot(c, 78, 65, 13, self.colour(0xFFD66B))
            self.words("128", 110, 40, 42); self.words("LEVEL 3", 206, 46, 32)
        }
    }

    private func lake(_ w: CGFloat, _ h: CGFloat) -> UIImage {
        let size = CGSize(width: w, height: h)
        return draw(w, h) { c in
            self.sky(c, size, [0x39406E, 0xB4637F, 0xF6A96B])
            self.dot(c, w * 0.62, h * 0.4, w * 0.07, self.colour(0xFFE3B0))
            self.peaks(c, size, foot: h * 0.58, [(w * 0.12, h * 0.3), (w * 0.38, h * 0.2), (w * 0.86, h * 0.24)], wide: 0.9, self.colour(0x4A4470), snow: true)
            self.peaks(c, size, foot: h * 0.58, [(w * 0.02, h * 0.42), (w * 0.24, h * 0.38), (w * 0.7, h * 0.42), (w, h * 0.38)], wide: 1.2, self.colour(0x2F2C52))
            c.setFillColor(self.colour(0x514775).cgColor); c.fill(CGRect(x: 0, y: h * 0.58, width: w, height: h * 0.42))
            for i in 0..<9 {
                let y = h * (0.6 + 0.04 * CGFloat(i)), half = w * (0.09 - 0.006 * CGFloat(i))
                c.setFillColor(self.colour(0xFFC58A, 0.55 - 0.05 * CGFloat(i)).cgColor)
                c.fill(CGRect(x: w * 0.62 - half, y: y, width: 2 * half, height: h * 0.012))
            }
        }
    }

    private func avatar(_ n: Int) -> UIImage {
        let size = CGSize(width: 256, height: 256)
        let colours = [[0x5B7CFA, 0x8E5BF0], [0xF7936F, 0xE2557B], [0x35B6A5, 0x1F7F9C], [0x6BC46D, 0x2F8F6B], [0xF5C04A, 0xEB7B3A], [0x33406B, 0x7A4FA0], [0x8FB7D9, 0x4E78B8]]
        return draw(256, 256) { c in
            self.sky(c, size, colours[(n - 1) % colours.count])
            switch n {
            case 1: self.sheep(c, 112, 132, 128)
            case 2: self.dot(c, 128, 120, 46, self.colour(0xFFE9B8)); self.hills(c, size, y: 186, up: 14, long: 40, from: 0, self.colour(0x8E2F5C))
            case 3: for i in 0..<3 { self.hills(c, size, y: 130 + 42 * CGFloat(i), up: 13, long: 26, from: CGFloat(i) * 1.7, self.colour(0xFFFFFF, 0.28)) }
            case 4: self.peaks(c, size, foot: 214, [(88, 92), (172, 66)], wide: 0.62, self.colour(0x1E5C4A), snow: true)
            case 5: self.dot(c, 128, 128, 50, .white); self.dot(c, 128, 128, 34, self.colour(0xEB7B3A)); self.dot(c, 128, 128, 16, .white)
            case 6: self.dot(c, 134, 120, 58, self.colour(0xFFF1C9)); self.dot(c, 160, 104, 52, self.colour(0x4A4680)); for (x, y) in [(52, 60), (206, 190), (66, 196)] as [(CGFloat, CGFloat)] { self.dot(c, x, y, 6, .white) }
            default: self.dot(c, 90, 138, 34, .white); self.dot(c, 134, 118, 44, .white); self.dot(c, 176, 140, 32, .white); c.fill(CGRect(x: 90, y: 138, width: 86, height: 34))
            }
        }
    }

    /// Puts a picture where the app keeps what it got from a server.
    private func keep(_ image: UIImage, as file: ServerFile) throws {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("server-files", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Crypto.sha256(Array("|\(file.key)".utf8)).prefix(20).map { String(format: "%02x", $0) }.joined()
        try XCTUnwrap(image.jpegData(compressionQuality: 0.92)).write(to: folder.appendingPathComponent(name))
    }

    /// Sam's stream: the drawings as a video track, as one from the server would come.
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

    private func take(_ name: String, after seconds: TimeInterval = 2.5) throws {
        waitUntil(seconds) { false }
        try Data().write(to: folder.appendingPathComponent(name + ".want"))
        XCTAssertTrue(waitUntil(60) { FileManager.default.fileExists(atPath: self.folder.appendingPathComponent(name + ".png").path) }, "no picture of \(name)")
    }

    func testTheReadmesPictures() throws {
        guard let to = ProcessInfo.processInfo.environment["SHOWCASE_DIR"], !to.isEmpty else { throw XCTSkip("SHOWCASE_DIR isn't set") }
        folder = URL(fileURLWithPath: to, isDirectory: true)
        let defaults = UserDefaults.standard
        let film = Film()
        defer {
            film.stop()
            window?.isHidden = true
            Wallpaper.remove()
            for key in ["recentServers", "nickname", "address"] { defaults.removeObject(forKey: key) }
        }
        try film.run((0..<24).map(game))

        let s = Session()
        s.settings = VoiceSettings()
        s.settings.language = "en"
        lines.forEach { s.debugLoad([$0]) }
        func each(_ nodes: [ServerModel.Node]) -> [ServerModel.Client] { nodes.flatMap { $0.clients + each($0.children) } }
        for c in each(s.tree) { try keep(avatar(c.id), as: XCTUnwrap(ServerFile.avatar(c), "no avatar for \(c.nickname)")) }
        XCTAssertEqual(each(s.tree).count, people.count)
        s.tree[0].clients.indices.forEach { if s.tree[0].clients[$0].nickname == "Alex" { s.tree[0].clients[$0].talking = true } }
        let sam = try XCTUnwrap(each(s.tree).first { $0.nickname == "Sam" })

        try show(RootView().environmentObject(s))
        try take("server")

        // The stream, above the channels and over the whole screen
        s.streams.videoTrack = film.track
        s.streams.videoAspect = 16 / 9
        s.streams.watching = sam.id
        s.streams.setSound(true)
        s.streams.setWatchVolume(0.7)
        try show(RootView().environmentObject(s))
        try take("stream", after: 4)
        try show(WatchView(streams: s.streams).environmentObject(s))
        try take("fullscreen", after: 6)
        ScreenTurn.back()
        XCTAssertTrue(waitUntil(20) { ScreenTurn.upright }, "the screen didn't turn back")
        s.streams.watching = 0
        s.streams.videoTrack = nil

        // Going live, and being live
        try show(Opened(page: RootView().environmentObject(s), sheet: ShareSheet(what: .screen, options: .constant(ShareOptions())) { _, _ in }.environmentObject(s)))
        try take("golive", after: 3.5)
        s.streams.sharing = true; s.streams.shareLive = true; s.streams.viewerCount = 3; s.streams.shareNote = nil
        try show(RootView().environmentObject(s))
        try take("sharing")
        s.streams.sharing = false; s.streams.shareLive = false; s.streams.viewerCount = 0

        // The chat
        let photo = "2026-12-28_16-40-12_lake.jpg"
        try keep(lake(1200, 900), as: .picture(XCTUnwrap(Pictures.channelPictures(Pictures.pictureMessage(name: photo, cid: 1)).pictures.first)))
        for l in [says(2, "anyone up for a game tonight?"), says(4, "I'm streaming in Squad A, come and watch"), says(3, "in ten minutes!"),
                  says(3, Pictures.pictureMessage(name: photo, cid: 1) + " yesterday at the lake"), says(1, "wow, where is that?"), says(3, "an hour north of here"),
                  says(2, "next weekend, all of us?")] { s.debugLoad([l]) }
        try show(RootView().environmentObject(s))
        waitUntil(1) { false }
        s.chatWanted += 1
        try take("chat")

        // One person
        var info = ConnectionInfo(clientId: sam.id)
        info.pingMs = 24; info.pingDeviationMs = 2; info.lossPercent = 0; info.connectedSeconds = 5130
        info.bytesSent = 48_300_000; info.bytesReceived = 61_700_000
        s.connectionInfo[sam.id] = info
        try show(Opened(page: RootView().environmentObject(s), sheet: PersonSheet(client: sam, openChat: {}).environmentObject(s)))
        try take("person", after: 3.5)

        // Settings, and other looks
        try show(Opened(page: RootView().environmentObject(s), sheet: SettingsView(tab: .capture).environmentObject(s)))
        try take("settings", after: 3.5)
        s.settings.theme = .light
        try show(RootView().environmentObject(s), light: true)
        try take("light")
        s.settings.theme = .dark
        XCTAssertTrue(Wallpaper.save(try XCTUnwrap(lake(900, 1950).jpegData(compressionQuality: 0.9))))
        s.settings.picture = 1
        s.settings.pictureShow = 30
        try show(RootView().environmentObject(s))
        try take("picture")
        s.settings = VoiceSettings()
        s.settings.language = "en"

        // The first screen, with favourites
        for (address, name, group) in [("music.example.com", "Late Night Music", "Friends"), ("games.example.com", "Weekend Games", "Friends"), ("sheep.example.com", "Sheep Meadow", "")] {
            RecentServers.remember(RecentServer(address: address, nickname: "Robin", folder: group, name: name))
        }
        defaults.set("Robin", forKey: "nickname"); defaults.set("sheep.example.com", forKey: "address")
        let idle = Session()
        try show(RootView().environmentObject(idle))
        try take("connect")

        // The card on the lock screen (drawn here inside the app)
        if #available(iOS 17.0, *) {
            func card(_ c: CallState) -> some View {
                CallCard(server: "Sheep Meadow", state: c, gone: false).background(Color(red: 0.07, green: 0.08, blue: 0.11)).cornerRadius(22).padding(.horizontal, 12)
            }
            let back = lake(900, 1950)
            try show(VStack(spacing: 14) {
                card(CallState(channel: "Meadow Lounge"))
                card(CallState(channel: "Meadow Lounge", line: "Sharing your screen · 3 watching", micOff: true))
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Image(uiImage: back).resizable().scaledToFill().ignoresSafeArea()))
            try take("lockscreen")
        }
    }
}
