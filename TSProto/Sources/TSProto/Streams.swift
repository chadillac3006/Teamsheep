import Foundation

/**
 TeamSpeak 6 streams (screen and camera), as WebTS speaks them: the commands, the signalling messages, and the
 small changes the session descriptions need for the TeamSpeak app.

 Watching: `joinstreamrequest` → the streamer's offer (in `notifyrespondjoinstreamrequest`, or as signalling) →
 our answer and connection addresses as `streamsignaling`. Sharing: `setupstream` → `notifystreamstarted` (our
 stream's id) → each viewer's `notifyjoinstreamrequest` → `respondjoinstreamrequest` with our offer → their answer
 and addresses as signalling.
 */
public enum Streams {
    /// TeamSpeak's own STUN servers (as its app uses).
    public static let stun = ["stun:turn.teamspeak.com:3478", "stun:turn2.teamspeak.com:3478"]

    public enum Kind: Int { case camera = 1, screen = 2 }

    public static func join(streamId: String, streamerId: Int, returnCode: String) -> String {
        Commands.build("joinstreamrequest", ("id", streamId), ("clid", streamerId), ("msg", ""), ("is_remove", 0), ("return_code", returnCode))
    }

    public static func leave(streamId: String, streamerId: Int, returnCode: String) -> String {
        Commands.build("joinstreamrequest", ("id", streamId), ("clid", streamerId), ("msg", ""), ("is_remove", 1), ("return_code", returnCode))
    }

    public static func requestInfo(clientId: Int, returnCode: String) -> String {
        Commands.build("requeststreaminfo", ("clid", clientId), ("return_code", returnCode))
    }

    private static let lineBreaks = Rx.make("[\r\n]+")

    /// Our share: 1 camera, 2 screen; anyone may watch, peer to peer, no viewer limit.
    public static func setup(name: String, kind: Kind, bitrateKbps: Int, audio: Bool, viewerLimit: Int = 0, returnCode: String) -> String {
        var n = Rx.replace(lineBreaks, in: name, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        n = String(decoding: Array(n.utf16.prefix(64)), as: UTF16.self)
        if n.isEmpty { n = "Screen" }
        return Commands.build(
            "setupstream",
            ("name", n),
            ("type", kind.rawValue),
            ("bitrate", min(10000, max(500, bitrateKbps))),
            ("accessibility", 1), ("mode", 1), ("viewer_limit", min(999, max(0, viewerLimit))),
            ("audio", audio ? 1 : 0),
            ("return_code", returnCode)
        )
    }

    public static func stop(streamId: String) -> String {
        Commands.build("stopstream", ("id", streamId), ("reason", ""))
    }

    /// Letting a viewer in, with our offer for them.
    public static func accept(streamId: String, viewerId: Int, offer: String, returnCode: String) -> String {
        Commands.build(
            "respondjoinstreamrequest",
            ("id", streamId), ("clid", viewerId), ("msg", ""), ("offer", offer), ("decision", 1), ("return_code", returnCode)
        )
    }

    /// A signalling message to the other end: {"cmd":…, "args":{…}} under `json`.
    public static func signal(streamId: String, otherId: Int, cmd: String, args: [(String, JSON)], returnCode: String) -> String {
        let payload = JSON.object([("cmd", .string(cmd)), ("args", .object(args))])
        return Commands.build(
            "streamsignaling",
            ("id", streamId), ("clid", otherId), ("json", Json.write(payload)), ("return_code", returnCode)
        )
    }

    public static func answer(streamId: String, streamerId: Int, sdp: String, rc: String) -> String {
        signal(streamId: streamId, otherId: streamerId, cmd: "answer", args: [("answer", .string(sdp))], returnCode: rc)
    }

    /// A connection address as the TeamSpeak app sends it: the candidate line under sdp, mid a string, mLine a number.
    public static func candidate(streamId: String, otherId: Int, candidate: String, mid: String?, mLine: Int?, rc: String) -> String {
        signal(
            streamId: streamId, otherId: otherId, cmd: "iceCandidate",
            args: [("sdp", .string(lowerProtocol(candidate))), ("mid", .string(mid ?? "0")), ("mLine", .int(Int64(mLine ?? 0)))],
            returnCode: rc
        )
    }

    public static func reconnectOffer(streamId: String, viewerId: Int, sdp: String, rc: String) -> String {
        signal(streamId: streamId, otherId: viewerId, cmd: "reconnectOffer", args: [("offer", .string(sdp))], returnCode: rc)
    }

    /// A new offer on a running stream, as the TeamSpeak app sends one to pause (all `inactive`) or go on (`sendonly`).
    public static func renegotiateOffer(streamId: String, viewerId: Int, sdp: String, rc: String) -> String {
        signal(streamId: streamId, otherId: viewerId, cmd: "offer", args: [("offer", .string(sdp))], returnCode: rc)
    }

    private static let sectionBreak = Rx.make("\r?\n(?=m=)")
    private static let anyLineBreak = Rx.make("\r?\n")

    /// Splits like Kotlin's `String.split(Regex)`: the pieces between matches, empty ones kept.
    static func split(_ re: NSRegularExpression, _ text: String) -> [String] {
        let ns = text as NSString
        var out = [String]()
        var last = 0
        for m in re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            last = m.range.location + m.range.length
        }
        out.append(ns.substring(from: last))
        return out
    }

