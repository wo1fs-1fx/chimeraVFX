import EditCore
import Foundation

/// How a movement gets from one keyframe to the next, as the handles people drag in the graph editor. The set is small, so
/// everything moves as if it belonged together. The handles sit at slightly odd places on purpose: that is how keyframes made
/// by a preset are told from ones made by hand (see `Layer.find`).
struct Curve: Sendable, Equatable {
    let x1: Double, y1: Double, x2: Double, y2: Double
    var hold = false
    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2 }

    /// Full speed at once, then a long soft landing: for what comes from out of sight.
    static let settle = Curve(0.165, 0.98, 0.305, 1)
    /// The same, gentler: for short ways that are seen from the start.
    static let arrive = Curve(0.225, 0.94, 0.355, 1)
    /// A strong start that comes to rest at the top of an overshoot.
    static let attack = Curve(0.205, 0.66, 0.375, 1)
    /// From one side of a swing to the other.
    static let swing = Curve(0.365, 0, 0.635, 1)
    /// Slow, fast, slow: for moves whose start and end are both seen.
    static let turn = Curve(0.655, 0, 0.335, 1)
    /// Hardly moves, crosses in a flash, lands softly.
    static let whip = Curve(0.815, 0, 0.165, 1)
    /// Takes its time to get going, then is gone: for what leaves the frame.
    static let depart = Curve(0.635, 0, 0.815, 0.12)
    /// The same, gentler: for short ways out that fade.
    static let release = Curve(0.505, 0, 0.785, 0.32)
    /// Opacity.
    static let fade = Curve(0.385, 0, 0.585, 1)
    /// Lets go slowly and is firm to the end: how the size follows a shake that calms down.
    static let relax = Curve(0.405, 0, 0.845, 1)
    /// Free fall, and its mirror image, the way up.
    static let fall = Curve(1.0 / 3, 0, 2.0 / 3, 1.0 / 3)
    static let rise = Curve(1.0 / 3, 2.0 / 3, 2.0 / 3, 1)
    /// Constant speed.
    static let even = Curve(0.305, 0.305, 0.695, 0.695)
    /// Stays, then jumps.
    static let step: Curve = { var c = Curve(0, 0, 1, 1); c.hold = true; return c }()
    /// After the last keyframe there is nothing to shape.
    static let end = even

    /// Influences in percent, and speeds as multiples of the average.
    var influences: (out: Double, into: Double) { (x1 * 100, (1 - x2) * 100) }
    var ratios: (out: Double, into: Double) { (y1 / x1, (1 - y2) / (1 - x2)) }
}

// MARK: - Working with keyframes

/// Tools the presets need on top of what `Prop` has. `path` says whether a position follows a path (one speed) or keeps x and y apart.
extension Prop {
    /// Keyframes from times, values and the curve that follows each.
    init(_ list: [(t: Double, v: Value, curve: Curve)], path: Bool) {
        self.init(list.last?.v ?? .number(0), keys: list.map { Keyframe($0.t, $0.v) })
        for i in keys.indices.dropLast() { shape(i, list[i].curve, path: path) }
    }

    mutating func shape(_ i: Int, _ c: Curve, path: Bool) {
        if c.hold { keys[i].out = .hold; return }
        let dt = keys[i + 1].t - keys[i].t, mean = travel(i, path: path).map { $0 / dt }
        keys[i].out = .bezier
        keys[i].outEase = mean.map { Ease(speed: $0 * c.ratios.out, influence: c.influences.out) }
        keys[i + 1].into = .bezier
        keys[i + 1].intoEase = mean.map { Ease(speed: $0 * c.ratios.into, influence: c.influences.into) }
    }

    /// Gives the keyframes new times; the curves between them keep their shape.
    mutating func retime(_ t: [Double]) {
        for i in keys.indices.dropLast() {
            let k = (keys[i + 1].t - keys[i].t) / max(1e-9, t[i + 1] - t[i])
            keys[i].outEase = keys[i].outEase.map { Ease(speed: $0.speed * k, influence: $0.influence) }
            keys[i + 1].intoEase = keys[i + 1].intoEase.map { Ease(speed: $0.speed * k, influence: $0.influence) }
        }
        for i in keys.indices { keys[i].t = t[i] }
    }

