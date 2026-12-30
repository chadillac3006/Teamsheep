import UIKit

/// Turns the screen the way a stream's picture is while it fills the screen (wide: sideways, tall: upright), also when
/// the phone's orientation is locked, and back afterwards.
enum ScreenTurn {
    /// The ways the app may be turned now.
    private(set) static var allowed: UIInterfaceOrientationMask = .allButUpsideDown
    private static var before: UIInterfaceOrientationMask?

    /// What a picture wants (nil: it is nearly square and fits either way).
    static func wanted(aspect: CGFloat) -> UIInterfaceOrientationMask? {
        aspect > 1.05 ? .landscape : (aspect < 0.95 ? .portrait : nil)
    }

    static func show(aspect: CGFloat) {
        if before == nil { before = scene?.interfaceOrientation.isLandscape == true ? .landscape : .portrait }
        turn(allowed: wanted(aspect: aspect) ?? .allButUpsideDown, to: wanted(aspect: aspect))
    }

    /// Every way again, starting from the way the phone is held, or the way it was.
    static func back() {
        guard let was = before else { return }
        before = nil
        turn(allowed: .allButUpsideDown, to: UIDevice.current.orientation.isLandscape ? .landscape : was)
    }

    /// Whether the screen is upright now.
    static var upright: Bool { scene?.interfaceOrientation.isPortrait ?? true }

    private static var scene: UIWindowScene? {
        let all = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return all.first { $0.activationState == .foregroundActive } ?? all.first
    }

    private static func turn(allowed mask: UIInterfaceOrientationMask, to way: UIInterfaceOrientationMask?) {
        allowed = mask
        guard let scene = scene else { return }
        if #available(iOS 16.0, *) {
            scene.windows.forEach { w in
                var top = w.rootViewController
                while let c = top { c.setNeedsUpdateOfSupportedInterfaceOrientations(); top = c.presentedViewController }
            }
            if let way = way {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: way)) { _ in DebugLog.shared.add("The screen couldn't be turned") }
            }
        } else {
            if let way = way {
                let to: UIInterfaceOrientation = way == .portrait ? .portrait : .landscapeRight
                UIDevice.current.setValue(to.rawValue, forKey: "orientation")
            }
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}

/// iOS asks the app here which ways it may be turned.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { ScreenTurn.allowed }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        VoiceEngine.prepareSession()
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        Session.main?.leaveNow()
        if #available(iOS 17.0, *) { CallBanner.shared.endNow() }
    }
}
