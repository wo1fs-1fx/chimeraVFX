import AVFoundation
@preconcurrency import CoreVideo
import Foundation
@preconcurrency import Metal
import EditCore
import VideoToolbox

/// Draws the frames of an export one after the other, without waiting for the GPU.
class FrameMaker {
    let project: Project
    let plan: ExportPlan
    let engine: RenderEngine
    private(set) var problems: [ID: String] = [:]
    private lazy var canvas = RenderEngine.target(engine.gpu.device, max(1, Int((Double(plan.comp.width) * plan.scale).rounded())), max(1, Int((Double(plan.comp.height) * plan.scale).rounded())), .rgba16Float)

    init(_ project: Project, _ plan: ExportPlan, _ engine: RenderEngine) { self.project = project; self.plan = plan; self.engine = engine }

    /// Draws a frame. `use` adds what happens to it on the GPU; `done` is called from another thread when that is finished.
    func draw(_ n: Int, _ use: (MTLTexture, MTLCommandBuffer) throws -> Void, done: @escaping @Sendable (LostFrame?) -> Void) throws {
        try autoreleasepool {
            // Files that show within the next second are opened now, not when it is their turn.
            let media = engine.media as? MediaPool
            media?.next(after: Int(plan.rate.value) + 8)
            media?.prepare(project, comp: plan.comp.id, at: plan.time(n), ahead: 1, isFirst: n == 0)
            let o = try engine.render(project, comp: plan.comp.id, at: plan.time(n), scale: plan.scale, into: canvas, transparent: plan.transparent, wait: false)
            problems.merge(o.problems) { first, _ in first }
            // The same queue runs everything in order, so the canvas can be used again right away.
            guard let c = engine.queue.makeCommandBuffer() else { throw CommandError("The graphics processor is not available.") }
            try use(o.texture, c)
            c.addCompletedHandler { done(LostFrame(o.sent + [$0], "frame \(n + 1)")) }
            c.commit()
        }
    }
}

/// The Mac's encoder broke off or doesn't answer any more, for reasons of its own: other programs use it, too, and it starts anew when it fails.
struct EncoderTrouble: Error {
    let why: Error
    init(_ why: Error?) { self.why = why ?? CommandError("The encoder gave up.") }

    /// Does `work` again when the encoder broke off in it: once more in the same way after a moment, then without the video hardware.
    /// - Parameter broken: how often it did so far.
    static func again<R>(_ broken: inout Int, _ rest: () throws -> Void, _ work: (_ safe: Bool) throws -> R) throws -> R {
        while true {
            do { return try work(broken > 1) } catch let e as EncoderTrouble {
                broken += 1
                // A full disk stays full.
                guard broken < 3, ExportTarget.known(e.why, nil) == nil else { throw e.why }
                try rest()
            }
        }
    }
}

/// Movies and sound files.
enum MovieExport {
    /// - Parameter safe: without the video hardware, which is slower but never breaks down.
    /// - Parameter deaf: never hears from macOS that there is room for more. (For a test.)
    static func run(_ frames: FrameMaker, to url: URL, _ type: AVFileType, sound: SoundMixing, safe: Bool = false, deaf: Bool = false, _ tick: (Double) throws -> Void) throws {
        let plan = frames.plan, project = frames.project
        let writer = try MovieWriter(url, type, plan, safe: safe, deaf: deaf) { start, count in
            sound.mix(project, comp: plan.comp.id, from: plan.start + Double(start) / Mixer.rate, count: count)
        }
        do {
            if plan.frames > 0 {
                let converter = try FrameConverter(layout(plan), plan, frames.engine)
                var n = 0, lost = -1, patience = LostFrame.Patience()
                while true {
                    let far = Double(n) / Double(plan.frames) * 0.97
                    try tick(far)
                    // Another program can stop the GPU for a moment. The export goes back to there: what was drawn since may show parts of
                    // the frame that was lost.
                    if let l = try writer.lost(n == plan.frames, { try tick(far) }) {
                        if l.n != lost { lost = l.n; patience = LostFrame.Patience() }
                        try patience.wait(l.why)
                        frames.engine.forget()
                        n = l.n
                    }
                    guard n < plan.frames else { break }
                    let shot = try writer.shot(n) { try tick(far) }
                    try frames.draw(n, { try converter.convert($0, into: shot.buffer, $1) }) { writer.put(shot, $0) }
                    n += 1
                }
            }
            try writer.finish { try tick(plan.frames > 0 ? 0.98 : writer.heard) }
            // Files for sharing start to play while they load. Those for editing are large, and nobody streams them.
            if [.h264, .hevc, .m4a].contains(plan.format) { try FastStart.run(url) { try tick(0.98) } }
        } catch {
            writer.cancel()
            throw error
        }
    }

