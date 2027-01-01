import SwiftUI

/// What changed in this version: its part of CHANGELOG.md, which the build puts in the app. In English, as the changelog is.
enum WhatsNew {
    /// A heading, a change, or a line of plain text.
    enum Line: Equatable { case heading(String), change(String), text(String) }

    /// The section of version [tag] ("v0.3.0-test57"); empty for a version the changelog doesn't have.
    static func lines(of tag: String, in changelog: String) -> [Line] {
        guard !tag.isEmpty else { return [] }
        var inside = false, out = [Line]()
        for raw in changelog.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") { if inside { break }; inside = line.dropFirst(3).trimmingCharacters(in: .whitespaces) == tag; continue }
            guard inside, !line.isEmpty else { continue }
            if line.hasPrefix("- ") { out.append(.change(plain(String(line.dropFirst(2))))) }
            else if line.count < 60, !line.hasSuffix(".") { out.append(.heading(plain(line))) }
            else { out.append(.text(plain(line))) }
        }
        return out
    }

    /// Links as their text, and no marks.
    private static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
    }

    static var installed: [Line] { lines(of: UpdateCheck.ownTag, in: file("CHANGELOG", "md")) }
    static func file(_ name: String, _ ending: String?) -> String {
        Bundle.main.url(forResource: name, withExtension: ending).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}

/// Settings › General › About: which Teamsheep this is, what changed in it, its licence and where its source is.
struct AboutSection: View {
    @State private var news = false
    @State private var licence = false
    static let page = "https://github.com/chadillac3006/Teamsheep"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Teamsheep \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")), \(UpdateCheck.ownTag)")
                .font(.ts(14)).foregroundColor(Ts.text)
            Text(tr("Includes RNNoise by Xiph.Org (BSD licence) for the AI noise removal."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            Text(tr("A TeamSpeak 6 client for iPhone, based on PocketTS by KorppuJauho. Free software, GPL-3.0."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            HStack(spacing: 8) {
                if !WhatsNew.installed.isEmpty { pill("What's new") { news = true } }
                pill("License") { licence = true }
                pill("Source code") { if let u = URL(string: Self.page) { UIApplication.shared.open(u) } }
            }
            .padding(.top, 4)
        }
        .sheet(isPresented: $news) {
            LongTextSheet(title: "What's new", under: "Teamsheep " + UpdateCheck.ownTag, link: ("Full changelog", Self.page + "/blob/main/CHANGELOG.md")) {
                CheckNowButton()
                WhatsNewList()
            }
        }
        .sheet(isPresented: $licence) {
            LongTextSheet(title: "License", under: "GPL-3.0", link: nil) {
                Text(WhatsNew.file("LICENSE", nil)).font(.ts(11, design: .monospaced)).foregroundColor(Ts.text)
            }
        }
    }

    private func pill(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(tr(title)).font(.ts(14, weight: .semibold)).foregroundColor(Ts.bright).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
        }
        .buttonStyle(.plain)
    }
}

/// Asks GitHub for a newer version now. One that is out is told in the window (UpdateWindow), anything else under the button.
struct CheckNowButton: View {
    @ObservedObject var updates = UpdateCheck.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { updates.checkNow() }) {
                Text(updates.asked == .now ? tr("Checking…") : tr("Check for updates now"))
                    .font(.ts(15, weight: .semibold)).foregroundColor(updates.asked == .now ? Ts.muted : Ts.bright).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 12).padding(.vertical, 12).frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
            }
            .buttonStyle(.plain).disabled(updates.asked == .now)
            if updates.asked == .newest { Text(tr("You have the newest version.")).font(.ts(13)).foregroundColor(Ts.muted) }
            if updates.asked == .failed { Text(tr("GitHub didn't answer. Try again later.")).font(.ts(13)).foregroundColor(Ts.muted) }
        }
        .onAppear { updates.forgetAsked() }
    }
}

struct WhatsNewList: View {
    var body: some View {
        ForEach(Array(WhatsNew.installed.enumerated()), id: \.offset) { _, line in
            switch line {
            case .heading(let s): Text(s).font(.ts(16, weight: .bold)).foregroundColor(Ts.title).padding(.top, 6)
            case .text(let s): Text(s).font(.ts(14)).foregroundColor(Ts.muted)
            case .change(let s):
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(Ts.accent).frame(width: 5, height: 5).padding(.top, 7)
                    Text(s).font(.ts(14)).foregroundColor(Ts.text)
                }
            }
        }
    }
}

/// Something to read, with a button to close it.
struct LongTextSheet<Content: View>: View {
    let title: String
    let under: String
    let link: (name: String, address: String)?
    @ViewBuilder let content: Content
    @Environment(\.presentationMode) private var presentation

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr(title)).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                        Text(under).font(.ts(13)).foregroundColor(Ts.muted)
                    }
                    Spacer()
                    Button(tr("Done")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        content
                        if let link = link, let u = URL(string: link.address) {
                            Button(tr(link.name)) { UIApplication.shared.open(u) }.font(.ts(15, weight: .semibold)).foregroundColor(Ts.accent).padding(.top, 8)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
            }
        }
        .tsScheme()
    }
}
