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
    var ownClientId: Int { get }
}

extension TsClient: FileTransferHost { public var ownClientId: Int { clientId } }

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

    private let http: S3Http
    private var _s3 = false
    private var _ownUid = ""
    private var newFolders = Set<NewFolder>()
    private struct NewFolder: Hashable { let cid: Int; let path: String }

    public static let fileNotFound = 2051
    public static let invalidPath = 2054
    public static let noPermission = 2568
    private static let filePermissions = 2049 // S3: "invalid file permissions", no right to send or replace
    private static let batch = 100 // files per S3 command when a whole folder is deleted or renamed

    public init(host: FileTransferHost, portOverride: Int? = nil, http: S3Http = S3UrlSession()) {
        self.host = host
        self.portOverride = portOverride
        self.http = http
    }

    deinit { (http as? S3UrlSession)?.finish() }

    /// Whether this server keeps its files in S3 storage (it said so when we connected).
    public var s3: Bool { lock.lock(); defer { lock.unlock() }; return _s3 }
    private var ownUid: String { lock.lock(); defer { lock.unlock() }; return _ownUid }

    private func nextId() -> Int {
        lock.lock(); defer { lock.unlock() }
        counter = counter % 65535 + 1
        return counter
    }

    /// Every command from the server (any thread).
    public func onCommand(_ cmd: Command) {
        switch cmd.name {
        case "initserver":
            lock.lock(); _s3 = S3Files.offered(cmd["virtualserver_capability_extensions"]); lock.unlock()
        case "notifycliententerview":
            let me = host?.ownClientId ?? 0
            for g in cmd.groups where me != 0 && g["clid"] == "\(me)" {
                if let uid = g["client_unique_identifier"] { lock.lock(); _ownUid = uid; lock.unlock() }
            }
        default: break
        }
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
        if s3 {
            do { return try s3Download(cid: cid, name: name, maxBytes: maxBytes, cpw: cpw) }
            catch let e as FileTransferError {
                // An avatar or icon from before the server moved to S3 is still where the old way put it
                if cid != 0 || e.code != FileTransfer.fileNotFound { throw e }
            }
        }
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
        if s3 { return try s3Upload(cid: cid, name: name, data: data, cpw: cpw, overwrite: overwrite) }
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
        if s3 {
            let extra = lockedFolders().filter { $0.cid == cid }.map { $0.path }
            return S3Files.entries(try s3Items(cid, cpw), path: path, extraFolders: extra)
        }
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
        if s3 {
            let path = "/" + dirname.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            try S3Files.checkPath(path)
            lock.lock(); newFolders.insert(NewFolder(cid: cid, path: path)); lock.unlock()
            return
        }
        try simple("ftcreatedir", [("cid", cid), ("cpw", cpw), ("dirname", dirname)], allowing: FileTransfer.fileExists)
    }

    /// Deletes [name] (a full path); a folder goes with everything in it.
    public func delete(cid: Int, name: String, cpw: String = "") throws {
        if s3 { return try s3Delete(cid: cid, name: name, cpw: cpw) }
        try simple("ftdeletefile", [("cid", cid), ("cpw", cpw), ("name", name)])
    }

    /// Renames (or moves) [from] to [to], both full paths. The server replaces a file already called [to] without a word.
    public func rename(cid: Int, from: String, to: String, cpw: String = "") throws {
        if s3 { return try s3Rename(cid: cid, from: from, to: to, cpw: cpw) }
        try simple("ftrenamefile", [("cid", cid), ("cpw", cpw), ("tcid", cid), ("tcpw", cpw), ("oldname", from), ("newname", to)])
    }
}


// MARK: The S3 way

extension FileTransfer {
    fileprivate func lockedFolders() -> [(cid: Int, path: String)] {
        lock.lock(); defer { lock.unlock() }
        return newFolders.map { (cid: $0.cid, path: $0.path) }
    }

    private func refusal(_ id: Int, _ msg: String) -> FileTransferError {
        FileTransferError(msg.isEmpty ? "refused" : msg, code: id == FileTransfer.filePermissions ? FileTransfer.noPermission : id)
    }

    /// Sends an S3 command; done when the server's last word comes.
    private func s3Done(_ cmd: String, _ rc: String) throws {
        let _: Bool = try request(cmd) { c -> Bool? in
            guard c["return_code"] == rc else { return nil }
            if c.name == "error" {
                let id = Int(c["id"] ?? "") ?? 0
                if id != 0 { throw self.refusal(id, c["msg"] ?? "") }
                return true
            }
            if let ok = c["success"] { if ok == "1" { return true } else { throw FileTransferError("The server didn't take the file") } }
            return nil
        }
    }

    /// Every file in channel [cid]'s S3 files.
    func s3Items(_ cid: Int, _ cpw: String) throws -> [S3Files.Item] {
        let rc = "ft-\(nextId())"
        return try request(Commands.build("s3ft_list_files", ("chid", cid), ("chpw", cpw), ("return_code", rc))) { c -> [S3Files.Item]? in
            guard c["return_code"] == rc else { return nil }
            if c.name == "error" {
                let id = Int(c["id"] ?? "") ?? 0
                if id == 0 || id == 1281 { return [] } // no list at all: nothing there
                throw self.refusal(id, c["msg"] ?? "")
            }
            if let b64 = c["b64_json"] { return try S3Files.parseList(b64) }
            return nil
        }
    }

