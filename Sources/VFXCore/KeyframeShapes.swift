import Foundation

// Changes to keyframes that keep what the animation looks like: adding one on a curve, moving several, turning one kind of ease into
// another. The curve editor uses them, and so can anything else that works on keyframes.

// MARK: - Handles

public extension Prop {
    /// Speed and influence on one side of a keyframe as they work out, whatever kind of side it is: a straight one has the mean speed of
    /// its segment, an automatic one the slope of its neighbors. One for each dimension, a single one for a path.
    func eases(_ i: Int, into: Bool, path: Bool) -> [Ease] {
        guard keys.indices.contains(i) else { return [.easy] }
        let stored = into ? keys[i].intoEase : keys[i].outEase, side = into ? keys[i].into : keys[i].out, s = into ? i - 1 : i
        guard s >= 0, s + 1 < keys.count, keys[s + 1].t - keys[s].t > 1e-9 else { return stored.isEmpty ? [.easy] : stored }
        let dims = travel(s, path: path).count, dt = keys[s + 1].t - keys[s].t
        if side == .bezier, stored.count == dims { return stored }
        return (0..<dims).map { d in
            let c = curve(s, d, path: path)
            let reach = into ? c.t1 - c.h1.t : c.h0.t - c.t0, rise = into ? c.v1 - c.h1.v : c.h0.v - c.v0
            return Ease(speed: rise / reach, influence: reach / dt * 100)
        }
    }

    /// Changes speed or influence on one side of a keyframe, for some dimensions (0 for a path). The other dimensions keep their curves.
    mutating func setEase(_ i: Int, into: Bool, dims: [Int], speed: Double? = nil, influence: Double? = nil, path: Bool) {
        guard keys.indices.contains(i) else { return }
        var e = eases(i, into: into, path: path)
        let n = path ? 1 : keys[i].v.components?.count ?? 1
        while e.count < n { e.append(e[e.count - 1]) }
        for d in dims where e.indices.contains(d) { e[d] = Ease(speed: speed ?? e[d].speed, influence: influence ?? e[d].influence) }
        if into { keys[i].into = .bezier; keys[i].intoEase = e; if i > 0 { keys[i - 1].curve = nil } } else { keys[i].out = .bezier; keys[i].outEase = e; keys[i].curve = nil }
    }

    /// The two handles of a segment by themselves, from (0, 0) to (1, 1) whatever its values and times are. Judged by the dimension that
    /// moves the most, of all or of some. nil for holds and for curves handles can't draw.
    func handles(of i: Int, path: Bool, dims: Set<Int>? = nil) -> CubicEase? {
        guard i >= 0, i + 1 < keys.count, keys[i].out != .hold else { return nil }
        let move = travel(i, path: path), dt = keys[i + 1].t - keys[i].t
        guard dt > 1e-9, let d = move.indices.filter({ dims?.contains($0) ?? true }).max(by: { abs(move[$0]) < abs(move[$1]) }) else { return nil }
        let c = curve(i, d, path: path), dv = move[d], x1 = (c.h0.t - c.t0) / dt, x2 = (c.h1.t - c.t0) / dt
        if c.function != nil { return nil }
        // Nothing moves: only the kinds of the two sides and their influences say something, unless a curve is waiting.
        guard abs(dv) > 1e-9 else { return waiting(i) ?? CubicEase(x1, keys[i].out == .linear ? x1 : 0, x2, keys[i + 1].into == .linear ? x2 : 1) }
        return CubicEase(x1, (c.h0.v - c.v0) / dv, x2, (c.h1.v - c.v0) / dv)
    }

