import SwiftUI
import TSProto

/// A person tapped in the channel list: message, poke, volume, watch.
struct PersonSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    let client: ServerModel.Client
    let openChat: () -> Void
    @State private var pokeText = ""
    @State private var volume: Double = 1
    @State private var poked = false

    var body: some View {
        let me = client.id == session.ownId
        ZStack {
            Ts.page.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        AvatarView(talking: client.talking, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(client.nickname).font(.system(size: 18, weight: .bold)).foregroundColor(Ts.title)
                            if !client.platform.isEmpty { Text(client.platform + (client.version.isEmpty ? "" : " · " + client.version)).font(.system(size: 12)).foregroundColor(Ts.muted) }
                            if client.away { Text("Away" + (client.awayMessage.isEmpty ? "" : ": " + client.awayMessage)).font(.system(size: 12)).foregroundColor(Ts.afk) }
                        }
                        Spacer()
                    }
                    .padding(16).tsCard()

                    if !me {
                        VStack(spacing: 10) {
                            action("Send a private message", icon: "bubble.left.fill") { session.openPrivate(client.id); presentation.wrappedValue.dismiss(); openChat() }
                            if client.streaming && client.channel == session.ownChannelId {
                                action("Watch their stream", icon: "video.fill") { presentation.wrappedValue.dismiss(); session.watch(client.id) }
                            }
                        }
                        .padding(12).tsCard()

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Their volume: \(Int(volume * 100)) %").font(.system(size: 14, weight: .semibold)).foregroundColor(Ts.title)
                            Slider(value: $volume, in: 0...2, step: 0.05) { _ in }
                                .onChange(of: volume) { session.setVolume(Float($0), for: client) }
                                .tint(Ts.accent)
                            Button("Reset to 100 %") { volume = 1 }.font(.footnote).foregroundColor(Ts.accent)
                        }
                        .padding(16).tsCard()

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Poke").font(.system(size: 14, weight: .semibold)).foregroundColor(Ts.title)
                            HStack {
                                TextField("", text: $pokeText)
                                    .foregroundColor(.white)
                                    .placeholder(when: pokeText.isEmpty) { Text("Message (optional)").foregroundColor(Ts.placeholder) }
                                    .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                                Button(poked ? "Poked" : "Poke") { session.poke(client, pokeText); poked = true; pokeText = "" }
                                    .foregroundColor(.white).padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Ts.accentFill))
                            }
                        }
                        .padding(16).tsCard()
                    }
                }
                .padding(15)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { volume = Double(session.volumes[client.uid] ?? 1) }
    }

    private func action(_ title: String, icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack {
                Image(systemName: icon).foregroundColor(Ts.accent).frame(width: 24)
                Text(title).foregroundColor(Ts.text).font(.system(size: 15))
                Spacer()
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.row))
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
