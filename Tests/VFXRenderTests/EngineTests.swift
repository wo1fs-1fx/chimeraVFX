import Foundation
import Metal
import Testing
@testable import VFXCore
@testable import VFXEffects
@testable import VFXRender

/// A media file made by the test: every picture is one color, and it counts what it is asked for.
final class TestReel: MediaSource, @unchecked Sendable {
    let lock = NSLock()
    /// The times it was asked for, and how large.
    private(set) var asked: [Double] = [], sides: [Int] = []
    var hasAlpha = false
    var missing = false
    /// Red, green, blue (0…255) at a time.
    var color: @Sendable (Double) -> (UInt8, UInt8, UInt8) = { _ in (255, 255, 255) }

    func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? {
        lock.lock(); defer { lock.unlock() }
        asked.append(time); sides.append(longSide)
        guard !missing else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 20, height: 10, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = GPU.shared.device.makeTexture(descriptor: d) else { return nil }
        let c = color(time)
        t.replace(region: MTLRegionMake2D(0, 0, 20, 10), mipmapLevel: 0, withBytes: [[UInt8]](repeating: [c.2, c.1, c.0, 255], count: 200).flatMap { $0 }, bytesPerRow: 80)
        var f = SourceFrame(planes: .rgba(t), width: 20, height: 10, identity: Int((time * 1000).rounded()) &* 31 &+ Int(c.0) &* 65536 &+ Int(c.1) &* 256 &+ Int(c.2))
        f.hasAlpha = hasAlpha
        return f
    }
    func forget() { lock.lock(); asked = []; sides = []; lock.unlock() }
}

/// The renderer under conditions the other tests don't have: caches that were filled by something else, jumps in time, transitions with
/// mattes, errors half way.
@Suite(.serialized) struct EngineTests {
    let engine: RenderEngine
    init() { EffectLibrary.install(); engine = RenderEngine() }

    /// A 200×100 project with clips built by the test.
    func project(_ clips: [Clip], width: Int = 200, height: Int = 100) -> Project {
        var p = Project(id: "t", name: "T", width: width, height: height, fps: 30)
        p.edit("main") { $0.clips = clips; $0.background = .black }
        return p
    }
    func solid(_ id: ID, _ color: String, lane: Int = 0, start: Double = 0, duration: Double = 4, _ props: [String: Prop] = [:]) -> Clip {
        var c = Clip(id: id, kind: .solid, name: id, lane: lane, start: start, duration: duration)
        c.props = props
        c.props["color"] = Prop(Value(stringLiteral: color))
        return c
    }
    func shot(_ p: Project, _ t: Double = 0, scale: Double = 1, transparent: Bool = false, fresh: Bool = false) throws -> Shot {
        let o = try (fresh ? RenderEngine() : engine).render(p, at: t, scale: scale, transparent: transparent)
        #expect(o.problems.isEmpty, "\(o.problems)")
        return Shot(o.texture)
    }

    // MARK: What clips look like

    @Test func generatorsFillTheirClip() throws {
        // As the library and add_generator make them: the solid that carries it has no color of its own.
        var g = Clip(id: "g", kind: .solid, duration: 4)
        g.props["color"] = Prop(.color(.clear))
        g.effects = [Effect(id: "e", type: "gradient")]
        let whole = try shot(project([g]))
        #expect(whole.at(20, 50) != [0, 0, 0, 255] && whole.at(150, 50) != [0, 0, 0, 255])
        // Its crop and masks give it a shape, whatever its color is.
        for color in [Value.color(.clear), nil, .color(.white)] {
            g.props = ["cropLeft": 50]
            g.props["color"] = color.map { Prop($0) }
            let half = try shot(project([g]))
            #expect(half.near(20, 50, [0, 0, 0, 255]) && half.near(150, 50, whole.at(150, 50)), "\(String(describing: color))")
        }
    }

    @Test func softEdgesOnlyWhereItIsCropped() throws {
        let s = try shot(project([solid("a", "#FFFFFF", ["cropRight": 50, "cropFeather": 50])]))
        #expect(s.near(10, 50, [255, 255, 255, 255]) && s.near(10, 3, [255, 255, 255, 255]), "\(s.at(10, 50))")
        // It fades out over 50 pixels on the side that was cut.
        #expect(s.near(75, 50, [128, 128, 128, 255], 6) && s.near(99, 50, [0, 0, 0, 255], 4))
        // Without a cut it fades all around.
        let all = try shot(project([solid("a", "#FFFFFF", ["cropFeather": 20])]))
        #expect(all.near(100, 50, [255, 255, 255, 255]) && all.at(3, 50)[0] < 60 && all.at(100, 3)[0] < 60)
    }

