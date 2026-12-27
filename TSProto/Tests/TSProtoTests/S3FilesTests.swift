import XCTest
import Foundation
@testable import TSProto

/// S3 file transfer, against a made-up server and storage that answer as a TeamSpeak 6 server with S3 does
/// (ported from PocketTS's S3FilesTest).
private let uid = Data((0..<32).map { UInt8(truncatingIfNeeded: $0 * 5) }).base64EncodedString()

private final class FakeStorage: S3Http {
    var files = [String: Data]()
    var refusePut = false
    func whereIs(_ url: String) -> String {
        let parts = URL(string: url)!.path.split(separator: "/", maxSplits: 3, omittingEmptySubsequences: false).map(String.init) // "", server, cid, path
        return "\(parts[2]):/\(parts[3])"
    }
    func get(_ url: String, maxBytes: Int64) throws -> (Int, Data) {
        guard let d = files[whereIs(url)] else { return (404, Data()) }
        if Int64(d.count) > maxBytes { throw FileTransferError("The file is too big") }
        return (200, d)
    }
    func put(_ url: String, data: Data) throws -> Int { files[whereIs(url)] = data; return 200 }
}

private final class FakeServer: FileTransferHost {
    let storage = FakeStorage()
    var ft: FileTransfer!
    var sent = [Command]()
    let lock = NSLock()
    var serverAddress: String? = nil
    var ownClientId = 7

    init(s3: Bool = true) {
        ft = FileTransfer(host: self, http: storage)
        ft.onCommand(try! Commands.parse(Commands.build("initserver", ("aclid", 7), ("virtualserver_capability_extensions", s3 ? "FILETIME,STREAM_P2P,s3" : "FILETIME"))))
        ft.onCommand(try! Commands.parse(Commands.build("notifycliententerview", ("clid", 7), ("client_unique_identifier", uid))))
    }

    func sendCommand(_ cmd: String) {
        DispatchQueue.global().async { self.handle(cmd) }
    }

    private func reply(_ name: String, _ p: (String, Any?)...) { ft.onCommand(try! Commands.parse(Commands.build(name, p))) }
    private func ok(_ rc: String?) { reply("error", ("id", 0), ("msg", "ok"), ("return_code", rc)) }
    private func list(_ cid: String) -> [String] { storage.files.keys.filter { $0.hasPrefix(cid + ":") }.map { String($0.drop(cid.count + 1)) } }

    func handle(_ raw: String) {
        let c = try! Commands.parse(raw)
        lock.lock(); sent.append(c); lock.unlock()
        let rc = c["return_code"]
        let cid = c["chid"] ?? ""
        switch c.name {
        case "s3ft_getpresignedurl":
            let f = c.groups[1]
            if storage.refusePut && f["verb"] == "PUT" { return reply("error", ("id", 2049), ("msg", "invalid file permissions"), ("return_code", rc)) }
            reply("notify_presigned_urls", ("return_code", rc), ("url", "https://test.s3.example.com/ABC/\(cid)\(f["key"] ?? "")?X-Amz-Signature=x"), ("key", f["key"]))
            ok(rc)
        case "s3ft_list_files":
            let names = list(cid)
            let items = names.map { "{\\"key\\":\\"\($0.dropFirst())\\",\\"last_modified\\":\\"2026-12-25T11:52:01.149Z\\",\\"size\\":\(storage.files["\(cid):\($0)"]!.count)}" }
            let json = "{\\"contents\\":[" + items.joined(separator: ",") + "]}"
            reply("notify_s3ft_file_list", ("b64_json", names.isEmpty ? "" : Data(json.utf8).base64EncodedString()), ("return_code", rc))
            ok(rc)
        case "s3ft_upload_done_notification": reply("notify_s3ft_upload_done", ("success", 1), ("return_code", rc)); ok(rc)
        case "s3ft_deletefile": storage.files["\(cid):\(c["key"] ?? "")"] = nil; ok(rc)
        case "s3ft_deletefiles": c.groups.dropFirst().forEach { storage.files["\(cid):\($0["key"] ?? "")"] = nil }; ok(rc)
        case "s3ft_renamefile":
            if let d = storage.files.removeValue(forKey: "\(cid):\(c["key_old"] ?? "")") { storage.files["\(cid):\(c["key_new"] ?? "")"] = d }
            ok(rc)
        case "s3ft_renamefiles":
            for g in c.groups.dropFirst() {
                if let d = storage.files.removeValue(forKey: "\(cid):\(g["key_old"] ?? "")") { storage.files["\(cid):\(g["key_new"] ?? "")"] = d }
            }
            ok(rc)
        case "ftinitdownload": reply("error", ("id", 2051), ("msg", "file not found"), ("return_code", rc))
        case "ftgetfilelist", "ftcreatedir": ok(rc)
        default: break
        }
    }
}

