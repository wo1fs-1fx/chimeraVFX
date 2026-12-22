import Foundation
import simd
import VFXCore

// Ready-made movement is data: a `Move` lists the keyframes of a few properties as distances and factors from where the clip
// rests. Applying one lays those keyframes over what the clip does already; reading them back finds an earlier one, so
// another "In" replaces the last one instead of piling up on it.

// MARK: - Where the clip is

/// Where a clip lies at a moment, worked out like the renderer does it: to know how far away "out of the frame" is, and whether the frame stays covered.
struct Pose: Sendable {
    var position = Vec2.zero, scale = Vec2(100, 100), anchor = Vec2.zero
    var rotation = 0.0, rotationX = 0.0, rotationY = 0.0, depth = 0.0, skew = 0.0

    init() {}
    /// From its keyframes; expressions are left out.
    init(_ clip: Clip, at t: Double) {
        func v(_ id: String) -> Value {
            guard let spec = clip.spec(id), let p = clip.props[id] else { return clip.spec(id)?.def ?? .number(0) }
            return p.keyed(at: t, path: p.followsPath(spec))
        }
        position = v("position").point; anchor = v("anchor").point
        if clip.spec("scale") != nil { scale = v("scale").point }
        rotation = v("rotation").number; rotationX = v("rotationX").number; rotationY = v("rotationY").number
        depth = v("depth").number; skew = v("skew").number
    }

    /// Turn, slant and size, without the place.
    var shape: simd_double3x3 {
        func a(_ d: Double) -> (Double, Double) { (cos(d * .pi / 180), sin(d * .pi / 180)) }
        let (cx, sx) = a(rotationX), (cy, sy) = a(rotationY), (cz, sz) = a(rotation)
        let rx = simd_double3x3(SIMD3(1, 0, 0), SIMD3(0, cx, sx), SIMD3(0, -sx, cx))
        let ry = simd_double3x3(SIMD3(cy, 0, -sy), SIMD3(0, 1, 0), SIMD3(sy, 0, cy))
        let rz = simd_double3x3(SIMD3(cz, sz, 0), SIMD3(-sz, cz, 0), SIMD3(0, 0, 1))
        let slant = simd_double3x3(SIMD3(1, 0, 0), SIMD3(-tan(skew * .pi / 180), 1, 0), SIMD3(0, 0, 1))
        return rz * ry * rx * slant * simd_double3x3(diagonal: SIMD3(scale.x / 100, scale.y / 100, 1))
    }

    /// The corners of a picture of this size, in depth, before the camera looks at them.
    func corners(_ size: Vec2) -> [SIMD3<Double>] {
        let m = shape, place = SIMD3<Double>(position.x, position.y, depth), h = size * 0.5
        let spots: [Vec2] = [Vec2(-h.x, -h.y), Vec2(h.x, -h.y), Vec2(h.x, h.y), Vec2(-h.x, h.y)]
        return spots.map { p in
            let local = SIMD3<Double>(p.x - anchor.x, p.y - anchor.y, 0)
            return m * local + place
        }
    }

    /// True when a picture of this size, `k` times larger, hides the whole frame.
    func covers(_ comp: Comp, _ size: Vec2, larger k: Double = 1) -> Bool {
        var p = self
        p.scale = scale * k
        let m = p.shape, far = Pose.camera(comp)
        // Picture → frame, with the camera: the third row is what the depth divides by.
        let place = SIMD3(position.x, position.y, depth) - m * SIMD3(anchor.x, anchor.y, 0)
        let flat = simd_double3x3(SIMD3(m[0].x, m[0].y, -m[0].z / far), SIMD3(m[1].x, m[1].y, -m[1].z / far), SIMD3(place.x, place.y, 1 - place.z / far))
        guard abs(flat.determinant) > 1e-12 else { return false }
        let back = flat.inverse, h = comp.size * 0.5
        return [Vec2(-h.x, -h.y), Vec2(h.x, -h.y), Vec2(h.x, h.y), Vec2(-h.x, h.y)].allSatisfy { c in
            let q = back * SIMD3<Double>(c.x, c.y, 1)
            guard q.z > 1e-9 else { return false }
            return abs(q.x / q.z) <= size.x / 2 + 0.05 && abs(q.y / q.z) <= size.y / 2 + 0.05
        }
    }

