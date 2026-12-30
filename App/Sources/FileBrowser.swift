import SwiftUI
import TSProto
import UniformTypeIdentifiers

/// A channel's files (or the server's own): folders, download, upload, rename, delete.
final class FileBrowserModel: ObservableObject {
    @Published var cid = 0
    @Published var path = "/"
    @Published var entries: [FileEntry] = []
    @Published var loading = false
    @Published var message: String?
    @Published var preview: UIImage?
    @Published var shareURL: URL?

    private var session: Session?
    func attach(_ s: Session) {
        guard session == nil else { return }
        session = s
        cid = s.ownChannelId
        reload()
    }

    private var ft: FileTransfer? { session?.fileTransfer }
    private var cpw: String { session?.channelFilePassword(cid) ?? "" }

    static func join(_ folder: String, _ name: String) -> String { (folder == "/" ? "" : folder) + "/" + name }

    private func work(_ job: @escaping (FileTransfer, String) throws -> Void, then: (() -> Void)? = nil) {
        guard let ft = ft else { message = "Not connected to the server."; return }
        let pw = cpw
        loading = true
        DispatchQueue.global().async {
            var failure: String?
            do { try job(ft, pw) } catch let e as FileTransferError {
                failure = e.code == 2568 ? "The server doesn't let you do that here." : e.message
            } catch { failure = "\(error)" }
            DispatchQueue.main.async {
                self.loading = false
                if let f = failure { self.message = f } else { then?() }
            }
        }
    }

