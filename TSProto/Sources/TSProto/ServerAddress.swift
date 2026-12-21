import Foundation
#if canImport(Darwin)
import Darwin
#endif

/**
 From what a person types to the server's real address and port, the way TeamSpeak apps do it:
 a port given → that; a server nickname (a name without a dot) → what TeamSpeak's nickname service says; else the
 server's DNS entry (`_ts3._udp.<name>`); else TeamSpeak's name service (TSDNS, found through
 `_tsdns._tcp.<domain>`); else the name itself on the default port 9987.
 */
public enum ServerAddress {
    public static let defaultPort = 9987

    /// What was typed: a host and the port, when one was given.
    public struct Typed: Equatable {
        public var host: String
        public var port: Int?
        public init(_ host: String, _ port: Int?) { self.host = host; self.port = port }
    }

    public struct Srv: Equatable {
        public let priority: Int, weight: Int, port: Int, target: String
        public init(_ priority: Int, _ weight: Int, _ port: Int, _ target: String) {
            self.priority = priority; self.weight = weight; self.port = port; self.target = target
        }
    }

    /// Looks up DNS SRV records (empty when there are none).
    public typealias SrvLookup = (String) throws -> [Srv]
    /// Asks TeamSpeak's nickname service: a server nickname in, its "address:port" out (nil: no such nickname).
    public typealias NicknameLookup = (String) throws -> String?

