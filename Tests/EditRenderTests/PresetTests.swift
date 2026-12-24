import CoreGraphics
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import simd
import Testing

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
                for (d, fps) in [(1.0 / 240, 240.0), (1.0 / 30, 30), (0.1, 30), (0.35, 24), (0.5, 60), (1.001 / 24 * 7, 23.976)] {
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

    /// A file keeps six places of a number. What the letters do is still known by them, and one way isn't taken for another.
    @Test func isKnownFromAFile() throws {
        var c = Self.clip(.text)
        c.props["size"] = 51.46
        let k = Self.comp(c)
        for m in PresetRegistry.shared.motions where m.kinds == [.text] && [.enter, .leave].contains(m.group) {
            let x = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(Self.apply(m, c, k)))
            #expect(MotionPreset.applied(m.group, to: x, comp: k, size: Self.size)?.preset.id == m.id)
        }
        // A clip that flickers at both ends isn't 120 % visible when a movement is taken off it.
        c.props["opacity"] = Prop(100, keys: [(0, 100), (2, 100), (3, 90), (5, 10), (9, 100), (111, 100), (115, 10), (117, 90), (118, 100), (120, 100)].map { Keyframe($0.0 / 30, .number($0.1)) })
        for (m, g) in [("pop", MotionPreset.Group.enter), ("popOut", .leave)] {
            var x = Self.apply(try #require(PresetRegistry.shared.motion(m)), c, k)
            MotionPreset.remove(g, from: &x, comp: k, size: Self.size)
            #expect(Self.problems(x).isEmpty, "\(m): \(Self.problems(x))")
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

    /// Once footage has arrived it hides the frame for good, however it springs, and on the way out until it sets off. (Bounces and glitches show what is behind.)
    @Test func fullFramesStayFullOnTheWayInAndOut() {
        for (w, h) in [(1920, 1080), (1080, 1920)] {
            let size = Vec2(Double(w), Double(h)), c = Self.clip(.video, plain: true), k = Self.comp(c, w, h)
            for m in Self.moves(.enter, .video) + Self.moves(.leave, .video) where !["bounceDrop", "glitchIn", "glitchOut"].contains(m.id) {
                for strength in [1, 2.0] {
                    let x = Self.apply(m, c, k, amount: strength, size: size)
                    var full = k
                    full.clips = [x]
                    let e = Evaluator(project: Project(id: "p", name: "P"), comp: full), last = Int(m.duration * 30)
                    let covered = (0...last).map { i in Geometry.placement(x, size: size, e, time: m.group == .enter ? 1 + Double(i) / 30 : 5 - Double(i) / 30).covers(k.size) }
                    let first = covered.firstIndex(of: true) ?? last
                    #expect(covered[first...].allSatisfy { $0 }, "\(m.id) × \(strength) in \(w)×\(h) uncovers the frame again")
                    #expect(Pose(x, at: 2.5).scale == Vec2(100, 100))
                }
            }
        }
    }

    /// What goes far from one picture to the next has motion blur: without it the first ones are a row of stills. (A glitch jumps, that is what it is.)
    @Test func whatFliesIsBlurred() {
        let size = Vec2(1920, 1080), c = Self.clip(.image, plain: true)
        for m in PresetRegistry.shared.motions where m.kinds.contains(.image) && !["glitchIn", "glitchOut"].contains(m.id) {
            let k = Self.comp(c), x = Self.apply(m, c, k, size: size), e = Evaluator(project: Project(id: "p", name: "P"), comp: k)
            let seen: [[Vec2]] = (0..<Int(x.duration * 30)).map { i in
                let t = Double(i) / 30
                return e.value(x, "opacity", at: t).number > 20 ? Geometry.placement(x, size: size, e, time: x.start + t).corners ?? [] : []
            }
            let far = zip(seen, seen.dropFirst()).flatMap { zip($0, $1).map { ($0 - $1).length } }.max() ?? 0
            #expect(far < 50 || x.motionBlur, "\(m.id) goes \(Int(far)) pixels from one picture to the next")
        }
    }

    /// A filled shape isn't there before its outline has drawn itself, whether it has one of its own or not. An open line stays as it is.
    @Test func shapesFillUpLast() throws {
        for (shape, line, fills) in [("star", 0.0, true), ("star", 12, true), ("arc", 24, false)] {
            var c = Self.clip(.shape, plain: true)
            c.props = ["shape": .init(.text(shape)), "fill": "#B48EF7", "strokeWidth": Prop(.number(line))]
            let k = Self.comp(c), on = Self.apply(try #require(PresetRegistry.shared.motions.first { $0.id == "drawOn" }), c, k), off = Self.apply(try #require(PresetRegistry.shared.motions.first { $0.id == "drawOff" }), c, k)
            func filled(_ x: Clip, _ t: Double) -> Double { x.prop("fill").keyed(at: t, path: false).color.a }
            #expect(filled(on, 0.3) == (fills ? 0 : 1) && filled(on, 1.1) == 1, "\(shape) \(line)")
            #expect(filled(off, 1) == 1 && filled(off, c.duration - 0.2) == (fills ? 0 : 1), "\(shape) \(line)")
            #expect(on.prop("strokeWidth").keyed(at: 0.3, path: false).number > 0 && (line == 0 || on.props["strokeWidth"] == c.props["strokeWidth"]))
        }
    }

    /// Keyframes and expressions people made stay: an accent lies on top of them and takes itself off again.
    @Test func keepsWhatIsThere() throws {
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
        // On the second part of a clip that was cut, expressions run on. They still do when a move that needed room is taken away.
        var whole = Self.clip(.image, plain: true)
        whole.props["scale"] = Prop(.point(Vec2(100, 100)), expression: "wiggle(1, 3)")
        let part = try #require(Timeline.split(whole, at: 3, id: "c8")).1, k8 = Self.comp(part), size = Vec2(1920, 1080)
        for m in Self.moves(.camera, .image) {
            var x = Self.apply(m, part, k8, size: size)
            MotionPreset.remove(.camera, from: &x, comp: k8, size: size)
            #expect(x.props["scale"] == part.props["scale"], "\(m.id): \(String(describing: x.props["scale"]))")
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

    /// A flowing hand is for words that begin with a capital. In nothing but capitals nobody can read it: they get other letters, also when they are typed later.
    @Test func capitalsCanBeRead() throws {
        for t in TitlePresets.all {
            let comp = Self.comp(Self.formats[0]), loud = t.build(t.fields.map { $0.example.uppercased() }, .init(comp: comp, start: 0, duration: t.duration))
            #expect(!loud.contains { $0.prop("font").value.text == "Snell Roundhand" }, "\(t.id)")
        }
        var p = try TitleUseTests.add(#require(TitlePresets.all.first { $0.id == "neonSign" }), ["Open Late"])
        let fonts = { (p: Project) in Set(TitleUseTests.title(p).map { $0.prop("font").value.text }) }
        #expect(fonts(p) == ["Snell Roundhand"])
        try TitleUseTests.type("THE END", TitleUseTests.clip("Core", p), &p)
        #expect(fonts(p) == ["Arial Rounded MT Bold"])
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
                    guard n == 0, f.0 == 1920, !["glitchTitle", "scaleRush", "chromeTitle"].contains(t.id) else { continue }
                    let first = try at(0).area / rest.area, last = try at(d - empty.frame).area / rest.area
                    #expect(first < 0.02 && last < 0.5, "\(t.id): \(first) at the start, \(last) at the end")
                }
            }
        }
    }
}

/// Titles that change after they were added: other words, lines that go and come back, another place, color or frame.
@Suite struct TitleUseTests {
    init() { _ = library }

    /// The clips of a title as they come to lie on the timeline: on frames.
    static func onFrames(_ list: [Clip], _ c: Comp) -> [Clip] { list.map { k in var k = k; k.start = max(0, c.snapToFrame(k.start)); k.duration = max(c.frame, c.snapToFrame(k.duration)); return k } }

    /// A project with a title in it, added the way the app and the commands do it, and read back from its file.
    static func add(_ t: TitlePreset, _ texts: [String], _ f: (Int, Int, Double) = (1920, 1080, 30), color: RGBA? = nil, duration: Double? = nil) throws -> Project {
        var p = Project(id: "p", name: "P", width: f.0, height: f.1, fps: f.2), ids: [ID: ID] = [:]
        p.comps[0].clips = [Clip(id: p.newID("c"), kind: .solid, name: "Background", duration: 60)]
        let made = onFrames(t.build(texts, .init(comp: p.comps[0], start: p.comps[0].snapToFrame(2), duration: duration ?? t.duration, color: color)), p.comps[0]), link = made.count > 1 ? p.newID("l") : nil
        for k in made { ids[k.id] = p.newID("c") }
        for m in made {
            var k = m
            k.id = ids[m.id] ?? ""; k.lane += 2; k.link = link
            k.parent = m.parent.flatMap { ids[$0] }
            k.matte = m.matte.flatMap { x in ids[x.clip].map { Matte(clip: $0, kind: x.kind, inverted: x.inverted) } }
            for i in k.effects.indices { k.effects[i].id = p.newID("e") }
            p.comps[0].clips.append(k)
        }
        return try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
    }

    /// The clip that shows a field, where it isn't called like it.
    static let called = ["captionPop Text": "Caption", "captionBoxes Text": "Caption", "captionPlain Text": "Caption", "captionKaraoke Text": "Line", "neonSign Sign": "Core", "typewriterTitle Text": "Typing",
                         "lowerBubble Text": "Speech", "rollingCredits Credits": "Names"]
    static let cut = ["wordSlam", "scaleRush", "stackedLines"]
    static let withLines = TitlePresets.all.filter { $0.fields.count > 1 }.map(\.id)

    static func title(_ p: Project) -> [Clip] { Array(p.comps[0].clips.dropFirst()) }
    static func clip(_ name: String, _ p: Project) throws -> Clip { try #require(title(p).first { $0.name == name }) }
    static func clip(_ field: Int, of t: TitlePreset, _ p: Project) throws -> Clip { try clip(called["\(t.id) \(t.fields[field].name)"] ?? t.fields[field].name, p) }

    /// Changes a clip, and lets its title follow as the app does after every change.
    @discardableResult static func change(_ k: Clip, _ p: inout Project, _ f: (inout Clip) -> Void) throws -> [ID] {
        let before = p
        f(&p.comps[0].clips[try #require(p.comps[0].index(k.id))])
        return TitleUse.follow(from: before, to: &p)
    }
    /// The app calls a clip what it says, as long as it is called what it said before.
    @discardableResult static func type(_ text: String, _ k: Clip, _ p: inout Project) throws -> [ID] {
        func name(_ s: String) -> String { s.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "Text" }
        return try change(k, &p) { k in
            if k.name == name(k.prop("text").value.text) { k.name = name(text) }
            k.props["text"] = Prop(.text(text))
        }
    }

    static func near(_ a: Prop, _ b: Prop) -> Bool {
        func near(_ x: Value, _ y: Value) -> Bool {
            if case .outline(let a) = x, case .outline(let b) = y { return zip(a.points, b.points).allSatisfy { ($0.p - $1.p).length < 1e-3 } }
            guard let a = x.components, let b = y.components, a.count == b.count else { return x == y }
            return zip(a, b).allSatisfy { abs($0 - $1) <= 3e-3 * max(1, abs($0)) }
        }
        return a.keys.count == b.keys.count && (a.keys.isEmpty ? near(a.value, b.value) : zip(a.keys, b.keys).allSatisfy { abs($0.t - $1.t) < 1e-3 && near($0.v, $1.v) && $0.out == $1.out && $0.curve == $1.curve })
    }

    /// What is different from the same title made of these words in the first place.
    static func off(_ p: Project, _ t: TitlePreset, _ texts: [String], color: RGBA? = nil, start: Double = 2, duration: Double? = nil, but skip: Set<String> = [], without: String? = nil) -> [String] {
        let c = p.comps[0], fresh = onFrames(t.build(texts, .init(comp: c, start: c.snapToFrame(start), duration: duration ?? t.duration, color: color)), c).filter { $0.name != without }, mine = title(p)
        func order(_ l: [Clip]) -> [Clip] { l.sorted { $0.lane == $1.lane ? $0.start < $1.start : $0.lane < $1.lane } }
        guard mine.count == fresh.count else { return ["\(order(mine).map(\.name)) instead of \(order(fresh).map(\.name))"] }
        var out: [String] = []
        // A lane that somebody emptied may stay empty.
        func place(_ k: Clip, _ l: [Clip]) -> Int { Set(l.map(\.lane)).filter { $0 < k.lane }.count }
        for (k, n) in zip(order(mine), order(fresh)) {
            if k.kind != n.kind || place(k, mine) != place(n, fresh) || abs(k.start - n.start) > 1e-3 || abs(k.duration - n.duration) > 1e-3 { out.append("\(k.name): \(place(k, mine)) \(k.start)…\(k.end) instead of \(place(n, fresh)) \(n.start)…\(n.end)") }
            if mine.count > 1 && k.link == nil || k.link != mine[0].link { out.append("\(k.name): link \(k.link ?? "none")") }
            if k.enabled != n.enabled { out.append("\(k.name) is \(k.enabled ? "seen" : "hidden")") }
            for (a, b) in [(k.parent, n.parent), (k.matte?.clip, n.matte?.clip)] {
                if mine.first(where: { $0.id == a })?.name != fresh.first(where: { $0.id == b })?.name { out.append("\(k.name): follows \(a ?? "none")") }
            }
            for id in Set(k.props.keys).union(n.props.keys) where !skip.contains(id) && !near(k.prop(id), n.prop(id)) { out.append("\(k.name).\(id): \(k.prop(id).look) instead of \(n.prop(id).look)") }
            for (a, b) in zip(k.effects, n.effects) { for (id, v) in b.params where a.params[id].map({ !near($0, v) }) ?? true { out.append("\(k.name): \(b.type).\(id)") } }
        }
        return out
    }

    /// The most important one: whatever is typed over a title, it ends up as if it had been made with these words.
    @Test(arguments: TitlePresets.all.map(\.id)) func followsItsWords(_ id: String) throws {
        let t = try #require(PresetRegistry.shared.title(id))
        // (The last one because its seconds aren't whole frames.)
        for (f, lengths) in [(TitlePresetTests.formats[0], [false, true]), (TitlePresetTests.formats[1], [false, true]), (TitlePresetTests.formats[3], [false])] {
            for long in lengths {
                var p = try Self.add(t, [], f), texts = t.fields.map(\.example)
                /// Also in between, when only some of the words are new.
                func check() { let off = Self.off(p, t, texts); #expect(off.isEmpty, "\(id), \(f), \(texts): \(off.prefix(4))") }
                if Self.cut.contains(id) {
                    let words = Self.title(p).sorted { $0.start == $1.start ? $0.lane < $1.lane : $0.start < $1.start }
                    var says = words.map { $0.prop("text").value.text }
                    for (i, k) in words.enumerated() {
                        says[i] = long ? "Remarkable \(i)" : String("XYZABC".dropFirst(i).prefix(2))
                        try Self.type(says[i], k, &p)
                        texts = [says.joined(separator: "\n")]
                        check()
                    }
                } else {
                    for i in t.fields.indices {
                        texts[i] = long ? "The complete and slightly embarrassing history of \(i)" : "Oh \(i)"
                        switch "\(id) \(t.fields[i].name)" {
                        case "countdownNumber Number": texts[i] = long ? "12" : "2"
                        case "verticalRoll Words": texts[i] = long ? "mountains\nrivers\nextraordinary weather\nlakes\nsnow" : "a\nb"
                        case "rollingCredits Credits":
                            // Somebody types in the column of the names, one line more than there are jobs.
                            let names = "Zoe\nMaximilian Featherstonehaugh\nIda\n\nBo\n\nEveryone else" + (long ? "\nAnd you" : ""), roles = try Self.clip("Roles", p).prop("text").value.text
                            texts[i] = TitleMotion.rows(roles: roles, names: names)
                            try Self.type(names, try Self.clip("Names", p), &p)
                            check()
                            continue
                        default: break
                        }
                        try Self.type(texts[i], try Self.clip(i, of: t, p), &p)
                        check()
                    }
                }
            }
        }
    }

    /// Letter by letter, through the moment when there is nothing left, and the one when the text is the same as the name of the clip.
    @Test func followsEveryLetter() throws {
        for (id, field) in [("lowerBar", 0), ("lowerBoxes", 1), ("splitLine", 1), ("glitchTitle", 0), ("captionKaraoke", 0), ("typewriterTitle", 0), ("cleanTitle", 0), ("lowerBubble", 1)] {
            let t = try #require(PresetRegistry.shared.title(id))
            var p = try Self.add(t, []), texts = t.fields.map(\.example), now = texts[field]
            let k = try Self.clip(field, of: t, p), new = "\(k.name) Lee, \nboth of them"
            for _ in now { now.removeLast(); try Self.type(now, k, &p) }
            #expect(Self.title(p).count == t.build([], .init(comp: p.comps[0], start: 0, duration: t.duration)).count, "\(id) loses clips while somebody types")
            for c in new { now.append(c); try Self.type(now, k, &p); #expect(p.comps[0].clip(k.id)?.prop("text").value.text == now, "\(id) changes what is being typed") }
            texts[field] = new
            let off = Self.off(p, t, texts)
            #expect(off.isEmpty, "\(id): \(off.prefix(4))")
        }
    }

    /// Without its words a line looks as if it had been left out. Its clips stay, to be typed in again.
    @Test(arguments: withLines) func emptyLinesTakeNoRoom(_ id: String) throws {
        let t = try #require(PresetRegistry.shared.title(id))
        for (i, field) in t.fields.enumerated() where "\(id) \(field.name)" != "rollingCredits Credits" {
            var p = try Self.add(t, []), texts = t.fields.map(\.example)
            let k = try Self.clip(i, of: t, p), all = Self.title(p).map(\.id), was = k.prop("text").look.text
            try Self.type("", k, &p)
            texts[i] = " "
            let bare = Self.onFrames(t.build(texts, .init(comp: p.comps[0], start: p.comps[0].snapToFrame(2), duration: t.duration)), p.comps[0]), now = Self.title(p)
            #expect(now.map(\.id) == all, "\(id) without \(field.name): clips come or go")
            for c in now where c.id != k.id {
                guard let n = bare.first(where: { $0.name == c.name }) else { #expect(!c.enabled || c.prop("text").value.text == "" && c.kind == .text, "\(id) without \(field.name): \(c.name) is still there"); continue }
                #expect(c.enabled && abs(c.start - n.start) < 1e-3 && abs(c.duration - n.duration) < 1e-3, "\(id) without \(field.name): \(c.name)")
                for x in Set(c.props.keys).union(n.props.keys) { #expect(Self.near(c.prop(x), n.prop(x)), "\(id) without \(field.name): \(c.name).\(x)") }
                func name(_ x: ID?, _ list: [Clip]) -> String? { list.first { $0.id == x }?.name }
                #expect(name(c.parent, now) == name(n.parent, bare) && name(c.matte?.clip, now) == name(n.matte?.clip, bare), "\(id) without \(field.name): \(c.name) hangs on something else")
            }
            try Self.type(was, k, &p)
            #expect(Self.off(p, t, []).isEmpty, "\(id), \(field.name) typed again: \(Self.off(p, t, []).prefix(4))")
        }
    }

    /// All numbers of a countdown come from the first one, also when the app puts a keyframe at the playhead for what is typed.
    @Test func countsFromAnyNumber() throws {
        let t = try #require(PresetRegistry.shared.title("countdownNumber"))
        func put(_ s: String, at time: Double, _ p: inout Project) throws {
            try Self.change(try Self.clip("Number", p), &p) { k in
                var x = k.prop("text")
                if x.keys.isEmpty { x.value = .text(s) } else { x.setKey(time, .text(s), path: false, tolerance: 0.017) }
                k.props["text"] = x
            }
        }
        for time in [0, 0.5, 0.9] {
            var p = try Self.add(t, [])
            for says in ["5", "1", "10"] {
                try put(says, at: time, &p)
                let off = Self.off(p, t, [says, "Go!"])
                #expect(off.isEmpty, "\(says) at \(time): \(off.prefix(4))")
                p = try Self.add(t, [])
            }
            // One digit after the other, once the old one is gone.
            try put("", at: time, &p)
            #expect(try Self.clip("Number", p).prop("text") == "")
            try put("1", at: time, &p)
            try put("12", at: time, &p)
            #expect(Self.off(p, t, ["12", "Go!"]).isEmpty)
        }
        // They share the time that it has now: one that got too short for all of them, and one that got another number with its length.
        for (says, long) in [(nil, 0.8), ("5", 2), ("12", 7)] as [(String?, Double)] {
            var p = try Self.add(t, ["8", "Go!"])
            let old = p, use = try #require(TitleUse.find(try Self.clip("Number", p).id, in: p.comps[0]))
            use.setLength(long, in: &p, comp: "main")
            if let says { let i = try #require(p.comps[0].index(try Self.clip("Number", p).id)); p.comps[0].clips[i].props["text"] = Prop(.text(says)) }
            TitleUse.follow(from: old, to: &p)
            let off = Self.off(p, t, [says ?? "8", "Go!"], duration: long)
            #expect(off.isEmpty, "\(says ?? "-") \(long): \(off.prefix(4))")
        }
        // Later numbers are changed one by one.
        var p = try Self.add(t, [])
        try put("Two", at: 1.5, &p)
        #expect(try Self.clip("Number", p).prop("text").keys.map(\.v.text) == ["3", "2", "Two", "1"])
    }

    /// What somebody changed stays, and the whole title stays where it was put.
    @Test func keepsWhatWasChanged() throws {
        let t = try #require(PresetRegistry.shared.title("lowerBar")), by = Vec2(200, -340)
        var p = try Self.add(t, [], color: RGBA(hex: 0x12D672))
        for i in p.comps[0].clips.indices.dropFirst() { p.comps[0].clips[i].props["position"] = p.comps[0].clips[i].prop("position").map { .point($0.point + by) } }
        try Self.change(try Self.clip("Name", p), &p) { $0.props["color"] = Prop(.color(RGBA(hex: 0xFFEE00))); $0.props["font"] = "Futura" }
        try Self.change(try Self.clip("Bar", p), &p) { $0.props["opacity"] = 60; $0.name = "Dark Bar" }
        let role = try Self.clip("Role", p)
        #expect(TitleUse.find(role.id, in: p.comps[0])?.color.map { $0.g > 0.8 && $0.r < 0.1 } == true)
        // The bar has a name of its own now, so it isn't part of the title any more; the rest is.
        let bar = try Self.clip("Dark Bar", p), long = "Head of absolutely everything in this building"
        let moved = try Self.type(long, role, &p)
        #expect(!moved.contains(bar.id) && p.comps[0].clip(bar.id) == bar)
        try Self.change(bar, &p) { $0.name = "Bar" }
        try Self.type("Maximiliana Featherstonehaugh", try Self.clip("Name", p), &p)
        let fresh = t.build(["Maximiliana Featherstonehaugh", long], .init(comp: p.comps[0], start: 2, duration: t.duration, color: RGBA(hex: 0x12D672)))
        for n in fresh {
            let k = try Self.clip(n.name, p)
            #expect((k.prop("position").value.point - n.prop("position").value.point - by).length < 0.05, "\(n.name) isn't where the title was put")
            if n.name != "Bar" { for id in ["size", "wrap"] where n.kind == .text { #expect(Self.near(k.prop(id), n.prop(id)), "\(n.name).\(id)") } }
        }
        let name = try Self.clip("Name", p)
        #expect(name.prop("color").value.color == RGBA(hex: 0xFFEE00) && name.prop("font").value.text == "Futura")
        #expect(try Self.clip("Bar", p).prop("opacity").value.number == 60)
        // A name that hangs on a helper of somebody's own doesn't change over to the bubble when that comes.
        for own in [true, false] {
            let bubble = try #require(PresetRegistry.shared.title("lowerBubble"))
            var q = try Self.add(bubble, [" ", "Ben"])
            let k = try Self.clip("Name", q), helper = Clip(id: q.newID("c"), kind: .null, name: "Helper", lane: 9, start: 2, duration: 4)
            q.comps[0].clips.append(helper)
            if own { try Self.change(k, &q) { $0.parent = helper.id } }
            try #require(TitleUse.find(k.id, in: q.comps[0])).rewrite(["Hello", "Ben"], in: &q, comp: "main")
            #expect(try Self.clip("Name", q).parent == (own ? helper.id : try Self.clip("Bubble", q).id))
        }
    }

    /// Made larger as a whole, texts by their scale and shapes by their size, as the picture's handles do it.
    @Test func staysAsLargeAsItWasMade() throws {
        for id in ["lowerBoxes", "boxedTitle", "cleanTitle", "captionPop"] {
            let t = try #require(PresetRegistry.shared.title(id)), k = 1.4, by = Vec2(31, -52)
            var p = try Self.add(t, [])
            for i in p.comps[0].clips.indices.dropFirst() {
                var c = p.comps[0].clips[i]
                c.props["position"] = c.prop("position").grown(k, by)
                for s in c.kind == .shape ? ["shapeSize", "anchor"] : ["scale"] { c.props[s] = c.prop(s).grown(k) }
                p.comps[0].clips[i] = c
            }
            var texts = t.fields.map(\.example)
            texts[0] = "Something longer than before"
            try Self.type(texts[0], try Self.clip(0, of: t, p), &p)
            for n in t.build(texts, .init(comp: p.comps[0], start: 2, duration: t.duration)) {
                let c = try Self.clip(n.name, p)
                #expect((c.prop("position").look.point - n.prop("position").look.point * k - by).length < 0.1, "\(id): \(n.name) is somewhere else")
                #expect(n.kind == .shape ? (c.prop("shapeSize").value.point - n.prop("shapeSize").value.point * k).length < 0.5 : Self.near(c.prop("size"), n.prop("size")), "\(id): \(n.name) has another size")
            }
        }
    }

    @Test func linesGoAndComeBack() throws {
        for id in Self.withLines { let t = try #require(PresetRegistry.shared.title(id)); for field in t.fields.indices where id != "rollingCredits" || field == 0 {
            let all = t.fields.map(\.example)
            var p = try Self.add(t, []), some = all
            some[field] = " "
            func lanes() -> [String: Int] { Dictionary(uniqueKeysWithValues: Self.title(p).map { ($0.name, $0.lane) }) }
            // Somebody deletes the text: what belonged to it goes too, and the rest closes up. (Some are never without one of their texts.)
            let before = p, first = lanes(), text = try Self.clip(field, of: t, p), always = t.build(some, .init(comp: p.comps[0], start: 0, duration: t.duration)).contains { $0.name == text.name }
            Timeline.remove(Set(Self.title(p).filter { $0.kind == .text && $0.prop("text") == text.prop("text") }.map(\.id)), comp: "main", in: &p)
            TitleUse.follow(from: before, to: &p)
            let off = Self.off(p, t, some, without: always ? text.name : nil)
            #expect(off.isEmpty, "\(id) without \(t.fields[field].name): \(off.prefix(4))")
            // Words for all fields bring it back.
            let use = try #require(TitleUse.find(Self.title(p)[0].id, in: p.comps[0]), "\(id) without \(t.fields[field].name) isn't found")
            #expect(use.preset.id == id && use.texts[field] == nil && use.texts.filter { $0 != nil }.count == all.count - 1, "\(id) without \(t.fields[field].name): \(use.preset.id) \(use.texts)")
            let clips = use.rewrite(all, in: &p, comp: "main")
            #expect(Set(clips) == Set(Self.title(p).map(\.id)) && Self.off(p, t, all).isEmpty, "\(id): \(Self.off(p, t, all).prefix(4))")
            #expect(lanes() == first, "\(id): \(lanes()) instead of \(first)")
        } }
        // Credits without their left column stand in the middle. Without the names there is nothing left to roll but the title.
        let roll = try #require(PresetRegistry.shared.title("rollingCredits"))
        for (name, left) in [("Roles", "Ada Holm\nBen Ito"), ("Names", " ")] {
            var p = try Self.add(roll, ["Boats", "Director: Ada Holm\nCamera: Ben Ito"])
            let before = p
            Timeline.remove([try Self.clip(name, p).id], comp: "main", in: &p)
            TitleUse.follow(from: before, to: &p)
            #expect(Self.off(p, roll, ["Boats", left]).isEmpty, "without \(name): \(Self.off(p, roll, ["Boats", left]).prefix(4))")
        }
        // A word out of the middle: the others keep their clips and share the time.
        let t = try #require(PresetRegistry.shared.title("wordSlam"))
        var p = try Self.add(t, ["Less\ntalk\nmore\nclay"])
        let before = p, words = Self.title(p)
        Timeline.remove([words[1].id], comp: "main", in: &p)
        TitleUse.follow(from: before, to: &p)
        #expect(Self.title(p).map(\.id) == [words[0].id, words[2].id, words[3].id] && Self.off(p, t, ["Less\nmore\nclay"]).isEmpty, "\(Self.off(p, t, ["Less\nmore\nclay"]).prefix(4))")
        // What was cut away with its time is no line that somebody took out. And the one that is left alone isn't cut up into its words.
        for id in ["wordSlam", "scaleRush", "stackedLines"] {
            let t = try #require(PresetRegistry.shared.title(id))
            var p = try Self.add(t, ["Rome, 1962\nSummer again"])
            func says() -> [String] { Self.title(p).map { $0.prop("text").value.text } }
            let before = p, last = try #require(Self.title(p).first { $0.prop("text").value.text == "Summer again" })
            Timeline.remove([last.id], comp: "main", in: &p)
            let cut = p.comps[0].clips
            #expect(TitleUse.follow(from: before, to: &p, lines: false).isEmpty && p.comps[0].clips == cut)
            TitleUse.follow(from: before, to: &p)
            #expect(says() == ["Rome, 1962"], "\(id): \(says())")
            try Self.change(Self.title(p)[0], &p) { $0.props["text"] = "Rome, 1963 again" }
            #expect(says() == ["Rome, 1963 again"], "\(id): \(says())")
        }
        // Where words overlap they alternate between two lanes. They still do, and one that is locked isn't written over.
        let rush = try #require(PresetRegistry.shared.title("scaleRush"))
        for locked in [false, true] {
            var p = try Self.add(rush, ["Less\ntalk\nmore\nclay"])
            let all = Self.title(p).sorted { $0.start < $1.start }
            if locked { p.comps[0].clips[try #require(p.comps[0].index(all[2].id))].locked = true }
            let before = p
            Timeline.remove([all[1].id], comp: "main", in: &p)
            TitleUse.follow(from: before, to: &p)
            if !locked { #expect(Self.off(p, rush, ["Less\nmore\nclay"]).isEmpty, "\(Self.off(p, rush, ["Less\nmore\nclay"]).prefix(4))") }
            for k in Self.title(p) { #expect(Timeline.isFree(k.lane, k.start, k.end, in: p.comps[0], except: [k.id]), "\(k.name) lies over another word on lane \(k.lane)") }
        }
        // All of it: nothing comes back.
        let full = p
        Timeline.remove(Set(Self.title(p).map(\.id)), comp: "main", in: &p)
        #expect(TitleUse.follow(from: full, to: &p).isEmpty && Self.title(p).isEmpty)
    }

    @Test func takesOtherWordsAndColors() throws {
        let green = RGBA(hex: 0x12D672), other = RGBA(hex: 0xFF7A2E)
        for t in TitlePresets.all {
            var p = try Self.add(t, [], color: green), texts = t.fields.map { _ in "Seven words that nobody has planned for" }
            if t.id == "countdownNumber" { texts[0] = "5" }
            let first = Self.title(p), use = try #require(TitleUse.find(first[first.count - 1].id, in: p.comps[0]), "\(t.id) isn't found")
            #expect(use.preset.id == t.id && Set(use.clips) == Set(first.map(\.id)), "\(t.id) is taken for \(use.preset.id)")
            #expect(use.color.map { Self.near(Prop(.color($0)), Prop(.color(green))) } ?? !first.contains { k in k.specs.contains { k.prop($0.id).look == .color(green) } }, "\(t.id): \(String(describing: use.color))")
            // Somebody else's clips are where new ones would go.
            p.comps[0].clips.append(Clip(id: p.newID("c"), kind: .solid, lane: first.map(\.lane).max()! + 1, start: 0, duration: 60))
            let before = p
            use.rewrite(texts, color: other, in: &p, comp: "main")
            // It is all done then: what follows every change finds nothing left to do.
            let done = p
            TitleUse.follow(from: before, to: &p, edges: true)
            #expect(p.comps[0].clips == done.comps[0].clips, "\(t.id) is laid out a second time")
            #expect(Set(p.comps[0].clips.map(\.id)).count == p.comps[0].clips.count)
            for (i, k) in p.comps[0].clips.enumerated() { #expect(!p.comps[0].clips[..<i].contains { $0.lane == k.lane && $0.start < k.end - 1e-3 && $0.end > k.start + 1e-3 }, "\(t.id): \(k.name) lies over another clip") }
            p.comps[0].clips.removeAll { $0.kind == .solid && $0.lane > 0 }
            let off = Self.off(p, t, texts, color: other)
            #expect(off.isEmpty, "\(t.id): \(off.prefix(4))")
        }
    }

    /// Another frame, with or without everything in it growing along: the title is set anew for it.
    @Test func followsTheFrame() throws {
        for id in ["cleanTitle", "lowerBar", "splitLine", "boxedTitle", "endCard", "captionPop", "quoteCard"] {
            let t = try #require(PresetRegistry.shared.title(id))
            var p = try Self.add(t, [])
            let before = p
            p.comps[0].width = 1080; p.comps[0].height = 1920
            TitleUse.follow(from: before, to: &p)
            #expect(Self.off(p, t, []).isEmpty, "\(id): \(Self.off(p, t, []).prefix(4))")
        }
    }

    /// Where words take turns and one of them is locked, the others don't spread over it when there are fewer or more of them.
    @Test(arguments: cut) func aLockedWordIsInTheWay(_ id: String) throws {
        let t = try #require(PresetRegistry.shared.title(id))
        for (locked, typed) in [(2, 1), (3, 0), (0, 2), (1, 3)] {
            for text in [" ", "", "five six"] {
                var p = try Self.add(t, ["One two three four"])
                let words = Self.title(p).filter { $0.kind == .text }.sorted { ($0.start, -$0.lane) < ($1.start, -$1.lane) }
                guard words.indices.contains(max(locked, typed)) else { continue }
                p.comps[0].clips[try #require(p.comps[0].index(words[locked].id))].locked = true
                let was = p.comps[0].clip(words[locked].id)
                try Self.type(text, words[typed], &p)
                let all = Self.title(p)
                #expect(p.comps[0].clip(words[locked].id) == was, "\(id): word \(locked) is locked, \(typed) became “\(text)”")
                for k in all { #expect(Timeline.isFree(k.lane, k.start, k.end, in: p.comps[0], except: [k.id]), "\(id): word \(locked) is locked, \(typed) became “\(text)”: \(k.name) lies over another") }
            }
        }
    }

    /// A line that comes back takes its place among the other parts, around what somebody put between them. If a part is locked, it goes on top.
    @Test(arguments: [false, true]) func bringsLinesBackAroundOtherClips(_ locked: Bool) throws {
        let t = try #require(PresetRegistry.shared.title("splitLine"))
        var p = try Self.add(t, [])
        func lanes() -> [String: Int] { Dictionary(uniqueKeysWithValues: p.comps[0].clips.map { ($0.name, $0.lane) }) }
        let middle = try Self.clip("Subtitle Window", p).lane
        for i in p.comps[0].clips.indices {
            if locked, p.comps[0].clips[i].name == "Line" { p.comps[0].clips[i].locked = true }
            if !locked, p.comps[0].clips[i].lane >= middle { p.comps[0].clips[i].lane += 1 }
        }
        if !locked { p.comps[0].clips.append(Clip(id: p.newID("c"), kind: .solid, name: "Own", lane: middle, start: 3, duration: 2)) }
        let before = p, first = lanes()
        Timeline.remove([try Self.clip("Title", p).id], comp: "main", in: &p)
        TitleUse.follow(from: before, to: &p)
        let rest = first.filter { !$0.key.hasPrefix("Title") }
        #expect(lanes() == rest)
        let use = try #require(TitleUse.find(try Self.clip("Subtitle", p).id, in: p.comps[0]))
        use.rewrite(t.fields.map(\.example), in: &p, comp: "main")
        let now = lanes(), title = try Self.clip("Title", p), window = try Self.clip("Title Window", p)
        #expect(title.matte?.clip == window.id && now.filter { rest[$0.key] != nil } == rest && now.count == first.count)
        #expect(locked ? min(title.lane, window.lane) > rest.values.max() ?? 0 : now == first, "\(now) instead of \(first)")
        guard !locked else { return }
        // Now something else is where the line would go, and the next lane is hidden.
        Timeline.remove([title.id, window.id], comp: "main", in: &p)
        let taken = window.lane
        p.comps[0].clips.append(Clip(id: p.newID("c"), kind: .solid, name: "Other", lane: taken, start: 3, duration: 2))
        p.comps[0].lanes[taken + 1] = Lane(hidden: true)
        let again = try #require(TitleUse.find(try Self.clip("Subtitle", p).id, in: p.comps[0]))
        again.rewrite(t.fields.map(\.example), in: &p, comp: "main")
        let end = lanes(), order = ["Line", "Title Window", "Title", "Subtitle Window", "Subtitle"].compactMap { end[$0] }
        #expect(order.count == 5 && order == Array(Set(order)).sorted() && end["Other"] == taken && end["Own"] == middle, "\(end)")
        for k in Self.title(p) { #expect(!p.comps[0].lane(k.lane).hidden && Timeline.isFree(k.lane, k.start, k.end, in: p.comps[0], except: [k.id]), "\(k.name) is on lane \(k.lane)") }
    }
    @Test func leavesOtherThingsAlone() throws {
        // Texts of one's own, with names that titles have too.
        var p = try Self.add(try #require(PresetRegistry.shared.title("cleanTitle")), [])
        for name in ["Title", "Caption", "HELLO", "Name"] {
            var k = Clip(id: p.newID("c"), kind: .text, name: name, lane: 9, start: 10, duration: 4)
            k.props = ["text": "HELLO", "size": 120, "position": Prop(.point(Vec2(30, 40)))]
            p.comps[0].clips.append(k)
            #expect(TitleUse.find(k.id, in: p.comps[0]) == nil)
            let before = p
            #expect(try Self.type("A much longer text than this was", k, &p).isEmpty)
            #expect(p.comps[0].clips.dropLast() == before.comps[0].clips.dropLast())
            p.comps[0].clips.removeLast()
        }
        // Titles that were taken apart, cut in two or locked don't change behind somebody's back.
        var q = p
        for i in q.comps[0].clips.indices { q.comps[0].clips[i].link = nil }
        let loose = try Self.clip("Title", q)
        #expect(try Self.type("Something else entirely", loose, &q).isEmpty)
        q = p
        q.comps[0].lanes[try Self.clip("Subtitle", q).lane] = Lane(locked: true)
        let title = try Self.clip("Title", q), changed = try Self.type("Something\nelse", title, &q)
        #expect(changed == [title.id])
    }

    /// Dragged at its start or its end, a title is as if it had been made for that time, whichever of its clips somebody takes there.
    @Test(arguments: TitlePresets.all.map(\.id)) func followsItsEdges(_ id: String) throws {
        let t = try #require(PresetRegistry.shared.title(id)), p = try Self.add(t, []), c = p.comps[0], all = Self.title(p), near = max(0.3, t.duration * 0.1)
        let from = try #require(all.map(\.start).min()), to = try #require(all.map(\.end).max())
        for (atStart, by) in [(false, 2), (false, c.snapToFrame(t.duration * 0.6) - t.duration), (true, -0.8)] {
            let there = all.filter { atStart ? $0.start - from < near : to - $0.end < near }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
            for k in Set([there[0].id, there[there.count - 1].id]).compactMap(c.clip) {
                var q = p
                Timeline.trim(k.id, atStart: atStart, to: (atStart ? k.start : k.end) + by, comp: c.id, in: &q)
                // (The last of some words can't end before it begins.)
                let now = try #require(q.comps[0].clip(k.id)), by = atStart ? now.start - k.start : now.end - k.end
                TitleUse.follow(from: p, to: &q, edges: true)
                let off = Self.off(q, t, [], start: atStart ? 2 + by : 2, duration: atStart ? t.duration - by : t.duration + by)
                #expect(off.isEmpty, "\(id) by \(k.name), \(atStart ? "start" : "end") \(by): \(off.prefix(4))")
            }
        }
        // As a whole it gets any length, also one that would cut off its last word.
        for by in [2, c.snapToFrame(t.duration * 0.4) - t.duration] {
            var q = p
            try #require(TitleUse.find(all[0].id, in: c)).setLength(to - from + by, in: &q, comp: c.id)
            let done = q, off = Self.off(q, t, [], duration: t.duration + by)
            TitleUse.follow(from: p, to: &q)
            #expect(off.isEmpty && q == done, "\(id) lasts \(by) more: \(off.prefix(4))")
        }
    }

    /// What somebody changed in it goes along with its edge. One clip can still be dragged alone, and what was cut in two stays as it is.
    @Test func edgesAndHands() throws {
        let t = try #require(PresetRegistry.shared.title("lowerLine"))
        var p = try Self.add(t, [])
        let line = try Self.clip("Line", p), name = try Self.clip("Name", p), i = try #require(p.comps[0].index(name.id))
        p.comps[0].clips[i].props["rotation"] = Prop(.number(0), keys: [Keyframe(name.duration - 0.5, 0), Keyframe(name.duration, 20)])
        p.comps[0].clips[i].props["rotationX"] = Prop(.number(0), keys: [Keyframe(2, 0), Keyframe(2.4, 20)])
        func drag(_ by: Double, edges: Bool = true, _ more: (inout Project) -> Void = { _ in }) throws -> Project {
            var a = p
            more(&a)
            var b = a
            Timeline.trim(line.id, atStart: false, to: line.end + by, comp: "main", in: &b)
            TitleUse.follow(from: a, to: &b, edges: edges)
            return b
        }
        func times(_ k: Clip, _ id: String) -> [Double] { k.prop(id).keys.map { ($0.t * 1000).rounded() / 1000 } }
        let long = try Self.clip("Name", try drag(3)), was = p.comps[0].clips[i]
        #expect(abs(long.duration - name.duration - 3) < 1e-6 && times(long, "rotation") == times(was, "rotation").map { $0 + 3 } && times(long, "rotationX") == [2, 2.4])
        let alone = try Self.clip("Name", try drag(3, edges: false))
        #expect(alone == was)
        // Something is in the way of one of them: there the others stop as well.
        let wall = Clip(id: "wall", kind: .solid, name: "Wall", lane: name.lane, start: name.end + 1, duration: 2)
        let near = try drag(3) { $0.comps[0].clips.append(wall) }
        let there = try (Self.clip("Name", near).end, Self.clip("Line", near).end)
        #expect(abs(there.0 - wall.start) < 1e-6 && abs(there.1 - line.end - 1) < 1e-6)
        var cut = p
        Timeline.blade(Set(Self.title(p).map(\.id)), at: 4, comp: "main", in: &cut)
        let halves = cut
        #expect(TitleUse.follow(from: p, to: &cut, edges: true).isEmpty && cut == halves)
    }

    /// Cut in pieces, or with some of them gone, a title can't always follow. Then its clips don't come to lie over each other or before the start.
    @Test(arguments: TitlePresets.all.map(\.id)) func piecesKeepApart(_ id: String) throws {
        let t = try #require(PresetRegistry.shared.title(id))
        var whole = try Self.add(t, [])
        let c = whole.comps[0]
        for at in [0.3, 0.7] { Timeline.blade(Set(Self.title(whole).map(\.id)), at: 2 + t.duration * at, comp: c.id, in: &whole) }
        // What is left of it lies at the very start.
        var rest = try Self.add(t, []), all = Self.title(rest).sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        if all.count > 1 { Timeline.remove([all.removeFirst().id], comp: c.id, in: &rest) }
        Timeline.move(Set(all.map(\.id)), by: -10, lanes: 0, comp: c.id, in: &rest)
        for p in [whole, rest] {
            let some = Self.title(p), step = max(1, some.count / 3)
            for (i, k) in some.enumerated() where i % step == 0 {
                for (atStart, by) in [(true, -0.5), [(true, 0.4), (false, -0.4), (false, 0.5)][i % 3]] {
                    var q = p
                    Timeline.trim(k.id, atStart: atStart, to: (atStart ? k.start : k.end) + by, comp: c.id, in: &q)
                    TitleUse.follow(from: p, to: &q, edges: true)
                    #expect(Self.isSound(q), "\(k.name), its \(atStart ? "start" : "end") by \(by)")
                }
                guard k.kind == .text else { continue }
                for text in ["", i % 2 == 0 ? "Many more words than there were before" : "A\nB\nC"] { var q = p; try Self.type(text, k, &q); #expect(Self.isSound(q), "\(k.name) says “\(text)”") }
            }
        }
    }

    /// With clips on the magnetic lane a title follows as far as their neighbours allow: there is never a gap, and what comes after moves along.
    @Test(arguments: TitlePresets.all.map(\.id)) func onTheMagneticLane(_ id: String) throws {
        let t = try #require(PresetRegistry.shared.title(id))
        var whole = try Self.add(t, [])
        let mine = Set(Self.title(whole).map(\.id)), low = try #require(Self.title(whole).map(\.lane).min()), rest = whole.newID("c")
        whole.comps[0].clips.removeAll { !mine.contains($0.id) }
        for i in whole.comps[0].clips.indices { whole.comps[0].clips[i].start -= 2; whole.comps[0].clips[i].lane -= low }
        whole.comps[0].clips.append(Clip(id: rest, kind: .solid, name: "Rest", start: 40, duration: 5))
        Timeline.pack(&whole.comps[0])
        var cut = whole
        Timeline.blade(mine, at: t.duration * 0.7, comp: "main", in: &cut)
        for p in [whole, cut] {
            let all = p.comps[0].clips.filter { $0.id != rest }, row = all.filter { $0.lane == 0 }.sorted { $0.start < $1.start }, step = max(1, all.count / 2)
            #expect(Self.isClosed(p))
            for (i, k) in ([row[0], row[row.count - 1]] + all.enumerated().filter { $0.offset % step == 0 }.map(\.element)).enumerated() {
                var q = p
                let by = i % 2 == 0 ? -0.4 : 0.5
                Timeline.trim(k.id, atStart: false, to: k.end + by, comp: "main", in: &q)
                TitleUse.follow(from: p, to: &q, edges: true)
                #expect(Self.isSound(q) && Self.isClosed(q), "\(k.name), its end by \(by)")
            }
            // As a whole it gets any length there, too.
            guard p == whole, row.count == 1, let use = TitleUse.find(all[0].id, in: p.comps[0]) else { continue }
            for by in [-0.4, 0.5] {
                var q = p
                let end = try #require(all.map(\.end).max()), next = try #require(p.comps[0].clip(rest)).start
                use.setLength(end + by, in: &q, comp: "main")
                let now = try #require(q.comps[0].clips.filter { $0.id != rest }.map(\.end).max()), then = try #require(q.comps[0].clip(rest)).start
                #expect(abs(now - end - by) < 0.04 && Self.isSound(q) && Self.isClosed(q), "all of it by \(by): \(now - end)")
                // (One that ended before the title did, and not where the design has it, keeps its end.)
                #expect(abs(then - next - by) < 0.1 || row[0].end < end - 0.1 && then == next, "all of it by \(by), what comes after by \(then - next)")
            }
        }
    }
    static func isClosed(_ p: Project) -> Bool {
        var t = 0.0
        return Timeline.lane(0, of: p.comps[0]).allSatisfy { k in defer { t = k.end }; return abs(k.start - t) < p.comps[0].frame / 2 }
    }
    static func isSound(_ p: Project) -> Bool {
        let c = p.comps[0]
        return Timeline.lanes(c).allSatisfy { l in
            let row = Timeline.lane(l, of: c)
            return (row.first?.start ?? 0) >= 0 && zip(row, row.dropFirst()).allSatisfy { $1.start > $0.end - c.frame / 2 }
        }
    }

    /// It is asked after every step of every drag, and after every letter.
    @Test func isFast() throws {
        let t = try #require(PresetRegistry.shared.title("glitchTitle"))
        var p = try Self.add(t, [])
        for i in 0..<2000 { var k = Clip(id: "x\(i)", kind: i % 3 == 0 ? .text : .image, name: "Title", lane: 10 + i % 5, start: Double(i), duration: 1); k.props["text"] = Prop(.text("Text \(i)")); p.comps[0].clips.append(k) }
        let title = try Self.clip("Title", p), clock = ContinuousClock()
        var drag = Duration.zero, letter = Duration.zero
        for i in 0..<10 {
            var before = p
            p.comps[0].clips[0].props["opacity"] = Prop(.number(Double(i)))
            drag += clock.measure { TitleUse.follow(from: before, to: &p) }
            before = p
            p.comps[0].clips[try #require(p.comps[0].index(title.id))].props["text"] = Prop(.text("Signal \(i)"))
            letter += clock.measure { TitleUse.follow(from: before, to: &p) }
        }
        #expect(drag / 10 < .milliseconds(40) && letter / 10 < .milliseconds(200))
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
