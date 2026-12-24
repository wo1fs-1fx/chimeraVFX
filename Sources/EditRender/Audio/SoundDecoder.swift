import Accelerate
import AudioToolbox
import AVFoundation
import EditCore
import Foundation

/// Changes a sample rate (mostly to 48,000) exactly in place: sample n is the input at n * rate / 48,000, without delay.
final class RateConverter {
    private let up: Int, down: Int
    private let taps: Int
    private let rows: [Float]

    private static let lock = NSLock()
    private static var made: [[Int]: RateConverter] = [:]

    static func from(_ rate: Int, to: Int = 48_000) -> RateConverter {
        lock.lock(); defer { lock.unlock() }
        if let c = made[[rate, to]] { return c }
        let c = RateConverter(rate, to)
        made[[rate, to]] = c
        return c
    }

    private init(_ rate: Int, _ to: Int) {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(to, rate)
        up = to / g; down = rate / g
        // Going down in rate, the filter gets longer and leaves out what the new rate can't carry.
        let ratio = max(1, Double(rate) / Double(to)), taps = 2 * Int((32 * ratio).rounded(.up))
        self.taps = taps
        let up = up
        rows = rate == to ? [] : (0..<up).flatMap { sincRow(fraction: Double($0) / Double(up), taps: taps, cutoff: 1 / ratio, beta: 9) }
    }

    /// The input samples needed for `count` output samples from `from` on.
    func span(_ from: Int, _ count: Int) -> Range<Int> {
        guard !rows.isEmpty else { return from..<(from + count) }
        return ((from * down).floored(by: up) - taps / 2 + 1)..<(((from + count - 1) * down).floored(by: up) + taps / 2 + 1)
    }

    /// Adds output samples `from`… to `out`. `input` points at input sample 0 (which may lie outside of what can be read).
    func add(_ input: UnsafePointer<Float>, _ from: Int, _ count: Int, to out: Samples) {
        guard !rows.isEmpty else { out.add(input + from, count); return }
        // Every `up`th output sample sits at the same fraction between input samples, so each fraction is one filter run.
        let line = Samples.allocate(capacity: count / up + 1)
        defer { line.deallocate() }
        rows.withUnsafeBufferPointer { rows in
            guard let rows = rows.baseAddress else { return }
            for i in 0..<min(up, count) {
                let at = (from + i) * down, q = at.floored(by: up), n = (count - i + up - 1) / up
                vDSP_desamp(input + (q - taps / 2 + 1), down, rows + (at - q * up) * taps, line, vDSP_Length(n), vDSP_Length(taps))
                vDSP_vadd(out + i, up, line, 1, out + i, up, vDSP_Length(n))
            }
        }
    }
}