final class S3FilesTests: XCTestCase {
    func testTheServerSaysWhetherItUsesS3() {
        XCTAssertTrue(S3Files.offered("FILETIME,STREAM_P2P,s3"))
        XCTAssertTrue(S3Files.offered(" s3 "))
        XCTAssertFalse(S3Files.offered("FILETIME,STREAM_P2P"))
        XCTAssertFalse(S3Files.offered("s3x"))
        XCTAssertFalse(S3Files.offered(nil))
        XCTAssertTrue(FakeServer().ft.s3)
        XCTAssertFalse(FakeServer(s3: false).ft.s3)
    }

    func testAvatarsAndIconsHaveTheirS3Names() throws {
        XCTAssertEqual(try S3Files.key(cid: 5, name: "/Teamsheep/a.png", ownUid: uid), "/Teamsheep/a.png")
        XCTAssertEqual(try S3Files.key(cid: 0, name: "/icon_12345", ownUid: uid), "/icons/icon_12345")
        XCTAssertEqual(try S3Files.key(cid: 0, name: Pictures.avatarUploadName, ownUid: uid), Pictures.avatarFileNames(uid: uid).first)
        XCTAssertEqual(try S3Files.key(cid: 0, name: "/avatar_abc", ownUid: uid), "/avatar_abc")
        XCTAssertThrowsError(try S3Files.key(cid: 0, name: Pictures.avatarUploadName, ownUid: ""))
    }

    func testTheFileGoesOnARowOfItsOwn() throws {
        let c = try Commands.parse(S3Files.presign(cid: 5, cpw: "pw", key: "/a b.txt", verb: "PUT", length: 3, rc: "ft-1"))
        XCTAssertEqual(c.name, "s3ft_getpresignedurl")
        XCTAssertEqual(c.groups[0], ["chid": "5", "chpw": "pw", "return_code": "ft-1"])
        XCTAssertEqual(c.groups[1], ["key": "/a b.txt", "verb": "PUT", "length": "3"])
        let d = try Commands.parse(S3Files.deleteMany(cid: 5, cpw: "", keys: ["/x", "/y"], rc: "ft-2"))
        XCTAssertEqual(d.groups.dropFirst().map { $0["key"] }, ["/x", "/y"])
        XCTAssertTrue(d.groups.dropFirst().allSatisfy { $0["chid"] == "5" })
    }

    func testTheListBecomesFilesAndFolders() throws {
        let json = #"{"contents":[{"key":"a.txt","last_modified":"2026-01-02T03:04:05Z","size":12},"# +
            #"{"key":"Teamsheep/p.png","last_modified":"2026-01-03T00:00:00Z","size":5},{"key":"Teamsheep/old/q.png","size":1}]}"#
        let items = try S3Files.parseList(Data(json.utf8).base64EncodedString())
        XCTAssertEqual(items.map { $0.path }, ["/a.txt", "/Teamsheep/p.png", "/Teamsheep/old/q.png"])
        XCTAssertEqual(items[0].time, 1_767_323_045_000)
        XCTAssertEqual(items[2].time, 0)
        let top = S3Files.entries(items, path: "/", extraFolders: ["/New"])
        XCTAssertEqual(top.map { $0.name }, ["Teamsheep", "New", "a.txt"])
        XCTAssertEqual(top.map { $0.folder }, [true, true, false])
        XCTAssertEqual(top[0].time, items[1].time) // its newest file
        XCTAssertEqual(S3Files.entries(items, path: "/Teamsheep").map { $0.name }, ["old", "p.png"])
        XCTAssertEqual(S3Files.entries(items, path: "/Nothing"), [])
        XCTAssertEqual(try S3Files.parseList(""), [])
        XCTAssertThrowsError(try S3Files.parseList("not base64 json"))
    }

    func testOnlyHttpsAddressesAndSafePaths() throws {
        XCTAssertEqual(try S3Files.host("https://test.s3.example.com/x?y"), "test.s3.example.com")
        XCTAssertThrowsError(try S3Files.host("http://example.com/x"))
        XCTAssertThrowsError(try S3Files.host("file:///etc/passwd"))
        XCTAssertThrowsError(try S3Files.host("not a url"))
        try S3Files.checkPath("/Teamsheep/a b.png")
        for bad in ["a.txt", "/", "/a//b", "/a/../b", "/./a", "/a\u{1}b", "/a/"] {
            XCTAssertThrowsError(try S3Files.checkPath(bad), bad)
        }
    }

