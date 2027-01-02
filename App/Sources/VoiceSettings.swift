import Foundation

/// How talking works (the Android app's Settings › Voice), kept on the phone.
struct VoiceSettings: Codable, Equatable {
    var activation = VoiceEngine.Activation.voice
    var threshold: Float = 0.01      // voice activation level: the microphone's RMS, 0 - 0.1
    var tailMs = 600                 // how long it stays open after the voice stops
    var voiceVolumeDb = 0            // everyone's voice, -20 to +12 dB
    var micVolume: Float = 1         // the microphone, 0 - 3
    var keepScreenOn = false         // the screen stays on while connected (always while sharing or watching)
    var pauseStreamsInCalls = true   // a stream being watched pauses while a phone call has the audio
    var lockScreen = true            // the connection with buttons on the lock screen and in the Dynamic Island
    var muteInCalls = true           // the microphone is muted while a phone call has the audio
    var buttons = Buttons.underHeader   // where the microphone, sound and share buttons are
    var soundsOn = true              // sound notifications
    var soundVolume: Float = 0.6
    var soundsOff: [String] = []     // the SoundEvent.Category raw values switched off
    var soundPack = false            // the imported sound pack in place of the tones
    var eventsOff: [String] = []     // single SoundEvents switched off (raw values)
    var playAs = VoiceEngine.PlaybackMode.call   // Media, Phone call (as PocketTS: without echo) or At your ear
    var useHeadphones = true         // connected headphones and Bluetooth are used
    var aiNoiseRemoval = false       // RNNoise on the microphone, in addition
    var noiseRemoval = false         // the phone's noise removal and echo cancellation also while voices play as media
    var adminTools = false           // the person sheet offers move, kick and ban (the server decides who may)
    var headsetPtt = false           // the headset's button starts and stops talking (push-to-talk mode)
    var keepHistory = true           // the chat is kept on the phone, encrypted, and shown again at the next connect
    var checkUpdates = true          // asks GitHub once a day whether a newer version is out
    var lastChannel = false          // connecting goes to the channel we were in last, unless one was chosen
    var joinSpacers = false          // tapping a spacer (a line or title in the channel list) joins it
    var relayUrl = ""                // a TURN server for streams (its password is in the Keychain)
    var relayUser = ""
    var relayOnly = false
    var theme = Look.Theme.dark      // the app's colours: dark, light, or as the phone's dark mode is
    var picture = 0                  // the background picture's number (0: none), see Wallpaper
    var pictureShow = 15             // how much of it is seen through the boxes, 0 - 30 per cent
    var language = ""                // a language's code (Tr.languages); "": the phone's
    var uiScale = 100                // the size of text and rows, per cent (Look.sizes)

    /// Under the header in their own bar; in that bar at the bottom with the Channels/Chat switch; in the header in
    /// place of the app's name; or in the header with the header at the bottom too.
    enum Buttons: String, Codable, CaseIterable {
        case underHeader, bottom, header, allBottom

        var title: String {
            switch self {
            case .underHeader: return "Under the header"
            case .bottom: return "At the bottom"
            case .header: return "In the header"
            case .allBottom: return "Everything at the bottom"
            }
        }
        var inHeader: Bool { self == .header || self == .allBottom }
    }

    /// Up to test34 there was only "at the bottom", on or off. Up to test52 voices played as media unless told otherwise.
    private enum OldKeys: String, CodingKey { case buttonsAtBottom, playbackMode }

    init() {}