    /// How far the renderer's camera is from the frame, in composition pixels.
    static func camera(_ c: Comp) -> Double { Double(max(c.width, c.height)) * 1.3889 }

    /// How much larger a picture has to be so the frame stays covered in all these poses; 1 when it is anyway.
    static func cover(_ poses: [Pose], _ size: Vec2, _ comp: Comp) -> Double {
        guard size.x > 1, size.y > 1 else { return 1 }
        func all(_ k: Double) -> Bool { poses.allSatisfy { $0.covers(comp, size, larger: k) } }
        if all(1) { return 1 }
        var lo = 1.0, hi = 2.0
        while !all(hi) { lo = hi; hi *= 2; if hi > 64 { return 1 } }
        for _ in 0..<24 { let m = (lo + hi) / 2; if all(m) { hi = m } else { lo = m } }
        return hi
    }
}

/// What a movement knows about the clip it is for.
struct Stage: Sendable {
    let comp: Comp
    /// The clip's picture at 100 %, in composition pixels.
    let size: Vec2
    /// Seconds it takes.
    let duration: Double
    let amount: Double
    let clip: Clip
    /// Where the clip is when it doesn't move.
    let pose: Pose

    init(_ clip: Clip, _ ctx: MotionPreset.Context, duration: Double, restsAt t: Double) {
        self.clip = clip; comp = ctx.comp; self.duration = duration; pose = Pose(clip, at: t)
        size = Vec2(max(1, ctx.size.x), max(1, ctx.size.y))
        amount = ctx.amount.isFinite ? ctx.amount.clamped(0, 10) : 1
    }

    /// One pixel of a 1080-line frame.
    var u: Double { comp.unit }
    var frame: Double { comp.frame }
    /// Different for every clip, always the same for one.
    var seed: Int { clip.id.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } }

    /// How far to move so that nothing of the clip is in the frame: (-1, 0) is out to the left.
    func away(_ x: Double, _ y: Double) -> Vec2 {
        let far = Pose.camera(comp), half = comp.size * 0.5, gap = 40 * u
        // A parent turns and scales the way; its depth is left out.
        var up = matrix_identity_double3x3, shift = SIMD3<Double>(repeating: 0), id = clip.parent, seen: Set<ID> = [clip.id]
        while let p = comp.clip(id), !seen.contains(p.id) {
            let q = Pose(p, at: clip.start - p.start), m = q.shape
            shift = m * (shift - SIMD3(q.anchor.x, q.anchor.y, 0)) + SIMD3(q.position.x, q.position.y, 0)
            up = m * up
            seen.insert(p.id); id = p.parent
        }
        var best = 0.0
        for c in pose.corners(size) {
            let w = up * c + shift, k = max(0.05, 1 - (clip.parent == nil ? w.z : 0) / far)
            let d = x != 0 ? (half.x + gap) * k - w.x * x : (half.y + gap) * k - w.y * y
            best = max(best, d)
        }
        let flat = simd_double2x2(SIMD2(up[0].x, up[0].y), SIMD2(up[1].x, up[1].y))
        guard abs(flat.determinant) > 1e-9 else { return Vec2(x * best, y * best) }
        let v = flat.inverse * SIMD2(x * best, y * best)
        return Vec2(v.x, v.y)
    }
}

// MARK: - A movement

extension Stage {
    /// How far the middle goes down when the clip gets this share shorter and its lower edge stays where it is.
    func down(_ share: Double) -> Vec2 {
        let edge = (pose.scale.y < 0 ? -0.5 : 0.5) * size.y - pose.anchor.y, v = pose.shape * SIMD3(0, edge * share, 0)
        return Vec2(v.x, v.y)
    }

    /// Stretches the clip and leaves its lower edge on the ground. `lift` takes the edge off the ground, in pixels.
    func planted(_ k: [Track.Two], lift: [Double]? = nil) -> [Track] {
        let way: [Track.Two] = k.indices.map { i in
            let d = down(1 - k[i].2)
            return (k[i].0, d.x, d.y - (lift?[i] ?? 0), k[i].3)
        }
        return [.stretch(k), .move(way)]
    }

