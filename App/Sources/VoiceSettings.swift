import Foundation

/// How talking works (the Android app's Settings › Voice), kept on the phone.
struct VoiceSettings: Codable, Equatable {
    var activation = VoiceEngine.Activation.voice
    var threshold: Float = 0.01      // voice activation level: the microphone's RMS, 0 - 0.1
    var tailMs = 600                 // how long it stays open after the voice stops
    var voiceVolumeDb = 0            // everyone's voice, -20 to +12 dB
    var micVolume: Float = 1         // the microphone, 0 - 3
    var keepScreenOn = false         // the screen stays on while connected (always while sharing or watching)

    private static let key = "voiceSettings"

    static func load(_ defaults: UserDefaults = .standard) -> VoiceSettings {
        guard let d = defaults.data(forKey: key), let v = try? JSONDecoder().decode(VoiceSettings.self, from: d) else { return VoiceSettings() }
        return v
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let d = try? JSONEncoder().encode(self) { defaults.set(d, forKey: Self.key) }
    }

    var voiceGain: Float { Float(pow(10.0, Double(voiceVolumeDb) / 20.0)) }
}
