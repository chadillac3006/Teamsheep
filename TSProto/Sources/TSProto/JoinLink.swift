import Foundation

/// A TeamSpeak link, as web pages and other apps give them (PocketTS's reader, ported):
/// `ts3server://host[:port]?port=…&nickname=…&password=…&channel=Parent/Child&channelpassword=…&token=…`, the same with
/// `teamspeak://`, and `teamspeak://connect?address=host:port&…`; and TeamSpeak's own links: `tmspk.gg/s=host?…` and
/// invites, `tmspk.gg/<code>` (`teamspeak://invite=<code>`), whose server `Invites` looks up.
public struct JoinLink: Equatable {
    public var address: String          // host, or host:port ("" while an invite isn't looked up)
    public var nickname = ""
    public var password = ""            // the server's
    public var channel = ""             // a path of channel names, "Parent/Child", or "/<channel id>"
    public var channelPassword = ""
    public var token = ""               // a privilege key: gives this server's rights to whoever uses it
    public var invite = ""              // an invite's code, until its server is known
    public var serverName = ""          // as an invite tells it
    public var channelName = ""         // as an invite tells it (`channel` is then its id)

    public init(address: String, nickname: String = "", password: String = "", channel: String = "", channelPassword: String = "",
                token: String = "", invite: String = "", serverName: String = "", channelName: String = "") {
        self.address = address; self.nickname = nickname; self.password = password; self.channel = channel
        self.channelPassword = channelPassword; self.token = token; self.invite = invite
        self.serverName = serverName; self.channelName = channelName
    }