    /// Sets one of the two handles of a segment, in the same terms as `handles(of:)`: each dimension gets the same shape over its own
    /// distance. With `dims` only those; the others keep their curves.
    mutating func setHandle(_ i: Int, out: Bool, x: Double, y: Double, path: Bool, dims: Set<Int>? = nil) {
        guard i >= 0, i + 1 < keys.count, keys[i + 1].t - keys[i].t > 1e-9 else { return }
        if handles(of: i, path: path) == nil, let line = Easing.named("linear") { setCurve(i, line, path: path) }
        guard var h = handles(of: i, path: path, dims: dims) else { return }
        if out { h = CubicEase(x, y, h.x2, h.y2) } else { h = CubicEase(h.x1, h.y1, x, y) }
        let dt = keys[i + 1].t - keys[i].t, old = dims == nil ? [] : eases(out ? i : i + 1, into: !out, path: path)
        let new = travel(i, path: path).enumerated().map { d, way -> Ease in
            guard dims?.contains(d) ?? true else { return old[min(d, old.count - 1)] }
            let e = h.eases(mean: way / dt)
            return out ? e.out : e.into
        }
        if out { keys[i].out = .bezier; keys[i].outEase = new } else { keys[i + 1].into = .bezier; keys[i + 1].intoEase = new }
        keys[i].curve = nil
        keepCurve(i, h, path: path)
    }

    /// Gives some dimensions of a segment an ease; the others keep their curves. Holds and curves handles can't draw are always for all.
    mutating func setCurve(_ i: Int, _ c: EaseCurve, path: Bool, dims: Set<Int>?) {
        guard dims != nil, !path, let h = c.handles else { setCurve(i, c, path: path); return }
        for (out, x, y) in [(true, h.x1, h.y1), (false, h.x2, h.y2)] { setHandle(i, out: out, x: x, y: y, path: path, dims: dims) }
    }

    /// Makes both sides of a keyframe linear or automatic for some dimensions; the others keep their curves.
    mutating func setSides(_ i: Int, _ side: Keyframe.Side, path: Bool, dims: Set<Int>) {
        guard side == .linear || side == .auto, keys.indices.contains(i) else { return }
        var p = self
        p.setSide(i, into: side, out: side)
        for into in [true, false] where into ? i > 0 : i + 1 < keys.count {
            for (d, e) in p.eases(i, into: into, path: path).enumerated() where dims.contains(d) { setEase(i, into: into, dims: [d], speed: e.speed, influence: e.influence, path: path) }
        }
    }

    /// The curve of one dimension as a value graph shows it. On a straight path it follows from the distance travelled; on a bent one no
    /// single curve draws it (nil), and `keyed` gives its points. Outlines and tone curves have no height of their own: each keyframe is one
    /// step above the last (0, 1, 2…), and the curve is the way up. Choices and switches jump.
    func component(_ i: Int, _ d: Int, path: Bool) -> SegmentCurve? {
        let c = curve(i, d, path: path), a = keys[i].v
        if !path, a.components == nil, !a.blends {
            return SegmentCurve(t0: c.t0, t1: c.t1, v0: a.number, v1: keys[i + 1].v.number, h0: c.h0, h1: c.h1, function: nil, hold: true)
        }
        if !path, a.components == nil {
            // Between two that are the same nothing moves. The step says how it would.
            let up = Double(i), h = handles(of: i, path: false) ?? CubicEase(0, 0, 1, 1)
            return SegmentCurve(t0: c.t0, t1: c.t1, v0: up, v1: up + 1, h0: (c.h0.t, up + h.y1), h1: (c.h1.t, up + h.y2), function: c.function, hold: c.hold || !a.blends(with: keys[i + 1].v))
        }
        guard path else { return c }
        let p = MotionPath(keys[i], keys[i + 1])
        guard p.isStraight else { return nil }
        let from = d == 0 ? p.a.x : p.a.y, to = d == 0 ? p.d.x : p.d.y, k = p.length > 1e-9 ? (to - from) / p.length : 0
        return SegmentCurve(t0: c.t0, t1: c.t1, v0: from, v1: to, h0: (c.h0.t, from + c.h0.v * k), h1: (c.h1.t, from + c.h1.v * k), function: c.function, hold: c.hold)
    }
}

