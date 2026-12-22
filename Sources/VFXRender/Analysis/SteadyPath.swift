import Foundation
import VFXCore

/// Where a frame is put so that the camera seems to move calmly: what was at `p` goes to `size · turned(p) + shift`. Counted from the middle of
/// the upright picture, in parts of its width.
struct SteadyPlace: Sendable, Hashable {
    var x = 0.0, y = 0.0
    /// Radians clockwise.
    var turn = 0.0, size = 1.0

    /// Only so much of it, 0…1. With less of the zoom, less of the shift too, or the edges would show.
    func part(_ k: Double) -> SteadyPlace { let z = pow(size, k), s = k * z / size; return SteadyPlace(x: x * s, y: y * s, turn: turn * k, size: z) }

    /// Between this frame and the next one.
    func mixed(_ o: SteadyPlace, _ k: Double) -> SteadyPlace { SteadyPlace(x: x + (o.x - x) * k, y: y + (o.y - y) * k, turn: turn + (o.turn - turn) * k, size: size + (o.size - size) * k) }

    /// How large the picture has to be shown so that none of its edges can be seen.
    func need(_ height: Double) -> Double {
        let c = cos(turn), s = sin(turn), across = c + height * abs(s), down = height * c + abs(s)
        return max(across / max(0.1, size - 2 * abs(c * x + s * y)), down / max(0.1, height * size - 2 * abs(c * y - s * x)))
    }
}

/// The calm way through a shot: from how the camera moved to where each frame is put.
///
/// The camera's way is replaced by one that bends as little as possible and stays close to it (a smoothing spline: slow movements, which are
/// meant, pass; trembling and steps don't). The zoom that hides the edges limits how far a frame may be moved. Where the calm way would leave
/// that room it gives in, gently, and nowhere else.
struct SteadyPath: Sendable {
    /// One for every movement given.
    private(set) var places: [SteadyPlace]
    /// The largest zoom in the frames that are used; 1 when they are left as they are.
    private(set) var zoom = 1.0

    /// What a zoom chosen by itself is at most.
    static let most = 1.25
    /// What moves less than this (a third of a point in HD) stays as it is, and as sharp as it is.
    private static let least = 0.00017

    /// - Parameters:
    ///   - moves: how the camera moved into each frame. The first one doesn't count.
    ///   - times: when each frame comes, in seconds.
    ///   - used: the frames that are shown. Those around them help to find the way.
    ///   - smoothness: 0 leaves everything as it is, 0.5 suits what was filmed by hand, with 1 the camera stands still.
    ///   - zoom: chosen by hand; nil for as little as each shot needs.
    ///   - height: of the upright picture, in parts of its width.
    init(_ moves: [CameraMove], times: [Double], used: Range<Int>, smoothness: Double, zoom chosen: Double?, height h: Double) {
        places = [SteadyPlace](repeating: SteadyPlace(size: chosen ?? 1), count: moves.count)
        for shot in SteadyPath.shots(moves) {
            let shown = used.clamped(to: shot)
            guard !shown.isEmpty else { continue }
            let calm = SteadyPath.calm(Array(moves[shot]), Array(times[shot]), smoothness, most: chosen ?? SteadyPath.most, h), first = shot.lowerBound
            guard chosen != nil || shown.contains(where: { let p = calm[$0 - first]; return max(abs(p.x), abs(p.y), abs(p.turn) / 2, abs(p.size - 1) / 2) > SteadyPath.least }) else { continue }
            // The zoom stays the same during a whole shot.
            let z = chosen ?? shown.reduce(1) { max($0, calm[$1 - first].need(h)) }
            for i in shot { let p = calm[i - first]; places[i] = SteadyPlace(x: p.x * z, y: p.y * z, turn: p.turn, size: p.size * z) }
            zoom = max(zoom, z)
        }
    }

    /// Where the picture changes altogether, a new shot begins. (One frame that nothing is known of is a cut; several are a flash, or darkness.)
    static func shots(_ m: [CameraMove]) -> [Range<Int>] {
        var out: [Range<Int>] = [], start = 0
        for i in m.indices.dropFirst() where m[i].trust < unknown {
            let before = i == start + 1 || m[i - 1].trust > 2 * unknown, after = i + 1 == m.count || m[i + 1].trust > 2 * unknown
            if before && after { out.append(start..<i); start = i }
        }
        if !m.isEmpty { out.append(start..<m.count) }
        return out
    }

