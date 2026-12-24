import EditCore
import Foundation
import simd

/// Draws one tool of a look: a picture in linear light goes in, a new one comes out.
typealias LookTool = @Sendable (LookPainter, Tex, LookNumbers, UInt32) -> Tex

/// The tools of ChimeraFX that look at where a pixel is or at its neighbors, as shaders.
/// The numbers are ChimeraFX's own; where they come from is explained in its engine.
enum LookTools {
    static let all: [String: LookTool] = [
        "vignette": vignette, "spotExposure": spot, "gradient": gradient, "lightLeak": leak, "letterbox": bars,
        "chromaticAberration": fringe, "lensDistortion": bend,
        "halation": halation, "glow": glow, "diffusion": diffusion, "starFilter": stars, "shutterStreak": streaks, "grain": grain,
        "edgeSoftness": edges, "swingTilt": tilt, "clarity": clarity, "skinSmooth": skin, "sharpen": sharpen,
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

    // MARK: Blurs

    /// Half of a bell curve sampled at whole pixels, its middle first. All of it adds up to 1.
    static func bell(_ sigma: Double, reach: Int) -> [Double] {
        let k: [Double] = (0...max(1, reach)).map { i in exp(-Double(i * i) / (2 * sigma * sigma)) }
        let sum = k[0] + 2 * k.dropFirst().reduce(0, +)
        return k.map { $0 / sum }
    }

    /// The widths of three running averages in a row that make ChimeraFX's bell curve for wider blurs.
    /// (After Ivan Kutskir's boxesForGauss, MIT license: see THIRD-PARTY.txt.)
    private static func boxes(_ sigma: Double) -> [Int] {
        let v: Double = 12 * sigma * sigma
        var low = (v / 3 + 1).squareRoot().rounded(.down)
        if low.truncatingRemainder(dividingBy: 2) == 0 { low -= 1 }
        let rest: Double = v - 3 * low * low - 12 * low - 9
        let small = Int((rest / (-4 * low - 4) + 0.5).rounded(.down))
        return (0..<3).map { Int(low) + ($0 < small ? 0 : 2) }
    }

    /// Blurs both ways with half a kernel.
    static func blur(_ l: LookPainter, _ t: Tex, _ half: [Double], mirrored: Bool = false) -> Tex {
        // Neighbors are read two at a time, from the point between them.
        var w = [SIMD2<Float>(0, Float(half[0]))]
        for i in stride(from: 1, to: half.count, by: 2) {
            let a = half[i], b = i + 1 < half.count ? half[i + 1] : 0
            if a + b > 1e-9 { w.append(SIMD2(Float(Double(i) + b / (a + b)), Float(a + b))) }
        }
        let format = t.mtl.pixelFormat, edge: Float = mirrored ? 1 : 0
        let across = l.pass("look_blur", [t], [1, 0, Float(w.count), edge], weights: w, format)
        return l.pass("look_blur", [across], [0, 1, Float(w.count), edge], weights: w, format)
    }

    /// A blur of any width. Wide ones are made on a smaller copy, and stay that small.
    private static func soften(_ l: LookPainter, _ t: Tex, _ sigma: Double) -> Tex {
        var t = t, s = sigma
        while s > 8, t.width > 8, t.height > 8 {
            t = l.pass("look_quarter", [t], width: (t.width + 1) / 2, height: (t.height + 1) / 2, t.mtl.pixelFormat)
            s = max(0, s * s / 4 - 0.0625).squareRoot()
        }
        guard s > 0.3 else { return t }
        if s < 2.5 { return blur(l, t, bell(s, reach: Int((3 * s).rounded(.up)))) }
        return boxes(s).reduce(t) { blur(l, $0, [Double](repeating: 1 / Double($1), count: $1 / 2 + 1)) }
    }

    /// Several blurs of one picture added up: a bright core with a wide, faint skirt, like light in a lens.
    /// `shrunk`: the picture is a smaller copy already.
    private static func octaves(_ l: LookPainter, _ t: Tex, _ blurs: [(sigma: Double, weight: Double)], shrunk: Bool) -> Tex {
        var plan: [(level: Int, sigma: Double, weight: Double)] = []
        for b in blurs where b.weight > 0 {
            var s = b.sigma, w = t.width, h = t.height, level = 0
            while s > 3, w > 8, h > 8 { s /= 2; w = (w + 1) / 2; h = (h + 1) / 2; level += 1 }
            // Going down and up again blurs a little by itself.
            var already = shrunk ? 1.0 / 3 : 0
            for _ in 0..<level { already = already / 4 + 0.1875 + 1.0 / 6 }
            plan.append((level, max(0, s * s - already).squareRoot(), b.weight))
        }
        var levels = [t]
        for _ in 0..<(plan.map(\.level).max() ?? 0) {
            let u = levels[levels.count - 1]
            levels.append(l.pass("look_tent", [u], [2], width: (u.width + 1) / 2, height: (u.height + 1) / 2))
        }
        var sum: Tex?
        for (i, level) in levels.enumerated().reversed() {
            var below = sum, first = true
            for p in plan where p.level == i {
                let soft = p.sigma > 0.35 ? blur(l, level, bell(p.sigma, reach: Int((4 * p.sigma).rounded(.up)))) : level
                if first { sum = l.pass("look_octave", [soft, below ?? soft], [Float(p.weight), below == nil ? 0 : 1]); first = false; below = nil }
                else if let s = sum { sum = l.pass("look_sum", [s, soft], [Float(p.weight)]) }
            }
            if first, let b = below { sum = l.pass("look_octave", [level, b], [0, 1]) }
        }
        return sum ?? t
    }

    // MARK: Light that spreads

    @Sendable private static func halation(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let threshold = pow((p["threshold"] + 0.055) / 1.055, 2.4), sigma = max(0.5, p["size"] * l.unit)
        let hot = l.pass("look_hot", [t], floats(threshold, threshold + max(0.02, threshold / 2)), .r16Float)
        let c = p.color("tint"), y = simd_dot(c, SIMD3(0.2126, 0.7152, 0.0722)), k = c / (y > 0 ? y : 1) * p["intensity"]
        return l.pass("look_halation", [t, hot, soften(l, hot, sigma), soften(l, hot, sigma * 3.5)], floats(k.x, k.y, k.z))
    }

    /// A threshold with a soft start, in linear light: where it starts, where it is over, and the middle.
    private static func threshold(_ at: Double, soft: Double) -> [Double] {
        func linear(_ d: Double) -> Double { d <= 0.04045 ? max(0, d) / 12.92 : pow((d + 0.055) / 1.055, 2.4) }
        let a = linear(at - soft), b = linear(at + soft)
        return [a, b, (a + b) / 2]
    }

    /// The halo around what is bright, and how many times smaller its picture is.
    private static func halo(_ l: LookPainter, _ t: Tex, _ bright: [Double], _ sigma: Double, _ weights: [Double]) -> (Tex, Int) {
        var level = 0
        while sigma / 4 / Double(2 << level) >= 2.5, t.width >> (level + 1) >= 8, t.height >> (level + 1) >= 8 { level += 1 }
        if level == 0, t.width * t.height > 4_000_000 { level = 1 }
        let s = 1 << level
        var light = l.pass("look_bright", [t], bright.map(Float.init))
        if s > 1 { light = l.pass("look_tent", [light], [Float(s)], width: (t.width + s - 1) / s, height: (t.height + s - 1) / s) }
        let k = 1 / Double(s)
        return (octaves(l, light, [(sigma / 4 * k, weights[0]), (sigma / 2 * k, weights[1]), (sigma * k, weights[2])], shrunk: s > 1), s)
    }

    @Sendable private static func glow(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let (h, s) = halo(l, t, threshold(p["threshold"], soft: p["knee"]) + [0, 0, 0], p["size"] * l.unit, [0.3, 0.3, 0.4])
        let k = gains(p.color("tint"), 4) * p["intensity"]
        return l.pass("look_halo", [t, h], floats(k.x, k.y, k.z, Double(s)))
    }

    @Sendable private static func diffusion(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        // How much each kind of filter prefers highlights, how far its light goes, what clipped lights add, and how much is lost to the picture.
        let kinds: [String: (from: Double, span: Double, weights: [Double], extra: Double, loss: Double)] = [
            "mist": (0, 6, [0.25, 0.3, 0.45], 1.5, 0.6), "black": (2, 6, [0.45, 0.35, 0.2], 1.5, 0.8), "soft": (0, 2, [0.55, 0.3, 0.15], 0, 1),
        ]
        guard let kind = kinds[p.word("mode")] ?? kinds["mist"] else { return t }
        let strength = p["strength"], prefer = kind.from + kind.span * p["highlights"], lost = strength * kind.loss
        let (h, s) = halo(l, t, [0, 0, 0, prefer, kind.extra, 1], p["size"] * l.unit, kind.weights)
        // What stays of a tone rises up to some point; brighter tones up to white would fall again, and are held there.
        func stays(_ b: Double) -> Double {
            let shown = b <= 0.0031308 ? b * 12.92 : 1.055 * pow(b, 1 / 2.4) - 0.055
            return b * (1 - lost * (b >= 1 || prefer <= 0 ? 1 : pow(shown, prefer)))
        }
        var peak = 0.0, at = 0.0
        for i in 1...512 { let b = pow(Double(i) / 512, 2), v = stays(b); if v > peak { peak = v; at = b } }
        let k = gains(p.color("tint"), 4) * strength
        return l.pass("look_diffusion", [t, h], floats(k.x, k.y, k.z, Double(s), lost, prefer, at, peak))
    }

    /// Long thin arms of light through every small light. `arms`: angles in degrees, and whether each has a second one across it.
    private static func rays(_ l: LookPainter, _ t: Tex, _ threshold: [Double], gray: Bool, arms: [(angle: Double, crossed: Bool)], profile: [(decay: Double, level: Double)], length: Double, soft: Double) -> (Tex, Int) {
        var level = 0
        while Double(t.width * t.height) / pow(4, Double(level)) > 2.2e6, t.width >> (level + 1) >= 4, t.height >> (level + 1) >= 4 { level += 1 }
        let s = 1 << level, unit = l.unit / Double(s)
        var light = l.pass("look_bright", [t], floats(threshold[0], threshold[1], threshold[2], 0, 0, gray ? 3 : 2))
        if s > 1 { light = l.pass("look_tent", [light], [Float(s)], width: (t.width + s - 1) / s, height: (t.height + s - 1) / s) }
        light = l.pass("look_cores", [light, soften(l, light, 0.08 * unit)])

        // What an arm adds to the next pixel, from a curve that is averaged over each pixel: as bright at any size.
        var middle = 0.0, fades: [Double] = []
        for (decay, height) in profile {
            let reach = decay * length * unit, a = height / unit
            guard reach > 1e-3 else { fades += [0, 0]; middle += 2 * a * max(0, reach); continue }
            let e = exp(-0.5 / reach)
            fades += [e * e, a * reach * (e - e * e * e)]
            middle += 2 * a * reach * (1 - e)
        }
        var sum: Tex?
        for arm in arms {
            let r = arm.angle * .pi / 180, c = abs(cos(r)) < 1e-9 ? 0 : cos(r), n = abs(sin(r)) < 1e-9 ? 0 : sin(r)
            let w = Double(light.width), h = Double(light.height)
            let wide: Double = w * abs(c) + h * abs(n), high: Double = w * abs(n) + h * abs(c)
            let gw = Int((wide - 1e-6).rounded(.up)) + 4, gh = Int((high - 1e-6).rounded(.up)) + 4
            let turn = floats(c, n, w, h, Double(gw), Double(gh))
            let grid = l.pass("look_turn", [light], turn, width: gw, height: gh)
            func along(_ down: Bool) -> Tex {
                let two = l.kernel("look_arms", [grid], outputs: 2, floats(down ? 1 : 0) + fades.map(Float.init), threads: down ? gw : gh)
                return l.pass("look_gather", [grid] + two, floats(middle))
            }
            var rows = along(false)
            if soft * unit > 0.35 {
                let k = bell(soft * unit, reach: Int((2.5 * soft * unit).rounded(.up)))
                rows = l.pass("look_blur", [rows], [0, 1, Float(k.count), 0], weights: k.enumerated().map { SIMD2(Float($0.offset), Float($0.element)) })
            }
            let columns = arm.crossed ? along(true) : rows
            sum = l.pass("look_return", [rows, columns, sum ?? light], turn + [arm.crossed ? 1 : 0, sum == nil ? 0 : 1], width: light.width, height: light.height)
        }
        return (sum ?? light, s)
    }

    @Sendable private static func stars(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let a = p["angle"], arms: [(Double, Bool)]
        switch p.word("points") {
        case "6": arms = [(a, false), (a + 60, false), (a + 120, false)]
        case "8": arms = [(a, true), (a + 45, true)]
        default: arms = [(a, true)]
        }
        let (r, s) = rays(l, t, threshold(p["threshold"], soft: 0.05), gray: false, arms: arms, profile: [(0.08, 65), (0.33, 14)], length: p["length"], soft: 0)
        let k = gains(p.color("tint"), 4) * p["intensity"]
        return l.pass("look_halo", [t, r], floats(k.x, k.y, k.z, Double(s)))
    }

    @Sendable private static func streaks(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let (r, s) = rays(l, t, threshold(p["threshold"], soft: 0.05), gray: true, arms: [(p["angle"], false)], profile: [(0.05, 30), (0.3, 6)], length: p["length"], soft: 0.002)
        let k = gains(p.color("tint"), 4) * p["intensity"]
        return l.pass("look_halo", [t, r], floats(k.x, k.y, k.z, Double(s)))
    }

    // MARK: Grain

    /// ChimeraFX's way of mixing bits, so its grain is the same here.
    static func mixed(_ v: UInt32) -> UInt32 {
        var x = v
        x ^= x >> 16; x &*= 0x7feb352d; x ^= x >> 15; x &*= 0x846ca68b; x ^= x >> 16
        return x
    }

    /// How much of a grain falls on a pixel that starts at `a` and is `b` wide, both in grains, for the grain at `i`.
    private static func share(_ a: Double, _ b: Double, _ i: Double) -> Double {
        func below(_ z: Double) -> Double {
            let d = abs(z), v: Double
            if d >= 2 { v = 1 } else if d >= 1 { v = 1 - pow(2 - d, 4) / 24 } else { v = 0.5 + (4 * d - 2 * d * d * d + 0.75 * d * d * d * d) / 6 }
            return z < 0 ? 1 - v : v
        }
        if b >= 1e-4 { return (below(a + b - i) - below(a - i)) / b }
        let d = abs(a + b / 2 - i)
        return d < 1 ? (4 - 6 * d * d + 3 * d * d * d) / 6 : (d < 2 ? pow(2 - d, 3) / 6 : 0)
    }

    /// How strong grain is when `b` grains share a pixel, and how alike neighboring pixels are.
    private static func strength(_ b: Double) -> (own: Double, neighbor: Double) {
        var own = 0.0, neighbor = 0.0
        for k in 0..<96 {
            let a = (Double(k) + 0.5) / 96
            for i in Int(a.rounded(.down)) - 3...Int((a + 2 * b).rounded(.down)) + 3 {
                let w = share(a, b, Double(i))
                own += w * w
                neighbor += w * share(a + b, b, Double(i))
            }
        }
        return (own / 96, neighbor / 96)
    }
    private static let whole = strength(0).own

    @Sendable private static func grain(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        guard p["amount"] > 0 else { return t }
        // Every frame of a video gets its own grain; the first has the one ChimeraFX shows.
        let start = mixed(l.frame == 0 ? seed : mixed(seed &+ UInt32(truncatingIfNeeded: l.frame) &* 0x9e3779b9))
        let color = p["color"].clamped(0, 1), width = l.pic.width, height = l.pic.height
        func layer(_ size: Double, _ seeds: [UInt32]) -> (Tex, [Float]) {
            let per = 1 / size
            var share = 0.0, level = 1.0, w = width + 2, h = height + 2
            if per > 1 {
                // Finer than a pixel: plain noise, as strong and as soft as the grain would be when seen from this far.
                let b = min(per, 32), s = strength(b)
                let alike = (s.neighbor / s.own * (b / per)).clamped(0, 0.6)
                share = alike > 1e-6 ? (1 - (1 - 2 * alike * alike).squareRoot()) / (2 * alike) : 0
                level = s.own / whole * (b / per) / (1 + 2 * share * share)
            } else {
                w = Int(Double(width - 1) * per) + 6
                h = Int(Double(height - 1) * per) + 6
            }
            return (l.pass("look_nodes", [], seeds.map { Float(bitPattern: $0) }, width: w, height: h), floats(per, share, level, whole))
        }
        let size = max(1e-3, p["size"] / 2000 * Double(height) * 0.62)
        let clumps = layer(size, (1...3).map { mixed(start &+ UInt32($0) &* 0x632be5ab) })
        let fine = mixed(start ^ 0x2545f491)
        let grains = layer(size / 2, [fine, fine, fine])
        let tones = ["film", "flat", "shadows", "highlights"].firstIndex(of: p.word("response")) ?? 0
        return l.pass("look_grain", [t, clumps.0, grains.0], floats(p["amount"] * 0.12, color, Double(tones), 0) + clumps.1 + grains.1)
    }

    // MARK: Lens softness

    /// A bell curve as narrow as asked for even below a pixel, where sampling it would make it wider.
    private static func narrow(_ sigma: Double) -> [Double] {
        if sigma >= 0.8 { return bell(sigma, reach: Int((3 * sigma).rounded(.up))) }
        var low = 0.05, high = 1.2
        for _ in 0..<40 {
            let middle = (low + high) / 2
            let spread = bell(middle, reach: 3).enumerated().reduce(0.0) { $0 + 2 * Double($1.offset * $1.offset) * $1.element }
            if spread < sigma * sigma { low = middle } else { high = middle }
        }
        return bell((low + high) / 2, reach: 3)
    }

    /// A blur that is `amount` (of the unit) at most and differs from place to place, mixed from a few ready-made ones.
    private static func softened(_ l: LookPainter, _ t: Tex, _ amount: Double, _ place: [Float]) -> Tex {
        let widest = amount * l.unit, full = widest / l.pic.scale
        guard full >= 0.3 else { return t }
        var sigmas = [widest], next = full / 2
        while sigmas.count < 6, next >= 3 { sigmas.insert(sigmas[0] / 2, at: 0); next /= 2 }
        var sizes = [l.pass("look_premul", [t])], soft: [Tex] = [], each: [Float] = []
        for (i, sigma) in sigmas.enumerated() {
            func level(_ least: Double) -> Int {
                var j = 0
                while sigma / Double(1 << (j + 1)) >= least, t.width >> (j + 1) >= 4, t.height >> (j + 1) >= 4 { j += 1 }
                return j
            }
            var j = level(1.25)
            if i == sigmas.count - 1, j > 0 { j = max(1, level(2)) }
            while sizes.count <= j { let u = sizes[sizes.count - 1]; sizes.append(l.pass("look_down", [u], width: (u.width + 1) / 2, height: (u.height + 1) / 2)) }
            // Making it smaller, and reading it back smoothly, has blurred it a little already.
            let s = sigma / Double(1 << j), already = 0.25 * (1 - pow(4, -Double(j))) + (j > 0 ? 1.0 / 6 : 0)
            let rest = max(0, s * s - already).squareRoot()
            soft.append(rest > 0.05 ? blur(l, sizes[j], narrow(rest), mirrored: true) : sizes[j])
            each += [Float(1 << j), Float(sigma / widest)]
        }
        while soft.count < 6 { soft.append(soft[0]) }
        return l.pass("look_lens", [t] + soft, [Float(sigmas.count)] + place + each)
    }

    @Sendable private static func edges(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let c = p.point("center")
        return softened(l, t, p["amount"], floats(0, c.x, c.y, p["size"], p["softness"], p["roundness"], 0))
    }

    @Sendable private static func tilt(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let c = p.point("center"), a = p["angle"] * .pi / 180, sharp = max(0, p["focus"])
        return softened(l, t, p["blur"], floats(1, c.x, c.y, sin(a), cos(a), sharp, sharp + max(1e-4, p["falloff"])))
    }

    // MARK: Detail

    /// Half of a bell curve averaged over each pixel.
    private static func averaged(_ sigma: Double) -> [Double] {
        let s = max(1e-3, sigma), k = 1 / (2.0.squareRoot() * s)
        let reach = max(1, Int((3 * s + 0.5).rounded(.up)))
        let half: [Double] = (0...reach).map { i in
            let from = erf((Double(i) - 0.5) * k), to = erf((Double(i) + 0.5) * k)
            return (to - from) / 2
        }
        let sum = half[0] + 2 * half.dropFirst().reduce(0, +)
        return half.map { $0 / sum }
    }

    /// Averages of blocks of `s` pixels a side, made in steps of at most 4.
    private static func blocks(_ l: LookPainter, _ shader: String, _ inputs: [Tex], _ s: Int) -> Tex {
        let w = inputs[0].width, h = inputs[0].height
        var side = min(s, 4)
        var t = l.pass(shader, inputs, [Float(side)], width: (w + side - 1) / side, height: (h + side - 1) / side, .rgba32Float)
        while side < s {
            let n = min(s / side, 4), next = side * n
            t = l.pass("look_join", [t], [Float(side), Float(n), Float(w), Float(h)], width: (w + next - 1) / next, height: (h + next - 1) / next, .rgba32Float)
            side = next
        }
        return t
    }

    /// The edge-aware blur behind clarity and skin smoothing: a line for each block of pixels, and the size of the blocks.
    private static func lines(_ l: LookPainter, _ t: Tex, _ tones: Tex, sigma: Double, edge: Double, extra: ((Int) -> Tex)?) -> (Tex, Int) {
        var s = 1
        while sigma >= 2.5 * Double(s), t.width >= 16 * s, t.height >= 16 * s { s *= 2 }
        if s == 1, t.width * t.height > 1 << 22 { s = 2 }
        let k = averaged(sigma / Double(s)), w = k.enumerated().map { SIMD2<Float>(Float($0.offset), Float($0.element)) }
        func blurred(_ u: Tex) -> Tex {
            let across = l.pass("look_exact", [u], [1, 0, Float(k.count)], weights: w, .rgba32Float)
            return l.pass("look_exact", [across], [0, 1, Float(k.count)], weights: w, .rgba32Float)
        }
        let means = blurred(blocks(l, "look_blocks", [tones, t], s)), more = extra?(s)
        return (blurred(l.pass("look_lines", [means, more ?? means], [Float(edge), more == nil ? 0 : 1], .rgba32Float)), s)
    }

    @Sendable private static func clarity(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        let amount = p["amount"]
        guard amount != 0 else { return t }
        // On a small preview the picture is smooth already.
        let near = 0.25 * pow(min(1, l.pic.scale), 2)
        let tones = l.pass("look_tone", [t], floats(near), .r32Float)
        let (q, s) = lines(l, t, tones, sigma: p["radius"] * l.unit, edge: amount > 0 ? 0.25 : 0.06, extra: nil)
        return l.pass("look_clarity", [t, tones, q], floats(Double(s), amount * (amount > 0 ? 2 : 1), amount > 0 ? 0 : -amount / 2, p["midtones"]))
    }

    @Sendable private static func skin(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        guard p["amount"] > 0 else { return t }
        let tones = l.pass("look_tone", [t], [0], .r32Float)
        let (q, s) = lines(l, t, tones, sigma: p["detail"] * l.unit, edge: 0.06) { s in
            l.pass("look_skin", [blocks(l, "look_colors", [t], s)], floats(p["range"]), .r16Float)
        }
        return l.pass("look_smooth", [t, q], floats(Double(s), p["amount"]))
    }

    @Sendable private static func sharpen(_ l: LookPainter, _ t: Tex, _ p: LookNumbers, _ seed: UInt32) -> Tex {
        guard p["amount"] > 0 else { return t }
        // The radius is in pixels of the full-size picture. A smaller preview is made to look as sharp as that will.
        let scale = l.pic.scale, radius = p["radius"]
        var sigma = radius * scale, gain = 1.0, detail = 1.0
        if scale < 0.999 {
            sigma = max(sigma, 0.3)
            func passes(_ k: [Double], _ frequency: Double) -> Double {
                var kept = k[0]
                for i in 1..<k.count { kept += 2 * k[i] * cos(Double(i) * frequency) }
                return 1 - kept
            }
            let here = averaged(sigma), there = averaged(radius)
            gain = passes(there, 0.75 * .pi * scale) / passes(here, 0.75 * .pi)
            detail = (1 - there[0]) / (1 - here[0])
        }
        let root = l.pass("look_root", [t], [], .rg16Float)
        return l.pass("look_sharpen", [t, blur(l, root, averaged(sigma))], floats(p["amount"] * gain / detail, detail, p["threshold"]))
    }
}
