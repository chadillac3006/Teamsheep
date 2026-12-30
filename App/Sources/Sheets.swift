import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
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
    @State private var groups = false

    var body: some View {
        let me = client.id == session.ownId
        ZStack {
            LinearGradient(colors: [Ts.popTop, Ts.popBottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 16) {
                        AvatarView(talking: client.talking, size: 64, client: client)
                            .overlay(Circle().stroke(Ts.accent.opacity(0.9), lineWidth: 3).frame(width: 66, height: 66))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(client.nickname).font(.ts(24, weight: .bold)).foregroundColor(Ts.bright).lineLimit(2)
                            if !client.platform.isEmpty { Text(client.platform + (client.version.isEmpty ? "" : " · " + client.version)).font(.ts(12)).foregroundColor(Ts.muted) }
                            if client.away { Text(tr("Away") + (client.awayMessage.isEmpty ? "" : ": " + client.awayMessage)).font(.ts(12)).foregroundColor(Ts.afk) }
                        }
                        Spacer()
                        Button(action: { presentation.wrappedValue.dismiss() }) {
                            Image(systemName: "xmark").font(.ts(18, weight: .semibold)).foregroundColor(Ts.muted).padding(8).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(tr("Close"))
                    }
                    .padding(.top, 8)

                    if !me {
                        // Only their voice: the phone's own volume and a stream's sound are not touched
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(tr("Volume for you")).font(.ts(20, weight: .bold)).foregroundColor(Ts.bright)
                                Spacer()
                                Text("\(Int(volume * 100))%").font(.ts(15, weight: .bold)).foregroundColor(Ts.sender)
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
                            Text(tr("Changes only this person's voice. The stream's sound and the phone's volume stay as they are."))
                                .font(.ts(12)).foregroundColor(Ts.muted)
                        }
                        .padding(16).tsCard(Ts.popField, radius: 16, border: Ts.popEdge)

                        HStack(spacing: 12) {
                            tile("Poke", icon: "bell.fill", tint: Ts.accent) { poking.toggle() }
                            tile(session.whisperList.contains(client.id) ? "Stop whispering" : "Whisper", icon: "ear.fill", tint: Ts.whisper) { session.toggleWhisperTarget(client) }
                            tile("Chat", icon: "text.bubble.fill", tint: Ts.accent) { session.openPrivate(client.id); presentation.wrappedValue.dismiss(); openChat() }
                            if client.streaming && client.channel == session.ownChannelId {
                                tile("Watch", icon: "video.fill", tint: Ts.green) { presentation.wrappedValue.dismiss(); session.watch(client.id) }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)       // all as high as the highest
                        ConnectionInfoCard(clientId: client.id)
                        if session.settings.adminTools { adminSection }
                        if poking {
                            HStack {
                                TextField("", text: $pokeText)
                                    .foregroundColor(Ts.typed)
                                    .placeholder(when: pokeText.isEmpty) { Text(tr("Message (optional)")).foregroundColor(Ts.placeholder) }
                                    .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                                Button(tr(poked ? "Sent" : "Send")) { session.poke(client, pokeText); poked = true; pokeText = "" }
                                    .foregroundColor(.white).padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Ts.accentFill))
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .tsScheme()
        .onAppear { volume = Double(session.volumes[client.uid] ?? 1) }
        .sheet(isPresented: $groups) { GroupsSheet(clientId: client.id).environmentObject(session) }
    }

    @State private var reason = ""

    private var adminSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Tr.upper("Admin")).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted)
            TextField("", text: $reason)
                .foregroundColor(Ts.typed)
                .placeholder(when: reason.isEmpty) { Text(tr("Reason (optional)")).foregroundColor(Ts.placeholder) }
                .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
            Button(action: { groups = true }) {
                HStack { Image(systemName: "person.3.fill").frame(width: 24); Text(tr("Groups")); Spacer(); Image(systemName: "chevron.right").foregroundColor(Ts.muted) }
                    .foregroundColor(Ts.text).padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.row))
            }
            .buttonStyle(.plain)
            adminButton("Move to my channel", "arrow.right.circle") { session.moveHere(client) }
            adminButton(tr("Kick") + ": " + tr("From the channel (into the default channel)"), "person.fill.xmark") { session.kick(client, fromServer: false, reason: reason) }
            adminButton(tr("Kick") + ": " + tr("From the server"), "xmark.octagon") { session.kick(client, fromServer: true, reason: reason) }
            Menu {
                Button(tr("1 hour")) { session.ban(client, seconds: 3600, reason: reason) }
                Button(tr("1 day")) { session.ban(client, seconds: 86400, reason: reason) }
                Button(tr("Permanently"), role: .destructive) { session.ban(client, seconds: 0, reason: reason) }
            } label: {
                HStack { Image(systemName: "hand.raised.fill").frame(width: 24); Text(tr("Ban")); Spacer() }
                    .foregroundColor(Ts.redText).padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.row))
            }
            Text(tr("The server decides whether you may.")).font(.ts(12)).foregroundColor(Ts.muted)
        }
        .padding(16).tsCard(Ts.popField, radius: 16, border: Ts.popEdge)
    }

    private func adminButton(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: { run(); presentation.wrappedValue.dismiss() }) {
            HStack { Image(systemName: icon).frame(width: 24); Text(tr(title)); Spacer() }
                .foregroundColor(Ts.text).padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.row))
        }
        .buttonStyle(.plain)
    }

    private func tile(_ title: String, icon: String, tint: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.ts(26)).foregroundColor(tint)
                Text(tr(title)).font(.ts(20, weight: .bold)).foregroundColor(Ts.bright)
                    .lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, 20)
            .tsCard(Ts.popField, radius: 16, border: Ts.popEdge)
        }
        .buttonStyle(.plain)
    }
}

