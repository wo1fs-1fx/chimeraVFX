import CoreGraphics
import EditCore
import Foundation

/// Outlines measured along their curves, so that parts of them can be taken by true length.
struct PathMeter {
    /// A straight line or a cubic curve.
    struct Piece {
        let a: Vec2, b: Vec2, c: Vec2, d: Vec2
        let straight: Bool
        let length: Double
        /// Length up to each of 16 even steps of the curve's parameter.
        private let table: [Double]
        private static let steps = 16

        init(_ a: Vec2, _ d: Vec2) {
            self.a = a; b = a + (d - a) * (1.0 / 3); c = a + (d - a) * (2.0 / 3); self.d = d
            straight = true; length = (d - a).length; table = []
        }

        init(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) {
            self.a = a; self.b = b; self.c = c; self.d = d; straight = false
            var sum = 0.0, t: [Double] = [0]
            t.reserveCapacity(Piece.steps + 1)
            for i in 0..<Piece.steps {
                sum += Piece.length(a, b, c, d, Double(i) / Double(Piece.steps), Double(i + 1) / Double(Piece.steps))
                t.append(sum)
            }
            table = t
            length = sum
        }

        private static func slope(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2, _ t: Double) -> Vec2 {
            let u = 1 - t
            return (b - a) * (3 * u * u) + (c - b) * (6 * u * t) + (d - c) * (3 * t * t)
        }

        /// Gauss's five points: exact far beyond what can be seen for a 16th of a curve.
        private static func length(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2, _ from: Double, _ to: Double) -> Double {
            let half = (to - from) / 2, mid = (to + from) / 2, x1 = half * 0.5384693101056831, x2 = half * 0.9061798459386640
            let far = slope(a, b, c, d, mid - x2).length + slope(a, b, c, d, mid + x2).length
            let near = slope(a, b, c, d, mid - x1).length + slope(a, b, c, d, mid + x1).length
            return half * (0.5688888888888889 * slope(a, b, c, d, mid).length + 0.4786286704993665 * near + 0.2369268850561891 * far)
        }

        /// The curve's parameter at a distance from its start.
        func parameter(_ s: Double) -> Double {
            if s <= 0 || length <= 0 { return 0 }
            if s >= length { return 1 }
            if straight { return s / length }
            var lo = 0, hi = Piece.steps
            while hi - lo > 1 { let m = (lo + hi) / 2; if table[m] <= s { lo = m } else { hi = m } }
            let from = Double(lo) / Double(Piece.steps), to = Double(hi) / Double(Piece.steps), step = max(table[hi] - table[lo], 1e-12)
            var t = from + (to - from) * (s - table[lo]) / step
            for _ in 0..<4 {
                let miss = table[lo] + Piece.length(a, b, c, d, from, t) - s, speed = Piece.slope(a, b, c, d, t).length
                if abs(miss) < 1e-7 || speed < 1e-9 { break }
                t = (t - miss / speed).clamped(from, to)
            }
            return t
        }

        /// The part between two distances from the start.
        func part(_ from: Double, _ to: Double) -> Piece {
            if from <= 0, to >= length { return self }
            let s = parameter(from), e = parameter(to)
            func mix(_ p: Vec2, _ q: Vec2, _ t: Double) -> Vec2 { p + (q - p) * t }
            if straight { return Piece(mix(a, d, s), mix(a, d, e)) }
            /// Any part of a curve has its corners where these parameters meet.
            func at(_ x: Double, _ y: Double, _ z: Double) -> Vec2 {
                let ab = mix(a, b, x), bc = mix(b, c, x), cd = mix(c, d, x)
                return mix(mix(ab, bc, y), mix(bc, cd, y), z)
            }
            return Piece(at(s, s, s), at(s, s, e), at(s, e, e), at(e, e, e))
        }

        /// The point at a distance from the start, and the direction there (of length 1).
        func at(_ s: Double) -> (Vec2, Vec2) {
            if s <= 0 { return (a, leaving) }
            if s >= length { return (d, arriving) }
            let t = parameter(s), u = 1 - t
            let p = a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + d * (t * t * t), v = Piece.slope(a, b, c, d, t)
            return (p, v.length > 1e-9 ? v * (1 / v.length) : leaving)
        }