    /// Turns the clip around one of its edges instead of its middle, (-1, 0) being the left one: while it moves, the anchor lies there,
    /// and the position makes up for it. A clip with an anchor of its own turns around that.
    func hinged(_ x: Double, _ y: Double, arriving: Bool) -> [Track] {
        guard pose.anchor == .zero else { return [] }
        let to = Vec2(x * size.x / 2, y * size.y / 2), v = pose.shape * SIMD3(to.x, to.y, 0), first = min(0.5, frame / duration)
        // At rest nobody sees the change: on the way in it happens at the very end, on the way out one frame after the start.
        func step(_ id: String, _ v: Value, _ zero: Value) -> Track {
            let k: [(Double, Value, Curve)] = arriving ? [(0, v, .step), (1, zero, .end)] : [(0, zero, .step), (first, v, .step), (1, v, .end)]
            return Track(target: .clip(id), times: false, fixed: true, keys: Prop(k.map { ($0.0, $0.1, $0.2) }, path: id == "position"))
        }
        let list = [step("anchor", .point(to), .point(.zero)), step("position", .point(Vec2(v.x, v.y)), .point(.zero))]
        return abs(v.z) > 1e-6 ? list + [step("depth", .number(v.z), 0)] : list
    }

    /// For shapes that are only filled: an outline in the same color, to draw, and a filling that comes last or leaves first.
    func outlined(arriving: Bool) -> [Track] {
        func color(_ id: String) -> RGBA { clip.prop(id).value.color }
        let fill = color("fill"), line = color("stroke")
        guard clip.prop("strokeWidth").value.number == 0, fill.a > 0, !["line", "arrow"].contains(clip.prop("shape").value.text) else { return [] }
        func track(_ id: String, _ k: [(Double, Value, Curve)], times: Bool) -> Track { Track(target: .clip(id), times: times, fixed: true, keys: Prop(k.map { ($0.0, $0.1, $0.2) }, path: false)) }
        let wide = Value.number(6 * u), none = Value.color(RGBA(0, 0, 0, 0)), clear = Value.color(RGBA(1, 1, 1, 0)), full = Value.color(RGBA(1, 1, 1, 1))
        let same = Value.color(RGBA(fill.r - line.r, fill.g - line.g, fill.b - line.b, 1 - line.a))
        var out = [track("strokeWidth", arriving ? [(0, wide, .even), (0.72, wide, .fade), (1, 0, .end)] : [(0, 0, .fade), (0.28, wide, .even), (1, wide, .end)], times: false),
                   track("stroke", arriving ? [(0, same, .step), (1, none, .end)] : [(0, none, .step), (0.04, same, .step), (1, same, .end)], times: false)]
        for id in ["fill", "fill2"] where color(id).a > 0 {
            out.append(track(id, arriving ? [(0, clear, .even), (0.6, clear, .fade), (1, full, .end)] : [(0, full, .fade), (0.4, clear, .even), (1, clear, .end)], times: true))
        }
        return out
    }
}

/// One property's part in a movement: distances (places, angles) or factors (scale, opacity) from where the clip rests.
struct Track: Sendable {
    enum Target: Hashable, Sendable {
        case clip(String)
        /// A setting of an effect the movement brings along; at rest it is 0.
        case effect(String, String)
    }

    let target: Target
    let times: Bool
    /// The amount doesn't change it: opacity, ways out of the frame.
    var fixed: Bool
    /// In a definition the times run from 0 to 1; once it has its place, they are seconds in the clip.
    var keys: Prop
    /// Other settings of the effect.
    var with: [String: Value] = [:]

    typealias One = (Double, Double, Curve)
    typealias Two = (Double, Double, Double, Curve)

    private static func one(_ id: String, _ k: [One], times: Bool = false, fixed: Bool = false) -> Track {
        Track(target: .clip(id), times: times, fixed: fixed, keys: Prop(k.map { ($0.0, .number($0.1), $0.2) }, path: false))
    }
    private static func two(_ id: String, _ k: [Two], times: Bool, fixed: Bool, path: Bool) -> Track {
        Track(target: .clip(id), times: times, fixed: fixed, keys: Prop(k.map { ($0.0, .point(Vec2($0.1, $0.2)), $0.3) }, path: path))
    }

