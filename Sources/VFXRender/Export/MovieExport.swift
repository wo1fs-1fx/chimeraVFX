import AVFoundation
@preconcurrency import CoreVideo
import Foundation
@preconcurrency import Metal
import VFXCore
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
    func draw(_ n: Int, _ use: (MTLTexture, MTLCommandBuffer) throws -> Void, done: @escaping @Sendable (Error?) -> Void) throws {
        try autoreleasepool {
            // Files that show within the next second are opened now, not when it is their turn.
            (engine.media as? MediaPool)?.prepare(project, comp: plan.comp.id, at: plan.time(n), ahead: 1)
            let o = try engine.render(project, comp: plan.comp.id, at: plan.time(n), scale: plan.scale, into: canvas, transparent: plan.transparent, wait: false)
            problems.merge(o.problems) { first, _ in first }
            // The same queue runs everything in order, so the canvas can be used again right away.
            guard let c = engine.queue.makeCommandBuffer() else { throw CommandError("The graphics processor is not available.") }
            try use(o.texture, c)
            c.addCompletedHandler { done(o.error ?? $0.error) }
            c.commit()
        }
    }
}

/// Movies and sound files.
enum MovieExport {
    static func run(_ frames: FrameMaker, to url: URL, _ type: AVFileType, sound: SoundMixing, title: String, _ tick: (Double) throws -> Void) throws {
        let plan = frames.plan, project = frames.project
        let writer = try MovieWriter(url, type, plan, title: title) { start, count in
            sound.mix(project, comp: plan.comp.id, from: plan.start + Double(start) / Mixer.rate, count: count)
        }
        do {
            if plan.frames > 0 {
                let converter = try FrameConverter(layout(plan), plan, frames.engine)
                var n = 0, lost = (n: -1, times: 0)
                while true {
                    let far = Double(n) / Double(plan.frames) * 0.97
                    try tick(far)
                    // Another program can stop the GPU for a moment. The export goes back to there: what was drawn since may show parts of
                    // the frame that was lost.
                    if let l = try writer.lost(n == plan.frames, { try tick(far) }) {
                        lost = (l.n, l.n == lost.n ? lost.times + 1 : 1)
                        guard lost.times < 3 else { throw CommandError("The graphics processor gave up on frame \(l.n + 1): \(l.why.localizedDescription)") }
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

    static func videoSettings(_ p: ExportPlan) -> [String: Any] {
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
                // worse than the rest (41 dB instead of 61, plain colors off by 3). The file gets no larger.
                AVVideoExpectedSourceFrameRateKey: max(1, (p.rate.value / 4).rounded()),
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
    private var away = 0, failed: (n: Int, why: Error)?
    /// There is more to come of the picture, of the sound.
    private var shows = false, sounds = false

    init(_ url: URL, _ type: AVFileType, _ plan: ExportPlan, title: String, mix: @escaping (Int, Int) -> [Float]) throws {
        self.plan = plan
        self.mix = mix
        most = min(16, max(6, 400_000_000 / max(1, plan.width * plan.height * MovieExport.layout(plan).bits / 8)))
        writer = try AVAssetWriter(outputURL: url, fileType: type)
        // Fine enough for whole frames and whole samples alike.
        let scale = MovieWriter.common(plan.rate.num, Int(Mixer.rate))
        if type != .wav { writer.movieTimeScale = CMTimeScale(scale <= 1_000_000 ? scale : 90_000) }
        if !title.isEmpty, type != .wav {
            let m = AVMutableMetadataItem()
            m.identifier = .commonIdentifierTitle
            m.value = title as NSString
            writer.metadata = [m]
        }
        var tags: [CFString: Any] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
        if plan.frames > 0 {
            let settings = MovieExport.videoSettings(plan), format = MovieExport.layout(plan).pixelFormat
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
        guard writer.startWriting() else { throw writer.error ?? CommandError("The file couldn't be started.") }
        writer.startSession(atSourceTime: .zero)
        feed()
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
            if waits % 2000 == 0 { most += 2 }
        }
    }

    /// Why there is no picture to draw into. What went wrong first counts: the writer is closed after it.
    private var trouble: Error {
        do { try gate.check() } catch { return error }
        return writer.error ?? CommandError("The export ran out of video memory.")
    }

    /// Hands over a finished frame, or what went wrong with it.
    func put(_ s: Shot, _ error: Error?) {
        gate.change {
            away -= 1
            if let error { if s.n < failed?.n ?? .max { failed = (s.n, error) } } else { ready[s.n] = s }
        }
    }

    /// The first frame the GPU gave up on, if it did. From there on all have to be made again.
    /// - Parameter all: waits until every frame is back.
    func lost(_ all: Bool, _ tick: () throws -> Void) throws -> (n: Int, why: Error)? {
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
        if writer.status == .failed { throw writer.error ?? CommandError("The encoder gave up.") }
        try tick()
    }

    // MARK: The writing side

    private func feed() {
        shows = video != nil; sounds = audio != nil
        busy = (shows ? 1 : 0) + (sounds ? 1 : 0)
        if let i = video, let a = adaptor {
            i.requestMediaDataWhenReady(on: videoQueue) { [self] in
                while i.isReadyForMoreMediaData {
                    guard let s = next() else { return close(i, \.shows) }
                    let at = CMTime(value: Int64(s.n * plan.rate.den * plan.ticks), timescale: CMTimeScale(plan.rate.num * plan.ticks))
                    if !a.append(s.buffer, withPresentationTime: at) { gate.fail(writer.error ?? CommandError("The encoder gave up.")) }
                }
            }
        }
        if let i = audio {
            let format = MovieWriter.format, total = plan.samples
            var at = 0
            i.requestMediaDataWhenReady(on: audioQueue) { [self] in
                while i.isReadyForMoreMediaData {
                    let count = min(MovieWriter.block, total - at)
                    guard count > 0, !gate.hasFailed else { return close(i, \.sounds) }
                    inStep { !shows || Double(at) / Mixer.rate <= Double(taken) / plan.rate.value + MovieWriter.lead }
                    guard let format, let s = MovieWriter.sound(tidy(mix(at, count), at, count), at: at, format), i.append(s) else {
                        gate.fail(writer.error ?? CommandError("The sound couldn't be encoded."))
                        continue
                    }
                    at += count
                    gate.change { mixed = at }
                }
            }
        }
    }

    /// The next frame in order, once it is there; nil after the last one or when the export stops.
    private func next() -> Shot? {
        guard taken < plan.frames else { return nil }
        inStep { !sounds || Double(taken) / plan.rate.value <= Double(mixed) / Mixer.rate + MovieWriter.lead }
        return try? gate.wait({}) {
            guard let s = ready.removeValue(forKey: taken) else { return nil }
            taken += 1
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
        while done.wait(timeout: .now() + 0.1) == .timedOut { try tick() }
        guard writer.status == .completed else { throw writer.error ?? CommandError("The file couldn't be finished.") }
    }

    /// Stops and lets go of everything. Safe after an error.
    func cancel() {
        gate.fail(Exporter.stopped)
        // Not while something is being added: the writer doesn't take that well.
        videoQueue.sync { audioQueue.sync { if writer.status == .writing { writer.cancelWriting() } } }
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
