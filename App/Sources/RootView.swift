import SwiftUI
import ReplayKit
import WebRTC
import TSProto

struct RootView: View {
    @EnvironmentObject var session: Session

    var body: some View {
        ZStack {
            Backdrop(look: session.look)
            if session.phase == .connected || session.reconnecting > 0 { ServerView(streams: session.streams) } else { ConnectView() }
        }
        .tsScheme()
        // The phone's own dark mode can have changed (Control Center makes the app inactive for a moment)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in session.readPhoneTheme(); session.readChat(); session.cameBack() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            session.saveHistory()
            session.streams.ringLight = false   // the phone's own brightness comes back before another app shows
        }
        .onAppear { session.startUp() }
    }
}

// MARK: Connect

struct ConnectView: View {
    @EnvironmentObject var session: Session
    @ObservedObject var updates = UpdateCheck.shared
    @AppStorage("address") private var address = ""
    @AppStorage("nickname") private var nickname = ""
    @State private var password = ""
    @State private var remember = true
    @State private var recents = RecentServers.load()
    @State private var settings = false
    @State private var favouritesOpen = true
    @State private var editing = false
    @State private var editFavourite: RecentServer?
    @State private var tab = 0
    @State private var link: JoinLink?
    @State private var linkNote = ""
    @State private var useKey = false

    var body: some View {
        content
            .onAppear(perform: takeLink)
            // Told just before the link is there, so it is taken a moment later
            .onReceive(session.$incomingLink) { l in if l != nil { DispatchQueue.main.async { takeLink() } } }
            .sheet(item: $editFavourite, onDismiss: { recents = RecentServers.load() }) { r in FavouriteSheet(server: r) }
    }

    /// A TeamSpeak link fills in the form (the person taps Connect). An invite's server is looked up first.
    private func takeLink() {
        guard let l = session.incomingLink else { return }
        session.incomingLink = nil
        tab = 0
        useKey = false
        if l.invite.isEmpty { fill(l); return }
        linkNote = "Looking up the invite…"
        DispatchQueue.global(qos: .userInitiated).async {
            let answer = Result { try Invites.resolve(l) }
            DispatchQueue.main.async {
                switch answer {
                case .success(let found?): fill(found)
                case .success(.none): linkNote = "This invite has expired or doesn't exist. Ask for a new one, or for the server's address."
                case .failure: linkNote = "Couldn't look up the invite. Check the connection and try again."
                }
            }
        }
    }

    private func fill(_ l: JoinLink) {
        link = l
        address = l.address
        if !l.nickname.isEmpty { nickname = l.nickname }
        password = l.password.isEmpty ? RecentServers.password(for: l.address) : l.password
        var said = l.serverName.isEmpty ? tr("From a TeamSpeak link") : l.serverName + " · " + tr("From a TeamSpeak invite")
        let room = l.channelName.isEmpty ? (l.channel.hasPrefix("/") ? "" : l.channel) : l.channelName
        if !room.isEmpty { said += " · " + tr("Joins %1$@", room) }
        linkNote = said
        DebugLog.shared.add("Opened a link to \(LogPrivacy.server(l.address))")
    }

