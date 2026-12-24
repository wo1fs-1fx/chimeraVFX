import Accelerate
import AudioToolbox
import AVFoundation
import EditCore
import Foundation

/// Decodes an AAC track packet by packet, for files that macOS' own reader gives up on.
///
/// Apple's decoder refuses packets of more than about 850 bytes for each channel. FFmpeg writes such packets for voices (one channel, 16 to 24 kHz, 128 kbit/s
/// and more), and other players take them. The limit counts for all channels together, so each packet is handed over as the last part of a sound with four or
/// five channels, of which the others are silent. A packet that is really damaged is silent by itself, and what follows it stays in its place.
final class PacketReader {
    /// What has to be known of a track for that, or nil when it can't be read this way.
    struct Plan {
        let rate: Int, channels: Int
        /// Which samples of the packets are heard, and where in the file the first of them belongs.
        let heard: Range<Int>, start: Int

        init?(_ format: CMFormatDescription, _ segments: [AVAssetTrackSegment]) {
            let parts = segments.filter { !$0.isEmpty }.map(\.timeMapping)
            guard let a = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee, a.mFormatID == kAudioFormatMPEG4AAC, a.mFramesPerPacket == PacketReader.size,
                  [1, 2].contains(a.mChannelsPerFrame), PacketReader.rates.contains(Int(a.mSampleRate)),
                  // (HE-AAC says it is this one, and has half of its sound in another place.)
                  CMAudioFormatDescriptionGetRichestDecodableFormat(format)?.pointee.mASBD.mFormatID == kAudioFormatMPEG4AAC,
                  parts.count == 1, case let (from, to) = (parts[0].source, parts[0].target), [from.start, from.duration, to.start, to.duration].allSatisfy(\.isNumeric),
                  abs(from.duration.seconds - to.duration.seconds) < 0.001 else { return nil }
            func sample(_ t: CMTime) -> Int { Int((t.seconds * a.mSampleRate).rounded()) }
            rate = Int(a.mSampleRate); channels = Int(a.mChannelsPerFrame)
            heard = sample(from.start)..<sample(from.start) + max(0, sample(from.duration)); start = sample(to.start)
        }
    }

    /// Samples in a packet.
    static let size = 1024
    private static let rates = [96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000, 7_350]
    private static let noMore: OSStatus = 0x6E6F6E65 // none

    /// Values for each sample: the sound is behind the three silent ones.
    let stride: Int
    private let plan: Plan
    private let reader: AVAssetReader, output: AVAssetReaderTrackOutput
    private var converter: AudioConverterRef?
    private let input = Input()
    private let pcm: Samples
    /// Packets that were read together, the next one of them, and the first sample of the first one.
    private var block: CMSampleBuffer?, next = 0, first = 0

    /// - Parameter range: the part of the file it is needed for.
    init(_ track: AVAssetTrack, _ plan: Plan, of asset: AVAsset, _ range: CMTimeRange?) throws {
        self.plan = plan
        stride = 3 + plan.channels
        pcm = .allocate(capacity: PacketReader.size * stride)
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CommandError("This Mac can't decode the sound.") }
        reader.add(output)
        if let range { reader.timeRange = range }
        guard reader.startReading() else { throw reader.error ?? CommandError("This Mac can't decode the sound.") }
        var from = AudioStreamBasicDescription(mSampleRate: Double(plan.rate), mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 2, mBytesPerPacket: 0, mFramesPerPacket: UInt32(PacketReader.size), mBytesPerFrame: 0, mChannelsPerFrame: UInt32(stride), mBitsPerChannel: 0, mReserved: 0)
        var to = AudioStreamBasicDescription(mSampleRate: Double(plan.rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: UInt32(stride * 4), mFramesPerPacket: 1, mBytesPerFrame: UInt32(stride * 4), mChannelsPerFrame: UInt32(stride), mBitsPerChannel: 32, mReserved: 0)
        // Low complexity, the rate, and the channels: center, left, right and then the center or both sides at the back.
        let code = 2 << 11 | (PacketReader.rates.firstIndex(of: plan.rate) ?? 4) << 7 | stride << 3
        func part(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] { [tag, 0x80, 0x80, 0x80, UInt8(body.count)] + body }
        let about = part(3, [0, 0, 0] + part(4, [0x40, 0x15, 0, 0x18, 0, 0, 3, 0xE8, 0, 0, 1, 0xF4, 0] + part(5, [UInt8(code >> 8), UInt8(code & 255)])) + part(6, [2]))
        guard AudioConverterNew(&from, &to, &converter) == noErr, let c = converter, AudioConverterSetProperty(c, kAudioConverterDecompressionMagicCookie, UInt32(about.count), about) == noErr else { throw CommandError("This Mac can't decode the sound.") }
    }

    deinit {
        reader.cancelReading()
        if let converter { AudioConverterDispose(converter) }
        pcm.deallocate()
    }

