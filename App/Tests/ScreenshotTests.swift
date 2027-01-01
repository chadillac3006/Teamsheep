import XCTest
import SwiftUI
import TSProto
@testable import Teamsheep

/// Draws the screens with made-up data and saves pictures of them (a folder named by SHOT_DIR, when set), so the
/// layout can be looked at without a phone.
final class ScreenshotTests: XCTestCase {
    private let demo = [
        "initserver virtualserver_name=Demo\\sServer aclid=5 virtualserver_welcomemessage=Hi",
        "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby|cid=2 cpid=0 channel_order=1 channel_name=Gaming|cid=3 cpid=2 channel_order=0 channel_name=Squad\\sA|cid=4 cpid=0 channel_order=2 channel_name=Movie\\snight",
        "notifycliententerview ctid=1 clid=5 client_nickname=Me client_type=0 client_unique_identifier=me|clid=6 client_nickname=Alex client_type=0 client_unique_identifier=a",
        "notifycliententerview ctid=3 clid=7 client_nickname=Sam client_type=0 client_unique_identifier=s client_is_streaming=1|clid=8 client_nickname=Jo client_type=0 client_unique_identifier=j",
        "notifytextmessage targetmode=2 msg=anyone\\sup\\sfor\\sa\\sgame? invokerid=6 invokername=Alex invokeruid=a",
        "notifytextmessage targetmode=2 msg=give\\sme\\sten\\sminutes invokerid=7 invokername=Sam invokeruid=s",
    ]