    @ViewBuilder private var linkCard: some View {
        if !linkNote.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Image(systemName: "link").foregroundColor(Ts.accent)
                    Text(tr(linkNote)).font(.ts(14)).foregroundColor(Ts.text)
                    Spacer(minLength: 0)
                    Button(action: { linkNote = ""; link = nil }) { Image(systemName: "xmark").foregroundColor(Ts.muted) }.accessibilityLabel(tr("Dismiss"))
                }
                if let l = link, !l.token.isEmpty {
                    Toggle(isOn: $useKey) { Text(tr("Use the privilege key in the link")).font(.ts(15, weight: .semibold)).foregroundColor(Ts.title) }.tint(Ts.accent)
                    Text(tr("It gives you rights on this server, such as admin. Use it only if you trust who sent the link.")).font(.ts(12)).foregroundColor(Ts.muted)
                }
            }
            .padding(14).tsCard(Ts.panel, radius: 14, border: Ts.accent.opacity(0.5))
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            AppHeader { HeaderButton(icon: "gearshape.fill", label: "Settings") { settings = true } }
            ScrollView {
                VStack(spacing: 14) {
                    if let new = updates.available { updateCard(new) }
                    linkCard
                    if !recents.isEmpty { favourites }
                    VStack(spacing: 0) {
                        HStack(spacing: 4) {
                            tabButton("Connect", 0)
                            tabButton("Community", 1)
                        }
                        .padding(5).background(Ts.header)
                        if tab == 1 { community } else {
                        VStack(spacing: 16) {
                            field("Nickname", text: $nickname)
                            field("Server address or nickname", text: $address, url: true)
                            field("Server password", text: $password, secure: true)
                            Button(action: { remember.toggle() }) {
                                HStack(spacing: 14) {
                                    Image(systemName: remember ? "checkmark.square.fill" : "square")
                                        .font(.ts(26)).foregroundColor(remember ? Ts.accent : Ts.muted)
                                    Text(tr("Remember the password")).font(.ts(18, weight: .bold)).foregroundColor(Ts.text)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                            Button(action: connect) {
                                HStack {
                                    Text(tr(session.phase == .connecting ? session.status : "Connect")).font(.ts(18, weight: .bold))
                                    if session.phase == .connecting { ProgressView().tint(.white) }
                                }
                                .foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 16)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Ts.accentFill).opacity(canConnect ? 1 : 0.4))
                            }
                            .buttonStyle(.plain)
                            .disabled(!canConnect)
                            if session.phase == .connecting {
                                Button(tr("Cancel")) { session.disconnect() }.foregroundColor(Ts.muted)
                            }
                        }
                        .padding(16).background(Ts.panel)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Ts.buttonBorder, lineWidth: 1))

                    if let level = session.neededLevel { RaiseLevelCard(needed: level) }
                    if let error = session.error {
                        Text(Tr.said(error)).font(.ts(14)).foregroundColor(Ts.errorText)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.errorBg))
                    }
                }
                .padding(15)
            }
        }
        .id(session.look)   // colours and sizes changed: everything is drawn again (what was typed stays)
        .sheet(isPresented: $settings) { SettingsView().environmentObject(session) }
        .onAppear {
            recents = RecentServers.load()
            if password.isEmpty, !address.isEmpty { password = RecentServers.password(for: address) }
        }
    }

    private func updateCard(_ new: UpdateCheck.Release) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Teamsheep %1$@ is out", new.tag)).font(.ts(16, weight: .bold)).foregroundColor(Ts.title)
            Text(tr("A newer version than this one (%1$@) is on GitHub.", UpdateCheck.ownTag) + " " + tr("Install it over this one: your settings, favourites and identities stay."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            HStack(spacing: 20) {
                Button(tr("Download")) { if let url = URL(string: new.page) { UIApplication.shared.open(url) } }.foregroundColor(Ts.accent)
                Button(tr("Not now")) { updates.dismiss() }.foregroundColor(Ts.muted)
                Spacer()
            }
            .font(.ts(15, weight: .bold))
        }
        .padding(16).tsCard(Ts.panel, radius: 16, border: Ts.accent.opacity(0.5))
    }

    private func tabButton(_ title: String, _ index: Int) -> some View {
        Button(action: { tab = index }) {
            Text(tr(title)).font(.ts(16, weight: .bold)).foregroundColor(tab == index ? Ts.bright : Ts.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 8).fill(tab == index ? Ts.selected : Color.clear))
        }
        .buttonStyle(.plain)
    }

    /// TeamSpeak's public servers: a tap joins (with the nickname typed on the Connect tab).
    private var community: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr(nickname.trimmingCharacters(in: .whitespaces).isEmpty
                    ? "Public servers run by TeamSpeak. Type a nickname above to join one."
                    : "Public servers run by TeamSpeak. Tap one to join."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            ForEach(CommunityServers.list) { server in
                Button(action: { join(server) }) {
                    HStack {
                        Image(systemName: "globe").foregroundColor(Ts.accent)
                        Text(server.name).font(.ts(17, weight: .bold)).foregroundColor(Ts.bright)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(Ts.muted)
                    }
                    .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                }
                .buttonStyle(.plain)
                .disabled(session.phase == .connecting)
            }
            if session.phase == .connecting {
                HStack { ProgressView().tint(.white); Text(tr(session.status)).font(.ts(14)).foregroundColor(Ts.muted); Spacer(); Button(tr("Cancel")) { session.disconnect() }.foregroundColor(Ts.muted) }
            }
        }
        .padding(16).background(Ts.panel)
    }

    private func join(_ server: CommunityServers.Server) {
        address = server.address
        password = ""
        if nickname.trimmingCharacters(in: .whitespaces).isEmpty { tab = 0; return }   // the nickname is asked for first
        session.connect(address: address, nickname: nickname, password: "")
    }

    private var favourites: some View {
        VStack(spacing: 0) {
            Button(action: { withAnimation { favouritesOpen.toggle() } }) {
                HStack {
                    Text(tr("Favourites")).font(.ts(18, weight: .bold)).foregroundColor(Ts.bright)
                    Spacer()
                    Image(systemName: favouritesOpen ? "chevron.up" : "chevron.down").foregroundColor(Ts.muted)
                }
                .padding(16).background(Ts.header)
            }
            .buttonStyle(.plain)
            if favouritesOpen {
                VStack(spacing: 10) {
                    ForEach(RecentServers.grouped(recents), id: \.folder) { group in
                        if !group.folder.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "folder.fill").foregroundColor(Ts.accent)
                                Text(group.folder).font(.ts(14, weight: .bold)).foregroundColor(Ts.muted)
                                Spacer()
                            }
                            .padding(.top, 4)
                        }
                        ForEach(group.servers) { r in
                            HStack(spacing: 10) {
                                Button(action: { pick(r) }) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(r.title).font(.ts(18, weight: .bold)).foregroundColor(Ts.bright).lineLimit(1)
                                            if r.auto { Image(systemName: "bolt.fill").font(.ts(12)).foregroundColor(Ts.amber).accessibilityLabel(tr("Connects when the app opens")) }
                                        }
                                        if !r.name.isEmpty { Text(r.address).font(.ts(12)).foregroundColor(Ts.muted).lineLimit(1) }
                                        if !r.channel.isEmpty {
                                            Text(tr("Joins %1$@", r.channel)).font(.ts(12)).foregroundColor(Ts.muted)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                                }
                                .buttonStyle(.plain)
                                if editing {
                                    Button(action: { editFavourite = r }) {
                                        Image(systemName: "pencil").foregroundColor(Ts.text).frame(width: 48, height: 48)
                                            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                                    }
                                    .accessibilityLabel(tr("Edit") + ": " + r.address)
                                    Button(action: { RecentServers.forget(r.address); recents = RecentServers.load(); if recents.isEmpty { editing = false } }) {
                                        Image(systemName: "trash").foregroundColor(Ts.red).frame(width: 48, height: 48)
                                            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                                    }
                                    .accessibilityLabel(tr("Delete") + ": " + r.address)
                                }
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        Button(action: { editing.toggle() }) {
                            Image(systemName: editing ? "checkmark" : "pencil").foregroundColor(Ts.muted).frame(width: 48, height: 40)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                        }
                        .accessibilityLabel(tr("Edit favourite"))
                    }
                }
                .padding(16).background(Ts.panel)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Ts.buttonBorder, lineWidth: 1))
    }

    private var canConnect: Bool { session.phase != .connecting && !address.trimmingCharacters(in: .whitespaces).isEmpty }

    private func pick(_ r: RecentServer) {
        address = r.address; nickname = r.nickname; password = RecentServers.password(for: r.address)
    }


    private func connect() {
        // The keyboard's suggestions and pasting leave a space behind
        address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        // A link pasted into the address field is read first
        if JoinLink.isLink(address), address.contains("?") || !address.lowercased().hasPrefix("ts3server://") {
            guard let l = JoinLink.parse(address) else { linkNote = "That link doesn't name a server."; return }
            session.incomingLink = l
            return
        }
        RecentServers.setPassword(remember ? password : nil, for: address)
        session.connect(address: address, nickname: nickname, password: password, link: link, useKey: useKey)
        link = nil; linkNote = ""; useKey = false   // it was for this one time
    }

    @ViewBuilder private func field(_ label: String, text: Binding<String>, secure: Bool = false, url: Bool = false) -> some View {
        Group {
            if secure {
                SecureField("", text: text)
            } else {
                TextField("", text: text)
                    .textInputAutocapitalization(.never).disableAutocorrection(true)
                    .keyboardType(url ? .URL : .default)
            }
        }
        .font(.ts(20, weight: .bold))
        .foregroundColor(Ts.typed)
        .padding(.horizontal, 16).padding(.vertical, 20)
        .background(RoundedRectangle(cornerRadius: 14).fill(Ts.header))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Ts.buttonBorder, lineWidth: 1))
        .overlay(
            Text(tr(label)).font(.ts(14, weight: .semibold)).foregroundColor(Ts.muted)
                .padding(.horizontal, 6).background(Ts.panel)
                .offset(x: 12, y: -10),
            alignment: .topLeading)
    }
}

