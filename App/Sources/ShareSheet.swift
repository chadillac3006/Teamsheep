import SwiftUI

/// "Go live": what to share and how (the PC app's Basic and Advanced settings).
struct ShareSheet: View {
    enum What: String, Identifiable { case camera, screen; var id: String { rawValue } }

    @Environment(\.presentationMode) private var presentation
    @State var what: What
    @Binding var options: ShareOptions
    let start: (What, Bool) -> Void
    @State private var front = true

    init(what: What, options: Binding<ShareOptions>, start: @escaping (What, Bool) -> Void) {
        _what = State(initialValue: what)
        _options = options
        self.start = start
    }

    var body: some View {
        ZStack {
            Ts.page.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(what == .camera ? "Share your camera" : "Share your screen").font(.system(size: 20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button(action: { presentation.wrappedValue.dismiss() }) {
                        Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).foregroundColor(Ts.muted)
                    }
                    .accessibilityLabel("Close")
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Everyone in your channel can watch").font(.system(size: 14)).foregroundColor(Ts.muted)
                        heading("What")
                        segmented(["Camera", "Screen"], selected: what == .camera ? 0 : 1) { what = $0 == 0 ? .camera : .screen }
                        if what == .camera {
                            heading("Camera")
                            segmented(["Front", "Back"], selected: front ? 0 : 1) { front = $0 == 0 }
                        }
                        heading("Resolution")
                        segmented(ShareOptions.heights.map { $0 == 0 ? "Source" : "\($0)p" }, selected: ShareOptions.heights.firstIndex(of: options.height) ?? 1) {
                            options.height = ShareOptions.heights[$0]
                            options.bitrateKbps = ShareOptions.suggestedKbps(height: options.height, fps: options.fps)
                        }
                        Text(what == .screen ? "Source sends the screen as it is. A lower number shrinks it." : "Source uses the camera's biggest picture.")
                            .font(.system(size: 13)).foregroundColor(Ts.muted)
                        heading("Frame rate")
                        segmented(ShareOptions.rates.map { "\($0) fps" }, selected: ShareOptions.rates.firstIndex(of: options.fps) ?? 2) {
                            options.fps = ShareOptions.rates[$0]
                            options.bitrateKbps = ShareOptions.suggestedKbps(height: options.height, fps: options.fps)
                        }
                        HStack {
                            heading("Bitrate")
                            Text("\(options.bitrateKbps) Kbps").font(.system(size: 14, weight: .bold)).foregroundColor(Ts.title)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x1E3A5F)))
                        }
                        Slider(value: Binding(get: { Double(options.bitrateKbps) }, set: { options.bitrateKbps = Int($0 / 100) * 100 }), in: 500...10000, step: 100).tint(Ts.accent)
                        HStack {
                            heading("Viewer limit")
                            Spacer()
                            stepButton("minus") { options.viewerLimit = max(0, options.viewerLimit - 1) }
                            Text(options.viewerLimit == 0 ? "None" : "\(options.viewerLimit)").font(.system(size: 16, weight: .bold)).foregroundColor(Ts.title).frame(minWidth: 50)
                            stepButton("plus") { options.viewerLimit = min(99, options.viewerLimit + 1) }
                        }
                        if what == .screen {
                            Button(action: { options.shareAudio.toggle() }) {
                                HStack(spacing: 14) {
                                    Image(systemName: options.shareAudio ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 26)).foregroundColor(options.shareAudio ? Ts.accent : Ts.muted)
                                    Text("Share the phone's sound").font(.system(size: 18, weight: .bold)).foregroundColor(Ts.title)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                            Text("What apps play on the phone goes to the viewers with the picture. Your microphone and the channel's voices are not included.")
                                .font(.system(size: 13)).foregroundColor(Ts.muted)
                        }
                        heading("Privacy")
                        segmented(["Public", "Contacts", "Private"], selected: 0, disabled: [1, 2]) { _ in }
                        heading("Connection mode")
                        segmented(["P2P", "Server"], selected: 0, disabled: [1]) { _ in }
                        Text("Only public, peer to peer sharing works today: TeamSpeak's servers don't offer the others yet, and the app doesn't know how they are asked for.")
                            .font(.system(size: 13)).foregroundColor(Ts.muted)
                        HStack {
                            Spacer()
                            Button("Cancel") { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.muted).padding(.trailing, 16)
                            Button(action: { presentation.wrappedValue.dismiss(); start(what, front) }) {
                                Text("Go live").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                                    .padding(.horizontal, 28).padding(.vertical, 12)
                                    .background(Capsule().fill(Ts.accentFill))
                            }
                        }
                        .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                }
                .background(Ts.panel)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 18, weight: .bold)).foregroundColor(Ts.title)
    }

    private func stepButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).foregroundColor(Ts.title).frame(width: 40, height: 36)
                .background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
        }
        .accessibilityLabel(icon == "plus" ? "More viewers" : "Fewer viewers")
    }

    private func segmented(_ items: [String], selected: Int, disabled: Set<Int> = [], _ pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { i in
                Button(action: { if !disabled.contains(i) { pick(i) } }) {
                    Text(items[i]).font(.system(size: 15, weight: .bold))
                        .foregroundColor(selected == i ? .white : (disabled.contains(i) ? Ts.muted.opacity(0.4) : Ts.muted))
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(selected == i ? Ts.accentFill : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4).background(RoundedRectangle(cornerRadius: 12).fill(Ts.input))
    }
}