    /// Whether an offer pauses the stream, as the TeamSpeak app's pause does: every media line `inactive` (nothing
    /// sent). A line without a direction is `sendrecv`, so not paused.
    public static func isPausedOffer(_ sdp: String) -> Bool {
        let sections = Array(split(sectionBreak, sdp).dropFirst())
        if sections.isEmpty { return false }
        return sections.allSatisfy { section in
            split(anyLineBreak, section).contains { $0.trimmingCharacters(in: .whitespaces) == "a=inactive" }
        }
    }

    /// A signalling message received: its command and arguments.
    public struct Signal {
        public let streamId: String
        public let from: Int
        public let cmd: String
        public let args: JSON

        public init(streamId: String, from: Int, cmd: String, args: JSON) {
            self.streamId = streamId; self.from = from; self.cmd = cmd; self.args = args
        }

        /// An offer or answer it carries.
        public var sdp: String? { (args["offer"] ?? args["answer"] ?? args["sdp"])?.string }
        public var candidate: String? { (args["sdp"] ?? args["candidate"])?.string }
        public var mid: String? { (args["mid"] ?? args["sdp_mid"])?.text }
        public var mLine: Int? { (args["mLine"] ?? args["sdp_mline_index"])?.numberValue }
    }

    public static func readSignal(_ cmd: Command) -> Signal? {
        let g = cmd.params
        guard let text = g["json"] ?? g["data"] else { return nil }
        guard let payload = try? Json.parse(text), payload.isObject else { return nil }
        let args: JSON
        switch payload["args"] {
        case .some(let a) where a.isObject: args = a
        case .some(.string(let s)): args = .object([("sdp", .string(s))])
        default: args = .object([])
        }
        return Signal(
            streamId: g["id"] ?? g["stream_id"] ?? "",
            from: Int(g["clid"] ?? "") ?? 0,
            cmd: payload["cmd"]?.text ?? "",
            args: args
        )
    }

    // ====== Session descriptions for the TeamSpeak app ======

    private static let protocolWord = Rx.make("^(candidate:\\S+ \\d+ )(UDP|TCP)( )")

    /// Small letters for the protocol in a candidate line ("UDP" → "udp"), as the TeamSpeak app sees from Chrome.
    public static func lowerProtocol(_ candidate: String) -> String {
        Rx.replace(protocolWord, in: candidate) { _, g in g[1] + g[2].lowercased() + g[3] }
    }

    private static let versionRx = Rx.make("^o=\\S+ \\S+ (\\d+) ", .anchorsMatchLines)
    private static let versionLine = Rx.make("^(o=\\S+ \\S+ )\\d+ ", .anchorsMatchLines)

    /// The answer's session version set to the offer's: the TeamSpeak app applies an answer only when that number
    /// equals its own offer's, and silently drops it otherwise.
    public static func withOfferSessionVersion(_ answer: String, _ offer: String) -> String {
        guard let v = Rx.first(versionRx, in: offer)?[1] else { return answer }
        let ns = answer as NSString
        guard let m = versionLine.firstMatch(in: answer, options: [], range: NSRange(location: 0, length: ns.length)) else { return answer }
        let head = ns.substring(with: m.range(at: 1))
        return ns.replacingCharacters(in: m.range, with: head + v + " ")
    }

    /// The offer relabelled for us, and per payload type TeamSpeak's original H.264 value.
    public struct Relabel: Equatable {
        public let sdp: String
        public let original: [String: String]
    }

    private static let multiIgnore: NSRegularExpression.Options = [.anchorsMatchLines, .caseInsensitive]
    private static let constrainedHigh = Rx.make("^(a=fmtp:(\\d+) .*profile-level-id=)640c([0-9a-f]{2})", multiIgnore)
    private static let anyProfile = Rx.make("^(a=fmtp:(\\d+) .*profile-level-id=)([0-9a-f]{6})", multiIgnore)
    private static let h264Lines = Rx.make("^a=rtpmap:(\\d+) H264/", multiIgnore)
    private static let shareProfile = Rx.make("^(a=fmtp:(\\d+) .*profile-level-id=)([0-9a-f]{4})([0-9a-f]{2})", multiIgnore)
    private static let fmtpLine = Rx.make("^(a=fmtp:(\\d+) )(.*)$", multiIgnore)
    private static let levelPart = Rx.make("^(profile-level-id=[0-9a-f]{4})([0-9a-f]{2})$", .caseInsensitive)

