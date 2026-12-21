import Foundation
import AudioToolbox

/**
 Opus voice frames (48 kHz, mono, 20 ms = 960 samples) through the codec built into Apple's systems, so no
 extra library is needed. TeamSpeak's voice packets carry one bare Opus frame each.
 */
public enum Opus {
    public static let sampleRate = 48000.0
    public static let frameSamples = 960

    static let noMoreData: OSStatus = 0x6e6d6474 // "nmdt"

    private final class Feed {
        var pcm: UnsafeRawPointer?
        var bytes: UInt32 = 0
        var packets: UInt32 = 0
        var desc = AudioStreamPacketDescription()
        var channels: UInt32 = 1
        var done = false
    }

    private static let provide: AudioConverterComplexInputDataProc = { _, ioPackets, ioData, outDesc, user in
        let feed = Unmanaged<Feed>.fromOpaque(user!).takeUnretainedValue()
        if feed.done || feed.pcm == nil {
            // "No more for now" (an error code, not an empty answer: an empty answer would end the stream for good)
            ioPackets.pointee = 0
            ioData.pointee.mBuffers.mData = nil
            ioData.pointee.mBuffers.mDataByteSize = 0
            return Opus.noMoreData
        }
        feed.done = true
        ioPackets.pointee = feed.packets
        ioData.pointee.mNumberBuffers = 1
        ioData.pointee.mBuffers.mNumberChannels = feed.channels
        ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: feed.pcm)
        ioData.pointee.mBuffers.mDataByteSize = feed.bytes
        if let outDesc = outDesc {
            withUnsafeMutablePointer(to: &feed.desc) { outDesc.pointee = $0 }
        }
        return noErr
    }

    private static func opusFormat() -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(frameSamples), mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0
        )
    }

    public final class Encoder {
        private var converter: AudioConverterRef?
        private let maxPacket: Int

        /// [bitrate] in bits per second (voice is fine at 24–40 kbit/s).
        public init(bitrate: Int = 32000) throws {
            var input = AudioStreamBasicDescription(
                mSampleRate: Opus.sampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
                mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
            )
            var output = Opus.opusFormat()
            let st = AudioConverterNew(&input, &output, &converter)
            guard st == noErr, let c = converter else { throw TSProtoError("No Opus encoder (\(st))") }
            var rate = UInt32(bitrate)
            AudioConverterSetProperty(c, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &rate)
            var size = UInt32(MemoryLayout<UInt32>.size)
            var maxOut: UInt32 = 0
            AudioConverterGetProperty(c, kAudioConverterPropertyMaximumOutputPacketSize, &size, &maxOut)
            maxPacket = max(Int(maxOut), 1500)
        }

        deinit { if let c = converter { AudioConverterDispose(c) } }

        /// One frame of exactly 960 samples in, one Opus packet out.
        public func encode(_ pcm: [Int16]) throws -> [UInt8] {
            guard pcm.count == Opus.frameSamples, let c = converter else { throw TSProtoError("An Opus frame is 960 samples") }
            let feed = Feed()
            feed.packets = UInt32(Opus.frameSamples)
            feed.bytes = UInt32(Opus.frameSamples * 2)
            var out = [UInt8](repeating: 0, count: maxPacket)
            var packets: UInt32 = 1
            var outDesc = AudioStreamPacketDescription()
            var status: OSStatus = noErr
            var written = 0
            pcm.withUnsafeBytes { raw in
                feed.pcm = raw.baseAddress
                out.withUnsafeMutableBytes { dst in
                    var list = AudioBufferList(
                        mNumberBuffers: 1,
                        mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(maxPacket), mData: dst.baseAddress)
                    )
                    status = AudioConverterFillComplexBuffer(c, Opus.provide, Unmanaged.passUnretained(feed).toOpaque(), &packets, &list, &outDesc)
                    written = Int(outDesc.mDataByteSize)
                    if written == 0 { written = Int(list.mBuffers.mDataByteSize) }
                }
            }
            guard status == noErr || status == Opus.noMoreData || packets > 0 else { throw TSProtoError("Opus encode failed (\(status))") }
            guard packets > 0, written > 0 else { return [] }
            return Array(out[Int(outDesc.mStartOffset)..<(Int(outDesc.mStartOffset) + written)])
        }
    }

    public final class Decoder {
        private var converter: AudioConverterRef?

        public init() throws {
            var input = Opus.opusFormat()
            var output = AudioStreamBasicDescription(
                mSampleRate: Opus.sampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4,
                mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
            )
            let st = AudioConverterNew(&input, &output, &converter)
            guard st == noErr, converter != nil else { throw TSProtoError("No Opus decoder (\(st))") }
        }

        deinit { if let c = converter { AudioConverterDispose(c) } }

        /// One Opus packet in, its samples (Float, -1…1, 48 kHz mono) out.
        public func decode(_ packet: [UInt8]) throws -> [Float] {
            guard let c = converter, !packet.isEmpty else { return [] }
            let feed = Feed()
            feed.packets = 1
            feed.bytes = UInt32(packet.count)
            feed.desc = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
            var out = [Float](repeating: 0, count: Opus.frameSamples * 6)
            var frames = UInt32(out.count)
            var status: OSStatus = noErr
            packet.withUnsafeBytes { raw in
                feed.pcm = raw.baseAddress
                out.withUnsafeMutableBytes { dst in
                    var list = AudioBufferList(
                        mNumberBuffers: 1,
                        mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(dst.count), mData: dst.baseAddress)
                    )
                    status = AudioConverterFillComplexBuffer(c, Opus.provide, Unmanaged.passUnretained(feed).toOpaque(), &frames, &list, nil)
                }
            }
            guard status == noErr || status == Opus.noMoreData || frames > 0 else { throw TSProtoError("Opus decode failed (\(status))") }
            return Array(out.prefix(Int(frames)))
        }
    }
}
