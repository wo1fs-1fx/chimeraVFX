@testable import EditCore
import Foundation
import Testing

/// Random animations and random edits to them, the same ones every time: what an edit doesn't mean to change has to look as it did.
/// `RV_FUZZ=50` tries fifty times as many.
@Suite struct AnimationFuzzTests {
    typealias Dice = ExpressionFuzzTests.Dice
    private let more = ExpressionFuzzTests.more
    private static let curves = Easing.all.filter { $0.id != "hold" }
    /// Those that stay between the two keyframes.
    private static let plain = curves.filter { c in (0...50).allSatisfy { (-1e-9...1 + 1e-9).contains(c(Double($0) / 50)) } }

    /// A setting with its animation, and how far apart two of its values can be and still count as the same.
    private struct Case {
        var spec: ParamSpec, prop: Prop
        var path: Bool { prop.followsPath(spec) }
        var loose = false
    }

    private func value(_ s: ParamSpec, _ d: inout Dice) -> Value {
        func n(_ a: Double, _ b: Double) -> Double { ((a + (b - a) * Double(d.upTo(1001)) / 1000) * 100).rounded() / 100 }
        switch s.kind {
        case .point: return .point(Vec2(n(-900, 900), n(-900, 900)))
        case .color: return .color(RGBA(n(0, 1), n(0, 1), n(0, 1), n(0, 1)))
        case .text: return .text(d.pick(["A", "B", "Hello", "#FF00AA"]))
        case .choice: return .text(d.pick(s.options).id)
        case .toggle: return .bool(d.chance(0.5))
        case .outline: return .outline(Outline([PathPoint(Vec2(n(-9, 9), 0)), PathPoint(Vec2(9, n(-9, 9))), PathPoint(Vec2(0, 9))]))
        default: return .number(n(max(-500, s.range?.lowerBound ?? -500), min(500, s.range?.upperBound ?? 500)))
        }
    }

    private static let specs: [ParamSpec] = [ClipProps.position, ClipProps.position, ClipProps.position, ClipProps.scale, ClipProps.rotation, ClipProps.rotation, ClipProps.opacity, .color("c", "C", "#000000"), .integer("n", "N", 3, 1...8),
                                             ClipProps.text[0], .choice("m", "M", "a", [("a", "A"), ("b", "B"), ("c", "C")]), .toggle("s", "S", false), ParamSpec(id: "o", name: "O", kind: .outline, def: .outline(Outline([])))]

    /// An animation as people and agents make them: all kinds of keyframes, sides, curves and paths.
    private func make(_ d: inout Dice, _ r: FrameRate, only: ((ParamSpec) -> Bool)? = nil) -> Case {
        let s = d.pick(only.map { AnimationFuzzTests.specs.filter($0) } ?? AnimationFuzzTests.specs), count = d.pick([1, 2, 2, 3, 3, 4, 6])
        var frame = d.pick([-12, 0, 0, 3]), keys: [Keyframe] = []
        // Past the end of a bent path it goes straight on; no keyframe there can keep both. Outlines count in 0…1 on the way to the next.
        let bent = s.isPosition && d.chance(0.5), still = bent || s.kind == .outline
        for i in 0..<count {
            func ease() -> [Ease] { (0..<(s.isPosition ? 2 : 4)).map { _ in Ease(speed: still ? 0 : Double(d.upTo(2000) - 1000) * (s.kind == .color ? 0.002 : 1), influence: d.pick([0.1, 10, 33.33, 50, 75, 100])) } }
            var k = Keyframe(r.time(ofFrame: frame), i > 0 && d.chance(0.15) ? keys[i - 1].v : value(s, &d))
            k.into = d.pick([.linear, .linear, .bezier, .bezier, .auto]); k.out = d.pick([.linear, .linear, .bezier, .bezier, .auto, .hold])
            if k.into == .bezier { k.intoEase = ease() }
            if k.out == .bezier { k.outEase = ease() }
            if bent { k.pathIn = value(s, &d).point * 0.3; k.pathOut = d.chance(0.5) ? k.pathIn! * -1 : value(s, &d).point * 0.3 }
            keys.append(k)
            frame += d.pick([1, 2, 5, 12, 30, 77])
        }
        var c = Case(spec: s, prop: Prop(value(s, &d), keys: keys))
        if s.isPosition {
            if !bent, d.chance(0.5) { c.prop.split = true } else { for i in c.prop.keys.indices { c.prop.keys[i].intoEase = Array(c.prop.keys[i].intoEase.prefix(1)); c.prop.keys[i].outEase = Array(c.prop.keys[i].outEase.prefix(1)) } }
        } else if let n = keys[0].v.components?.count { for i in c.prop.keys.indices { c.prop.keys[i].intoEase = Array(c.prop.keys[i].intoEase.prefix(n)); c.prop.keys[i].outEase = Array(c.prop.keys[i].outEase.prefix(n)) } }
        for i in 0..<max(0, count - 1) where d.chance(0.3) {
            let e = d.pick(bent ? AnimationFuzzTests.plain : AnimationFuzzTests.curves)
            c.prop.setCurve(i, e, path: c.path)
            if case .function = e.shape { c.loose = true }
        }
        return c
    }

