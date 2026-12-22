import AVFoundation
import Accelerate
import Foundation
import Testing
@testable import VFXCore
@testable import VFXEffects
@testable import VFXRender

/// Makes sounds and files to test with, in a temporary folder. Nothing of it is ever heard: players run at volume 0.
enum Studio {
    static let folder: URL = {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("chimeravfx-sound-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        atexit { try? FileManager.default.removeItem(at: Studio.folder) }
        return u
    }()
    /// The decoded sound goes there too, not into the user's caches.
    static let store = SoundStore { folder.appendingPathComponent("Sound", isDirectory: true) }

    // MARK: Signals

    static func tone(_ f: Double, _ seconds: Double, _ level: Double = 0.3, rate: Double = 48_000) -> [Float] {
        let n = Int((seconds * rate).rounded())
        var start = 0.0, step = 2 * Double.pi * f / rate, count = Int32(n), gain = level
        var x = [Double](repeating: 0, count: n), y = [Float](repeating: 0, count: n)
        vDSP_vrampD(&start, &step, &x, 1, vDSP_Length(n))
        vvsin(&x, x, &count)
        vDSP_vsmulD(x, 1, &gain, &x, 1, vDSP_Length(n))
        vDSP_vdpsp(x, 1, &y, 1, vDSP_Length(n))
        return y
    }

    /// Short pulses of 1.5 kHz whose middles lie exactly at the given times.
    static func blips(_ times: [Double], _ seconds: Double, rate: Double = 48_000) -> [Float] {
        var x = [Float](repeating: 0, count: Int((seconds * rate).rounded()))
        for t in times {
            for i in max(0, Int((t - 0.002) * rate))..<min(x.count, Int((t + 0.002) * rate) + 2) {
                let d = Double(i) / rate - t
                if abs(d) < 0.002 { x[i] = Float(0.8 * cos(2 * .pi * 1500 * d) * (0.5 + 0.5 * cos(.pi * d / 0.002))) }
            }
        }
        return x
    }

    /// The same every time.
    static func noise(_ seconds: Double, _ level: Float = 0.2, seed: UInt32 = 1) -> [Float] {
        var x = [Float](repeating: 0, count: Int(seconds * 48_000)), s = seed &* 7919 &+ 17
        for i in x.indices { s = s &* 1_664_525 &+ 1_013_904_223; x[i] = (Float(s >> 8) / 8_388_608 - 1) * level }
        return x
    }

    // MARK: Files

    /// Uncompressed, one row for each channel.
    static func wav(_ name: String, _ channels: [[Float]], rate: Double = 48_000, layout: AudioChannelLayoutTag? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name + ".wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let shape = try #require(AVAudioChannelLayout(layoutTag: layout ?? (channels.count == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo)))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: shape)
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let b = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(channels[0].count)))
        b.frameLength = b.frameCapacity
        for (i, c) in channels.enumerated() { try #require(b.floatChannelData)[i].update(from: c, count: c.count) }
        try file.write(from: b)
        return url
    }

