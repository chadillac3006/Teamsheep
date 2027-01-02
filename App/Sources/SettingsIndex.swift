import Foundation

/// What the settings search looks through: each setting's title and some other words for it, and the tab it is on.
enum SettingsIndex {
    struct Item: Equatable {
        let title: String
        let words: String
        let tab: SettingsView.Tab
    }

    static let items: [Item] = [
        Item(title: "Profile picture", words: "avatar photo image", tab: .general),
        Item(title: "Away", words: "status afk", tab: .general),
        Item(title: "Show on the lock screen", words: "live activity dynamic island buttons action button control center", tab: .general),
        Item(title: "Mute during phone calls", words: "call microphone", tab: .general),
        Item(title: "Pause streams during calls", words: "call watch video", tab: .general),
        Item(title: "Keep the screen on", words: "lock sleep awake display", tab: .general),
        Item(title: "Headset button is push-to-talk", words: "headphones ptt button airpods", tab: .general),
        Item(title: "Check for updates", words: "newer version download github", tab: .general),
        Item(title: "Chat history", words: "messages saved clear delete encrypted", tab: .general),
        Item(title: "Go back to your last channel", words: "channel start join default return", tab: .general),
        Item(title: "Allow joining spacer channels", words: "spacer line title afk", tab: .general),
        Item(title: "About", words: "version licence license credits pocketts what's new changelog source code", tab: .general),
        Item(title: "Audio in use", words: "route output input bluetooth", tab: .playback),
        Item(title: "Voices play as", words: "media call ear speaker earpiece loud", tab: .playback),
        Item(title: "Use connected headphones", words: "bluetooth headset earphones", tab: .playback),
        Item(title: "Voice volume", words: "loudness gain db", tab: .playback),
        Item(title: "Sound notifications", words: "chime beep alert tones events", tab: .playback),
        Item(title: "Sound volume", words: "chime loudness notifications", tab: .playback),
        Item(title: "Sound pack", words: "import zip teamspeak tones own sounds", tab: .playback),
        Item(title: "Microphone volume", words: "input gain boost", tab: .capture),
        Item(title: "Remove background noise", words: "noise suppression echo voice processing", tab: .capture),
        Item(title: "AI noise removal", words: "rnnoise hiss denoise", tab: .capture),
        Item(title: "Activation", words: "push to talk voice activation vox button", tab: .capture),
        Item(title: "Voice activation level", words: "threshold sensitivity", tab: .capture),
        Item(title: "Language", words: "translation translate english german spanish french", tab: .ui),
        Item(title: "Theme", words: "dark light automatic colours colors appearance", tab: .ui),
        Item(title: "Size", words: "text font larger smaller bigger scale", tab: .ui),
        Item(title: "Background picture", words: "wallpaper photo image", tab: .ui),
        Item(title: "Buttons", words: "layout toolbar position bottom header thumb", tab: .ui),
        Item(title: "Show admin functions", words: "kick ban groups administrator", tab: .ui),
        Item(title: "Channel passwords", words: "saved remembered", tab: .advanced),
        Item(title: "Privilege key", words: "token administrator admin", tab: .advanced),
        Item(title: "Identities", words: "identity security level import export", tab: .advanced),
        Item(title: "Video connection", words: "relay turn server streams network", tab: .advanced),
        Item(title: "Debug log", words: "problems report support", tab: .advanced),
    ]

    /// The settings that match every word typed (case and accents ignored), in the order they are on screen.
    static func search(_ text: String) -> [Item] {
        let wanted = text.split(separator: " ").map { String($0) }
        guard !wanted.isEmpty else { return [] }
        return items.filter { item in
            let hay = item.title + " " + tr(item.title) + " " + item.words + " " + item.tab.rawValue
            return wanted.allSatisfy { hay.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
