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
            Ts.page.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("Identities").font(.system(size: 20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button("Done") { stop.on = true; presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("An identity is who servers know you as: their groups and permissions belong to it. The one marked is used to connect; changing it takes effect the next time you connect.")
                            .font(.system(size: 13)).foregroundColor(Ts.muted)
                        ForEach(entries) { e in row(e) }
                        if !note.isEmpty { Text(note).font(.system(size: 13)).foregroundColor(Ts.amber) }
                        Rectangle().fill(Ts.separator).frame(height: 1)
                        Text("NEW IDENTITY").font(.system(size: 11, weight: .bold)).foregroundColor(Ts.muted)
                        field("Name", $newName)
                        button("Make a new identity", busy: working == "new") { make() }
                        Text("A new one starts at security level 8, which takes a moment.").font(.system(size: 12)).foregroundColor(Ts.muted)
                        Text("IMPORT").font(.system(size: 11, weight: .bold)).foregroundColor(Ts.muted).padding(.top, 8)
                        field("Paste an exported identity", $importText)
                        button("Import it", busy: false) { doImport() }
                    }
                    .padding(16)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: loadLevels)
        .onDisappear { stop.on = true }
    }

    private func row(_ e: IdentityEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(action: { book.activeId = e.id; active = e.id }) {
                    Image(systemName: active == e.id ? "largecircle.fill.circle" : "circle").font(.system(size: 24)).foregroundColor(active == e.id ? Ts.accent : Ts.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Use \(e.name)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(.system(size: 17, weight: .bold)).foregroundColor(Ts.title)
                    Text(levels[e.id].map { "Security level \($0)" } ?? "…").font(.system(size: 13)).foregroundColor(Ts.muted)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                small(raising == e.id ? "Stop raising" : "Raise level") { raising == e.id ? (stop.on = true) : raise(e) }
                small(copied == e.id ? "Copied" : "Copy") { copy(e) }
                if e.id != active && entries.count > 1 { small("Delete") { delete(e) } }
            }
        }
        .padding(12).tsCard(Color.white.opacity(0.04), radius: 12, border: Color.white.opacity(0.1))
    }

    private func small(_ t: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(t).font(.system(size: 13, weight: .bold)).foregroundColor(Ts.text)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Ts.button))
        }
        .buttonStyle(.plain)
    }

    private func button(_ t: String, busy: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack { if busy { ProgressView().tint(.white) }; Text(busy ? "Working…" : t).font(.system(size: 16, weight: .bold)).foregroundColor(.white) }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Ts.accent))
        }
        .disabled(busy)
    }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        TextField("", text: text)
            .foregroundColor(.white).autocapitalization(.none).disableAutocorrection(true)
            .placeholder(when: text.wrappedValue.isEmpty) { Text(hint).foregroundColor(Ts.placeholder) }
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
        raising = e.id; stop.on = false; note = "Raising the level of \(e.name)… keep the app open."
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
                note = "\(e.name) is at security level \(better.securityLevel)."
            }
        }
    }
}
