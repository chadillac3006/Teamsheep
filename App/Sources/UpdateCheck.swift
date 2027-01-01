import Foundation

/// Whether a newer Teamsheep is on GitHub: a sideloaded app isn't updated by anyone else. Each time the app opens it asks
/// GitHub for the newest release; nothing about the person is sent. A newer one is told in a window ([toTell]), whatever
/// screen the app opens on, and stays as a card on the connect screen until it's dismissed or that version is installed.
/// Off in Settings, General, Check for updates. A button there and in What's new asks at once ([checkNow]), also when it's off.
final class UpdateCheck: ObservableObject {
    static let shared = UpdateCheck()

    struct Release: Codable, Equatable { let tag: String; let page: String }

    @Published private(set) var available: Release?
    /// The version the window was closed for: not again until the app is opened anew, or a still later one is out.
    @Published private var told: String?

    /// What the window has to say.
    var toTell: Release? { available?.tag == told ? nil : available }
    func tell() { told = available?.tag }

    /// What the button for it says: nothing yet, or how the last press went. A newer version is told in the window instead.
    enum Asked { case not, now, newest, failed }
    @Published private(set) var asked = Asked.not

    /// The button comes on the screen anew: an answer from before may not be true any more.
    func forgetAsked() { if asked != .now, asked != .not { asked = .not } }

    /// Opened again and again: GitHub answers sixty questions an hour from one address.
    static let pause: TimeInterval = 600
    /// iOS keeps an app for days without opening it anew: brought back after this long, it asks as well.
    static let longAway: TimeInterval = 6 * 3600

    private static let newest = "https://api.github.com/repos/chadillac3006/Teamsheep/releases?per_page=1"
    private static let pages = "https://github.com/chadillac3006/Teamsheep/releases"
    private let defaults: UserDefaults
    private let own: String

    /// This build's release ("v0.3.0-test37"), from Info.plist.
    static var ownTag: String { Bundle(for: UpdateCheck.self).object(forInfoDictionaryKey: "TeamsheepRelease") as? String ?? "" }

    init(defaults: UserDefaults = .standard, own: String = UpdateCheck.ownTag) { self.defaults = defaults; self.own = own }

    func due(_ pause: TimeInterval, now: Date) -> Bool {
        // A phone whose clock was set back isn't left without the question
        !(0..<pause).contains(now.timeIntervalSince1970 - defaults.double(forKey: "updateChecked"))
    }

    func start(after pause: TimeInterval = UpdateCheck.pause, now: Date = Date()) {
        // The last answer shows at once, also without a network
        if let d = defaults.data(forKey: "updateFound"), let r = try? JSONDecoder().decode(Release.self, from: d) { offer(r) }
        guard due(pause, now: now) else { return }
        ask { [weak self] r in if let r = r { self?.took(r, now: now) } }
    }

    /// The button: asks now, however short ago it was asked, and tells also of a version that "Not now" was said to.
    func checkNow() {
        guard asked != .now else { return }
        asked = .now
        ask { [weak self] r in self?.answered(r, now: Date()) }
    }

    /// GitHub's answer to the button, or nil for none.
    func answered(_ r: Release?, now: Date) {
        guard let r = r else { asked = .failed; return }
        let new = Self.newer(r.tag, own)
        if new {
            defaults.removeObject(forKey: "updateDismissed")
            told = nil
        }
        took(r, now: now)
        asked = new ? .not : .newest
    }

    /// Asks GitHub, and gives [done] the newest release there on the main thread, or nil when it didn't say.
    private func ask(_ done: @escaping (Release?) -> Void) {
        guard let url = URL(string: Self.newest) else { return done(nil) }
        // Always GitHub's word of this moment, never one that the phone kept
        var question = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        question.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        question.setValue("Teamsheep", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: question) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let found = code == 200 ? data.flatMap(Self.read) : nil
            DispatchQueue.main.async {
                // 403 and 429: too many questions from this address within the hour
                DebugLog.shared.add("Update check: " + (found.map { "the newest is \($0.tag)" } ?? "no answer (\(code), \((error as NSError?)?.code ?? 0))"))
                done(found)
            }
        }.resume()
    }

    func took(_ r: Release, now: Date) {
        defaults.set(now.timeIntervalSince1970, forKey: "updateChecked")
        defaults.set(try? JSONEncoder().encode(r), forKey: "updateFound")
        offer(r)
    }

    /// "Not now": this version isn't offered again (a later one is).
    func dismiss() {
        if let r = available { defaults.set(r.tag, forKey: "updateDismissed") }
        available = nil
    }

    private func offer(_ r: Release) {
        if Self.newer(r.tag, own), r.tag != defaults.string(forKey: "updateDismissed") { available = r }
    }

    /// GitHub's answer: a list with the newest release first.
    static func read(_ data: Data) -> Release? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], let first = list.first,
              let tag = first["tag_name"] as? String, !tag.isEmpty else { return nil }
        let page = first["html_url"] as? String ?? ""
        return Release(tag: tag, page: page.hasPrefix(pages + "/") ? page : pages)
    }

    /// Whether [a] is later than [b]: "v0.3.0-test10" after "v0.3.0-test9", and "v0.3.0" after its tests.
    static func newer(_ a: String, _ b: String) -> Bool {
        func parts(_ v: String) -> [Int]? {
            let halves = v.lowercased().replacingOccurrences(of: "v", with: "").components(separatedBy: "-")
            let main = halves[0].components(separatedBy: ".").map { Int($0) }
            guard main.count >= 2, !main.contains(where: { $0 == nil }) else { return nil }
            var out = main.map { $0 ?? 0 }
            while out.count < 3 { out.append(0) }
            let test = halves.count > 1 ? Int(halves[1].filter { $0.isNumber }) : nil
            return out + [halves.count > 1 ? (test ?? 0) : Int.max]
        }
        guard let x = parts(a), let y = parts(b) else { return false }
        for (i, j) in zip(x, y) where i != j { return i > j }
        return false
    }
}