        /// Directions at both ends. A handle may lie on its corner; then the next one counts.
        var leaving: Vec2 { Piece.unit(b - a, c - a, d - a) }
        var arriving: Vec2 { Piece.unit(d - c, d - b, d - a) }
        private static func unit(_ v: Vec2...) -> Vec2 { v.first { $0.length > 1e-6 }.map { $0 * (1 / $0.length) } ?? .zero }
    }

    struct Contour {
        /// At least one.
        let pieces: [Piece]
        let closed: Bool
        /// Where each piece starts.
        let starts: [Double]
        let length: Double
        /// Where its corners are.
        let corners: [Double]

        init(_ p: [Piece], closed: Bool, corners marks: [Vec2]?) {
            pieces = p
            self.closed = closed
            var sum = 0.0, s: [Double] = []
            for i in p { s.append(sum); sum += i.length }
            starts = s
            length = sum
            corners = p.indices.filter { i in
                if let marks { return marks.contains { ($0 - p[i].a).length < 0.001 } }
                return (closed || i > 0) && PathMeter.angle(p[(i + p.count - 1) % p.count].arriving, p[i].leaving) > 0.5
            }.map { s[$0] }
        }

        /// The part between two distances from the start. On a closed outline it may run on past the end, in one go.
        func part(_ from: Double, _ to: Double) -> [Piece] {
            var lo = 0, hi = pieces.count
            while hi - lo > 1 { let m = (lo + hi) / 2; if starts[m] <= from { lo = m } else { hi = m } }
            var out: [Piece] = []
            while lo < pieces.count, starts[lo] < to {
                let at = starts[lo], p = pieces[lo]
                if min(to, at + p.length) > max(from, at) { out.append(p.part(from - at, to - at)) }
                lo += 1
            }
            if closed, to > length, length > 0 { out += part(0, min(length, to - length)) }
            return out
        }
    }

    let contours: [Contour]

