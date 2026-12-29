import Foundation
import MediaPlayer

/// The headset's button as push-to-talk (Settings, General): one press starts talking, the next stops. It works with
/// the screen off, through iOS's play/pause command, which goes to the app whose sound is playing: this one, while
/// connected. The button is only taken while it is wanted, so music apps get it back.
final class HeadsetButton {
    var onPress: (() -> Void)?
    private var targets = [(MPRemoteCommand, Any)]()
    var isOn: Bool { !targets.isEmpty }

    static func wanted(setting: Bool, activation: VoiceEngine.Activation, connected: Bool) -> Bool { setting && activation == .push && connected }

    func set(_ on: Bool) {
        if on == isOn { return }
        let center = MPRemoteCommandCenter.shared()
        if on {
            // Which of the three a headset sends depends on what iOS thinks is playing
            for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand] {
                command.isEnabled = true
                let t = command.addTarget { [weak self] _ in
                    DispatchQueue.main.async { self?.onPress?() }
                    return .success
                }
                targets.append((command, t))
            }
            // iOS hands the button to the app that says what is playing
            MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: "Teamsheep", MPNowPlayingInfoPropertyIsLiveStream: true, MPNowPlayingInfoPropertyPlaybackRate: 1.0]
        } else {
            for (command, t) in targets { command.removeTarget(t) }
            targets.removeAll()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
        DebugLog.shared.add("Headset button: push-to-talk \(on ? "on" : "off")")
    }
}
