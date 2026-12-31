import Combine
import UIKit

/// Tells about a newer version each time the app opens, over whatever it shows then (a favourite may connect by itself, and
/// the connect screen isn't seen). In a window of its own: a sheet or a question that is open below stays as it is.
final class UpdateWindow {
    static let shared = UpdateWindow()

    private(set) var window: UIWindow?
    private var before: UIWindow?
    private var updates: UpdateCheck?
    private var watching: AnyCancellable?

    func start(_ updates: UpdateCheck = .shared) {
        self.updates = updates
        // Said before it changes: looked at in the next round
        watching = updates.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.look() }
        look()
    }

    /// Also when the app comes to the front: a window can't open before.
    func look() {
        guard window == nil, let updates = updates, let new = updates.toTell,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
        else { return }
        let question = UIAlertController(
            title: tr("Teamsheep %1$@ is out", new.tag),
            message: tr("A newer version than this one (%1$@) is on GitHub.", UpdateCheck.ownTag) + "\n\n" + tr("Install it over this one: your settings, favourites and identities stay."),
            preferredStyle: .alert)
        question.addAction(UIAlertAction(title: tr("Not now"), style: .cancel) { [weak self] _ in self?.close() })
        let download = UIAlertAction(title: tr("Download"), style: .default) { [weak self] _ in
            self?.close()
            if let url = URL(string: new.page) { UIApplication.shared.open(url) }
        }
        question.addAction(download)
        question.preferredAction = download

        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert
        w.overrideUserInterfaceStyle = Ts.look.light ? .light : .dark
        w.rootViewController = UIViewController()
        before = scene.windows.first { $0.isKeyWindow }
        w.makeKeyAndVisible()
        window = w
        w.rootViewController?.present(question, animated: true)
        DebugLog.shared.add("A newer version is out: \(new.tag)")
    }

    func close() {
        updates?.tell()
        window?.isHidden = true
        window = nil
        before?.makeKey()
        before = nil
    }
}
