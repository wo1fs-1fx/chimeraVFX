import AppKit
import VFXCore

// What the graph draws, worked out once and kept until a property changes.

/// One line of the graph: a property, or one of its dimensions.
struct CurveID: Hashable { var prop: PropRef; var dim: Int }

/// The way from one keyframe to the next.
struct CurvePiece {
    /// Value over time, for each dimension. nil where a bent path moves it: then `motion` has the way.
    let value: [SegmentCurve?]
    /// What the speed graph shows and handles change: along the path, or for each dimension.
    let speed: [SegmentCurve]
    let motion: MotionPath?
    /// The lowest and highest value and speed of each of them.
    let valueReach: [ClosedRange<Double>]
    let speedReach: [ClosedRange<Double>]

    init(_ p: Prop, _ i: Int, dims: Int, path: Bool) {
        value = (0..<dims).map { p.component(i, $0, path: path) }
        speed = (0..<(path ? 1 : dims)).map { p.curve(i, $0, path: path) }
        let m = path ? MotionPath(p.keys[i], p.keys[i + 1]) : nil
        motion = m.flatMap { $0.isStraight ? nil : $0 }
        let along = speed[0], bent = motion
        valueReach = value.enumerated().map { d, c in
            if let c { return CurvePiece.reach(c) }
            let at = (0...32).compactMap { n in bent?.at(along.value(at: along.t0 + (along.t1 - along.t0) * Double(n) / 32)) }.map { d == 0 ? $0.x : $0.y }
            return (at.min() ?? 0)...(at.max() ?? 0)
        }
        speedReach = speed.map(CurvePiece.speeds)
    }

    /// How far a curve goes up and down between its keyframes, handles included as far as they stay close to it.
    private static func reach(_ c: SegmentCurve) -> ClosedRange<Double> {
        var lo = min(c.v0, c.v1), hi = max(c.v0, c.v1)
        if c.hold { return lo...hi }
        if let f = c.function {
            for n in 1..<48 { let v = c.v0 + (c.v1 - c.v0) * f(Double(n) / 48); lo = min(lo, v); hi = max(hi, v) }
            return lo...hi
        }
        // Where the curve is level.
        let p = c.v1 - 3 * c.h1.v + 3 * c.h0.v - c.v0, q = 2 * (c.h1.v - 2 * c.h0.v + c.v0), r = c.h0.v - c.v0
        let root = q * q - 4 * p * r
        var turns: [Double] = []
        if abs(p) < 1e-9 { if abs(q) > 1e-9 { turns = [-r / q] } } else if root >= 0 { turns = [(-q + root.squareRoot()) / (2 * p), (-q - root.squareRoot()) / (2 * p)] }
        for u in turns where u > 0 && u < 1 { let v = CubicEase.bezier(u, c.v0, c.h0.v, c.h1.v, c.v1); lo = min(lo, v); hi = max(hi, v) }
        let room = (hi - lo) * 0.35
        return min(lo, max(min(c.h0.v, c.h1.v), lo - room))...max(hi, min(max(c.h0.v, c.h1.v), hi + room))
    }

    private static func speeds(_ c: SegmentCurve) -> ClosedRange<Double> {
        guard !c.hold, c.t1 - c.t0 > 1e-9 else { return 0...0 }
        var lo = 0.0, hi = 0.0
        // A curve can be endlessly steep for a moment: such a peak leaves the picture instead of flattening everything else.
        let most = 7 * abs(c.v1 - c.v0) / (c.t1 - c.t0) + 1e-9
        for n in 0...24 {
            let s = c.speed(at: c.t0 + (c.t1 - c.t0) * Double(n) / 24)
            let most = n == 0 || n == 24 ? max(most, abs(s)) : most
            lo = min(lo, s.clamped(-most, most)); hi = max(hi, s.clamped(-most, most))
        }
        return lo...hi
    }
}

/// A property as the graph needs it.
@MainActor
final class CurveTrack {
    /// Numbers have a scale. Outlines and tone curves only have a way to the next keyframe, 0 to 1. Choices and switches jump.
    enum Nature { case numbers, progress, switching }

    let prop: Prop
    let spec: ParamSpec?
    let nature: Nature
    /// A position that moves along a path: one speed for both dimensions.
    let path: Bool
    let dims: Int
    /// The lines in the value graph: each is one dimension, or several that are always the same (a scale with equal width and height).
    let strands: [[Int]]
    private var pieces: [CurvePiece?]

