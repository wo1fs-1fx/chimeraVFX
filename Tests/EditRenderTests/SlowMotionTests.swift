import CoreGraphics
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Metal
import Testing

/// What a video shows between two of its pictures (`Clip.slowMotion`).
@Suite(.serialized) struct SlowMotionTests {
    init() { EffectLibrary.install() }

    /// A video that is drawn when it is asked for. Its pictures come at any times.
    private final class Reel: MediaSource, @unchecked Sendable {
        let table: FrameTable, draw: (Double, CGContext) -> Void
        /// The numbers of the pictures it was asked for.
        private(set) var asked: [Int] = []
        init(_ times: [Double], _ draw: @escaping (Double, CGContext) -> Void) { table = FrameTable(stamps: times.map { Int64(($0 * 9000).rounded()) }, scale: 9000, starts: [0]); self.draw = draw }
        func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? {
            let n = table.picture(at: time), w = item.width, h = item.height
            asked.append(n)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = .shaderRead; d.storageMode = .shared
            guard let t = GPU.shared.device.makeTexture(descriptor: d), let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            draw(table.times[n], c)
            t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: w * 4)
            return SourceFrame(planes: .rgba(t), width: w, height: h, identity: n &+ 1)
        }
        func way(_ item: MediaItem, project: ID, at time: Double) -> (next: Double, part: Double, rate: Double)? { table.way(at: time).map { ($0.next, $0.part, table.steady ? table.rate : 0) } }
        func forget() { asked = [] }
    }

    private static let size = (w: 480, h: 270)
    /// A wall with spots, always the same.
    private static func wall(_ c: CGContext, _ seed: UInt64 = 3, x: Double = 0) {
        var d = AnalysisTests.Dice(seed)
        c.setFillColor(CGColor(srgbRed: 0.35, green: 0.4, blue: 0.45, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        for _ in 0..<160 {
            c.setFillColor(CGColor(srgbRed: d.between(0.2, 0.55), green: d.between(0.2, 0.55), blue: d.between(0.2, 0.55), alpha: 1))
            let s = d.between(6, 34)
            c.fillEllipse(in: CGRect(x: d.between(-60, 540) + x, y: d.between(-20, 280), width: s, height: s))
        }
    }
    /// A white ball with its middle at x: 480 pixels a second to the right.
    private static func ball(_ t: Double, _ c: CGContext) {
        wall(c)
        c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        c.fillEllipse(in: CGRect(x: 100 + 480 * t - 30, y: 100, width: 60, height: 60))
    }
    private static func beat(_ fps: Double, _ n: Int = 40) -> [Double] { (0..<n).map { Double($0) / fps } }

    private func project(_ way: SlowMotion, fps: Double = 30, speed: Double = 0.5, change: (inout Clip) -> Void = { _ in }) -> Project {
        var p = Project(id: "t", name: "T", width: Self.size.w, height: Self.size.h, fps: fps), k = Clip(id: "k", kind: .video, duration: 4)
        p.media = [MediaItem(id: "m", name: "m", kind: .video, path: "/m", duration: 1.3, width: Self.size.w, height: Self.size.h, fps: 30)]
        k.media = "m"; k.speed = speed; k.slowMotion = way
        change(&k)
        p.edit("main") { $0.clips = [k]; $0.background = .black }
        return p
    }
    private func shot(_ p: Project, _ engine: RenderEngine, _ frame: Int) throws -> Shot {
        let o = try engine.render(p, at: FrameRate(p.comp("main")?.fps ?? 30).time(ofFrame: frame))
        #expect(o.problems.isEmpty, "\(o.problems)")
        return Shot(o.texture)
    }
    /// Where the middle of the ball is.
    private func middle(_ s: Shot) -> Double {
        var sum = 0.0, all = 0.0
        for x in 0..<s.w { for y in stride(from: s.h / 2 - 20, to: s.h / 2 + 20, by: 4) where s.at(x, y)[0] > 190 { sum += Double(x) + 0.5; all += 1 } }
        return sum / max(1, all)
    }
    /// How far two pictures are apart, on average and at most, of 255.
    private func apart(_ a: Shot, _ b: Shot) -> (mean: Double, most: Int) {
        var sum = 0, most = 0
        for i in a.data.indices { let d = abs(Int(a.data[i]) - Int(b.data[i])); sum += d; most = max(most, d) }
        return (Double(sum) / Double(max(1, a.data.count)), most)
    }

    /// What moves evenly is in the middle halfway, and a quarter on after a quarter. The new picture is much nearer to what a faster camera
    /// would have taken than the ones around it, and than the two on top of each other.
    @Test func thingsAreWhereTheyShouldBe() throws {
        let engine = RenderEngine(media: Reel(Self.beat(30), Self.ball)), camera = RenderEngine(media: Reel(Self.beat(120, 160), Self.ball))
        for speed in [0.5, 0.25] {
            for f in [9, 11, 13, 14, 15] {
                let want = 100 + 480 * Double(f) / 30 * speed, s = try shot(project(.opticalFlow, speed: speed), engine, f), real = try shot(project(.repeatFrames, speed: speed), camera, f)
                #expect(abs(middle(s) - want) < 0.7 && abs(middle(real) - want) < 0.7, "\(speed), \(f): \(middle(s)), not \(want)")
                guard f % 2 == 1 else { continue }
                let flow = apart(s, real).mean, blend = try apart(shot(project(.blendFrames, speed: speed), engine, f), real).mean, held = try apart(shot(project(.repeatFrames, speed: speed), engine, f), real).mean
                #expect(flow * 4 < blend && flow * 4 < held, "\(speed), \(f): \(flow), \(blend), \(held)")
            }
        }
    }

    /// Backwards and on a speed ramp, too: at every frame the ball is where the time in the file says.
    @Test func alongAnyWayThroughTheFile() throws {
        let engine = RenderEngine(media: Reel(Self.beat(30), Self.ball))
        let ramp = Prop(0, keys: [Keyframe(0, 0), Keyframe(0.5, 0.45), Keyframe(1, 0.55), Keyframe(1.5, 0.6)])
        for p in [project(.opticalFlow, speed: 0.3) { $0.reversed = true; $0.duration = 2 }, project(.opticalFlow, speed: 1) { $0.props["timeRemap"] = ramp }, project(.opticalFlow, fps: 50, speed: 1), project(.opticalFlow, speed: 0.8)] {
            let c = try #require(p.comp("main")), k = c.clips[0]
            for f in stride(from: 4, to: 26, by: 3) {
                // (Backwards the same pictures come as forwards, and those begin at the other end of a frame.)
                let at = k.pictureTime(at: c.rate.time(ofFrame: f), frame: c.frame)
                let m = try middle(shot(p, engine, f))
                #expect(abs(m - (100 + 480 * at)) < 0.9, "\(k.speed), \(f): \(m), not \(100 + 480 * at)")
            }
        }
    }

    /// Also in a composition that is itself played slowly: the video in it is at its own pace there, and still between its pictures. So is what
    /// moves in one that is nested again.
    @Test(arguments: [false, true]) func insideWhatPlaysSlowly(again: Bool) throws {
        let engine = RenderEngine(media: Reel(Self.beat(30), Self.ball))
        for way in [SlowMotion.repeatFrames, .opticalFlow] {
            var p = project(way, speed: 1), k = Clip(id: "n", kind: .comp, duration: 2)
            var inner = try #require(p.comp("main"))
            // A gray bar that the app moves itself, along the lower edge.
            var bar = Clip(id: "b", kind: .shape, duration: 4)
            bar.lane = 1
            bar.props = ["shapeSize": Prop(.point(Vec2(60, 20))), "fill": Prop(.color(RGBA("#00FF00")!)), "position": Prop(.point(Vec2(-140, 120)), keys: [Keyframe(0, .point(Vec2(-140, 120))), Keyframe(1, .point(Vec2(340, 120)))])]
            inner.clips.append(bar)
            inner.id = "inner"; k.comp = "inner"; k.speed = 0.4
            p.comps.append(inner)
            if again {
                var middle = inner, whole = Clip(id: "w", kind: .comp, duration: 4)
                whole.comp = "inner"; middle.id = "middle"; middle.clips = [whole]; k.comp = "middle"
                p.comps.append(middle)
            }
            p.edit("main") { $0.clips = [k] }
            for f in [6, 7, 8, 9, 11] {
                let at = Double(f) / 30 * 0.4, seen = way == .opticalFlow ? at : (at * 30 + 1e-6).rounded(.down) / 30, s = try shot(p, engine, f), m = middle(s)
                #expect(abs(m - (100 + 480 * seen)) < 0.9, "\(way), \(f): \(m), not \(100 + 480 * seen)")
                let green = (0..<s.w).filter { let c = s.at($0, 255); return c[1] > 200 && c[0] < 90 }, there = green.isEmpty ? 0 : Double(green[0] + green[green.count - 1] + 1) / 2
                #expect(abs(there - (100 + 480 * at)) < 0.9, "\(way), \(f): the bar is at \(there), not \(100 + 480 * at)")
            }
        }
    }

    /// The effect Velocity drags a clip that plays at its normal speed. What that shows is between its pictures then, too. So are the videos in a
    /// nested composition, and what the app moves itself in there is where it should be.
    @Test(arguments: [false, true]) func whereVelocityDrags(nested: Bool) throws {
        let engine = RenderEngine(media: Reel(Self.beat(30), Self.ball)), def = try #require(EffectRegistry.shared["velocity"])
        var drag = Effect(id: "v", type: "velocity")
        drag.params = ["amount": Prop(85), "blur": Prop(0), "punch": Prop(0)]
        let set = def.values(drag.params.mapValues(\.value))
        for way in [SlowMotion.repeatFrames, .opticalFlow] {
            var p = project(way, speed: 1) { if !nested { $0.effects = [drag] } }
            if nested {
                var k = Clip(id: "n", kind: .comp, duration: 2), inner = try #require(p.comp("main")), bar = Clip(id: "b", kind: .shape, duration: 4)
                bar.lane = 1
                bar.props = ["shapeSize": Prop(.point(Vec2(60, 20))), "fill": Prop(.color(RGBA("#00FF00")!)), "position": Prop(.point(Vec2(-140, 120)), keys: [Keyframe(0, .point(Vec2(-140, 120))), Keyframe(1, .point(Vec2(340, 120)))])]
                inner.clips[0].slowMotion = .repeatFrames; inner.clips.append(bar)
                inner.id = "inner"; k.comp = "inner"; k.slowMotion = way; k.effects = [drag]
                p.comps.append(inner)
                p.edit("main") { $0.clips = [k] }
            }
            for f in [3, 4, 5, 8, 10, 13] {
                let t = Double(f) / 30, at = t + TimeEffects.warp(set, t), seen = way == .opticalFlow ? at : (at * 30 + 1e-6).rounded(.down) / 30, s = try shot(p, engine, f), m = middle(s)
                // (It goes by sixteenths of a frame: one is a pixel here.)
                #expect(abs(m - (100 + 480 * seen)) < 1.4, "\(way), \(f): \(m), not \(100 + 480 * seen)")
                guard nested else { continue }
                let green = (0..<s.w).filter { let c = s.at($0, 255); return c[1] > 200 && c[0] < 90 }, there = green.isEmpty ? 0 : Double(green[0] + green[green.count - 1] + 1) / 2
                #expect(abs(there - (100 + 480 * at)) < 1.4, "\(way), \(f): the bar is at \(there), not \(100 + 480 * at)")
            }
        }
    }

    /// Set on the nested composition it is for the videos in it that have none of their own, and only where that plays slowly.
    @Test func forAllInANestedComposition() throws {
        let engine = RenderEngine(media: Reel(Self.beat(24), Self.ball))
        func nested(_ speed: Double, _ way: SlowMotion, own: SlowMotion = .repeatFrames, deep: Bool = false) throws -> Project {
            var p = project(own, speed: 1), k = Clip(id: "n", kind: .comp, duration: 2), inner = try #require(p.comp("main"))
            inner.id = "inner"; k.comp = "inner"; k.speed = speed; k.slowMotion = way
            p.comps.append(inner)
            if deep { var middle = inner, whole = Clip(id: "w", kind: .comp, duration: 4); whole.comp = "inner"; middle.id = "middle"; middle.clips = [whole]; k.comp = "middle"; p.comps.append(middle) }
            p.edit("main") { $0.clips = [k] }
            return p
        }
        for f in [7, 9, 10, 12, 13] {
            let at = Double(f) / 30, slow = at * 0.4
            for deep in [false, true] { #expect(try abs(middle(shot(nested(0.4, .opticalFlow, deep: deep), engine, f)) - (100 + 480 * slow)) < 0.9, "\(f), \(deep)") }
            // A video's own choice comes first. At full speed what is in there looks as it does without.
            #expect(try shot(nested(0.4, .opticalFlow, own: .blendFrames), engine, f).data == shot(nested(0.4, .repeatFrames, own: .blendFrames), engine, f).data, "\(f)")
            #expect(try shot(nested(1, .opticalFlow), engine, f).data == shot(nested(1, .repeatFrames), engine, f).data, "\(f)")
        }
    }

    /// Where the pictures come at uneven times it goes by those. One that stays for long, as in recordings of a screen, does so.
    @Test func picturesAtTheirTimes() throws {
        let reel = Reel([0, 1, 2, 4, 5, 5.5, 7, 8, 9, 10, 11, 12, 36, 37, 38, 39].map { $0 / 30 }, Self.ball), engine = RenderEngine(media: reel)
        #expect(!reel.table.steady)
        let p = project(.opticalFlow, fps: 50, speed: 0.5)
        for f in stride(from: 3, to: 38, by: 2) { #expect(try abs(middle(shot(p, engine, f)) - (100 + 480 * Double(f) / 50 * 0.5)) < 0.9, "\(f)") }
        #expect(reel.table.way(at: 20.0 / 30) == nil && (reel.table.way(at: 3.0 / 30)).map { abs($0.part - 0.5) < 1e-4 && abs($0.next - 4.0 / 30) < 1e-4 } == true)
        #expect(try abs(middle(shot(p, engine, 60)) - (100 + 480 * 0.4)) < 0.3)
    }

    /// At a cut inside the file nothing turns into something else, and what stands still stays exactly as it was taken.
    @Test func cutsAndStillsStayWhatTheyAre() throws {
        let cut = RenderEngine(media: Reel(Self.beat(30)) { t, c in AnalysisTests.place(t < 0.49 ? 3 : 4, c, x: t * 90) }), still = RenderEngine(media: Reel(Self.beat(30)) { _, c in Self.wall(c) })
        // At a quarter of the speed frames 56 and 60 are pictures 14 and 15, and the cut is between those.
        let before = try shot(project(.repeatFrames, speed: 0.25), cut, 56), after = try shot(project(.repeatFrames, speed: 0.25), cut, 60)
        #expect(apart(before, after).mean > 10)
        for (f, near) in [(57, before), (59, after)] { let a = try apart(shot(project(.opticalFlow, speed: 0.25), cut, f), near); #expect(a.most < 3, "\(f): \(a)") }
        for way in SlowMotion.allCases { #expect(try apart(shot(project(way, speed: 0.25), still, 5), shot(project(.repeatFrames, speed: 0.25), still, 4)).most < 3, "\(way)") }
    }

    /// Where a frame falls on a picture nothing is done, and nothing costs time: the one that is there shows, exactly.
    @Test func onlyWhereSomethingIsMissing() throws {
        let reel = Reel(Self.beat(60, 80), Self.ball), engine = RenderEngine(media: reel)
        func used(_ p: Project, _ frames: Range<Int> = 6..<12) throws -> [Int] {
            try frames.map { f in
                reel.forget()
                let s = try shot(p, engine, f), n = Set(reel.asked).count
                if p.comp("main")?.clips[0].slowMotion != .repeatFrames, n == 1 {
                    var plain = p
                    plain.edit("main") { $0.clips[0].slowMotion = .repeatFrames }
                    #expect(try s.data == shot(plain, engine, f).data, "\(f)")
                }
                return n
            }
        }
        let one = [Int](repeating: 1, count: 6)
        // Every clip from before, and each at the pace of its pictures: 60 a second at half the speed are 30.
        #expect(try used(project(.repeatFrames, speed: 0.2)) == one)
        for way in [SlowMotion.blendFrames, .opticalFlow] {
            for speed in [0.5, 1, 2] { #expect(try used(project(way, speed: speed)) == one, "\(speed)") }
            #expect(try used(project(way, speed: 0.25)) == [1, 2, 1, 2, 1, 2])
            // A little beside its pictures all the time, and stopped in the middle between two.
            #expect(try used(project(way, speed: 0.5) { $0.sourceIn = 0.006 }) == one)
            #expect(try used(project(way) { $0.props["timeRemap"] = Prop(0, keys: [Keyframe(0, 0.108), Keyframe(4, 0.108)]) }) == one)
        }
        // An image has nothing after it.
        #expect(try used(project(.opticalFlow) { $0.kind = .image }) == one)
    }

    /// What is cut out has its edge where the new picture has it: nothing of the wall shows beside the ball, and nothing of the ball is missing.
    @Test func cutoutsFitTheNewPicture() throws {
        /// White where the ball is in the picture of that number.
        final class Finder: SubjectSource, @unchecked Sendable {
            func faces(of frame: SourceFrame, device: MTLDevice) -> [FacePlace] { [FacePlace(x: Double(frame.identity) / 100, y: 0.5, across: 0.1, down: 0.1)] }
            func subject(of frame: SourceFrame, device: MTLDevice) -> MTLTexture? {
                let w = SlowMotionTests.size.w, h = SlowMotionTests.size.h, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
                guard let t = device.makeTexture(descriptor: d), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
                c.setFillColor(gray: 1, alpha: 1)
                c.fillEllipse(in: CGRect(x: 100 + 16 * Double(frame.identity - 1) - 30, y: 100, width: 60, height: 60))
                t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: w)
                return t
            }
        }
        let engine = RenderEngine(media: Reel(Self.beat(30), Self.ball), subjects: Finder())
        let cut = { (k: inout Clip) in k.effects = [Effect(id: "e", type: "cutout", params: ["feather": 0, "shrink": 0])] }
        let on = try shot(project(.opticalFlow, change: cut), engine, 12), between = try shot(project(.opticalFlow, change: cut), engine, 13)
        func bright(_ s: Shot) -> (white: Int, wall: Int) {
            var white = 0, wall = 0
            for i in stride(from: 0, to: s.data.count, by: 4) { if s.data[i] > 190 { white += 1 } else if s.data[i] > 60 { wall += 1 } }
            return (white, wall)
        }
        let a = bright(on), b = bright(between)
        #expect(a.white > 2500 && abs(b.white - a.white) < 40 && b.wall < a.wall + 60, "\(a), \(b)")
        #expect(abs(middle(between) - (100 + 480 * 6.5 / 30)) < 0.8)
        // Faces are on their way too, the short way round, and one that comes or goes stays where it is.
        let f = FacePlace(x: 0.2, y: 0.4, across: 0.1, down: 0.16, tilt: 3), g = FacePlace(x: 0.24, y: 0.42, across: 0.12, down: 0.2, tilt: -3), alone = FacePlace(x: 0.8, y: 0.5, across: 0.05, down: 0.08)
        let all = FrameContext.between([f], [alone, g], part: 0.25, aspect: 16.0 / 9)
        #expect(all.count == 2 && abs(all[0].x - 0.21) < 1e-9 && abs(all[0].down - 0.17) < 1e-9 && abs(all[0].tilt - 3.0708) < 1e-3 && all[1] == alone, "\(all)")
    }

    /// Where it stops after playing it shows what is exported. (Quickly drawn a small video is softer in a large picture, and what is found in it goes other ways.)
    @Test func stillsAfterPlayingAreExact() throws {
        let reel = Reel(Self.beat(30), Self.ball), engine = RenderEngine(media: reel)
        var p = project(.opticalFlow, speed: 0.3)
        p.media[0].width = 240; p.media[0].height = 135
        for f in [4, 5, 7, 8] {
            _ = try engine.render(p, at: Double(f) / 30, draft: true)
            #expect(try shot(p, engine, f).data == shot(p, RenderEngine(media: reel), f).data, "\(f)")
        }
        // What was found for it doesn't stay in memory when something else is shown.
        #expect(engine.ways.count > 0)
        for f in [130, 131, 132] { _ = try engine.render(p, at: Double(f) / 30) }
        #expect(engine.ways.count == 0)
    }

    /// Whichever of its pictures the graphics processor has no memory for: the frame is given up with words, and the next one is right.
    @Test func withoutMemoryTheFrameIsGivenUp() throws {
        let engine = RenderEngine(media: Reel(Self.beat(30), Self.ball)), p = project(.opticalFlow)
        var asked = 0, gone = 0
        engine.pool.isFull = { w, h in asked += 1; return w * h > 1 && (asked == gone || asked == gone + 1) }
        let right = try shot(p, engine, 13), all = asked
        #expect(all > 12)
        for n in 1...all {
            engine.forget()
            asked = 0; gone = n
            // (One that just came back from the frame before is used again: then it asks for one less.)
            do { _ = try engine.render(p, at: 13.0 / 30); #expect(asked < n) } catch { #expect("\(error)".contains("not enough memory"), "\(n): \(error)") }
            gone = 0
            if n % 6 == 0 { #expect(try apart(shot(p, engine, 13), right).most < 3, "\(n)") }
        }
    }

    /// Between a picture with nobody in it and one with somebody, that one appears where they are, whatever is shown between the two, and nothing else does.
    @Test func whoComesInIsWhereTheyAre() throws {
        /// In the left half from the seventh picture on, or until then.
        final class Finder: SubjectSource, @unchecked Sendable {
            var comes = true
            func subject(of frame: SourceFrame, device: MTLDevice) -> MTLTexture? {
                let w = SlowMotionTests.size.w, h = SlowMotionTests.size.h, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
                guard (frame.identity >= 7) == comes, let t = device.makeTexture(descriptor: d) else { return nil }
                t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: (0..<w * h).map { UInt8($0 % w < w / 2 ? 255 : 0) }, bytesPerRow: w)
                return t
            }
        }
        let who = Finder()
        for way in [SlowMotion.blendFrames, .opticalFlow] {
            for comes in [true, false] {
                who.comes = comes
                // (Of the four moments between the sixth and the seventh picture, the two that are nearer to the one with somebody.)
                let engine = RenderEngine(media: Reel(Self.beat(30)) { _, c in Self.wall(c) }, subjects: who), p = project(way, speed: 0.2) { $0.effects = [Effect(id: "e", type: "cutout", params: ["feather": 0, "shrink": 0])] }
                let whole = try shot(p, engine, comes ? 30 : 25), a = try shot(p, engine, comes ? 28 : 27), b = try shot(p, engine, comes ? 29 : 26)
                func light(_ s: Shot, _ x: Range<Int>) -> Double { Double(x.reduce(0) { $0 + s.at($1, 135)[0] }) / Double(x.count) }
                let all = light(whole, 40..<200)
                #expect(all > 60 && abs(light(a, 40..<200) / all - 0.6) < 0.03 && abs(light(b, 40..<200) / all - 0.8) < 0.03, "\(way), \(comes): \(light(a, 40..<200)), \(light(b, 40..<200)) of \(all)")
                #expect(light(a, 280..<440) < 1 && light(b, 280..<440) < 1, "\(way), \(comes)")
            }
        }
    }
}
