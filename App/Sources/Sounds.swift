import Foundation
import AVFoundation

/// The sounds that tell you what happened (Settings › Playback › Sound notifications). They are made here, as short
/// tones, so the app needs no sound files.
enum SoundEvent: String, CaseIterable {
    case connected, disconnected, reconnected
    case joined, left, channelSwitched
    case message, privateMessage, poke
    case micMuted, micUnmuted, soundMuted, soundUnmuted, whisperOn, whisperOff
    case streamStarted, streamStopped

    enum Category: String, CaseIterable {
        case connection = "Connection", people = "People in your channel", chat = "Chat and pokes"
        case buttons = "Your buttons and status", streams = "Streams"
    }

    var category: Category {
        switch self {
        case .connected, .disconnected, .reconnected: return .connection
        case .joined, .left, .channelSwitched: return .people
        case .message, .privateMessage, .poke: return .chat
        case .micMuted, .micUnmuted, .soundMuted, .soundUnmuted, .whisperOn, .whisperOff: return .buttons
        case .streamStarted, .streamStopped: return .streams
        }
    }

    var title: String {
        switch self {
        case .connected: return "Connected"
        case .disconnected: return "Disconnected"
        case .reconnected: return "Reconnected"
        case .channelSwitched: return "You changed channel"
        case .whisperOn: return "Whisper on"
        case .whisperOff: return "Whisper off"
        case .joined: return "Someone joined"
        case .left: return "Someone left"
        case .message: return "Channel message"
        case .privateMessage: return "Private message"
        case .poke: return "Poke"
        case .micMuted: return "Microphone off"
        case .micUnmuted: return "Microphone on"
        case .soundMuted: return "Sound off"
        case .soundUnmuted: return "Sound on"
        case .streamStarted: return "Stream started"
        case .streamStopped: return "Stream stopped"
        }
    }

    /// (frequency Hz, milliseconds); 0 Hz is a pause.
    var notes: [(Double, Int)] {
        switch self {
        case .connected: return [(523, 90), (659, 90), (784, 140)]
        case .disconnected: return [(784, 90), (659, 90), (523, 160)]
        case .reconnected: return [(523, 70), (784, 70), (523, 70), (784, 130)]
        case .channelSwitched: return [(740, 70), (932, 70), (740, 90)]
        case .whisperOn: return [(330, 90), (415, 130)]
        case .whisperOff: return [(415, 90), (330, 130)]
        case .joined: return [(659, 80), (880, 120)]
        case .left: return [(880, 80), (659, 120)]
        case .message: return [(988, 70), (0, 30), (988, 70)]
        case .privateMessage: return [(1175, 70), (988, 70), (1175, 110)]
        case .poke: return [(1319, 90), (0, 40), (1319, 90), (0, 40), (1319, 140)]
        case .micMuted: return [(587, 100), (440, 120)]
        case .micUnmuted: return [(440, 100), (587, 120)]
        case .soundMuted: return [(494, 100), (370, 120)]
        case .soundUnmuted: return [(370, 100), (494, 120)]
        case .streamStarted: return [(698, 80), (880, 80), (1047, 130)]
        case .streamStopped: return [(1047, 80), (880, 80), (698, 130)]
        }
    }
}

final class SoundPlayer {
    static let shared = SoundPlayer()
    private var players = [SoundEvent: AVAudioPlayer]()
    private let queue = DispatchQueue(label: "teamsheep.sounds")

    /// A tone sequence as a WAV file's bytes (16-bit mono), each note with a short fade so it doesn't click.
    static func wav(_ notes: [(Double, Int)], rate: Int = 44100) -> Data {
        var samples = [Int16]()
        for (hz, ms) in notes {
            let n = rate * ms / 1000
            for i in 0..<n {
                guard hz > 0 else { samples.append(0); continue }
                let fade = min(1.0, Double(min(i, n - 1 - i)) / Double(rate / 200))
                samples.append(Int16(sin(2 * .pi * hz * Double(i) / Double(rate)) * 0.6 * fade * 32767))
            }
        }
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let bytes = samples.count * 2
        d.append("RIFF".data(using: .ascii)!); u32(36 + bytes); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(bytes)
        for s in samples { var x = s.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        return d
    }

    func play(_ event: SoundEvent, volume: Float) {
        queue.async {
            let player: AVAudioPlayer
            if let p = self.players[event] { player = p } else {
                guard let p = try? AVAudioPlayer(data: SoundPlayer.wav(event.notes)) else { return }
                self.players[event] = p
                player = p
            }
            player.volume = max(0, min(1, volume))
            player.currentTime = 0
            player.play()
        }
    }
}
