import Foundation

/// How fast a value is moving as it leaves or reaches a keyframe, and how far that speed reaches
/// into the segment: After Effects' "keyframe velocity".
public struct Ease: Hashable, Sendable, Codable {
    /// Units per second (for a position: pixels per second along the path).
    public var speed: Double
    /// Percent of the segment, 0.1–100.
    public var influence: Double

    public init(speed: Double = 0, influence: Double = 100.0 / 3) {
        self.speed = speed.isFinite ? speed : 0
        self.influence = influence.isFinite ? influence.clamped(0.1, 100) : 100.0 / 3
    }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        self.init(speed: try c.decode(Double.self).sane, influence: try c.decode(Double.self).sane)
    }

    /// [speed, influence]
    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(speed.tidy)
        try c.encode(influence.tidy)
    }

    public static let easy = Ease()
}

/// One keyframe. Times are seconds from the start of the clip, so moving a clip moves its
/// animation with it. After a cut a clip may have keyframes before 0: they still shape the
/// motion that runs through the cut.
public struct Keyframe: Hashable, Sendable {
    public enum Side: String, Codable, Sendable, CaseIterable {
        /// Constant speed towards the neighbour.
        case linear
        /// Shaped by the ease (handles in the graph editor).
        case bezier
        /// A smooth pass through the keyframe, worked out from its neighbours.
        case auto
        /// The value stays until the next keyframe. (Outgoing side only.)
        case hold
    }

    public var t: Double
    public var v: Value
    public var into: Side
    public var out: Side
    /// One ease for each dimension, or a single one for a position (speed along the path).
    public var intoEase: [Ease]
    public var outEase: [Ease]
    /// A named curve for the segment after this keyframe, for shapes handles can't draw: bounce, elastic, spring… While the two values are
    /// the same, speeds say nothing: then this can also be the curve of the handles, and waits for them to differ.
    public var curve: String?
    /// Handles of the motion path at this keyframe, as offsets from it (positions only).
    public var pathIn: Vec2?
    public var pathOut: Vec2?

    public init(_ t: Double, _ v: Value, into: Side = .linear, out: Side = .linear, intoEase: [Ease] = [], outEase: [Ease] = [], curve: String? = nil,
                pathIn: Vec2? = nil, pathOut: Vec2? = nil) {
        self.t = t; self.v = v; self.into = into; self.out = out; self.intoEase = intoEase; self.outEase = outEase; self.curve = curve
        self.pathIn = pathIn; self.pathOut = pathOut
    }

    public var isEasyEase: Bool {
        into == .bezier && out == .bezier && (intoEase + outEase).allSatisfy { $0.speed == 0 && abs($0.influence - 100.0 / 3) < 0.5 }
    }
}

extension Keyframe: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case t, v, `in`, out, inEase, outEase, curve, pathIn, pathOut }

    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        t = try f.need(Double.self, .t).asTime
        v = try f.need(Value.self, .v)
        into = f.opt(Side.self, .in) ?? .linear
        out = f.opt(Side.self, .out) ?? .linear
        // One ease can be written without the list around it: [0, 33].
        func eases(_ k: CodingKeys) -> [Ease] { ((try? f.c.decodeIfPresent(Ease.self, forKey: k)) ?? nil).map { [$0] } ?? f.opt([Ease].self, k) ?? [] }
        intoEase = eases(.inEase)
        outEase = eases(.outEase)
        curve = f.opt(String.self, .curve)
        pathIn = f.opt(Vec2.self, .pathIn)
        pathOut = f.opt(Vec2.self, .pathOut)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(t.tidyTime, forKey: .t)
        try c.encode(v, forKey: .v)
        if into != .linear { try c.encode(into, forKey: .in) }
        if out != .linear { try c.encode(out, forKey: .out) }
        if into == .bezier, !intoEase.isEmpty { try c.encode(intoEase, forKey: .inEase) }
        if out == .bezier, !outEase.isEmpty { try c.encode(outEase, forKey: .outEase) }
        try c.encodeIfPresent(curve, forKey: .curve)
        try c.encodeIfPresent(pathIn, forKey: .pathIn)
        try c.encodeIfPresent(pathOut, forKey: .pathOut)
    }
}

