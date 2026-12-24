import Foundation

public extension Prop {
    /// Spreads keyframes of a path in time so that the movement runs through them evenly: from the keyframe before them to the one after them as in
    /// a single move, with the eases these two have. Where the keyframes are stays; when they are follows from how far along the way they lie. The
    /// first and the last one keep their time. Says how many were spread.
    @discardableResult
    mutating func rove(_ list: some Sequence<Int>) -> Int {
        let some = Set(list).filter { $0 > 0 && $0 < keys.count - 1 }.sorted()
        var count = 0, i = 0
        while i < some.count {
            var j = i
            while j + 1 < some.count, some[j + 1] == some[j] + 1 { j += 1 }
            if glide(some[i] - 1, some[j] + 1) { count += j - i + 1 }
            i = j + 1
        }
        return count
    }

    /// Makes one move from keyframe `a` to keyframe `b` through all that lie between them.
    private mutating func glide(_ a: Int, _ b: Int) -> Bool {
        let start = keys[a].t, long = keys[b].t - start, gap = 0.001
        // How far along the way each of them lies.
        var way = [0.0]
        for i in a..<b { way.append(way[i - a] + travel(i, path: true)[0]) }
        let far = way[b - a]
        guard far > 1e-6, long > gap * Double(b - a) else { return false }
        let old = (a..<b).map { curve($0, 0, path: true) }, even = keys[a].out.isStraight && keys[b].into.isStraight
        // The movement before and after stays as it is: a smooth side is written down with the speed it has now.
        if a > 0, keys[a].into == .auto { setEase(a, into: true) }
        if b < keys.count - 1, keys[b].out == .auto { setEase(b, into: false) }
        for i in a..<b { keys[i].curve = nil }
        guard !even else {
            for i in a + 1..<b { keys[i].t = start + long * way[i - a] / far; keys[i].into = .linear; keys[i].out = .linear; keys[i].intoEase = []; keys[i].outEase = [] }
            keys[a].out = .linear; keys[b].into = .linear
            keepApart(a, b, gap)
            return true
        }

        // The whole move as one curve of time and distance, in seconds and pixels. Its handles are those of the two at the ends, as long in the
        // whole move as they are now in their part of it.
        let parts = shares(old, long), none = (t: long / 6, v: far / 6)
        func handle(_ t: Double, _ v: Double, _ part: Double) -> (t: Double, v: Double) { let k = min(long / max(t, 1e-9), 1 / part); return (t * k, v * k) }
        let first = old[0], last = old[old.count - 1]
        let out = keys[a].out.isStraight ? none : handle(first.h0.t - first.t0, first.h0.v - first.v0, parts[0])
        let into = keys[b].into.isStraight ? none : handle(last.t1 - last.h1.t, last.v1 - last.h1.v, parts[parts.count - 1])
        func time(_ u: Double) -> Double { CubicEase.bezier(u, 0, out.t, long - into.t, long) }
        func place(_ u: Double) -> Double { CubicEase.bezier(u, 0, out.v, far - into.v, far) }
        // Where along the curve each keyframe is reached: the first time, should the move swing past its end or back at its start.
        var at = [0.0]
        for i in 1..<(b - a) {
            var lo = at[i - 1], hi = lo
            while hi < 1, place(hi) < way[i] { lo = hi; hi = min(1, hi + 1.0 / 256) }
            for _ in 0..<40 { let m = (lo + hi) / 2; if place(m) < way[i] { lo = m } else { hi = m } }
            at.append(hi)
            keys[a + i].t = start + time(hi)
        }
        at.append(1)
        keepApart(a, b, gap)
        // A part of the curve is such a curve itself.
        for i in a..<b {
            let u = at[i - a], w = at[i - a + 1], third = (w - u) / 3, dt = keys[i + 1].t - keys[i].t
            func ease(_ u: Double) -> Ease {
                let share = (CubicEase.slope(u, 0, out.t, long - into.t, long) * third / dt * 100).clamped(0.1, 100)
                return Ease(speed: CubicEase.slope(u, 0, out.v, far - into.v, far) * third / (share / 100 * dt), influence: share)
            }
            keys[i].out = .bezier; keys[i].outEase = [ease(u)]
            keys[i + 1].into = .bezier; keys[i + 1].intoEase = [ease(w)]
        }
        return true
    }

    /// How much of the move each part of it is. Keyframes that were spread before are parts of one curve, and the lengths of the handles at each of
    /// them say how it was divided: spread again they stay where they are. Of others it is the time they take.
    private func shares(_ parts: [SegmentCurve], _ long: Double) -> [Double] {
        let plain = parts.map { ($0.t1 - $0.t0) / long }
        var out = [1.0]
        for (l, r) in zip(parts, parts.dropFirst()) { out.append(out[out.count - 1] * (r.h0.t - r.t0) / max(1e-9, l.t1 - l.h1.t)) }
        let sum = out.reduce(0, +)
        out = out.map { $0 / sum }
        let h0 = (parts[0].h0.t - parts[0].t0) / out[0], h1 = (parts[parts.count - 1].t1 - parts[parts.count - 1].h1.t) / out[out.count - 1]
        var u = 0.0
        for (p, share) in zip(parts, out).dropLast() {
            u += share
            guard abs(CubicEase.bezier(u, 0, h0, long - h1, long) - (p.t1 - parts[0].t0)) < 1e-3 * long else { return plain }
        }
        return out
    }

    private mutating func setEase(_ i: Int, into: Bool) {
        let c = curve(into ? i - 1 : i, 0, path: true), t = into ? c.t1 - c.h1.t : c.h0.t - c.t0, v = into ? c.v1 - c.h1.v : c.h0.v - c.v0, e = Ease(speed: v / max(t, 1e-9), influence: t / max(c.t1 - c.t0, 1e-9) * 100)
        if into { keys[i].into = .bezier; keys[i].intoEase = [e] } else { keys[i].out = .bezier; keys[i].outEase = [e] }
    }

    /// Keyframes at the same place would come at the same time.
    private mutating func keepApart(_ a: Int, _ b: Int, _ gap: Double) {
        for i in a + 1..<b { keys[i].t = max(keys[i].t, keys[i - 1].t + gap) }
        for i in (a + 1..<b).reversed() { keys[i].t = min(keys[i].t, keys[i + 1].t - gap) }
    }
}

private extension Keyframe.Side {
    var isStraight: Bool { self == .linear || self == .hold }
}