public extension Value {
    /// True for what changes gradually between two keyframes. Text, choices and switches jump at the second one.
    var blends: Bool {
        switch self {
        case .number, .point, .color, .curve, .outline: return true
        case .bool, .text: return false
        }
    }

    /// True when there is something between the two: numbers of the same kind, curves and outlines with as many points.
    func blends(with o: Value) -> Bool {
        switch (self, o) {
        case (.number, .number), (.point, .point), (.color, .color): return true
        case (.curve(let a), .curve(let b)): return a.count == b.count
        case (.outline(let a), .outline(let b)): return a.points.count == b.points.count
        default: return false
        }
    }
}

// MARK: - Keeping a curve's shape

private extension Value {
    /// How far it is to another number or place.
    func way(to o: Value) -> Vec2? {
        switch (self, o) {
        case (.number(let a), .number(let b)): return Vec2(b - a, 0)
        case (.point(let a), .point(let b)): return Vec2(b.x - a.x, b.y - a.y)
        default: return nil
        }
    }
}

extension CubicEase {
    /// Speed and influence of its handles where a value moves by `mean` units per second.
    func eases(mean: Double) -> (out: Ease, into: Ease) {
        let a = max(x1, 0.001), b = max(1 - x2, 0.001)
        return (Ease(speed: mean * y1 / a, influence: a * 100), Ease(speed: mean * (1 - y2) / b, influence: b * 100))
    }

    /// As it is written: the name of a ready-made curve, or "cubic-bezier(0.2, 0.9, 0.1, 1)".
    var text: String {
        let same = Easing.all.first { e in if case .bezier(let b) = e.shape { return max(abs(b.x1 - x1), abs(b.y1 - y1), abs(b.x2 - x2), abs(b.y2 - y2)) < 1e-4 }; return false }
        return same?.id ?? "cubic-bezier(\(x1.tidy), \(y1.tidy), \(x2.tidy), \(y2.tidy))"
    }
}

extension Prop {
    /// The curve that waits in a segment where nothing moves.
    func waiting(_ i: Int) -> CubicEase? {
        guard keys.indices.contains(i), let c = keys[i].curve.flatMap({ Easing.named($0) }), case .bezier(let b) = c.shape else { return nil }
        return b
    }

    /// Keeps a curve for later while nothing moves in a segment: there every speed is 0.
    mutating func keepCurve(_ i: Int, _ b: CubicEase, path: Bool) {
        if travel(i, path: path).allSatisfy({ abs($0) < 1e-9 }), b.y1 != 0 || b.y2 != 1 { keys[i].curve = b.text }
    }

    /// Keeps the shape of a segment whose keyframes have moved: speeds follow the new distance over the new time. `i` is its place in
    /// `old`, `s` the one it has now.
    mutating func keepShape(_ s: Int, from old: Prop, _ i: Int, path: Bool) {
        let was = old.keys[i + 1].t - old.keys[i].t, now = keys[s + 1].t - keys[s].t
        guard was > 1e-9, now > 1e-9 else { return }
        // Many keyframes often go the same way together: then nothing changes between them. (Numbers are quick to compare, and thousands of
        // them can be on the move in every step of a drag.)
        let same = abs(now - was) < 1e-9
        if same, let x = keys[s].v.way(to: keys[s + 1].v), let y = old.keys[i].v.way(to: old.keys[i + 1].v), abs(x.x - y.x) < 1e-9, abs(x.y - y.y) < 1e-9 { return }
        let a = old.travel(i, path: path), b = travel(s, path: path)
        if same, a.count == b.count, zip(a, b).allSatisfy({ abs($0 - $1) < 1e-9 }) { return }
        lazy var shape = old.handles(of: i, path: path)
        func follow(_ e: [Ease], _ side: ((out: Ease, into: Ease)) -> Ease) -> [Ease] {
            e.enumerated().map { d, x in
                let o = a[min(d, a.count - 1)] / was, w = b[min(d, b.count - 1)] / now
                if abs(o) > 1e-9 { let k = w / o; return abs(k - 1) < 1e-12 ? x : Ease(speed: x.speed * k, influence: x.influence) }
                // It stood still. Now it takes on the curve that was waiting, or the one the others follow, if that was meant for it too.
                if abs(w) > 1e-9, x.speed == 0, let n = shape.map({ side($0.eases(mean: w)) }), abs(n.influence - x.influence) < 0.01 { return n }
                return Ease(speed: x.speed * was / now, influence: x.influence)
            }
        }
        keys[s].outEase = follow(keys[s].outEase) { $0.out }
        keys[s + 1].intoEase = follow(keys[s + 1].intoEase) { $0.into }
        if isFunction(s) { return }
        if b.contains(where: { abs($0) > 1e-9 }) { keys[s].curve = nil }
        else if a.contains(where: { abs($0) > 1e-9 }), keys[s].out == .bezier || keys[s + 1].into == .bezier, let shape { keepCurve(s, shape, path: path) }
    }
}

