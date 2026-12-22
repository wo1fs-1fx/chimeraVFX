import Accelerate
import AppKit
import AVFoundation
import Foundation
import Testing
@testable import VFXCore
@testable import VFXRender
import VideoToolbox

/// Music, words and videos are made here, with beats, pauses and cuts at known times, and have to be found again.
@Suite(.serialized) final class AnalysisTests {
    /// Each test has its own folder, gone afterwards.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("analysis-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: Material

    /// Chance that is the same each time.
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func between(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b, using: &self) }
        /// Around 0, mostly within ±1, never beyond ±2.
        mutating func bell() -> Double { max(-2, min(2, (0..<6).reduce(0.0) { s, _ in s + between(-1, 1) } / 1.41)) }
    }

    static let rate = 22_050.0

    /// Sound that is put together from short pieces.
    struct Tape {
        var x: [Float]
        init(_ seconds: Double) { x = [Float](repeating: 0, count: Int(seconds * AnalysisTests.rate)) }
        mutating func add(_ piece: [Float], at t: Double, _ gain: Float = 1) {
            let i = Int((t * AnalysisTests.rate).rounded()), n = min(piece.count, x.count - i)
            guard i >= 0, n > 0 else { return }
            var g = gain
            x.withUnsafeMutableBufferPointer { o in vDSP_vsma(piece, 1, &g, o.baseAddress! + i, 1, o.baseAddress! + i, 1, vDSP_Length(n)) }
        }
    }

    static func piece(_ seconds: Double, _ f: (Double) -> Double) -> [Float] { (0..<Int(seconds * rate)).map { Float(f(Double($0) / rate)) } }
    static func noise(_ seconds: Double, _ seed: UInt64 = 5) -> [Float] { var d = Dice(seed); return (0..<Int(seconds * rate)).map { _ in Float(Int32(truncatingIfNeeded: d.next())) / 2_147_483_648 } }
    static func faded(_ x: [Float], _ fade: Double) -> [Float] { x.enumerated().map { $1 * Float(exp(-Double($0) / rate / fade)) } }
    static func note(_ hz: Double, _ seconds: Double, fade: Double) -> [Float] {
        let w = 2 * Double.pi * hz
        return piece(seconds) { t in
            let tone: Double = sin(w * t) + 0.4 * sin(2 * w * t) + 0.2 * sin(3 * w * t)
            return tone * exp(-t / fade) * min(1, t / 0.005) * min(1, (seconds - t) / 0.01)
        }
    }

    /// A drummer with a bass and chords that change with each bar.
    func band(_ bpm: Double, _ seconds: Double = 14, perBar: Int = 4, swing: Double = 0, sloppy: Double = 0, drift: Double = 0, noise: Float = 0, start: Double = 0.2) -> (sound: [Float], beats: [Double], bars: [Double]) {
        var tape = Tape(seconds), dice = Dice(UInt64(bpm)), beats: [Double] = [], bars: [Double] = []
        let kick = Self.piece(0.3) { t in sin(2 * .pi * (50 * t - 4 * exp(-t / 0.02))) * exp(-t / 0.09) }
        let snare = Self.faded(Self.noise(0.2), 0.05), hat = Self.faded(Self.noise(0.05, 6), 0.012)
        let roots = [55.0, 43.65, 65.41, 49.0], bass = roots.map { Self.note($0, 0.5, fade: 0.25) }
        let chords = roots.map { r in [4, 5, 6].map { Self.note(r * Double($0), 1.4, fade: 0.8) } }
        var t = start, k = 0
        func off() -> Double { sloppy * dice.bell() }
        while t < seconds - 0.05 {
            let p = 60 / bpm * (1 + drift * sin(2 * .pi * t / 10)), beat = k % perBar, bar = k / perBar % 4
            beats.append(t)
            if beat == 0 { bars.append(t); for c in chords[bar] { tape.add(c, at: t + off(), 0.06) } }
            if beat == 0 || (perBar == 4 && beat == 2) { tape.add(kick, at: t + off(), 0.5); tape.add(bass[bar], at: t + off(), 0.15) } else { tape.add(snare, at: t + off(), 0.25) }
            tape.add(hat, at: t + off(), 0.1)
            tape.add(hat, at: t + p * (0.5 + swing / 6) + off(), 0.07)
            t += p; k += 1
        }
        if noise > 0 { tape.add(Self.noise(seconds, 9), at: 0, noise) }
        return (tape.x, beats, bars)
    }

    /// Sound as a WAV file.
    func file(_ x: [Float], rate: Double = AnalysisTests.rate) throws -> MediaItem {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + x.count * 2); d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(Int(rate)); u32(Int(rate) * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(x.count * 2)
        let s = x.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        s.withUnsafeBytes { d.append(contentsOf: $0) }
        let u = folder.appendingPathComponent("\(UUID().uuidString).wav")
        try d.write(to: u)
        return MediaItem(id: "m", name: "sound", kind: .audio, path: u.path, duration: Double(x.count) / rate, hasAudio: true)
    }

    /// A video of drawings, and sound from `soundAt` on.
    func movie(_ frames: Int, fps: Int32 = 25, sound: [Float] = [], soundAt: Double = 0, _ draw: (Int, CGContext) -> Void) throws -> MediaItem {
        let u = folder.appendingPathComponent("\(UUID().uuidString).mov"), w = try AVAssetWriter(url: u, fileType: .mov), size = (w: 320, h: 180)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.w, AVVideoHeightKey: size.h, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
                                                                                  // Without the video hardware, which breaks down now and then when many programs want it.
                                                                                  AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false]])
        let to = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.w, kCVPixelBufferHeightKey as String: size.h])
        w.add(v)
        let pcm = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.rate, channels: 1, interleaved: false))
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false], sourceFormatHint: pcm.formatDescription)
        if !sound.isEmpty { w.add(a) }
        #expect(w.startWriting())
        w.startSession(atSourceTime: .zero)
        if !sound.isEmpty {
            let b = try #require(AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(sound.count)))
            b.frameLength = b.frameCapacity
            b.floatChannelData?[0].update(from: sound, count: sound.count)
            var s: CMSampleBuffer?, timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(Self.rate)), presentationTimeStamp: CMTime(seconds: soundAt, preferredTimescale: CMTimeScale(Self.rate)), decodeTimeStamp: .invalid)
            CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: pcm.formatDescription, sampleCount: sound.count, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &s)
            let sample = try #require(s)
            CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList)
            #expect(a.append(sample))
            a.markAsFinished()
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        for i in 0..<frames {
            var made: CVPixelBuffer?
            let pool = try #require(to.pixelBufferPool)
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            let b = try #require(made)
            CVPixelBufferLockBaseAddress(b, [])
            let c = try #require(CGContext(data: CVPixelBufferGetBaseAddress(b), width: size.w, height: size.h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            draw(i, c)
            CVPixelBufferUnlockBaseAddress(b, [])
            while !v.isReadyForMoreMediaData, w.status == .writing { usleep(500) }
            #expect(to.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps)))
        }
        v.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: fps))
        let done = DispatchSemaphore(value: 0)
        w.finishWriting { done.signal() }
        done.wait()
        #expect(w.status == .completed, "\(String(describing: w.error))")
        return MediaItem(id: "m", name: "video", kind: .video, path: u.path, duration: Double(frames) / Double(fps), width: size.w, height: size.h, fps: Double(fps), hasAudio: !sound.isEmpty)
    }

    /// A place with things in it, the same for the same number; `x` moves the view.
    static func place(_ n: UInt64, _ c: CGContext, x: Double = 0) {
        var d = Dice(n)
        func color() -> CGColor { CGColor(srgbRed: d.between(0.1, 0.9), green: d.between(0.1, 0.9), blue: d.between(0.1, 0.9), alpha: 1) }
        c.setFillColor(color())
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        for i in 0..<24 {
            c.setFillColor(color())
            let r = CGRect(x: d.between(-60, 340) + x, y: d.between(-30, 170), width: d.between(20, 90), height: d.between(20, 90))
            if i % 2 == 0 { c.fill(r) } else { c.fillEllipse(in: r) }
        }
    }

    static func write(_ s: String, _ size: CGFloat, _ color: NSColor, _ x: CGFloat, _ y: CGFloat, _ c: CGContext) {
        c.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: color])), c)
    }

    static func picture(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        draw(c)
        return try #require(c.makeImage())
    }

    /// Each of `real` has one of `found` this near; returns the worst.
    func worst(_ real: [Double], _ found: [Double]) -> Double { real.map { r in found.map { abs($0 - r) }.min() ?? 99 }.max() ?? 0 }
    func complaint(_ f: () throws -> Void) -> String { do { try f(); return "" } catch { return "\(error)" } }

    // MARK: Beats

    struct Piece: CustomTestStringConvertible, Sendable {
        var name: String, bpm: Double, perBar = 4, swing = 0.0, sloppy = 0.0, drift = 0.0, noise: Float = 0, start = 0.2, near = 0.010
        var testDescription: String { name }
    }

    @Test(arguments: [
        Piece(name: "exact", bpm: 120), Piece(name: "slow", bpm: 84.5, start: 0.9), Piece(name: "fast", bpm: 152), Piece(name: "swing", bpm: 112, swing: 1), Piece(name: "waltz", bpm: 126, perBar: 3),
        Piece(name: "played by hand", bpm: 98, sloppy: 0.008, near: 0.020), Piece(name: "changing tempo", bpm: 116, drift: 0.03, near: 0.020), Piece(name: "noisy", bpm: 128, noise: 0.06),
    ])
    func beats(_ p: Piece) throws {
        let b = band(p.bpm, perBar: p.perBar, swing: p.swing, sloppy: p.sloppy, drift: p.drift, noise: p.noise, start: p.start), found = try Analysis.beats(try file(b.sound), project: "p")
        #expect(abs(found.bpm - p.bpm) < p.bpm * (p.drift > 0 ? 0.04 : 0.01), "\(found.bpm)")
        #expect(abs(found.beats.count - b.beats.count) <= 1, "\(found.beats.count) of \(b.beats.count)")
        #expect(worst(b.beats, found.beats) < p.near, "\(worst(b.beats, found.beats))")
        #expect(worst(b.bars, found.bars) < p.near && abs(found.bars.count - b.bars.count) <= 1, "\(found.bars) \(b.bars)")
    }

    /// Slow and fast songs are counted right or twice as fast or slow, and then `near` says how it is meant.
    @Test func countedTheOtherWay() throws {
        for bpm in [62.0, 120, 176] {
            let song = band(bpm), m = try file(song.sound), found = try Analysis.beats(m, project: "p")
            #expect([0.5, 1, 2].contains { abs(found.bpm / bpm - $0) < 0.01 }, "\(bpm): \(found.bpm)")
            for k in [0.5, 1, 2] where (50...220).contains(bpm * k) {
                let b = try Analysis.beats(m, project: "p", near: bpm * k)
                #expect(abs(b.bpm / bpm - k) < 0.01 && abs(Double(b.beats.count) - Double(song.beats.count) * k) <= 2, "\(bpm) × \(k): \(b.bpm), \(b.beats.count) of \(song.beats.count)")
                if k <= 1 { #expect(b.beats.allSatisfy { t in song.beats.contains { abs($0 - t) < 0.02 } }) }
            }
        }
    }

    @Test func clickTrack() throws {
        var tape = Tape(12)
        let click = Self.piece(0.03) { t in sin(2 * .pi * 1000 * t) * exp(-t / 0.006) }, real = (0..<23).map { 0.25 + Double($0) * 0.5 }
        for t in real { tape.add(click, at: t, 0.5) }
        let found = try Analysis.beats(try file(tape.x), project: "p")
        #expect(abs(found.bpm - 120) < 0.2)
        #expect(worst(real, found.beats) < 0.010 && abs(found.beats.count - real.count) <= 1, "\(worst(real, found.beats)) \(found.beats.count)")
    }

    /// Something with the rhythm of speech: syllables of uneven length, with pauses.
    static func babble(_ seconds: Double, _ seed: UInt64) -> [Float] {
        var tape = Tape(seconds), d = Dice(seed), t = 0.1, left = 6
        while t < seconds - 0.4 {
            let n = d.between(0.08, 0.28)
            tape.add(note(d.between(95, 180), n, fade: 0.3), at: t, Float(d.between(0.1, 0.3)))
            if d.between(0, 1) < 0.5 { tape.add(faded(noise(0.06, d.next()), 0.03), at: t - 0.04, 0.06) }
            t += n + d.between(0, 0.09); left -= 1
            if left == 0 { t += d.between(0.2, 0.8); left = Int(d.between(3, 11)) }
        }
        return tape.x
    }

    @Test func noBeat() throws {
        for (name, x) in [("noise", Self.noise(12).map { $0 * 0.2 }), ("speech", Self.babble(14, 3)), ("more speech", Self.babble(14, 8)), ("tone", Self.piece(8) { 0.3 * sin(2 * .pi * 440 * $0) }), ("silence", [Float](repeating: 0, count: 100_000)), ("short", [Float](repeating: 0.1, count: 40))] {
            let b = try Analysis.beats(try file(x), project: "p")
            #expect(!b.found && b.bpm == 0 && b.bars.isEmpty, "\(name): \(b.bpm), \(b.confidence)")
        }
        #expect(complaint { _ = try Analysis.beats(MediaItem(id: "m", name: "Song", kind: .audio, path: "/nowhere/song.wav"), project: "p") }.contains("“Song” is missing"))
        let broken = folder.appendingPathComponent("broken.mp4")
        try Data([1, 0, 2, 0, 3]).write(to: broken)
        let why = complaint { _ = try Analysis.beats(MediaItem(id: "m", name: "x", kind: .video, path: broken.path), project: "p") }
        #expect(why.contains("“broken.mp4” can't be read"), "\(why)")
    }

    @Test func onsets() throws {
        var tape = Tape(5)
        let hit = Self.faded(Self.noise(0.15), 0.03), real: [(Double, Float)] = [(0.5, 0.05), (1.13, 0.4), (1.9, 0.12), (2.35, 0.4), (3.3, 0.05), (4.2, 0.12)]
        for (t, g) in real { tape.add(hit, at: t, g) }
        let found = try Analysis.onsets(try file(tape.x), project: "p")
        #expect(found.count == real.count && worst(real.map(\.0), found.map(\.time)) < 0.010, "\(found)")
        guard found.count == real.count else { return }
        #expect(found[0].strength < found[2].strength && found[2].strength < found[1].strength && found.allSatisfy { (0...1).contains($0.strength) }, "\(found)")
    }

    @Test func energy() throws {
        let pad = Self.note(220, 0.5, fade: 4)
        var tape = Tape(30)
        for i in 0..<60 { let t = Double(i) / 2; tape.add(pad, at: t, t < 10 ? 0.03 : t < 20 ? 0.03 * Float(pow(12, (t - 10) / 10)) : 0.36) }
        let e = try Analysis.energy(try file(tape.x), project: "p")
        #expect(e.levels.count <= 600 && abs(Double(e.levels.count) * e.step - 30) < 0.5 && e.levels.allSatisfy { (0...1).contains($0) })
        #expect(e.sections.first?.kind == .quiet && e.sections.last?.kind == .loud, "\(e.sections)")
        #expect(abs((e.sections.first?.end ?? 0) - 11) < 3 && abs((e.sections.last?.start ?? 0) - 18) < 3, "\(e.sections)")
        #expect(e.sections.first?.start == 0 && zip(e.sections, e.sections.dropFirst()).allSatisfy { abs($0.end - $1.start) < 0.001 })
    }

    // MARK: Speech

    @Test func silences() throws {
        var tape = Tape(10)
        let words = [(1.0, 0.8), (2.1, 1.4), (4.6, 0.5), (5.3, 1.7), (8.0, 0.9)]
        for (t, n) in words { tape.add(Self.note(150, n, fade: 9), at: t, 0.2) }
        // A dip within a word, and a soft end: neither is a pause.
        tape.add(Self.note(150, 0.5, fade: 9).map { -$0 }, at: 2.6, 0.16)
        tape.add(Self.note(150, 0.4, fade: 0.12), at: 8.9, 0.18)
        tape.add(Self.noise(10), at: 0, 0.002)
        let item = try file(tape.x), found = try Analysis.silences(item, project: "p")
        let real = [0.0...1.0, 3.5...4.6, 7.0...8.0]
        #expect(found.count == 4, "\(found)")
        for (f, r) in zip(found, real) { #expect(f.lowerBound > r.lowerBound - 0.02 && f.upperBound < r.upperBound + 0.02 && f.lowerBound < r.lowerBound + 0.15 && f.upperBound > r.upperBound - 0.15, "\(f) in \(r)") }
        #expect((found.last?.lowerBound ?? 0) > 9.0 && abs((found.last?.upperBound ?? 0) - 10) < 0.02)
        let short = try Analysis.silences(item, project: "p", minimum: 0.2)
        #expect(short.count == 5 && short[1].lowerBound > 1.78 && short[1].upperBound < 2.12, "\(short)")
        // In a loud room the usual limit finds nothing, the one that fits the file does.
        tape.add(Self.noise(10, 7), at: 0, 0.04)
        let loud = try file(tape.x), limit = try Analysis.quietThreshold(loud, project: "p")
        #expect(try Analysis.silences(loud, project: "p").isEmpty)
        #expect(limit > -34 && limit < -20, "\(limit)")
        #expect(try Analysis.silences(loud, project: "p", threshold: limit).count >= 3)
    }

    /// Sound that begins later than the picture is where it is heard, not at the start.
    @Test func lateSound() throws {
        let item = try movie(50, sound: Self.note(300, 0.5, fade: 9).map { $0 * 0.3 }, soundAt: 1.2) { Self.place(1, $1, x: Double($0)) }
        let (db, _) = try Analysis.levels(item, project: "p")
        let loud = db.indices.filter { db[$0] > -40 }
        #expect(abs(Double(loud.first ?? 0) / 100 - 1.2) <= 0.03 && abs(Double(loud.last ?? 0) / 100 - 1.7) <= 0.03, "\(loud.first ?? -1) \(loud.last ?? -1)")
        #expect(complaint { _ = try Analysis.scenes(try file(Self.noise(1)), project: "p") }.contains("no picture"))
    }

    /// The voices of macOS speak; the classifier has to tell them from music.
    @Test func speech() throws {
        let u = folder.appendingPathComponent("voice.wav"), say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-o", u.path, "--data-format=LEI16@22050", "The ferry leaves at seven in the morning, and the harbor is still quiet when we arrive with our bags."]
        guard (try? say.run()) != nil else { return }
        say.waitUntilExit()
        guard let voice = try? MediaReading.sound(MediaItem(id: "v", name: "v", kind: .audio, path: u.path), project: "p", rate: Self.rate), voice.count > 40_000 else { return }
        let n = Double(voice.count) / Self.rate
        var tape = Tape(n + 9)
        tape.add(voice, at: 6)
        tape.add(band(110, 5).sound, at: 0, 0.6)
        let item = try file(tape.x), found = try Analysis.speech(item, project: "p")
        #expect(!found.isEmpty && (found.first?.lowerBound ?? 0) > 5.4 && (found.last?.upperBound ?? 99) < 6 + n + 0.6, "\(found) of \(6...6 + n)")
        #expect(found.map { $0.upperBound - $0.lowerBound }.reduce(0, +) > n * 0.75, "\(found)")
        let kinds = try Analysis.sounds(item, project: "p")
        #expect(kinds.contains { $0.what == "speech" && $0.start > 5 } && !kinds.contains { $0.what == "speech" && $0.start < 5 }, "\(kinds)")
    }

    @Test func transcribing() throws {
        // Long sound is cut where it is quiet.
        var db = [Float](repeating: -20, count: 12_000)
        for i in [4000, 8300] { for k in i..<i + 40 { db[k] = -60 } }
        let parts = Analysis.parts(db, 120)
        #expect(parts.count == 3 && abs(parts[0].upperBound - 40.2) < 0.3 && abs(parts[1].upperBound - 83.2) < 0.3 && parts.last?.upperBound == 120, "\(parts)")
        #expect(zip(parts, parts.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound } && Analysis.parts([], 0).isEmpty)

        // The recognizer changes its mind, and starts anew after a pause.
        func w(_ t: Double, _ s: String) -> Captions.Word { Captions.Word(start: t, end: t + 0.3, text: s) }
        var t = Analysis.Transcript()
        t.add([w(0, "The")], settled: false)
        t.add([w(0, "The"), w(0.4, "fairy")], settled: false)
        t.add([w(0, "The"), w(0.4, "ferry"), w(0.8, "leaves.")], settled: true)
        t.add([w(2, "It")], settled: false)
        t.add([w(2, "It"), w(2.4, "is")], settled: false)
        t.add([w(4, "late.")], settled: false)
        #expect(t.finish().map(\.text) == ["The", "ferry", "leaves.", "It", "is", "late."])

        // Without permission it says what to do, and asks nobody.
        guard let advice = Analysis.canTranscribe().advice else { return }
        #expect(advice.count > 40)
        #expect(complaint { _ = try Analysis.transcribe(try file(Self.noise(1)), project: "p") }.contains(advice))
    }

    // MARK: Cuts

    /// Four shots; in them a flash, a fast moving view and something that rushes past.
    @Test func cuts() throws {
        let starts = [0, 25, 65, 77], item = try movie(110) { i, c in
            let shot = starts.lastIndex { $0 <= i } ?? 0
            Self.place(UInt64(shot + 1), c, x: shot == 1 ? Double(i) * 4 : 0)
            if i == 12 || i == 13 { c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 320, height: 180)) }
            if shot == 3 { c.setFillColor(CGColor(gray: 0.05, alpha: 1)); c.fillEllipse(in: CGRect(x: (i - 77) * 24 - 150, y: 20, width: 130, height: 140)) }
        }
        let found = try Analysis.scenes(item, project: "p")
        #expect(found.count == 3 && worst([1, 2.6, 3.08], found) < 0.021, "\(found)")
    }

    @Test func dissolves() throws {
        let still = try movie(40) { Self.place(5, $1); _ = $0 }
        #expect(try Analysis.scenes(still, project: "p").isEmpty)
        let item = try movie(75) { i, c in
            Self.place(6, c, x: Double(i) * 0.5)
            let p = max(0, min(1, (Double(i) - 30) / 18))
            guard p > 0 else { return }
            c.setAlpha(p); c.beginTransparencyLayer(auxiliaryInfo: nil); Self.place(7, c); c.endTransparencyLayer(); c.setAlpha(1)
        }
        let found = try Analysis.scenes(item, project: "p")
        #expect(found.count == 1 && worst([1.56], found) < 0.2, "\(found)")
    }

    // MARK: Pictures

    static func card(_ c: CGContext) {
        c.setFillColor(CGColor(srgbRed: 23 / 255, green: 25 / 255, blue: 28 / 255, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.setFillColor(CGColor(srgbRed: 180 / 255, green: 142 / 255, blue: 247 / 255, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height / 4))
        write("SUMMER SALE", CGFloat(c.width) / 10, .white, CGFloat(c.width) / 12, CGFloat(c.height) / 2, c)
    }

    @Test func seeing() throws {
        let card = try Self.picture(960, 540) { Self.card($0) }, s = Analysis.see(card)
        #expect(s.text.contains { $0.uppercased().contains("SUMMER SALE") }, "\(s.text)")
        #expect(s.colors.first == "#17191C" && s.colors.contains("#B48EF7"), "\(s.colors)")
        #expect(s.brightness > 0.2 && s.brightness < 0.5 && s.sharpness > 0.6 && s.faces == 0, "\(s)")
        #expect(s.summary.contains("SUMMER SALE") && s.summary.contains("sharp"))
        let d = Analysis.describe(card)
        #expect(d.text == s.text && d.labels == s.labels.map(\.name) && d.faces == 0)

        // The same, out of focus: a copy at a tenth of the size, enlarged.
        let small = try Self.picture(96, 54) { $0.interpolationQuality = .high; $0.draw(card, in: CGRect(x: 0, y: 0, width: 96, height: 54)) }
        let soft = try Self.picture(960, 540) { $0.interpolationQuality = .high; $0.draw(small, in: CGRect(x: 0, y: 0, width: 960, height: 540)) }
        #expect(Analysis.sharpness(soft) < 0.4, "\(Analysis.sharpness(soft))")
        for (gray, light, hex) in [(0.0, 0.0, "#000000"), (1, 1, "#FFFFFF")] {
            let p = Analysis.see(try Self.picture(320, 180) { $0.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 320, height: 180)) })
            #expect(p.brightness == light && p.colors == [hex] && p.sharpness == 0 && p.text.isEmpty, "\(p)")
        }
        // Tiny and see-through pictures are no reason to fail.
        #expect(Analysis.see(try Self.picture(3, 2) { _ in }).colors.isEmpty)
    }

    @Test func describingVideo() throws {
        let item = try movie(100) { i, c in if i < 50 { Self.place(9, c); c.setFillColor(CGColor(gray: 0, alpha: 0.85)); c.fill(CGRect(x: 0, y: 0, width: 320, height: 180)) } else { Self.card(c) } }
        let d = try Analysis.describe(item, project: "p")
        #expect(d.shots.count == 2 && abs(d.shots[0].end - 2) < 0.05 && abs(d.shots[1].end - 4) < 0.05, "\(d.shots.map { [$0.start, $0.end] })")
        #expect(d.shots.last?.seen.text.contains { $0.contains("SUMMER") } == true && (d.shots.first?.seen.brightness ?? 1) < 0.25, "\(d.summary)")
        #expect((d.best.first?.time ?? 0) > 2 && d.best.allSatisfy { (0...4).contains($0.time) }, "\(d.best)")
        #expect(d.summary.contains("Best moments: "))
        #expect(complaint { _ = try Analysis.describe(try file(Self.noise(1)), project: "p") }.contains("no picture"))
    }

    // MARK: Subject

    /// A ball in front of a wall, off the middle.
    static func ball(_ c: CGContext, _ x: Double, _ y: Double, _ r: Double) {
        let space = CGColorSpaceCreateDeviceRGB()
        func shade(_ a: [CGFloat], _ b: [CGFloat]) -> CGGradient? { CGGradient(colorSpace: space, colorComponents: a + b, locations: [0, 1], count: 2) }
        if let g = shade([0.75, 0.78, 0.8, 1], [0.55, 0.58, 0.62, 1]) { c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: c.height), options: []) }
        c.saveGState()
        c.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)); c.clip()
        if let g = shade([1, 0.45, 0.3, 1], [0.5, 0.02, 0.02, 1]) { c.drawRadialGradient(g, startCenter: CGPoint(x: x - r * 0.3, y: y + r * 0.4), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [.drawsAfterEndLocation]) }
        c.setStrokeColor(CGColor(gray: 1, alpha: 0.9)); c.setLineWidth(r / 7)
        c.strokeEllipse(in: CGRect(x: x - r * 1.5, y: y - r * 0.9, width: r * 1.8, height: r * 1.8))
        c.restoreGState()
    }

    func frame(_ i: CGImage, identity: Int) throws -> SourceFrame {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let c = try #require(CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: i.width, height: i.height, mipmapped: false)
        d.usage = .shaderRead; d.storageMode = .shared
        let t = try #require(GPU.shared.device.makeTexture(descriptor: d))
        let bytes = try #require(c.data)
        t.replace(region: MTLRegionMake2D(0, 0, i.width, i.height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: i.width * 4)
        return SourceFrame(planes: .rgba(t), width: i.width, height: i.height, identity: identity)
    }

    /// How well a mask fits the ball at a place given from the top left: what both have in common of what either has.
    func fit(_ m: MTLTexture, _ x: Double, _ y: Double, _ r: Double) -> Double {
        var b = [UInt8](repeating: 0, count: m.width * m.height)
        m.getBytes(&b, bytesPerRow: m.width, from: MTLRegionMake2D(0, 0, m.width, m.height), mipmapLevel: 0)
        var both = 0, either = 0
        for j in stride(from: 0, to: m.height, by: 2) { for i in stride(from: 0, to: m.width, by: 2) {
            let dx = Double(i) + 0.5 - x, dy = Double(j) + 0.5 - y, a = dx * dx + dy * dy < r * r, s = b[j * m.width + i] > 127
            if a && s { both += 1 }
            if a || s { either += 1 }
        } }
        return Double(both) / Double(max(1, either))
    }

    @Test func subject() throws {
        let finder = SubjectFinder(), device = GPU.shared.device
        let upright = try Self.picture(640, 360) { Self.ball($0, 200, 200, 110) }, f = try frame(upright, identity: 1)
        let m = try #require(finder.subject(of: f, device: device))
        #expect(m.width == 640 && m.height == 360 && fit(m, 200, 160, 110) > 0.93, "\(fit(m, 200, 160, 110))")
        // Known pictures cost nothing, from any thread.
        let same = Lock()
        DispatchQueue.concurrentPerform(iterations: 8) { i in if finder.subject(of: f, device: device) === m { same.add() } }
        #expect(same.count == 8)

        // Stored lying on its side, as phones do: a quarter turn clockwise shows it upright.
        let lying = try Self.picture(360, 640) { c in c.translateBy(x: 360, y: 0); c.rotate(by: .pi / 2); c.draw(upright, in: CGRect(x: 0, y: 0, width: 640, height: 360)) }
        var turned = try frame(lying, identity: 2)
        turned.turns = 1
        let t = try #require(finder.subject(of: turned, device: device))
        #expect(t.width == 640 && t.height == 360 && fit(t, 200, 160, 110) > 0.93, "\(fit(t, 200, 160, 110))")
        var mirrored = try frame(upright, identity: 3)
        mirrored.mirrored = true
        let r = try #require(SubjectFinder().subject(of: mirrored, device: device))
        #expect(fit(r, 440, 160, 110) > 0.93, "\(fit(r, 440, 160, 110))")

        // An empty wall has no subject, and that is remembered too.
        let empty = SubjectFinder(), wall = try frame(try Self.picture(640, 360) { Self.ball($0, -900, 0, 10) }, identity: 4)
        #expect(!empty.knows(wall) && empty.subject(of: wall, device: device) == nil && empty.knows(wall))
    }

    /// Frames that were looked at ahead get the same masks as those that weren't.
    @Test func subjectsExpected() throws {
        let device = GPU.shared.device, one = SubjectFinder(), other = SubjectFinder()
        let frames = try (0..<8).map { i in try frame(try Self.picture(640, 360) { Self.ball($0, 180 + Double(i) * 12, 200, 100); Self.ball($0, 560, 60 + Double(i) * 4, 34) }, identity: 100 + i) }
        func bytes(_ t: MTLTexture?) -> [UInt8] {
            guard let t else { return [] }
            var b = [UInt8](repeating: 0, count: t.width * t.height)
            t.getBytes(&b, bytesPerRow: t.width, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
            return b
        }
        for (i, f) in frames.enumerated() {
            for g in frames[(i + 1)...].prefix(3) { other.expect(g, device: device) }
            let a = bytes(one.subject(of: f, device: device)), b = bytes(other.subject(of: f, device: device))
            #expect(!a.isEmpty && a == b, "frame \(i)")
        }
    }

    /// A part that is played again gets the masks it had the first time, without a new look at it.
    @Test func subjectsAreKept() async throws {
        let device = GPU.shared.device, finder = SubjectFinder()
        let frames = try (0..<24).map { i in try frame(try Self.picture(640, 360) { Self.ball($0, 180 + Double(i) * 8, 200, 100) }, identity: 200 + i) }
        func bytes(_ t: MTLTexture?) -> [UInt8] {
            guard let t else { return [] }
            var b = [UInt8](repeating: 0, count: t.width * t.height)
            t.getBytes(&b, bytesPerRow: t.width, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
            return b
        }
        let first = frames.map { bytes(finder.subject(of: $0, device: device)) }
        // Those that aren't among the last few are packed by now.
        try await Task.sleep(for: .milliseconds(300))
        for _ in 0..<2 {
            for (i, f) in frames.enumerated() { #expect(finder.knows(f) && !first[i].isEmpty && bytes(finder.subject(of: f, device: device)) == first[i], "frame \(i)") }
        }
    }

    final class Lock: @unchecked Sendable { private let l = NSLock(); private(set) var count = 0; func add() { l.lock(); count += 1; l.unlock() } }
}
