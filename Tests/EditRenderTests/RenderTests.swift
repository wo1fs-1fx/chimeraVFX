@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Metal
import Testing

/// Reads pixels of rendered frames.
struct Shot {
    let w: Int, h: Int, data: [UInt8]
    init(_ t: MTLTexture) {
        w = t.width; h = t.height
        var d = [UInt8](repeating: 0, count: w * h * 4)
        d.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: t.width * 4, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0) }
        data = d
    }
    /// Red, green, blue, alpha (0…255) at a pixel.
    func at(_ x: Int, _ y: Int) -> [Int] { let i = (y * w + x) * 4; return [Int(data[i + 2]), Int(data[i + 1]), Int(data[i]), Int(data[i + 3])] }
    func near(_ x: Int, _ y: Int, _ c: [Int], _ tolerance: Int = 3) -> Bool { zip(at(x, y), c).allSatisfy { abs($0 - $1) <= tolerance } }
}

@Suite(.serialized) struct RenderTests {
    let engine: RenderEngine
    init() { EffectLibrary.install(); engine = RenderEngine() }

    /// A 200×100 project with clips built by the test.
    func project(_ clips: [Clip], background: RGBA = .black) -> Project {
        var p = Project(id: "t", name: "T", width: 200, height: 100, fps: 30)
        p.edit("main") { $0.clips = clips; $0.background = background }
        return p
    }
    func solid(_ id: ID, _ color: String, lane: Int = 0, start: Double = 0, duration: Double = 4, _ props: [String: Prop] = [:]) -> Clip {
        var c = Clip(id: id, kind: .solid, name: id, lane: lane, start: start, duration: duration)
        c.props = props
        c.props["color"] = Prop(Value(stringLiteral: color))
        return c
    }
    func shot(_ p: Project, _ t: Double = 0, scale: Double = 1, transparent: Bool = false) throws -> Shot {
        let o = try engine.render(p, at: t, scale: scale, transparent: transparent)
        #expect(o.problems.isEmpty, "\(o.problems)")
        return Shot(o.texture)
    }

    @Test func solidsOpacityAndBackground() throws {
        let a = try shot(project([solid("a", "#204080")]))
        #expect(a.near(0, 0, [32, 64, 128, 255]) && a.near(199, 99, [32, 64, 128, 255]))
        let b = try shot(project([solid("a", "#FF0000", ["opacity": 50])], background: RGBA(0, 0, 1)))
        #expect(b.near(100, 50, [128, 0, 128, 255]))
        let c = try shot(project([]), 0, transparent: true)
        #expect(c.at(10, 10) == [0, 0, 0, 0])
    }

    @Test func placement() throws {
        // Half size, moved 50 right and 25 down: covers x 100…200, y 50…100.
        let s = try shot(project([solid("a", "#00FF00", ["scale": Prop(.point(Vec2(50, 50))), "position": Prop(.point(Vec2(50, 25)))])]))
        #expect(s.near(101, 51, [0, 255, 0, 255]) && s.near(198, 98, [0, 255, 0, 255]))
        #expect(s.near(98, 51, [0, 0, 0, 255]) && s.near(101, 48, [0, 0, 0, 255]))
        // A quarter turn: 100 wide and 200 high, so it leaves the sides empty.
        let r = try shot(project([solid("a", "#00FF00", ["rotation": 90])]))
        #expect(r.near(45, 50, [0, 0, 0, 255]) && r.near(55, 2, [0, 255, 0, 255]) && r.near(145, 97, [0, 255, 0, 255]) && r.near(155, 50, [0, 0, 0, 255]))
        // Clockwise: the right side of the clip ends up at the bottom.
        let e = Evaluator(project: project([]), comp: project([]).mainComp)
        var c = solid("a", "#fff", ["rotation": 90])
        let q = Geometry.placement(c, size: Vec2(200, 100), e, time: 0).project(Vec2(100, 0))!
        #expect(abs(q.x) < 1e-6 && abs(q.y - 100) < 1e-6)
        // Anchored at its left edge, it scales away from there.
        c = solid("a", "#fff", ["scale": 50, "anchor": Prop(.point(Vec2(-100, 0))), "position": Prop(.point(Vec2(-100, 0)))])
        let k = Geometry.placement(c, size: Vec2(200, 100), e, time: 0)
        #expect(k.project(Vec2(-100, 0))! == Vec2(-100, 0) && abs(k.project(Vec2(100, 0))!.x) < 1e-6)
    }

