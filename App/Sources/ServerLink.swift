import Foundation

/// A ts3server:// link (as TeamSpeak servers' "connect" links and web pages offer): where to connect, and
/// optionally a nickname and the server password. Opening one fills in the connect screen; nothing connects by itself.
struct ServerLink: Equatable {
    var address: String
    var nickname: String?
    var password: String?

    static func from(_ url: URL) -> ServerLink? {
        guard url.scheme?.lowercased() == "ts3server",
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = c.host, !host.isEmpty else { return nil }
        func q(_ name: String) -> String? { c.queryItems?.first { $0.name.lowercased() == name }?.value }
        var address = host.contains(":") ? "[\(host)]" : host
        if let port = c.port ?? q("port").flatMap({ Int($0) }), (1...65535).contains(port) { address += ":\(port)" }
        let nick = q("nickname").flatMap { $0.isEmpty ? nil : $0 }
        let pass = q("password").flatMap { $0.isEmpty ? nil : $0 }
        return ServerLink(address: address, nickname: nick, password: pass)
    }
}