    func moves(_ i: Int, path: Bool) -> Bool { travel(i, path: path).contains { abs($0) > 1e-9 } }

    /// The same speed all through a segment.
    func isEven(_ i: Int, path: Bool) -> Bool {
        travel(i, path: path).indices.allSatisfy { d in
            let c = curve(i, d, path: path), dt = c.t1 - c.t0, dv = c.v1 - c.v0
            return [0.2, 0.5, 0.8].allSatisfy { abs(c.value(at: c.t0 + dt * $0) - c.v0 - dv * $0) < 1e-4 * (1 + abs(dv)) }
        }
    }

    /// How fast it leaves keyframe `i` (`after`) or reaches it, for each dimension, also when it follows a path.
    func velocity(_ i: Int, after: Bool, path: Bool) -> [Double] {
        let s = after ? i : i - 1, n = keys[i].v.components?.count ?? 1
        guard s >= 0, s + 1 < keys.count else { return Array(repeating: 0, count: n) }
        if path {
            let v = curve(s, 0, path: true).speed(at: keys[i].t), d = MotionPath(keys[s], keys[s + 1]).direction(after ? 0 : 1)
            return [d.x * v, d.y * v]
        }
        return (0..<n).map { curve(s, $0, path: false).speed(at: keys[i].t) }
    }

    /// Puts a keyframe at a time without changing the movement: the curve is cut in two and both halves keep their shape.
    @discardableResult
    mutating func cut(at t: Double, path: Bool) -> Int {
        if let i = keyIndex(at: t, tolerance: 1e-5) { return i }
        let v = keyed(at: t, path: path)
        guard let i = segment(at: t) else {
            let place = keys.firstIndex { $0.t > t } ?? keys.count
            keys.insert(Keyframe(t, v), at: place)
            return place
        }
        var k = Keyframe(t, v)
        let straight = keys[i].out == .linear && keys[i + 1].into == .linear && keys[i].curve == nil && keys[i].pathOut == nil && keys[i + 1].pathIn == nil
        if keys[i].out == .hold {
            k.out = .hold
        } else if !straight {
            freeze(i, path: path)
            freeze(i + 1, path: path)
            let curves = (0..<(path ? 1 : (v.components?.count ?? 1))).map { curve(i, $0, path: path) }
            // A bounce or a spring has no handles to divide: it is carried on at the speed it has here.
            if keys[i].curve != nil, curves.contains(where: { $0.function != nil }) {
                keys[i].curve = nil
                k.intoEase = curves.map { Ease(speed: $0.speed(at: t)) }
                k.outEase = k.intoEase
                keys[i].outEase = curves.map { _ in .easy }
                keys[i + 1].intoEase = curves.map { _ in .easy }
            } else {
                let halves = curves.map { c in
                    let b = Bezier(Vec2(c.t0, c.v0), Vec2(c.h0.t, c.h0.v), Vec2(c.h1.t, c.h1.v), Vec2(c.t1, c.v1))
                    return b.split(b.parameter(x: t))
                }
                keys[i].outEase = halves.map(\.0.leaving); k.intoEase = halves.map(\.0.reaching)
                k.outEase = halves.map(\.1.leaving); keys[i + 1].intoEase = halves.map(\.1.reaching)
            }
            keys[i].out = .bezier; k.into = .bezier
            k.out = .bezier; keys[i + 1].into = .bezier
            let m = MotionPath(keys[i], keys[i + 1])
            if path, !m.isStraight {
                let b = Bezier(m.a, m.b, m.c, m.d), (x, y) = b.split(b.parameter(nearest: v.point))
                keys[i].pathOut = x.b - x.a; k.pathIn = x.c - x.d
                k.pathOut = y.b - y.a; keys[i + 1].pathIn = y.c - y.d
            }
        }
        keys.insert(k, at: i + 1)
        return i + 1
    }

