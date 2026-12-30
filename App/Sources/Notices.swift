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
    /// Whether the app is out of sight (the tests decide it themselves).
    var away: () -> Bool = { UIApplication.shared.applicationState == .background }
    /// Gives a notification to iOS (the tests collect them instead).
    lazy var post: (Note) -> Void = { note in
        let c = UNMutableNotificationContent()
        c.title = note.title
        c.body = note.text
        c.threadIdentifier = note.chat ?? "pokes"
        if let chat = note.chat { c.userInfo = ["chat": chat] }
        // No sound of its own: the app plays the event's
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) { error in
            DebugLog.shared.add(error.map { "Notification refused by iOS: \(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "Notification given to iOS")
        }
    }

    /// Listens for taps, and takes the notifications away once the app is on screen.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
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

    func show(_ note: Note) { if away() { post(note) } }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let chat = response.notification.request.content.userInfo["chat"] as? String
        DispatchQueue.main.async { self.onOpen?(chat); done() }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([]) }
}
