import UIKit
import UserNotifications

/// Private messages and pokes as notifications while the app isn't on screen (the connection goes on in the background).
/// They are made on the phone itself; nothing goes through a push service. Channel chat isn't notified, as in TeamSpeak.
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notices()

    struct Note: Equatable {
        let title: String
        let text: String
        /// Whose private chat it belongs to (nil: a poke).
        var chat: String?
    }

    /// A notification was tapped: the private chat to open (nil: none).
    var onOpen: ((String?) -> Void)?
    /// Whether the app is out of sight (the tests decide it themselves). Not only "in the background": on iOS 27 an app that
    /// goes on talking behind another one doesn't always say that of itself.
    lazy var away: () -> Bool = { [unowned self] in resigned || UIApplication.shared.applicationState != .active }
    private var resigned = false
    /// Gives a notification to iOS (the tests collect them instead).
    lazy var post: (Note) -> Void = { note in
        let c = UNMutableNotificationContent()
        c.title = note.title
        c.body = note.text
        c.threadIdentifier = note.chat ?? "pokes"
        if let chat = note.chat { c.userInfo = ["chat": chat] }
        let state = UIApplication.shared.applicationState.rawValue
        // No sound of its own: the app plays the event's
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) { error in
            DebugLog.shared.add(error.map { "Notification refused by iOS: \(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "Notification given to iOS (state \(state))")
        }
    }

    /// Listens for taps, and takes the notifications away once the app is on screen.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        let events: [(Notification.Name, String)] = [(UIApplication.willResignActiveNotification, "leaves the screen"), (UIApplication.didEnterBackgroundNotification, "is in the background"),
                                                     (UIApplication.willEnterForegroundNotification, "comes back"), (UIApplication.didBecomeActiveNotification, "is on the screen")]
        for (name, what) in events {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DebugLog.shared.add("The app \(what)")
                if name == UIApplication.willResignActiveNotification { self?.resigned = true }
                guard name == UIApplication.didBecomeActiveNotification else { return }
                self?.resigned = false
                UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            }
        }
    }

    /// iOS asks the person once; later the choice is in the phone's Settings.
    func ask() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge]) { yes, _ in
            UNUserNotificationCenter.current().getNotificationSettings { s in
                DebugLog.shared.add("Notifications: allowed \(yes), banners \(s.alertSetting == .enabled), list \(s.notificationCenterSetting == .enabled)")
            }
        }
    }

    func show(_ note: Note) {
        if away() { post(note) } else { DebugLog.shared.add("No notification: the app is on the screen (state \(UIApplication.shared.applicationState.rawValue))") }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let chat = response.notification.request.content.userInfo["chat"] as? String
        DispatchQueue.main.async { self.onOpen?(chat); done() }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        // iOS asks this when it takes the app for being on the screen
        DispatchQueue.main.async {
            let away = self.away()
            DebugLog.shared.add("iOS asks whether to show the notification: \(away)")
            done(away ? [.banner, .list] : [])
        }
    }
}