    static func layout(_ p: ExportPlan) -> FrameConverter.Layout {
        switch p.format {
        case .prores422: return .yuv422
        case .prores4444: return .ayuv
        case .hevc where p.quality == .best: return .yuv420ten
        default: return .yuv420
        }
    }

    static func soundRate(_ q: ExportSettings.Quality) -> Int { q.pick(128_000, 192_000, ExportPlan.soundRate, 320_000) }

    static func videoSettings(_ p: ExportPlan, safe: Bool = false) -> [String: Any] {
        var s: [String: Any] = [
            AVVideoWidthKey: p.width, AVVideoHeightKey: p.height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ]
        switch p.format {
        case .prores4444: s[AVVideoCodecKey] = AVVideoCodecType.proRes4444
        case .prores422: s[AVVideoCodecKey] = p.quality.pick(AVVideoCodecType.proRes422Proxy, .proRes422LT, .proRes422, .proRes422HQ)
        default:
            let hevc = p.format == .hevc
            s[AVVideoCodecKey] = hevc ? AVVideoCodecType.hevc : .h264
            var c: [String: Any] = [
                AVVideoAverageBitRateKey: p.bitRate,
                // Only a hint. With a quarter of the real rate the encoder spends more on the first frame, which it otherwise makes
                // worse than the rest (41 dB instead of 61, plain colors off by 3). The file gets no larger, or hardly: where each
                // byte counts it is told the truth.
                AVVideoExpectedSourceFrameRateKey: max(1, (p.rate.value / (p.room == nil ? 4 : 1)).rounded()),
                AVVideoMaxKeyFrameIntervalKey: max(1, Int((2 * p.rate.value).rounded())),
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                // The best picture for the size, however long it takes. (See `expectsMediaDataInRealTime`.)
                kVTCompressionPropertyKey_RealTime as String: false,
            ]
            // An average alone is only an aim: grain and noise take a third more. (With the average itself as the limit for each second the
            // encoder is so careful that a third of the room stays empty.)
            if p.room != nil { c[kVTCompressionPropertyKey_DataRateLimits as String] = [Double(p.bitRate) / 8 * 1.4, 1] }
            if hevc {
                c[AVVideoProfileLevelKey] = (p.quality == .best ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String
            } else {
                c[AVVideoProfileLevelKey] = level(p)
                c[AVVideoH264EntropyModeKey] = AVVideoH264EntropyModeCABAC
            }
            s[AVVideoCompressionPropertiesKey] = c
        }
        if safe { s[AVVideoEncoderSpecificationKey] = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false] }
        return s
    }

