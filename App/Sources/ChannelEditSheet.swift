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
    @State private var confirmDelete: Bool
    @State private var loaded = false

    /// [asking]: with the question whether to delete already open.
    init(target: EditTarget, asking: Bool = false) {
        self.target = target
        _confirmDelete = State(initialValue: asking)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Ts.popTop, Ts.popBottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button(tr("Cancel")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.muted)
                    Spacer()
                    Text(tr(target.channel == nil ? "New channel" : "Channel")).font(.ts(17, weight: .bold)).foregroundColor(Ts.bright)
                    Spacer()
                    Button(tr("Save")) { save() }.font(.ts(17, weight: .semibold)).foregroundColor(Ts.accent)
                        .disabled(s.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(16)
                ScrollView {
                    VStack(spacing: 12) {
                        box("Name") { field("Name", $s.name) }
                        box("Description") { field("Description", $s.description) }
                        box("Type") {
                            Picker("", selection: $s.kind) {
                                Text(tr("Permanent")).tag(ChannelEdits.Kind.permanent)
                                Text(tr("Semi-permanent")).tag(ChannelEdits.Kind.semiPermanent)
                                Text(tr("Temporary")).tag(ChannelEdits.Kind.temporary)
                            }
                            .pickerStyle(.segmented)
                        }
                        box("Password") {
                            Toggle(tr("Has a password"), isOn: $s.password).tint(Ts.accent).foregroundColor(Ts.text)
                            if s.password {
                                SecureField("", text: $s.newPassword)
                                    .foregroundColor(Ts.typed)
                                    .placeholder(when: s.newPassword.isEmpty) { Text(tr(target.channel?.hasPassword == true ? "Leave empty to keep the current one" : "Password")).foregroundColor(Ts.placeholder) }
                                    .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                            }
                        }
                        box("Sound") {
                            Picker("", selection: $s.codec) {
                                Text(tr("Opus Voice")).tag(4)
                                Text(tr("Opus Music")).tag(5)
                            }
                            .pickerStyle(.segmented)
                            Text(tr("Quality: %1$@", "\(s.quality)")).font(.ts(13)).foregroundColor(Ts.muted)
                            Slider(value: Binding(get: { Double(s.quality) }, set: { s.quality = Int($0) }), in: 0...10, step: 1).tint(Ts.accent)
                        }
                        box("Max users") {
                            Toggle(tr("Unlimited users"), isOn: Binding(get: { s.maxClients < 0 }, set: { s.maxClients = $0 ? -1 : 10 })).tint(Ts.accent).foregroundColor(Ts.text)
                            if s.maxClients >= 0 { Stepper("\(s.maxClients)", value: $s.maxClients, in: 0...1000).foregroundColor(Ts.text) }
                        }
                        if target.channel != nil {
                            Button(action: { confirmDelete = true }) {
                                Text(tr("Delete")).fontWeight(.semibold).foregroundColor(Ts.redText).frame(maxWidth: .infinity).padding(12)
                                    .tsCard(Ts.errorBg, radius: 10, border: Ts.red.opacity(0.4))
                            }
                            Text(tr("Its sub-channels go too.") + " " + tr("The server decides whether you may.")).font(.ts(12)).foregroundColor(Ts.muted)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 24)
                }
            }
        }
        .tsScheme()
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
        // Not the older kind of question (Alert): in the walk on a busy Mac that one twice closed before it was answered
        .alert(tr("Delete this channel?"), isPresented: $confirmDelete) {
            Button(tr("Delete"), role: .destructive) {
                if let ch = target.channel { session.deleteChannel(ch) }
                presentation.wrappedValue.dismiss()
            }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Everyone in it and its sub-channels is moved to the default channel."))
        }
    }

    private func save() {
        if let ch = target.channel { session.editChannel(ch, s) } else { session.createChannel(s) }
        presentation.wrappedValue.dismiss()
    }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        TextField("", text: text)
            .foregroundColor(Ts.typed)
            .placeholder(when: text.wrappedValue.isEmpty) { Text(tr(hint)).foregroundColor(Ts.placeholder) }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
    }

    private func box<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Tr.upper(title)).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted)
            content()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .tsCard(Ts.popField, radius: 14, border: Ts.popEdge)
    }
}
