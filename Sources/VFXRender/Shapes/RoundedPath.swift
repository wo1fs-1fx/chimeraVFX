import CoreGraphics
import Foundation
import VFXCore

/// Outlines with rounded corners.
enum RoundedPath {
    /// A rectangle from its top left corner, clockwise.
    static func rectangle(_ r: CGRect, _ radius: Double) -> CGPath {
        let k = max(0, min(CGFloat(radius), r.width / 2, r.height / 2)), p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX + k, y: r.minY))
        for (corner, next) in [(CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)), (CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)),
                               (CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY)), (CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY))] {
            if k > 0 { p.addArc(tangent1End: corner, tangent2End: next, radius: k) } else { p.addLine(to: corner) }
        }
        p.closeSubpath()
        return p
    }

    /// A closed outline through these points. Where two corners have no room for the full radius they share what there is.
    /// It starts at the first point, or at the middle of its curve, so a line drawn on begins where one expects it.
    static func rounded(_ points: [Vec2], _ radius: Double) -> CGPath {
        let n = points.count, p = CGMutablePath()
        guard n > 2 else { return p }
        struct Arc { var from = Vec2.zero, to = Vec2.zero, center = Vec2.zero, radius = 0.0, start = 0.0, turn = 0.0 }
        func unit(_ v: Vec2) -> Vec2 { let l = v.length; return l > 1e-9 ? v * (1 / l) : .zero }
        // How far from each corner its curve begins.
        var half = [Double](repeating: 0, count: n), reach = half
        for i in 0..<n {
            let u = unit(points[(i + n - 1) % n] - points[i]), v = unit(points[(i + 1) % n] - points[i])
            half[i] = acos((u.x * v.x + u.y * v.y).clamped(-1, 1)) / 2
            let t = tan(half[i])
            reach[i] = radius > 0 && t > 1e-6 && half[i] < .pi / 2 - 1e-6 ? radius / t : 0
        }
        let fit = (0..<n).map { i -> Double in
            let need = reach[i] + reach[(i + 1) % n]
            return need > 1e-9 ? min(1, (points[(i + 1) % n] - points[i]).length / need) : 1
        }
        let arcs = (0..<n).map { i -> Arc in
            let u = unit(points[(i + n - 1) % n] - points[i]), v = unit(points[(i + 1) % n] - points[i]), d = reach[i] * min(fit[i], fit[(i + n - 1) % n])
            guard d > 1e-6 else { return Arc(from: points[i], to: points[i], center: points[i]) }
            let r = d * tan(half[i]), a = points[i] + u * d, c = points[i] + unit(u + v) * (r / sin(half[i]))
            let side = -(u.x * v.y - u.y * v.x)
            return Arc(from: a, to: points[i] + v * d, center: c, radius: r, start: atan2(a.y - c.y, a.x - c.x), turn: (side < 0 ? -1 : 1) * (.pi - 2 * half[i]))
        }
        func at(_ v: Vec2) -> CGPoint { CGPoint(x: v.x, y: v.y) }
        func bend(_ a: Arc, _ from: Double, _ to: Double) {
            guard a.radius > 0 else { p.addLine(to: at(a.center)); return }
            p.addRelativeArc(center: at(a.center), radius: a.radius, startAngle: a.start + a.turn * from, delta: a.turn * (to - from))
        }
        let first = arcs[0], mid = first.start + first.turn / 2
        p.move(to: first.radius > 0 ? CGPoint(x: first.center.x + cos(mid) * first.radius, y: first.center.y + sin(mid) * first.radius) : at(first.center))
        if first.radius > 0 { bend(first, 0.5, 1) }
        for a in arcs.dropFirst() { bend(a, 0, 1) }
        if first.radius > 0 { bend(first, 0, 0.5) }
        p.closeSubpath()
        return p
    }
}
