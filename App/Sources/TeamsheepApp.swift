import SwiftUI

@main
struct TeamsheepApp: App {
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(session)
                .onOpenURL { url in
                    if let link = ServerLink.from(url) { session.openedByLink = true; session.incomingLink = link }
                }
        }
    }
}