// MARK: - Moving

public extension Prop {
    /// The same animation with some keyframes at other times and values. Keyframes they land on are replaced; with `copying` the old ones
    /// stay where they were. Between two keyframes that are still neighbors the curve keeps its shape: speeds follow the new distance over
    /// the new time.
    func moving(_ to: [Int: (t: Double, v: Value)], tolerance: Double, path: Bool, copying: Bool = false) -> Prop {
        // (Almost in order already.)
        let landing = keys.indices.compactMap { to[$0]?.t }.sorted()
        func taken(_ t: Double) -> Bool {
            var lo = 0, hi = landing.count
            while lo < hi { let m = (lo + hi) / 2; if landing[m] < t - tolerance { lo = m + 1 } else { hi = m } }
            return lo < landing.count && landing[lo] <= t + tolerance
        }
        var list: [(from: Int, key: Keyframe)] = []
        for i in keys.indices {
            if to[i] == nil || copying, !taken(keys[i].t) { list.append((i, keys[i])) }
            if let m = to[i] { var k = keys[i]; k.t = m.t; k.v = m.v; list.append((i, k)) }
        }
        list.sort { $0.key.t < $1.key.t }
        var p = self
        p.keys = list.map(\.key)
        for n in list.indices.dropLast() where list[n + 1].from == list[n].from + 1 {
            let i = list[n].from
            if to[i] != nil || to[i + 1] != nil { p.keepShape(n, from: self, i, path: path) }
        }
        if p.keys.count == 1 { p.value = p.keys[0].v }
        return p
    }
}

// MARK: - Adding

public extension Prop {
    /// Puts a keyframe on the curve without changing the curve: the segment it falls into is cut in two. Named curves that handles can't
    /// draw (bounce, steps…) become keyframes first. Returns its index.
    @discardableResult
    mutating func insertKey(_ t: Double, path: Bool, tolerance: Double = 0.001) -> Int {
        if let i = keyIndex(at: t, tolerance: tolerance) { return i }
        guard !keys.isEmpty else { keys = [Keyframe(t, value)]; return 0 }
        guard let i = segment(at: t) else { return extend(to: t) }
        if isFunction(i) { bakeCurve(i, path: path); return insertKey(t, path: path, tolerance: tolerance) }
        let a = keys[i], b = keys[i + 1]
        fixSides(around: i, path: path)
        if a.out == .hold { keys.insert(Keyframe(t, a.v, out: .hold), at: i + 1); return i + 1 }

        var k = Keyframe(t, keyed(at: t, path: path))
        let cuts = travel(i, path: path).indices.map { Cut(curve(i, $0, path: path), at: t) }
        // In what the two halves count: units as before, distance from their own start (turned around past the ends of a path), or their
        // own 0…1 for values that aren't numbers.
        var left = 1.0, right = 1.0
        if path {
            let p = MotionPath(a, b), s = cuts[0].v
            left = s < 0 ? -1 : 1; right = s > p.length ? -1 : 1
            if !p.isStraight {
                let l = p.handles(from: 0, to: s), r = p.handles(from: s, to: p.length)
                keys[i].pathOut = l.out; k.pathIn = l.into; k.pathOut = r.out; keys[i + 1].pathIn = r.into
            }
        } else if a.v.components == nil {
            // A curve that goes past its ends can be before the start here, or behind the end: then that half runs the other way.
            let s = cuts[0].v
            left = abs(s) > 1e-4 ? 1 / s : 0; right = abs(1 - s) > 1e-4 ? 1 / (1 - s) : 0
        }
        if a.out != .linear || b.into != .linear {
            func scaled(_ e: Ease, _ k: Double) -> Ease { Ease(speed: e.speed * k, influence: e.influence) }
            keys[i].out = .bezier; keys[i].outEase = cuts.map { scaled($0.start, left) }
            k.into = .bezier; k.intoEase = cuts.map { scaled($0.into, left) }
            k.out = .bezier; k.outEase = cuts.map { scaled($0.out, right) }
            keys[i + 1].into = .bezier; keys[i + 1].intoEase = cuts.map { scaled($0.end, right) }
        }
        keys[i].curve = nil
        keys.insert(k, at: i + 1)
        return i + 1
    }

