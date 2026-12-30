import SwiftUI
import TSProto

/// The bar at the top: the app's name and the buttons (leave, servers, settings).
struct AppHeader<Right: View>: View {
    /// What goes in place of the app's name (the microphone, sound and share buttons).
    var instead: AnyView?
    @ViewBuilder var right: () -> Right

    init(instead: AnyView? = nil, @ViewBuilder right: @escaping () -> Right) { self.instead = instead; self.right = right }

    var body: some View {
        VStack(spacing: 0) {
            if let instead = instead {
                HStack(spacing: 2) { instead; Spacer(minLength: 0); right() }
                .padding(.leading, 10).padding(.trailing, 4)
                .frame(height: 48)
                .background(Ts.header)
            } else {
            HStack(spacing: 8) {
                Image("HeaderIcon").resizable().frame(width: 24, height: 24).cornerRadius(5)
                Text(tr("Teamsheep")).font(.ts(16, weight: .bold)).foregroundColor(Ts.bright).lineLimit(1).minimumScaleFactor(0.6)
                Spacer()
                right()
            }
            .padding(.leading, 16).padding(.trailing, 4)
            .frame(height: Ts.size(44))
            .background(Ts.header)
            }
            Rectangle().fill(Ts.hairline).frame(height: 1)
        }
    }
}

struct HeaderButton: View {
    let icon: String
    let label: String
    var tint: Color = Ts.text
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.ts(18)).foregroundColor(tint).frame(width: 40, height: 40)
        }
        .accessibilityLabel(tr(label))
    }
}

private struct RoundButtonSize: EnvironmentKey { static let defaultValue: CGFloat = 48 }
extension EnvironmentValues {
    /// How wide the round buttons are (smaller in the header).
    var roundButtonSize: CGFloat {
        get { self[RoundButtonSize.self] }
        set { self[RoundButtonSize.self] = newValue }
    }
}

/// A round control (microphone, sound, share, talk).
struct RoundButton: View {
    let icon: String
    let label: String
    var fill: Color = Ts.button
    var border: Color = Ts.buttonBorder
    var tint: Color = Ts.text
    @Environment(\.roundButtonSize) private var side
    var body: some View {
        ZStack {
            Circle().fill(fill)
            Circle().stroke(border, lineWidth: 1)
            Image(systemName: icon).font(.system(size: side * 0.4)).foregroundColor(tint)   // the circle keeps its size, so the row always fits
        }
        .frame(width: side, height: side)
        .contentShape(Circle())
        .accessibilityLabel(tr(label))
    }
}

/// Hold to talk: down while touched.
struct TalkButton: View {
    @EnvironmentObject var session: Session
    /// Goes back by itself when iOS takes the touch away (a call, a gesture), so the microphone can't stay open.
    @GestureState private var held = false
    var body: some View {
        RoundButton(icon: "person.wave.2.fill", label: "Hold to talk",
                    fill: session.pushing ? Ts.talking.opacity(0.2) : Ts.button,
                    border: session.pushing ? Ts.talking : Ts.buttonBorder,
                    tint: session.pushing ? Ts.talking : Ts.text)
            .gesture(DragGesture(minimumDistance: 0).updating($held) { _, now, _ in now = true })
            .onChange(of: held) { session.setPushing($0) }
            .onDisappear { if held || session.pushing { session.setPushing(false) } }   // the phone was turned while holding it
    }
}

/// Hold to whisper: only the whisper list hears it.
struct WhisperButton: View {
    @EnvironmentObject var session: Session
    /// Goes back by itself when iOS takes the touch away (a call, a gesture), so the microphone can't stay open.
    @GestureState private var held = false
    var body: some View {
        RoundButton(icon: "ear.fill", label: "Hold to whisper",
                    fill: session.whispering ? Ts.whisper.opacity(0.25) : Ts.button,
                    border: session.whispering ? Ts.whisper : Ts.whisper.opacity(0.5), tint: Ts.whisper)
            .gesture(DragGesture(minimumDistance: 0).updating($held) { _, now, _ in now = true })
            .onChange(of: held) { session.setWhispering($0) }
            .onDisappear { if held || session.whispering { session.setWhispering(false) } }   // the phone was turned while holding it
    }
}

struct ControlsBar: View {
    /// In a row in their own box, one under the other (a phone held sideways), or small in the header.
    enum Shape { case bar, column, header }

    @EnvironmentObject var session: Session
    @ObservedObject var streams: StreamEngine
    var shape = Shape.bar
    @State private var box = PickerBox()
    @State private var sheet: ShareSheet.What?
    @State private var pick = false

