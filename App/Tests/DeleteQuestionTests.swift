import XCTest
import SwiftUI
import TSProto
@testable import Teamsheep

/// "Delete this channel?" waits for an answer, whatever goes on on the server meanwhile.
final class DeleteQuestionTests: XCTestCase {
    /// As the server's screen: what is said above the channels, and the channel's sheet.
    private struct Page: View {
        @EnvironmentObject var session: Session
        let channel: ServerModel.Channel
        @State private var open: EditTarget?

        var body: some View {
            VStack {
                if let n = session.notice { Text(n) }
                Text("\(session.serverName) \(session.pingMs ?? 0) \(session.tree.count)")
            }
            .id(session.look)
            .background(Color.clear.alert(isPresented: .constant(false)) { Alert(title: Text("")) })
            .sheet(item: $open) { t in ChannelEditSheet(target: t, asking: true).environmentObject(session) }
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { open = EditTarget(channel: channel, parent: 0) } }
        }
    }

    private func question(_ w: UIWindow) -> UIAlertController? {
        var c = w.rootViewController
        while let next = c?.presentedViewController { c = next }
        return c as? UIAlertController
    }

    func testTheQuestionWaitsForItsAnswer() throws {
        let s = Session()
        for l in ["initserver virtualserver_name=Meadow aclid=1 virtualserver_welcomemessage=Hi", "channellist cid=1 cpid=0 channel_order=0 channel_name=Lobby|cid=2 cpid=0 channel_order=1 channel_name=Made",
                  "notifycliententerview ctid=1 clid=1 client_nickname=Robin client_type=0"] { s.debugLoad([l]) }
        let made = try XCTUnwrap(s.channel(2))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let w = UIWindow(windowScene: scene)
        w.rootViewController = UIHostingController(rootView: Page(channel: made).environmentObject(s))
        w.makeKeyAndVisible()
        defer { w.rootViewController?.dismiss(animated: false); w.isHidden = true }
        guard waitUntil(8, { self.question(w) != nil }) else { return XCTFail("the question doesn't open") }
        waitUntil(1) { false }
        let happens: [(String, () -> Void)] = [
            ("a ping", { s.pingMs = 31 }), ("a notice", { s.notice = "Something happened" }), ("another ping", { s.pingMs = 48 }),
            ("the notice goes", { s.notice = nil }),
            ("the channel's description", { s.debugLoad(["notifychanneledited cid=2 reasonid=10 invokerid=1 invokername=Robin invokeruid=x channel_description=Hello"]) }),
            ("someone comes", { s.debugLoad(["notifycliententerview cfid=0 ctid=1 reasonid=0 clid=2 client_nickname=Mia client_type=0"]) }),
            ("a message", { s.debugLoad(["notifytextmessage targetmode=2 msg=Hi invokerid=2 invokername=Mia invokeruid=y"]) }),
            ("a channel", { s.debugLoad(["notifychannelcreated cid=3 cpid=0 channel_order=2 channel_name=Other invokerid=2 invokername=Mia invokeruid=y"]) }),
        ]
        for (what, go) in happens {
            go()
            waitUntil(1) { false }
            XCTAssertNotNil(question(w), "the question went away after: \(what)")
            if question(w) == nil { return }
        }
    }
}