    /// Writes the speeds of an automatic keyframe down, so new neighbors don't change them.
    private mutating func freeze(_ i: Int, path: Bool) {
        let dims = path ? 1 : (keys[i].v.components?.count ?? 1)
        let into = keys[i].into == .auto && i > 0 ? (0..<dims).map { Ease(speed: curve(i - 1, $0, path: path).speed(at: keys[i].t)) } : nil
        let out = keys[i].out == .auto && i + 1 < keys.count ? (0..<dims).map { Ease(speed: curve(i, $0, path: path).speed(at: keys[i].t)) } : nil
        if let into { keys[i].into = .bezier; keys[i].intoEase = into }
        if let out { keys[i].out = .bezier; keys[i].outEase = out }
    }

    /// Replaces everything before `t` by a steady way there: standing still when it stands still then, else at the speed it has then.
    mutating func leadIn(from a: Double, to t: Double, path: Bool) {
        guard let first = keys.first, let last = keys.last, first.t < t - 1e-6 else { return }
        if last.t <= t + 1e-6 { value = last.v; keys = []; return }
        let i = cut(at: t, path: path), start = keys[i].v.moved(velocity(i, after: true, path: path), a - t), eased = keys[i].out == .bezier
        keys.removeFirst(i)
        keys[0].into = .linear; keys[0].intoEase = []; keys[0].pathIn = nil
        if let start, a < t - 1e-6 {
            keys.insert(Keyframe(a, start), at: 0)
            if eased { shape(0, .even, path: path) }
        }
        collapse()
    }

    /// The same for everything after `t`.
    mutating func leadOut(from t: Double, to b: Double, path: Bool) {
        guard let first = keys.first, let last = keys.last, last.t > t + 1e-6 else { return }
        if first.t >= t - 1e-6 { value = first.v; keys = []; return }
        let i = cut(at: t, path: path), stop = keys[i].v.moved(velocity(i, after: false, path: path), b - t), eased = keys[i].into == .bezier
        keys.removeSubrange((i + 1)...)
        keys[i].out = .linear; keys[i].outEase = []; keys[i].pathOut = nil; keys[i].curve = nil
        if let stop, b > t + 1e-6 {
            keys.append(Keyframe(b, stop))
            if eased { shape(i, .even, path: path) }
        }
        collapse()
    }

    /// Joins keyframes `i` and `i + 1` by a smooth way that keeps the speed on both outer sides.
    mutating func bridge(_ i: Int, path: Bool) {
        let a = i > 0 ? velocity(i, after: false, path: path) : [], b = i + 2 < keys.count ? velocity(i + 1, after: true, path: path) : []
        keys[i].out = .bezier; keys[i].curve = nil; keys[i].pathOut = nil
        keys[i + 1].into = .bezier; keys[i + 1].pathIn = nil
        guard path else {
            keys[i].outEase = a.isEmpty ? [.easy] : a.map { Ease(speed: $0) }
            keys[i + 1].intoEase = b.isEmpty ? [.easy] : b.map { Ease(speed: $0) }
            return
        }
        keys[i].outEase = [Ease(speed: hypot(a.first ?? 0, a.last ?? 0))]
        keys[i + 1].intoEase = [Ease(speed: hypot(b.first ?? 0, b.last ?? 0))]
    }

    /// Keyframes that all say the same are a fixed value.
    mutating func collapse() {
        guard let v = keys.first?.v, keys.allSatisfy({ $0.v == v }) else { return }
        value = v
        keys = []
    }