    /// A movie or an M4A with AAC sound, as cameras and other programs make them. `from` cuts off its beginning with an edit list.
    static func movie(_ name: String, _ tracks: [(samples: [Float], start: Double)], picture: Bool, from: Double = 0) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let writer = try AVAssetWriter(outputURL: url, fileType: name.hasSuffix("m4a") ? .m4a : name.hasSuffix("mov") ? .mov : .mp4)
        var inputs: [(AVAssetWriterInput, [CMSampleBuffer])] = []
        for t in tracks {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
            writer.add(input)
            inputs.append((input, [try buffer(t.samples, at: t.start)]))
        }
        var frames: AVAssetWriterInputPixelBufferAdaptor?
        if picture {
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
            writer.add(input)
            frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        }
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: CMTime(seconds: from, preferredTimescale: 48_000))
        for (input, buffers) in inputs {
            for b in buffers {
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                #expect(input.append(b))
            }
            input.markAsFinished()
        }
        if let frames {
            for i in 0..<Int(30 * (tracks.map { $0.start + Double($0.samples.count) / 48_000 }.max() ?? 1)) {
                while !frames.assetWriterInput.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                var p: CVPixelBuffer?
                CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &p)
                #expect(frames.append(try #require(p), withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
            }
            frames.assetWriterInput.markAsFinished()
        }
        await writer.finishWriting()
        #expect(writer.status == .completed, "\(String(describing: writer.error))")
        return url
    }

    private static func buffer(_ x: [Float], at start: Double) throws -> CMSampleBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        var block: CMBlockBuffer?, sample: CMSampleBuffer?
        let bytes = x.count * 4
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        let b = try #require(block)
        CMBlockBufferReplaceDataBytes(with: x, blockBuffer: b, offsetIntoDestination: 0, dataLength: bytes)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: b, formatDescription: format.formatDescription, sampleCount: x.count, presentationTimeStamp: CMTime(seconds: start, preferredTimescale: 48_000), packetDescriptions: nil, sampleBufferOut: &sample)
        return try #require(sample)
    }

    /// Pulses at 0.1 and 0.3 seconds, made by LAME: 24 kHz and one channel, like most synthetic voices. Macs can't write MP3.
    static func mp3() throws -> URL {
        let url = folder.appendingPathComponent("tiny.mp3")
        let text = """
        //OEwAAAAAAAAAAAAEluZm8AAAAPAAAAEwAABFAANzc3NzdCQkJCQk1NTU1NWVlZWVlZZGRkZGRvb29vb3p6enp6hYWFhYWFkJCQkJCbm5ubm6ampqamsrKysrKyvb29vb3IyMjIyNPT09PT3t7e3t7e6enp6en0
        9PT09P//////AAAAAExhdmM2Mi4xMQAAAAAAAAAAAAAAACQDAAAAAAAAAARQCFvJFQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//MkxAAAAANIAAAAAP/n4/5PjOClP8GEAGBYXOAaYV/4FQoEgYnMmD3/5pOq21x1
        //MkxCMAAANIAAAAAOY8TuAwAHsgNOXSaFdGN8BrAxmbJsSBtUxMQU1FMy4xMDBV//MkxEYAAANIAAAAAFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBV//MkxGkAAANIAUAAAFVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBV//MkxIwHyQ6EAYGgAVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVX//3vfF94prN4a//MkxI8GqLrIIYCQAL1BBL+TtbJ4DYHQBJm5Q0AGpOdTeVYYxMNxlaQIIBESsiqt
        //MkxJcAAANIAcAAAOWfMIS+bYiyaG71ISEHGmQGzt+73c6ent6EKv/+/tSxhfZH//MkxLoAAANIAAAAAK3KYOi9IwRH81gDrhAV8MvsmSrbH4vb14C8CE5dneeSRbO8//MkxNwAAANIAAAAAD22xuQC6PLNSFkQ
        sw8+aqrAICMKAmFARJYGoNHgV0fiL//4//MkxNwAAANIAAAAAIlMQU1FMy4xMDBVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBV//MkxNwAAANIAAAAAFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBV
        //MkxNwAAANIAAAAAFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBV//MkxP8RyPXYAU/AAVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//MkxNoK+NKwAYHIAFVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//MkxNEIsKIuOcEYAlVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//MkxNEAAANIAAAAAFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        //MkxNwAAANIAAAAAFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//MkxNwAAANIAAAAAFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//MkxNwAAANIAAAAAFVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        """
        try #require(Data(base64Encoded: text, options: .ignoreUnknownCharacters)).write(to: url)
        return url
    }

    // MARK: Measuring

    /// Where a pulse near a time really is, in samples; nil when there is none.
    static func blip(_ x: [Float], near t: Double) -> Double? {
        let first = max(0, Int((t - 0.012) * 48_000)), final = min(x.count - 200, Int((t + 0.012) * 48_000))
        func fit(_ c: Double) -> Double {
            var sum = 0.0
            for i in max(0, Int(c) - 95)...min(x.count - 1, Int(c) + 96) {
                let d = (Double(i) - c) / 48_000
                if abs(d) < 0.002 { sum += Double(x[i]) * cos(2 * .pi * 1500 * d) * (0.5 + 0.5 * cos(.pi * d / 0.002)) }
            }
            return sum
        }
        guard final > first, let top = (first..<final).max(by: { abs(x[$0]) < abs(x[$1]) }), abs(x[top]) > 0.1 else { return nil }
        var at = Double(top), best = fit(at), step = 0.5
        for d in -20...20 { let v = fit(Double(top + d)); if v > best { best = v; at = Double(top + d) } }
        while step > 0.01 {
            for d in [-step, step] { let v = fit(at + d); if v > best { best = v; at += d } }
            step /= 2
        }
        return at
    }

    /// How strong a frequency is: the amplitude of a sine.
    static func level(_ x: ArraySlice<Float>, _ f: Double) -> Double { let c = part(x, f); return (c.0 * c.0 + c.1 * c.1).squareRoot() }

    private static func part(_ x: ArraySlice<Float>, _ f: Double) -> (Double, Double) {
        let n = x.count, len = vDSP_Length(n)
        var start = 0.0, step = 2 * Double.pi * f / 48_000, count = Int32(n)
        var a = [Double](repeating: 0, count: n), s = a, c = a, w = a, d = a
        vDSP_vrampD(&start, &step, &a, 1, len)
        vvsincos(&s, &c, a, &count)
        vDSP_hann_windowD(&w, len, 0)
        x.withUnsafeBufferPointer { if let p = $0.baseAddress { vDSP_vspdp(p, 1, &d, 1, len) } }
        vDSP_vmulD(d, 1, w, 1, &d, 1, len)
        var re = 0.0, im = 0.0
        vDSP_dotprD(d, 1, c, 1, &re, len)
        vDSP_dotprD(d, 1, s, 1, &im, len)
        return (re * 4 / Double(n), im * 4 / Double(n))
    }

    /// The exact frequency of a tone near `f`, from how its phase goes on.
    static func frequency(_ x: ArraySlice<Float>, near f: Double) -> Double {
        let half = x.count / 2, a = part(x.prefix(half), f), b = part(x.dropFirst(half).prefix(half), f)
        let turn = 2 * Double.pi * f * Double(half) / 48_000
        // Both parts are measured from their own start.
        let phase = atan2(a.1, a.0) - atan2(b.1, b.0) - turn
        let off = phase - 2 * .pi * (phase / (2 * .pi)).rounded()
        return f + off / (2 * .pi) * 48_000 / Double(half)
    }

    static func rms(_ x: ArraySlice<Float>) -> Double {
        var p: Float = 0
        x.withUnsafeBufferPointer { if let b = $0.baseAddress { vDSP_rmsqv(b, 1, &p, vDSP_Length(x.count)) } }
        return Double(p)
    }
    static func dB(_ x: Double) -> Double { 20 * log10(max(1e-9, x)) }
    static func peak(_ x: ArraySlice<Float>) -> Float { x.withUnsafeBufferPointer { vDSP.maximumMagnitude($0) } }
    /// The largest step from one sample to the next: a click stands out.
    static func steepest(_ x: ArraySlice<Float>) -> Float { x.count < 2 ? 0 : peak(vDSP.subtract(x.dropFirst(), x.dropLast())[...]) }
    static func apart(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float { a.count == b.count && !a.isEmpty ? peak(vDSP.subtract(a, b)[...]) : .infinity }
}

