import Accelerate
import AVFoundation
import Foundation
import VFXCore

/// Opens media files for analysis, front to back and as fast as they can be read. Apart from the player's decoders, so it doesn't disturb them.
enum MediaReading {
    static func open(_ item: MediaItem, project: ID) throws -> AVURLAsset {
        guard let u = Places.file(item, project: project) else {
            throw CommandError("The file of “\(item.name)” is missing: \(item.path). Relink it, or put it back where it was.")
        }
        FileMark.wake(u)
        return AVURLAsset(url: u, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    }

    static func tracks(_ a: AVURLAsset, _ type: AVMediaType) throws -> [AVAssetTrack] {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var found: [AVAssetTrack]?
        a.loadTracks(withMediaType: type) { t, _ in
            found = t
            done.signal()
        }
        done.wait()
        guard let found else { throw CommandError("“\(a.url.lastPathComponent)” can't be opened: it is damaged, or of a kind macOS doesn't read (WebM or MKV, for example). Convert it to MP4 or MOV and import that.") }
        return found
    }

    /// How long the picture lasts, in seconds: as the project knows it, else from the times of the frames.
    static func length(_ item: MediaItem, project: ID) throws -> Double {
        if item.duration > 0 { return item.duration }
        let a = try open(item, project: project)
        guard let t = try tracks(a, .video).first else { return 0 }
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
    static func stills(_ a: AVURLAsset, _ size: CGFloat) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: a)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: size, height: size)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        return g
    }

    static func still(_ g: AVAssetImageGenerator, _ t: Double) -> CGImage? { try? g.copyCGImage(at: CMTime(seconds: max(0, t), preferredTimescale: 90_000), actualTime: nil) }

    /// The sound of a file, all its tracks and channels in one, as blocks of samples that follow each other without a gap.
    /// `use` returns false when it has heard enough.
    static func sound(_ item: MediaItem, project: ID, rate: Double, from: Double = 0, _ use: (UnsafeBufferPointer<Float>) throws -> Bool) throws {
        let a = try open(item, project: project), t = try tracks(a, .audio)
        guard !t.isEmpty else { throw CommandError("“\(item.name)” has no sound.") }
        let r = try AVAssetReader(asset: a)
        let o = AVAssetReaderAudioMixOutput(audioTracks: t, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { throw CommandError("The sound of “\(item.name)” can't be read.") }
        r.add(o)
        if from > 0 { r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000), duration: .positiveInfinity) }
        guard r.startReading() else { throw broken(item, r) }
        defer { r.cancelReading() }
        var at = 0, mono: [Float] = []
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
            if try !mono.withUnsafeBufferPointer(use) { return }
        }
        if r.status == .failed { throw broken(item, r) }
    }

    /// All of it at once.
    static func sound(_ item: MediaItem, project: ID, rate: Double) throws -> [Float] {
        var all: [Float] = []
        try sound(item, project: project, rate: rate) { all.append(contentsOf: $0); return true }
        return all
    }

    private static func broken(_ item: MediaItem, _ r: AVAssetReader) -> CommandError {
        CommandError("“\(item.name)” can't be read: \(r.error?.localizedDescription ?? "the file is damaged or of an unknown kind").")
    }

    /// The frames of a video, small, with their times. `use` returns false to stop.
    static func pictures(_ item: MediaItem, project: ID, width: Int, height: Int, from: Double = 0, to: Double = .infinity, _ use: (CVPixelBuffer, Double) throws -> Bool) throws {
        let a = try open(item, project: project)
        guard let t = try tracks(a, .video).first else { throw CommandError("“\(item.name)” has no picture.") }
        let r = try AVAssetReader(asset: a)
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { throw CommandError("The picture of “\(item.name)” can't be read.") }
        r.add(o)
        if from > 0 || to.isFinite { r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 90_000), end: to.isFinite ? CMTime(seconds: to, preferredTimescale: 90_000) : .positiveInfinity) }
        guard r.startReading() else { throw broken(item, r) }
        defer { r.cancelReading() }
        while let s = o.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
            let at = CMSampleBufferGetPresentationTimeStamp(s).seconds
            if try !autoreleasepool(invoking: { try use(b, at) }) { return }
        }
        if r.status == .failed { throw broken(item, r) }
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