    /// With less trust than this, nothing is known of a movement. (Cuts have 0.01. In a flash of light that burns out most of the picture, 0.12 were still
    /// right to a third of a point.)
    private static let unknown = 0.06

    private static func calm(_ m: [CameraMove], _ times: [Double], _ s: Double, most: Double, _ h: Double) -> [SteadyPlace] {
        let n = m.count
        guard n > 2, s > 0, most > 1 else { return [SteadyPlace](repeating: SteadyPlace(), count: n) }
        // How long each step takes, against a usual one.
        let steps: [Double] = zip(times.dropFirst(), times).map { $0 - $1 }, step = max(steps.sorted()[(n - 1) / 2], 1e-6)
        let long: [Double] = [1] + steps.map { ($0 / step).clamped(0.25, 4) }
        // What comes back less often than so many times a second is meant, what is faster is shaking. Close to 1, standing still is wanted, too.
        let border = 2 * Double.pi * max(0.012, 0.45 * pow((1 - s) / s, 0.8)) * step, rest = ((s - 0.6) / 0.4).clamped(0, 1)
        let line = Line(bend: 1 / pow(border, 4), slide: rest * rest / (border * border), long: long)
        // A frame that nothing is known of goes on as those around it.
        var known = m
        for i in 1..<n where m[i].trust < unknown {
            guard let a = m[1..<i].last(where: { $0.trust >= unknown }), let b = m[(i + 1)...].first(where: { $0.trust >= unknown }) else { known[i] = CameraMove(); continue }
            known[i] = CameraMove(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, turn: (a.turn + b.turn) / 2, grow: (a.grow + b.grow) / 2)
        }
        // Turning and size first. They take a part of the room.
        let turn = line.calm(known.map(\.turn), most: (most - 1) * 0.5 / max(h, 1 / h)), grow = line.calm(known.map(\.grow), most: (most - 1) * 0.3)
        // Then the shift, in the picture that is turned and sized already.
        var x = [Double](repeating: 0, count: n), y = x, keep = [Double](repeating: 1, count: n), side = x, wide = x, high = x
        for i in 0..<n {
            let k = exp(grow[i]), c = cos(turn[i]), s = sin(turn[i])
            x[i] = k * (c * known[i].x - s * known[i].y); y[i] = k * (s * known[i].x + c * known[i].y)
            wide[i] = max(0.0005, (k - (c + h * abs(s)) / most) / 2); high[i] = max(0.0005, (h * k - (h * c + abs(s)) / most) / 2)
            if i > 0 {
                let g = exp(grow[i] - grow[i - 1] + known[i].grow), t = turn[i] - turn[i - 1] + known[i].turn
                keep[i] = g * cos(t); side[i] = g * sin(t)
            }
        }
        (x, y) = line.calm(x, y, keep: keep, side: side, most: wide, high)
        return (0..<n).map { i in
            // To the last bit within the room, which is turned like the picture.
            let c = cos(turn[i]), s = sin(turn[i]), a = (c * x[i] + s * y[i]).clamped(-wide[i], wide[i]), b = (c * y[i] - s * x[i]).clamped(-high[i], high[i])
            return SteadyPlace(x: c * a - s * b, y: s * a + c * b, turn: turn[i], size: exp(grow[i]))
        }
    }

    /// Finds the way that bends least. What is looked for is how far each frame is moved, `c`: with it the picture moves by
    /// `c[i] − keep[i] · c[i − 1] + v[i]` into frame i, and that should change as little as possible from one frame to the next.
    private struct Line {
        /// How much bending counts against staying close, and how much moving at all does.
        let bend, slide: Double, long: [Double]

        func calm(_ v: [Double], most: Double) -> [Double] {
            let one = [Double](repeating: 1, count: v.count), base = matrix(one), r = right(v, one), most = one.map { $0 * most }
            var hold = one, c = one
            for _ in 0..<24 { c = solve(base, r, hold); if !tighten(&hold, c, most) { break } }
            return zip(c, most).map { $0.clamped(-$1, $1) }
        }

