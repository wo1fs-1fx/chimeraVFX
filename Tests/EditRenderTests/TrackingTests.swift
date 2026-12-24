import AVFoundation
import CoreGraphics
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Testing
import VideoToolbox

/// Small films in which something moves in a way that is known. It has to be found where it is, and the end of it has to be noticed.
@Suite(.serialized) final class TrackingTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tracking-\(UUID().uuidString)")
    init() throws { EffectLibrary.install(); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Phones store films turned, and some apps mirrored. What is looked at is what people see.
    @Test func turnedAndMirrored() throws {
        let w = 62, h = 48
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &made)
        let b = try #require(made)
        func light(_ x: Int, _ y: Int) -> UInt8 { UInt8((x * 37 + y * 101 + x * y * 3) % 251) }
        CVPixelBufferLockBaseAddress(b, [])
        let base = try #require(CVPixelBufferGetBaseAddressOfPlane(b, 0)).assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        for y in 0..<h { for x in 0..<w { base[y * row + x] = light(x, y) } }
        CVPixelBufferUnlockBaseAddress(b, [])
        for turns in 0..<4 { for mirrored in [false, true] {
            let g = GreyStack(width: turns % 2 == 0 ? w : h, height: turns % 2 == 0 ? h : w)
            g.take(b, turns: turns, mirrored: mirrored)
            var wrong = 0
            for y in 0..<h { for x in 0..<w {
                var p = (x: x, y: y), high = h, wide = w
                for _ in 0..<turns { p = (high - 1 - p.y, p.x); swap(&high, &wide) }
                if mirrored { p.x = wide - 1 - p.x }
                if g.levels[0].pixels[p.y * g.width + p.x].rounded() != Float(light(x, y)) { wrong += 1 }
            } }
            #expect(wrong == 0, "\(turns) quarter turns\(mirrored ? ", mirrored" : "")")
        } }
    }

    // MARK: Films

    /// Where the thing is in a picture of 640 × 360, from its upper left corner; how large, and turned by how many degrees.
    struct Spot { var x: Double, y: Double, size = 1.0, turn = 0.0 }
    static let wide = 640, high = 360

    /// Boxes in many colors, the same ones for the same number. None is as green as the dot.
    static func pattern(_ g: CGContext, _ seed: UInt64, _ r: CGRect, _ n: Int, _ size: ClosedRange<Double>) {
        var d = AnalysisTests.Dice(seed)
        for _ in 0..<n {
            g.setFillColor(CGColor(srgbRed: d.between(0.1, 0.9), green: d.between(0.1, 0.65), blue: d.between(0.1, 0.9), alpha: 1))
            let w = d.between(size.lowerBound, size.upperBound), h = d.between(size.lowerBound, size.upperBound)
            g.fill(CGRect(x: d.between(r.minX, r.maxX - w), y: d.between(r.minY, r.maxY - h), width: w, height: h))
        }
    }

    /// A thing 70 pixels wide and 60 high with a pattern and a bright green dot in its middle goes its way over a room full of boxes. From `cut` on it
    /// is another room; `over` draws what is in front, and `shake` is how far the camera pushes all of it. The first picture comes `late` pictures after 0.
    func film(_ frames: Int, fps: Int = 30, late: Int = 0, cut: Int? = nil, shake: ((Int) -> Vec2)? = nil, over: (Int, CGContext) -> Void = { _, _ in }, _ way: (Int) -> Spot?) throws -> MediaItem {
        let u = folder.appendingPathComponent("\(UUID().uuidString).mov"), w = try AVAssetWriter(url: u, fileType: .mov), all = CGRect(x: 0, y: 0, width: Self.wide, height: Self.high)
        // Without the video hardware, which breaks down now and then when many programs want it.
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Self.wide, AVVideoHeightKey: Self.high, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
                                                                       AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false]])
        let to = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Self.wide, kCVPixelBufferHeightKey as String: Self.high])
        w.add(v)
        #expect(w.startWriting())
        w.startSession(atSourceTime: .zero)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        for i in 0..<frames {
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(to.pixelBufferPool), &made)
            let b = try #require(made)
            CVPixelBufferLockBaseAddress(b, [])
            let g = try #require(CGContext(data: CVPixelBufferGetBaseAddress(b), width: Self.wide, height: Self.high, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            // From the upper left corner, like everything here.
            g.translateBy(x: 0, y: all.height); g.scaleBy(x: 1, y: -1)
            let isOther = cut.map { i >= $0 } ?? false, push = shake?(i) ?? .zero, room = shake == nil ? all : all.insetBy(dx: -30, dy: -30)
            g.saveGState()
            g.translateBy(x: push.x, y: push.y)
            g.setFillColor(CGColor(gray: isOther ? 0.8 : 0.3, alpha: 1)); g.fill(room)
            Self.pattern(g, isOther ? 77 : 3, room, 60, 20...90)
            if let s = way(i) {
                g.saveGState()
                g.translateBy(x: s.x, y: s.y); g.rotate(by: s.turn * .pi / 180); g.scaleBy(x: s.size, y: s.size)
                let r = CGRect(x: -35, y: -30, width: 70, height: 60)
                g.setFillColor(CGColor(gray: 0.95, alpha: 1)); g.fill(r)
                Self.pattern(g, 21, r, 26, 6...18)
                g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fillEllipse(in: CGRect(x: -10, y: -10, width: 20, height: 20))
                g.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); g.fillEllipse(in: CGRect(x: -7, y: -7, width: 14, height: 14))
                g.restoreGState()
            }
            g.restoreGState()
            over(i, g)
            CVPixelBufferUnlockBaseAddress(b, [])
            while !v.isReadyForMoreMediaData, w.status == .writing { usleep(500) }
            #expect(to.append(b, withPresentationTime: CMTime(value: CMTimeValue(late + i), timescale: CMTimeScale(fps))))
        }
        v.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: CMTimeValue(late + frames), timescale: CMTimeScale(fps)))
        let done = DispatchSemaphore(value: 0)
        w.finishWriting { done.signal() }
        done.wait()
        #expect(w.status == .completed, "\(String(describing: w.error))")
        return MediaItem(id: "m", name: "film", kind: .video, path: u.path, duration: Double(late + frames) / Double(fps), width: Self.wide, height: Self.high, fps: Double(fps))
    }

    /// The film as the clip c1 of a composition.
    func project(_ m: MediaItem, width: Int = wide, height: Int = high, fps: Double = 30, _ change: (inout Clip, inout Comp) -> Void = { _, _ in }) throws -> (p: Project, c: Comp) {
        var p = Project(id: "p", name: "Follow", width: width, height: height, fps: fps)
        p.media = [m]
        p.edit(p.mainComp.id) { c in
            var k = Clip(id: "c1", kind: .video, name: "film", duration: m.duration)
            k.media = "m"
            change(&k, &c)
            c.clips.append(k)
        }
        return (p, p.mainComp)
    }

    func follow(_ p: Project, _ middle: Vec2, at t: Double, size: Vec2 = Vec2(70, 60), from: Double? = nil, to: Double? = nil, stop: @escaping @Sendable () -> Bool = { false }) throws -> Tracking.Found {
        try Tracking.follow(Tracking.Mark(middle: middle, size: size, at: t), clip: "c1", in: p, comp: p.mainComp.id, from: from, to: to, stop: stop)
    }

    /// From the middle of the frame, as positions count.
    static func middle(_ s: Spot) -> Vec2 { Vec2(s.x - Double(wide) / 2, s.y - Double(high) / 2) }

    /// How far off it was in half of the frames and at most, and how much it shook from one frame to the next at most.
    func errors(_ f: Tracking.Found, _ truth: (Double) -> Vec2) -> (half: Double, most: Double, shake: Double) {
        let off = f.places.map { $0.position - truth($0.t) }, far = off.map(\.length).sorted(), shake = zip(off, off.dropFirst()).map { ($1 - $0).length }
        return (far[far.count / 2], far.last ?? 99, shake.max() ?? 0)
    }

    // MARK: Where it is

    static func curve(_ n: Int) -> Spot {
        let u = Double(n) / 90
        return Spot(x: 320 + 190 * sin(u * 5), y: 180 + 80 * cos(u * 7), size: 1 + 0.5 * u, turn: 80 * u)
    }

    @Test func whatMovesGrowsAndTurnsIsFoundAndTakesFewKeyframes() throws {
        let (p, c) = try project(film(90, Self.curve)), at = Self.curve(30), found = try follow(p, Self.middle(at), at: 1)
        #expect(found.places.count == 90 && found.lostAfter == nil && found.lostBefore == nil && found.covered.isEmpty && !found.wasStopped)
        func truth(_ t: Double) -> Spot { Self.curve(Int((t * 30).rounded())) }
        let off = errors(found) { Self.middle(truth($0)) }
        #expect(off.half < 0.3 && off.most < 1 && off.shake < 0.5, "\(off)")
        for q in found.places {
            #expect(abs(q.scale / (truth(q.t).size / at.size) - 1) < 0.015, "\(q.t): \(q.scale)")
            #expect(abs(q.turn - (truth(q.t).turn - at.turn)) < 0.8, "\(q.t): \(q.turn)")
        }

        // As keyframes that a person can work with, and as good.
        var null = Clip(id: "n", kind: .null, name: "Spot", lane: 1, duration: c.duration)
        found.write(on: &null, c, size: true, turn: true)
        let e = Evaluator(project: p, comp: c)
        #expect((3...40).contains(null.prop("position").keys.count) && (2...12).contains(null.prop("scale").keys.count) && (2...12).contains(null.prop("rotation").keys.count), "\(null.prop("position").keys.count), \(null.prop("scale").keys.count), \(null.prop("rotation").keys.count)")
        for q in found.places {
            #expect((e.value(null, "position", at: q.t).point - q.position).length < 0.6, "\(q.t)")
            #expect(abs(e.value(null, "scale", at: q.t).point.x - q.scale * 100) < 0.4 && abs(e.value(null, "rotation", at: q.t).number - q.turn) < 0.25, "\(q.t)")
        }
        // Without being asked it neither grows nor turns.
        var plain = Clip(id: "n", kind: .null, name: "Spot", lane: 1, duration: c.duration)
        found.write(on: &plain, c, size: false, turn: false)
        #expect(plain.props["scale"] == nil && plain.props["rotation"] == nil && plain.prop("position") == null.prop("position"))
    }

    /// Five pictures a second, or a film that begins half a second later than its sound: what lies in the box is what was seen when it was drawn.
    @Test(arguments: [(5, 0), (30, 15)]) func slowFilmsAndLateOnes(_ fps: Int, _ late: Int) throws {
        func way(_ n: Int) -> Spot { Spot(x: 150 + 6 * Double(n), y: 140 + 2 * Double(n)) }
        let p = try project(film(50, fps: fps, late: late, way)).p
        for n in [0, 33] {
            let found = try follow(p, Self.middle(way(n)), at: Double(late + n) / Double(fps) + 0.01)
            let off = errors(found) { Self.middle(way(max(0, Int($0 * Double(fps) + 0.01) - late))) }
            #expect(off.most < 0.3 && found.lostAfter == nil && found.lostBefore == nil, "from picture \(n): \(off)")
        }
    }

    /// The dot in the thing's middle is looked for in the finished picture: that is where what follows has to be.
    @Test func itIsRightWhateverIsDoneToTheClip() throws {
        func way(_ n: Int) -> Spot { Spot(x: 250 + 3 * Double(n), y: 160 + 30 * sin(Double(n) / 9)) }
        let still = try film(60, way), engine = RenderEngine(media: MediaPool())
        engine.patience = 60
        @discardableResult func check(_ what: String, _ film: MediaItem? = nil, _ change: (inout Clip, inout Comp) -> Void) throws -> [Vec2] {
            let (p, c) = try project(film ?? still, width: 800, height: 450, change), k = c.clips.first { $0.id == "c1" }!, mid = c.snapToFrame(k.start + k.duration / 2)
            func dot(_ t: Double) throws -> Vec2? {
                let i = try #require(RenderEngine.image(try engine.render(p, comp: c.id, at: t, scale: 1).texture)), w = i.width, h = i.height
                var b = [UInt8](repeating: 0, count: w * h * 4), x = 0.0, y = 0.0, n = 0.0
                let g = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                g?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
                for q in 0..<(w * h) where b[q * 4 + 1] > 190 && b[q * 4] < 130 && b[q * 4 + 2] < 130 { x += Double(q % w) + 0.5; y += Double(q / w) + 0.5; n += 1 }
                return n > 40 ? Vec2(x / n - Double(w) / 2, y / n - Double(h) / 2) : nil
            }
            let start = try #require(try dot(mid), "\(what): no dot"), found = try follow(p, start, at: mid, size: Vec2(90, 80))
            var seen: [Vec2] = []
            for t in stride(from: k.start, to: k.end - 0.01, by: k.duration / 9).map({ c.snapToFrame($0) }) {
                guard let d = try dot(t), let q = found.places.first(where: { abs($0.t - t) < 0.005 }) else { continue }
                seen.append(d)
                #expect((q.position - d).length < 1.2, "\(what), \(t): \(q.position) instead of \(d)")
            }
            #expect(seen.count >= 7, "\(what): \(seen.count)")
            return seen
        }
        try check("larger, turned and moving") { k, _ in
            k.start = 0.5
            k.props["scale"] = Prop(.point(Vec2(140, 140))); k.props["rotation"] = Prop(.number(25))
            var p = Prop(.point(.zero))
            p.keys = [Keyframe(0, .point(Vec2(-60, 0))), Keyframe(1.8, .point(Vec2(50, 30)))]
            k.props["position"] = p
        }
        try check("at half speed") { k, _ in k.speed = 0.5; k.duration = 4 }
        try check("slowly, with new pictures in between") { k, _ in k.speed = 0.25; k.duration = 8; k.slowMotion = .opticalFlow }
        // By hand: the camera trembles by up to nine pixels, and Steady takes that out, picture by picture.
        let shaky = try self.film(60, shake: { let t = Double($0); return Vec2(6 * sin(t * 0.9) + 3 * sin(t * 1.9 + 1), 5 * sin(t * 1.1 + 2) + 3 * sin(t * 2.3)) }, way), steady = [Effect(id: "s", type: "steady")]
        let raw = try check("filmed by hand", shaky) { _, _ in }, calm = try check("steadied", shaky) { k, _ in k.effects = steady }
        #expect(raw.count == calm.count && zip(raw, calm).contains { ($0 - $1).length > 5 }, "It wasn't steadied.")
        try check("steadied and slow, with new pictures in between", shaky) { k, _ in k.effects = steady; k.speed = 0.5; k.duration = 4; k.slowMotion = .opticalFlow }
        try check("backwards, and cropped") { k, _ in k.reversed = true; k.props["cropLeft"] = Prop(.number(10)) }
        try check("following something itself") { k, c in
            var n = Clip(id: "n", kind: .null, name: "Null", lane: 1, duration: 2), r = Prop(.number(0))
            r.keys = [Keyframe(0, .number(0)), Keyframe(2, .number(20))]
            n.props["rotation"] = r
            c.clips.append(n)
            k.parent = "n"
        }
    }

    // MARK: Where it isn't

    @Test func itEndsWhereTheThingLeavesAndAtACut() throws {
        func go(_ n: Int) -> Spot { Spot(x: 300 + 9 * Double(n), y: 170) }
        let (p, _) = try project(film(70, go)), left = try follow(p, Self.middle(go(5)), at: 5 / 30.0), last = try #require(left.lostAfter)
        // Its middle is outside after 37 pictures.
        #expect((33...37).contains(Int((last * 30).rounded())) && left.why == .left && left.lostBefore == nil, "\(last * 30), \(left.why)")
        #expect(errors(left) { Self.middle(go(Int(($0 * 30).rounded()))) }.most < 1.5)

        func still(_ n: Int) -> Spot { Spot(x: (n < 40 ? 200 : 380) + Double(n), y: 170) }
        let (q, _) = try project(film(70, cut: 40, still)), before = try follow(q, Self.middle(still(20)), at: 20 / 30.0), after = try follow(q, Self.middle(still(60)), at: 2)
        #expect(before.lostAfter.map { Int(($0 * 30).rounded()) } == 39 && before.why == .cut, "\(String(describing: before.lostAfter))")
        #expect(after.lostBefore.map { Int(($0 * 30).rounded()) } == 40 && after.why == .cut && after.lostAfter == nil, "\(String(describing: after.lostBefore))")
        // Nobody asked further than that.
        let part = try follow(q, Self.middle(still(20)), at: 20 / 30.0, from: 0.5, to: 1)
        #expect(part.places.count == 15 && part.lostAfter == nil && part.lostBefore == nil)
    }

    @Test func whatIsCoveredForAMomentIsFoundAgain() throws {
        func go(_ n: Int) -> Spot { Spot(x: 200 + 3 * Double(n), y: 170) }
        func bar(_ x: Double, _ g: CGContext) {
            g.setFillColor(CGColor(gray: 0.12, alpha: 1)); g.fill(CGRect(x: x, y: 0, width: 110, height: 360))
            g.setFillColor(CGColor(srgbRed: 0.7, green: 0.2, blue: 0.1, alpha: 1)); g.fill(CGRect(x: x + 40, y: 0, width: 12, height: 360))
        }
        // The bar comes the other way, hides the thing for ten pictures and is gone.
        let (p, _) = try project(film(80, over: { n, g in bar(620 - 11 * Double(n), g) }, go)), found = try follow(p, Self.middle(go(5)), at: 5 / 30.0)
        #expect(found.lostAfter == nil && found.places.count == 80 && found.covered.count == 1, "\(String(describing: found.lostAfter)), \(found.covered)")
        #expect(errors(found) { Self.middle(go(Int(($0 * 30).rounded()))) }.most < 3)

        // Here it stays in front.
        let (q, _) = try project(film(80, over: { n, g in bar(max(300, 620 - 11 * Double(n)), g) }) { Spot(x: min(355, 200 + 3 * Double($0)), y: 170) }), gone = try follow(q, Self.middle(go(5)), at: 5 / 30.0), last = try #require(gone.lostAfter)
        #expect((22...50).contains(Int((last * 30).rounded())) && gone.why == .hidden, "\(last * 30), \(gone.why)")
    }

    @Test func whatCannotBeFollowedIsSaidPlainly() throws {
        let m = try film(20, over: { _, g in g.setFillColor(CGColor(gray: 0.6, alpha: 1)); g.fill(CGRect(x: 400, y: 100, width: 200, height: 200)) }) { _ in Spot(x: 200, y: 170) }, (p, _) = try project(m)
        func trouble(_ middle: Vec2, _ p: Project) -> String { do { _ = try follow(p, middle, at: 0.2); return "" } catch { return "\(error)" } }
        #expect(trouble(Vec2(180, 20), p).contains("too plain"), "\(trouble(Vec2(180, 20), p))")
        #expect(trouble(Vec2(900, 20), p).contains("outside"), "\(trouble(Vec2(900, 20), p))")
        var gone = m
        gone.path = "/nowhere/film.mov"
        #expect(try trouble(.zero, project(gone).p).contains("can't be read"))
        // Stopped, it keeps what it has.
        let count = Counter(), found = try follow(p, Self.middle(Spot(x: 200, y: 170)), at: 0) { count.next() > 8 }
        #expect(found.wasStopped && (2..<20).contains(found.places.count), "\(found.places.count)")
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }
}