    // Settings saved by an older version keep their values; new ones start at their defaults
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VoiceSettings()
        activation = try c.decodeIfPresent(VoiceEngine.Activation.self, forKey: .activation) ?? d.activation
        threshold = try c.decodeIfPresent(Float.self, forKey: .threshold) ?? d.threshold
        tailMs = try c.decodeIfPresent(Int.self, forKey: .tailMs) ?? d.tailMs
        voiceVolumeDb = try c.decodeIfPresent(Int.self, forKey: .voiceVolumeDb) ?? d.voiceVolumeDb
        micVolume = try c.decodeIfPresent(Float.self, forKey: .micVolume) ?? d.micVolume
        keepScreenOn = try c.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? d.keepScreenOn
        adminTools = try c.decodeIfPresent(Bool.self, forKey: .adminTools) ?? d.adminTools
        pauseStreamsInCalls = try c.decodeIfPresent(Bool.self, forKey: .pauseStreamsInCalls) ?? d.pauseStreamsInCalls
        lockScreen = try c.decodeIfPresent(Bool.self, forKey: .lockScreen) ?? d.lockScreen
        muteInCalls = try c.decodeIfPresent(Bool.self, forKey: .muteInCalls) ?? d.muteInCalls
        let old = try decoder.container(keyedBy: OldKeys.self)
        let wasBottom = (try? old.decodeIfPresent(Bool.self, forKey: .buttonsAtBottom)) ?? false
        buttons = try c.decodeIfPresent(Buttons.self, forKey: .buttons) ?? (wasBottom ? .bottom : d.buttons)
        soundsOn = try c.decodeIfPresent(Bool.self, forKey: .soundsOn) ?? d.soundsOn
        soundVolume = try c.decodeIfPresent(Float.self, forKey: .soundVolume) ?? d.soundVolume
        let before = (try? old.decodeIfPresent(VoiceEngine.PlaybackMode.self, forKey: .playbackMode)) ?? nil
        playAs = try c.decodeIfPresent(VoiceEngine.PlaybackMode.self, forKey: .playAs) ?? (before == .ear ? .ear : d.playAs)
        useHeadphones = try c.decodeIfPresent(Bool.self, forKey: .useHeadphones) ?? d.useHeadphones
        aiNoiseRemoval = try c.decodeIfPresent(Bool.self, forKey: .aiNoiseRemoval) ?? d.aiNoiseRemoval
        noiseRemoval = try c.decodeIfPresent(Bool.self, forKey: .noiseRemoval) ?? d.noiseRemoval
        headsetPtt = try c.decodeIfPresent(Bool.self, forKey: .headsetPtt) ?? d.headsetPtt
        keepHistory = try c.decodeIfPresent(Bool.self, forKey: .keepHistory) ?? d.keepHistory
        checkUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkUpdates) ?? d.checkUpdates
        lastChannel = try c.decodeIfPresent(Bool.self, forKey: .lastChannel) ?? d.lastChannel
        joinSpacers = try c.decodeIfPresent(Bool.self, forKey: .joinSpacers) ?? d.joinSpacers
        relayUrl = try c.decodeIfPresent(String.self, forKey: .relayUrl) ?? d.relayUrl
        relayUser = try c.decodeIfPresent(String.self, forKey: .relayUser) ?? d.relayUser
        relayOnly = try c.decodeIfPresent(Bool.self, forKey: .relayOnly) ?? d.relayOnly
        theme = try c.decodeIfPresent(Look.Theme.self, forKey: .theme) ?? d.theme
        picture = try c.decodeIfPresent(Int.self, forKey: .picture) ?? d.picture
        pictureShow = try c.decodeIfPresent(Int.self, forKey: .pictureShow) ?? d.pictureShow
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? d.language
        uiScale = try c.decodeIfPresent(Int.self, forKey: .uiScale) ?? d.uiScale
        soundPack = try c.decodeIfPresent(Bool.self, forKey: .soundPack) ?? d.soundPack
        eventsOff = try c.decodeIfPresent([String].self, forKey: .eventsOff) ?? d.eventsOff
        soundsOff = try c.decodeIfPresent([String].self, forKey: .soundsOff) ?? d.soundsOff
    }

    private static let key = "voiceSettings"

    static func load(_ defaults: UserDefaults = .standard) -> VoiceSettings {
        guard let d = defaults.data(forKey: key), let v = try? JSONDecoder().decode(VoiceSettings.self, from: d) else { return VoiceSettings() }
        return v
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let d = try? JSONEncoder().encode(self) { defaults.set(d, forKey: Self.key) }
    }

    /// How the app looks with these settings.
    func look(phoneDark: Bool) -> Look {
        Look(light: Look.isLight(theme, phoneDark: phoneDark), picture: picture,
             show: Double(min(max(pictureShow, 0), 30)) / 100, scale: Double(min(max(uiScale, 85), 125)) / 100, language: Tr.code)
    }

    func wants(_ e: SoundEvent) -> Bool { soundsOn && !soundsOff.contains(e.category.rawValue) && !eventsOff.contains(e.rawValue) }

    var voiceGain: Float { Float(pow(10.0, Double(voiceVolumeDb) / 20.0)) }
}
