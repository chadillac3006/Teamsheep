import ActivityKit
import AppIntents
import Combine
import UIKit

/// The actions as the Shortcuts app, Siri and the Action button's settings list them.
@available(iOS 17.0, *)
struct TeamsheepShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: MicrophoneIntent(), phrases: ["Microphone in \(.applicationName)"], shortTitle: "Microphone", systemImageName: "mic.fill")
        AppShortcut(intent: SoundIntent(), phrases: ["Sound in \(.applicationName)"], shortTitle: "Sound", systemImageName: "speaker.wave.2.fill")
        AppShortcut(intent: LeaveIntent(), phrases: ["Disconnect \(.applicationName)"], shortTitle: "Disconnect", systemImageName: "rectangle.portrait.and.arrow.right")
    }
}

/// Keeps the card on the lock screen and in the Dynamic Island in step with the connection.
@available(iOS 17.0, *)
final class CallBanner {
    static let shared = CallBanner()

    private var activity: Activity<CallActivity>?
    private var shown: CallState?
    private var told = Date.distantPast
    private var tried = false
    /// How long the card counts as right without news. The app renews it well before (`renewAfter`).
    static let holds: TimeInterval = 600, renewAfter: TimeInterval = 240

    /// Whether the card needs news.
    static func due(_ state: CallState, shown: CallState?, told: Date, now: Date) -> Bool {
        state != shown || now.timeIntervalSince(told) > renewAfter
    }

    /// nil: not connected, or the setting is off.
    func show(server: String, _ state: CallState?) {
        guard let state = state else {
            if activity != nil || tried { endAll() }
            activity = nil; shown = nil; tried = false
            return
        }
        let now = Date()
        guard let activity = activity else {
            // iOS lets a card start only while the app is on screen. A refusal is final for this connection
            guard !tried, UIApplication.shared.applicationState == .active else { return }
            tried = true
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            endAll()     // one left over from a run that ended badly
            self.activity = try? Activity.request(attributes: CallActivity(server: server), content: content(state, now))
            shown = state; told = now
            DebugLog.shared.add(self.activity == nil ? "Lock screen card refused" : "Lock screen card on")
            return
        }
        guard Self.due(state, shown: shown, told: told, now: now) else { return }
        shown = state; told = now
        let news = content(state, now), before = telling
        // One after the other: the last news has to be the last to arrive
        telling = Task { await before?.value; await activity.update(news) }
    }
    private var telling: Task<Void, Never>?

    private func content(_ state: CallState, _ now: Date) -> ActivityContent<CallState> {
        ActivityContent(state: state, staleDate: now.addingTimeInterval(Self.holds))
    }

    private func endAll() {
        let old = Activity<CallActivity>.activities
        Task { for a in old { await a.end(nil, dismissalPolicy: .immediate) } }
    }

    /// The app is being closed: takes the card away before it is gone.
    func endNow() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for a in Activity<CallActivity>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }
}

extension Session {
    /// The card's words for how things are now (nil: not connected).
    func callState() -> CallState? {
        guard phase == .connected || reconnecting > 0 else { return nil }
        var s = CallState()
        s.channel = channel(ownChannelId)?.displayName ?? ""
        if reconnecting > 0 || lineDown {
            s.line = tr("Connection lost.")
        } else if streams.sharing {
            s.line = tr(streams.dualCamera ? "Sharing your cameras" : (streams.cameraOn ? "Sharing your camera" : "Sharing your screen"))
        }
        s.micOff = inputMuted || (settings.activation == .push && !pushing)
        s.soundOff = deafened
        s.micLabel = tr(s.micOff ? "Microphone off" : "Microphone on")
        s.soundLabel = tr(s.soundOff ? "Sound off" : "Sound on")
        s.leaveLabel = tr("Disconnect")
        s.goneLabel = tr("Not connected to the server.")
        return s
    }

    /// A button outside the app was pressed.
    func answer(_ wish: CallWish) {
        switch wish {
        case .microphone:
            if settings.activation == .push, !inputMuted {
                setPushing(!pushing)       // like the headphones' button: press to start talking, press again to stop
            } else { setInputMuted(!inputMuted) }
        case .sound: setDeafened(!deafened)
        case .leave: disconnect()
        }
        tellOutside()
    }

    /// Tells the buttons and the card outside the app how things are.
    func tellOutside() {
        let state = callState()
        CallControls.answer = state == nil ? nil : { [weak self] in self?.answer($0) }
        if #available(iOS 17.0, *) {
            CallBanner.shared.show(server: serverName.isEmpty ? "Teamsheep" : serverName, settings.lockScreen ? state : nil)
        }
    }

    /// From here on the card follows this session (the app's own one).
    func followOutside() -> AnyCancellable {
        tellOutside()
        return objectWillChange.merge(with: streams.objectWillChange)
            .throttle(for: .milliseconds(400), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.tellOutside() }
    }
}