    init(_ prop: Prop, _ spec: ParamSpec?, after old: CurveTrack?) {
        self.prop = prop
        self.spec = spec
        let v = prop.keys.first?.v ?? prop.value
        nature = v.components != nil ? .numbers : (v.blends ? .progress : .switching)
        path = prop.followsPath(spec)
        let n = v.components?.count ?? 1
        dims = n
        let twins = n == 2 && spec?.isLinked ?? false && prop.keys.allSatisfy { k in
            k.v.point.x == k.v.point.y && Set(k.intoEase).count < 2 && Set(k.outEase).count < 2
        }
        strands = twins ? [[0, 1]] : (0..<n).map { [$0] }
        pieces = Array(repeating: nil, count: max(0, prop.keys.count - 1))
        if let old, old.path == path, old.dims == dims { reuse(old) }
    }

    /// Takes over what a change left as it was: everything but the neighborhood of the keyframes that changed.
    private func reuse(_ old: CurveTrack) {
        let a = prop.keys, b = old.prop.keys
        var head = 0, tail = 0
        while head < min(a.count, b.count), a[head] == b[head] { head += 1 }
        while tail < min(a.count, b.count) - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        // Smooth keyframes turn with their neighbors, so one more on each side is worked out again.
        for i in 0..<max(0, min(head - 2, pieces.count)) { pieces[i] = old.pieces[i] }
        for i in max(0, a.count - tail + 1)..<max(0, a.count - tail + 1, pieces.count) { pieces[i] = old.pieces[i - a.count + b.count] }
    }

    func piece(_ i: Int) -> CurvePiece {
        if let p = pieces[i] { return p }
        let p = CurvePiece(prop, i, dims: dims, path: path)
        pieces[i] = p
        return p
    }

    /// The keyframes in a span of time and one more on each side, so lines that run through it are complete.
    func around(_ a: Double, _ b: Double) -> Range<Int> {
        let k = prop.keys
        guard !k.isEmpty else { return 0..<0 }
        return max(0, first(from: a) - 1)..<min(k.count, first(from: b) + 1)
    }

    /// The first keyframe at or after a time.
    func first(from t: Double) -> Int {
        var lo = 0, hi = prop.keys.count
        while lo < hi { let m = (lo + hi) / 2; if prop.keys[m].t < t { lo = m + 1 } else { hi = m } }
        return lo
    }

    /// A keyframe's place in the value graph.
    func value(_ i: Int, _ d: Int) -> Double {
        let v = prop.keys[i].v
        switch nature {
        case .numbers: let c = v.components ?? [0]; return c[min(d, c.count - 1)]
        case .progress: return 0
        case .switching: return v.number
        }
    }

    /// The speeds a keyframe is reached and left with.
    func speeds(_ i: Int, _ d: Int) -> (into: Double?, out: Double?) {
        let d = path ? 0 : d
        var into: Double?, out: Double?
        if i > 0 { let c = piece(i - 1).speed[d]; into = c.hold ? 0 : (c.function != nil ? c.speed(at: c.t1) : (c.v1 - c.h1.v) / max(1e-9, c.t1 - c.h1.t)) }
        if i < prop.keys.count - 1 { let c = piece(i).speed[d]; out = c.hold ? 0 : (c.function != nil ? c.speed(at: c.t0) : (c.h0.v - c.v0) / max(1e-9, c.h0.t - c.t0)) }
        return (into, out)
    }

    /// The height of a line at a time in the clip.
    func height(_ t: Double, _ d: Int, speed: Bool) -> Double {
        let k = prop.keys
        guard let first = k.first, let last = k.last else { return speed ? 0 : (prop.value.components.map { $0[min(d, $0.count - 1)] } ?? prop.value.number) }
        guard t > first.t, let i = prop.segment(at: t) else { return speed ? 0 : value(t >= last.t ? k.count - 1 : 0, d) }
        let p = piece(i)
        if speed { return p.speed[path ? 0 : d].speed(at: t) }
        if let c = p.value[d] { return c.value(at: t) }
        guard let at = p.motion?.at(p.speed[0].value(at: t)) else { return 0 }
        return d == 0 ? at.x : at.y
    }

    var isAnimated: Bool { !prop.keys.isEmpty }