    var body: some View {
        arranged
            .overlay(BroadcastPicker(box: box).frame(width: 1, height: 1).opacity(0.02), alignment: .bottomTrailing)
            // iOS's own sheet comes once ours is gone: two can't be shown at a time
            .sheet(item: $sheet, onDismiss: { if pick { pick = false; choose() } }) { what in
                ShareSheet(what: what, options: $streams.options) { w, camera in start(w, camera) }
            }
    }

    @ViewBuilder private var arranged: some View {
        switch shape {
        case .bar:
            HStack { buttons }.padding(12).tsCard()
        case .column:
            // Not in a scroll view: scrolling would take the finger off the talk button
            VStack(spacing: 0) { buttons }
                .environment(\.roundButtonSize, streams.cameraOn || session.canWhisper ? 36 : 44)
                .padding(.horizontal, 8).padding(.vertical, 4).tsCard()
        case .header:
            HStack(spacing: 4) { buttons }.environment(\.roundButtonSize, 36)
        }
    }

    /// Spread out in the bar and the column, side by side in the header.
    @ViewBuilder private var gap: some View { if shape != .header { Spacer(minLength: 0) } }

    /// The header has room for five; there, whispering and turning the camera round are in `ControlsNotes`.
    @ViewBuilder private var buttons: some View {
        gap
        Button(action: { session.setInputMuted(!session.inputMuted) }) {
            RoundButton(icon: session.inputMuted ? "mic.slash.fill" : "mic.fill", label: "Microphone",
                        fill: session.inputMuted ? Ts.redButton : Ts.button,
                        border: session.inputMuted ? Ts.redButton : Ts.buttonBorder,
                        tint: session.inputMuted ? .white : Ts.text)
        }
        gap
        Button(action: { session.setDeafened(!session.deafened) }) {
            RoundButton(icon: session.deafened ? "speaker.slash.fill" : "speaker.wave.2.fill", label: "Sound",
                        fill: session.deafened ? Ts.redButton : Ts.button,
                        border: session.deafened ? Ts.redButton : Ts.buttonBorder,
                        tint: session.deafened ? .white : Ts.text)
        }
        gap
        Button(action: { share() }) {
            RoundButton(icon: "rectangle.on.rectangle", label: "Share your screen",
                        fill: streams.sharing ? Ts.share : Ts.button,
                        border: streams.sharing ? Ts.share : Ts.buttonBorder,
                        tint: streams.sharing ? .white : Ts.text)
        }
        gap
        Button(action: camera) {
            RoundButton(icon: "video.fill", label: "Camera",
                        fill: streams.cameraOn ? Ts.share : Ts.button,
                        border: streams.cameraOn ? Ts.share : Ts.buttonBorder,
                        tint: streams.cameraOn ? .white : Ts.text)
        }
        if streams.cameraOn, shape != .header {
            gap
            Button(action: { streams.flipCamera() }) {
                RoundButton(icon: "arrow.triangle.2.circlepath.camera", label: streams.dualCamera ? "Swap the cameras" : "Switch camera", fill: Ts.button, border: Ts.buttonBorder, tint: Ts.text)
            }
        }
        gap
        if session.canWhisper, shape != .header { WhisperButton(); gap }
        TalkButton()
        gap
    }

    private func camera() {
        if streams.sharing { streams.stopShare(note: "Sharing stopped") } else { sheet = .camera }
    }

    private func share() {
        if streams.sharing { streams.stopShare(note: "Sharing stopped") } else { sheet = .screen }
    }

    private func start(_ what: ShareSheet.What, _ camera: CameraChoice) {
        if what == .camera {
            session.prepareCamera(camera)
        } else if ScreenPart.identifier() == nil {
            streams.shareNote = "Screen sharing was left out when Teamsheep was installed. Install it again and keep the app extensions."
        } else {
            session.prepareShare()
            pick = streams.sharing
        }
    }

    /// iOS's sheet, where the person starts the recording.
    private func choose() {
        guard streams.sharing, !box.open() else { return }
        streams.shareNote = "Open Control Center, hold the recording button and choose “Teamsheep Screen”"
    }
}

/// What goes with the buttons: who hears a whisper, the camera's own controls, and how the share is doing.
struct ControlsNotes: View {
    @EnvironmentObject var session: Session
    @ObservedObject var streams: StreamEngine
    private var inHeader: Bool { session.settings.buttons.inHeader }

