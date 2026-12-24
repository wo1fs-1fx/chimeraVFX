import EditCore
import Foundation
import simd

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

    /// How much larger, around its anchor, a picture of this size has to be to hide the whole frame; 1 or less when it does already.
    func growth(_ comp: Comp, _ size: Vec2) -> Double {
        let m = shape, far = Pose.camera(comp)
        // Picture → frame, with the camera: the third row is what the depth divides by.
        let place = SIMD3(position.x, position.y, depth) - m * SIMD3(anchor.x, anchor.y, 0)
        let flat = simd_double3x3(SIMD3(m[0].x, m[0].y, -m[0].z / far), SIMD3(m[1].x, m[1].y, -m[1].z / far), SIMD3(place.x, place.y, 1 - place.z / far))
        guard abs(flat.determinant) > 1e-12 else { return .infinity }
        let back = flat.inverse, h = comp.size * 0.5
        // How far a corner of the frame lies from the anchor, in the picture's own measure, against how far the picture reaches there.
        func share(_ q: Double, _ a: Double, _ half: Double) -> Double {
            let way = abs(q - a), room = q > a ? half - a : half + a
            return way < 1e-9 ? 0 : (room > 1e-9 ? way / room : .infinity)
        }
        var most = 0.0
        for c in [Vec2(-h.x, -h.y), Vec2(h.x, -h.y), Vec2(h.x, h.y), Vec2(-h.x, h.y)] {
            let q = back * SIMD3<Double>(c.x, c.y, 1)
            guard q.z > 1e-9 else { return .infinity }
            most = max(most, share(q.x / q.z, anchor.x, size.x / 2), share(q.y / q.z, anchor.y, size.y / 2))
        }
        return most
    }

    /// True when a picture of this size hides the whole frame, give or take a twentieth of a pixel.
    func covers(_ comp: Comp, _ size: Vec2) -> Bool { growth(comp, size) <= 1 + 0.1 / max(1, min(size.x, size.y)) }

    /// How far the renderer's camera is from the frame, in composition pixels.
    static func camera(_ c: Comp) -> Double { Double(max(c.width, c.height)) * 1.3889 }

    /// How much larger a picture has to be so the frame stays covered in all these poses; 1 when it is anyway, or can't be.
    static func cover(_ poses: [Pose], _ size: Vec2, _ comp: Comp) -> Double {
        if poses.allSatisfy({ $0.covers(comp, size) }) { return 1 }
        let k = poses.map { $0.growth(comp, size) }.max() ?? 1
        return k < 64 ? k : 1
    }

    /// Where it is when these tracks move it, 0…1.
    func moved(_ list: [Track], at t: Double) -> Pose {
        var p = self
        for k in list {
            guard case .clip(let id) = k.target else { continue }
            let v = k.keys.keyed(at: t, path: k.target == .clip("position"))
            switch id {
            case "position": p.position = p.position + v.point
            case "scale": p.scale = Vec2(p.scale.x * v.point.x, p.scale.y * v.point.y)
            case "rotation": p.rotation += v.number
            case "rotationX": p.rotationX += v.number
            case "rotationY": p.rotationY += v.number
            case "depth": p.depth += v.number
            case "skew": p.skew += v.number
            default: break
            }
        }
        return p
    }
}

/// What a movement knows about the clip it is for.
struct Stage: Sendable {
    let comp: Comp
    /// The clip's picture at 100 %, in composition pixels.
    let size: Vec2
    /// Seconds it takes.
    var duration: Double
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
    /// It hides the whole frame while it rests, as footage does.
    var fills: Bool { clip.parent == nil && pose.covers(comp, size) }

    /// How far it goes past the place where it stops. A picture as large as the frame is heavy, and shows what is behind it when it swings.
    var spring: Double { fills ? 0.4 : 1 }

