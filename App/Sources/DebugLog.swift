import Foundation
import UIKit
import TSProto

/// A log of what the app did, for bug reports (Settings › Advanced › Debug log). Nothing that identifies anyone
/// is kept: servers, people, channels and messages become running numbers (see LogPrivacy), and addresses and
/// the like are removed by pattern. It is written to a file as it goes, so the log of a run that crashed can be
/// read after the app is opened again.
final class DebugLog {
    static let shared = DebugLog()

    private let redactor = LogPrivacy.Redactor()
    private let queue = DispatchQueue(label: "debug-log")
    private var lines = [String]()
    private let maxLines = 1500
    private let file: URL
    private let previousFile: URL
    private var handle: FileHandle?
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        file = dir.appendingPathComponent("teamsheep-debug.log")
        previousFile = dir.appendingPathComponent("teamsheep-debug-previous.log")
        // The last run's log is kept beside this one's
        try? FileManager.default.removeItem(at: previousFile)
        try? FileManager.default.moveItem(at: file, to: previousFile)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        handle = try? FileHandle(forWritingTo: file)
        let v = Bundle.main.infoDictionary
        add("Teamsheep \(v?["CFBundleShortVersionString"] as? String ?? "?") build \(v?["CFBundleVersion"] as? String ?? "?"), iOS \(UIDevice.current.systemVersion), \(Self.model())")
    }

    static func model() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) } }
    }

    /// Adds a line. Parts marked with LogPrivacy.server(...) etc. are numbered or removed.
    func add(_ line: String) {
        let clean = redactor.redact(line)
        queue.async { [self] in
            let stamped = "\(formatter.string(from: Date())) \(clean)"
            lines.append(stamped)
            if lines.count > maxLines { lines.removeFirst(lines.count - maxLines + 200) }
            if let d = (stamped + "\n").data(using: .utf8) { try? handle?.write(contentsOf: d) }
        }
    }

    /// This run's log.
    func text() -> String { queue.sync { lines.joined(separator: "\n") } }

    /// The log of the run before (empty when it was the first, or was cleared).
    func previousText() -> String { (try? String(contentsOf: previousFile, encoding: .utf8)) ?? "" }

    func clear() {
        queue.sync {
            lines.removeAll()
            try? handle?.truncate(atOffset: 0)
            try? handle?.seek(toOffset: 0)
        }
        try? FileManager.default.removeItem(at: previousFile)
    }

    /// A file with [content] to share (named for the build).
    func exportFile(_ content: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Teamsheep debug log.txt")
        do { try content.write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }
}