    @Test func lanesStackAndParentsCarry() throws {
        var top = solid("b", "#0000FF", lane: 1, ["scale": 20])
        var null = Clip(id: "n", kind: .null, name: "n", lane: 2, duration: 4)
        null.props["position"] = Prop(.point(Vec2(-60, 0)))
        top.parent = "n"
        let s = try shot(project([solid("a", "#FF0000"), top, null]))
        #expect(s.near(40, 50, [0, 0, 255, 255]) && s.near(100, 50, [255, 0, 0, 255]))
    }

    @Test func blendModes() throws {
        // Below (200, 100, 50), above (100, 150, 250).
        func f(_ m: BlendMode) throws -> [Int] {
            var b = solid("b", "#6496FA", lane: 1)
            b.blend = m
            return try shot(project([solid("a", "#C86432"), b])).at(100, 50)
        }
        func near(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= 2 } }
        #expect(near(try f(.normal), [100, 150, 250, 255]))
        #expect(near(try f(.multiply), [78, 59, 49, 255]))
        #expect(near(try f(.screen), [222, 191, 251, 255]))
        #expect(near(try f(.add), [255, 250, 255, 255]))
        #expect(near(try f(.difference), [100, 50, 200, 255]))
        #expect(near(try f(.darken), [100, 100, 50, 255]))
        #expect(near(try f(.lighten), [200, 150, 250, 255]))
        #expect(near(try f(.overlay), [188, 118, 98, 255]))
        #expect(near(try f(.subtract), [100, 0, 0, 255]))
        // Every mode gives real colors.
        for m in BlendMode.allCases { let c = try f(m); #expect(c.count == 4, "\(m)") }
    }

    @Test func cropAndMasks() throws {
        let c = try shot(project([solid("a", "#FFFFFF", ["cropLeft": 25, "cropTop": 50])]))
        #expect(c.near(48, 75, [0, 0, 0, 255]) && c.near(52, 75, [255, 255, 255, 255]) && c.near(100, 48, [0, 0, 0, 255]))
        var m = solid("a", "#FFFFFF")
        m.masks = [Mask(id: "k1", shape: .ellipse, props: ["center": Prop(.point(Vec2(50, 50))), "size": Prop(.point(Vec2(50, 100)))])]
        let s = try shot(project([m]))
        #expect(s.near(100, 50, [255, 255, 255, 255]) && s.near(52, 5, [0, 0, 0, 255]) && s.near(20, 50, [0, 0, 0, 255]))
        m.masks[0].inverted = true
        let i = try shot(project([m]))
        #expect(i.near(100, 50, [0, 0, 0, 255]) && i.near(20, 50, [255, 255, 255, 255]))
    }

    @Test func mattes() throws {
        var a = solid("a", "#FFFFFF")
        a.matte = Matte(clip: "m")
        let s = try shot(project([a, solid("m", "#808080", lane: 1, ["cropRight": 50])]))
        // The matte itself doesn't show; the clip shows only where it is.
        #expect(s.near(50, 50, [255, 255, 255, 255]) && s.near(150, 50, [0, 0, 0, 255]))
        a.matte = Matte(clip: "m", kind: .luma, inverted: true)
        let l = try shot(project([a, solid("m", "#404040", lane: 1)]))
        #expect(l.near(50, 50, [191, 191, 191, 255]))
    }

