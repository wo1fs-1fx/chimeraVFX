import AVFoundation
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import ImageIO
import os
import Testing
import UniformTypeIdentifiers
import VideoToolbox

/// A folder for the files of one test, which goes away with it.
private final class Stage {
    static let width = 320, height = 180
    /// For colors that have to come back as they went in.
    static let rec709: [String: Any] = [AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]]
    let folder: URL

    /// Removes what earlier runs left behind when they were stopped.
    private static let cleaned: Void = {
        let fm = FileManager.default, temp = fm.temporaryDirectory
        for name in (try? fm.contentsOfDirectory(atPath: temp.path)) ?? [] where name.hasPrefix("chimeraedit-media-") {
            let old = temp.appendingPathComponent(name), date = (try? old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, date.timeIntervalSinceNow < -3600 { try? fm.removeItem(at: old) }
        }
    }()

    init() throws {
        _ = Stage.cleaned
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("chimeraedit-media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// Writes a video. Its pictures carry their number as 16 black and white blocks along the top, unless `paint` draws something else.
    @discardableResult
    func film(_ name: String, _ codec: AVVideoCodecType = .h264, times: [CMTime], group: Int = 60, format: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              turn: CGAffineTransform = .identity, more: [String: Any] = [:], compression: [String: Any] = [:], sound: Bool = false, first: Int = 0, streams: Bool = false, paint: ((CVPixelBuffer, Int) -> Void)? = nil) async throws -> MediaItem {
        let url = file(name), w = try AVAssetWriter(outputURL: url, fileType: name.hasSuffix(".mov") ? .mov : .mp4)
        w.shouldOptimizeForNetworkUse = streams
        var settings: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: Stage.width, AVVideoHeightKey: Stage.height]
        if codec == .h264 || codec == .hevc {
            let usual: [String: Any] = [AVVideoAverageBitRateKey: 3_000_000, AVVideoMaxKeyFrameIntervalKey: group, AVVideoAllowFrameReorderingKey: true]
            settings[AVVideoCompressionPropertiesKey] = usual.merging(compression) { $1 }
        }
        // The video hardware is one for all programs: with it, films this small take ten times as long, and now and then it breaks down.
        if codec == .h264 { settings[AVVideoEncoderSpecificationKey] = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false] }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings.merging(more) { $1 })
        input.transform = turn
        input.mediaTimeScale = times[0].timescale
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: Stage.width, kCVPixelBufferHeightKey as String: Stage.height, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        w.add(input)
        let voice = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000])
        if sound { w.add(voice) }
        #expect(w.startWriting())
        w.startSession(atSourceTime: .zero)
        let last = times[times.count - 1], length = times.count > 1 ? last - times[times.count - 2] : CMTime(value: 1, timescale: 30)
        if sound {
            #expect(voice.append(try hum(seconds: (last + length).seconds)))
            voice.markAsFinished()
        }
        for (i, t) in times.enumerated() {
            while !input.isReadyForMoreMediaData, w.status == .writing { try await Task.sleep(nanoseconds: 500_000) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(pixels.pixelBufferPool), &b)
            let buffer = try #require(b)
            CVPixelBufferLockBaseAddress(buffer, [])
            if let paint { paint(buffer, i) } else { Stage.draw(first + i, buffer) }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            #expect(pixels.append(buffer, withPresentationTime: t))
        }
        input.markAsFinished()
        w.endSession(atSourceTime: last + length)
        await w.finishWriting()
        #expect(w.status == .completed, "\(String(describing: w.error))")
        return try item(url)
    }

    func item(_ url: URL) throws -> MediaItem {
        var m = try MediaProbe.inspect(url)
        m.id = "m"
        return m
    }

    /// A deep tone.
    private func hum(seconds: Double) throws -> CMSampleBuffer {
        let n = Int(seconds * 48000), samples = (0..<n).map { Int16(8000 * sin(Double($0) * 0.02)) }
        var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, out: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: try #require(block), offsetIntoDestination: 0, dataLength: n * 2)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: try #require(block), formatDescription: try #require(format), sampleCount: n, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &out)
        return try #require(out)
    }

    // MARK: Numbers in pictures

    /// Something that changes with every picture, and its number on top.
    static func draw(_ number: Int, _ b: CVPixelBuffer) {
        let format = CVPixelBufferGetPixelFormatType(b), planar = CVPixelBufferIsPlanar(b)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(b, 0) : CVPixelBufferGetBaseAddress(b) else { return }
        let row = planar ? CVPixelBufferGetBytesPerRowOfPlane(b, 0) : CVPixelBufferGetBytesPerRow(b)
        func fill(_ y: Int, _ from: Int, _ count: Int, _ v: Int) {
            switch format {
            case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: memset(base + y * row + from, Int32(v), count)
            case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange: var p = UInt32(v) * 0x01000100; memset_pattern4(base + y * row + from * 2, &p, count * 2)
            default: var p = UInt32(v) * 0x010101 | 0xFF000000; memset_pattern4(base + y * row + from * 4, &p, count * 4)
            }
        }
        for y in 0..<20 { for bit in 0..<16 { fill(y, bit * 20, 20, number >> bit & 1 == 1 ? 235 : 16) } }
        for y in 20..<height { fill(y, 0, width, 40 + (y + number * 5) % 150) }
        if planar, let chroma = CVPixelBufferGetBaseAddressOfPlane(b, 1) { memset(chroma, 0x80, CVPixelBufferGetBytesPerRowOfPlane(b, 1) * CVPixelBufferGetHeightOfPlane(b, 1)) }
    }

    /// The number in a picture, or -1 when there is none.
    static func number(_ f: SourceFrame?) -> Int { number(f?.pixels) }
    static func number(_ b: CVPixelBuffer?) -> Int {
        guard let b, CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { return -1 }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let format = CVPixelBufferGetPixelFormatType(b), planar = CVPixelBufferIsPlanar(b), block = CVPixelBufferGetWidth(b) / 16
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(b, 0) : CVPixelBufferGetBaseAddress(b) else { return -1 }
        let row = (planar ? CVPixelBufferGetBytesPerRowOfPlane(b, 0) : CVPixelBufferGetBytesPerRow(b)) * (block / 2)
        return (0..<16).reduce(0) { n, bit in
            let x = bit * block + block / 2, isBright: Bool
            switch format {
            case kCVPixelFormatType_32BGRA: isBright = base.load(fromByteOffset: row + x * 4 + 1, as: UInt8.self) > 127
            case kCVPixelFormatType_64RGBAHalf: isBright = base.load(fromByteOffset: row + x * 8 + 2, as: Float16.self) > 0.5
            default: isBright = DecodedFrame.layout(format)?.tenBit == true ? base.load(fromByteOffset: row + x * 2, as: UInt16.self) > 32767 : base.load(fromByteOffset: row + x, as: UInt8.self) > 127
            }
            return isBright ? n | 1 << bit : n
        }
    }

    /// Red, green, blue and alpha (0…1) of a pixel.
    static func color(_ b: CVPixelBuffer, _ x: Int, _ y: Int) -> [Double] {
        guard CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { return [] }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let row = CVPixelBufferGetBaseAddress(b).map({ $0 + y * CVPixelBufferGetBytesPerRow(b) }) else { return [] }
        if CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_64RGBAHalf {
            return (0..<4).map { Double(row.load(fromByteOffset: x * 8 + $0 * 2, as: Float16.self)) }
        }
        return [2, 1, 0, 3].map { Double(row.load(fromByteOffset: x * 4 + $0, as: UInt8.self)) / 255 }
    }

    // MARK: Images

    /// A picture with a color in each corner: red, green, below blue, white.
    static func corners(_ w: Int, _ h: Int, space: CGColorSpace = RenderEngine.colorSpace) throws -> CGImage {
        let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for (i, color) in [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 1]].enumerated() {
            c.setFillColor(CGColor(colorSpace: space, components: color.map { CGFloat($0) } + [1])!)
            c.fill(CGRect(x: i % 2 * w / 2, y: i < 2 ? h / 2 : 0, width: w / 2, height: h / 2))
        }
        return try #require(c.makeImage())
    }

    /// Red, green and blue near the corners of an image: upper left, upper right, lower left, lower right.
    static func corners(of i: CGImage) -> [[Int]] {
        let w = i.width, h = i.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let d = c.data else { return [] }
        return [(3, 3), (w - 4, 3), (3, h - 4), (w - 4, h - 4)].map { x, y in (0..<3).map { Int(d.load(fromByteOffset: (y * w + x) * 4 + $0, as: UInt8.self)) } }
    }

    static func write(_ images: [CGImage], _ type: UTType, to url: URL, _ about: [[CFString: Any]] = [], all: [CFString: Any] = [:]) throws {
        // (HEIC needs the video hardware, which can be too busy.)
        for _ in 0..<5 {
            let d = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil))
            CGImageDestinationSetProperties(d, all as CFDictionary)
            for (i, image) in images.enumerated() { CGImageDestinationAddImage(d, image, (about.isEmpty ? [:] : about[i % about.count]) as CFDictionary) }
            if CGImageDestinationFinalize(d) { return }
            usleep(300_000)
        }
        Issue.record("\(url.lastPathComponent) couldn't be written")
    }
}

private func seconds(_ work: () throws -> Void) rethrows -> Double { let t = CACurrentMediaTime(); try work(); return CACurrentMediaTime() - t }

/// Waits for something that happens in the background.
private func soon(_ limit: Double = 60, _ test: () -> Bool) async throws -> Bool {
    let end = CACurrentMediaTime() + limit
    while !test() { if CACurrentMediaTime() > end { return false }; try await Task.sleep(nanoseconds: 5_000_000) }
    return true
}

@Suite(.serialized) struct MediaTests {
    private let stage: Stage
    private let pool = MediaPool()
    init() throws { EffectLibrary.install(); stage = try Stage() }

    /// Evenly spaced times.
    private func beat(_ n: Int, _ fps: Double = 30, from: Double = 0) -> [CMTime] {
        let r = FrameRate(fps), first = Int((from * r.value).rounded())
        return (0..<n).map { CMTime(value: Int64(($0 + first) * r.den), timescale: Int32(r.num)) }
    }
    /// The numbers in the pictures shown at these times.
    private func numbers(_ m: MediaItem, _ times: [Double], _ viewer: ID = "v") -> [Int] {
        times.map { Stage.number(pool.frame(m, project: "p", at: $0, viewer: viewer, longSide: 0)) }
    }
    private func forgetPictures() { FrameStore.shared.tidy(decoders: -1, pictures: -1) }
    private func footage(_ m: MediaItem) -> Footage? { if case .footage(let f)? = OpenFiles.shared.open(m, project: "p") { f } else { nil } }

    // MARK: Exact pictures