    /// The samples of the next packet that is good: where in the file they belong, `stride` values for each, and how many there are. nil at the end.
    func read() throws -> (at: Int, samples: UnsafePointer<Float>, count: Int)? {
        while true {
            guard let b = block, next < CMSampleBufferGetNumSamples(b) else {
                block = output.copyNextSampleBuffer()
                next = 0
                guard let b = block else {
                    if reader.status == .failed { throw reader.error ?? CommandError("The sound can't be decoded.") }
                    return nil
                }
                first = CMSampleBufferGetNumSamples(b) > 0 ? Int((CMSampleBufferGetPresentationTimeStamp(b).seconds * Double(plan.rate)).rounded()) : 0
                continue
            }
            let at = first + next * PacketReader.size, isGood = decode(b, next)
            next += 1
            let from = max(at, plan.heard.lowerBound), to = min(at + PacketReader.size, plan.heard.upperBound)
            if isGood, from < to { return (plan.start + from - plan.heard.lowerBound, UnsafePointer(pcm) + (from - at) * stride + 3, to - from) }
        }
    }

    /// False when it is refused, or can't be a sound.
    private func decode(_ b: CMSampleBuffer, _ i: Int) -> Bool {
        guard let converter else { return false }
        var n = UInt32(PacketReader.size), loudest: Float = 0
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(stride), mDataByteSize: n * UInt32(stride * 4), mData: pcm))
        if take(b, i) {
            let status = AudioConverterFillComplexBuffer(converter, { _, count, list, about, me in
                guard let me, case let input = Unmanaged<Input>.fromOpaque(me).takeUnretainedValue(), !input.isGiven else { count.pointee = 0; return PacketReader.noMore }
                input.isGiven = true
                input.about.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(input.count))
                about?.pointee = input.about
                list.pointee.mBuffers = AudioBuffer(mNumberChannels: 0, mDataByteSize: UInt32(input.count), mData: input.bytes)
                count.pointee = 1
                return noErr
            }, Unmanaged.passUnretained(input).toOpaque(), &n, &list, nil)
            vDSP_maxmgv(pcm, 1, &loudest, vDSP_Length(Int(n) * stride))
            // (Broken ones that can be read all the same are mostly a loud crack.)
            if status == noErr || status == PacketReader.noMore, n == PacketReader.size, loudest < 2 { return true }
        }
        AudioConverterReset(converter)
        return false
    }

    /// Puts one packet behind the silent channels.
    private func take(_ b: CMSampleBuffer, _ i: Int) -> Bool {
        var about: UnsafePointer<AudioStreamPacketDescription>?, bytes = 0
        guard CMSampleBufferGetAudioStreamPacketDescriptionsPtr(b, packetDescriptionsPointerOut: &about, sizeOut: &bytes) == noErr, let about, (i + 1) * MemoryLayout<AudioStreamPacketDescription>.stride <= bytes,
              let data = CMSampleBufferGetDataBuffer(b), case let count = Int(about[i].mDataByteSize), count > 1, count <= Input.most, case let p = input.packet,
              CMBlockBufferCopyDataBytes(data, atOffset: Int(about[i].mStartOffset), dataLength: count, destination: p) == noErr else { return false }
        func bits(_ from: Int, _ n: Int) -> Int { (from..<from + n).reduce(0) { $0 << 1 | ($1 < count * 8 ? Int(p[$1 >> 3]) >> (7 - $1 & 7) & 1 : 0) } }
        // Filling comes before the sound, like the name of the encoder in the first one.
        var at = 0
        while bits(at, 3) == 6 {
            let n = bits(at + 3, 4)
            at += 7 + n * 8 + (n == 15 ? bits(at + 7, 8) * 8 : 0)
        }
        // One channel or a pair, the first of its kind. It becomes the second one, behind a silent channel and a silent pair.
        guard bits(at, 7) == (plan.channels == 1 ? 0b000_0000 : 0b001_0000) else { return false }
        let front: [UInt8] = [0, 0, 0, 1, 0, 0, 0, 0, 0, 0, plan.channels == 1 ? 0b0_000_0001 : 0b0_001_0001]
        for (k, x) in front.enumerated() { input.bytes[k] = x }
        at += 7
        var n = front.count
        for k in (at >> 3)..<max(at >> 3, count) {
            input.bytes[n] = UInt8(truncatingIfNeeded: (Int(p[k]) << 8 | (k + 1 < count ? Int(p[k + 1]) : 0)) >> (8 - at & 7))
            n += 1
        }
        input.count = n
        input.isGiven = false
        return true
    }

    /// The packet the decoder gets.
    private final class Input {
        static let most = 8191
        let packet = UnsafeMutablePointer<UInt8>.allocate(capacity: most), bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: most + 16)
        let about = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1)
        var count = 0, isGiven = false
        deinit { packet.deallocate(); bytes.deallocate(); about.deallocate() }
    }
}