    /// What the file asks of a player, as H.264 defines it: at most this many blocks in a frame, blocks and bits in a second. (With the hint
    /// above the encoder would say 4.0 for 60 frames a second, and players that believe it might give up.)
    private static func level(_ p: ExportPlan) -> String {
        let frame = (p.width + 15) / 16 * ((p.height + 15) / 16), second = Double(frame) * p.rate.value
        let all: [(CFString, frame: Int, second: Double, bits: Int)] = [
            (kVTProfileLevel_H264_High_3_0, 1620, 40_500, 12_500_000), (kVTProfileLevel_H264_High_3_1, 3600, 108_000, 17_500_000), (kVTProfileLevel_H264_High_3_2, 5120, 216_000, 25_000_000),
            (kVTProfileLevel_H264_High_4_0, 8192, 245_760, 25_000_000), (kVTProfileLevel_H264_High_4_1, 8192, 245_760, 62_500_000), (kVTProfileLevel_H264_High_4_2, 8704, 522_240, 62_500_000),
            (kVTProfileLevel_H264_High_5_0, 22_080, 589_824, 168_750_000), (kVTProfileLevel_H264_High_5_1, 36_864, 983_040, 300_000_000), (kVTProfileLevel_H264_High_5_2, 36_864, 2_073_600, 300_000_000),
        ]
        return (all.first { frame <= $0.frame && second <= $0.second && p.bitRate <= $0.bits }?.0 ?? kVTProfileLevel_H264_High_AutoLevel) as String
    }

    static func soundSettings(_ p: ExportPlan) -> [String: Any] {
        var stereo = AudioChannelLayout()
        stereo.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        var s: [String: Any] = [AVSampleRateKey: Mixer.rate, AVNumberOfChannelsKey: 2, AVChannelLayoutKey: Data(bytes: &stereo, count: MemoryLayout<AudioChannelLayout>.size)]
        switch p.format {
        case .prores422, .prores4444, .wav:
            s[AVFormatIDKey] = kAudioFormatLinearPCM
            s[AVLinearPCMBitDepthKey] = 24
            s[AVLinearPCMIsFloatKey] = false
            s[AVLinearPCMIsBigEndianKey] = false
            s[AVLinearPCMIsNonInterleaved] = false
        default:
            s[AVFormatIDKey] = kAudioFormatMPEG4AAC
            s[AVEncoderBitRateKey] = p.format == .m4a ? soundRate(p.quality) : p.soundRate
        }
        return s
    }
}

/// Feeds AVAssetWriter from two sides: pictures in order as the GPU finishes them, and sound as it is mixed.
final class MovieWriter: @unchecked Sendable {
    /// A frame on its way from the GPU to the encoder.
    struct Shot: @unchecked Sendable { let n: Int; let buffer: CVPixelBuffer }

    /// Pictures there are at a time: on the GPU, waiting, or inside the encoder, which takes as many as it can get and would fill the memory with them.
    private var most: Int
    /// Not more of them either way, for an encoder that never lets go.
    private static let limit = 64
    /// Samples mixed at a time.
    private static let block = 12_000
    /// Picture and sound go into the file side by side, neither more than so many seconds ahead of the other: a player reads both at once.
    private static let lead = 0.5

    private let writer: AVAssetWriter
    private var video: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audio: AVAssetWriterInput?
    private let plan: ExportPlan
    private let mix: (Int, Int) -> [Float]
    private let tags: [CFString: Any]
    private let videoQueue = DispatchQueue(label: "export.video", qos: .userInitiated), audioQueue = DispatchQueue(label: "export.sound", qos: .userInitiated)

    // Shared between the threads, behind the gate.
    private let gate = Gate()
    private var ready: [Int: Shot] = [:]
    private var taken = 0, mixed = 0, busy = 0
    /// Frames on the GPU, and the first one it gave up on.
    private var away = 0, failed: (n: Int, why: LostFrame)?
    /// There is more to come of the picture, of the sound.
    private var shows = false, sounds = false
    /// Counts what happens, and sound is being mixed right now.
    private var moves = 0, mixing = false
    /// The count when somebody who waits looked last, and how many looks ago it was another. (Only for the thread that draws.)
    private var seen = -1, still = 0

