import CoreGraphics
import Foundation
import Metal
import VFXCore

/// Draws shape clips. All measures are composition pixels from the top left corner of the shape's box, y down.
public enum ShapeDrawing {
    /// The size of the shape's box. Outlines, which lie on the edge, reach over it by half their thickness.
    /// A line that was given no height is as high as it is thick.
    public static func size(_ v: ParamValues) -> Vec2 {
        let s = v.point("shapeSize"), w = s.x.isFinite ? max(0, s.x) : 0, h = s.y.isFinite ? max(0, s.y) : 0
        return ["line", "arrow"].contains(v.text("shape")) ? Vec2(w, max(h, thickness(v, Vec2(w, h)))) : Vec2(w, h)
    }

    /// The whole outline, whatever is trimmed: for a line or an arrow its middle line, for a ring both edges.
    public static func path(_ v: ParamValues) -> CGPath {
        let s = size(v), form = ShapeForm(v, size: s, line: thickness(v, s))
        return form.body ?? form.edge
    }

    /// Whether a point is on the shape, for clicks: on its fill or its outline, `slack` composition pixels around it included.
    public static func contains(_ v: ParamValues, _ p: CGPoint, slack: Double = 0) -> Bool {
        let s = size(v), look = Look(v, s)
        if let body = look.body, look.filled, body.contains(p) { return true }
        if let head = look.head, head.contains(p) { return true }
        let lines = look.lines.isEmpty && look.filled ? [PathMeter.Stroke(look.edge, 0)] : look.lines
        return lines.contains { l in
            l.width + slack > 0 && l.path.copy(strokingWithWidth: l.width + 2 * slack, lineCap: look.round ? .round : .butt, lineJoin: look.join, miterLimit: PathMeter.Stroke.limit).contains(p)
        }
    }

    /// How thick the outline is. Lines are never without: they would be invisible.
    private static func thickness(_ v: ParamValues, _ s: Vec2) -> Double {
        var t = v.within("strokeWidth", 0, 2000, 0)
        if t <= 0, ShapeForm.isLine(v) {
            let usual = max(2, max(s.x, s.y) * 0.02)
            t = s.y > 0 ? min(usual, s.y) : usual
        }
        return v.text("shape") == "arrow" ? min(t, ShapeForm.thickest(s.x)) : t
    }

    /// Everything there is to draw, with nothing left to decide.
    private struct Look {
        let body: CGPath?, edge: CGPath
        var head: CGPath?
        var lines: [PathMeter.Stroke] = []
        let round: Bool
        let join: CGLineJoin
        var filled = false
        var colors = InkColors()
        /// What it covers, in composition pixels.
        private(set) var bounds = CGRect.null

        init(_ v: ParamValues, _ s: Vec2, density: Vec2 = Vec2(1, 1)) {
            let line = ShapeForm.isLine(v), width = ShapeDrawing.thickness(v, s), form = ShapeForm(v, size: s, line: width)
            let fill = v.color("fill"), second = v.color("fill2"), stroke = v.color("stroke")
            body = form.body
            edge = form.edge
            round = v.bool("roundCaps")
            // The corners of an outline are pointed unless they are rounded on purpose; those of a line look like its ends.
            join = line && round ? .round : .miter
            if body != nil, fill.a > 0.001 || second.a > 0.001 {
                filled = true
                bounds = edge.boundingBoxOfPath
                colors.fill(fill, second, angle: v.within("fillAngle", -36_000, 36_000, 90), across: CGRect(x: 0, y: 0, width: s.x, height: s.y), density: density)
            }
            // A line without a color of its own takes the other one.
            let ink = line && stroke.a <= 0.001 ? fill : stroke
            guard width > 0, ink.a > 0.001 else { return }
            colors.line = InkColors.color(ink)
            let pen = PathMeter.Pen(width: width, round: round, pointed: join == .miter, from: v.within("trimStart", 0, 100, 0) / 100, to: v.within("trimEnd", 0, 100, 100) / 100,
                                    offset: v.within("trimOffset", -1e6, 1e6, 0) / 360, dash: v.within("dash", 0, 1e5, 0), gap: v.within("gap", 0, 1e5, 12))
            let meter = PathMeter(edge, corners: form.corners.isEmpty ? nil : form.corners)
            if v.text("shape") == "arrow" { (lines, head) = ShapeForm.arrow(meter, pen) } else { lines = meter.strokes(pen) }
            if let head { bounds = bounds.union(head.boundingBoxOfPath) }
            for l in lines { bounds = bounds.union(l.bounds) }
        }
    }

    static func picture(_ v: ParamValues, size: Vec2, density d: Double, _ ctx: FrameContext) throws -> Picture {
        let painter = try InkPainter.shared.get()
        let w = max(1, Int((size.x * d).rounded())), h = max(1, Int((size.y * d).rounded()))
        let density = Vec2(Double(w) / size.x, Double(h) / size.y), look = Look(v, size, density: density), b = look.bounds
        var out = 0.0
        if !b.isNull {
            out = max(-Double(b.minX) * density.x, -Double(b.minY) * density.y, Double(b.maxX) * density.x - Double(w), Double(b.maxY) * density.y - Double(h), 0) + 1
        }
        let margin = InkPainter.margin(out, w, h)
        let picture = Picture(tex: ctx.pool.take(w + 2 * margin, h + 2 * margin), width: w, height: h, margin: margin, scale: d)
        /// Composition pixels to those of the picture with its margin.
        func place(_ g: CGContext) {
            g.translateBy(x: CGFloat(margin), y: CGFloat(margin))
            g.scaleBy(x: density.x, y: density.y)
        }
        let masks = try painter.masks(w + 2 * margin, h + 2 * margin, [
            !look.filled ? nil : { g in
                place(g)
                if let p = look.body { g.addPath(p); g.fillPath() }
            },
            look.lines.isEmpty && look.head == nil ? nil : { g in
                place(g)
                g.setLineCap(look.round ? .round : .butt)
                g.setLineJoin(look.join)
                g.setMiterLimit(PathMeter.Stroke.limit)
                for l in look.lines {
                    g.setLineWidth(l.width)
                    g.addPath(l.path)
                    g.strokePath()
                    if let p = l.needles { g.addPath(p); g.fillPath() }
                }
                if let p = look.head { g.addPath(p); g.fillPath() }
            },
        ])
        painter.paint(fill: masks[0], line: masks[1], look.colors, into: picture, ctx)
        for m in masks { if let m { ctx.hold(m) } }
        return picture
    }
}
