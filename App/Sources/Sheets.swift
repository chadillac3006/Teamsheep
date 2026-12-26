import SwiftUI
import TSProto

/// A person tapped in the channel list: message, poke, volume, watch.
struct PersonSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    let client: ServerModel.Client
    let openChat: () -> Void
    @State private var pokeText = ""
    @State private var poking = false
    @State private var volume: Double = 1
    @State private var poked = false

    var body: some View {
        let me = client.id == session.ownId
        ZStack {
            LinearGradient(colors: [Color(hex: 0x31333A), Color(hex: 0x24252A)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 16) {
                        AvatarView(talking: client.talking, size: 64, client: client)
                            .overlay(Circle().stroke(Ts.accent.opacity(0.9), lineWidth: 3).frame(width: 66, height: 66))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(client.nickname).font(.system(size: 24, weight: .bold)).foregroundColor(Ts.bright).lineLimit(2)
                            if !client.platform.isEmpty { Text(client.platform + (client.version.isEmpty ? "" : " · " + client.version)).font(.system(size: 12)).foregroundColor(Ts.muted) }
                            if client.away { Text("Away" + (client.awayMessage.isEmpty ? "" : ": " + client.awayMessage)).font(.system(size: 12)).foregroundColor(Ts.afk) }
                        }
                        Spacer()
                    }
                    .padding(.top, 8)

                    if !me {
                        // Only their voice: the phone's own volume and a stream's sound are not touched
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Volume for you").font(.system(size: 20, weight: .bold)).foregroundColor(Ts.bright)
                                Spacer()
                                Text("\(Int(volume * 100))%").font(.system(size: 15, weight: .bold)).foregroundColor(Ts.sender)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x3B82F6, opacity: 0.18)))
                            }
                            HStack(spacing: 10) {
                                Image(systemName: "speaker.fill").foregroundColor(Ts.muted)
                                Slider(value: $volume, in: 0...2, step: 0.05) { _ in }
                                    .onChange(of: volume) { session.setVolume(Float($0), for: client) }
                                    .tint(Ts.accent)
                                Image(systemName: "speaker.wave.3.fill").foregroundColor(Ts.muted)
                            }
                            Text("Changes only this person's voice. The stream's sound and the phone's volume stay as they are.")
                                .font(.system(size: 12)).foregroundColor(Ts.muted)
                        }
                        .padding(16).tsCard(Color.white.opacity(0.04), radius: 16, border: Color.white.opacity(0.1))

                        HStack(spacing: 12) {
                            tile("Poke", icon: "bell.fill", tint: Ts.accent) { poking.toggle() }
                            tile(session.whisperList.contains(client.id) ? "Unwhisper" : "Whisper", icon: "ear.fill", tint: Ts.whisper) { session.toggleWhisperTarget(client) }
                            tile("Chat", icon: "text.bubble.fill", tint: Ts.accent) { session.openPrivate(client.id); presentation.wrappedValue.dismiss(); openChat() }
                            if client.streaming && client.channel == session.ownChannelId {
                                tile("Watch", icon: "video.fill", tint: Ts.green) { presentation.wrappedValue.dismiss(); session.watch(client.id) }
                            }
                        }
                        if session.settings.adminTools { adminSection }
                        if poking {
                            HStack {
                                TextField("", text: $pokeText)
                                    .foregroundColor(.white)
                                    .placeholder(when: pokeText.isEmpty) { Text("Message (optional)").foregroundColor(Ts.placeholder) }
                                    .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                                Button(poked ? "Poked" : "Send") { session.poke(client, pokeText); poked = true; pokeText = "" }
                                    .foregroundColor(.white).padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Ts.accentFill))
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { volume = Double(session.volumes[client.uid] ?? 1) }
    }

    @State private var reason = ""

    private var adminSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ADMIN").font(.system(size: 11, weight: .bold)).foregroundColor(Ts.muted)
            TextField("", text: $reason)
                .foregroundColor(.white)
                .placeholder(when: reason.isEmpty) { Text("Reason (optional)").foregroundColor(Ts.placeholder) }
                .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
            adminButton("Move to my channel", "arrow.right.circle") { session.moveHere(client) }
            adminButton("Kick from the channel", "person.fill.xmark") { session.kick(client, fromServer: false, reason: reason) }
            adminButton("Kick from the server", "xmark.octagon") { session.kick(client, fromServer: true, reason: reason) }
            Menu {
                Button("Ban for 1 hour") { session.ban(client, seconds: 3600, reason: reason) }
                Button("Ban for 1 day") { session.ban(client, seconds: 86400, reason: reason) }
                Button("Ban for ever", role: .destructive) { session.ban(client, seconds: 0, reason: reason) }
            } label: {
                HStack { Image(systemName: "hand.raised.fill").frame(width: 24); Text("Ban…"); Spacer() }
                    .foregroundColor(Ts.redText).padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.row))
            }
            Text("The server decides whether you may.").font(.system(size: 12)).foregroundColor(Ts.muted)
        }
        .padding(16).tsCard(Color.white.opacity(0.04), radius: 16, border: Color.white.opacity(0.1))
    }

    private func adminButton(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: { run(); presentation.wrappedValue.dismiss() }) {
            HStack { Image(systemName: icon).frame(width: 24); Text(title); Spacer() }
                .foregroundColor(Ts.text).padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.row))
        }
        .buttonStyle(.plain)
    }

    private func tile(_ title: String, icon: String, tint: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 26)).foregroundColor(tint)
                Text(title).font(.system(size: 20, weight: .bold)).foregroundColor(Ts.bright)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 20)
            .tsCard(Color.white.opacity(0.06), radius: 16, border: Color.white.opacity(0.1))
        }
        .buttonStyle(.plain)
    }
}

