import Accelerate
import AVFoundation
import EditCore
import Foundation
import os
import VideoToolbox

/// Opens media files for analysis, front to back and as fast as they can be read. Apart from the player's decoders, so it doesn't disturb them.
enum MediaReading {
    static func open(_ item: MediaItem, project: ID) throws -> AVAsset {
        guard let u = Places.file(item, project: project) else {
            throw CommandError("The file of “\(item.name)” is missing: \(item.path). Relink it, or put it back where it was.")
        }
        FileMark.wake(u)
        return .opened(u)
    }

    static func tracks(_ a: AVAsset, _ type: AVMediaType) -> [AVAssetTrack] { ((a.now("tracks") ?? []) as [AVAssetTrack]).filter { $0.mediaType == type } }

    /// How long the picture lasts, in seconds: as the project knows it, else from the times of the frames.
    static func length(_ item: MediaItem, project: ID) throws -> Double {
        if item.duration > 0 { return item.duration }
        let a = try open(item, project: project)
        guard let t = tracks(a, .video).first else { return 0 }
        let r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: t, outputSettings: nil)
        guard r.canAdd(o) else { return 0 }
        r.add(o)
        guard r.startReading() else { throw broken(item, r) }
        var end = 0.0
        while let s = o.copyNextSampleBuffer() {
            let at = CMSampleBufferGetPresentationTimeStamp(s).seconds, d = CMSampleBufferGetDuration(s).seconds
            if at.isFinite { end = max(end, at + (d.isFinite ? d : 0)) }
        }
        return end
    }

    /// Makes single frames, upright and no larger than this.
    struct Stills {
        private let item: MediaItem, project: ID, size: Int, maker: AVAssetImageGenerator, viewer = MediaReading.viewer()

        init(_ a: AVAsset, _ item: MediaItem, project: ID, size: Int) {
            self.item = item; self.project = project; self.size = size
            maker = AVAssetImageGenerator(asset: a)
            maker.appliesPreferredTrackTransform = true
            maker.maximumSize = CGSize(width: size, height: size)
            maker.requestedTimeToleranceBefore = .zero
            maker.requestedTimeToleranceAfter = .zero
        }

        func at(_ t: Double) -> CGImage? {
            if let c = make(t) { return c }
            Thread.sleep(forTimeInterval: 0.15)
            return make(t) ?? film(item, project)?.frame(at: max(0, t), viewer: viewer, patience: 20, single: true)?.image(item, height: item.width > item.height ? size * item.height / item.width : size)
        }

        /// (Asked for like this, it can be left behind when it never answers.)
        private func make(_ t: Double) -> CGImage? {
            guard !isStuck else { return nil }
            let done = DispatchSemaphore(value: 0), got = OSAllocatedUnfairLock<CGImage?>(uncheckedState: nil)
            maker.generateCGImagesAsynchronously(forTimes: [NSValue(time: CMTime(seconds: max(0, t), preferredTimescale: 90_000))]) { _, image, _, _, _ in
                if let stalls, stalls(maker.asset, false) { return }
                got.withLockUnchecked { $0 = image }
                done.signal()
            }
            while done.wait(timeout: .now() + silence) == .timedOut {
                if let t = tracks(maker.asset, .video).first, answers(maker.asset, t) { continue }
                maker.cancelAllCGImageGeneration()
                isStuck = true
                return nil
            }
            return got.withLockUnchecked { $0 }
        }
    }

    // MARK: When nothing comes

    /// For checks: whether macOS gives nothing of a film any more, asked for it or on trial.
    nonisolated(unsafe) static var stalls: (@Sendable (_ film: AVAsset, _ isTrial: Bool) -> Bool)?
    /// Seconds without a picture after which it is asked whether any come at all, and how long that may take.
    nonisolated(unsafe) static var silence = 10.0, trial = 5.0

    /// While other programs hold nearly all memory, a large language model for example, macOS' own readers can wait for the video hardware without end.
    /// The player's decoders know that, and what one finds out counts for all: for a while everybody does without the hardware.
    static var isStuck: Bool {
        get { let s = FrameStore.shared; return s.lock.withLock { CACurrentMediaTime() < s.hardwareRests } }
        set { let s = FrameStore.shared, now = CACurrentMediaTime(); s.lock.withLock { (s.hardwareRests, s.nextTrial) = newValue ? (now + 60, now + 5) : (0, 0) } }
    }

    struct Stuck: LocalizedError {
        var errorDescription: String? { "macOS gives no pictures at the moment. That happens while another program, like a large language model, holds nearly all of the Mac's memory. Close it or wait until it is done, then try again" }
    }

    /// Whether pictures come at all. One deep in a long group takes its time, but the first of a film is there at once.
    private static func answers(_ a: AVAsset, _ t: AVAssetTrack) -> Bool {
        guard let r = try? AVAssetReader(asset: a), case let o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]), r.canAdd(o) else { return false }
        r.add(o)
        let p = Pump(r, o, isTrial: true)
        defer { p.stop() }
        if case .nothing = p.next(trial) { return false }
        return true
    }

    /// Lets a reader work on a thread of its own, so that nobody has to wait for one that is stuck. That thread is left behind and ends when macOS answers.
    private final class Pump: @unchecked Sendable {
        enum Next { case picture(CMSampleBuffer), over, nothing }
        private let gate = NSCondition(), reader: AVAssetReader, output: AVAssetReaderTrackOutput, isTrial: Bool
        private var ready: [CMSampleBuffer] = [], isOver = false, isLeft = false
        /// What the reader said at its end.
        private(set) var hasFailed = false, error: Error?

        init(_ r: AVAssetReader, _ o: AVAssetReaderTrackOutput, isTrial: Bool = false) {
            reader = r; output = o; self.isTrial = isTrial
            let t = Thread { [self] in work() }
            t.qualityOfService = switch qos_class_self() { case QOS_CLASS_BACKGROUND: .background; case QOS_CLASS_UTILITY: .utility; default: .userInitiated }
            t.name = "chimeraedit.read"
            t.start()
        }

        private func work() {
            var goes = reader.startReading()
            while true {
                while let stalls = MediaReading.stalls, stalls(reader.asset, isTrial), !gate.withLock({ isLeft }) { usleep(5000) }
                let s = goes ? autoreleasepool { output.copyNextSampleBuffer() } : nil
                gate.lock()
                if let s { ready.append(s) } else {
                    (isOver, hasFailed, error, goes) = (true, reader.status == .failed, reader.error, false)
                }
                gate.broadcast()
                // A few ahead are enough.
                while ready.count > 2, !isLeft { gate.wait() }
                let ends = isOver || isLeft
                gate.unlock()
                if ends { break }
            }
            // (Not while it is copying: a reader doesn't take that.)
            reader.cancelReading()
        }

        /// The next picture. `nothing`: none has come for so many seconds; it can be asked again.
        func next(_ seconds: Double) -> Next {
            gate.lock(); defer { gate.unlock() }
            let end = Date(timeIntervalSinceNow: seconds)
            while ready.isEmpty, !isOver { if !gate.wait(until: end), ready.isEmpty, !isOver { return .nothing } }
            guard !ready.isEmpty else { return .over }
            defer { gate.broadcast() }
            return .picture(ready.removeFirst())
        }

        func stop() { gate.withLock { isLeft = true; ready = []; gate.broadcast() } }
    }

    /// Nobody else's decoder jumps about because of what is read here.
    static func viewer() -> ID { "reading \(UUID().uuidString)" }

    /// The film as the player has it.
    static func film(_ item: MediaItem, _ project: ID) -> Footage? { if case .footage(let f)? = OpenFiles.shared.open(item, project: project) { f } else { nil } }

    /// The sound of a file, all its tracks and channels in one, as blocks of samples that follow each other without a gap. What is damaged is silent,
    /// as it is in the player. `use` returns false when it has heard enough.
    static func sound(_ item: MediaItem, project: ID, rate: Double, from: Double = 0, _ use: (UnsafeBufferPointer<Float>) throws -> Bool) throws {
        var a = try open(item, project: project), t = tracks(a, .audio)
        guard !t.isEmpty else { throw without("sound", item, a, project) }
        let end = t.compactMap { ($0.now("timeRange") as NSValue?)?.timeRangeValue.end.seconds }.filter(\.isFinite).max() ?? 0
        // macOS' reader ends some seconds before a damaged place, as it reads ahead. Small pieces lead up to it and past it, and grow again behind it.
        var at = Int((from * rate).rounded()), next = from, piece = Double.infinity, skip = 0.25, isHeard = false, isHard = false
        while true {
            let r = try AVAssetReader(asset: a), was = at
            guard try listen(a, t, r, rate, next, next + piece, &at, use) else { return }
            isHeard = isHeard || at > was
            if r.status != .failed {
                next += piece
                piece = min(60, piece * 2)
                skip = 0.25
            } else if !isHard, let u = Places.file(item, project: project), let sound = try? SoundTracks(u), sound.tracks.allSatisfy({ $0.packets != nil }) {
                // Mostly it is macOS that can't take a packet, and nothing is damaged. Silence there would pass for a pause between two words.
                isHard = true
                guard try listen(sound, rate, &at, use) else { return }
                isHeard = isHeard || at > was
                next = max(next, Double(at) / rate)
            } else {
                next = max(next, Double(at) / rate)
                if piece > 0.5 { piece = 0.5 } else { next += skip; skip *= 2 }
                // (It may be gone.)
                a = try open(item, project: project); t = tracks(a, .audio)
            }
            guard next < end - 0.01, !t.isEmpty else {
                if !isHeard, r.status == .failed { throw broken(item, r) }
                return
            }
        }
    }

    /// Reads the rest of it packet by packet, as far as it is there, and counts the samples in `at`. False when somebody has heard enough.
    private static func listen(_ t: SoundTracks, _ rate: Double, _ at: inout Int, _ use: (UnsafeBufferPointer<Float>) throws -> Bool) throws -> Bool {
        let end = Int((Double(t.frames) / 48_000 * rate).rounded(.down)), from = at
        guard let readers = try? t.tracks.map({ try TrackReader($0, of: t.asset, from: from, byPacket: true, to: Int(rate)) }) else { return true }
        while at < end {
            let part = Stereo(min(end - at, Int(rate)))
            do { for r in readers { try r.add(part.count, to: part) } } catch { return true }
            var half: Float = 0.5
            vDSP_vasm(part.l, 1, part.r, 1, &half, part.l, 1, vDSP_Length(part.count))
            at += part.count
            if try !use(UnsafeBufferPointer(start: part.l, count: part.count)) { return false }
        }
        return true
    }

    /// Reads a stretch of it and counts the samples in `at`. False when somebody has heard enough.
    private static func listen(_ a: AVAsset, _ t: [AVAssetTrack], _ r: AVAssetReader, _ rate: Double, _ from: Double, _ to: Double, _ at: inout Int, _ use: (UnsafeBufferPointer<Float>) throws -> Bool) throws -> Bool {
        let o = AVAssetReaderAudioMixOutput(audioTracks: t, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { throw CommandError("This Mac can't read the sound.") }
        r.add(o)
        func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 48_000) }
        if from > 0 || to.isFinite { r.timeRange = CMTimeRange(start: time(from), end: to.isFinite ? time(to) : .positiveInfinity) }
        guard r.startReading() else { return true }
        defer { r.cancelReading() }
        var mono: [Float] = []
        while let s = o.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetDataBuffer(s), let f = CMSampleBufferGetFormatDescription(s), let d = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee else { continue }
            let channels = Int(d.mChannelsPerFrame), count = CMSampleBufferGetNumSamples(s)
            guard channels > 0, count > 0, CMBlockBufferGetDataLength(b) >= count * channels * 4 else { continue }
            // A track can start late or have holes: silence, so that times stay right.
            let start = CMSampleBufferGetPresentationTimeStamp(s).seconds
            let gap = start.isFinite ? Int((start * rate).rounded()) - at : 0
            if gap > 2 { mono = [Float](repeating: 0, count: gap); at += gap } else { mono.removeAll(keepingCapacity: true) }
            var x = [Float](repeating: 0, count: count * channels)
            guard CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: x.count * 4, destination: &x) == noErr else { continue }
            let first = mono.count
            mono.append(contentsOf: repeatElement(0, count: count))
            mono.withUnsafeMutableBufferPointer { m in
                guard let p = m.baseAddress else { return }
                for c in 0..<channels { x.withUnsafeBufferPointer { vDSP_vadd($0.baseAddress! + c, vDSP_Stride(channels), p + first, 1, p + first, 1, vDSP_Length(count)) } }
                var part = 1 / Float(channels)
                vDSP_vsmul(p + first, 1, &part, p + first, 1, vDSP_Length(count))
            }
            at += count
            if try !mono.withUnsafeBufferPointer(use) { return false }
        }
        return true
    }

    /// All of it at once.
    static func sound(_ item: MediaItem, project: ID, rate: Double) throws -> [Float] {
        var all: [Float] = []
        try sound(item, project: project, rate: rate) { all.append(contentsOf: $0); return true }
        return all
    }

    /// Why there is nothing to read: a film without sound, or a file with nothing in it at all because it is damaged.
    private static func without(_ what: String, _ item: MediaItem, _ a: AVAsset, _ project: ID) -> Error {
        if ((a.now("tracks") ?? []) as [AVAssetTrack]).isEmpty, let u = Places.file(item, project: project) {
            do { _ = try MediaProbe.inspect(u) } catch { return error }
        }
        return CommandError("“\(item.name)” has no \(what).")
    }

    private static func broken(_ item: MediaItem, _ r: AVAssetReader) -> CommandError { broken(item, r.error) }
    static func broken(_ item: MediaItem, _ why: Error?) -> CommandError {
        CommandError("“\(item.name)” can't be read: \(why?.localizedDescription ?? "the file is damaged or of an unknown kind").")
    }

    /// The frames of a video, small, with their times. `use` returns false to stop.
    static func pictures(_ item: MediaItem, project: ID, width: Int, height: Int, from: Double = 0, to: Double = .infinity, _ use: (CVPixelBuffer, Double) throws -> Bool) throws {
        let a = try open(item, project: project)
        guard let t = tracks(a, .video).first else { throw without("picture", item, a, project) }
        try frames(a, t, (width, height), from: from, to: to, film: { film(item, project) }, broken: { broken(item, $0) }, use)
    }

    /// Pictures of a film in a row, each once and with its number, as fast as they can be read and lying as they do in the file. Apart from the player's
    /// decoders, so it doesn't disturb them. `use` returns false to stop.
    static func pictures(of film: Footage, _ f: VideoFile, _ wanted: Range<Int>, size: (width: Int, height: Int)? = nil, broken: (Error?) -> CommandError, _ use: (CVPixelBuffer, Int) throws -> Bool) throws {
        let t = f.table, a = 0.3 / t.rate
        // Of several for the same place the last one counts: the one before the first is still on screen where it begins, and where a film begins later than
        // its file, a black one comes first.
        var held: (picture: CVPixelBuffer, number: Int)?, goes = true
        try frames(f.asset, f.track, size, from: t.times[t.lead(to: wanted.lowerBound)] - a, to: t.times[wanted.upperBound - 1] + a, film: { film }, broken: broken) { b, at in
            let i = t.nearest(at)
            guard wanted.contains(i) else { return true }
            if let h = held, h.number != i { goes = try use(h.picture, h.number) }
            held = (b, i)
            return goes
        }
        if goes, let h = held { _ = try use(h.picture, h.number) }
    }

    /// For checks: at which times of a film the reader breaks down, as macOS' does when too many programs want it.
    nonisolated(unsafe) static var breaks: (@Sendable (AVAsset, Double) -> Bool)?

    /// The pictures of a film from front to back with their times, as fast as they can be read. macOS' reader ends in the middle where something is damaged, and
    /// now and then when many programs want the video hardware ("Cannot Decode"). Then it goes on from there a moment later, and when that is no use either, or
    /// nothing comes any more, with the player's own decoders: they can do without the hardware, and leave out what is damaged.
    /// - Parameters:
    ///   - size: without it they are as large as they are in the file, and Metal can take them.
    ///   - film: only asked for when it has to help out.
    ///   - use: returns false to stop.
    static func frames(_ a: AVAsset, _ t: AVAssetTrack, _ size: (width: Int, height: Int)?, from: Double, to: Double, film: () -> Footage?, broken: (Error?) -> CommandError, _ use: (CVPixelBuffer, Double) throws -> Bool) throws {
        func time(_ s: Double) -> CMTime { CMTime(seconds: max(0, s), preferredTimescale: 90_000) }
        var settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        if let size { settings[kCVPixelBufferWidthKey as String] = size.width; settings[kCVPixelBufferHeightKey as String] = size.height } else { settings[kCVPixelBufferMetalCompatibilityKey as String] = true }
        var last = -Double.infinity, pause = 0.1, why: Error?
        while pause < 1, !isStuck {
            // (Half a second before it: right behind it, pictures that are made from earlier ones could be left out.)
            let r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: t, outputSettings: settings), start = max(from, last - 0.5), goesOn = last.isFinite
            o.alwaysCopiesSampleData = false
            guard r.canAdd(o) else { throw broken(nil) }
            r.add(o)
            if start > 0 || to.isFinite { r.timeRange = CMTimeRange(start: time(start), end: to.isFinite ? time(to) : .positiveInfinity) }
            let pump = Pump(r, o)
            defer { pump.stop() }
            var isOver = false, isBroken = false
            while !isOver {
                switch pump.next(silence) {
                case .over: isOver = true
                case .nothing: if !answers(a, t) { (isOver, isBroken, isStuck) = (true, true, true); why = Stuck() }
                case .picture(let s):
                    guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
                    let at = CMSampleBufferGetPresentationTimeStamp(s).seconds
                    if goesOn, at < last + 1e-4 { continue }
                    if let breaks, breaks(a, at) { (isOver, isBroken) = (true, true); break }
                    if at > last { last = at; pause = 0.1 }
                    if try !autoreleasepool(invoking: { try use(b, at) }) { return }
                }
            }
            guard pump.hasFailed || isBroken else { return }
            if isStuck { why = why ?? pump.error; break }
            why = pump.error
            Thread.sleep(forTimeInterval: pause)
            pause *= 2
        }
        guard let f = film() else { throw broken(why) }
        // Times that were put on the beat can be a little off. And all that has come so far may be the black from before the film begins.
        let near = f.table.steady ? 0.26 / f.table.rate : 1e-4, isBegun = last > (f.table.times.first ?? 0) - near
        let first = isBegun ? f.table.picture(at: last + near) + 1 : f.table.picture(at: from), viewer = viewer(), copy = try Copier()
        // (What only begins where it ends isn't in it.)
        var end = to.isFinite ? f.table.picture(at: to) : f.table.count - 1
        if end > 0, f.table.times[end] > to - 1e-4 { end -= 1 }
        guard first <= end else { return }
        for p in first...end {
            guard let b = f.frame(at: f.table.times[p] + 1e-4, viewer: viewer, patience: 30)?.pixels else { throw broken(why ?? (isStuck ? Stuck() : nil)) }
            if try !autoreleasepool(invoking: { try use(try copy.make(b, size) ?? { throw broken(why) }(), f.table.times[p]) }) { return }
        }
    }

    /// Brings pictures into the format and size that a reader would give them.
    private final class Copier {
        private let session: VTPixelTransferSession
        private var pool: CVPixelBufferPool?, now = (0, 0)

        init() throws {
            var s: VTPixelTransferSession?
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &s)
            guard let s else { throw CommandError("macOS can't convert pictures at the moment.") }
            session = s
        }
        deinit { VTPixelTransferSessionInvalidate(session) }

        func make(_ b: CVPixelBuffer, _ size: (width: Int, height: Int)?) throws -> CVPixelBuffer? {
            let w = size?.width ?? CVPixelBufferGetWidth(b), h = size?.height ?? CVPixelBufferGetHeight(b)
            if pool == nil || now != (w, h) {
                let what: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h, kCVPixelBufferMetalCompatibilityKey: true,
                                             kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
                pool = nil
                CVPixelBufferPoolCreate(nil, nil, what as CFDictionary, &pool)
                now = (w, h)
            }
            var out: CVPixelBuffer?
            if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) }
            guard let out, VTPixelTransferSessionTransferImage(session, from: b, to: out) == noErr else { return nil }
            return out
        }
    }
}

