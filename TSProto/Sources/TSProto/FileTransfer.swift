import Foundation

public struct FileTransferError: Error, CustomStringConvertible {
    public let message: String
    public let code: Int
    public init(_ message: String, code: Int = 0) { self.message = message; self.code = code }
    public var description: String { message }
}

/// What a file transfer needs of the connection (the real client, or a stand-in in the tests).
public protocol FileTransferHost: AnyObject {
    func sendCommand(_ cmd: String)
    var serverAddress: String? { get }
}

extension TsClient: FileTransferHost {}

/**
 TeamSpeak's file transfers, as WebTS does them (pictures, icons and avatars): the request goes over the connection
 (ftinitdownload); the server answers with a key and a port, and the bytes go over a TCP connection to that port:
 first the key, then the file.

 The calls block, so they belong on a background thread (never the connection's). Feed every command to `onCommand`.
 */
public final class FileTransfer {
    private final class Waiter {
        let pick: (Command) throws -> Any?
        let done = DispatchSemaphore(value: 0)
        var result: Result<Any, Error>?
        init(_ pick: @escaping (Command) throws -> Any?) { self.pick = pick }
    }

    private weak var host: FileTransferHost?
    private let portOverride: Int?
    private let lock = NSLock()
    private var waiters = [Waiter]()
    private var counter = 0
    private let slots = DispatchSemaphore(value: 4)
    private static let answerSeconds = 15.0
    private static let transferSeconds = 60

    public init(host: FileTransferHost, portOverride: Int? = nil) {
        self.host = host
        self.portOverride = portOverride
    }

    private func nextId() -> Int {
        lock.lock(); defer { lock.unlock() }
        counter = counter % 65535 + 1
        return counter
    }

    /// Every command from the server (any thread).
    public func onCommand(_ cmd: Command) {
        lock.lock(); let all = waiters; lock.unlock()
        for w in all where w.result == nil {
            do {
                if let v = try w.pick(cmd) { w.result = .success(v); w.done.signal() }
            } catch {
                w.result = .failure(error); w.done.signal()
            }
        }
    }

    public func onDisconnected() {
        lock.lock(); let all = waiters; lock.unlock()
        for w in all where w.result == nil { w.result = .failure(FileTransferError("The connection closed")); w.done.signal() }
    }

    private func request<T>(_ command: String, _ pick: @escaping (Command) throws -> T?) throws -> T {
        let w = Waiter { try pick($0) }
        lock.lock(); waiters.append(w); lock.unlock()
        defer { lock.lock(); waiters.removeAll { $0 === w }; lock.unlock() }
        guard let host = host else { throw FileTransferError("Not connected") }
        host.sendCommand(command)
        if w.done.wait(timeout: .now() + FileTransfer.answerSeconds) == .timedOut { throw FileTransferError("TeamSpeak didn't answer") }
        switch w.result {
        case .success(let v): return v as! T
        case .failure(let e): throw e
        case .none: throw FileTransferError("failed")
        }
    }

    private struct Start { let serverftfid: String; let key: String; let port: Int; let size: Int64 }

    private func start(_ command: String, _ params: [(String, Any?)], started: String) throws -> Start {
        let ftid = nextId()
        let rc = "ft-\(nextId())"
        let cmd = Commands.build(command, [("clientftfid", ftid)] + params + [("return_code", rc)])
        return try request(cmd) { c -> Start? in
            let p = c.params
            if c.name == started, Int(p["clientftfid"] ?? "") == ftid {
                let port = Int(p["port"] ?? "") ?? 0
                let key = p["ftkey"] ?? ""
                if key.isEmpty || !(1...65535).contains(port) { throw FileTransferError("TeamSpeak gave no transfer address") }
                return Start(serverftfid: p["serverftfid"] ?? "", key: key, port: port, size: Int64(p["size"] ?? "") ?? 0)
            }
            if c.name == "notifystatusfiletransfer", Int(p["clientftfid"] ?? "") == ftid {
                let msg = p["msg"] ?? ""
                throw FileTransferError(msg.isEmpty ? "refused" : msg, code: Int(p["status"] ?? "") ?? 0)
            }
            if c.name == "error", c["return_code"] == rc {
                let id = Int(c["id"] ?? "") ?? 0
                if id != 0 { throw FileTransferError((c["msg"] ?? "").isEmpty ? "refused" : c["msg"]!, code: id) }
            }
            return nil
        }
    }