extension View {
    func placeholder<P: View>(when show: Bool, @ViewBuilder _ placeholder: () -> P) -> some View {
        ZStack(alignment: .leading) {
            if show { placeholder().allowsHitTesting(false) }
            self
        }
    }
}

// MARK: Server

struct ServerView: View {
    @EnvironmentObject var session: Session
    @ObservedObject var streams: StreamEngine   // a stream's box comes and goes with it
    @State private var fullStream = false
    @State private var smallStream = false
    private var boxed: Bool { streams.watching != 0 && !smallStream }
    @State private var askLeave = false
    @State private var moving: ServerModel.Channel?
    @State private var serverInfo = false
    @State private var chat = false
    @State private var message = ""
    @State private var settings = false
    @State private var person: ServerModel.Client?
    @State private var askPassword: ServerModel.Channel?
    @State private var editing: EditTarget?
    @State private var files = false
    @State private var info: ServerModel.Channel?
    @State private var searching = false
    @State private var query = ""
    @State private var drafts = Drafts()
    @State private var lastChat: String?

    /// Compact: the phone is held sideways, so height is what there is little of.
    @Environment(\.verticalSizeClass) private var tall

    private var header: some View {
        AppHeader(instead: session.settings.buttons.inHeader ? AnyView(ControlsBar(streams: streams, shape: .header)) : nil) {
            HeaderButton(icon: "rectangle.portrait.and.arrow.right", label: "Disconnect", tint: Ts.red) { session.disconnect() }
            HeaderButton(icon: "folder.fill", label: "Files") { files = true }
            Menu {
                ForEach(RecentServers.load()) { r in
                    Button(r.title) { session.switchTo(r) }
                }
            } label: {
                Image(systemName: "star.fill").font(.ts(18)).foregroundColor(Ts.text).frame(width: 40, height: 40)
            }
            .accessibilityLabel(tr("Servers"))
            HeaderButton(icon: "gearshape.fill", label: "Settings") { settings = true }
        }
    }

    private var viewSwitch: some View { ViewSwitch(chat: $chat, unread: session.unread.values.contains { $0 > 0 }) }

    @ViewBuilder private var pane: some View { if chat { ChatPane(message: $message) } else { channelPanel } }

    private var watchCard: some View {
        WatchCard(streams: streams, title: session.name(of: streams.watching), onFullScreen: { fullStream = true }, onSmall: { smallStream = true }, drawing: !fullStream)
    }

    private var upright: some View {
        let place = session.settings.buttons
        return VStack(spacing: 12) {
            if boxed { watchCard }
            if place == .underHeader { ControlsBar(streams: streams) }
            if place == .underHeader || place == .header { ControlsNotes(streams: streams); viewSwitch }
            pane
            if place == .bottom || place == .allBottom { viewSwitch; ControlsNotes(streams: streams) }
            if place == .bottom { ControlsBar(streams: streams) }
        }
        .padding(15)
    }