    /// Takes a keyframe out when the movement is the same without it: one that `cut` put in, once nothing needs it any more.
    mutating func dropIdle(at t: Double, path: Bool) {
        guard let i = keyIndex(at: t, tolerance: 1e-5) else { return }
        if keys.count == 1 { value = keys[0].v; keys = []; return }
        var plain = self
        plain.keys.remove(at: i)
        var tries: [Prop] = []
        if i > 0, i + 1 < keys.count, keys[i - 1].out == .bezier || keys[i].out == .bezier {
            var even = plain
            even.shape(i - 1, .even, path: path)
            tries.append(even)
            let k = keys[i], left = k.t - keys[i - 1].t, right = keys[i + 1].t - k.t, whole = left + right
            if keys[i - 1].out == .bezier, k.into == .bezier, k.out == .bezier, keys[i + 1].into == .bezier, k.intoEase.count == k.outEase.count,
               keys[i - 1].outEase.count == k.intoEase.count, keys[i + 1].intoEase.count == k.outEase.count {
                // The two halves of a divided curve still know the whole one.
                var uncut = plain
                for d in k.intoEase.indices {
                    let x = k.intoEase[d].influence * left, y = k.outEase[d].influence * right, u = x / (x + y)
                    uncut.keys[i - 1].outEase[d].influence = (keys[i - 1].outEase[d].influence * left / u / whole).clamped(0.1, 100)
                    uncut.keys[i].intoEase[d].influence = (keys[i + 1].intoEase[d].influence * right / (1 - u) / whole).clamped(0.1, 100)
                }
                tries.append(uncut)
            }
        }
        tries.append(plain)
        let a = i > 0 ? keys[i - 1].t : t - 1, b = i + 1 < keys.count ? keys[i + 1].t : t + 1
        func same(_ p: Prop) -> Bool {
            (0...16).allSatisfy { n in
                let at = a + (b - a) * Double(n) / 16
                guard let x = keyed(at: at, path: path).components, let y = p.keyed(at: at, path: path).components else { return false }
                return zip(x, y).allSatisfy { (p: Double, q: Double) -> Bool in abs(p - q) <= 2e-4 * (1 + abs(p)) }
            }
        }
        if let p = tries.first(where: same) { self = p }
    }

    /// Gives x and y curves of their own. Straight ways stay exactly as they are; bent ones get keyframes in between until nobody can see a difference.
    mutating func splitDimensions() {
        guard !split else { return }
        var done = 0
        while true {
            let p = divided()
            let off = keys.indices.dropLast().first { i in
                guard keys[i].out != .hold, keys[i].pathOut != nil || keys[i + 1].pathIn != nil else { return false }
                return [0.25, 0.5, 0.75].contains { f in
                    let t = keys[i].t + (keys[i + 1].t - keys[i].t) * f
                    return (keyed(at: t, path: true).point - p.keyed(at: t, path: false).point).length > 0.3
                }
            }
            guard let i = off, done < 40 else { self = p; return }
            cut(at: (keys[i].t + keys[i + 1].t) / 2, path: true)
            done += 1
        }
    }

    private func divided() -> Prop {
        var p = self
        for i in keys.indices {
            func eases(_ side: Keyframe.Side, _ list: [Ease], after: Bool) -> [Ease] {
                side == .bezier ? velocity(i, after: after, path: true).map { Ease(speed: $0, influence: list.first?.influence ?? 100.0 / 3) } : []
            }
            // An automatic speed along a bend is another one for x and y.
            for after in [false, true] {
                let bent = after ? (i + 1 < keys.count && (keys[i].pathOut != nil || keys[i + 1].pathIn != nil)) : (i > 0 && (keys[i].pathIn != nil || keys[i - 1].pathOut != nil))
                let side = after ? keys[i].out : keys[i].into, eased = bent && (side == .auto || side == .linear), list = eased ? eases(.bezier, side == .linear ? [Ease(influence: 100.0 / 6)] : [], after: after) : eases(side, after ? keys[i].outEase : keys[i].intoEase, after: after)
                if after { p.keys[i].outEase = list; if eased { p.keys[i].out = .bezier } } else { p.keys[i].intoEase = list; if eased { p.keys[i].into = .bezier } }
            }
            p.keys[i].pathIn = nil; p.keys[i].pathOut = nil
        }
        p.split = true
        return p
    }

    /// The opposite, where x and y do the same all the time: one way with one speed.
    mutating func joinDimensions() {
        guard split else { return }
        var p = self
        p.split = false
        for i in keys.indices.dropLast() where keys[i].out != .hold {
            let way = keys[i + 1].v.point - keys[i].v.point, far = way.length
            guard far > 1e-9 else {
                p.keys[i].outEase = Array(keys[i].outEase.prefix(1)); p.keys[i + 1].intoEase = Array(keys[i + 1].intoEase.prefix(1))
                continue
            }
            let d = abs(way.x) > abs(way.y) ? 0 : 1, k = far / abs(d == 0 ? way.x : way.y) * ((d == 0 ? way.x : way.y) < 0 ? -1 : 1)
            func along(_ e: [Ease]) -> [Ease] { e.isEmpty ? [] : [Ease(speed: e[min(d, e.count - 1)].speed * k, influence: e[min(d, e.count - 1)].influence)] }
            p.keys[i].outEase = along(keys[i].outEase)
            p.keys[i + 1].intoEase = along(keys[i + 1].intoEase)
        }
        guard let first = keys.first, let last = keys.last else { split = false; return }
        let n = keys.count * 8
        for i in 0...n {
            let t = first.t + (last.t - first.t) * Double(i) / Double(n)
            if (keyed(at: t, path: false).point - p.keyed(at: t, path: true).point).length > 0.01 { return }
        }
        self = p
    }
}

