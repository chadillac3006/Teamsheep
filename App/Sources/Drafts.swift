import Foundation

/// Text typed but not sent, kept per chat (the channel's, and each private chat) while the app is connected.
struct Drafts {
    private var texts = [String: String]()

    /// Leaving the chat [old] (nil: the channel's) with [current] in the box for [new]; returns the box's new content.
    mutating func switchChat(from old: String?, to new: String?, current: String) -> String {
        texts[old ?? ""] = current.isEmpty ? nil : current
        return texts[new ?? ""] ?? ""
    }

    /// Sent: nothing left to keep for that chat.
    mutating func sent(in chat: String?) { texts[chat ?? ""] = nil }

    mutating func removeAll() { texts.removeAll() }
}
