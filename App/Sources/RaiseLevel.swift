import SwiftUI
import TSProto

/// On the connect screen after a server refused our identity's security level: raises it (work for the phone's processor,
/// which can be stopped) and connects again.
struct RaiseLevelCard: View {
    @EnvironmentObject var session: Session
    let needed: Int
    @State private var level = 0
    @State private var working = false
    @State private var stop = Stop()
    private final class Stop { var on = false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Security level %1$@ needed", "\(needed)")).font(.ts(16, weight: .bold)).foregroundColor(Ts.title)
            Text(tr("This server needs it. Yours is %1$@.", "\(level)")).font(.ts(14)).foregroundColor(Ts.text)
            Text(tr("Keep the app open. Each level takes about twice as long as the one before.")).font(.ts(13)).foregroundColor(Ts.muted)
            HStack(spacing: 16) {
                if working {
                    ProgressView().tint(Ts.text)
                    Button(tr("Stop")) { stop.on = true }.foregroundColor(Ts.redText)
                } else {
                    Button(action: raise) {
                        Text(tr("Raise level")).font(.ts(16, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 18).padding(.vertical, 10).background(RoundedRectangle(cornerRadius: 10).fill(Ts.accentFill))
                    }
                    .buttonStyle(.plain)
                    Button(tr("Cancel")) { session.neededLevel = nil }.foregroundColor(Ts.muted)
                }
                Spacer()
            }
            .font(.ts(15, weight: .bold))
        }
        .padding(16).tsCard(Ts.panel, radius: 16, border: Ts.accent.opacity(0.5))
        .onAppear { level = IdentityBook.shared.identity(session.levelIdentity)?.securityLevel ?? 0 }
        .onDisappear { stop.on = true }
    }

    private func raise() {
        let book = IdentityBook.shared, id = session.levelIdentity, flag = stop
        guard let mine = book.identity(id) else { return }
        working = true; flag.on = false
        DispatchQueue.global(qos: .userInitiated).async {
            let better = mine.improvedTo(needed, cancelled: { flag.on }, threads: max(1, ProcessInfo.processInfo.activeProcessorCount - 1),
                                         progress: { l in DispatchQueue.main.async { level = l } })
            book.replace(id, with: better)      // what was reached stays, also after Stop
            DispatchQueue.main.async {
                working = false
                level = better.securityLevel
                if level >= needed, !flag.on { session.connectAgain() }
            }
        }
    }
}
