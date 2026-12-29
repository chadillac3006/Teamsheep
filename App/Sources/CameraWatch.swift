import AVFoundation

/// Follows a camera session's interruptions, on the main thread.
final class CameraWatch {
    enum Event: Equatable { case away, back, lost }
    private var tokens = [NSObjectProtocol]()
    private var round = 0      // which start this is: late news of an earlier camera is not for this one

    func start(_ session: AVCaptureSession, _ on: @escaping (Event) -> Void) {
        stop()
        let mine = round
        // Not with "queue: .main": the camera would wait for the main thread, which may be waiting for the camera (see VoiceEngine)
        func hear(_ name: Notification.Name, _ what: @escaping (Notification) -> Void) {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] note in
                DispatchQueue.main.async { if self?.round == mine { what(note) } }
            })
        }
        hear(.AVCaptureSessionWasInterrupted) { note in
            let why = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue ?? 0
            DebugLog.shared.add("Camera interrupted (\(why))")
            on(.away)
        }
        hear(.AVCaptureSessionInterruptionEnded) { _ in
            DebugLog.shared.add("Camera back")
            on(.back)
        }
        hear(.AVCaptureSessionRuntimeError) { [weak self, weak session] note in
            let code = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.code ?? 0
            DebugLog.shared.add("Camera error \(code)")
            // It may come round by itself (the capturer starts it again): only a camera still off a little later is lost
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard self?.round == mine, let session = session, !session.isRunning, !session.isInterrupted else { return }
                on(.lost)
            }
        }
    }

    func stop() {
        round += 1
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens.removeAll()
    }

    deinit { stop() }
}
