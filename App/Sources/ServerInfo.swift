import SwiftUI
import TSProto

/// The lines of the server info window, from what the server says about itself.
enum ServerInfo {
    static func rows(_ v: [String: String], people: Int, channels: Int, pingMs: Int?, now: Date = Date()) -> [(String, String)] {
        var out = [(String, String)]()
        func number(_ k: String) -> Int? { v["virtualserver_" + k].flatMap { Int($0) } }
        out.append(("Users", number("maxclients").map { "\(people) / \($0)" } ?? "\(people)"))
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
        if let ms = pingMs { out.append(("Ping", "\(ms) ms")) }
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
                    Text(tr("Server info")).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button(tr("Done")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(session.serverName).font(.ts(22, weight: .bold)).foregroundColor(Ts.bright)
                        if let banner = session.serverBanner { BannerView(banner: banner) }
                        if let site = session.serverSite {
                            Link(destination: site.url) {
                                HStack { Image(systemName: "globe"); Text(site.name).lineLimit(1); Spacer(); Image(systemName: "arrow.up.right.square").foregroundColor(Ts.muted) }
                                    .font(.ts(15, weight: .semibold)).foregroundColor(Ts.accent)
                                    .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                            }
                        }
                        ForEach(session.serverInfo, id: \.0) { k, v in
                            HStack(alignment: .top) {
                                Text(tr(k)).font(.ts(14)).foregroundColor(Ts.muted).frame(width: Ts.size(100), alignment: .leading)
                                Text(v).font(.ts(14, weight: .semibold)).foregroundColor(Ts.title)
                                Spacer()
                            }
                        }
                        if !session.welcomeMessage.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(Tr.upper("Welcome message")).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted)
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

/// The server's banner: a web address, or a picture among the server's own files. Only over https.
struct ServerBanner: Equatable {
    enum Source: Equatable { case web(URL), file(Pictures.ChannelPicture) }
    let source: Source
    let link: URL?

    static func from(_ v: [String: String]) -> ServerBanner? {
        func secure(_ key: String) -> URL? {
            let t = (v[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return t.lowercased().hasPrefix("https://") ? URL(string: t) : nil
        }
        let link = secure("virtualserver_hostbanner_url")
        if let web = secure("virtualserver_hostbanner_gfx_url") { return ServerBanner(source: .web(web), link: link) }
        let own = (v["virtualserver_hostbanner_gfx_url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if own.lowercased().hasPrefix("ts3image://"), let p = Pictures.channelPictures("[img]\(own)[/img]").pictures.first { return ServerBanner(source: .file(p), link: link) }
        return nil
    }
}

struct BannerView: View {
    let banner: ServerBanner

    var body: some View {
        picture.frame(maxWidth: .infinity).frame(maxHeight: 200).clipShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture { if let l = banner.link { UIApplication.shared.open(l) } }
            .accessibilityLabel(tr("The server's banner"))
    }

    @ViewBuilder private var picture: some View {
        switch banner.source {
        case .web(let url): AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { EmptyView() }
        case .file(let p): ServerImage(file: .picture(p), fit: true).frame(height: 120)
        }
    }
}