    /// A one-time address for [key]: GET to fetch it, PUT (with its [length]) to send it.
    private func s3Address(_ cid: Int, _ cpw: String, _ key: String, _ verb: String, _ length: Int64) throws -> String {
        try S3Files.checkPath(key)
        let rc = "ft-\(nextId())"
        let url: String = try request(S3Files.presign(cid: cid, cpw: cpw, key: key, verb: verb, length: length, rc: rc)) { c -> String? in
            guard c["return_code"] == rc else { return nil }
            if c.name == "error" {
                let id = Int(c["id"] ?? "") ?? 0
                throw id != 0 ? self.refusal(id, c["msg"] ?? "") : FileTransferError("TeamSpeak gave no file address")
            }
            for g in c.groups { if let u = g["url"], !u.isEmpty { return u } }
            return nil
        }
        _ = try S3Files.host(url)
        return url
    }

    func s3Download(cid: Int, name: String, maxBytes: Int64, cpw: String) throws -> Bytes {
        slots.wait(); defer { slots.signal() }
        let url = try s3Address(cid, cpw, try S3Files.key(cid: cid, name: name, ownUid: ownUid), "GET", 0)
        let (status, data) = try http.get(url, maxBytes: maxBytes)
        if !(200...299).contains(status) { throw S3Files.problem(status) }
        if Int64(data.count) > maxBytes { throw FileTransferError("The file is too big") }
        return Bytes(data)
    }

    func s3Upload(cid: Int, name: String, data: Bytes, cpw: String, overwrite: Bool) throws {
        let key = try S3Files.key(cid: cid, name: name, ownUid: ownUid)
        // The storage would replace a file without a word: a name already there is refused, as the old way does
        if !overwrite, try s3Items(cid, cpw).contains(where: { $0.path == key }) {
            throw FileTransferError("The file already exists", code: FileTransfer.fileExists)
        }
        do {
            slots.wait(); defer { slots.signal() }
            let url = try s3Address(cid, cpw, key, "PUT", Int64(data.count))
            let status = try http.put(url, data: Data(data))
            if !(200...299).contains(status) { throw S3Files.problem(status) }
        }
        // The server lists the file once told
        let rc = "ft-\(nextId())"
        try s3Done(Commands.build("s3ft_upload_done_notification", ("chid", cid), ("chpw", cpw), ("return_code", rc)), rc)
        removeNewFolders(cid) { key.hasPrefix($0 + "/") }
    }

    private func removeNewFolders(_ cid: Int, where match: (String) -> Bool) {
        lock.lock(); newFolders = newFolders.filter { !($0.cid == cid && match($0.path)) }; lock.unlock()
    }

    private func inside(_ items: [S3Files.Item], _ path: String) -> [String] { items.map { $0.path }.filter { $0.hasPrefix(path + "/") } }

    func s3Delete(cid: Int, name: String, cpw: String) throws {
        let key = try S3Files.key(cid: cid, name: name, ownUid: ownUid)
        let items = try s3Items(cid, cpw)
        let all = inside(items, key) + items.filter { $0.path == key }.map { $0.path }
        lock.lock()
        let before = newFolders.count
        newFolders = newFolders.filter { !($0.cid == cid && ($0.path == key || $0.path.hasPrefix(key + "/"))) }
        let forgot = newFolders.count != before
        lock.unlock()
        if all.isEmpty {
            if forgot { return }
            throw FileTransferError("File not found", code: FileTransfer.fileNotFound)
        }
        if all.count == 1 && all[0] == key {
            let rc = "ft-\(nextId())"
            return try s3Done(Commands.build("s3ft_deletefile", ("chid", cid), ("chpw", cpw), ("key", key), ("return_code", rc)), rc)
        }
        var at = 0
        while at < all.count {
            let part = Array(all[at..<min(all.count, at + FileTransfer.batch)]); at += FileTransfer.batch
            let rc = "ft-\(nextId())"
            try s3Done(S3Files.deleteMany(cid: cid, cpw: cpw, keys: part, rc: rc), rc)
        }
    }

    func s3Rename(cid: Int, from: String, to: String, cpw: String) throws {
        let old = try S3Files.key(cid: cid, name: from, ownUid: ownUid)
        let new = try S3Files.key(cid: cid, name: to, ownUid: ownUid)
        try S3Files.checkPath(new)
        let items = try s3Items(cid, cpw)
        // A folder made here and still empty: only its name here changes
        lock.lock()
        let made = newFolders.filter { $0.cid == cid && ($0.path == old || $0.path.hasPrefix(old + "/")) }
        for f in made {
            newFolders.remove(f)
            newFolders.insert(NewFolder(cid: cid, path: new + String(f.path.dropFirst(old.count))))
        }
        lock.unlock()
        let files = inside(items, old)
        if files.isEmpty {
            if !items.contains(where: { $0.path == old }) {
                if !made.isEmpty { return }
                throw FileTransferError("File not found", code: FileTransfer.fileNotFound)
            }
            let rc = "ft-\(nextId())"
            return try s3Done(Commands.build("s3ft_renamefile", ("chid", cid), ("chpw", cpw), ("key_old", old), ("key_new", new), ("return_code", rc)), rc)
        }
        var at = 0
        while at < files.count {
            let part = Array(files[at..<min(files.count, at + FileTransfer.batch)]); at += FileTransfer.batch
            let rc = "ft-\(nextId())"
            try s3Done(S3Files.renameMany(cid: cid, cpw: cpw, pairs: part.map { ($0, new + String($0.dropFirst(old.count))) }, rc: rc), rc)
        }
    }
}
