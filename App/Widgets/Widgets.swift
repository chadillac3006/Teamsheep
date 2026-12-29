import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TeamsheepWidgets: WidgetBundle {
    var body: some Widget {
        CallWidget()
        if #available(iOS 18.0, *) {
            MicrophoneControl()
            SoundControl()
        }
    }
}

/// The connection on the lock screen and in the Dynamic Island.
struct CallWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CallActivity.self) { context in
            CallCard(server: context.attributes.server, state: context.state, gone: context.isStale)
                .activityBackgroundTint(Color(red: 0.07, green: 0.08, blue: 0.11))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CallNames(server: context.attributes.server, state: context.isStale ? CallState(channel: context.state.goneLabel) : context.state).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.isStale { CallButtons(state: context.state).padding(.top, 4) }
                }
            } compactLeading: {
                mic(context.state)
            } compactTrailing: {
                Image(systemName: context.state.soundOff ? "speaker.slash.fill" : "waveform").foregroundStyle(context.state.soundOff ? .red : .blue)
            } minimal: {
                mic(context.state)
            }
        }
    }

    private func mic(_ s: CallState) -> some View {
        Image(systemName: s.micOff ? "mic.slash.fill" : "mic.fill").foregroundStyle(s.micOff ? .red : .green)
    }
}

// Buttons for Control Center, the lock screen's corners and the Action button (iOS 18)

@available(iOS 18.0, *)
struct MicrophoneControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.teamsheep.app.microphone") {
            ControlWidgetButton(action: MicrophoneIntent()) { Label("Microphone", systemImage: "mic.fill") }
        }
        .displayName("Microphone")
    }
}

@available(iOS 18.0, *)
struct SoundControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.teamsheep.app.sound") {
            ControlWidgetButton(action: SoundIntent()) { Label("Sound", systemImage: "speaker.wave.2.fill") }
        }
        .displayName("Sound")
    }
}
