import Foundation
import SwiftUI
import TSProto
import WebRTC

/// Watching someone's screen or camera share (TeamSpeak 6 streams over WebRTC). Sharing our own comes later.
/// All state changes happen on the main queue; WebRTC's callbacks are moved there.
final class StreamEngine: NSObject, ObservableObject, RTCPeerConnectionDelegate {
    @Published var watching = 0            // client id being watched (0 = none)
    @Published var status = ""
    @Published var videoTrack: RTCVideoTrack?
    @Published var soundOn = false

    /// Sends a command to the server.
    var send: ((String) -> Void)?

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    private final class Watch {
        let streamerId: Int
        var streamId: String?
        var pc: RTCPeerConnection?
        var paused = false
        var pending = [RTCIceCandidate]()
        var original = [String: String]()
        var audio: RTCAudioTrack?
        init(streamerId: Int, streamId: String?) { self.streamerId = streamerId; self.streamId = streamId }
    }

    private var watch: Watch?
    private var counter = 0
    private func rc(_ what: String) -> String { counter += 1; return "stream-\(what)-\(counter)" }

    // MARK: Actions

    func watch(streamerId: Int, streamId: String?) {
        closeWatch(sendLeave: true)
        watch = Watch(streamerId: streamerId, streamId: streamId)
        watching = streamerId
        status = "Asking to watch…"
        if let id = streamId { send?(Streams.join(streamId: id, streamerId: streamerId, returnCode: rc("join"))) }
        else { send?(Streams.requestInfo(clientId: streamerId, returnCode: rc("info"))) }
    }

    func stopWatching() { closeWatch(sendLeave: true) }

    func setSound(_ on: Bool) {
        soundOn = on
        watch?.audio?.isEnabled = on
    }

    private func closeWatch(sendLeave: Bool) {
        guard let w = watch else { return }
        watch = nil
        if sendLeave, let id = w.streamId { send?(Streams.leave(streamId: id, streamerId: w.streamerId, returnCode: rc("leave"))) }
        w.pc?.close()
        watching = 0
        status = ""
        videoTrack = nil
    }

