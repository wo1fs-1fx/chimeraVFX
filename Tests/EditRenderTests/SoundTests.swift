import Accelerate
import AVFoundation
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import os
import Testing

/// Makes sounds and files to test with, in a temporary folder. Nothing of it is ever heard: players run at volume 0.
enum Studio {
    static let folder: URL = {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("chimeraedit-sound-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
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
        // (Made once: every sound needs a name of its own.)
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

    /// A movie or an M4A with AAC sound, as cameras and other programs make them. Only a MOV can have a picture. `from` cuts off its
    /// beginning with an edit list.
    static func movie(_ name: String, _ tracks: [(samples: [Float], start: Double)], picture: Bool, from: Double = 0, streams: Bool = false) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let writer = try AVAssetWriter(outputURL: url, fileType: name.hasSuffix("m4a") ? .m4a : name.hasSuffix("mov") ? .mov : .mp4)
        writer.shouldOptimizeForNetworkUse = streams
        var inputs: [(AVAssetWriterInput, [CMSampleBuffer])] = []
        for t in tracks {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
            writer.add(input)
            inputs.append((input, [try buffer(t.samples, at: t.start)]))
        }
        if picture {
            // Uncompressed: starting an encoder takes seconds.
            let frames = try (0..<Int(30 * (tracks.map { $0.start + Double($0.samples.count) / 48_000 }.max() ?? 1))).map(frame)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: frames[0].formatDescription)
            writer.add(input)
            inputs.append((input, frames))
        }
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: CMTime(seconds: from, preferredTimescale: 48_000))
        for (input, buffers) in inputs {
            for b in buffers {
                for _ in 0..<5000 where !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                #expect(input.append(b))
            }
            input.markAsFinished()
        }
        await writer.finishWriting()
        #expect(writer.status == .completed, "\(String(describing: writer.error))")
        return url
    }

    /// Channels of sound as AAC, once as macOS writes it, and once with every ninth packet filled up until macOS doesn't take it any more, like some that FFmpeg writes for voices.
    static func packets(_ name: String, _ channels: [[Float]], rate: Double) async throws -> (plain: URL, large: URL) {
        let plain = folder.appendingPathComponent(name + ".m4a"), large = folder.appendingPathComponent(name + " large.m4a"), n = channels[0].count
        try autoreleasepool {
            let f = try AVAudioFile(forWriting: plain, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels.count, AVEncoderBitRateKey: 48_000 * channels.count], commonFormat: .pcmFormatFloat32, interleaved: false)
            let b = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(n)))
            b.frameLength = AVAudioFrameCount(n)
            for (c, x) in channels.enumerated() { b.floatChannelData?[c].update(from: x, count: n) }
            try f.write(from: b)
        }
        let asset = AVURLAsset(url: plain), track = try #require(try await asset.loadTracks(withMediaType: .audio).first), format = try await track.load(.formatDescriptions).first
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        let writer = try AVAssetWriter(outputURL: large, fileType: .m4a), input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
        reader.add(output); writer.add(input)
        #expect(reader.startReading() && writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var k = 0
        while let b = output.copyNextSampleBuffer() {
            guard b.numSamples > 0, let all = try b.dataBuffer?.dataBytes() else { continue }
            var bytes: [UInt8] = [], about: [AudioStreamPacketDescription] = [], block: CMBlockBuffer?, new: CMSampleBuffer?
            for p in try b.audioStreamPacketDescriptions() {
                let one = [UInt8](all[Int(p.mStartOffset)..<Int(p.mStartOffset) + Int(p.mDataByteSize)])
                k += 1
                let x = k % 9 == 0 ? filled(one, 5 * channels.count) : one
                about.append(AudioStreamPacketDescription(mStartOffset: Int64(bytes.count), mVariableFramesInPacket: 0, mDataByteSize: UInt32(x.count)))
                bytes += x
            }
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            let data = try #require(block)
            CMBlockBufferReplaceDataBytes(with: bytes, blockBuffer: data, offsetIntoDestination: 0, dataLength: bytes.count)
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: try #require(b.formatDescription), sampleCount: about.count, presentationTimeStamp: b.presentationTimeStamp, packetDescriptions: about, sampleBufferOut: &new)
            let s = try #require(new)
            CMPropagateAttachments(b, destination: s)
            for _ in 0..<5000 where !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            #expect(input.append(s))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed, "\(String(describing: writer.error))")
        return (plain, large)
    }

    /// A packet of AAC with pieces of nothing before its end, 270 bytes each.
    private static func filled(_ packet: [UInt8], _ pieces: Int) -> [UInt8] {
        var bits = packet.flatMap { b in (0..<8).map { b >> (7 - $0) & 1 } }
        while bits.last == 0 { bits.removeLast() }
        bits.removeLast(3)
        for _ in 0..<pieces { bits += [1, 1, 0] + [UInt8](repeating: 1, count: 12) + [UInt8](repeating: 0, count: 269 * 8) }
        bits += [1, 1, 1]
        while bits.count % 8 != 0 { bits.append(0) }
        return stride(from: 0, to: bits.count, by: 8).map { i in bits[i..<i + 8].reduce(0) { $0 << 1 | $1 } }
    }

    /// A small picture, one of thirty a second.
    private static func frame(_ i: Int) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?, format: CMFormatDescription?, sample: CMSampleBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        let p = try #require(pixels)
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: p, formatDescriptionOut: &format)
        var time = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(value: CMTimeValue(i), timescale: 30), decodeTimeStamp: .invalid)
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: p, formatDescription: try #require(format), sampleTiming: &time, sampleBufferOut: &sample)
        return try #require(sample)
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

    /// The loudest 10 ms of what is above 3 kHz, in decibels: where a low tone crackles.
    static func crackle(_ x: ArraySlice<Float>) -> Double {
        let a = exp(-2 * Double.pi * 3000 / 48_000), section = [a, -a, 0, -a, 0]
        guard var high = vDSP.Biquad(coefficients: section + section + section + section, channelCount: 1, sectionCount: 4, ofType: Float.self) else { return .infinity }
        let y = high.apply(input: Array(x))
        return dB(stride(from: 480, to: y.count - 480, by: 240).map { rms(y[$0..<($0 + 480)]) }.max() ?? 0)
    }

    /// Every second sample: the left ones (0) or the right ones (1) of pairs.
    static func side(_ k: Int, of x: [Float]) -> [Float] {
        let n = x.count / 2
        return [Float](unsafeUninitializedCapacity: n) { out, count in
            x.withUnsafeBufferPointer { if let a = $0.baseAddress, let b = out.baseAddress { vDSP_mmov(a + k, b, 1, vDSP_Length(n), 2, 1) } }
            count = n
        }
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
        return (S.side(0, of: x), S.side(1, of: x))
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
        try check(try await Studio.movie("blips.mp4", [(b, 0)], picture: false), "MP4", times)
        try check(try await Studio.movie("blips.mov", [(b, 0)], picture: true), "MOV", times)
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

    /// What is damaged or missing is silent (some hundredths of a second here), and all the rest is heard, in its place. macOS' reader gives up many seconds before it.
    @Test func damagedSounds() async throws {
        // Noise in the first half of every second.
        var x = Studio.noise(60)
        for i in x.indices where i % 48_000 >= 24_000 { x[i] = 0 }
        let url = try await Studio.movie("whole.m4a", [(x, 0)], picture: false, streams: true), whole = try Data(contentsOf: url)
        let from = try #require(whole.range(of: Data("mdat".utf8))).upperBound, body = whole.count - from
        func listen(_ u: URL, from: Double = 0) throws -> [Float] {
            var all: [Float] = []
            try MediaReading.sound(MediaItem(id: "m", name: "m", kind: .audio, path: u.path), project: "p", rate: 48_000, from: from) { all.append(contentsOf: $0); return true }
            return all
        }
        /// The seconds in which it isn't heard as it should be.
        func wrong(_ x: [Float], _ seconds: Int = 60) -> [Int] {
            (0..<seconds).filter { s in
                let a = s * 48_000
                return x.count < a + 38_400 || Studio.rms(x[(a + 9600)..<(a + 14_400)]) < 0.05 || Studio.rms(x[(a + 33_600)..<(a + 38_400)]) > 0.01
            }
        }
        #expect(try wrong(listen(url)) == [] && wrong(sound(url)) == [])
        // Who listens from the middle on gets nothing before it.
        let half = try listen(url, from: 30)
        #expect(abs(half.count - 30 * 48_000) < 3000 && wrong(half, 29) == [], "\(half.count), \(wrong(half, 29))")

        let cut = Studio.folder.appendingPathComponent("cut.m4a"), holes = Studio.folder.appendingPathComponent("holes.m4a")
        try whole.prefix(from + body * 6 / 10).write(to: cut)
        var d = whole
        for part in [204, 504, 804] { let a = from + body * part / 1000; d.replaceSubrange(a..<a + 1000, with: Data(count: 1000)) }
        try d.write(to: holes)
        // How long it is, is how much of it is there, and people are told.
        let short = try MediaProbe.inspect(cut), full = try MediaProbe.inspect(url), odd = try MediaProbe.inspect(holes)
        #expect(abs(short.duration - 36) < 1.5 && abs(full.duration - 60) < 0.1 && odd.duration == full.duration, "\(short.duration), \(full.duration)")
        #expect(MediaProbe.flaw(short, project: "p")?.contains("“cut.m4a” is cut off: only its first 3") ?? false)
        #expect(MediaProbe.flaw(full, project: "p") == nil && MediaProbe.flaw(odd, project: "p") == nil)
        // 36 seconds are there of the first one, and the second one is damaged at 12, 30 and 48.
        for (who, listen) in [("player", sound), ("listener", { try listen($0) })] as [(String, (URL) throws -> [Float])] {
            let (short, some) = (try wrong(listen(cut)), try wrong(listen(holes)))
            #expect((35...36).contains(short.first ?? 0), "\(who): \(short)")
            #expect(some.allSatisfy { [12, 30, 48].contains($0) }, "\(who): \(some)")
        }
        // Damaged in the first seconds, where everybody begins to listen: the rest comes, whatever is asked for first.
        for (i, second) in [0, 3, 6].enumerated() {
            var d = whole
            let a = from + body * (second * 1000 + 400) / 60_000, early = Studio.folder.appendingPathComponent("early\(i).m4a")
            d.replaceSubrange(a..<a + 1000, with: Data(count: 1000))
            try d.write(to: early)
            let s = try Studio.store.sound(early), n = DecodedSound.chunk
            #expect(within(30) { for c in [0, 1, 2, 1, 3] { _ = s.samples(from: c * n, count: n) } }, "damaged at \(second) s")
            let some = s.isComplete || within(30, { _ = s.samples(from: 0, count: 60 * 48_000) }) ? wrong(s.samples(from: 0, count: 60 * 48_000).left) : [-1]
            #expect(some.allSatisfy { $0 == second }, "damaged at \(second) s: \(some)")
            // The same for who only passes through.
            let (kept, passed) = (try Waveforms.make(s), try Waveforms.make(SoundStore { Studio.folder.appendingPathComponent("Passed", isDirectory: true) }.sound(early), keeps: false))
            // (How much of the second with the damage is lost isn't the same every time.)
            let off = zip(kept.peaks, passed.peaks).enumerated().filter { abs($0.element.0 - $0.element.1) > 0.02 }.map { Double($0.offset) / Waveform.rate }
            #expect(kept.peaks.count == passed.peaks.count && off.allSatisfy { abs($0 - Double(second) - 0.5) < 1 }, "damaged at \(second) s: \(off)")
        }
    }

    /// FFmpeg writes packets that are larger than macOS takes, mostly for voices. Nothing is damaged there, so nothing is silent: not for the player, and not for those who look for pauses.
    @Test func packetsThatMacOSRefuses() async throws {
        /// Quiet in the second half of every 30,000 samples.
        func spoken(_ x: [Float]) -> [Float] { x.indices.map { $0 % 30_000 < 15_000 ? x[$0] : 0 } }
        for (name, rate, channels) in [("small voice", 22_050.0, [Studio.noise(9)]), ("song", 44_100.0, [Studio.noise(9, seed: 5), Studio.noise(9, seed: 6)])] {
            let (plain, large) = try await Studio.packets(name, channels.map(spoken), rate: rate), t = try SoundTracks(large), track = try #require(t.tracks.first)
            #expect(track.packets?.channels == channels.count)
            let (a, b) = (try Studio.store.sound(plain), try Studio.store.sound(large)), n = try a.length()
            #expect(abs(try b.length() - n) < 100)
            let (x, y) = (a.samples(from: 0, count: n), b.samples(from: 0, count: n))
            for (x, y) in [(x.left, y.left), (x.right, y.right)] {
                let off = zip(x, y).map { abs($0 - $1) }
                #expect((off.max() ?? 1) < 0.002, "\(name): \(off.max() ?? 1) at \((off.firstIndex { $0 >= 0.002 } ?? 0)) of \(n)")
            }
            func listen(_ u: URL, _ rate: Double) throws -> [Float] { try MediaReading.sound(MediaItem(id: "m", name: "m", kind: .audio, path: u.path), project: "p", rate: rate) }
            for rate in [16_000, 22_050, 48_000.0] {
                let (x, y) = (try listen(plain, rate), try listen(large, rate)), n = Int(rate / 20)
                let loud = [x, y].map { x in stride(from: 0, to: x.count - n, by: n).map { Studio.rms(x[$0..<$0 + n]) } }, off = zip(loud[0], loud[1]).map { abs($0 - $1) }.max() ?? 1
                #expect(abs(x.count - y.count) < 100 && off < 0.2 * (loud[0].max() ?? 0), "\(name) at \(rate): \(off) of \(loud[0].max() ?? 0), \(x.count) and \(y.count)")
            }
        }
    }

    /// Whether something ends in time. (What hangs would hold up all the others.)
    private func within(_ seconds: Double, _ work: @escaping @Sendable () -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { work(); done.signal() }
        return done.wait(timeout: .now() + seconds) == .success
    }

    /// A few seconds out of a long recording don't have all of it decoded, unless somebody plays it; and what is the same on both sides is written once.
    @Test func onlyWhatIsNeededIsDecoded() throws {
        let place = Studio.folder.appendingPathComponent("Part", isDirectory: true), f = try Studio.wav("long part", [Studio.noise(120)])
        func size() throws -> Int { try FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil).reduce(0) { try $0 + ($1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize ?? 0) } }
        let store = SoundStore { place }, s = try store.sound(f), part = s.samples(from: 960_000, count: 48_000)
        // How loud it is from start to end is found out on the way through it.
        let wave = try Waveforms.make(s, keeps: false)
        usleep(300_000)
        #expect(!s.isComplete && part.left == part.right && wave.peaks.count == 24_000)
        // (Three pieces of half a megabyte. macOS fills gaps of less than 16 MB in a file, so a short sound would take as much as with both sides.)
        #expect(try size() < 6 << 20)
        s.goOn()
        for _ in 0..<400 where !s.isComplete { usleep(10_000) }
        #expect(s.isComplete && s.samples(from: 960_000, count: 48_000) == part)
        #expect(try size() < 26 << 20)
        for keeps in [true, false] { #expect(try Waveforms.make(s, keeps: keeps).peaks == wave.peaks && Waveforms.make(s, keeps: keeps).levels == wave.levels) }
        // The next one finds what the one before has decoded, also when that didn't get to the end.
        let two = try Studio.wav("two sides", [Studio.noise(60, seed: 7), Studio.noise(60, seed: 8)])
        let x = try SoundStore { place }.sound(two).samples(from: 960_000, count: 48_000)
        usleep(200_000)
        let later = try SoundStore { place }.sound(two)
        #expect(later.samples(from: 960_000, count: 48_000) == x && x.left != x.right)
        let there = try Waveforms.make(later, keeps: false)
        #expect(try there.peaks == Waveforms.make(later).peaks)
    }

    /// A film cut out of one long recording: what is wanted next lies behind what the reader has just done. It has to get past that, and not begin before it again and again.
    @Test func theReaderGetsPastWhatIsDone() throws {
        let place = Studio.folder.appendingPathComponent("Cuts", isDirectory: true), x = Studio.noise(120, seed: 41), s = try SoundStore { place }.sound(try Studio.wav("cuts", [x])), c = DecodedSound.chunk
        for (first, then) in [(10, 12), (25, 26), (33, 36), (20, 18)] {
            // (That one, the one after it, and the one before: then the reader stands before the first again. A moment later it is written down that they are there.)
            _ = s.samples(from: first * c + 100, count: 100)
            usleep(250_000)
            let done = DispatchSemaphore(value: 0), got = OSAllocatedUnfairLock(initialState: [Float]())
            DispatchQueue.global().async { let part = s.samples(from: then * c + 100, count: 4_800).left; got.withLock { $0 = part }; done.signal() }
            guard done.wait(timeout: .now() + 10) == .success else { Issue.record("\(then) never comes after \(first)"); return }
            #expect(got.withLock { $0 } == Array(x[(then * c + 100)..<(then * c + 4_900)]))
        }
    }

    /// A clip in a group sounds as it does without the group from the first time on: nothing is left out because it isn't decoded yet, and what isn't needed stays undecoded.
    @Test func groupsWaitForTheirSound() throws {
        let x = S.noise(120, seed: 42), f = try S.wav("grouped", [x]), store = SoundStore { Studio.folder.appendingPathComponent("Grouped", isDirectory: true) }, mixer = Mixer(store: store)
        var c = Clip(id: "c", kind: .comp, name: "c", start: 0.5, duration: 6)
        c.comp = "inner"
        var p = try project([c]), inner = Comp(id: "inner", name: "Inner", width: 200, height: 100, fps: 30)
        inner.magnetic = false
        inner.clips = [clip("a", f, 0, 10, in: 40)]
        p.comps.append(inner)
        try list(inner.clips, in: &p)
        let got = S.side(0, of: mixer.mix(p, comp: "main", from: 0, count: 7 * 48_000)), from = 40 * 48_000
        #expect(S.apart(got[25_000..<300_000], x[(from + 1_000)..<(from + 276_000)]) < 1e-6)
        #expect(try !store.sound(f).isComplete)
    }

    /// An app and a server that have the same recording open: neither forgets, or does again, what the other one has done.
    @Test func programsShareWhatIsDecoded() throws {
        let place = Studio.folder.appendingPathComponent("Shared", isDirectory: true), f = try Studio.wav("shared", [Studio.noise(120, seed: 31), Studio.noise(120, seed: 32)])
        let one = SoundStore { place }, first = try one.sound(f), begin = first.samples(from: 0, count: 4_800)
        usleep(200_000)
        // The other one has decoded all of it, while the first still has it open.
        let two = SoundStore { place }, second = try two.sound(f)
        #expect(second.samples(from: 0, count: 4_800) == begin)
        second.goOn()
        for _ in 0..<400 where !second.isComplete { usleep(10_000) }
        #expect(second.isComplete && !first.isComplete)
        let part = second.samples(from: 2_400_000, count: 48_000)
        // It is taken from there: the recording itself is gone.
        try FileManager.default.moveItem(at: f, to: f.appendingPathExtension("away"))
        #expect(first.samples(from: 2_400_000, count: 48_000) == part && part.left != part.right)
        try FileManager.default.moveItem(at: f.appendingPathExtension("away"), to: f)
        // And what the first one writes down says nothing about the rest.
        let long = try Studio.wav("shared too", [Studio.noise(120, seed: 33)])
        let a = try one.sound(long)
        _ = a.samples(from: 0, count: 4_800)
        usleep(200_000)
        let b = try two.sound(long)
        // (Both have only the beginning. The other one adds the end, then the first one the middle.)
        _ = b.samples(from: 5_600_000, count: 4_800)
        usleep(200_000)
        _ = a.samples(from: 2_800_000, count: 4_800)
        usleep(200_000)
        let file = try #require(try FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil).first { $0.lastPathComponent == a.key + ".pcm" }), notes = try FileHandle(forReadingFrom: file).read(upToCount: 32 + 44)
        #expect(notes.map { d in [0, 2_800_000, 5_600_000].allSatisfy { d[32 + $0 / DecodedSound.chunk] != 0 } } == true)
    }

    @Test func theCacheDropsTheOldest() throws {
        let place = Studio.folder.appendingPathComponent("Small", isDirectory: true), files = try (0..<3).map { try Studio.wav("part\($0)", [Studio.noise(3, seed: UInt32($0) + 20), Studio.noise(3, seed: UInt32($0) + 40)]) }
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
        // On a disk that is nearly full there is less room for them.
        #expect(SoundStore.room(4 << 30, free: 8 << 30, used: 0) == 1 << 30 && SoundStore.room(4 << 30, free: 400 << 30, used: 1) == 4 << 30)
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

    /// Exported again under the same name, as long as before.
    @Test func filesThatWereChanged() throws {
        let url = try S.wav("changed", [S.tone(440, 2, 0.3)]), other = try S.wav("changed to", [S.tone(440, 2, 0.1)])
        let p = try project([clip("a", url, 0, 2)])
        #expect(abs(S.peak(mix(p, 0.5, 0.6).l[...]) - 0.3) < 0.01)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: other)
        mixer.forget()
        #expect(abs(S.peak(mix(p, 0.5, 0.6).l[...]) - 0.1) < 0.01)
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
        // Backwards and twice as fast: the pitch stays, and what comes last is heard first.
        let beats = try S.wav("beats", [S.blips([0.5, 1, 1.5, 2, 2.5], 3)]), quick = mix(try project([clip("a", beats, 0, 1.5, speed: 2) { $0.reversed = true }]), 0, 1.5).l
        for t in [0.5, 1, 1.5, 2, 2.5] { #expect(abs(try #require(S.blip(quick, near: (3 - t) / 2)) - (3 - t) / 2 * 48_000) < 100, "\(t)") }
        // One second forwards from 1, half a second standing still, half a second backwards at double speed.
        let tone = try S.wav("tone", [S.tone(440, 6)])
        let p = try project([clip("a", tone, 0, 2) { $0.props["timeRemap"] = Prop(0, keys: [Keyframe(0, 1), Keyframe(1, 2), Keyframe(1.5, 2), Keyframe(2, 1)]) }])
        let m = mix(p, 0, 2).l
        #expect(abs(S.frequency(m[4800..<43_200], near: 440) - 440) < 0.01 && abs(S.level(m[4800..<43_200], 440) - 0.3) < 0.001)
        #expect(S.peak(m[49_000..<71_000]) == 0)
        #expect(abs(S.frequency(m[74_000..<94_000], near: 880) - 880) < 0.01)
        #expect(S.steepest(m[200...]) < S.steepest(S.tone(880, 0.1)[...]) * 1.3)
    }

    /// A time remap with an expression is heard as it is seen. A loop comes round again and again, also for what listens to it.
    @Test func timeRemapsWithExpressions() throws {
        let blips = try S.wav("two blips", [S.blips([0.1, 0.3], 2)]), tone = try S.wav("tone", [S.tone(440, 6)]), voice = try S.wav("high", [S.tone(1100, 6)])
        func loop(_ s: Double) -> Prop { Prop(0, keys: [Keyframe(0, 0), Keyframe(s, .number(s))], expression: "loopOut('cycle')") }
        let p = try project([clip("a", blips, 0, 3) { $0.props["timeRemap"] = loop(0.5) }]), x = mix(p, 0, 3).l
        for i in 0..<6 { for t in [0.1, 0.3] { let at = Double(i) / 2 + t; #expect(abs(try #require(S.blip(x, near: at)) - at * 48_000) < 3, "\(at)") } }
        #expect(mixer.loudness(p, comp: "main", at: 2.61) > 0.05 && mixer.loudness(p, comp: "main", at: 2.7) == 0)
        let fast = mix(try project([clip("a", tone, 0, 2) { $0.props["timeRemap"] = Prop(0, expression: "time * 2") }]), 0, 2).l
        #expect(abs(S.frequency(fast[4800..<90_000], near: 880) - 880) < 0.01)
        // Music makes room for a voice that comes round again; without the loop it stands still after a second.
        for looped in [true, false] {
            var anna = clip("Anna", voice, 0, 6, lane: 1) { $0.props["timeRemap"] = loop(1) }
            if !looped { anna.props["timeRemap"]?.expression = nil }
            let m = mix(try project([clip("Song", tone, 0, 6) { $0.effects = [try! effect("ducking", ["by": "anna", "amount": 12])] }, anna]), 0, 6).l
            #expect(abs(S.dB(S.level(m[240_000..<244_800], 440) / 0.3) - (looped ? -12 : 0)) < 0.3, "looped: \(looped)")
        }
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

    /// As loud in the middle as before, whatever the two have to spare: with nothing on either side it is a plain cut. A clip that was
    /// only cut in two goes on as if nothing had happened.
    @Test func transitionsKeepTheLoudness() throws {
        let a = try S.wav("rustle", [S.noise(6)]), b = try S.wav("rustle2", [S.noise(6, seed: 7)]), dissolve = Transition(type: "dissolve", duration: 1)
        func loudness(_ x: Clip, _ y: Clip) throws -> [Double] {
            var y = y
            y.transitionIn = dissolve
            let m = mix(try project([x, y]), 0, 4).l
            return stride(from: 1.4, to: 2.6, by: 0.1).map { t in let i = Int(t * 48_000); return S.dB(S.rms(m[i..<(i + 4800)]) / 0.1155) }
        }
        for (x, y) in [(1.0, 1.0), (4, 0), (4, 1), (1, 0), (3.8, 0.2)] {
            let l = try loudness(clip("a", a, 0, 2, in: x), clip("b", b, 2, 2, in: y))
            #expect(l.allSatisfy { abs($0) < 0.8 }, "\(x) \(y): \(l)")
        }
        let m = try loudness(clip("a", a, 0, 2, in: 1), clip("b", a, 2, 2, in: 3))
        #expect(m.allSatisfy { abs($0) < 0.4 }, "\(m)")
    }

    /// At the very beginning or end, and next to a gap, a transition is a fade.
    @Test func transitionsWithoutANeighbour() throws {
        let a = try S.wav("tone", [S.tone(440, 6)])
        let p = try project([clip("a", a, 1, 2, in: 1) { $0.transitionIn = Transition(type: "dissolve", duration: 1, align: .start); $0.transitionOut = Transition(type: "dissolve", duration: 0.5, align: .end) }])
        let m = mix(p, 0, 4).l
        func level(_ t: Double) -> Double { let i = Int(t * 48_000); return S.level(m[(i - 1200)..<(i + 1200)], 440) / 0.3 }
        #expect(S.peak(m[..<47_800]) == 0 && S.peak(m[144_200...]) == 0)
        #expect(abs(level(1.5) - 0.707) < 0.03 && abs(level(2.2) - 1) < 0.01 && abs(level(2.75) - 0.707) < 0.03)
    }

    /// A picture asks for the loudness of each composition in it, again and again: nothing is worked out twice.
    @Test func manyCompositionsAreRemembered() throws {
        let tone = try S.wav("tone", [S.tone(440, 6)])
        var p = try project([clip("a", tone, 0, 2)])
        for i in 0..<20 { var c = p.comps[0]; c.id = "k\(i)"; p.comps.append(c) }
        let first = p.comps.map { mixer.pool.plan(p, $0.id) }
        #expect(zip(p.comps, first).allSatisfy { mixer.pool.plan(p, $0.id) === $1 })
        // Nor after a change that can't be heard, in a copy of the project.
        var q = p
        q.edit("main") { $0.clips[0].props["opacity"] = 50; $0.clips[0].notes = "louder?" }
        #expect(mixer.pool.plan(q, "main") === first[0])
        q.edit("main") { $0.clips[0].props["volume"] = 50 }
        #expect(mixer.pool.plan(q, "main") !== first[0] && mixer.pool.plan(p, "main") === first[0])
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

    /// Sixteen compositions at once, each with six files that nobody has decoded yet, asked for by several threads: everybody waits for
    /// the decoders, which must still find a thread to work on.
    @Test func manyFilesInManyCompositions() throws {
        let files = try (0..<96).map { try S.wav("small\($0)", [S.tone(200 + 10 * Double($0), 0.2, 0.01)]) }
        var clips: [Clip] = []
        for i in 0..<16 { var c = Clip(id: "c\(i)", kind: .comp, lane: i, start: 0, duration: 0.2); c.comp = "k\(i)"; clips.append(c) }
        var p = try project(clips)
        for i in 0..<16 {
            var k = Comp(id: "k\(i)", name: "k\(i)", width: 200, height: 100, fps: 30)
            k.magnetic = false
            k.clips = (0..<6).map { clip("k\(i)-\($0)", files[i * 6 + $0], 0, 0.2, lane: $0) }
            p.comps.append(k)
        }
        for f in files { p.media.append(MediaItem(id: f.path, name: f.lastPathComponent, kind: .audio, path: f.path, duration: 0.2, hasAudio: true)) }
        let place = S.folder.appendingPathComponent("Fresh", isDirectory: true), all = p, results = OSAllocatedUnfairLock(initialState: [[Float]]())
        let group = DispatchGroup()
        for _ in 0..<4 {
            DispatchQueue.global().async(group: group) {
                let x = Mixer(store: SoundStore { place }).mix(all, comp: "main", from: 0, count: 9600)
                results.withLock { $0.append(x) }
            }
        }
        #expect(group.wait(timeout: .now() + 60) == .success)
        let x = results.withLock { $0 }, left = S.side(0, of: try #require(x.first))
        #expect(x.count == 4 && x.allSatisfy { $0 == x[0] })
        for i in stride(from: 0, to: 96, by: 13) { #expect(S.level(left[...], 200 + 10 * Double(i)) > 0.005, "\(i)") }
    }

    /// The player, the pictures, an export and somebody who changes the project ask one mixer at the same time. Everybody gets what they
    /// would get alone.
    @Test func everybodyAsksAtOnce() throws {
        let noise = try S.wav("noise", [S.noise(4)]), tone = try S.wav("tone", [S.tone(440, 6)])
        let inside = [clip("x", noise, 0, 2) { $0.effects = [try! effect("pitch")] }, clip("y", tone, 0.5, 2, lane: 1, speed: 1.4)]
        let clips = [
            clip("a", noise, 0, 2.8, speed: 1.3) { $0.effects = [try! effect("ducking", ["by": "1", "amount": 12])] },
            clip("b", tone, 0.6, 1.2, lane: 1) { $0.effects = [try! effect("reverb"), try! effect("equalizer")] },
            clip("c", tone, 1, 1.5, lane: 2) { $0.props["volume"] = Prop(100, expression: "audio(time) * 100") },
        ]
        var nested = Clip(id: "n", kind: .comp, lane: 3, start: 0.3, duration: 2.4)
        nested.comp = "inner"; nested.speed = 0.8
        var made = try project(clips + [nested]), inner = Comp(id: "inner", name: "Inner", width: 200, height: 100, fps: 30)
        inner.magnetic = false
        inner.clips = inside
        made.comps.append(inner)
        try list(inside, in: &made)
        var changed = made
        changed.edit("main") { $0.clips[0].props["volume"] = 50 }
        let p = made, q = changed, times = (0..<40).map { Double($0 * 27 % 40) / 14 }

        let alone = Mixer(store: S.store), shared = Mixer(store: S.store)
        let whole = alone.mix(p, comp: "main", from: 0, count: 144_000), other = alone.mix(q, comp: "main", from: 0, count: 48_000)
        let loud = times.map { alone.loudness(p, comp: "main", at: $0) }, bars = times.map { alone.spectrum(p, comp: "main", at: $0).bands }
        let wrong = OSAllocatedUnfairLock(initialState: [String]()), group = DispatchGroup()
        func check(_ x: [Float], _ all: [Float], _ i: Int, _ who: String) {
            let far = S.apart(x[...], all[(i * 2)..<(i * 2 + x.count)])
            if !(far < 5e-4) { wrong.withLock { $0.append("\(who) at \(i): \(far)") } }
        }
        func start(_ work: @escaping () -> Void) { DispatchQueue.global().async(group: group, execute: DispatchWorkItem(block: work)) }
        let player = SoundPlayer(mixer: shared, device: nil), tape = Tape(player)
        player.play(p, comp: "main", from: 0.2)
        for (k, n) in [4800, 480, 1023].enumerated() {
            start { for i in stride(from: k * 9600, to: 144_000 - n, by: n) { check(shared.mix(p, comp: "main", from: Double(i) / 48_000, count: n), whole, i, "mix \(k)") } }
        }
        start { for t in times.prefix(16) { let i = Int((t * 48_000).rounded()); check(shared.mix(p, comp: "main", from: t, count: 2400), whole, i, "jump") } }
        start { for i in stride(from: 0, to: 48_000, by: 4800) { check(shared.mix(q, comp: "main", from: Double(i) / 48_000, count: 4800), other, i, "changed") } }
        for turn in 0..<2 {
            let order = turn == 0 ? Array(times.indices) : times.indices.reversed()
            start { for i in order where shared.loudness(p, comp: "main", at: times[i]) != loud[i] { wrong.withLock { $0.append("loudness at \(times[i])") } } }
            start { for i in order where shared.spectrum(p, comp: "main", at: times[i]).bands != bars[i] { wrong.withLock { $0.append("spectrum at \(times[i])") } } }
        }
        for k in 0..<20 { player.update(k % 2 == 0 ? q : p); Thread.sleep(forTimeInterval: 0.01) }
        #expect(group.wait(timeout: .now() + 60) == .success)
        #expect(wrong.withLock { $0 } == [])
        for _ in 0..<1000 where tape.sound.count < 9600 { Thread.sleep(forTimeInterval: 0.005) }
        player.stop()
        #expect(S.rms(tape.sound) > 0.05 && S.peak(tape.all[...]) < 1)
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
        // Under -2 dB nothing is changed.
        #expect(S.apart(try stack(2)[200..<90_000], vDSP.multiply(2, x)[200..<90_000]) < 1e-6)
        let loud = try stack(10)
        #expect(S.peak(loud[...]) <= 0.891 && S.level(loud[9600..<57_600], 440) > 0.86)
        // Turned down as a whole, not cut off.
        for k in [2.0, 3, 5] { #expect(S.level(loud[9600..<57_600], 440 * k) < 0.003) }
        // This tone swings 3 dB higher between the samples than on them.
        let high = (0..<96_000).map { ($0 / 2) % 2 == 0 ? Float(0.48) : -0.48 }, file = try S.wav("quarter", [high])
        let y = mix(try project((0..<2).map { clip("c\($0)", file, 0, 2, lane: $0) }), 0, 2).l, top = Double(S.rms(y[9600..<86_400])) * 2.0.squareRoot()
        #expect(top < 0.891 && top > 0.8, "\(top)")
    }

    /// Against the numbers of the standard: a tone of 997 Hz at full level on one side is -3.01 LUFS.
    @Test func loudnessIsMeasuredAsEverybodyDoes() throws {
        let x = S.tone(997, 5), none = [Float](repeating: 0, count: 5 * 48_000), one = try S.wav("997 left", [x, none]), both = try S.wav("997", [x, x]), level = 20 * log10(0.3)
        func hear(_ k: Clip...) throws -> Loudness { mixer.measure(try project(k), comp: "main") }
        let left = try hear(clip("a", one, 0, 4)), two = try hear(clip("a", both, 0, 4)), paused = try hear(clip("a", both, 0, 5), clip("b", both, 11, 5))
        #expect(abs((left.overall ?? 0) - level + 3.01) < 0.05 && abs((two.overall ?? 0) - level) < 0.05 && abs(two.peak - level) < 0.05, "\(left) \(two)")
        // Pauses don't count, nor what is muted, and the limiter's work shows.
        #expect(abs((paused.overall ?? 0) - level) < 0.3 && paused.raw == paused.overall && abs((paused.loudest ?? 0) - level) < 0.05, "\(paused)")
        #expect(try hear(clip("a", both, 0, 4) { $0.muted = true }).overall == nil)
        let much = try hear(clip("a", both, 0, 4) { $0.props["volume"] = 400 }, clip("b", both, 0, 4))
        #expect(abs((much.raw ?? 0) - level - 20 * log10(5)) < 0.05 && (much.overall ?? 0) < -1 && much.squashed > 2, "\(much)")
        // One clip alone is measured as if the others weren't there.
        #expect(abs((mixer.measure(try project([clip("a", one, 0, 4), clip("b", both, 0, 4)]), comp: "main", clip: "a").overall ?? 0) - level + 3.01) < 0.05)
    }
}

// MARK: Effects

extension SoundTests {
    /// How many dB louder an effect makes each of a few tones that sound together.
    private func change(_ e: Effect, _ tones: [Double]) throws -> [Double] {
        let rows = tones.map { S.tone($0, 2, 0.04) }
        let x = rows.dropFirst().reduce(rows[0]) { vDSP.add($0, $1) }, name = "chord" + tones.map { "\(Int($0))" }.joined(separator: "-")
        let y = try through(e, try S.wav(name, [x]), 2).l
        return tones.map { S.dB(S.level(y[24_000..<90_000], $0) / S.level(x[24_000..<90_000], $0)) }
    }
    private func near(_ a: [Double], _ b: [Double], _ off: Double) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < off } }

    @Test func filtersDoWhatTheirSettingsSay() throws {
        let tones = [50.0, 250, 1000, 4000, 12_000]
        // The gain is reached in the middle of a band, and the others are left alone.
        let eq = try change(try effect("equalizer", ["low": 12, "lowFrequency": 200, "mid": -9, "midWidth": 1, "high": 6]), tones)
        #expect(abs(eq[0] - 12) < 0.5 && abs(eq[2] + 9) < 0.6 && abs(eq[4] - 6) < 0.6, "\(eq)")
        #expect(near(try change(try effect("equalizer"), tones), [0, 0, 0, 0, 0], 0.001))
        #expect(near(try change(try effect("equalizer", ["gain": -6]), tones), [-6, -6, -6, -6, -6], 0.001))
        // Butterworth: 3 dB down at the frequency itself, and 12, 24 or 48 dB per octave below.
        for (kind, order) in [("soft", 2.0), ("normal", 4), ("steep", 8)] {
            let cut = try change(try effect("lowCut", ["frequency": 100, "steepness": Prop(stringLiteral: kind)]), [50, 100, 1000])
            #expect(near(cut, [-10 * log10(1 + pow(2, 2 * order)), -3.01, 0], 0.2), "\(kind) \(cut)")
        }
        let phone = try change(try effect("telephone", ["noise": 0, "grit": 0]), tones)
        #expect(phone[0] < -45 && phone[4] < -30 && abs(phone[2]) < 9, "\(phone)")
        let wall = try change(try effect("muffled", ["amount": 60, "boom": 0]), tones)
        #expect(abs(wall[0]) < 0.5 && wall[3] < -45 && wall[4] < -60, "\(wall)")
        // At 0 it isn't there. On the way it opens like a door, without a crackle.
        let noise = S.noise(4), url = try S.wav("noise", [noise])
        #expect(S.apart(try through(try effect("muffled", ["amount": 0]), url, 1).l[200..<47_800], noise[200..<47_800]) == 0)
        let door = try through(try effect("muffled", ["amount": Prop(100, keys: [Keyframe(0.2, 100), Keyframe(1.8, 0)])]), try S.wav("tone", [S.tone(440, 6)]), 2).l
        #expect(S.level(door[4800..<9600], 440) < 0.01 && abs(S.level(door[88_000..<95_000], 440) - 0.3) < 0.001 && S.steepest(door[...]) < 0.018)
    }

    @Test func loudAndQuietComeCloser() throws {
        // A second at -6 dB, then a second at -26 dB.
        let x = S.tone(1000, 1, 0.5) + S.tone(1000, 1, 0.05), url = try S.wav("steps", [x])
        func levels(_ e: Effect) throws -> (Double, Double) {
            let y = try through(e, url, 2).l
            return (S.dB(S.level(y[24_000..<43_200], 1000)), S.dB(S.level(y[76_800..<93_600], 1000)))
        }
        // What is 24 dB over the threshold comes 12 dB down, what is 4 dB over (where the knee ends) 2 dB: 20 dB become 10.
        let hand = try levels(try effect("compressor", ["manual": true, "threshold": -30, "ratio": 2]))
        #expect(abs(hand.0 - hand.1 - 10) < 0.3, "\(hand)")
        let auto = try levels(try effect("compressor", ["amount": 60]))
        #expect(auto.0 - auto.1 < 9 && auto.0 - auto.1 > 4 && auto.0 > -12, "\(auto)")
        #expect(try levels(try effect("compressor", ["amount": 0])).0 + 6.02 < 0.05)
        // The gate leaves what is loud alone and turns the rest down by exactly as much as it says, after its time to stay open.
        let e = try effect("noiseGate", ["threshold": -16, "reduction": 30, "hold": 0.3, "release": 0.1])
        let gate = try levels(e), y = try through(e, url, 2).l
        #expect(abs(gate.0 + 6.02) < 0.05 && abs(gate.1 + 56.02) < 0.2, "\(gate)")
        #expect(abs(S.dB(S.level(y[50_400..<60_000], 1000)) + 26.02) < 0.3)
        // Speech: quiet words come up, loud ones stay about where they are, pauses don't.
        let words = S.tone(500, 2, 0.3) + S.tone(500, 2, 0.03) + S.noise(2, 0.0005)
        let z = try through(try effect("voiceBoost"), try S.wav("words", [words]), 6).l
        let loud = S.dB(S.rms(z[48_000..<90_000])), quiet = S.dB(S.rms(z[150_000..<186_000])), pause = S.dB(S.rms(z[250_000..<285_000]) / S.rms(words[250_000..<285_000]))
        #expect(loud - quiet < 12 && loud > -20 && loud < -10 && pause < 8, "\(loud) \(quiet) \(pause)")
        // However faint or loud it was recorded, it is as loud as videos on the web.
        for g in [0.01, 0.1, 0.8] {
            let words = (0..<8).flatMap { S.tone(300 + 60 * Double($0 % 3), 0.5, g) + [Float](repeating: 0, count: 9600) }, boost = try effect("voiceBoost")
            let p = try project([clip("a", try S.wav("voice \(g)", [words]), 0, 5.6) { $0.effects = [boost] }]), found = mixer.measure(p, comp: "main")
            #expect(abs((found.overall ?? -99) + 14) < 2.5, "\(g): \(found)")
        }
    }

    @Test func musicMakesRoomForAVoice() throws {
        let music = try S.wav("tone", [S.tone(440, 6)]), voice = try S.wav("high", [S.tone(1100, 6)])
        func level(_ t: Double, _ e: Effect, _ change: (inout Comp) -> Void = { _ in }) throws -> Double {
            let p = try project([clip("Song", music, 0, 6) { $0.effects = [e] }, clip("Anna", voice, 2, 1, lane: 1)], change), i = Int(t * 48_000)
            return S.dB(S.level(mix(p, 0, 6).l[(i - 1200)..<(i + 1200)], 440) / 0.3)
        }
        let e = try effect("ducking", ["by": "1", "amount": 12])
        // It is down when the first word comes, waits half a second after the last one, and is back 0.8 seconds later.
        for (t, want) in [(1.5, 0.0), (2.05, -12), (2.9, -12), (3.4, -12), (4.5, 0)] { #expect(abs(try level(t, e) - want) < 0.3, "\(t)") }
        #expect(try level(1.88, e) < -3)
        #expect(abs(try level(2.5, try effect("ducking", ["by": "anna", "amount": 20])) + 20) < 0.3)
        // Without a name it finds the voice by the name of its lane. What can't be heard doesn't count.
        #expect(abs(try level(2.5, try effect("ducking")) { $0.lanes[1] = Lane(name: "Voice Over") } + 12) < 0.3)
        #expect(abs(try level(2.5, e) { $0.clips[1].muted = true }) < 0.01)
        #expect(abs(try level(2.5, try effect("ducking", ["by": "7"]))) < 0.01)
    }

    @Test func roomsRingAsLongAsTheySay() throws {
        let burst = S.noise(0.5, 0.5) + [Float](repeating: 0, count: 24_000), url = try S.wav("burst", [burst]), silent = try S.wav("silent", [[Float](repeating: 0, count: 96_000)])
        for decay in [0.8, 3] {
            let y = try through(try effect("reverb", ["amount": 100, "decay": Prop(.number(decay)), "brightness": 100]), url, 0.5 + decay, length: 0.6)
            // From how steeply it falls between -5 and -35 dB or so.
            func level(_ t: Double) -> Double { let i = Int(t * 48_000); return S.dB(S.rms(y.l[(i - 2400)..<(i + 2400)])) }
            let a = 0.5 + decay * 0.15, b = 0.5 + decay * 0.6, seconds = 60 * (b - a) / (level(a) - level(b))
            #expect(abs(seconds / decay - 0.95) < 0.12, "\(decay): \(seconds)")
            // Both sides are different, but equally loud, and together about as loud as the sound itself.
            #expect(abs(S.dB(S.rms(y.l[...]) / S.rms(y.r[...]))) < 1.5 && S.apart(y.l[...], y.r[...]) > 0.05)
        }
        let steady = try through(try effect("reverb", ["amount": 100, "brightness": 100]), try S.wav("noise", [S.noise(4)]), 4).l
        #expect(abs(S.dB(S.rms(steady[96_000..<190_000]) / S.rms(S.noise(4)[...]))) < 3)
        // It rings on after the clip, unless something follows or it isn't wanted.
        let ring = try effect("reverb"), dry = try effect("reverb", ["ringOut": false])
        func after(_ e: Effect, _ more: [Clip] = []) throws -> Float { S.peak(mix(try project([clip("a", url, 0, 0.5) { $0.effects = [e] }] + more), 0, 4).l[24_200...]) }
        #expect(try after(ring) > 0.02)
        #expect(try after(dry) == 0)
        #expect(try after(ring, [clip("b", silent, 0.5, 1)]) == 0)
        #expect(try after(ring, [clip("b", silent, 0.5, 1, lane: 1)]) > 0.02)
    }

    @Test func echoesComeBackInTime() throws {
        let url = try S.wav("one", [S.blips([0.1], 0.5)])
        let e = try effect("echo", ["time": 0.35, "feedback": 40, "amount": 50, "darker": 0]), y = try through(e, url, 2, length: 0.3).l
        for k in 0..<4 {
            let t = 0.1 + 0.35 * Double(k), i = Int(t * 48_000), at = try #require(S.blip(y.map { $0 * Float(pow(2.6, Double(k))) }, near: t))
            #expect(abs(at - t * 48_000) < 0.6, "\(k): \(at - t * 48_000)")
            // Half as loud, and from then on 0.4 times each time.
            #expect(abs(Double(S.peak(y[(i - 100)..<(i + 100)])) / (k == 0 ? 0.8 : 0.4 * pow(0.4, Double(k - 1))) - 1) < 0.05)
        }
        let p = try through(try effect("echo", preset: "Ping Pong"), url, 2, length: 0.3)
        func sides(_ k: Int) -> (Float, Float) { let i = Int((0.1 + 0.375 * Double(k)) * 48_000); return (S.peak(p.l[(i - 100)..<(i + 100)]), S.peak(p.r[(i - 100)..<(i + 100)])) }
        #expect(sides(1).0 > 0.1 && sides(1).1 < 0.001 && sides(2).0 < 0.001 && sides(2).1 > 0.05 && sides(3).0 > 0.02 && sides(3).1 < 0.001, "\((1...3).map(sides))")
    }

    @Test func pitchChangesWithoutTheSpeed() throws {
        let url = try S.wav("tone", [S.tone(440, 6)]), beats = try S.wav("beats", [S.blips([0.5, 1, 1.5, 2, 2.5], 3)])
        for (semitones, fine) in [(12.0, 0.0), (-12, 0), (-4, 0), (3, 50)] {
            let e = try effect("pitch", ["semitones": Prop(.number(semitones)), "fine": Prop(.number(fine))]), want = 440 * pow(2, (semitones + fine / 100) / 12)
            let y = try through(e, url, 3).l
            // Right to 5 hundredths of a semitone at each moment.
            for i in stride(from: 24_000, to: 120_000, by: 12_000) {
                let part = y[i..<(i + 12_000)], f = S.frequency(part, near: want), loud = S.dB(S.level(part, want) / 0.3)
                #expect(abs(f / want - 1) < 0.003 && abs(loud) < 0.5, "\(semitones) at \(i): \(f) for \(want), \(loud) dB")
            }
            let b = try through(e, beats, 3).l
            for t in [0.5, 1, 1.5, 2, 2.5] {
                // A pulse at another pitch isn't the same pulse any more: its middle is where its energy is.
                let i = Int(t * 48_000), part = b[(i - 720)..<(i + 720)].map { Double($0 * $0) }, all = part.reduce(0, +)
                let middle = zip(part.indices, part).reduce(0) { $0 + Double($1.0) * $1.1 } / max(1e-9, all) - 720
                #expect(all > 1 && abs(middle) < 150, "\(semitones), \(t): \(middle)")
            }
        }
        // Up an octave over two seconds: each moment has its pitch, and nothing clicks.
        let slide = try through(try effect("pitch", ["semitones": Prop(0, keys: [Keyframe(0.5, 0), Keyframe(2.5, 12)])]), url, 3.5).l
        #expect(abs(S.frequency(slide[2400..<21_600], near: 440) - 440) < 1 && abs(S.frequency(slide[124_000..<160_000], near: 880) - 880) < 1)
        let half = 440 * pow(2, 0.5)
        #expect(abs(S.frequency(slide[70_800..<73_200], near: half) - half) < 12 && S.steepest(slide[200...]) < 0.05)
    }

    @Test func characterEffects() throws {
        let tone = try S.wav("tone", [S.tone(440, 6)]), silent = try S.wav("silent", [[Float](repeating: 0, count: 96_000)])
        // The robot has the lines of its own note, whatever is sung.
        let robot = try through(try effect("robot", ["metal": 0]), tone, 2).l
        let own = [420.0, 525].map { S.level(robot[24_000..<90_000], $0) }, sung = S.level(robot[24_000..<90_000], 440)
        #expect(own.min() ?? 0 > sung * 10, "\(own) \(sung)")
        // Hard distortion adds odd harmonics, and nothing folds back from above the highest frequency: 3 × 11 kHz would come out at 15 kHz.
        let hard = try through(try effect("distortion", ["kind": "hard", "drive": 70, "tone": 20_000]), tone, 2).l, body = hard[24_000..<90_000]
        #expect(S.level(body, 1320) > 0.03 && S.level(body, 2200) > 0.01 && S.level(body, 880) < 0.001)
        let high = try through(try effect("distortion", ["kind": "hard", "drive": 70, "tone": 20_000]), try S.wav("eleven", [S.tone(11_000, 2)]), 2).l
        #expect(S.level(high[24_000..<90_000], 15_000) < S.level(high[24_000..<90_000], 11_000) / 1000)
        // Three bits are steps of a quarter of the loudest, and at 8 kHz each value stays for six samples. What is quiet isn't gone.
        for (file, loud) in [(tone, Float(0.3)), (try S.wav("faint tone", [S.tone(440, 2, 0.02)]), 0.06)] {
            let crushed = try through(try effect("bitCrusher", ["bits": 3, "rate": 8000]), file, 1).l[4800..<43_200], steps = Set(crushed.map { ($0 / loud * 40).rounded() / 10 })
            #expect(steps.count > 2 && steps.allSatisfy { $0 == $0.rounded() }, "\(steps)")
            #expect(zip(crushed, crushed.dropFirst()).filter { abs($0 - $1) > 1e-3 }.count <= 38_400 / 6)
        }
        // From muffled to clear in one step, as when the beat drops: nothing cracks. (Above 5 kHz is nothing in this tone.)
        let drop = Prop(0, keys: [Keyframe(0, 100, out: .hold), Keyframe(0.5, 0, out: .hold), Keyframe(1, 100)]), x = try through(try effect("muffled", ["amount": drop]), tone, 1.5).l
        for f in [5000.0, 9000] { for at in [24_000, 48_000] { #expect(S.dB(S.level(x[(at - 480)..<(at + 2400)], f)) < -75, "\(f) \(at)") } }
        // The pitch of a tape strays, but not far, and comes back.
        let tape = try through(try effect("tapeWobble", ["wow": 60, "flutter": 30, "age": 0, "hiss": 0]), tone, 6).l
        let pitches = stride(from: 4800, to: 280_000, by: 2400).map { S.frequency(tape[$0..<($0 + 2400)], near: 440) / 440 - 1 }
        #expect((pitches.max() ?? 0) > 0.004 && (pitches.max() ?? 1) < 0.03 && (pitches.min() ?? 0) < -0.004 && (pitches.min() ?? -1) > -0.03 && abs(vDSP.mean(pitches)) < 0.003)
        // Hiss and crackle are there while the clip is, and the same each time.
        for e in [try effect("tapeWobble", preset: "Worn Out"), try effect("vinyl", preset: "Dusty Loop"), try effect("telephone", preset: "Walkie-Talkie")] {
            let p = try project([clip("a", silent, 0.5, 1) { $0.effects = [e] }]), y = mix(p, 0, 2)
            #expect(S.peak(y.l[..<23_800]) == 0 && S.peak(y.l[73_000...]) == 0 && S.rms(y.l[24_000..<72_000]) > 0.0003, "\(e.type)")
            let again = Mixer(store: S.store).mix(p, comp: "main", from: 1, count: 12_000)
            #expect(S.apart(S.side(0, of: again)[...], y.l[48_000..<60_000]) < 1e-5, "\(e.type)")
        }
    }

    @Test func effectsForTheSides() throws {
        let two = try S.wav("sides", [S.tone(440, 2), S.tone(880, 2)]), one = try S.wav("noise", [S.noise(4)])
        func level(_ s: Sides, _ f: Double) -> (Double, Double) { (S.level(s.l[9600..<86_400], f), S.level(s.r[9600..<86_400], f)) }
        let mono = try through(try effect("stereoWidth", preset: "Mono"), two, 2)
        #expect(S.apart(mono.l[...], mono.r[...]) == 0 && abs(level(mono, 440).0 - 0.15) < 0.001)
        // Twice as wide: what was on one side is half as loud on the other, upside down.
        let wide = try through(try effect("stereoWidth", ["width": 200, "monoBelow": 0]), two, 2)
        #expect(abs(level(wide, 440).0 - 0.45) < 0.001 && abs(level(wide, 440).1 - 0.15) < 0.001)
        // A mono sound gets sides, and played on one speaker they cancel out.
        let spread = try through(try effect("stereoWidth", ["spread": 80]), one, 2)
        #expect(S.apart(spread.l[...], spread.r[...]) > 0.05 && S.apart(vDSP.multiply(0.5, vDSP.add(spread.l, spread.r))[200..<95_000], S.noise(4)[200..<95_000]) < 1e-5)
        // Around the head, one turn a second: to the right first, then behind, then left.
        let orbit = try through(try effect("pan8D", ["speed": 60, "distance": 100, "room": 0]), one, 2)
        func lean(_ t: Double) -> Double { let i = Int(t * 48_000); return S.dB(S.rms(orbit.r[(i - 1200)..<(i + 1200)]) / S.rms(orbit.l[(i - 1200)..<(i + 1200)])) }
        #expect(lean(0.25) > 6 && lean(0.75) < -6 && lean(1.25) > 6 && abs(lean(0.5)) < 1.5 && abs(lean(1)) < 1.5, "\([0.25, 0.5, 0.75, 1, 1.25].map(lean))")
        #expect(S.apart(try through(try effect("pan8D", ["distance": 0, "room": 0]), one, 1).l[200..<47_800], S.noise(4)[200..<47_800]) < 1e-6)
        // Copies that waver, different on both sides.
        let choir = try through(try effect("chorus", preset: "Eighties"), one, 2)
        #expect(S.apart(choir.l[...], choir.r[...]) > 0.05 && abs(S.dB(S.rms(choir.l[...]) / S.rms(S.noise(4)[...]))) < 3)
    }

    /// Every slider of every sound effect can be animated from one end to the other: nothing crackles, whistles or breaks.
    @Test func everySettingCanBeSwept() throws {
        let tone = try S.wav("low", [S.tone(220, 2)])
        // (Not of those that add noise or overtones themselves, and isolation takes a tone away.)
        for d in EffectRegistry.shared.all where d.kind == .audio && !["voiceIsolation", "telephone", "distortion", "bitCrusher", "tapeWobble", "vinyl", "robot"].contains(d.id) {
            for p in d.params where p.kind == .number || p.kind == .angle {
                let ends = try #require(p.slider ?? p.range), there = Prop(.number(ends.lowerBound), keys: [Keyframe(0.15, .number(ends.lowerBound)), Keyframe(0.5, .number(ends.upperBound))])
                var all = [p.id: there]
                if ["threshold", "ratio"].contains(p.id), d.id == "compressor" { all["manual"] = Prop(true) }
                let y = try through(try effect(d.id, all), tone, 0.6), noise = max(S.crackle(y.l[4800..<28_000]), S.crackle(y.r[4800..<28_000]))
                #expect(noise < -76 && S.peak(y.l[...]) < 0.98, "\(d.id) \(p.id): \(noise) dB, \(S.peak(y.l[...]))")
            }
        }
    }

    /// Each effect with each of its presets, on something like music.
    @Test func everyPresetSoundsRight() throws {
        var x = vDSP.add(S.tone(110, 3, 0.2), S.tone(440, 3, 0.12))
        for (i, v) in S.noise(3, 0.15, seed: 9).enumerated() { x[i] += v * exp(-Float(i % 24_000) / 3000) }
        let url = try S.wav("music", [x]), level = S.rms(x[...])
        for d in EffectRegistry.shared.all where d.kind == .audio {
            #expect(SoundUnits.make(Effect(id: "e", type: d.id)) != nil || d.id == "pitch", "\(d.id) has nothing that does its work")
            for name in [nil] + d.presets.map({ Optional($0.name) }) {
                let p = try project([clip("a", url, 0, 1.2, in: 0.3) { $0.effects = [try! effect(d.id, preset: name)] }]), y = mix(p, 0, 1.2)
                let change = S.dB(S.rms(y.l[4800..<52_800]) / level), what = "\(d.id) \(name ?? "")"
                #expect(S.rms(y.l[...]).isFinite && S.rms(y.r[...]).isFinite && S.peak(y.l[...]) <= 0.98 && S.peak(y.r[...]) <= 0.98, "\(what)")
                // (This is no voice.)
                if d.id == "voiceIsolation", name != "Without the Voice" { #expect(change < -10, "\(what): \(change) dB") } else { #expect(change > -14 && change < 6, "\(what): \(change) dB") }
                // Another mixer that starts in the middle gets the same.
                let late = Mixer(store: S.store).mix(p, comp: "main", from: 0.7, count: 4800)
                #expect(S.apart(S.side(0, of: late)[...], y.l[33_600..<38_400]) < 1e-3, "\(what)")
            }
        }
    }
}

// MARK: For pictures

extension SoundTests {
    @Test func picturesHearTheSound() async throws {
        let tone = try S.wav("tone", [S.tone(440, 6)]), p = try project([clip("a", tone, 1, 2)])
        func loud(_ t: Double, _ q: Project? = nil) -> Double { mixer.loudness(q ?? p, comp: "main", at: t) }
        // A sine of 0.3 has a level of 0.212, over 0.3 and a little bent: 0.758. At its beginning half of the 50 ms are silent.
        #expect(abs(loud(2) - 0.758) < 0.005 && abs(loud(1) - 0.758 * pow(0.5, 0.4)) < 0.02 && loud(0.9) == 0 && loud(3.1) == 0 && loud(-5) == 0 && loud(1e12) == 0)
        var half = p
        half.edit("main") { $0.clips[0].props["volume"] = 50 }
        #expect(abs(loud(2, half) - 0.758 * pow(0.5, 0.8)) < 0.005)
        // The same in any order, from anyone.
        let other = Mixer(store: S.store), times = [2.71, 0.98, 1.5, 2.999, 1.01, 1.5]
        #expect(times.map { other.loudness(p, comp: "main", at: $0) } == times.map { loud($0) } && times.reversed().map { loud($0) } == times.reversed().map { other.loudness(p, comp: "main", at: $0) })
        // The main thread doesn't wait for long; soon it gets the same answer.
        let answer = await Task { @MainActor in
            let fresh = Mixer(store: S.store)
            var v = 0.0
            for _ in 0..<200 { v = fresh.loudness(p, comp: "main", at: 2); if v > 0 { break }; try? await Task.sleep(for: .milliseconds(10)) }
            return v
        }.value
        #expect(answer == loud(2))

        // Bars: the tone stands out where it belongs, they fall after its end, and silence is flat.
        for (f, band, height) in [(440.0, 25, 0.42), (1100, 35, 0.33)] {
            let q = try project([clip("a", try S.wav(f == 440 ? "tone" : "high", [S.tone(f, 6)]), 0, 2)]), s = mixer.spectrum(q, comp: "main", at: 1)
            #expect(s.bands.count == 64 && s.wave.count == 64 && s.bands.allSatisfy { $0 >= 0 && $0 <= 1 } && s.bands.indices.max { s.bands[$0] < s.bands[$1] } == band)
            #expect(s.bands[band] > 0.7 && s.bands[band - 8] < 0.2 && s.bands[band + 8] < 0.2)
            // Each point of the wave is the mean of a third of a millisecond, which smooths high tones a little.
            #expect(abs(Double(S.peak(s.wave[...])) - height) < 0.03)
            let falling = [2.05, 2.15, 2.25].map { mixer.spectrum(q, comp: "main", at: $0).bands[band] }
            #expect(falling[0] > falling[1] && falling[1] > falling[2] && S.peak(mixer.spectrum(q, comp: "main", at: 2.8).bands[...]) == 0)
            let again = other.spectrum(q, comp: "main", at: 1)
            #expect(again.bands == s.bands && again.wave == s.wave)
        }
        // An expression may follow the sound it changes: it hears it as it would be without expressions.
        var follow = p
        follow.edit("main") { $0.clips[0].props["volume"] = Prop(100, expression: "audio(time) * 100") }
        #expect(abs(S.level(mix(follow, 0, 3).l[72_000..<120_000], 440) - 0.3 * 0.758) < 0.005)
    }

    @Test func outlinesOfFiles() async throws {
        let quiet = [Float](repeating: 0, count: 48_000)
        var x = quiet + S.tone(1000, 1, 0.5)
        x += S.blips([0.5], 1)
        let url = try S.wav("outline", [x, quiet + quiet + quiet]), place = S.folder.appendingPathComponent("Waveforms", isDirectory: true)
        let item = MediaItem(id: "w", name: "outline.wav", kind: .audio, path: url.path, duration: 3, hasAudio: true)
        let waves = Waveforms(S.store) { place }
        #expect(waves.cached(item, project: "p") == nil)
        // Asked for several times at once, everybody is told, on the main thread.
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<5 { g.addTask { await withCheckedContinuation { c in waves.request(item, project: "p") { dispatchPrecondition(condition: .onQueue(.main)); c.resume() } } } }
        }
        let w = try #require(waves.cached(item, project: "p"))
        #expect(w.peaks.count == 600 && w.levels.count == 600)
        #expect(S.peak(w.peaks[..<200]) == 0 && w.peaks[201..<399].allSatisfy { abs($0 - 0.5) < 0.005 })
        // The other side is silent, so the average is half the power.
        #expect(w.levels[201..<399].allSatisfy { abs($0 - 0.25) < 0.005 })
        let top = try #require(w.peaks.indices.max { w.peaks[$0] < w.peaks[$1] })
        #expect((499...500).contains(top) && abs(w.peaks[top] - 0.8) < 0.01)
        // The next time it comes from the small file, without decoding anything.
        let untouched = S.folder.appendingPathComponent("Untouched", isDirectory: true)
        let again = try Waveforms(SoundStore { untouched }) { place }.load(item, project: "p")
        #expect(S.apart(again.peaks[...], w.peaks[...]) < 1e-4 && S.apart(again.levels[...], w.levels[...]) < 1e-4 && !FileManager.default.fileExists(atPath: untouched.path))
        // Another file in its place has another outline.
        try FileManager.default.removeItem(at: url)
        _ = try S.wav("outline", [S.tone(1000, 1, 0.1)])
        #expect(abs(try waves.load(item, project: "p").peaks[100] - 0.1) < 0.005)
        // Nothing to see where there is no sound: an empty outline, and an error for whoever wants to know.
        let gone = MediaItem(id: "x", name: "gone.wav", kind: .audio, path: "/nowhere/gone.wav", duration: 1, hasAudio: true)
        await withCheckedContinuation { c in waves.request(gone, project: "p") { c.resume() } }
        #expect(waves.cached(gone, project: "p")?.peaks.isEmpty == true)
        #expect(throws: CommandError.self) { try waves.load(gone, project: "p") }
    }

    /// Whoever steps through a library asks for many at once. All tasks share a few threads and decoders need one of them, too: when tasks
    /// waited for their sound themselves, nothing that has to do with sound or video ever went on.
    @Test func outlinesForManyTasks() async throws {
        let waves = Waveforms(S.store) { S.folder.appendingPathComponent("Waveforms", isDirectory: true) }
        let items = try (0..<40).map { i in MediaItem(id: "n\(i)", name: "n\(i).wav", kind: .audio, path: try S.wav("many \(i)", [S.tone(200 + Double(i) * 10, 0.5)]).path, duration: 0.5, hasAudio: true) }
        let found = await withTaskGroup(of: Int.self) { g in
            for m in items { g.addTask { await waves.made(m, project: "p")?.peaks.count ?? 0 } }
            return await g.reduce(into: []) { $0.append($1) }
        }
        #expect(found == [Int](repeating: 100, count: 40))
    }
}

// MARK: Playing

/// Writes down what a player plays.
private final class Tape: @unchecked Sendable {
    private let lock = NSLock()
    private var l: [Float] = []
    init(_ player: SoundPlayer) {
        player.volume = 0
        player.speaker.listener = { [weak self] x, _, n in
            guard let self else { return }
            self.lock.lock()
            self.l.append(contentsOf: UnsafeBufferPointer(start: x, count: n))
            self.lock.unlock()
        }
    }
    var all: [Float] { lock.lock(); defer { lock.unlock() }; return l }
    /// From the first sound on. The clock takes 480 samples at a time.
    var sound: ArraySlice<Float> { let x = all; return x[((x.firstIndex { $0 != 0 } ?? x.count) / 480 * 480)...] }
}

extension SoundTests {
    /// A player that nothing is heard of: it runs by the clock instead of a sound device.
    private func player() -> (SoundPlayer, Tape) { let p = SoundPlayer(mixer: Mixer(store: S.store), device: nil); return (p, Tape(p)) }
    /// Waits for something, but not forever.
    private func wait(_ seconds: Double = 10, for what: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 200) { if what() { return }; try await Task.sleep(for: .milliseconds(5)) }
        Issue.record("nothing happened for \(seconds) seconds")
    }

    /// A device that takes 512 samples at a time, and is off by up to a millisecond when it says when they will be heard.
    @Test func theTimeIsSmoothWhateverTheDeviceSays() {
        let reel = Reel(from: 2, step: 1 / 48_000), s = Stereo(1024), wrong = S.noise(0.1, 0.001)
        #expect(reel.time(at: 100) == nil)
        var before = 2.0, most = 0.0
        for k in 0..<900 {
            // Once it runs out of sound for a while: the time stands still, and goes on with the sound.
            if !(400..<420).contains(k) { while reel.waiting < 2048 { reel.write(s.l, s.r, 1024, peaks: (0.5, 0)) } }
            let at = 100 + Double(k) * 512 / 48_000
            reel.take(512, at + Double(wrong[k]), s.l, s.r)
            for j in 0..<4 {
                let now = at + Double(j) / 4 * 512 / 48_000, t = reel.time(at: now) ?? .nan
                #expect(t >= before && t - before < 0.006)
                if (50..<400).contains(k) { most = max(most, abs(t - 2 - (now - 100))) }
                before = t
            }
        }
        #expect(most < 0.0008)
        #expect(reel.ranShort() && !reel.ranShort() && reel.levels(at: 110) == (0.5, 0))
    }

    @Test func theTimeRunsLikeAClock() async throws {
        let p = try project([clip("a", try S.wav("tone", [S.tone(440, 6)]), 0, 6)])
        for (rate, from) in [(1.0, 1.0), (2, 0.5), (-1, 4)] {
            let (player, tape) = player()
            #expect(player.time == nil && !player.isPlaying)
            player.play(p, comp: "main", from: from, rate: rate)
            #expect(player.isPlaying && player.time == from)
            try await wait { player.time != from }
            var seen: [(host: Double, time: Double)] = []
            for _ in 0..<120 { seen.append((Speaker.now, player.time ?? .nan)); try await Task.sleep(for: .milliseconds(5)) }
            let levels = player.levels
            // It never goes back. When the machine is busy the sound can come late, and the time with it, but then it runs on just as evenly.
            #expect(zip(seen, seen.dropFirst()).allSatisfy { ($1.time - $0.time) * rate >= 0 })
            let off = seen.map { ($0.time - from) / rate - $0.host }, even = off.map { o in off.filter { abs($0 - o) < 0.002 }.count }.max() ?? 0
            #expect(even > 30, "\(rate)")
            #expect(abs(levels.left - 0.3) < 0.02 && abs(levels.right - 0.3) < 0.02, "\(levels)")
            player.stop()
            #expect(player.time == nil && !player.isPlaying && player.levels == (0, 0))
            // The pitch stays at any speed.
            let x = tape.sound.dropFirst(4800).prefix(19_200)
            #expect(x.count == 19_200 && abs(S.frequency(x, near: 440) - 440) < 1.5, "\(rate)")
        }
        // Without any sound, without the composition, and with the real device: the time runs all the same.
        for (q, comp, device) in [(try project([]), "main", false), (p, "nothing", false), (p, "main", true)] {
            let player = SoundPlayer(mixer: Mixer(store: S.store), device: device ? SoundDevice.open : nil)
            player.volume = 0
            player.play(q, comp: comp, from: 1)
            try await wait { (player.time ?? 0) > 1.2 }
            player.stop()
        }
    }

    /// A device that takes a while to open doesn't hold anything up: the time runs from the start, and the sound goes on from there when it comes.
    @Test func aSlowDeviceComesInLater() async throws {
        let p = try project([clip("a", try S.wav("tone", [S.tone(440, 6)]), 0, 6)]), slow = FakeDevice(after: 0.9)
        let player = SoundPlayer(mixer: Mixer(store: S.store), device: slow.open), start = Speaker.now
        player.volume = 1
        player.play(p, comp: "main", from: 1)
        try await wait { player.time ?? 0 > 1 }
        #expect(Speaker.now - start < 0.8)
        var seen: [(host: Double, time: Double)] = []
        while Speaker.now - start < 1.7 { seen.append((Speaker.now, player.time ?? .nan)); try await Task.sleep(for: .milliseconds(5)) }
        #expect(zip(seen, seen.dropFirst()).allSatisfy { $1.time >= $0.time && $1.time - $0.time < $1.host - $0.host + 0.06 })
        // From when it is there the device plays, and nobody else takes samples away from it.
        let (heard, first) = (slow.heard, slow.first)
        if SoundDevice.chosen != nil {
            let sound = heard.drop { $0 == 0 }
            #expect(sound.count > 15_000 && abs(S.frequency(sound.dropFirst(2400).prefix(9600), near: 440) - 440) < 2 && first > start + 0.8)
            let off = seen.suffix(40).map { $0.time - $0.host }
            #expect((off.max() ?? 0) - (off.min() ?? 0) < 0.02)
        }
        // One that comes when nobody wants it anymore is closed again.
        let late = FakeDevice(after: 0.9)
        var other: SoundPlayer? = SoundPlayer(mixer: Mixer(store: S.store), device: late.open)
        other?.play(p, comp: "main", from: 1)
        try await wait { (other?.time ?? 0) > 1 }
        other?.stop()
        other = nil
        try await wait(20) { late.stops == 1 && !late.isOn }
    }

    /// Headphones are plugged in while it plays: the device stops, another one opens, and the music goes on where it was.
    @Test func anotherDeviceTakesOver() async throws {
        guard SoundDevice.chosen != nil else { return }
        let p = try project([clip("a", try S.wav("tone", [S.tone(440, 9)]), 0, 9)]), speakers = FakeDevice(after: 0.02), headphones = FakeDevice(after: 0.2)
        let player = SoundPlayer(mixer: Mixer(store: S.store), device: { play, changed in (speakers.isNew ? speakers : headphones).open(play, changed) })
        player.volume = 1
        player.play(p, comp: "main", from: 1)
        try await wait { speakers.heard.count > 24_000 }
        speakers.pull()
        var seen: [(host: Double, time: Double)] = []
        try await wait { seen.append((Speaker.now, player.time ?? .nan)); return headphones.heard.count > 30_000 }
        player.stop()
        #expect(seen[0].time > 1.4 && zip(seen, seen.dropFirst()).allSatisfy { $1.time >= $0.time && $1.time - $0.time < $1.host - $0.host + 0.06 })
        // It is as late afterwards as before: nothing was left out, and nothing came twice.
        let off = seen.map { $0.time - $0.host }
        #expect(abs(off[0] - off[off.count - 1]) < 0.25, "\(off[0] - off[off.count - 1])")
        let sound = headphones.heard.drop { $0 == 0 }.dropFirst(2400).prefix(9600)
        #expect(sound.count == 9600 && abs(S.frequency(sound, near: 440) - 440) < 2 && speakers.stops == 1)
    }

    @Test func thePlayerPlaysTheMix() async throws {
        let noise = try S.wav("noise", [S.noise(4)]), p = try project([clip("a", noise, 0, 4)]), whole = mix(p, 0, 4).l
        let (player, tape) = player()
        player.play(p, comp: "main", from: 0.5)
        try await wait { tape.sound.count > 30_000 }
        // An edit is heard soon, without a gap: what was before goes over into what comes after within 10 ms.
        var half = p
        half.edit("main") { $0.clips[0].props["volume"] = 50 }
        let before = tape.sound.count
        player.update(half)
        try await wait { let x = tape.sound; return x.count > 40_000 && abs(S.rms(x.suffix(2400)) / S.rms(whole[24_000..<48_000]) - 0.5) < 0.05 }
        player.stop()
        let x = Array(tape.sound), n = x.count - 960
        let edit = try #require((128..<n).first { abs(x[$0] - whole[24_000 + $0]) > 1e-6 })
        #expect(edit > before - 9600)
        #expect(S.apart(x[(edit + 480)..<n], vDSP.multiply(0.5, whole[(24_000 + edit + 480)..<(24_000 + n)])[...]) < 1e-6)
        for i in edit..<(edit + 480) { #expect(abs(x[i]) <= abs(whole[24_000 + i]) + 1e-6 && abs(x[i]) >= abs(whole[24_000 + i]) / 2 - 1e-6) }
    }

    @Test func loopsHaveNoGap() async throws {
        let noise = try S.wav("noise", [S.noise(4)]), p = try project([clip("a", noise, 0, 4)]), whole = mix(p, 0, 4).l
        let (player, tape) = player()
        // 0.3 seconds round and round, from the middle of it.
        player.play(p, comp: "main", from: 1.1, loop: 1...1.3)
        var times: [Double] = []
        try await wait { times.append(player.time ?? .nan); return tape.sound.count > 48_000 }
        player.stop()
        #expect(times.allSatisfy { $0 >= 1 && $0 <= 1.3 } && zip(times, times.dropFirst()).filter { $1 < $0 }.count >= 3)
        let x = Array(tape.sound.prefix(48_000))
        #expect(S.apart(x[128..<(9600 - 240)], whole[(52_800 + 128)..<(62_400 - 240)]) == 0)
        for k in 0..<2 { let i = 9600 + k * 14_400; #expect(S.apart(x[i..<(i + 14_400 - 240)], whole[48_000..<(62_400 - 240)]) == 0, "\(k)") }
        // Where it goes round, nothing is louder than the sound itself, and nothing is missing.
        #expect(S.peak(x[...]) <= S.peak(whole[...]) * 1.01 && S.rms(x[9360..<9600]) > S.rms(whole[...]) * 0.6)
    }

    @Test func draggingPlaysShortPieces() async throws {
        let noise = try S.wav("noise", [S.noise(4)]), p = try project([clip("a", noise, 0, 4)]), whole = mix(p, 0, 4).l
        let (player, tape) = player()
        player.scrub(p, comp: "main", at: 2)
        try await wait { let x = tape.sound; return x.count > 4800 && S.peak(x.suffix(960)) == 0 }
        let x = tape.sound, i = x.startIndex
        #expect(!player.isPlaying && player.time == nil)
        #expect(S.apart(x[(i + 200)..<(i + 1900)], whole[96_200..<97_900]) == 0 && S.peak(x[(i + 2880)...]) == 0)
        // Dragged on quickly, it goes from piece to piece without getting louder; and playing right after that works.
        for k in 0..<40 { player.scrub(p, comp: "main", at: 1 + Double(k) * 0.02); try await Task.sleep(for: .milliseconds(5)) }
        player.play(p, comp: "main", from: 3)
        try await wait { (player.time ?? 0) > 3.2 }
        player.stop()
        #expect(S.peak(tape.all[...]) <= S.peak(whole[...]) * 1.01)
    }
}

/// A sound device that is only a thread. It takes its time to open, and it can be pulled out.
private final class FakeDevice: @unchecked Sendable {
    private let lock = NSLock(), delay: Double
    private var on = false, new = true, sound: [Float] = [], ends = 0, start = 0.0, tell: @Sendable () -> Void = {}
    init(after seconds: Double) { delay = seconds }

    var isNew: Bool { lock.withLock { new } }
    var isOn: Bool { lock.withLock { on } }
    var stops: Int { lock.withLock { ends } }
    /// When it was open, and what it played.
    var first: Double { lock.withLock { start } }
    var heard: [Float] { lock.withLock { sound } }

    func open(_ play: @escaping SoundDevice.Play, _ changed: @escaping @Sendable () -> Void) -> SoundDevice? {
        lock.withLock { new = false; tell = changed }
        Thread.sleep(forTimeInterval: delay)
        lock.withLock { on = true; start = Speaker.now }
        Thread.detachNewThread { [self] in
            let s = Stereo(512)
            var at = Speaker.now
            while isOn {
                play(512, at + 0.01, s.l, s.r)
                lock.withLock { sound.append(contentsOf: UnsafeBufferPointer(start: s.l, count: 512)) }
                at += 512.0 / 48_000
                Thread.sleep(forTimeInterval: max(0, at - Speaker.now))
            }
        }
        return SoundDevice(id: SoundDevice.chosen ?? 0, latency: 0.01, isRunning: { self.isOn }, stop: { self.lock.withLock { self.on = false; self.ends += 1 } })
    }
    func pull() {
        let tell = lock.withLock { on = false; return self.tell }
        tell()
    }
}