/// How the channels of a sound go into left and right.
enum Downmix {
    /// Gains (left, right) for each channel. Sides keep their level, the middle and the surrounds go in at -3 dB, the bass effects channel is left out.
    static func gains(_ format: CMAudioFormatDescription, channels: Int) -> [(Float, Float)] {
        var labels = self.labels(format)
        if labels.count != channels {
            // Not said: mono, stereo, or the order of WAV files.
            let wav: [AudioChannelLabel] = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround,
                                            kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight]
            labels = channels == 1 ? [kAudioChannelLabel_Mono] : channels == 4 ? [wav[0], wav[1], wav[4], wav[5]] : (0..<channels).map { $0 < wav.count ? wav[$0] : kAudioChannelLabel_Unknown }
        }
        let s = Float(0.5).squareRoot()
        return labels.enumerated().map { i, label in
            switch label {
            case kAudioChannelLabel_Left, kAudioChannelLabel_HeadphonesLeft, kAudioChannelLabel_LeftTotal, kAudioChannelLabel_LeftWide, kAudioChannelLabel_LeftCenter: return (1, 0)
            case kAudioChannelLabel_Right, kAudioChannelLabel_HeadphonesRight, kAudioChannelLabel_RightTotal, kAudioChannelLabel_RightWide, kAudioChannelLabel_RightCenter: return (0, 1)
            case kAudioChannelLabel_LeftSurround, kAudioChannelLabel_LeftSurroundDirect, kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_VerticalHeightLeft, kAudioChannelLabel_TopBackLeft, kAudioChannelLabel_LeftTopMiddle: return (s, 0)
            case kAudioChannelLabel_RightSurround, kAudioChannelLabel_RightSurroundDirect, kAudioChannelLabel_RearSurroundRight, kAudioChannelLabel_VerticalHeightRight, kAudioChannelLabel_TopBackRight, kAudioChannelLabel_RightTopMiddle: return (0, s)
            case kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LFE2: return (0, 0)
            case kAudioChannelLabel_Mono: return (1, 1)
            case kAudioChannelLabel_Center where channels == 1: return (1, 1)
            case kAudioChannelLabel_Center, kAudioChannelLabel_CenterSurround, kAudioChannelLabel_CenterSurroundDirect, kAudioChannelLabel_VerticalHeightCenter, kAudioChannelLabel_TopBackCenter, kAudioChannelLabel_TopCenterSurround: return (s, s)
            // Channels without a meaning: a pair is left and right, single ones go to both sides.
            default: return channels == 2 ? (i == 0 ? (1, 0) : (0, 1)) : channels == 1 ? (1, 1) : (s, s)
            }
        }
    }

    private static func labels(_ format: CMAudioFormatDescription) -> [AudioChannelLabel] {
        var size = 0
        guard let given = CMAudioFormatDescriptionGetChannelLayout(format, sizeOut: &size), size > 0 else { return [] }
        let tag = given.pointee.mChannelLayoutTag
        if tag == kAudioChannelLayoutTag_UseChannelDescriptions { return list(UnsafeRawPointer(given)) }
        // The layout has a number: look up what is in it.
        var key = tag == kAudioChannelLayoutTag_UseChannelBitmap ? given.pointee.mChannelBitmap.rawValue : tag
        let property = tag == kAudioChannelLayoutTag_UseChannelBitmap ? kAudioFormatProperty_ChannelLayoutForBitmap : kAudioFormatProperty_ChannelLayoutForTag
        var bytes: UInt32 = 0
        guard AudioFormatGetPropertyInfo(property, 4, &key, &bytes) == noErr, bytes > 0 else { return [] }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(bytes), alignment: 16)
        defer { memory.deallocate() }
        guard AudioFormatGetProperty(property, 4, &key, &bytes, memory) == noErr else { return [] }
        return list(memory)
    }

    private static func list(_ layout: UnsafeRawPointer) -> [AudioChannelLabel] {
        let n = Int(layout.assumingMemoryBound(to: AudioChannelLayout.self).pointee.mNumberChannelDescriptions)
        guard n > 0, let start = MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions) else { return [] }
        let d = layout.advanced(by: start).assumingMemoryBound(to: AudioChannelDescription.self)
        return (0..<n).map { d[$0].mChannelLabel }
    }
}

/// The sound tracks of a file that are heard, and how long they are.
final class SoundTracks {
    struct Track {
        let track: AVAssetTrack
        /// Samples (of its own rate) it belongs later than the decoder puts it.
        let shift: Int
        /// How to read it packet by packet, where that is possible.
        let packets: PacketReader.Plan?
    }
    let asset: AVAsset
    let tracks: [Track]
    /// 48 kHz samples.
    let frames: Int