    /// TeamSpeak's own nickname service, as the TeamSpeak apps ask it: a plain-text "address:port" for a known
    /// nickname (or an address a line), 404 for an unknown one. Gives up after a few seconds.
    public static let myTeamSpeakNicknames: NicknameLookup = { nickname in
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let q = nickname.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://named.myteamspeak.com/lookup?name=" + q) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        let sem = DispatchSemaphore(value: 0)
        var result: Result<(Data, Int), Error> = .failure(TSProtoError("No answer"))
        let task = URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, error in
            if let data = data, let http = response as? HTTPURLResponse { result = .success((data, http.statusCode)) }
            else if let error = error { result = .failure(error) }
            sem.signal()
        }
        task.resume()
        if sem.wait(timeout: .now() + 6) == .timedOut { task.cancel(); throw TSProtoError("Timed out") }
        let (data, code) = try result.get()
        switch code {
        case 200:
            // An address is short: a few hundred bytes at most
            let text = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        case 404: return nil
        default: throw TSProtoError("HTTP \(code)")
        }
    }

    private static let hostname = Rx.make("^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*\\.?\\z")
    private static let scheme = Rx.make("^(?:ts3server|ts|https?)://", .caseInsensitive)
    private static let ipv4 = Rx.make("^[0-9]{1,3}(\\.[0-9]{1,3}){3}\\z")

    /// A name the nickname service may know: no dot, no port, not an address, not this device.
    public static func isNickname(_ typed: Typed) -> Bool {
        typed.port == nil && !typed.host.contains(".") && !isIpLiteral(typed.host) && typed.host.lowercased() != "localhost"
    }

    private static func before(_ s: String, _ c: Character) -> String {
        if let i = s.firstIndex(of: c) { return String(s[..<i]) }
        return s
    }

    private static func after(_ s: String, _ c: Character, missing: String) -> String {
        if let i = s.firstIndex(of: c) { return String(s[s.index(after: i)...]) }
        return missing
    }

    /// "host", "host:port", "[ipv6]:port", an IPv6 address, a ts3server:// link (its port also as `?port=`), or the
    /// same written as a web address (`https://ts.example.com/`).
    public static func parse(_ input: String) -> Typed? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let link: String
        if let m = scheme.firstMatch(in: trimmed, options: [], range: NSRange(location: 0, length: (trimmed as NSString).length)) {
            link = (trimmed as NSString).substring(from: m.range.location + m.range.length)
        } else {
            link = trimmed
        }
        let t = before(before(before(link, "?"), "#"), "/")
        if t.isEmpty || t.contains(where: { $0.isWhitespace }) { return nil }
        // A link's port can come after the address: ts3server://ts.example.com?port=9988&nickname=...
        // (a port in the address itself wins)
        let linkPort = after(link, "?", missing: "").split(separator: "&", omittingEmptySubsequences: false)
            .first(where: { $0.hasPrefix("port=") }).map { String($0.dropFirst(5)) }
        if let linkPort = linkPort, t != link {
            guard var typed = parse(t) else { return nil }
            if typed.port != nil { return typed }
            guard let port = Int(linkPort), (1...65535).contains(port) else { return nil }
            typed.port = port
            return typed
        }
        let typed: Typed
        if t.hasPrefix("[") {
            guard t.contains("]") else { return nil }
            var rest = after(t, "]", missing: "")
            if rest.hasPrefix(":") { rest.removeFirst() }
            var port: Int?
            if !rest.isEmpty {
                guard let p = Int(rest) else { return nil }
                port = p
            }
            typed = Typed(before(after(t, "[", missing: ""), "]"), port)
        } else if t.filter({ $0 == ":" }).count == 1 {
            guard let p = Int(after(t, ":", missing: "")) else { return nil }
            typed = Typed(before(t, ":"), p)
        } else {
            typed = Typed(t, nil)
        }
        if typed.host.isEmpty { return nil }
        if let p = typed.port, !(1...65535).contains(p) { return nil }
        return typed
    }

    public static func isIpLiteral(_ host: String) -> Bool {
        host.contains(":") || Rx.first(ipv4, in: host) != nil
    }

    /// The address to connect to, with a note of how it was found.
    public struct Resolved: Equatable {
        public let host: String
        public let port: Int
        public let how: String
        public init(_ host: String, _ port: Int, _ how: String) { self.host = host; self.port = port; self.how = how }
    }

    private static func trimDots(_ s: String) -> String {
        var s = s
        while s.hasSuffix(".") { s.removeLast() }
        return s
    }

    public static func resolve(_ typed: Typed, dns: SrvLookup, nicknames: NicknameLookup? = nil, log: (String) -> Void = { _ in }) -> Resolved {
        if isIpLiteral(typed.host) { return Resolved(typed.host, typed.port ?? defaultPort, "as typed") }
        let name = trimDots(typed.host).lowercased()
        // A name with a port: its host's TSDNS still says where the server is, as the TeamSpeak apps ask it. Some hosts'
        // own domain is a web server, and TSDNS points elsewhere ("ip:$PORT", the port as typed)
        if let port = typed.port {
            return askTsdns(name, dns, port, log) ?? Resolved(typed.host, port, "as typed")
        }

        // 0. A server nickname: TeamSpeak's nickname service knows where it is (an unknown one goes on as a name)
        if let nicknames = nicknames, isNickname(Typed(name, nil)) {
            do {
                // As typed: the service doesn't mind the case, but the nickname is the owner's to spell
                let answer = try nicknames(trimDots(typed.host))
                // An address a line: some nicknames have two (IPv4, then IPv6). IPv4 first, which every network reaches
                var candidates = [Typed]()
                for line in (answer ?? "").components(separatedBy: .newlines) {
                    if let t = parse(line.trimmingCharacters(in: .whitespacesAndNewlines)),
                       isIpLiteral(t.host) || Rx.first(hostname, in: t.host) != nil { candidates.append(t) }
                }
                let found = candidates.enumerated().sorted { a, b in
                    let x = a.element.host.contains(":"), y = b.element.host.contains(":")
                    return x != y ? (!x && y) : a.offset < b.offset
                }.first?.element
                if let found = found {
                    // A name without a port goes through the usual steps (its DNS entry may name another host and port)
                    if found.port != nil || isIpLiteral(found.host) { return Resolved(found.host, found.port ?? defaultPort, "nickname") }
                    let r = resolve(found, dns: dns, nicknames: nil, log: log)
                    return Resolved(r.host, r.port, "nickname, then \(r.how)")
                }
                if answer != nil { log("Nickname \(LogPrivacy.server(name)): an answer that isn't an address") }
            } catch {
                log("Nickname lookup for \(LogPrivacy.server(name)) failed: \(LogPrivacy.text("\(error)"))")
            }
        }

        // 1. The server's own DNS entry
        do {
            if let s = pick(try dns("_ts3._udp.\(name)")) { return Resolved(trimDots(s.target), s.port, "DNS entry") }
        } catch {
            log("DNS lookup for \(LogPrivacy.server(name)) failed: \(LogPrivacy.text("\(error)"))")
        }

        // 2. TeamSpeak's name service, for the name and the domains above it
        if let r = askTsdns(name, dns, nil, log) { return r }

        // 3. The name itself
        return Resolved(name, defaultPort, "name")
    }

    /// Asks the TSDNS servers of [name] and the domains above it; [port] is the one typed, if any.
    private static func askTsdns(_ name: String, _ dns: SrvLookup, _ port: Int?, _ log: (String) -> Void) -> Resolved? {
        for domain in parents(name) {
            let services = (try? dns("_tsdns._tcp.\(domain)")) ?? []
            for s in ordered(services) {
                do {
                    if let r = try tsdns(host: s.target, port: s.port, name: name, typedPort: port) { return r }
                } catch {
                    log("TSDNS at \(LogPrivacy.server(s.target)):\(s.port) failed: \(LogPrivacy.text("\(error)"))")
                }
            }
        }
        return nil
    }

    /// "a.b.example.com" → itself, "b.example.com", "example.com".
    static func parents(_ name: String) -> [String] {
        let labels = name.components(separatedBy: ".")
        if labels.count < 2 { return [name] }
        return (0...(labels.count - 2)).map { labels.dropFirst($0).joined(separator: ".") }
    }

    /// Priority first, then the heavier weight; records alike keep their order.
    private static func ordered(_ records: [Srv]) -> [Srv] {
        records.enumerated().sorted { a, b in
            if a.element.priority != b.element.priority { return a.element.priority < b.element.priority }
            if a.element.weight != b.element.weight { return a.element.weight > b.element.weight }
            return a.offset < b.offset
        }.map { $0.element }
    }

    private static func pick(_ records: [Srv]) -> Srv? {
        ordered(records.filter { !$0.target.isEmpty && $0.target != "." && $0.port > 0 }).first
    }

    /// Asks a TSDNS server: send the name, get "address:port" back (or "404"). The answer's port can be "$PORT": the port
    /// the person typed ([typedPort]), else the default one.
    private static func tsdns(host: String, port: Int, name: String, typedPort: Int?) throws -> Resolved? {
        let reply = try TcpAsk.ask(host: trimDots(host), port: port, send: Array(name.utf8), timeout: 3, maxBytes: 1024)
        let raw = String(decoding: reply, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = raw.replacingOccurrences(of: "$PORT", with: String(typedPort ?? defaultPort))
        if answer.hasPrefix("404") || answer.lowercased().contains("no match") { return nil }
        guard let found = parse(answer) else { return nil }
        // An answer without a port keeps the one typed
        return Resolved(found.host, found.port ?? typedPort ?? defaultPort, "TSDNS")
    }
}