/// A property: a fixed value, or keyframes, optionally with an expression on top.
public struct Prop: Hashable, Sendable {
    /// The value when there are no keyframes.
    public var value: Value
    /// Sorted by time.
    public var keys: [Keyframe]
    /// JavaScript, After Effects style: "wiggle(2, 30)", "value + Math.sin(time * 4) * 10".
    public var expression: String? { didSet { if expression == nil { ahead = 0; seed = nil } } }
    /// A position animated as separate x and y (each with its own ease) instead of along a path.
    public var split: Bool
    /// Seconds that were cut off the clip's start since it has its expression, which runs on from there instead of beginning again.
    public var ahead = 0.0
    /// Where the expression gets its random numbers from after a cut: from the property it had before, so that a wiggle goes on.
    public var seed: String?

    public init(_ value: Value, keys: [Keyframe] = [], expression: String? = nil, split: Bool = false) {
        self.value = value
        self.keys = keys.sorted { $0.t < $1.t }
        self.expression = expression
        self.split = split
    }

    public var isAnimated: Bool { !keys.isEmpty || expression != nil }
}

extension Prop: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case value, keys, expression, split, ahead, seed }

    /// Just the value when nothing is animated, else {"value", "keys", "expression", "split"} (after a cut also "ahead" and "seed").
    public init(from decoder: Decoder) throws { self = try PropInFile(from: decoder).prop }

    public func encode(to encoder: Encoder) throws {
        if !isAnimated && !split {
            var c = encoder.singleValueContainer()
            try c.encode(value)
            return
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(value, forKey: .value)
        if !keys.isEmpty { try c.encode(keys, forKey: .keys) }
        try c.encodeIfPresent(expression, forKey: .expression)
        if split { try c.encode(true, forKey: .split) }
        if ahead != 0 { try c.encode(ahead.tidyTime, forKey: .ahead) }
        try c.encodeIfPresent(seed, forKey: .seed)
    }
}

extension Prop: ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral {
    public init(floatLiteral v: Double) { self.init(.number(v)) }
    public init(integerLiteral v: Int) { self.init(.number(Double(v))) }
    public init(stringLiteral s: String) { self.init(Value(stringLiteral: s)) }
    public init(booleanLiteral b: Bool) { self.init(.bool(b)) }
}

// MARK: - Working out the value

/// A motion path between two position keyframes.
public struct MotionPath {
    public let a: Vec2, b: Vec2, c: Vec2, d: Vec2
    public let isStraight: Bool
    /// Distance along the path at evenly spaced steps.
    let table: [Double]
    public var length: Double { table.last ?? 0 }

    public init(_ k0: Keyframe, _ k1: Keyframe) {
        a = k0.v.point
        d = k1.v.point
        let o = k0.pathOut ?? .zero, i = k1.pathIn ?? .zero
        isStraight = o == .zero && i == .zero
        b = isStraight ? a + (d - a) * (1.0 / 3) : a + o
        c = isStraight ? a + (d - a) * (2.0 / 3) : d + i
        if isStraight { table = [0, (d - a).length]; return }
        var t: [Double] = [0], last = a, sum = 0.0
        for n in 1...48 {
            let p = MotionPath.point(Double(n) / 48, a, b, c, d)
            sum += (p - last).length
            t.append(sum)
            last = p
        }
        table = t
    }

    static func point(_ u: Double, _ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Vec2 {
        Vec2(CubicEase.bezier(u, a.x, b.x, c.x, d.x), CubicEase.bezier(u, a.y, b.y, c.y, d.y))
    }

    /// The point a distance along the path. Past either end it carries on straight.
    public func at(_ s: Double) -> Vec2 {
        let len = length
        guard len > 1e-9 else { return s <= 0 ? a : d }
        if isStraight { return a + (d - a) * (s / len) }
        if s <= 0 { return a + direction(0) * s }
        if s >= len { return d + direction(1) * (s - len) }
        var lo = 0, hi = table.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if table[m] <= s { lo = m } else { hi = m } }
        let f = table[hi] > table[lo] ? (s - table[lo]) / (table[hi] - table[lo]) : 0
        return MotionPath.point((Double(lo) + f) / Double(table.count - 1), a, b, c, d)
    }