    /// Downloads [name] (a full path) from channel [cid]'s files (channel 0: the server's own); refused when over [maxBytes].
    public func download(cid: Int, name: String, maxBytes: Int64, cpw: String = "") throws -> Bytes {
        slots.wait(); defer { slots.signal() }
        let s = try start("ftinitdownload", [("name", name), ("cid", cid), ("cpw", cpw), ("seekpos", 0)], started: "notifystartdownload")
        if s.size > maxBytes {
            if !s.serverftfid.isEmpty { host?.sendCommand(Commands.build("ftstop", ("serverftfid", s.serverftfid), ("delete", 0))) }
            throw FileTransferError("The file is too big")
        }
        if s.size == 0 { return [] }
        guard let address = host?.serverAddress else { throw FileTransferError("Not connected") }
        let fd = try FileTransfer.connect(address, portOverride ?? s.port)
        defer { close(fd) }
        try FileTransfer.writeAll(fd, Array(s.key.utf8))
        var out = Bytes()
        out.reserveCapacity(Int(s.size))
        var buf = Bytes(repeating: 0, count: 65536)
        while Int64(out.count) < s.size {
            let want = min(buf.count, Int(s.size) - out.count)
            let n = buf.withUnsafeMutableBytes { read(fd, $0.baseAddress, want) }
            if n <= 0 { throw FileTransferError("The download connection closed early") }
            out.append(contentsOf: buf[0..<n])
        }
        return out
    }

    /// Uploads [data] as [name] (a full path) into channel [cid]'s files (channel 0: the server's own, e.g. "/avatar").
    /// A name already there is refused unless [overwrite].
    public func upload(cid: Int, name: String, data: Bytes, overwrite: Bool = false, cpw: String = "") throws {
        slots.wait(); defer { slots.signal() }
        let s = try start("ftinitupload",
                          [("name", name), ("cid", cid), ("cpw", cpw), ("size", data.count), ("overwrite", overwrite ? 1 : 0), ("resume", 0)],
                          started: "notifystartupload")
        guard let address = host?.serverAddress else { throw FileTransferError("Not connected") }
        let fd = try FileTransfer.connect(address, portOverride ?? s.port)
        defer { close(fd) }
        try FileTransfer.writeAll(fd, Array(s.key.utf8))
        try FileTransfer.writeAll(fd, data)
        shutdown(fd, SHUT_WR)
        // the server closes its side once it has everything
        var buf = Bytes(repeating: 0, count: 64)
        while buf.withUnsafeMutableBytes({ read(fd, $0.baseAddress, 64) }) > 0 {}
    }

    // MARK: Sockets

    private static func connect(_ host: String, _ port: Int) throws -> Int32 {
        var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM; hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let info = res else { throw FileTransferError("Bad server address") }
        defer { freeaddrinfo(res) }
        let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
        if fd < 0 { throw FileTransferError("No socket") }
        var tv = timeval(tv_sec: transferSeconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        if Darwin.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen) != 0 {
            close(fd)
            throw FileTransferError("Couldn't reach the server's file port")
        }
        return fd
    }

    private static func writeAll(_ fd: Int32, _ bytes: Bytes) throws {
        var sent = 0
        while sent < bytes.count {
            let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + sent, bytes.count - sent) }
            if n <= 0 { throw FileTransferError("Couldn't send to the server") }
            sent += n
        }
    }
}

// MARK: The file browser