/// Settings: how talking works, the screen, and about.
struct SettingsView: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    @State private var level: Float = 0
    private let timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Ts.page.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("Settings").font(.system(size: 18, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button("Done") { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(spacing: 12) {
                        card("Talking") {
                            Picker("", selection: $session.settings.activation) {
                                Text("Voice").tag(VoiceEngine.Activation.voice)
                                Text("Push to talk").tag(VoiceEngine.Activation.push)
                                Text("Always on").tag(VoiceEngine.Activation.always)
                            }
                            .pickerStyle(.segmented)
                            Text(blurb).font(.system(size: 12)).foregroundColor(Ts.muted).frame(maxWidth: .infinity, alignment: .leading)
                            if session.settings.activation == .voice {
                                label("Voice activation level")
                                ZStack(alignment: .leading) {
                                    GeometryReader { g in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Ts.separator)
                                            Capsule().fill(level >= session.settings.threshold ? Ts.green : Color(hex: 0x64748B))
                                                .frame(width: g.size.width * CGFloat(min(1, level / 0.1)))
                                        }
                                    }
                                    .frame(height: 6)
                                }
                                .frame(height: 6)
                                Slider(value: Binding(get: { Double(session.settings.threshold) }, set: { session.settings.threshold = Float($0) }), in: 0.001...0.1).tint(Ts.accent)
                                label("Stays open for \(session.settings.tailMs) ms after you stop")
                                Slider(value: Binding(get: { Double(session.settings.tailMs) }, set: { session.settings.tailMs = Int($0) }), in: 100...2000, step: 50).tint(Ts.accent)
                            }
                        }
                        card("Volume") {
                            label("Microphone: \(Int(session.settings.micVolume * 100)) %")
                            Slider(value: Binding(get: { Double(session.settings.micVolume) }, set: { session.settings.micVolume = Float($0) }), in: 0...3, step: 0.05).tint(Ts.accent)
                            label("Everyone's voice: \(session.settings.voiceVolumeDb > 0 ? "+" : "")\(session.settings.voiceVolumeDb) dB")
                            Slider(value: Binding(get: { Double(session.settings.voiceVolumeDb) }, set: { session.settings.voiceVolumeDb = Int($0) }), in: -20...12, step: 1).tint(Ts.accent)
                        }
                        card("Status") {
                            Toggle("Away", isOn: Binding(get: { session.away }, set: { session.setAway($0) })).tint(Ts.accent).foregroundColor(Ts.text)
                            Toggle("Show admin functions (move, kick, ban)", isOn: $session.settings.adminTools).tint(Ts.accent).foregroundColor(Ts.text)
                        }
                        card("Screen") {
                            Toggle("Keep the screen on while connected", isOn: $session.settings.keepScreenOn).tint(Ts.accent).foregroundColor(Ts.text)
                            Text("It always stays on while you share or watch.").font(.system(size: 12)).foregroundColor(Ts.muted).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        card("About") {
                            Text("Teamsheep \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                                .font(.system(size: 14)).foregroundColor(Ts.text).frame(maxWidth: .infinity, alignment: .leading)
                            Text("A TeamSpeak 6 client for iPhone, based on PocketTS by KorppuJauho. Free software, GPL-3.0.")
                                .font(.system(size: 12)).foregroundColor(Ts.muted).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(15)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onReceive(timer) { _ in level = session.micLevel }
    }

    private var blurb: String {
        switch session.settings.activation {
        case .voice: return "The microphone opens when you speak. The talk button also works."
        case .push: return "The microphone opens only while you hold the talk button."
        case .always: return "The microphone is always open (mute it with its button)."
        }
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.system(size: 14, weight: .semibold)).foregroundColor(Ts.title).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 11, weight: .bold)).foregroundColor(Ts.muted)
            content()
        }
        .padding(16).tsCard()
    }
}

/// A channel's password: asked when it is joined, and again when it was refused.
struct ChannelPasswordSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    let channel: ServerModel.Channel
    @State private var password = ""
    @State private var remember = true

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x31333A), Color(hex: 0x24252A)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").foregroundColor(Ts.accent)
                    Text(channel.displayName).font(.system(size: 20, weight: .bold)).foregroundColor(Ts.bright)
                }
                Text("This channel needs a password.").font(.system(size: 14)).foregroundColor(Ts.muted)
                SecureField("", text: $password)
                    .foregroundColor(.white)
                    .placeholder(when: password.isEmpty) { Text("Channel password").foregroundColor(Ts.placeholder) }
                    .padding(12).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                Button(action: { remember.toggle() }) {
                    HStack(spacing: 10) {
                        Image(systemName: remember ? "checkmark.square.fill" : "square").foregroundColor(remember ? Ts.accent : Ts.muted)
                        Text("Remember the password").font(.system(size: 14)).foregroundColor(Ts.text)
                    }
                }
                .buttonStyle(.plain)
                HStack {
                    Button("Cancel") { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.muted)
                    Spacer()
                    Button(action: {
                        if remember { session.saveChannelPassword(password, channel.id) }
                        session.join(channel.id, password: password)
                        presentation.wrappedValue.dismiss()
                    }) {
                        Text("Join").fontWeight(.semibold).foregroundColor(.white).padding(.horizontal, 24).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.accentFill).opacity(password.isEmpty ? 0.4 : 1))
                    }
                    .disabled(password.isEmpty)
                }
                Spacer()
            }
            .padding(20)
        }
        .preferredColorScheme(.dark)
    }
}
