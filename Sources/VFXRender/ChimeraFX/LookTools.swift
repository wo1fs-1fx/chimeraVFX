import Foundation
import simd
import VFXCore

/// Draws one tool of a look: a picture in linear light goes in, a new one comes out.
typealias LookTool = @Sendable (LookPainter, Tex, LookNumbers, UInt32) throws -> Tex

/// The tools of ChimeraFX that look at where a pixel is or at its neighbors, as shaders.
/// The numbers are ChimeraFX's own; where they come from is explained in its engine.
enum LookTools {
    static let all: [String: LookTool] = [
        "vignette": vignette, "spotExposure": spot, "gradient": gradient, "lightLeak": leak, "letterbox": bars,
        "chromaticAberration": fringe, "lensDistortion": bend,
    ]

    private static func floats(_ v: Double...) -> [Float] { v.map(Float.init) }

    // MARK: Where a pixel is

    @Sendable private static func vignette(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let c = p.point("center"), k = p.color("color")
        return l.pass("look_ring", [t], floats(c.x, c.y, p["size"], p["softness"], p["roundness"], p["amount"], 0, k.x, k.y, k.z))
    }

    @Sendable private static func spot(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let c = p.point("center")
        return l.pass("look_ring", [t], floats(c.x, c.y, p["radius"], p["softness"], p["roundness"], p["stops"], p["outside"] > 0 ? 0 : 1, 0, 0, 0))
    }

    /// A color as a gain that keeps the brightness; strong colors are held back to `most`.
    static func gains(_ c: SIMD3<Double>, _ most: Double) -> SIMD3<Double> {
        let y = simd_dot(c, SIMD3(0.2126, 0.7152, 0.0722)), d = max(y, c.max() / most)
        return d > 1e-6 ? c / d : SIMD3(repeating: 1)
    }

    @Sendable private static func gradient(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let a = p["angle"] * .pi / 180, d = SIMD2(sin(a), -cos(a))
        let reach = 0.5 * (abs(d.x) * Double(l.pic.width) + abs(d.y) * Double(l.pic.height)) / l.unit
        let at = p["position"] * reach, soft = max(1e-4, p["softness"] * reach * 2)
        let mode = p.word("mode")
        let c: SIMD3<Double>
        if mode == "screen" { let s = RGBA(p.word("color")) ?? .white; c = SIMD3(s.r, s.g, s.b) } else { c = gains(p.color("color"), 2.5) }
        return l.pass("look_gradient", [t], floats(d.x, d.y, at - soft / 2, at + soft / 2, mode == "nd" ? 1 : (mode == "screen" ? 2 : 0), mode == "nd" ? p["stops"] : p["amount"], c.x, c.y, c.z))
    }

    @Sendable private static func leak(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let w = Double(l.pic.width), h = Double(l.pic.height), a = p["angle"] * .pi / 180, d = SIMD2(sin(a), -cos(a))
        // Where a ray from the middle meets the edge, moved along that edge.
        let reach = min(abs(d.x) > 1e-6 ? w / 2 / abs(d.x) : .infinity, abs(d.y) > 1e-6 ? h / 2 / abs(d.y) : .infinity)
        let slide = p["position"] * l.unit * 0.6
        let x = w / 2 + d.x * reach - d.y * slide, y = h / 2 + d.y * reach + d.x * slide
        let c = p.color("color"), e = p.color("color2")
        return l.pass("look_leak", [t], floats(x, y, max(1, p["size"] * l.unit), p["intensity"], c.x, c.y, c.z, e.x, e.y, e.z))
    }

    @Sendable private static func bars(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let w = Double(l.pic.width), h = Double(l.pic.height)
        // The bars end on whole pixels of the full-size picture, so a small preview shows exactly where they will be.
        let fw = max(1, (w / l.pic.scale).rounded()), fh = max(1, (h / l.pic.scale).rounded())
        let given = p.word("aspect") == "custom" ? p["custom"] : (Double(p.word("aspect")) ?? 2.39)
        let shape = given > 0 ? given : 2.39, now = fw / fh, off = p["offset"].clamped(-0.5, 0.5)
        guard abs(now - shape) > 1e-9 * shape, p["opacity"] > 0 else { return t }
        let c = RGBA(p.word("color")) ?? .black
        let from: Double, to: Double
        if now < shape {
            let band = fw / shape, top = (fh - band) * (0.5 - off)
            (from, to) = ((top + 0.5).rounded(.down) * h / fh, (top + band + 0.5).rounded(.down) * h / fh)
        } else {
            let band = fh * shape, left = (fw - band) * (0.5 + off)
            (from, to) = ((left + 0.5).rounded(.down) * w / fw, (left + band + 0.5).rounded(.down) * w / fw)
        }
        return l.pass("look_bars", [t], floats(from, to, now < shape ? 0 : 1, p["opacity"], c.r, c.g, c.b))
    }

    // MARK: The lens's geometry

    @Sendable private static func fringe(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let c = p.point("center")
        return l.pass("look_fringe", [t], floats(c.x * Double(l.pic.width), c.y * Double(l.pic.height), p["amount"] * 0.006, max(0.05, p["falloff"]), p["red"], p["green"], p["blue"]))
    }

    @Sendable private static func bend(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let amount = p["amount"].clamped(-1, 1), zoom = max(0.05, p["zoom"]), fits = p["autoScale"] > 0, k = 0.3 * abs(amount)
        guard amount != 0 || zoom != 1 else { return t }
        // How far out of the frame's middle the source of a point is, relative to the point.
        func bend(_ r2: Double) -> Double {
            if amount >= 0 { return 1 + k * r2 }
            let r = r2.squareRoot()
            var g = r / (1 + k * r2)
            for _ in 0..<8 { g -= (g + k * g * g * g - r) / (1 + 3 * k * g * g) }
            return r > 1e-9 ? g / r : 1
        }
        var scale = 1 / zoom
        if fits {
            // The largest picture that leaves no edge empty.
            let xe = 0.5 * Double(l.pic.width) / l.unit, ye = 0.5 * Double(l.pic.height) / l.unit
            var s = Double.infinity
            for i in 0...64 {
                let f = Double(i) / 64
                for (x, y) in [(f * xe, ye), (xe, f * ye)] {
                    let b = bend(x * x + y * y)
                    if x * b > 1e-12 { s = min(s, xe / (x * b)) }
                    if y * b > 1e-12 { s = min(s, ye / (y * b)) }
                }
            }
            if s.isFinite, s > 0 { scale = s / zoom }
        }
        let shrinks = scale * (amount >= 0 ? 1 + 3 * k : 1) > 1.007
        let half = shrinks ? l.pass("look_half", [t], width: (t.width + 1) / 2, height: (t.height + 1) / 2) : t
        return l.pass("look_bend", [t, half], floats(k, amount < 0 ? 1 : 0, scale, shrinks ? 1 : 0, fits && zoom >= 1 ? 0 : 1))
    }
}