    /// Pixels right and down.
    static func move(_ k: [Two], fixed: Bool = false) -> Track { two("position", k, times: false, fixed: fixed, path: true) }
    static func scale(_ k: [One]) -> Track { two("scale", k.map { ($0.0, $0.1, $0.1, $0.2) }, times: true, fixed: false, path: false) }
    /// Width and height apart.
    static func stretch(_ k: [Two]) -> Track { two("scale", k, times: true, fixed: false, path: false) }
    static func opacity(_ k: [One]) -> Track { one("opacity", k, times: true, fixed: true) }
    static func turn(_ k: [One], fixed: Bool = false) -> Track { one("rotation", k, fixed: fixed) }
    static func tilt(_ k: [One], fixed: Bool = false) -> Track { one("rotationX", k, fixed: fixed) }
    static func swing(_ k: [One], fixed: Bool = false) -> Track { one("rotationY", k, fixed: fixed) }
    static func depth(_ k: [One], fixed: Bool = false) -> Track { one("depth", k, fixed: fixed) }
    static func skew(_ k: [One]) -> Track { one("skew", k) }
    /// Percent of a property that rests at 100 (reveal, trim) or at 0 (conceal).
    static func share(_ id: String, _ k: [One], ofRest: Bool = true) -> Track { one(id, k, times: ofRest, fixed: true) }
    static func effect(_ type: String, _ param: String, with: [String: Value] = [:], _ k: [One]) -> Track {
        Track(target: .effect(type, param), times: false, fixed: false, keys: Prop(k.map { ($0.0, .number($0.1), $0.2) }, path: false), with: with)
    }

    /// Fades in over the first part of a movement, or out over the last.
    static func appear(by t: Double) -> Track { opacity([(0, 0, .fade), (t, 1, .end)]) }
    static func vanish(from t: Double) -> Track { opacity([(t, 1, .fade), (1, 0, .end)]) }

    /// Twice the amount is twice as far, or twice as much larger or smaller (but never less than nothing).
    func scaled(_ amount: Double) -> Track {
        guard !fixed, amount != 1 else { return self }
        var t = self
        for i in t.keys.keys.indices {
            let c = keys.keys[i].v.components ?? []
            t.keys.keys[i].v = keys.keys[i].v.with(components: c.map { times ? max($0 >= 0 ? 0 : -.infinity, 1 + ($0 - 1) * amount) : $0 * amount })
        }
        // The curves follow what is left of the way.
        for i in t.keys.keys.indices.dropLast() where keys.keys[i].out == .bezier {
            let path = target == .clip("position"), old = keys.travel(i, path: path), new = t.keys.travel(i, path: path)
            func e(_ list: [Ease]) -> [Ease] { list.enumerated().map { Ease(speed: abs(old[$0]) > 1e-12 ? $1.speed * new[$0] / old[$0] : 0, influence: $1.influence) } }
            t.keys.keys[i].outEase = e(keys.keys[i].outEase)
            t.keys.keys[i + 1].intoEase = e(keys.keys[i + 1].intoEase)
        }
        return t
    }

    /// From keyframe to keyframe: how far this goes, and how far `other` does.
    func steps(_ other: Prop) -> [(want: Double, has: Double)] {
        var out: [(want: Double, has: Double)] = []
        for i in keys.keys.indices.dropLast() where i + 1 < other.keys.count {
            guard let a = keys.keys[i].v.components, let b = keys.keys[i + 1].v.components, let x = other.keys[i].v.components, let y = other.keys[i + 1].v.components, a.count == x.count else { continue }
            for d in a.indices { out.append((b[d] - a[d], y[d] - x[d])) }
        }
        return out
    }

    /// Puts it at its place in the clip. Keyframes go to whole frames as long as each has one of its own.
    func placed(at start: Double, length: Double, _ rate: FrameRate) -> Track {
        var t = self
        let exact = keys.keys.map { start + $0.t * length }
        var whole = keys.keys.map { $0.t <= 0 ? start : ($0.t >= 1 ? start + length : start + rate.time(ofFrame: rate.nearestFrame($0.t * length))) }
        if zip(whole, whole.dropFirst()).contains(where: { $1 <= $0 + 1e-6 }) { whole = exact }
        t.keys.retime(whole)
        return t
    }
}