    /// - Parameter corners: where dashes should sit; when nil, where the outline bends sharply.
    init(_ path: CGPath, corners: [Vec2]? = nil) {
        var list: [Contour] = [], start = Vec2.zero, pen = Vec2.zero, pieces: [Piece] = []
        func finish(_ closed: Bool) {
            if !pieces.isEmpty { list.append(Contour(pieces, closed: closed, corners: corners)) }
            pieces = []
        }
        func v(_ p: CGPoint) -> Vec2 { Vec2(Double(p.x), Double(p.y)) }
        path.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: finish(false); start = v(p[0]); pen = start
            case .addLineToPoint:
                if (v(p[0]) - pen).length > 1e-9 { pieces.append(Piece(pen, v(p[0]))) }
                pen = v(p[0])
            case .addQuadCurveToPoint:
                let c = v(p[0]), d = v(p[1])
                pieces.append(Piece(pen, pen + (c - pen) * (2.0 / 3), d + (c - d) * (2.0 / 3), d))
                pen = d
            case .addCurveToPoint: pieces.append(Piece(pen, v(p[0]), v(p[1]), v(p[2]))); pen = v(p[2])
            case .closeSubpath:
                if (start - pen).length > 1e-6 { pieces.append(Piece(pen, start)) }
                pen = start
                finish(true)
            @unknown default: break
            }
        }
        finish(false)
        contours = list
    }

    static func add(_ pieces: [Piece], closed: Bool = false, to p: CGMutablePath) {
        guard let first = pieces.first else { return }
        func at(_ v: Vec2) -> CGPoint { CGPoint(x: v.x, y: v.y) }
        p.move(to: at(first.a))
        for s in pieces { if s.straight { p.addLine(to: at(s.d)) } else { p.addCurve(to: at(s.d), control1: at(s.b), control2: at(s.c)) } }
        if closed { p.closeSubpath() }
    }

    /// The angle between two directions.
    static func angle(_ u: Vec2, _ v: Vec2) -> Double { acos((u.x * v.x + u.y * v.y).clamped(-1, 1)) }

    // MARK: Trimming and dashes

    /// A line to draw.
    struct Stroke {
        let path: CGPath
        let width: Double
        /// Rounded ends for corners as sharp as needles, to fill as well.
        let needles: CGPath?
        /// Everything it covers.
        let bounds: CGRect
        /// Corners stick out by up to this many times half the thickness. Sharper ones would go on for a long way, so they end round
        /// there. That happens little by little, so nothing jumps when a corner gets sharper.
        static let limit = 4.0

        init(_ path: CGPath, _ width: Double, joints: [(at: Vec2, into: Vec2, out: Vec2)] = []) {
            var box = path.boundingBoxOfPath.insetBy(dx: -width / 2, dy: -width / 2), ends: CGMutablePath?
            func cover(_ v: Vec2, _ r: Double) { box = box.union(CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r)) }
            func at(_ v: Vec2) -> CGPoint { CGPoint(x: v.x, y: v.y) }
            for (p, u, v) in joints {
                // `narrow` is the sine of half the angle between the sides.
                let away = u - v, narrow = cos(angle(u, v) / 2), half = width / 2
                guard away.length > 0.04 else { continue }
                let o = away * (1 / away.length)
                if narrow * Stroke.limit >= 1 { cover(p + o * (half / narrow), 0); continue }
                let far = (Stroke.limit * half - half) / (1 - narrow), r = Stroke.limit * half - far, center = p + o * far, side = u.x * v.y - u.y * v.x < 0 ? -1.0 : 1
                let a = Vec2(u.y, -u.x) * side, b = Vec2(v.y, -v.x) * side, turn = atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y)
                // It begins inside the line, so there is no seam.
                let e = ends ?? CGMutablePath()
                e.move(to: at(p - u * half + a * (half / 2)))
                e.addLine(to: at(p + a * half))
                e.addRelativeArc(center: at(center), radius: r, startAngle: atan2(a.y, a.x), delta: turn == 0 ? .pi : turn)
                e.addLine(to: at(p + b * half))
                e.addLine(to: at(p + v * half + b * (half / 2)))
                e.closeSubpath()
                ends = e
                cover(center, r)
            }
            self.path = path; self.width = width
            needles = ends
            bounds = box
        }
    }

    /// How an outline is drawn: thickness, ends, and which part of it, as fractions of its length (0…1; either end may come first).
    struct Pen {
        var width: Double
        /// Round ends. Dashes and gaps look as long as they should with them, so the shortest dash is a dot.
        var round: Bool
        /// Corners are pointed, not round.
        var pointed = true
        var from = 0.0, to = 1.0, offset = 0.0
        var dash = 0.0, gap = 0.0
    }

    /// The lines to draw. With round ends, a line that is still shorter than it is thick is a smaller dot, so lines grow out of nothing.
    func strokes(_ pen: Pen) -> [Stroke] {
        let s = min(pen.from, pen.to), e = max(pen.from, pen.to), whole = s <= 0 && e >= 1
        guard e - s > 1e-9, pen.width > 0 else { return [] }
        let main = CGMutablePath(), width = pen.width, reach = pen.round ? width / 2 : 0
        var dots: [Stroke] = [], joints: [(at: Vec2, into: Vec2, out: Vec2)] = []
        func ink(_ pieces: [Piece], closed: Bool = false, to p: CGMutablePath) {
            PathMeter.add(pieces, closed: closed, to: p)
            guard pen.pointed, let last = pieces.last else { return }
            var before = closed ? last : nil
            for i in pieces {
                if let b = before { let u = b.arriving, v = i.leaving; if u.x * v.x + u.y * v.y < 0.99 { joints.append((i.a, u, v)) } }
                before = i
            }
        }
        for c in contours where c.length > 1e-9 {
            let l = c.length, shift = (pen.offset - pen.offset.rounded(.down)) * l
            /// Adds what lies between two distances, moved along by the offset.
            func add(_ a: Double, _ b: Double, to p: CGMutablePath) {
                if c.closed {
                    let x = (a + shift + l).truncatingRemainder(dividingBy: l)
                    ink(c.part(x, x + b - a), to: p)
                    return
                }
                // An open line has no way from its end back to its start: what runs out there comes in here.
                let x = a + shift, y = b + shift
                if x < l { ink(c.part(x, min(y, l)), to: p) }
                if y > l { ink(c.part(max(0, x - l), y - l), to: p) }
            }
            /// Round ends with nothing in between.
            func dot(_ at: Double, _ size: Double) {
                var x = at + shift
                if x > l { x -= l }
                guard let last = c.starts.lastIndex(where: { $0 <= x }) else { return }
                let (p, v) = c.pieces[last].at(x - c.starts[last]), path = size == width ? main : CGMutablePath()
                path.move(to: CGPoint(x: p.x - v.x * 0.001, y: p.y - v.y * 0.001))
                path.addLine(to: CGPoint(x: p.x + v.x * 0.001, y: p.y + v.y * 0.001))
                if size != width { dots.append(Stroke(path, size)) }
            }
            guard let dashes = dashes(c, pen) else {
                let k = (e - s) * l / width
                if whole {
                    ink(c.pieces, closed: c.closed, to: main)
                } else if pen.round, k < 1 {
                    let p = CGMutablePath()
                    add(s * l, e * l, to: p)
                    dots.append(Stroke(p, width * (k * (2 - k)).squareRoot()))
                } else {
                    add(s * l, e * l, to: main)
                }
                continue
            }
            func draw(_ a: Double, _ b: Double) {
                guard b - a > 1e-6 else { return }
                guard pen.round else { add(a, b, to: main); return }
                let middle = (a + b) / 2, half = (b - a) / 2 - reach
                if half > 0.001 { add(middle - half, middle + half, to: main) } else { dot(middle, half > -1e-6 ? width : b - a) }
            }
            let ends = c.closed ? 0 : reach, low = s * (l + 2 * ends) - ends, high = e * (l + 2 * ends) - ends
            for d in dashes {
                if whole { draw(d.from, d.to); continue }
                // A dash on the start of a closed outline has one half at its end.
                for turn in c.closed ? [-l, 0, l] : [0] { draw(max(d.from + turn, low), min(d.to + turn, high)) }
            }
        }
        return (main.isEmpty ? [] : [Stroke(main, width, joints: joints)]) + dots
    }

    /// Where dashes begin and end, round ends included; nil for a solid line. There is always a whole number of them:
    /// they sit on the corners of an outline and at both ends of an open line, and stretch a little to fit in between.
    private func dashes(_ c: Contour, _ pen: Pen) -> [(from: Double, to: Double)]? {
        let least = pen.round ? pen.width : 0, dash = max(pen.dash, least), period = dash + pen.gap, l = c.length
        guard pen.dash > 0, pen.gap > 0, period > 0.1, l / period < 20_000 else { return nil }
        let low = c.closed ? 0 : -least / 2, high = c.closed ? l : l + least / 2, room = 0.75 * period
        var stops: [Double] = []
        for s in c.corners {
            let last = stops.last ?? (c.closed ? -.infinity : low), next = c.closed ? (stops.first ?? s) + l : high
            if s - last >= room, next - s >= room { stops.append(s) }
        }
        if c.closed, stops.isEmpty { stops = [0] }
        let ends = c.closed ? stops + [stops[0] + l] : [low] + stops + [high]
        var out: [(from: Double, to: Double)] = []
        for i in 1..<ends.count {
            // A free end has its whole dash inside, a corner only half of one.
            let from = ends[i - 1], q = ends[i] - from, first = !c.closed && i == 1, last = !c.closed && i == ends.count - 1
            let free = (first ? dash / 2 : 0) + (last ? dash / 2 : 0)
            let n = max(first && last ? 0 : 1, ((q - free) / period).rounded())
            let half = max(dash * q / (n * period + free), least) / 2
            let start = from + (first ? half : 0), step = n > 0 ? (ends[i] - (last ? half : 0) - start) / n : 0
            for j in 0...Int(n) {
                let at = start + Double(j) * step
                if j == 0, !first, let p = out.last { out[out.count - 1] = (p.from, at + half) } else { out.append((at - half, at + half)) }
            }
        }
        if c.closed, out.count > 1, let p = out.popLast() { out[0].from = p.from - l }
        return out
    }

    // MARK: Corners

    /// A closed outline through these points.
    init(polygon: [Vec2]) {
        let n = polygon.count
        contours = n > 2 ? [Contour(polygon.indices.compactMap { polygon[$0] == polygon[($0 + 1) % n] ? nil : Piece(polygon[$0], polygon[($0 + 1) % n]) }, closed: true, corners: nil)] : []
    }

    /// The same outlines with their corners rounded, and the middles of the bends. Sides that meet at an angle are cut back
    /// and joined by an arc; where there is no room for the full radius, neighbors share what there is.
    /// A closed outline then starts in the middle of its first bend, so a line drawn on begins where one expects it.
    func rounded(_ radius: Double) -> (path: CGPath, middles: [Vec2]) {
        let out = CGMutablePath()
        var middles: [Vec2] = []
        for c in contours {
            let n = c.pieces.count
            guard radius > 0, n > 1 else { PathMeter.add(c.pieces, closed: c.closed, to: out); middles += c.corners.indices.map { c.part(c.corners[$0], c.length).first?.a ?? .zero }; continue }
            /// How far the corner before each piece reaches into it.
            let reach = (0..<n).map { c.closed || $0 > 0 ? PathMeter.reach(c.pieces[($0 + n - 1) % n], c.pieces[$0], radius) : 0 }
            func fit(_ i: Int) -> Double {
                let need = reach[i] + (c.closed || i + 1 < n ? reach[(i + 1) % n] : 0)
                return need > 0 ? min(1, c.pieces[i].length / need) : 1
            }
            let cut = (0..<n).map { reach[$0] * min(fit($0), fit(($0 + n - 1) % n)) }
            var pieces: [Piece] = [], end: Piece?
            for i in 0..<n {
                let p = c.pieces[i], stop = p.length - (c.closed || i + 1 < n ? cut[(i + 1) % n] : 0)
                if cut[i] > 0 {
                    let before = c.pieces[(i + n - 1) % n], (one, two) = PathMeter.bend(before.at(before.length - cut[i]), p.at(cut[i]))
                    if i == 0 { end = one } else { pieces.append(one) }
                    pieces.append(two)
                    middles.append(two.a)
                }
                if stop - cut[i] > 1e-6 { pieces.append(p.part(cut[i], stop)) }
            }
            if let end { pieces.append(end) }
            PathMeter.add(pieces, closed: c.closed, to: out)
        }
        return (out, middles)
    }

    /// How far from a corner a bend of this radius begins, the same on both sides. Straight sides have a formula; between curves it is searched for.
    private static func reach(_ a: Piece, _ b: Piece, _ radius: Double) -> Double {
        let turn = angle(a.arriving, b.leaving)
        // Up to three degrees is a smooth joint.
        guard turn > 0.05 else { return 0 }
        if a.straight, b.straight { return radius * tan(min(turn, 3.1) / 2) }
        func radiusAt(_ s: Double) -> Double {
            let (p, u) = a.at(a.length - s), (q, v) = b.at(s)
            return (q - p).length / 2 / max(sin(angle(u, v) / 2), 1e-3)
        }
        var lo = 0.0, hi = min(a.length, b.length)
        if radiusAt(hi) <= radius { return hi }
        for _ in 0..<14 { let m = (lo + hi) / 2; if radiusAt(m) < radius { lo = m } else { hi = m } }
        return hi
    }

    /// An arc from one point and direction to another, in two halves.
    private static func bend(_ from: (Vec2, Vec2), _ to: (Vec2, Vec2)) -> (Piece, Piece) {
        let (a, u) = from, (d, v) = to, chord = d - a, turn = angle(u, v), out = u - v
        let along = chord.length > 1e-9 ? chord * (1 / chord.length) : u
        let middle = (a + d) * 0.5 + (out.length > 1e-3 ? out * (chord.length / 2 * tan(turn / 4) / out.length) : .zero)
        // The handles that make a curve look like an arc of a quarter turn or less.
        let h = (middle - a).length * (turn > 1e-3 ? 2 / 3 * tan(turn / 8) / sin(turn / 4) : 1.0 / 3)
        return (Piece(a, a + u * h, middle - along * h, middle), Piece(middle, middle + along * h, d - v * h, d))
    }
}