    /// The range of all keyframes and how fast the quickest move is on average, for each dimension. Worked out once: it looks at every keyframe.
    private lazy var reach: (lo: [Double], hi: [Double], pace: [Double]) = {
        let n = dims, k = prop.keys
        guard nature != .progress, !k.isEmpty else {
            let quick = zip(k, k.dropFirst()).map { 1 / max(1e-6, $1.t - $0.t) }.max() ?? 0, still = nature == .progress ? 0 : height(0, 0, speed: false)
            return (Array(repeating: still, count: n), Array(repeating: nature == .progress ? 1 : still, count: n), Array(repeating: quick, count: n))
        }
        var lo = Array(repeating: Double.infinity, count: n), hi = Array(repeating: -Double.infinity, count: n), pace = Array(repeating: 0.0, count: n), last: [Double] = []
        for i in k.indices {
            let v = nature == .numbers ? k[i].v.components ?? [0] : [k[i].v.number]
            guard v.count == n else { continue }
            let dt = i > 0 ? k[i].t - k[i - 1].t : 0
            for d in 0..<n {
                lo[d] = min(lo[d], v[d]); hi[d] = max(hi[d], v[d])
                if dt > 1e-6, last.count == n { pace[d] = max(pace[d], (path ? hypot(v[0] - last[0], v[1] - last[1]) : abs(v[d] - last[d])) / dt) }
            }
            last = v
        }
        return (lo, hi, pace)
    }()

    /// How to draw some of its dimensions in a range of their own: the lowest keyframe at 0 and the highest at 1, or the quickest move at 0.6.
    func fitted(_ dims: [Int], speed: Bool) -> GraphScale {
        if speed { let most = dims.map { reach.pace[$0] }.max() ?? 0; return GraphScale(scale: most > 1e-9 ? 0.6 / most : 1) }
        let lo = dims.map { reach.lo[$0] }.min() ?? 0, hi = dims.map { reach.hi[$0] }.max() ?? 0
        guard lo.isFinite, hi - lo > 1e-9 else { let s = 1 / max(1, abs(lo.isFinite ? lo : 0)); return GraphScale(scale: s, shift: lo.isFinite ? 0.5 - lo * s : 0) }
        return GraphScale(scale: 1 / (hi - lo), shift: -lo / (hi - lo))
    }
}

/// From a property's values to the graph's.
struct GraphScale: Equatable {
    var scale = 1.0, shift = 0.0
    func up(_ v: Double) -> Double { v * scale + shift }
    func down(_ g: Double) -> Double { (g - shift) / scale }
    /// Part of the way to another one.
    func toward(_ o: GraphScale, _ k: Double) -> GraphScale { GraphScale(scale: scale + (o.scale - scale) * k, shift: shift + (o.shift - shift) * k) }
}

/// Keeps the tracks of the properties that show.
@MainActor
final class TrackCache {
    private var tracks: [PropRef: CurveTrack] = [:]

    func track(_ r: PropRef, _ k: Clip) -> CurveTrack {
        let p = k.prop(r), old = tracks[r]
        if let old, old.prop == p { return old }
        let t = CurveTrack(p, k.spec(r), after: old)
        tracks[r] = t
        return t
    }

    func keep(_ used: Set<PropRef>) { if tracks.count > used.count + 40 { tracks = tracks.filter { used.contains($0.key) } } }
}

/// Where times and values lie in the view.
struct GraphSpace: Equatable {
    /// The timeline's time axis: the time at the left edge, and points for each second.
    var left = 0.0, perSecond = 90.0
    /// The values at the bottom and at the top.
    var lo = 0.0, hi = 1.0
    var top = 0.0, bottom = 100.0

    func x(_ t: Double) -> Double { (t - left) * perSecond }
    func time(_ x: Double) -> Double { left + x / perSecond }
    func y(_ v: Double) -> Double { bottom - (v - lo) / (hi - lo) * (bottom - top) }
    func value(_ y: Double) -> Double { lo + (bottom - y) / (bottom - top) * (hi - lo) }
    /// How much value there is in a point.
    var perPoint: Double { (hi - lo) / max(1, bottom - top) }
}

/// How the numbers of a property are written, and which ones are round.
struct CurveUnits: Equatable {
    var unit = ""
    /// Colors count to 100 %, whatever they are stored as.
    var factor = 1.0
    var angle = false