    init(_ url: URL, _ type: AVFileType, _ plan: ExportPlan, safe: Bool = false, deaf: Bool = false, mix: @escaping (Int, Int) -> [Float]) throws {
        self.plan = plan
        self.mix = mix
        most = min(16, max(8, 100_000_000 / max(1, plan.width * plan.height * MovieExport.layout(plan).bits / 8)))
        writer = try AVAssetWriter(outputURL: url, fileType: type)
        // Fine enough for whole frames and whole samples alike.
        let scale = MovieWriter.common(plan.rate.num, Int(Mixer.rate))
        if type != .wav { writer.movieTimeScale = CMTimeScale(scale <= 1_000_000 ? scale : 90_000) }
        var tags: [CFString: Any] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
        if plan.frames > 0 {
            var settings = MovieExport.videoSettings(plan, safe: safe)
            let format = MovieExport.layout(plan).pixelFormat
            if safe, !writer.canApply(outputSettings: settings, forMediaType: .video) { settings = MovieExport.videoSettings(plan) }
            guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw CommandError("This Mac can't write \(plan.format.rawValue) at \(plan.width) × \(plan.height). Try another format or a smaller size.") }
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            // Said for its other effect: the writer then takes what comes, instead of a little at a time with a rest after each. The encoder
            // is up to four times as fast (230 pictures a second instead of 60), and what it makes of them is the same. But it writes them
            // down as they come, too: `inStep` sees to it that picture and sound come together.
            i.expectsMediaDataInRealTime = true
            i.mediaTimeScale = CMTimeScale(plan.rate.num * plan.ticks)
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: plan.width, kCVPixelBufferHeightKey as String: plan.height,
                kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ])
            writer.add(i)
            video = i
            if plan.format == .prores4444 { tags[kCVImageBufferAlphaChannelModeKey] = kCVImageBufferAlphaChannelMode_StraightAlpha }
            if format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange {
                tags[kCVImageBufferChromaLocationTopFieldKey] = kCVImageBufferChromaLocation_Left
                tags[kCVImageBufferChromaLocationBottomFieldKey] = kCVImageBufferChromaLocation_Left
            }
        }
        self.tags = tags
        if plan.audio {
            let settings = MovieExport.soundSettings(plan)
            guard writer.canApply(outputSettings: settings, forMediaType: .audio) else { throw CommandError("This Mac can't write \(plan.format.rawValue) sound.") }
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            i.expectsMediaDataInRealTime = plan.frames > 0
            writer.add(i)
            audio = i
        }
        guard writer.startWriting() else { throw EncoderTrouble(writer.error ?? CommandError("The file couldn't be started.")) }
        writer.startSession(atSourceTime: .zero)
        feed(deaf)
    }

    private static func common(_ a: Int, _ b: Int) -> Int {
        var x = a, y = b
        while y != 0 { (x, y) = (y, x % y) }
        return a / x * b
    }

    // MARK: The drawing side

    /// An empty picture for a frame, as soon as one is free. `tick` is called while waiting and can throw to stop.
    func shot(_ n: Int, _ tick: () throws -> Void) throws -> Shot {
        var b: CVPixelBuffer?, waits = 0
        while true {
            guard let pool = adaptor?.pixelBufferPool else { throw trouble }
            let r = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, [kCVPixelBufferPoolAllocationThresholdKey: most] as CFDictionary, &b)
            if r == kCVReturnSuccess, let b {
                CVBufferSetAttachments(b, tags as CFDictionary, .shouldPropagate)
                gate.change { away += 1 }
                return Shot(n: n, buffer: b)
            }
            guard r == kCVReturnWouldExceedAllocationThreshold else { throw trouble }
            usleep(1000)
            waits += 1
            if waits % 100 == 0 { try check(tick) }
            // An encoder that wants to see more frames before it lets go of the first gets them.
            if waits % 2000 == 0, most < MovieWriter.limit, gate.look({ away == 0 && ready.isEmpty }) { most += 2 }
        }
    }

    /// Why there is no picture to draw into. What went wrong first counts: the writer is closed after it.
    private var trouble: Error {
        do { try gate.check() } catch { return error }
        return writer.error.map { EncoderTrouble($0) } ?? CommandError("The export ran out of video memory.")
    }

    /// Hands over a finished frame, or what went wrong with it.
    func put(_ s: Shot, _ error: LostFrame?) {
        gate.change {
            away -= 1; moves += 1
            if let error { if s.n < failed?.n ?? .max { failed = (s.n, error) } } else { ready[s.n] = s }
        }
    }

    /// The first frame the GPU gave up on, if it did. From there on all have to be made again.
    /// - Parameter all: waits until every frame is back.
    func lost(_ all: Bool, _ tick: () throws -> Void) throws -> (n: Int, why: LostFrame)? {
        guard all || gate.look({ failed != nil }) else { return nil }
        try gate.wait({ try check(tick) }) { away == 0 ? () : nil }
        return gate.change {
            defer { failed = nil }
            if let f = failed { ready = ready.filter { $0.key < f.n } }
            return failed
        }
    }

    private func check(_ tick: () throws -> Void) throws {
        try gate.check()
        if writer.status == .failed { throw EncoderTrouble(writer.error) }
        try tick()
        let (now, waits) = gate.look { (moves, away == 0 && !mixing) }
        guard waits, now == seen else { seen = now; still = 0; return }
        still += 1
        // macOS says when there is room for more. Once in a great while that call gets lost, so after a second it is asked, too.
        if still % 10 == 0 { videoQueue.async { [self] in show() }; audioQueue.async { [self] in play() } }
        // (Three minutes in which nobody but the encoder had anything to do. Time asleep doesn't count.)
        if still > 1800 { throw EncoderTrouble(CommandError("The encoder doesn't answer any more.")) }
    }

    // MARK: The writing side

    private func feed(_ deaf: Bool) {
        shows = video != nil; sounds = audio != nil
        busy = (shows ? 1 : 0) + (sounds ? 1 : 0)
        guard !deaf else { return }
        video?.requestMediaDataWhenReady(on: videoQueue) { [self] in show() }
        audio?.requestMediaDataWhenReady(on: audioQueue) { [self] in play() }
    }

    /// Gives the encoder pictures for as long as it takes them. On `videoQueue`.
    private func show() {
        guard let i = video, let a = adaptor else { return }
        while gate.look({ shows }), i.isReadyForMoreMediaData {
            guard let s = next() else { return close(i, \.shows) }
            let at = CMTime(value: Int64(s.n * plan.rate.den * plan.ticks), timescale: CMTimeScale(plan.rate.num * plan.ticks))
            if !a.append(s.buffer, withPresentationTime: at) { gate.fail(EncoderTrouble(writer.error)) }
        }
    }

    /// Gives it sound for as long as it takes some. On `audioQueue`.
    private func play() {
        guard let i = audio else { return }
        while gate.look({ sounds }), i.isReadyForMoreMediaData {
            let at = mixed, count = min(MovieWriter.block, plan.samples - at)
            guard count > 0, !gate.hasFailed else { return close(i, \.sounds) }
            inStep { !shows || Double(at) / Mixer.rate <= Double(taken) / plan.rate.value + MovieWriter.lead }
            gate.change { mixing = true }
            let x = tidy(mix(at, count), at, count)
            gate.change { mixing = false; moves += 1 }
            guard let format = MovieWriter.format, let s = MovieWriter.sound(x, at: at, format), i.append(s) else {
                gate.fail(EncoderTrouble(writer.error ?? CommandError("The sound couldn't be encoded.")))
                continue
            }
            gate.change { mixed = at + count }
        }
    }

    /// The next frame in order, once it is there; nil after the last one or when the export stops.
    private func next() -> Shot? {
        guard taken < plan.frames else { return nil }
        inStep { !sounds || Double(taken) / plan.rate.value <= Double(mixed) / Mixer.rate + MovieWriter.lead }
        return try? gate.wait({}) {
            guard let s = ready.removeValue(forKey: taken) else { return nil }
            taken += 1; moves += 1
            return s
        }
    }

    /// Lets the other side catch up. Not for ever: it may be the writer that keeps it waiting, to see more of this one first.
    private func inStep(_ near: () -> Bool) {
        var left = 20
        try? gate.wait({ left -= 1 }) { near() || left <= 0 ? () : nil }
    }

    private func close(_ i: AVAssetWriterInput, _ side: ReferenceWritableKeyPath<MovieWriter, Bool>) {
        if writer.status == .writing { i.markAsFinished() }
        gate.change { busy -= 1; self[keyPath: side] = false }
    }

    /// How much of the sound is done, 0…1.
    var heard: Double { gate.look { Double(mixed) / Double(max(1, plan.samples)) } }

    // MARK: The end

    /// Waits for the last frames and closes the file.
    func finish(_ tick: () throws -> Void) throws {
        try gate.wait({ try check(tick) }) { busy == 0 ? () : nil }
        writer.endSession(atSourceTime: plan.frames > 0 ? CMTime(value: Int64(plan.frames * plan.rate.den), timescale: CMTimeScale(plan.rate.num)) : CMTime(value: Int64(plan.samples), timescale: CMTimeScale(Mixer.rate)))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        // (Should this call get lost, too: it is over when it says so. A writer that never says anything has two minutes, and more for a large file.
        // Time asleep doesn't count.)
        var over = 0
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        let size = (try? FileManager.default.attributesOfItem(atPath: writer.outputURL.path)[.size] as? Double) ?? 0, late = now() + 120 + size / 50e6
        while over < 30, done.wait(timeout: .now() + 0.1) == .timedOut {
            try tick()
            if writer.status != .writing { over += 1 } else if now() > late { throw EncoderTrouble(CommandError("The file couldn't be finished: the encoder doesn't answer any more.")) }
        }
        guard writer.status == .completed else { throw EncoderTrouble(writer.error ?? CommandError("The file couldn't be finished.")) }
    }

    /// Stops and lets go of everything. Safe after an error.
    func cancel() {
        gate.fail(Exporter.stopped)
        let done = DispatchSemaphore(value: 0)
        // Not while something is being added: the writer doesn't take that well. And one that hangs is left alone after a while.
        Thread.detachNewThread { [self] in
            videoQueue.sync { audioQueue.sync { if writer.status == .writing { writer.cancelWriting() } } }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 10)
    }

    // MARK: Sound

    private static let format: CMAudioFormatDescription? = {
        var d = AudioStreamBasicDescription(mSampleRate: Mixer.rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
                                            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var layout = AudioChannelLayout(), f: CMAudioFormatDescription?
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: &layout, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
        return f
    }()

    /// As many samples as were asked for, none of them out of range. A part of a video can begin and end in the middle of a sound: it gets
    /// the few milliseconds there that keep a cut from clicking.
    private func tidy(_ x: [Float], _ at: Int, _ count: Int) -> [Float] {
        var y = x.prefix(count * 2).map { $0.isFinite ? min(max($0, -1), 1) : 0 }
        if y.count < count * 2 { y += [Float](repeating: 0, count: count * 2 - y.count) }
        let edge = SoundPlan.edge, left = plan.samples - at
        func fade(_ part: Range<Int>, _ gain: (Int) -> Int) { for i in part { let g = Float(gain(i)) / Float(edge); y[i * 2] *= g; y[i * 2 + 1] *= g } }
        if plan.start > 0, at < edge { fade(0..<min(count, edge - at)) { at + $0 } }
        if left - count < edge { fade(max(0, left - edge)..<count) { left - 1 - $0 } }
        return y
    }

    private static func sound(_ x: [Float], at start: Int, _ format: CMAudioFormatDescription) -> CMSampleBuffer? {
        let bytes = x.count * 4
        var block: CMBlockBuffer?, out: CMSampleBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block, x.withUnsafeBytes({ $0.baseAddress.map { CMBlockBufferReplaceDataBytes(with: $0, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) } }) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: x.count / 2, presentationTimeStamp: CMTime(value: Int64(start), timescale: CMTimeScale(Mixer.rate)),
                                                                   packetDescriptions: nil, sampleBufferOut: &out) == noErr else { return nil }
        return out
    }
}