    public func direction(_ u: Double) -> Vec2 {
        let e = 1e-3
        let p = MotionPath.point(max(0, u - e), a, b, c, d), q = MotionPath.point(min(1, u + e), a, b, c, d)
        let v = q - p
        return v.length > 1e-12 ? v * (1 / v.length) : .zero
    }
}

/// One segment's curve for one dimension: a Bézier in time and value, or a named function.
public struct SegmentCurve {
    public let t0: Double, t1: Double
    public let v0: Double, v1: Double
    /// Handles, in seconds and units.
    public let h0: (t: Double, v: Double)
    public let h1: (t: Double, v: Double)
    public let function: EaseCurve?
    public let hold: Bool
    /// At one speed all the way. Worked out through the handles, a counter would miss its whole numbers by a hair, and show each a frame late.
    var even = false

    public func value(at t: Double) -> Double {
        if hold { return t >= t1 - .sameTime ? v1 : v0 }
        let dt = t1 - t0
        guard dt > 1e-9 else { return v1 }
        let x = ((t - t0) / dt).clamped(0, 1)
        if even { return v0 + (v1 - v0) * x }
        if let f = function { return v0 + (v1 - v0) * f(x) }
        let u = CubicEase.solve(x, (h0.t - t0) / dt, (h1.t - t0) / dt)
        return CubicEase.bezier(u, v0, h0.v, h1.v, v1)
    }

    /// Units per second.
    public func speed(at t: Double) -> Double {
        if hold { return 0 }
        let dt = t1 - t0
        guard dt > 1e-9 else { return 0 }
        if function != nil {
            let e = min(dt * 0.002, 1e-3)
            let a = max(t0, t - e), b = min(t1, t + e)
            return b > a ? (value(at: b) - value(at: a)) / (b - a) : 0
        }
        let x = ((t - t0) / dt).clamped(0, 1)
        let x1 = (h0.t - t0) / dt, x2 = (h1.t - t0) / dt
        let u = CubicEase.solve(x, x1, x2)
        let dx = CubicEase.slope(u, 0, x1, x2, 1) * dt, dv = CubicEase.slope(u, v0, h0.v, h1.v, v1)
        if abs(dx) < 1e-9 { return u < 0.5 ? (h0.v - v0) / max(1e-9, h0.t - t0) : (v1 - h1.v) / max(1e-9, t1 - h1.t) }
        return dv / dx
    }
}

public extension Prop {
    /// True for a position that travels along a path (one speed), false when each dimension has its own.
    func followsPath(_ spec: ParamSpec?) -> Bool { (spec?.isPosition ?? false) && !split }