    /// TeamSpeak sends H.264 as Constrained High (profile-level-id 640cXX), which decoders don't always list. When the
    /// offer has no other video format we play ([otherPlayable]), it's shown to us as [profile] (e.g. 42e0) and the
    /// original goes back into the answer.
    public static func relabelOfferH264(_ sdp: String, profile: String?, otherPlayable: Bool) -> Relabel {
        guard let profile = profile, !otherPlayable else { return Relabel(sdp: sdp, original: [:]) }
        var original = [String: String]()
        let out = Rx.replace(constrainedHigh, in: sdp) { _, g in
            original[g[2]] = "640c" + g[3]
            return g[1] + profile + g[3]
        }
        return Relabel(sdp: out, original: original)
    }

    /// An SDP with the H.264 values put back per payload type.
    public static func restoreH264(_ sdp: String, _ original: [String: String]) -> String {
        Rx.replace(anyProfile, in: sdp) { whole, g in
            if let o = original[g[2]] { return g[1] + o }
            return whole
        }
    }

    private static func h264PayloadTypes(_ sdp: String) -> Set<String> {
        let ns = sdp as NSString
        var set = Set<String>()
        for m in h264Lines.matches(in: sdp, options: [], range: NSRange(location: 0, length: ns.length)) {
            set.insert(ns.substring(with: m.range(at: 1)))
        }
        return set
    }

    /// Our share's offer as TeamSpeak expects it: every H.264 format as Constrained High (640c + the same level).
    public static func relabelShareOfferH264(_ sdp: String) -> Relabel {
        let h264 = h264PayloadTypes(sdp)
        var original = [String: String]()
        let out = Rx.replace(shareProfile, in: sdp) { whole, g in
            let pt = g[2]
            if !h264.contains(pt) || g[3].lowercased() == "640c" { return whole }
            original[pt] = g[3] + g[4]
            return g[1] + "640c" + g[4]
        }
        return Relabel(sdp: out, original: original)
    }

    /// The TeamSpeak app answers H.264 at level 3.1 (at most 720p); we're told level 5.2 with level-asymmetry-allowed,
    /// so what we send isn't held to 720p. Only our side sees this.
    public static func withShareSendLevel(_ sdp: String) -> String {
        let h264 = h264PayloadTypes(sdp)
        return Rx.replace(fmtpLine, in: sdp) { whole, g in
            if !h264.contains(g[2]) { return whole }
            var tail = g[3]
            while tail.hasSuffix("\r") { tail.removeLast() }
            let rest = tail.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !$0.lowercased().hasPrefix("level-asymmetry-allowed=") }
                .map { p -> String in
                    Rx.replace(levelPart, in: p) { w, pg in
                        (Int(pg[2], radix: 16) ?? 0xff) < 0x34 ? pg[1] + "34" : w
                    }
                }
            return g[1] + (["level-asymmetry-allowed=1"] + rest).joined(separator: ";") + (g[3].hasSuffix("\r") ? "\r" : "")
        }
    }

    private static let mediaLine = Rx.make("^m=\\S+ \\d+ \\S+ (.*)$")
    private static let payloadLine = Rx.make("^a=(?:rtcp-fb|fmtp|rtpmap):(\\d+) ")
    private static let spaces = Rx.make("\\s+")

    /// Lines about formats a media section doesn't list taken out (the TeamSpeak app refuses an offer with them).
    public static func withoutStrayPayloadLines(_ sdp: String) -> String {
        let eol = sdp.contains("\r\n") ? "\r\n" : "\n"
        var listed: Set<String>?
        let kept = split(anyLineBreak, sdp).filter { line in
            if let m = Rx.first(mediaLine, in: line) {
                listed = Set(split(spaces, m[1].trimmingCharacters(in: .whitespacesAndNewlines)))
                return true
            }
            let pt = Rx.first(payloadLine, in: line)?[1]
            if let listed = listed, let pt = pt, !listed.contains(pt) { return false }
            return true
        }
        return kept.joined(separator: eol)
    }

    /// Without the header extension that says how a picture is turned (urn:3gpp:video-orientation): the TeamSpeak app
    /// accepts it but doesn't turn the picture, so a phone camera showed on its side. Without it the sender turns the
    /// picture itself before it's sent.
    public static func withoutVideoOrientation(_ sdp: String) -> String {
        let eol = sdp.contains("\r\n") ? "\r\n" : "\n"
        return split(anyLineBreak, sdp).filter { !($0.hasPrefix("a=extmap:") && $0.contains("urn:3gpp:video-orientation")) }.joined(separator: eol)
    }

    /// Does the offer have a video format other than H.264 among [playable] (e.g. "VP8", "VP9", "AV1")?
    public static func offerHasOther(_ sdp: String, playable: [String]) -> Bool {
        ["AV1", "VP9", "VP8"].contains { name in
            playable.contains { $0.lowercased() == name.lowercased() }
                && Rx.make("^a=rtpmap:\\d+ \(name)/", multiIgnore).firstMatch(in: sdp, options: [], range: NSRange(location: 0, length: (sdp as NSString).length)) != nil
        }
    }
}

extension JSON {
    /// A number as a whole number (like Kotlin's `(x as? Number)?.toInt()`).
    var numberValue: Int? {
        switch self {
        case .int, .double: return intValue
        default: return nil
        }
    }
}