@Suite(.serialized) struct SoundTests {
    typealias Sides = (l: [Float], r: [Float])
    let mixer = Mixer(store: Studio.store)
    init() { EffectLibrary.install() }

    func sound(_ url: URL) throws -> [Float] {
        let s = try Studio.store.sound(url)
        return s.samples(from: 0, count: try s.length()).left
    }

    // MARK: Projects

    func clip(_ id: ID, _ file: URL, _ start: Double, _ duration: Double, in sourceIn: Double = 0, lane: Int = 0, speed: Double = 1, _ change: (inout Clip) -> Void = { _ in }) -> Clip {
        var c = Clip(id: id, kind: .audio, name: id, lane: lane, start: start, duration: duration)
        c.media = file.path; c.sourceIn = sourceIn; c.speed = speed
        change(&c)
        return c
    }
    func project(_ clips: [Clip], _ change: (inout Comp) -> Void = { _ in }) throws -> Project {
        var p = Project(id: "sound", name: "Sound", width: 200, height: 100, fps: 30)
        p.edit("main") { $0.magnetic = false; $0.clips = clips; change(&$0) }
        try list(clips, in: &p)
        return p
    }
    /// Adds the files of clips to the project.
    func list(_ clips: [Clip], in p: inout Project) throws {
        for path in Set(clips.compactMap(\.media)) where p.item(path) == nil {
            let length = Double(try Studio.store.sound(URL(fileURLWithPath: path)).length()) / 48_000
            p.media.append(MediaItem(id: path, name: (path as NSString).lastPathComponent, kind: .audio, path: path, duration: length, hasAudio: true))
        }
    }
    func mix(_ p: Project, _ from: Double = 0, _ seconds: Double, comp: ID = "main") -> Sides {
        let x = mixer.mix(p, comp: comp, from: from, count: Int((seconds * 48_000).rounded()))
        return (stride(from: 0, to: x.count, by: 2).map { x[$0] }, stride(from: 1, to: x.count, by: 2).map { x[$0] })
    }
    func effect(_ id: String, _ params: [String: Prop] = [:], preset: String? = nil) throws -> Effect {
        let d = try #require(EffectRegistry.shared[id])
        var all = params
        if let preset { for (k, v) in try #require(d.presets.first { $0.name == preset }).values { all[k] = Prop(v) } }
        return Effect(id: "e", type: id, params: all)
    }
    /// The first seconds of a file through one effect.
    func through(_ e: Effect, _ file: URL, _ seconds: Double, length: Double? = nil) throws -> Sides {
        mix(try project([clip("a", file, 0, length ?? seconds) { $0.effects = [e] }]), 0, seconds)
    }

    // MARK: Files

    @Test func soundStartsExactlyWhereItShould() async throws {
        let times = [0.2, 0.7, 1.3]
        func check(_ url: URL, _ name: String, _ want: [Double], tolerance: Double = 0.1) throws {
            let x = try sound(url)
            for t in want {
                let at = try #require(Studio.blip(x, near: t), "\(name): no pulse near \(t)")
                #expect(abs(at - t * 48_000) < tolerance, "\(name): \(at - t * 48_000) samples off at \(t)")
            }
        }
        for rate in [44_100.0, 48_000, 96_000, 22_050] { try check(try Studio.wav("blips\(Int(rate))", [Studio.blips(times, 1.5, rate: rate)], rate: rate), "WAV at \(rate)", times) }
        let b = Studio.blips(times, 1.5)
        try check(try await Studio.movie("blips.m4a", [(b, 0)], picture: false), "M4A", times)
        try check(try await Studio.movie("blips.mp4", [(b, 0)], picture: true), "MP4", times)
        try check(try await Studio.movie("late.mov", [(b, 0.5)], picture: true), "a track that begins late", times.map { $0 + 0.5 })
        try check(try await Studio.movie("cut.mov", [(b, 0)], picture: true, from: 0.5), "a cut beginning", [0.2, 0.8])
        try check(try Studio.mp3(), "MP3", [0.1, 0.3])
        #expect(try Studio.store.sound(try Studio.mp3()).length() == 19_200)
        #expect(try sound(Studio.folder.appendingPathComponent("blips44100.wav")).count == 72_000)
    }

    @Test func manyChannelsBecomeTwo() async throws {
        // Left, right, middle, bass effects, surrounds: each with a tone of its own.
        let tones = [300.0, 500, 700, 60, 900, 1100], rows = tones.map { Studio.tone($0, 1, 0.1) }
        let s = try Studio.store.sound(try Studio.wav("surround", rows, layout: kAudioChannelLayoutTag_MPEG_5_1_A)).samples(from: 0, count: 48_000)
        let left = tones.map { Studio.level(s.left[...], $0) }, right = tones.map { Studio.level(s.right[...], $0) }
        for (got, want) in zip(left + right, [0.1, 0, 0.0707, 0, 0.0707, 0, 0, 0.1, 0.0707, 0, 0, 0.0707]) { #expect(abs(got - want) < 0.001, "\(left) \(right)") }
        let mono = try Studio.store.sound(try Studio.wav("mono", [Studio.tone(440, 1)])).samples(from: 0, count: 48_000)
        #expect(mono.left == mono.right && abs(Studio.level(mono.left[...], 440) - 0.3) < 0.001)
        // A microphone and the computer's sound in tracks of their own: both are heard.
        let two = try sound(try await Studio.movie("two.mov", [(Studio.tone(440, 1), 0), (Studio.tone(1000, 1, 0.1), 0)], picture: false))
        #expect(abs(Studio.level(two[4800..<43_200], 440) - 0.3) < 0.01 && abs(Studio.level(two[4800..<43_200], 1000) - 0.1) < 0.01)
    }

    @Test func soundThatIsNotDecodedYet() throws {
        let x = Studio.noise(20, seed: 5), url = try Studio.wav("long", [x])
        let s = try Studio.store.sound(url), a = Stereo(4800)
        // Asked from the end, before anything is there: silence, and it says so. A moment later it is there.
        var asked = 0
        while !s.read(19 * 48_000, 4800, a.l, a.r, wait: false) {
            #expect(a.l.peak(4800) == 0)
            asked += 1
            usleep(1000)
        }
        #expect(asked < 5000)
        #expect(Studio.apart(Array(UnsafeBufferPointer(start: a.l, count: 4800))[...], x[(19 * 48_000)..<(19 * 48_000 + 4800)]) == 0)
        // Waiting gives everything, also around the ends.
        let all = s.samples(from: -100, count: x.count + 200).left
        #expect(Studio.peak(all[..<100]) == 0 && Studio.peak(all[(x.count + 100)...]) == 0 && Studio.apart(all[1000..<(x.count - 1000)], x[900..<(x.count - 1100)]) == 0)
        // Opened again, it comes from the file that was kept.
        let again = SoundStore { Studio.folder.appendingPathComponent("Sound", isDirectory: true) }
        for _ in 0..<500 where !s.isComplete { usleep(2000) }
        #expect(s.isComplete)
        #expect(try again.sound(url).samples(from: 480_000, count: 100).left == Array(x[480_000..<480_100]))
        // Files that aren't sound say what to do.
        let text = Studio.folder.appendingPathComponent("notes.wav")
        try Data("not a sound".utf8).write(to: text)
        #expect(throws: CommandError.self) { try Studio.store.sound(text).length() }
        #expect(throws: CommandError.self) { try Studio.store.sound(Studio.folder.appendingPathComponent("gone.wav")) }
    }

    @Test func theCacheDropsTheOldest() throws {
        let place = Studio.folder.appendingPathComponent("Small", isDirectory: true), files = try (0..<3).map { try Studio.wav("part\($0)", [Studio.noise(3, seed: UInt32($0) + 20)]) }
        // Room for two: each takes 1.2 MB.
        for (i, f) in files.enumerated() {
            try autoreleasepool {
                _ = try SoundStore(limit: 2_900_000) { place }.sound(f).samples(from: 0, count: 144_000)
                for k in try FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil) {
                    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(i - 10))], ofItemAtPath: k.path)
                }
            }
        }
        // Files that are still being used stay.
        usleep(50_000)
        let store = SoundStore(limit: 2_900_000) { place }
        store.clean(now: true)
        store.waitForCleaning()
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.path).filter { $0.hasSuffix("pcm") }.count == 2)
    }
}