    private static let schemes = ["ts3server://", "teamspeak://"]
    private static let tmspk = Rx.make(#"^(?:https?://)?(?:www\.)?tmspk\.gg/(.*)$"#, [.caseInsensitive])
    private static let code = Rx.make(#"^[A-Za-z0-9_-]{4,64}$"#)

    /// Whether [link] is a TeamSpeak link at all (it may still be broken).
    public static func isLink(_ link: String) -> Bool {
        let s = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()
        return schemes.contains { lower.hasPrefix($0) } || Rx.first(tmspk, in: s) != nil
    }

    /// The link's parts, or nil when it isn't one or names no usable address.
    public static func parse(_ link: String) -> JoinLink? {
        var s = link.trimmingCharacters(in: .whitespacesAndNewlines)
        // tmspk.gg: what its page turns into (s= an address, else an invite's code)
        if let m = Rx.first(tmspk, in: s) {
            let path = m[1]
            s = path.hasPrefix("s=") || path.hasPrefix("s/") ? "teamspeak://" + path.dropFirst(2) : "teamspeak://invite=" + head(path)
        }
        guard let scheme = schemes.first(where: { s.lowercased().hasPrefix($0) }) else { return nil }
        let rest = String(s.dropFirst(scheme.count))
        // An invite: only its code here; its server comes from TeamSpeak's invite service
        let start = head(rest)
        if start.lowercased().hasPrefix("invite=") || start.lowercased().hasPrefix("invite/") {
            let c = decode(String(start.dropFirst(7)))
            return Rx.first(code, in: c) == nil ? nil : JoinLink(address: "", invite: c)
        }
        var q = [String: String]()
        if let mark = rest.firstIndex(of: "?") {
            for part in rest[rest.index(after: mark)...].components(separatedBy: "&") {
                guard let eq = part.firstIndex(of: "=") else { continue }
                q[part[..<eq].lowercased()] = decode(String(part[part.index(after: eq)...]))
            }
        }
        var host = decode(start)
        if host.isEmpty || host.lowercased() == "connect" {
            guard let named = q["address"] ?? q["addr"] ?? q["server"] else { return nil }
            host = named
        }
        host = host.components(separatedBy: "/")[0]
        guard let typed = ServerAddress.parse(host) else { return nil }
        // The address's own port wins over ?port=
        var port = typed.port
        if port == nil, let p = q["port"] {
            guard let n = Int(p), (1...65535).contains(n) else { return nil }
            port = n
        }
        var address = typed.host
        if let p = port { address = typed.host.contains(":") ? "[\(typed.host)]:\(p)" : "\(typed.host):\(p)" }
        var channel = (q["channel"] ?? "").trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if channel.isEmpty, let id = q["cid"].flatMap({ Int($0) }), id > 0 { channel = "/\(id)" }
        return JoinLink(address: address,
                        nickname: String((q["nickname"] ?? "").trimmingCharacters(in: .whitespaces).prefix(30)),
                        password: q["password"] ?? "", channel: channel, channelPassword: q["channelpassword"] ?? "",
                        token: (q["token"] ?? q["privilegekey"] ?? "").trimmingCharacters(in: .whitespaces))
    }

    /// What comes before the parameters, without the slashes at its end.
    private static func head(_ s: String) -> String {
        var out = String(s.prefix { $0 != "?" && $0 != "#" })
        while out.hasSuffix("/") { out.removeLast() }
        return out
    }

    /// A plus is a plus in these links (not a space).
    private static func decode(_ s: String) -> String { s.removingPercentEncoding ?? s }
}

/// TeamSpeak's invite links (`tmspk.gg/<code>`, made with "Create Invite" in the TeamSpeak app): the code is looked up from
/// TeamSpeak's invite service, as the TeamSpeak app does, which answers with the server's address and name and, when the
/// invite is to a channel, the channel. An invite expires; then the service no longer knows it.
public enum Invites {
    public struct Invite: Equatable {
        public var address: String
        public var name: String
        public var channelId: Int?
        public var channelName: String
    }

    /// Asks the invite service: the code in, its answer (JSON) out; nil when it knows no such invite.
    public typealias Lookup = (String) throws -> String?

    /// TeamSpeak's own invite service. Gives up after a few seconds; blocks, so never on the main thread.
    public static let teamSpeak: Lookup = { code in
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_")
        guard let q = code.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://invites.teamspeak.com/query/?id=" + q) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let done = DispatchSemaphore(value: 0)
        var result: Result<(Data, Int), Error> = .failure(TSProtoError("No answer"))
        let task = URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, error in
            if let data = data, let http = response as? HTTPURLResponse { result = .success((data, http.statusCode)) }
            else if let error = error { result = .failure(error) }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + 7) == .timedOut { task.cancel(); throw TSProtoError("Timed out") }
        let (data, status) = try result.get()
        switch status {
        case 200: return String(decoding: data.prefix(16_384), as: UTF8.self)
        case 404: return nil
        default: throw TSProtoError("HTTP \(status)")
        }
    }

    private static let spacer = Rx.make(#"^\[.*spacer.*\]"#, [.caseInsensitive])

    /// The invite in the service's answer, or nil when it isn't one that can be used: not to a server, expired by its own
    /// time ([now], seconds), or without an address.
    public static func parse(_ json: String, now: Int = Int(Date().timeIntervalSince1970)) -> Invite? {
        guard let m = try? Json.parse(json), m.isObject else { return nil }
        if let type = m["type"], type.text != "server" { return nil }
        if let expires = m["expires"]?.intValue, expires >= 1, expires < now { return nil }
        let given = (m["address"]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let typed = ServerAddress.parse(given) else { return nil }
        // The TeamSpeak app writes the default port into the invite even when the server was typed without one: for a name,
        // that's left off, so its DNS entry (which may name another host and port) is used as for a typed name
        let address = typed.port == ServerAddress.defaultPort && !ServerAddress.isIpLiteral(typed.host) ? typed.host : given
        let id = (m["channel_id"]?.text).flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
        let channel = id == nil ? "" : Rx.replace(spacer, in: m["channel_name"]?.text ?? "") { _, _ in "" }
        return Invite(address: address, name: String((m["name"]?.text ?? "").trimmingCharacters(in: .whitespaces).prefix(80)),
                      channelId: id, channelName: String(channel.trimmingCharacters(in: .whitespaces).prefix(80)))
    }

    /// [link] (an invite) with its server filled in, and the channel to join first. Nil when there's no such invite (or it
    /// has expired); trouble reaching the service throws.
    public static func resolve(_ link: JoinLink, lookup: Lookup = teamSpeak) throws -> JoinLink? {
        if link.invite.isEmpty { return link }
        guard let answer = try lookup(link.invite), let found = parse(answer) else { return nil }
        var out = link
        out.address = found.address
        out.invite = ""
        out.serverName = found.name
        if let id = found.channelId { out.channel = "/\(id)" }
        out.channelName = found.channelName
        return out
    }
}
