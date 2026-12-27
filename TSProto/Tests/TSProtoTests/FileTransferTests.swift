import XCTest
import Foundation
@testable import TSProto

private final class FakeHost: FileTransferHost {
    var transfer: FileTransfer?
    var serverAddress: String? = "127.0.0.1"
    var ownClientId = 7
    var port = 0
    var answer: ((String) -> Void)?
    func sendCommand(_ cmd: String) { DispatchQueue.global().async { self.answer?(cmd) } }
}

final class FileTransferTests: XCTestCase {
    /// A one-shot TCP server: reads the key, then sends [data].
    private func serve(_ data: Bytes, key: String, onKey: @escaping (String) -> Void) -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in(); addr.sin_family = sa_family_t(AF_INET); addr.sin_addr.s_addr = inet_addr("127.0.0.1"); addr.sin_port = 0
        withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        listen(fd, 1)
        var bound = sockaddr_in(); var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &bound) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(fd, $0, &len) } }
        let port = Int(UInt16(bigEndian: bound.sin_port))
        DispatchQueue.global().async {
            let c = accept(fd, nil, nil)
            var buf = Bytes(repeating: 0, count: key.utf8.count)
            _ = buf.withUnsafeMutableBytes { read(c, $0.baseAddress, key.utf8.count) }
            onKey(String(decoding: buf, as: UTF8.self))
            var sent = 0
            while sent < data.count {
                let n = data.withUnsafeBytes { write(c, $0.baseAddress! + sent, min(1000, data.count - sent)) }
                if n <= 0 { break }
                sent += n
            }
            close(c); close(fd)
        }
        return port
    }

    private func ftid(_ cmd: String) -> String { cmd.components(separatedBy: " ").first { $0.hasPrefix("clientftfid=") }!.replacingOccurrences(of: "clientftfid=", with: "") }
    private func rc(_ cmd: String) -> String { cmd.components(separatedBy: " ").first { $0.hasPrefix("return_code=") }!.replacingOccurrences(of: "return_code=", with: "") }

    func testADownloadSendsTheKeyAndReadsTheBytes() throws {
        let data = Bytes((0..<5000).map { UInt8($0 % 251) })
        var gotKey = ""
        let port = serve(data, key: "KEY123", onKey: { gotKey = $0 })
        let host = FakeHost()
        let ft = FileTransfer(host: host)
        host.transfer = ft
        host.answer = { cmd in
            XCTAssertTrue(cmd.hasPrefix("ftinitdownload"))
            XCTAssertTrue(cmd.contains("icon_1234"))
            ft.onCommand(try! Commands.parse("notifystartdownload clientftfid=\(self.ftid(cmd)) serverftfid=9 ftkey=KEY123 port=\(port) size=\(data.count)"))
        }
        let got = try ft.download(cid: 0, name: "/icon_1234", maxBytes: 100_000)
        XCTAssertEqual(got, data)
        XCTAssertEqual(gotKey, "KEY123")
    }

    /// A one-shot TCP server that reads everything until the sender is done.
    private func sink(onData: @escaping (Bytes) -> Void) -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in(); addr.sin_family = sa_family_t(AF_INET); addr.sin_addr.s_addr = inet_addr("127.0.0.1"); addr.sin_port = 0
        withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        listen(fd, 1)
        var bound = sockaddr_in(); var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &bound) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(fd, $0, &len) } }
        let port = Int(UInt16(bigEndian: bound.sin_port))
        DispatchQueue.global().async {
            let c = accept(fd, nil, nil)
            var all = Bytes()
            var buf = Bytes(repeating: 0, count: 4096)
            while true {
                let n = buf.withUnsafeMutableBytes { read(c, $0.baseAddress, 4096) }
                if n <= 0 { break }
                all.append(contentsOf: buf[0..<n])
            }
            onData(all)
            close(c); close(fd)
        }
        return port
    }

    func testAnUploadSendsTheKeyThenTheBytes() throws {
        let data = Bytes((0..<7000).map { UInt8($0 % 241) })
        let got = DispatchSemaphore(value: 0)
        var received = Bytes()
        let port = sink { received = $0; got.signal() }
        let host = FakeHost()
        let ft = FileTransfer(host: host)
        var request = ""
        host.answer = { cmd in
            request = cmd
            ft.onCommand(try! Commands.parse("notifystartupload clientftfid=\(self.ftid(cmd)) serverftfid=4 ftkey=UPKEY port=\(port) size=0"))
        }
        try ft.upload(cid: 0, name: "/avatar", data: data, overwrite: true)
        XCTAssertEqual(got.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(received, Array("UPKEY".utf8) + data)
        XCTAssertTrue(request.hasPrefix("ftinitupload"))
        XCTAssertTrue(request.contains("size=7000"), request)
        XCTAssertTrue(request.contains("overwrite=1"), request)
    }

    func testARefusedUploadSaysWhy() {
        let host = FakeHost()
        let ft = FileTransfer(host: host)
        host.answer = { cmd in ft.onCommand(try! Commands.parse("error id=2568 msg=insufficient\\sclient\\spermissions return_code=\(self.rc(cmd))")) }
        XCTAssertThrowsError(try ft.upload(cid: 0, name: "/avatar", data: [1, 2, 3])) { XCTAssertEqual(($0 as? FileTransferError)?.code, 2568) }
    }

    func testARefusedDownloadSaysWhy() {
        let host = FakeHost()
        let ft = FileTransfer(host: host)
        host.answer = { cmd in ft.onCommand(try! Commands.parse("error id=2051 msg=file\\snot\\sfound return_code=\(self.rc(cmd))")) }
        XCTAssertThrowsError(try ft.download(cid: 0, name: "/nope", maxBytes: 1000)) { e in
            XCTAssertEqual((e as? FileTransferError)?.code, 2051)
            XCTAssertEqual((e as? FileTransferError)?.message, "file not found")
        }
    }

    func testATooBigFileIsRefusedBeforeReading() {
        let host = FakeHost()
        let ft = FileTransfer(host: host)
        var stopped = false
        host.answer = { cmd in
            if cmd.hasPrefix("ftstop") { stopped = true; return }
            ft.onCommand(try! Commands.parse("notifystartdownload clientftfid=\(self.ftid(cmd)) serverftfid=3 ftkey=K port=9 size=999999"))
        }
        XCTAssertThrowsError(try ft.download(cid: 0, name: "/big", maxBytes: 1000)) { XCTAssertEqual(($0 as? FileTransferError)?.message, "The file is too big") }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(stopped)
    }

    func testAvatarAndIconNames() {
        XCTAssertEqual(Pictures.iconFileName(500), nil)
        XCTAssertEqual(Pictures.iconFileName(1234), "/icon_1234")
        let uid = "AAECAwQFBgcICQoLDA0ODxAREhM=" // bytes 0..19
        let names = Pictures.avatarFileNames(uid: uid)
        XCTAssertEqual(names.count, 3)
        XCTAssertEqual(names[0], "/avatar_aaabacadaeafagahaiajakalamanaoapbabbbcbd")
        XCTAssertEqual(Pictures.avatarFileNames(uid: uid, serverName: String(repeating: "a", count: 40)).first, "/avatar_" + String(repeating: "a", count: 40))
        XCTAssertEqual(Pictures.kind([0xff, 0xd8, 0xff, 0xe0]), .jpg)
        XCTAssertEqual(Pictures.kind(Array("<svg xmlns=''/>".utf8)), nil)
        XCTAssertEqual(Pictures.kind(Array("<svg xmlns=''/>".utf8), extra: true), .svg)
    }

    func testAFolderListGathersEveryBatch() throws {
        let host = FakeHost()
        let ft = FileTransfer(host: host)
        host.answer = { cmd in
            let rc = self.rc(cmd)
            ft.onCommand(try! Commands.parse("notifyfilelist cid=5 path=\\/ name=pics type=0 size=0 datetime=1700000000000|name=a.txt type=1 size=12 datetime=1700000001"))
            ft.onCommand(try! Commands.parse("notifyfilelist name=b.png type=1 size=99 datetime=1700000002000"))
            ft.onCommand(try! Commands.parse("notifyfilelistfinished cid=5 path=\\/"))
            ft.onCommand(try! Commands.parse("error id=0 msg=ok return_code=\(rc)"))
        }
        let list = try ft.list(cid: 5, path: "/")
        XCTAssertEqual(list.map { $0.name }, ["pics", "a.txt", "b.png"])
        XCTAssertEqual(list[0].folder, true)
        XCTAssertEqual(list[1].time, 1_700_000_001_000) // TeamSpeak 3 seconds become milliseconds
        XCTAssertEqual(list[2].size, 99)
    }

    func testAnEmptyFolderIsAnEmptyList() throws {
        let host = FakeHost()
        let ft = FileTransfer(host: host)
        host.answer = { cmd in ft.onCommand(try! Commands.parse("error id=1281 msg=database\\sempty\\sresult\\sset return_code=\(self.rc(cmd))")) }
        XCTAssertEqual(try ft.list(cid: 5, path: "/x"), [])
    }

    func testFolderOperations() throws {
        let host = FakeHost()
        let ft = FileTransfer(host: host)
        var seen = [String]()
        host.answer = { cmd in
            seen.append(String(cmd.prefix(while: { $0 != " " })))
            let id = cmd.hasPrefix("ftcreatedir") ? 2050 : 0
            ft.onCommand(try! Commands.parse("error id=\(id) msg=x return_code=\(self.rc(cmd))"))
        }
        try ft.createDirectory(cid: 1, dirname: "/Teamsheep") // already there: fine
        try ft.delete(cid: 1, name: "/Teamsheep/a.jpg")
        try ft.rename(cid: 1, from: "/a", to: "/b")
        XCTAssertEqual(seen, ["ftcreatedir", "ftdeletefile", "ftrenamefile"])
    }

    func testPicturesInChatMessages() {
        let msg = Pictures.pictureMessage(name: "2026-10-12_18-35-01_a7k3f9.jpg", cid: 7) + "\nlook at this"
        let (pics, text) = Pictures.channelPictures(msg)
        XCTAssertEqual(pics, [Pictures.ChannelPicture(cid: 7, folder: "/Teamsheep", name: "2026-10-12_18-35-01_a7k3f9.jpg")])
        XCTAssertEqual(pics.first?.path, "/Teamsheep/2026-10-12_18-35-01_a7k3f9.jpg")
        XCTAssertEqual(text, "look at this")
        // a name that climbs out of the folder is not a picture
        XCTAssertTrue(Pictures.channelPictures("[img]ts3image://..?channel=7&path=/x[/img]").pictures.isEmpty)
        XCTAssertTrue(Pictures.channelPictures("[img]ts3image://a.jpg?channel=7&path=/../x[/img]").pictures.isEmpty)
        XCTAssertEqual(Pictures.channelPictures("[img]ts3image://a%20b.jpg?channel=7&path=/[/img]").pictures.first?.name, "a b.jpg")
    }
}
