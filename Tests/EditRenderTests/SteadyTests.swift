import AVFoundation
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Metal
import Testing
import VideoToolbox

/// Shaky footage gets calm. The films are made here, so how the camera really moved is known to the last bit.
@Suite(.serialized) final class SteadyTests {
    private let folder: URL
    init() throws {
        EffectLibrary.install()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("chimeraedit-steady-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: Films

    private static let width = 640, height = 360, fps = 25

    /// Where the scene lies in a frame: moved by parts of the width, turned clockwise, enlarged.
    private struct Lie {
        var x = 0.0, y = 0.0, turn = 0.0, size = 1.0
        /// Where a point of the scene is in the picture. Both count from the middle, in parts of the width.
        func callAsFunction(_ p: SIMD2<Double>) -> SIMD2<Double> {
            let c = cos(turn) * size, s = sin(turn) * size
            return SIMD2(c * p.x - s * p.y + x, s * p.x + c * p.y + y)
        }
    }

    /// Hands that tremble: several waves at once, the slowest of them twice a second. Up to one percent of the width, and half a degree.
    private static func trembling(_ i: Int) -> Lie {
        let t = Double(i) / Double(fps) * 2 * .pi
        let x = 0.005 * sin(2.1 * t) + 0.003 * sin(3.7 * t + 1) + 0.0015 * sin(6.3 * t), y = 0.004 * sin(2.6 * t + 2) + 0.003 * sin(4.4 * t)
        return Lie(x: x, y: y, turn: 0.006 * sin(2.3 * t + 0.5) + 0.002 * sin(5.1 * t), size: 1 + 0.003 * sin(2.9 * t))
    }

    /// A scene full of edges, larger than the picture, filmed from where `lie` says. `over` is drawn on top and stays where it is.
    private func film(_ frames: Int, scene n: (Int) -> UInt64 = { _ in 7 }, name: String = "film", at time: (Int) -> Double = { Double($0) / Double(fps) }, over: ((Int, CGContext) -> Void)? = nil, _ lie: (Int) -> Lie) throws -> MediaItem {
        let u = folder.appendingPathComponent("\(name).mov"), w = try AVAssetWriter(url: u, fileType: .mov), (wide, high, fps) = (Self.width, Self.height, Self.fps)
        // (Without the video hardware, which all programs share.)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: wide, AVVideoHeightKey: high, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
                                                                      AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false]])
        let to = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: wide, kCVPixelBufferHeightKey as String: high])
        w.add(v)
        #expect(w.startWriting())
        w.startSession(atSourceTime: .zero)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB)), info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        var scenes: [UInt64: CGImage] = [:]
        for i in 0..<frames {
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(to.pixelBufferPool), &made)
            let b = try #require(made), s = try scenes[n(i)] ?? Self.scene(n(i), space, info)
            scenes[n(i)] = s
            CVPixelBufferLockBaseAddress(b, [])
            let c = try #require(CGContext(data: CVPixelBufferGetBaseAddress(b), width: wide, height: high, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: space, bitmapInfo: info)), l = lie(i), k = Double(wide)
            c.interpolationQuality = .high
            c.saveGState()
            // (Here y goes up.)
            c.translateBy(x: k / 2 + l.x * k, y: Double(high) / 2 - l.y * k); c.rotate(by: -l.turn); c.scaleBy(x: l.size, y: l.size)
            c.draw(s, in: CGRect(x: -Double(s.width) / 4, y: -Double(s.height) / 4, width: Double(s.width) / 2, height: Double(s.height) / 2))
            c.restoreGState()
            over?(i, c)
            CVPixelBufferUnlockBaseAddress(b, [])
            while !v.isReadyForMoreMediaData, w.status == .writing { usleep(500) }
            #expect(to.append(b, withPresentationTime: CMTime(seconds: time(i), preferredTimescale: 600 * 25)))
        }
        v.markAsFinished()
        w.endSession(atSourceTime: CMTime(seconds: time(frames), preferredTimescale: 600 * 25))
        let done = DispatchSemaphore(value: 0)
        w.finishWriting { done.signal() }
        done.wait()
        #expect(w.status == .completed, "\(String(describing: w.error))")
        return MediaItem(id: "m", name: name, kind: .video, path: u.path, duration: time(frames), width: wide, height: high, fps: Double(fps))
    }

    /// Twice as large as it is shown.
    private static func scene(_ n: UInt64, _ space: CGColorSpace, _ info: UInt32) throws -> CGImage {
        let w = 2200, h = 1400, c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info))
        var d = AnalysisTests.Dice(n)
        c.setFillColor(CGColor(srgbRed: 0.45, green: 0.5, blue: 0.55, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for i in 0..<700 {
            c.setFillColor(CGColor(srgbRed: d.between(0.1, 0.9), green: d.between(0.1, 0.9), blue: d.between(0.1, 0.9), alpha: 1))
            let r = CGRect(x: d.between(-50, Double(w)), y: d.between(-50, Double(h)), width: d.between(20, 120), height: d.between(20, 120))
            if i % 2 == 0 { c.fill(r) } else { c.fillEllipse(in: r) }
        }
        return try #require(c.makeImage())
    }

    private func project(_ m: MediaItem, _ settings: [String: Prop] = [:], length: Double? = nil, _ change: (inout Clip) -> Void = { _ in }) -> Project {
        var p = Project(id: "steady-\(UUID().uuidString)", name: "T", width: Self.width, height: Self.height, fps: Double(Self.fps)), k = Clip(id: "k", kind: .video, duration: length ?? m.duration)
        p.media = [m]
        k.media = "m"
        k.effects = [Effect(id: "e", type: "steady", params: settings)]
        change(&k)
        p.edit("main") { $0.clips = [k] }
        return p
    }

    private func engine(_ patience: Double = 60) -> RenderEngine { let e = RenderEngine(media: MediaPool()); e.patience = patience; return e }

    /// Where the frames of a clip are put. Waits for it.
    private func path(_ p: Project, _ clip: ID = "k", by finder: Steadying = .shared) throws -> SteadyPath {
        let k = try #require(p.mainComp.clip(clip)), wish = try #require(Steadying.wishes(p.mainComp, Evaluator(project: p, comp: p.mainComp))[clip])
        guard case .footage(let f)? = OpenFiles.shared.open(try #require(p.item(k.media)), project: p.id) else { throw CommandError("The film can't be opened.") }
        guard case .path(let way, let first) = finder.answer(wish, f, patience: 60) else { throw CommandError("How the camera moved wasn't found.") }
        #expect(first == 0)
        return way
    }

    /// Where a point of the scene is in every picture that is shown.
    private func ways(_ lies: [Lie], _ places: [SteadyPlace]?, _ p: SIMD2<Double>) -> [SIMD2<Double>] {
        lies.enumerated().map { i, l in places.map { s in Lie(x: s[i].x, y: s[i].y, turn: s[i].turn, size: s[i].size)(l(p)) } ?? l(p) }
    }
    /// How much it trembles: how far each place is from the middle of those around it, in points of a picture 1920 wide.
    private func tremble(_ w: [SIMD2<Double>]) -> Double {
        let r = 5, off = (r..<w.count - r).map { i -> Double in
            let mean = w[(i - r)...(i + r)].reduce(SIMD2<Double>(0, 0), +) / Double(2 * r + 1), d = w[i] - mean
            return d.x * d.x + d.y * d.y
        }
        return (off.reduce(0, +) / Double(off.count)).squareRoot() * 1920
    }
    private let spots = [SIMD2(0.0, 0.0), SIMD2(-0.4, -0.2), SIMD2(0.4, 0.2)]

    // MARK: Whether it works

    /// Of the shaking next to nothing is left, a pan stays the pan it was, and no edge of the footage comes into the picture.
    @Test func shakingGoesAndPansStay() throws {
        let n = 90, lies = (0..<n).map { i in var l = Self.trembling(i); l.x -= 0.09 * Double(i) / Double(Self.fps); return l }
        let way = try path(project(film(n) { lies[$0] }))
        for s in spots {
            let before = tremble(ways(lies, nil, s)), after = tremble(ways(lies, way.places, s))
            #expect(before > 6 && after < before / 12, "\(s): \(before) points before, \(after) after")
        }
        // (It is as large as the picture: a zoom doesn't make it faster.)
        let middle = ways(lies, way.places, SIMD2(0.16, 0)), speed = (middle[n - 16].x - middle[15].x) / Double(n - 31) * Double(Self.fps) / way.zoom
        #expect(abs(speed + 0.09) < 0.006, "the pan has \(speed)")
        #expect(way.zoom > 1.01 && way.zoom < 1.08, "\(way.zoom)")
        for (i, s) in way.places.enumerated() {
            let (m, b) = Moved(place: s, height: 0.5625).back
            for c in [SIMD2(0.0, 0.0), SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1)] {
                let u = m.x * c.x + m.y * c.y + b.x, v = m.z * c.x + m.w * c.y + b.y
                #expect(min(u, v) > -1e-6 && max(u, v) < 1 + 1e-6, "an edge shows in frame \(i): \(u), \(v)")
            }
        }
    }

    /// Phones take pictures at uneven times and leave some out, and a film can begin a little later than its file. Every frame still gets its own movement.
    @Test func unevenFramesKeepTheirPlaces() throws {
        var dice = AnalysisTests.Dice(5), times = [0.05]
        for i in 0..<60 { times.append(times[i] + (i % 9 == 4 ? 0.08 : 0.04) + dice.between(-0.007, 0.007)) }
        let lies = (0..<60).map(Self.trembling), way = try path(project(film(60, at: { times[$0] }) { lies[$0] }))
        for s in spots {
            let before = tremble(ways(lies, nil, s)), calm = ways(lies, way.places, s), after = tremble(calm), first = (calm[1] - calm[0]) * 1920
            #expect(way.places.count == 60 && before > 6 && after < before / 12, "\(s): \(before) points before, \(after) after")
            #expect(max(abs(first.x), abs(first.y)) < 1, "\(s): the first frame jumps by \(first)")
        }
    }

    /// The pictures themselves: on a tripod they lie on each other to a third of a point, also where they were turned, and whoever walks through
    /// doesn't pull them along.
    @Test func onATripodThePicturesStandStill() throws {
        // Somebody walks through, a third of the picture wide.
        let m = try film(60, over: { i, c in c.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1)); c.fill(CGRect(x: -200 + i * 14, y: 0, width: 200, height: 300)) }) { Self.trembling($0) }
        // Slowed down, with new pictures between the frames, they do so too.
        func slow(_ k: inout Clip) { k.speed = 0.4; k.duration = 6; k.slowMotion = .opticalFlow }
        let e = engine(), still = project(m, ["smoothness": 100]), plain = project(m) { $0.effects = [] }, slowStill = project(m, ["smoothness": 100]) { slow(&$0) }, slowPlain = project(m) { slow(&$0); $0.effects = [] }
        func apart(_ p: Project, _ a: Int, _ b: Int) throws -> Double {
            let x = Shot(try e.render(p, at: Double(a) / Double(Self.fps)).texture), y = Shot(try e.render(p, at: Double(b) / Double(Self.fps)).texture)
            // Fields of 8 × 8 points above the head of whoever walks there: how fine edges fall on the points doesn't count.
            var sum = 0, n = 0
            for r in 0..<6 { for c in 1..<79 { for color in 0..<3 {
                var d = 0
                for i in 0..<64 { d += x.at(c * 8 + i % 8, r * 8 + i / 8)[color] - y.at(c * 8 + i % 8, r * 8 + i / 8)[color] }
                sum += abs(d); n += 64
            } } }
            return Double(sum) / Double(n)
        }
        for (plain, still, a, b) in [(plain, still, 20, 24), (plain, still, 15, 40), (slowPlain, slowStill, 51, 63)] {
            let before = try apart(plain, a, b), after = try apart(still, a, b)
            #expect(before > 3 && after < before / 4, "frames \(a) and \(b) differ by \(before) before and \(after) after")
        }
    }

    /// Where the footage is cut the calm way begins anew, and a flash of light is no cut.
    @Test func cutsBeginAnew() throws {
        let m = try film(80, scene: { $0 < 40 ? 7 : 8 }, over: { i, c in if i == 60 || i == 61 { c.setFillColor(CGColor(gray: 1, alpha: 0.7)); c.fill(CGRect(x: 0, y: 0, width: 640, height: 360)) } }) { Self.trembling($0) }
        let way = try path(project(m)), lies = (0..<80).map(Self.trembling)
        for part in [0..<40, 40..<80] {
            let w = ways(Array(lies[part]), Array(way.places[part]), spots[1])
            #expect(tremble(w) < 1, "\(part): \(tremble(w)) points")
        }
        // As cuts: one frame of which nothing is known. Several in a row are a flash or darkness.
        func shots(_ unknown: [Int]) -> [Range<Int>] { SteadyPath.shots((0..<20).map { CameraMove(trust: unknown.contains($0) ? 0.01 : 0.9) }) }
        #expect(shots([]) == [0..<20] && shots([0]) == [0..<20] && shots([8]) == [0..<8, 8..<20] && shots([8, 9]) == [0..<20] && shots([19]) == [0..<19, 19..<20])
    }

    /// Darkness goes on like what is before and after it. A long one doesn't take long: whoever draws waits for the way.
    @Test func darknessTakesNoTime() {
        let pan = CameraMove(x: -0.004, trust: 0.9), n = 20_000, began = Date()
        func way(_ dark: Range<Int>, _ n: Int) -> SteadyPath { SteadyPath((0..<n).map { dark.contains($0) ? CameraMove(trust: 0) : pan }, times: (0..<n).map { Double($0) / 25 }, used: 0..<n, smoothness: 0.5, zoom: nil, height: 0.5625) }
        #expect(way(30..<70, 100).zoom == 1)
        #expect(way(100..<n - 100, n).places.count == n && Date().timeIntervalSince(began) < 5)
    }

    // MARK: How it behaves

    /// The preview shows the picture as it is until the movement is found, says so, and is told when to look again. From then on it shows what exports
    /// show, in any order.
    @Test func previewAndExportShowTheSame() throws {
        let m = try film(60) { Self.trembling($0) }, p = project(m), viewer = engine(), other = engine()
        let news = DispatchSemaphore(value: 0), ear = NotificationCenter.default.addObserver(forName: ChimeraFX.ready, object: nil, queue: nil) { _ in news.signal() }
        defer { NotificationCenter.default.removeObserver(ear) }
        let soon = try viewer.render(p, at: 1, hurry: true), plain = Shot(soon.texture)
        #expect(soon.unfinished && soon.notes["e"]?.contains("Still finding out") == true && soon.problems.isEmpty, "\(soon.notes)")
        var now = soon
        for _ in 0..<40 where now.unfinished { _ = news.wait(timeout: .now() + 1); now = try viewer.render(p, at: 1, hurry: true) }
        #expect(!now.unfinished && now.notes.isEmpty)
        #expect(Shot(now.texture).data != plain.data)
        for i in [25, 40, 39, 10] {
            let t = Double(i) / Double(Self.fps), a = Shot(try viewer.render(p, at: t, hurry: true).texture), b = Shot(try other.render(p, at: t).texture)
            #expect(a.data == b.data, "frame \(i)")
        }
        // Coarser while it plays, but at the same place.
        let a = Shot(try viewer.render(p, at: 1, scale: 0.5, draft: true, hurry: true).texture), b = Shot(try other.render(p, at: 1, scale: 0.5).texture)
        let off = zip(a.data, b.data).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / a.data.count
        #expect(off < 2, "\(off)")
    }

    /// Turned off, and with nothing of it mixed in, nothing changes. A film that is steady already stays as sharp as it is.
    @Test func whatIsSteadyStaysAsItIs() throws {
        let m = try film(40) { _ in Lie() }, e = engine(), plain = Shot(try e.render(project(m) { $0.effects = [] }, at: 0.8).texture)
        let o = try e.render(project(m), at: 0.8)
        #expect(Shot(o.texture).data == plain.data && o.notes["e"]?.contains("hardly shook") == true && o.problems.isEmpty)
        let shaky = try film(40, name: "shaky") { Self.trembling($0) }, before = Shot(try e.render(project(shaky) { $0.effects = [] }, at: 0.8).texture)
        #expect(Shot(try e.render(project(shaky, ["mix": 0]), at: 0.8).texture).data == before.data)
        #expect(Shot(try e.render(project(shaky) { $0.effects[0].enabled = false }, at: 0.8).texture).data == before.data)
        #expect(Shot(try e.render(project(shaky), at: 0.8).texture).data != before.data)
    }

    /// What has no camera of its own says that there is nothing to steady, or where the effect belongs.
    @Test func othersSayWhatToDo() throws {
        let e = engine(), fx = [Effect(id: "e", type: "steady")]
        func note(_ clips: [Clip]) throws -> String {
            var p = Project(id: "n", name: "N", width: 320, height: 180, fps: 25)
            p.edit("main") { $0.clips = clips }
            let o = try e.render(p, at: 0.5)
            #expect(o.problems.isEmpty)
            return o.notes["e"] ?? ""
        }
        func clip(_ kind: ClipKind) -> Clip { var k = Clip(id: "k", kind: kind, name: "k", duration: 2); k.effects = fx; return k }
        #expect(try note([clip(.solid)]).contains("nothing to steady"))
        var words = clip(.text)
        words.props["text"] = Prop(.text("Hello"))
        #expect(try note([words]).contains("nothing to steady"))
        var over = clip(.adjustment)
        over.lane = 1
        #expect(try note([Clip(id: "s", kind: .solid, name: "s", duration: 2), over]).contains("on the clips below"))
        // A second one does nothing, and says so.
        let m = try film(30) { Self.trembling($0) }, o = try e.render(project(m) { $0.effects.append(Effect(id: "f", type: "steady")) }, at: 0.5)
        #expect(o.notes["f"]?.contains("Another Steady") == true && o.notes["e"] == nil)
    }

    /// What was found is there the next time, for everybody, and only looked for again when the file is another one.
    @Test func findingsAreKept() throws {
        let m = try film(40) { Self.trembling($0) }, p = project(m), place = folder.appendingPathComponent("kept"), first = try path(p, by: Steadying { place })
        let files = try FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)
        #expect(files.count == 1 && first.zoom > 1)
        #expect(try path(p, by: Steadying { place }).places == first.places)
        // It really comes from there: in a file that says that nothing moved, nothing is steadied.
        let still = try #require(files.first), data = try Data(contentsOf: still)
        try (data.prefix(4) + Data(count: data.count - 4)).write(to: still)
        #expect(try path(p, by: Steadying { place }).zoom == 1)
        // A damaged one is made again.
        try data.dropLast(7).write(to: still)
        #expect(try path(p, by: Steadying { place }).places == first.places)
    }

    /// Whoever cuts a clip in two sees no jump there. A clip of something else has its own zoom.
    @Test func piecesOfAClipStayTogether() throws {
        var p = project(MediaItem(id: "m", name: "m", kind: .video, path: "/m", duration: 20), length: 10), k = p.mainComp.clips[0]
        k.duration = 4
        var second = k, third = k, far = k
        second.id = "k2"; second.start = 4; second.sourceIn = 4; second.duration = 3
        third.id = "k3"; third.start = 7; third.sourceIn = 7; third.effects[0].params["smoothness"] = 90
        far.id = "k4"; far.start = 11; far.sourceIn = 15
        p.edit("main") { $0.clips = [k, second, third, far] }
        let w = Steadying.wishes(p.mainComp, Evaluator(project: p, comp: p.mainComp))
        #expect(w["k"] == w["k2"] && w["k"] != w["k3"] && w["k"] != w["k4"] && w.count == 4)
        #expect(w["k"]?.used.lowerBound == 0 && abs((w["k"]?.used.upperBound ?? 0) - 6.96) < 0.05, "\(String(describing: w["k"]))")
    }

    /// Cutouts and hidden faces find things in the footage as it is. They move along.
    @Test func whatWasFoundMovesAlong() {
        let m = Moved(place: SteadyPlace(x: 0.03, y: -0.02, turn: 0.1, size: 1.2), height: 0.5625), face = m(FacePlace(x: 0.3, y: 0.7, across: 0.1, down: 0.2)), (a, b) = m.back
        #expect(abs(a.x * face.x + a.y * face.y + b.x - 0.3) < 1e-9 && abs(a.z * face.x + a.w * face.y + b.y - 0.7) < 1e-9)
        #expect(abs(face.across - 0.12) < 1e-9 && abs(face.tilt - 0.1) < 1e-9)
    }
}
