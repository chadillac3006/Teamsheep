import SwiftUI

/// Which camera is shared.
enum CameraChoice: Int { case front, back, both }

/// "Go live": what to share and how (the PC app's Basic and Advanced settings).
struct ShareSheet: View {
    enum What: String, Identifiable { case camera, screen; var id: String { rawValue } }

    @Environment(\.presentationMode) private var presentation
    @State var what: What
    @Binding var options: ShareOptions
    let start: (What, CameraChoice) -> Void
    @State private var camera = CameraChoice.front

    init(what: What, options: Binding<ShareOptions>, start: @escaping (What, CameraChoice) -> Void) {
        _what = State(initialValue: what)
        _options = options
        self.start = start
    }

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(tr(what == .camera ? "Share your camera" : "Share your screen")).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button(action: { presentation.wrappedValue.dismiss() }) {
                        Image(systemName: "xmark").font(.ts(18, weight: .semibold)).foregroundColor(Ts.muted)
                    }
                    .accessibilityLabel(tr("Close"))
                }
                .padding(16).background(Ts.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(tr("Everyone in your channel can watch")).font(.ts(14)).foregroundColor(Ts.muted)
                        heading("What")
                        segmented(["Camera", "Screen"], selected: what == .camera ? 0 : 1) { what = $0 == 0 ? .camera : .screen }
                        if what == .camera {
                            heading("Camera")
                            segmented(["Front", "Back", "Both"], selected: camera.rawValue, disabled: DualCamera.supported ? [] : [2]) {
                                camera = CameraChoice(rawValue: $0) ?? .front
                            }
                            Text(tr(FloatingCamera.supported ? "While you use other apps, the camera goes on in a small floating window. Closing the window pauses it."
                                    : "While you use other apps, iOS turns the camera off: your stream is paused until you come back.")).font(.ts(13)).foregroundColor(Ts.muted)
                            if camera == .both {
                                Text(tr("The back camera big, the front one small in the corner. Swap switches them.")).font(.ts(13)).foregroundColor(Ts.muted)
                            } else if !DualCamera.supported {
                                Text(tr("This phone can't use both cameras at the same time.")).font(.ts(13)).foregroundColor(Ts.muted)
                            }
                        }
                        heading("Resolution")
                        segmented(ShareOptions.heights.map { $0 == 0 ? "Source" : "\($0)p" }, selected: ShareOptions.heights.firstIndex(of: options.height) ?? 1) {
                            options.height = ShareOptions.heights[$0]
                            options.bitrateKbps = ShareOptions.suggestedKbps(height: options.height, fps: options.fps)
                        }
                        Text(tr(what == .screen ? "Source sends the screen as it is. A lower number shrinks it." : "Source uses the camera's biggest picture."))
                            .font(.ts(13)).foregroundColor(Ts.muted)
                        heading("Frame rate")
                        segmented(ShareOptions.rates.map { "\($0) fps" }, selected: ShareOptions.rates.firstIndex(of: options.fps) ?? 2) {
                            options.fps = ShareOptions.rates[$0]
                            options.bitrateKbps = ShareOptions.suggestedKbps(height: options.height, fps: options.fps)
                        }
                        HStack {
                            heading("Bitrate")
                            Text("\(options.bitrateKbps) Kbps").font(.ts(14, weight: .bold)).foregroundColor(Ts.title)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Ts.info))
                        }
                        Slider(value: Binding(get: { Double(options.bitrateKbps) }, set: { options.bitrateKbps = Int($0 / 100) * 100 }), in: 500...10000, step: 100).tint(Ts.accent)
                        HStack {
                            heading("Viewer limit")
                            Spacer()
                            stepButton("minus") { options.viewerLimit = max(0, options.viewerLimit - 1) }
                            Text(options.viewerLimit == 0 ? tr("None") : "\(options.viewerLimit)").font(.ts(16, weight: .bold)).foregroundColor(Ts.title).frame(minWidth: 50)
                            stepButton("plus") { options.viewerLimit = min(99, options.viewerLimit + 1) }
                        }
                        if what == .screen {
                            Button(action: { options.shareAudio.toggle() }) {
                                HStack(spacing: 14) {
                                    Image(systemName: options.shareAudio ? "checkmark.square.fill" : "square")
                                        .font(.ts(26)).foregroundColor(options.shareAudio ? Ts.accent : Ts.muted)
                                    Text(tr("Phone sound")).font(.ts(18, weight: .bold)).foregroundColor(Ts.title)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                            Text(tr("Viewers hear what your phone plays, such as a video or a game. Some apps don't allow it and stay silent. The channel's voices aren't included."))
                                .font(.ts(13)).foregroundColor(Ts.muted)
                        }
                        if what == .camera {
                            Button(action: { options.cameraSound.toggle() }) {
                                HStack(spacing: 14) {
                                    Image(systemName: options.cameraSound ? "checkmark.square.fill" : "square")
                                        .font(.ts(26)).foregroundColor(options.cameraSound ? Ts.accent : Ts.muted)
                                    Text(tr("Stream sound")).font(.ts(18, weight: .bold)).foregroundColor(Ts.title)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                            Text(tr(options.cameraSound
                                 ? "Viewers hear your microphone with the picture. It goes quiet while your microphone is muted and while you talk in the channel, so you're not heard twice."
                                 : "No sound with the picture: talk in the channel as usual."))
                                .font(.ts(13)).foregroundColor(Ts.muted)
                        }
                        heading("Privacy")
                        segmented(["Public", "Contacts", "Private"], selected: 0, disabled: [1, 2]) { _ in }
                        heading("Connection mode")
                        segmented(["P2P", "Server"], selected: 0, disabled: [1]) { _ in }
                        Text(tr("Only public, peer to peer sharing works today: TeamSpeak's servers don't offer the others yet, and the app doesn't know how they are asked for."))
                            .font(.ts(13)).foregroundColor(Ts.muted)
                        HStack {
                            Spacer()
                            Button(tr("Cancel")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.muted).padding(.trailing, 16)
                            Button(action: { presentation.wrappedValue.dismiss(); start(what, camera) }) {
                                Text(tr("Go live")).font(.ts(17, weight: .bold)).foregroundColor(.white)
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
        .tsScheme()
    }

    private func heading(_ t: String) -> some View {
        Text(tr(t)).font(.ts(18, weight: .bold)).foregroundColor(Ts.title)
    }

    private func stepButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).foregroundColor(Ts.title).frame(width: 40, height: 36)
                .background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
        }
        .accessibilityLabel(tr(icon == "plus" ? "More viewers" : "Fewer viewers"))
    }

    private func segmented(_ items: [String], selected: Int, disabled: Set<Int> = [], _ pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { i in
                Button(action: { if !disabled.contains(i) { pick(i) } }) {
                    Text(tr(items[i])).font(.ts(15, weight: .bold))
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