    /// The keyframe pair around a time, or nil outside the keyframes.
    func segment(at t: Double) -> Int? {
        guard keys.count > 1, t >= keys[0].t, t < keys[keys.count - 1].t - .sameTime else { return nil }
        var lo = 0, hi = keys.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if keys[m].t <= t + .sameTime { lo = m } else { hi = m } }
        return lo
    }

    /// How far the value travels in a segment: per dimension, or along the path.
    func travel(_ i: Int, path: Bool) -> [Double] {
        guard i >= 0, i + 1 < keys.count else { return [0] }
        if path { return [MotionPath(keys[i], keys[i + 1]).length] }
        guard let a = keys[i].v.components, let b = keys[i + 1].v.components, a.count == b.count else { return [keys[i].v == keys[i + 1].v ? 0 : 1] }
        return zip(a, b).map { $1 - $0 }
    }

    /// Speed through a keyframe set to `auto`: the slope between its neighbours, level at peaks and at the ends.
    private func autoSpeed(_ k: Int, _ d: Int, path: Bool) -> Double {
        guard k > 0, k < keys.count - 1 else { return 0 }
        let a = travel(k - 1, path: path), b = travel(k, path: path)
        let x = a[min(d, a.count - 1)], y = b[min(d, b.count - 1)]
        let ta = keys[k].t - keys[k - 1].t, tb = keys[k + 1].t - keys[k].t
        guard ta > 1e-9, tb > 1e-9, x * y > 0 else { return 0 }
        let mean = (x + y) / (ta + tb), limit = 3 * min(abs(x / ta), abs(y / tb))
        return mean.magnitude > limit ? (mean < 0 ? -limit : limit) : mean
    }

    /// The curve of segment `i` for dimension `d`. For a path, values run from 0 to the path's length.
    func curve(_ i: Int, _ d: Int, path: Bool) -> SegmentCurve {
        let a = keys[i], b = keys[i + 1], dt = b.t - a.t
        let move = travel(i, path: path)
        let dv = move[min(d, move.count - 1)]
        var v0 = 0.0
        if !path, let c = a.v.components { v0 = c[min(d, c.count - 1)] }
        let v1 = v0 + dv
        let named = a.curve.flatMap { Easing.named($0) }
        let mean = dt > 1e-9 ? dv / dt : 0
        func side(_ s: Keyframe.Side, _ e: [Ease], _ k: Int) -> Ease {
            switch s {
            case .linear, .hold: return Ease(speed: mean, influence: 100.0 / 6)
            case .auto: return Ease(speed: autoSpeed(k, d, path: path))
            case .bezier: return e.isEmpty ? .easy : e[min(d, e.count - 1)]
            }
        }
        let o = side(a.out, a.outEase, i), n = side(b.into, b.intoEase, i + 1)
        let to = o.influence / 100 * dt, ti = n.influence / 100 * dt
        var function: EaseCurve?
        if let named { if case .function = named.shape { function = named } }
        return SegmentCurve(t0: a.t, t1: b.t, v0: v0, v1: v1, h0: (a.t + to, v0 + o.speed * to), h1: (b.t - ti, v1 - n.speed * ti),
                            function: function, hold: a.out == .hold, even: function == nil && a.out == .linear && b.into == .linear)
    }

    /// The value at a time in the clip, before any expression.
    func keyed(at t: Double, path: Bool) -> Value {
        guard let first = keys.first, let last = keys.last else { return value }
        if t <= first.t { return first.v }
        if t >= last.t { return last.v }
        guard let i = segment(at: t) else { return last.v }
        let a = keys[i], b = keys[i + 1]
        // Where a value jumps, a frame next to the keyframe has the new one already: times come out of sums and files a hair off.
        let there = b.t - t < .sameTime
        if a.out == .hold { return there ? b.v : a.v }
        if path {
            let p = MotionPath(a, b)
            return .point(p.at(curve(i, 0, path: true).value(at: t)))
        }
        if let c = a.v.components, let e = b.v.components, c.count == e.count {
            return a.v.with(components: (0..<c.count).map { curve(i, $0, path: false).value(at: t) })
        }
        // Curves and outlines blend by a 0…1 progress. What can't be half way (text, choices, switches) waits for the next keyframe, also
        // when the curve goes past its end on the way.
        guard a.v.blends(with: b.v) else { return there ? b.v : a.v }
        return Value.mix(a.v, b.v, curve(i, 0, path: false).value(at: t))
    }

    /// Speed at a time: one number for a path or a number, one for each dimension otherwise.
    func speed(at t: Double, path: Bool) -> [Double] {
        guard let i = segment(at: t) else { return path ? [0] : (value.components?.map { _ in 0 } ?? [0]) }
        if path { return [curve(i, 0, path: true).speed(at: t)] }
        let n = keys[i].v.components?.count ?? 1
        return (0..<n).map { curve(i, $0, path: false).speed(at: t) }
    }

    /// The way a motion path goes at a time.
    internal func direction(at t: Double) -> Vec2 {
        guard let i = segment(at: t) else { return .zero }
        let p = MotionPath(keys[i], keys[i + 1])
        return p.direction(p.place(at: curve(i, 0, path: true).value(at: t)))
    }
}

// MARK: - Editing keyframes