/// Settings: how talking works, the screen, and about.
struct SettingsView: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    @State private var level: Float = 0
    @State private var tab: Tab
    init(tab: Tab = .general) { _tab = State(initialValue: tab) }
    @State private var query = ""
    @State private var forgot = false
    @State private var showLog = false
    @State private var showIdentities = false
    @State private var privilegeKey = ""
    @State private var keyUsed = false
    @State private var picking = false
    @State private var wallpaper = false
    @State private var relayPassword = ""
    @State private var askClear = false
    @State private var historyCleared = false
    @State private var pack = SoundPack.shared.pack
    @State private var choosingPack = false
    @State private var packNote = ""
    @State private var wallpaperFailed = false
    private struct Placing: Identifiable { let id = UUID(); let image: UIImage }
    @State private var placing: Placing?
    private let timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    enum Tab: String, CaseIterable { case general = "General", playback = "Playback", capture = "Capture", ui = "UI", advanced = "Advanced" }

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(tr("Settings")).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button(action: { presentation.wrappedValue.dismiss() }) {
                        Image(systemName: "xmark").font(.ts(18, weight: .semibold)).foregroundColor(Ts.muted)
                    }
                    .accessibilityLabel(tr("Close"))
                }
                .padding(16).background(Ts.header)
                searchField
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 22) {
                        ForEach(Tab.allCases, id: \.self) { t in
                            Button(action: { tab = t }) {
                                VStack(spacing: 8) {
                                    Text(tr(t.rawValue)).font(.ts(16, weight: .bold)).foregroundColor(tab == t ? Ts.bright : Ts.tab)
                                    Rectangle().fill(tab == t ? Ts.accent : Color.clear).frame(height: 2)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 14)
                }
                .background(Ts.panel)
                Rectangle().fill(Ts.separator).frame(height: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                            searchResults
                        } else {
                        switch tab {
                        case .general: general
                        case .playback: playback
                        case .capture: capture
                        case .ui: ui
                        case .advanced: advanced
                        }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                }
                .id(tab)      // each tab starts at its top, however far down the last one was
                .background(Ts.panel)
            }
        }
        .tsScheme()
        .sheet(isPresented: $picking) { AvatarPicker { session.setAvatar($0) } }
        .sheet(isPresented: $wallpaper) { WallpaperPicker { image in if let image = image { placing = Placing(image: image) } else { wallpaperFailed = true } } }
        .fullScreenCover(item: $placing) { p in
            PlacePictureView(image: p.image) { cut in
                placing = nil
                if let cut = cut { usePicture(cut.jpegData(compressionQuality: 0.85)) }
            }
        }
        .sheet(isPresented: $showLog) { DebugLogView() }
        .sheet(isPresented: $showIdentities) { IdentitiesSheet() }
        .onReceive(timer) { _ in if tab == .capture { level = session.micLevel } }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(Ts.muted)
            TextField("", text: $query)
                .foregroundColor(Ts.typed)
                .autocapitalization(.none).disableAutocorrection(true)
                .placeholder(when: query.isEmpty) { Text(tr("Search settings")).foregroundColor(Ts.placeholder) }
                .accessibility(identifier: "settings.search")
            if !query.isEmpty {
                Button(action: { query = "" }) { Image(systemName: "xmark.circle.fill").foregroundColor(Ts.muted) }.accessibilityLabel(tr("Close search"))
            }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
        .padding(.horizontal, 16).padding(.vertical, 8).background(Ts.panel)
    }

    private var searchResults: some View {
        let found = SettingsIndex.search(query)
        return VStack(alignment: .leading, spacing: 10) {
            if found.isEmpty {
                Text(tr("No matching settings")).font(.ts(15)).foregroundColor(Ts.muted)
            }
            ForEach(found, id: \.title) { item in
                Button(action: { tab = item.tab; query = "" }) {
                    HStack {
                        Text(tr(item.title)).font(.ts(16, weight: .semibold)).foregroundColor(Ts.title)
                        Spacer()
                        Text(tr(item.tab.rawValue)).font(.ts(13)).foregroundColor(Ts.muted)
                        Image(systemName: "chevron.right").foregroundColor(Ts.muted)
                    }
                    .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Ts.row))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Tabs

    private var general: some View {
        Group {
            heading("Profile picture")
            HStack(spacing: 16) {
                AvatarView(size: 88, client: session.ownClient)
                Button(action: { picking = true }) {
                    Text(tr("Change")).font(.ts(18, weight: .bold)).foregroundColor(Ts.bright)
                        .padding(.horizontal, 22).padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                }
                .buttonStyle(.plain)
                if session.ownClient?.avatar.isEmpty == false {
                    Button(tr("Remove")) { session.removeAvatar() }.foregroundColor(Ts.redText)
                }
            }
            if !session.avatarStatus.isEmpty { Text(Tr.said(session.avatarStatus)).font(.ts(13)).foregroundColor(Ts.muted) }
            check("Away", Binding(get: { session.away }, set: { session.setAway($0) }), "Shows you as away to the others.")
            check("Mute during phone calls", $session.settings.muteInCalls, "Your microphone and sound go off while a phone call rings or goes on, and come back on after it. A stream you share pauses.")
            check("Pause streams during calls", $session.settings.pauseStreamsInCalls, "A stream you watch stops showing and playing during a phone call, and one you share is paused for its viewers. Both carry on when it ends.")
            check("Allow joining spacer channels", $session.settings.joinSpacers, "Tapping a spacer (a divider line or title in the channel list) joins it like any channel. Some servers use one as their AFK channel. Off, spacers can't be joined by a stray tap.")
            check("Headset button is push-to-talk", $session.settings.headsetPtt, "In push-to-talk mode, press the button on your headphones to start talking and press it again to stop. Works with the screen off too. While it's on, the button doesn't play or pause music.")
            check("Check for updates", $session.settings.checkUpdates, "Once a day, Teamsheep asks GitHub whether a newer version is out, and says so on the connect screen. Nothing about you is sent.")
            historySection
            check("Show on the lock screen", $session.settings.lockScreen, "While you're connected, buttons for the microphone, the sound and disconnecting are on the lock screen and in the Dynamic Island (iOS 17 and later). Shortcuts, Control Center and the Action button have them too.")
            check("Keep the screen on", $session.settings.keepScreenOn, "The screen doesn't go dark while you're connected and the app is open. While you share or watch a stream, it stays on anyway.")
            about
        }
    }

    private var playback: some View {
        Group {
            heading("Audio in use")
            VStack(alignment: .leading, spacing: 10) {
                row("Playback", routeNames(outputs: true))
                row("Microphone", routeNames(outputs: false))
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
            heading("Voices play as")
            ForEach(VoiceEngine.PlaybackMode.allCases, id: \.self) { m in
                Button(action: { session.settings.playAs = m }) {
                    HStack(spacing: 14) {
                        Image(systemName: session.settings.playAs == m ? "largecircle.fill.circle" : "circle")
                            .font(.ts(24)).foregroundColor(session.settings.playAs == m ? Ts.accent : Ts.muted)
                        Text(tr(m.rawValue)).font(.ts(17, weight: .bold)).foregroundColor(Ts.title)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
            ForEach(playbackNotes, id: \.self) { Text(tr($0)).font(.ts(13)).foregroundColor(Ts.muted) }
            check("Use connected headphones", $session.settings.useHeadphones, "Headphones, a headset or a Bluetooth speaker play the voices while connected. Off: the phone itself always plays them.")
            HStack {
                heading("Voice volume")
                pill("\(session.settings.voiceVolumeDb) dB")
            }
            Slider(value: Binding(get: { Double(session.settings.voiceVolumeDb) }, set: { session.settings.voiceVolumeDb = Int($0) }), in: -20...12, step: 1).tint(Ts.accent)
            HStack { Text(tr("Quiet")); Spacer(); Text(tr("Loud")) }.font(.ts(14, weight: .semibold)).foregroundColor(Ts.muted)
            Rectangle().fill(Ts.separator).frame(height: 1)
            check("Sound notifications", $session.settings.soundsOn, "Short sounds when someone comes into or leaves your channel, for messages, pokes and streams, and for the microphone and sound buttons.")
            if session.settings.soundsOn {
                HStack {
                    heading("Sound volume")
                    pill("\(Int(session.settings.soundVolume * 100))%")
                }
                Slider(value: Binding(get: { Double(session.settings.soundVolume) }, set: { session.settings.soundVolume = Float($0) }), in: 0...1, step: 0.05).tint(Ts.accent)
                soundPackSection
                Button(action: { SoundPlayer.shared.play(.message, volume: session.settings.soundVolume) }) {
                    Text(tr("Play a sound")).font(.ts(16, weight: .bold)).foregroundColor(Ts.bright)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                }
                .buttonStyle(.plain)
                ForEach(SoundEvent.Category.allCases, id: \.self) { cat in
                    VStack(alignment: .leading, spacing: 8) {
                        let events = SoundEvent.allCases.filter { $0.category == cat }
                        let on = !session.settings.soundsOff.contains(cat.rawValue)
                        Button(action: {
                            if on { session.settings.soundsOff.append(cat.rawValue) } else { session.settings.soundsOff.removeAll { $0 == cat.rawValue } }
                        }) {
                            HStack(spacing: 14) {
                                Image(systemName: on ? "checkmark.square.fill" : "square").font(.ts(24)).foregroundColor(on ? Ts.accent : Ts.muted)
                                Text(tr(cat.rawValue)).font(.ts(17, weight: .bold)).foregroundColor(Ts.title)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        if on {
                            ForEach(events, id: \.self) { e in eventRow(e) }
                        }
                    }
                    .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Ts.header))
                }
            }
        }
    }

    private var soundPackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Sound pack")
            if let p = pack {
                choices(["Tones", p.name], selected: session.settings.soundPack ? 1 : 0) { session.settings.soundPack = $0 == 1 }
                Text(tr("%1$@ of %2$@ events have a sound", "\(p.files.count)", "\(SoundEvent.allCases.count)")).font(.ts(13)).foregroundColor(Ts.muted)
            }
            Text(tr("Your own sounds in place of the tones: a TeamSpeak 3, 5 or 6 sound pack, as a folder or a .zip. The files stay on this phone."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            HStack(spacing: 12) {
                Button(action: { choosingPack = true }) {
                    Text(tr(pack == nil ? "Import" : "Replace")).font(.ts(16, weight: .bold)).foregroundColor(Ts.bright)
                        .padding(.horizontal, 18).padding(.vertical, 12).background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                }
                .buttonStyle(.plain)
                if pack != nil {
                    Button(tr("Remove")) {
                        SoundPack.shared.remove(); pack = nil; packNote = ""
                        session.settings.soundPack = false
                        SoundPlayer.shared.packChanged()
                    }
                    .foregroundColor(Ts.redText)
                }
            }
            if !packNote.isEmpty { Text(tr(packNote)).font(.ts(13)).foregroundColor(Ts.amber) }
        }
        .fileImporter(isPresented: $choosingPack, allowedContentTypes: [.folder, .zip, .data]) { result in
            guard case .success(let url) = result else { return }
            packNote = "Importing…"
            DispatchQueue.global(qos: .userInitiated).async {
                let done = Result { try SoundPack.shared.importPack(from: url) }
                DispatchQueue.main.async {
                    pack = SoundPack.shared.pack
                    SoundPlayer.shared.packChanged()
                    switch done {
                    case .success(let p):
                        packNote = tr("Imported %1$@.", p.name)
                        session.settings.soundPack = true
                    case .failure(let e):
                        packNote = (e as? SoundPack.Failed)?.why ?? "That file can't be opened."
                        if pack == nil { session.settings.soundPack = false }
                    }
                }
            }
        }
    }

    /// One event: a switch for it alone, and a button that plays it.
    private func eventRow(_ e: SoundEvent) -> some View {
        let on = !session.settings.eventsOff.contains(e.rawValue)
        let heard = SoundPlayer.hasSound(e, pack: session.settings.soundPack ? pack : nil)
        return HStack(spacing: 12) {
            Button(action: {
                if on { session.settings.eventsOff.append(e.rawValue) } else { session.settings.eventsOff.removeAll { $0 == e.rawValue } }
            }) {
                HStack(spacing: 12) {
                    Image(systemName: on ? "checkmark.square.fill" : "square").font(.ts(18)).foregroundColor(on ? Ts.accent : Ts.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tr(e.title)).font(.ts(14)).foregroundColor(on && heard ? Ts.text : Ts.muted).multilineTextAlignment(.leading)
                        if !heard {
                            Text(tr(session.settings.soundPack && pack != nil ? "Not in this pack" : "Only with a sound pack")).font(.ts(11)).foregroundColor(Ts.muted)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: { SoundPlayer.shared.play(e, volume: session.settings.soundVolume) }) {
                Image(systemName: "play.circle").font(.ts(20)).foregroundColor(Ts.accent).frame(width: 36, height: 30)
            }
            .buttonStyle(.plain)
            .disabled(!heard).opacity(heard ? 1 : 0.3)
            .accessibilityLabel(tr("Listen") + ": " + tr(e.title))
        }
        .padding(.leading, 8)
    }

    private var capture: some View {
        Group {
            HStack {
                heading("Microphone volume")
                pill("\(Int(session.settings.micVolume * 100))%")
            }
            Slider(value: Binding(get: { Double(session.settings.micVolume) }, set: { session.settings.micVolume = Float($0) }), in: 0...3, step: 0.05).tint(Ts.accent)
            if session.settings.playAs == .media {
                check("Remove background noise", $session.settings.noiseRemoval, "The phone's own noise removal, echo cancellation and gain control on the microphone.")
            } else {
                Text(tr("The phone removes noise and echo from the microphone by itself while voices play like a phone call (Playback).")).font(.ts(13)).foregroundColor(Ts.muted)
            }
            check("AI noise removal", $session.settings.aiNoiseRemoval, "Also removes keyboard clicks, a fan, a TV and other noise the phone's own removal lets through, with a small neural network on the phone. Uses a little more battery.")
            heading("Activation")
            radio("Voice activation", .voice)
            radio("Push-to-talk", .push)
            radio("Continuous transmission", .always)
            Text(tr(blurb)).font(.ts(13)).foregroundColor(Ts.muted)
            heading("Level")
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Ts.input)
                    Capsule().fill(level >= session.settings.threshold && session.settings.activation == .voice ? Ts.green : Color(hex: 0x3B82F6))
                        .frame(width: g.size.width * CGFloat(min(1, level / 0.1)))
                }
            }
            .frame(height: 10)
            Text(tr("Your microphone, even while it's muted."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            if session.settings.activation == .voice {
                heading("Voice activation level")
                Slider(value: Binding(get: { Double(session.settings.threshold) }, set: { session.settings.threshold = Float($0) }), in: 0.001...0.1).tint(Ts.accent)
                HStack { heading("Delay before deactivation"); pill("\(session.settings.tailMs) ms") }
                Slider(value: Binding(get: { Double(session.settings.tailMs) }, set: { session.settings.tailMs = Int($0) }), in: 100...2000, step: 50).tint(Ts.accent)
            }
        }
    }

    private var ui: some View {
        Group {
            Group {
            HStack {
                heading("Language")
                Spacer()
                Picker(tr("Language"), selection: $session.settings.language) {
                    Text(tr("Phone's language")).tag("")
                    ForEach(Tr.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                .pickerStyle(MenuPickerStyle()).accentColor(Ts.accent).fixedSize()      // on one line
            }
            Text(tr("Most translations are PocketTS's. Teamsheep's own texts were translated by an AI: tell us about mistakes.")).font(.ts(13)).foregroundColor(Ts.muted)
            heading("Theme")
            choices(Look.Theme.allCases.map { $0.rawValue }, selected: Look.Theme.allCases.firstIndex(of: session.settings.theme) ?? 0) {
                session.settings.theme = Look.Theme.allCases[$0]
            }
            Text(tr("Automatic follows the phone's dark mode: dark when it's on, light when it's off.")).font(.ts(13)).foregroundColor(Ts.muted)
            heading("Size")
            choices(Look.sizes.map { "\($0) %" }, selected: Look.sizes.firstIndex(of: session.settings.uiScale) ?? 1) {
                session.settings.uiScale = Look.sizes[$0]
            }
            Text(tr("Everything in the app larger or smaller, text and spacing together, on top of the phone's own display size. Below 100% some buttons are smaller than is easy to tap.")).font(.ts(13)).foregroundColor(Ts.muted)
            heading("Background picture")
            HStack(spacing: 12) {
                Button(action: { wallpaper = true }) {
                    Text(tr(session.settings.picture == 0 ? "Choose picture" : "Change")).font(.ts(16, weight: .bold)).foregroundColor(Ts.bright)
                        .padding(.horizontal, 18).padding(.vertical, 12).background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                }
                .buttonStyle(.plain)
                if session.settings.picture != 0 {
                    Button(tr("Remove")) { session.settings.picture = 0; Wallpaper.remove() }.foregroundColor(Ts.redText)
                }
            }
            Text(tr(wallpaperFailed ? "The picture couldn't be used." : "A picture from your phone behind the screens. It's kept on this phone."))
                .font(.ts(13)).foregroundColor(wallpaperFailed ? Ts.redText : Ts.muted)
            if session.settings.picture != 0 {
                HStack { heading("Picture shows through"); pill("\(session.settings.pictureShow) %") }
                Slider(value: Binding(get: { Double(session.settings.pictureShow) }, set: { session.settings.pictureShow = Int($0) }), in: 0...30, step: 5).tint(Ts.accent)
            }
            }
            heading("Buttons")
            ForEach(VoiceSettings.Buttons.allCases, id: \.self) { b in
                Button(action: { session.settings.buttons = b }) {
                    HStack(spacing: 14) {
                        Image(systemName: session.settings.buttons == b ? "largecircle.fill.circle" : "circle")
                            .font(.ts(24)).foregroundColor(session.settings.buttons == b ? Ts.accent : Ts.muted)
                        Text(tr(b.title)).font(.ts(17, weight: .bold)).foregroundColor(Ts.title)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(tr("Where the microphone, sound and share buttons are. At the bottom, they and the Channels/Chat switch are within reach of your thumb. In the header, they take the place of the app's name, leaving more room for the channels and the chat."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            check("Show admin functions", $session.settings.adminTools,
                  "Moving, kicking and banning in a person's menu. The server decides whether you're allowed.")
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            check("Chat history", Binding(get: { session.settings.keepHistory }, set: { on in
                session.settings.keepHistory = on
                if !on { session.clearHistory() }
            }), "Channel chats, private chats and who joined or left are kept on this phone, encrypted, and shown again when you connect to the same server: the last 90 days, at most 300 lines per conversation. Pokes aren't kept. Turning this off deletes what was kept.")
            if session.settings.keepHistory {
                Button(tr(historyCleared ? "Cleared." : "Clear chat history")) { askClear = true }.font(.ts(15, weight: .bold)).foregroundColor(Ts.redText)
            }
        }
        .alert(isPresented: $askClear) {
            Alert(title: Text(tr("Clear chat history?")), message: Text(tr("Every server's saved chat is removed from this phone, and the chat on screen now.")),
                  primaryButton: .destructive(Text(tr("Clear"))) { session.clearHistory(); historyCleared = true }, secondaryButton: .cancel())
        }
    }

    private var relaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Video connection")
            Text(tr("Streams go straight between you and the other end. Behind some networks they need a relay (a TURN server): enter one here if you have it."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            relayField("Relay (turn:host:port)", $session.settings.relayUrl)
            if !session.settings.relayUrl.trimmingCharacters(in: .whitespaces).isEmpty {
                if Relay(url: session.settings.relayUrl).address == nil {
                    Text(tr("That isn't a relay's address, so it isn't used.")).font(.ts(13)).foregroundColor(Ts.redText)
                }
                relayField("Relay username", $session.settings.relayUser)
                SecureField("", text: $relayPassword)
                    .foregroundColor(Ts.typed)
                    .placeholder(when: relayPassword.isEmpty) { Text(tr("Relay password")).foregroundColor(Ts.placeholder) }
                    .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                    .onChange(of: relayPassword) { RecentServers.setPassword($0.isEmpty ? nil : $0, for: Session.relayPasswordKey); session.applyRelay() }
                check("Always through the relay", $session.settings.relayOnly, "Streams don't try to go straight to the other end first.")
            }
        }
        .onAppear { relayPassword = RecentServers.password(for: Session.relayPasswordKey) }
    }

    private func relayField(_ hint: String, _ text: Binding<String>) -> some View {
        TextField("", text: text)
            .foregroundColor(Ts.typed).autocapitalization(.none).disableAutocorrection(true).keyboardType(.URL)
            .placeholder(when: text.wrappedValue.isEmpty) { Text(hint).foregroundColor(Ts.placeholder) }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
    }

    /// A row of choices, one of them on.
    private func choices(_ titles: [String], selected: Int, _ pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(titles.enumerated()), id: \.offset) { i, t in
                Button(action: { pick(i) }) {
                    Text(tr(t)).font(.ts(15, weight: .bold)).foregroundColor(i == selected ? .white : Ts.muted).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(i == selected ? Ts.accentFill : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4).background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
    }

    private func usePicture(_ jpeg: Data?) {
        wallpaperFailed = !(jpeg.map { Wallpaper.save($0) } ?? false)
        if !wallpaperFailed { session.settings.picture = Int(Date().timeIntervalSince1970) }
    }

    private var advanced: some View {
        Group {
            heading("Channel passwords")
            Text(tr("Passwords you chose to remember join their channels with one tap. They're kept on this phone, encrypted."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            Button(action: { session.forgetSavedPasswords(); forgot = true }) {
                Text(tr(forgot ? "Forgotten." : "Forget saved passwords")).font(.ts(16, weight: .bold)).foregroundColor(Ts.bright)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
            }
            .buttonStyle(.plain)
            if session.phase == .connected {
                heading("Privilege key")
                Text(tr("A privilege key gives you rights on this server, such as a server group. Each key works once. Only use keys from someone you trust."))
                    .font(.ts(13)).foregroundColor(Ts.muted)
                HStack(spacing: 10) {
                    TextField("", text: $privilegeKey)
                        .foregroundColor(Ts.typed).autocapitalization(.none).disableAutocorrection(true)
                        .placeholder(when: privilegeKey.isEmpty) { Text(tr("Privilege key")).foregroundColor(Ts.placeholder) }
                        .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                    Button(action: { session.usePrivilegeKey(privilegeKey); keyUsed = true; privilegeKey = "" }) {
                        Text(tr(keyUsed ? "Sent" : "Use")).font(.ts(16, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 18).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.accent))
                    }
                    .disabled(privilegeKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            heading("Identities")
            Text(tr("Who you are to servers: each identity has its own groups and permissions there. The starred one is used unless a favourite or the connect screen picks another. Keep a copy of each with Export."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            Button(action: { showIdentities = true }) {
                Text(tr("Identities")).font(.ts(16, weight: .bold)).foregroundColor(Ts.bright)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
            }
            .buttonStyle(.plain)
            relaySection
            heading("Debug log")
            Text(tr("For a bug report: what the app did in this run and the one before. Servers, names and messages are left out, and the app never sends it."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            Button(action: { showLog = true }) {
                Text(tr("Open the debug log")).font(.ts(16, weight: .bold)).foregroundColor(Ts.bright)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
            }
            .buttonStyle(.plain)
            about
        }
    }

    // MARK: Pieces

    private var about: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("About")
            Text("Teamsheep \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")), \(UpdateCheck.ownTag)")
                .font(.ts(14)).foregroundColor(Ts.text)
            Text(tr("Includes RNNoise by Xiph.Org (BSD licence) for the AI noise removal."))
                .font(.ts(13)).foregroundColor(Ts.muted)
            Text(tr("A TeamSpeak 6 client for iPhone, based on PocketTS by KorppuJauho. Free software, GPL-3.0."))
                .font(.ts(13)).foregroundColor(Ts.muted)
        }
        .padding(.top, 8)
    }

    private var playbackNotes: [String] {
        switch session.settings.playAs {
        case .media: return ["Best sound quality, media volume", "Bluetooth headphones' microphone can't be used"]
            + (session.settings.noiseRemoval ? [] : ["Others may hear an echo unless you use push-to-talk or headphones"])
        case .call: return ["Echo removed, call volume", "Bluetooth headphones' microphone works", "Quieter; Bluetooth sound is call quality"]
        case .ear: return ["The screen turns off at your ear", "Bluetooth headphones' microphone works"]
        }
    }

    private var blurb: String {
        switch session.settings.activation {
        case .voice: return "The microphone opens when you speak. The talk button also works."
        case .push: return "The microphone opens only while you hold the talk button."
        case .always: return "The microphone is always open (mute it with its button)."
        }
    }

    private func routeNames(outputs: Bool) -> String {
        let r = AVAudioSession.sharedInstance().currentRoute
        let names = (outputs ? r.outputs : r.inputs).map { $0.portName }
        return names.isEmpty ? tr("Phone") : names.joined(separator: ", ")
    }

    private func heading(_ t: String) -> some View {
        Text(tr(t)).font(.ts(18, weight: .bold)).foregroundColor(Ts.title)
    }

    private func pill(_ t: String) -> some View {
        Text(t).font(.ts(14, weight: .bold)).foregroundColor(Ts.title)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.info))
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(tr(k)).font(.ts(15)).foregroundColor(Ts.muted).frame(width: 110, alignment: .leading)
            Text(v).font(.ts(15, weight: .semibold)).foregroundColor(Ts.title)
            Spacer()
        }
    }

    private func check(_ title: String, _ on: Binding<Bool>, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { on.wrappedValue.toggle() }) {
                HStack(spacing: 14) {
                    Image(systemName: on.wrappedValue ? "checkmark.square.fill" : "square")
                        .font(.ts(26)).foregroundColor(on.wrappedValue ? Ts.accent : Ts.muted)
                    Text(tr(title)).font(.ts(18, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            Text(tr(note)).font(.ts(13)).foregroundColor(Ts.muted)
        }
    }

    private func radio(_ title: String, _ value: VoiceEngine.Activation) -> some View {
        Button(action: { session.settings.activation = value }) {
            HStack(spacing: 14) {
                Image(systemName: session.settings.activation == value ? "largecircle.fill.circle" : "circle")
                    .font(.ts(26)).foregroundColor(session.settings.activation == value ? Ts.accent : Ts.muted)
                Text(tr(title)).font(.ts(18, weight: .bold)).foregroundColor(Ts.title)
                Spacer()
            }
        }
        .buttonStyle(.plain)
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
            LinearGradient(colors: [Ts.popTop, Ts.popBottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").foregroundColor(Ts.accent)
                    Text(channel.displayName).font(.ts(20, weight: .bold)).foregroundColor(Ts.bright)
                }
                Text(tr("This channel has a password")).font(.ts(14)).foregroundColor(Ts.muted)
                SecureField("", text: $password)
                    .foregroundColor(Ts.typed)
                    .placeholder(when: password.isEmpty) { Text(tr("Channel password")).foregroundColor(Ts.placeholder) }
                    .padding(12).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                Button(action: { remember.toggle() }) {
                    HStack(spacing: 10) {
                        Image(systemName: remember ? "checkmark.square.fill" : "square").foregroundColor(remember ? Ts.accent : Ts.muted)
                        Text(tr("Remember the password")).font(.ts(14)).foregroundColor(Ts.text)
                    }
                }
                .buttonStyle(.plain)
                HStack {
                    Button(tr("Cancel")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.muted)
                    Spacer()
                    Button(action: {
                        if remember { session.saveChannelPassword(password, channel.id) }
                        session.join(channel.id, password: password)
                        presentation.wrappedValue.dismiss()
                    }) {
                        Text(tr("Join")).fontWeight(.semibold).foregroundColor(.white).padding(.horizontal, 24).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.accentFill).opacity(password.isEmpty ? 0.4 : 1))
                    }
                    .disabled(password.isEmpty)
                }
                Spacer()
            }
            .padding(20)
        }
        .tsScheme()
    }
}


/// Settings › Advanced › Debug log.
struct DebugLogView: View {
    @Environment(\.presentationMode) private var presentation
    @State private var previous = false
    @State private var text = ""
    @State private var share: URL?

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(tr("Debug log")).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button(tr("Done")) { presentation.wrappedValue.dismiss() }.foregroundColor(Ts.accent)
                }
                .padding(16).background(Ts.header)
                HStack(spacing: 10) {
                    tab("This run", !previous) { previous = false; reload() }
                    tab("Run before", previous) { previous = true; reload() }
                    Spacer()
                    Button(action: reload) { Image(systemName: "arrow.clockwise").foregroundColor(Ts.text) }.accessibilityLabel(tr("Refresh"))
                }
                .padding(12)
                ScrollView {
                    Text(text.isEmpty ? tr("The debug log is empty for now.") : text)
                        .font(.ts(11, design: .monospaced)).foregroundColor(Ts.text)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                HStack(spacing: 12) {
                    Button(action: { share = DebugLog.shared.exportFile(header() + text) }) {
                        Text(tr("Share")).font(.ts(16, weight: .bold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.accent))
                    }
                    Button(action: { DebugLog.shared.clear(); reload() }) {
                        Text(tr("Clear")).font(.ts(16, weight: .bold)).foregroundColor(Ts.bright)
                            .padding(.horizontal, 24).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Ts.input))
                    }
                }
                .padding(12)
            }
        }
        .onAppear(perform: reload)
        .sheet(item: Binding(get: { share.map { ShareURL(url: $0) } }, set: { share = $0?.url })) { ActivityView(url: $0.url) }
    }

    private struct ShareURL: Identifiable { let url: URL; var id: String { url.path } }

    private func header() -> String { previous ? "Teamsheep debug log (the run before)\n" : "Teamsheep debug log\n" }

    private func reload() { text = previous ? DebugLog.shared.previousText() : DebugLog.shared.text() }

    private func tab(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(tr(title)).font(.ts(14, weight: .bold)).foregroundColor(on ? .white : Ts.text)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(on ? Ts.accent : Ts.button))
        }
        .buttonStyle(.plain)
    }
}


/// What a person's phone reports about their line (asked from the server when the person's sheet opens).
struct ConnectionInfoCard: View {
    @EnvironmentObject var session: Session
    let clientId: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Tr.upper("Connection")).font(.ts(11, weight: .bold)).foregroundColor(Ts.muted)
                Spacer()
                Button(action: { session.requestConnectionInfo(clientId) }) {
                    Image(systemName: "arrow.clockwise").foregroundColor(Ts.accent)
                }
                .accessibility(identifier: "connection.refresh")
            }
            if let info = session.connectionInfo[clientId] {
                ForEach(ConnectionRows.rows(info), id: \.0) { row in
                    HStack {
                        Text(tr(row.0)).font(.ts(14)).foregroundColor(Ts.muted)
                        Spacer()
                        Text(row.1).font(.ts(14, weight: .semibold)).foregroundColor(Ts.text)
                    }
                }
            } else {
                Text(tr("Loading…")).font(.ts(13)).foregroundColor(Ts.muted)
            }
        }
        .padding(16).tsCard(Ts.popField, radius: 16, border: Ts.popEdge)
        .onAppear { session.requestConnectionInfo(clientId) }
    }
}

/// The lines of the connection card, as (label, value).
enum ConnectionRows {
    static func rows(_ i: ConnectionInfo) -> [(String, String)] {
        var r = [(String, String)]()
        if let p = i.pingMs { r.append(("Ping", "\(Int(p.rounded())) ms")) }
        if let l = i.lossPercent { r.append(("Packet loss", String(format: "%.1f %%", l))) }
        if let t = i.connectedSeconds { r.append(("Connected for", duration(t))) }
        if let b = i.bandwidthSentPerSecond { r.append(("Sending", rate(b))) }
        if let b = i.bandwidthReceivedPerSecond { r.append(("Receiving", rate(b))) }
        if let b = i.bytesSent { r.append(("Sent in total", size(b))) }
        if let b = i.bytesReceived { r.append(("Received in total", size(b))) }
        return r
    }

    static func duration(_ s: Int) -> String {
        if s >= 3600 { return "\(s / 3600) h \((s % 3600) / 60) min" }
        if s >= 60 { return "\(s / 60) min \(s % 60) s" }
        return "\(s) s"
    }

    static func rate(_ bytes: Int) -> String { size(bytes) + "/s" }

    static func size(_ bytes: Int) -> String {
        if bytes >= 1_000_000 { return String(format: "%.1f MB", Double(bytes) / 1_000_000) }
        if bytes >= 1000 { return String(format: "%.1f kB", Double(bytes) / 1000) }
        return "\(bytes) B"
    }
}
