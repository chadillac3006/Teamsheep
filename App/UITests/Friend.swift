import AVFoundation
import TSProto
import UIKit
import WebRTC
import XCTest

/// Someone else on the server: a client of its own that talks, writes, streams and watches, and remembers what it got.
/// Everything here is on the main thread, but for `voices`.
final class Friend: NSObject, TsClientListener, RTCVideoRenderer {
    let name: String
    let model = ServerModel()
    let streams = StreamEngine()
    private(set) var client: TsClient!
    private(set) var files: FileTransfer!
    private(set) var ownId = 0
    private(set) var online = false
    private(set) var ended: String?
    /// How often the connection went without our doing.
    private(set) var losses = [String]()
    /// How people came into view, as the server says it: the reasonid of each (see `WholeAppTests`).
    private(set) var entered = [String]()
    private(set) var got = [Command]()
    private var identity: Identity?

    private let lock = NSLock()
    private var heard = [Int: Int](), whispered = [Int: Int]()
    private var frames = 0
    private var last: (y: Double, u: Double, v: Double, w: Int, h: Int) = (0, 0, 0, 0, 0)

    init(_ name: String) { self.name = name; super.init() }

    func connect(password: String = "") throws {
        let me = try identity ?? Identity.generate(securityLevel: 8)
        identity = me
        ended = nil
        client = TsClient(listener: self, log: { _ in })
        files = FileTransfer(host: client)
        streams.send = { [weak self] line in self?.client.sendCommand(line) }
        client.connect(TsClient.Options(host: "127.0.0.1", port: 9987, identity: me, nickname: name, serverPassword: password))
    }

    func leave() { client?.disconnect(); online = false }

    // MARK: What the server says

    func onConnected(clientId: Int) {
        DispatchQueue.main.async { self.ownId = clientId; self.online = true }
    }
    func onDisconnected(reason: String?) {
        files?.onDisconnected()
        let how = client?.steps ?? ""
        DispatchQueue.main.async {
            self.online = false; self.ended = reason ?? "left"; self.model.clear()
            if let r = reason { self.losses.append("\(r) [\(how)]") }
        }
    }
    func onCommand(_ cmd: Command) {
        files?.onCommand(cmd)
        // To see who goes where
        if cmd.name == "channellistfinished" { client.sendCommand("channelsubscribeall") }
        if cmd.name == "notifychannelcreated", let c = cmd["cid"] { client.sendCommand("channelsubscribe cid=\(c)") }
        DispatchQueue.main.async {
            self.got.append(cmd)
            if cmd.name == "notifycliententerview" {
                for g in cmd.groups { self.entered.append("\(g["client_nickname"] ?? "?") reason \(g["reasonid"] ?? "-") from \(g["cfid"] ?? "-") to \(g["ctid"] ?? "-")\(g["clid"] == "\(self.model.ownClientId)" ? " (self)" : "")") }
            }
            if self.got.count > 20_000 { self.got.removeFirst(10_000) }
            _ = self.model.apply(cmd)
            self.streams.onCommand(cmd, ownId: self.ownId, ownChannel: self.model.ownClient?.channel ?? 0, channelOf: { self.model.clients[$0]?.channel })
        }
    }
    func onVoice(_ v: TsClient.Voice) {
        guard !v.data.isEmpty else { return }
        lock.lock(); if v.whisper { whispered[v.clientId, default: 0] += 1 } else { heard[v.clientId, default: 0] += 1 }; lock.unlock()
    }

    // MARK: Looking back

    func send(_ line: String) { client.sendCommand(line) }
    func person(_ nick: String) -> ServerModel.Client? { model.clients.values.first { $0.nickname == nick } }
    func channel(_ name: String) -> ServerModel.Channel? { model.channels.values.first { $0.name == name } }
    func voices(from id: Int) -> Int { lock.lock(); defer { lock.unlock() }; return heard[id] ?? 0 }
    func whispers(from id: Int) -> Int { lock.lock(); defer { lock.unlock() }; return whispered[id] ?? 0 }
    /// The texts that came, newest last.
    func texts(_ mode: Int) -> [String] { got.filter { $0.name == "notifytextmessage" && $0["targetmode"] == "\(mode)" }.compactMap { $0["msg"] } }
    var pokes: [String] { got.filter { $0.name == "notifyclientpoke" }.map { $0["msg"] ?? "" } }
    var errors: [String] { got.filter { $0.name == "error" && $0["id"] != "0" }.map { "\($0["id"] ?? "?") \($0["msg"] ?? "")" } }

    // MARK: Doing things

