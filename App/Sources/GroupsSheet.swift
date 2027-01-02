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
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(session.liveClient(clientId)?.nickname ?? "Groups").font(.ts(20, weight: .bold)).foregroundColor(Ts.title).lineLimit(1)
                    Spacer()
                    Button(tr("Done")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                if let c = session.liveClient(clientId) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if c.databaseId == 0 {
                                Text(tr("This person's server number isn't known yet, so groups can't be changed.")).font(.ts(13)).foregroundColor(Ts.muted)
                            }
                            Text(Tr.upper("Server groups")).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted)
                            ForEach(session.serverGroupChoices(), id: \.group.id) { choice in serverRow(c, choice) }
                            Text(tr("Channel group in %1$@", session.channel(c.channel)?.displayName ?? tr("Channel")).uppercased())
                                .font(.ts(11, weight: .bold)).foregroundColor(Ts.muted).padding(.top, 8)
                            ForEach(session.channelGroupChoices(), id: \.id) { g in channelRow(c, g) }
                            Text(tr("The server decides whether you may.")).font(.ts(12)).foregroundColor(Ts.muted)
                        }
                        .padding(16)
                    }
                } else {
                    Text(tr("They left the server")).foregroundColor(Ts.muted).padding(40)
                    Spacer()
                }
            }
        }
        .tsScheme()
    }

    private func serverRow(_ c: ServerModel.Client, _ choice: ServerModel.GroupChoice) -> some View {
        let member = c.serverGroups.contains(choice.group.id)
        let allowed = c.databaseId != 0 && (member ? choice.canRemove : choice.canAdd)
        return Button(action: { session.setServerGroup(c, choice.group.id, member: !member) }) {
            HStack(spacing: 12) {
                Image(systemName: member ? "checkmark.square.fill" : "square").font(.ts(22)).foregroundColor(member ? Ts.accent : Ts.muted)
                Text(choice.group.name).font(.ts(16, weight: .semibold)).foregroundColor(Ts.title)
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
                Image(systemName: current ? "largecircle.fill.circle" : "circle").font(.ts(22)).foregroundColor(current ? Ts.accent : Ts.muted)
                Text(g.name).font(.ts(16, weight: .semibold)).foregroundColor(Ts.title)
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
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(tr("Channel info")).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button(tr("Done")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                if let ch = session.channel(channelId) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(ch.displayName).font(.ts(22, weight: .bold)).foregroundColor(Ts.bright)
                            ForEach(ChannelInfo.rows(ch, people: session.peopleIn(channelId)), id: \.0) { k, v in
                                HStack(alignment: .top) {
                                    Text(tr(k)).font(.ts(14)).foregroundColor(Ts.muted).frame(width: 110, alignment: .leading)
                                    Text(v).font(.ts(14, weight: .semibold)).foregroundColor(Ts.title)
                                    Spacer()
                                }
                            }
                            if session.phase == .connected, session.mayJoin(ch) {
                                StartChannelButton(channel: ch).font(.ts(15, weight: .semibold)).foregroundColor(Ts.accent)
                                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                    .tsCard(Ts.popField, radius: 12, border: Ts.popEdge)
                            }
                            if !ch.topic.isEmpty { block("Topic", ch.topic) }
                            if !ch.description.isEmpty { block("Description", ch.description) }
                        }
                        .padding(16)
                    }
                } else {
                    Text(tr("That channel is gone")).foregroundColor(Ts.muted).padding(40)
                    Spacer()
                }
            }
        }
        .tsScheme()
        .onAppear { session.requestDescription(channelId) }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Tr.upper(title)).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted)
            Text(text).font(.ts(14)).foregroundColor(Ts.text)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .tsCard(Ts.popField, radius: 12, border: Ts.popEdge)
    }
}

/// The lines of the channel info window.
enum ChannelInfo {
    static func rows(_ ch: ServerModel.Channel, people: Int) -> [(String, String)] {
        var out = [(String, String)]()
        out.append(("Type", tr(ch.permanent ? "Permanent" : (ch.semiPermanent ? "Semi-permanent" : "Temporary"))))
        out.append(("Sound", tr(ch.codec == 5 ? "Opus Music" : "Opus Voice") + ", " + tr("Quality: %1$@", "\(ch.codecQuality)")))
        out.append(("People", ch.maxClients < 0 ? "\(people)" : "\(people) / \(ch.maxClients)"))
        out.append(("Password", tr(ch.hasPassword ? "Yes" : "No")))
        if ch.isDefault { out.append(("Default", tr("People join here when they connect"))) }
        if ch.neededTalkPower > 0 { out.append(("Needed talk power", "\(ch.neededTalkPower)")) }
        out.append(("Number", "\(ch.id)"))
        return out
    }
}
