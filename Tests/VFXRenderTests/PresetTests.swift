import CoreGraphics
import Foundation
import simd
import Testing
@testable import VFXCore
@testable import VFXEffects
@testable import VFXRender

/// Ready-made movement: every preset on every kind of clip it is for, on clips of all lengths, sizes and places, alone and together.
@Suite struct MotionPresetTests {
    init() { EffectLibrary.install() }

    static let kinds: [ClipKind] = [.video, .image, .text, .shape, .solid, .comp, .null, .adjustment]

    /// A clip that is not in the middle, not at 100 % and not upright.
    static func clip(_ kind: ClipKind, duration: Double = 4, plain: Bool = false) -> Clip {
        var c = Clip(id: "c7", kind: kind, start: 1, duration: duration)
        if kind == .text { c.props["text"] = "Two words\nand more"; c.props["size"] = 120 }
        guard !plain, kind != .adjustment else { return c }
        c.props["position"] = Prop(.point(Vec2(140, -60)))
        c.props["scale"] = Prop(.point(Vec2(50, 60)))
        c.props["rotation"] = 12
        if kind != .null { c.props["opacity"] = 80 }
        return c
    }

    static func comp(_ c: Clip, _ w: Int = 1920, _ h: Int = 1080, fps: Double = 30) -> Comp {
        var comp = Comp(id: "main", name: "Main", width: w, height: h, fps: fps)
        comp.clips = [c]
        return comp
    }

    static let size = Vec2(900, 500)

    static func apply(_ m: MotionPreset, _ c: Clip, _ comp: Comp, duration: Double? = nil, amount: Double = 1, at: Double = 1, size: Vec2 = size) -> Clip {
        var out = c
        m.apply(&out, .init(comp: comp, size: size, duration: duration ?? m.duration, amount: amount, at: at))
        return out
    }

    /// Everything a clip shows at a moment, in one list: its corners in the frame, its other settings, its effects.
    static func look(_ c: Clip, _ comp: Comp, at t: Double) -> [String: [Double]] {
        var k = comp
        k.clips = [c]
        let e = Evaluator(project: Project(id: "p", name: "P"), comp: k)
        var out: [String: [Double]] = [:]
        if c.spec("position") != nil { out["corners"] = (Geometry.placement(c, size: size, e, time: c.start + t).corners ?? []).flatMap { [$0.x, $0.y] } }
        let place: Set = ["position", "scale", "anchor", "rotation", "rotationX", "rotationY", "depth", "skew"]
        for s in c.specs where !place.contains(s.id) && !s.id.hasPrefix("anim") && !s.id.hasPrefix("reveal") && s.id != "cursor" {
            out[s.id] = e.value(c, s.id, at: t).components ?? []
        }
        if c.kind == .text { out["reveal"] = [e.value(c, "reveal", at: t).number, e.value(c, "conceal", at: t).number] }
        for f in c.effects { for (id, p) in f.params where !p.keys.isEmpty { let v = p.keyed(at: t, path: false).number; if v != 0 { out["\(f.type).\(id)"] = [v] } } }
        #expect(e.errors.isEmpty, "\(e.errors)")
        return out
    }

    static func far(_ a: [String: [Double]], _ b: [String: [Double]]) -> Double {
        guard Set(a.keys) == Set(b.keys) else { return .infinity }
        var d = 0.0
        for (k, x) in a { guard let y = b[k], x.count == y.count else { return .infinity }; for (p, q) in zip(x, y) { d = max(d, abs(p - q)) } }
        return d
    }