/// The definition of a movement.
struct Move: Sendable {
    typealias Group = MotionPreset.Group
    static let pictures: Set<ClipKind> = [.video, .image, .text, .shape, .solid, .comp]
    /// Kinds that only have a place, a size and a turn go along with these.
    static let anything = pictures.union([.null])

    enum Cover: Sendable {
        case no
        /// A clip that fills the frame goes on filling it.
        case keep
        /// Pictures with bars at the sides are made to fill it too.
        case fill
    }

    let id: String, name: String, group: Group, about: String, tags: [String], kinds: Set<ClipKind>
    /// Seconds it takes unless told otherwise.
    let duration: Double
    /// Fast enough to need motion blur.
    var blur = false
    var cover = Cover.no
    /// The first track covers the whole time; the others may be shorter.
    var tracks: @Sendable (Stage) -> [Track] = { _ in [] }
    /// Settings of the text animator that go with it.
    var letters: (@Sendable (Stage) -> [String: Value])?
    /// How long it takes by itself, when that depends on the clip: a long text takes longer to type.
    var pace: (@Sendable (Clip) -> Double)?
    /// Expressions, by property. Each ends with a line that changes `value`.
    var code: (@Sendable (Stage) -> [(String, String)])?
    /// The farthest places an expression takes the clip, to keep the frame covered.
    var reach: (@Sendable (Stage) -> [Pose])?

    init(_ id: String, _ name: String, _ group: Group, _ duration: Double, _ about: String, tags: [String] = [], kinds: Set<ClipKind> = Move.pictures) {
        self.id = id; self.name = name; self.group = group; self.duration = duration; self.about = about; self.tags = tags; self.kinds = kinds
    }

    /// Fills in the rest of a definition.
    func set(_ change: (inout Move) -> Void) -> Move { var m = self; change(&m); return m }
    func keys(_ t: @escaping @Sendable (Stage) -> [Track]) -> Move { set { $0.tracks = t } }

    var preset: MotionPreset {
        MotionPreset(id, name, group, about: about, tags: tags, kinds: kinds, duration: duration) { clip, ctx in Motion.apply(self, to: &clip, ctx) }
    }
}

/// A movement with its place in a clip.
struct Layer: Sendable {
    let move: Move
    var start: Double
    var length: Double
    /// How strong it was made, and how far its values are from what that gives (0: nobody changed them).
    var amount = 1.0, off = 0.0
    /// Which of the movement's tracks the clip has.
    var parts: [Int] = []
    /// Its keyframes, once it was taken off a clip.
    var tracks: [Track] = []
    var end: Double { start + length }

    /// Finds out how strong it was made and how true its values still are, from the steps between keyframes.
    mutating func measure(_ steps: [(want: Double, has: Double)]) {
        var square = 0.0, both = 0.0, way = 1e-9, gap = 0.0
        for s in steps { square += s.want * s.want; both += s.want * s.has; way += abs(s.want) }
        amount = square > 0 ? both / square : 1
        for s in steps { gap += abs(s.want * amount - s.has) }
        off = gap / way
    }

    /// Movements of a group whose keyframes on the clip still are as a preset made them. Values may have been changed since;
    /// times and curves may not.
    static func find(_ group: Move.Group, in clip: Clip, _ ctx: MotionPreset.Context) -> [Layer] {
        var found: [(layer: Layer, score: Int)] = []
        for m in Motion.moves where m.group == group && m.kinds.contains(clip.kind) && m.code == nil {
            guard let lead = m.tracks(Stage(clip, ctx, duration: m.duration, restsAt: 0)).first, let p = Motion.prop(lead.target, clip), p.keys.count > 1 else { continue }
            let last = p.keys.count - 1
            let spans: [(Int, Int)]
            switch group {
            case .enter: spans = (1...min(last, 12)).map { (0, $0) }
            case .leave: spans = (max(0, last - 12)..<last).map { ($0, last) }
            case .camera: spans = [(0, last)]
            default: spans = (0..<last).flatMap { a in (a + 1...min(last, a + 110)).map { (a, $0) } }
            }
            for (a, b) in spans { if let f = m.fits(clip, ctx, from: a, count: b - a + 1) { found.append(f) } }
        }
        // One movement can look like a part of another: the one that explains most is the right one, then the one with the values it would make.
        var out: [Layer] = []
        for f in found.sorted(by: { ($0.score, -$0.layer.off) > ($1.score, -$1.layer.off) }) where !out.contains(where: { f.layer.start < $0.end - 1e-6 && f.layer.end > $0.start + 1e-6 }) { out.append(f.layer) }
        return out.sorted { $0.start < $1.start }
    }
}