    private func shot(_ name: String, _ view: AnyView, dark: Bool = false, size: CGSize = CGSize(width: 393, height: 852)) throws {
        let from = Date(); defer { print(String(format: "LOOPBACK screen %@ %.1f s", name, -from.timeIntervalSinceNow)) }
        // A window that belongs to the running app's scene, or nothing is drawn
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: .zero)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let image = UIGraphicsImageRenderer(bounds: CGRect(origin: .zero, size: size)).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        window.isHidden = true
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 40000, "\(name) looks blank")
        if let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    /// The lock screen's card is laid out at once, whatever is on it. (On a simulated iOS 18.5 it once took ten minutes.)
    func testTheCardIsQuick() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("no such card before iOS 17") }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        func time(_ name: String, _ view: some View) -> Double {
            let from = Date()
            let window = UIWindow(windowScene: scene); window.frame = CGRect(x: 0, y: 0, width: 393, height: 200)
            window.rootViewController = UIHostingController(rootView: view.background(Color.black)); window.makeKeyAndVisible()
            window.rootViewController?.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            window.isHidden = true
            let took = -from.timeIntervalSinceNow
            print(String(format: "LOOPBACK card, %@: %.1f s", name, took))
            return took
        }
        let busy = CallState(channel: "Lobby", line: "Sharing your screen", micOff: true)
        XCTAssertLessThan(time("names", CallNames(server: "Demo Server", state: CallState(channel: "Lobby"))), 10)
        XCTAssertLessThan(time("names with a line", CallNames(server: "Demo Server", state: busy)), 10)
        XCTAssertLessThan(time("names with a line, narrow", CallNames(server: "Demo Server", state: busy).frame(width: 90)), 10)
        XCTAssertLessThan(time("gone", CallCard(server: "Demo Server", state: CallState(), gone: true)), 10)
        // iOS itself looks up what a button does, which a simulator just started can take long for
        _ = time("a button", Button(intent: SoundIntent()) { Text("Sound") })
        XCTAssertLessThan(time("a button again", Button(intent: SoundIntent()) { Text("Sound") }), 10)
        _ = time("buttons", CallButtons(state: CallState()))
        XCTAssertLessThan(time("the card", CallCard(server: "Demo Server", state: CallState(channel: "Lobby"))), 10)
        XCTAssertLessThan(time("the card with a line", CallCard(server: "Demo Server", state: busy)), 10)
    }

    func testScreens() throws {
        let idle = Session()
        try shot("1-connect", AnyView(RootView().environmentObject(idle)))

        let s = Session()
        s.debugLoad(demo)
        try shot("2-server", AnyView(RootView().environmentObject(s)))

        s.reconnecting = 3
        try shot("4-reconnecting", AnyView(RootView().environmentObject(s)))
        s.reconnecting = 0

        s.voiceNote = "Microphone access is off: you can listen but not talk. Turn it on in Settings → Teamsheep."
        s.inputMuted = true
        s.streams.sharing = true
        s.streams.shareLive = true
        s.streams.viewerCount = 2
        s.streams.shareNote = nil
        try shot("5-sharing", AnyView(RootView().environmentObject(s)))

        let w = StreamEngine()
        w.status = "Connected, waiting for the picture…"
        try shot("6-watching", AnyView(WatchView(streams: w).environmentObject(s)))
        // The full screen turned the simulator sideways; its view isn't taken away here as the app would
        ScreenTurn.back()
        XCTAssertTrue(waitUntil(10) { ScreenTurn.upright }, "the screen didn't turn back")
        s.streams.sharing = false
        s.voiceNote = nil
        s.streams.shareNote = nil
        s.streams.watching = 7
        s.streams.status = "Connected, waiting for the picture…"
        try shot("3-stream", AnyView(RootView().environmentObject(s)))
        try shot("18-small-stream", AnyView(ZStack { RootView().environmentObject(s); SmallWatch(streams: s.streams) {} }))
        s.streams.watching = 0
        s.streams.status = ""
        s.streams.sharing = false
        s.inputMuted = false
        s.voiceNote = nil

        try shot("7-chat", AnyView(ZStack { Ts.page.ignoresSafeArea(); ChatPane(message: .constant("")).padding(15) }.preferredColorScheme(.dark).environmentObject(s)))
        try shot("8-settings", AnyView(SettingsView().environmentObject(s)))
        // The other looks: light, light with the largest size, and a background picture (drawn here)
        let before = s.settings
        s.settings = VoiceSettings()
        s.settings.theme = .light
        try shot("10-light", AnyView(RootView().environmentObject(s)))
        try shot("11-light-settings", AnyView(SettingsView(tab: .ui).environmentObject(s)))
        s.settings.uiScale = 125
        try shot("12-light-large", AnyView(RootView().environmentObject(s)))
        s.settings = VoiceSettings()
        let art = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 800)).image { c in
            let colours = [UIColor.systemPurple.cgColor, UIColor.systemOrange.cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1])!
            c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 400, y: 800), options: [])
        }
        XCTAssertTrue(Wallpaper.save(try XCTUnwrap(art.jpegData(compressionQuality: 0.8))))
        s.settings.picture = 1
        s.settings.pictureShow = 30
        try shot("13-picture", AnyView(RootView().environmentObject(s)))
        Wallpaper.remove()
        // Another language, and one written from right to left
        s.settings = VoiceSettings()
        s.settings.language = "de"
        try shot("16-german", AnyView(SettingsView(tab: .general).environmentObject(s)))
        s.settings.language = "ar"
        try shot("17-arabic", AnyView(RootView().environmentObject(s)))
        if #available(iOS 17.0, *) {
            func card(_ c: CallState, gone: Bool = false) -> some View {
                CallCard(server: "Demo Server", state: c, gone: gone).background(Color(red: 0.07, green: 0.08, blue: 0.11)).cornerRadius(22).padding(.horizontal, 10)
            }
            try shot("19-lock-screen", AnyView(VStack(spacing: 14) {
                card(CallState(channel: "Lobby"))
                card(CallState(channel: "Lobby", line: "Sharing your screen", micOff: true))
                card(CallState(), gone: true)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.gray)), size: CGSize(width: 393, height: 330))
        }
        s.settings.language = "en"
        try shot("20-whats-new", AnyView(LongTextSheet(title: "What's new", under: "Teamsheep " + UpdateCheck.ownTag, link: ("Full changelog", AboutSection.page)) { CheckNowButton(); WhatsNewList() }))
        // The buttons in other places, and the phone held sideways
        s.settings = VoiceSettings()
        s.settings.buttons = .allBottom
        try shot("14-all-bottom", AnyView(RootView().environmentObject(s)))
        s.settings.buttons = .underHeader
        s.streams.watching = 7
        s.streams.status = "Connected, waiting for the picture…"
        try shot("15-sideways", AnyView(RootView().environmentObject(s).environment(\.verticalSizeClass, .compact)), size: CGSize(width: 852, height: 393))
        s.streams.watching = 0
        s.streams.status = ""
        s.settings = before
        func clients(_ nodes: [ServerModel.Node]) -> [ServerModel.Client] { nodes.flatMap { $0.clients + clients($0.children) } }
        let sam = try XCTUnwrap(clients(s.tree).first { $0.nickname == "Sam" })
        try shot("9-person", AnyView(PersonSheet(client: sam, openChat: {}).environmentObject(s)))
    }
}
