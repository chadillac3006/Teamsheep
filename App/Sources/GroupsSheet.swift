import SwiftUI
import TSProto

/// Someone's server groups (tick to put them in, untick to take them out) and their channel group in the channel
/// they are in. What we may do depends on our own powers (greyed out otherwise); the server has the last word.
struct GroupsSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    let clientId: Int

    var body: some View {
        ZStack {
            Ts.page.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(session.liveClient(clientId)?.nickname ?? "Groups").font(.system(size: 20, weight: .bold)).foregroundColor(Ts.title).lineLimit(1)
                    Spacer()
                    Button("Done") { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                if let c = session.liveClient(clientId) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if c.databaseId == 0 {
                                Text("This person's server number isn't known yet, so groups can't be changed.").font(.system(size: 13)).foregroundColor(Ts.muted)
                            }
                            Text("SERVER GROUPS").font(.system(size: 11, weight: .bold)).foregroundColor(Ts.muted)
                            ForEach(session.serverGroupChoices(), id: \.group.id) { choice in serverRow(c, choice) }
                            Text("CHANNEL GROUP IN \((session.channel(c.channel)?.displayName ?? "THIS CHANNEL").uppercased())")
                                .font(.system(size: 11, weight: .bold)).foregroundColor(Ts.muted).padding(.top, 8)
                            ForEach(session.channelGroupChoices(), id: \.id) { g in channelRow(c, g) }
                            Text("The server decides whether you may; a refusal shows at the top.").font(.system(size: 12)).foregroundColor(Ts.muted)
                        }
                        .padding(16)
                    }
                } else {
                    Text("They left").foregroundColor(Ts.muted).padding(40)
                    Spacer()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func serverRow(_ c: ServerModel.Client, _ choice: ServerModel.GroupChoice) -> some View {
        let member = c.serverGroups.contains(choice.group.id)
        let allowed = c.databaseId != 0 && (member ? choice.canRemove : choice.canAdd)
        return Button(action: { session.setServerGroup(c, choice.group.id, member: !member) }) {
            HStack(spacing: 12) {
                Image(systemName: member ? "checkmark.square.fill" : "square").font(.system(size: 22)).foregroundColor(member ? Ts.accent : Ts.muted)
                Text(choice.group.name).font(.system(size: 16, weight: .semibold)).foregroundColor(Ts.title)
                Spacer()
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.row))
            .opacity(allowed ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!allowed)
    }

    private func channelRow(_ c: ServerModel.Client, _ g: ServerModel.Group) -> some View {
        let current = c.channelGroup == g.id
        let allowed = c.databaseId != 0 && !current && session.canSwitchChannelGroup(from: c.channelGroup, to: g)
        return Button(action: { session.setChannelGroup(c, g.id) }) {
            HStack(spacing: 12) {
                Image(systemName: current ? "largecircle.fill.circle" : "circle").font(.system(size: 22)).foregroundColor(current ? Ts.accent : Ts.muted)
                Text(g.name).font(.system(size: 16, weight: .semibold)).foregroundColor(Ts.title)
                Spacer()
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.row))
            .opacity(current || allowed ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!allowed)
    }
}

/// A channel's details (Channel info).
struct ChannelInfoSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    let channelId: Int

    var body: some View {
        ZStack {
            Ts.page.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("Channel info").font(.system(size: 20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button("Done") { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                if let ch = session.channel(channelId) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(ch.displayName).font(.system(size: 22, weight: .bold)).foregroundColor(Ts.bright)
                            ForEach(ChannelInfo.rows(ch, people: session.peopleIn(channelId)), id: \.0) { k, v in
                                HStack(alignment: .top) {
                                    Text(k).font(.system(size: 14)).foregroundColor(Ts.muted).frame(width: 110, alignment: .leading)
                                    Text(v).font(.system(size: 14, weight: .semibold)).foregroundColor(Ts.title)
                                    Spacer()
                                }
                            }
                            if !ch.topic.isEmpty { block("Topic", ch.topic) }
                            if !ch.description.isEmpty { block("Description", ch.description) }
                        }
                        .padding(16)
                    }
                } else {
                    Text("That channel is gone").foregroundColor(Ts.muted).padding(40)
                    Spacer()
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { session.requestDescription(channelId) }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 11, weight: .bold)).foregroundColor(Ts.muted)
            Text(text).font(.system(size: 14)).foregroundColor(Ts.text)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .tsCard(Color.white.opacity(0.04), radius: 12, border: Color.white.opacity(0.1))
    }
}

/// The lines of the channel info window.
enum ChannelInfo {
    static func rows(_ ch: ServerModel.Channel, people: Int) -> [(String, String)] {
        var out = [(String, String)]()
        out.append(("Kind", ch.permanent ? "Permanent" : (ch.semiPermanent ? "Semi-permanent" : "Temporary")))
        out.append(("Sound", (ch.codec == 5 ? "Opus music" : "Opus voice") + ", quality \(ch.codecQuality)"))
        out.append(("People", ch.maxClients < 0 ? "\(people)" : "\(people) of \(ch.maxClients)"))
        out.append(("Password", ch.hasPassword ? "Yes" : "No"))
        if ch.isDefault { out.append(("Default", "People join here when they connect")) }
        if ch.neededTalkPower > 0 { out.append(("Talk power", "\(ch.neededTalkPower) needed to talk")) }
        out.append(("Number", "\(ch.id)"))
        return out
    }
}
