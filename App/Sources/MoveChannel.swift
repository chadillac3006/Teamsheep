import SwiftUI
import TSProto

/// Where a channel can go: below another one, or inside it.
enum ChannelMove {
    enum Spot: Equatable { case top, below(Int), inside(Int) }

    struct Row: Identifiable, Equatable {
        let id: Int
        let name: String
        let depth: Int
        let isSelf: Bool
        let open: Bool     // it can take the channel (not the channel itself, nor anything inside it)
    }

    static func rows(_ tree: [ServerModel.Node], moving id: Int) -> [Row] {
        func walk(_ nodes: [ServerModel.Node], _ depth: Int, _ within: Bool) -> [Row] {
            nodes.flatMap { n -> [Row] in
                let own = n.channel.id == id
                let shut = within || own
                return [Row(id: n.channel.id, name: n.channel.displayName, depth: depth, isSelf: own, open: !shut)] + walk(n.children, depth + 1, shut)
            }
        }
        return walk(tree, 0, false)
    }

    /// The parent and the channel it comes after (0: first) for a spot; nil when it can't go there or is there already.
    static func place(_ spot: Spot, of channel: ServerModel.Channel, in tree: [ServerModel.Node]) -> (parent: Int, after: Int)? {
        func find(_ id: Int, _ nodes: [ServerModel.Node]) -> ServerModel.Node? {
            for n in nodes { if n.channel.id == id { return n }; if let f = find(id, n.children) { return f } }
            return nil
        }
        var out: (parent: Int, after: Int)
        switch spot {
        case .top: out = (0, 0)
        case .below(let id):
            guard id != channel.id, let n = find(id, tree) else { return nil }
            out = (n.channel.parent, id)
        case .inside(let id):
            guard id != channel.id, let n = find(id, tree) else { return nil }
            out = (id, n.children.last { $0.channel.id != channel.id }?.channel.id ?? 0)
        }
        // Not into itself or something inside it
        if let own = find(channel.id, tree), out.parent == channel.id || find(out.parent, own.children) != nil { return nil }
        if out.parent == channel.parent, out.after == channel.order { return nil }
        return out
    }
}

/// Puts a channel somewhere else (hold a channel with admin functions on; the server decides who may).
struct MoveChannelSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    let channel: ServerModel.Channel

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(tr("Move %1$@", channel.displayName)).font(.ts(18, weight: .bold)).foregroundColor(Ts.title).lineLimit(1)
                    Spacer()
                    Button(tr("Cancel")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.muted)
                }
                .padding(16).background(Ts.header)
                Text(tr("Choose where it goes: below another channel, or inside it. Its sub-channels go with it."))
                    .font(.ts(13)).foregroundColor(Ts.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 12)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        HStack { Text(tr("Top level")).font(.ts(14, weight: .semibold)).foregroundColor(Ts.title); Spacer(); chip("Here", .top) }
                            .padding(.horizontal, 12).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 8).fill(Ts.card))
                        ForEach(ChannelMove.rows(session.tree, moving: channel.id)) { r in
                            HStack(spacing: 8) {
                                Text(r.name).font(.ts(14, weight: .semibold)).foregroundColor(r.isSelf ? Ts.accent : Ts.title).lineLimit(1)
                                Spacer(minLength: 4)
                                if r.open { chip("Below", .below(r.id)); chip("Inside", .inside(r.id)) }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Ts.card))
                            .opacity(r.open || r.isSelf ? 1 : 0.5)
                            .padding(.leading, CGFloat(r.depth) * 15)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .tsScheme()
    }

    @ViewBuilder private func chip(_ title: String, _ spot: ChannelMove.Spot) -> some View {
        if ChannelMove.place(spot, of: channel, in: session.tree) != nil {
            Button(action: { session.moveChannel(channel, to: spot); presentation.wrappedValue.dismiss() }) {
                Text(tr(title)).font(.ts(13, weight: .bold)).foregroundColor(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7).background(Capsule().fill(Ts.accentFill))
            }
            .buttonStyle(.plain)
        }
    }
}