    /// Outside a segment, sides that follow their neighbors would turn when a new keyframe comes into it: they get the speed they have.
    private mutating func fixSides(around i: Int, path: Bool) {
        if keys[i].into == .auto, i > 0 { setEase(i, into: true, dims: [], path: path) }
        if keys[i + 1].out == .auto, i + 2 < keys.count { setEase(i + 1, into: false, dims: [], path: path) }
    }

    /// A keyframe before the first or after the last one: with the same value, so nothing moves in between.
    private mutating func extend(to t: Double) -> Int {
        let head = t < keys[0].t, n = head ? 0 : keys.count - 1, near = keys[n]
        let side: Keyframe.Side = near.into == .linear && near.out == .linear ? .linear : .bezier
        func level(_ e: [Ease]) -> [Ease] { e.map { Ease(speed: 0, influence: $0.influence) } }
        if head { keys[0].intoEase = level(near.intoEase); keys[0].pathIn = nil } else { keys[n].outEase = level(near.outEase); keys[n].pathOut = nil }
        keys.insert(Keyframe(t, near.v, into: side, out: !head && near.out == .hold ? .hold : side), at: head ? 0 : n + 1)
        return head ? 0 : n + 1
    }

    /// True for a segment with a named curve that handles can't draw.
    func isFunction(_ i: Int) -> Bool {
        guard keys.indices.contains(i), keys[i].out != .hold, let c = keys[i].curve.flatMap({ Easing.named($0) }), case .function = c.shape else { return false }
        return true
    }

    /// Turns a named curve that handles can't draw into keyframes that move the same way.
    mutating func bakeCurve(_ i: Int, path: Bool) {
        guard i >= 0, i + 1 < keys.count, isFunction(i), let c = keys[i].curve.flatMap({ Easing.named($0) }) else { return }
        let old = self, a = keys[i], b = keys[i + 1], dt = b.t - a.t, motion = MotionPath(a, b)
        fixSides(around: i, path: path)
        keys[i].curve = nil
        for (n, q) in c.parts.enumerated() {
            let at = i + n
            if q.to.x < 1 - 1e-6 {
                let v: Value
                if path { v = .point(motion.at(q.to.y * motion.length)) } else if let x = a.v.components, let y = b.v.components, x.count == y.count { v = a.v.with(components: zip(x, y).map { $0 + ($1 - $0) * q.to.y }) } else { v = old.keyed(at: a.t + q.to.x * dt, path: false) }
                keys.insert(Keyframe(a.t + q.to.x * dt, v), at: at + 1)
            }
            if path, !motion.isStraight {
                let h = motion.handles(from: q.from.y * motion.length, to: q.to.y * motion.length)
                keys[at].pathOut = h.out; keys[at + 1].pathIn = h.into
            }
            setCurve(at, q.ease, path: path)
        }
    }
}