    /// Takes care that no edge comes into the frame when such a picture shakes or turns: its change of size becomes just strong enough.
    /// What arrives has to cover the frame from the moment it got there, what leaves until it sets off.
    func filling(_ list: [Track], _ group: Move.Group) -> [Track] {
        guard fills, let i = list.lastIndex(where: { $0.target == .clip("scale") }) else { return list }
        var out = list
        let times = out[i].keys.keys.map(\.t)
        guard times.count > 2 else { return list }
        let from = times[group == .enter ? 1 : 0], to = times[times.count - (group == .leave ? 2 : 1)]
        // Every keyframe, and moments on the way from one to the next: close together, as a quick turn is through its worst place in no time.
        let stops = Set(list.flatMap { $0.keys.keys.map(\.t) }).sorted(), fine = min(60, max(6, 360 / max(1, stops.count - 1)))
        var moments: [Double] = []
        for (a, b) in zip(stops, stops.dropFirst()) where a > from - 1e-6 && b < to + 1e-6 { for n in 0..<fine { moments.append(a + (b - a) * Double(n) / Double(fine)) } }
        for _ in 0..<12 {
            var need = times.map { _ in 1.0 }
            for t in moments {
                let g = pose.moved(out, at: t).growth(comp, size), next: Int = times.firstIndex { $0 > t } ?? times.count - 1, k = max(0, next - 1)
                guard g.isFinite else { return list }
                need[k] = max(need[k], g); need[k + 1] = max(need[k + 1], g)
            }
            if need.allSatisfy({ $0 < 1.0002 }) { break }
            for k in times.indices.dropFirst().dropLast() {
                let v = out[i].keys.keys[k].v.point
                out[i].keys.keys[k].v = .point(Vec2((v.x * need[k] * 1000).rounded(.up) / 1000, (v.y * need[k] * 1000).rounded(.up) / 1000))
            }
            for k in times.indices.dropLast() { out[i].keys.shape(k, out[i].curves[k], path: false) }
        }
        // There may be enough room without.
        if out[i].keys.keys.allSatisfy({ $0.v.point == Vec2(1, 1) }) { out.remove(at: i) }
        return out
    }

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

