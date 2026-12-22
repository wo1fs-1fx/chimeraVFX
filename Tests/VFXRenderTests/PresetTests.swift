import CoreGraphics
import Foundation
import simd
import Testing
@testable import VFXCore
@testable import VFXEffects
@testable import VFXRender

/// Makes effects and presets known once; the tests here have some hundred cases.
private let library: Void = EffectLibrary.install()

/// Ready-made movement: every preset on every kind of clip it is for, on clips of all lengths, sizes and places, alone and together.
@Suite struct MotionPresetTests {
    init() { _ = library }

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
                // All pairs of texts; every third one elsewhere.
                for (j, second) in list.enumerated() where kind == .text || (i + j) % 3 == 0 {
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
        for (i, a) in ins.enumerated() {
            let onlyIn = Self.apply(a, c, k)
            for (j, b) in outs.enumerated() where kind == .text || (i + j) % 3 == 0 {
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
        for (n, cam) in cameras.enumerated() {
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
                for other in [cameras[(n + 1) % cameras.count]] {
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
                for d in [0.8, 20] {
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

/// Titles: what they are made of, in all formats and lengths, with short, long, odd and missing texts, and how they look.
@Suite struct TitlePresetTests {
    init() { _ = library }

    static let formats: [(Int, Int, Double)] = [(1920, 1080, 30), (1080, 1920, 30), (1080, 1080, 60), (3840, 2160, 24000.0 / 1001), (640, 360, 25)]
    static let long = "The complete and slightly embarrassing history of a small ceramics workshop by the sea that nobody expected to survive its second winter"

    /// What people might type into the fields of a title.
    static func texts(_ t: TitlePreset) -> [[String]] {
        let n = t.fields.count
        func all(_ s: String) -> [String] { Array(repeating: s, count: n) }
        func only(_ i: Int) -> [String] { t.fields.enumerated().map { $0.offset == i ? $0.element.example : "" } }
        return [[], all(long), all("Donaudampfschifffahrtsgesellschaft"), all("A"), all("你好世界，这是一个很长的标题，没有任何空格"), all("Wow 🎬 so good 👩‍🎨"), all("a\nb\n\nc: d"), all("  "), [t.fields[0].example, "Surplus", "Surplus", "Surplus"]] + (0..<n).map(only)
    }

    static func comp(_ f: (Int, Int, Double), _ clips: [Clip] = []) -> Comp {
        var c = Comp(id: "main", name: "Main", width: f.0, height: f.1, fps: f.2)
        c.clips = clips
        return c
    }

    /// Everything that is wrong with the clips of a title.
    static func issues(_ clips: [Clip], _ c: Comp, start: Double, duration: Double) -> [String] {
        var out: [String] = []
        let ids = clips.map(\.id), frame = c.frame
        if clips.isEmpty || clips.count > 6 { out.append("\(clips.count) clips") }
        if ids != (1...max(1, clips.count)).map(String.init) { out.append("ids \(ids)") }
        if Array(Set(clips.map(\.lane))).sorted() != Array(1...max(1, Set(clips.map(\.lane)).count)) { out.append("lanes \(clips.map(\.lane))") }
        if let a = clips.map(\.start).min(), let b = clips.map(\.end).max(), abs(a - start) > 1e-6 || abs(b - start - duration) > 1e-6 { out.append("runs \(a)…\(b) instead of \(start)…\(start + duration)") }
        for (i, k) in clips.enumerated() {
            if k.start < start - 1e-6 || k.end > start + duration + 1e-6 || k.duration < min(frame, duration) - 1e-6 { out.append("\(k.name): \(k.start)…\(k.end)") }
            let whole = (k.start - start) / frame
            if abs(whole - whole.rounded()) > 1e-4 { out.append("\(k.name): starts between two frames") }
            if clips[..<i].contains(where: { $0.lane == k.lane && $0.start < k.end - 1e-6 && $0.end > k.start + 1e-6 }) { out.append("\(k.name): lies over another clip of its lane") }
            for other in [k.matte?.clip, k.parent].compactMap({ $0 }) {
                guard let o = clips.first(where: { $0.id == other }), o.id != k.id, o.parent == nil, o.matte == nil else { out.append("\(k.name): follows \(other)"); continue }
                if o.start > k.start + 1e-6 || o.end < k.end - 1e-6 { out.append("\(k.name): \(o.name) isn't there all the time") }
            }
            out += MotionPresetTests.problems(k).map { "\(k.name): \($0)" }
            for e in k.effects {
                guard let def = EffectRegistry.shared[e.type] else { out.append("\(k.name): no effect \(e.type)"); continue }
                for (id, p) in e.params { guard let s = def.param(id) else { out.append("\(e.type) has no \(id)"); continue }; if s.coerce(p.value) != p.value { out.append("\(e.type).\(id): \(p.value)") } }
            }
        }
        let effects = clips.flatMap(\.effects).map(\.id)
        if Set(effects).count != effects.count { out.append("effect ids \(effects)") }
        return out
    }

    @Test func libraryIsComplete() {
        let all = TitlePresets.all
        #expect(all.count >= 26 && Set(all.map(\.id)).count == all.count && Set(all.map { Easing.key($0.name) }).count == all.count)
        #expect(Set(all.map(\.group)) == Set(TitlePreset.Group.allCases))
        for t in all { #expect(t.about.hasSuffix(".") && !t.tags.isEmpty && !t.fields.isEmpty && t.fields.allSatisfy { !$0.name.isEmpty && !$0.example.isEmpty }, "\(t.id)") }
        #expect(PresetRegistry.shared.title("Clean Title")?.id == "cleanTitle")
    }

    @Test(arguments: TitlePresets.all.map(\.id)) func soundInEveryFormat(_ id: String) throws {
        let t = try #require(TitlePresets.all.first { $0.id == id })
        for (k, f) in Self.formats.enumerated() {
            let c = Self.comp(f), all = Self.texts(t)
            for (n, texts) in all.prefix(k < 2 ? all.count : 2).enumerated() {
                for d in k > 0 ? [t.duration] : (n == 0 ? [t.duration, 1, 0.3, c.frame, 45] : [t.duration, c.frame]) {
                    let duration = c.snapToFrame(max(d, c.frame)), start = c.snapToFrame(2)
                    let bad = Self.issues(t.build(texts, .init(comp: c, start: start, duration: duration)), c, start: start, duration: duration)
                    #expect(bad.isEmpty, "\(id), \(f), text \(n), \(d) s: \(bad.prefix(4))")
                }
            }
        }
    }

    @Test func takesAnotherColor() {
        let c = Self.comp(Self.formats[0]), mine = RGBA(hex: 0xB48EF7), other = RGBA(hex: 0x12D672)
        func colors(_ clips: [Clip]) -> [RGBA] { clips.flatMap { c in c.specs.map { c.prop($0.id) }.flatMap { [$0.value] + $0.keys.map(\.v) } }.compactMap { if case .color(let x) = $0 { return x }; return nil } }
        var colored = 0
        for t in TitlePresets.all {
            let a = colors(t.build([], .init(comp: c, start: 0, duration: 4))), b = colors(t.build([], .init(comp: c, start: 0, duration: 4, color: other)))
            #expect(!b.contains(mine) && a.filter { $0 == mine }.count == b.filter { $0 == other }.count, "\(t.id)")
            if a.contains(mine) { colored += 1 }
        }
        #expect(colored > 12)
    }

    /// Lines have to break where the renderer breaks them, or texts leave their boxes.
    @Test func measuresLikeTheRenderer() {
        var off = 0.0
        for t in TitlePresets.all {
            for f in Self.formats.prefix(2) {
                let c = Self.comp(f)
                for texts in Self.texts(t).prefix(6) {
                    for k in t.build(texts, .init(comp: c, start: 0, duration: 4)) where k.kind == .text {
                        let set = TextLayout.of(Evaluator(project: Project(id: "p", name: "P"), comp: c).values(k, at: k.duration)), size = k.prop("size").value.number, wrap = k.prop("wrap").value.number
                        let mine = Ruler(k.prop("text").keyed(at: k.duration, path: false).text, Face(k)).lines(wrap / size * 100).map { $0 * size / 100 }
                        #expect(mine.count == set.lines.count, "\(t.id), \(f): “\(k.prop("text").value.text.prefix(30))” has \(set.lines.count) lines, not \(mine.count)")
                        for (a, b) in zip(mine, set.lines) { off = max(off, abs(a - b.width) / max(20, b.width)) }
                        #expect((set.lines.map(\.width).max() ?? 0) <= wrap * 1.02, "\(t.id), \(f): wider than its box")
                    }
                }
            }
        }
        #expect(off < 0.02, "widths differ by up to \(off * 100) %")
    }

    /// How much of the frame a picture covers, in percent, and the most opaque spot near an edge.
    static func cover(_ i: CGImage, upright: Bool = false) -> (area: Double, edge: Double) {
        let w = i.width, h = i.height, data = i.dataProvider?.data.map { $0 as Data } ?? Data(), row = i.bytesPerRow, mx = max(1, w / 50), my = max(1, h / 50)
        var sum = 0, edge = 0
        data.withUnsafeBytes { d in
            for y in 0..<h {
                let high = !upright && (y < my || y >= h - my)
                for x in 0..<w {
                    let a = Int(d[y * row + x * 4 + 3])
                    sum += a
                    if high || x < mx || x >= w - mx { edge = max(edge, a) }
                }
            }
        }
        return (Double(sum) / 2.55 / Double(w * h), Double(edge) / 255)
    }

    /// Texts are drawn into pictures of at most 8192 pixels, so the credits of a feature film go into several, line under line.
    @Test func longCreditsStaySharp() throws {
        let t = try #require(PresetRegistry.shared.title("rollingCredits"))
        for (list, columns) in [((1...190).map { $0 % 4 == 0 ? "" : ($0 % 4 == 1 ? "Job \($0): Ada Holm" : ": Name \($0)") }, 2), ((1...300).map { "Name \($0)" }, 1)] {
            let c = Self.comp((1920, 1080, 30)), clips = t.build(["", list.joined(separator: "\n")], .init(comp: c, start: 0, duration: 60)), texts = clips.filter { $0.kind == .text }
            #expect(clips.count <= 6 && texts.count > 2)
            func block(_ k: Clip) -> (top: Double, high: Double, step: Double) {
                let v = Evaluator(project: Project(id: "p", name: "P"), comp: c).values(k, at: 0), s = TextDrawing.size(v), step = v.number("size") * v.number("leading") / 100
                #expect(s.y <= 8192, "\(k.name) is \(s.y) high")
                return (v.point("position").y - Double(v.text("text").components(separatedBy: "\n").count - 1) * step / 2, s.y, step)
            }
            for name in columns == 2 ? ["Roles", "Names"] : ["Names"] {
                let parts = texts.filter { $0.name.hasPrefix(name) }
                #expect(parts.map { $0.props["text"]?.value.text ?? "" }.joined(separator: "\n").components(separatedBy: "\n").count == list.count)
                for (a, b) in zip(parts, parts.dropFirst()) {
                    let x = block(a), y = block(b), lines = Double((a.props["text"]?.value.text ?? "").components(separatedBy: "\n").count)
                    #expect(abs(x.top + lines * x.step - y.top) < 0.1, "\(b.name) doesn't go on where \(a.name) ends")
                }
            }
            if columns == 2 { for (a, b) in zip(texts.filter { $0.name.hasPrefix("Roles") }, texts.filter { $0.name.hasPrefix("Names") }) { #expect(abs(block(a).top - block(b).top) < 0.1) } }
        }
    }

    /// At rest nothing touches the frame's edge, whatever is typed; at the first and the last moment there is next to nothing to see.
    @Test func looksRightInTheFrame() throws {
        let engine = RenderEngine()
        for t in TitlePresets.all {
            for f in Self.formats.prefix(3) {
                for (n, texts) in Self.texts(t).prefix(3).enumerated() where n == 0 || f.0 < f.1 || (n == 1 && f.0 == f.1) {
                    let empty = Self.comp(f), d = t.duration
                    var p = Project(id: "p", name: "P", width: f.0, height: f.1, fps: f.2)
                    p.comps[0].clips = t.build(texts, .init(comp: empty, start: 0, duration: d)).filter { $0.name != "Page" }
                    func at(_ time: Double) throws -> (area: Double, edge: Double) {
                        let o = try engine.image(p, at: empty.snapToFrame(time), scale: 200 / Double(max(f.0, f.1)), transparent: true)
                        #expect(o.problems.isEmpty, "\(t.id): \(o.problems)")
                        return Self.cover(o.image, upright: t.id == "rollingCredits")
                    }
                    let rest = try at(["wordSlam", "scaleRush"].contains(t.id) ? d - 0.4 : d * 0.55)
                    #expect(rest.area > 0.05 && rest.edge < 0.06, "\(t.id), \(f), text \(n): \(rest)")
                    // Glitches are cut off, and what flies past the camera is large to the end.
                    guard n == 0, f.0 == 1920, !["glitchTitle", "scaleRush"].contains(t.id) else { continue }
                    let first = try at(0).area / rest.area, last = try at(d - empty.frame).area / rest.area
                    #expect(first < 0.02 && last < 0.5, "\(t.id): \(first) at the start, \(last) at the end")
                }
            }
        }
    }
}

/// Looks: what they are made of exists and takes their settings, and each of them does something to a picture without leaving holes in it.
@Suite struct EffectStackTests {
    init() { _ = library }

    @Test func settingsFit() {
        let all = PresetRegistry.shared.stacks
        #expect(all.count >= 20 && Set(all.map(\.id)).count == all.count && Set(all.map(\.name)).count == all.count)
        for s in all {
            #expect(!s.about.isEmpty && s.tags.count > 2 && (2...5).contains(s.effects.count), "\(s.id)")
            #expect(PresetRegistry.shared.stack(s.id)?.id == s.id && PresetRegistry.shared.stack(s.name)?.id == s.id, "\(s.id) can't be found by its name")
            #expect(Set(s.effects.map(\.type)).count == s.effects.count, "\(s.id) has the same effect twice")
            for e in s.effects {
                guard let d = EffectRegistry.shared[e.type] else { Issue.record("\(s.id): there is no effect \(e.type)"); continue }
                #expect(d.kind == .filter || d.kind == .generator, "\(s.id): \(e.type) is a \(d.kind)")
                for (id, v) in e.params { #expect(d.param(id)?.coerce(v) == v, "\(s.id): \(e.type) doesn't take \(id) = \(v.text)") }
            }
        }
    }

    @Test func eachIsSeen() throws {
        let engine = RenderEngine()
        for (w, h) in [(1920, 1080), (1080, 1920)] {
            func render(_ stack: EffectStack?) throws -> [UInt8] {
                var p = Project(id: "p", name: "P", width: w, height: h), c = Clip(id: "c1", kind: .solid, duration: 5)
                let list = [(type: EffectLibrary.sample.id, params: [:])] + (stack?.effects ?? [])
                c.effects = list.enumerated().map { n, e in Effect(id: "e\(n)", type: e.type, params: e.params.mapValues { Prop($0) }) }
                p.comps[0].clips = [c]
                let o = try engine.image(p, at: 1.5, scale: 0.15, transparent: true)
                #expect(o.problems.isEmpty, "\(stack?.id ?? "the sample"): \(o.problems)")
                return [UInt8](try #require(o.image.dataProvider?.data) as Data)
            }
            let plain = try render(nil)
            for s in PresetRegistry.shared.stacks {
                let look = try render(s)
                var off = 0, holes = 0
                for i in look.indices { if i % 4 == 3 { if look[i] < 250 { holes += 1 } } else { off += abs(Int(look[i]) - Int(plain[i])) } }
                let change = Double(off) / Double(look.count) * 4 / 3
                #expect(change > 6 && holes == 0, "\(s.id) in \(w)×\(h): changes the picture by \(change) of 255, \(holes) clear pixels")
            }
        }
    }
}