        func calm(_ vx: [Double], _ vy: [Double], keep: [Double], side: [Double], most mx: [Double], _ my: [Double]) -> ([Double], [Double]) {
            let n = vx.count, base = matrix(keep)
            var hx = [Double](repeating: 1, count: n), hy = hx, x = [Double](repeating: 0, count: n), y = x
            for round in 0..<30 {
                // Where the calm way turns, a little of the one goes over into the other.
                var ax = vx, ay = vy
                for i in 1..<n { ax[i] += side[i] * y[i - 1]; ay[i] -= side[i] * x[i - 1] }
                x = solve(base, right(ax, keep), hx); y = solve(base, right(ay, keep), hy)
                let a = tighten(&hx, x, mx), b = tighten(&hy, y, my)
                if !a, !b, round > 3 { break }
            }
            return (x, y)
        }

        /// Frames that would go too far are held more tightly the next time, and those that needn't be held any more less. True while something changes.
        private func tighten(_ hold: inout [Double], _ c: [Double], _ most: [Double]) -> Bool {
            var changes = false
            for i in hold.indices {
                let far = abs(c[i]) / (most[i] * 0.97)
                guard far > 1 || hold[i] > 1 else { continue }
                let new = max(1, hold[i] * min(16, far * far))
                if abs(new - hold[i]) > 0.02 * hold[i] { changes = true }
                hold[i] = new
            }
            return changes
        }

        /// The middle of a matrix that is zero elsewhere: what is on its diagonal, one beside it, and two beside it.
        private typealias Bands = (a: [Double], b: [Double], c: [Double])

        /// What c[i − 1], c[i] and c[i + 1] are multiplied by in how much the movement changes at i, and how much that counts.
        private func change(_ i: Int, _ keep: [Double]) -> (Double, Double, Double, counts: Double) {
            let p = 1 / long[i], q = 1 / long[i + 1]
            return (p * keep[i], -p - q * keep[i + 1], q, bend * 2 / (long[i] + long[i + 1]))
        }

        private func matrix(_ keep: [Double]) -> Bands {
            let n = keep.count, zero = [Double](repeating: 0, count: n)
            var m: Bands = (zero, zero, zero)
            for i in 1..<n {
                let k = slide / long[i]
                m.a[i] += k; m.a[i - 1] += k * keep[i] * keep[i]; m.b[i - 1] -= k * keep[i]
                guard i + 1 < n else { continue }
                let (p, q, r, w) = change(i, keep)
                m.a[i - 1] += w * p * p; m.a[i] += w * q * q; m.a[i + 1] += w * r * r
                m.b[i - 1] += w * p * q; m.b[i] += w * q * r; m.c[i - 1] += w * p * r
            }
            return m
        }

        private func right(_ v: [Double], _ keep: [Double]) -> [Double] {
            var out = [Double](repeating: 0, count: v.count)
            for i in 1..<v.count {
                let k = slide / long[i]
                out[i] -= k * v[i]; out[i - 1] += k * keep[i] * v[i]
                guard i + 1 < v.count else { continue }
                let (p, q, r, w) = change(i, keep), e = w * (v[i + 1] / long[i + 1] - v[i] / long[i])
                out[i - 1] -= p * e; out[i] -= q * e; out[i + 1] -= r * e
            }
            return out
        }

        /// Once down and once up again.
        private func solve(_ m: Bands, _ right: [Double], _ hold: [Double]) -> [Double] {
            let n = right.count
            var d = [Double](repeating: 0, count: n), e = d, f = d, z = right
            for i in 0..<n {
                var a = m.a[i] + hold[i] * long[i], b = m.b[i]
                if i > 0 { let k = e[i - 1] * d[i - 1]; a -= e[i - 1] * k; b -= f[i - 1] * k; z[i] -= e[i - 1] * z[i - 1] }
                if i > 1 { a -= f[i - 2] * f[i - 2] * d[i - 2]; z[i] -= f[i - 2] * z[i - 2] }
                d[i] = a; e[i] = b / a; f[i] = m.c[i] / a
            }
            for i in stride(from: n - 1, through: 0, by: -1) {
                z[i] /= d[i]
                if i + 1 < n { z[i] -= e[i] * z[i + 1] }
                if i + 2 < n { z[i] -= f[i] * z[i + 2] }
            }
            return z
        }
    }
}