    init(_ url: URL) throws {
        let name = url.lastPathComponent
        FileMark.wake(url)
        let asset = AVAsset.opened(url)
        self.asset = asset
        struct Found { let track: AVAssetTrack, range: CMTimeRange, formats: [CMFormatDescription], segments: [AVAssetTrackSegment], enabled: Bool, language: String? }
        let found: [Found]
        do {
            found = try waitFor {
                var out: [Found] = []
                for t in try await asset.loadTracks(withMediaType: .audio) {
                    let (range, formats, segments) = try await t.load(.timeRange, .formatDescriptions, .segments)
                    let (enabled, language) = try await t.load(.isEnabled, .languageCode)
                    out.append(Found(track: t, range: range, formats: formats, segments: segments, enabled: enabled, language: language))
                }
                return out
            }
        } catch { throw CommandError("The sound of “\(name)” can't be read (\(error.localizedDescription)). Convert the file to MP4, MOV, M4A or WAV and add it again.") }

        func code(_ f: Found) -> String {
            guard let d = f.formats.first else { return "" }
            let c = CMFormatDescriptionGetMediaSubType(d)
            return String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: c >> $0) }, as: UTF8.self)
        }
        // All tracks are mixed (a recording can have the microphone and the computer's sound apart), but not other versions of the
        // same sound: the spatial one next to the stereo one, and other languages that are switched off.
        var use = found.filter { !["apac", "hoa "].contains(code($0)) }
        if use.isEmpty { use = found }
        if let main = use.first(where: { $0.enabled }) ?? use.first {
            func known(_ l: String?) -> String? { l == "und" || l == "mul" || l == "" ? nil : l }
            use.removeAll { t in t.track !== main.track && !t.enabled && known(t.language) != nil && known(main.language) != nil && t.language != main.language }
        }
        var last = 0.0
        tracks = use.compactMap { f in
            guard let d = f.formats.first, let a = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee, a.mSampleRate >= 1000, f.range.end.seconds.isFinite, f.range.duration.seconds > 0 else { return nil }
            var shift = 0, end = f.range.end.seconds
            // How much of its start is skipped, and what is known to be too much of that:
            // for AC-3 and MP3 in movies it includes the delay of the decoder, which has skipped its own part already;
            // where AAC files don't say anything the system assumes Apple's encoder, but FFmpeg's (which leaves its name) puts only 1024 there.
            let first = f.segments.first { !$0.isEmpty }.map { Int(($0.timeMapping.source.start.seconds * a.mSampleRate).rounded()) } ?? 0
            if let known = ["ac-3": (256, 256), "ec-3": (256, 256), ".mp3": (1105, 529), "aac ": (2112, 1088)][code(f)], known.0 == first, code(f) != "aac " || SoundTracks.isFFmpeg(f.track, asset) {
                shift = known.1
                end += Double(shift) / a.mSampleRate
            } else if code(f) == ".mp3", let gap = MP3Gap(url), gap.isIgnored(f.range.duration.seconds * a.mSampleRate) {
                shift = -gap.before
                end -= Double(gap.before + gap.after) / a.mSampleRate
            }
            last = max(last, end)
            return Track(track: f.track, shift: shift, packets: PacketReader.Plan(d, f.segments))
        }
        frames = Int((last * 48_000 - 1e-3).rounded(.up))
        guard !tracks.isEmpty, frames > 0 else { throw CommandError("“\(name)” has no sound that this Mac can read. If it should have, convert the file to MP4, MOV, M4A or WAV and add it again.") }
    }

    /// FFmpeg's AAC encoder writes its name into the first packet.
    private static func isFFmpeg(_ track: AVAssetTrack, _ asset: AVAsset) -> Bool {
        guard let reader = try? AVAssetReader(asset: asset) else { return false }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        guard reader.startReading(), let block = output.copyNextSampleBuffer().flatMap(CMSampleBufferGetDataBuffer) else { return false }
        defer { reader.cancelReading() }
        var start = [UInt8](repeating: 0, count: min(400, CMBlockBufferGetDataLength(block)))
        return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: start.count, destination: &start) == noErr && Data(start).range(of: Data("Lavc".utf8)) != nil
    }
}

/// What encoders note at the start of an MP3 file: how many samples at the beginning and the end don't belong to the sound. The
/// system goes by it only in stereo files of 32 kHz and more. Voices often come as others, and would start up to 0.07 seconds late.
struct MP3Gap {
    /// Without a note: what the usual encoder puts at the beginning. Others put more, none puts nothing.
    private(set) var before = 576, after = 0
    /// All of the file, with both.
    private var samples: Int?

    /// The system gives so many samples: has it left them in?
    func isIgnored(_ given: Double) -> Bool { samples.map { abs(given - Double($0)) < 2 } ?? true }

