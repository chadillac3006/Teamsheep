import Foundation

/// Whether a newer Teamsheep is on GitHub: a sideloaded app isn't updated by anyone else. At most once a day it asks
/// GitHub for the newest release; nothing about the person is sent. Off in Settings, General, Check for updates.
final class UpdateCheck: ObservableObject {
    static let shared = UpdateCheck()

    struct Release: Codable, Equatable { let tag: String; let page: String }

    @Published private(set) var available: Release?

    private static let newest = "https://api.github.com/repos/chadillac3006/Teamsheep/releases?per_page=1"
    private static let pages = "https://github.com/chadillac3006/Teamsheep/releases"
    private let defaults: UserDefaults
    private let own: String

    /// This build's release ("v0.3.0-test37"), from Info.plist.
    static var ownTag: String { Bundle(for: UpdateCheck.self).object(forInfoDictionaryKey: "TeamsheepRelease") as? String ?? "" }

    init(defaults: UserDefaults = .standard, own: String = UpdateCheck.ownTag) { self.defaults = defaults; self.own = own }

    func start(now: Date = Date()) {
        // The last answer shows at once; GitHub is asked again only after a day
        if let d = defaults.data(forKey: "updateFound"), let r = try? JSONDecoder().decode(Release.self, from: d) { offer(r) }
        guard now.timeIntervalSince1970 - defaults.double(forKey: "updateChecked") >= 86_400, let url = URL(string: Self.newest) else { return }
        var ask = URLRequest(url: url, timeoutInterval: 15)
        ask.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        ask.setValue("Teamsheep", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: ask) { [weak self] data, response, _ in
            guard let data = data, (response as? HTTPURLResponse)?.statusCode == 200, let r = Self.read(data) else { return }
            DispatchQueue.main.async { self?.took(r, now: now) }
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
