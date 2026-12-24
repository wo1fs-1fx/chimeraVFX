@testable import ChimeraEditApp
import EditCore
import EditRender
import Foundation
import Testing

/// Numbers that look random and are the same every time.
private struct Dice {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func roll(_ a: Double, _ b: Double) -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return a + (b - a) * Double(state % 1_000_003) / 1_000_002
    }
    mutating func point(_ a: Double, _ b: Double) -> Vec2 { Vec2(roll(a, b), roll(a, b)) }
}

private func apart(_ a: Vec2?, _ b: Vec2?) -> Double { a.flatMap { a in b.map { (a - $0).length } } ?? .infinity }

/// Handles go where they are dragged: what is written into the properties and worked out again by the engine lands within half a
/// pixel, for turned, stretched, skewed and tilted clips inside turned, stretched and tilted parents.
struct HandleTests {
    /// A made-up clip; every third one is keyframed, two in three have a parent, half are tilted in space.
    private func scene(_ n: Int) -> (comp: Comp, clip: ID, dice: Dice) {
        var d = Dice(n + 1)
        var c = Comp(id: "main", name: "Main", width: n % 4 == 0 ? 1080 : 1920, height: n % 4 == 0 ? 1920 : 1080, fps: 30)
        func some(_ k: inout Clip, _ far: Double) {
            k.props["position"] = Prop(.point(d.point(-far, far)))
            k.props["scale"] = Prop(.point(Vec2(d.roll(40, 180), d.roll(40, 180))))
            k.props["rotation"] = Prop(.number(d.roll(-170, 170)))
            k.props["anchor"] = Prop(.point(d.point(-90, 90)))
            if n % 2 == 1 { k.props["rotationX"] = Prop(.number(d.roll(-38, 38))); k.props["rotationY"] = Prop(.number(d.roll(-38, 38))); k.props["depth"] = Prop(.number(d.roll(-250, 250))) }
            if n % 5 == 0 { k.props["skew"] = Prop(.number(d.roll(-20, 20))) }
        }
        var parent = Clip(id: "p", kind: .null, name: "Parent", lane: 1, start: 0, duration: 8)
        some(&parent, 160)
        var k = Clip(id: "k", kind: .shape, name: "Clip", lane: 2, start: 1, duration: 4)
        some(&k, 260)
        k.props["shapeSize"] = Prop(.point(d.point(150, 700)))
        // Shapes change their size; with an animated scale they are scaled like everything else.
        if n % 3 == 0 { for id in ["position", "scale", "rotation"] { let v = k.prop(id).value; k.props[id] = Prop(v, keys: [Keyframe(0, v), Keyframe(1.5, v), Keyframe(3, v)]) } }
        if n % 3 != 1 { k.parent = "p" }
        c.clips = [parent, k]
        return (c, "k", d)
    }

    private static let time = 2.5
    private func rig(_ c: Comp, _ id: ID) throws -> Rig {
        var p = Project(id: "test", name: "Test")
        p.mainComp = c
        let k = try #require(c.clip(id))
        return try #require(Rig(k, Evaluator(project: p, comp: c), time: HandleTests.time))
    }
    private func written(_ c: Comp, _ a: Rig, _ b: Rig, everywhere: Bool = false) throws -> Rig {
        var c = c
        c.place(a, b, at: HandleTests.time, everywhere: everywhere)
        return try rig(c, a.id)
    }