    /// nil when it isn't an MP3 file.
    init?(_ url: URL) {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func bytes(_ at: Int, _ count: Int) -> [UInt8] {
            guard (try? file.seek(toOffset: UInt64(at))) != nil, let d = try? file.read(upToCount: count) else { return [] }
            return [UInt8](d)
        }
        // Titles and pictures come first.
        var start = 0
        while true {
            let h = bytes(start, 10)
            guard h.count == 10, h.starts(with: Array("ID3".utf8)) else { break }
            start += 10 + h[6...9].reduce(0) { $0 << 7 | Int($1 & 127) } + (h[5] & 16 != 0 ? 10 : 0)
        }
        // The first frame is silent and carries the note.
        let b = bytes(start, 4096)
        guard b.count > 200, let i = b.firstIndex(where: { $0 != 0 }), i < b.count - 200, b[i] == 255, b[i + 1] & 0xE6 == 0xE2 else { return nil }
        let isFirst = b[i + 1] & 0x18 == 0x18, isMono = b[i + 3] & 0xC0 == 0xC0
        let tag = i + 4 + (isFirst ? (isMono ? 17 : 32) : (isMono ? 9 : 17))
        func word(_ at: Int) -> Int { b[at..<(at + 4)].reduce(0) { $0 << 8 | Int($1) } }
        guard ["Xing", "Info"].contains(String(decoding: b[tag..<(tag + 4)], as: UTF8.self)), word(tag + 4) & 1 == 1 else { return }
        let flags = word(tag + 4), more = tag + 12 + (flags & 2 != 0 ? 4 : 0) + (flags & 4 != 0 ? 100 : 0) + (flags & 8 != 0 ? 4 : 0)
        guard more + 24 <= b.count, ["LAME", "Lavc", "Lavf"].contains(String(decoding: b[more..<(more + 4)], as: UTF8.self)) else { return }
        let gaps = word(more + 20) & 0xFF_FFFF, all = word(tag + 8) * (isFirst ? 1152 : 576)
        guard gaps > 0, gaps >> 12 + gaps & 0xFFF < all else { return }
        before = gaps >> 12
        after = gaps & 0xFFF
        samples = all
    }
}

/// Reads one track from a position on, as 48 kHz stereo (or at another rate).
final class TrackReader {
    private let reader: AVAssetReader?, output: AVAssetReaderTrackOutput?
    private let packets: PacketReader?
    private let rate: Int, shift: Int
    private let converter: RateConverter
    /// Samples at the track's own rate: the first one is number `base`, decoded up to `end`.
    private var held: Stereo
    private var base: Int, end: Int
    private var next: Int
    private var gains: (channels: Int, list: [(Float, Float)])?
    /// Decoded, but not looked at yet.
    private var waiting: CMSampleBuffer?
    private var isDone = false

    /// - Parameters:
    ///   - count: how many samples (48 kHz) it is needed for, when not for all that follow.
    ///   - byPacket: not with macOS' reader where that is possible, because it has given up.
    init(_ t: SoundTracks.Track, of asset: AVAsset, from first: Int, count: Int? = nil, byPacket: Bool = false, to out: Int = 48_000) throws {
        shift = t.shift; next = first
        // Decoders need a moment before they are exact, so it starts a little early: at a 25th of a second, which is a whole
        // number of samples at every usual rate.
        let second = Double(out), from = max(0, (Double(first) / second - 0.27) * 25), to = count.map { CMTime(value: CMTimeValue((Double(first + $0) / second + 0.1) * 25) + 1, timescale: 25) }
        let range = from >= 1 || to != nil ? CMTimeRange(start: CMTime(value: CMTimeValue(from), timescale: 25), end: to ?? .positiveInfinity) : nil
        if byPacket, let p = t.packets {
            packets = try PacketReader(t.track, p, of: asset, range)
            (reader, output, rate) = (nil, nil, p.rate)
            converter = .from(rate, to: out)
            base = converter.span(first, 1).lowerBound
            end = base
            held = Stereo(rate)
            gains = (p.channels, p.channels == 1 ? [(1, 1)] : [(1, 0), (0, 1)])
            return
        }
        packets = nil
        let reader = try AVAssetReader(asset: asset)
        self.reader = reader
        let output = AVAssetReaderTrackOutput(track: t.track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        self.output = output
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CommandError("This Mac can't decode the sound.") }
        reader.add(output)
        if let range { reader.timeRange = range }
        guard reader.startReading() else { throw reader.error ?? CommandError("This Mac can't decode the sound.") }
        // The rate comes from what is decoded: files can say half of it (HE-AAC).
        waiting = output.copyNextSampleBuffer()
        let format = waiting.flatMap(CMSampleBufferGetFormatDescription).flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        rate = max(1000, Int((format?.mSampleRate ?? 48_000).rounded()))
        converter = .from(rate, to: out)
        base = converter.span(first, 1).lowerBound
        end = base
        held = Stereo(rate)
    }
    deinit { reader?.cancelReading() }