    /// Held sideways: the buttons in a column on the left, a stream beside the channels.
    private var sideways: some View {
        HStack(alignment: .top, spacing: 10) {
            if !session.settings.buttons.inHeader { ControlsBar(streams: streams, shape: .column) }
            if boxed { watchCard }
            VStack(spacing: 8) {
                ControlsNotes(streams: streams)
                viewSwitch
                pane
            }
        }
        .padding(10)
    }

    var body: some View {
        VStack(spacing: 0) {
            if session.settings.buttons != .allBottom { header }
            banners
            if tall == .compact { sideways } else { upright }
            if session.settings.buttons == .allBottom { header }
        }
        .id(session.look)
        .overlay { if streams.watching != 0, smallStream { SmallWatch(streams: streams) { smallStream = false } } }
        .overlay { if streams.ringLight { RingLight() } }
        .fullScreenCover(isPresented: Binding(get: { fullStream && streams.watching != 0 }, set: { fullStream = $0 })) {
            WatchView(streams: streams, onSmaller: { fullStream = false }).environmentObject(session)
        }
        .onChange(of: streams.watching) { id in if id == 0 { fullStream = false; smallStream = false } }
        .onReceive(session.$incomingLink) { l in if l != nil { askLeave = true } }
        .background(Color.clear.alert(isPresented: $askLeave) {
            Alert(title: Text(tr("Open the TeamSpeak link?")), message: Text(tr("You'll leave %1$@ first.", session.serverName.isEmpty ? "Teamsheep" : session.serverName)),
                  primaryButton: .default(Text(tr("Leave and open"))) { session.disconnect() },   // the connect screen takes the link
                  secondaryButton: .cancel { session.incomingLink = nil })
        })
        .sheet(isPresented: $settings) { SettingsView().environmentObject(session) }
        .sheet(isPresented: $files) { FileBrowserView().environmentObject(session) }
        .sheet(isPresented: $serverInfo) { ServerInfoSheet().environmentObject(session) }
        .sheet(item: $info) { ch in ChannelInfoSheet(channelId: ch.id).environmentObject(session) }
        .sheet(item: $moving) { ch in MoveChannelSheet(channel: ch).environmentObject(session) }
        .sheet(item: $editing) { t in ChannelEditSheet(target: t).environmentObject(session) }
        .sheet(item: $askPassword) { ch in ChannelPasswordSheet(channel: ch).environmentObject(session) }
        .onChange(of: session.conversation) { now in
            // What was typed for one chat waits there while another is open
            message = drafts.switchChat(from: lastChat, to: now, current: message)
            lastChat = now
        }
        .onChange(of: session.phase) { p in if p == .idle { drafts.removeAll(); message = "" } }
        .onChange(of: session.chatWanted) { _ in chat = true }
        .onChange(of: chat) { session.chatOpen = $0 }
        .onAppear { session.chatOpen = chat }
        .onDisappear { session.chatOpen = false }
        .onChange(of: session.retryPassword) { id in
            guard id != 0 else { return }
            session.retryPassword = 0
            if let ch = session.channel(id) { askPassword = ch }
        }
        .sheet(item: $person) { c in PersonSheet(client: c) { person = nil; chat = true }.environmentObject(session) }
    }

