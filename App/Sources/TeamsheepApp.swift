import Combine
import SwiftUI

@main
struct TeamsheepApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var session = Session()
    @State private var outside: AnyCancellable?

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(session)
                .pullsKeyboardDown()
                .onAppear { Session.main = session; if outside == nil { outside = session.followOutside() } }
                .onOpenURL { url in
                    if let link = ServerLink.from(url) { session.openedByLink = true; session.incomingLink = link }
                }
        }
    }
}
