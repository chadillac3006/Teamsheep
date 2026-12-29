import SwiftUI

/// The lines of the server info window, from what the server says about itself.
enum ServerInfo {
    static func rows(_ v: [String: String], people: Int, channels: Int, pingMs: Int?, now: Date = Date()) -> [(String, String)] {
        var out = [(String, String)]()
        func number(_ k: String) -> Int? { v["virtualserver_" + k].flatMap { Int($0) } }
        out.append(("Users", number("maxclients").map { "\(people) of \($0)" } ?? "\(people)"))
        out.append(("Channels", "\(channels)"))
        if let up = number("uptime"), up > 0 {
            // It has gone on since the server said so
            let since = v["received_at"].flatMap { Double($0) }.map { max(0, now.timeIntervalSince1970 - $0 / 1000) } ?? 0
            out.append(("Uptime", uptime(up + Int(since))))
        }
        if let made = number("created"), made > 0 {
            let f = DateFormatter()
            f.dateStyle = .medium
            out.append(("Created", f.string(from: Date(timeIntervalSince1970: Double(made)))))
        }
        if let version = v["virtualserver_version"], !version.isEmpty {
            // "6.0.0-beta3 [Build: 1735000000]": the build number says nothing to a person
            let short = version.components(separatedBy: " [").first ?? version
            out.append(("Version", [short, v["virtualserver_platform"] ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")))
        }
        if let ms = pingMs { out.append(("Your ping", "\(ms) ms")) }
        return out
    }

    static func uptime(_ s: Int) -> String {
        let d = s / 86400, h = s % 86400 / 3600, m = s % 3600 / 60
        if d > 0 { return "\(d) d \(h) h" }
        return h > 0 ? "\(h) h \(m) min" : "\(m) min"
    }
}

struct ServerInfoSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("Server info").font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button("Done") { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(session.serverName).font(.ts(22, weight: .bold)).foregroundColor(Ts.bright)
                        ForEach(session.serverInfo, id: \.0) { k, v in
                            HStack(alignment: .top) {
                                Text(k).font(.ts(14)).foregroundColor(Ts.muted).frame(width: Ts.size(100), alignment: .leading)
                                Text(v).font(.ts(14, weight: .semibold)).foregroundColor(Ts.title)
                                Spacer()
                            }
                        }
                        if !session.welcomeMessage.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("WELCOME MESSAGE").font(.ts(11, weight: .bold)).foregroundColor(Ts.muted)
                                Text(session.welcomeMessage).font(.ts(14)).foregroundColor(Ts.text)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .tsCard(Ts.popField, radius: 12, border: Ts.popEdge)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .tsScheme()
    }
}