    /// Adds the next `count` samples to `out`.
    func add(_ count: Int, to out: Stereo) throws {
        let need = converter.span(next, count)
        try fill(to: need.upperBound)
        reserve(need.upperBound - base)
        converter.add(held.l - base, next, count, to: out.l)
        converter.add(held.r - base, next, count, to: out.r)
        next += count
        let keep = converter.span(next, 1).lowerBound
        held.drop(keep - base)
        base = keep
        end = max(end, base)
    }

    private func reserve(_ n: Int) {
        guard n > held.count else { return }
        let more = Stereo(n + rate)
        more.l.copy(held.l, held.count)
        more.r.copy(held.r, held.count)
        held = more
    }

    private func fill(to last: Int) throws {
        while end < last, !isDone {
            if let packets {
                guard let p = try packets.read() else { isDone = true; return }
                put(p.samples, packets.stride, p.count, at: p.at + shift)
                continue
            }
            let next = waiting ?? output?.copyNextSampleBuffer()
            waiting = nil
            guard let b = next else {
                isDone = true
                if reader?.status == .failed { throw reader?.error ?? CommandError("The sound can't be decoded.") }
                return
            }
            let n = CMSampleBufferGetNumSamples(b)
            guard n > 0, let format = CMSampleBufferGetFormatDescription(b), let a = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { continue }
            let channels = Int(a.mChannelsPerFrame)
            if gains?.channels != channels { gains = (channels, Downmix.gains(format, channels: channels)) }
            var list = AudioBufferList(), block: CMBlockBuffer?
            let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(b, bufferListSizeNeededOut: nil, bufferListOut: &list, bufferListSize: MemoryLayout<AudioBufferList>.size,
                                                                                 blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block)
            guard status == noErr, let data = list.mBuffers.mData, Int(list.mBuffers.mDataByteSize) >= n * channels * 4 else { throw CommandError("The sound can't be decoded.") }
            withExtendedLifetime(block) { put(data.assumingMemoryBound(to: Float.self), channels, n, at: Int((CMSampleBufferGetPresentationTimeStamp(b).seconds * Double(rate)).rounded()) + shift) }
        }
    }

    /// Takes over `n` decoded samples with so many values each.
    private func put(_ x: UnsafePointer<Float>, _ stride: Int, _ n: Int, at: Int) {
        // Times in the file can be coarse: what nearly follows the last piece does follow it.
        let at = end > base && abs(at - end) <= rate / 1000 ? end : at
        guard at + n > base else { return }
        let skip = max(0, base - at), from = at + skip - base, count = n - skip, x = x + skip * stride
        reserve(from + count)
        for (c, g) in (gains?.list ?? []).enumerated() {
            if g.0 != 0 { var k = g.0; vDSP_vsma(x + c, stride, &k, held.l + from, 1, held.l + from, 1, vDSP_Length(count)) }
            if g.1 != 0 { var k = g.1; vDSP_vsma(x + c, stride, &k, held.r + from, 1, held.r + from, 1, vDSP_Length(count)) }
        }
        end = max(end, at + n)
    }
}

/// Runs async work from a thread that may wait.
private func waitFor<T>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
    let box = Box<T>(), done = DispatchSemaphore(value: 0)
    Task.detached(priority: .userInitiated) {
        do { box.result = .success(try await work()) } catch { box.result = .failure(error) }
        done.signal()
    }
    done.wait()
    guard let r = box.result else { throw CommandError("Nothing came back.") }
    return try r.get()
}

private final class Box<T>: @unchecked Sendable { var result: Result<T, Error>? }
