import Foundation

/**
 TeamSpeak 6's S3 file transfer: a server can keep its files in S3 storage (an option its owner turns on) and then says
 `s3` in `virtualserver_capability_extensions`. Its files are reached through one-time HTTPS addresses the server hands
 out (`s3ft_getpresignedurl`), not through its file transfer port, and they're kept apart from files sent the old way.
 `FileTransfer` uses this on such a server. Ported from PocketTS 1.11 (which took the commands from tsclient-rs).
 */
public enum S3Files {
    public static let ext = "s3"

    /// Whether a server's extension list ("FILETIME,STREAM_P2P,s3") offers S3 file transfer.
    public static func offered(_ extensions: String?) -> Bool {
        (extensions ?? "").split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == ext }
    }

    /// A file in a channel's S3 files: [path] from the channel's top ("/Teamsheep/a.png"), [time] in milliseconds.
    public struct Item: Equatable {
        public let path: String
        public let size: Int64
        public let time: Int64
    }

    private static let iconName = Rx.make(#"^/icon_[0-9]+$"#)

    /// Where a file lives in S3, from the name the old transfer uses: the same path in a channel; in the server's own
    /// files (channel 0) an icon is under /icons, and our avatar is named by our identity ([ownUid]) as everyone else's is.
    public static func key(cid: Int, name: String, ownUid: String) throws -> String {
        var trimmed = Substring(name)
        while trimmed.hasPrefix("/") { trimmed = trimmed.dropFirst() }
        let path = "/" + trimmed
        if cid != 0 { return path }
        if path == Pictures.avatarUploadName {
            guard let first = Pictures.avatarFileNames(uid: ownUid).first else { throw FileTransferError("No identity for the avatar") }
            return first
        }
        if Rx.first(iconName, in: path) != nil { return "/icons" + path }
        return path
    }

    /// A path S3 takes: from the top, no empty, "." or ".." parts, no control characters.
    public static func checkPath(_ path: String) throws {
        let controls = path.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        let bad = !path.hasPrefix("/") || controls || parts.contains { $0.isEmpty || $0 == "." || $0 == ".." }
        if bad { throw FileTransferError("Not a file name the server takes", code: FileTransfer.invalidPath) }
    }

    /// A command with [rows] after the first (S3 commands want a file's details on a row of their own).
    public static func command(_ name: String, first: [(String, Any?)], rows: [[(String, Any?)]]) -> String {
        Commands.build(name, first) + rows.map { "|" + String(Commands.build("x", $0).dropFirst(2)) }.joined()
    }

    public static func presign(cid: Int, cpw: String, key: String, verb: String, length: Int64, rc: String) -> String {
        command("s3ft_getpresignedurl", first: [("chid", cid), ("chpw", cpw), ("return_code", rc)],
                rows: [[("key", key), ("verb", verb), ("length", length)]])
    }

    public static func deleteMany(cid: Int, cpw: String, keys: [String], rc: String) -> String {
        command("s3ft_deletefiles", first: [("chid", cid), ("chpw", cpw), ("return_code", rc)], rows: keys.map { [("chid", cid), ("key", $0)] })
    }

    public static func renameMany(cid: Int, cpw: String, pairs: [(String, String)], rc: String) -> String {
        command("s3ft_renamefiles", first: [("chid", cid), ("chpw", cpw), ("return_code", rc)],
                rows: pairs.map { [("chid", cid), ("key_old", $0.0), ("key_new", $0.1)] })
    }

    /// The files in `s3ft_list_files`'s answer (`b64_json`: base64 of `{"contents":[{"key","last_modified","size"}]}`).
    public static func parseList(_ b64: String) throws -> [Item] {
        let text = b64.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return [] }
        guard let data = Data(base64Encoded: text), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw FileTransferError("The server's file list couldn't be read")
        }
        guard let contents = root["contents"] as? [Any] else { return [] }
        let withFraction = ISO8601DateFormatter(); withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter(); plain.formatOptions = [.withInternetDateTime]
        return contents.compactMap { e in
            guard let m = e as? [String: Any], let key = m["key"] as? String, !key.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            var time: Int64 = 0
            if let t = m["last_modified"] as? String, let d = withFraction.date(from: t) ?? plain.date(from: t) { time = Int64(d.timeIntervalSince1970 * 1000) }
            var k = Substring(key)
            while k.hasPrefix("/") { k = k.dropFirst() }
            return Item(path: "/" + k, size: (m["size"] as? NSNumber)?.int64Value ?? 0, time: time)
        }
    }

    /// What's in folder [path] ("/" for the top): files, and folders (S3 has none of its own: a folder is the part of a
    /// path before a "/"), with [extraFolders] (full paths of folders made here that have no file yet). A folder's time
    /// is its newest file's. Folders first, then files.
    public static func entries(_ items: [Item], path: String, extraFolders: [String] = []) -> [FileEntry] {
        let inner = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let prefix = inner.isEmpty ? "/" : "/" + inner + "/"
        var files = [FileEntry]()
        var folderNames = [String]()
        var folderTimes = [String: Int64]()
        for item in items where item.path.hasPrefix(prefix) {
            let rest = String(item.path.dropFirst(prefix.count))
            if rest.isEmpty { continue }
            if let slash = rest.firstIndex(of: "/") {
                let name = String(rest[..<slash])
                if name.isEmpty { continue }
                if folderTimes[name] == nil { folderNames.append(name) }
                folderTimes[name] = max(folderTimes[name] ?? 0, item.time)
            } else {
                files.append(FileEntry(name: rest, folder: false, size: item.size, time: item.time))
            }
        }
        for f in extraFolders where f.hasPrefix(prefix) {
            var rest = String(f.dropFirst(prefix.count))
            while rest.hasSuffix("/") { rest.removeLast() }
            if !rest.isEmpty, !rest.contains("/"), folderTimes[rest] == nil { folderNames.append(rest); folderTimes[rest] = 0 }
        }
        return folderNames.map { FileEntry(name: $0, folder: true, size: 0, time: folderTimes[$0] ?? 0) } + files
    }

    /// The storage's host: only https:// is taken.
    public static func host(_ url: String) throws -> String {
        guard let u = URL(string: url), u.scheme?.lowercased() == "https", let h = u.host, !h.isEmpty else {
            throw FileTransferError("The server gave a file address that isn't HTTPS")
        }
        return h
    }

    /// Every storage status that isn't success, as the file browser's reasons.
    public static func problem(_ status: Int) -> FileTransferError {
        switch status {
        case 404: return FileTransferError("File not found", code: FileTransfer.fileNotFound)
        case 403: return FileTransferError("The storage refused it", code: FileTransfer.noPermission)
        case 300...399: return FileTransferError("The storage sent the file elsewhere, which isn't followed")
        default: return FileTransferError("The storage answered \(status)")
        }
    }
}