    func say(_ text: String) { send(Commands.build("sendtextmessage", ("targetmode", 2), ("target", model.ownClient?.channel), ("msg", text))) }
    func tell(_ id: Int, _ text: String) { send(Commands.build("sendtextmessage", ("targetmode", 1), ("target", id), ("msg", text))) }
    func poke(_ id: Int, _ text: String) { send(Commands.build("clientpoke", ("clid", id), ("msg", text))) }
    func join(_ cid: Int, _ password: String = "") {
        send(Commands.build("clientmove", ("cid", cid), ("clid", ownId), ("cpw", password.isEmpty ? nil : Crypto.hashPassword(password))))
    }

    private var talk: DispatchSourceTimer?
    /// A tone, 50 packets a second, until `hush`.
    func talk(whisperTo: [Int]? = nil, pitch: Double = 440) throws {
        hush()
        let encoder = try Opus.Encoder()
        let client = self.client!
        var at = 0.0
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "friend-voice", qos: .userInteractive))
        t.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(1))
        t.setEventHandler {
            let pcm = (0..<Opus.frameSamples).map { _ -> Int16 in at += pitch / Opus.sampleRate; return Int16(sin(at * 2 * .pi) * 9000) }
            guard let opus = try? encoder.encode(pcm) else { return }
            if let to = whisperTo { client.sendWhisper(codec: 4, opus: opus, channels: [], clients: to) } else { client.sendVoice(codec: 4, opus: opus) }
        }
        t.resume()
        talk = t
    }
    func hush() { guard let t = talk else { return }; t.cancel(); talk = nil; client.sendVoiceStop(codec: 4) }

    // MARK: Streams

    private var film: Timer?
    private(set) var shown = 0
    private var step = 0
    /// Shares a picture that is red on the left and green on the right, with a white bar wandering over it.
    func share(_ width: Int = 1280, _ height: Int = 720, sound: Bool = true) {
        streams.prepareShare(name: "\(name) screen", listen: false, sound: sound)
        film?.invalidate()
        film = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.step += 1
            self.streams.shareFrame(TestPicture.make(width, height, self.step))
            self.shown = self.step
            if sound { StreamEngine.audioDevice.feed.push((0..<3200).map { Int16(sin(Double($0) / 48000 * 660 * 2 * .pi) * 6000) }, rate: 48000) }
        }
    }
    func stopSharing() { film?.invalidate(); film = nil; streams.stopShare() }

    private weak var watched: RTCVideoTrack?
    func watch(_ id: Int) {
        lock.lock(); frames = 0; lock.unlock()
        streams.watch(streamerId: id, streamId: model.streams[id])
    }
    /// Looks at the picture that comes (call it now and then: the track may come late, or be replaced).
    func look() -> (frames: Int, y: Double, u: Double, v: Double, w: Int, h: Int) {
        if let t = streams.videoTrack, t !== watched { watched?.remove(self); t.add(self); watched = t }
        lock.lock(); defer { lock.unlock() }
        return (frames, last.y, last.u, last.v, last.w, last.h)
    }
    func stopWatching() { watched?.remove(self); watched = nil; streams.stopWatching() }

    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let b = frame?.buffer.toI420() else { return }
        func mean(_ p: UnsafePointer<UInt8>, _ stride: Int32, _ w: Int32, _ h: Int32) -> Double {
            var sum = 0, n = 0
            for r in Swift.stride(from: 0, to: Int(h), by: 8) { for c in Swift.stride(from: 0, to: Int(w), by: 8) { sum += Int(p[r * Int(stride) + c]); n += 1 } }
            return Double(sum) / Double(max(1, n))
        }
        let seen = (mean(b.dataY, b.strideY, b.width, b.height), mean(b.dataU, b.strideU, b.chromaWidth, b.chromaHeight),
                    mean(b.dataV, b.strideV, b.chromaWidth, b.chromaHeight), Int(b.width), Int(b.height))
        lock.lock(); frames += 1; last = seen; lock.unlock()
    }
}