/// A segment cut in two at a time: the speeds and influences that draw the same curve again.
private struct Cut {
    let v: Double
    let start: Ease, into: Ease, out: Ease, end: Ease

    init(_ c: SegmentCurve, at t: Double) {
        typealias P = (t: Double, v: Double)
        let dt = c.t1 - c.t0, u = CubicEase.solve((t - c.t0) / dt, (c.h0.t - c.t0) / dt, (c.h1.t - c.t0) / dt)
        func mid(_ a: P, _ b: P) -> P { (a.t + (b.t - a.t) * u, a.v + (b.v - a.v) * u) }
        let p0: P = (c.t0, c.v0), p3: P = (c.t1, c.v1)
        let q0 = mid(p0, c.h0), q1 = mid(c.h0, c.h1), q2 = mid(c.h1, p3)
        let r0 = mid(q0, q1), r1 = mid(q1, q2), s = mid(r0, r1)

        /// One half, from its two ends and their handles.
        func half(_ a: P, _ ha: P, _ hb: P, _ b: P) -> (Ease, Ease) {
            let span = b.t - a.t, s0 = (ha.v - a.v) / (ha.t - a.t), s1 = (b.v - hb.v) / (b.t - hb.t)
            var x = (ha.t - a.t) / span, y = (b.t - hb.t) / span
            // A handle can't reach past the other end of its segment. Where it would have to, the closest curve takes its place.
            if max(x, y) > 1 {
                let f = Fit(from: a.v, to: b.v, s0 * span, s1 * span) { c.value(at: a.t + $0 * span) }
                x = f.out; y = f.into
            }
            return (Ease(speed: s0, influence: x * 100), Ease(speed: s1, influence: y * 100))
        }
        v = s.v
        (start, into) = half(p0, q0, r0, s)
        (out, end) = half(s, r1, q2, p3)
    }
}

extension MotionPath {
    /// The place on the curve (0…1) a distance along it.
    func place(at s: Double) -> Double {
        let len = length
        guard len > 1e-9 else { return 0 }
        if isStraight || s <= 0 || s >= len { return (s / len).clamped(0, 1) }
        let hi = table.firstIndex { $0 > s } ?? table.count - 1, lo = max(0, hi - 1)
        let f = table[hi] > table[lo] ? (s - table[lo]) / (table[hi] - table[lo]) : 0
        return (Double(lo) + f) / Double(table.count - 1)
    }

    /// The handles that draw the stretch between two distances again. They may run backwards.
    func handles(from s0: Double, to s1: Double) -> (out: Vec2, into: Vec2) {
        let u0 = place(at: s0), u1 = place(at: s1), k = (u1 - u0) / 3
        func slope(_ u: Double) -> Vec2 { Vec2(CubicEase.slope(u, a.x, b.x, c.x, d.x), CubicEase.slope(u, a.y, b.y, c.y, d.y)) }
        return (slope(u0) * k, slope(u1) * -k)
    }
}

// MARK: - Curves handles can't draw, in pieces

public extension EaseCurve {
    /// Its two handles, if two handles can draw it.
    var handles: CubicEase? {
        switch shape {
        case .linear: return CubicEase(1.0 / 6, 1.0 / 6, 5.0 / 6, 5.0 / 6)
        case .bezier(let b): return b
        case .hold, .function: return nil
        }
    }
}

extension EaseCurve {
    struct Part { let from: Vec2; let to: Vec2; let ease: EaseCurve }