extension Value {
    /// Further on after some seconds at a speed (one for each dimension); nil when it stands still.
    func moved(_ speed: [Double], _ dt: Double) -> Value? {
        guard let c = components, c.count == speed.count, speed.contains(where: { abs($0) > 1e-4 }) else { return nil }
        return with(components: zip(c, speed).map { $0 + $1 * dt })
    }
}

/// A cubic curve in the plane: a segment of a graph (time, value) or of a motion path.
struct Bezier {
    let a: Vec2, b: Vec2, c: Vec2, d: Vec2
    init(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) { self.a = a; self.b = b; self.c = c; self.d = d }

    func at(_ u: Double) -> Vec2 { split(u).0.d }

    func split(_ u: Double) -> (Bezier, Bezier) {
        func mid(_ p: Vec2, _ q: Vec2) -> Vec2 { p + (q - p) * u }
        let ab = mid(a, b), bc = mid(b, c), cd = mid(c, d), abc = mid(ab, bc), bcd = mid(bc, cd), m = mid(abc, bcd)
        return (Bezier(a, ab, abc, m), Bezier(m, bcd, cd, d))
    }

    /// Where x is reached, for curves whose x never goes back.
    func parameter(x: Double) -> Double {
        var lo = 0.0, hi = 1.0
        for _ in 0..<44 { let m = (lo + hi) / 2; if at(m).x < x { lo = m } else { hi = m } }
        return (lo + hi) / 2
    }

    func parameter(nearest p: Vec2) -> Double {
        let far = (0...200).map { (at(Double($0) / 200) - p).length }
        return Double(far.indices.min { far[$0] < far[$1] } ?? 0) / 200
    }

    /// The handles of a graph segment as eases.
    var leaving: Ease { let t = b.x - a.x; return t > 1e-9 ? Ease(speed: (b.y - a.y) / t, influence: t / (d.x - a.x) * 100) : Ease(speed: 0, influence: 0.1) }
    var reaching: Ease { let t = d.x - c.x; return t > 1e-9 ? Ease(speed: (d.y - c.y) / t, influence: t / (d.x - a.x) * 100) : Ease(speed: 0, influence: 0.1) }
}

// MARK: - One movement on top of another

extension Prop {
    /// Keyframes hardly apart become one: the last of them, or where it `leaves` from. (On a clip of one frame a movement has them all in no time.)
    private mutating func gather(_ marks: [Double], leaves: Bool) {
        var out: [Keyframe] = []
        for var k in keys {
            k.t = marks.last { $0 <= k.t } ?? k.t
            if out.last?.t != k.t { out.append(k) } else if out.count > 1 || !leaves { out[out.count - 1] = k }
        }
        keys = out
    }