/// The storage's side (replaceable in tests).
public protocol S3Http {
    /// Fetches [url]; refused when the file is over [maxBytes]. (status, body)
    func get(_ url: String, maxBytes: Int64) throws -> (Int, Data)
    /// Sends [data]; the storage's status.
    func put(_ url: String, data: Data) throws -> Int
}

/// HTTPS only, and no redirects (an address the server gave goes nowhere else).
public final class S3UrlSession: NSObject, S3Http, URLSessionTaskDelegate, URLSessionDataDelegate {
    private lazy var session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
    private var limits = [Int: Int64]()
    private let lock = NSLock()

    public override init() { super.init() }

    /// Done with it: a URL session holds on to its delegate until it is told.
    func finish() { session.finishTasksAndInvalidate() }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock(); let limit = limits[dataTask.taskIdentifier]; lock.unlock()
        if let limit = limit, response.expectedContentLength > limit { completionHandler(.cancel) } else { completionHandler(.allow) }
    }

    private func run(_ request: URLRequest, body: Data? = nil, maxBytes: Int64 = .max) throws -> (Int, Data) {
        _ = try S3Files.host(request.url?.absoluteString ?? "")
        var r = request
        r.timeoutInterval = 120
        r.cachePolicy = .reloadIgnoringLocalCacheData
        let sem = DispatchSemaphore(value: 0)
        var out: Result<(Int, Data), Error> = .failure(FileTransferError("No answer"))
        let done: (Data?, URLResponse?, Error?) -> Void = { data, response, error in
            if let http = response as? HTTPURLResponse { out = .success((http.statusCode, data ?? Data())) }
            else if let error = error { out = .failure(error) }
            sem.signal()
        }
        let task: URLSessionTask = body == nil ? session.dataTask(with: r, completionHandler: done) : session.uploadTask(with: r, from: body!, completionHandler: done)
        lock.lock(); limits[task.taskIdentifier] = maxBytes; lock.unlock()
        task.resume()
        sem.wait()
        lock.lock(); limits[task.taskIdentifier] = nil; lock.unlock()
        do {
            let (status, data) = try out.get()
            if Int64(data.count) > maxBytes { throw FileTransferError("The file is too big") }
            return (status, data)
        } catch let e as URLError where e.code == .cancelled && maxBytes != .max {
            throw FileTransferError("The file is too big")
        }
    }

    public func get(_ url: String, maxBytes: Int64) throws -> (Int, Data) {
        guard let u = URL(string: url) else { throw FileTransferError("Not an HTTPS address") }
        var r = URLRequest(url: u); r.httpMethod = "GET"
        r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return try run(r, maxBytes: maxBytes)
    }

    public func put(_ url: String, data: Data) throws -> Int {
        guard let u = URL(string: url) else { throw FileTransferError("Not an HTTPS address") }
        var r = URLRequest(url: u); r.httpMethod = "PUT"
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return try run(r, body: data).0
    }
}
