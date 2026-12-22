import CoreGraphics
import Foundation
import VFXCore

/// What a shape is made of. All measures are composition pixels from the top left corner of its box, y down.
struct ShapeForm {
    /// What gets filled; nil for lines.
    private(set) var body: CGPath?
    /// The outline. Each part begins where one would start to draw it (at the top, mostly) and runs clockwise.
    private(set) var edge: CGPath = CGMutablePath()
    /// The middles of its corners, where dashes sit.
    private(set) var corners: [Vec2] = []

    /// - Parameter line: how thick its line is, for shapes that have to leave room for it.
    init(_ v: ParamValues, size: Vec2, line: Double) {
        let w = max(0, size.x), h = max(0, size.y), box = CGRect(x: 0, y: 0, width: w, height: h)
        let round = max(0, v["round"]), n = Int(v["points"].rounded().clamped(3, 360)), inner = (v["inner"] / 100).clamped(0, 1)
        /// A point on the ellipse that fills the box, `out` times as far from its middle, `turn` of the way around from the top.
        func around(_ turn: Double, _ out: Double = 1) -> Vec2 {
            let a = (turn - 0.25) * 2 * .pi
            return Vec2(w / 2 * (1 + out * cos(a)), h / 2 * (1 + out * sin(a)))
        }
        /// Every second corner as far in as a star's notches are.
        func polygon(_ n: Int, _ inner: Double = 1) -> PathMeter {
            PathMeter(polygon: (0..<n).map { i in around(Double(i) / Double(n), i % 2 == 0 ? 1 : inner) })
        }
        func fill(_ m: PathMeter, _ radius: Double) {
            let r = m.rounded(radius)
            edge = r.path
            corners = r.middles
            body = edge
        }
        switch v.text("shape") {
        case "ellipse":
            edge = ShapeForm.arc(box, from: 0, by: 1)
            body = edge
        case "polygon":
            fill(polygon(n), round)
        case "star":
            fill(polygon(2 * n, inner), round)
        case "burst":
            fill(PathMeter(ShapeForm.burst(n, inner, w, h)), round)
        case "heart":
            fill(PathMeter(ShapeForm.heart(w, h)), round)
        case "bubble":
            fill(PathMeter(ShapeForm.bubble(w, h, round)), min(round * 0.3, min(w, h) * 0.03))
        case "ring":
            let hole = box.insetBy(dx: w / 2 * (1 - inner), dy: h / 2 * (1 - inner)), both = CGMutablePath(), ring = CGMutablePath()
            both.addPath(ShapeForm.arc(box, from: 0, by: 1))
            ring.addPath(ShapeForm.arc(box, from: 0, by: 1))
            if inner > 0 { both.addPath(ShapeForm.arc(hole, from: 0, by: 1)); ring.addPath(ShapeForm.arc(hole, from: 0, by: -1)) }
            edge = both
            body = ring
        case "arc":
            // Like a gauge: three quarters of the way around, open at the bottom.
            edge = ShapeForm.arc(box, from: 0.625, by: 0.75)
        case "line", "arrow":
            let p = CGMutablePath(), inset = v.bool("roundCaps") ? min(line, w) / 2 : 0
            p.move(to: CGPoint(x: inset, y: h / 2))
            p.addLine(to: CGPoint(x: max(w - inset, inset + 0.001), y: h / 2))
            edge = p
        case "path":
            let o = v.outline("path")
            guard o.points.count > 1 else { return }
            let r = PathMeter(Drawing.path(o, w, h)).rounded(round)
            edge = r.path
            corners = r.middles
            if o.closed { body = edge }
        default:
            fill(PathMeter(polygon: [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)]), round)
        }
    }

    /// Lines have no inside; their thickness is all there is of them.
    static func isLine(_ v: ParamValues) -> Bool {
        switch v.text("shape") {
        case "line", "arrow", "arc": return true
        case "path": return !v.outline("path").closed
        default: return false
        }
    }

    // MARK: Curves

    /// A part of the ellipse in this rectangle, as fractions of a turn from the top, clockwise. A full turn is closed.
    private static func arc(_ r: CGRect, from: Double, by: Double) -> CGPath {
        let p = CGMutablePath(), n = max(1, Int((abs(by) * 8 - 1e-9).rounded(.up))), step = by / Double(n) * 2 * .pi, h = 4.0 / 3 * tan(step / 4)
        /// The point at this angle on a circle, and how it moves there.
        func at(_ i: Int, _ k: Double) -> CGPoint {
            let a = (from - 0.25) * 2 * .pi + Double(i) * step, x = cos(a) - k * sin(a), y = sin(a) + k * cos(a)
            return CGPoint(x: Double(r.midX) + x * Double(r.width) / 2, y: Double(r.midY) + y * Double(r.height) / 2)
        }
        p.move(to: at(0, 0))
        for i in 0..<n { p.addCurve(to: at(i + 1, 0), control1: at(i, h), control2: at(i + 1, -h)) }
        if abs(by) >= 1 { p.closeSubpath() }
        return p
    }

    /// Spikes joined by inward curves: four make a sparkle, many a sunburst.
    private static func burst(_ n: Int, _ inner: Double, _ w: Double, _ h: Double) -> CGPath {
        let p = CGMutablePath(), half = Double.pi / Double(n), valley = inner * cos(half)
        func at(_ a: Double, _ out: Double, _ aside: Double = 0) -> CGPoint {
            let x = sin(a) * out + cos(a) * aside, y = -cos(a) * out + sin(a) * aside
            return CGPoint(x: w / 2 * (1 + x), y: h / 2 * (1 + y))
        }
        // Both ends of the curve from a tip to the lowest point next to it aim for this corner, which is close to the middle line of the spike.
        let side = valley * tan(half) * 0.8, x = valley * sin(half) - side * cos(half), y = valley * cos(half) + side * sin(half)
        p.move(to: at(0, 1))
        for i in 0..<n {
            let tip = Double(i) * 2 * half, low = tip + half, next = low + half
            p.addCurve(to: at(low, valley), control1: at(tip, 1 - (1 - y) * 0.55, x * 0.55), control2: at(low, valley, -side * 0.9))
            p.addCurve(to: at(next, 1), control1: at(low, valley, side * 0.9), control2: at(next, 1 - (1 - y) * 0.55, -x * 0.55))
        }
        p.closeSubpath()
        return p
    }

    /// Fills its box. It begins at the notch.
    private static func heart(_ w: Double, _ h: Double) -> CGPath {
        let p = CGMutablePath()
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * w, y: y * h) }
        p.move(to: at(0.5, 0.165))
        p.addCurve(to: at(0.72, 0), control1: at(0.556, 0.072), control2: at(0.625, 0))
        p.addCurve(to: at(1, 0.33), control1: at(0.885, 0), control2: at(1, 0.14))
        p.addCurve(to: at(0.5, 1), control1: at(1, 0.6), control2: at(0.755, 0.835))
        p.addCurve(to: at(0, 0.33), control1: at(0.245, 0.835), control2: at(0, 0.6))
        p.addCurve(to: at(0.28, 0), control1: at(0, 0.14), control2: at(0.115, 0))
        p.addCurve(to: at(0.5, 0.165), control1: at(0.375, 0), control2: at(0.444, 0.072))
        p.closeSubpath()
        return p
    }

    /// A box with a tail at its lower left, all inside the size. It begins at the tail's tip.
    private static func bubble(_ w: Double, _ h: Double, _ round: Double) -> CGPath {
        let p = CGMutablePath(), tail = min(h * 0.2, w * 0.25), bottom = h - tail, r = min(round, w / 2, bottom / 2)
        let left = max(w * 0.2, r * 0.7), right = min(left + tail * 1.15, w - r * 0.3), tip = left - tail * 0.12
        /// How far down the box reaches at x, and the angle of the corner there.
        func low(_ x: Double) -> (y: Double, angle: Double) {
            let d = x < r ? r - x : max(0, x - (w - r))
            let a = r > 0 ? acos((d / r).clamped(0, 1)) : .pi / 2
            return (bottom - r + r * sin(a), x < r ? .pi - a : a)
        }
        let (a, b) = (low(left), low(right))
        p.move(to: CGPoint(x: tip, y: h))
        p.addQuadCurve(to: CGPoint(x: left, y: a.y), control: CGPoint(x: left, y: h - tail * 0.5))
        if r > 0 {
            if left > r { p.addLine(to: CGPoint(x: r, y: bottom)) }
            p.addArc(center: CGPoint(x: r, y: bottom - r), radius: r, startAngle: max(a.angle, .pi / 2), endAngle: .pi, clockwise: false)
            p.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: .pi, endAngle: 1.5 * .pi, clockwise: false)
            p.addArc(center: CGPoint(x: w - r, y: r), radius: r, startAngle: 1.5 * .pi, endAngle: 2 * .pi, clockwise: false)
            p.addArc(center: CGPoint(x: w - r, y: bottom - r), radius: r, startAngle: 0, endAngle: min(b.angle, .pi / 2), clockwise: false)
        } else {
            for c in [CGPoint(x: 0, y: bottom), .zero, CGPoint(x: w, y: 0), CGPoint(x: w, y: bottom)] { p.addLine(to: c) }
        }
        p.addLine(to: CGPoint(x: right, y: b.y))
        p.addQuadCurve(to: CGPoint(x: tip, y: h), control: CGPoint(x: left + (right - left) * 0.45, y: h - tail * 0.3))
        p.closeSubpath()
        return p
    }

    // MARK: Arrows

    /// The thickest line an arrow of this width can have and still look like one.
    static func thickest(_ width: Double) -> Double { width / 4.4 }

    /// An arrow's line and its solid head. The head sits where the drawn part ends and is as large as the line is thick:
    /// open and rounded with round ends, solid and sharp with flat ones. While there is no room for all of it, the whole arrow is smaller.
    static func arrow(_ m: PathMeter, _ pen: PathMeter.Pen) -> (lines: [PathMeter.Stroke], head: CGPath?) {
        let s = min(pen.from, pen.to).clamped(0, 1), e = max(pen.from, pen.to).clamped(0, 1), whole = s <= 0 && e >= 1
        guard let shaft = m.contours.first?.pieces.first, pen.width > 0, e - s > 1e-9 else { return ([], nil) }
        // What runs out at the end comes in at the start, head first. A whole arrow keeps its head at the end, only its dashes move.
        let l = shaft.length, shift = whole ? 0 : pen.offset - pen.offset.rounded(.down), end = e + shift
        let front = end > 1 + 1e-9 ? end - 1 : end, seen = min(e - s, front) * l
        let along = shaft.leaving, aside = Vec2(-along.y, along.x), tip = shaft.a + along * (front * l)
        var pen = pen
        pen.width *= min(1, seen / (pen.width * (pen.round ? 3.4 : 4.4)))
        func at(_ back: Double, _ side: Double) -> CGPoint {
            let p = tip - along * (back * pen.width) + aside * (side * pen.width)
            return CGPoint(x: p.x, y: p.y)
        }
        let head = CGMutablePath()
        if pen.round {
            head.addLines(between: [at(2.5, -2.5), at(0, 0), at(2.5, 2.5)])
            return (m.strokes(pen) + [PathMeter.Stroke(head, pen.width)], nil)
        }
        head.addLines(between: [at(3.3, -1.95), at(0, 0), at(3.3, 1.95)])
        head.closeSubpath()
        // The line ends inside the head.
        let hidden = 1.6 * pen.width, all = l - 1.6 * min(pen.width, l / 4.4)
        guard shift == 0 else {
            pen.to = e - hidden / l
            pen.from = s
            return (m.strokes(pen), head)
        }
        let short = CGMutablePath(), last = shaft.a + along * all
        short.addLines(between: [CGPoint(x: shaft.a.x, y: shaft.a.y), CGPoint(x: last.x, y: last.y)])
        pen.from = s * l / all
        pen.to = whole ? 1 : min(1, (e * l - hidden) / all)
        return (PathMeter(short).strokes(pen), head)
    }
}