    /// How far apart two values are, compared with how far the animation goes.
    private func apart(_ a: Value, _ b: Value, _ size: Double) -> Double {
        if let x = a.components, let y = b.components, x.count == y.count { return zip(x, y).map { abs($0 - $1) }.max()! / max(1e-9, size) }
        if case .outline(let x) = a, case .outline(let y) = b, x.points.count == y.points.count { return zip(x.points, y.points).map { ($0.p - $1.p).length }.max() ?? 0 }
        return a == b ? 0 : 1
    }
    /// The way it goes altogether.
    private func size(_ c: Case) -> Double {
        let v = c.prop.keys.map(\.v) + [c.prop.value] + times(c, FrameRate(30)).map { c.prop.keyed(at: $0, path: c.path) }
        return max(1, v.compactMap { $0.components }.flatMap { $0 }.map(abs).max() ?? 1)
    }
    private func times(_ c: Case, _ r: FrameRate) -> [Double] {
        guard let a = c.prop.keys.first?.t, let b = c.prop.keys.last?.t else { return [0, 1] }
        let from = r.nearestFrame(a) - 2, to = r.nearestFrame(b) + 2
        return (from...to).map { r.time(ofFrame: $0) }
    }
    /// True when the two handles of a segment pass each other: then none of its halves can be drawn exactly.
    private func overlaps(_ c: Case) -> Bool {
        c.prop.keys.indices.dropLast().contains { i in zip(c.prop.eases(i, into: false, path: c.path), c.prop.eases(i + 1, into: true, path: c.path)).contains { $0.influence + $1.influence > 100.001 } }
    }
    private func words(_ c: Case) -> String { "\(c.spec.name)\(c.prop.split ? " (x and y)" : ""): \(JSON.from(c.prop).string())" }

    // MARK: Values

    /// Every animation gives a value of the right kind inside its range at any time, the exact ones at its keyframes, and no jumps between.
    @Test func valuesAreSound() {
        var d = Dice(3)
        let r = FrameRate(30), e = Evaluator(project: Project(id: "p", name: "P"), comp: Comp(id: "main", name: "Main")), clip = Clip(id: "c", kind: .solid)
        for _ in 0..<(150 * more) {
            let c = make(&d, r), wide = size(c)
            for k in c.prop.keys { #expect(apart(c.prop.keyed(at: k.t, path: c.path), k.v, wide) < 1e-9, "at \(k.t): \(c.prop.keyed(at: k.t, path: c.path)), \(words(c))") }
            for t in times(c, r) + [-1e9, 1e9, .infinity] {
                let v = e.value(c.prop, c.spec, clip: clip, at: t, key: "k")
                #expect(c.spec.coerce(v) == v, "\(v) at \(t), \(words(c))")
                if let n = v.components, let s = c.spec.range { #expect(n.allSatisfy { s.contains($0) }, "\(v) at \(t), \(words(c))") }
            }
            // A thousandth of a frame further on nothing has gone far: at most as far as the speed says, twice.
            guard c.prop.keys[0].v.components != nil, !c.loose else { continue }
            for t in times(c, r) {
                guard let i = c.prop.segment(at: t), c.prop.keys[i].out != .hold, c.prop.keys[i + 1].t - t > 1e-3 else { continue }
                let h = 1e-5, a = c.prop.keyed(at: t, path: c.path), b = c.prop.keyed(at: t + h, path: c.path), v = c.prop.speed(at: t + h / 2, path: c.path).map(abs).max() ?? 0
                // Curves with full influence on both sides stand upright in the middle: there the way is short, but the speed has no limit.
                #expect(apart(a, b, 1) <= max(2 * v * h, wide * 0.05), "\(a) to \(b) at \(t), speed \(v), \(words(c))")
            }
        }
    }

    // MARK: Edits that keep the look

    /// Adding a keyframe with the value that shows changes nothing, wherever it is.
    @Test func addingKeepsTheRest() {
        var d = Dice(4)
        let r = FrameRate(30)
        for _ in 0..<(150 * more) {
            let c = make(&d, r), all = times(c, r), wide = size(c)
            if overlaps(c) { continue }
            var q = c
            for _ in 0..<(1 + d.upTo(3)) { q.prop.insertKey(d.pick(all), path: c.path) }
            for (a, b) in zip(q.prop.keys, q.prop.keys.dropFirst()) { #expect(a.t < b.t) }
            for t in all {
                let x = apart(q.prop.keyed(at: t, path: c.path), c.prop.keyed(at: t, path: c.path), wide)
                #expect(x < (c.loose ? 0.05 : 0.004), "at \(t): \(q.prop.keyed(at: t, path: c.path)), was \(c.prop.keyed(at: t, path: c.path)); \(words(c)) became \(words(q))")
            }
        }
        // The strongest ready-made curves can't be cut exactly, but nearly.
        for e in AnimationFuzzTests.curves {
            var p = Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 100)]), worst = 0.0
            p.setCurve(0, e, path: false)
            for n in 1..<20 {
                var q = p
                q.insertKey(Double(n) / 10, path: false)
                for t in stride(from: 0.0, through: 2, by: 0.02) { worst = max(worst, abs(q.keyed(at: t, path: false).number - p.keyed(at: t, path: false).number)) }
            }
            #expect(worst < 5, "\(e.name): off by \(worst) %")
        }
    }