    @Test func transitionsMix() throws {
        var b = solid("b", "#0000FF", start: 2, duration: 2)
        b.transitionIn = Transition(type: "crossfade", duration: 1, align: .center, ease: "linear")
        let p = project([solid("a", "#FF0000", duration: 2), b])
        #expect(try shot(p, 1.4).near(100, 50, [255, 0, 0, 255]))
        #expect(try shot(p, 2.0).near(100, 50, [128, 0, 128, 255], 5))
        #expect(try shot(p, 1.75).near(100, 50, [191, 0, 64, 255], 5))
        #expect(try shot(p, 2.6).near(100, 50, [0, 0, 255, 255]))
        // At a free edge it brings the clip in from nothing.
        var c = solid("c", "#00FF00", lane: 1)
        c.transitionIn = Transition(type: "crossfade", duration: 1, ease: "linear")
        #expect(try shot(project([solid("a", "#FF0000"), c]), 0.5).near(100, 50, [128, 128, 0, 255], 5))
    }

    @Test func almostTheSameShapeFillsTheFrame() {
        // 854×480 isn't quite 16:9: it would leave a dark line above and below.
        for (w, h) in [(854.0, 480.0), (1366, 768), (426, 240), (848, 480), (720.6, 1280)] {
            let frame = w > h ? Vec2(1920, 1080) : Vec2(1080, 1920), s = Geometry.fitted(w, h, .fit, in: frame)
            #expect(s.x > frame.x - 1e-6 && s.y > frame.y - 1e-6 && s.x < frame.x * 1.01 && s.y < frame.y * 1.01, "\(w)×\(h): \(s)")
        }
        // Other shapes are shown whole.
        #expect(Geometry.fitted(1440, 1080, .fit, in: Vec2(1920, 1080)) == Vec2(1440, 1080) && Geometry.fitted(2048, 1080, .fit, in: Vec2(1920, 1080)).y < 1015)
    }

    /// Where a film begins and ends there is only one picture: a dip comes out of its color or ends in it, and light fades by itself. Over another
    /// clip that one takes part.
    @Test func transitionsFromAndToNothing() throws {
        func look(_ type: String, _ t: Double, _ params: [String: Prop] = [:], over: Bool = false) throws -> [Int] {
            var c = solid("c", "#336699", lane: 1)
            c.transitionIn = Transition(type: type, duration: 1, ease: "linear", params: params); c.transitionOut = c.transitionIn
            // (On average: snow is dark here and bright there.)
            let s = try shot(project((over ? [solid("a", "#FF0000")] : []) + [c]), t), row = (0..<190).map { s.at($0 + 5, 20) }
            return (0..<3).map { i in row.reduce(0) { $0 + $1[i] } / row.count }
        }
        let white: [String: Prop] = ["color": "#FFFFFF"], red = [255, 0, 0]
        for (t, over, want) in [(0, false, [255, 255, 255]), (3.99, false, [255, 255, 255]), (2, false, [51, 102, 153]), (0, true, red), (0.5, true, [255, 255, 255]), (3.5, true, [255, 255, 255]), (3.99, true, red)] {
            let c = try look("dipToColor", t, white, over: over)
            #expect(zip(c, want).allSatisfy { abs($0 - $1) < 12 }, "white at \(t)\(over ? " over red" : ""): \(c)")
        }
        for type in ["flashCut", "filmBurnCut", "warpSpeed", "staticBurst"] {
            let light = try [3.55, 3.75, 3.99].map { try look(type, $0).reduce(0, +) }
            #expect(light[0] > 200 && light[1] > 8 && light[2] < 25, "\(type) goes out like \(light)")
        }
        // A television that switches off has no second picture to switch on.
        #expect(try look("tubeOff", 3.8) == [0, 0, 0] && look("tubeOff", 0.2) == [0, 0, 0])
    }

    @Test func nestedCompositionsMatch() throws {
        var p = project([solid("a", "#336699", ["scale": 50, "position": Prop(.point(Vec2(30, 10)))])])
        let direct = try shot(p)
        var outer = Comp(id: "outer", name: "Outer", width: 200, height: 100, fps: 30)
        var k = Clip(id: "n", kind: .comp, duration: 4)
        k.comp = "main"
        outer.clips = [k]
        p.comps.append(outer)
        p.main = "outer"
        let nested = try shot(p)
        #expect(direct.data.elementsEqual(nested.data) || zip(direct.data, nested.data).allSatisfy { abs(Int($0) - Int($1)) <= 2 })
    }

