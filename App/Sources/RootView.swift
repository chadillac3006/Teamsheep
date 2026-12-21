import SwiftUI
import TSProto

struct RootView: View {
    @EnvironmentObject var session: Session

    var body: some View {
        NavigationView {
            Group {
                if session.phase == .connected { ServerView() } else { ConnectView() }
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
            Section {
                Button(action: { session.connect(address: address, nickname: nickname, password: password) }) {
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
    }
}

struct ServerView: View {
    @EnvironmentObject var session: Session
    @State private var message = ""

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(flatten(session.tree), id: \.channel.id) { row in
                    ChannelRow(row: row, here: row.channel.id == session.ownChannelId)
                }
            }
            .listStyle(.plain)
            Divider()
            ChatPane(message: $message)
                .frame(height: 220)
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
                TextField("Message the channel", text: $message, onCommit: send)
                Button("Send", action: send).disabled(message.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(8)
        }
    }

    private func send() {
        session.send(message)
        message = ""
    }
}
