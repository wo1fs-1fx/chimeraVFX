import Foundation

// Movements turned into keyframes: what an expression does, or something in a video, is looked at frame by frame, and drawn again with as few
// keyframes as it takes.

public extension Evaluator {
    /// The same movement without the expression. nil when there is none, or when it doesn't work.
    func baked(_ p: Prop, _ spec: ParamSpec, clip: Clip, key: String) -> Prop? {
        guard p.expression != nil else { return nil }
        let step = comp.frame, count = max(1, Int((clip.duration / step).rounded()))
        let all = (0...count).map { value(p, spec, clip: clip, at: min(clip.duration, Double($0) * step), key: key) }
        guard errors[key] == nil else { return nil }
        // As exact as can be seen: a quarter of a pixel, a two thousandth of the slider.
        let wide = (spec.slider ?? spec.range).map { $0.upperBound - $0.lowerBound } ?? 100, near = spec.unit == .px ? 0.25 : max(1e-4, min(wide, 1e5) / 2000)
        let list = all.compactMap(\.components)
        var out = Prop(all[0], split: spec.isPosition)
        if list.count == all.count, !spec.integer, ![.toggle, .choice].contains(spec.kind) {
            // A gentle movement isn't flattened: no further from it than a two hundredth of its size.
            var size = 0.0
            for d in list[0].indices { let row = list.map { $0[d] }; size = max(size, row.max()! - row.min()!) }
            out.keys = Fit(list, near: min(near, max(1e-4, size / 200))).keys(step) { all[$0].with(components: list[$0]) }
        } else {
            // What can't be half way changes from one frame to the next.
            for i in 0..<count where i == 0 || all[i] != all[i - 1] { out.keys.append(Keyframe(Double(i) * step, all[i], out: .hold)) }
        }
        if out.keys.count == 1 || out.keys.allSatisfy({ $0.v == all[0] }) { out.keys = [] }
        return out
    }
}

public extension Keyframe {
    /// As few keyframes as it takes to come within `near` of samples that are `step` seconds apart. `value` makes the value of one of them.
    static func through(_ samples: [[Double]], step: Double, near: Double, _ value: (Int) -> Value) -> [Keyframe] {
        samples.count > 1 ? Fit(samples, near: near).keys(step, value) : samples.isEmpty ? [] : [Keyframe(0, value(0))]
    }
}

/// Curves through samples that are a step apart: each goes as far as it stays near all of them.
private struct Fit {
    let v: [[Double]], near: Double
    /// For each sample the next one, itself included, after which the value jumps. No curve goes over a jump.
    private var ends: [Int]

    init(_ all: [[Double]], near: Double) {
        self.near = near
        var v = all
        func way(_ i: Int) -> Double { zip(v[i], v[i + 1]).map { abs($0 - $1) }.max() ?? 0 }
        // The very end of a clip isn't shown any more: when it jumps just there, nobody sees it.
        if v.count > 3, way(v.count - 2) > 4 * way(v.count - 3) + 4 * near { v.removeLast() }
        self.v = v
        let ways = v.indices.dropLast().map(way)
        ends = Array(repeating: v.count - 1, count: v.count)
        for i in ways.indices.reversed() {
            // By much more than just before and just after it.
            let around = max(i > 0 ? ways[i - 1] : 0, i + 1 < ways.count ? ways[i + 1] : 0)
            ends[i] = ways[i] > 4 * around + 4 * near ? i : ends[i + 1]
        }
    }

    /// A curve to another sample, and how fast it begins and ends for each number, in units a step.
    private struct Stretch { var to: Int; var out: [Double], into: [Double]; var straight: Bool }

