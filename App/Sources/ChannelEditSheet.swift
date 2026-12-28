import SwiftUI
import TSProto

struct EditTarget: Identifiable {
    let channel: ServerModel.Channel?   // nil: a new channel
    let parent: Int
    var after: Int = -1                 // a new channel: the channel it comes after (-1: last)
    var id: Int { channel?.id ?? -1 }
}

/// Make, change or delete a channel (hold a channel with admin functions on; the server decides who may).
struct ChannelEditSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    let target: EditTarget
    @State private var s = ChannelEdits.Settings(name: "")
    @State private var confirmDelete = false
    @State private var loaded = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x31333A), Color(hex: 0x24252A)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel") { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.muted)
                    Spacer()
                    Text(target.channel == nil ? "New channel" : "Channel").font(.system(size: 17, weight: .bold)).foregroundColor(Ts.bright)
                    Spacer()
                    Button("Save") { save() }.font(.body.weight(.semibold)).foregroundColor(Ts.accent)
                        .disabled(s.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(16)
                ScrollView {
                    VStack(spacing: 12) {
                        box("Name") { field("Channel name", $s.name) }
                        box("Description") { field("Description (optional)", $s.description) }
                        box("Kind") {
                            Picker("", selection: $s.kind) {
                                Text("Permanent").tag(ChannelEdits.Kind.permanent)
                                Text("Semi-permanent").tag(ChannelEdits.Kind.semiPermanent)
                                Text("Temporary").tag(ChannelEdits.Kind.temporary)
                            }
                            .pickerStyle(.segmented)
                        }
                        box("Password") {
                            Toggle("Needs a password", isOn: $s.password).tint(Ts.accent).foregroundColor(Ts.text)
                            if s.password {
                                SecureField("", text: $s.newPassword)
                                    .foregroundColor(.white)
                                    .placeholder(when: s.newPassword.isEmpty) { Text(target.channel?.hasPassword == true ? "Leave blank to keep the password" : "Password").foregroundColor(Ts.placeholder) }
                                    .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                            }
                        }
                        box("Sound") {
                            Picker("", selection: $s.codec) {
                                Text("Voice").tag(4)
                                Text("Music").tag(5)
                            }
                            .pickerStyle(.segmented)
                            Text("Quality: \(s.quality)").font(.system(size: 13)).foregroundColor(Ts.muted)
                            Slider(value: Binding(get: { Double(s.quality) }, set: { s.quality = Int($0) }), in: 0...10, step: 1).tint(Ts.accent)
                        }
                        box("People") {
                            Toggle("No limit", isOn: Binding(get: { s.maxClients < 0 }, set: { s.maxClients = $0 ? -1 : 10 })).tint(Ts.accent).foregroundColor(Ts.text)
                            if s.maxClients >= 0 { Stepper("At most \(s.maxClients)", value: $s.maxClients, in: 0...1000).foregroundColor(Ts.text) }
                        }
                        if target.channel != nil {
                            Button(action: { confirmDelete = true }) {
                                Text("Delete the channel").fontWeight(.semibold).foregroundColor(Ts.redText).frame(maxWidth: .infinity).padding(12)
                                    .tsCard(Ts.errorBg, radius: 10, border: Ts.red.opacity(0.4))
                            }
                            Text("Its sub-channels go too. The server decides whether you may.").font(.system(size: 12)).foregroundColor(Ts.muted)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 24)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let ch = target.channel {
                s = ChannelEdits.settings(of: ch)
                session.requestDescription(ch.id)
            } else {
                s = ChannelEdits.Settings(name: "", parent: target.parent, after: target.after)
            }
        }
        .onChange(of: session.channel(target.channel?.id ?? -1)?.description ?? "") { d in
            if let ch = target.channel, s.description == ch.description { s.description = d }
        }
        .alert(isPresented: $confirmDelete) {
            Alert(title: Text("Delete this channel?"), message: Text("Everyone in it and its sub-channels is moved to the default channel."),
                  primaryButton: .destructive(Text("Delete")) {
                      if let ch = target.channel { session.deleteChannel(ch) }
                      presentation.wrappedValue.dismiss()
                  }, secondaryButton: .cancel())
        }
    }

    private func save() {
        if let ch = target.channel { session.editChannel(ch, s) } else { session.createChannel(s) }
        presentation.wrappedValue.dismiss()
    }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        TextField("", text: text)
            .foregroundColor(.white)
            .placeholder(when: text.wrappedValue.isEmpty) { Text(hint).foregroundColor(Ts.placeholder) }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
    }

    private func box<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 11, weight: .bold)).foregroundColor(Ts.muted)
            content()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .tsCard(Color.white.opacity(0.04), radius: 14, border: Color.white.opacity(0.1))
    }
}
