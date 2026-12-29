import Foundation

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

    /// A heading in capitals, by the language's own rules (Turkish has two kinds of I).
    static func upper(_ s: String) -> String { tr(s).uppercased(with: Locale(identifier: code)) }
}

/// [s] in the language in use.
func tr(_ s: String) -> String { Tr.table[s] ?? s }

/// The same with values put in: %1$@, %2$@ ... in the order the language wants them.
func tr(_ s: String, _ values: String...) -> String { String(format: tr(s), arguments: values.map { $0 as NSString }) }