private extension Move {
    /// This movement where the keyframes of its main track lie, if it can have made them, and how many keyframes it explains.
    func fits(_ clip: Clip, _ ctx: MotionPreset.Context, from first: Int, count: Int) -> (layer: Layer, score: Int)? {
        guard let main = tracks(Stage(clip, ctx, duration: duration, restsAt: 0)).first, let p = Motion.prop(main.target, clip) else { return nil }
        var out = Layer(move: self, start: p.keys[first].t, length: p.keys[first + count - 1].t - p.keys[first].t)
        guard out.length > 1e-6 else { return nil }
        let stage = Stage(clip, ctx, duration: out.length, restsAt: group == .enter ? out.end : out.start), slack = ctx.comp.frame * 0.52
        var score = 0, found: [(want: Double, has: Double)] = []
        for (n, t) in tracks(stage).enumerated() {
            let want = t.keys.keys, begin = out.start + (want.first?.t ?? 0) * out.length
            guard let p = Motion.prop(t.target, clip), let i = n == 0 ? first : p.keys.firstIndex(where: { abs($0.t - begin) <= slack }), i + want.count <= p.keys.count, n > 0 || want.count == count,
                  let steps = same(Array(p.keys[i..<(i + want.count)]), t, out, slack) else {
                // The main one has to be there; others may have been taken away or changed.
                if n == 0 { return nil }
                continue
            }
            score += want.count
            out.parts.append(n)
            if !t.fixed { found += steps }
        }
        out.measure(found)
        if let s = letters?(stage) {
            // These all sweep over the text the same way; what tells them apart is what the letters do.
            let t = group == .enter ? -1e6 : 1e6
            out.off += Double(s.filter { clip.prop($0.key).keyed(at: t, path: false) != $0.value }.count)
        }
        return (out, score)
    }

    /// The steps a track wants and the ones these keyframes make, or nil when they were not made by it: other times, other curves, the other way around.
    func same(_ have: [Keyframe], _ t: Track, _ at: Layer, _ slack: Double) -> [(want: Double, has: Double)]? {
        let want = t.keys.keys
        if zip(have, want).contains(where: { abs($0.t - at.start - $1.t * at.length) > slack }) { return nil }
        guard let rest = (group == .enter ? have.last : have.first)?.v.components else { return [] }
        var steps: [(want: Double, has: Double)] = [], most = 0.0, main = 0.0
        for j in want.indices.dropLast() {
            guard let a = want[j].v.components, let b = want[j + 1].v.components, let x = have[j].v.components, let y = have[j + 1].v.components, a.count == x.count else { return nil }
            // While nothing moves, the curve is that of what lies below.
            if a != b, !Move.alike(have[j], have[j + 1], want[j], want[j + 1]) { return nil }
            for d in a.indices {
                // Factors are measured against the size it rests at.
                let step = b[d] - a[d], should = step * (t.times ? rest[d] : 1), does = y[d] - x[d]
                if abs(step) > most { most = abs(step); main = should * does }
                steps.append((should, does))
            }
        }
        return main > 0 ? steps : nil
    }

    static func alike(_ a: Keyframe, _ b: Keyframe, _ x: Keyframe, _ y: Keyframe) -> Bool {
        if x.out == .hold { return a.out == .hold }
        func near(_ p: [Ease], _ q: [Ease]) -> Bool { !p.isEmpty && zip(p, q).allSatisfy { abs($0.influence - $1.influence) < 0.2 } }
        return a.curve == nil && a.out == .bezier && b.into == .bezier && near(a.outEase, x.outEase) && near(b.intoEase, y.intoEase)
    }
}
