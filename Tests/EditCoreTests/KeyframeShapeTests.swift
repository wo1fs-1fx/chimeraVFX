@testable import EditCore
import Foundation
import Testing

/// The largest difference between two animations of the same length.
private func gap(_ a: Prop, _ b: Prop, path: Bool = false, from: Double = 0, to: Double) -> Double {
    var worst = 0.0
    for n in 0...400 {
        let t = from + (to - from) * Double(n) / 400
        let x: [Double] = a.keyed(at: t, path: path).components ?? [], y: [Double] = b.keyed(at: t, path: path).components ?? []
        for (p, q) in zip(x, y) { worst = max(worst, abs(p - q)) }
    }
    return worst
}

@Suite struct KeyframeShapeTests {
    private func ramp(_ ease: String? = nil) -> Prop {
        var p = Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 100)])
        if let ease, let c = Easing.named(ease) { p.setCurve(0, c, path: false) }
        return p
    }

    /// A keyframe added on a curve changes nothing about the curve.
    @Test func addingKeepsTheCurve() {
        for e in ["linear", "hold", "easyEase", "easeIn", "easeOut", "smooth", "snappy", "whip", "rush", "glide", "overshoot", "anticipate", "backInOut"] {
            for t in [0.1, 0.5, 1.0, 1.37, 1.9] {
                var p = ramp(e)
                let i = p.insertKey(t, path: false)
                #expect(i == 1 && p.keys.count == 3 && p.keys[1].t == t)
                // A handle can't reach further than its segment, so half a whip is only nearly the same.
                #expect(gap(p, ramp(e), to: 2) < (e == "whip" ? 3 : 0.02), "\(e) at \(t): off by \(gap(p, ramp(e), to: 2))")
            }
        }
        // Straight stays straight, a hold stays a hold.
        var p = ramp()
        p.insertKey(1, path: false)
        #expect(p.keys[1].into == .linear && p.keys[1].out == .linear && p.keys[1].v == .number(50))
        // On top of a keyframe nothing is added.
        #expect(p.insertKey(1.0004, path: false) == 1 && p.keys.count == 3)
    }

    /// Bounce, spring, steps… become keyframes with the same movement.
    @Test func bakingFunctions() {
        for (e, off) in [("bounce", 0.3), ("elastic", 3.0), ("spring", 1.0), ("wobble", 1.5), ("stutter", 0.3)] {
            var p = ramp(e)
            p.bakeCurve(0, path: false)
            #expect(p.keys.count > 3 && p.keys.count < 16, "\(e): \(p.keys.count) keyframes")
            #expect(p.keys.allSatisfy { $0.curve == nil })
            #expect(gap(p, ramp(e), to: 2) < off, "\(e): off by \(gap(p, ramp(e), to: 2))")
        }
        var s = ramp("steps")
        s.bakeCurve(0, path: false)
        #expect(s.keys.count == 7 && s.keys.dropLast().allSatisfy { $0.out == .hold })
        #expect(abs(s.keyed(at: 1.1, path: false).number - 50) < 0.01)
        var b = ramp("bounce")
        b.insertKey(0.9, path: false)
        #expect(gap(b, ramp("bounce"), to: 2) < 0.3)
    }

    @Test func addingBetweenSmoothOnes() {
        var p = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 50), Keyframe(2, 80), Keyframe(3, 40)])
        for i in p.keys.indices { p.setSide(i, into: .auto, out: .auto) }
        let before = p
        p.insertKey(1.4, path: false)
        #expect(gap(p, before, to: 3) < 0.01)
    }

    @Test func addingToColors() {
        var p = Prop(.color(.black), keys: [Keyframe(0, .color(RGBA(0.1, 0.2, 0.9))), Keyframe(1, .color(RGBA(1, 0.2, 0, 0.5)))])
        p.easyEase(0); p.easyEase(1)
        let before = p
        p.insertKey(0.3, path: false)
        #expect(gap(p, before, to: 1) < 1e-4)
        #expect(p.keys[1].intoEase.count == 4)
    }

    /// Before the first and after the last keyframe the value rests, also when a keyframe goes there.
    @Test func addingOutside() {
        var p = ramp("snappy")
        p.keys[1].outEase = [Ease(speed: 300, influence: 50)]; p.keys[1].out = .bezier
        let before = p
        #expect(p.insertKey(3, path: false) == 2)
        #expect(p.insertKey(-1, path: false) == 0)
        #expect(gap(p, before, from: -1, to: 3) < 1e-6)
        var q = Prop(7)
        #expect(q.insertKey(1, path: false) == 0 && q.keys == [Keyframe(1, 7)])
    }

    private var bent: Prop {
        var p = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(0, 0)), pathOut: Vec2(40, -160)), Keyframe(1, .point(Vec2(300, 0)), pathIn: Vec2(-60, -200)), Keyframe(2, .point(Vec2(500, 200)))])
        for i in 0..<3 { p.easyEase(i) }
        return p
    }

    @Test func addingOnPaths() {
        for t in [0.2, 0.5, 0.83, 1.5] {
            var p = bent
            p.insertKey(t, path: true)
            #expect(gap(p, bent, path: true, to: 2) < 0.6, "at \(t): off by \(gap(p, bent, path: true, to: 2))")
        }
        // Overshooting a straight path: the new keyframe lies past its end and the way back is the second half.
        var s = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(1, .point(Vec2(300, 400)))])
        if let c = Easing.named("overshoot") { s.setCurve(0, c, path: true) }
        let before = s
        s.insertKey(0.6, path: true)
        #expect(s.keys[1].v.point.x > 300)
        #expect(gap(s, before, path: true, to: 1) < 0.1)
    }

    /// Masks and tone curves blend by one 0…1 for each segment.
    @Test func addingToOutlines() {
        func box(_ s: Double) -> Value { .outline(Outline([PathPoint(Vec2(0, 0)), PathPoint(Vec2(s, 0)), PathPoint(Vec2(s, s))])) }
        var p = Prop(box(0), keys: [Keyframe(0, box(10)), Keyframe(1, box(90))])
        p.easyEase(0); p.easyEase(1)
        let before = p
        p.insertKey(0.3, path: false)
        for t in stride(from: 0.0, through: 1, by: 0.05) {
            let new = p.keyed(at: t, path: false).outline.points[1].p.x, old = before.keyed(at: t, path: false).outline.points[1].p.x
            #expect(abs(new - old) < 0.02)
        }
    }

    @Test func movingKeepsShapes() {
        var p = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 100), Keyframe(2, 100), Keyframe(3, 20)])
        for (i, e) in ["overshoot", "easyEase", "snappy"].enumerated() { if let c = Easing.named(e) { p.setCurve(i, c, path: false) } }
        // All of them, stretched to twice the time and half the size.
        let all = Dictionary(uniqueKeysWithValues: p.keys.enumerated().map { ($0, (t: $1.t * 2, v: Value.number($1.v.number / 2))) })
        let q = p.moving(all, tolerance: 0.01, path: false)
        for t in stride(from: 0.0, through: 3, by: 0.05) {
            let new = q.keyed(at: t * 2, path: false).number * 2, old = p.keyed(at: t, path: false).number
            #expect(abs(new - old) < 0.01)
        }
        // One onto another: that one is replaced.
        let r = p.moving([1: (t: 2.004, v: .number(70))], tolerance: 0.01, path: false)
        #expect(r.keys.map(\.t) == [0, 2.004, 3] && r.keys[1].v == .number(70))
        // One past another: both stay, in their new order.
        #expect(p.moving([1: (t: 2.5, v: .number(70))], tolerance: 0.01, path: false).keys.map(\.t) == [0, 2, 2.5, 3])
        // Copies leave the old ones where they are.
        #expect(p.moving([0: (t: 5, v: 0), 1: (t: 6, v: 100)], tolerance: 0.01, path: false, copying: true).keys.map(\.t) == [0, 1, 2, 3, 5, 6])
        // Moving nothing changes nothing.
        #expect(p.moving([1: (t: 1, v: 100)], tolerance: 0.01, path: false) == p)
    }

    @Test func handles() {
        for e in ["easyEase", "smooth", "snappy", "overshoot", "backInOut", "anticipate"] {
            guard case .bezier(let c)? = Easing.named(e)?.shape, let h = ramp(e).handles(of: 0, path: false) else { Issue.record("no handles for \(e)"); continue }
            let off: [Double] = [h.x1 - c.x1, h.y1 - c.y1, h.x2 - c.x2, h.y2 - c.y2]
            #expect(off.allSatisfy { abs($0) < 0.01 }, "\(e)")
            var p = ramp()
            p.setHandle(0, out: true, x: c.x1, y: c.y1, path: false)
            p.setHandle(0, out: false, x: c.x2, y: c.y2, path: false)
            #expect(gap(p, ramp(e), to: 2) < 0.02, "\(e)")
        }
        #expect(ramp("bounce").handles(of: 0, path: false) == nil && ramp("hold").handles(of: 0, path: false) == nil)
        // One dimension changes, the other keeps its line although the side has become a curve.
        var s = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(0, 0))), Keyframe(1, .point(Vec2(100, 50)))])
        s.setEase(0, into: false, dims: [0], speed: 0, influence: 80, path: false)
        let at = s.keyed(at: 0.3, path: false).point
        #expect(s.keys[0].out == .bezier && abs(at.y - 15) < 1e-6 && at.x < 20)
    }

    /// Between two that are the same nothing moves, but how it would is known: straight where both sides are linear, or the curve that waits.
    @Test func standingStill() {
        var p = Prop(100, keys: [Keyframe(0, 100), Keyframe(2, 100)])
        if let h = p.handles(of: 0, path: false) { #expect(abs(h.y1 - h.x1) < 1e-9 && abs(h.y2 - h.x2) < 1e-9) } else { Issue.record("no handles") }
        // Pulled apart it is a straight line.
        #expect(abs(p.moving([1: (t: 2, v: 0)], tolerance: 0.01, path: false).keyed(at: 0.5, path: false).number - 75) < 1e-6)
        // One side bent, the other still linear.
        p.setHandle(0, out: false, x: 0.4, y: 1, path: false)
        if let h = p.handles(of: 0, path: false) { #expect(abs(h.y1 - h.x1) < 1e-6 && abs(h.x2 - 0.4) < 1e-6 && h.y2 == 1) } else { Issue.record("no handles") }
        for e in ["easyEase", "whip", "overshoot"] {
            guard let c = Easing.named(e) else { continue }
            p.setCurve(0, c, path: false)
            #expect(abs(p.keyed(at: 0.7, path: false).number - 100) < 1e-6)
            let q = p.moving([1: (t: 2, v: 0)], tolerance: 0.01, path: false)
            #expect(abs(q.keyed(at: 0.7, path: false).number - 100 * (1 - c(0.35))) < 0.02, "\(e)")
        }
    }

    /// The curves of a value graph are the values that are rendered, on straight paths too.
    @Test func graphsAgree() {
        var p = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-300, 60))), Keyframe(0.8, .point(Vec2(0, 0))), Keyframe(2.6, .point(Vec2(40, -10))), Keyframe(3.3, .point(Vec2(420, -160)))])
        for (i, e) in ["overshoot", "bounce", "glide"].enumerated() { if let c = Easing.named(e) { p.setCurve(i, c, path: true) } }
        for i in 0..<3 { for d in 0..<2 {
            guard let c = p.component(i, d, path: true) else { Issue.record("no curve"); continue }
            for x in stride(from: 0.02, to: 1, by: 0.07) {
                let t = c.t0 + (c.t1 - c.t0) * x, v = p.keyed(at: t, path: true).point
                #expect(abs(c.value(at: t) - (d == 0 ? v.x : v.y)) < 1e-6)
            }
        } }
        #expect(bent.component(0, 0, path: true) == nil)
        // An outline that passes smoothly through a keyframe moves as its graph shows it, too.
        func box(_ s: Double) -> Value { .outline(Outline([PathPoint(Vec2(s, 0))])) }
        var o = Prop(box(0), keys: [Keyframe(0, box(0)), Keyframe(1, box(100)), Keyframe(2, box(300))])
        for i in 0..<3 { o.setSide(i, into: .auto, out: .auto) }
        for t in [0.2, 0.5, 0.9] {
            #expect(abs(o.keyed(at: t, path: false).outline.points[0].p.x - (o.component(0, 0, path: false)?.value(at: t) ?? 0) * 100) < 1e-6)
        }
        // The second way is one step higher than the first: from 1 to 2.
        for t in [1.0, 1.3, 1.8] {
            let up = (o.component(1, 0, path: false)?.value(at: t) ?? 0) - 1
            #expect(abs(o.keyed(at: t, path: false).outline.points[0].p.x - (100 + up * 200)) < 1e-6)
        }
        #expect(o.speed(at: 1, path: false)[0] > 0.9)
        // Two that are the same are a step, too, in the shape of the curve that waits there. What has no in between jumps.
        o.keys[1].v = box(0)
        if let e = Easing.named("overshoot") { o.setCurve(0, e, path: false) }
        if let c = o.component(0, 0, path: false) { #expect(c.v0 == 0 && c.v1 == 1 && c.value(at: 0.8) > 1) } else { Issue.record("no curve") }
        o.keys[1].v = .outline(Outline([PathPoint(.zero), PathPoint(Vec2(9, 9))]))
        #expect(o.component(0, 0, path: false)?.value(at: 0.9) == 0)
        // What only switches is a step.
        let s = Prop(false, keys: [Keyframe(0, false), Keyframe(1, true)])
        #expect(s.component(0, 0, path: false)?.value(at: 0.9) == 0 && s.component(0, 0, path: false)?.value(at: 1) == 1)
    }

    @Test func separating() {
        var p = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-300, 60))), Keyframe(0.8, .point(Vec2(0, 0))), Keyframe(2.6, .point(Vec2(40, -10))), Keyframe(3.3, .point(Vec2(420, -160)))])
        for (i, e) in ["overshoot", "linear", "easyEase"].enumerated() { if let c = Easing.named(e) { p.setCurve(i, c, path: true) } }
        var q = p
        q.setSplit(true)
        #expect(q.split && gapSplit(q, p, 3.3) < 1e-3)
        q.setSplit(false)
        #expect(!q.split && gap(q, p, path: true, to: 3.3) < 1e-3)
        // A bent path gets a keyframe where it turns around, and is followed closely.
        var b = bent
        b.setSplit(true)
        #expect(b.keys.count == 4 && gapSplit(b, bent, 2) < 1, "\(b.keys.count) keyframes, off by \(gapSplit(b, bent, 2))")
    }

    /// y on its own: x keeps its curve, whatever is done to the ease of y.
    @Test func oneDimension() {
        var p = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(0, 0))), Keyframe(1, .point(Vec2(100, 50))), Keyframe(3, .point(Vec2(-40, 90)))])
        if let c = Easing.named("glide") { p.setCurve(0, c, path: false) }
        p.setSide(1, into: .auto, out: .auto)
        func off(_ q: Prop, _ d: Int) -> Double { (0...60).map { n in let t = Double(n) / 20; return abs((q.keyed(at: t, path: false).components?[d] ?? 0) - (p.keyed(at: t, path: false).components?[d] ?? 0)) }.max() ?? 0 }
        for e in ["linear", "easyEase", "overshoot"] {
            guard let c = Easing.named(e), let h = c.handles else { continue }
            var q = p
            q.setCurve(0, c, path: false, dims: [1])
            #expect(off(q, 0) < 1e-6 && off(q, 1) > 1, "\(e)")
            if let g = q.handles(of: 0, path: false, dims: [1]) { #expect(abs(g.x1 - h.x1) < 1e-3 && abs(g.y1 - h.y1) < 1e-3 && abs(g.x2 - h.x2) < 1e-3 && abs(g.y2 - h.y2) < 1e-3, "\(e)") } else { Issue.record("no handles") }
        }
        var q = p
        q.setSides(1, .linear, path: false, dims: [1])
        #expect(off(q, 0) < 1e-6 && abs((q.keyed(at: 2, path: false).components?[1] ?? 0) - 70) < 0.5)
        // What only exists for a whole keyframe changes both.
        if let c = Easing.named("bounce") { q.setCurve(0, c, path: false, dims: [1]) }
        #expect(q.isFunction(0) && off(q, 0) > 1)
    }

    /// The largest distance between a position with separate x and y and one that moves along a path.
    private func gapSplit(_ a: Prop, _ b: Prop, _ to: Double) -> Double {
        var worst = 0.0
        for n in 0...300 {
            let t = to * Double(n) / 300, d: Vec2 = a.keyed(at: t, path: false).point - b.keyed(at: t, path: true).point
            worst = max(worst, d.length)
        }
        return worst
    }
}
