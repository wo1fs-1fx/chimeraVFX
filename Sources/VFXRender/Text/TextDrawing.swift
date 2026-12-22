import CoreGraphics
import CoreText
import Foundation
import Metal
import VFXCore

/// Draws text clips. (First version: one style, no animator.)
public enum TextDrawing {
    /// The size of the text block in composition pixels.
    public static func size(_ v: ParamValues) -> Vec2 {
        let l = lines(v, 1)
        let w = l.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
        return Vec2(max(1, w), max(1, Double(l.count) * v["size"] * v["leading"] / 100))
    }

    private static func lines(_ v: ParamValues, _ k: Double) -> [CTLine] {
        let f = Fonts.font(v.text("font"), size: v["size"] * k, weight: v["weight"], width: v["width"], italic: v.bool("italic"))
        let a: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): f, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Drawing.color(v.color("color"))]
        return v.text("text").components(separatedBy: "\n").map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: a)) }
    }

    static func picture(_ v: ParamValues, size: Vec2, density d: Double, _ ctx: FrameContext) throws -> Picture {
        let margin = Int((v["size"] * 0.3 * d).rounded(.up)), w = max(1, Int((size.x * d).rounded())), h = max(1, Int((size.y * d).rounded()))
        guard let c = Drawing.canvas(w + 2 * margin, h + 2 * margin) else { throw CommandError("The text is too large to draw.") }
        let step = v["size"] * v["leading"] / 100 * d
        for (i, l) in lines(v, d).enumerated() {
            var up: CGFloat = 0, down: CGFloat = 0
            let lw = CTLineGetTypographicBounds(l, &up, &down, nil)
            let x = v.text("align") == "left" ? 0 : (v.text("align") == "right" ? Double(w) - lw : (Double(w) - lw) / 2)
            c.textPosition = CGPoint(x: Double(margin) + x, y: Double(margin) + step * Double(i) + (step - Double(up + down)) / 2 + Double(up))
            CTLineDraw(l, c)
        }
        guard let t = Drawing.texture(c, ctx.engine.gpu.device) else { throw CommandError("The text could not be drawn.") }
        return Picture(tex: Tex(t), width: w, height: h, margin: margin, scale: d)
    }
}