    @ViewBuilder private var banners: some View {
        if session.reconnecting > 0 || session.lineDown {
            HStack(spacing: 8) {
                ProgressView().tint(Ts.text)
                if session.reconnecting == 0 { Text(tr("Connection lost.")).font(.ts(13)).foregroundColor(Ts.title) } else {
                Text(session.waitingForOld ? tr("Reconnecting… The server still has your old connection: waiting for it to let go.")
                                           : tr("Connection lost. Reconnecting… (try %1$@)", "\(session.reconnecting)"))
                    .font(.ts(13)).foregroundColor(Ts.title)
                }
                Spacer()
            }
            .padding(10).background(Color.orange.opacity(0.3))
        }
        if let n = session.notice ?? session.voiceNote {
            let good = session.notice.map { Session.goodNews.contains($0) } ?? false
            Text(Tr.said(n)).font(.ts(13)).foregroundColor(good ? Ts.title : Ts.errorText)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(good ? Ts.info : Ts.errorBg)
        }
        if !session.whisperedBy.isEmpty {
            Text(tr("%1$@ is whispering to you", session.whisperedBy.joined(separator: ", ")))
                .font(.ts(13, weight: .semibold)).foregroundColor(Ts.whisper)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Ts.whisper.opacity(0.12))
        }
        ForEach(session.pokes) { poke in
            HStack {
                Image(systemName: "hand.point.right.fill")
                Text(poke.text).font(.ts(13))
                Spacer()
                Button(tr("OK")) { session.pokes.removeAll { $0.id == poke.id } }
            }
            .foregroundColor(Ts.afk).padding(10).background(Ts.afkBg)
        }
    }

    private var channelPanel: some View {
        Panel(header: {
            Button(action: { serverInfo = true }) {
                HStack {
                    if let icon = session.serverIcon { ServerImage(file: icon, fit: true).frame(width: 18, height: 18) }
                    else { Image(systemName: "server.rack").foregroundColor(Ts.accent).font(.ts(16)) }
                    Text(session.serverName.isEmpty ? tr("Server") : session.serverName)
                        .font(.ts(16, weight: .bold)).foregroundColor(Ts.title).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint(tr("Server info"))
            Spacer()
            if let line = LineQuality.text(pingMs: session.pingMs, lossPercent: session.lossPercent) {
                Text(line).font(.ts(11, weight: .semibold)).foregroundColor(LineQuality.color(pingMs: session.pingMs, lossPercent: session.lossPercent)).lineLimit(1)
            }
            Button(action: { searching.toggle(); if !searching { query = "" } }) {
                Image(systemName: searching ? "xmark.circle.fill" : "magnifyingglass").font(.ts(18)).foregroundColor(Ts.text)
            }
            .accessibilityLabel(tr(searching ? "Close search" : "Search"))
            if session.settings.adminTools {
                Button(action: { editing = EditTarget(channel: nil, parent: 0) }) {
                    Image(systemName: "plus.circle.fill").font(.ts(20)).foregroundColor(Ts.accent)
                }
                .accessibilityLabel(tr("New channel"))
            }
        }) {
            if searching {
                TextField(tr("Search people and channels"), text: $query)
                    .font(.ts(16)).foregroundColor(Ts.title)
                    .autocapitalization(.none).disableAutocorrection(true)
                    .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                    .padding(.horizontal, 12).padding(.top, 10)
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    if searching, !query.trimmingCharacters(in: .whitespaces).isEmpty, shownRows.isEmpty {
                        Text(tr("No matches")).font(.ts(13)).foregroundColor(Ts.muted).padding(.top, 20)
                    }
                    ForEach(shownRows, id: \.channel.id) { row in
                        ChannelBox(row: row, here: row.channel.id == session.ownChannelId, onPerson: { person = $0 }, onEdit: { editing = EditTarget(channel: $0, parent: $0.parent) }, onNew: { editing = $0 }, onInfo: { info = $0 }, onMove: { moving = $0 })
                    }
                }
                .padding(12)
            }
            .id(query.trimmingCharacters(in: .whitespaces).isEmpty)       // what was found starts at the top
        }
    }

    private var shownRows: [Row] { ChannelSearch.filter(flatten(session.tree), query: searching ? query : "") }

    struct Row {
        let channel: ServerModel.Channel
        let clients: [ServerModel.Client]
        let depth: Int
    }

    private func flatten(_ nodes: [ServerModel.Node], depth: Int = 0) -> [Row] {
        nodes.flatMap { [Row(channel: $0.channel, clients: $0.clients, depth: depth)] + flatten($0.children, depth: depth + 1) }
    }
}

/// Search over the channel list: channels by name (with everyone in them), people by nickname (with their channel).
enum ChannelSearch {
    static func filter(_ rows: [ServerView.Row], query: String) -> [ServerView.Row] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return rows }
        return rows.compactMap { row in
            if row.channel.name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return row }
            let people = row.clients.filter { $0.nickname.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            return people.isEmpty ? nil : ServerView.Row(channel: row.channel, clients: people, depth: row.depth)
        }
    }
}

extension ServerModel.Client: Identifiable {}
extension ServerModel.Channel: Identifiable {}

struct ChannelBox: View {
    @EnvironmentObject var session: Session
    let row: ServerView.Row
    let here: Bool
    let onPerson: (ServerModel.Client) -> Void
    let onEdit: (ServerModel.Channel) -> Void
    var onNew: (EditTarget) -> Void = { _ in }
    var onInfo: (ServerModel.Channel) -> Void = { _ in }
    var onMove: (ServerModel.Channel) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            title
            ForEach(row.clients.filter { $0.type != 1 }, id: \.id) { c in PersonRow(client: c) { onPerson(c) } }
        }
        .background(Ts.card)
        .overlay(alignment: .leading) { if row.depth > 0 { Rectangle().fill(Ts.hairline).frame(width: 2) } }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(here ? Ts.accent.opacity(0.5) : Ts.subtle, lineWidth: 1))
        .shadow(color: here ? Ts.accent.opacity(0.3) : .clear, radius: 5)
        .padding(.leading, CGFloat(row.depth) * 15)
    }

    @ViewBuilder private var title: some View {
        let ch = row.channel
        Button(action: { session.tapChannel(ch) }) {
            HStack(spacing: 6) {
                if let sp = ch.spacer {
                    spacer(sp)
                } else {
                    if ch.iconId > Pictures.builtinIconMax, let f = ServerFile.icon(ch.iconId) {
                        ServerImage(file: f).frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "music.note").font(.ts(15)).foregroundColor(Ts.accent)
                    }
                    Text(ch.displayName).font(.ts(14, weight: .semibold)).foregroundColor(Ts.title).lineLimit(1)
                    Spacer()
                    if ch.id == session.startChannelId {
                        Image(systemName: "pin.fill").font(.ts(12)).foregroundColor(Ts.accent).accessibilityLabel(tr("You join here when connecting"))
                    }
                    if ch.hasPassword { Image(systemName: "lock.fill").font(.ts(12)).foregroundColor(Ts.muted) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if session.mayJoin(ch) { StartChannelButton(channel: ch) }
            if ch.spacer == nil {
                Button(action: { onInfo(ch) }) { Label(tr("Channel info"), systemImage: "info.circle") }
                Button(action: { session.toggleWhisperChannel(ch) }) {
                    Label(tr(session.whisperChannels.contains(ch.id) ? "Stop whispering to channel" : "Whisper to channel"), systemImage: "ear")
                }
            }
            if session.settings.adminTools {
                Button(action: { onEdit(ch) }) { Label(tr("Edit"), systemImage: "pencil") }
                Button(action: { onMove(ch) }) { Label(tr("Move the channel"), systemImage: "arrow.up.arrow.down") }
                Button(action: { onNew(EditTarget(channel: nil, parent: ch.parent, after: ch.id)) }) { Label(tr("New channel below"), systemImage: "plus.rectangle.on.rectangle") }
                Button(action: { onNew(EditTarget(channel: nil, parent: ch.id)) }) { Label(tr("New sub-channel"), systemImage: "arrow.turn.down.right") }
            }
        }
    }

    @ViewBuilder private func spacer(_ s: ServerModel.Spacer) -> some View {
        if let line = s.line {
            GeometryReader { g in
                Path { p in p.move(to: CGPoint(x: 0, y: g.size.height / 2)); p.addLine(to: CGPoint(x: g.size.width, y: g.size.height / 2)) }
                    .stroke(Ts.spacerLine, style: StrokeStyle(lineWidth: 2, dash: line == .solid ? [] : (line == .dashed ? [8, 6] : [2, 5])))
            }
            .frame(height: 14)
        } else {
            let text = s.repeats ? String(repeating: s.text, count: max(1, 160 / max(1, s.text.count) + 1)) : s.text
            Text(text).font(.ts(14, weight: .bold)).foregroundColor(s.repeats ? Ts.spacerRepeat : Ts.username).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: s.align == .left ? .leading : (s.align == .center ? .center : .trailing))
        }
    }
}