    private func endWatch(_ message: String) {
        guard let w = watch else { return }
        status = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.watch === w { self?.closeWatch(sendLeave: false) }
        }
    }

    // MARK: Server commands (call on the main queue)

    func onCommand(_ cmd: Command, ownChannel: Int, channelOf: (Int) -> Int?) {
        let g = cmd.params
        switch cmd.name {
        case "notifystreaminfo", "notifystreamstarted":
            guard let id = g["id"] ?? g["stream_id"], let clid = Int(g["clid"] ?? "") else { return }
            if let w = watch, w.streamerId == clid, w.streamId == nil {
                w.streamId = id
                send?(Streams.join(streamId: id, streamerId: clid, returnCode: rc("join")))
            }
        case "notifystreamstopped":
            let id = g["id"] ?? g["stream_id"]
            let clid = Int(g["clid"] ?? "") ?? 0
            if let w = watch, (id != nil && id == w.streamId) || clid == w.streamerId { endWatch("The stream ended") }
        case "notifyrespondjoinstreamrequest":
            guard let w = watch else { return }
            if g["decision"] == "1", let offer = g["offer"], !offer.isEmpty, let id = g["id"] ?? g["stream_id"] ?? w.streamId {
                onOffer(id, offer)
            } else {
                let msg = g["msg"] ?? ""
                endWatch(msg.isEmpty ? "They didn't let you watch" : msg)
            }
        case "notifystreamsignaling":
            guard let s = Streams.readSignal(cmd), let w = watch else { return }
            let streamId = s.streamId.isEmpty ? (w.streamId ?? "") : s.streamId
            if streamId.isEmpty { return }
            switch s.cmd {
            case "offer", "reconnectOffer":
                if let sdp = s.sdp { onOffer(streamId, sdp) }
            case "joinResponse":
                if s.args["decision"] != .bool(false), let sdp = s.args["offer"]?.string { onOffer(streamId, sdp) }
            case "iceCandidate":
                guard let line = s.candidate else { return }
                let c = RTCIceCandidate(sdp: line, sdpMLineIndex: Int32(s.mLine ?? 0), sdpMid: s.mid ?? "0")
                if let pc = w.pc, pc.remoteDescription != nil { pc.add(c) { _ in } } else { w.pending.append(c) }
            default: break
            }
        case "notifyclientmoved", "notifyclientleftview":
            // Like the desktop app: watching ends when you and the streamer are no longer in the same channel
            guard let w = watch else { return }
            if ownChannel > 0, channelOf(w.streamerId) != ownChannel { endWatch("The stream ended: you're no longer in the same channel") }
        case "error":
            let code = g["return_code"] ?? ""
            if g["id"] == "0" || !code.hasPrefix("stream-") || code.hasPrefix("stream-leave") { return }
            if watch != nil { endWatch(g["msg"].flatMap { $0.isEmpty ? nil : $0 } ?? "The stream can't be watched") }
        default: break
        }
    }

    // MARK: WebRTC

    /// The streamer's offer: answered, on a new connection or (a further offer) the same one.
    private func onOffer(_ streamId: String, _ offerSdp: String) {
        guard let w = watch else { return }
        if let known = w.streamId, known != streamId { return }
        w.streamId = streamId
        // TeamSpeak's H.264 is Constrained High (640c): shown to the decoder as a profile it lists, and put back in the answer
        let supported = RTCDefaultVideoDecoderFactory().supportedCodecs()
        let profiles = supported.filter { $0.name.lowercased() == "h264" }.compactMap { $0.parameters["profile-level-id"]?.prefix(4).lowercased() }
        let profile: String? = profiles.contains("640c") ? nil : ["6400", "42e0", "4200"].first(where: { profiles.contains($0) })
        let relabel = Streams.relabelOfferH264(offerSdp, profile: profile, otherPlayable: Streams.offerHasOther(offerSdp, playable: supported.map { $0.name }))
        w.original = relabel.original
        guard let pc = w.pc ?? makeConnection(w) else { endWatch("Couldn't open the stream"); return }
        pc.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: relabel.sdp)) { [weak self, weak w] error in
            DispatchQueue.main.async {
                guard let self = self, let w = w, self.watch === w else { return }
                if error != nil { return self.endWatch("Couldn't open the stream") }
                w.pending.forEach { pc.add($0) { _ in } }
                w.pending.removeAll()
                pc.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { local, error in
                    DispatchQueue.main.async {
                        guard self.watch === w else { return }
                        guard let local = local, error == nil else { return self.endWatch("Couldn't open the stream") }
                        pc.setLocalDescription(local) { error in
                            DispatchQueue.main.async {
                                guard self.watch === w else { return }
                                if error != nil { return self.endWatch("Couldn't open the stream") }
                                let ours = pc.localDescription?.sdp ?? local.sdp
                                let sdp = Streams.withOfferSessionVersion(Streams.restoreH264(ours, w.original), offerSdp)
                                self.send?(Streams.answer(streamId: streamId, streamerId: w.streamerId, sdp: sdp, rc: self.rc("answer")))
                                // A new offer on a running stream is the streamer pausing or going on
                                w.paused = Streams.isPausedOffer(offerSdp)
                                self.status = w.paused ? "Paused" : "Connecting…"
                            }
                        }
                    }
                }
            }
        }
    }

    private func makeConnection(_ w: Watch) -> RTCPeerConnection? {
        let config = RTCConfiguration()
        config.iceServers = Streams.stun.map { RTCIceServer(urlStrings: [$0]) }
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        let pc = StreamEngine.factory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: self)
        w.pc = pc
        return pc
    }

    // MARK: RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        DispatchQueue.main.async {
            guard let w = self.watch, w.pc === peerConnection, let id = w.streamId else { return }
            self.send?(Streams.candidate(streamId: id, otherId: w.streamerId, candidate: candidate.sdp, mid: candidate.sdpMid, mLine: Int(candidate.sdpMLineIndex), rc: self.rc("ice")))
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async {
            guard let w = self.watch, w.pc === peerConnection else { return }
            switch newState {
            case .connected: self.status = w.paused ? "Paused" : (self.videoTrack == nil ? "Waiting for the picture…" : "")
            case .failed:
                self.status = "Connection trouble, trying again…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                    if self.watch === w, w.pc?.connectionState == .failed { self.endWatch("The connection was lost") }
                }
            default: break
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        DispatchQueue.main.async {
            guard let w = self.watch, w.pc === peerConnection else { return }
            if let v = transceiver.receiver.track as? RTCVideoTrack {
                self.videoTrack = v
                self.status = w.paused ? "Paused" : ""
            } else if let a = transceiver.receiver.track as? RTCAudioTrack {
                w.audio = a
                a.isEnabled = self.soundOn
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

/// Shows a WebRTC video track.
struct VideoView: UIViewRepresentable {
    let track: RTCVideoTrack?

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let v = RTCMTLVideoView()
        v.videoContentMode = .scaleAspectFit
        return v
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        if context.coordinator.track === track { return }
        context.coordinator.track?.remove(view)
        track?.add(view)
        context.coordinator.track = track
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var track: RTCVideoTrack? }
}