    /// The curve as a row of pieces that handles can draw, cut where it turns, jumps or has a corner.
    var parts: [Part] {
        guard case .function = shape else { return [Part(from: .zero, to: Vec2(1, 1), ease: self)] }
        let n = 3000, y = (0...n).map { self(Double($0) / Double(n)) }
        func bend(_ i: Int) -> Double { abs(y[i + 1] - 2 * y[i] + y[i - 1]) }
        var cuts = [0]
        func cut(_ i: Int) { if let l = cuts.last, i - l > 4 { cuts.append(i) } }
        for i in 4..<(n - 4) {
            let before = y[i] - y[i - 1], after = y[i + 1] - y[i]
            let jump = abs(before) > 0.02, corner = abs(after) < 0.02 && bend(i) > 6 * max(bend(i - 3), bend(i + 3)) + 1e-6
            // Turns too small to see are left out.
            let turn = before * after < 0 && abs(y[i] - y[cuts[cuts.count - 1]]) > 0.002
            if jump || corner || turn { cut(i) }
        }
        cuts.append(n)
        return cuts.indices.dropLast().map { k in
            let a = cuts[k], b = cuts[k + 1], x0 = Double(a) / Double(n), x1 = Double(b) / Double(n)
            return Part(from: Vec2(x0, y[a]), to: Vec2(x1, y[b]), ease: EaseCurve.piece(y, a, b))
        }
    }

    /// The simplest ease that draws one piece: a hold before a jump, a line, or a curve with two handles.
    private static func piece(_ y: [Double], _ a: Int, _ b: Int) -> EaseCurve {
        func custom(_ s: Shape) -> EaseCurve { EaseCurve(id: "custom", name: "Custom", about: "", shape: s) }
        let rise = y[b] - y[a], count = Double(b - a)
        if abs(y[b - 1] - y[a]) < 1e-9 && abs(rise) > 0.02 { return custom(.hold) }
        func off(_ i: Int) -> Double { abs(y[i] - y[a] - rise * Double(i - a) / count) }
        if (a...b).allSatisfy({ off($0) < 2e-4 }) || abs(rise) < 1e-9 { return custom(.linear) }
        let s0 = (y[a + 2] - y[a + 1]) * count / rise, s1 = (y[b - 1] - y[b - 2]) * count / rise
        let f = Fit(from: 0, to: 1, s0, s1) { z in
            let i = Double(a) + z * count, k = min(b - 1, Int(i))
            return (y[k] + (y[k + 1] - y[k]) * (i - Double(k)) - y[a]) / rise
        }
        return custom(.bezier(CubicEase(f.out, s0 * f.out, 1 - f.into, 1 - s1 * f.into)))
    }
}

/// Finds how far the speeds at the ends of a curve have to reach (0…1 of its length) to draw it as closely as possible.
private struct Fit {
    let out: Double, into: Double

    /// `s0` and `s1` are the slopes at the ends, over the whole length.
    init(from v0: Double, to v1: Double, _ s0: Double, _ s1: Double, _ f: (Double) -> Double) {
        let at = (1..<20).map { Double($0) / 20 }, want = at.map(f)
        func error(_ a: Double, _ b: Double) -> Double {
            var worst = 0.0
            for (x, w) in zip(at, want) {
                let u = CubicEase.solve(x, a, 1 - b)
                worst = max(worst, abs(CubicEase.bezier(u, v0, v0 + s0 * a, v1 - s1 * b, v1) - w))
            }
            return worst
        }
        var a = 1.0 / 3, b = 1.0 / 3, best = error(a, b), step = 0.2
        while step > 0.002 {
            var better = false
            for (da, db) in [(step, 0), (-step, 0), (0, step), (0, -step), (step, step), (-step, -step), (step, -step), (-step, step)] {
                let x = (a + da).clamped(0.01, 1), y = (b + db).clamped(0.01, 1), e = error(x, y)
                if e < best - 1e-12 { best = e; a = x; b = y; better = true }
            }
            if !better { step /= 2 }
        }
        out = a; into = b
    }
}

// MARK: - One ease along the path, or one for each dimension