    @Test func adjustmentClipsChangeWhatIsBelow() throws {
        var adj = Clip(id: "x", kind: .adjustment, lane: 1, duration: 4)
        adj.effects = [Effect(id: "e1", type: "gaussianBlur", params: ["radius": 200])]
        let p = project([solid("a", "#FFFFFF", ["cropRight": 50]), adj])
        let s = try shot(p)
        #expect(s.at(95, 50)[0] < 250 && s.at(105, 50)[0] > 5)
        // Clips above it are left alone.
        let q = try shot(project([solid("a", "#000000"), adj, solid("c", "#FFFFFF", lane: 2, ["cropRight": 50])]))
        #expect(q.near(90, 50, [255, 255, 255, 255]) && q.near(110, 50, [0, 0, 0, 255]))
    }

    @Test func feedbackLooksTheSameHoweverItIsReached() throws {
        var c = solid("a", "#FFFFFF", ["scale": 20])
        c.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-80, 0))), Keyframe(1, .point(Vec2(80, 0)))])
        var adj = Clip(id: "x", kind: .adjustment, lane: 1, duration: 4)
        adj.effects = [Effect(id: "e1", type: "trails", params: ["length": 0.6])]
        let p = project([c, adj])
        let jump = Shot(try RenderEngine().render(p, at: 20.0 / 30).texture)
        var last: Shot?
        for i in 0...20 { last = Shot(try engine.render(p, at: Double(i) / 30).texture) }
        let far = zip(jump.data, last!.data).map { abs(Int($0) - Int($1)) }.max()!
        #expect(far <= 3)
        // There is a trail behind it, brighter near the clip.
        #expect(jump.at(80, 50)[0] > 20 && jump.at(100, 50)[0] > jump.at(80, 50)[0], "\((40...130).filter { $0 % 10 == 0 }.map { jump.at($0, 50)[0] })")
    }

    @Test func motionBlurSpreadsWhatMoves() throws {
        var c = solid("a", "#FFFFFF", ["scale": 10])
        c.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-90, 0))), Keyframe(0.2, .point(Vec2(90, 0)))])
        let sharp = try shot(project([c]), 0.1)
        c.motionBlur = true
        let soft = try shot(project([c]), 0.1)
        #expect(sharp.near(100, 50, [255, 255, 255, 255]) && sharp.near(86, 50, [0, 0, 0, 255]))
        let m = soft.at(100, 50)[0], side = soft.at(88, 50)[0]
        #expect(m > 200 && side > 20 && side < 235, "\(m) \(side)")
        // The light is spread, not lost.
        let sum = (0..<200).reduce(0) { $0 + soft.at($1, 50)[0] }
        #expect(abs(sum - 20 * 255) < 700, "\(sum)")
    }

    @Test func effectsKeepTheirLookAtAnySize() throws {
        var c = solid("a", "#FFFFFF", ["cropRight": 50])
        c.effects = [Effect(id: "e1", type: "gaussianBlur", params: ["radius": 150])]
        let p = project([c])
        let full = try shot(p), half = try shot(p, scale: 0.5)
        for x in stride(from: 20, to: 180, by: 20) { #expect(abs(full.at(x, 50)[0] - half.at(x / 2, 25)[0]) < 10, "\(x)") }
    }

    /// The room beside an upright clip is filled up to the frame's edges, also when the clip is small, or was moved and turned.
    @Test func barsAreFilled() throws {
        var k = Clip(id: "k", kind: .comp, duration: 4)
        k.comp = "tall"
        func corners(_ props: [String: Prop]) throws -> [Int] {
            k.props = props
            var p = project([k]), tall = Comp(id: "tall", name: "Tall", width: 90, height: 160, fps: 30)
            tall.clips = [solid("a", "#FF8000")]
            p.comps.append(tall)
            let s = try shot(p)
            #expect(s.near(100 + Int(k.prop("position").value.point.x), 50, [255, 128, 0, 255]))
            return [(1, 1), (198, 1), (1, 98), (198, 98)].map { s.at($0.0, $0.1)[0] }
        }
        #expect(try corners([:]) == [0, 0, 0, 0])
        k.effects = [Effect(id: "e", type: "fillBars", params: ["light": 50])]
        let turned: [String: Prop] = ["scale": 60, "position": Prop(.point(Vec2(-60, 0))), "rotation": 20]
        for props in [[:], ["scale": 50], turned, ["cropBottom": 40], ["cropTop": 30, "cropLeft": 45], turned.merging(["cropRight": 40]) { $1 }] { #expect(try corners(props).allSatisfy { abs($0 - 128) < 6 }, "\(props.keys)") }
    }

    /// Bars are filled to the last corner, too, when a mask leaves only a part of the picture, even a small one far from the middle.
    @Test func theBarsOfAMaskedClip() throws {
        // A picture that is wide and flat: its copy is far wider than the frame.
        var k = Clip(id: "k", kind: .comp, duration: 2), wide = Comp(id: "wide", name: "Wide", width: 400, height: 60, fps: 30)
        k.comp = "wide"
        k.props["scale"] = 50
        k.effects = [Effect(id: "e", type: "fillBars", params: ["light": 100, "color": 100])]
        wide.clips = [solid("a", "#FF8000")]
        for (middle, size) in [(Vec2(50, 50), Vec2(50, 80)), (Vec2(12, 70), Vec2(6, 40)), (Vec2(97, 50), Vec2(4, 30))] {
            k.masks = [Mask(id: "m", shape: .ellipse, props: ["center": Prop(.point(middle)), "size": Prop(.point(size))])]
            var p = project([k])
            p.comps.append(wide)
            let s = try shot(p)
            for (x, y) in [(1, 1), (198, 1), (1, 98), (198, 98), (100, 2), (2, 50)] { #expect(s.near(x, y, [255, 128, 0, 255], 8), "mask at \(middle.x), \(x) \(y): \(s.at(x, y))") }
        }
    }

    /// A picture as large as the frame has bars once some of it is cut away.
    @Test func theBarsOfAPictureAsLargeAsTheFrame() throws {
        for (props, masks) in [(["cropLeft": 30, "cropRight": 35], []), (["cropTop": 40], []), ([:], [Mask(id: "m", shape: .ellipse, props: ["size": Prop(.point(Vec2(40, 60)))])])] as [([String: Prop], [Mask])] {
            var k = solid("k", "#FF8000", props)
            k.masks = masks
            #expect(try shot(project([k])).at(1, 1)[0] == 0)
            k.effects = [Effect(id: "e", type: "fillBars", params: ["light": 100, "color": 100])]
            let s = try shot(project([k]))
            for (x, y) in [(1, 1), (198, 1), (1, 98), (198, 98), (100, 60)] { #expect(s.near(x, y, [255, 128, 0, 255], 8), "\(props.keys) \(x) \(y): \(s.at(x, y))") }
        }
    }

    @Test func missingThingsAreReported() throws {
        var v = Clip(id: "v", kind: .video, duration: 2)
        v.media = "gone"
        var s = solid("s", "#FFFFFF", lane: 1)
        s.effects = [Effect(id: "e9", type: "nope")]
        s.props["rotation"] = Prop(0, expression: "this is not code")
        let o = try engine.render(project([v, s]), at: 0)
        #expect(o.problems["v"] != nil && o.problems["e9"] != nil && o.problems["s.rotation"] != nil)
    }

    @Test func cubeFiles() throws {
        let text = "TITLE \"Swap\"\nLUT_3D_SIZE 2\n0 0 0\n0 0 1\n0 1 0\n0 1 1\n1 0 0\n1 0 1\n1 1 0\n1 1 1\n"
        let c = try CubeFile(text)
        #expect(c.size == 2 && c.title == "Swap" && c.colors[1] == SIMD3(0, 0, 1))
        let one = try CubeFile("LUT_1D_SIZE 3\n0 0 0\n0.25 0.5 0.5\n1 1 1\n")
        #expect(one.size == 33 && abs(one.colors[16].x - 0.25) < 0.01 && abs(one.colors[16].y) < 1e-6)
        #expect(throws: CommandError.self) { try CubeFile("LUT_3D_SIZE 4\n0 0 0\n") }
    }
}
