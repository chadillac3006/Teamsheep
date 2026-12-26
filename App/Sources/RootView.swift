import SwiftUI
import ReplayKit
import TSProto

struct RootView: View {
    @EnvironmentObject var session: Session

    var body: some View {
        NavigationView {
            Group {
                if session.phase == .connected || session.reconnecting > 0 { ServerView() } else { ConnectView() }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct ConnectView: View {
    @EnvironmentObject var session: Session
    @AppStorage("address") private var address = ""
    @AppStorage("nickname") private var nickname = ""
    @State private var password = ""
    @State private var remember = true
    @State private var recents = RecentServers.load()

    var body: some View {
        Form {
            Section(header: Text("Server")) {
                TextField("Address, e.g. ts.example.com:9987", text: $address)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .keyboardType(.URL)
                TextField("Nickname", text: $nickname)
                    .disableAutocorrection(true)
                SecureField("Server password (if any)", text: $password)
            }
            if !recents.isEmpty {
                Section(header: Text("Recent")) {
                    ForEach(recents) { r in
                        Button(action: { address = r.address; nickname = r.nickname; password = RecentServers.password(for: r.address) }) {
                            VStack(alignment: .leading) {
                                Text(r.address)
                                Text(r.nickname).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { idx in
                        idx.map { recents[$0].address }.forEach { RecentServers.forget($0) }
                        recents = RecentServers.load()
                    }
                }
            }
            Section {
                Toggle("Remember the password", isOn: $remember)
                Button(action: connect) {
                    HStack {
                        Text(session.phase == .connecting ? session.status : "Connect")
                        if session.phase == .connecting { Spacer(); ProgressView() }
                    }
                }
                .disabled(session.phase == .connecting || address.trimmingCharacters(in: .whitespaces).isEmpty)
                if session.phase == .connecting {
                    Button("Cancel", role: .cancel) { session.disconnect() }
                }
            }
            if let error = session.error {
                Section { Text(error).foregroundColor(.red) }
            }
        }
        .navigationTitle("Teamsheep")
        .onAppear {
            recents = RecentServers.load()
            if password.isEmpty, !address.isEmpty { password = RecentServers.password(for: address) }
        }
    }

    private func connect() {
        RecentServers.setPassword(remember ? password : nil, for: address)
        session.connect(address: address, nickname: nickname, password: password)
    }
}

struct ServerView: View {
    @EnvironmentObject var session: Session
    @State private var message = ""

    var body: some View {
        VStack(spacing: 0) {
            if session.reconnecting > 0 {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(session.waitingForOld ? "Waiting for the server to let go of the old connection… (try \(session.reconnecting))"
                                               : "Connection lost. Reconnecting… (try \(session.reconnecting))")
                        .font(.footnote)
                    Spacer()
                }
                .padding(8)
                .background(Color.orange.opacity(0.25))
            }
            List {
                ForEach(flatten(session.tree), id: \.channel.id) { row in
                    ChannelRow(row: row, here: row.channel.id == session.ownChannelId)
                }
            }
            .listStyle(.plain)
            if let notice = session.notice {
                Text(notice).font(.footnote).foregroundColor(.red).padding(.horizontal)
            }
            if let note = session.voiceNote {
                Text(note).font(.footnote).foregroundColor(.orange).padding(.horizontal)
            }
            VoiceBar()
            ShareBar(streams: session.streams)
            Divider()
            ChatPane(message: $message)
                .frame(height: 200)
        }
        .fullScreenCover(isPresented: Binding(get: { session.streams.watching != 0 }, set: { if !$0 { session.streams.stopWatching() } })) {
            WatchView(streams: session.streams)
        }
        .navigationTitle(session.serverName.isEmpty ? "Server" : session.serverName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Leave") { session.disconnect() }
            }
        }
    }

    struct Row {
        let channel: ServerModel.Channel
        let clients: [ServerModel.Client]
        let depth: Int
    }

    private func flatten(_ nodes: [ServerModel.Node], depth: Int = 0) -> [Row] {
        nodes.flatMap { [Row(channel: $0.channel, clients: $0.clients, depth: depth)] + flatten($0.children, depth: depth + 1) }
    }
}

struct ChannelRow: View {
    @EnvironmentObject var session: Session
    let row: ServerView.Row
    let here: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: { session.join(row.channel.id) }) {
                HStack {
                    Image(systemName: here ? "speaker.wave.2.fill" : "number")
                    Text(Chat.channelLabel(row.channel.name)).fontWeight(here ? .bold : .regular)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            ForEach(row.clients, id: \.id) { c in
                HStack(spacing: 6) {
                    Image(systemName: c.streaming ? "rectangle.on.rectangle" : "person.fill").foregroundColor(.secondary)
                    Text(c.nickname).foregroundColor(c.talking ? .green : .primary)
                    if c.id != session.ownId {
                        Spacer()
                        Button(action: { session.openPrivate(c.id) }) { Image(systemName: "bubble.left") }
                            .buttonStyle(.plain).foregroundColor(.accentColor)
                            .accessibilityLabel("Message \(c.nickname)")
                    }
                    if c.streaming && c.id != session.ownId {
                        Button("Watch") { session.watch(c.id) }.buttonStyle(.bordered)
                    }
                }
                .padding(.leading, 24)
            }
        }
        .padding(.leading, CGFloat(row.depth) * 16)
        .padding(.vertical, 2)
    }
}

struct ChatPane: View {
    @EnvironmentObject var session: Session
    @Binding var message: String

    var body: some View {
        VStack(spacing: 0) {
            if let poke = session.pokeText {
                HStack {
                    Image(systemName: "hand.point.right.fill")
                    Text(poke).font(.footnote)
                    Spacer()
                    Button("OK") { session.pokeText = nil }
                }
                .padding(8).background(Color.yellow.opacity(0.3))
            }
            if !session.privateTabs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        tab("Channel", uid: nil, count: 0)
                        ForEach(session.privateTabs) { t in tab(t.name, uid: t.uid, count: session.unread[t.uid] ?? 0) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(session.chat, id: \.id) { e in
                        (Text(e.senderName.isEmpty ? "" : e.senderName + ": ").bold() + Text(e.text))
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(8)
            }
            HStack {
                TextField(session.conversation == nil ? "Message the channel" : "Private message", text: $message, onCommit: send)
                Button("Send", action: send).disabled(message.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(8)
        }
    }

    private func tab(_ title: String, uid: String?, count: Int) -> some View {
        let selected = session.conversation == uid
        return Button(action: { session.selectConversation(uid) }) {
            HStack(spacing: 4) {
                Text(title).font(.footnote).fontWeight(selected ? .bold : .regular)
                if count > 0 { Text("\(count)").font(.caption2).foregroundColor(.white).padding(.horizontal, 5).background(Capsule().fill(Color.red)) }
                if selected, let u = uid {
                    Button(action: { session.closePrivate(u) }) { Image(systemName: "xmark.circle.fill").font(.footnote) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(selected ? Color.accentColor.opacity(0.25) : Color.gray.opacity(0.15)))
        }
        .buttonStyle(.plain)
    }

    private func send() {
        session.send(message)
        message = ""
    }
}

struct VoiceBar: View {
    @EnvironmentObject var session: Session

    var body: some View {
        HStack(spacing: 12) {
            Button(action: { session.setMicOpen(!session.micOpen) }) {
                Label(session.micOpen ? "Mic on" : "Mic off", systemImage: session.micOpen ? "mic.fill" : "mic.slash")
            }
            .buttonStyle(.bordered)
            .tint(session.micOpen ? .green : .gray)

            Text(session.pushing ? "Talking…" : "Hold to talk")
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(session.pushing ? Color.green : Color.blue.opacity(0.85))
                .foregroundColor(.white)
                .cornerRadius(10)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !session.pushing { session.setPushing(true) } }
                    .onEnded { _ in session.setPushing(false) })

            Button(action: { session.setDeafened(!session.deafened) }) {
                Image(systemName: session.deafened ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .buttonStyle(.bordered)
            .tint(session.deafened ? .red : .gray)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
}

struct WatchView: View {
    @ObservedObject var streams: StreamEngine

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoView(track: streams.videoTrack).ignoresSafeArea()
            if !streams.status.isEmpty {
                Text(streams.status).foregroundColor(.white).padding(10).background(Color.black.opacity(0.6)).cornerRadius(8)
            }
            VStack {
                HStack {
                    Button(action: { streams.stopWatching() }) {
                        Label("Close", systemImage: "xmark.circle.fill").padding(10).background(Color.black.opacity(0.6)).cornerRadius(8)
                    }
                    Spacer()
                    Button(action: { streams.setSound(!streams.soundOn) }) {
                        Image(systemName: streams.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill").padding(10).background(Color.black.opacity(0.6)).cornerRadius(8)
                    }
                }
                .foregroundColor(.white)
                .padding()
                Spacer()
            }
        }
    }
}

final class PickerBox {
    weak var view: RPSystemBroadcastPickerView?
    /// Opens the system's screen-recording sheet (the picker's own button does it).
    func open() {
        view?.subviews.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
    }
}

struct BroadcastPicker: UIViewRepresentable {
    let box: PickerBox

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        v.preferredExtension = "dev.teamsheep.app.broadcast"
        v.showsMicrophoneButton = false
        box.view = v
        return v
    }

    func updateUIView(_ view: RPSystemBroadcastPickerView, context: Context) {}
}

struct ShareBar: View {
    @EnvironmentObject var session: Session
    @ObservedObject var streams: StreamEngine
    @State private var box = PickerBox()

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                if streams.sharing {
                    Button(role: .destructive, action: { streams.stopShare(note: "Sharing stopped") }) {
                        Label("Stop sharing", systemImage: "stop.circle.fill")
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                    if streams.shareLive { Text("\(streams.viewerCount) watching").font(.footnote).foregroundColor(.secondary) }
                } else {
                    Button(action: {
                        session.prepareShare()
                        if streams.sharing { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { box.open() } }
                    }) {
                        Label("Share my screen", systemImage: "rectangle.on.rectangle.angled")
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                BroadcastPicker(box: box).frame(width: 1, height: 1).opacity(0.02)
            }
            if let note = streams.shareNote {
                Text(note).font(.footnote).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 6)
    }
}
