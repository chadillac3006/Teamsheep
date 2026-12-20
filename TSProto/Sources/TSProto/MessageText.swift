import Foundation

/**
 A chat message's text as pieces with their style: links (bare, or TeamSpeak's [URL] tags), bold, italic,
 underline and strike-through (TeamSpeak's [b] [i] [u] [s] tags and the **, *, ++, ~~ marks WebTS shows).
 Other tags ([color], [size]...) are left out, their text kept.
 */
public enum MessageText {
    public struct Span: Equatable {
        public var text: String
        public var bold = false
        public var italic = false
        public var underline = false
        public var strike = false
        public var link: String?

        public init(text: String, bold: Bool = false, italic: Bool = false, underline: Bool = false, strike: Bool = false, link: String? = nil) {
            self.text = text
            self.bold = bold
            self.italic = italic
            self.underline = underline
            self.strike = strike
            self.link = link
        }
    }

    private static let tag = Rx.make(#"\[(/?)([a-zA-Z*]+)(?:=([^\]]*))?\]"#)
    // Java's \s is ASCII only (ICU's is wider), so the characters are listed
    private static let url = Rx.make(#"https?://[^ \t\n\x0B\f\r\[\]<>"]+"#)
    private static let marks: [(mark: String, style: String)] = [("**", "b"), ("++", "u"), ("~~", "s"), ("*", "i")]
    private static let known: Set<String> = ["b", "i", "u", "s", "url", "color", "size", "left", "right", "center", "img", "list", "*", "hr", "table", "tr", "td", "th", "quote", "code"]
    private static let urlEnd: Set<Character> = [".", ",", ")", "!", "?", ";", ":"]

    public static func parse(_ input: String) -> [Span] {
        var out = [Span]()
        var b = 0, i = 0, u = 0, s = 0
        var link: String?
        let ns = input as NSString

        func emit(_ text: String) {
            if text.isEmpty { return }
            if let l = link {
                out.append(Span(text: text, bold: b > 0, italic: i > 0, underline: u > 0, strike: s > 0, link: l))
                return
            }
            // Bare links inside plain text
            let t = text as NSString
            var last = 0
            for m in url.matches(in: text, options: [], range: NSRange(location: 0, length: t.length)) {
                addMarked(&out, t.substring(with: NSRange(location: last, length: m.range.location - last)), b > 0, i > 0, u > 0, s > 0)
                let whole = t.substring(with: m.range)
                var trimmed = whole
                while let c = trimmed.last, urlEnd.contains(c) { trimmed.removeLast() }
                out.append(Span(text: trimmed, bold: b > 0, italic: i > 0, underline: u > 0, strike: s > 0, link: trimmed))
                if trimmed.utf16.count < whole.utf16.count {
                    addMarked(&out, (whole as NSString).substring(from: trimmed.utf16.count), b > 0, i > 0, u > 0, s > 0)
                }
                last = m.range.location + m.range.length
            }
            addMarked(&out, t.substring(from: last), b > 0, i > 0, u > 0, s > 0)
        }

        var pos = 0
        for m in tag.matches(in: input, options: [], range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 2)).lowercased()
            let closing = ns.substring(with: m.range(at: 1)) == "/"
            if !known.contains(name) { continue }
            emit(ns.substring(with: NSRange(location: pos, length: m.range.location - pos)))
            pos = m.range.location + m.range.length
            let d = closing ? -1 : 1
            switch name {
            case "b": b = max(0, b + d)
            case "i": i = max(0, i + d)
            case "u": u = max(0, u + d)
            case "s": s = max(0, s + d)
            case "url":
                if closing {
                    link = nil
                } else {
                    let given = m.range(at: 3).location == NSNotFound ? "" : ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
                    var target = given
                    if target.isEmpty {
                        // [URL]address[/URL]: the address is the text up to the closing tag
                        let end = ns.range(of: "[/url]", options: .caseInsensitive, range: NSRange(location: pos, length: ns.length - pos))
                        if end.location != NSNotFound {
                            target = ns.substring(with: NSRange(location: pos, length: end.location - pos)).trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    let lower = target.lowercased()
                    link = (lower.hasPrefix("http://") || lower.hasPrefix("https://")) ? target : nil
                }
            default:
                break
            }
        }
        emit(ns.substring(from: pos))
        return merge(out)
    }

    /// Plain text with WebTS's marks: **bold**, *italic*, ++underline++, ~~strike~~.
    private static func addMarked(_ out: inout [Span], _ text: String, _ b: Bool, _ i: Bool, _ u: Bool, _ s: Bool) {
        if text.isEmpty { return }
        var rest = text as NSString
        while rest.length > 0 {
            var best: (start: Int, mark: String, style: String)?
            for (mark, style) in marks {
                let first = rest.range(of: mark)
                if first.location == NSNotFound { continue }
                let from = first.location + mark.utf16.count
                let second = rest.range(of: mark, options: [], range: NSRange(location: from, length: rest.length - from))
                // Nothing between the two marks (or no second one): not a style
                if second.location == NSNotFound || second.location <= from { continue }
                if best == nil || first.location < best!.start { best = (first.location, mark, style) }
            }
            guard let found = best else {
                out.append(Span(text: rest as String, bold: b, italic: i, underline: u, strike: s))
                return
            }
            let markLength = found.mark.utf16.count
            let from = found.start + markLength
            let end = rest.range(of: found.mark, options: [], range: NSRange(location: from, length: rest.length - from)).location
            if found.start > 0 { out.append(Span(text: rest.substring(to: found.start), bold: b, italic: i, underline: u, strike: s)) }
            addMarked(
                &out, rest.substring(with: NSRange(location: from, length: end - from)),
                b || found.style == "b", i || found.style == "i", u || found.style == "u", s || found.style == "s"
            )
            rest = rest.substring(from: end + markLength) as NSString
        }
    }

    private static func merge(_ spans: [Span]) -> [Span] {
        var out = [Span]()
        for sp in spans {
            if var last = out.last {
                var a = last
                a.text = ""
                var c = sp
                c.text = ""
                if a == c {
                    last.text += sp.text
                    out[out.count - 1] = last
                    continue
                }
            }
            out.append(sp)
        }
        return out
    }

    /// The text without any tags (for notifications and the like).
    public static func plain(_ input: String) -> String { parse(input).map { $0.text }.joined() }
}