public extension Prop {
    /// Gives x and y of a position eases of their own, or one along the path again. The movement stays as it was: exactly on straight paths,
    /// closely on bent ones. (Joining different eases of x and y again can only keep their mean.)
    mutating func setSplit(_ on: Bool) {
        guard on != split else { return }
        if on { addTurns() }
        let old = self
        split = on
        for i in keys.indices.dropLast() where old.keys[i].out != .hold && old.keys[i + 1].t - old.keys[i].t > 1e-9 {
            let a = old.keys[i], b = old.keys[i + 1], p = MotionPath(a, b), d0 = p.direction(0), d1 = p.direction(1)
            let first = old.eases(i, into: false, path: on), last = old.eases(i + 1, into: true, path: on)
            if on, p.isStraight {
                func both(_ e: Ease, _ d: Vec2) -> [Ease] { [Ease(speed: e.speed * d.x, influence: e.influence), Ease(speed: e.speed * d.y, influence: e.influence)] }
                if a.out != .linear { keys[i].out = .bezier; keys[i].outEase = both(first[0], d0) }
                if b.into != .linear { keys[i + 1].into = .bezier; keys[i + 1].intoEase = both(last[0], d1) }
            } else if on {
                let dt = b.t - a.t, ends = [(p.a.x, p.d.x, d0.x, d1.x), (p.a.y, p.d.y, d0.y, d1.y)]
                let fits = ends.enumerated().map { n, e in
                    Fit(from: e.0, to: e.1, first[0].speed * e.2 * dt, last[0].speed * e.3 * dt) { x in
                        let v = old.keyed(at: a.t + x * dt, path: true).point
                        return n == 0 ? v.x : v.y
                    }
                }
                keys[i].out = .bezier; keys[i + 1].into = .bezier
                keys[i].outEase = zip(fits, ends).map { Ease(speed: first[0].speed * $1.2, influence: $0.out * 100) }
                keys[i + 1].intoEase = zip(fits, ends).map { Ease(speed: last[0].speed * $1.3, influence: $0.into * 100) }
            } else {
                let move = p.d - p.a, wx = abs(move.x), wy = abs(move.y), all = wx + wy
                func one(_ e: [Ease], _ d: Vec2) -> [Ease] {
                    guard e.count > 1 else { return e }
                    let reach = all > 1e-9 ? (e[0].influence * wx + e[1].influence * wy) / all : (e[0].influence + e[1].influence) / 2
                    return [Ease(speed: e[0].speed * d.x + e[1].speed * d.y, influence: reach)]
                }
                if a.out == .bezier { keys[i].outEase = one(first, d0) }
                if b.into == .bezier { keys[i + 1].intoEase = one(last, d1) }
            }
        }
    }

    /// Where a bent path turns around in x or in y it gets keyframes: only between them can each of the two have a curve of its own.
    private mutating func addTurns() {
        for i in keys.indices.dropLast().reversed() where isFunction(i) && !MotionPath(keys[i], keys[i + 1]).isStraight { bakeCurve(i, path: true) }
        for i in keys.indices.dropLast().reversed() where keys[i].out != .hold && !MotionPath(keys[i], keys[i + 1]).isStraight {
            let t0 = keys[i].t, dt = keys[i + 1].t - t0, n = 240
            let at = (0...n).map { keyed(at: t0 + dt * Double($0) / Double(n), path: true).point }
            var turns: [Double] = []
            for way in [at.map(\.x), at.map(\.y)] {
                var last = way[0]
                for k in 1..<n where (way[k] - way[k - 1]) * (way[k + 1] - way[k]) < 0 || (way[k] == way[k + 1] && way[k] != way[k - 1]) {
                    // Turns too small to see, and ones right next to a keyframe, are left out.
                    if abs(way[k] - last) > 0.5, k > n / 25, k < n - n / 25 { turns.append(t0 + dt * Double(k) / Double(n)); last = way[k] }
                }
            }
            for t in turns.sorted(by: >) { insertKey(t, path: true, tolerance: dt / 50) }
        }
    }
}