    @Test(arguments: [24, 23.976, 25, 29.97, 30, 50, 59.94, 60])
    func everyPictureInAnyOrder(_ fps: Double) async throws {
        let n = 100, rate = FrameRate(fps), all = Array(0..<n)
        let m = try await stage.film("a.mp4", times: beat(n, fps))
        #expect(m.fps == fps && abs(m.duration - Double(n) / rate.value) < 1e-3 && m.width == 320 && m.height == 180 && m.codec == "H.264" && !m.hasAudio && !m.hdr)
        // Otherwise this wouldn't test much: pictures made from later ones.
        let stamps = try #require(footage(m)?.table.stamps)
        #expect(stamps != stamps.sorted())

        #expect(numbers(m, all.map { rate.time(ofFrame: $0) }) == all)
        #expect(numbers(m, all.map { (Double($0) + 0.5) / rate.value }) == all)
        // Times that were rounded a little down still mean the same picture.
        #expect(numbers(m, all.map { rate.time(ofFrame: $0) - 1e-6 }) == all)
        #expect(numbers(m, all.map { rate.time(ofFrame: $0) - 0.1 / fps }) == all.map { max(0, $0 - 1) })
        #expect(numbers(m, [-5, 1e6]) == [0, n - 1])
        // How the decoder goes back and jumps has to do with the pictures, not with their times: two rates are enough for that.
        guard fps == 29.97 || fps == 60 else { return }
        forgetPictures()
        #expect(numbers(m, all.reversed().map { rate.time(ofFrame: $0) }, "back") == all.reversed())
        forgetPictures()
        let jumps = all.map { $0 * 37 % n }
        #expect(numbers(m, jumps.map { rate.time(ofFrame: $0) }, "jumps") == jumps)
        for i in [77, 3, 58, 99, 0] { forgetPictures(); #expect(numbers(m, [rate.time(ofFrame: i)]) == [i]) }
    }

    @Test func otherCodecs() async throws {
        for (name, codec, words) in [("h.mov", AVVideoCodecType.hevc, "HEVC"), ("p.mov", .proRes422, "ProRes 422"), ("j.mov", .jpeg, "Motion JPEG")] {
            let m = try await stage.film(name, codec, times: beat(80)), all = Array(0..<80), jumps = all.map { $0 * 27 % 80 }
            #expect(m.codec == words)
            #expect(numbers(m, all.map { Double($0) / 30 }) == all, "\(words)")
            forgetPictures()
            #expect(numbers(m, all.reversed().map { Double($0) / 30 }) == all.reversed(), "\(words)")
            forgetPictures()
            #expect(numbers(m, jumps.map { Double($0) / 30 }) == jumps, "\(words)")
        }
    }

    @Test func unevenTimes() async throws {
        // Phones and screen recordings: pictures come when there is something new.
        let gaps = [33, 33, 34, 100, 16, 17, 250, 33, 8, 9, 500, 33]
        var ms = [0]
        for i in 0..<90 { ms.append(ms[i] + gaps[i % gaps.count]) }
        let m = try await stage.film("v.mov", times: ms.map { CMTime(value: Int64($0), timescale: 1000) })
        let end = try #require(ms.last)
        let asked = Array(stride(from: 0, to: end, by: 41)) + Array(stride(from: end, to: 0, by: -173))
        #expect(numbers(m, asked.map { (Double($0) + 0.5) / 1000 }) == asked.map { t in (ms.lastIndex { $0 <= t }) ?? 0 })
        #expect(numbers(m, ms.map { Double($0) / 1000 }) == Array(ms.indices))
    }

    @Test func pictureThatComesLate() async throws {
        let m = try await stage.film("late.mov", times: beat(30, from: 0.5))
        #expect(numbers(m, [0, 0.4, 0.5, 0.55, 1]) == [0, 0, 0, 1, 15])
        #expect(abs(m.duration - 1.5) < 0.01)
    }

    @Test func framesOfAProject() async throws {
        // A clip on a timeline of another rate, trimmed, slowed down, and cut in two.
        let m = try await stage.film("c.mp4", times: beat(150, 23.976)), rate = FrameRate(23.976), out = FrameRate(29.97)
        var a = Clip(id: "a", kind: .video, name: "a", start: 0.5, duration: 1), b = a
        a.sourceIn = 1; a.speed = 0.5
        b.id = "b"; b.start = 1.5; b.sourceIn = 1.5; b.speed = 1
        for k in 15..<75 {
            let t = out.time(ofFrame: k), c = t < b.start - 1e-9 ? a : b, s = c.sourceTime(at: t - c.start)
            #expect(numbers(m, [s], c.id) == [Int((s * rate.value + 1e-3).rounded(.down))], "frame \(k)")
        }
    }

    @Test func samePictureSameIdentity() async throws {
        let m = try await stage.film("i.mp4", times: beat(40)), other = MediaPool()
        let ids = (0..<40).compactMap { pool.frame(m, project: "p", at: Double($0) / 30, viewer: "v", longSide: 0)?.identity }
        #expect(Set(ids).count == 40)
        #expect((0..<40).compactMap { other.frame(m, project: "p", at: (Double($0) + 0.6) / 30, viewer: "w", longSide: 5)?.identity } == ids)
    }

    /// The rules for times, without files.
    @Test func timesInFiles() {
        // QuickTime likes 1/600 s, other programs 1/1000: pictures land beside the beat, and still belong to it.
        for (fps, scale) in [(29.97, 600.0), (59.94, 1000), (60, 1000), (23.976, 1000), (24, 600), (25, 90000)] {
            let r = FrameRate(fps), t = FrameTable(stamps: (0..<500).map { Int64((r.time(ofFrame: $0) * scale).rounded()) }, scale: scale, starts: [0])
            #expect(t.steady && t.rate == r.value, "\(fps)")
            #expect((0..<500).allSatisfy { t.picture(at: r.time(ofFrame: $0)) == $0 && t.picture(at: r.time(ofFrame: $0) - 0.02 / fps) == max(0, $0 - 1) }, "\(fps)")
        }
        // Stored 0 3 1 2 6 4 5: shown in order of time.
        let b = FrameTable(stamps: [0, 3, 1, 2, 6, 4, 5], scale: 30, starts: [0, 4])
        #expect(b.samples == [0, 2, 3, 1, 5, 6, 4] && b.pictures == [0, 3, 1, 2, 6, 4, 5])
        // 4 and 5 are shown before the start they are stored after, so they need the one before that.
        #expect(b.start(for: 4) == 4 && b.start(for: 5) == 0 && b.start(for: 3) == 0 && b.start(for: 4, except: [4]) == 0)
        // Trimmed without encoding again: what comes before the cut is stored, but not shown.
        let cut = FrameTable(stamps: (0..<90).map { Int64($0) }, scale: 30, starts: [0, 30, 60], edits: [.init(source: 1.5, length: 1, start: 0)])
        #expect(cut.count == 30 && cut.samples.first == 45 && cut.picture(at: 0.5) == 15 && abs(cut.end - 1) < 1e-9)
        // Half speed, and a pause before it.
        let slow = FrameTable(stamps: (0..<30).map { Int64($0) }, scale: 30, starts: [0], edits: [.init(source: 0, length: 1, start: 0.5, speed: 0.5)])
        #expect(slow.count == 30 && slow.picture(at: 0) == 0 && slow.picture(at: 0.5 + 10.0 / 15) == 10 && abs(slow.end - 2.5) < 1e-9)
        #expect(FrameTable(stamps: [], scale: 1, starts: []).count == 0 && FrameTable(stamps: [7], scale: 30, starts: [0]).picture(at: 100) == 0)
    }

    // MARK: How pictures are meant

    @Test func turnedAndMirrored() async throws {
        let w = CGFloat(Stage.width), h = CGFloat(Stage.height), engine = RenderEngine(media: pool), strips = Filmstrips(folder: stage.file("thumbs"))
        let red = [255, 0, 0, 255], green = [0, 255, 0, 255], blue = [0, 0, 255, 255], white = [255, 255, 255, 255]
        // What is upper left, upper right, lower left, lower right after each transform.
        let cases: [(CGAffineTransform, Int, Bool, [[Int]])] = [
            (.identity, 0, false, [red, green, blue, white]),
            (CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0), 1, false, [blue, red, white, green]),
            (CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h), 2, false, [white, blue, green, red]),
            (CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w), 3, false, [green, white, red, blue]),
            (CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0), 0, true, [green, red, white, blue]),
            (CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0), 1, true, [red, blue, green, white]),
        ]
        let picture = try Stage.corners(Stage.width, Stage.height)
        for (i, (turn, turns, mirrored, corners)) in cases.enumerated() {
            let m = try await stage.film("t\(i).mov", times: beat(2, from: 1), format: kCVPixelFormatType_32BGRA, turn: turn, more: Stage.rec709) { b, _ in
                let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: Stage.width, height: Stage.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                c?.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            let f = try #require(pool.frame(m, project: "p", at: 0, viewer: "v", longSide: 0))
            #expect(f.turns == turns && f.mirrored == mirrored && f.uprightWidth == m.width && m.width == (turns % 2 == 0 ? 320 : 180), "\(i)")
            let s = try shot(m, engine)
            #expect([(4, 4), (s.w - 5, 4), (4, s.h - 5), (s.w - 5, s.h - 5)].enumerated().allSatisfy { s.near($1.0, $1.1, corners[$0], 12) }, "\(i)")
            // Thumbnails too. macOS makes the one at 1 s, but none before the first picture: that one comes from our decoder.
            for t in [0.0, 1] {
                strips.request(m, project: "p", at: t, height: 96) {}
                #expect(try await soon { strips.cached(m, project: "p", at: t, height: 96) != nil }, "\(i)")
                let small = try #require(strips.cached(m, project: "p", at: t, height: 96)), got = Stage.corners(of: small)
                #expect(small.height == 96 && zip(got, corners).allSatisfy { zip($0, $1).allSatisfy { abs($0 - $1) < 30 } }, "\(i) at \(t): \(got)")
            }
        }
        #expect(try await soon { strips.isIdle })
    }

    /// What the renderer makes of a file that fills the picture.
    private func shot(_ m: MediaItem, _ engine: RenderEngine, at t: Double = 0) throws -> Shot {
        var p = Project(id: "p", name: "P", width: m.width, height: m.height, fps: 30)
        var c = Clip(id: "c", kind: m.kind == .image ? .image : .video, name: "c", duration: 100)
        c.media = m.id
        p.media = [m]
        p.edit("main") { $0.clips = [c] }
        let o = try engine.render(p, at: t)
        #expect(o.problems.isEmpty, "\(o.problems)")
        return Shot(o.texture)
    }

    @Test func transparentVideo() async throws {
        // Left opaque, right half see-through, with colors that aren't multiplied: as other programs export it.
        let m = try await stage.film("alpha.mov", .proRes4444, times: beat(12), format: kCVPixelFormatType_32BGRA, more: Stage.rec709) { b, i in
            Stage.draw(i, b)
            CVBufferSetAttachment(b, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_StraightAlpha, .shouldPropagate)
            guard let base = CVPixelBufferGetBaseAddress(b) else { return }
            for y in 30..<Stage.height { for x in 0..<Stage.width { base.storeBytes(of: x < 160 ? 0xFFC86432 : 0x80C86432, toByteOffset: y * CVPixelBufferGetBytesPerRow(b) + x * 4, as: UInt32.self) } }
        }
        #expect(m.codec == "ProRes 4444" && numbers(m, (0..<12).map { Double($0) / 30 }) == Array(0..<12))
        let f = try #require(pool.frame(m, project: "p", at: 0, viewer: "v", longSide: 0)), b = try #require(f.pixels)
        #expect(f.hasAlpha && CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_64RGBAHalf)
        let left = Stage.color(b, 80, 100).map { $0 * 255 }, right = Stage.color(b, 240, 100).map { $0 * 255 }
        #expect(zip(left, [200, 100, 50, 255]).allSatisfy { abs($0 - $1) < 4 }, "\(left)")
        #expect(zip(right, [100.4, 50.2, 25.1, 128]).allSatisfy { abs($0 - $1) < 3 }, "\(right)")
    }

    @Test func highDynamicRange() async throws {
        let colors: [String: Any] = [AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]]
        let m = try await stage.film("hlg.mov", .hevc, times: beat(60), format: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, more: colors, compression: [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String])
        #expect(m.hdr && m.codec == "HEVC")
        let order = (0..<60).map { $0 * 23 % 60 }
        #expect(numbers(m, order.map { Double($0) / 30 }) == order)
        let f = try #require(pool.frame(m, project: "p", at: 0, viewer: "v", longSide: 0))
        #expect(f.transfer == .hlg && f.primaries == .bt2020 && f.matrix == .bt2020 && f.tenBit && !f.fullRange && !f.hasAlpha)
    }

    @Test func colorTags() {
        func info(_ m: CFString?, _ p: CFString?, _ t: CFString?) -> ColorInfo? {
            var d: [String: Any] = [:]
            d[kCVImageBufferYCbCrMatrixKey as String] = m; d[kCVImageBufferColorPrimariesKey as String] = p; d[kCVImageBufferTransferFunctionKey as String] = t
            return ColorInfo(d)
        }
        #expect(info(nil, nil, nil) == nil && ColorInfo.usual(width: 720, height: 576).matrix == .bt601 && ColorInfo.usual(width: 1280, height: 720).matrix == .bt709 && ColorInfo.usual(width: 1080, height: 1920).matrix == .bt709)
        let pq = info(nil, nil, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ)
        #expect(pq?.transfer == .pq && pq?.primaries == .bt2020 && pq?.matrix == .bt2020)
        let phone = info(kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferColorPrimaries_P3_D65, kCVImageBufferTransferFunction_ITU_R_709_2)
        #expect(phone?.primaries == .p3 && phone?.matrix == .bt709 && phone?.transfer == .sdr)
        #expect(info(nil, kCVImageBufferColorPrimaries_SMPTE_C, nil)?.matrix == .bt601)
        let screen = info(kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunction_sRGB)
        #expect(screen?.transfer == .srgb && screen?.primaries == .bt709 && screen?.matrix == .bt709 && screen?.transfer.isHDR == false)
    }

    // MARK: Many at once, and little memory

    @Test func sixLayers() async throws {
        let codecs: [AVVideoCodecType] = [.h264, .hevc, .proRes422, .h264, .hevc, .jpeg]
        var items: [MediaItem] = []
        for (i, c) in codecs.enumerated() {
            var m = try await stage.film("s\(i).mov", c, times: beat(90), first: i * 1000)
            m.id = "m\(i)"
            items.append(m)
        }
        // Everybody reads their own file, some forward and some backward, and all the first one too.
        let pool = pool, files = items
        nonisolated(unsafe) var wrong = [Int](repeating: 0, count: 6)
        DispatchQueue.concurrentPerform(iterations: 6) { i in
            for k in 0..<90 {
                let n = i % 2 == 0 ? k : 89 - k
                if Stage.number(pool.frame(files[i], project: "p", at: Double(n) / 30, viewer: "a\(i)", longSide: 0)) != i * 1000 + n { wrong[i] += 1 }
                if Stage.number(pool.frame(files[0], project: "p", at: Double((k + i * 15) % 90) / 30, viewer: "b\(i)", longSide: 0)) != (k + i * 15) % 90 { wrong[i] += 1 }
            }
        }
        #expect(wrong == [0, 0, 0, 0, 0, 0])

        // The same through the renderer: three by two.
        var p = Project(id: "p", name: "P", width: 960, height: 360, fps: 30)
        p.media = items
        p.edit("main") { comp in
            comp.clips = items.indices.map { i in
                var c = Clip(id: "c\(i)", kind: .video, name: "c", lane: i, duration: 3)
                c.media = "m\(i)"
                c.props["scale"] = 50
                c.props["position"] = Prop(.point(Vec2(Double(i % 3 - 1) * 320, i < 3 ? -90 : 90)))
                return c
            }
        }
        let engine = RenderEngine(media: pool)
        for k in [0, 1, 2, 40, 41, 12, 11, 89] {
            let o = try engine.render(p, at: Double(k) / 30), s = Shot(o.texture)
            #expect(o.problems.isEmpty, "\(o.problems)")
            for i in 0..<6 {
                let n = (0..<16).reduce(0) { s.at(i % 3 * 320 + $1 * 20 + 10, i / 3 * 180 + 10)[1] > 127 ? $0 | 1 << $1 : $0 }
                #expect(n == i * 1000 + k, "layer \(i)")
            }
        }
    }

    /// Films that bring the picture anew bit by bit say that decoding can begin where it can't. Then it goes back until it can.
    @Test func startsThatAreNone() async throws {
        let url = stage.file("false.mp4")
        _ = try await stage.film("false.mp4", times: beat(90), group: 15, compression: [AVVideoAllowFrameReorderingKey: false])
        // The file's list of starts: all but the first are five pictures late now.
        var data = try Data(contentsOf: url)
        let list = try #require(data.range(of: Data("stss".utf8))).upperBound + 4, count = Int(data[list + 3])
        #expect(count == 6)
        for i in 1..<count { data[list + 4 + 4 * i + 3] += 5 }
        try data.write(to: url)
        let m = try await stage.item(url), film = try #require(footage(m))
        #expect(film.table.starts == [0, 20, 35, 50, 65, 80])
        let began = CACurrentMediaTime()
        #expect(numbers(m, [70.5 / 30, 12.5 / 30, 55.5 / 30, 88.5 / 30], "v") == [70, 12, 55, 88])
        #expect(CACurrentMediaTime() - began < 1)
        #expect(FrameStore.shared.lock.withLock { film.falseStarts } == [20, 35, 50, 65, 80])
    }

    /// What the data itself says about it, part by part.
    @Test func whatNeedsOthers() throws {
        /// A number as these formats write it.
        func n(_ k: Int) -> String { let b = String(k + 1, radix: 2); return String(repeating: "0", count: b.count - 1) + b }
        func part(_ head: [UInt8], _ bits: String, more: Int = 20) -> [UInt8] {
            var b = bits + "1"
            while b.count % 8 != 0 { b += "0" }
            let bytes: [UInt8] = stride(from: 0, to: b.count, by: 8).map { i in UInt8(b.dropFirst(i).prefix(8), radix: 2)! }
            return head + bytes + [UInt8](repeating: 0xA5, count: more)
        }
        func needs(_ parts: [[UInt8]], sizes: Int = 4, isHEVC: Bool = false) throws -> Bool {
            var all: [UInt8] = []
            for p in parts { all += (sizes == 4 ? [0, 0] : []) + [UInt8(p.count >> 8), UInt8(p.count & 255)] + p }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: all.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: all.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            #expect(all.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: all.count) } == noErr)
            return VideoDecoder.needsOthers(try #require(block), sizes: sizes, isHEVC: isHEVC)
        }
        // H.264: where each part begins in the picture, and what it is made from.
        func slice(_ at: Int, _ type: Int, true start: Bool = false, more: Int = 20) -> [UInt8] { part([start ? 0x65 : 0x41], n(at) + n(type), more: more) }
        let about: [UInt8] = [0x06, 0x05, 0x01, 0xFF, 0x80]
        #expect(try !needs([slice(0, 7, true: true)]))
        #expect(try !needs([about, slice(0, 7)]) && !needs([about, slice(0, 2)]) && !needs([slice(0, 4)]) && !needs([slice(0, 9)]))
        for type in [0, 1, 3, 5, 6, 8] { #expect(try needs([about, slice(0, type)]), "\(type)") }
        // A large picture in four parts, each of them made from nothing else, and one where only the first is.
        #expect(try !needs([0, 8100, 16200, 24300, 36863].map { slice($0, 7) }))
        #expect(try needs([slice(0, 2), slice(8100, 0)]) && needs([slice(0, 2), slice(36863, 5)]))
        // Two halves, the second made from the first.
        #expect(try !needs([slice(0, 7, true: true), slice(0, 5)]))
        #expect(try !needs([slice(0, 7), slice(510, 7), slice(0, 5), slice(510, 5)]))
        // Tiny ones, at the very end, and lengths in two bytes.
        #expect(try needs([about, slice(0, 5, more: 0)]) && !needs([about, slice(0, 7, more: 0)]))
        #expect(try needs([about, slice(0, 5)], sizes: 2) && !needs([about, slice(0, 7)], sizes: 2))
        #expect(try !needs([about]) && !needs([[0x41]]))
        // HEVC: whether it is the first part, the settings, what it is made from.
        func hevc(_ kind: UInt8, _ type: Int, first: Bool = true) -> [UInt8] { part([kind << 1, 1], (first ? "1" : "0") + n(0) + n(type)) }
        for kind in [16, 19, 20, 21] as [UInt8] { #expect(try !needs([hevc(39, 0), hevc(kind, 0)], isHEVC: true)) }
        #expect(try !needs([hevc(1, 2)], isHEVC: true) && needs([hevc(1, 1)], isHEVC: true) && needs([hevc(0, 0)], isHEVC: true) && needs([hevc(1, 0, first: false), hevc(1, 1)], isHEVC: true))
    }

    /// Films of pictures that need every one before them, and room for only so many pictures, as a program has that works for agents.
    private func thrift(_ names: [String], _ count: Int, room: Int, _ use: ([MediaItem]) async throws -> Void) async throws {
        let store = FrameStore.shared, most = store.most
        var films: [MediaItem] = []
        for n in names { var m = try await stage.film("\(n).mp4", times: beat(count), group: count, compression: [AVVideoAllowFrameReorderingKey: false]); m.id = n; films.append(m) }
        forgetPictures()
        MediaPool.sparing = true
        defer { MediaPool.sparing = false; store.lock.withLock { store.most = most } }
        // (With what the hardware puts around each.)
        store.lock.withLock { store.most = room * 94_000 }
        try await use(films)
    }

    /// Large layers take their time, all together more than a second for one picture. Each goes on where it was all the same.
    @Test func layersThatTakeLong() async throws {
        try await thrift(["l1", "l2", "l3"], 60, room: 7) { films in
            for k in 0..<7 { for m in films { #expect(numbers(m, [(Double(k) + 0.5) / 30], m.id) == [k]); try await Task.sleep(for: .milliseconds(420)) } }
            let done = films.compactMap { footage($0) }.map { f in FrameStore.shared.lock.withLock { f.decoders.map(\.arrivals) } }
            #expect(done.allSatisfy { $0.count == 1 && $0[0] <= 14 }, "\(done)")
        }
    }

    /// Of what goes by four times as fast only what shows is kept: with the rest there was no room for the other layers, and all began at the start again.
    @Test func fastLayers() async throws {
        try await thrift(["f1", "f2", "f3"], 240, room: 10) { films in
            for k in 0..<40 { for m in films { #expect(numbers(m, [(Double(k * 4) + 0.5) / 30], m.id) == [k * 4]) } }
            let done = films.compactMap { footage($0) }.map { f in FrameStore.shared.lock.withLock { f.decoders.map(\.arrivals) } }
            #expect(done.allSatisfy { $0.count == 1 && $0[0] <= 190 }, "\(done)")
        }
    }

    /// An export knows beforehand how many pictures effects need at a time, back and ahead: all along, only now and then, or more and more. There is room for just
    /// these then, and none is decoded twice. (`short`: in a film with a key frame every second the decoder went to and fro between two of them at the beginning of a clip.
    /// `uneven`: a recording with many more pictures than usual in the half second before the clip. Trails build on their own last result and need none of them, except for the
    /// second part of a clip that was cut in two: that goes on from what was before.)
    @Test(arguments: ["filmStrip", "tapeRewind", "tapePause", "signalLoss", "a group", "an adjustment", "filmStrip short", "tapeRewind short", "filmStrip uneven", "trails", "trails cut", "trails short"]) func roomForWhatEffectsNeed(_ way: String) async throws {
        let store = FrameStore.shared, usual = store.most, isShort = way.hasSuffix(" short"), isUneven = way.hasSuffix(" uneven"), n = isUneven ? 155 : 110
        let m = try await stage.film("large.mov", .hevc, times: isUneven ? beat(30) + beat(60, 120, from: 1) + beat(65, from: 1.5) : beat(n), group: isShort ? 30 : n,
                                     more: [AVVideoWidthKey: isUneven ? 1920 : 3840, AVVideoHeightKey: isUneven ? 1080 : 2160], compression: [AVVideoAllowFrameReorderingKey: false, AVVideoAverageBitRateKey: 20_000_000])
        var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 30)
        p.media = [m]
        var fx = Effect(id: "e", type: way.hasPrefix("a ") || way.hasPrefix("an ") ? "filmStrip" : String(way.split(separator: " ")[0]))
        if way.hasSuffix(" cut") { fx.ahead = 1 }
        var c = Clip(id: "c", kind: .video, name: "c", lane: 0, duration: 1.6)
        c.media = m.id
        c.sourceIn = 1.5
        var over = Clip(id: "g", kind: way == "a group" ? .comp : .adjustment, name: "g", lane: 1, duration: 1.6)
        over.effects = [fx]
        switch way {
        case "a group":
            p.comps.append(Comp(id: "inner", name: "Inner", width: 320, height: 180, fps: 30))
            p.edit("inner") { $0.clips = [c] }
            over.comp = "inner"
            p.edit("main") { $0.clips = [over] }
        case "an adjustment": p.edit("main") { $0.clips = [c, over] }
        default:
            c.effects = [fx]
            p.edit("main") { $0.clips = [c] }
        }
        defer { MediaPool.sparing = false; store.lock.withLock { store.most = usual } }
        store.lock.withLock { store.most = 1200 << 20 }
        let all = try cost(p, sparing: false), few = try cost(p, sparing: true)
        // (What was before a cut it may go through once more, from the key frame on: keeping it all the time would take more than that costs.)
        #expect(few.count <= all.count + (way == "trails cut" ? 56 : 6), "\(way): \(few.count) instead of \(all.count)")
        #expect(all.room == 1200 << 20 && few.room < 900 << 20, "\(way): \(few.room >> 20) MB")
    }

    /// How much room clips need that show the same film: counted picture by picture, it is what one finds by going through it frame by frame. Also when there are many of them.
    @Test func roomBetweenClips() {
        var g = SystemRandomNumberGenerator()
        func slowly(_ ways: [Footage.Way], _ from: [Int], _ here: [Int], _ few: Int) -> Int {
            let end = ways.map { $0.frames(to: $0.last) }.max() ?? 0
            var most = 0
            for t in 0...Int(max(0, end).rounded(.up)) {
                var come = Set(here), go: Set<Int> = []
                for (w, from) in zip(ways, from) {
                    let p = w.place(after: Double(t) + 1e-7)
                    come.formUnion(min(from, w.at, p)...max(w.at, p))
                    let isOver = (Double(t) + 1e-7) * w.pace.magnitude >= Double(abs(w.last - w.at) + 1)
                    if !isOver, let r = w.rest(after: Double(t) + 1e-7, without: few * max(1, Int(w.pace.magnitude))) { go.formUnion(r) }
                }
                most = max(most, come.intersection(go).count)
            }
            return most / (ways.map(\.step).min() ?? 1)
        }
        for n in 0..<400 {
            let ways = (0..<Int.random(in: 1...6, using: &g)).map { _ in
                let at = Int.random(in: 0...80, using: &g), pace = [1, 1, 2, 3, 0.5, 0.3, 1.5, -1, -2, -0.4, 0].randomElement(using: &g)!, long = Double(Int.random(in: 0...50, using: &g))
                return Footage.Way(at: at, last: max(0, at + Int(long * pace)), pace: pace)
            }
            let from = ways.map { max(0, $0.at - Int.random(in: 0...12, using: &g)) }, here = (0..<Int.random(in: 0...20, using: &g)).map { _ in Int.random(in: 0...120, using: &g) }, few = Int.random(in: 0...4, using: &g)
            let quick = Footage.shared(ways, from: from, here: here, few: few), right = slowly(ways, from, here, few)
            #expect(quick == right, "\(n): \(quick) instead of \(right), \(ways), from \(from), here \(here), few \(few)")
        }
        #expect(Footage.shared([], from: [], here: [1], few: 1) == 0)
        // A wall of a hundred of them, and two that go through a film of two hours: a moment each.
        let wall = (0..<100).map { Footage.Way(at: $0 * 7 % 90, last: $0 * 7 % 90 + 300, pace: 1) }, long = [0, 40].map { Footage.Way(at: $0, last: 216_000 + $0, pace: 1) }
        let began = CACurrentMediaTime()
        #expect(Footage.shared(wall, from: wall.map(\.at), here: [], few: 3) == 89 - 3 + 1 && Footage.shared(long, from: [0, 40], here: [], few: 3) == 40 - 3 + 1)
        #expect(CACurrentMediaTime() - began < 1.5)
    }

    /// What effects need besides what a clip shows, before and after it: in its first frame and at most.
    @Test func reachOfEffects() throws {
        var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 30)
        func clip(_ id: ID, _ kind: ClipKind = .video, _ effect: String? = nil, lane: Int = 0) -> Clip {
            var c = Clip(id: id, kind: kind, name: id, lane: lane, duration: 4)
            c.sourceIn = 10
            c.effects = effect.map { [Effect(id: id + "e", type: $0)] } ?? []
            return c
        }
        func reach(_ clips: [Clip], from t: Double = 0, outside: Evaluator.Reach = .init()) throws -> Evaluator.Reach {
            p.edit("main") { $0.clips = clips }
            return Evaluator(project: p, comp: try #require(p.comp("main"))).reach(of: clips[0], from: t, outside: outside)
        }
        func isNear(_ r: ClosedRange<Double>, _ a: Double, _ b: Double) -> Bool { abs(r.lowerBound - a) < 0.02 && abs(r.upperBound - b) < 0.02 }
        #expect(try reach([clip("a")]) == .init())
        // Echoes of the last half second or so, and a tape that shows what comes: seven times 0.12 seconds ahead.
        let echo = try reach([clip("a", .video, "filmStrip")]), back = -echo.most.lowerBound
        #expect(back > 0.3 && isNear(echo.first, -back, 0) && isNear(echo.most, -back, 0))
        let tape = try reach([clip("a", .video, "tapeRewind")])
        #expect(isNear(tape.first, 0, 0.84) && isNear(tape.most, 0, 0.84))
        // Played backwards at double speed, what was before is later in the film.
        var c = clip("a", .video, "tapeRewind")
        c.reversed = true
        c.speed = 2
        #expect(isNear(try reach([c]).most, -1.68, 0))
        // One that holds the picture asks for nothing at first, and for more and more.
        let pause = try reach([clip("a", .video, "tapePause")])
        #expect(isNear(pause.first, 0, 0) && pause.most.lowerBound < -1)
        // One that builds on its own last result needs the frame before it to begin with, and those that are left out when it is drawn at eight times the speed.
        let trails = try reach([clip("a", .video, "trails")])
        #expect(isNear(trails.first, -1.0 / 30, 0) && isNear(trails.most, -1.0 / 30, 0))
        let e = Evaluator(project: p, comp: try #require(p.comp("main"))), t = p.comps[0].clips[0]
        #expect(isNear(e.reach(of: t, step: 8).most, -8.0 / 30, 0))
        // Alone, or without that result, it needs what was before: from the beginning of the clip on, or of what that was cut from.
        #expect(abs(e.past(of: t, at: 0) - 1.0 / 30) < 1e-6 && abs(e.past(of: t, at: 0.5) - 16.0 / 30) < 1e-6 && e.past(of: t, at: 3) > 0.6 && e.past(of: t, at: 3) == e.past(of: t, at: 3.5))
        #expect(e.past(of: t, at: 3) { fx, def, all in fx.id == "ae" && def.id == "trails" && all > 20 ? 2 : 100 } == 2.0 / 30)
        // An adjustment above sees nothing of what was before the clip, and a part of it soon after its beginning. With both of them it is as much as both need.
        let over = clip("b", .adjustment, "filmStrip", lane: 1)
        let above = try reach([clip("a"), over]), later = try reach([clip("a"), over], from: 0.2), both = try reach([clip("a", .video, "tapeRewind"), over], from: 2)
        #expect(isNear(above.first, 0, 0) && isNear(above.most, -back, 0) && isNear(later.first, -0.2, 0))
        #expect(isNear(both.first, -back, 0.84) && isNear(both.most, -back, 0.84))
        // Below it, or somewhere else, it is of no matter.
        var far = over
        far.start = 9
        #expect(try reach([clip("a", lane: 2), over]) == .init() && reach([clip("a"), far]) == .init())
        var outside = Evaluator.Reach()
        outside.most = -1...0.5
        let inside = try reach([clip("a")], outside: outside)
        #expect(isNear(inside.first, 0, 0) && isNear(inside.most, -1, 0.5))
    }

    /// All of them know that at any time and any speed, right where one takes its next picture, too, and however someone has set it.
    @Test func everyEffectKnowsWhatItNeeds() throws {
        EffectRegistry.shared.register([EffectDef("odd", "Odd", .stylize, about: "", params: [.number("rate", "Rate", 4, 0...30)], passes: [], memory: .held { $0["rate"] > 20 ? .infinity : $0["rate"] }, shader: "")])
        var count = 0
        for def in EffectRegistry.shared.all {
            if case .none = def.memory { continue }
            let odd: [[String: Value]] = def.id == "odd" ? [["rate": .number(25)], ["rate": .number(0)]] : []
            for settings in [[:]] + def.presets.map(\.values) + odd {
                for fps in [23.976, 25, 30, 60] {
                    var c = Clip(id: "a", kind: .video, name: "a", duration: 3)
                    c.effects = [Effect(id: "e", type: def.id, params: settings.mapValues { Prop($0) })]
                    c.effects[0].ahead = count % 3 == 1 ? 0.1 : 0
                    var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 30)
                    p.edit("main") { $0.clips = [c]; $0.fps = fps }
                    let e = Evaluator(project: p, comp: try #require(p.comp("main"))), rate = e.comp.rate.value
                    for n in 0..<Int(3 * rate) { #expect(e.past(of: c, at: Double(n) / rate) >= 0) }
                    let r = e.reach(of: c)
                    #expect(r.most.lowerBound <= r.first.lowerBound && r.first.upperBound <= r.most.upperBound && r.most.lowerBound.isFinite && r.most.upperBound.isFinite, "\(def.id)")
                    count += 1
                }
            }
        }
        #expect(count > 200)
    }

    /// With a time remap a clip may go to and fro. What it has shown can come back then.
    @Test func goesOneWay() throws {
        var c = Clip(id: "a", kind: .video, name: "a", duration: 4)
        func way(_ keys: [(Double, Double)], _ a: Double = 0, _ b: Double = 4) -> Bool {
            c.props["timeRemap"] = keys.isEmpty ? nil : Prop(.number(0), keys: keys.map { Keyframe($0.0, .number($0.1)) })
            return Evaluator(project: Project(id: "p", name: "P"), comp: Comp(id: "main", name: "Main")).goesOneWay(c, from: a, to: b)
        }
        #expect(way([]) && way([(0, 0), (4, 8)]) && way([(0, 8), (4, 0)]) && way([(0, 0), (2, 3), (3, 3), (4, 5)]))
        #expect(!way([(0, 0), (2, 3), (4, 1)]) && way([(0, 0), (2, 3), (4, 1)], 2, 4) && way([(0, 0), (2, 3), (4, 1)], 0, 2))
    }

    /// How many samples are decoded for an export, and the most memory there is for its pictures.
    private func cost(_ p: Project, sparing: Bool) throws -> (count: Int, room: Int) {
        let store = FrameStore.shared, before = store.lock.withLock { store.arrivals }
        MediaPool.sparing = sparing
        forgetPictures()
        var room = 0
        let r = try Exporter.export(p, to: stage.file("out.mp4"), ExportSettings(), media: MediaPool(.export), sound: Mixer(), subjects: nil) { _ in room = max(room, store.lock.withLock { store.limit }); return true }
        #expect(r.problems.isEmpty, "\(r.problems)")
        return (store.lock.withLock { store.arrivals } - before, room)
    }

    /// Clips of an export that show the same film: elsewhere, faster, slower, backwards. As it is known where each of them goes, there is room for just what one brings and
    /// another needs later, and nothing is decoded beyond where they end. (In front of the colon: where it begins, after it: how fast. One line after the other, or both at once.)
    @Test(arguments: ["0:1", "0:1/2:1", "0:1/0:1", "0:1/0:2", "0:1/0:-1", "0:1/0:0.3", "0:1/0:2/0:3", "0:1/0.3:1/0.6:1", "0:1|1.2:1"]) func clipsOfOneFilm(_ way: String) async throws {
        let store = FrameStore.shared, usual = store.most, n = 110, long = 1.2
        let m = try await stage.film("large.mov", .hevc, times: beat(n), group: n, more: [AVVideoWidthKey: 3840, AVVideoHeightKey: 2160], compression: [AVVideoAllowFrameReorderingKey: false, AVVideoAverageBitRateKey: 20_000_000])
        var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 30)
        p.media = [m]
        let isRow = way.contains("|")
        for (i, s) in way.split(whereSeparator: { "/|".contains($0) }).enumerated() {
            let x: [Double] = s.split(separator: ":").map { Double($0) ?? 0 }
            var c = Clip(id: "c\(i)", kind: .video, name: "c", lane: isRow ? 0 : i, start: isRow ? Double(i) * long : 0, duration: long)
            c.media = m.id
            c.sourceIn = x[0]
            c.speed = abs(x[1])
            c.reversed = x[1] < 0
            p.edit("main") { $0.clips.append(c) }
        }
        defer { MediaPool.sparing = false; store.lock.withLock { store.most = usual } }
        store.lock.withLock { store.most = 1200 << 20 }
        let all = try cost(p, sparing: false), few = try cost(p, sparing: true)
        #expect(few.count <= all.count + 6, "\(way): \(few.count) instead of \(all.count)")
        // (Backwards takes more: two seconds.)
        #expect(all.room == 1200 << 20 && (few.room < 700 << 20 || way.contains("-")), "\(way): \(few.room >> 20) MB")
        if isRow { #expect(few.count < 80 && few.room == 256 << 20) }
    }

    /// A slow clip gets to its pictures late, and a fast one of the same film needs others sooner. But backwards they are the dearest: for each that made room for those, decoding would
    /// begin at the key frame again.
    @Test func slowAndBackwards() async throws {
        let store = FrameStore.shared, usual = store.most, n = 150
        let m = try await stage.film("large.mov", .hevc, times: beat(n), group: n, more: [AVVideoWidthKey: 3840, AVVideoHeightKey: 2160], compression: [AVVideoAllowFrameReorderingKey: false, AVVideoAverageBitRateKey: 20_000_000])
        var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 60)
        p.media = [m]
        for (i, x) in [(from: 0.2, speed: 2.0), (from: 4, speed: -0.3)].enumerated() {
            var c = Clip(id: "c\(i)", kind: .video, name: "c", lane: i, duration: 2.4)
            c.media = m.id
            c.sourceIn = x.from
            c.speed = abs(x.speed)
            c.reversed = x.speed < 0
            p.edit("main") { $0.clips.append(c) }
        }
        defer { MediaPool.sparing = false; store.lock.withLock { store.most = usual } }
        store.lock.withLock { store.most = 500 << 20 }
        let all = try cost(p, sparing: false), few = try cost(p, sparing: true)
        #expect(few.count <= all.count + 6, "\(few.count) instead of \(all.count)")
    }

    /// What an export knows beforehand has to be true. A clip shows longer when a transition leads to the next one, which is still far away when a long clip comes on screen, and a
    /// group can be in use twice at once, at different places. (A picture that was taken for one that nobody needs any more was decoded anew from the beginning of the film.)
    @Test(arguments: ["a transition", "a transition backwards", "a group twice", "a group in a group twice"]) func whatIsKnownBeforehand(_ way: String) async throws {
        let store = FrameStore.shared, usual = store.most, n = 110
        let m = try await stage.film("large.mov", .hevc, times: beat(n), group: n, more: [AVVideoWidthKey: 3840, AVVideoHeightKey: 2160], compression: [AVVideoAverageBitRateKey: 20_000_000])
        var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 30)
        p.media = [m]
        func clip(_ id: ID, _ start: Double, _ long: Double, from: Double, comp: ID? = nil, lane: Int = 0) -> Clip {
            var c = Clip(id: id, kind: comp == nil ? .video : .comp, name: id, lane: lane, start: start, duration: long)
            if let comp { c.comp = comp } else { c.media = m.id }
            c.sourceIn = from
            return c
        }
        func inner(_ id: ID, _ clips: [Clip]) { p.comps.append(Comp(id: id, name: id, width: 320, height: 180, fps: 30)); p.edit(id) { $0.clips = clips } }
        var fade = Transition(type: "crossfade")
        fade.duration = 0.6
        if way.hasPrefix("a transition") {
            let isBack = way.hasSuffix("backwards")
            var a = clip("a", 0, isBack ? 1.2 : 2.4, from: isBack ? 0 : 0.8), b = clip("b", a.duration, isBack ? 2.4 : 1.2, from: isBack ? 1 : 0)
            if isBack { b.transitionIn = fade } else { a.transitionOut = fade }
            if isBack {
                inner("inner", [a, b])
                var g = clip("g", 0, 3.6, from: 0, comp: "inner")
                g.reversed = true
                p.edit("main") { $0.clips = [g] }
            } else { p.edit("main") { $0.clips = [a, b] } }
        } else {
            inner("inner", [clip("c", 0, 3.4, from: 0.1)])
            var name = "inner"
            if way.contains("in a group") { inner("outer", [clip("o", 0, 3.4, from: 0, comp: "inner")]); name = "outer" }
            p.edit("main") { $0.clips = [clip("g", 0, 1.2, from: 0, comp: name), clip("h", 0, 1.2, from: 1.6, comp: name, lane: 1)] }
        }
        defer { MediaPool.sparing = false; store.lock.withLock { store.most = usual } }
        store.lock.withLock { store.most = 1200 << 20 }
        let all = try cost(p, sparing: false), few = try cost(p, sparing: true)
        // (Some of what the second clip shows came by on the way to the first one. It isn't kept for so long.)
        #expect(few.count <= all.count + (way.hasPrefix("a transition") ? 40 : 6), "\(way): \(few.count) instead of \(all.count)")
    }

    /// Clips that show the same film at different times: the first one decodes it, and the others find what they need, although that one shows other pictures.
    @Test func layersOfOneFilm() async throws {
        try await thrift(["s1"], 420, room: 60) { films in
            let m = films[0], f = try #require(footage(m)), stats = { FrameStore.shared.lock.withLock { (f.decoders.map(\.arrivals), f.between.bytes) } }
            for k in 0..<70 {
                for (i, v) in ["a", "b", "c"].enumerated() { #expect(numbers(m, [(Double(k * 4 + i * 39) + 0.5) / 30], v) == [k * 4 + i * 39]) }
            }
            let (all, between) = stats()
            #expect(all.count == 3 && all.reduce(0, +) < 560, "\(all)")
            #expect(between > 2 * (39 / 4) * 90_000 && between < 2 * (39 / 4) * 100_000, "\(between)")
            // The others are over.
            for k in 70..<78 { #expect(numbers(m, [(Double(k * 4) + 0.5) / 30], "a") == [k * 4]) }
            #expect(stats().1 == 0)
        }
        // A transition from one place of a film to another is no reason to keep all that lies between them. Only when it goes on and on.
        try await thrift(["s2"], 420, room: 60) { films in
            let f = try #require(footage(films[0])), between = { FrameStore.shared.lock.withLock { f.between.bytes } }
            for k in 0..<40 {
                for (i, v) in ["a", "b"].enumerated() { #expect(numbers(films[0], [(Double(k + i * 200) + 0.5) / 30], v) == [k + i * 200]) }
                #expect(k < 30 ? between() == 0 : between() > 200 * 90_000, "\(k): \(between())")
            }
        }
    }

    /// Thrift is for what doesn't cost time. A second of the past in every picture, backwards, fast, or many layers at once: whatever an export shows, hardly more is
    /// decoded for it than with all the memory. (One picture of 4K takes 12 MB, and a film like this one has to be decoded from its beginning for each that is missing.)
    @Test(arguments: ["past", "backwards", "back twice as fast", "back four times as fast", "rewind", "side by side"]) func thriftCostsNoTime(_ way: String) async throws {
        let store = FrameStore.shared, usual = store.most, n = 110
        let m = try await stage.film("large.mov", .hevc, times: beat(n), group: n, more: [AVVideoWidthKey: 3840, AVVideoHeightKey: 2160], compression: [AVVideoAllowFrameReorderingKey: false, AVVideoAverageBitRateKey: 20_000_000])
        let film = try #require(footage(m))
        /// The pictures that each frame of the video shows, and in which layer.
        let frames: [[(Int, ID)]] = switch way {
        case "past": (30..<90).map { k in (0...8).map { (k - $0 * 30 / 8, "a") } }
        case "backwards": (0..<100).map { [(n - 2 - $0, "a")] }
        case "back twice as fast": (0..<52).map { [(n - 2 - 2 * $0, "a")] }
        case "back four times as fast": (0..<26).map { [(n - 2 - 4 * $0, "a")] }
        // Goes on, back quickly over the last second, and on again from there.
        case "rewind": (0..<4).flatMap { r in (0..<20).map { [(r * 15 + 30 + $0, "a")] } + (0..<8).map { [(r * 15 + 50 - 4 * $0, "a")] } }
        default: (0..<50).map { k in [(k, "a"), (n - 2 - 2 * k, "b"), (min(n - 1, 2 * k), "c"), (k / 2 + 40, "d")] }
        }
        defer { MediaPool.sparing = false; store.lock.withLock { store.most = usual } }
        store.lock.withLock { store.most = 1 << 30 }
        func decoded(_ sparing: Bool) -> Int {
            MediaPool.sparing = sparing
            forgetPictures()
            let p = MediaPool(.export)
            for f in frames { for (k, v) in f { #expect(p.frame(m, project: "p", at: (Double(k) + 0.5) / 30, viewer: v, longSide: 0)?.place?.number == k) } }
            return store.lock.withLock { film.decoders.reduce(0) { $0 + $1.arrivals } }
        }
        let all = decoded(false), few = decoded(true)
        #expect(few <= all * 5 / 4 + n, "\(way): \(few) instead of \(all)")
        // The next work is thrifty again.
        store.lock.withLock { #expect(film.decoders.isEmpty && store.limit == 256 << 20) }
    }

    /// 60 pictures a second in a video of 24 go by two and by three in turns. Pictures that no other is made from are left out on the way, but not the one that shows next.
    @Test func unevenSteps() async throws {
        let m = try await stage.film("uneven.mp4", times: beat(240, 60), group: 240), f = try #require(footage(m)), all = (0..<90).map { Int(Double($0) * 2.5 + 0.1) }
        #expect((0..<240).filter { f.table.spare[$0] }.count > 60)
        forgetPictures()
        #expect(numbers(m, all.map { (Double($0) + 0.5) / 60 }) == all)
        FrameStore.shared.lock.withLock { #expect(f.decoders.count == 1 && f.decoders[0].arrivals <= 250, "\(f.decoders.map(\.arrivals))") }
    }

    @Test func littleMemory() async throws {
        let m = try await stage.film("big.mov", .proRes422, times: beat(100)), h = try await stage.film("long.mp4", times: beat(100), group: 100), store = FrameStore.shared, usual = store.most
        // Memory stays short for half a minute unless told otherwise.
        defer { store.most = usual; store.relieve(1) }
        forgetPictures()
        store.most = 2 << 20
        let all = Array(0..<100), jumps = all.map { $0 * 37 % 100 }
        for f in [m, h] {
            #expect(numbers(f, all.map { Double($0) / 30 }) == all)
            #expect(numbers(f, all.reversed().map { Double($0) / 30 }) == all.reversed())
            #expect(numbers(f, jumps.map { Double($0) / 30 }) == jumps)
        }
        #expect(store.bytes < 4 << 20)
        // The Mac needs its memory for something else.
        store.most = usual
        #expect(numbers(m, all.map { Double($0) / 30 }) == all)
        store.relieve(0)
        #expect(store.bytes < 2 << 20)
        #expect(numbers(m, [2]) == [60])
        // After a fault of the graphics processor all of them are decoded anew. (What is being decoded just then still arrives.)
        store.renew()
        #expect(store.bytes < 1 << 20)
        #expect(numbers(m, [2, 1]) == [60, 30])
    }

    /// A decoder that doesn't answer with the video hardware until `works` says so, and always answers without it.
    private final class Deaf: Decoder, @unchecked Sendable {
        /// Says that it is out of order, or that this is no picture, instead of nothing.
        var complains = false, refuses = false
        var works: () -> Bool = { false }
        override func feed(_ job: Job) {
            guard isSafe || works() else { if refuses { arrived(job, nil) } else if complains { failed(job) }; return }
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, 32, 32, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &b)
            arrived(job, b)
        }
    }

    @Test func stuckDecoder() {
        let t = FrameTable(stamps: (0..<60).map { Int64($0) }, scale: 30, starts: [0, 30]), store = FrameStore.shared
        defer { store.lock.withLock { store.hardwareRests = 0 } }
        let f = Footage(table: t, colors: .ours, hasAlpha: false, seed: 1) { Deaf($0, viewer: $1, isSafe: $2) }
        f.silence = 0.1
        // Several at once: each gets another decoder, and together they aren't taken for a hopeless case.
        nonisolated(unsafe) var got = [Bool](repeating: false, count: 5)
        DispatchQueue.concurrentPerform(iterations: 5) { i in got[i] = f.frame(at: Double(i % 3) / 2, viewer: "v\(i)") != nil }
        #expect(got == [true, true, true, true, true] && !f.isHopeless)
        // The next one doesn't try the hardware first.
        f.silence = 30
        var took = seconds { #expect(f.frame(at: 0.2, viewer: "w") != nil) }
        #expect(took < 10)
        // One that says that it is out of order is replaced too.
        store.lock.withLock { store.hardwareRests = 0 }
        let h = Footage(table: t, colors: .ours, hasAlpha: false, seed: 3) { let d = Deaf($0, viewer: $1, isSafe: $2); d.complains = true; return d }
        h.silence = 30
        took = seconds { #expect(h.frame(at: 1, viewer: "v") != nil) }
        #expect(took < 15)
        // When nothing helps, nobody waits for ever.
        let g = Footage(table: t, colors: .ours, hasAlpha: false, seed: 2) { f, v, _ in Deaf(f, viewer: v) }
        g.silence = 0.02
        took = seconds { #expect(g.frame(at: 1, viewer: "v") == nil) }
        #expect(took < 5 && !g.isHopeless)
        took = seconds { #expect(g.frame(at: 1, viewer: "v") == nil) }
        #expect(took < 0.1)
    }

    /// A decoder with what the Mac's video hardware does when it starts afresh, or gets something damaged: everything made from what is lost is lost, too, until it begins at a start again.
    private final class Frail: Decoder, @unchecked Sendable {
        /// What all of them share: how often the hardware has started afresh, which samples are damaged, and how many were decoded.
        final class Hardware: @unchecked Sendable {
            let lock = NSLock()
            var starts = 0, damaged: Set<Int> = [], fed = 0
            /// It starts afresh by itself after so many.
            var often = Int.max
        }
        private let hardware: Hardware, line = DispatchQueue(label: "test.frail")
        private var seen: Int, isLost = false

        init(_ f: Footage, viewer: ID, _ h: Hardware) { hardware = h; seen = h.lock.withLock { h.starts }; super.init(f, viewer: viewer) }

        override var most: Int { 5 }
        override func feed(_ job: Job) {
            line.async { [self] in
                hardware.lock.withLock {
                    hardware.fed += 1
                    if hardware.fed % hardware.often == 0 { hardware.starts += 1 }
                    if job.jump || table.starts.contains(Int32(job.sample)) { isLost = false }
                    if seen < hardware.starts || hardware.damaged.contains(job.sample) { isLost = true }
                    seen = hardware.starts
                }
                var b: CVPixelBuffer?
                if !isLost { CVPixelBufferCreate(nil, 32, 32, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &b) }
                arrived(job, b)
            }
        }
    }

    /// When some program feeds the Mac's video hardware something it can't take, all others lose what was in it at that moment, too. That passed for damaged files: up to the next start the picture
    /// before stayed on screen, in exports as well, and for ever in a film with a single start.
    @Test(arguments: [false, true]) func lostInTheHardware(_ sparing: Bool) {
        let store = FrameStore.shared, wasSparing = store.lock.withLock { store.sparing }
        store.spare(sparing)
        defer { store.spare(wasSparing) }
        func film(_ starts: [Int32], _ h: Frail.Hardware) -> Footage {
            Footage(table: FrameTable(stamps: (0..<120).map { Int64($0) }, scale: 30, starts: starts), colors: .ours, hasAlpha: false, seed: 1) { f, v, _ in Frail(f, viewer: v, h) }
        }
        func number(_ f: Footage, _ picture: Int, _ viewer: ID) -> Int? { f.frame(at: (Double(picture) + 0.2) / 30, viewer: viewer)?.place?.number }
        for starts in [[0, 30, 60, 90], [0]] as [[Int32]] {
            // Three look at the film, two of them in the same group, and it happens four times.
            let h = Frail.Hardware(), f = film(starts, h)
            for i in 0..<60 {
                if [0, 20, 21, 45].contains(i) { h.lock.withLock { h.starts += 1 } }
                for (v, p) in [("a", i), ("b", i + 10), ("c", i + 55)] { let got = number(f, p, v); #expect(got == p, "\(starts) \(v)") }
            }
        }
        // What is damaged is still replaced by the one before it, and isn't tried again and again.
        let h = Frail.Hardware(), f = film([0, 30, 60, 90], h)
        h.damaged = [40]
        for p in 0..<120 { let got = number(f, p, "a"); #expect(got == (40..<60 ~= p ? 39 : p)) }
        #expect(h.lock.withLock { h.fed } < 160, "\(h.fed)")
        // Not even where all of it is.
        let g = film((0..<10).map { $0 * 12 }, h)
        h.lock.withLock { h.damaged = Set((0..<10).map { $0 * 12 + 6 }); h.fed = 0 }
        for p in 0..<120 { let got = number(g, p, "a"); #expect(got == p - max(0, p % 12 - 5)) }
        #expect(h.lock.withLock { h.fed } < 170, "\(h.fed)")
        // Where it never gets as far as that, nobody waits for ever.
        let e = Frail.Hardware(), far = film([0], e)
        e.often = 40
        let got = number(far, 100, "a")
        #expect(got != nil && e.lock.withLock { e.fed } < 1000, "\(String(describing: got)) \(e.fed)")
    }

    /// An edit list can play a stretch more than once, so that one stored picture shows at several times. An export waited for ever for the second of them, and so did somebody who only
    /// wanted to see that one: what was decoded for it was taken for the first, which is long over.
    @Test(arguments: [false, true]) func stretchesThatPlayTwice(_ sparing: Bool) {
        typealias Edit = FrameTable.Edit
        let stamps = (0..<90).map { Int64($0) }, store = FrameStore.shared
        func film(_ edits: [Edit]) -> Footage { Footage(table: FrameTable(stamps: stamps, scale: 30, starts: [0, 30], edits: edits), colors: .ours, hasAlpha: false, seed: 1) { let d = Deaf($0, viewer: $1, isSafe: $2); d.works = { true }; return d } }
        MediaPool.sparing = sparing
        defer { MediaPool.sparing = false }
        let twice = film([Edit(source: 0, length: 3, start: 0), Edit(source: 0, length: 3, start: 3)]), t = twice.table
        #expect(t.count == 180 && t.picture(of: 20, from: 0) == 20 && t.picture(of: 20, from: 21) == 110 && t.picture(of: 20, from: 170) == 110)
        #expect(t.picture(of: 20, from: 109, backward: true) == 20 && t.picture(of: 20, from: 110, backward: true) == 110 && t.picture(of: 20, from: 5, backward: true) == 20)
        // One of them alone, from the second time.
        for k in [105, 20, 179, 90] { #expect(twice.frame(at: (Double(k) + 0.5) / 30, viewer: "one", patience: 5, single: true)?.place?.number == k, "\(k)") }
        /// All of a film, or a part, as an export goes through it.
        func through(_ f: Footage, _ a: Int, _ b: Int, _ v: ID) -> Int {
            let before = store.lock.withLock { store.arrivals }, by = a < b ? 1 : -1
            f.prepare((Double(a) + 0.5) / 30, viewer: v, backward: a > b, until: sparing ? ((Double(b) + 0.5) / 30, Double(abs(b - a))) : nil)
            for k in stride(from: a, through: b, by: by) where f.frame(at: (Double(k) + 0.5) / 30, viewer: v, patience: 5)?.place?.number != k { Issue.record("picture \(k) of \(v)"); break }
            return store.lock.withLock { store.arrivals } - before
        }
        #expect(through(twice, 6, 171, "on") <= 210)
        #expect(through(film([Edit(source: 0, length: 3, start: 0), Edit(source: 0, length: 3, start: 3)]), 171, 6, "back") <= 210)
        // The later half first, and a short piece again and again: that is decoded once.
        #expect(through(film([Edit(source: 1.5, length: 1.5, start: 0), Edit(source: 0, length: 1.5, start: 1.5)]), 0, 89, "swapped") <= 130)
        let again = film((0..<30).map { Edit(source: 0.5, length: 0.2, start: 0.2 * Double($0)) })
        #expect(through(again, 0, 179, "again") <= 40)
        for (i, k) in [40, 43, 45, 50, 41, 90, 93, 95, 100].enumerated() {
            again.expect(from: Double(k - 20) / 30, to: (Double(k) + 0.5) / 30, viewer: "x", single: i % 2 == 0)
            #expect(again.frame(at: (Double(k) + 0.5) / 30, viewer: "x", patience: 5, single: i % 2 == 0)?.place?.number == k, "\(k)")
        }
    }

    /// A clip that goes on where it was said to end: from then on it is treated like one of which nothing is known. (Each picture was decoded from the beginning of the film before.)
    @Test func wrongForecast() {
        // Every third picture is made from the ones around it.
        let stamps = [Int64(0)] + (0..<99).flatMap { k in [3, 1, 2].map { Int64(3 * k + $0) } }, store = FrameStore.shared
        MediaPool.sparing = true
        defer { MediaPool.sparing = false }
        for isBack in [false, true] {
            let f = Footage(table: FrameTable(stamps: stamps, scale: 30, starts: [0]), colors: .ours, hasAlpha: false, seed: 1) { let d = Deaf($0, viewer: $1, isSafe: $2); d.works = { true }; return d }
            let all = isBack ? Array((40...240).reversed()) : Array(40...240), before = store.lock.withLock { store.arrivals }
            f.prepare((Double(all[0]) + 0.5) / 30, viewer: "v", backward: isBack, until: ((Double(all[50]) + 0.5) / 30, 50))
            for k in all { #expect(f.frame(at: (Double(k) + 0.5) / 30, viewer: "v", patience: 5)?.place?.number == k) }
            let count = store.lock.withLock { store.arrivals } - before
            #expect(count <= 900, "\(count)")
        }
    }

    /// On a Mac that is short of memory a decoder can fail at good pictures. It takes two that say so before a film counts as one that macOS can't decode.
    @Test func secondOpinion() async throws {
        let t = FrameTable(stamps: (0..<60).map { Int64($0) }, scale: 30, starts: [0, 30])
        func footage(_ seed: Int, all: Bool) -> Footage { Footage(table: t, colors: .ours, hasAlpha: false, seed: seed) { let d = Deaf($0, viewer: $1, isSafe: $2 && !all); d.refuses = true; return d } }
        let good = footage(6, all: false), bad = footage(7, all: true)
        #expect(good.frame(at: 1, viewer: "v", patience: 10) != nil && !good.isHopeless)
        let took = seconds { #expect(bad.frame(at: 1, viewer: "v", patience: 10) == nil) }
        #expect(took > 0.4 && took < 5 && bad.isHopeless, "\(took) s")
        // Of a kind that nobody knows.
        try await stage.film("odd.mp4", times: beat(20))
        var d = try Data(contentsOf: stage.file("odd.mp4"))
        d.replaceSubrange(try #require(d.range(of: Data("avc1".utf8), options: .backwards)), with: Data("DX50".utf8))
        try d.write(to: stage.file("odd.mp4"))
        #expect(MediaProbe.needsConversion(stage.file("odd.mp4")))
    }

    /// After the video hardware was stuck, playback goes back to it as soon as it answers again, and until then nobody notices the attempts.
    @Test func hardwareComesBack() async throws {
        let count = 30000, t = FrameTable(stamps: (0..<count).map { Int64($0) }, scale: 30, starts: (0..<count / 30).map { numericCast($0 * 30) }), store = FrameStore.shared
        defer { store.lock.withLock { store.hardwareRests = 0; store.nextTrial = 0 } }
        for complains in [false, true] {
            nonisolated(unsafe) var works = false, made = 0
            let f = Footage(table: t, colors: .ours, hasAlpha: false, seed: complains ? 5 : 4) {
                let d = Deaf($0, viewer: $1, isSafe: $2)
                d.complains = complains
                d.works = { store.lock.withLock { works } }
                if !$2 { made += 1 }
                return d
            }
            f.silence = 0.1
            store.lock.withLock { store.hardwareRests = 0 }
            /// Plays on until something is the case. Every picture has to come, and the right one.
            var at = 0, slowest = 0.0
            func play(until done: () -> Bool) -> Bool {
                let end = Date(timeIntervalSinceNow: 20)
                while !store.lock.withLock(done) {
                    guard at < count - 1, Date() < end else { return false }
                    var right = false
                    slowest = max(slowest, seconds { right = f.frame(at: Double(at) / 30, viewer: "v")?.identity == f.identity(at) })
                    guard right else { Issue.record("picture \(at)"); return false }
                    at += 1
                    usleep(1000)
                }
                return true
            }
            func isSafe() -> Bool? { f.decoders.first?.isSafe }
            func trySoon() { store.nextTrial = min(store.nextTrial, CACurrentMediaTime() + 0.02) }
            var went = play { at >= 5 && isSafe() == true }
            #expect(went)
            // It is tried, in vain, and playing doesn't wait for that.
            slowest = 0
            let before = made
            went = play { trySoon(); return made >= before + 2 && f.decoders.first?.rival == nil }
            #expect(went && slowest < 5)
            #expect(store.lock.withLock { isSafe() } == true)
            store.lock.withLock { works = true }
            went = play { trySoon(); return isSafe() == false }
            #expect(went)
            #expect(store.lock.withLock { f.decoders.count == 1 && store.hardwareRests == 0 })
            let there = at
            went = play { at >= there + 100 }
            #expect(went)
        }
    }

    /// The same with a real file: no picture is lost or mixed up when decoders change.
    @Test func decodersTakeTurns() async throws {
        let store = FrameStore.shared, m = try await stage.film("turns.mp4", times: beat(600), group: 100), f = try #require(footage(m))
        defer { store.lock.withLock { store.hardwareRests = 0; store.nextTrial = 0 } }
        forgetPictures()
        store.lock.withLock { store.hardwareRests = .infinity; store.nextTrial = .infinity }
        #expect(numbers(m, (0..<40).map { Double($0) / 30 }) == Array(0..<40))
        #expect(store.lock.withLock { f.decoders.map(\.isSafe) } == [true])
        // It takes over after a few pictures, unless other programs keep the hardware busy: then an attempt lasts seconds instead of
        // hundredths, and it is right to stay without it.
        var at = 40, effort = 0.0
        while at < 600, store.lock.withLock({ store.nextTrial = 0; effort = max(effort, f.decoders.first?.rival?.effort ?? 0); return f.decoders.first?.isSafe }) == true {
            #expect(numbers(m, [Double(at) / 30]) == [at])
            at += 1
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(at < 600 || effort > 1, "\(effort) s")
        #expect(numbers(m, (at..<600).map { Double($0) / 30 }) == Array(at..<600))
        #expect(numbers(m, (0..<600).reversed().map { Double($0) / 30 }) == Array(0..<600).reversed())
    }

    @Test func scrubbing() async throws {
        let m = try await stage.film("scrub.mp4", times: beat(240), group: 240)
        nonisolated(unsafe) var calls = 0
        let lock = NSLock()
        pool.scrubbing = true
        // As long as nobody listens, nobody would draw the right one later.
        #expect(numbers(m, [7, 1, 4]) == [210, 30, 120])
        forgetPictures()
        #expect(numbers(m, [1]) == [30])
        pool.arrived = { lock.withLock { calls += 1 } }
        // Far away in one long group: something is shown at once, and the right one soon.
        let n = numbers(m, [7.5])[0]
        #expect(n >= 0)
        #expect(try await soon { n == 225 || lock.withLock { calls } > 0 })
        #expect(numbers(m, [7.5]) == [225])
        for k in 0..<40 { #expect(numbers(m, [Double(k * 67 % 240) / 30])[0] >= 0) }
        pool.scrubbing = false
        #expect(numbers(m, [2.5]) == [75])
    }

    @Test func readyBeforeTheCut() async throws {
        var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 30)
        for id in ["one", "two", "three"] {
            var m = try await stage.film("\(id).mp4", times: beat(90))
            m.id = id
            p.media.append(m)
        }
        var a = Clip(id: "a", kind: .video, name: "a", duration: 1), b = Clip(id: "b", kind: .video, name: "b", start: 1, duration: 1), c = Clip(id: "c", kind: .comp, name: "c", start: 2, duration: 1)
        a.media = "one"; b.media = "two"; b.sourceIn = 1.5
        // Its composition is entered in the middle of a clip, which runs backwards.
        c.comp = p.newID("comp"); c.sourceIn = 0.5
        var inner = Comp(id: c.comp ?? "", name: "Inner", width: 320, height: 180, fps: 30), d = Clip(id: "d", kind: .video, name: "d", duration: 2)
        d.media = "three"; d.reversed = true
        inner.clips = [d]
        p.comps.append(inner)
        p.edit("main") { $0.clips = [a, b, c] }

        let store = FrameStore.shared, files = try p.media.map { try #require(footage($0)) }
        func here(_ file: Int, _ picture: Int) -> Bool { store.lock.withLock { files[file].isHere(picture) } }
        forgetPictures()
        pool.prepare(p, comp: "main", at: 0, ahead: 0.5)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(!here(1, 45))
        pool.prepare(p, comp: "main", at: 0.4)
        #expect(try await soon { here(1, 45) && here(1, 48) } && !here(2, 44))
        // What comes before is ready too when it goes backwards. At 1.5 s the picture that ends there shows.
        pool.prepare(p, comp: "main", at: 1.4)
        #expect(try await soon { here(2, 44) && here(2, 40) })

        // Backwards, clips are entered at their end.
        forgetPictures()
        MediaPool().prepare(p, comp: "main", at: 1.3, ahead: -1)
        #expect(try await soon { here(0, 29) && here(0, 24) })

        // A transition shows the next clip earlier, from before its own start.
        p.edit("main") { $0.clips[1].transitionIn = Transition(type: "crossfade", duration: 0.4) }
        forgetPictures()
        MediaPool().prepare(p, comp: "main", at: 0.5, ahead: 0.35)
        #expect(try await soon { here(1, 39) && here(1, 42) })

        // Images are read as large as they will be drawn. This one is cut to fill a square, which is shown at half its size: 750 pixels wide.
        try Stage.write([try Stage.corners(3000, 2000)], .jpeg, to: stage.file("photo.jpg"))
        var photo = try stage.item(stage.file("photo.jpg")), e = Clip(id: "e", kind: .image, name: "e", start: 1, duration: 1), f = Clip(id: "f", kind: .comp, name: "f", duration: 2)
        photo.id = "photo"
        var q = Project(id: "q", name: "Q", width: 500, height: 500, fps: 30), square = Comp(id: "square", name: "Square", width: 1000, height: 1000, fps: 30)
        q.media = [photo]
        e.media = "photo"; e.fit = .fill
        square.clips = [e]
        f.comp = "square"
        q.comps.append(square)
        q.edit("main") { $0.clips = [f] }
        forgetPictures()
        MediaPool().prepare(q, comp: "main", at: 0.5)
        #expect(try await soon { store.lock.withLock { store.bytes } > 0 })
        #expect(abs(store.lock.withLock { store.bytes } - 1024 * 683 * 4) < 100_000)
    }

    // MARK: What pictures are for

    private func here(_ f: Footage) -> [Int] { FrameStore.shared.lock.withLock { (0..<f.table.count).filter { f.isHere($0) } } }
    /// Who has a decoder at work on it, without the names that pools add.
    private func viewers(_ f: Footage) -> [ID] { FrameStore.shared.lock.withLock { f.decoders.map { $0.viewer.components(separatedBy: "/").last ?? "" }.sorted() } }

    /// For a poster, or for an agent that looks at a moment, only that one picture is kept, and nothing that follows is made ready.
    @Test func singlePicturesLeaveNothingBehind() async throws {
        let m = try await stage.film("single.mp4", times: beat(240)), f = try #require(footage(m)), stills = MediaPool(.stills)
        forgetPictures()
        func look(_ i: Int, _ viewer: ID = "s") -> Int { Stage.number(stills.frame(m, project: "p", at: (Double(i) + 0.5) / 30, viewer: viewer, longSide: 0)) }
        for i in [150, 60, 61, 233, 5] {
            #expect(look(i) == i)
            try await Task.sleep(for: .milliseconds(60))
            // (A few that come right before it are there until it is finished, as many effects show one of those, too. So is the one that decoding began with.)
            #expect(here(f).contains(i) && here(f).allSatisfy { (i - 6...i + 4).contains($0) || $0 == i / 60 * 60 }, "\(i): \(here(f))")
            stills.settle()
            // (It may be asked for once more: two clips of one frame can show the same file.)
            #expect(here(f) == [i])
            stills.settle()
            #expect(here(f).isEmpty)
        }
        // Clips of the same file share a decoder, which ends when it isn't needed any more.
        for (i, v) in [(10, "a"), (100, "b"), (200, "c")] { #expect(look(i, v) == i && viewers(f).count == 1) }
        for _ in 0..<3 { stills.settle() }
        #expect(viewers(f).isEmpty && look(20) == 20)
        // Who watches gets what follows, too.
        #expect(numbers(m, [2.01]) == [60])
        #expect(try await soon { here(f).contains(64) })
    }

    /// Effects show earlier moments, too, the latest first or one after the other. Nothing is decoded over and over for those, however far apart the
    /// pictures are that decoding can begin with.
    @Test func singlePicturesWithEarlierOnes() async throws {
        let m = try await stage.film("back.mp4", times: beat(240), group: 240), f = try #require(footage(m))
        #expect(f.table.longestGroup == 240)
        for (name, earlier) in [("one", [1]), ("scan", (1...8).map { $0 * 4 }), ("trail", (1...28).reversed())] {
            let stills = MediaPool(.stills)
            forgetPictures()
            // (The last two are so close together that they share some.)
            for (n, i) in [100, 160, 220, 60, 80, 90].enumerated() {
                func decoded() -> Int { FrameStore.shared.lock.withLock { f.decoders.reduce(0) { $0 + $1.arrivals } } }
                let before = decoded(), all = [i] + earlier.map { i - $0 }
                #expect(all.map { Stage.number(stills.frame(m, project: "p", at: (Double($0) + 0.5) / 30, viewer: "s", longSide: 0)) } == all, "\(name)")
                // (The first time it isn't known yet how far back others will be wanted.)
                let most = i == 80 ? 28 : i == 90 ? 18 : (n > 0 || earlier.count == 1 ? 1 : 3) * (i + 8)
                #expect(decoded() - before <= most, "\(name) \(i): \(decoded() - before)")
                stills.settle()
                // What this one shows stays, and what the next one may show.
                #expect(Set(here(f)).isSuperset(of: all) && here(f).allSatisfy { abs($0 - i) <= earlier.max() ?? 0 }, "\(name) \(i): \(here(f))")
            }
            // It is known, too, when the decoder has ended meanwhile. And without the effect nothing more is kept than for any other clip.
            forgetPictures()
            #expect(viewers(f).isEmpty)
            for (all, most) in [([200] + earlier.map { 200 - $0 }, 208), ([100], 208 + 108), ([150], 208 + 108 + 58)] {
                #expect(all.map { Stage.number(stills.frame(m, project: "p", at: (Double($0) + 0.5) / 30, viewer: "s", longSide: 0)) } == all)
                FrameStore.shared.lock.withLock { #expect(f.decoders.count == 1 && f.decoders[0].arrivals <= most, "\(name) \(all[0]): \(f.decoders[0].arrivals)") }
                stills.settle()
            }
            #expect(here(f) == [150])
        }
    }

    /// The renderer says beforehand how far back effects look, so that not even the first picture is decoded twice: those of the clip itself, of adjustment
    /// clips above it, and of the clip whose composition it is in.
    @Test(arguments: ["clip", "adjustment", "group"]) func effectsSayHowFarBackTheyLook(place: String) async throws {
        // (Without pictures that could be left out, so that they can be counted.)
        let m = try await stage.film("\(place).mp4", times: beat(240), group: 240, compression: [AVVideoAllowFrameReorderingKey: false]), f = try #require(footage(m)), at = 200
        var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 30), k = Clip(id: "k", kind: .video, name: "k", duration: 8)
        p.media = [m]
        k.media = m.id
        for def in EffectRegistry.shared.all where def.kind == .filter && (place == "clip" || ["slitScan", "datamosh", "vhs", "stopMotion"].contains(def.id)) {
            if case .none = def.memory { continue }
            let fx = [Effect(id: "e", type: def.id)]
            var c = k, top = Clip(id: "top", kind: place == "group" ? .comp : .adjustment, name: "top", duration: 8), inner = Comp(id: "inner", name: "Inner", width: 320, height: 180, fps: 30)
            inner.clips = [k]
            p.comps = p.comps.filter { $0.id == p.main }
            if place == "clip" { c.effects = fx } else { top.effects = fx; top.lane = place == "group" ? 0 : 1 }
            if place == "group" { top.comp = "inner"; p.comps.append(inner) }
            p.edit("main") { $0.clips = place == "clip" ? [c] : place == "group" ? [top] : [c, top] }
            forgetPictures()
            // (A tape that is wound back shows what comes later, too.)
            let problems = try RenderEngine(media: MediaPool(.stills)).render(p, at: Double(at) / 30 + 0.001).problems
            FrameStore.shared.lock.withLock { #expect(problems.isEmpty && f.decoders.count == 1 && (at + 1...at + (def.id == "tapeRewind" ? 30 : 12)).contains(f.decoders[0].arrivals), "\(def.id): \(f.decoders.map(\.arrivals)) \(problems)") }
        }
    }

    /// The pictures of a contact sheet go on from each other: nothing is decoded twice when effects look back over a key frame, or as far as the memory
    /// just allows.
    @Test(arguments: [("slitScan", 100, nil), ("datamosh", 240, 145)] as [(String, Int, Int?)]) func sheetsDecodeOnce(effect: String, group: Int, room: Int?) async throws {
        let m = try await stage.film("\(effect).mp4", times: beat(240), group: group, compression: [AVVideoAllowFrameReorderingKey: false]), f = try #require(footage(m)), most = FrameStore.shared.most
        var p = Project(id: "p", name: "P", width: 320, height: 180, fps: 30), k = Clip(id: "k", kind: .video, name: "k", duration: 8)
        p.media = [m]
        k.media = m.id
        k.effects = [Effect(id: "e", type: effect)]
        p.edit("main") { $0.clips = [k] }
        forgetPictures()
        let engine = RenderEngine(media: MediaPool(.stills)), bytes = 320 * 180 * 3 / 2
        defer { FrameStore.shared.lock.withLock { FrameStore.shared.most = most } }
        if let room { FrameStore.shared.lock.withLock { FrameStore.shared.most = room * (bytes + 4096) } }
        // (Not at the same place between two frames each time: from there feedback effects would go on with what they have.)
        for i in stride(from: 15, to: 240, by: 25) { #expect(try engine.render(p, at: Double(i) / 30 + 0.001 + Double(i) * 1e-4).problems.isEmpty) }
        FrameStore.shared.lock.withLock { #expect(f.decoders.count == 1 && (216...230).contains(f.decoders[0].arrivals), "\(f.decoders.map(\.arrivals))") }
    }

    /// The same goes for a clip that runs backwards, where earlier moments are later pictures, and for two clips of one file that show at once.
    @Test func singlePicturesOfClipsSideBySide() async throws {
        let m = try await stage.film("both.mp4", times: beat(240), group: 240), f = try #require(footage(m)), stills = MediaPool(.stills)
        func decoded() -> Int { FrameStore.shared.lock.withLock { f.decoders.reduce(0) { $0 + $1.arrivals } } }
        func look(_ i: Int, _ viewer: ID) -> Int { Stage.number(stills.frame(m, project: "p", at: (Double(i) + 0.5) / 30, viewer: viewer, longSide: 0)) }
        forgetPictures()
        for i in stride(from: 10, to: 80, by: 10) {
            let before = decoded()
            #expect(look(i + 150, "a") == i + 150 && look(i, "b") == i)
            #expect(decoded() - before <= (i == 10 ? 190 : 32), "\(i): \(decoded() - before)")
            stills.settle()
        }
        #expect(viewers(f) == ["a", "b"])
        // Many clips that show it at once for the first time, one further on than the other: they go through it once, with one decoder.
        forgetPictures()
        #expect((1...6).map { look($0 * 20, "c\($0)") } == (1...6).map { $0 * 20 })
        FrameStore.shared.lock.withLock { #expect(f.decoders.count == 1 && f.decoders[0].arrivals <= 126, "\(f.decoders.map(\.arrivals))") }
        stills.settle()
        forgetPictures()
        for (n, i) in [180, 100, 150].enumerated() {
            let before = decoded(), all = [i] + (1...28).reversed().map { i + $0 }
            #expect(all.map { look($0, "a") } == all)
            #expect(decoded() - before <= (n > 0 ? 1 : 3) * (i + 36), "\(i): \(decoded() - before)")
            stills.settle()
        }
    }

    /// The small picture of a running export, say, comes from the same place as the export itself, which must not begin anew because of it.
    @Test func singlePicturesDisturbNobody() async throws {
        let m = try await stage.film("busy.mp4", times: beat(300)), f = try #require(footage(m)), out = MediaPool(.export), stills = MediaPool(.stills)
        forgetPictures()
        for i in 90..<96 { #expect(Stage.number(out.frame(m, project: "p", at: (Double(i) + 0.5) / 30, viewer: "e", longSide: 0)) == i) }
        let mine = try #require(FrameStore.shared.lock.withLock { f.decoders.first })
        for i in [95, 96, 94] { #expect(Stage.number(stills.frame(m, project: "p", at: (Double(i) + 0.5) / 30, viewer: "s", longSide: 0)) == i) }
        FrameStore.shared.lock.withLock { #expect(f.decoders.count == 1 && f.decoders[0] === mine && !mine.single && mine.viewer.hasSuffix("/e") && mine.front == 95) }
        // Somewhere else it has one of its own, even for a clip of the same name.
        #expect(Stage.number(stills.frame(m, project: "p", at: 8.01, viewer: "e", longSide: 0)) == 240)
        FrameStore.shared.lock.withLock { #expect(f.decoders.count == 2 && f.decoders[0] === mine && !mine.single && mine.front == 95) }
    }

    /// An export goes forward once: the decoders of clips that are over go, and those of others stay.
    @Test func anExportEndsItsDecoders() async throws {
        let m = try await stage.film("export.mp4", times: beat(300)), f = try #require(footage(m))
        // (Finding out what it is takes one picture, and nothing is read ahead for that.)
        #expect(viewers(f) == ["import"] && here(f) == [0])
        forgetPictures()
        var out: MediaPool? = MediaPool(.export)
        _ = out?.frame(m, project: "p", at: 1, viewer: "a", longSide: 0)
        _ = pool.frame(m, project: "p", at: 5, viewer: "a", longSide: 0)
        _ = out?.frame(m, project: "p", at: 8, viewer: "b", longSide: 0)
        #expect(viewers(f) == ["a", "a", "b"])
        for i in 0..<48 { out?.next(after: 38); _ = out?.frame(m, project: "p", at: 8 + Double(i) / 30, viewer: "b", longSide: 0) }
        #expect(viewers(f) == ["a", "b"])
        // When it is done or was stopped, the rest go too.
        out = nil
        #expect(viewers(f) == ["a"])
    }

    /// A program that only works for agents keeps little, and not for long.
    @Test func littleStaysWhenNobodyWatches() async throws {
        let m = try await stage.film("spare.mp4", times: beat(240)), store = FrameStore.shared
        var f: Footage! = try #require(footage(m))
        forgetPictures()
        #expect(numbers(m, [1.01]) == [30] && !viewers(f).isEmpty)
        MediaPool.sparing = true
        defer { MediaPool.sparing = false }
        store.lock.withLock { #expect(store.limit <= 256 << 20 && f.decoders.count == 1 && store.share(of: f.decoders[0]) == store.limit) }
        // (That is as little as it can do with, also when the Mac is short of memory.)
        let least = store.lock.withLock { store.limit }
        store.relieve(0.1)
        store.lock.withLock { #expect(store.limit == least) }
        store.relieve(1)
        #expect(numbers(m, [2.01]) == [60])
        #expect(try await soon(12) { viewers(f).isEmpty && here(f).isEmpty })
        #expect(numbers(m, [2.01, 3.01]) == [60, 90])
        // Files that nobody uses can be closed, and are opened again when they are needed. (Not while somebody reads one from end to end, like this test.)
        MediaPool.closeFiles(after: 0)
        #expect(!f.isClosed)
        weak var film = f
        f = nil
        MediaPool.closeFiles()
        #expect(film?.isClosed == false)
        MediaPool.closeFiles(after: 0)
        #expect(film?.isClosed != false && numbers(m, [2.01]) == [60])
    }

    // MARK: Files that come and go

    @Test func missingMovedAndReplaced() async throws {
        var m = try await stage.film("x.mp4", times: beat(20))
        let url = stage.file("x.mp4"), moved = stage.file("somewhere else.mp4")
        var gone = m
        gone.path = stage.file("gone.mp4").path
        gone.bookmark = nil
        let took = seconds { for _ in 0..<300 { #expect(pool.frame(gone, project: "p", at: 0, viewer: "v", longSide: 0) == nil) } }
        #expect(took < 3)

        #expect(numbers(m, [0.5]) == [15])
        let before = pool.frame(m, project: "p", at: 0.5, viewer: "v", longSide: 0)?.identity
        // Exported again under the same name, while it is in use.
        try await stage.film("y.mp4", times: beat(20), first: 500)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: stage.file("y.mp4"))
        #expect(try await soon { numbers(m, [0.5]) == [515] })
        #expect(pool.frame(m, project: "p", at: 0.5, viewer: "v", longSide: 0)?.identity != before)

        // Moved: the bookmark finds it.
        m = try stage.item(url)
        try FileManager.default.moveItem(at: url, to: moved)
        OpenFiles.shared.tidy(-1)
        #expect(numbers(m, [0.5]) == [515])
        try FileManager.default.removeItem(at: moved)
        #expect(try await soon { pool.frame(m, project: "p", at: 0.5, viewer: "v", longSide: 0) == nil })
    }

    /// Everybody who shows a file hears that it was changed, is gone or is back, also when nobody asks for a picture of it meanwhile.
    @Test func newsOfFiles() async throws {
        let m = try await stage.film("n.mp4", times: beat(20)), url = stage.file("n.mp4"), aside = stage.file("aside.mp4"), heard = OSAllocatedUnfairLock(initialState: 0)
        let ear = NotificationCenter.default.addObserver(forName: MediaPool.changed, object: nil, queue: nil) { _ in heard.withLock { $0 += 1 } }
        defer { NotificationCenter.default.removeObserver(ear) }
        func news(_ i: MediaItem, _ change: () throws -> Void) async throws {
            let before = heard.withLock { $0 }
            try change()
            MediaPool.lookAgain([i], project: "p")
            #expect(try await soon { heard.withLock { $0 } > before })
        }
        #expect(numbers(m, [0.5]) == [15])
        try await stage.film("n2.mp4", times: beat(20), first: 500)
        try await news(m) { _ = try FileManager.default.replaceItemAt(url, withItemAt: stage.file("n2.mp4")) }
        #expect(numbers(m, [0.5]) == [515])
        // (Without the bookmark it would be found where it was moved to.)
        var plain = m
        plain.bookmark = nil
        try await news(plain) { try FileManager.default.moveItem(at: url, to: aside) }
        #expect(pool.frame(plain, project: "p", at: 0.5, viewer: "v", longSide: 0) == nil)
        try FileManager.default.moveItem(at: aside, to: url)
        try await news(m) {}
        #expect(numbers(m, [0.5]) == [515])
    }

    @Test func damagedVideo() async throws {
        let m = try await stage.film("d.mov", .proRes422, times: beat(30)), table = try #require(footage(m)?.file).track
        // Wipes out the data of three pictures.
        let c = try #require(table.makeSampleCursorAtFirstSampleInDecodeOrder())
        var ranges: [AVSampleCursorStorageRange] = []
        repeat { ranges.append(c.currentSampleStorageRange) } while c.stepInDecodeOrder(byCount: 1) == 1
        let f = try FileHandle(forUpdating: stage.file("d.mov"))
        for i in [0, 10, 11] { try f.seek(toOffset: UInt64(ranges[i].offset)); f.write(Data(count: Int(ranges[i].length))) }
        // Of a fourth one only the middle: there the decoder says that it broke down itself.
        try f.seek(toOffset: UInt64(ranges[20].offset + ranges[20].length / 2)); f.write(Data(count: Int(ranges[20].length / 4)))
        try f.close()
        let d = try stage.item(stage.file("d.mov")), began = CACurrentMediaTime()
        #expect(numbers(d, [0, 0.3, 10.0 / 30, 11.0 / 30, 0.4, 20.0 / 30, 0.7, 0]) == [1, 9, 9, 9, 12, 19, 21, 1])
        // Looking through it doesn't end there either.
        var shown = Array(0..<30)
        shown[0] = 1; shown[10] = 9; shown[11] = 9; shown[20] = 19
        #expect(try read(d) == shown)
        #expect(CACurrentMediaTime() - began < 20)
    }

    /// The numbers of the pictures that somebody gets who looks through a film.
    private func read(_ m: MediaItem, from: Double = 0, to: Double = .infinity) throws -> [Int] {
        var all: [Int] = []
        try MediaReading.pictures(m, project: "p", width: Stage.width, height: Stage.height, from: from, to: to) { b, _ in all.append(Stage.number(b)); return true }
        return all
    }

    /// macOS' reader breaks down now and then, for a moment or for a while. Whoever looks through a film doesn't notice.
    @Test(arguments: [AVVideoCodecType.h264, .hevc]) func readingGoesOn(_ codec: AVVideoCodecType) async throws {
        let m = try await stage.film("r.mov", codec, times: beat(50)), url = stage.file("r.mov"), left = OSAllocatedUnfairLock(initialState: 0)
        #expect(try read(m) == Array(0..<50) && read(m, from: 0.4, to: 1) == Array(12..<30))
        MediaReading.breaks = { a, t in (a as? AVURLAsset)?.url == url && t > 0.5 && left.withLock { $0 -= 1; return $0 >= 0 } }
        defer { MediaReading.breaks = nil }
        for times in [1, 3, 100] {
            left.withLock { $0 = times }
            #expect(try read(m) == Array(0..<50), "\(times)")
            left.withLock { $0 = times }
            #expect(try read(m, from: 0.4, to: 1) == Array(12..<30), "\(times)")
        }
        // One that begins later than its file, and at once.
        let late = try await stage.film("late.mov", codec, times: (15..<40).map { CMTime(value: $0, timescale: 30) }, first: 100), other = stage.file("late.mov")
        MediaReading.breaks = { a, t in (a as? AVURLAsset)?.url == other && t > 0.4 && left.withLock { $0 -= 1; return $0 >= 0 } }
        for times in [0, 1, 100] {
            left.withLock { $0 = times }
            // (The black before it may come too.)
            #expect(try read(late).filter { $0 > 0 } == Array(100..<125), "\(times)")
        }
        MediaReading.breaks = { a, t in (a as? AVURLAsset)?.url == url && t > 0.5 && left.withLock { $0 -= 1; return $0 >= 0 } }
        // Who has seen enough stops it.
        var n = 0
        left.withLock { $0 = 100 }
        try MediaReading.pictures(m, project: "p", width: 64, height: 36) { b, _ in n += 1; return CVPixelBufferGetWidth(b) == 64 && n < 20 }
        #expect(n == 20)
    }

    /// While a large model holds the Mac's memory, its readers can wait without end. Nobody waits with them, and nobody takes a slow one for that.
    @Test func readersThatNeverAnswer() async throws {
        let m = try await stage.film("s.mov", times: beat(50)), url = stage.file("s.mov"), usual = (MediaReading.silence, MediaReading.trial), asked = OSAllocatedUnfairLock(initialState: 0)
        @Sendable func isMine(_ a: AVAsset) -> Bool { (a as? AVURLAsset)?.url == url }
        defer { MediaReading.stalls = nil; (MediaReading.silence, MediaReading.trial) = usual; MediaReading.isStuck = false }
        MediaReading.isStuck = false
        (MediaReading.silence, MediaReading.trial) = (0.4, 3)
        // It takes long, but others come at once: then this one is only far away.
        let late = CACurrentMediaTime() + 1.5
        MediaReading.stalls = { a, isTrial in isMine(a) && !isTrial && CACurrentMediaTime() < late }
        #expect(try read(m) == Array(0..<50))
        #expect(CACurrentMediaTime() >= late && !MediaReading.isStuck)
        // Nothing comes at all.
        MediaReading.stalls = { a, _ in guard isMine(a) else { return false }; asked.withLock { $0 += 1 }; return true }
        var got: [Int] = [], took = try seconds { got = try read(m) }
        #expect(got == Array(0..<50) && took < 15 && MediaReading.isStuck && asked.withLock { $0 } > 0)
        // The next ones know.
        asked.withLock { $0 = 0 }
        took = try seconds { got = try read(m, from: 0.4, to: 1) }
        #expect(got == Array(12..<30) && took < 10 && asked.withLock { $0 } == 0)
        // So do single pictures.
        for known in [false, true] {
            MediaReading.isStuck = known
            let stills = MediaReading.Stills(try MediaReading.open(m, project: "p"), m, project: "p", size: 160)
            took = seconds { #expect(stills.at(0.5)?.width == 160) }
            #expect(took < 15 && MediaReading.isStuck)
        }
        // When there is no way at all, it is said what may help.
        MediaReading.isStuck = false
        let a = try MediaReading.open(m, project: "p"), t = try #require(MediaReading.tracks(a, .video).first)
        #expect { try MediaReading.frames(a, t, nil, from: 0, to: .infinity, film: { nil }, broken: { MediaReading.broken(m, $0) }) { _, _ in true } } throws: {
            let said = ($0 as? CommandError)?.message ?? ""
            return said.contains("macOS gives no pictures at the moment") && said.contains("memory")
        }
    }

    /// Following and steadying ask for pictures by their number, from anywhere on. (Before a new group in HEVC some are made from the group before; macOS'
    /// reader leaves those out when it begins with them.)
    @Test func picturesByNumber() async throws {
        let half = (15..<55).map { CMTime(value: $0, timescale: 30) }, slow = (0..<40).map { CMTime(value: $0, timescale: 5) }
        for (name, codec, times) in [("a.mov", AVVideoCodecType.hevc, beat(40)), ("b.mov", .h264, beat(40)), ("c.mov", .h264, half), ("d.mov", .hevc, slow), ("e.mov", .proRes422, slow)] {
            let m = try await stage.film(name, codec, times: times, group: 10, first: 100), film = try #require(footage(m)), file = try #require(film.file)
            for a in 0..<40 {
                let wanted = a..<min(40, a + 4)
                var got: [Int] = [], seen: [Int] = []
                try MediaReading.pictures(of: film, file, wanted, broken: { CommandError("\(String(describing: $0))") }) { b, n in got.append(n); seen.append(Stage.number(b) - 100); return true }
                #expect(got == Array(wanted) && seen == got, "\(name) from \(a): \(got), \(seen)")
            }
        }
    }

    // MARK: Images

    @Test func orientations() throws {
        let engine = RenderEngine(media: pool), r = [255, 0, 0, 255], g = [0, 255, 0, 255], b = [0, 0, 255, 255], w = [255, 255, 255, 255]
        let upright: [[[Int]]] = [[r, g, b, w], [g, r, w, b], [w, b, g, r], [b, w, r, g], [r, b, g, w], [b, r, w, g], [w, g, b, r], [g, w, r, b]]
        let picture = try Stage.corners(96, 64)
        for type in [UTType.jpeg, .heic, .tiff] {
            for (i, corners) in upright.enumerated() {
                let url = stage.file("\(i).\(type.preferredFilenameExtension ?? "x")")
                try Stage.write([picture], type, to: url, [[kCGImagePropertyOrientation: i + 1, kCGImageDestinationLossyCompressionQuality: 1]])
                let m = try stage.item(url), s = try shot(m, engine)
                #expect(m.kind == .image && m.width == (i < 4 ? 96 : 64) && m.height == (i < 4 ? 64 : 96), "\(type) \(i + 1)")
                #expect([(6, 6), (s.w - 7, 6), (6, s.h - 7), (s.w - 7, s.h - 7)].enumerated().allSatisfy { s.near($1.0, $1.1, corners[$0], 14) }, "\(type) \(i + 1)")
            }
        }
    }

    @Test func colorsOfImages() throws {
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB)), p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        for (space, bits) in [(sRGB, 8), (p3, 8), (sRGB, 16), (RenderEngine.colorSpace, 8)] {
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
            let c = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: bits, bytesPerRow: 0, space: space, bitmapInfo: info))
            let solid = try #require(CGColor(colorSpace: space, components: [0.8, 0.4, 0.2, 1])), clear = try #require(CGColor(colorSpace: space, components: [0.8, 0.4, 0.2, 0.5]))
            c.setFillColor(solid); c.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            c.setFillColor(clear); c.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
            let url = stage.file("c.png")
            try Stage.write([try #require(c.makeImage())], .png, to: url)
            OpenFiles.shared.tidy(-1)
            let f = try #require(pool.frame(try stage.item(url), project: "p", at: 0, viewer: "v", longSide: 40)), b = try #require(f.pixels)
            #expect(f.hasAlpha && f.width == 40 && f.height == 20)
            let want = try #require(solid.converted(to: RenderEngine.colorSpace, intent: .relativeColorimetric, options: nil)?.components).map { Double($0) }
            #expect(CVPixelBufferGetPixelFormatType(b) == (bits == 16 ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA))
            for (x, a) in [(10, 1.0), (30, 0.5)] {
                let got = Stage.color(b, x, 10), right: [Double] = want.prefix(3).map { $0 * a } + [a]
                #expect(got.count == 4 && zip(got, right).allSatisfy { abs($0 - $1) < 0.012 }, "\(space) \(bits) \(got) \(right)")
            }
        }
    }

    @Test func sizesOfImages() throws {
        let url = stage.file("large.jpg")
        try Stage.write([try Stage.corners(3000, 1500)], .jpeg, to: url)
        let m = try stage.item(url)
        func size(_ want: Int) -> Int { pool.frame(m, project: "p", at: 0, viewer: "v", longSide: want)?.width ?? 0 }
        // About as large as needed, in steps; a larger one replaces a smaller one and does for all.
        #expect(size(300) == 512)
        #expect(size(600) == 1024)
        let id = pool.frame(m, project: "p", at: 0, viewer: "v", longSide: 1000)?.identity
        #expect(size(300) == 1024 && pool.frame(m, project: "p", at: 7, viewer: "w", longSide: 20)?.identity == id)
        #expect(size(2049) == 3000 && size(9000) == 3000)
        #expect(m.width == 3000 && m.height == 1500 && m.duration == 0 && m.codec == "JPEG")
        // Very small ones, and gray.
        let gray = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage())
        try Stage.write([gray], .png, to: stage.file("dot.png"))
        #expect(pool.frame(try stage.item(stage.file("dot.png")), project: "p", at: 0, viewer: "v", longSide: 500)?.width == 1)
    }

    @Test func animatedImages() throws {
        let images = try (0..<40).map { i -> CGImage in
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, Stage.width, Stage.height, kCVPixelFormatType_32BGRA, nil, &b)
            let buffer = try #require(b)
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            Stage.draw(i, buffer)
            let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Stage.width, height: Stage.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            return try #require(c?.makeImage())
        }
        // 0.05 and 0.1 seconds by turns.
        try Stage.write(images, .gif, to: stage.file("a.gif"), [0.05, 0.1].map { [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: $0]] })
        try Stage.write(images, .png, to: stage.file("a.png"), [[kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.05]]])
        let gif = try stage.item(stage.file("a.gif")), png = try stage.item(stage.file("a.png"))
        #expect(gif.kind == .video && abs(gif.duration - 3) < 1e-6 && gif.codec == "GIF" && png.kind == .video && abs(png.duration - 2) < 1e-6 && png.fps == 20)
        let starts = (0..<40).map { Double($0 / 2) * 0.15 + Double($0 % 2) * 0.05 }
        #expect(numbers(gif, starts) == Array(0..<40))
        forgetPictures()
        #expect(numbers(gif, starts.reversed().map { $0 + 0.04 }) == (0..<40).reversed())
        #expect(numbers(png, (0..<40).map { Double($0 * 17 % 40) / 20 }) == (0..<40).map { $0 * 17 % 40 })
        #expect(numbers(gif, [99]) == [39])
    }

    // MARK: Finding out what a file is

    /// Settings from real files: two camcorder-like ones, one with its own tables, and three that aren't interlaced.
    @Test func h264SaysWhetherItIsInterlaced() {
        func says(_ hex: String) -> Bool { Interlaced.h264(stride(from: 0, to: hex.count, by: 2).map { i in UInt8(hex.dropFirst(i).prefix(2), radix: 16)! }) }
        #expect(says("67640029acd94078044fde0220000003002000000643e2c5b2c0"))
        #expect(says("67640028ace8078044fde02dc0808190000003001000000303c1f162ea"))
        for progressive in ["67640028acb403c0113f2e02dc0808190000030001000003003c0f1832a0", "6742c028d900780227e5c05b81010320000003002000000781e30649",
                            "677a0028b6cd940780227e27016e04040c80000003008000001e078c18cb", "67", ""] { #expect(!says(progressive), "\(progressive)") }
    }

    @Test func whatAFileIs() async throws {
        let m = try await stage.film("My clip.v2.mp4", times: beat(45, 29.97), sound: true)
        #expect(m.name == "My clip.v2" && m.path == stage.file("My clip.v2.mp4").path && m.kind == .video && m.hasAudio && m.fps == 29.97 && abs(m.duration - 1.5015) < 0.03 && m.bookmark != nil && m.bytes ?? 0 > 1000)
        let sound = stage.file("s.wav")
        try autoreleasepool {
            let f = try AVAudioFile(forWriting: sound, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16]), b = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 44100))
            b.frameLength = 44100
            try f.write(from: b)
        }
        let s = try stage.item(sound)
        #expect(s.kind == .audio && s.hasAudio && abs(s.duration - 1) < 1e-3 && s.width == 0 && s.codec == "uncompressed sound")
        #expect(pool.frame(s, project: "p", at: 0, viewer: "v", longSide: 0) == nil)

        // A copy is known without being opened: that could take seconds. If it is of another size after all, it is looked at.
        try FileManager.default.createDirectory(at: stage.file("copies"), withIntermediateDirectories: true)
        for (old, other, u) in [(m, s, stage.file("copies/Copy.v3.mp4")), (s, m, stage.file("copies/sound 2.wav"))] {
            try FileManager.default.copyItem(atPath: old.path, toPath: u.path)
            var seen = try MediaProbe.inspect(u), told = try MediaProbe.copy(u, of: old), odd = old
            #expect(seen.bookmark != nil && told.bookmark != nil)
            (seen.bookmark, told.bookmark, odd.duration) = (nil, nil, 99)
            #expect(told == seen && told.id.isEmpty && told.name == u.deletingPathExtension().lastPathComponent)
            #expect(try MediaProbe.copy(u, of: odd).duration == 99)
            #expect(try MediaProbe.copy(u, of: other).kind == old.kind)
        }

        func problem(_ url: URL) -> String { do { _ = try MediaProbe.inspect(url); return "" } catch { return "\(error)" } }
        #expect(problem(stage.file("nothing.mp4")).contains("There is no file at"))
        #expect(problem(stage.folder).contains("is a folder"))
        try Data().write(to: stage.file("empty.mov"))
        #expect(problem(stage.file("empty.mov")).contains("is empty"))
        try Data("Dear diary".utf8).write(to: stage.file("diary.txt"))
        #expect(problem(stage.file("diary.txt")).contains("is not a video, picture or sound"))
        try Data("Dear diary".utf8).write(to: stage.file("diary.mp4"))
        #expect(problem(stage.file("diary.mp4")).contains("is a text file, although its name ends in .mp4"))
        try Data("<!DOCTYPE html>\n<html><body>Not found</body></html>".utf8).write(to: stage.file("page.mov"))
        #expect(problem(stage.file("page.mov")).contains("is a web page"))
        try Data([0, 1, 2, 3] + [UInt8](repeating: 9, count: 400)).write(to: stage.file("noise.mp4"))
        #expect(problem(stage.file("noise.mp4")).contains("damaged, incomplete, or not really a .mp4"))
        // The start of an MKV file.
        try Data([0x1A, 0x45, 0xDF, 0xA3] + [UInt8](repeating: 0, count: 60)).write(to: stage.file("it's.mkv"))
        let mkv = problem(stage.file("it's.mkv"))
        #expect(mkv.contains("an MKV (Matroska) file, which macOS can't open. Convert it first, for example: ffmpeg -i '") && mkv.contains("it'\\''s.mp4'"))
        #expect(MediaProbe.needsConversion(stage.file("it's.mkv")) && !MediaProbe.needsConversion(stage.file("diary.mp4")) && !MediaProbe.needsConversion(sound))
        // The pictures for a podcast's chapters are in a track that is switched off: it is sound. Without sound, they are what there is.
        try await stage.film("silent.mp4", times: beat(30))
        for (name, kind) in [("My clip.v2", MediaKind.audio), ("silent", .video)] {
            var d = try Data(contentsOf: stage.file("\(name).mp4"))
            let video = try #require(d.range(of: Data("vide".utf8), options: .backwards))
            let track = try #require(d.range(of: Data("tkhd".utf8), options: .backwards, in: 0..<video.lowerBound))
            d[track.upperBound + 3] &= 0xFE
            try d.write(to: stage.file("off.mp4"))
            #expect(try stage.item(stage.file("off.mp4")).kind == kind)
        }
        chmod(sound.path, 0)
        if getuid() != 0 { #expect(problem(sound).contains("may not read “s.wav”")) }
        #expect(MediaProbe.extensions.isSuperset(of: ["mov", "mp4", "m4v", "jpg", "png", "heic", "gif", "wav", "mp3"]) && !MediaProbe.extensions.contains("mkv"))
    }

    /// Names end wrongly, films carry a mark macOS doesn't know, downloads break off.
    @Test func filesForWhatTheyAre() async throws {
        let film = try await stage.film("film.mp4", times: beat(60), sound: true), data = try Data(contentsOf: stage.file("film.mp4"))
        for name in ["noending", "film.avi", "film.mp3", "film.jpg", "film.mpg"] {
            try data.write(to: stage.file(name))
            let m = try stage.item(stage.file(name))
            #expect(m.kind == .video && m.hasAudio && m.duration == film.duration && numbers(m, [0, 1, 59 / 30.0]) == [0, 30, 59], "\(name)")
            #expect(MediaProbe.flaw(m, project: "p") == nil)
        }
        // HEVC as ffmpeg and many sites write it: 'hev1'.
        try await stage.film("hevc.mp4", .hevc, times: beat(60))
        var d = try Data(contentsOf: stage.file("hevc.mp4"))
        let mark = try #require(d.range(of: Data("hvc1".utf8), options: .backwards))
        d.replaceSubrange(mark, with: Data("hev1".utf8))
        try d.write(to: stage.file("hev1.mp4"))
        let odd = try stage.item(stage.file("hev1.mp4"))
        #expect(odd.width == Stage.width && odd.fps == 30 && numbers(odd, (0..<60).map { Double($0) / 30 }) == Array(0..<60))
        // Half a download: what is there can be used.
        try await stage.film("whole.mp4", times: beat(60), group: 10, streams: true)
        let whole = try Data(contentsOf: stage.file("whole.mp4"))
        try whole.prefix(whole.count * 7 / 10).write(to: stage.file("half.mp4"))
        let half = try stage.item(stage.file("half.mp4")), last = Int((half.duration * 30).rounded()) - 1
        #expect((10..<55).contains(last) && numbers(half, [0, Double(last) / 30]) == [0, last], "\(half.duration)")
        #expect(MediaProbe.flaw(half, project: "p")?.contains("is cut off: only its first") ?? false)
    }

    @Test func halfPicturesAndDrawings() throws {
        let picture = try Stage.corners(600, 400)
        for (name, type) in [("a.jpg", UTType.jpeg), ("b.png", .png), ("c.heic", .heic)] {
            try Stage.write([picture], type, to: stage.file(name))
            #expect(MediaProbe.flaw(try stage.item(stage.file(name)), project: "p") == nil)
            try Data(contentsOf: stage.file(name)).dropLast(40).write(to: stage.file("half " + name))
            guard let m = try? stage.item(stage.file("half " + name)) else { continue }
            #expect(MediaProbe.flaw(m, project: "p")?.contains("a part of the picture is missing") ?? false, "\(name)")
        }
        // Drawings are as sharp as a large screen shows them, whatever size they say they have. What isn't drawn is transparent.
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"20\"><rect width=\"20\" height=\"20\" fill=\"#00f\"/></svg>".utf8).write(to: stage.file("logo.svg"))
        var box = CGRect(x: 0, y: 0, width: 100, height: 200)
        let pdf = try #require(CGContext(stage.file("page.pdf") as CFURL, mediaBox: &box, nil))
        pdf.beginPDFPage(nil); pdf.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); pdf.fill(CGRect(x: 0, y: 100, width: 100, height: 100)); pdf.endPDFPage(); pdf.closePDF()
        for (name, w, h, codec, at) in [("logo.svg", 3840, 1920, "SVG", (100, 960)), ("page.pdf", 1920, 3840, "PDF", (960, 100))] {
            let m = try stage.item(stage.file(name)), f = try #require(pool.frame(m, project: "p", at: 0, viewer: "v", longSide: 3840))
            #expect(m.kind == .image && m.width == w && m.height == h && m.codec == codec && f.width == w && f.height == h, "\(name)")
            let b = try #require(f.pixels), there = Stage.color(b, at.0, at.1), not = Stage.color(b, w - 100, h - 100)
            #expect(there[3] > 0.99 && not[3] < 0.01, "\(name) \(there) \(not)")
        }
    }

    @Test func filesInFolders() throws {
        let fm = FileManager.default
        // (A camera's small pictures and copies aren't meant.)
        for d in ["b/deep/er", ".hidden", "Trip.photoslibrary", "M4ROOT/THMBNL", "M4ROOT/SUB"] { try fm.createDirectory(at: stage.file(d), withIntermediateDirectories: true) }
        for f in ["clip10.mp4", "clip9.MP4", "Clip 1.mov", "notes.txt", ".secret.mp4", "b/z.wav", "b/deep/er/x.heic", ".hidden/x.mp4", "Trip.photoslibrary/x.jpg", "old.mkv", "M4ROOT/THMBNL/C1T01.JPG", "M4ROOT/SUB/C1S03.MP4", "M4ROOT/C1.MP4"] { try Data([1]).write(to: stage.file(f)) }
        try Data("let a = 1".utf8).write(to: stage.file("code.ts"))
        try Data([0x47, 0x40]).write(to: stage.file("real.ts"))
        let names = { (urls: [URL]) in urls.map { $0.path.replacingOccurrences(of: stage.folder.path + "/", with: "") } }
        #expect(names(MediaProbe.expand([stage.folder])) == ["b/deep/er/x.heic", "b/z.wav", "Clip 1.mov", "clip9.MP4", "clip10.mp4", "M4ROOT/C1.MP4", "old.mkv", "real.ts"])
        // Files are taken as they are, and nothing comes twice.
        #expect(names(MediaProbe.expand([stage.file("notes.txt"), stage.file("clip10.mp4"), stage.folder], depth: 0)) == ["notes.txt", "clip10.mp4", "Clip 1.mov", "clip9.MP4", "old.mkv", "real.ts"])
    }

    /// The film "in.mp4" as a file that macOS can't open.
    private func foreign() throws -> URL {
        let mkv = stage.file("in.mkv"), p = Process()
        p.executableURL = MediaProbe.converter
        p.arguments = ["-v", "error", "-nostdin", "-i", stage.file("in.mp4").path, "-c:v", "mpeg4", "-q:v", "2", "-c:a", "copy", mkv.path]
        try p.run()
        p.waitUntilExit()
        #expect(MediaProbe.needsConversion(mkv))
        return mkv
    }

    @Test(.enabled(if: MediaProbe.converter != nil, "needs ffmpeg")) func conversion() async throws {
        try await stage.film("in.mp4", times: beat(60), sound: true)
        let mkv = try foreign()
        try FileManager.default.createDirectory(at: stage.file("out"), withIntermediateDirectories: true)
        var steps: [Double] = []
        let out = try MediaProbe.convert(mkv, to: stage.file("out")) { steps.append($0); return true }
        #expect(out == stage.file("out/in.mp4") && steps.first == 0 && steps.last == 1 && steps == steps.sorted())
        let m = try stage.item(out)
        #expect(m.hasAudio && numbers(m, (0..<60).map { Double($0) / 30 }) == Array(0..<60))
        #expect(throws: CommandError.self) { try MediaProbe.convert(mkv, to: out) }
        #expect(throws: CommandError.self) { try MediaProbe.convert(mkv, to: stage.file("no.mp4")) { _ in false } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage.folder.path).sorted() == ["in.mkv", "in.mp4", "out"])
    }

    /// The video hardware takes only so many at a time. When ffmpeg may choose, some copies get the head of one kind of encoder and the pictures of another.
    @Test(.enabled(if: MediaProbe.converter != nil, "needs ffmpeg")) func conversionsAtOnce() async throws {
        try await stage.film("in.mp4", times: beat(20))
        let mkv = try foreign(), copies = (0..<12).map { stage.file("\($0).mp4") }, problems = OSAllocatedUnfairLock(initialState: [String]())
        DispatchQueue.concurrentPerform(iterations: copies.count) { i in
            do { _ = try MediaProbe.inspect(try MediaProbe.convert(mkv, to: copies[i])) } catch { problems.withLock { $0.append("\(i): \(error)") } }
        }
        #expect(problems.withLock { $0 } == [])
    }

    // MARK: Thumbnails

    /// The number in a small picture.
    private func number(_ i: CGImage?) -> Int {
        guard let i, let c = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return -1 }
        c.draw(i, in: CGRect(x: 0, y: 0, width: 320, height: 180))
        guard let d = c.data else { return -1 }
        return (0..<16).reduce(0) { d.load(fromByteOffset: 10 * 320 + $1 * 20 + 10, as: UInt8.self) > 127 ? $0 | 1 << $1 : $0 }
    }

    @MainActor private final class Counter { var calls = 0; var turns: Set<Int> = []; func hit() { calls += 1; turns.insert(Int(CACurrentMediaTime() * 1000)) } }

    @Test func thumbnails() async throws {
        let m = try await stage.film("t.mp4", times: beat(300), group: 30), folder = stage.file("thumbs"), strips = Filmstrips(folder: folder), seen = await Counter()
        #expect(strips.cached(m, project: "p", at: 1, height: 60) == nil)
        let times = (0..<40).map { Double($0) * 0.25 }, start = CACurrentMediaTime()
        // Everything twice, as two parts of the window can want the same.
        for t in times + times { strips.request(m, project: "p", at: t, height: 90) { seen.hit() } }
        #expect(CACurrentMediaTime() - start < 0.25)
        let isThere = { (k: Int) -> Bool in
            guard let i = strips.cached(m, project: "p", at: times[k], height: 90), i.height == 96 else { return false }
            return abs(number(i) - k * 30 / 4) <= 5
        }
        #expect(try await soon { (0..<40).allSatisfy(isThere) })
        try await Task.sleep(nanoseconds: 120_000_000)
        let took = CACurrentMediaTime() - start, turns = await seen.turns.count, calls = await seen.calls
        let most = took * 20 + 2
        #expect(calls >= 40 && Double(turns) <= most, "\(calls) calls in \(turns) turns, \(took) s")
        // What is close does while the right one isn't there, and for other heights too.
        #expect(strips.cached(m, project: "p", at: 3.05, height: 90) != nil && strips.cached(m, project: "p", at: 3, height: 300)?.height == 96)
        // Asking for what is there does nothing.
        await MainActor.run { seen.calls = 0 }
        for t in times { strips.request(m, project: "p", at: t, height: 90) { seen.hit() } }
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(await seen.calls == 0)

        // On disk they stay for the next time.
        func files() -> [URL] { (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "jpg" } }
        #expect(files().count == 40)
        try Stage.write([try Stage.corners(64, 36)], .jpeg, to: files()[0])
        let again = Filmstrips(folder: folder)
        for t in times { again.request(m, project: "p", at: t, height: 90) {} }
        #expect(try await soon { times.contains { again.cached(m, project: "p", at: $0, height: 90)?.height == 36 } })
        #expect(files().count == 40)
        // There is a limit, and the oldest go.
        let small = Filmstrips(folder: folder, memoryLimit: 200_000, diskLimit: 60_000)
        for t in times { small.request(m, project: "p", at: t, height: 160) {} }
        let total = { () -> Int in
            let sizes = files().map { u -> Int in ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int) ?? 0 }
            return sizes.reduce(0, +)
        }
        #expect(try await soon { [strips, again, small].allSatisfy(\.isIdle) })
        #expect(number(small.cached(m, project: "p", at: 0, height: 160)) < 8 && total() <= 60_000)
    }

    @Test func hundredsOfThumbnails() async throws {
        // Long, with few pictures: many places to ask for. The newest come first, and the oldest of hundreds are dropped.
        let m = try await stage.film("long.mp4", times: (0..<200).map { CMTime(value: Int64($0) * 2, timescale: 1) }, group: 10), strips = Filmstrips(folder: stage.file("thumbs"))
        let photos = try (0..<20).map { i -> MediaItem in
            try Stage.write([try Stage.corners(64, 36)], .png, to: stage.file("\(i).png"))
            return try stage.item(stage.file("\(i).png"))
        }
        let whole = await Counter(), moments = await Counter()
        for p in photos { strips.request(p, project: "p", at: 0, height: 90) { whole.hit() } }
        strips.request(m, project: "p", at: Filmstrips.poster, height: 90) { whole.hit() }
        for i in 0..<900 { strips.request(m, project: "p", at: Double(i % 400), height: [40, 90, 150][i / 400]) { moments.hit() } }
        // But whoever asked for the one picture of a file gets it.
        #expect(try await soon { photos.allSatisfy { strips.cached($0, project: "p", at: 0, height: 90) != nil } && strips.cached(m, project: "p", at: Filmstrips.poster, height: 90) != nil })
        // Until nothing more comes for a second: a busy computer pauses in between.
        var (one, many, quiet) = (0, 0, 0)
        while quiet < 5 {
            let before = many
            try await Task.sleep(nanoseconds: 200_000_000)
            (one, many) = await (whole.calls, moments.calls)
            quiet = many == before ? quiet + 1 : 0
        }
        #expect(one == 21 && many >= 300 && many < 600, "\(one) \(many)")
        #expect((49...50).contains(number(strips.cached(m, project: "p", at: 99, height: 150))))
        #expect(try await soon { strips.isIdle })
    }

    @Test func filesThatDontAnswer() async throws {
        // Opening a pipe waits until somebody writes to it: like files on a server that is gone. Only those who want such a file wait.
        let m = try await stage.film("fine.mp4", times: beat(30)), strips = Filmstrips(folder: stage.file("thumbs")), pipes = ["a.mov", "b.mov", "c.mov", "d.mov"].map { stage.file($0) }
        strips.patience = 0.1
        for (i, p) in pipes.enumerated() {
            #expect(mkfifo(p.path, 0o600) == 0)
            let gone = MediaItem(id: "x", name: "x", kind: .video, path: p.path)
            if i > 0 { strips.request(gone, project: "p", at: 0, height: 90) {} } else { DispatchQueue.global().async { _ = MediaPool().frame(gone, project: "p", at: 0, viewer: "v", longSide: 0) } }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        strips.request(m, project: "p", at: 0, height: 90) {}
        #expect(try await soon { strips.cached(m, project: "p", at: 0, height: 90) != nil } && numbers(m, [0.5]) == [15])
        for p in pipes {
            var came = false
            #expect(try await soon(10) {
                // Works while somebody waits at the other end, and lets him go on. Again and again: he misses it when he is only just lying down.
                let f = open(p.path, O_WRONLY | O_NONBLOCK)
                if f >= 0 { came = true; close(f) }
                return f < 0 && came
            })
            unlink(p.path)
        }
        // Things go on as usual after that, and nobody stays behind.
        strips.request(m, project: "p", at: 0.75, height: 90) {}
        #expect(try await soon { (20...24).contains(number(strips.cached(m, project: "p", at: 0.75, height: 90))) && strips.isIdle })
    }

    @Test func posters() async throws {
        // Black for two seconds, then something to see.
        let m = try await stage.film("fade.mp4", times: beat(180)) { b, i in
            Stage.draw(i, b)
            if i < 60, let y = CVPixelBufferGetBaseAddressOfPlane(b, 0) { memset(y, 16, CVPixelBufferGetBytesPerRowOfPlane(b, 0) * Stage.height) }
        }
        let strips = Filmstrips(folder: stage.file("thumbs"))
        #expect(number(try #require(strips.poster(m, project: "p"))) > 60)
        #expect(strips.cached(m, project: "p", at: Filmstrips.poster, height: 360) != nil)
        try Stage.write([try Stage.corners(600, 300)], .png, to: stage.file("p.png"))
        let i = try #require(strips.poster(try stage.item(stage.file("p.png")), project: "p", height: 100))
        #expect(i.width == 320 && i.height == 160)
        var gone = m
        gone.path = "/nowhere/x.mp4"
        gone.bookmark = nil
        #expect(strips.poster(gone, project: "p") == nil)
    }
}
