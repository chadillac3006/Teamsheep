import ActivityKit
import AppIntents
import SwiftUI

// The connection outside the app: on the lock screen, in the Dynamic Island, in Control Center, in Shortcuts and on the
// Action button. This file is in the app and in the widget extension: the extension draws, iOS runs the buttons in the app.

/// What the card shows. The texts come from the app, which knows the language.
struct CallState: Codable, Hashable {
    var channel = ""
    /// Something going on: reconnecting, or what is being shared.
    var line = ""
    var micOff = false
    var soundOff = false
    var micLabel = "Microphone"
    var soundLabel = "Sound"
    var leaveLabel = "Disconnect"
    var goneLabel = "Not connected to the server."
}

@available(iOS 16.1, *)
struct CallActivity: ActivityAttributes {
    typealias ContentState = CallState
    let server: String
}

/// What the buttons can ask for.
enum CallWish { case microphone, sound, leave }

enum CallControls {
    /// The app's answer to a button (on the main thread); nil: not connected to a server.
    static var answer: ((CallWish) -> Void)?
}

@available(iOS 17.0, *)
struct NotConnected: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "Not connected to the server." }
}

@available(iOS 17.0, *)
struct MicrophoneIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Microphone"
    static var description = IntentDescription("Turns your microphone on or off. In push-to-talk mode: starts talking, and stops the next time.")

    @MainActor func perform() async throws -> some IntentResult {
        guard let answer = CallControls.answer else { throw NotConnected() }
        answer(.microphone)
        return .result()
    }
}

@available(iOS 17.0, *)
struct SoundIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Sound"
    static var description = IntentDescription("Turns the voices off or on.")

    @MainActor func perform() async throws -> some IntentResult {
        guard let answer = CallControls.answer else { throw NotConnected() }
        answer(.sound)
        return .result()
    }
}

@available(iOS 17.0, *)
struct LeaveIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Disconnect"
    static var description = IntentDescription("Leaves the server.")

    @MainActor func perform() async throws -> some IntentResult {
        guard let answer = CallControls.answer else { throw NotConnected() }
        answer(.leave)
        return .result()
    }
}

/// The three buttons, on the lock screen and in the opened Dynamic Island.
@available(iOS 17.0, *)
struct CallButtons: View {
    let state: CallState

    var body: some View {
        HStack(spacing: 14) {
            Button(intent: MicrophoneIntent()) { round(state.micOff ? "mic.slash.fill" : "mic.fill", state.micOff ? .red : .white.opacity(0.18)) }
                .accessibilityLabel(state.micLabel)
            Button(intent: SoundIntent()) { round(state.soundOff ? "speaker.slash.fill" : "speaker.wave.2.fill", state.soundOff ? .red : .white.opacity(0.18)) }
                .accessibilityLabel(state.soundLabel)
            Button(intent: LeaveIntent()) { round("rectangle.portrait.and.arrow.right", .white.opacity(0.18), tint: .red) }
                .accessibilityLabel(state.leaveLabel)
        }
        .buttonStyle(.plain)
    }

    private func round(_ icon: String, _ fill: Color, tint: Color = .white) -> some View {
        Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 44, height: 44).background(Circle().fill(fill))
    }
}

/// Who we are connected to.
struct CallNames: View {
    let server: String
    let state: CallState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(server).font(.system(size: 15, weight: .bold)).foregroundColor(.white).lineLimit(1)
            if !state.channel.isEmpty { Text(state.channel).font(.system(size: 13)).foregroundColor(.white.opacity(0.75)).lineLimit(1) }
            if !state.line.isEmpty { Text(state.line).font(.system(size: 12, weight: .semibold)).foregroundColor(.green).lineLimit(1).minimumScaleFactor(0.7) }
        }
    }
}

/// The card on the lock screen.
@available(iOS 17.0, *)
struct CallCard: View {
    let server: String
    let state: CallState
    /// The app hasn't been heard of for a while: it isn't running any more.
    var gone = false

    var body: some View {
        HStack(spacing: 12) {
            if gone {
                CallNames(server: server, state: CallState(channel: state.goneLabel))
                Spacer(minLength: 0)
            } else {
                CallNames(server: server, state: state)
                Spacer(minLength: 8)
                CallButtons(state: state)
            }
        }
        .padding(16)
    }
}