    /// Keyframes in order, inside the clip, in values their settings accept.
    static func problems(_ c: Clip) -> [String] {
        var out: [String] = []
        func check(_ name: String, _ p: Prop, _ spec: ParamSpec?) {
            guard let spec else { out.append("\(name): no such setting"); return }
            for (a, b) in zip(p.keys, p.keys.dropFirst()) where b.t <= a.t { out.append("\(name): not in order at \(a.t)") }
            if let a = p.keys.first, let b = p.keys.last, a.t < -1e-9 || b.t > c.duration + 1e-9 { out.append("\(name): outside the clip (\(a.t)…\(b.t) of \(c.duration))") }
            for v in p.keys.map(\.v) + [p.value] where spec.coerce(v) != v { out.append("\(name): \(v) isn't accepted") }
            for k in p.keys where !(k.v.components ?? []).allSatisfy(\.isFinite) || !(k.intoEase + k.outEase).allSatisfy({ $0.speed.isFinite && $0.influence >= 0.1 && $0.influence <= 100 }) { out.append("\(name): a broken keyframe") }
        }
        for (id, p) in c.props { check(id, p, c.spec(id)) }
        for e in c.effects { let def = EffectRegistry.shared[e.type]; #expect(def != nil); for (id, p) in e.params { if let s = def?.allParams.first(where: { $0.id == id }) { check("\(e.type).\(id)", p, s) } } }
        if Set(c.effects.map(\.id)).count != c.effects.count { out.append("two effects with one id") }
        return out
    }

    static func moves(_ group: MotionPreset.Group, _ kind: ClipKind) -> [MotionPreset] { PresetRegistry.shared.motions.filter { $0.group == group && $0.kinds.contains(kind) } }

    @Test func libraryIsComplete() {
        let all = PresetRegistry.shared.motions
        #expect(all.count >= 45)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(Set(all.map(\.name)).count == all.count)
        for m in all { #expect(!m.about.isEmpty && m.about.hasSuffix(".") && !m.tags.isEmpty && m.duration > 0, "\(m.id)") }
        for g in MotionPreset.Group.allCases { #expect(all.contains { $0.group == g }) }
    }

    @Test(arguments: kinds) func arrivesWhereItRests(_ kind: ClipKind) {
        for m in Self.moves(.enter, kind) {
            for plain in [true, false] {
                let c = Self.clip(kind, plain: plain), k = Self.comp(c), x = Self.apply(m, c, k)
                #expect(Self.problems(x).isEmpty, "\(m.id): \(Self.problems(x))")
                #expect(x != c, "\(m.id) did nothing to a \(kind)")
                let end = x.props.values.flatMap { $0.keys.map(\.t) }.max() ?? 0
                #expect(end > 0 && end <= 3.0, "\(m.id)")
                for t in [end, end + 0.5, 3.9] { #expect(Self.far(Self.look(x, k, at: t), Self.look(c, k, at: t)) < 1e-6, "\(m.id) on \(kind) at \(t)") }
                #expect(Self.far(Self.look(x, k, at: 0), Self.look(c, k, at: 0)) > 1, "\(m.id) starts where it ends")
            }
        }
    }

    @Test(arguments: kinds) func leavesFromWhereItRests(_ kind: ClipKind) {
        for m in Self.moves(.leave, kind) {
            for plain in [true, false] {
                let c = Self.clip(kind, plain: plain), k = Self.comp(c), x = Self.apply(m, c, k)
                #expect(Self.problems(x).isEmpty, "\(m.id): \(Self.problems(x))")
                let times = x.props.filter { $0.key != "cursor" }.values.flatMap { $0.keys.map(\.t) }, start = times.min() ?? 0
                #expect(times.max() == c.duration, "\(m.id) ends at \(times.max() ?? -1)")
                #expect(start > 1, "\(m.id)")
                for t in [0, start * 0.5, start] { #expect(Self.far(Self.look(x, k, at: t), Self.look(c, k, at: t)) < 1e-6, "\(m.id) on \(kind) at \(t)") }
                #expect(Self.far(Self.look(x, k, at: c.duration), Self.look(c, k, at: c.duration)) > 1, "\(m.id) goes nowhere")
            }
        }
    }

    @Test(arguments: kinds) func accentsReturn(_ kind: ClipKind) {
        for m in Self.moves(.emphasis, kind) {
            let c = Self.clip(kind), k = Self.comp(c), x = Self.apply(m, c, k, at: 1.2)
            #expect(Self.problems(x).isEmpty, "\(m.id): \(Self.problems(x))")
            for t in [0, 1.2, 1.2 + m.duration + k.frame, 3.9] { #expect(Self.far(Self.look(x, k, at: t), Self.look(c, k, at: t)) < 1e-6, "\(m.id) on \(kind) at \(t)") }
            let most = stride(from: 1.2, to: 1.2 + m.duration, by: k.frame).map { Self.far(Self.look(x, k, at: $0), Self.look(c, k, at: $0)) }.max() ?? 0
            #expect(most > 1, "\(m.id) can't be seen")
        }
    }

    /// Clips of a frame, a few frames, less than the preset: it gets shorter and still arrives, leaves and stays inside.
    @Test func shortClips() {
        for m in PresetRegistry.shared.motions {
            for kind in Self.kinds where m.kinds.contains(kind) {
                for (d, fps) in [(1.0 / 30, 30.0), (0.1, 30), (0.35, 24), (0.5, 60), (1.001 / 24 * 7, 23.976)] {
                    let c = Self.clip(kind, duration: d), k = Self.comp(c, fps: fps), x = Self.apply(m, c, k, at: 0.05)
                    #expect(Self.problems(x).isEmpty, "\(m.id) for \(d) s: \(Self.problems(x))")
                    if m.group == .enter { #expect(Self.far(Self.look(x, k, at: d), Self.look(c, k, at: d)) < 1e-6, "\(m.id) for \(d) s") }
                    if m.group == .leave { #expect(Self.far(Self.look(x, k, at: 0), Self.look(c, k, at: 0)) < 1e-6, "\(m.id) for \(d) s") }
                    if m.group == .emphasis { for t in [0, d] { #expect(Self.far(Self.look(x, k, at: t), Self.look(c, k, at: t)) < 1e-6, "\(m.id) for \(d) s at \(t)") } }
                }
            }
        }
    }

    // MARK: Together

    /// The first difference between two clips, or nil: values, keyframes with their curves, expressions, effects.
    static func difference(_ a: Clip, _ b: Clip) -> String? {
        func near(_ x: Double, _ y: Double, _ e: Double = 1e-4) -> Bool { abs(x - y) <= e * (1 + max(abs(x), abs(y))) }
        func near(_ x: Value, _ y: Value) -> Bool {
            guard let p = x.components, let q = y.components else { return x == y }
            return p.count == q.count && zip(p, q).allSatisfy { near($0, $1) }
        }
        func near(_ x: [Ease], _ y: [Ease]) -> Bool { x.count == y.count && zip(x, y).allSatisfy { abs($0.influence - $1.influence) < 0.3 && abs($0.speed - $1.speed) <= 0.01 * (5 + abs($0.speed)) } }
        func compare(_ n: String, _ p: Prop, _ q: Prop) -> String? {
            if p.keys.count != q.keys.count { return "\(n): \(p.keys.map(\.t)) and \(q.keys.map(\.t))" }
            if p.expression != q.expression { return "\(n): \(p.expression ?? "-") and \(q.expression ?? "-")" }
            if p.split != q.split { return "\(n): split" }
            if p.keys.isEmpty, !near(p.value, q.value) { return "\(n): \(p.value) and \(q.value)" }
            for (x, y) in zip(p.keys, q.keys) where !near(x.t, y.t) || !near(x.v, y.v) || x.into != y.into || x.out != y.out || !near(x.intoEase, y.intoEase) || !near(x.outEase, y.outEase) { return "\(n) at \(x.t): \(x) and \(y)" }
            return nil
        }
        for id in Set(a.props.keys).union(b.props.keys).sorted() { if let d = compare(id, a.prop(id), b.prop(id)) { return d } }
        if a.effects.map(\.type) != b.effects.map(\.type) { return "effects \(a.effects.map(\.type)) and \(b.effects.map(\.type))" }
        for (e, f) in zip(a.effects, b.effects) { for id in Set(e.params.keys).union(f.params.keys) { if let d = compare("\(e.type).\(id)", e.params[id] ?? 0, f.params[id] ?? 0) { return d } } }
        return nil
    }

    @Test(arguments: [ClipKind.image, .text, .shape, .null]) func anotherOneReplacesTheFirst(_ kind: ClipKind) {
        let c = Self.clip(kind), k = Self.comp(c)
        for g in MotionPreset.Group.allCases {
            let list = Self.moves(g, kind), alone = list.map { Self.apply($0, c, k) }
            for (i, first) in list.enumerated() {
                for (j, second) in list.enumerated() {
                    let d = Self.difference(Self.apply(second, alone[i], k), alone[j])
                    #expect(d == nil, "\(second.id) after \(first.id) on \(kind): \(d ?? "")")
                }
                var gone = alone[i]
                MotionPreset.remove(g, from: &gone, comp: k, size: Self.size)
                let d = Self.difference(gone, c)
                #expect(d == nil, "\(first.id) taken off a \(kind): \(d ?? "")")
                #expect(MotionPreset.applied(g, to: alone[i], comp: k, size: Self.size)?.preset.id == first.id, "\(first.id) isn't recognized")
            }
        }
    }

    @Test(arguments: [ClipKind.image, .text, .shape]) func inAndOutTogether(_ kind: ClipKind) {
        let c = Self.clip(kind), k = Self.comp(c), ins = Self.moves(.enter, kind), outs = Self.moves(.leave, kind)
        for a in ins {
            let onlyIn = Self.apply(a, c, k)
            for b in outs {
                let x = Self.apply(b, onlyIn, k), y = Self.apply(a, Self.apply(b, c, k), k)
                #expect(Self.problems(x).isEmpty, "\(a.id) + \(b.id): \(Self.problems(x))")
                #expect(Self.difference(x, y) == nil, "\(a.id) + \(b.id) depends on the order: \(Self.difference(x, y) ?? "")")
                #expect(Self.far(Self.look(x, k, at: 2.4), Self.look(c, k, at: 2.4)) < 1e-6, "\(a.id) + \(b.id) doesn't rest in between")
                #expect(Self.far(Self.look(x, k, at: 0.2), Self.look(onlyIn, k, at: 0.2)) < 1e-6, "\(b.id) changes \(a.id)")
            }
        }
    }

    /// Camera moves lie under the rest: what comes and goes on top of them leaves them as they are, in any order.
    @Test func cameraUnderEverything() {
        let c = Self.clip(.image, plain: true), k = Self.comp(c), frame = k.size
        func named(_ ids: String) -> [MotionPreset] { ids.split(separator: " ").compactMap { PresetRegistry.shared.motion(String($0)) } }
        let cameras = named("slowPullOut panLeft kenBurns dollyTilt handheld")
        for cam in cameras {
            let moving = Self.apply(cam, c, k, size: frame)
            #expect(Self.problems(moving).isEmpty, "\(cam.id): \(Self.problems(moving))")
            for m in named("riseIn popIn whipIn swingIn spinIn glitchIn stretchOut foldUp fall blurOut shake jump lookHere spin360 flash") {
                let x = Self.apply(m, moving, k, at: 1.5, size: frame), y = Self.apply(cam, Self.apply(m, c, k, at: 1.5, size: frame), k, size: frame)
                #expect(Self.problems(x).isEmpty, "\(m.id) over \(cam.id): \(Self.problems(x))")
                let rest: [Double] = m.group == .enter ? [1.3, 2, 4] : (m.group == .leave ? [0, 1, 2.8] : [0, 0.8, 1.5, 2.6, 4])
                for t in rest {
                    for (z, what) in [(x, "\(m.id) over \(cam.id)"), (y, "\(cam.id) under \(m.id)")] {
                        let d = Self.far(Self.look(z, k, at: t), Self.look(moving, k, at: t))
                        #expect(d < 0.02, "\(what) is \(d) off at \(t)")
                    }
                }
                // Another camera move takes the place of the first, under everything else.
                for other in cameras where other.id != cam.id {
                    var z = Self.apply(other, x, k, size: frame)
                    MotionPreset.remove(m.group, from: &z, comp: k, size: frame)
                    let d = Self.difference(z, Self.apply(other, c, k, size: frame))
                    #expect(d == nil, "\(other.id) after \(cam.id) under \(m.id): \(d ?? "")")
                }
            }
        }
    }

    /// The frame stays covered while the camera moves, for photos that fill it and photos that don't, in any format.
    @Test func cameraKeepsTheFrameCovered() {
        for (w, h) in [(1920, 1080), (1080, 1920), (1080, 1080)] {
            for photo in [Vec2(4000, 3000), Vec2(3000, 4000), Vec2(1920, 1080), Vec2(5000, 1200)] {
                for d in [0.8, 4, 20.0] {
                    for cam in Self.moves(.camera, .image) {
                        var c = Self.clip(.image, duration: d, plain: true)
                        let k = Self.comp(c, w, h), fills = !cam.id.hasPrefix("pan") && cam.id != "kenBurns"
                        c.fit = fills ? .fill : .fit
                        let size = Geometry.fitted(photo.x, photo.y, c.fit, in: k.size)
                        let x = Self.apply(cam, c, k, size: size), twice = Self.apply(cam, x, k, size: size)
                        #expect(Self.difference(x, twice) == nil, "\(cam.id) again: \(Self.difference(x, twice) ?? "")")
                        var comp = k
                        comp.clips = [x]
                        let e = Evaluator(project: Project(id: "p", name: "P"), comp: comp)
                        for i in 0...12 {
                            let t = d * Double(i) / 12
                            #expect(Geometry.placement(x, size: size, e, time: x.start + t).covers(k.size), "\(cam.id), \(photo) in \(w)×\(h) for \(d) s: an edge shows at \(t)")
                        }
                        #expect(e.errors.isEmpty)
                    }
                }
            }
        }
    }

    /// Footage that fills the frame shakes, turns, hops and rocks without an edge coming into view, and is as large as before afterwards.
    @Test func fullFramesStayFull() {
        for (w, h) in [(1920, 1080), (1080, 1920), (1080, 1080)] {
            for photo in [Vec2(Double(w), Double(h)), Vec2(Double(max(w, h)) * 1.5, Double(max(w, h)))] {
                let c = Self.clip(.video, plain: true), k = Self.comp(c, w, h)
                for m in Self.moves(.emphasis, .video) + Self.moves(.loop, .video) where !["spin", "marquee"].contains(m.id) {
                    let x = Self.apply(m, c, k, at: 1.2, size: photo)
                    var full = k
                    full.clips = [x]
                    let e = Evaluator(project: Project(id: "p", name: "P"), comp: full)
                    for i in 0...120 { #expect(Geometry.placement(x, size: photo, e, time: 1 + Double(i) / 30).covers(k.size), "\(m.id) on \(photo.x)×\(photo.y) in \(w)×\(h) at \(Double(i) / 30)") }
                    if m.group == .emphasis { #expect(Pose(x, at: 3.9).scale == Vec2(100, 100)) }
                }
            }
        }
    }

    /// Keyframes and expressions people made stay: an accent lies on top of them and takes itself off again.
    @Test func keepsWhatIsThere() {
        var c = Self.clip(.image)
        var p = Prop(.point(Vec2(0, 0)), keys: [Keyframe(0.5, .point(Vec2(-300, 0))), Keyframe(1.6, .point(Vec2(100, 80))), Keyframe(3, .point(Vec2(400, -50)))])
        for i in p.keys.indices { p.easyEase(i) }
        p.keys[1].pathOut = Vec2(120, 90); p.keys[2].pathIn = Vec2(-60, 100)
        c.props["position"] = p
        var s = Prop(.point(Vec2(50, 50)), keys: [Keyframe(1, .point(Vec2(50, 50))), Keyframe(2.5, .point(Vec2(80, 80)))])
        s.keys[0].curve = "bounce"
        c.props["scale"] = s
        c.props["rotation"] = Prop(4, expression: "wiggle(2, 3)")
        let k = Self.comp(c)
        for m in Self.moves(.emphasis, .image) {
            let x = Self.apply(m, c, k, at: 1.2)
            #expect(Self.problems(x).isEmpty, "\(m.id): \(Self.problems(x))")
            for t in [0, 0.7, 1.2, 1.2 + m.duration + k.frame, 3, 3.9] {
                let d = Self.far(Self.look(x, k, at: t), Self.look(c, k, at: t))
                // On top of a bent path x and y get curves of their own, less than half a pixel off. A bounce that is cut in two carries on without its last hops.
                #expect(d < (x.prop("scale").keys.count == 2 ? 0.5 : 40), "\(m.id) changes the rest at \(t) by \(d)")
            }
        }
        for m in Self.moves(.loop, .image) {
            let x = Self.apply(m, c, k)
            #expect(x.props["position"]?.keys == c.props["position"]?.keys && x.props["scale"]?.keys == c.props["scale"]?.keys)
            var gone = x
            MotionPreset.remove(.loop, from: &gone, comp: k, size: Self.size)
            #expect(gone == c, "\(m.id) leaves something behind: \(Self.difference(gone, c) ?? "")")
        }
    }

    @Test func loopsStartAtRestAndRepeat() {
        for m in PresetRegistry.shared.motions where m.group == .loop && m.id != "beatPulse" {
            let c = Self.clip(.image, duration: 30), k = Self.comp(c), x = Self.apply(m, c, k)
            #expect(Self.far(Self.look(x, k, at: 0), Self.look(c, k, at: 0)) < 1e-6, "\(m.id) jumps at its start")
            let round = m.id == "wobble" ? 2 * m.duration : m.duration
            #expect(Self.far(Self.look(x, k, at: round * 0.31), Self.look(x, k, at: round * 1.31)) < 1e-6, "\(m.id) doesn't repeat")
            #expect(stride(from: 0, to: round, by: round / 16).contains { Self.far(Self.look(x, k, at: $0), Self.look(c, k, at: $0)) > 1 }, "\(m.id) can't be seen")
        }
        // With beat markers it jumps on them; with sound it follows the loudness.
        let m = PresetRegistry.shared.motion("beatPulse")!, c = Self.clip(.image)
        var k = Self.comp(c), x = Self.apply(m, c, k)
        k.clips = [x]
        let quiet = Evaluator(project: Project(id: "p", name: "P"), comp: k), loud = Evaluator(project: Project(id: "p", name: "P"), comp: k, loudness: { _ in 0.5 })
        #expect(quiet.value(x, "scale", at: 2).point == Vec2(50, 60))
        #expect(loud.value(x, "scale", at: 2).point.x > 54)
        k.markers = [Marker(id: "b1", t: 3, kind: .beat)]
        x = Self.apply(m, c, k)
        k.clips = [x]
        let beats = Evaluator(project: Project(id: "p", name: "P"), comp: k)
        #expect(beats.value(x, "scale", at: 1.95).point.x == 50 && beats.value(x, "scale", at: 2).point.x > 55 && beats.value(x, "scale", at: 3.5).point.x < 50.1)
    }
}
