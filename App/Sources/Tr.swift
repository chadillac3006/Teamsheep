import Foundation
import TSProto

/// The app's texts in other languages. The English text is its own key; a text without a translation stays English. The
/// translations are PocketTS's (scripts/make-languages.py makes the files from them).
enum Tr {
    struct Language: Equatable { let code: String; let name: String }

    /// Each in its own words, as PocketTS lists them.
    static let languages = [
        Language(code: "en", name: "English"), Language(code: "fi", name: "Suomi"), Language(code: "de", name: "Deutsch"),
        Language(code: "es", name: "Español"), Language(code: "fr", name: "Français"), Language(code: "it", name: "Italiano"),
        Language(code: "pt", name: "Português (Brasil)"), Language(code: "pl", name: "Polski"), Language(code: "tr", name: "Türkçe"),
        Language(code: "zh-Hans", name: "简体中文"), Language(code: "ru", name: "Русский"), Language(code: "uk", name: "Українська"),
        Language(code: "cs", name: "Čeština"), Language(code: "ar", name: "العربية"), Language(code: "fa", name: "فارسی"),
    ]

    private(set) static var code = "en"
    private(set) static var table = [String: String]()

    /// Written from right to left: the screens are mirrored.
    static var rightToLeft: Bool { code == "ar" || code == "fa" }

    /// [chosen] is a language's code, or "" for the phone's.
    static func use(_ chosen: String, phone: [String] = Locale.preferredLanguages) {
        let now = chosen.isEmpty ? match(phone) : chosen
        if now == code { return }
        code = now
        table = load(now)
    }

    /// The first of the phone's languages there is a translation for.
    static func match(_ phone: [String]) -> String {
        for tag in phone {
            let parts = tag.replacingOccurrences(of: "_", with: "-").components(separatedBy: "-")
            let main = parts[0].lowercased()
            if main == "zh" {
                // Traditional Chinese is another matter: no translation
                if !parts.contains("Hant"), !parts.contains("TW"), !parts.contains("HK"), !parts.contains("MO") { return "zh-Hans" }
                continue
            }
            if languages.contains(where: { $0.code == main }) { return main }
        }
        return "en"
    }

    static func load(_ code: String) -> [String: String] {
        guard code != "en", let url = Bundle(for: StreamEngine.self).url(forResource: "lang-\(code)", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    /// Messages with a value in them, the more particular ones first.
    static let patterns = [
        "Couldn't connect: no server found at \"%1$@\". Check the address.", "Couldn't connect: %1$@", "Network error: %1$@",
        "Kicked from the channel: %1$@", "Kicked from the server: %1$@", "Banned from the server: %1$@", "The server shut down: %1$@",
        "The server refused that: %1$@", "The picture wasn't sent: %1$@", "The profile picture wasn't set: %1$@",
        "TeamSpeak refused the share: %1$@", "Done: your security level is %1$@.", "Couldn't make an identity: %1$@",
        "The microphone couldn't start (%1$@): you can listen but not talk.", "Audio couldn't start: %1$@",
    ]

    /// A message made in English where it happened, perhaps with a server's words in it, in the language in use.
    static func said(_ s: String) -> String {
        if code == "en" { return s }
        if let whole = table[s] { return whole }
        if s.hasPrefix("Bad handshake") || s.hasPrefix("Handshake failed") { return tr("The connection to the server couldn't be set up.") }
        for p in patterns where table[p] != nil {
            let ends = p.components(separatedBy: "%1$@")
            guard s.count > ends[0].count + ends[1].count, s.hasPrefix(ends[0]), s.hasSuffix(ends[1]) else { continue }
            return tr(p, String(s.dropFirst(ends[0].count).dropLast(ends[1].count)))
        }
        return s
    }

    /// The chat's lines about who came and went, in the language in use.
    static func chatWords() -> Chat.Words {
        func t(_ s: String) -> String { tr(s).replacingOccurrences(of: "%1$@", with: "%1$s").replacingOccurrences(of: "%2$@", with: "%2$s") }
        var w = Chat.Words()
        w.connected = t("%1$@ connected"); w.joinedFrom = t("%1$@ joined coming from %2$@")
        w.youMovedTo = t("You were moved to %1$@"); w.youKickedFrom = t("You were kicked from %1$@")
        w.movedHereFrom = t("%1$@ was moved here from %2$@"); w.kickedFrom = t("%1$@ was kicked from %2$@")
        w.movedTo = t("%1$@ was moved to %2$@"); w.kickedFromChannel = t("%1$@ was kicked from the channel")
        w.leftTo = t("%1$@ left to %2$@"); w.youKickedFromServer = t("You were kicked from the server"); w.youBanned = t("You were banned")
        w.lostConnection = t("%1$@ lost connection"); w.kickedFromServer = t("%1$@ was kicked from the server")
        w.banned = t("%1$@ was banned"); w.disconnected = t("%1$@ disconnected")
        w.by = t(" by %1$@"); w.because = t(" (%1$@)"); w.anotherChannel = t("another channel")
        return w
    }

    /// A heading in capitals, by the language's own rules (Turkish has two kinds of I).
    static func upper(_ s: String) -> String { tr(s).uppercased(with: Locale(identifier: code)) }
}

/// [s] in the language in use.
func tr(_ s: String) -> String { Tr.table[s] ?? s }

/// The same with values put in: %1$@, %2$@ ... in the order the language wants them.
func tr(_ s: String, _ values: String...) -> String { String(format: tr(s), arguments: values.map { $0 as NSString }) }
