import SwiftUI
import TSProto

/// A file in the server's files that is shown as a picture: an icon, or someone's avatar (several possible names).
struct ServerFile: Hashable {
    let paths: [String]
    let maxBytes: Int64
    var version = ""
    var cid = 0 // 0: the server's own files

    var key: String { "\(cid)|\(paths.first ?? "")|\(version)" }

    static func picture(_ p: Pictures.ChannelPicture) -> ServerFile {
        ServerFile(paths: [p.path], maxBytes: Pictures.pictureMaxBytes, version: "", cid: p.cid)
    }

    static func icon(_ id: Int64) -> ServerFile? {
        Pictures.iconFileName(id).map { ServerFile(paths: [$0], maxBytes: Pictures.iconMaxBytes) }
    }

    static func avatar(_ c: ServerModel.Client) -> ServerFile? {
        let names = Pictures.avatarFileNames(uid: c.uid, serverName: c.avatarName)
        return names.isEmpty || c.avatar.isEmpty ? nil : ServerFile(paths: names, maxBytes: Pictures.avatarMaxBytes, version: c.avatar)
    }
}

/// Gets pictures from the server's files (through the connection) and keeps them: in memory and on the phone's disk.
final class ServerImages {
    static let shared = ServerImages()

    private var transfer: FileTransfer?
    private var server = ""
    private let memory = NSCache<NSString, UIImage>()
    private var missing = [String: Date]()
    private var waiting = [String: [(UIImage?) -> Void]]()
    private let work = DispatchQueue(label: "server-images", qos: .utility, attributes: .concurrent)
    private let directory: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("server-files", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// A new connection (to [server]): files are asked from it.
    func use(_ t: FileTransfer, server: String) {
        DispatchQueue.main.async { self.transfer = t; self.server = server.lowercased() }
    }

    private func diskName(_ key: String) -> URL {
        let h = Crypto.sha256(Array("\(server)|\(key)".utf8)).prefix(20).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(h)
    }

    /// A copy of an already loaded picture, with a name and an ending other apps understand (nil: it isn't kept here).
    func copyToShare(_ file: ServerFile, _ done: @escaping (URL?) -> Void) {
        let disk = diskName(file.key)
        work.async {
            var out: URL?
            if let data = try? Data(contentsOf: disk) {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("Teamsheep picture.\(PictureFile.ending(data))")
                if (try? data.write(to: url)) != nil { out = url }
            }
            DispatchQueue.main.async { done(out) }
        }
    }

    /// The picture for [file], on the main queue; nil when it isn't there (not asked again for ten minutes) or can't be drawn.
    func load(_ file: ServerFile, _ done: @escaping (UIImage?) -> Void) {
        let key = "\(server)|\(file.key)" as NSString
        if let img = memory.object(forKey: key) { return done(img) }
        if let until = missing[key as String], until > Date() { return done(nil) }
        if waiting[key as String] != nil { waiting[key as String]!.append(done); return }
        waiting[key as String] = [done]
        let transfer = self.transfer
        let disk = diskName(file.key)
        work.async {
            var image: UIImage?
            var found = false
            var svg: Data?
            func take(_ data: Data) {
                image = UIImage(data: data); found = true
                if image == nil, Pictures.kind(Array(data.prefix(4096)), extra: true) == .svg { svg = data }
            }
            if let data = try? Data(contentsOf: disk) {
                take(data)
            } else if let transfer = transfer {
                for path in file.paths {
                    guard let bytes = try? transfer.download(cid: file.cid, name: path, maxBytes: file.maxBytes),
                          Pictures.kind(bytes, extra: true) != nil else { continue }
                    let data = Data(bytes)
                    try? data.write(to: disk)
                    take(data)
                    break
                }
            }
            let there = found
            func finish(_ image: UIImage?) {
                if let image = image { self.memory.setObject(image, forKey: key) }
                if !there { self.missing[key as String] = Date().addingTimeInterval(600) }
                let callbacks = self.waiting.removeValue(forKey: key as String) ?? []
                for cb in callbacks { cb(image) }
            }
            let drawn = image, vector = svg
            DispatchQueue.main.async {
                if let vector = vector { SvgPicture.shared.draw(vector, finish) } else { finish(drawn) }
            }
        }
    }
}

/// A server picture (nothing until it arrives, and nothing when there isn't one).
struct ServerImage: View {
    let file: ServerFile?
    var fit = false
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image { Image(uiImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill) } else { Color.clear }
        }
        .onAppear(perform: fetch)
        .onChange(of: file) { _ in image = nil; fetch() }
    }

    private func fetch() {
        guard let f = file else { return }
        ServerImages.shared.load(f) { image = $0 }
    }
}
