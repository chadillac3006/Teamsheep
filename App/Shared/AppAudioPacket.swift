import Foundation
import AVFoundation
import CoreMedia

/// Turns the sound ReplayKit hands the broadcast extension (.audioApp) into the bytes FrameBridge carries:
/// 16-bit samples, mixed down to one channel.
enum AppAudioPacket {
    /// Mixes [channels] (each [frames] long, as Float or Int16 in -1...1 / full scale) to mono Int16.
    static func mono(floats: [UnsafePointer<Float>], frames: Int) -> [Int16] {
        var out = [Int16](repeating: 0, count: frames)
        let n = Float(floats.count)
        guard n > 0 else { return out }
        for i in 0..<frames {
            var sum: Float = 0
            for c in floats { sum += c[i] }
            out[i] = Int16(max(-1, min(1, sum / n)) * 32767)
        }
        return out
    }

    static func mono(int16: [UnsafePointer<Int16>], frames: Int) -> [Int16] {
        var out = [Int16](repeating: 0, count: frames)
        let n = Int32(int16.count)
        guard n > 0 else { return out }
        for i in 0..<frames {
            var sum: Int32 = 0
            for c in int16 { sum += Int32(c[i]) }
            out[i] = Int16(sum / n)
        }
        return out
    }

    static func mono(interleavedFloats p: UnsafePointer<Float>, channels: Int, frames: Int) -> [Int16] {
        (0..<frames).map { i in
            var sum: Float = 0
            for c in 0..<channels { sum += p[i * channels + c] }
            return Int16(max(-1, min(1, sum / Float(channels))) * 32767)
        }
    }

    static func mono(interleavedInt16 p: UnsafePointer<Int16>, channels: Int, frames: Int) -> [Int16] {
        (0..<frames).map { i in
            var sum: Int32 = 0
            for c in 0..<channels { sum += Int32(p[i * channels + c]) }
            return Int16(sum / Int32(channels))
        }
    }

    /// A packet (header and samples) for [samples] at [sampleRate].
    static func packet(_ samples: [Int16], sampleRate: Int) -> [UInt8] {
        var bytes = FrameBridge.audioHeader(sampleRate: sampleRate, channels: 1, count: samples.count * 2)
        bytes.reserveCapacity(16 + samples.count * 2)
        for s in samples {
            let v = UInt16(bitPattern: s)
            bytes.append(UInt8(v & 0xff)); bytes.append(UInt8(v >> 8))
        }
        return bytes
    }

    /// The packet for one ReplayKit sound buffer; nil when it holds nothing usable.
    static func packet(from sample: CMSampleBuffer) -> [UInt8]? {
        guard CMSampleBufferDataIsReady(sample),
              let desc = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM else { return nil }
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0, asbd.mSampleRate >= 8000, frames * Int(asbd.mChannelsPerFrame) <= FrameBridge.maxAudioBytes / 2 else { return nil }
        var description = asbd
        guard let format = AVAudioFormat(streamDescription: &description),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        guard status == noErr else { return nil }
        let chans = Int(format.channelCount)
        let samples: [Int16]
        if let f = buffer.floatChannelData {
            // Interleaved buffers keep every channel in the first pointer
            samples = format.isInterleaved && chans > 1
                ? mono(interleavedFloats: f[0], channels: chans, frames: frames)
                : mono(floats: (0..<chans).map { UnsafePointer(f[$0]) }, frames: frames)
        } else if let i = buffer.int16ChannelData {
            samples = format.isInterleaved && chans > 1
                ? mono(interleavedInt16: i[0], channels: chans, frames: frames)
                : mono(int16: (0..<chans).map { UnsafePointer(i[$0]) }, frames: frames)
        } else { return nil }
        return packet(samples, sampleRate: Int(asbd.mSampleRate))
    }
}