/// What this Mac's (or phone's) H.264 encoder makes: the parts of each picture and the first bytes of its headers.
enum EncoderLook {
    static func at(_ profile: String, _ w: Int, _ h: Int, pictures: Int = 12) -> String {
        let info = RTCVideoCodecInfo(name: "H264", parameters: ["profile-level-id": profile, "packetization-mode": "1", "level-asymmetry-allowed": "1"])
        guard let encoder: RTCVideoEncoder = RTCVideoEncoderH264(codecInfo: info) else { return "no encoder" }
        let set = RTCVideoEncoderSettings()
        set.name = "H264"; set.width = UInt16(w); set.height = UInt16(h); set.startBitrate = 1500; set.maxBitrate = 4000; set.minBitrate = 30; set.maxFramerate = 15; set.qpMax = 56
        let lock = NSLock(); var out = [String]()
        encoder.setCallback { image, _ in
            let b = [UInt8](image.buffer); var parts = [String](), i = 0, starts = [(Int, Int)]()
            while i + 3 < b.count {
                if b[i] == 0, b[i + 1] == 0, b[i + 2] == 1 { starts.append((i > 0 && b[i - 1] == 0 ? i - 1 : i, i + 3)); i += 3 } else { i += 1 }
            }
            for (n, s) in starts.enumerated() {
                let end = n + 1 < starts.count ? starts[n + 1].0 : b.count
                let type = b[s.1] & 31
                let hex = type == 7 || type == 8 || type == 6 ? " " + b[s.1..<min(end, s.1 + 48)].map { String(format: "%02x", $0) }.joined() : ""
                parts.append("\(type)(\(end - s.1))\(hex)")
            }
            lock.lock(); out.append("\(image.frameType == .videoFrameKey ? "KEY " : "")\(parts.joined(separator: " "))"); lock.unlock()
            return true
        }
        let started = encoder.startEncode(with: set, numberOfCores: 2)
        encoder.setBitrate(1500, framerate: 15)
        for n in 0..<pictures {
            let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: TestPicture.make(w, h, n)), rotation: ._0, timeStampNs: Int64(n) * 66_000_000 + 1_000_000)
            frame.timeStamp = Int32(n * 6000)
            _ = encoder.encode(frame, codecSpecificInfo: nil, frameTypes: [NSNumber(value: (n == 0 || n == 6 ? RTCFrameType.videoFrameKey : .videoFrameDelta).rawValue)])
            Thread.sleep(forTimeInterval: 0.07)
        }
        Thread.sleep(forTimeInterval: 0.5)
        encoder.release()
        lock.lock(); defer { lock.unlock() }
        return "\(profile) \(w)x\(h): start \(started), \(out.count) pictures\n  " + out.enumerated().filter { $0.offset < 3 || $0.element.hasPrefix("KEY") }.map { "\($0.offset): \($0.element)" }.joined(separator: "\n  ")
    }
}

enum TestPicture {
    /// NV12: the left half red, the right half green (or, [blue], all of it blue), and a white bar that moves.
    static func make(_ w: Int, _ h: Int, _ step: Int, blue: Bool = false) -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &out)
        let b = out!
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let bar = (step * 8) % (w - 40)
        let y = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self), ys = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        for r in 0..<h {
            memset(y + r * ys, blue ? 60 : 90, w)
            memset(y + r * ys + bar, 240, 32)
        }
        let c = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self), cs = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        for r in 0..<(h / 2) {
            for x in 0..<(w / 2) {
                let red = x < w / 4
                c[r * cs + 2 * x] = blue ? 230 : (red ? 85 : 60)
                c[r * cs + 2 * x + 1] = blue ? 110 : (red ? 235 : 50)
            }
        }
        return b
    }

    static func bytes(_ b: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
        var out = [UInt8](); out.reserveCapacity(w * h * 3 / 2)
        for plane in 0..<2 {
            let p = CVPixelBufferGetBaseAddressOfPlane(b, plane)!.assumingMemoryBound(to: UInt8.self), s = CVPixelBufferGetBytesPerRowOfPlane(b, plane)
            for r in 0..<(plane == 0 ? h : h / 2) { out.append(contentsOf: UnsafeBufferPointer(start: p + r * s, count: w)) }
        }
        return out
    }
}

/// What iOS's recording does on a phone (a simulator has none): sends the app the screen, over the same road as the
/// broadcast extension.
final class Recording {
    private let sender = FrameSender()
    private var timer: DispatchSourceTimer?
    private(set) var sent = 0

    func start() -> Bool {
        guard sender.connect() else { return false }
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "recording"))
        t.schedule(deadline: .now(), repeating: .milliseconds(66))
        t.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.sent += 1
            let bytes = TestPicture.bytes(TestPicture.make(720, 1560, self.sent, blue: true))
            guard self.sender.send(FrameBridge.header(width: 720, height: 1560, count: bytes.count) + bytes) == .sent else { return self.stop() }
            var sound = [UInt8]()
            for i in 0..<3168 { let s = Int16(sin(Double(i) / 48000 * 500 * 2 * .pi) * 5000); sound += [UInt8(truncatingIfNeeded: s), UInt8(truncatingIfNeeded: s >> 8)] }
            _ = self.sender.send(FrameBridge.audioHeader(sampleRate: 48000, channels: 1, count: sound.count) + sound)
        }
        t.resume()
        timer = t
        return true
    }
    var going: Bool { sender.isOpen }
    func stop() { timer?.cancel(); timer = nil; sender.close() }
}
