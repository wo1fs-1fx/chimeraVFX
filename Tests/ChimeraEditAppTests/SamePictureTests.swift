@testable import ChimeraEditApp
import CoreGraphics
import EditCore
import EditRender
import Foundation
import Testing

/// Cutting a clip, nesting clips and switching time remap on only arrange things anew: every frame looks as before.
@MainActor @Suite(.serialized)
struct SamePictureTests {
    private static let engine = RenderEngine()

    /// How far two pictures are apart: the worst value, and the mean of all.
    private func difference(_ a: Project, _ b: Project, _ t: Double) throws -> (worst: Int, mean: Double) {
        func bytes(_ p: Project) throws -> Data {
            let r = try Self.engine.image(p, at: t, scale: 0.25)
            #expect(r.problems.isEmpty, "\(r.problems)")
            return try #require(r.image.dataProvider?.data as Data?)
        }
        let x = try bytes(a), y = try bytes(b)
        try #require(x.count == y.count)
        var worst = 0, sum = 0
        for (i, j) in zip(x, y) where i != j { let d = abs(Int(i) - Int(j)); worst = max(worst, d); sum += d }
        return (worst, Double(sum) / Double(max(1, x.count)))
    }

    /// Colors on the main lane, moving shapes and texts over them, with keyframes, masks, parents and mattes.
    private func fill(_ p: inout Project, _ d: inout Chance) {
        var c = p.mainComp, t = 0.0
        for i in 0..<3 {
            let long = c.snapToFrame(d.roll(1.5, 3))
            c.clips.append(.plain("a\(i)", t, t + long) { k in
                k.props["color"] = Prop(.color(RGBA(d.roll(0, 1), d.roll(0, 1), d.roll(0, 1))))
                k.props["opacity"] = Prop(.number(100), keys: [Keyframe(0, .number(40)), Keyframe(long, .number(100))])
                if i > 0, d.chance(0.5) { k.transitionIn = Transition(type: "crossfade", duration: 0.4) }
            })
            t = c.snapToFrame(t + long)
        }
        for i in 0..<4 {
            let a = c.snapToFrame(d.roll(0, t - 1.5)), long = c.snapToFrame(d.roll(1, min(4, t - a)))
            c.clips.append(.plain("b\(i)", a, a + long, i % 2 == 0 ? .shape : .text, lane: 1 + i) { k in
                func place() -> Value { .point(Vec2(d.roll(-400, 400), d.roll(-200, 200))) }
                k.props["position"] = Prop(place(), keys: [Keyframe(0, place()), Keyframe(long * 0.6, place())])
                k.props["rotation"] = Prop(.number(d.roll(-90, 90)))
                k.props["scale"] = Prop(.point(Vec2(100, 100)), keys: [Keyframe(long * 0.2, .point(Vec2(60, 60))), Keyframe(long, .point(Vec2(140, 140)))])
                if d.chance(0.4) { k.effects = [Effect(id: "e\(i)", type: ModelBench.effect)] }
                if d.chance(0.3) { k.masks = [Mask(id: "k\(i)")] }
                if i == 1, d.chance(0.6) { k.parent = "b0" }
                if i == 3, d.chance(0.6) { k.matte = Matte(clip: "b2") }
            })
        }
        p.mainComp = c
    }

    /// What moves by itself, holds pictures or leaves trails goes on through a cut, in copies too. (All effects with RV_FUZZ.)
    @Test func effectsGoOnThroughACut() throws {
        _ = ModelBench.home
        let some = ["strobe", "hueCycle", "plasma", "filmGrain", "wave", "trails", "echo", "videoFeedback", "camcorder", "stopMotion", "dust", "tvStatic"]
        // (These show how far the clip is, or that it ends.)
        let byLength = ["homeMovie", "desktopWindow", "cyberHud"]
        for def in EffectRegistry.shared.all where def.kind == .filter || def.kind == .generator {
            guard !def.custom, some.contains(def.id) || (ModelFuzzTests.more > 1 && !byLength.contains(def.id)) else { continue }
            var p = Project(id: "p", name: "P", width: 640, height: 360, fps: 30), inner = Comp(id: "inner", name: "Inner", width: 640, height: 360, fps: 30)
            inner.clips = [.plain("i1", 0, 6) { $0.props["color"] = Prop(.color(RGBA(0.2, 0.3, 0.7))) },
                           .plain("i2", 0, 6, .shape, lane: 1) { $0.props["position"] = Prop(.point(Vec2(-300, 0)), keys: [Keyframe(0, .point(Vec2(-300, 0))), Keyframe(6, .point(Vec2(300, 80)))]) }]
            p.comps.append(inner)
            p.mainComp.clips = [.plain("a", 0, 6, .comp) { $0.comp = "inner"; $0.effects = [Effect(id: "e", type: def.id)] }]
            p.counter = 100
            var q = p
            Timeline.blade("a", at: 2.5, comp: p.main, in: &q)
            Timeline.blade(q.mainComp.clips[1].id, at: 3.5, comp: p.main, in: &q)
            // The effect's own chance isn't that of the copies, but both halves of a copy share it.
            for t in [2.6, 4] {
                let x = try difference(p, q, t)
                #expect(x.worst <= 6, "\(def.id) at \(t): up to \(x.worst), \(x.mean) on average")
            }
            // A still begins with what was there. (It has no past to look back to.)
            guard case .none = def.memory else { continue }
            q = p
            var still = Evaluator(project: p, comp: p.mainComp).still(p.mainComp.clips[0], at: 2.5)
            still.start = 2.5; still.duration = 1
            q.mainComp.clips = [still]
            let x = try difference(p, q, 2.5)
            #expect(x.worst <= 6, "a still with \(def.id): up to \(x.worst), \(x.mean) on average")
        }
    }

    @Test(arguments: 0..<8) func arrangedAnew(_ seed: Int) throws {
        var d = Chance(seed)
        let m = try ModelBench.open("Same") { fill(&$0, &d) }, was = m.project!, long = m.comp.duration
        func same(_ what: String) throws {
            for _ in 0..<4 {
                let t = m.comp.snapToFrame(d.roll(0, long - 0.1)), x = try difference(was, m.project!, t)
                // (What is see-through and nested is rounded once more.)
                #expect(x.worst <= 6 && x.mean < 1, "\(what): at \(t) up to \(x.worst), \(x.mean) on average")
            }
        }
        // (A transition that is cut in two is another one.)
        let calm = { (t: Double) in !Timeline.transitions(m.comp).contains { t > $0.start - 0.05 && t < $0.end + 0.05 } }
        for _ in 0..<3 {
            var t = 0.0
            repeat { t = d.roll(0.1, long - 0.1) } while !calm(t)
            m.player.seek(t)
            m.clearSelection()
            m.split(all: true)
        }
        try same("cut")
        // From some lane up, or the main lane with all that lies over it.
        let from = d.roll(4)
        m.select(Set(m.comp.clips.filter { $0.lane >= from }.map(\.id)))
        m.nest()
        try same("nested from lane \(from)")
        m.remapTime(m.lead!)
        try same("with a time remap")
        m.enter(m.clip!.comp!)
        m.player.seek(d.roll(0.2, max(0.3, m.comp.duration - 0.2)))
        if calm(m.player.time) { m.split(all: true) }
        m.leave(to: 0)
        try same("cut inside")
    }
}
