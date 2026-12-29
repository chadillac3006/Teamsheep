import Foundation
import TSProto

/// A TeamSpeak link that was opened or pasted (ts3server://, teamspeak://, tmspk.gg invites): it fills in the connect
/// screen; nothing connects by itself.
enum ServerLink {
    static func from(_ url: URL) -> JoinLink? { JoinLink.parse(url.absoluteString) }
}