/// One short question over TCP, answered until the other end closes (blocking; call it off the main thread).
enum TcpAsk {
    static func ask(host: String, port: Int, send: [UInt8], timeout: Int, maxBytes: Int) throws -> [UInt8] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, String(port), &hints, &list)
        guard rc == 0, let first = list else { throw TSProtoError("Unknown host") }
        defer { freeaddrinfo(list) }
        var lastError = "Could not connect"
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let ai = cursor {
            cursor = ai.pointee.ai_next
            let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, ai.pointee.ai_protocol)
            if fd < 0 { continue }
            defer { close(fd) }
            let flags = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            let c = connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen)
            if c != 0 {
                guard errno == EINPROGRESS else { lastError = "Connect failed"; continue }
                var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                guard poll(&p, 1, Int32(timeout * 1000)) > 0 else { lastError = "Connect timed out"; continue }
                var err: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
                if err != 0 { lastError = "Connect failed"; continue }
            }
            _ = fcntl(fd, F_SETFL, flags)
            var tv = timeval(tv_sec: timeout, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var sent = 0
            while sent < send.count {
                let n = send.withUnsafeBytes { Darwin.send(fd, $0.baseAddress! + sent, send.count - sent, 0) }
                if n <= 0 { throw TSProtoError("Send failed") }
                sent += n
            }
            var out = [UInt8]()
            var buf = [UInt8](repeating: 0, count: 256)
            while out.count < maxBytes {
                let n = recv(fd, &buf, buf.count, 0)
                if n <= 0 { break }
                out.append(contentsOf: buf[0..<n])
            }
            return out
        }
        throw TSProtoError(lastError)
    }
}