public extension Prop {
    /// The index of the keyframe at a time (within `tolerance` seconds).
    func keyIndex(at t: Double, tolerance: Double = 0.001) -> Int? {
        // They are in order: halving finds the place among thousands at once.
        var lo = 0, hi = keys.count
        while lo < hi { let m = (lo + hi) / 2; if keys[m].t < t { lo = m + 1 } else { hi = m } }
        if lo > 0, lo == keys.count || t - keys[lo - 1].t <= keys[lo].t - t { lo -= 1 }
        return lo < keys.count && abs(keys[lo].t - t) <= max(tolerance, .sameTime) ? lo : nil
    }

    /// Adds a keyframe, or changes the value of the one that is there. A new one between two
    /// others takes on their style (linear between linear ones, eased between eased ones).
    @discardableResult
    mutating func setKey(_ t: Double, _ v: Value, path: Bool, tolerance: Double = 0.001) -> Int {
        if let i = keyIndex(at: t, tolerance: tolerance) {
            setValue(i, v, path: path)
            return i
        }
        var k = Keyframe(t, v)
        let i = keys.firstIndex { $0.t > t } ?? keys.count
        let near = i > 0 ? keys[i - 1].out : (keys.first?.into ?? .linear)
        if near == .bezier || near == .auto {
            let between = i > 0 && i < keys.count
            k.into = between ? .auto : .bezier
            k.out = between ? .auto : .bezier
        } else if near == .hold {
            k.out = .hold
        }
        let old = self
        keys.insert(k, at: i)
        if i > 0, i + 1 < keys.count, old.waiting(i - 1) != nil { for s in [i - 1, i] { keepShape(s, from: old, i - 1, path: path) } }
        return i
    }

    /// Changes a keyframe's value, keeping the shape of the curves on both sides of it.
    mutating func setValue(_ i: Int, _ v: Value, path: Bool) {
        guard keys.indices.contains(i) else { return }
        reshape(around: i, path: path) { $0.keys[i].v = v }
        if keys.count == 1 { value = v }
    }

    /// Moves a keyframe in time, keeping the shape of the curves. It can't pass its neighbours.
    mutating func moveKey(_ i: Int, to t: Double, path: Bool, gap: Double = 0.001) {
        guard keys.indices.contains(i) else { return }
        var x = t
        if i > 0 { x = max(x, keys[i - 1].t + gap) }
        if i < keys.count - 1 { x = min(x, keys[i + 1].t - gap) }
        reshape(around: i, path: path) { $0.keys[i].t = x }
    }

    /// Runs a change to keyframe `i` and keeps the shape of the curves on both sides of it.
    private mutating func reshape(around i: Int, path: Bool, _ change: (inout Prop) -> Void) {
        let old = self
        change(&self)
        for s in [i - 1, i] where s >= 0 && s + 1 < keys.count { keepShape(s, from: old, s, path: path) }
    }

    mutating func removeKey(_ i: Int) {
        guard keys.indices.contains(i) else { return }
        let old = self, k = keys.remove(at: i)
        if keys.isEmpty { value = k.v }
        // A curve that was waiting there may have something to do now. (A point with a single ease follows a path.)
        guard i > 0, i < keys.count, keys[i - 1].out == .bezier, let b = old.waiting(i - 1) else { return }
        let dt = keys[i].t - keys[i - 1].t, move = travel(i - 1, path: k.v.components?.count == 2 && keys[i - 1].outEase.count == 1)
        guard dt > 1e-9, move.contains(where: { abs($0) > 1e-9 }) else { return }
        keys[i - 1].outEase = move.map { b.eases(mean: $0 / dt).out }
        keys[i - 1].curve = nil
    }

    /// Shifts the animation in time (when the start of a clip is trimmed or the clip is cut).
    mutating func shiftKeys(by dt: Double) {
        for i in keys.indices { keys[i].t += dt }
        if expression != nil { ahead = (ahead - dt).tidyTime }
    }

    /// Stretches the keyframes in time around 0.
    mutating func stretchKeys(by k: Double) {
        guard k > 0, k.isFinite else { return }
        for i in keys.indices {
            keys[i].t *= k
            keys[i].intoEase = keys[i].intoEase.map { Ease(speed: $0.speed / k, influence: $0.influence) }
            keys[i].outEase = keys[i].outEase.map { Ease(speed: $0.speed / k, influence: $0.influence) }
        }
    }

