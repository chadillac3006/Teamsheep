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

    private func shot(_ name: String, _ view: AnyView, dark: Bool = false) throws {
        let size = CGSize(width: 393, height: 852)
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
        s.streams.shareNote = "You're sharing your screen"
        try shot("5-sharing", AnyView(RootView().environmentObject(s)))

        let w = StreamEngine()
        w.status = "Waiting for the picture…"
        try shot("6-watching", AnyView(WatchView(streams: w).environmentObject(s)))
        s.streams.sharing = false
        s.voiceNote = nil
        s.streams.shareNote = nil
        s.streams.watching = 7
        s.streams.status = "Waiting for the picture…"
        try shot("3-stream", AnyView(RootView().environmentObject(s)))
        s.streams.watching = 0
        s.streams.status = ""
        s.streams.sharing = false
        s.inputMuted = false
        s.voiceNote = nil

        try shot("7-chat", AnyView(ZStack { Ts.page.ignoresSafeArea(); ChatPane(message: .constant("")).padding(15) }.preferredColorScheme(.dark).environmentObject(s)))
        try shot("8-settings", AnyView(SettingsView().environmentObject(s)))
        func clients(_ nodes: [ServerModel.Node]) -> [ServerModel.Client] { nodes.flatMap { $0.clients + clients($0.children) } }
        let sam = try XCTUnwrap(clients(s.tree).first { $0.nickname == "Sam" })
        try shot("9-person", AnyView(PersonSheet(client: sam, openChat: {}).environmentObject(s)))
    }
}
