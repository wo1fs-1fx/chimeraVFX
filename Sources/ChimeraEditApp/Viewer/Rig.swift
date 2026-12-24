import CoreGraphics
import EditCore
import EditRender
import simd

/// A plane in space and how it shows in the frame: points of the plane ↔ composition pixels from the middle of the frame.
struct SeenPlane {
    private let to: simd_double3x3, from: simd_double3x3

    /// The plane z = 0 of a matrix that ends in the frame.
    init(_ m: simd_double4x4) {
        to = simd_double3x3(SIMD3(m[0].x, m[0].y, m[0].w), SIMD3(m[1].x, m[1].y, m[1].w), SIMD3(m[3].x, m[3].y, m[3].w))
        from = to.inverse
    }

    /// Where a point of the plane shows. nil behind the camera.
    func seen(_ p: Vec2) -> Vec2? {
        let h = to * SIMD3(p.x, p.y, 1)
        return h.z > 1e-6 ? Vec2(h.x / h.z, h.y / h.z) : nil
    }

    /// The point of the plane under a point of the frame. nil when the plane is seen from its edge, or beyond its horizon.
    func under(_ f: Vec2) -> Vec2? {
        let h = from * SIMD3(f.x, f.y, 1), p = Vec2(h.x / h.z, h.y / h.z)
        guard p.x.isFinite, p.y.isFinite, (to * SIMD3(p.x, p.y, 1)).z > 1e-6 else { return nil }
        return p
    }
}

/// How a clip lies in the frame at a moment, taken apart into its properties, and the way back: which position, scale, angle or
/// anchor brings a point of its picture under the pointer. Works through parents and for pictures tilted in space.
/// Picture points are composition pixels from the picture's own middle at 100 %, like `anchor`.
struct Rig {
    let clip: Clip
    let size: Vec2
    /// The corners of what cropping leaves.
    let low: Vec2, high: Vec2
    /// Parents and camera: the space position lives in.
    private let outer: simd_double4x4
    /// Adjustment clips have no place of their own: they cover the frame.
    let fixed: Bool

    var position: Vec2, anchor: Vec2
    /// 1 is 100 %.
    var scale: Vec2
    var rotation: Double, depth: Double
    private let tilt: Vec2, skew: Double

    var id: ID { clip.id }

    /// nil when the clip has no picture at that moment. (Nulls have a small square to hold them by.)
    init?(_ clip: Clip, _ e: Evaluator, time: Double) {
        guard clip.kind != .audio else { return nil }
        let t = time - clip.start
        self.clip = clip
        fixed = clip.kind == .adjustment
        var camera = matrix_identity_double4x4
        camera[2][3] = -1 / Geometry.camera(e.comp)
        if fixed {
            size = e.comp.size; low = size * -0.5; high = size * 0.5
            outer = matrix_identity_double4x4
            position = .zero; anchor = .zero; scale = Vec2(1, 1); rotation = 0; depth = 0; tilt = .zero; skew = 0
            return
        }
        guard let s = Stage.size(clip, e, at: t) else { return nil }
        size = s
        (low, high) = Stage.cropped(clip, s, e, at: t)
        outer = e.comp.clip(clip.parent).map { camera * Geometry.world($0, e, time: time) } ?? camera
        position = e.value(clip, "position", at: t).point
        anchor = e.value(clip, "anchor", at: t).point
        scale = e.value(clip, "scale", at: t).point * 0.01
        rotation = e.value(clip, "rotation", at: t).number
        depth = e.value(clip, "depth", at: t).number
        tilt = Vec2(e.value(clip, "rotationX", at: t).number, e.value(clip, "rotationY", at: t).number)
        skew = e.value(clip, "skew", at: t).number
    }

    // MARK: Where things show

    /// Turn, tilt and skew.
    private var turned: simd_double4x4 {
        var k = matrix_identity_double4x4
        k[1][0] = -tan(skew * .pi / 180)
        return Geometry.rotate(x: tilt.x, y: tilt.y, z: rotation) * k
    }
    /// The picture before scaling: distances from the anchor.
    private var bare: simd_double4x4 { outer * Geometry.translate(position.x, position.y, depth) * turned }

    private var whole: simd_double4x4 { bare * simd_double4x4(diagonal: SIMD4(scale.x, scale.y, 1, 1)) * Geometry.translate(-anchor.x, -anchor.y) }

    /// The picture itself.
    var picture: SeenPlane { SeenPlane(whole) }
    /// The picture in the numbers of a setting that is a place on it: percent from its top left corner, or pixels from its middle.
    func picture(in s: ParamSpec, unit: Double) -> SeenPlane {
        let share = s.unit == .percent, k = share ? size * 0.01 : Vec2(unit, unit), o = share ? size * -0.5 : .zero
        return SeenPlane(whole * Geometry.translate(o.x, o.y) * simd_double4x4(diagonal: SIMD4(k.x, k.y, 1, 1)))
    }
    /// The plane the anchor moves in: coordinates are positions.
    var ground: SeenPlane { SeenPlane(outer * Geometry.translate(0, 0, depth)) }