    /// Gives the segment after keyframe `i` a named curve ("easyEase", "overshoot", "bounce"…).
    mutating func setCurve(_ i: Int, _ c: EaseCurve, path: Bool) {
        guard i >= 0, i + 1 < keys.count else { return }
        keys[i].curve = nil
        switch c.shape {
        case .linear:
            keys[i].out = .linear; keys[i].outEase = []
            keys[i + 1].into = .linear; keys[i + 1].intoEase = []
        case .hold:
            keys[i].out = .hold; keys[i].outEase = []
        case .function:
            keys[i].out = .linear; keys[i].outEase = []
            keys[i + 1].into = .linear; keys[i + 1].intoEase = []
            keys[i].curve = c.id
        case .bezier(let b):
            let dt = keys[i + 1].t - keys[i].t
            guard dt > 1e-9 else { return }
            let eases = travel(i, path: path).map { b.eases(mean: $0 / dt) }
            keys[i].out = .bezier
            keys[i].outEase = eases.map(\.out)
            keys[i + 1].into = .bezier
            keys[i + 1].intoEase = eases.map(\.into)
            keepCurve(i, b, path: path)
        }
    }

    /// Easy Ease (F9): slow into and out of a keyframe. `into` / `out` choose the sides.
    mutating func easyEase(_ i: Int, into: Bool = true, out: Bool = true) {
        guard keys.indices.contains(i) else { return }
        let n = keys[i].v.components?.count ?? 1
        if into {
            keys[i].into = .bezier
            keys[i].intoEase = Array(repeating: .easy, count: n)
            if i > 0 { keys[i - 1].curve = nil }
        }
        if out {
            keys[i].out = .bezier
            keys[i].outEase = Array(repeating: .easy, count: n)
            keys[i].curve = nil
        }
    }

    mutating func setSide(_ i: Int, into: Keyframe.Side? = nil, out: Keyframe.Side? = nil) {
        guard keys.indices.contains(i) else { return }
        if let into, into != .hold { keys[i].into = into; if into != .bezier { keys[i].intoEase = [] }; if i > 0 { keys[i - 1].curve = nil } }
        if let out { keys[i].out = out; if out != .bezier { keys[i].outEase = [] }; keys[i].curve = nil }
    }

    /// Plays the animation backwards: all of it, or only a part, from one keyframe to another.
    mutating func reverseKeys(path: Bool, _ part: ClosedRange<Int>? = nil) {
        guard keys.count > 1 else { return }
        let part = part ?? 0...keys.count - 1, lo = part.lowerBound, hi = part.upperBound
        guard lo >= 0, lo < hi, hi < keys.count else { return }
        let a = keys[lo].t, b = keys[hi].t
        // Values run the other way, so their speeds change sign; distance along a path still grows, and so does the way from one outline
        // to the next.
        let grows = path || keys[0].v.components == nil
        func flip(_ e: [Ease]) -> [Ease] { grows ? e : e.map { Ease(speed: -$0.speed, influence: $0.influence) } }
        let old = keys
        keys.replaceSubrange(part, with: part.reversed().map { i in
            let k = old[i]
            var n = Keyframe(a + b - k.t, k.v, into: k.out == .hold ? .linear : k.out, out: k.into, intoEase: flip(k.outEase), outEase: flip(k.intoEase))
            n.pathIn = k.pathOut
            n.pathOut = k.pathIn
            if i > lo {
                n.curve = old[i - 1].curve.map(Easing.backwards)
                if old[i - 1].out == .hold { n.out = .hold }
            }
            return n
        })
        // The moves that lead to a part and away from it are not of it.
        if lo > 0 { keys[lo].into = old[lo].into; keys[lo].intoEase = old[lo].intoEase; keys[lo].pathIn = old[lo].pathIn }
        if hi < keys.count - 1 { keys[hi].out = old[hi].out; keys[hi].outEase = old[hi].outEase; keys[hi].curve = old[hi].curve; keys[hi].pathOut = old[hi].pathOut }
    }
}