/// A file or folder in a channel's files; [time] in milliseconds (0 when the server gave none).
public struct FileEntry: Equatable {
    public let name: String
    public let folder: Bool
    public let size: Int64
    public let time: Int64
    public init(name: String, folder: Bool, size: Int64, time: Int64) { self.name = name; self.folder = folder; self.size = size; self.time = time }
}

extension FileTransfer {
    public static let fileExists = 2050
    private static let emptyResult = 1281 // "database empty result set": an empty folder

    static func entry(_ g: [String: String]) -> FileEntry? {
        guard let name = g["name"], !name.isEmpty else { return nil }
        // TeamSpeak 6 gives milliseconds, TeamSpeak 3 seconds
        var time = Int64(g["datetime"] ?? "") ?? 0
        if time > 0 && time <= 100_000_000_000 { time *= 1000 }
        return FileEntry(name: name, folder: g["type"] == "0", size: Int64(g["size"] ?? "") ?? 0, time: time)
    }

    private final class ListBox { var items = [FileEntry](); var ours = false }

    /// What's in a folder of channel [cid]'s files ([path] "/" for the top). An empty folder is an empty list;
    /// a missing one, a wrong password or no permission is an error with the server's code. [cpw] is the channel's
    /// password hashed, as when joining.
    public func list(cid: Int, path: String, cpw: String = "") throws -> [FileEntry] {
        let rc = "ft-\(nextId())"
        let box = ListBox()
        let cmd = Commands.build("ftgetfilelist", ("cid", cid), ("cpw", cpw), ("path", path), ("return_code", rc))
        let _: Bool = try request(cmd) { c -> Bool? in
            switch c.name {
            case "notifyfilelist":
                if let first = c.groups.first, first["cid"] != nil { box.ours = first["cid"] == "\(cid)" && first["path"] == path }
                if box.ours { for g in c.groups { if let e = FileTransfer.entry(g) { box.items.append(e) } } }
                return nil
            case "notifyfilelistfinished":
                return c["cid"] == "\(cid)" && c["path"] == path ? true : nil
            case "error" where c["return_code"] == rc:
                let id = Int(c["id"] ?? "") ?? 0
                if id == 0 { return nil }
                if id == FileTransfer.emptyResult { return true }
                throw FileTransferError((c["msg"] ?? "").isEmpty ? "refused" : c["msg"]!, code: id)
            default:
                return nil
            }
        }
        return box.items
    }

    private func simple(_ command: String, _ params: [(String, Any?)], allowing ok: Int? = nil) throws {
        let rc = "ft-\(nextId())"
        let cmd = Commands.build(command, params + [("return_code", rc as Any?)])
        let _: Bool = try request(cmd) { c -> Bool? in
            guard c.name == "error", c["return_code"] == rc else { return nil }
            let id = Int(c["id"] ?? "") ?? 0
            if id != 0 && id != ok { throw FileTransferError((c["msg"] ?? "").isEmpty ? "refused" : c["msg"]!, code: id) }
            return true
        }
    }

    /// A folder in a channel's files ("/Teamsheep"); one that already exists is fine.
    public func createDirectory(cid: Int, dirname: String, cpw: String = "") throws {
        try simple("ftcreatedir", [("cid", cid), ("cpw", cpw), ("dirname", dirname)], allowing: FileTransfer.fileExists)
    }

    /// Deletes [name] (a full path); a folder goes with everything in it.
    public func delete(cid: Int, name: String, cpw: String = "") throws {
        try simple("ftdeletefile", [("cid", cid), ("cpw", cpw), ("name", name)])
    }

    /// Renames (or moves) [from] to [to], both full paths. The server replaces a file already called [to] without a word.
    public func rename(cid: Int, from: String, to: String, cpw: String = "") throws {
        try simple("ftrenamefile", [("cid", cid), ("cpw", cpw), ("tcid", cid), ("tcpw", cpw), ("oldname", from), ("newname", to)])
    }
}