    /// Its corners in the frame: top left, top right, bottom right, bottom left (as the picture has them).
    var corners: [Vec2]? {
        let p = picture
        let c = [low, Vec2(high.x, low.y), high, Vec2(low.x, high.y)].compactMap { p.seen($0) }
        return c.count == 4 ? c : nil
    }

    /// Tilted in space, by itself or through a parent: lines that were parallel no longer are.
    var isTilted: Bool {
        let m = bare
        return abs(m[0].w) > 1e-9 || abs(m[1].w) > 1e-9
    }

    /// The parents show their inside mirrored, so turning goes the other way round.
    var isMirrored: Bool {
        let g = ground
        guard let o = g.seen(position), let x = g.seen(position + Vec2(1, 0)), let y = g.seen(position + Vec2(0, 1)) else { return false }
        let a = x - o, b = y - o
        return a.x * b.y - a.y * b.x < 0
    }

    // MARK: The way back

    /// The clip moved so that the picture's point `q` shows at `f`.
    func moved(_ q: Vec2, to f: Vec2) -> Rig? {
        let l = turned * SIMD4((q.x - anchor.x) * scale.x, (q.y - anchor.y) * scale.y, 0, 0)
        guard let x = SeenPlane(outer * Geometry.translate(0, 0, depth + l.z)).under(f) else { return nil }
        var r = self
        r.position = Vec2(x.x - l.x, x.y - l.y)
        return r
    }

    /// How a corner or a side changes the scale.
    enum Stretch { case even, free, wide, high }

    /// The clip scaled so that the picture's point `q` shows at `f`. `still` is the point that stays where it is: the anchor when
    /// nil, or another point of the picture (then the clip moves too).
    func scaled(_ q: Vec2, to f: Vec2, still: Vec2?, _ how: Stretch) -> Rig? {
        let arm = q - (still ?? anchor), held = still.flatMap { picture.seen($0) }
        if still != nil, held == nil { return nil }
        let was = Vec2(arm.x * scale.x, arm.y * scale.y)
        var r = self
        // With perspective, moving the clip changes how large it looks: a few rounds settle it.
        for _ in 0..<(still == nil ? 1 : (isTilted || depth != 0 ? 16 : 1)) {
            let plane = SeenPlane(r.bare)
            guard var d = plane.under(f) else { return nil }
            if let held { guard let h = plane.under(held) else { return nil }; d = d - h }
            var s = scale
            switch how {
            case .even:
                let square = was.x * was.x + was.y * was.y
                guard square > 1e-9 else { return nil }
                s = scale * max(1e-3, (d.x * was.x + d.y * was.y) / square)
            case .free, .wide, .high:
                if how != .high { s.x = Rig.ratio(d.x, arm.x, scale.x) }
                if how != .wide { s.y = Rig.ratio(d.y, arm.y, scale.y) }
            }
            guard let n = r.resized(s, still: still, at: held) else { return nil }
            r = n
        }
        return r
    }

    /// The clip with another scale, while the anchor or another point of its picture stays where it is.
    func resized(_ s: Vec2, still: Vec2?, at held: Vec2? = nil) -> Rig? {
        var r = self
        r.scale = s
        guard let still else { return r }
        guard let h = held ?? picture.seen(still) else { return nil }
        return r.moved(still, to: h)
    }

    /// A new scale from the distance a point should have; it never turns the picture inside out.
    private static func ratio(_ d: Double, _ arm: Double, _ old: Double) -> Double {
        guard abs(arm) > 1e-6 else { return old }
        let s = d / arm, sign = old < 0 ? -1.0 : 1.0
        return sign * max(1e-3, s * sign)
    }

    /// The clip turned and stretched so that the picture's point `q` shows at `f` while `still`, on the same level, stays at `h`. nil when
    /// they would lie on each other, or when it is tilted. Without `exact` it gets round numbers.
    func spanned(_ q: Vec2, to f: Vec2, still: Vec2, at h: Vec2, exact: Bool) -> Rig? {
        let g = ground, was = (q.x - still.x) * scale.x
        guard canSpan, abs(was) > 1e-6, let a = g.under(h), let b = g.under(f), (b - a).length > 1 else { return nil }
        let long = (b - a).length, turn = atan2(b.y - a.y, b.x - a.x) * 180 / .pi + (was < 0 ? 180 : 0)
        var r = self
        r.scale.x *= (exact ? long : long.rounded()) / abs(was)
        r.rotation += (turn - rotation).remainder(dividingBy: 360)
        if !exact { r.rotation = (r.rotation * 10).rounded() / 10 }
        return r.moved(still, to: h)
    }
    var canSpan: Bool { tilt == .zero && skew == 0 }