/// How strong each frequency is in a stretch of sound.
final class Spectrum {
    let size: Int
    /// Power of size / 2 bins; bin k lies at k · rate / size.
    private(set) var power: [Float]
    private let setup: FFTSetup, log2n: vDSP_Length
    private var window: [Float], windowed: [Float], re: [Float], im: [Float]

    init?(_ size: Int) {
        let l = vDSP_Length(size.trailingZeroBitCount)
        guard size > 3, size == 1 << l, let s = vDSP_create_fftsetup(l, FFTRadix(kFFTRadix2)) else { return nil }
        self.size = size; setup = s; log2n = l
        power = [Float](repeating: 0, count: size / 2)
        re = power; im = power
        window = [Float](repeating: 0, count: size)
        windowed = window
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        // So that a sine at full level has the power 1.
        var scale = 1 / window.reduce(0, +)
        vDSP_vsmul(window, 1, &scale, &window, 1, vDSP_Length(size))
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    /// Works on `size` samples.
    func measure(_ x: UnsafePointer<Float>) {
        vDSP_vmul(x, 1, window, 1, &windowed, 1, vDSP_Length(size))
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
            guard let rp = r.baseAddress, let ip = i.baseAddress else { return }
            var z = DSPSplitComplex(realp: rp, imagp: ip)
            windowed.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &z, 1, vDSP_Length(size / 2)) }
            vDSP_fft_zrip(setup, &z, 1, log2n, FFTDirection(kFFTDirection_Forward))
            // The first pair holds the ends of the range, which nobody hears.
            ip[0] = 0
            vDSP_zvmags(&z, 1, &power, 1, vDSP_Length(size / 2))
        } }
    }
}

/// Cuts a stream of samples into overlapping stretches.
struct Framer {
    let size: Int
    let hop: Int
    private var buffer: [Float]
    private var start = 0

    /// `lead` samples of silence in front: with half a stretch, stretch n is centered on sample n · hop.
    init(size: Int, hop: Int, lead: Int = 0) { self.size = size; self.hop = hop; buffer = [Float](repeating: 0, count: lead) }

    mutating func add(_ x: UnsafeBufferPointer<Float>, _ use: (UnsafePointer<Float>) -> Void) {
        buffer.append(contentsOf: x)
        buffer.withUnsafeBufferPointer { b in
            guard let p = b.baseAddress else { return }
            while start + size <= b.count { use(p + start); start += hop }
        }
        if start > 1 << 16 { buffer.removeFirst(start); start = 0 }
    }

    /// The rest, filled up with silence.
    mutating func finish(_ use: (UnsafePointer<Float>) -> Void) {
        [Float](repeating: 0, count: size - 1).withUnsafeBufferPointer { add($0, use) }
    }
}