/// The channel to join when connecting to this server: chosen here, or taken back.
struct StartChannelButton: View {
    @EnvironmentObject var session: Session
    let channel: ServerModel.Channel

    var body: some View {
        let on = session.startChannelId == channel.id
        Button(action: { session.setStartChannel(on ? nil : channel) }) {
            Label(tr(on ? "Don't join here when connecting" : "Join here when connecting"), systemImage: on ? "pin.slash" : "pin")
        }
    }
}

struct PersonRow: View {
    @EnvironmentObject var session: Session
    let client: ServerModel.Client
    let onTap: () -> Void

    var body: some View {
        let c = client
        let me = c.id == session.ownId
        Button(action: onTap) {
            HStack(spacing: 8) {
                Rectangle().fill(c.talking ? Ts.talking : Color.clear).frame(width: 2, height: Ts.size(34))
                Spacer().frame(width: 17)
                AvatarView(talking: c.talking, client: c)
                Text(c.nickname).font(.ts(13.5, weight: .medium)).foregroundColor(c.talking ? Ts.talking : Ts.username).lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    if c.outputMuted || !c.outputHardware {
                        Image(systemName: "speaker.slash.fill").font(.ts(12)).foregroundColor(Ts.red)
                    } else if c.inputMuted || !c.inputHardware {
                        Image(systemName: "mic.slash.fill").font(.ts(12)).foregroundColor(Ts.red)
                    } else if !session.canTalk(c) {
                        Image(systemName: "mic.slash").font(.ts(12)).foregroundColor(Ts.amber)
                    }
                    if c.streaming {
                        if !me && c.channel == session.ownChannelId {
                            Text(tr("WATCH")).font(.ts(10, weight: .bold)).foregroundColor(.white)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Ts.watch))
                                .onTapGesture { session.watch(c.id) }
                        }
                        Image(systemName: "video.fill").font(.ts(12)).foregroundColor(Ts.green)
                    }
                    if c.away { TagLabel(text: tr("AFK"), color: Ts.afk, border: Ts.afkBorder) }
                    if me { TagLabel(text: Tr.upper("You"), color: Ts.you, border: Ts.youBorder) }
                    ForEach(session.badgeIds(c), id: \.self) { GroupBadge(id: $0) }
                }
                .padding(.trailing, 8)
            }
            .background(c.talking ? Ts.talking.opacity(0.1) : Ts.row)
            .padding(.vertical, 0.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Chat

extension Pictures.ChannelPicture: Identifiable { public var id: String { "\(cid)|\(path)" } }

/// Notes when the person moves the list themselves, and whether they left it at its end. (iOS says so from iOS 18; before
/// that the newest line always comes into view.)
struct ScrolledByHand: ViewModifier {
    @Binding var following: Bool
    @State private var hand = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, now, about in
                if now == .interacting { hand = true; following = false }
                if now == .idle, hand {
                    hand = false
                    let g = about.geometry
                    following = g.contentOffset.y + g.containerSize.height + 60 >= g.contentSize.height + g.contentInsets.bottom
                }
            }
        } else { content }
    }
}

struct ChatPane: View {
    @EnvironmentObject var session: Session
    @Binding var message: String
    @State private var photos = false
    @State private var camera = false
    @State private var askWhere = false
    @State private var viewing: Pictures.ChannelPicture?

    var body: some View {
        content
            .sheet(isPresented: $photos) { PhotoPicker { session.sendPictures($0, text: message); if !$0.isEmpty { message = "" } } }
            .background(Color.clear.fullScreenCover(isPresented: $camera) {
                PhotoTaker { session.sendPictures([$0], text: message); message = "" }.ignoresSafeArea()
            })
            .fullScreenCover(item: $viewing) { p in
                PictureViewer(file: .picture(p)) { viewing = nil }
            }
    }

