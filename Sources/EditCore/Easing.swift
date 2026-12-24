import Foundation

/// A cubic Bézier from (0, 0) to (1, 1) with two handles, as in CSS and most motion tools.
public struct CubicEase: Hashable, Sendable {
    public var x1: Double, y1: Double, x2: Double, y2: Double
    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1.clamped(0, 1); self.y1 = y1; self.x2 = x2.clamped(0, 1); self.y2 = y2
    }

    public func callAsFunction(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let u = CubicEase.solve(x, x1, x2)
        return CubicEase.bezier(u, 0, y1, y2, 1)
    }

    public static func bezier(_ u: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        let v = 1 - u
        return v * v * v * a + 3 * v * v * u * b + 3 * v * u * u * c + u * u * u * d
    }

    public static func slope(_ u: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        let v = 1 - u
        return 3 * v * v * (b - a) + 6 * v * u * (c - b) + 3 * u * u * (d - c)
    }

    /// The curve parameter where x is reached (x1 and x2 in 0…1, so x never goes back).
    public static func solve(_ x: Double, _ x1: Double, _ x2: Double) -> Double {
        var u = x
        for _ in 0..<8 {
            let e = bezier(u, 0, x1, x2, 1) - x
            if abs(e) < 1e-7 { return u }
            let d = slope(u, 0, x1, x2, 1)
            if abs(d) < 1e-6 { break }
            u = (u - e / d).clamped(0, 1)
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            u = (lo + hi) / 2
            if bezier(u, 0, x1, x2, 1) < x { lo = u } else { hi = u }
        }
        return u
    }
}

/// A named way to get from one keyframe to the next.
public struct EaseCurve: Identifiable, Sendable {
    public enum Shape: Sendable {
        case linear
        case hold
        /// Shown and editable as handles in the graph editor.
        case bezier(CubicEase)
        /// Worked out by a function (bounce, elastic…): 0 → 0, 1 → 1.
        case function(@Sendable (Double) -> Double)
    }

    public let id: String
    public let name: String
    public let about: String
    public let shape: Shape

    public init(id: String, name: String, about: String = "", shape: Shape) { self.id = id; self.name = name; self.about = about; self.shape = shape }

    public func callAsFunction(_ x: Double) -> Double {
        switch shape {
        case .linear: return x.clamped(0, 1)
        case .hold: return x >= 1 ? 1 : 0
        case .bezier(let c): return c(x)
        case .function(let f): return x <= 0 ? 0 : (x >= 1 ? 1 : f(x))
        }
    }
}

/// The curves people pick from the ease menu and agents name in "ease".
public enum Easing {
    public static let all: [EaseCurve] = [
        .init(id: "linear", name: "Linear", about: "constant speed", shape: .linear),
        .init(id: "hold", name: "Hold", about: "stays, then jumps at the next keyframe", shape: .hold),
        .init(id: "easyEase", name: "Easy Ease", about: "slow start and slow stop (F9)", shape: .bezier(.init(1.0 / 3, 0, 2.0 / 3, 1))),
        .init(id: "easeIn", name: "Ease In", about: "starts slow, ends at full speed", shape: .bezier(.init(0.42, 0, 1, 1))),
        .init(id: "easeOut", name: "Ease Out", about: "starts at full speed, ends slow", shape: .bezier(.init(0, 0, 0.58, 1))),
        .init(id: "smooth", name: "Smooth", about: "softer than easy ease, stronger slow-down at both ends", shape: .bezier(.init(0.65, 0, 0.35, 1))),
        .init(id: "snappy", name: "Snappy", about: "quick launch, long soft landing", shape: .bezier(.init(0.16, 1, 0.3, 1))),
        .init(id: "whip", name: "Whip", about: "slow, then a very fast middle, then slow", shape: .bezier(.init(0.87, 0, 0.13, 1))),
        .init(id: "rush", name: "Rush", about: "creeps, then rushes into the end", shape: .bezier(.init(0.7, 0, 0.84, 0))),
        .init(id: "glide", name: "Glide", about: "gentle launch, long glide to a stop", shape: .bezier(.init(0.25, 0.1, 0.05, 1))),
        .init(id: "overshoot", name: "Overshoot", about: "goes a little past the end and settles back", shape: .bezier(.init(0.34, 1.56, 0.64, 1))),
        .init(id: "anticipate", name: "Anticipate", about: "pulls back first, then goes", shape: .bezier(.init(0.36, 0, 0.66, -0.56))),
        .init(id: "backInOut", name: "Pull and Overshoot", about: "pulls back first and goes past the end", shape: .bezier(.init(0.68, -0.6, 0.32, 1.6))),
        .init(id: "bounce", name: "Bounce", about: "lands and bounces a few times", shape: .function(bounce)),
        .init(id: "elastic", name: "Elastic", about: "springs past the end and wobbles to a stop", shape: .function(elastic)),
        .init(id: "spring", name: "Spring", about: "a soft spring: one clear overshoot, quick settle", shape: .function { spring($0) }),
        .init(id: "wobble", name: "Wobble", about: "a loose spring with several swings", shape: .function { spring($0, damping: 3.2, cycles: 3.5) }),
        .init(id: "steps", name: "Steps", about: "moves in six jumps, like stop motion", shape: .function { ($0 * 6 + 1e-4).rounded(.down) / 6 }),
        .init(id: "stutter", name: "Stutter", about: "moves, sticks, moves on: a glitchy start-stop", shape: .function(stutter)),
    ]