    /// For filled shapes: the filling comes last or leaves first. One without an outline gets one in the same color, to draw.
    func outlined(arriving: Bool) -> [Track] {
        func color(_ id: String) -> RGBA { clip.prop(id).value.color }
        let fill = color("fill"), line = color("stroke"), shape = clip.prop("shape").value.text
        // (Those have no inside.)
        guard fill.a > 0, !["line", "arrow", "arc"].contains(shape), shape != "path" || clip.prop("path").value.outline.closed else { return [] }
        func track(_ id: String, _ k: [(Double, Value, Curve)], times: Bool) -> Track { Track(target: .clip(id), times: times, fixed: true, keys: Prop(k.map { ($0.0, $0.1, $0.2) }, path: false)) }
        let wide = Value.number(6 * u), none = Value.color(RGBA(0, 0, 0, 0)), clear = Value.color(RGBA(1, 1, 1, 0)), full = Value.color(RGBA(1, 1, 1, 1))
        let same = Value.color(RGBA(fill.r - line.r, fill.g - line.g, fill.b - line.b, 1 - line.a))
        var out: [Track] = []
        if clip.prop("strokeWidth").value.number == 0 {
            out = [track("strokeWidth", arriving ? [(0, wide, .even), (0.72, wide, .fade), (1, 0, .end)] : [(0, 0, .fade), (0.28, wide, .even), (1, wide, .end)], times: false),
                   track("stroke", arriving ? [(0, same, .step), (1, none, .end)] : [(0, none, .step), (0.04, same, .step), (1, same, .end)], times: false)]
        }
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
    /// What `keys` was shaped with.
    var curves: [Curve] = []
    /// A size that depends on what the frame needs to stay full: only width against height tells whether somebody changed it.
    var loose = false

    typealias One = (Double, Double, Curve)
    typealias Two = (Double, Double, Double, Curve)

    private static func one(_ id: String, _ k: [One], times: Bool = false, fixed: Bool = false) -> Track {
        Track(target: .clip(id), times: times, fixed: fixed, keys: Prop(k.map { ($0.0, .number($0.1), $0.2) }, path: false))
    }
    private static func two(_ id: String, _ k: [Two], times: Bool, fixed: Bool, path: Bool) -> Track {
        Track(target: .clip(id), times: times, fixed: fixed, keys: Prop(k.map { ($0.0, .point(Vec2($0.1, $0.2)), $0.3) }, path: path), curves: k.map(\.3))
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
        // Turned further than edge-on, a picture would show its back.
        let most = [.clip("rotationX"), .clip("rotationY")].contains(target) ? 98.0 : .infinity
        for i in t.keys.keys.indices {
            let c = keys.keys[i].v.components ?? []
            t.keys.keys[i].v = keys.keys[i].v.with(components: c.map { times ? max($0 >= 0 ? 0 : -.infinity, 1 + ($0 - 1) * amount) : ($0 * amount).clamped(-most, most) })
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

    /// From keyframe to keyframe: how far this goes, and how far `other` does, counted from the size it `rests` at.
    func steps(_ other: [Keyframe], rests: [Double]? = nil) -> [(want: Double, has: Double)] {
        func list(_ v: Value) -> [Double] {
            guard let c = v.components else { return [] }
            return loose && c.count == 2 && c[1] != 0 ? [c[0] / c[1]] : c
        }
        var out: [(want: Double, has: Double)] = []
        for i in keys.keys.indices.dropLast() where i + 1 < other.count {
            let a = list(keys.keys[i].v), b = list(keys.keys[i + 1].v), x = list(other[i].v), y = list(other[i + 1].v)
            guard a.count == b.count, a.count == x.count, x.count == y.count else { continue }
            for d in a.indices { out.append(((b[d] - a[d]) * (loose ? 1 : rests?[d] ?? 1), y[d] - x[d])) }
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
    /// Fast enough to need motion blur: a corner of a full frame goes more than some 50 pixels from one picture to the next. Without it the
    /// first pictures are a row of stills.
    var blur = false
    var cover = Cover.no
    /// The first track covers the whole time; the others may be shorter.
    var tracks: @Sendable (Stage) -> [Track] = { _ in [] }
    /// When a picture that fills the frame has to be larger so no edge shows, for movements that have no change of size themselves.
    var hide: [(Double, Curve)] = []
    /// Its own change of size becomes stronger for that.
    var grows = false
    /// Where its keyframes lie in it, or how many there are, depends on how long it takes.
    var varies = false
    /// Settings of the text animator that go with it.
    var letters: (@Sendable (Stage) -> [String: Value])?
    /// How long it takes by itself, when that depends on the clip: a long text takes longer to type.
    var pace: (@Sendable (Clip) -> Double)?
    /// Expressions, by property. Each ends with a line that changes `value`.
    var code: (@Sendable (Stage) -> [(String, String)])?
    /// The farthest places an expression takes the clip, to keep the frame covered.
    var reach: (@Sendable (Stage) -> [Pose])?
    /// What it stands still without.
    var needs: Set<EffectNeed> = []

    init(_ id: String, _ name: String, _ group: Group, _ duration: Double, _ about: String, tags: [String] = [], kinds: Set<ClipKind> = Move.pictures) {
        self.id = id; self.name = name; self.group = group; self.duration = duration; self.about = about; self.tags = tags; self.kinds = kinds
    }

    /// Fills in the rest of a definition.
    func set(_ change: (inout Move) -> Void) -> Move { var m = self; change(&m); return m }
    func keys(_ t: @escaping @Sendable (Stage) -> [Track]) -> Move { set { $0.tracks = t } }
    /// The tracks, with the change of size that keeps a full frame full; when `looking` for them on a clip, also where it isn't needed now.
    func all(_ s: Stage, looking: Bool = false) -> [Track] {
        var out = tracks(s)
        if grows, let i = out.firstIndex(where: { $0.target == .clip("scale") }) { out[i].loose = true }
        guard !hide.isEmpty, looking || s.fills else { return out }
        var t = Track.scale(hide.indices.map { (hide[$0].0, looking && $0 > 0 && $0 < hide.count - 1 ? 1.1 : 1, hide[$0].1) })
        t.loose = true
        return out + [t]
    }

    var preset: MotionPreset {
        MotionPreset(id, name, group, about: about, tags: tags, kinds: kinds, duration: duration, timed: group != .camera || code != nil, needs: needs) { clip, ctx in Motion.apply(self, to: &clip, ctx) }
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
        guard clip.props.values.contains(where: { $0.keys.count > 1 }) || clip.effects.contains(where: { $0.params.values.contains { $0.keys.count > 1 } }) else { return [] }
        var found: [(layer: Layer, score: Int)] = [], stage = Stage(clip, ctx, duration: 1, restsAt: 0)
        for m in Motion.moves where m.group == group && m.kinds.contains(clip.kind) && m.code == nil {
            stage.duration = m.duration
            guard let lead = m.tracks(stage).first, let p = Motion.prop(lead.target, clip), p.keys.count > 1 else { continue }
            let want = lead.keys.keys.map(\.t), last = p.keys.count - 1, n = want.count - 1, slack = ctx.comp.frame * 0.52
            let spans: [(Int, Int)]
            switch group {
            case .enter: spans = [(0, n)]
            case .leave: spans = [(last - n, last)]
            case .camera: spans = [(0, last)]
            default: spans = (0..<last).flatMap { a in m.varies ? (a + 1...min(last, a + 110)).map { (a, $0) } : [(a, a + n)] }
            }
            for (a, b) in spans where a >= 0 && b <= last {
                // Most are ruled out by their times.
                let t = p.keys[a].t, long = p.keys[b].t - t
                if !m.varies, zip(a...b, want).contains(where: { abs(p.keys[$0].t - t - $1 * long) > slack }) { continue }
                if let f = m.fits(clip, ctx, p, from: a, count: b - a + 1) { found.append(f) }
            }
        }
        // One movement can look like a part of another: the one that explains most is the right one, then the one with the values it would make.
        var out: [Layer] = []
        for f in found.sorted(by: { ($0.score, -$0.layer.off) > ($1.score, -$1.layer.off) }) where !out.contains(where: { f.layer.start < $0.end - 1e-6 && f.layer.end > $0.start + 1e-6 }) { out.append(f.layer) }
        return out.sorted { $0.start < $1.start }
    }
}

private extension Move {
    /// This movement where the keyframes `p` of its main track lie, if it can have made them, and how many keyframes it explains.
    func fits(_ clip: Clip, _ ctx: MotionPreset.Context, _ p: Prop, from first: Int, count: Int) -> (layer: Layer, score: Int)? {
        var out = Layer(move: self, start: p.keys[first].t, length: p.keys[first + count - 1].t - p.keys[first].t)
        guard out.length > 1e-6 else { return nil }
        let stage = Stage(clip, ctx, duration: out.length, restsAt: group == .enter ? out.end : out.start), slack = ctx.comp.frame * 0.52
        // The main one has to be there. It is looked at by itself first: most don't get further.
        guard let lead = all(stage).first, lead.keys.keys.count == count, same(Array(p.keys[first..<(first + count)]), lead, out, slack) != nil else { return nil }
        var score = 0, missing = 0.0, found: [(want: Double, has: Double)] = []
        for (n, t) in all(stage, looking: true).enumerated() {
            let want = t.keys.keys, begin = out.start + (want.first?.t ?? 0) * out.length
            // Others may have been taken away or changed.
            guard let p = Motion.prop(t.target, clip), let i = n == 0 ? first : p.keys.firstIndex(where: { abs($0.t - begin) <= slack }), i + want.count <= p.keys.count,
                  let steps = same(Array(p.keys[i..<(i + want.count)]), t, out, slack) else { missing += 1; continue }
            score += want.count
            out.parts.append(n)
            if !t.fixed { found += steps }
        }
        out.measure(found)
        // Between two that fit equally well, the one that is complete.
        out.off += missing * 1e-4
        if let s = letters?(stage) {
            // These all sweep over the text the same way; what tells them apart is what the letters do.
            let t = group == .enter ? -1e6 : 1e6
            out.off += Double(s.filter { id, want in
                let v = clip.prop(id).keyed(at: t, path: false)
                // (15.438 from a file isn't to the last bit 0.3 times a size of 51.46.)
                if let a = v.components, let b = want.components, a.count == b.count { return zip(a, b).contains { abs($0 - $1) > 1e-4 } }
                return v != want
            }.count)
        }
        return (out, score)
    }

    /// The steps a track wants and the ones these keyframes make, or nil when they were not made by it: other times, other curves, the other way around.
    func same(_ have: [Keyframe], _ t: Track, _ at: Layer, _ slack: Double) -> [(want: Double, has: Double)]? {
        let want = t.keys.keys
        if zip(have, want).contains(where: { abs($0.t - at.start - $1.t * at.length) > slack }) { return nil }
        guard let rest = (group == .enter ? have.last : have.first)?.v.components else { return [] }
        var most = 0.0, main = 0.0
        for j in want.indices.dropLast() {
            guard let a = want[j].v.components, let b = want[j + 1].v.components, let x = have[j].v.components, let y = have[j + 1].v.components, a.count == x.count else { return nil }
            // While nothing moves, the curve is that of what lies below.
            if a != b, !Move.alike(have[j], have[j + 1], want[j], want[j + 1]) { return nil }
            // Factors are measured against the size it rests at.
            for d in a.indices where abs(b[d] - a[d]) > most { most = abs(b[d] - a[d]); main = (b[d] - a[d]) * (t.times ? rest[d] : 1) * (y[d] - x[d]) }
        }
        return main > 0 ? t.steps(have, rests: t.times ? rest : nil) : nil
    }

    static func alike(_ a: Keyframe, _ b: Keyframe, _ x: Keyframe, _ y: Keyframe) -> Bool {
        if x.out == .hold { return a.out == .hold }
        func near(_ p: [Ease], _ q: [Ease]) -> Bool { !p.isEmpty && zip(p, q).allSatisfy { abs($0.influence - $1.influence) < 0.2 } }
        return a.curve == nil && a.out == .bezier && b.into == .bezier && near(a.outEase, x.outEase) && near(b.intoEase, y.intoEase)
    }
}