    init(_ spec: ParamSpec?, _ nature: CurveTrack.Nature = .numbers, speed: Bool) {
        switch (spec?.kind, nature) {
        case (.color, _), (_, .progress): unit = "%"; factor = 100
        case (_, .switching): unit = ""
        default: unit = spec?.unit.rawValue ?? ""; angle = spec?.unit == .degrees
        }
        // For time, speed is how fast it plays: one second for each second is 1×.
        if speed { unit = spec?.id == "timeRemap" ? "×" : unit + "/s" }
    }

    private var gap: String { unit.isEmpty || unit.hasPrefix("%") || unit.hasPrefix("°") || unit.hasPrefix("×") || unit.hasPrefix("/") ? "" : " " }

    /// "340 px", with as many digits as a step of the scale needs.
    func text(_ v: Double, step: Double) -> String {
        let s = step * factor, digits = s >= 1 || s <= 0 ? 0 : min(4, Int((-log10(s)).rounded(.up)))
        return Calc.text(v * factor, digits: digits) + gap + unit
    }

    /// How many digits after the point a speed gets, by its size.
    static func digits(_ shown: Double) -> Int { abs(shown) < 10 ? 2 : (abs(shown) < 100 ? 1 : 0) }
    func speed(_ v: Double) -> String { Calc.text(v * factor, digits: CurveUnits.digits(v * factor)) + gap + unit }

    /// The distance between two lines of the scale: at least `least`, and round.
    func step(least: Double) -> Double {
        let x = max(1e-9, least * factor)
        if angle, x > 5 { return ([10, 15, 30, 45, 90, 180, 360, 720, 1440, 3600].first { $0 >= x } ?? (x / 3600).rounded(.up) * 3600) / factor }
        let ten = pow(10, log10(x).rounded(.down))
        return ([1, 2, 5, 10].first { $0 * ten >= x * 0.999 } ?? 10) * ten / factor
    }
}

/// The lines of the time axis: the same frames as in the timeline's ruler.
struct CurveTicks {
    /// Frames between lines with a time next to them, and between the finer ones.
    let label: Int, fine: Int
    let rate: FrameRate
    private let base: Int

    init(_ perSecond: Double, _ rate: FrameRate) {
        self.rate = rate
        let second = max(1, Int(rate.value.rounded())), px = perSecond / rate.value
        base = second
        var steps = (1...second).filter { second % $0 == 0 }
        steps += [2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 14400].map { $0 * second }
        let l = steps.first { Double($0) * px >= 74 } ?? steps[steps.count - 1]
        label = l
        fine = steps.first { l % $0 == 0 && Double($0) * px >= 24 } ?? l
    }

    func time(_ n: Int) -> Double { rate.time(ofFrame: n) }
    /// The first line at or before a time.
    func first(_ t: Double, _ step: Int) -> Int { Int((Double(rate.frame(at: t)) / Double(step)).rounded(.down)) * step }

    /// "0:05", or "12f" between whole seconds.
    func text(_ n: Int) -> String {
        guard n % base == 0 else { return "\(n % base)f" }
        let s = n / base
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    func isSecond(_ n: Int) -> Bool { n % base == 0 }
}

/// The color of each line. It belongs to the property and never changes: x is always coral, y always mint. The purple of the app stays free for
/// what is selected.
enum CurveColor {
    static let x = Theme.hex(0xEF6A55), y = Theme.hex(0x9BF0B8), amber = Theme.hex(0xF5BE41), blue = Theme.hex(0x4F9BF5), pink = Theme.hex(0xF59ADF)
    /// The speed along a path: x and y together.
    static let path = Theme.hex(0xE3E0EA)
    private static let rgba = [Theme.hex(0xFF6B60), Theme.hex(0x72DD8B), Theme.hex(0x6BA4FF), Theme.hex(0xC9C4D4)]

    static func of(_ r: PropRef, dims: Int, strand: [Int]) -> NSColor {
        if dims == 4 { return rgba[min(3, strand[0])] }
        if dims == 2, strand.count == 1 { return strand[0] == 0 ? x : y }
        switch (r.owner, r.id) {
        case (.clip, "scale"): return amber
        case (.clip, "rotation"): return blue
        case (.clip, "opacity"): return pink
        default:
            // More colors than these can't be told apart by everyone. The list and the tag under the pointer say what is what.
            let n = r.id.unicodeScalars.reduce(5) { ($0 &* 33 &+ Int($1.value)) % 65521 }
            return [amber, blue, pink][n % 3]
        }
    }

    static func names(_ dims: Int) -> [String] { dims == 4 ? ["r", "g", "b", "a"] : (dims == 2 ? ["x", "y"] : [""]) }
}