    func reload() {
        guard let ft = ft else { message = "Not connected to the server."; return }
        let c = cid, p = path, pw = cpw
        loading = true
        DispatchQueue.global().async {
            let result = Result { try ft.list(cid: c, path: p, cpw: pw) }
            DispatchQueue.main.async {
                guard c == self.cid, p == self.path else { return }
                self.loading = false
                switch result {
                case .success(let list):
                    self.entries = list.sorted { $0.folder != $1.folder ? $0.folder : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    self.message = nil
                case .failure(let e):
                    self.entries = []
                    let code = (e as? FileTransferError)?.code ?? 0
                    self.message = code == 2568 ? "You don't have permission to see these files." : ((e as? FileTransferError)?.message ?? "\(e)")
                }
            }
        }
    }

    func open(_ e: FileEntry) {
        if e.folder { path = Self.join(path, e.name); reload(); return }
        download(e)
    }

    func up() {
        guard path != "/" else { return }
        var parts = path.split(separator: "/").map(String.init)
        parts.removeLast()
        path = parts.isEmpty ? "/" : "/" + parts.joined(separator: "/")
        reload()
    }

    func choose(_ channel: Int) { cid = channel; path = "/"; entries = []; reload() }

    func download(_ e: FileEntry) {
        let full = Self.join(path, e.name)
        let c = cid
        work { ft, pw in
            let bytes = try ft.download(cid: c, name: full, maxBytes: 64 * 1024 * 1024, cpw: pw)
            let data = Data(bytes)
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(Self.ownName(e.name))
            try data.write(to: url)
            DispatchQueue.main.async {
                if Pictures.kind(bytes) != nil, let img = UIImage(data: data) { self.preview = img }
                self.shareURL = url
            }
        }
    }

    /// A server's file name as a name in our own folder: only its last part, and never a way out of the folder.
    static func ownName(_ name: String) -> String {
        let last = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        return last.isEmpty || last == "." || last == ".." ? "file" : last
    }

    func delete(_ e: FileEntry) {
        let full = Self.join(path, e.name), c = cid
        work({ ft, pw in try ft.delete(cid: c, name: full, cpw: pw) }, then: reload)
    }

    func rename(_ e: FileEntry, to new: String) {
        let clean = new.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, !clean.contains("/"), clean != e.name else { return }
        if entries.contains(where: { $0.name == clean }) { message = "Something with that name is already here."; return }
        let from = Self.join(path, e.name), to = Self.join(path, clean), c = cid
        work({ ft, pw in try ft.rename(cid: c, from: from, to: to, cpw: pw) }, then: reload)
    }

    func newFolder(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, !clean.contains("/") else { return }
        let full = Self.join(path, clean), c = cid
        work({ ft, pw in try ft.createDirectory(cid: c, dirname: full, cpw: pw) }, then: reload)
    }

    func upload(name: String, data: Data) {
        if entries.contains(where: { $0.name == name }) { message = "Something with that name is already here."; return }
        let full = Self.join(path, name), c = cid
        work({ ft, pw in try ft.upload(cid: c, name: full, data: [UInt8](data), cpw: pw) }, then: reload)
    }
}

struct FileBrowserView: View {
    @EnvironmentObject var session: Session
    @Environment(\.presentationMode) private var presentation
    @StateObject private var model = FileBrowserModel()
    @State private var newFolder = false
    @State private var folderName = ""
    @State private var renaming: FileEntry?
    @State private var renameTo = ""
    @State private var deleting: FileEntry?
    @State private var importing = false
    @State private var photos = false

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text(tr("Files")).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                    Spacer()
                    Button(action: { presentation.wrappedValue.dismiss() }) {
                        Image(systemName: "xmark").font(.ts(18, weight: .semibold)).foregroundColor(Ts.muted)
                    }
                    .accessibilityLabel(tr("Close"))
                }
                .padding(16).background(Ts.header)
                toolbar
                if let m = model.message {
                    Text(tr(m)).font(.ts(13)).foregroundColor(Ts.errorText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Ts.errorBg)
                }
                List {
                    if model.path != "/" {
                        Button(action: { model.up() }) { rowLabel(icon: "arrow.turn.left.up", name: "..", detail: "") }
                            .listRowBackground(Ts.row)
                    }
                    ForEach(model.entries, id: \.name) { e in
                        Button(action: { model.open(e) }) {
                            rowLabel(icon: e.folder ? "folder.fill" : "doc.fill", name: e.name, detail: detail(e))
                        }
                        .listRowBackground(Ts.row)
                        .contextMenu {
                            Button(tr("Rename")) { renaming = e; renameTo = e.name }
                            Button(tr("Delete")) { deleting = e }
                        }
                    }
                    if model.entries.isEmpty && !model.loading && model.message == nil {
                        Text(tr("This folder is empty.")).foregroundColor(Ts.muted).listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .overlay(Group { if model.loading { ProgressView().tint(Ts.text) } })
            }
        }
        .tsScheme()
        .onAppear { model.attach(session) }
        .sheet(isPresented: $importing) { DocumentImporter { url in
            if let data = try? Data(contentsOf: url) { model.upload(name: url.lastPathComponent, data: data) }
        } }
        .sheet(isPresented: $photos) { PhotoPicker { list in
            for (i, d) in list.enumerated() { model.upload(name: Pictures.pictureName(ext: "jpg", random: "\(i)" + String(UUID().uuidString.prefix(4))), data: d) }
        } }
        .sheet(item: Binding(get: { model.shareURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { model.shareURL = nil; model.preview = nil } })) { item in
            if let img = model.preview {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    ShareButton(url: item.url).padding(16)
                }
            } else {
                ActivityView(url: item.url)
            }
        }
        .overlay(textPrompt)
    }

    // A small text prompt (an alert with a field needs iOS 16)
    @ViewBuilder private var textPrompt: some View {
        if newFolder || renaming != nil || deleting != nil {
            ZStack {
                Color.black.opacity(0.5).ignoresSafeArea().onTapGesture { newFolder = false; renaming = nil; deleting = nil }
                VStack(alignment: .leading, spacing: 14) {
                    if let d = deleting {
                        Text(tr("Delete %1$@?", d.name)).font(.ts(18, weight: .bold)).foregroundColor(Ts.title)
                        if d.folder { Text(tr("The folder and everything in it are removed from the server for everyone.")).font(.ts(14)).foregroundColor(Ts.muted) }
                    } else {
                        Text(tr(newFolder ? "New folder" : "Rename")).font(.ts(18, weight: .bold)).foregroundColor(Ts.title)
                        TextField("", text: newFolder ? $folderName : $renameTo)
                            .textInputAutocapitalization(.never).disableAutocorrection(true)
                            .foregroundColor(Ts.typed).padding(12).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                    }
                    HStack {
                        Spacer()
                        Button(tr("Cancel")) { newFolder = false; renaming = nil; deleting = nil }.foregroundColor(Ts.muted).padding(.trailing, 16)
                        Button(tr(deleting != nil ? "Delete" : "OK")) {
                            if let d = deleting { model.delete(d) }
                            else if let r = renaming { model.rename(r, to: renameTo) }
                            else { model.newFolder(folderName); folderName = "" }
                            newFolder = false; renaming = nil; deleting = nil
                        }
                        .font(.ts(17, weight: .semibold)).foregroundColor(deleting != nil ? Ts.red : Ts.accent)
                    }
                }
                .padding(20).background(RoundedRectangle(cornerRadius: 14).fill(Ts.panel)).padding(30)
            }
        }
    }

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    Button(tr("Server files")) { model.choose(0) }
                    ForEach(channels(), id: \.id) { ch in Button(ch.displayName) { model.choose(ch.id) } }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: model.cid == 0 ? "server.rack" : "number")
                        Text(model.cid == 0 ? tr("Server files") : (session.channel(model.cid)?.displayName ?? tr("Channel"))).lineLimit(1)
                        Image(systemName: "chevron.down").font(.ts(11))
                    }
                    .font(.ts(14, weight: .semibold)).foregroundColor(Ts.title)
                    .padding(.horizontal, 12).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
                }
                Spacer()
                tool("folder.badge.plus", "New folder") { newFolder = true }
                tool("photo", "Upload a photo") { photos = true }
                tool("square.and.arrow.up", "Upload") { importing = true }
                tool("arrow.clockwise", "Refresh") { model.reload() }
            }
            Text(model.path).font(.ts(12, design: .monospaced)).foregroundColor(Ts.muted)
                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
        }
        .padding(12).background(Ts.panel)
    }

    private func channels() -> [ServerModel.Channel] { session.allChannels() }

    private func tool(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).foregroundColor(Ts.title).frame(width: 38, height: 34).background(RoundedRectangle(cornerRadius: 8).fill(Ts.input))
        }
        .accessibilityLabel(tr(label))
    }

    private func rowLabel(icon: String, name: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundColor(icon == "folder.fill" ? Ts.accent : Ts.muted).frame(width: 26)
            Text(name).foregroundColor(Ts.title).font(.ts(16, weight: .semibold)).lineLimit(1)
            Spacer()
            Text(detail).font(.ts(12)).foregroundColor(Ts.muted)
        }
        .padding(.vertical, 4)
    }

    private func detail(_ e: FileEntry) -> String {
        if e.folder { return "" }
        return ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file)
    }
}

struct ShareItem: Identifiable { let url: URL; var id: URL { url } }

struct ActivityView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ShareButton: View {
    let url: URL
    @State private var sharing = false
    var body: some View {
        Button(action: { sharing = true }) {
            Image(systemName: "square.and.arrow.up").font(.ts(22)).foregroundColor(.white).padding(10)
                .background(Circle().fill(Color.white.opacity(0.2)))
        }
        .sheet(isPresented: $sharing) { ActivityView(url: url) }
        .accessibilityLabel(tr("Share"))
    }
}

/// Picks a file from the Files app and hands over a copy.
struct DocumentImporter: UIViewControllerRepresentable {
    let picked: (URL) -> Void
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(picked) }
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void
        init(_ p: @escaping (URL) -> Void) { picked = p }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { urls.first.map(picked) }
    }
}