    func keys(_ step: Double, _ value: (Int) -> Value) -> [Keyframe] {
        var keys = [Keyframe(0, value(0))], at = 0, rested = false
        while at < v.count - 1 {
            let n = keys.count - 1
            if ends[at] == at {
                // A value that rests and then jumps needs no second keyframe before the jump.
                if rested, n > 0 { keys.removeLast(); keys[n - 1].out = .hold } else { keys[n].out = .hold }
                at += 1
                keys.append(Keyframe(Double(at) * step, value(at)))
                rested = false
                continue
            }
            let s = turned(longest(from: at), at)
            if !s.straight { keys[n].out = .bezier; keys[n].outEase = s.out.map { Ease(speed: $0 / step) } }
            keys.append(Keyframe(Double(s.to) * step, value(s.to), into: s.straight ? .linear : .bezier, intoEase: s.straight ? [] : s.into.map { Ease(speed: $0 / step) }))
            rested = s.straight && v[at] == v[s.to]
            at = s.to
        }
        // Before the first keyframe and after the last it rests anyway.
        if rested { keys.removeLast() }
        if keys.count > 1, keys[0].out == .linear, keys[0].v == keys[1].v { keys.removeFirst() }
        return keys
    }

    private func longest(from a: Int) -> Stretch {
        let mean = rise(a, a + 1), end = ends[a]
        var good = Stretch(to: a + 1, out: mean, into: mean, straight: true), far = 2
        while a + far <= end, let s = stretch(a, a + far) { good = s; far *= 2 }
        // The end lies between the last one that fits and the first that doesn't.
        var bad = min(end + 1, a + far)
        while bad - good.to > 1 { let m = (good.to + bad) / 2; if let s = stretch(a, m) { good = s } else { bad = m } }
        return good
    }

    /// A curve that goes a little way past where the value turns or comes to rest ends right there: that is where a keyframe is looked for.
    private func turned(_ s: Stretch, _ a: Int) -> Stretch {
        func way(_ i: Int, _ d: Int) -> Int { let x = v[i + 1][d] - v[i][d]; return abs(x) < 1e-9 ? 0 : (x < 0 ? -1 : 1) }
        for i in stride(from: s.to - 1, through: max(a + 4, s.to - max(1, (s.to - a) / 4)), by: -1) where v[i].indices.contains(where: { way(i - 1, $0) != way(i, $0) }) {
            if let t = stretch(a, i) { return t }
        }
        return s
    }

    private func rise(_ a: Int, _ b: Int) -> [Double] { zip(v[a], v[b]).map { ($1 - $0) / Double(b - a) } }

    /// The best curve from one sample to another. nil when it misses one between them.
    private func stretch(_ a: Int, _ b: Int) -> Stretch? {
        let n = b - a, long = Double(n), mean = rise(a, b), dims = v[a].indices
        if (a + 1..<b).allSatisfy({ i in dims.allSatisfy { abs(v[a][$0] + mean[$0] * Double(i - a) - v[i][$0]) <= near / 2 } }) { return Stretch(to: b, out: mean, into: mean, straight: true) }
        var out = mean, into = mean
        for d in dims {
            let p = v[a][d], q = v[b][d]
            if n == 2 { let m = v[a + 1][d]; out[d] = (4 * m - 3 * p - q) / 2; into[d] = (3 * q - 4 * m + p) / 2; continue }
            // The two speeds that come nearest to all samples between them.
            var aa = 0.0, bb = 0.0, ab = 0.0, ar = 0.0, br = 0.0
            for i in 1..<n {
                let u = Double(i) / long, w = 1 - u, x = u * w * w * long, y = -u * u * w * long, r = v[a + i][d] - p * w * w * (1 + 2 * u) - q * u * u * (3 - 2 * u)
                aa += x * x; bb += y * y; ab += x * y; ar += x * r; br += y * r
            }
            let det = aa * bb - ab * ab
            guard det > 1e-12 else { return nil }
            out[d] = (ar * bb - br * ab) / det; into[d] = (br * aa - ar * ab) / det
            for i in 1..<n {
                let u = Double(i) / long, w = 1 - u
                if abs(p * w * w * (1 + 2 * u) + q * u * u * (3 - 2 * u) + (out[d] * u * w * w - into[d] * u * u * w) * long - v[a + i][d]) > near { return nil }
            }
        }
        return Stretch(to: b, out: out, into: into, straight: false)
    }
}