    /// This property with a movement on top: added to it, or multiplied when the movement's numbers are factors.
    func with(_ movement: Prop, times: Bool, path follows: Bool, leaves: Bool = false) -> Prop {
        var base = self, over = movement, path = follows, marks: [Double] = []
        func align() {
            marks = []
            for t in (base.keys + over.keys).map(\.t).sorted() where t - (marks.last ?? -.infinity) > .sameTime { marks.append(t) }
            base.gather(marks, leaves: leaves); over.gather(marks, leaves: leaves)
            for t in marks { base.cut(at: t, path: path); over.cut(at: t, path: path) }
        }
        align()
        if path, marks.indices.dropLast().contains(where: { base.moves($0, path: true) && over.moves($0, path: true) }) {
            // Two ways at once have no speed in common: x and y get curves of their own.
            base.splitDimensions(); over.splitDimensions()
            path = false
            align()
        }
        let spans = marks.indices.dropLast()
        var out = self
        out.split = base.split
        out.keys = marks.indices.map { i in
            var k = Keyframe(marks[i], base.keys[i].v.joined(over.keys[i].v, times: times))
            if i == 0 { k.into = base.keys[i].into; k.intoEase = base.keys[i].intoEase }
            if i == marks.count - 1 { k.out = base.keys[i].out; k.outEase = base.keys[i].outEase }
            return k
        }
        for i in spans {
            let bm = base.moves(i, path: path), om = over.moves(i, path: path) || (!bm && over.keys[i].out != .linear)
            if !om || !bm {
                // Only one of them moves: its curve stays as it is.
                let a = om ? over.keys[i] : base.keys[i], z = om ? over.keys[i + 1] : base.keys[i + 1]
                let still = times ? (om ? base.keys[i].v : over.keys[i].v).components : nil
                func scaled(_ e: [Ease]) -> [Ease] {
                    guard let k = still else { return e }
                    return e.enumerated().map { Ease(speed: $1.speed * k[min($0, k.count - 1)], influence: $1.influence) }
                }
                out.keys[i].out = a.out; out.keys[i].outEase = scaled(a.outEase); out.keys[i].curve = a.curve; out.keys[i].pathOut = a.pathOut
                out.keys[i + 1].into = z.into; out.keys[i + 1].intoEase = scaled(z.intoEase); out.keys[i + 1].pathIn = z.pathIn
                continue
            }
            if base.keys[i].out == .hold || over.keys[i].out == .hold { out.keys[i].out = .hold; continue }
            let even = over.isEven(i, path: path)
            if even, base.keys[i].curve != nil { out.keys[i].curve = base.keys[i].curve; continue }
            for d in 0..<(base.keys[i].v.components?.count ?? 1) {
                let b = base.curve(i, d, path: path), o = over.curve(i, d, path: path), lead = even ? b : o, dt = marks[i + 1] - marks[i]
                func speed(_ t: Double) -> Double {
                    let x = b.speed(at: t), y = o.speed(at: t)
                    return times ? x * o.value(at: t) + b.value(at: t) * y : x + y
                }
                out.keys[i].outEase.append(Ease(speed: speed(marks[i]), influence: (lead.h0.t - lead.t0) / dt * 100))
                out.keys[i + 1].intoEase.append(Ease(speed: speed(marks[i + 1]), influence: (lead.t1 - lead.h1.t) / dt * 100))
            }
            out.keys[i].out = .bezier
            out.keys[i + 1].into = .bezier
        }
        return out
    }

    /// The opposite of `with`: what these keyframes add to a base that is still, or moves steadily at `slope`, while they last.
    func without(_ base: Prop, slope: [Double], times: Bool, path: Bool) -> Prop {
        var out = Prop(value, keys: keys, split: split)
        for i in keys.indices {
            guard let v = keys[i].v.components, let b = base.keyed(at: keys[i].t, path: path).components, v.count == b.count else { continue }
            let o = zip(v, b).map { (x: Double, y: Double) -> Double in
                if !times { return x - y }
                return abs(y) > 1e-9 ? x / y : 1
            }
            out.keys[i].v = keys[i].v.with(components: o)
            func rest(_ list: [Ease]) -> [Ease] {
                path ? list : list.enumerated().map { d, e in
                    guard d < v.count, d < slope.count else { return e }
                    let speed = times ? (abs(b[d]) > 1e-9 ? (e.speed - slope[d] * o[d]) / b[d] : 0) : e.speed - slope[d]
                    return Ease(speed: speed, influence: e.influence)
                }
            }
            out.keys[i].intoEase = rest(keys[i].intoEase)
            out.keys[i].outEase = rest(keys[i].outEase)
        }
        return out
    }
}

extension Value {
    func joined(_ o: Value, times: Bool) -> Value {
        guard let x = components, let y = o.components, x.count == y.count else { return self }
        return with(components: zip(x, y).map { a, b in
            // Without the crumbs that adding and multiplying leave: 106.60000000000001.
            let v = times ? a * b : a + b, even = (v * 1e6).rounded() / 1e6
            return abs(v - even) < 1e-9 ? even : v
        })
    }
}
