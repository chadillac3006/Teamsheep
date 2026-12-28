import Foundation

/// RNNoise (Xiph's AI noise removal): cleans the microphone's 48 kHz mono samples, 10 ms (480 samples) at a time.
final class NoiseRemover {
    static let frame = 480
    private let state: OpaquePointer
    private var input = [Float](repeating: 0, count: NoiseRemover.frame)
    private var output = [Float](repeating: 0, count: NoiseRemover.frame)

    init?() {
        guard let s = rnnoise_create(nil) else { return nil }
        state = s
    }

    deinit { rnnoise_destroy(state) }

    /// Cleans [samples][range] in place (a whole number of 10 ms pieces); returns the highest chance of speech among them, 0 - 1.
    @discardableResult
    func process(_ samples: inout [Int16], from start: Int, count: Int) -> Float {
        var speech: Float = 0
        var at = start
        while at + NoiseRemover.frame <= start + count {
            // RNNoise takes the samples at their 16-bit size, as floats
            for i in 0..<NoiseRemover.frame { input[i] = Float(samples[at + i]) }
            let p = rnnoise_process_frame(state, &output, &input)
            speech = max(speech, p)
            for i in 0..<NoiseRemover.frame { samples[at + i] = Int16(max(-32768, min(32767, output[i].rounded()))) }
            at += NoiseRemover.frame
        }
        return speech
    }
}