    /// Whether the newest line is kept in view: until the person scrolls up to read, and again once they are back at the end.
    @State private var following = true
    @State private var lastScroll = Date.distantPast

    private func toEnd(_ proxy: ScrollViewProxy, animated: Bool = false) {
        guard following else { return }
        func go() { if following, let last = session.chat.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        // Lines that come quickly are jumped to: one movement would cut off the other
        if animated, Date().timeIntervalSince(lastScroll) > 0.6 { withAnimation(.easeOut(duration: 0.2)) { go() } } else { go() }
        lastScroll = Date()
        // Once more when the new lines have their real height, and when a picture has come
        for later in [0.05, 0.35, 1.5] { DispatchQueue.main.asyncAfter(deadline: .now() + later) { go() } }
    }

    /// Not while the camera is shared: only one can have it.
    private var canTakePhoto: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) && !session.streams.cameraOn }

    private var content: some View {
        Panel(header: { tabs }) {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            if session.chat.isEmpty {
                                Text(tr("No messages yet.")).font(.ts(13)).foregroundColor(Ts.muted).padding(.top, 20).frame(maxWidth: .infinity)
                            }
                            ForEach(session.chat, id: \.id) { e in line(e).id(e.id) }
                        }
                        .padding(12)
                    }
                    .modifier(ScrolledByHand(following: $following))
                    // The last line, not their number: a full chat drops an old line for each new one
                    .onChange(of: session.chat.last?.id) { _ in
                        if session.chat.last?.outgoing == true { following = true }
                        toEnd(proxy, animated: true)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in toEnd(proxy) }
                    .onAppear { following = true; toEnd(proxy) }
                    // Each conversation has a list of its own: a short one after a long one was empty on iOS 27, which kept
                    // the place in the long one
                    .id(session.conversation)
                }
                HStack(spacing: 8) {
                    if session.conversation == nil {
                        Button(action: { if canTakePhoto { askWhere = true } else { photos = true } }) {
                            Group {
                                if session.sendingPicture { ProgressView().tint(Ts.text) } else { Image(systemName: "photo").foregroundColor(Ts.text) }
                            }
                            .frame(width: 40, height: 40).background(Circle().fill(Ts.button))
                        }
                        .disabled(session.sendingPicture)
                        .accessibilityLabel(tr("Send a picture"))
                        .confirmationDialog(tr("Send a picture"), isPresented: $askWhere) {
                            Button(tr("Take a photo")) { camera = true }
                            Button(tr("Choose pictures")) { photos = true }
                        }
                    }
                    TextField("", text: $message, onCommit: send)
                        .foregroundColor(Ts.typed)
                        .placeholder(when: message.isEmpty) { Text(tr(session.conversation == nil ? "Message to the channel…" : "Message to them…")).foregroundColor(Ts.placeholder) }
                        .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                    Button(action: send) {
                        Image(systemName: "paperplane.fill").foregroundColor(.white).frame(width: 40, height: 40)
                            .background(Circle().fill(Ts.accentFill))
                    }
                    .accessibilityLabel(tr("Send"))
                    .disabled(message.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(message.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
                }
                .padding(10).background(Ts.card)
            }
        }
    }

    @ViewBuilder private func line(_ e: Chat.Entry) -> some View {
        let time = Text(Self.time(e.time) + " ").font(.ts(11)).foregroundColor(Ts.event)
        if let parts = e.event {
            parts.reduce(time) { $0 + Text($1.text).font(.ts(12.5)).fontWeight($1.bold ? .semibold : .regular).foregroundColor(Ts.event) }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let found = Pictures.channelPictures(e.text)
            VStack(alignment: .leading, spacing: 6) {
                (time + Text(e.senderName.isEmpty ? "" : e.senderName + ": ").font(.ts(14, weight: .bold)).foregroundColor(e.outgoing ? Ts.you : Ts.sender)
                    + Text(found.text).font(.ts(14)).foregroundColor(Ts.text))
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(found.pictures.indices, id: \.self) { i in
                    Button(action: { viewing = found.pictures[i] }) {
                        ServerImage(file: .picture(found.pictures[i]), fit: true)
                            .frame(maxWidth: 260, maxHeight: 220, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Ts.input).frame(width: 120, height: 60), alignment: .leading)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    static func time(_ ms: Int64) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                tab("# " + tr("Channel"), uid: nil, count: session.unread[Session.channelKey] ?? 0)
                ForEach(session.privateTabs) { t in tab(t.name, uid: t.uid, count: session.unread[t.uid] ?? 0) }
            }
        }
    }

    private func tab(_ title: String, uid: String?, count: Int) -> some View {
        let selected = session.conversation == uid
        return HStack(spacing: 4) {
            Button(action: { session.selectConversation(uid) }) {
                Text(title).font(.ts(13, weight: .semibold)).foregroundColor(selected ? Ts.bright : Ts.tab)
            }
            .buttonStyle(.plain)
            if count > 0 { Circle().fill(Ts.red).frame(width: 8, height: 8) }
            if selected, let u = uid {
                Button(action: { session.closePrivate(u) }) { Image(systemName: "xmark").font(.ts(10, weight: .bold)).foregroundColor(Ts.muted) }
                    .buttonStyle(.plain).accessibilityLabel(tr("Close"))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Ts.selected : Color.clear))
    }

    private func send() {
        if session.send(message) { message = "" }   // not sent: it waits here
    }
}