    /// The direction from the anchor to a point of the frame, in degrees, as `rotation` counts them.
    func angle(to f: Vec2) -> Double? {
        guard let p = ground.under(f) else { return nil }
        let v = p - position
        return v.length > 1e-9 ? atan2(v.y, v.x) * 180 / .pi : nil
    }

    /// The clip with its anchor at another point of the picture, while the picture stays where it is.
    func anchored(at q: Vec2) -> Rig {
        let l = turned * SIMD4((q.x - anchor.x) * scale.x, (q.y - anchor.y) * scale.y, 0, 0)
        var r = self
        r.anchor = q
        r.position = position + Vec2(l.x, l.y)
        r.depth = depth + l.z
        return r
    }
}

/// An upright rectangle in the frame.
struct StageBox: Equatable {
    var low: Vec2, high: Vec2
    var middle: Vec2 { (low + high) * 0.5 }
    var size: Vec2 { high - low }

    init(_ low: Vec2, _ high: Vec2) { self.low = low; self.high = high }
    init(_ r: CGRect) { low = Vec2(Double(r.minX), Double(r.minY)); high = Vec2(Double(r.maxX), Double(r.maxY)) }
    init?(_ points: [Vec2]) {
        guard let f = points.first else { return nil }
        var a = f, b = f
        for p in points { a = Vec2(min(a.x, p.x), min(a.y, p.y)); b = Vec2(max(b.x, p.x), max(b.y, p.y)) }
        self.init(a, b)
    }
    init?(_ boxes: [StageBox]) { self.init(boxes.flatMap { [$0.low, $0.high] }) }

    func moved(_ d: Vec2) -> StageBox { StageBox(low + d, high + d) }
    var corners: [Vec2] { [low, Vec2(high.x, low.y), high, Vec2(low.x, high.y)] }
    func contains(_ p: Vec2, slack: Double = 0) -> Bool { p.x >= low.x - slack && p.x <= high.x + slack && p.y >= low.y - slack && p.y <= high.y + slack }
}

/// Between the frame and the view: composition pixels from the middle of the frame, and points of the view.
struct StageMap: Equatable {
    /// Where the frame lies in the view.
    var frame = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// The composition's size.
    var size = Vec2(1, 1)

    /// Points per composition pixel.
    var zoom: Double { Double(frame.width) / size.x }

    func view(_ p: Vec2) -> ViewPoint {
        let kx = Double(frame.width) / size.x, ky = Double(frame.height) / size.y
        return ViewPoint(Double(frame.minX) + (p.x + size.x / 2) * kx, Double(frame.minY) + (p.y + size.y / 2) * ky)
    }
    func stage(_ p: ViewPoint) -> Vec2 {
        let kx = size.x / Double(max(frame.width, 1e-6)), ky = size.y / Double(max(frame.height, 1e-6))
        return Vec2((p.x - Double(frame.minX)) * kx - size.x / 2, (p.y - Double(frame.minY)) * ky - size.y / 2)
    }
}

/// A point of the view, in points from its top left corner. A type of its own, so it can't be mistaken for one of the frame.
struct ViewPoint: Equatable {
    var x: Double, y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    init(_ p: CGPoint) { x = Double(p.x); y = Double(p.y) }
    static let zero = ViewPoint(0, 0)
    var cg: CGPoint { CGPoint(x: x, y: y) }

    static func + (a: ViewPoint, b: ViewPoint) -> ViewPoint { ViewPoint(a.x + b.x, a.y + b.y) }
    static func - (a: ViewPoint, b: ViewPoint) -> ViewPoint { ViewPoint(a.x - b.x, a.y - b.y) }
    static func * (a: ViewPoint, k: Double) -> ViewPoint { ViewPoint(a.x * k, a.y * k) }
    var length: Double { (x * x + y * y).squareRoot() }
    /// The same direction with length 1.
    var unit: ViewPoint { let l = length; return l > 1e-9 ? ViewPoint(x / l, y / l) : .zero }
    /// Turned a quarter, clockwise on screen.
    var across: ViewPoint { ViewPoint(-y, x) }
    var angle: Double { atan2(y, x) }

    /// The closest point of the line between two points, and how far along it that is (0…1).
    func nearest(_ a: ViewPoint, _ b: ViewPoint) -> (point: ViewPoint, part: Double) {
        let d = b - a, l = d.x * d.x + d.y * d.y
        guard l > 1e-9 else { return (a, 0) }
        let u = (((x - a.x) * d.x + (y - a.y) * d.y) / l).clamped(0, 1)
        return (a + d * u, u)
    }
    func distance(_ a: ViewPoint, _ b: ViewPoint) -> Double { (self - nearest(a, b).point).length }
}