    func testTheFileBrowserWorksOnS3() throws {
        let f = FakeServer()
        let ft = f.ft!
        XCTAssertEqual(try ft.list(cid: 5, path: "/"), [])

        // A new folder shows until a file goes into it
        try ft.createDirectory(cid: 5, dirname: "/Pictures")
        XCTAssertEqual(try ft.list(cid: 5, path: "/").map { $0.name }, ["Pictures"])
        XCTAssertTrue(f.sent.allSatisfy { $0.name != "ftcreatedir" })
        let bytes = Bytes("hello s3".utf8)
        try ft.upload(cid: 5, name: "/Pictures/a.txt", data: bytes)
        XCTAssertEqual(f.storage.files["5:/Pictures/a.txt"], Data(bytes))
        XCTAssertTrue(f.sent.contains { $0.name == "s3ft_upload_done_notification" })
        let inFolder = try ft.list(cid: 5, path: "/Pictures")
        XCTAssertEqual(inFolder.map { $0.name }, ["a.txt"])
        XCTAssertEqual(inFolder.first?.size, 8)
        XCTAssertEqual(try ft.download(cid: 5, name: "/Pictures/a.txt", maxBytes: 1000), bytes)

        // A name already there is refused unless replacing was asked for
        XCTAssertThrowsError(try ft.upload(cid: 5, name: "/Pictures/a.txt", data: [120])) { XCTAssertEqual(($0 as? FileTransferError)?.code, FileTransfer.fileExists) }
        try ft.upload(cid: 5, name: "/Pictures/a.txt", data: Bytes("new".utf8), overwrite: true)
        XCTAssertEqual(f.storage.files["5:/Pictures/a.txt"], Data("new".utf8))

        // Too big, or missing
        XCTAssertThrowsError(try ft.download(cid: 5, name: "/Pictures/a.txt", maxBytes: 2))
        XCTAssertThrowsError(try ft.download(cid: 5, name: "/nope.txt", maxBytes: 100)) { XCTAssertEqual(($0 as? FileTransferError)?.code, FileTransfer.fileNotFound) }

        // Renaming a file, then a folder with what's in it
        try ft.upload(cid: 5, name: "/Pictures/b.txt", data: [98])
        try ft.rename(cid: 5, from: "/Pictures/a.txt", to: "/Pictures/c.txt")
        XCTAssertEqual(Set(f.storage.files.keys), ["5:/Pictures/b.txt", "5:/Pictures/c.txt"])
        try ft.rename(cid: 5, from: "/Pictures", to: "/Photos")
        XCTAssertEqual(Set(f.storage.files.keys), ["5:/Photos/b.txt", "5:/Photos/c.txt"])
        XCTAssertEqual(try ft.list(cid: 5, path: "/").map { $0.name }, ["Photos"])

        // Deleting a folder deletes what's in it; an empty new folder just goes
        try ft.delete(cid: 5, name: "/Photos")
        XCTAssertTrue(f.storage.files.isEmpty)
        try ft.createDirectory(cid: 5, dirname: "/Empty")
        try ft.rename(cid: 5, from: "/Empty", to: "/Still empty")
        XCTAssertEqual(try ft.list(cid: 5, path: "/").map { $0.name }, ["Still empty"])
        try ft.delete(cid: 5, name: "/Still empty")
        XCTAssertEqual(try ft.list(cid: 5, path: "/"), [])
        XCTAssertThrowsError(try ft.delete(cid: 5, name: "/gone")) { XCTAssertEqual(($0 as? FileTransferError)?.code, FileTransfer.fileNotFound) }
        // Nothing went the old way
        XCTAssertTrue(f.sent.allSatisfy { !$0.name.hasPrefix("ft") })
    }

    func testAvatarsAndIconsOnS3() throws {
        let f = FakeServer()
        let avatar = Bytes((0..<300).map { UInt8(truncatingIfNeeded: $0) })
        try f.ft.upload(cid: 0, name: Pictures.avatarUploadName, data: avatar, overwrite: true)
        let name = Pictures.avatarFileNames(uid: uid)[0]
        XCTAssertEqual(f.storage.files["0:\(name)"], Data(avatar))
        XCTAssertEqual(try f.ft.download(cid: 0, name: name, maxBytes: Pictures.avatarMaxBytes), avatar)

        f.storage.files["0:/icons/icon_4242"] = Data([1, 2, 3])
        XCTAssertEqual(try f.ft.download(cid: 0, name: "/icon_4242", maxBytes: Pictures.iconMaxBytes), [1, 2, 3])

        // One that isn't in S3 is looked for the old way too (from before the server moved to S3)
        XCTAssertThrowsError(try f.ft.download(cid: 0, name: "/icon_99999", maxBytes: Pictures.iconMaxBytes)) { XCTAssertEqual(($0 as? FileTransferError)?.code, FileTransfer.fileNotFound) }
        XCTAssertTrue(f.sent.contains { $0.name == "ftinitdownload" && $0["name"] == "/icon_99999" })
        // A channel's file isn't
        f.sent.removeAll()
        XCTAssertThrowsError(try f.ft.download(cid: 5, name: "/x.png", maxBytes: 100))
        XCTAssertTrue(f.sent.allSatisfy { $0.name != "ftinitdownload" })
    }

    func testRefusals() {
        let f = FakeServer()
        f.storage.refusePut = true
        XCTAssertThrowsError(try f.ft.upload(cid: 5, name: "/a.txt", data: [120])) { XCTAssertEqual(($0 as? FileTransferError)?.code, FileTransfer.noPermission) }
    }
}