    @Test func imagesAreAskedForAsLargeAsTheyAreShown() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        func asked(_ w: Int, _ h: Int, _ fit: FitMode, _ props: [String: Prop] = [:]) throws -> Int {
            var k = Clip(id: "i", kind: .image, duration: 4)
            k.media = "m"; k.fit = fit; k.props = props
            var p = project([k])
            p.media = [MediaItem(id: "m", name: "M", kind: .image, path: "/m.png", width: w, height: h)]
            reel.forget()
            _ = try engine.render(p, at: 0)
            return reel.sides.max() ?? 0
        }
        #expect(try asked(4000, 3000, .none) >= 4000)
        // A tall page that fills the width: 200 wide, 2000 high.
        #expect(try (2000...2100).contains(asked(1000, 10000, .fill)))
        #expect(try (200...210).contains(asked(4000, 2000, .fit)))
        #expect(try (100...110).contains(asked(4000, 2000, .fit, ["scale": 50])))
    }

    @Test func stencilsReachPastTheirClip() throws {
        var b = solid("b", "#FFFFFF", lane: 1, ["scale": 50])
        b.blend = .stencil
        let s = try shot(project([solid("a", "#FF0000"), b]))
        #expect(s.near(100, 50, [255, 0, 0, 255]) && s.near(10, 10, [0, 0, 0, 255]) && s.near(55, 27, [255, 0, 0, 255]))
        // One that doesn't show at all keeps nothing.
        b.props["opacity"] = 0
        #expect(try shot(project([solid("a", "#FF0000"), b])).near(100, 50, [0, 0, 0, 255]))
        b.props["opacity"] = 50
        #expect(try shot(project([solid("a", "#FF0000"), b])).near(100, 50, [128, 0, 0, 255]))
    }

    @Test func adjustmentClipsHaveMattes() throws {
        var x = Clip(id: "x", kind: .adjustment, lane: 1, duration: 4)
        x.effects = [Effect(id: "e1", type: "invert")]
        x.matte = Matte(clip: "m")
        let below = solid("a", "#FFFFFF"), m = solid("m", "#808080", lane: 2, ["cropRight": 50])
        let s = try shot(project([below, x, m]))
        #expect(s.near(50, 50, [0, 0, 0, 255]) && s.near(150, 50, [255, 255, 255, 255]))
        x.matte = Matte(clip: "m", kind: .luma, inverted: true)
        let i = try shot(project([below, x, m]))
        #expect(i.near(50, 50, [128, 128, 128, 255]) && i.near(150, 50, [0, 0, 0, 255]))
        // Together with a blend mode and an opacity.
        x.matte = Matte(clip: "m"); x.blend = .multiply; x.props["opacity"] = 50
        let b = try shot(project([below, x, m]))
        #expect(b.near(50, 50, [128, 128, 128, 255]) && b.near(150, 50, [255, 255, 255, 255]))
    }

    @Test func nestedClipsThatFillTheFrameBlurLikeOthers() throws {
        var inner = Comp(id: "in", name: "In", width: 200, height: 100, fps: 30)
        inner.clips = [solid("w", "#FFFFFF")]
        var k = Clip(id: "n", kind: .comp, duration: 4)
        k.comp = "in"
        k.effects = [Effect(id: "e", type: "gaussianBlur", params: ["radius": 150])]
        var p = project([k])
        p.comps.append(inner)
        #expect(try shot(p).near(1, 50, [255, 255, 255, 255]))
        // An image that could be see-through, but isn't.
        let reel = TestReel()
        reel.hasAlpha = true
        var i = Clip(id: "i", kind: .image, duration: 4)
        i.media = "m"; i.effects = k.effects
        var q = project([i])
        q.media = [MediaItem(id: "m", name: "M", kind: .image, path: "/m.png", width: 200, height: 100)]
        #expect(Shot(try RenderEngine(media: reel).render(q, at: 0).texture).near(1, 50, [255, 255, 255, 255]))
    }

    @Test func adjustmentClipsLeaveTransparencyAlone() throws {
        var x = Clip(id: "x", kind: .adjustment, lane: 1, duration: 4)
        x.effects = [Effect(id: "e1", type: "invert")]
        x.blend = .multiply
        let s = try shot(project([solid("a", "#FFFFFF80"), x]), transparent: true)
        #expect(s.near(100, 50, [0, 0, 0, 128]), "\(s.at(100, 50))")
    }

    @Test func clipsHangOnClipsWithoutAPlace() throws {
        var b = solid("b", "#00FF00", lane: 1, ["scale": 50])
        b.parent = "x"
        let s = try shot(project([solid("a", "#FF0000"), b, Clip(id: "x", kind: .adjustment, lane: 2, duration: 4)]))
        #expect(s.near(100, 50, [0, 255, 0, 255]) && s.near(10, 10, [255, 0, 0, 255]))
    }

    @Test func masksGoOnAroundTitles() throws {
        // The outline reaches past the title's box. A mask that takes nothing away changes nothing, there either.
        var k = Clip(id: "t", kind: .text, duration: 4)
        k.props = ["text": "I", "size": 40, "strokeWidth": 16, "strokeColor": "#FF0000"]
        let plain = try shot(project([k]))
        k.masks = [Mask(id: "k", shape: .rectangle, inverted: true, props: ["center": Prop(.point(Vec2(-500, -500))), "size": Prop(.point(Vec2(10, 10)))])]
        #expect(zip(plain.data, try shot(project([k])).data).allSatisfy { abs(Int($0) - Int($1)) <= 1 })
        // The same for one that only an effect uses.
        k.effects = [Effect(id: "e", type: "invert")]
        k.effects[0].mask = "k"
        let part = try shot(project([k]))
        k.masks = []; k.effects[0].mask = nil
        #expect(zip(part.data, try shot(project([k])).data).allSatisfy { abs(Int($0) - Int($1)) <= 1 })
    }

    @Test func motionBlurStaysInPlace() throws {
        // 60 pixels in every frame, and the shutter is open all the time.
        var c = solid("a", "#FFFFFF", ["scale": 10])
        c.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-60, 0))), Keyframe(2.0 / 30, .point(Vec2(60, 0)))])
        c.motionBlur = true
        var p = project([c])
        p.edit("main") { $0.shutter = 360 }
        for draft in [false, true] {
            let s = Shot(try engine.render(p, at: 1.0 / 30, draft: draft).texture)
            var light = 0.0, sum = 0.0
            for y in 46..<54 { for x in 0..<200 { let v = Double(s.at(x, y)[0]); light += v; sum += v * (Double(x) + 0.5) } }
            #expect(abs(sum / light - 100) < 1, "\(sum / light)")
        }
    }

    @Test func nothingShowsAboveTheHorizon() throws {
        // A huge floor: the upper part of the frame looks over it, so it doesn't fill the frame.
        let c = solid("a", "#FFFFFF", ["scale": 5000, "rotationX": 80]), p = project([c]), e = Evaluator(project: p, comp: p.mainComp)
        let s = try shot(p), place = Geometry.placement(c, size: Vec2(200, 100), e, time: 0)
        #expect(s.near(100, 99, [255, 255, 255, 255]) != s.near(100, 0, [255, 255, 255, 255]))
        let sky = s.near(100, 0, [0, 0, 0, 255]) ? Vec2(0, -49) : Vec2(0, 49)
        #expect(place.unproject(sky) == nil && !place.covers(Vec2(200, 100)))
        #expect(!Stage.hits(sky, e, time: 0).contains("a") && Stage.hits(sky * -1, e, time: 0).contains("a"))
    }

    // MARK: Transitions and other times

    @Test func mattesLastThroughTransitions() throws {
        var a = solid("a", "#FFFFFF", duration: 2)
        a.matte = Matte(clip: "m")
        var b = solid("b", "#0000FF", start: 2, duration: 2)
        b.transitionIn = Transition(type: "crossfade", duration: 1, align: .center, ease: "linear")
        let p = project([a, b, solid("m", "#FFFFFF", lane: 1, duration: 2)])
        #expect(try shot(p, 1.75).near(100, 50, [191, 191, 255, 255], 5))
        #expect(try shot(p, 2.25).near(100, 50, [64, 64, 255, 255], 5))
    }

    @Test func mattesHaveTransitionsToo() throws {
        var a = solid("a", "#FFFFFF"), m = solid("m", "#FFFFFF", lane: 1, start: 1, duration: 2)
        a.matte = Matte(clip: "m")
        m.transitionIn = Transition(type: "crossfade", duration: 1, align: .start, ease: "linear")
        m.transitionOut = Transition(type: "crossfade", duration: 1, ease: "linear")
        // A clip that ends where the matte begins doesn't get into it.
        let p = project([a, m, solid("b", "#FF0000", lane: 1, duration: 1, ["scale": 20])])
        #expect(try shot(p, 1.5).near(100, 50, [128, 128, 128, 255], 5))
        #expect(try shot(p, 2.75).near(100, 50, [64, 64, 64, 255], 5))
    }

    @Test func clipsKeepTheirBlendModesInTransitions() throws {
        // Black over something with Screen can't be seen.
        var a = solid("a", "#000000", lane: 1, duration: 2)
        a.blend = .screen
        var b = solid("b", "#00FF00", lane: 1, start: 2, duration: 2)
        b.transitionIn = Transition(type: "crossfade", duration: 1, align: .center, ease: "linear")
        let p = project([solid("w", "#FF0000"), a, b])
        #expect(try shot(p, 1.4).near(100, 50, [255, 0, 0, 255]))
        #expect(try shot(p, 1.75).near(100, 50, [191, 64, 0, 255], 5))
        #expect(try shot(p, 2.4).near(100, 50, [26, 230, 0, 255], 5))
    }

    @Test func shortAdjustmentClipsComeAndGoAtOnce() throws {
        // It fades in and out over the same second, so half way a quarter of it shows, as with other clips.
        var x = Clip(id: "x", kind: .adjustment, lane: 1, duration: 1)
        x.effects = [Effect(id: "e1", type: "invert")]
        x.transitionIn = Transition(type: "crossfade", duration: 1, ease: "linear")
        x.transitionOut = Transition(type: "crossfade", duration: 1, ease: "linear")
        #expect(try shot(project([solid("a", "#FFFFFF"), x]), 0.5).near(100, 50, [191, 191, 191, 255], 5))
    }

    @Test func echoesUnderAnAdjustmentClipOnlyShowWhatIsBelow() throws {
        var x = Clip(id: "x", kind: .adjustment, lane: 1, start: 1, duration: 2)
        x.effects = [Effect(id: "e1", type: "gridRepeat", params: ["gap": 0])]
        let p = project([solid("a", "#000000"), x, solid("c", "#FFFFFF", lane: 2, duration: 1)])
        #expect(try shot(p, 1).near(100, 16, [0, 0, 0, 255]))
    }

    // MARK: Which picture

    /// Which picture of its source a clip shows: along its time remap with its expression, and backwards from the last one of its part.
    @Test func picturesFollowTheTime() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        // The color says which one it is.
        reel.color = { t in let n = Int((t * 30 + 0.01).rounded(.down)); return (UInt8(n % 16 * 16 + 8), UInt8(n / 16 % 16 * 16 + 8), 0) }
        /// The numbers of the pictures in ten frames.
        func shown(nested: Bool, _ change: (inout Clip) -> Void) throws -> [Int] {
            var c = Clip(id: "v", kind: .video, start: 1, duration: 1.0 / 3), p = project([])
            c.media = "m"; c.fit = .fill
            p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 8, width: 20, height: 10, fps: 30)]
            if nested {
                var inner = Comp(id: "in", name: "In", width: 200, height: 100, fps: 30)
                c.start = 0; c.duration = 8
                inner.clips = [c]
                p.comps.append(inner)
                c = Clip(id: "n", kind: .comp, start: 1, duration: 1.0 / 3)
                c.comp = "in"
            }
            change(&c)
            p.edit("main") { $0.clips = [c] }
            return try (0..<10).map { i in
                let o = try engine.render(p, at: FrameRate(30).time(ofFrame: 30 + i))
                #expect(o.problems.isEmpty)
                let x = Shot(o.texture).at(100, 50)
                return Int(x[0]) / 16 + Int(x[1]) / 16 * 16
            }
        }
        for nested in [false, true] {
            #expect(try shown(nested: nested) { $0.sourceIn = 2 } == Array(60..<70))
            #expect(try shown(nested: nested) { $0.sourceIn = 2; $0.reversed = true } == (60..<70).reversed())
            let loop = Prop(0, keys: [Keyframe(0, 1), Keyframe(0.1, 1.1)], expression: "loopOut('cycle')")
            #expect(try shown(nested: nested) { $0.props["timeRemap"] = loop } == [30, 31, 32, 30, 31, 32, 30, 31, 32, 30])
            #expect(try shown(nested: nested) { $0.props["timeRemap"] = Prop(0, expression: "value + 5"); $0.sourceIn = 1 } == Array(180..<190))
        }
    }

    // MARK: Caches

    @Test func roomForEffectsFollowsTheScale() throws {
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e1", type: "dropShadow", params: ["distance": 216, "angle": 90, "soft": 0, "opacity": 100, "color": "#FF0000"])]
        _ = try shot(project([k]))
        k.props["scale"] = 50
        #expect(try shot(project([k])).near(100, 80, [255, 0, 0, 255]))
    }

    @Test func problemsAreReportedEveryTime() throws {
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e1", type: "lut", params: ["file": "/nope.cube"])]
        let p = project([k]), a = try engine.render(p, at: 0).problems, b = try engine.render(p, at: 0.1).problems
        #expect(a["e1"] != nil && b["e1"] != nil)
    }

    @Test func aChangedEffectIsDrawnAnew() throws {
        func define(_ passes: [Pass], _ shader: String) { EffectRegistry.shared.register([EffectDef("t1", "T1", .stylize, about: "", params: [], passes: passes, animated: true, shader: shader)]) }
        var k = solid("a", "#FFFFFF")
        k.effects = [Effect(id: "e", type: "t1")]
        define([.run("effect")], "float4 effect(FX fx, P p) { return float4(1.0, 0.0, 0.0, 1.0); }")
        #expect(try shot(project([k])).near(100, 50, [255, 0, 0, 255]))
        define([.run("one"), .run("effect")], "float4 one(FX fx, P p) { return float4(0.0, 1.0, 0.0, 1.0); } float4 effect(FX fx, P p) { return fx.prev(); }")
        #expect(try shot(project([k])).near(100, 50, [0, 255, 0, 255]))
    }

    @Test func aFrameThatFailsLeavesNothingBehind() throws {
        var p = project([solid("a", "#FF0000")]), k = Clip(id: "k", kind: .comp, lane: 1, duration: 4)
        for i in 0..<14 {
            var c = Comp(id: "n\(i)", name: "N\(i)", width: 200, height: 100, fps: 30), inner = Clip(id: "i", kind: .comp, duration: 4)
            inner.comp = "n\(i + 1)"
            c.clips = i < 13 ? [inner] : [solid("w", "#00FF00")]
            p.comps.append(c)
        }
        k.comp = "n0"
        p.edit("main") { $0.clips.append(k) }
        _ = try? engine.render(p, at: 0)
        p.edit("main") { $0.clips.removeAll { $0.id == "k" } }
        #expect(try shot(p).near(100, 50, [255, 0, 0, 255]))
    }

    // MARK: Effects with memory

    @Test func trailsGoOnAfterASkippedFrame() throws {
        let reel = TestReel(), engine = RenderEngine(media: reel)
        var v = Clip(id: "v", kind: .video, duration: 8)
        v.media = "m"
        v.effects = [Effect(id: "e", type: "trails")]
        var p = project([v])
        p.media = [MediaItem(id: "m", name: "M", kind: .video, path: "/m.mov", duration: 8, width: 200, height: 100)]
        _ = try engine.render(p, at: 60.0 / 30)
        reel.forget()
        _ = try engine.render(p, at: 62.0 / 30)
        #expect(reel.asked.count < 10, "\(reel.asked.count)")
    }

    @Test func memoryStaysSmall() throws {
        // An animated radius changes the room around the picture in every frame.
        var k = solid("a", "#FFFFFF", ["scale": 60])
        k.effects = [Effect(id: "e", type: "gaussianBlur", params: ["radius": Prop(.number(0), keys: [Keyframe(0, 0), Keyframe(2, 100)])])]
        let p = project([k], width: 1920, height: 1080), before = engine.gpu.device.currentAllocatedSize
        for i in 0..<60 { _ = try engine.render(p, at: Double(i) / 30, scale: 0.5) }
        let grown = engine.gpu.device.currentAllocatedSize - before
        #expect(grown < 200 << 20, "\(grown >> 20) MB")
    }

    @Test func editsDontPileUpTrails() throws {
        var k = solid("a", "#FFFFFF", ["scale": 60])
        k.effects = [Effect(id: "e", type: "trails")]
        var p = project([k], width: 1920, height: 1080)
        _ = try engine.render(p, at: 0.2)
        let before = engine.gpu.device.currentAllocatedSize
        for i in 0..<30 {
            p.edit("main") { $0.markers = [Marker(id: "m", t: 1, name: "\(i)")] }
            _ = try engine.render(p, at: 0.2)
        }
        let grown = engine.gpu.device.currentAllocatedSize - before
        #expect(grown < 100 << 20, "\(grown >> 20) MB")
    }
}