// MARK: Mixing

extension SoundTests {
    typealias S = Studio

    @Test func clipsPlayTheirPartOfTheFile() throws {
        let x = S.noise(4), url = try S.wav("noise", [x])
        let m = mix(try project([clip("a", url, 2, 1, in: 0.5)]), 0, 4).l
        // It comes in within 3 ms before its start and is exact from there on.
        #expect(S.peak(m[..<95_856]) == 0 && S.peak(m[144_000...]) == 0)
        #expect(S.apart(m[96_000..<143_856], x[24_000..<71_856]) == 0)
        // Behind the end of the file, and before its beginning, there is silence.
        let long = mix(try project([clip("a", url, 1, 6, in: 3)]), 0, 7).l
        #expect(S.apart(long[48_000..<95_000], x[144_000..<191_000]) == 0 && S.peak(long[96_000...]) == 0)
        let early = mix(try project([clip("a", url, 0, 2, in: -1)]), 0, 2).l
        #expect(S.peak(early[..<48_000]) == 0 && S.apart(early[48_100..<95_000], x[100..<47_000]) == 0)
        #expect(mixer.mix(try project([]), comp: "main", from: 0, count: 100) == [Float](repeating: 0, count: 200))
        #expect(mixer.mix(try project([]), comp: "nothing", from: .nan, count: 1).count == 2)
        // A missing file is silent.
        var gone = try project([clip("a", url, 0, 1)])
        gone.media[0].path = "/nowhere/gone.wav"
        #expect(S.peak(mix(gone, 0, 1).l[...]) == 0)
    }

