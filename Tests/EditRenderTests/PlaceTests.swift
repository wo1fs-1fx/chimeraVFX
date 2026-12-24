@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import simd
import Testing

/// What expressions say about places in the frame, against where the renderer really puts things.
@Suite struct PlaceTests {
    let engine: RenderEngine
    init() { EffectLibrary.install(); engine = RenderEngine() }

    private func clip(_ id: ID, _ props: [String: Prop] = [:], start: Double = 0, parent: ID? = nil) -> Clip {
        var c = Clip(id: id, kind: .solid, name: id, start: start, duration: 4)
        c.props = props; c.parent = parent
        return c
    }
    private func project(_ clips: [Clip]) -> Project {
        var p = Project(id: "p", name: "P")
        p.comps[0].clips = clips; p.comps[0].width = 200; p.comps[0].height = 100
        return p
    }

    /// Moved, turned, skewed, scaled and hanging on each other, at several moments: the same place to a millionth of a pixel, and back.
    @Test func toCompIsWhereItIsDrawn() {
        var luck = SystemRandomNumberGenerator()
        func any(_ r: ClosedRange<Double>) -> Double { Double.random(in: r, using: &luck) }
        func point(_ r: ClosedRange<Double>) -> Prop { Prop(.point(Vec2(any(r), any(r))), keys: [Keyframe(0, .point(Vec2(any(r), any(r)))), Keyframe(3, .point(Vec2(any(r), any(r))))]) }
        for round in 0..<40 {
            func some() -> [String: Prop] { ["position": point(-300...300), "anchor": point(-50...50), "scale": point(20...250), "rotation": Prop(0, keys: [Keyframe(0, .number(any(-400...400))), Keyframe(2, .number(any(-400...400)))]), "skew": Prop(.number(any(-40...40)))] }
            let clips = [clip("a", some(), parent: "b"), clip("b", some(), start: 0.5, parent: "c"), clip("c", some()), clip("own", start: 0.25)], p = project(clips), e = Evaluator(project: p, comp: p.mainComp)
            let t = any(0.5...3), at = Vec2(any(-100...100), any(-100...100)), spec = ClipProps.position, own = clips[3]
            func ask(_ code: String) -> Vec2 { e.value(Prop(.point(.zero), expression: code), spec, clip: own, at: t - own.start, key: "own.position").point }
            for c in clips.prefix(3) {
                let m = Geometry.world(c, e, time: t) * SIMD4(at.x, at.y, 0, 1), there = ask("thisComp.layer('\(c.id)').toComp([\(at.x), \(at.y)])")
                #expect((there - Vec2(m.x, m.y)).length < 1e-6, "round \(round), \(c.id): \(there), drawn at \(m.x), \(m.y)")
                #expect((ask("var l = thisComp.layer('\(c.id)'); l.fromWorld(l.toWorld([\(at.x), \(at.y)]))") - at).length < 1e-6)
            }
            #expect(e.errors.isEmpty, "\(e.errors)")
        }
    }

    /// The far side of a clip turned with lookAt points at the place, wherever that is around it.
    @Test func lookAtTurnsTheRightWay() {
        for at in [SIMD3(100.0, 0, 0), SIMD3(0, 100, 0), SIMD3(0, -80, -30), SIMD3(40, 60, -200), SIMD3(-90, 20, 50), SIMD3(0, 0, -100), SIMD3(-10, -20, 400)] {
            let code = "lookAt([position[0], position[1], thisLayer.depth], [position[0] + \(at.x), position[1] + \(at.y), thisLayer.depth + \(at.z)])"
            let c = clip("a", ["position": Prop(.point(Vec2(30, -20))), "depth": 15, "rotationX": Prop(0, expression: code + "[0]"), "rotationY": Prop(0, expression: code + "[1]")]), p = project([c]), e = Evaluator(project: p, comp: p.mainComp)
            let m = Geometry.world(c, e, time: 1) * SIMD4(0, 0, -1, 0), way = simd_normalize(at)
            #expect(simd_length(SIMD3(m.x, m.y, m.z) - way) < 1e-9 && e.errors.isEmpty, "\(at): \(m) \(e.errors)")
        }
    }

    /// The effect that only holds values: the same picture, from the same place in the cache, and no effect for the engine to run.
    @Test func controlsCostNothing() throws {
        var c = clip("a", ["scale": 50, "color": Prop(.color(RGBA("#FF8000")!))])
        let bare = project([c])
        c.effects = [Effect(id: "e1", type: "controls")]
        c.effects[0].params = ["slider": Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 100)])]
        c.props["rotation"] = Prop(0, expression: "effect('Slider Control')('Slider')")
        var turned = bare
        turned.edit("main") { $0.clips[0].props["rotation"] = 50 }
        func bytes(_ p: Project, _ t: Double) throws -> [UInt8] { Shot(try engine.render(p, at: t).texture).data }
        #expect(try bytes(project([c]), 1) == bytes(turned, 1))
        #expect(try bytes(project([c]), 0) == bytes(bare, 0))
        // On an adjustment clip as well: nothing below it is drawn again.
        var a = Clip(id: "adj", kind: .adjustment, name: "adj", lane: 1, duration: 4)
        a.effects = c.effects
        #expect(try bytes(project([bare.mainComp.clips[0], a]), 1) == bytes(bare, 1))
        #expect(EffectRegistry.shared["controls"]?.onlyHolds == true && EffectLibrary.all.filter(\.onlyHolds).count == 1)
    }
}
