import AVFoundation
import CoreImage
import CoreVideo
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import ImageIO
import Testing
import VideoToolbox

/// Files are written, read back with AVFoundation or ImageIO, and compared with what went in.
@Suite(.serialized) final class ExportTests {
    /// Each test has its own folder, gone afterwards.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
    init() throws {
        EffectLibrary.install()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: Stand-ins

    final class NoMedia: MediaSource {
        func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? { nil }
    }

    /// Sound made by a function of the time.
    final class Tone: SoundMixing, SoundSource, @unchecked Sendable {
        private let wave: (Double) -> Float
        init(_ wave: @escaping (Double) -> Float = { _ in 0 }) { self.wave = wave }
        func mix(_ project: Project, comp: ID, from start: Double, count: Int) -> [Float] {
            (0..<count).flatMap { i -> [Float] in let v = wave(start + Double(i) / Mixer.rate); return [v, v] }
        }
        func loudness(_ project: Project, comp: ID, at t: Double) -> Double { 0 }
        func spectrum(_ project: Project, comp: ID, at t: Double) -> (bands: [Float], wave: [Float]) { ([], []) }
    }

    func solid(_ id: ID, _ color: String, lane: Int = 0, start: Double = 0, duration: Double = 1, _ props: [String: Prop] = [:]) -> Clip {
        var c = Clip(id: id, kind: .solid, name: id, lane: lane, start: start, duration: duration)
        c.props = props
        c.props["color"] = Prop(Value(stringLiteral: color))
        return c
    }

    /// With `sound` there is a clip that can be heard.
    func project(_ clips: [Clip], _ w: Int = 320, _ h: Int = 180, fps: Double = 30, background: RGBA = .black, sound: Bool = false) -> Project {
        var p = Project(id: "t", name: "Harbor Nights", width: w, height: h, fps: fps), all = clips
        if sound {
            var s = Clip(id: "s", kind: .audio, name: "s", lane: -1, duration: clips.map(\.end).max() ?? 1)
            s.media = "m"
            all.append(s)
            p.media = [MediaItem(id: "m", name: "m", kind: .audio, path: "/nowhere.wav", duration: 60, hasAudio: true)]
        }
        p.edit("main") { $0.clips = all; $0.background = background }
        return p
    }

    static let bars = ["#FFFFFF", "#FFFF00", "#00FFFF", "#00FF00", "#FF00FF", "#FF0000", "#0000FF", "#000000", "#808080", "#B48EF7"]
    /// Ten colors side by side, 32 pixels each.
    func barsProject(seconds: Double = 0.2) -> Project {
        project(ExportTests.bars.enumerated().map { i, c in
            solid("b\(i)", c, lane: i, duration: seconds, ["cropLeft": Prop(.number(Double(i) * 10)), "cropRight": Prop(.number(90 - Double(i) * 10))])
        })
    }
    static func rgb(_ hex: String) -> [Int] { let c = RGBA(hex) ?? .black; return [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }

    func settings(_ f: ExportSettings.Format, _ more: (inout ExportSettings) -> Void = { _ in }) -> ExportSettings { var s = ExportSettings(); s.format = f; more(&s); return s }

    @discardableResult
    func export(_ p: Project, _ name: String, _ s: ExportSettings, sound: Tone = Tone(), progress: (Double) -> Bool = { _ in true }) throws -> Exporter.Result {
        let r = try Exporter.export(p, to: folder.appendingPathComponent(name), s, media: NoMedia(), sound: sound, subjects: nil, progress: progress)
        #expect(r.problems.isEmpty, "\(r.problems)")
        return r
    }

    /// What it says when something can't be done.
    func complaint(_ work: () throws -> Void) -> String { do { try work(); return "" } catch { return "\(error)" } }

    /// What is in the folder now.
    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    /// An edge between two colors stays in its place, also when a video goes in and out several times.
    @Test func colorsStayInPlaceOverGenerations() async throws {
        /// Where red turns into blue, in pixels, over the middle row.
        func edge(_ url: URL) async throws -> Double {
            let s = try #require(try await read(url).stills.first)
            let v = (0..<s.w).map { x -> Double in let c = s.at(x, s.h / 2); return Double(c[0] - c[2]) }
            let l = v[20], r = v[s.w - 20]
            return v.reduce(0) { $0 + ($1 - r) / (l - r) }
        }
        for f in [ExportSettings.Format.h264, .prores422] {
            let ending = f == .h264 ? "mp4" : "mov"
            var p = project([solid("a", "#D02020", lane: 1, duration: 0.2, ["cropRight": Prop(.number(50))])], background: RGBA("#2050E0") ?? .black)
            var places: [Double] = []
            for turn in 0..<4 {
                let url = folder.appendingPathComponent("\(f.rawValue)-\(turn).\(ending)")
                let r = try Exporter.export(p, to: url, settings(f), media: MediaPool(), sound: Tone(), subjects: nil) { _ in true }
                #expect(r.problems.isEmpty, "\(r.problems)")
                places.append(try await edge(url))
                p = project([Clip(id: "v", kind: .video, name: "v", duration: 0.2)])
                p.media = [MediaItem(id: "m", name: "m", kind: .video, path: url.path, duration: 0.2, width: 320, height: 180, fps: 30)]
                p.edit("main") { $0.clips[0].media = "m" }
            }
            // Half a pixel each time is what goes wrong when color samples are read as if they sat in the middle.
            #expect(places.allSatisfy { abs($0 - 160) < 0.3 } && abs(places[3] - places[0]) < 0.25, "\(f.rawValue): \(places)")
        }
    }

    // MARK: Reading back

    struct Still {
        let w: Int, h: Int, data: [UInt8]
        /// Red, green, blue, alpha.
        func at(_ x: Int, _ y: Int) -> [Int] { let i = (y * w + x) * 4; return [Int(data[i + 2]), Int(data[i + 1]), Int(data[i]), Int(data[i + 3])] }
        func off(_ x: Int, _ y: Int, _ c: [Int]) -> Int { zip(at(x, y), c).map { abs($0 - $1) }.max() ?? 0 }

        init(_ b: CVPixelBuffer) {
            CVPixelBufferLockBaseAddress(b, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
            let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
            var d = [UInt8]()
            if let p = CVPixelBufferGetBaseAddress(b) { for y in 0..<h { d += UnsafeRawBufferPointer(start: p + y * row, count: w * 4) } }
            self.w = w; self.h = h; data = d
        }
        /// Straight alpha.
        init(_ i: CGImage) {
            let w = i.width, h = i.height
            var d = [UInt8](repeating: 0, count: w * h * 4)
            // Drawn in its own colors, so the numbers stay as they are.
            let space = i.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
            CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
            for k in stride(from: 0, to: d.count, by: 4) where d[k + 3] > 0 { for c in 0..<3 { d[k + c] = UInt8(min(255, (Int(d[k + c]) * 255 + Int(d[k + 3]) / 2) / Int(d[k + 3]))) } }
            self.w = w; self.h = h; data = d
        }
    }

    struct Movie {
        var times: [Double] = [], stills: [Still] = [], first: CVPixelBuffer?
        /// The left channel, and where it starts.
        var sound: [Float] = [], soundStart = 0.0, right: [Float] = []
        var seconds = 0.0, videoSeconds = 0.0, soundSeconds = 0.0
        var codec = "", tags: [String: String] = [:], title: [String] = []
    }

    func read(_ url: URL, _ format: OSType = kCVPixelFormatType_32BGRA) async throws -> Movie {
        let a = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        var m = Movie()
        m.seconds = try await a.load(.duration).seconds
        for i in try await a.load(.metadata) { m.title.append((try await i.load(.value) as? String) ?? "?") }
        if let t = try await a.loadTracks(withMediaType: .video).first {
            m.videoSeconds = try await t.load(.timeRange).duration.seconds
            if let d = try await t.load(.formatDescriptions).first {
                m.codec = String(decoding: (0..<4).map { UInt8(truncatingIfNeeded: CMFormatDescriptionGetMediaSubType(d) >> (24 - 8 * UInt32($0))) }, as: UTF8.self)
                for (k, v) in (CMFormatDescriptionGetExtensions(d) as? [String: Any]) ?? [:] { if let s = v as? String { m.tags[k] = s } }
            }
            let r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
            r.add(o)
            #expect(r.startReading())
            while let s = o.copyNextSampleBuffer() {
                guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
                m.times.append(CMSampleBufferGetPresentationTimeStamp(s).seconds)
                if format == kCVPixelFormatType_32BGRA { m.stills.append(Still(b)) }
                if m.first == nil { m.first = b }
            }
            #expect(r.status == .completed)
        }
        if let t = try await a.loadTracks(withMediaType: .audio).first {
            m.soundSeconds = try await t.load(.timeRange).duration.seconds
            let r = try AVAssetReader(asset: a)
            let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
            r.add(o)
            #expect(r.startReading())
            while let s = o.copyNextSampleBuffer() {
                guard let b = CMSampleBufferGetDataBuffer(s) else { continue }
                if m.sound.isEmpty { m.soundStart = CMSampleBufferGetPresentationTimeStamp(s).seconds }
                var x = [Float](repeating: 0, count: CMBlockBufferGetDataLength(b) / 4)
                CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: x.count * 4, destination: &x)
                for i in stride(from: 0, to: x.count, by: 2) { m.sound.append(x[i]); m.right.append(x[i + 1]) }
            }
        }
        return m
    }

    // MARK: Video

    /// How far a color may be off in a film. A Mac has about 30 encoders for all programs together. When they are taken (tests of several
    /// people at once), it uses one of software, which isn't quite as exact.
    static var near: Int {
        var s: VTCompressionSession?, isHardware: CFBoolean?
        VTCompressionSessionCreate(allocator: nil, width: 320, height: 180, codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard let s else { return 8 }
        defer { VTCompressionSessionInvalidate(s) }
        _ = withUnsafeMutablePointer(to: &isHardware) { VTSessionCopyProperty(s, key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, allocator: nil, valueOut: $0) }
        return isHardware == kCFBooleanTrue ? 2 : 8
    }

    @Test(arguments: [23.976, 25, 29.97, 59.94]) func framesComeAtTheirTimes(_ fps: Double) async throws {
        // It gets brighter with every frame, so a repeated, missing or swapped one shows.
        let r = FrameRate(fps), n = 24, length = r.time(ofFrame: n)
        let fade = Prop(.number(0), keys: [Keyframe(0, .number(0)), Keyframe(length, .number(100))])
        let p = project([solid("a", "#FFFFFF", duration: length, ["opacity": fade])], 128, 72, fps: fps)
        let f = try export(p, "t.mp4", settings(.h264)), m = try await read(f.url)
        #expect(m.times.count == n && m.codec == "avc1")
        for (i, t) in m.times.enumerated() { #expect(abs(t - r.time(ofFrame: i)) < 1e-6, "frame \(i) at \(t)") }
        for (i, s) in m.stills.enumerated() { #expect(s.off(64, 36, [Int((Double(i) / Double(n) * 255).rounded())] * 3 + [255]) <= 4, "frame \(i): \(s.at(64, 36))") }
        #expect(abs(m.seconds - length) < 1e-6 && abs(f.seconds - length) < 1e-6)
    }

    @Test(arguments: [(ExportSettings.Format.h264, ExportSettings.Quality.best), (.hevc, .high), (.hevc, .best), (.prores422, .high), (.prores4444, .high)])
    func colorsArriveAsTheyWere(_ f: ExportSettings.Format, _ q: ExportSettings.Quality) async throws {
        let before = ExportTests.near, r = try export(barsProject(), "bars.\(Exporter.ending(f))", settings(f) { $0.quality = q }), near = max(before, ExportTests.near), m = try await read(r.url)
        #expect(m.stills.count == 6)
        for (n, s) in m.stills.enumerated() {
            for (i, c) in ExportTests.bars.enumerated() {
                for y in [8, 90, 171] { #expect(s.off(i * 32 + 16, y, ExportTests.rgb(c) + [255]) <= near, "\(f) frame \(n) \(c): \(s.at(i * 32 + 16, y))") }
            }
        }
        for k in [kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferYCbCrMatrixKey] { #expect(m.tags[k as String] == "ITU_R_709_2") }
        #expect(m.codec == [.h264: "avc1", .hevc: "hvc1", .prores422: "apcn", .prores4444: "ap4h"][f])
    }

    @Test(arguments: [("#808080", ExportSettings.Quality.small), ("#B48EF7", .high)]) func plainColorsAreExact(_ color: String, _ q: ExportSettings.Quality) async throws {
        let r = try export(project([solid("a", color, duration: 0.1)]), "c.mp4", settings(.h264) { $0.quality = q })
        for s in try await read(r.url).stills { for (x, y) in [(0, 0), (160, 90), (319, 179)] { #expect(s.off(x, y, ExportTests.rgb(color) + [255]) <= 2, "\(s.at(x, y))") } }
    }

    /// A flash and a click at the same moment come out together.
    @Test(arguments: [(ExportSettings.Format.h264, 29.97), (.prores422, 24)]) func soundStaysInSync(_ f: ExportSettings.Format, _ fps: Double) async throws {
        let r = FrameRate(fps), marks = [7, 31].map { r.time(ofFrame: $0) }, length = r.time(ofFrame: 40)
        let p = project([solid("a", "#101010", duration: length)] + marks.enumerated().map { solid("f\($0)", "#FFFFFF", lane: 1, start: $1, duration: r.time(ofFrame: 1)) }, 128, 72, fps: fps, sound: true)
        let e = try export(p, "s.\(Exporter.ending(f))", settings(f), sound: Tone { t in marks.contains { t > $0 - 1e-6 && t < $0 + 0.003 } ? 0.9 : 0 }), m = try await read(e.url)
        let flashes = m.stills.indices.filter { m.stills[$0].at(64, 36)[0] > 128 }.map { m.times[$0] }
        var clicks: [Double] = []
        for (i, v) in m.sound.enumerated() where abs(v) > 0.4 {
            let t = m.soundStart + Double(i) / Mixer.rate
            if t - (clicks.last ?? -1) > 0.1 { clicks.append(t) }
        }
        #expect(flashes.count == 2 && clicks.count == 2, "\(flashes) \(clicks)")
        for (a, b) in zip(flashes, clicks) { #expect(abs(a - b) < 0.001, "flash \(a), click \(b)") }
        // As long as the pictures, to the sample.
        #expect(abs(m.soundSeconds - length) < 1.5 / Mixer.rate && abs(m.videoSeconds - length) < 1e-6, "\(m.soundSeconds) \(m.videoSeconds) \(length)")
        if f == .prores422 { #expect(m.sound.count == Int((length * Mixer.rate).rounded())) }
    }

    @Test func proResKeepsTransparency() async throws {
        // Orange at 50 % on the left, solid in the middle, nothing on the right.
        let p = project([solid("a", "#FF8000", duration: 0.1, ["opacity": 50, "cropRight": 70]), solid("b", "#FF8000", lane: 1, duration: 0.1, ["cropLeft": 40, "cropRight": 40])], background: .white)
        let url = try export(p, "a.mov", settings(.prores4444) { $0.transparent = true }).url
        // Laid over green it looks as it should…
        let decoded = try #require(try await read(url).first)
        let picture = CIImage(cvPixelBuffer: decoded).composited(over: CIImage(color: CIColor(red: 0, green: 1, blue: 0))), core = CIContext(options: [.workingColorSpace: NSNull()])
        for (x, c) in [(40, [128, 192, 0]), (160, [255, 128, 0]), (300, [0, 255, 0])] {
            var p = [UInt8](repeating: 0, count: 4)
            core.render(picture, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: 90, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            #expect(zip(p, c).allSatisfy { abs(Int($0) - $1) <= 2 }, "\(x): \(p)")
        }
        // …because the file holds the full color next to half the alpha: Y′CbCr of #FF8000 in 16 bits.
        let b = try #require(try await read(url, kCVPixelFormatType_4444AYpCbCr16).first)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let row = try #require(CVPixelBufferGetBaseAddress(b)) + 90 * CVPixelBufferGetBytesPerRow(b)
        let v = (0..<4).map { Double(row.load(fromByteOffset: 40 * 8 + $0 * 2, as: UInt16.self)) / 65535 }
        let y = 0.2126 + 0.7152 * 128 / 255
        #expect(abs(v[0] - 0.5) < 0.003 && abs(v[1] * 65535 / 256 - (16 + 219 * y)) < 0.6, "\(v)")
        // Without the wish for it the background is there.
        let full = try #require(try await read(try export(p, "b.mov", settings(.prores4444)).url).stills.first)
        #expect(full.off(300, 90, [255, 255, 255, 255]) <= 1 && full.off(40, 90, [255, 192, 128, 255]) <= 2)
    }

    @Test func sizesOtherThanTheCompositions() async throws {
        let p = project([solid("a", "#FFFFFF", duration: 0.1)], background: RGBA(hex: 0x204080))
        // One side is given: the other follows.
        let a = try #require(try await read(try export(p, "a.mp4", settings(.h264) { $0.width = 160 }).url).stills.first)
        #expect(a.w == 160 && a.h == 90)
        // Both, with another shape: it fits inside and the background fills the rest.
        let b = try #require(try await read(try export(p, "b.mov", settings(.prores422) { $0.width = 180; $0.height = 320 }).url).stills.first)
        #expect(b.w == 180 && b.h == 320)
        for (y, c) in [(4, "#204080"), (105, "#204080"), (115, "#FFFFFF"), (205, "#FFFFFF"), (215, "#204080"), (316, "#204080")] { #expect(b.off(90, y, ExportTests.rgb(c) + [255]) <= 2, "\(y): \(b.at(90, y))") }
        // Odd sizes: the next even one, without a dark line at the edge; formats that can keep them do.
        let odd = project([solid("a", "#FFFFFF", duration: 0.1)], 321, 181), before = ExportTests.near, r = try export(odd, "c.mp4", settings(.h264)), near = max(before, ExportTests.near), c = try #require(try await read(r.url).stills.first)
        #expect(c.w == 322 && c.h == 182 && r.notes.count == 1, "\(r.notes)")
        for (x, y) in [(0, 0), (321, 0), (0, 181), (321, 181), (321, 90), (160, 181)] { #expect(c.off(x, y, [255, 255, 255, 255]) <= near, "\(x) \(y): \(c.at(x, y))") }
        let d = try #require(try await read(try export(odd, "d.mov", settings(.prores4444)).url).stills.first)
        #expect(d.w == 321 && d.h == 181 && d.off(320, 180, [255, 255, 255, 255]) <= 2)
        #expect(complaint { try export(p, "e.mp4", settings(.h264) { $0.width = 40_000 }) }.contains("too large"))
    }

    @Test func anotherFrameRateAndPart() async throws {
        // White from the first second on; the part from 0.5 to 1.5 s at 60 frames has it from frame 30 on.
        let p = project([solid("a", "#000000", duration: 2), solid("b", "#FFFFFF", lane: 1, start: 1, duration: 1)], 128, 72)
        let r = try export(p, "a.mp4", settings(.h264) { $0.fps = 60; $0.from = 0.5; $0.to = 1.5 }), m = try await read(r.url)
        #expect(m.stills.count == 60 && r.seconds == 1)
        #expect(m.stills.firstIndex { $0.at(64, 36)[0] > 128 } == 30)
        // The composition's own range counts when nothing is said, and the end is never passed.
        var q = p
        q.edit("main") { $0.rangeIn = 0.5; $0.rangeOut = 0.7 }
        #expect(try ExportPlan(q, settings(.h264)).frames == 6)
        let long = try ExportPlan(p, settings(.h264) { $0.to = 60 })
        #expect(long.frames == 60 && long.notes.count == 1)
    }

    @Test func oneFrameAndNothing() async throws {
        let one = project([solid("a", "#B48EF7", duration: 1.0 / 30)], sound: true)
        for f in [ExportSettings.Format.h264, .hevc, .prores422, .gif, .png] {
            let r = try export(one, "one \(f.rawValue).\(Exporter.ending(f))", settings(f))
            if f.hasSound { let m = try await read(r.url); #expect(m.stills.count == 1 && abs(m.seconds - 1.0 / 30) < 1e-4, "\(f): \(m.stills.count) \(m.seconds)") }
        }
        // An empty composition and an empty part say so, and leave nothing behind.
        let before = files
        for (p, s) in [(project([]), settings(.h264)), (one, settings(.h264) { $0.from = 5 }), (one, settings(.wav) { $0.from = 0.01; $0.to = 0.01 })] {
            let e = complaint { try export(p, "none.mp4", s) }
            #expect(e.contains("empty"), "\(e)")
        }
        #expect(files == before)
    }

    // MARK: Files

    @Test func stoppingLeavesNothing() throws {
        let old = folder.appendingPathComponent("a.mp4")
        try Data("old".utf8).write(to: old)
        for f in [ExportSettings.Format.h264, .prores4444, .gif, .png, .wav] {
            // (Twenty seconds of sound are written before anybody can stop them.)
            let p = project([solid("a", "#B48EF7", duration: f == .wav ? 1800 : 20)], sound: true)
            var last = 0.0
            let e = complaint { try export(p, f == .h264 ? "a.mp4" : "b.\(f.rawValue)", settings(f)) { x in #expect(x >= last && x <= 1); last = x; return x < 0.1 } }
            #expect(e.contains("stopped"), "\(f): \(e)")
        }
        #expect(files == ["a.mp4"])
        #expect(try Data(contentsOf: old) == Data("old".utf8))
    }

    @Test func progressReachesTheEnd() throws {
        var all: [Double] = []
        try export(project([solid("a", "#B48EF7", duration: 0.5)], 64, 36), "a.mp4", settings(.h264)) { all.append($0); return true }
        #expect(all.first == 0 && all.last == 1 && all == all.sorted() && all.count > 10)
    }

    @Test func foldersThatCantBeWritten() throws {
        let p = project([solid("a", "#B48EF7", duration: 0.1)], 64, 36), locked = folder.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        let e = complaint { try export(p, "locked/a.mp4", settings(.h264)) }
        #expect(e.contains("/locked") && e.contains("~/Movies"), "\(e)")
        #expect((try FileManager.default.contentsOfDirectory(atPath: locked.path)).isEmpty)
        try Data().write(to: folder.appendingPathComponent("file"))
        #expect(complaint { try export(p, "file/a.mp4", settings(.h264)) }.contains("not a folder"))
        // Folders that are only missing are made.
        #expect(try export(p, "new/deep/a.mp4", settings(.h264)).url.path.hasSuffix("new/deep/a.mp4"))
    }

    @Test func aSourceFileIsNeverOverwritten() throws {
        var p = project([solid("a", "#B48EF7", duration: 0.1)], 64, 36)
        let clip = folder.appendingPathComponent("clip.mp4")
        try Data("precious".utf8).write(to: clip)
        p.media = [MediaItem(id: "m", name: "Clip", kind: .video, path: clip.path, duration: 1, hasAudio: false)]
        #expect(complaint { try export(p, "clip.mp4", settings(.h264)) }.contains("“Clip”"))
        #expect(try Data(contentsOf: clip) == Data("precious".utf8))
        #expect(files == ["clip.mp4"])
    }

    @Test func namesForFiles() throws {
        var p = project([solid("a", "#B48EF7")])
        #expect(Exporter.fileName(p, settings(.h264)) == "Harbor Nights.mp4" && Exporter.fileName(p, settings(.prores422)) == "Harbor Nights.mov")
        #expect(Exporter.fileName(p, settings(.png)) == "Harbor Nights frames")
        p.name = "a/b: c\n"
        #expect(Exporter.fileName(p, settings(.gif)) == "a-b- c.gif")
        p.name = " ..."
        #expect(Exporter.fileName(p, settings(.wav)) == "Untitled.wav")
        let u = folder.appendingPathComponent("x.mp4")
        #expect(Exporter.freeName(u) == u)
        for n in ["x.mp4", "x 2.mp4", "y"] { try Data().write(to: folder.appendingPathComponent(n)) }
        #expect(Exporter.freeName(u).lastPathComponent == "x 3.mp4" && Exporter.freeName(folder.appendingPathComponent("y")).lastPathComponent == "y 2")
        // A folder gets the usual name, a wrong ending is corrected, one that is no ending stays.
        p.name = "Trip"
        #expect(try export(p, ".", settings(.h264)).url.lastPathComponent == "Trip.mp4")
        #expect(try export(p, "cut.mov", settings(.gif)).url.lastPathComponent == "cut.gif")
        #expect(try export(p, "cut v1.2", settings(.wav)).url.lastPathComponent == "cut v1.2.wav")
        // The longest there can be.
        let long = String(repeating: "ü", count: 120)
        #expect(try export(p, long, settings(.wav)).url.lastPathComponent == long + ".wav")
    }

    @Test func namesOfExportsToComeAreTaken() throws {
        let p = project([solid("a", "#B48EF7", duration: 0.5)], 64, 36), trip = folder.appendingPathComponent("Trip.mp4")
        Exporter.promise(trip); Exporter.promise(trip)
        #expect(Exporter.freeName(folder.appendingPathComponent("trip.mp4")).lastPathComponent == "trip 2.mp4")
        Exporter.release(trip)
        #expect(Exporter.freeName(trip).lastPathComponent == "Trip 2.mp4")
        Exporter.release(trip)
        #expect(Exporter.freeName(trip) == trip)
        var meanwhile: Set<String> = []
        try export(p, "Trip.mp4", settings(.h264)) { if $0 > 0, $0 < 1 { meanwhile.insert(Exporter.freeName(trip).lastPathComponent) }; return true }
        #expect(meanwhile == ["Trip 2.mp4"])
    }

    /// What comes to its place while a file is being made, from another program for example, stays. Only what was there before is replaced.
    @Test func whatCameInTheMeantimeStays() throws {
        let p = project([solid("a", "#B48EF7", duration: 0.5)], 64, 36), fm = FileManager.default
        for (name, s, other) in [("Trip.mp4", settings(.h264), "Trip 2.mp4"), ("Trip", settings(.png), "Trip 2")] {
            let u = folder.appendingPathComponent(name), theirs = s.format == .png ? u.appendingPathComponent("theirs") : u
            let r = try export(p, name, s) { if $0 > 0, $0 < 1, !fm.fileExists(atPath: u.path) { try? fm.createDirectory(at: theirs.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data("theirs".utf8).write(to: theirs) }; return true }
            #expect(r.url.lastPathComponent == other && r.notes == ["There already was a “\(name)” when it was done, so this one is “\(other)”."] && r.bytes > 0)
            #expect(try String(contentsOf: theirs, encoding: .utf8) == "theirs")
        }
        #expect(try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("Trip 2").path).allSatisfy { $0.hasPrefix("Trip 2_") })
        #expect(try export(p, "Trip.mp4", settings(.h264)).url.lastPathComponent == "Trip.mp4" && files == ["Trip", "Trip 2", "Trip 2.mp4", "Trip.mp4"])
        #expect(try MediaProbe.inspect(folder.appendingPathComponent("Trip.mp4")).duration > 0.4)
    }

    /// What a program left behind that was killed in the middle goes away. One that is still at work isn't disturbed.
    @Test func leftoversAreClearedAway() throws {
        let gone = Process()
        gone.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try gone.run()
        gone.waitUntilExit()
        for n in ["Old.mp4.\(gone.processIdentifier)-a3f0.unfinished", "Now.mp4.\(getppid())-a3f0.unfinished", "mine.unfinished"] { try FileManager.default.createDirectory(at: folder.appendingPathComponent(n), withIntermediateDirectories: false) }
        #expect(Exporter.freeName(folder.appendingPathComponent("Old.mp4")).lastPathComponent == "Old.mp4" && Exporter.freeName(folder.appendingPathComponent("Now.mp4")).lastPathComponent == "Now 2.mp4")
        try export(project([solid("a", "#B48EF7", duration: 0.1)], 64, 36), "New.mp4", settings(.h264))
        #expect(Set(files) == ["New.mp4", "Now.mp4.\(getppid())-a3f0.unfinished", "mine.unfinished"])
    }

    @Test func endsThatShowNothing() throws {
        var p = project([solid("a", "#B48EF7", duration: 4), solid("gap", "#00000000", start: 4), solid("off", "#B48EF7", start: 5)])
        p.mainComp.clips[2].enabled = false
        p.mainComp.clips.append(Clip(id: "s", kind: .audio, name: "Song", lane: -1, duration: 9))
        func empty(_ more: (inout ExportSettings) -> Void = { _ in }) throws -> Double { try ExportPlan(p, settings(.h264, more)).empty }
        #expect(try empty() == 5 && empty { $0.to = 4 } == 0 && empty { $0.from = 6 } == 3)
        #expect(try ExportPlan(p, settings(.m4a)).empty == 0)
        // It takes next to nothing, so the promised size doesn't count it.
        func bytes(_ end: Double) throws -> Int { try ExportPlan(p, settings(.h264) { $0.to = end; $0.audio = false }).bytes }
        #expect(try bytes(9) == bytes(4))
    }

    /// What a file says it needs of a player is what it needs: some believe it.
    @Test func theLevelFitsTheSize() throws {
        func level(_ w: Int, _ h: Int, _ fps: Double, _ q: ExportSettings.Quality = .high) throws -> String {
            let plan = try ExportPlan(project([solid("a", "#808080")]), settings(.h264) { $0.width = w; $0.height = h; $0.fps = fps; $0.quality = q })
            return ((MovieExport.videoSettings(plan)[AVVideoCompressionPropertiesKey] as? [String: Any])?[AVVideoProfileLevelKey] as? String ?? "").replacingOccurrences(of: "H264_High_", with: "")
        }
        #expect(try [level(1920, 1080, 30), level(1920, 1080, 60), level(1080, 1920, 30, .best), level(1280, 720, 30), level(3840, 2160, 30), level(3840, 2160, 60)] == ["4_0", "4_2", "4_1", "3_1", "5_1", "5_2"])
    }

    @Test func estimates() throws {
        let p = project([solid("a", "#B48EF7", duration: 10)], 1920, 1080, sound: true)
        let h = Exporter.estimate(p, settings(.h264)), small = Exporter.estimate(p, settings(.h264) { $0.quality = .small })
        #expect(abs(Double(h) - 20_320_000) < 1000 && small < h / 3)
        #expect(Exporter.estimate(p, settings(.hevc)) < h && Exporter.estimate(p, settings(.prores422)) > 5 * h)
        #expect(Exporter.estimate(p, settings(.h264) { $0.width = 3840 }) > 2 * h && Exporter.estimate(p, settings(.h264) { $0.to = 5 }) < h * 6 / 10)
        #expect(Exporter.estimate(p, settings(.wav)) == 2_880_000 && Exporter.estimate(project([]), settings(.h264)) == 0)
        // Uncompressed sound is as large as said.
        let r = try export(project([solid("a", "#B48EF7", duration: 1)], sound: true), "a.wav", settings(.wav))
        #expect(abs(r.bytes - 288_000) < 5000)
    }

    /// Players start before the whole file is there, and nothing about the maker or the project is in it: files travel further than people think.
    @Test func theIndexIsInFrontAndNothingElseIsInside() async throws {
        let p = project([solid("a", "#B48EF7", duration: 1)], sound: true)
        for (f, ending) in [(ExportSettings.Format.h264, "mp4"), (.hevc, "mov"), (.m4a, "m4a")] {
            let url = try export(p, "i.\(ending)", settings(f), sound: Tone { sinf(Float($0 * 2764)) / 2 }).url, d = try Data(contentsOf: url)
            let index = try #require(d.range(of: Data("moov".utf8))), media = try #require(d.range(of: Data("mdat".utf8)))
            #expect(index.lowerBound < media.lowerBound && index.lowerBound < 100)
            let m = try await read(url)
            // (Sound files also say how much silence their coder added.)
            #expect(m.title.allSatisfy { $0.hasPrefix(" 00000000 ") }, "\(m.title)")
            #expect(d.range(of: Data("Harbor".utf8)) == nil && d.range(of: Data(NSUserName().utf8)) == nil && d.range(of: Data("/Users/".utf8)) == nil)
            #expect(m.stills.count == (f == .m4a ? 0 : 30) && m.sound.count > 47_000)
            #expect(abs((m.sound.map(abs).max() ?? 0) - 0.5) < 0.02)
        }
        // Files it doesn't know are left as they are.
        let odd = folder.appendingPathComponent("odd")
        for bytes in [Data(), Data("moov".utf8), Data((0..<200).map { UInt8($0) }), Data([0, 0, 0, 8] + Array("ftyp".utf8) + [0, 0, 0, 9] + Array("moov".utf8) + [1])] {
            try bytes.write(to: odd)
            try FastStart.run(odd) {}
            let after = try Data(contentsOf: odd)
            #expect(after == bytes || after.count == bytes.count)
        }
    }

    /// A player reads picture and sound of the same moment at once: they have to be close together in the file.
    @Test func pictureAndSoundLieSideBySide() async throws {
        let p = project([solid("a", "#B48EF7", duration: 12)], sound: true)
        for (f, ending) in [(ExportSettings.Format.h264, "mp4"), (.hevc, "mp4")] {
            let url = try export(p, "s-\(f).\(ending)", settings(f)).url
            var places: [(offset: Int64, time: Double, picture: Bool)] = []
            for t in try await AVURLAsset(url: url).load(.tracks) {
                let c = try #require(t.makeSampleCursorAtFirstSampleInDecodeOrder())
                repeat {
                    places.append((c.currentChunkStorageRange.offset, c.presentationTimeStamp.seconds, t.mediaType == .video))
                } while c.stepInDecodeOrder(byCount: 1) == 1
            }
            var picture = 0.0, sound = 0.0, apart = 0.0
            for s in places.sorted(by: { ($0.offset, $0.time) < ($1.offset, $1.time) }) {
                if s.picture { picture = max(picture, s.time) } else { sound = max(sound, s.time) }
                apart = max(apart, abs(picture - sound))
            }
            #expect(places.count > 900 && apart < 2, "\(f): \(apart) s")
        }
    }

    /// The GPU loses frames now and then, usually because of another program. They are drawn again, and the file is as if nothing had been.
    @Test func lostFramesAreDrawnAgain() async throws {
        final class Shaky: FrameMaker {
            var loses: [Int] = [], drawn = 0
            override func draw(_ n: Int, _ use: (MTLTexture, MTLCommandBuffer) throws -> Void, done: @escaping @Sendable (LostFrame?) -> Void) throws {
                drawn += 1
                let i = loses.firstIndex(of: n), error = i.map { _ in LostFrame(NSError(domain: MTLCommandBufferErrorDomain, code: 3), "frame \(n + 1)") }
                if let i { loses.remove(at: i) }
                try super.draw(n, use) { done(error ?? $0) }
            }
        }
        let move = Prop(.point(Vec2(-40, 0)), keys: [Keyframe(0, .point(Vec2(-40, 0))), Keyframe(1, .point(Vec2(40, 0)))])
        let p = project([solid("a", "#204080", duration: 1), solid("b", "#B48EF7", lane: 1, duration: 1, ["scale": 25, "position": move])], 128, 72, sound: true)
        func run(_ name: String, _ loses: [Int]) throws -> (URL, Int) {
            let url = folder.appendingPathComponent(name), f = Shaky(p, try ExportPlan(p, settings(.prores422)), RenderEngine(media: NoMedia(), sound: Tone(), subjects: nil))
            f.loses = loses
            try MovieExport.run(f, to: url, .mov, sound: Tone(), { _ in })
            return (url, f.drawn)
        }
        let whole = try await read(try run("whole.mov", []).0)
        // One, two close together, the first and the last, and one that is lost four times.
        for (i, l) in [[12], [5, 7], [0, 29], [20, 20, 20, 20]].enumerated() {
            let (url, drawn) = try run("lost\(i).mov", l), m = try await read(url)
            #expect(drawn > 30 && m.times == whole.times && m.stills.count == 30 && m.sound.count == whole.sound.count, "\(l)")
            #expect(zip(m.stills, whole.stills).allSatisfy { $0.at(64, 36) == $1.at(64, 36) && $0.at(30, 36) == $1.at(30, 36) && $0.at(98, 36) == $1.at(98, 36) }, "\(l)")
        }
        #expect(complaint { _ = try run("never.mov", [9, 9, 9, 9, 9]) }.contains("frame 10"))
    }

    /// The Mac's encoder breaks off now and then. It gets a second try, and then the file is made without the video hardware.
    @Test func brokenEncoders() async throws {
        func tries(_ fails: Int, _ why: Error? = nil) -> (ways: [Bool], broken: Int, error: Error?) {
            var ways: [Bool] = [], broken = 0
            do { try EncoderTrouble.again(&broken, {}) { ways.append($0); if ways.count <= fails { throw EncoderTrouble(why) } } } catch { return (ways, broken, error) }
            return (ways, broken, nil)
        }
        #expect(tries(0).ways == [false] && tries(1).ways == [false, false] && tries(2).ways == [false, false, true])
        let never = tries(9)
        #expect(never.ways.count == 3 && (never.error as? CommandError)?.message == "The encoder gave up.")
        // What somebody has to do something about is said at once.
        #expect(tries(9, NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))).ways == [false])
        #expect(tries(9, NSError(domain: AVFoundationErrorDomain, code: -11800, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -12785)])).ways.count == 3)

        let move = Prop(.point(Vec2(-40, 0)), keys: [Keyframe(0, .point(Vec2(-40, 0))), Keyframe(1, .point(Vec2(40, 0)))])
        let p = project([solid("a", "#204080", duration: 1), solid("b", "#B48EF7", lane: 1, duration: 1, ["scale": 25, "position": move])], 256, 144, sound: true)
        for (i, s) in [settings(.h264), settings(.hevc), settings(.hevc) { $0.quality = .best }, settings(.prores422), settings(.prores4444)].enumerated() {
            func run(_ safe: Bool, deaf: Bool = false) async throws -> Movie {
                let url = folder.appendingPathComponent("broken\(i)\(safe)\(deaf).mov")
                try MovieExport.run(FrameMaker(p, try ExportPlan(p, s), RenderEngine(media: NoMedia(), sound: Tone(), subjects: nil)), to: url, .mov, sound: Tone(), safe: safe, deaf: deaf, { _ in })
                return try await read(url)
            }
            // Without the hardware, and without macOS ever saying that it takes more: the same film.
            let usual = try await run(false), safe = try await run(true), others = i == 0 ? [safe, try await run(false, deaf: true)] : [safe]
            for m in others {
                #expect(m.times == usual.times && m.stills.count == 30 && m.sound.count == usual.sound.count, "\(s.format)")
                for (a, b) in zip(m.stills, usual.stills) { for x in [20, 128, 236] { #expect(a.off(x, 72, b.at(x, 72)) < 7, "\(s.format) \(x): \(a.at(x, 72)) \(b.at(x, 72))") } }
            }
        }
    }

    /// An encoder that hung can come to after all, when the next try is at work already. What it had begun it removes, and nothing else.
    @Test func everyTryHasAFileOfItsOwn() throws {
        var target = try ExportTarget(folder.appendingPathComponent("Trip.mov"), name: "Trip", .h264, bytes: 0)
        target.begin()
        let hung = try AVAssetWriter(outputURL: target.temp, fileType: .mov)
        hung.add(AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 36]))
        #expect(hung.startWriting())
        hung.startSession(atSourceTime: .zero)
        target.begin()
        #expect(!FileManager.default.fileExists(atPath: hung.outputURL.path))
        try Data("the film".utf8).write(to: target.temp)
        hung.cancelWriting()
        try target.finish()
        #expect(try String(contentsOf: target.final, encoding: .utf8) == "the film" && files == ["Trip.mov"])
    }

    /// Whoever exports all day, like an agent, doesn't fill the memory with what the exports were drawn with.
    @Test func enginesAreLetGo() async throws {
        let p = project([solid("a", "#204080", duration: 1), solid("b", "#B48EF7", lane: 1, duration: 1, ["scale": 25])], 128, 72, sound: true)
        weak var drew: RenderEngine?
        try autoreleasepool {
            let e = RenderEngine(media: NoMedia(), sound: Tone(), subjects: nil), url = folder.appendingPathComponent("let go.mov")
            drew = e
            _ = try e.image(p, at: 0.5)
            try MovieExport.run(FrameMaker(p, try ExportPlan(p, settings(.h264)), e), to: url, .mov, sound: Tone(), { _ in })
        }
        for _ in 0..<100 where drew != nil { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(drew == nil)
    }

    // MARK: Other formats

    @Test func gifs() throws {
        // A square that moves over a plain ground, 2 seconds at 30 frames.
        let move = Prop(.point(Vec2(-40, 0)), keys: [Keyframe(0, .point(Vec2(-40, 0))), Keyframe(2, .point(Vec2(40, 0)))])
        let p = project([solid("a", "#204080", duration: 2), solid("b", "#B48EF7", lane: 1, duration: 2, ["scale": 25, "position": move])], 200, 100)
        let r = try export(p, "a.gif", settings(.gif)), s = try #require(CGImageSourceCreateWithURL(r.url as CFURL, nil))
        #expect(CGImageSourceGetCount(s) == 30 && r.seconds == 2)
        let all = try #require((CGImageSourceCopyProperties(s, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        #expect(all[kCGImagePropertyGIFLoopCount] as? Int == 0)
        var length = 0.0
        for i in 0..<30 {
            let g = (CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            length += g?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0
            let k = Still(try #require(CGImageSourceCreateImageAtIndex(s, i, nil))), x = 100 - 40 + 80 * i / 30
            #expect(k.w == 200 && k.h == 100)
            #expect(k.off(x, 50, ExportTests.rgb("#B48EF7") + [255]) <= 2 && k.off(5, 5, ExportTests.rgb("#204080") + [255]) <= 2 && k.off(x + 32, 50, ExportTests.rgb("#204080") + [255]) <= 2, "\(i): \(k.at(x, 50)) \(k.at(5, 5))")
        }
        #expect(abs(length - 2) < 0.005)
        // See-through: nothing of an earlier frame stays behind.
        let t = try #require(CGImageSourceCreateWithURL(try export(project([p.comps[0].clips[1]], 200, 100), "t.gif", settings(.gif) { $0.transparent = true }).url as CFURL, nil))
        for i in [0, 15, 29] {
            let k = Still(try #require(CGImageSourceCreateImageAtIndex(t, i, nil))), x = 100 - 40 + 80 * i / 30
            #expect(k.at(5, 5)[3] == 0 && k.at(x - 32, 50)[3] == 0 && k.off(x, 50, ExportTests.rgb("#B48EF7") + [255]) <= 2, "\(i): \(k.at(x - 32, 50)) \(k.at(x, 50))")
        }
        // Wide ones shrink by themselves, and 60 frames become 20.
        let big = try ExportPlan(project([solid("a", "#204080")], 1920, 1080, fps: 60), settings(.gif))
        #expect(big.width == 640 && big.height == 360 && big.rate.value == 20)
    }

    @Test func gifsOfManyColors() throws {
        // Soft transitions between three colors: thousands of them, which it keeps on average, everywhere.
        var soft = Clip(id: "x", kind: .adjustment, name: "x", lane: 3, duration: 0.2)
        soft.effects = [Effect(id: "e", type: "gaussianBlur", params: ["radius": 60])]
        let p = project([solid("a", "#FF8040", duration: 0.2), solid("b", "#2040C0", lane: 1, duration: 0.2, ["cropLeft": 40]), solid("c", "#40E090", lane: 2, duration: 0.2, ["cropLeft": 70, "cropTop": 30]), soft], 256, 128)
        let want = try RenderEngine().image(p, at: 0).image
        let s = try #require(CGImageSourceCreateWithURL(try export(p, "g.gif", settings(.gif)).url as CFURL, nil))
        let a = Still(want), b = Still(try #require(CGImageSourceCreateImageAtIndex(s, 0, nil)))
        for by in 0..<8 { for bx in 0..<16 {
            var sum = [0, 0, 0]
            for y in 0..<16 { for x in 0..<16 { let u = a.at(bx * 16 + x, by * 16 + y), v = b.at(bx * 16 + x, by * 16 + y); for c in 0..<3 { sum[c] += v[c] - u[c] } } }
            #expect(sum.allSatisfy { abs($0) < 256 * 5 }, "\(bx) \(by): \(sum.map { $0 / 256 })")
        } }
    }

    @Test func pictureSequences() throws {
        let p = project([solid("a", "#B48EF7", duration: 0.4, ["cropRight": 50, "opacity": 50])], 100, 60)
        let r = try export(p, "Shots", settings(.png) { $0.transparent = true })
        let names = try FileManager.default.contentsOfDirectory(atPath: r.url.path).sorted()
        #expect(names == (1...12).map { String(format: "Shots_%04d.png", $0) } && r.bytes > 0)
        let k = Still(try #require(CGImageSourceCreateWithURL(r.url.appendingPathComponent(names[3]) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }))
        #expect(k.w == 100 && k.h == 60 && k.off(20, 30, ExportTests.rgb("#B48EF7") + [128]) <= 2 && k.at(80, 30)[3] == 0, "\(k.at(20, 30))")
        // Again: the old frames go, also when there were more. A folder with anything else in it is left alone.
        try export(p, "Shots", settings(.png) { $0.to = 0.1 })
        #expect(try FileManager.default.contentsOfDirectory(atPath: r.url.path).count == 3)
        try Data().write(to: r.url.appendingPathComponent("notes.txt"))
        let other = try export(p, "Shots", settings(.png))
        #expect(other.url.path.hasSuffix("Shots/Harbor Nights frames") && FileManager.default.fileExists(atPath: r.url.appendingPathComponent("notes.txt").path))
        #expect(Set(files) == ["Shots"])
    }

    @Test func soundAlone() async throws {
        let p = project([solid("a", "#B48EF7", duration: 1.5)], sound: true), wave = Tone { sinf(Float($0 * 2 * .pi * 440)) * 0.5 }
        let w = try await read(try export(p, "a.wav", settings(.wav) { $0.from = 0.25 }, sound: wave).url)
        #expect(w.sound.count == 60_000 && w.times.isEmpty)
        for i in stride(from: 0, to: 60_000, by: 997) { #expect(abs(w.sound[i] - sinf(Float((0.25 + Double(i) / 48000) * 2 * .pi * 440)) * 0.5) < 1e-4 && w.sound[i] == w.right[i]) }
        let m = try await read(try export(p, "a.m4a", settings(.m4a), sound: wave).url)
        #expect(abs(m.seconds - 1.5) < 1e-3)
        // The coder's delay is taken off: the wave is where it was.
        var error = 0.0
        for i in 4800..<67_200 { error += pow(Double(m.sound[i] - sinf(Float(Double(i) / 48000 * 2 * .pi * 440)) * 0.5), 2) }
        #expect(sqrt(error / 62_400) < 0.02, "\(sqrt(error / 62_400))")
        // Broken sound becomes silence or full level, never a broken file.
        let bad = try await read(try export(p, "b.wav", settings(.wav), sound: Tone { $0 < 0.5 ? .nan : ($0 < 1 ? 7 : .infinity) }).url)
        #expect(bad.sound[100] == 0 && bad.sound[30_000] > 0.99 && bad.sound[60_000] == 0)
        // Nothing to hear: no track, unless it is all there is.
        let none = try await read(try export(project([solid("a", "#B48EF7", duration: 0.1)]), "n.mp4", settings(.h264)).url)
        #expect(none.sound.isEmpty && none.soundSeconds == 0)
    }

    // MARK: Sheets

    @Test func contactSheets() throws {
        let p = project([solid("Red", "#FF0000", duration: 1), solid("Blue", "#0000FF", start: 1, duration: 1)]), e = RenderEngine()
        let s = Still(try Exporter.contactSheet(p, times: [0, 0.5, 1, 5], columns: 2, width: 660, engine: e))
        #expect(s.w == 660 && s.h > 370 && s.h < 480)
        #expect(s.off(1, 1, [0x17, 0x19, 0x1C, 255]) <= 1)
        #expect(s.off(160, 90, [255, 0, 0, 255]) <= 2 && s.off(500, 90, [255, 0, 0, 255]) <= 2 && s.off(160, s.h / 2 + 90, [0, 0, 255, 255]) <= 2 && s.off(500, s.h / 2 + 90, [0, 0, 255, 255]) <= 2)
        // There is light text on the dark ground.
        #expect((0..<s.w).contains { x in (180..<s.h / 2).contains { s.at(x, $0)[0] > 180 && s.at(x, $0)[1] > 180 } })
        #expect(throws: CommandError.self) { try Exporter.contactSheet(p, times: [], columns: 2, width: 600, engine: e) }
    }

    // MARK: Captions

    @Test func captionsAsPeopleWriteThem() throws {
        // Windows line ends, a byte order mark, missing numbers and hours, points and commas, markup, an empty line inside, wrong order.
        let odd = "\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,500\r\n<i>Hello</i> {\\an8}there\r\n\r\n\r\n00:03.5 --> 00:04.000 align:start\r\nNo number &amp; no hours\r\n\r\nstill the same\r\n\r\n7\r\n00:00:00,2 --> 00:00:00,9\r\n- First\r\n- <font color=\"#ff0\">second</font>\r\n\r\n8\r\n00:00:09,000 --> 00:00:08,000\r\nBackwards 1 < 2"
        let c = try Captions(odd).cues
        #expect(c.map(\.text) == ["- First\n- second", "Hello there", "No number & no hours\nstill the same", "Backwards 1 < 2"], "\(c.map(\.text))")
        #expect(c.map(\.start) == [0.2, 1, 3.5, 9] && c[1].end == 2.5 && c[3].end > 9.5)

        let vtt = "WEBVTT - Title\nKind: captions\n\nNOTE\nnot --shown\n\nSTYLE\n::cue { color: red }\n\nintro\n00:01.000 --> 00:03.000 position:10%\n<v Ann>Good <00:01.500><c.loud>evening</c> <00:02.250>all</v>\n\n1:00:00.000 --> 1:00:01.000\n12\n"
        let v = try Captions(vtt).cues
        #expect(v.map(\.text) == ["Good evening all", "12"] && v[1].start == 3600)
        #expect(v[0].words.map(\.text) == ["Good", "evening", "all"] && v[0].words.map(\.start) == [1, 1.5, 2.25] && v[0].words.map(\.end) == [1.5, 2.25, 3], "\(v[0].words)")

        for t in ["", "Just a letter.\nNothing else.", "WEBVTT\n\nNOTE nothing"] { #expect(throws: CommandError.self) { try Captions(t) } }
        // Beside a drone's videos lie its notes, one for every frame.
        for t in ["FrameCnt: 1, DiffTime: 33ms\n2024-06-12 14:41:51.000\n[iso: 100] [shutter: 1/2000.0] [rel_alt: 1.000 abs_alt: 50.000]", "HOME(149.02,-20.25) 2017.08.05 14:11:51\nGPS(149.0251,-20.2533,16) BAROMETER:1.9"] {
            #expect(throws: CommandError.self) { try Captions("1\n00:00:00,000 --> 00:00:00,033\n<font size=\"28\">\(t)</font>\n") }
        }
        // Old encodings.
        #expect(try Captions(Captions.text(Data("1\n00:00:01,000 --> 00:00:02,000\nCaf\u{E9}\n".unicodeScalars.map { UInt8($0.value) }))).cues[0].text == "Café")
        #expect(Captions.text(Data([0xFF, 0xFE, 0x41, 0, 0xE9, 0])) == "Aé")
    }

    @Test func captionsSurviveTheRoundTrip() throws {
        let words = [("One", 1.0, 1.2), ("two,", 1.25, 1.5), ("three.", 1.5, 2)].map { Captions.Word(start: $1, end: $2, text: $0) }
        let c = Captions([Captions.Cue(start: 1, end: 2, text: "One two,\nthree.", words: words), Captions.Cue(start: 3723.0004, end: 3724.9996, text: "a < b & c --> d\n\nend")])
        #expect(c.srt.hasPrefix("1\n00:00:01,000 --> 00:00:02,000\nOne two,\nthree.\n\n2\n01:02:03,000 --> 01:02:05,000\n"), "\(c.srt)")
        for (name, words) in [("a.srt", false), ("a.vtt", true)] {
            let u = folder.appendingPathComponent(name)
            try c.write(to: u)
            let r = try Captions(contentsOf: u).cues
            #expect(r.map(\.text) == ["One two,\nthree.", "a < b & c → d\nend"] && r[1].start == 3723 && r[0].words.count == (words ? 3 : 0), "\(r)")
            if words { #expect(r[0].words.map(\.start) == [1, 1.25, 1.5]) }
        }
        #expect(throws: CommandError.self) { try c.write(to: self.folder.appendingPathComponent("a.txt")) }
        #expect(throws: CommandError.self) { try Captions(contentsOf: self.folder.appendingPathComponent("none.srt")) }
    }

    @Test func wordsBecomeReadableCaptions() {
        var t = 0.0
        let words = "We walked along the harbor until the lights came on. Nobody said a word for quite a long while, and then somebody laughed.".split(separator: " ").map { w -> Captions.Word in
            let d = Double(w.count) * 0.06
            defer { t += d + (w.hasSuffix(".") ? 0.9 : 0.05) }
            return Captions.Word(start: t, end: t + d, text: String(w))
        }
        let c = Captions(words: words).cues
        #expect(c.count >= 2 && c[0].text.replacingOccurrences(of: "\n", with: " ") == "We walked along the harbor until the lights came on.")
        #expect(c.allSatisfy { $0.text.components(separatedBy: "\n").count <= 2 && $0.text.components(separatedBy: "\n").allSatisfy { $0.count <= 42 } && $0.end > $0.start })
        #expect(zip(c, c.dropFirst()).allSatisfy { $0.end <= $1.start } && c.flatMap(\.words).count == words.count)
    }
}

private func * (a: [Int], n: Int) -> [Int] { (0..<n).flatMap { _ in a } }