    @Test func howItIsCutIntoBlocksDoesNotMatter() throws {
        let url = try S.wav("noise", [S.noise(4)])
        let p = try project([
            clip("a", url, 0.1, 2) { $0.effects = [try! effect("reverb"), try! effect("echo")] },
            clip("b", url, 0.4, 1.5, in: 1, lane: 1, speed: 1.5),
            clip("c", url, 0.9, 1.5, lane: 2) { $0.props["volume"] = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 100)]); $0.effects = [try! effect("pitch")] },
        ])
        let whole = mixer.mix(p, comp: "main", from: 0, count: 120_000), sizes = [1, 480, 1023, 4096, 10_000, 333, 48_000]
        let other = Mixer(store: S.store)
        var parts: [Float] = [], i = 0, k = 0
        while i < 120_000 {
            let n = min(sizes[k % sizes.count], 120_000 - i)
            parts += other.mix(p, comp: "main", from: Double(i) / 48_000, count: n)
            i += n
            k += 1
        }
        #expect(S.apart(parts[...], whole[...]) == 0)
        // From the middle on, what came before is caught up on. Reverbs ring for longer than that, but not so that it is heard.
        let late = Mixer(store: S.store).mix(p, comp: "main", from: 1.7, count: 24_000)
        #expect(S.apart(late[...], whole[163_200..<211_200]) < 2e-4)
    }

    @Test func speedKeepsThePitchOrChangesIt() throws {
        let url = try S.wav("tone", [S.tone(440, 6)]), beats = try S.wav("beats", [S.blips([0.5, 1, 1.5, 2, 2.5], 3)])
        for s in [0.5, 2.0] {
            let end = Int(192_000 / s)
            let x = mix(try project([clip("a", url, 0, 4 / s, speed: s)]), 0, 4 / s + 0.2).l
            #expect(abs(S.frequency(x[12_000..<60_000], near: 440) - 440) < 0.2)
            #expect(abs(S.level(x[12_000..<60_000], 440) - 0.3) < 0.01)
            #expect(S.rms(x[(end - 4800)..<(end - 200)]) > 0.2 && S.peak(x[end...]) == 0)
            let v = mix(try project([clip("a", url, 0, 4 / s, speed: s) { $0.keepPitch = false }]), 0, 4 / s + 0.2).l
            #expect(abs(S.frequency(v[12_000..<60_000], near: 440 * s) - 440 * s) < 0.01)
            #expect(abs(S.level(v[12_000..<60_000], 440 * s) - 0.3) < 0.001)
            #expect(S.rms(v[(end - 4800)..<(end - 200)]) > 0.2 && S.peak(v[end...]) == 0)
            // Beats stay where they belong.
            let b = mix(try project([clip("a", beats, 0, 3 / s, speed: s)]), 0, 3 / s).l
            for t in [0.5, 1, 1.5, 2, 2.5] { #expect(abs(try #require(S.blip(b, near: t / s)) - t / s * 48_000) < 100, "speed \(s), \(t)") }
        }
    }

    @Test func backwardsAndAlongACurve() throws {
        let x = S.noise(4), url = try S.wav("noise", [x])
        let back = mix(try project([clip("a", url, 0, 1, in: 0.5) { $0.reversed = true }]), 0, 1).l
        #expect(S.apart(back[200..<47_800], Array(x[24_000..<72_000].reversed())[200..<47_800]) == 0)
        // One second forwards from 1, half a second standing still, half a second backwards at double speed.
        let tone = try S.wav("tone", [S.tone(440, 6)])
        let p = try project([clip("a", tone, 0, 2) { $0.props["timeRemap"] = Prop(0, keys: [Keyframe(0, 1), Keyframe(1, 2), Keyframe(1.5, 2), Keyframe(2, 1)]) }])
        let m = mix(p, 0, 2).l
        #expect(abs(S.frequency(m[4800..<43_200], near: 440) - 440) < 0.01 && abs(S.level(m[4800..<43_200], 440) - 0.3) < 0.001)
        #expect(S.peak(m[49_000..<71_000]) == 0)
        #expect(abs(S.frequency(m[74_000..<94_000], near: 880) - 880) < 0.01)
        #expect(S.steepest(m[200...]) < S.steepest(S.tone(880, 0.1)[...]) * 1.3)
    }

    @Test func volumePanAndFades() throws {
        let x = S.tone(440, 6), url = try S.wav("tone", [x])
        func one(_ props: [String: Prop]) throws -> Sides { mix(try project([clip("a", url, 0, 2) { $0.props = props }]), 0, 2) }
        #expect(S.apart(try one(["volume": 50]).l[200..<90_000], vDSP.multiply(0.5, x)[200..<90_000]) < 1e-6)
        // Wherever it is, a sound on both sides is equally loud. In the middle nothing changes.
        for pan in [-100.0, -40, 0, 25, 100] {
            let s = try one(["pan": Prop(.number(pan))]), l = S.level(s.l[4800..<52_800], 440), r = S.level(s.r[4800..<52_800], 440)
            #expect(abs(l * l + r * r - 0.18) < 0.001, "\(pan)")
            #expect(pan < 0 ? l > r : pan > 0 ? r > l : l == r)
            if abs(pan) == 100 { #expect(min(l, r) < 1e-6) }
        }
        // Keyframes and expressions run smoothly.
        let half = (0..<96_000).map { x[$0] * Float($0) / 96_000 }
        #expect(S.apart(try one(["volume": Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 100)])]).l[200..<95_000], half[200..<95_000]) < 1e-4)
        let swing = (0..<96_000).map { (i: Int) -> Float in x[i] * Float(0.5 + 0.4 * sin(Double(i) / 48_000 * 9)) }
        #expect(S.apart(try one(["volume": Prop(100, expression: "50 + 40 * Math.sin(time * 9)")]).l[200..<95_000], swing[200..<95_000]) < 1e-3)
        // A fade is 3 dB down in its middle.
        let f = try one(["fadeIn": 1, "fadeOut": 0.5]).l
        func around(_ i: Int) -> Double { S.rms(f[(i - 480)..<(i + 480)]) / S.rms(x[(i - 480)..<(i + 480)]) }
        #expect(abs(around(24_000) - 0.707) < 0.02 && abs(around(60_000) - 1) < 0.001 && abs(around(84_000) - 0.707) < 0.03 && S.peak(f[95_900...]) < 0.01)
    }

    @Test func transitionsCrossfade() throws {
        let a = try S.wav("tone", [S.tone(440, 6)]), b = try S.wav("high", [S.tone(1100, 6)])
        for (align, first, last) in [(Transition.Align.center, 1.5, 2.5), (.start, 2, 3), (.end, 1, 2)] {
            let p = try project([clip("a", a, 0, 2, in: 1), clip("b", b, 2, 2, in: 1) { $0.transitionIn = Transition(type: "dissolve", duration: 1, align: align) }])
            let m = mix(p, 0, 4).l
            func levels(_ t: Double) -> (Double, Double) { let i = Int(t * 48_000); return (S.level(m[(i - 1200)..<(i + 1200)], 440), S.level(m[(i - 1200)..<(i + 1200)], 1100)) }
            let before = levels(first - 0.05), middle = levels((first + last) / 2), after = levels(last + 0.05)
            #expect(before.0 > 0.29 && before.1 < 0.005 && after.0 < 0.005 && after.1 > 0.29, "\(align) \(before) \(after)")
            #expect(abs(middle.0 - 0.212) < 0.01 && abs(middle.1 - 0.212) < 0.01, "\(align) \(middle)")
            // Different sounds are as loud together as each of them alone.
            for t in stride(from: first + 0.1, to: last, by: 0.1) { let l = levels(t); #expect(abs((l.0 * l.0 + l.1 * l.1).squareRoot() - 0.3) < 0.015) }
        }
    }

    @Test func cutsDoNotClick() throws {
        let url = try S.wav("tone", [S.tone(440, 6)])
        // Jumps to another place in the wave, in the middle of it, also without anything of the file to spare. The wave itself has
        // steps of 0.017, a click here would have one of up to 0.6.
        for (first, second) in [(0.3, 2.10037), (0.3, 0), (5, 1)] {
            let m = mix(try project([clip("a", url, 0.5, 1, in: first), clip("b", url, 1.5, 1, in: second)]), 0, 3).l
            #expect(S.steepest(m[...]) < 0.045, "\(first) \(second): \(S.steepest(m[...]))")
            #expect(S.rms(m[71_800..<72_200]) > 0.1)
        }
        // Cutting without changing anything can't be heard at all.
        let noise = try S.wav("noise", [S.noise(4)])
        for props in [[:], ["volume": Prop(100, keys: [Keyframe(0, 20), Keyframe(2, 100)])]] as [[String: Prop]] {
            var p = try project([clip("a", noise, 0, 2, in: 0.5) { $0.props = props; $0.effects = [try! effect("reverb")] }])
            let whole = mix(p, 0, 2.5).l
            #expect(Timeline.blade("a", at: 0.7, comp: "main", in: &p) != nil && Timeline.blade("a", at: 0.31, comp: "main", in: &p) != nil)
            #expect(p.mainComp.clips.count == 3)
            #expect(S.apart(mix(p, 0, 2.5).l[...], whole[...]) < 1e-5)
        }
    }

    @Test func compositionsInCompositions() throws {
        let x = S.noise(4), noise = try S.wav("noise", [x]), tone = try S.wav("tone", [S.tone(440, 6)])
        let inside = [clip("a", noise, 0, 1), clip("b", tone, 1, 2)]
        func outer(_ change: (inout Clip) -> Void = { _ in }) throws -> Project {
            var c = Clip(id: "c", kind: .comp, name: "c", start: 0.5, duration: 2)
            c.comp = "inner"
            change(&c)
            var p = try project([c])
            var inner = Comp(id: "inner", name: "Inner", width: 200, height: 100, fps: 30)
            inner.magnetic = false
            inner.clips = inside
            p.comps.append(inner)
            try list(inside, in: &p)
            return p
        }
        let alone = mix(try outer(), 0, 3, comp: "inner").l
        #expect(S.apart(alone[200..<47_000], x[200..<47_000]) == 0)
        let half = mix(try outer { $0.props["volume"] = 50; $0.sourceIn = 0.25 }, 0, 3).l
        #expect(S.apart(half[24_200..<110_000], vDSP.multiply(0.5, alone[12_200..<98_000])[...]) < 1e-6)
        let fast = mix(try outer { $0.speed = 2; $0.duration = 1.5 }, 0, 2).l
        #expect(abs(S.frequency(fast[52_000..<90_000], near: 440) - 440) < 0.2 && S.level(fast[52_000..<90_000], 440) > 0.28)
        // One that contains itself ends somewhere.
        var ring = try outer()
        var again = Clip(id: "d", kind: .comp, name: "d", start: 0, duration: 2)
        again.comp = "main"
        ring.comps[1].clips.append(again)
        #expect(S.rms(mix(ring, 0, 2).l[...]) > 0.01)
    }

    @Test func whoIsHeard() throws {
        let tones = [300.0, 500, 700, 900], files = try tones.map { try S.wav("tone\(Int($0))", [S.tone($0, 1, 0.1)]) }
        func heard(_ change: (inout Comp) -> Void) throws -> [Double] {
            let p = try project(files.enumerated().map { i, f in clip("c\(i)", f, 0, 1, lane: i) }, change), m = mix(p, 0, 1).l
            return tones.filter { S.level(m[4800..<43_200], $0) > 0.05 }
        }
        #expect(try heard { _ in } == tones)
        #expect(try heard { $0.clips[1].muted = true } == [300, 700, 900])
        #expect(try heard { $0.clips[1].enabled = false } == [300, 700, 900])
        #expect(try heard { $0.lanes[2] = Lane(muted: true) } == [300, 500, 900])
        #expect(try heard { $0.clips[3].solo = true } == [900])
        #expect(try heard { $0.clips[3].solo = true; $0.clips[0].solo = true; $0.clips[0].enabled = false } == [900])
        // A video is heard when it has sound, and a picture never.
        #expect(try heard { $0.clips[0].kind = .video; $0.clips[1].kind = .image } == [300, 700, 900])
    }

    @Test func theSumDoesNotClip() throws {
        let url = try S.wav("tone", [S.tone(440, 6)]), x = S.tone(440, 6)
        func stack(_ n: Int) throws -> [Float] { mix(try project((0..<n).map { clip("c\($0)", url, 0, 2, lane: $0) }), 0, 2).l }
        // Under -1 dB nothing is changed.
        #expect(S.apart(try stack(2)[200..<90_000], vDSP.multiply(2, x)[200..<90_000]) < 1e-6)
        let loud = try stack(10)
        #expect(S.peak(loud[...]) <= 0.98 && S.level(loud[9600..<57_600], 440) > 0.9)
        // Turned down as a whole, not cut off.
        for k in [2.0, 3, 5] { #expect(S.level(loud[9600..<57_600], 440 * k) < 0.003) }
    }
}