    /// Backwards twice is as before, and once is the mirror image. (Holds are not: the later value now stays until the earlier one.)
    @Test func backwardsAndBack() {
        var d = Dice(5)
        let r = FrameRate(30)
        for _ in 0..<(150 * more) {
            let c = make(&d, r), wide = size(c), a = c.prop.keys[0].t, b = c.prop.keys.last!.t
            var q = c.prop
            q.reverseKeys(path: c.path)
            let blends = c.prop.keys.allSatisfy { $0.out != .hold } && zip(c.prop.keys, c.prop.keys.dropFirst()).allSatisfy { $0.v.blends(with: $1.v) }
            for t in times(c, r) where blends && !c.loose { #expect(apart(q.keyed(at: a + b - t, path: c.path), c.prop.keyed(at: t, path: c.path), wide) < 1e-6, "at \(t): \(q.keyed(at: a + b - t, path: c.path)), not \(c.prop.keyed(at: t, path: c.path)); \(words(c))") }
            q.reverseKeys(path: c.path)
            for t in times(c, r) { #expect(apart(q.keyed(at: t, path: c.path), c.prop.keyed(at: t, path: c.path), wide) < 1e-6, "twice, at \(t): \(q.keyed(at: t, path: c.path)), was \(c.prop.keyed(at: t, path: c.path)); \(words(c))") }
        }
    }

    /// Longer or shorter, it does the same at another speed; and a file gives back what was saved.
    @Test func stretchedAndSaved() throws {
        var d = Dice(6)
        for _ in 0..<(150 * more) {
            let r = FrameRate(d.pick([23.976, 24, 25, 29.97, 30, 50, 59.94, 60])), c = make(&d, r), wide = size(c), k = d.pick([0.25, 0.5, 1.5, 3])
            var q = c.prop
            q.stretchKeys(by: k)
            let saved = try JSON.parse(JSON.from(c.prop).string()).decode(Prop.self)
            for t in times(c, r) {
                let was = c.prop.keyed(at: t, path: c.path)
                #expect(apart(q.keyed(at: t * k, path: c.path), was, wide) < 1e-6, "×\(k) at \(t): \(q.keyed(at: t * k, path: c.path)), not \(was); \(words(c))")
                #expect(apart(saved.keyed(at: t, path: c.path), was, wide) < 0.005, "saved, at \(t): \(saved.keyed(at: t, path: c.path)), was \(was); \(words(c))")
            }
            #expect(JSON.from(saved).string() == JSON.from(c.prop).string(), "saving twice: \(JSON.from(saved).string()), \(words(c))")
        }
    }

    // MARK: Clips

    private static let codes = ["wiggle(2, 30)", "value + time * 90", "loopOut('cycle')", "loopOut('pingpong')", "loopIn('offset')", "loopOut('continue')", "random(50)", "value + noise(time) * 20", "wiggle(3, 10, 2); wiggle(1, 5)",
                                "seedRandom(4, true); value + random(10)", "valueAtTime(time - 0.3)", "thisComp.layer('Lead').rotation + time", "k = 2; value * k", "value + beat(0.2) * 10"]

    /// A clip with a bit of everything that can move.
    private func clip(_ d: inout Dice, _ r: FrameRate, _ id: ID) -> Clip {
        var c = Clip(id: id, kind: .text, name: id, start: r.time(ofFrame: d.upTo(100)), duration: r.time(ofFrame: 20 + d.upTo(150)))
        for s in [ClipProps.position, ClipProps.rotation, ClipProps.opacity, ClipProps.text[0]] where d.chance(0.7) {
            var p = make(&d, r) { $0.id == s.id }.prop
            if s.id == "rotation" || s.id == "opacity", d.chance(0.6) { p.expression = d.pick(AnimationFuzzTests.codes) }
            c.props[s.id] = p
        }
        var e = Effect(id: "e1", type: "gaussianBlur"), m = Mask(id: "k1")
        e.params["radius"] = Prop(20, keys: [Keyframe(0, 0), Keyframe(1, 50)], expression: d.pick([nil, "wiggle(4, 20)"]))
        m.props["feather"] = Prop(5, expression: d.pick([nil, "value + random(40)"]))
        c.effects = [e]; c.masks = [m]
        return c
    }
    private func look(_ e: Evaluator, _ c: Clip, at t: Double) -> [Value] {
        let s = ParamSpec.number("radius", "Radius", 20, 0...500)
        return [e.value(c, "position", at: t), e.value(c, "rotation", at: t), e.value(c, "opacity", at: t), e.value(c, "text", at: t), e.value(c.effects[0].params["radius"], s, clip: c, at: t, key: "\(c.id).\(c.effects[0].id).radius"),
                e.value(c.masks[0].props["feather"], ClipProps.mask.first { $0.id == "feather" }!, clip: c, at: t, key: "\(c.id).\(c.masks[0].id).feather")]
    }

    /// Whatever is cut, trimmed and moved: every frame that still shows looks as it did, expressions and all.
    @Test func cutsDontShow() {
        var d = Dice(7)
        for _ in 0..<(40 * more) {
            let r = FrameRate(d.pick([24, 25, 29.97, 30, 60]))
            var p = Project(id: "p", name: "P", fps: r.value), lead = clip(&d, r, "Lead")
            lead.start = 0; lead.duration = r.time(ofFrame: 400)
            lead.props["rotation"] = Prop(0, expression: "time * 7 + wiggle(1, 5) - value")
            let c = clip(&d, r, "c1")
            p.comps[0].clips = [lead, c]
            p.comps[0].markers = [Marker(id: "b1", t: 0.5, kind: .beat), Marker(id: "b2", t: 2, kind: .beat)]
            let frames = (r.nearestFrame(c.start)..<r.nearestFrame(c.end)), before = Evaluator(project: p, comp: p.mainComp), was = frames.map { look(before, c, at: r.time(ofFrame: $0) - c.start) }
            for _ in 0..<(1 + d.upTo(4)) {
                guard let k = p.mainComp.clips.filter({ $0.id != "Lead" }).randomElement(using: &d), k.duration > 3 * p.mainComp.frame else { continue }
                let at = r.time(ofFrame: r.nearestFrame(k.start) + 1 + d.upTo(r.nearestFrame(k.duration) - 1))
                switch d.upTo(3) {
                case 0, 1: _ = Timeline.blade(k.id, at: at, comp: "main", in: &p)
                default: Timeline.trim(k.id, atStart: d.chance(0.5), to: at, comp: "main", in: &p)
                }
                if d.chance(0.3), let s = try? JSON.parse(JSON.from(p).string()).decode(Project.self) { p = s }
            }
            let after = Evaluator(project: p, comp: p.mainComp)
            for (n, want) in zip(frames, was) {
                let t = r.time(ofFrame: n), there = p.mainComp.clips.filter { $0.id != "Lead" && $0.contains(t) }
                #expect(there.count < 2)
                guard let k = there.first else { continue }
                let now = look(after, k, at: t - k.start)
                for (a, b) in zip(now, want) { #expect(apart(a, b, max(1, b.components?.map(abs).max() ?? 1)) < 0.02, "frame \(n) of \(frames): \(a), was \(b)\n\(JSON.from(c).string())\nis\n\(JSON.from(k).string())") }
            }
            #expect(before.errors.isEmpty && after.errors.isEmpty, "\(before.errors) \(after.errors)")
        }
    }
}