/// Builds DNS SRV queries and reads answers (for platforms that hand over raw DNS messages).
public enum DnsMessage {
    public static let typeSrv = 33

    public static func srvQuery(_ name: String, id: Int = 0x4d54) -> [UInt8] {
        var out: [UInt8] = [UInt8((id >> 8) & 0xff), UInt8(id & 0xff), 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0] // RD, 1 question
        for label in trimDots(name).components(separatedBy: ".") {
            let b = Array(label.utf8)
            out.append(UInt8(b.count))
            out.append(contentsOf: b)
        }
        out += [0, 0, UInt8(typeSrv), 0, 1]
        return out
    }

    private static func trimDots(_ s: String) -> String {
        var s = s
        while s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// The SRV records of an answer; throws when the message is cut short or malformed.
    public static func parseSrv(_ msg: [UInt8]) throws -> [ServerAddress.Srv] {
        func u16(_ i: Int) throws -> Int {
            guard i >= 0, i + 1 < msg.count else { throw TSProtoError("Short DNS message") }
            return (Int(msg[i]) << 8) | Int(msg[i + 1])
        }
        if msg.count < 12 { return [] }
        let qd = try u16(4)
        let an = try u16(6)
        var pos = 12
        for _ in 0..<qd { pos = try skipName(msg, pos) + 4 }
        var out = [ServerAddress.Srv]()
        for _ in 0..<an {
            pos = try skipName(msg, pos)
            let type = try u16(pos)
            let len = try u16(pos + 8)
            let data = pos + 10
            if type == typeSrv && len >= 7 {
                out.append(ServerAddress.Srv(try u16(data), try u16(data + 2), try u16(data + 4), try readName(msg, data + 6)))
            }
            pos = data + len
        }
        return out
    }

    private static func skipName(_ msg: [UInt8], _ start: Int) throws -> Int {
        var pos = start
        while true {
            guard pos >= 0, pos < msg.count else { throw TSProtoError("Short DNS message") }
            let len = Int(msg[pos])
            if len == 0 { return pos + 1 }
            if len & 0xc0 == 0xc0 { return pos + 2 }
            pos += 1 + len
        }
    }

    private static func readName(_ msg: [UInt8], _ start: Int) throws -> String {
        var labels = [String]()
        var pos = start
        var jumps = 0
        while jumps < 20 {
            guard pos >= 0, pos < msg.count else { throw TSProtoError("Short DNS message") }
            let len = Int(msg[pos])
            if len == 0 { break }
            if len & 0xc0 == 0xc0 {
                guard pos + 1 < msg.count else { throw TSProtoError("Short DNS message") }
                pos = ((len & 0x3f) << 8) | Int(msg[pos + 1])
                jumps += 1
            } else {
                guard pos + 1 + len <= msg.count else { throw TSProtoError("Short DNS message") }
                labels.append(String(decoding: msg[(pos + 1)..<(pos + 1 + len)], as: UTF8.self))
                pos += 1 + len
            }
        }
        return labels.joined(separator: ".")
    }
}
