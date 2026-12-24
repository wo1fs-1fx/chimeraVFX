import CoreGraphics
import EditCore
import EditRender

/// One piece of a curved line.
struct StageBend {
    var a: Vec2, b: Vec2, c: Vec2, d: Vec2
    var isStraight: Bool { b == a && c == d }

    func at(_ u: Double) -> Vec2 {
        let v = 1 - u, p = a * (v * v * v) + b * (3 * v * v * u)
        return p + c * (3 * v * u * u) + d * (u * u * u)
    }

    /// Cut in two at a point, without changing how it looks.
    func cut(_ u: Double) -> (StageBend, StageBend) {
        let ab = a + (b - a) * u, bc = b + (c - b) * u, cd = c + (d - c) * u, l = ab + (bc - ab) * u, r = bc + (cd - bc) * u, m = l + (r - l) * u
        return (StageBend(a: a, b: ab, c: l, d: m), StageBend(a: m, b: r, c: cd, d: d))
    }

    /// How far along (0…1) it comes closest to a point.
    func nearest(_ p: Vec2) -> Double {
        var u = (0...48).map { Double($0) / 48 }.min { (at($0) - p).length < (at($1) - p).length } ?? 0, step = 1.0 / 48
        while step > 1e-6 {
            for x in [u - step, u + step] where x >= 0 && x <= 1 && (at(x) - p).length < (at(u) - p).length { u = x }
            step /= 2
        }
        return u
    }

    /// Where it turns back in x or y: with the ends, that is how far it reaches.
    var extremes: [Vec2] {
        func roots(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> [Double] {
            let k = 3 * (-a + 3 * b - 3 * c + d), l = 6 * (a - 2 * b + c), m = 3 * (b - a)
            if abs(k) < 1e-12 { return abs(l) < 1e-12 ? [] : [-m / l] }
            let q = l * l - 4 * k * m
            return q < 0 ? [] : [(-l + q.squareRoot()) / (2 * k), (-l - q.squareRoot()) / (2 * k)]
        }
        return [a, d] + (isStraight ? [] : (roots(a.x, b.x, c.x, d.x) + roots(a.y, b.y, c.y, d.y)).filter { $0 > 0 && $0 < 1 }.map(at))
    }
}

extension Outline {
    /// The piece from point `i` to the next.
    func bend(_ i: Int) -> StageBend {
        let p = points[i], q = points[(i + 1) % points.count]
        return StageBend(a: p.p, b: p.p + p.out, c: q.p + q.into, d: q.p)
    }
    var pieces: Range<Int> { points.count < 2 ? 0..<0 : 0..<(closed ? points.count : points.count - 1) }

    /// The outline as many short lines.
    func line(_ steps: Int = 20) -> [Vec2] {
        guard let f = points.first else { return [] }
        var out = [f.p]
        for i in pieces { let b = bend(i); out += b.isStraight ? [b.d] : (1...steps).map { b.at(Double($0) / Double(steps)) } }
        if closed, out.count > 1 { out.removeLast() }
        return out
    }

    var box: StageBox? { StageBox(points.count == 1 ? [points[0].p] : pieces.flatMap { bend($0).extremes }) }

    func mapped(_ f: (Vec2) -> Vec2, _ way: (Vec2) -> Vec2) -> Outline { Outline(points.map { PathPoint(f($0.p), into: way($0.into), out: way($0.out)) }, closed: closed) }

    /// A new point on a piece.
    mutating func insert(on i: Int, at u: Double) {
        let b = bend(i), n = (i + 1) % points.count
        guard !b.isStraight else { points.insert(PathPoint(b.at(u)), at: i + 1); return }
        let (l, r) = b.cut(u)
        points[i].out = l.b - l.a
        points[n].into = r.c - r.d
        points.insert(PathPoint(l.d, into: l.c - l.d, out: r.b - r.a), at: i + 1)
    }