    @Test func sameAsTheEngine() throws {
        for n in 0..<120 {
            var (c, id, d) = scene(n)
            var p = Project(id: "test", name: "Test")
            p.mainComp = c
            let r = try rig(c, id), e = Evaluator(project: p, comp: c), k = try #require(c.clip(id)), there = try #require(Stage.placement(k, e, time: HandleTests.time))
            for _ in 0..<5 { let q = d.point(-300, 300); #expect(apart(r.picture.seen(q), there.project(q)) < 1e-6, "case \(n)") }
            c.clips = []
        }
    }

    @Test func movingAPointUnderThePointer() throws {
        for n in 0..<200 {
            var (c, id, d) = scene(n)
            let r = try rig(c, id), q = d.point(-200, 200), to = d.point(-500, 500)
            guard let m = r.moved(q, to: to) else { continue }
            #expect(apart(try written(c, r, m).picture.seen(q), to) < 0.5, "case \(n)")
            c.clips = []
        }
    }

    @Test func scalingToThePointer() throws {
        var tried = 0
        for n in 0..<200 {
            var (c, id, d) = scene(n)
            let r = try rig(c, id), corner = Vec2(r.high.x, r.low.y), far = Vec2(r.low.x, r.high.y), grow = d.roll(0.5, 1.7)
            for still in [nil, far] {
                let from = still ?? r.anchor, start = r.picture.seen(from)
                // Evenly: to a place on the line the corner moves along.
                let goal = r.resized(r.scale * grow, still: still)?.picture.seen(corner)
                if let goal, let s = r.scaled(corner, to: goal, still: still, .even) {
                    let w = try written(c, r, s), k = r.resizes ? w.size.x / r.size.x : 1
                    #expect(apart(w.picture.seen(corner * k), goal) < 0.5, "even, case \(n)")
                    #expect(apart(w.picture.seen(from * k), start) < 0.5, "even, what stays, case \(n)")
                    tried += 1
                }
                // Freely: anywhere on the clip's plane that doesn't turn it inside out.
                let any = Vec2(r.scale.x * grow, r.scale.y * d.roll(0.5, 1.7))
                if let goal = r.resized(any, still: still)?.picture.seen(corner), let s = r.scaled(corner, to: goal, still: still, .free) {
                    let w = try written(c, r, s), k = r.resizes ? Vec2(w.size.x / r.size.x, w.size.y / r.size.y) : Vec2(1, 1)
                    #expect(apart(w.picture.seen(Vec2(corner.x * k.x, corner.y * k.y)), goal) < 0.5, "free, case \(n)")
                    #expect(apart(w.picture.seen(Vec2(from.x * k.x, from.y * k.y)), start) < 0.5, "free, what stays, case \(n)")
                    tried += 1
                }
            }
            c.clips = []
        }
        #expect(tried > 600)
    }

    @Test func turningToThePointer() throws {
        for n in 0..<120 {
            var (c, id, d) = scene(n)
            let r = try rig(c, id), by = d.roll(-170, 170), hold = r.position + d.point(60, 200)
            var goal = r
            goal.rotation += by
            // The same distance and direction from the anchor, in the plane it turns in.
            let v = hold - r.position, a = by * .pi / 180, there = r.position + Vec2(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a))
            guard let f0 = r.ground.seen(hold), let f1 = r.ground.seen(there), let a0 = r.angle(to: f0), let a1 = r.angle(to: f1) else { continue }
            var t = r
            t.rotation += (a1 - a0).remainder(dividingBy: 360)
            let w = try written(c, r, t)
            for q in [r.low, r.high] { #expect(apart(w.picture.seen(q), goal.picture.seen(q)) < 0.5, "case \(n)") }
            c.clips = []
        }
    }

    /// One end of a line goes where it is dragged, the other one stays, also for turned and stretched lines within a parent.
    @Test func draggingAnEndOfALine() throws {
        var tried = 0
        for n in 0..<200 {
            var (c, id, d) = scene(n)
            let r = try rig(c, id), left = Vec2(r.low.x, r.anchor.y), right = Vec2(r.high.x, r.anchor.y), to = d.point(-400, 400)
            for (moves, stays) in [(right, left), (left, right)] {
                guard let h = r.picture.seen(stays), let s = r.spanned(moves, to: to, still: stays, at: h, exact: true) else { continue }
                let w = try written(c, r, s), k = r.resizes ? w.size.x / r.size.x : 1
                #expect(apart(w.picture.seen(Vec2(moves.x * k, moves.y)), to) < 0.5, "the end, case \(n)")
                #expect(apart(w.picture.seen(Vec2(stays.x * k, stays.y)), h) < 0.5, "what stays, case \(n)")
                tried += 1
            }
            c.clips = []
        }
        #expect(tried > 100)
    }

    @Test func movingTheAnchorLeavesThePicture() throws {
        for n in 0..<200 {
            var (c, id, d) = scene(n)
            let r = try rig(c, id), to = d.point(-250, 250), m = r.anchored(at: to), w = try written(c, r, m, everywhere: true)
            for q in [r.low, r.high, Vec2(r.high.x, r.low.y), Vec2(r.low.x, r.high.y)] { #expect(apart(w.picture.seen(q), r.picture.seen(q)) < 0.5, "case \(n)") }
            #expect((w.anchor - to).length < 1e-3)
            c.clips = []
        }
    }

    /// Lined up by what can be seen of them, a turned one by the box around it. What follows another selected one goes along with it.
    @MainActor @Test func liningUp() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [("a", -300.0, 40.0, 100.0), ("b", 10, -90, 60), ("c", 400, 10, 200), ("d", 0, 0, 30)].enumerated().map { i, x in
                .plain(x.0, 0, 6, .shape, lane: i + 1) { $0.props = ["position": Prop(.point(Vec2(x.1, x.2))), "shapeSize": Prop(.point(Vec2(x.3, 50)))] }
            }
            p.mainComp.clips[1].props["rotation"] = Prop(30)
            p.mainComp.clips[2].props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(2, .point(Vec2(800, 20)))])
            p.mainComp.clips[3].parent = "a"
        }
        m.player.seek(1)
        m.select(["a", "b", "c", "d"])
        func boxes() throws -> [StageBox] {
            try ["a", "b", "c"].map { id in
                let k = try #require(m.comp.clip(id)), r = try #require(Rig(k, m.evaluator, time: 1))
                return try #require(r.visible(m.evaluator, 1))
            }
        }
        let was = try boxes()
        m.lineUp(.left)
        let left = try boxes()
        #expect(left.allSatisfy { abs($0.low.x - was[0].low.x) < 0.01 } && zip(left, was).allSatisfy { abs($0.low.y - $1.low.y) < 0.01 && abs($0.size.x - $1.size.x) < 0.01 })
        #expect(m.comp.clip("d")?.prop("position").value.point == .zero && m.comp.clip("c")?.prop("position").keys.count == 3 && m.done.count == 1)
        m.lineUp(.middle)
        let level = try boxes()
        #expect(level.allSatisfy { abs($0.middle.y - level[0].middle.y) < 0.01 })
        m.undo(); m.undo()
        m.lineUp(.across)
        let b = try boxes()
        #expect(abs((b[1].low.x - b[0].high.x) - (b[2].low.x - b[1].high.x)) < 0.01 && apart(b[0].low, was[0].low) < 0.01 && apart(b[2].high, was[2].high) < 0.01)
        // Between two there is only one gap.
        m.select(["a", "b"])
        m.lineUp(.down)
        #expect(m.done.count == 1)
    }

    /// Back in the middle, with all keyframes of the position along.
    @MainActor @Test func centeringTheAnchorLeavesThePicture() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 6), .plain("s", 0, 6, .shape, lane: 1) { k in
            k.props["anchor"] = Prop(.point(Vec2(120, -80))); k.props["rotation"] = Prop(30); k.props["scale"] = Prop(.point(Vec2(150, 50)))
            k.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(2, .point(Vec2(200, 100)))])
        }] }
        m.select("s")
        func corners(_ t: Double) throws -> [Vec2] {
            let k = try #require(m.comp.clip("s"))
            return try #require(Rig(k, m.evaluator, time: t)?.corners)
        }
        let times = [0, 1.3, 5], before = try times.map(corners)
        m.player.seek(1)
        m.centerAnchor()
        #expect(m.comp.clip("s")?.prop("anchor").value.point == .zero && m.done.last?.name == "Center Anchor")
        for (t, was) in zip(times, before) { #expect(zip(try corners(t), was).allSatisfy { apart($0, $1) < 0.5 }, "\(t)") }
    }

    /// A clip that follows another one from now on, or a new null, or nothing any more, stays where it is: turned, stretched, skewed and
    /// tilted ones inside parents like that. What is animated stays at all times when the parent only turns and scales it.
    @MainActor @Test func followingLeavesThePicture() throws {
        for n in 0..<60 {
            let (c, id, _) = scene(n), m = try ModelBench.open { $0.mainComp = c }, t = HandleTests.time
            m.player.seek(t)
            m.select([id])
            func corners() throws -> [Vec2] { let k = try #require(m.comp.clip(id)); return try #require(Rig(k, m.evaluator, time: t)?.corners) }
            let old = try corners(), first = m.comp.clip(id)?.parent
            for step in 0..<3 {
                if step == 0 { m.follow(first == nil ? "p" : nil) } else if step == 1 { m.follow(first) } else { m.followNull() }
                for (a, b) in zip(try corners(), old) { #expect(apart(a, b) < 0.5, "case \(n), step \(step)") }
                m.select([id])
            }
            #expect(m.comp.clips.count == 3 && m.comp.clip(m.comp.clip(id)?.parent)?.kind == .null)
        }
        let ease = [Ease(speed: 0, influence: 60)]
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("p", 0, 6, .null, lane: 2) { $0.props = ["position": Prop(.point(Vec2(200, -80))), "rotation": Prop(.number(30)), "scale": Prop(.point(Vec2(50, 50)))] }, .plain("k", 0, 6, .shape, lane: 1) {
                $0.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-300, 40)), out: .bezier, outEase: ease, pathOut: Vec2(90, -200)), Keyframe(2, .point(Vec2(400, 100)), into: .bezier, intoEase: [Ease(speed: 220, influence: 40)])])
                $0.props["rotation"] = Prop(.number(0), keys: [Keyframe(0.5, .number(0)), Keyframe(3, .number(720))])
                $0.props["scale"] = Prop(.point(Vec2(100, 100)), keys: [Keyframe(0, .point(Vec2(20, 20))), Keyframe(1, .point(Vec2(120, 90)))])
            }]
        }
        m.player.seek(1.2)
        m.select(["k"])
        let times = [0, 0.4, 0.9, 1.2, 1.7, 2.6, 4]
        func way() -> [[Vec2]] { times.map { t in m.comp.clip("k").flatMap { Rig($0, m.evaluator, time: t)?.corners } ?? [] } }
        let old = way(), before = m.comp.clip("k")
        for up in ["p", nil] {
            m.follow(up)
            for (t, (a, b)) in zip(times, zip(way(), old)) { #expect(a.count == 4 && zip(a, b).allSatisfy { apart($0, $1) < 0.5 }, "at \(t)") }
        }
        #expect(m.comp.clip("k")?.prop("rotation").keys.map(\.v.number) == before?.prop("rotation").keys.map(\.v.number))
    }

    @Test func viewAndFrame() {
        let m = StageMap(frame: CGRect(x: 31.5, y: 12, width: 640, height: 360), size: Vec2(1920, 1080))
        #expect(m.view(.zero) == ViewPoint(351.5, 192))
        #expect((m.stage(m.view(Vec2(-812.5, 333))) - Vec2(-812.5, 333)).length < 1e-9)
    }
}