    var body: some View {
        if session.canWhisper || streams.cameraOn || streams.sharing || streams.shareNote != nil {
        VStack(spacing: 8) {
            if session.canWhisper {
                HStack(spacing: 8) {
                    if inHeader { WhisperButton().environment(\.roundButtonSize, 40) } else { Image(systemName: "ear.fill").foregroundColor(Ts.whisper) }
                    Text(tr("Whisper: %1$@", session.whisperNames.joined(separator: ", "))).font(.ts(13, weight: .semibold)).foregroundColor(Ts.whisper).lineLimit(1)
                    Spacer()
                    Button(action: { session.clearWhisperList() }) { Image(systemName: "xmark.circle.fill").foregroundColor(Ts.whisper) }
                        .accessibilityLabel(tr("Stop whispering"))
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Ts.whisper.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Ts.whisper.opacity(0.35), lineWidth: 1))
            }
            if streams.cameraOn { CameraBar(streams: streams, flip: inHeader) }
            if streams.sharing || streams.shareNote != nil {
                HStack(spacing: 6) {
                    Image(systemName: "circle.fill").font(.ts(8)).foregroundColor(streams.shareLive && !streams.sharePaused ? Ts.green : Ts.amber)
                    Text(ShareLine.text(streams))
                        .font(.ts(13)).foregroundColor(Ts.muted)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }
        }
        }
    }
}

extension View {
    /// Pulling the list down takes the keyboard along, as in iOS's own apps (iOS 16 and later).
    @ViewBuilder func pullsKeyboardDown() -> some View {
        if #available(iOS 16.0, *) { scrollDismissesKeyboard(.interactively) } else { self }
    }
}

/// What the row under the buttons says about our share.
enum ShareLine {
    static func text(_ s: StreamEngine) -> String {
        if let note = s.shareNote { return Tr.said(note) }
        guard s.shareLive else { return tr("Starting…") }
        let what = tr(s.dualCamera ? "Sharing your cameras" : (s.cameraOn ? "Sharing your camera" : "Sharing your screen"))
        return what + " · " + (s.sharePaused ? tr("paused for viewers") : tr("%1$@ watching", "\(s.viewerCount)"))
    }
}

struct ViewSwitch: View {
    @Binding var chat: Bool
    let unread: Bool

    var body: some View {
        HStack(spacing: 4) {
            tab("Channels", active: !chat, dot: false) { chat = false }
            tab("Chat", active: chat, dot: unread && !chat) { chat = true }
        }
        .padding(4)
        .tsCard(radius: 10)
    }

    private func tab(_ title: String, active: Bool, dot: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(tr(title)).font(.ts(14, weight: .semibold)).foregroundColor(active ? Ts.bright : Ts.tab)
                if dot { Circle().fill(Ts.red).frame(width: 8, height: 8) }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Ts.selected : Color.clear))
        }
        .buttonStyle(.plain)
    }
}

/// A box with a header strip, as WebTS draws it.
struct Panel<Header: View, Content: View>: View {
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            HStack { header() }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Ts.card)
            Rectangle().fill(Ts.separator).frame(height: 1)
            content()
        }
        .background(Ts.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Ts.hairline, lineWidth: 1))
    }
}

struct AvatarView: View {
    var talking = false
    var size: CGFloat = 24
    var client: ServerModel.Client?
    var body: some View {
        let size = Ts.size(self.size)
        return ZStack(alignment: .bottom) {
            Circle().fill(Ts.avatar)
            Image(systemName: "person.fill").resizable().scaledToFit()
                .foregroundColor(Ts.placeholder).frame(width: size * 0.62, height: size * 0.62).padding(.bottom, size * 0.08)
            if let c = client, let f = ServerFile.avatar(c) { ServerImage(file: f).frame(width: size, height: size) }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Ts.green, lineWidth: talking ? 2.5 : 2))
    }
}

struct TagLabel: View {
    let text: String
    let color: Color
    let border: Color
    var body: some View {
        Text(text).font(.ts(10, weight: .bold)).foregroundColor(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(border, lineWidth: 1))
    }
}

/// A server group's icon: TeamSpeak's own are shields by colour (the server's own pictures aren't loaded yet).
struct GroupBadge: View {
    let id: Int64
    var size: CGFloat = 14
    var color: Color? {
        switch id {
        case 100: return Color(hex: 0x22C55E)
        case 200: return Color(hex: 0x3B82F6)
        case 300: return Color(hex: 0xEF4444)
        case 500: return Color(hex: 0x94A3B8)
        case 600: return Color(hex: 0xEAB308)
        default: return nil
        }
    }
    var body: some View {
        if let c = color { Image(systemName: "shield.fill").font(.ts(size)).foregroundColor(c) }
        else if id > Pictures.builtinIconMax, let f = ServerFile.icon(id) { ServerImage(file: f).frame(width: size, height: size) }
    }
}