    /// Lets the outline run smoothly through a point, or makes it a corner.
    mutating func smooth(_ i: Int, _ on: Bool) {
        guard on, points.count > 1 else { points[i].into = .zero; points[i].out = .zero; return }
        let n = points.count, p = points[i].p, a = points[(i + n - 1) % n].p, b = points[(i + 1) % n].p
        let way = b - a, l = way.length
        guard l > 1e-9 else { return }
        points[i].into = way * (-(p - a).length / 3 / l)
        points[i].out = way * ((b - p).length / 3 / l)
    }
}

extension PathPoint {
    /// Both handles lie on one line, so they turn together.
    var isSmooth: Bool {
        let a = into.length, b = out.length
        return a > 1e-9 && b > 1e-9 && into.x * out.x + into.y * out.y < 0 && abs(into.x * out.y - into.y * out.x) < 0.02 * a * b
    }
    var isCorner: Bool { into == .zero && out == .zero }
}

extension Array where Element == Vec2 {
    /// A closed line of points, moved outwards by a distance (inwards when it is less than nothing). Corners are rounded.
    func grown(_ d: Double) -> [Vec2] {
        guard count > 2, d != 0 else { return self }
        var area = 0.0
        for i in indices { let a = self[i], b = self[(i + 1) % count]; area += a.x * b.y - b.x * a.y }
        let side = area > 0 ? 1.0 : -1.0
        var out: [Vec2] = []
        for i in indices {
            let a = self[(i + count - 1) % count], p = self[i], b = self[(i + 1) % count]
            guard let u = (p - a).turned, let v = (b - p).turned else { continue }
            let n0 = u * (side * d), n1 = v * (side * d)
            // Around an outer corner the line runs in an arc.
            let bulges = (u.x * v.y - u.y * v.x) * side * d > 1e-6, turn = acos((u.x * v.x + u.y * v.y).clamped(-1, 1))
            if bulges, turn > 0.2 {
                let steps = Int((turn / 0.2).rounded(.up)), from = atan2(n0.y, n0.x), way = (atan2(n1.y, n1.x) - from).remainder(dividingBy: 2 * .pi), r = abs(d)
                for s in 0...steps { let q = from + way * Double(s) / Double(steps); out.append(p + Vec2(cos(q) * r, sin(q) * r)) }
            } else {
                let m = n0 + n1, k = m.x * m.x + m.y * m.y
                out.append(k > 1e-9 ? p + m * Swift.min(4, 2 * d * d / k) : p)
            }
        }
        return out
    }
}

private extension Vec2 {
    /// The outward direction of a line going this way (for an outline that runs clockwise).
    var turned: Vec2? { let l = length; return l > 1e-9 ? Vec2(y / l, -x / l) : nil }
}

/// A rectangle or an ellipse on a picture: its middle, half its size and its angle, in points of the picture.
struct StageForm {
    var center: Vec2, half: Vec2
    var angle: Double
    /// Of the corners, in percent of half the smaller side.
    var round = 0.0
    let ellipse: Bool

    private var c: Double { cos(angle * .pi / 180) }
    private var s: Double { sin(angle * .pi / 180) }
    /// From the form's own middle and direction to the picture, and back.
    func out(_ q: Vec2) -> Vec2 { center + Vec2(q.x * c - q.y * s, q.x * s + q.y * c) }
    func into(_ p: Vec2) -> Vec2 { let d = p - center; return Vec2(d.x * c + d.y * s, -d.x * s + d.y * c) }

    var corners: [Vec2] { [Vec2(-half.x, -half.y), Vec2(half.x, -half.y), half, Vec2(-half.x, half.y)].map(out) }

    /// Its outline as a line of points, `grown` larger all around.
    func line(grown g: Double = 0) -> [Vec2] {
        let h = Vec2(max(0, half.x + g), max(0, half.y + g))
        if ellipse { return (0..<96).map { let a = Double($0) / 96 * 2 * .pi; return out(Vec2(h.x * cos(a), h.y * sin(a))) } }
        let r = min(min(half.x, half.y) * round / 100 + max(0, g), min(h.x, h.y))
        guard r > 0.01 else { return [Vec2(-h.x, -h.y), Vec2(h.x, -h.y), h, Vec2(-h.x, h.y)].map(out) }
        var p: [Vec2] = []
        for (n, k) in [Vec2(1, 1), Vec2(-1, 1), Vec2(-1, -1), Vec2(1, -1)].enumerated() {
            for i in 0...12 { let a = (Double(n) + Double(i) / 12) * .pi / 2; p.append(out(Vec2(k.x * (h.x - r) + r * cos(a), k.y * (h.y - r) + r * sin(a)))) }
        }
        return p
    }
}

extension Rig {
    /// Percent of the picture ↔ points of the picture.
    func percent(_ q: Vec2) -> Vec2 { Vec2((q.x / size.x + 0.5) * 100, (q.y / size.y + 0.5) * 100) }
    func point(percent p: Vec2) -> Vec2 { Vec2((p.x / 100 - 0.5) * size.x, (p.y / 100 - 0.5) * size.y) }
}

extension Comp {
    /// Fits a drawn shape's size and place around its outline, so its frame lies where the drawing is. Nothing seems to move.
    mutating func refit(_ r: Rig) {
        guard let i = index(r.id), !["path", "shapeSize", "position", "depth", "anchor"].contains(where: { clips[i].props[$0]?.isAnimated ?? false }) else { return }
        let o = clips[i].prop("path").value.outline
        guard let b = o.box, b.size.x > 1e-6 || b.size.y > 1e-6 else { return }
        // A straight line has no width: it keeps a little, so there is something to take hold of.
        let low = b.low, wide = Vec2(max(b.size.x, 100 / max(1, r.size.x)), max(b.size.y, 100 / max(1, r.size.y)))
        let middle = r.point(percent: low + wide * 0.5), moved = r.anchor == .zero ? r.anchored(at: middle) : r
        clips[i].props["path"] = Prop(.outline(o.mapped({ Vec2(($0.x - low.x) / wide.x * 100, ($0.y - low.y) / wide.y * 100) }, { Vec2($0.x / wide.x * 100, $0.y / wide.y * 100) })))
        clips[i].props["shapeSize"] = Prop(.point(Vec2(r.size.x * wide.x / 100, r.size.y * wide.y / 100)))
        if r.anchor != .zero { clips[i].props["anchor"] = Prop(.point(r.anchor - middle)); return }
        clips[i].props["position"] = Prop(.point(moved.position))
        // Tilted, its new middle is closer or farther away.
        if abs(moved.depth - r.depth) > 1e-6 { clips[i].props["depth"] = Prop(.number(moved.depth)) }
    }
}