    /// The curves handles can't draw, the other way round: "bounceIn" bounces at the start. Keyframes that were reversed need them; the
    /// menu doesn't show them.
    private static let turned: [EaseCurve] = all.compactMap { e in
        guard case .function(let f) = e.shape else { return nil }
        return EaseCurve(id: e.id + "In", name: e.name + " In", about: e.about + ", backwards", shape: .function { 1 - f(1 - $0) })
    }

    /// The name of a keyframe's curve when it plays backwards.
    static func backwards(_ name: String) -> String {
        guard let c = named(name) else { return name }
        switch c.shape {
        case .function: return turned.contains { $0.id == c.id } ? String(c.id.dropLast(2)) : c.id + "In"
        case .bezier(let b): return CubicEase(1 - b.x2, 1 - b.y2, 1 - b.x1, 1 - b.y1).text
        case .linear, .hold: return name
        }
    }

    private static let byKey: [String: EaseCurve] = {
        var m: [String: EaseCurve] = [:]
        for e in all + turned { m[key(e.id)] = e; m[key(e.name)] = e }
        let more = [
            "ease": "easyEase", "easeinout": "easyEase", "inout": "easyEase", "f9": "easyEase", "default": "easyEase", "easyeaseinout": "easyEase", "sine": "easyEase",
            "in": "easeIn", "slowin": "easeIn", "accelerate": "easeIn", "quadin": "easeIn", "cubicin": "easeIn", "easyeaseout": "easeIn",
            "out": "easeOut", "slowout": "easeOut", "decelerate": "easeOut", "quadout": "easeOut", "cubicout": "easeOut", "easyeasein": "easeOut",
            "none": "linear", "constant": "linear", "step": "hold", "jump": "hold", "stepend": "hold", "cubicinout": "smooth", "quadinout": "smooth", "quintinout": "whip",
            "expo": "snappy", "expoout": "snappy", "easeoutexpo": "snappy", "quintout": "snappy", "quartout": "snappy", "circout": "snappy", "fast": "snappy", "punch": "snappy", "pop": "overshoot",
            "expoinout": "whip", "easeinoutexpo": "whip", "expoin": "rush", "easeinexpo": "rush", "quintin": "rush", "circin": "rush",
            "back": "overshoot", "backout": "overshoot", "easeoutback": "overshoot", "backin": "anticipate", "easeinback": "anticipate", "easeinoutback": "backInOut",
            "bounceout": "bounce", "easeoutbounce": "bounce", "elasticout": "elastic", "easeoutelastic": "elastic", "easeinbounce": "bounceIn", "easeinelastic": "elasticIn", "springy": "spring", "jelly": "wobble", "gentle": "glide",
        ]
        for (k, v) in more where m[k] == nil { m[k] = m[key(v)] }
        return m
    }()

    /// A name without what people write differently: "Ease In-Out" → "easeinout".
    public static func key(_ s: String) -> String {
        // (Nearly all of them are plain ASCII, and thousands are compared for one command.)
        var t = s
        let plain: String? = t.withUTF8 { u in
            guard u.allSatisfy({ $0 < 128 }) else { return nil }
            return String(unsafeUninitializedCapacity: u.count) { out in
                var n = 0
                for b in u {
                    switch b {
                    case 65...90: out[n] = b + 32; n += 1
                    case 97...122, 48...57: out[n] = b; n += 1
                    default: break
                    }
                }
                return n
            }
        }
        return plain ?? s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// A curve by id, name or common alias ("ease-in-out", "easeOutBack"), or "cubic-bezier(.2,.9,.1,1)" / ".2,.9,.1,1".
    public static func named(_ s: String) -> EaseCurve? {
        if let e = byKey[key(s)] { return e }
        let nums = s.lowercased().replacingOccurrences(of: "cubic-bezier", with: "").split(whereSeparator: { "(), []".contains($0) }).compactMap { Double($0) }
        guard nums.count == 4 else { return nil }
        return EaseCurve(id: "custom", name: "Custom", about: "", shape: .bezier(CubicEase(nums[0], nums[1], nums[2], nums[3])))
    }

    // MARK: The functions

    // bounce and elastic are Robert Penner's easing functions (MIT license): see Resources/THIRD-PARTY.txt.
    static let bounce: @Sendable (Double) -> Double = { x in
        let n = 7.5625, d = 2.75
        if x < 1 / d { return n * x * x }
        if x < 2 / d { let y = x - 1.5 / d; return n * y * y + 0.75 }
        if x < 2.5 / d { let y = x - 2.25 / d; return n * y * y + 0.9375 }
        let y = x - 2.625 / d
        return n * y * y + 0.984375
    }

    static let elastic: @Sendable (Double) -> Double = { x in
        pow(2, -10 * x) * sin((x * 10 - 0.75) * (2 * Double.pi / 3)) + 1
    }

    static func spring(_ x: Double, damping: Double = 6, cycles: Double = 1.6) -> Double {
        // Faded so it is exactly at rest at the end.
        let e = exp(-damping * x) * (1 - x * x * x)
        return 1 - e * cos(2 * .pi * cycles * x)
    }

    static let stutter: @Sendable (Double) -> Double = { x in
        let stops: [(Double, Double)] = [(0, 0), (0.12, 0.3), (0.34, 0.33), (0.44, 0.68), (0.7, 0.72), (0.82, 1.06), (1, 1)]
        for i in 1..<stops.count where x <= stops[i].0 {
            let (a, b) = (stops[i - 1], stops[i])
            return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
        }
        return 1
    }
}
