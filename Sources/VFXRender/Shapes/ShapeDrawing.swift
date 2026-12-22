import CoreGraphics
import Foundation
import Metal
import VFXCore

/// Draws shape clips. (First version: filled rectangles and ellipses.)
public enum ShapeDrawing {
    /// The size of the shape in composition pixels.
    public static func size(_ v: ParamValues) -> Vec2 { v.point("shapeSize") }

    static func picture(_ v: ParamValues, size: Vec2, density d: Double, _ ctx: FrameContext) throws -> Picture {
        let m = Int((v["strokeWidth"] * d).rounded(.up)) + 2, w = max(1, Int((size.x * d).rounded())), h = max(1, Int((size.y * d).rounded()))
        guard let c = Drawing.canvas(w + 2 * m, h + 2 * m) else { throw CommandError("The shape is too large to draw.") }
        let r = CGRect(x: m, y: m, width: w, height: h)
        c.setFillColor(Drawing.color(v.color("fill")))
        if v.text("shape") == "ellipse" { c.fillEllipse(in: r) } else { c.fill(r) }
        guard let t = Drawing.texture(c, ctx.engine.gpu.device) else { throw CommandError("The shape could not be drawn.") }
        return Picture(tex: Tex(t), width: w, height: h, margin: m, scale: d)
    }
}
