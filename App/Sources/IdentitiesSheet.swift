import SwiftUI
import TSProto

/// Settings › Advanced › Identities: the identities on this phone, which one connects, and each one's security level.
struct IdentitiesSheet: View {
    @Environment(\.presentationMode) private var presentation
    private let book = IdentityBook.shared
    @State private var entries = IdentityBook.shared.entries
    @State private var active = IdentityBook.shared.activeId
    @State private var levels = [String: Int]()
    @State private var working: String?           // an identity being made or raised
    @State private var raising: String?
    @State private var note = ""
    @State private var newName = ""
    @State private var importText = ""
    @State private var importing = false
    @State private var copied: String?
    private final class Flag { var on = false }
    @State private var stop = Flag()

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(tr("Identities")).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button(tr("Done")) { stop.on = true; presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(tr("Who you are to servers: each identity has its own groups and permissions there. The starred one is used unless a favourite or the connect screen picks another. Keep a copy of each with Export."))
                            .font(.ts(13)).foregroundColor(Ts.muted)
                        ForEach(entries) { e in row(e) }
                        if !note.isEmpty { Text(Tr.said(note)).font(.ts(13)).foregroundColor(Ts.amber) }
                        Rectangle().fill(Ts.separator).frame(height: 1)
                        Text(tr("New identity")).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted)
                        field("Name", $newName)
                        button("Make new", busy: working == "new") { make() }
                        Text(tr("A new identity is someone new to every server, with no groups or permissions there yet. To use one from a TeamSpeak app, import it.")).font(.ts(12)).foregroundColor(Ts.muted)
                        Text(tr("Import")).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted).padding(.top, 8)
                        field("Paste an exported identity", $importText)
                        button("Import", busy: false) { doImport() }
                    }
                    .padding(16)
                }
            }
        }
        .tsScheme()
        .onAppear(perform: loadLevels)
        .onDisappear { stop.on = true }
    }

    private func row(_ e: IdentityEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(action: { book.activeId = e.id; active = e.id }) {
                    Image(systemName: active == e.id ? "star.fill" : "star").font(.ts(24)).foregroundColor(active == e.id ? Ts.accent : Ts.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Make default") + ": " + e.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(.ts(17, weight: .bold)).foregroundColor(Ts.title)
                    Text(levels[e.id].map { tr("Level %1$@", "\($0)") } ?? "…").font(.ts(13)).foregroundColor(Ts.muted)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                small(raising == e.id ? "Stop" : "Raise level") { raising == e.id ? (stop.on = true) : raise(e) }
                small(copied == e.id ? "Copied" : "Export") { copy(e) }
                if e.id != active && entries.count > 1 { small("Delete") { delete(e) } }
            }
        }
        .padding(12).tsCard(Ts.popField, radius: 12, border: Ts.popEdge)
    }

    private func small(_ t: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(tr(t)).font(.ts(13, weight: .bold)).foregroundColor(Ts.text)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Ts.button))
        }
        .buttonStyle(.plain)
    }

    private func button(_ t: String, busy: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack { if busy { ProgressView().tint(.white) }; Text(tr(busy ? "Working…" : t)).font(.ts(16, weight: .bold)).foregroundColor(.white) }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Ts.accent))
        }
        .disabled(busy)
    }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        TextField("", text: text)
            .foregroundColor(Ts.typed).autocapitalization(.none).disableAutocorrection(true)
            .placeholder(when: text.wrappedValue.isEmpty) { Text(tr(hint)).foregroundColor(Ts.placeholder) }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
    }

    private func loadLevels() {
        DispatchQueue.global(qos: .userInitiated).async {
            var out = [String: Int]()
            for e in book.entries { if let i = book.identity(e.id) { out[e.id] = i.securityLevel } }
            DispatchQueue.main.async { levels = out }
        }
    }

    private func make() {
        working = "new"; note = ""
        let name = newName
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try book.add(name: name) }
            DispatchQueue.main.async {
                working = nil
                switch result {
                case .success: newName = ""; entries = book.entries; loadLevels()
                case .failure(let e): note = "Couldn't make an identity: \(e)"
                }
            }
        }
    }

    private func doImport() {
        do {
            _ = try book.importText(name: "Imported identity", text: importText)
            importText = ""; note = ""; entries = book.entries; loadLevels()
        } catch { note = "That isn't a TeamSpeak identity." }
    }

    private func copy(_ e: IdentityEntry) {
        guard let t = book.exportText(e.id) else { return }
        UIPasteboard.general.string = t
        copied = e.id
        note = "Copied. Anyone with this text can be you on every server: keep it private."
    }

    private func delete(_ e: IdentityEntry) {
        if book.delete(e.id) { entries = book.entries; levels[e.id] = nil } else { note = "The identity in use can't be deleted." }
    }

    /// Looks for a level two higher than now (each level doubles the time): CPU work on the phone, stoppable.
    private func raise(_ e: IdentityEntry) {
        guard let id = book.identity(e.id) else { return }
        raising = e.id; stop.on = false; note = "Keep the app open. Each level takes about twice as long as the one before."
        let target = id.securityLevel + 2
        let flag = stop
        DispatchQueue.global(qos: .userInitiated).async {
            let better = id.improvedTo(target, cancelled: { flag.on }, threads: max(1, ProcessInfo.processInfo.activeProcessorCount - 1), progress: { l in
                DispatchQueue.main.async { levels[e.id] = l }
            })
            book.replace(e.id, with: better)
            DispatchQueue.main.async {
                raising = nil
                levels[e.id] = better.securityLevel
                note = "Done: your security level is \(better.securityLevel)."
            }
        }
    }
}
