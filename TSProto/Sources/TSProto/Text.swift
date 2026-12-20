import Foundation

/// Small regular expression helpers (the patterns are fixed in the code, so a bad one is a bug: it stops at once).
enum Rx {
    static func make(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func groups(_ m: NSTextCheckingResult, _ ns: NSString) -> [String] {
        (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    /// The groups of the first match ([0] is the whole match), or nil.
    static func first(_ re: NSRegularExpression, in text: String) -> [String]? {
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        return groups(m, ns)
    }

    /// [text] with every match replaced by what [transform] makes of it (the whole match, then the groups).
    static func replace(_ re: NSRegularExpression, in text: String, _ transform: (_ whole: String, _ groups: [String]) -> String) -> String {
        let ns = text as NSString
        let matches = re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return text }
        var out = ""
        var last = 0
        for m in matches {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let g = groups(m, ns)
            out += transform(g[0], g)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    static func replace(_ re: NSRegularExpression, in text: String, with replacement: String) -> String {
        replace(re, in: text) { _, _ in replacement }
    }
}