final class PickerBox {
    weak var view: RPSystemBroadcastPickerView?
    /// Opens the system's screen-recording sheet (the picker's own button does it); false: this iOS has no such button.
    func open() -> Bool {
        func button(in v: UIView) -> UIButton? {
            for s in v.subviews { if let b = (s as? UIButton) ?? button(in: s) { return b } }
            return nil
        }
        guard let b = view.flatMap(button) else { return false }
        b.sendActions(for: .touchUpInside)
        return true
    }
}

struct BroadcastPicker: UIViewRepresentable {
    let box: PickerBox

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        v.preferredExtension = ScreenPart.identifier()
        v.showsMicrophoneButton = false
        box.view = v
        return v
    }

    func updateUIView(_ view: RPSystemBroadcastPickerView, context: Context) {}
}



/// A favourite's folder and the channel it joins after connecting.
struct FavouriteSheet: View {
    @Environment(\.presentationMode) private var presentation
    let server: RecentServer
    @State private var folder = ""
    @State private var channel = ""
    @State private var channelPassword = ""
    @State private var hadPassword = false
    @State private var identity = ""
    @State private var name = ""
    @State private var nickname = ""
    @State private var auto = false
    @State private var filePort = ""
    private let identities = IdentityBook.shared.entries

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button(tr("Cancel")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.muted)
                    Spacer()
                    Text(tr("Edit favourite")).font(.ts(17, weight: .bold)).foregroundColor(Ts.bright)
                    Spacer()
                    Button(tr("Save")) {
                        RecentServers.update(address: server.address, folder: folder, channel: channel,
                                             channelPassword: channelPassword.isEmpty && hadPassword ? nil : channelPassword,
                                             identity: identity, name: name, nickname: nickname, auto: auto)
                        RecentServers.setFilePort(filePort, for: server.address)
                        presentation.wrappedValue.dismiss()
                    }.font(.ts(17, weight: .semibold)).foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(server.address).font(.ts(16, weight: .bold)).foregroundColor(Ts.title)
                        label("Name in your lists"); field(server.address, $name)
                        label("Your nickname on this server"); field("Nickname", $nickname)
                        Toggle(isOn: $auto) { Text(tr("Connect automatically when the app opens")).font(.ts(15, weight: .semibold)).foregroundColor(Ts.title) }
                            .tint(Ts.accent)
                        label("Folder"); field("Folder", $folder)
                        label("Channel to join"); field("The server's default channel", $channel)
                        if channel.isEmpty {
                            Text(tr("Or choose it on the server: hold a channel in the list, then “Join here when connecting”.")).font(.ts(12)).foregroundColor(Ts.muted)
                        }
                        label("Channel password"); secure("Leave blank to keep the saved one", $channelPassword)
                        label("Identity")
                        Picker(tr("Identity"), selection: $identity) {
                            Text(tr("Default (%1$@)", IdentityBook.shared.entries.first { $0.id == IdentityBook.shared.activeId }?.name ?? "1")).tag("")
                            ForEach(identities) { Text($0.name).tag($0.id) }
                        }
                        .pickerStyle(MenuPickerStyle()).accentColor(Ts.accent)
                        Text(tr("Which identity this server sees you as. Servers remember an identity, so changing it makes you a new person there."))
                            .font(.ts(12)).foregroundColor(Ts.muted)
                        Text(tr("The channel's name, written as the server shows it. For a channel inside another one, give its path: Games/Lobby."))
                            .font(.ts(12)).foregroundColor(Ts.muted)
                        label("File transfer port"); field("The server's own (usually 30033)", $filePort)
                        Text(tr("Only if the server's pictures and avatars don't load: its file transfer is on another port."))
                            .font(.ts(12)).foregroundColor(Ts.muted)
                    }
                    .padding(16)
                }
            }
        }
        .tsScheme()
        .onAppear {
            folder = server.folder; channel = server.channel; identity = server.identity
            name = server.name; nickname = server.nickname; auto = server.auto; filePort = server.filePort.map { String($0) } ?? ""
            hadPassword = !RecentServers.password(for: RecentServers.favouriteChannelKey(server.address)).isEmpty
        }
    }

    private func label(_ t: String) -> some View { Text(Tr.upper(t)).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted) }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        TextField("", text: text).foregroundColor(Ts.typed)
            .placeholder(when: text.wrappedValue.isEmpty) { Text(tr(hint)).foregroundColor(Ts.placeholder) }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
    }

    private func secure(_ hint: String, _ text: Binding<String>) -> some View {
        SecureField("", text: text).foregroundColor(Ts.typed)
            .placeholder(when: text.wrappedValue.isEmpty) { Text(tr(hint)).foregroundColor(Ts.placeholder) }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
    }
}


/// The line to the server as a short text and a colour.
enum LineQuality {
    static func text(pingMs: Int?, lossPercent: Int) -> String? {
        guard let p = pingMs else { return lossPercent > 0 ? tr("No answer") : nil }
        return lossPercent > 0 ? "\(p) ms · " + tr("Packet loss") + " \(lossPercent) %" : "\(p) ms"
    }

    static func color(pingMs: Int?, lossPercent: Int) -> Color {
        guard let p = pingMs else { return Ts.red }
        if lossPercent >= 10 || p >= 300 { return Ts.red }
        if lossPercent > 0 || p >= 120 { return Ts.amber }
        return Ts.green
    }
}
