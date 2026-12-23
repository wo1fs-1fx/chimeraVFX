import Accelerate
import CoreVideo
import Foundation
import Vision

// Following a thing from picture to picture. Nothing in here knows of files or clips: `Tracking.swift` brings the pictures and says what comes of it.

/// A grey picture, and smaller ones of it: each half as wide as the one before.
final class GreyStack {
    struct Level { let width: Int, height: Int, pixels: UnsafeMutablePointer<Float> }
    let levels: [Level]
    private let grey: UnsafeMutablePointer<UInt8>

    init(width: Int, height: Int) {
        var l: [Level] = [], w = max(8, width), h = max(8, height)
        grey = .allocate(capacity: w * h)
        repeat {
            l.append(Level(width: w, height: h, pixels: .allocate(capacity: w * h)))
            w = (w + 1) / 2; h = (h + 1) / 2
        } while min(w, h) >= 24 && l.count < 7
        levels = l
    }
    deinit { grey.deallocate(); for l in levels { l.pixels.deallocate() } }

    var width: Int { levels[0].width }
    var height: Int { levels[0].height }

    /// Takes the light of a picture, turned upright: quarter turns clockwise, then a flip left to right.
    func take(_ b: CVPixelBuffer, turns: Int = 0, mirrored: Bool = false) {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
        guard CVPixelBufferGetPlaneCount(b) > 0, let base = CVPixelBufferGetBaseAddressOfPlane(b, 0), (turns % 2 == 0 ? w == width && h == height : w == height && h == width) else { return }
        var from = vImage_Buffer(data: base, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(b, 0))
        if turns % 4 != 0 {
            var up = vImage_Buffer(data: grey, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
            // (vImage counts them the other way round.)
            vImageRotate90_Planar8(&from, &up, UInt8((4 - turns % 4) % 4), 0, vImage_Flags(kvImageNoFlags))
            from = up
        }
        var to = buffer(0)
        vImageConvert_Planar8toPlanarF(&from, &to, 255, 0, vImage_Flags(kvImageNoFlags))
        if mirrored { for y in 0..<height { vDSP_vrvrs(levels[0].pixels + y * width, 1, vDSP_Length(width)) } }
        for i in 1..<max(1, levels.count) { var a = buffer(i - 1), b = buffer(i); vImageScale_PlanarF(&a, &b, nil, vImage_Flags(kvImageNoFlags)) }
    }
    private func buffer(_ i: Int) -> vImage_Buffer { let l = levels[i]; return vImage_Buffer(data: l.pixels, height: vImagePixelCount(l.height), width: vImagePixelCount(l.width), rowBytes: l.width * 4) }
}

/// Where the thing is: its middle in pixels from the picture's upper left corner, and how it is turned and scaled since the start (a = scale · cos, b = scale · sin).
struct Pose: Equatable {
    var x: Double, y: Double, a = 1.0, b = 0.0
    var scale: Double { (a * a + b * b).squareRoot() }
    /// In radians, clockwise.
    var turn: Double { atan2(b, a) }
}

/// Points spread evenly over a box, and what a picture shows there.
private struct Grid {
    let columns: Int, rows: Int
    /// Between two of them, and from the middle to the first.
    let step: (x: Double, y: Double), first: (x: Double, y: Double)
    var count: Int { columns * rows }

    init(_ w: Double, _ h: Double, step s: Double, most: Int) {
        let s = max(s, max(w, h) / Double(most))
        columns = max(4, Int((w / s).rounded())); rows = max(4, Int((h / s).rounded()))
        step = (w / Double(columns), h / Double(rows))
        first = (step.x * (0.5 - Double(columns) / 2), step.y * (0.5 - Double(rows) / 2))
    }

    /// The picture at each point of a box that lies like `p`; `inside` is 0 for those beyond its edges.
    func look(_ g: GreyStack, _ level: Int, _ p: Pose, _ out: inout [Float], _ inside: inout [Float]) {
        let l = g.levels[level], kx = Double(l.width) / Double(g.width), ky = Double(l.height) / Double(g.height)
        let ax = Float(p.a * step.x * kx), ay = Float(p.b * step.x * ky), w = l.width, right = Float(l.width - 1), low = Float(l.height - 1), pixels = l.pixels
        let slack: Float = 0.75
        out.withUnsafeMutableBufferPointer { o in inside.withUnsafeMutableBufferPointer { n in
            guard let o = o.baseAddress, let n = n.baseAddress else { return }
            for r in 0..<rows {
                let v = first.y + Double(r) * step.y, x0 = Float((p.x + p.a * first.x - p.b * v) * kx - 0.5), y0 = Float((p.y + p.b * first.x + p.a * v) * ky - 0.5)
                var i = r * columns
                for c in 0..<columns {
                    let x = x0 + Float(c) * ax, y = y0 + Float(c) * ay
                    n[i] = x >= -slack && y >= -slack && x <= right + slack && y <= low + slack ? 1 : 0
                    let cx = min(max(x, 0), right - 0.001), cy = min(max(y, 0), low - 0.001), ix = Int(cx), iy = Int(cy), fx = cx - Float(ix), fy = cy - Float(iy)
                    let q = pixels + (iy * w + ix), top = q[0] + (q[1] - q[0]) * fx, under = q[w] + (q[w + 1] - q[w]) * fx
                    o[i] = top + (under - top) * fy
                    i += 1
                }
            }
        } }
    }
}

/// What the thing looks like in one picture, ready to be compared with others: at one size, with how it changes when it is moved, turned and scaled.
private final class Likeness {
    let grid: Grid, level: Int
    /// Its light with the middle 0 and the usual distance from it 1, and how much each point counts.
    private var light: [Float], weight: [Float]
    /// How the light changes with x, y, the scale and the turn; the scale and the turn count in pixels at the box's edge.
    private var ways: [[Float]]
    private let reach: Double
    /// How far the light of a point usually is from the middle one, in grey levels of 255.
    let contrast: Float

    private var seen: [Float], inside: [Float], off: [Float], count: [Float], part: [Float], sorted: [Float]

    init(_ g: GreyStack, _ level: Int, _ p: Pose, _ w: Double, _ h: Double, most: Int) {
        self.level = level
        let pixel = Double(1 << level), grid = Grid(w, h, step: pixel / max(p.scale, 0.01), most: most), n = grid.count
        self.grid = grid
        reach = max(w, h) / 2
        let none = [Float](repeating: 0, count: n)
        light = none; weight = none; seen = none; inside = none; off = none; count = none; part = none; sorted = none
        grid.look(g, level, p, &light, &inside)
        // The middle counts most: at the edges of a box is mostly what lies behind the thing.
        for r in 0..<grid.rows { for c in 0..<grid.columns {
            let u = (grid.first.x + Double(c) * grid.step.x) / (w / 2), v = (grid.first.y + Double(r) * grid.step.y) / (h / 2)
            weight[r * grid.columns + c] = Float(exp(-0.8 * (u * u + v * v)))
        } }
        vDSP.multiply(weight, inside, result: &weight)
        let (m, d) = Likeness.spread(light, weight)
        contrast = d
        vDSP.multiply(1 / max(d, 1e-3), vDSP.add(-m, light), result: &light)
        // Half a pixel to each side.
        var a = none, b = none, i0 = none
        func change(_ dx: Double, _ dy: Double) -> [Float] {
            let s = pixel * 0.5
            var q = p
            q.x += dx * s; q.y += dy * s; grid.look(g, level, q, &a, &i0)
            q.x -= 2 * dx * s; q.y -= 2 * dy * s; grid.look(g, level, q, &b, &i0)
            return vDSP.multiply(1 / (max(d, 1e-3) * Float(pixel)), vDSP.subtract(a, b))
        }
        // In the picture's directions; in the box's own they are turned and scaled like it.
        let px = change(1, 0), py = change(0, 1)
        let x = vDSP.add(vDSP.multiply(Float(p.a), px), vDSP.multiply(Float(p.b), py)), y = vDSP.add(vDSP.multiply(Float(-p.b), px), vDSP.multiply(Float(p.a), py))
        var grow = none, turn = none
        for r in 0..<grid.rows {
            let v = Float((grid.first.y + Double(r) * grid.step.y) / reach)
            for c in 0..<grid.columns { let u = Float((grid.first.x + Double(c) * grid.step.x) / reach), i = r * grid.columns + c; grow[i] = x[i] * u + y[i] * v; turn[i] = y[i] * u - x[i] * v }
        }
        ways = [x, y, grow, turn]
    }

    private static func spread(_ v: [Float], _ w: [Float]) -> (middle: Float, spread: Float) {
        let all = max(vDSP.sum(w), 1e-6), m = vDSP.dot(v, w) / all
        let d = vDSP.add(-m, v)
        return (m, max(0, vDSP.dot(vDSP.multiply(d, d), w) / all).squareRoot())
    }

    /// The least the light changes in any direction, for a step of one pixel of this level: near 0 on a wall, a sky or along a single edge.
    var grip: Float {
        let all = max(vDSP.sum(weight), 1e-6), p = Float(1 << level) * contrast
        let xx = vDSP.dot(vDSP.multiply(ways[0], ways[0]), weight) / all, yy = vDSP.dot(vDSP.multiply(ways[1], ways[1]), weight) / all, xy = vDSP.dot(vDSP.multiply(ways[0], ways[1]), weight) / all
        let mean = (xx + yy) / 2, d = ((xx - yy) * (xx - yy) / 4 + xy * xy).squareRoot()
        return max(0, mean - d).squareRoot() * p
    }

    /// Lays it over a picture as exactly as it can, beginning at `p`. `turns`: it may also turn and grow.
    /// Points that don't fit at all, because something is in front of them, don't count.
    ///   - known: how far off a point is that fits, and how light it was the last time. Without it, half of all points are taken to fit.
    func settle(_ g: GreyStack, _ level: Int, _ p: Pose, turns: Bool = true, rounds: Int, known: Fit? = nil) -> (pose: Pose, light: Light) {
        var p = p, gain: Float = 0, shift: Float = 0
        let pixel = Double(1 << level), size = turns ? 6 : 4
        var columns = turns ? ways : [ways[0], ways[1]]
        columns.append(light)
        for round in 0..<rounds {
            grid.look(g, level, p, &seen, &inside)
            vDSP.multiply(weight, inside, result: &count)
            if round == 0 {
                if let l = known?.light { gain = l.gain; shift = l.shift } else {
                    let s = Likeness.spread(seen, count)
                    shift = s.middle; gain = max(s.spread, 0.5)
                }
            }
            // How far off each point is, and how far off they usually are.
            vDSP.multiply(1 / gain, vDSP.add(-shift, seen), result: &off)
            vDSP.subtract(off, light, result: &off)
            vDSP.absolute(off, result: &part)
            let far = 4.2 * (known.map { 1.5 * $0.noise } ?? middle(part))
            // 1 for a point that fits, 0 from `far` on.
            vDSP.multiply(1 / far, part, result: &part)
            vDSP.clip(part, to: 0...1, result: &part)
            vDSP.square(part, result: &part)
            vDSP.multiply(-1, part, result: &part)
            vDSP.add(1, part, result: &part)
            vDSP.square(part, result: &part)
            vDSP.multiply(count, part, result: &count)
            // The smallest step that explains what is off, together with a change of the light.
            var m = [[Double]](repeating: [Double](repeating: 0, count: size + 1), count: size)
            for i in 0..<size {
                let last = i == size - 1
                if last { part = count } else { vDSP.multiply(columns[i], count, result: &part) }
                for j in i..<size { let s = Double(j == size - 1 ? vDSP.sum(part) : vDSP.dot(part, columns[j])); m[i][j] = s; m[j][i] = s }
                m[i][size] = Double(vDSP.dot(part, off))
            }
            // (Things that are nearly round or nearly flat turn and grow without anyone seeing it: then they rather don't.)
            for i in 0..<size { m[i][i] *= 1.0005; m[i][i] += 1e-9 }
            guard let d = Likeness.solve(&m) else { break }
            // The step the other way round, taken before the one it had.
            let a = 1 + (turns ? d[2] / reach : 0), b = turns ? d[3] / reach : 0, q = a * a + b * b
            guard q > 0.25, q < 4 else { break }
            let ia = a / q, ib = -b / q, ix = -(ia * d[0] - ib * d[1]), iy = -(ib * d[0] + ia * d[1])
            let old = p
            p.x += old.a * ix - old.b * iy; p.y += old.b * ix + old.a * iy
            p.a = old.a * ia - old.b * ib; p.b = old.b * ia + old.a * ib
            shift += gain * Float(d[size - 1]); gain = max(gain * (1 + Float(d[size - 2])), 0.3)
            let way = max(abs(p.x - old.x), abs(p.y - old.y), turns ? max(abs(d[2]), abs(d[3])) * old.scale : 0) / pixel
            if way < 0.004 || way > 60 { break }
        }
        return (p, Light(gain: gain, shift: shift))
    }

    /// The distance half of the points stay within, as a measure of the noise in them.
    private func middle(_ far: [Float]) -> Float {
        sorted = far
        vDSP.sort(&sorted, sortOrder: .ascending)
        return max(1.4826 * sorted[sorted.count / 2], 0.05)
    }

    /// What the light of a picture is compared with the likeness: that times `gain`, and `shift` more.
    struct Light { var gain: Float, shift: Float }

    struct Fit {
        /// How alike they are, from -1 to 1.
        var match: Float = 0
        /// How much of the thing is there exactly as it was, from 0 to 1.
        var share: Float = 0
        var noise: Float = 1
        var light = Light(gain: 1, shift: 0)
    }

    /// How well it fits at a place. The noise is what is usual with this thing; without it, it is found out.
    func compare(_ g: GreyStack, _ level: Int, _ p: Pose, _ l: Light, noise: Float?) -> Fit {
        grid.look(g, level, p, &seen, &inside)
        vDSP.multiply(weight, inside, result: &count)
        let whole = max(vDSP.sum(weight), 1e-6), all = vDSP.sum(count), (m, d) = Likeness.spread(seen, count), (lm, ld) = Likeness.spread(light, count)
        guard all > 0.2 * whole, d > 0.3, ld > 1e-3 else { return Fit() }
        vDSP.multiply(count, light, result: &part)
        let match = (vDSP.dot(part, seen) / all - m * lm) / (d * ld)
        vDSP.multiply(1 / l.gain, vDSP.add(-l.shift, seen), result: &off)
        vDSP.subtract(off, light, result: &off)
        vDSP.absolute(off, result: &part)
        let usual = noise ?? middle(part)
        vDSP.multiply(1 / (3.5 * usual), part, result: &part)
        vDSP.clip(part, to: 0...1, result: &part)
        vDSP.multiply(-1, vDSP.square(part), result: &part)
        vDSP.add(1, part, result: &part)
        vDSP.multiply(part, inside, result: &part)
        return Fit(match: match, share: vDSP.dot(part, weight) / whole, noise: usual, light: l)
    }

    /// A part of it still fits exactly after `compare`, and another doesn't at all: something is in front of it. When the thing itself changes, it changes all over.
    var isCovered: Bool {
        let n = 6
        var fits = [Float](repeating: 0, count: n * n), all = fits
        for r in 0..<grid.rows { for c in 0..<grid.columns { let i = r * grid.columns + c, k = r * n / grid.rows * n + c * n / grid.columns; fits[k] += part[i] * weight[i]; all[k] += weight[i] } }
        let whole = max(all.reduce(0, +), 1e-6)
        func share(_ which: (Float) -> Bool) -> Float { zip(fits, all).reduce(0) { $0 + ($1.1 > 0 && which($1.0 / $1.1) ? $1.1 : 0) } / whole }
        return share { $0 > 0.75 } > 0.15 && share { $0 < 0.35 } > 0.08
    }

    /// Gauss, for a handful of numbers.
    private static func solve(_ m: inout [[Double]]) -> [Double]? {
        let n = m.count
        for i in 0..<n {
            guard let p = (i..<n).max(by: { abs(m[$0][i]) < abs(m[$1][i]) }), abs(m[p][i]) > 1e-12 else { return nil }
            m.swapAt(i, p)
            for r in (i + 1)..<max(n, i + 1) { let k = m[r][i] / m[i][i]; if k != 0 { for c in i...n { m[r][c] -= k * m[i][c] } } }
        }
        var x = [Double](repeating: 0, count: n)
        for i in (0..<n).reversed() {
            var rest: Double = m[i][n]
            for c in (i + 1)..<max(n, i + 1) { rest -= m[i][c] * x[c] }
            x[i] = rest / m[i][i]
        }
        return x.allSatisfy(\.isFinite) ? x : nil
    }
}

/// Vision's idea of where a thing is. It is never exact and doesn't say when the thing is gone, but it knows it by more than its light: also when a head turns.
private final class Rough {
    private let handler = VNSequenceRequestHandler(), request: VNTrackObjectRequest, width: Double, height: Double, way: CGImagePropertyOrientation

    /// - Parameter way: how the picture has to be turned to be upright.
    init?(_ b: CVPixelBuffer, _ way: CGImagePropertyOrientation, _ g: GreyStack, _ p: Pose, _ w: Double, _ h: Double) {
        width = Double(g.width); height = Double(g.height); self.way = way
        let left = (p.x - w / 2) / width, low = 1 - (p.y + h / 2) / height
        let box = CGRect(x: left, y: low, width: w / width, height: h / height).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard box.width > 0.004, box.height > 0.004 else { return nil }
        request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: box))
        request.trackingLevel = .accurate
        guard (try? handler.perform([request], on: b, orientation: way)) != nil else { return nil }
    }

    func next(_ b: CVPixelBuffer) -> (x: Double, y: Double)? {
        guard (try? handler.perform([request], on: b, orientation: way)) != nil, let o = request.results?.first as? VNDetectedObjectObservation, o.confidence > 0.3 else { return nil }
        request.inputObservation = o
        return (o.boundingBox.midX * width, (1 - o.boundingBox.midY) * height)
    }
}

/// Follows one thing through pictures that come one after the other, forward or backward in time.
///
/// In each picture it is first looked for around the place where it should be by now, with what it looked like last; then its first likeness
/// is laid over it as exactly as it goes. That one doesn't change, so nothing adds up over time. Only when the thing itself has changed a
/// lot, a new likeness is taken, and the first one gets another chance whenever it fits again.
final class Follower {
    enum Sight: Equatable {
        /// `sure`: all of it can be seen. When it disappears after this, the last places that weren't sure are better forgotten.
        case seen(Pose, sure: Bool)
        case hidden
    }

    private struct Key {
        let at: Pose, exact: Likeness, steps: [Likeness]
        /// How well it fits when all is well, from the pictures right after it was taken.
        var usual = Likeness.Fit(), count = 0
        mutating func learn(_ f: Likeness.Fit) {
            guard count < Key.enough else { return }
            let n = Float(count)
            usual = Likeness.Fit(match: (usual.match * n + f.match) / (n + 1), share: (usual.share * n + f.share) / (n + 1), noise: count == 0 ? f.noise : usual.noise)
            count += 1
        }
        static let enough = 5
        /// How light it was the last time, and what is usual; from the second picture on.
        var light: Likeness.Light?
        var known: Likeness.Fit? { light.map { var u = usual; u.light = $0; return u } }
    }
    /// What it looked like in one picture, for looking around with.
    private struct Patch { var columns = 0, rows = 0, level = 0, light: [Float] = [], weight: [Float] = [] }

    private let w: Double, h: Double
    private(set) var pose: Pose
    private var speed = (x: 0.0, y: 0.0), first: Key, newest: Key?
    /// When it was seen last, and when nothing at all was in front of it: only so it is found again.
    private var last = Patch(), whole = Patch()
    /// For so many pictures it hasn't been seen.
    private(set) var missing = 0
    /// The picture is another one all over than the one before it.
    private(set) var sawCut = false
    /// While it looks different from how it began: Vision's idea of it, and how far the newest likeness has slipped off the thing meanwhile.
    private var rough: Rough?, slip = (x: 0.0, y: 0.0), age = 0
    private let way: CGImagePropertyOrientation
    /// How well it fitted in the last pictures.
    private var matches: [Float] = []
    /// The whole picture before, very small: another shot looks different all over.
    private var scene: [Float] = []

    /// How much there is to hold on to in the box, in grey levels for a pixel; below 1 it can't be told where it goes.
    var grip: Float { first.steps[0].grip }

    /// - Parameters:
    ///   - p, width, height: where the box is in the first picture, and its size.
    ///   - picture: the same picture as it is in the file, and how it has to be turned to be upright.
    init(_ g: GreyStack, _ p: Pose, width: Double, height: Double, picture: CVPixelBuffer? = nil, way: CGImagePropertyOrientation = .up) {
        w = max(8, width); h = max(8, height); self.way = way
        pose = p
        first = Follower.key(g, pose, w, h)
        last = patch(g, pose); whole = last
        scene = Follower.scene(g)
    }

    private static func key(_ g: GreyStack, _ p: Pose, _ w: Double, _ h: Double) -> Key {
        let long = max(w, h) * p.scale, last = g.levels.count - 1
        /// The level at which it is about so many pixels long.
        func level(_ n: Double) -> Int { min(last, max(0, Int(log2(long / n).rounded(.up)))) }
        let exact = max(0, level(96) - 1), top = level(24)
        var steps: [Likeness] = [], l = top
        while l > exact { steps.append(Likeness(g, l, p, w, h, most: 48)); l -= 2 }
        let e = Likeness(g, exact, p, w, h, most: 72)
        return Key(at: p, exact: e, steps: steps.isEmpty ? [e] : steps)
    }

    private static func scene(_ g: GreyStack) -> [Float] {
        let l = g.levels[g.levels.count - 1]
        return Array(UnsafeBufferPointer(start: l.pixels, count: l.width * l.height))
    }

    private struct Place { var pose: Pose, fit: Likeness.Fit, key: Int, isCovered = false }

    func next(_ g: GreyStack, picture: CVPixelBuffer? = nil) -> Sight {
        let now = Follower.scene(g), isCut = Follower.alike(scene, now) < 0.35
        scene = now; sawCut = isCut
        // It goes on as it went; the longer it is hidden, the less that is certain.
        let guess = Pose(x: pose.x + speed.x, y: pose.y + speed.y, a: pose.a, b: pose.b)
        let size = (w * h).squareRoot() * pose.scale, radius = max(56, 1.1 * size + 0.5 * hypot(speed.x, speed.y)) * (1 + 0.5 * Double(missing))
        /// Of two that look the same it is the one that is where it should be.
        func worth(_ p: Place) -> Float { p.fit.match + p.fit.share - 0.6 * Float(min(1, hypot(p.pose.x - guess.x, p.pose.y - guess.y) / radius)) }
        var best: Place?
        for c in search(g, for: missing == 0 ? last : whole, around: guess, radius) {
            let f = settle(g, Pose(x: c.x, y: c.y, a: pose.a, b: pose.b), near: missing == 0 ? guess : nil)
            if best.map({ worth(f) > worth($0) }) ?? true { best = f }
        }
        let usual = (newest ?? first).count > 0 ? (newest ?? first).usual : Likeness.Fit(match: 0.9, share: 0.7)
        guard var f = best, f.pose.x > 0, f.pose.y > 0, f.pose.x < Double(g.width), f.pose.y < Double(g.height), isLikely(f, usual, isCut, off: hypot(f.pose.x - guess.x, f.pose.y - guess.y) / size) else {
            missing += 1
            matches = []
            // Things slow down more often than they go on for ever.
            pose.x += speed.x; pose.y += speed.y
            speed = (speed.x * 0.9, speed.y * 0.9)
            return .hidden
        }
        if f.key == 0 { rough = nil }
        age += 1
        // It has turned round, say: what is followed now is a part of it. That must not wander off from the whole.
        if newest != nil, let r = picture.flatMap({ rough?.next($0) }) {
            // A likeness that goes on fitting for a while is right by itself.
            let dx = r.x - f.pose.x, dy = r.y - f.pose.y, d = hypot(dx, dy), k = age > 12 ? 0 : 0.15 * max(0, 1 - 0.03 * size / max(d, 1e-6))
            f.pose.x += k * dx; f.pose.y += k * dy; slip.x += k * dx; slip.y += k * dy
        }
        let clear = f.fit.share > usual.share * 0.7 || (f.fit.match > usual.match * 0.85 && !f.isCovered)
        speed = missing > 0 ? (0, 0) : (0.7 * (f.pose.x - pose.x) + 0.3 * speed.x, 0.7 * (f.pose.y - pose.y) + 0.3 * speed.y)
        pose = f.pose
        missing = 0
        if f.key == 0 { newest = nil; first.learn(f.fit); first.light = f.fit.light } else { newest?.learn(f.fit); newest?.light = f.fit.light }
        if clear { last = patch(g, pose); if f.fit.share > usual.share * 0.9 { whole = last } }
        // What changes suddenly is not the thing itself.
        if !f.isCovered, f.fit.match > (matches.min() ?? 1) * 0.94 { renew(g, f.fit, picture) }
        matches = matches.suffix(2) + [f.fit.match]
        return .seen(pose, sure: clear || f.fit.share > usual.share * 0.3)
    }

    /// - Parameter off: how far it is from where it should be, in its own sizes.
    private func isLikely(_ f: Place, _ usual: Likeness.Fit, _ isCut: Bool, off: Double) -> Bool {
        // Nothing turns or grows that much from one picture to the next.
        let steps = Double(min(3, missing + 1))
        guard abs(log(f.pose.scale / pose.scale)) < 0.16 * steps, abs((f.pose.turn - pose.turn).remainder(dividingBy: 2 * .pi)) < 0.3 * steps else { return false }
        let match = f.fit.match / max(usual.match, 0.3), share = f.fit.share / max(usual.share, 0.1)
        if isCut { return match > 0.92 }
        // Found again: it has to be really it.
        if missing > 0 { return f.fit.match > 0.35 && match > 0.8 && share > 0.5 }
        // A leap to something that only looks a bit like it is none.
        if off > 0.18, share < 0.65, match < 0.92 { return false }
        return f.fit.match > 0.25 && (match > 0.8 || match > 0.45 && share > 0.25)
    }

    /// Takes a new likeness when the one in use doesn't fit as it did, although nothing is in front of it.
    private func renew(_ g: GreyStack, _ f: Likeness.Fit, _ picture: CVPixelBuffer?) {
        let k = newest ?? first, grown = pose.scale / k.at.scale, turned = abs((pose.turn - k.at.turn).remainder(dividingBy: 2 * .pi))
        guard k.count >= Key.enough, grown > 1.4 || grown < 0.7 || turned > 0.45 || f.match < k.usual.match * 0.85 && f.share < k.usual.share * 0.75, isInside(g) else { return }
        newest = Follower.key(g, pose, w, h)
        slip = (0, 0); age = 0
        if rough == nil, let picture { rough = Rough(picture, way, g, pose, w * pose.scale, h * pose.scale) }
    }

    /// It was about to leave the picture.
    func isAtEdge(_ g: GreyStack) -> Bool {
        let far = 0.55 * max(w, h) * pose.scale + 2 * max(abs(speed.x), abs(speed.y))
        return pose.x < far && speed.x < 0 || pose.y < far && speed.y < 0 || pose.x > Double(g.width) - far && speed.x > 0 || pose.y > Double(g.height) - far && speed.y > 0
    }

    /// All of it is in the picture.
    private func isInside(_ g: GreyStack) -> Bool {
        let u = (abs(pose.a) * w + abs(pose.b) * h) * 0.45, v = (abs(pose.b) * w + abs(pose.a) * h) * 0.45
        return pose.x > u && pose.y > v && pose.x < Double(g.width) - u && pose.y < Double(g.height) - v
    }

    /// The best place of the likenesses that are known, beginning at `p`. `near`: where it should be by now.
    private func settle(_ g: GreyStack, _ p: Pose, near guess: Pose?) -> Place {
        func lay(_ k: Key, _ p: Pose, _ key: Int) -> Place {
            var p = p
            for s in k.steps where s !== k.exact { p = s.settle(g, s.level, p, rounds: 10).pose }
            let e = k.exact, l = e.level
            func fit(_ s: (pose: Pose, light: Likeness.Light)) -> Place { Place(pose: s.pose, fit: e.compare(g, l, s.pose, s.light, noise: k.known?.noise), key: key) }
            var out = fit(e.settle(g, l, p, rounds: 14))
            // Something is in front of it, or it has changed. Where a part of it still fits exactly, that part says where it is, without turning or growing.
            if let u = k.known, out.fit.share < u.share * 0.85 {
                for q in [out.pose, guess.map { key == 0 ? $0 : Pose(x: $0.x - slip.x, y: $0.y - slip.y) }].compactMap({ $0 }) {
                    let f = fit(e.settle(g, l, Pose(x: q.x, y: q.y, a: pose.a, b: pose.b), turns: false, rounds: 14, known: u))
                    if f.fit.share > out.fit.share { out = f }
                }
                _ = e.compare(g, l, out.pose, out.fit.light, noise: u.noise)
                out.isCovered = e.isCovered
            }
            return out
        }
        guard let n = newest else { return lay(first, p, 0) }
        var f = lay(n, Pose(x: p.x - slip.x, y: p.y - slip.y, a: p.a, b: p.b), 1)
        f.pose.x += slip.x; f.pose.y += slip.y
        let o = lay(first, f.pose, 0), size = max(w, h) * f.pose.scale
        // Back to what it was at the start: whatever has added up since then is gone.
        return o.fit.match > first.usual.match * 0.92 && o.fit.share > first.usual.share * 0.85 && hypot(o.pose.x - f.pose.x, o.pose.y - f.pose.y) < 0.12 * size ? o : f
    }

    // MARK: Looking around

    private func patch(_ g: GreyStack, _ p: Pose) -> Patch {
        let pw = w * p.scale, ph = h * p.scale, level = min(g.levels.count - 1, max(0, Int(log2((pw * ph).squareRoot() / 13).rounded(.down)))), l = g.levels[level]
        let k = Double(l.width) / Double(g.width), n = min(40, max(5, Int((pw * k).rounded()))), m = min(40, max(5, Int((ph * k).rounded())))
        var out = Patch(columns: n, rows: m, level: level, light: [Float](repeating: 0, count: n * m), weight: [Float](repeating: 0, count: n * m))
        let left = p.x * k - Double(n) / 2, top = p.y * k - Double(m) / 2
        var sum: Float = 0, all: Float = 0
        for r in 0..<m { for c in 0..<n {
            let x = Int((left + Double(c) + 0.5).rounded(.down)), y = Int((top + Double(r) + 0.5).rounded(.down)), inside = x >= 0 && y >= 0 && x < l.width && y < l.height
            let u = (Double(c) + 0.5) / Double(n) * 2 - 1, v = (Double(r) + 0.5) / Double(m) * 2 - 1, q = inside ? Float(exp(-0.8 * (u * u + v * v))) : 0
            out.light[r * n + c] = l.pixels[min(max(y, 0), l.height - 1) * l.width + min(max(x, 0), l.width - 1)]
            out.weight[r * n + c] = q
            sum += q * out.light[r * n + c]; all += q
        } }
        let mean = sum / max(all, 1e-6)
        var d: Float = 0
        for i in out.light.indices { out.light[i] -= mean; d += out.weight[i] * out.light[i] * out.light[i] }
        // Weighted already, so that one product is enough for each place.
        let k2 = 1 / max((d * max(all, 1e-6)).squareRoot(), 1e-3)
        for i in out.light.indices { out.light[i] *= out.weight[i] * k2 * max(all, 1e-6) }
        for i in out.weight.indices { out.weight[i] /= max(all, 1e-6) }
        return out
    }

    /// The places around a point that look most like it, the best first.
    private func search(_ g: GreyStack, for patch: Patch, around p: Pose, _ radius: Double) -> [(x: Double, y: Double, match: Float)] {
        let l = g.levels[patch.level], k = Double(l.width) / Double(g.width), n = patch.columns, m = patch.rows
        // (Up to a third of it may stick out of the picture; there its edge goes on.)
        let left = p.x * k - Double(n) / 2, top = p.y * k - Double(m) / 2, r = max(3, radius * k)
        let x0 = max(-n / 3, Int((left - r).rounded())), x1 = min(l.width - n + n / 3, Int((left + r).rounded())), y0 = max(-m / 3, Int((top - r).rounded())), y1 = min(l.height - m + m / 3, Int((top + r).rounded()))
        guard x1 >= x0, y1 >= y0 else { return [] }
        let wide = x1 - x0 + n, high = y1 - y0 + m, across = x1 - x0 + 1, down = y1 - y0 + 1
        var area = [Float](repeating: 0, count: wide * high)
        area.withUnsafeMutableBufferPointer { a in
            for y in 0..<high {
                let row = l.pixels + min(max(y + y0, 0), l.height - 1) * l.width, to = a.baseAddress! + y * wide, from = max(0, -x0), end = min(wide, l.width - x0)
                if end > from { memcpy(to + from, row + (from + x0), (end - from) * 4) }
                for x in 0..<min(from, wide) { to[x] = row[0] }
                for x in max(end, 0)..<max(end, wide) { to[x] = row[l.width - 1] }
            }
        }
        let squares = vDSP.square(area)
        var like = [Float](repeating: -1, count: across * down)
        area.withUnsafeBufferPointer { a in squares.withUnsafeBufferPointer { s in patch.light.withUnsafeBufferPointer { t in patch.weight.withUnsafeBufferPointer { q in
            let a = a.baseAddress!, s = s.baseAddress!, t = t.baseAddress!, q = q.baseAddress!, count = vDSP_Length(n)
            for y in 0..<down { for x in 0..<across {
                var both: Float = 0, sum: Float = 0, square: Float = 0, d: Float = 0
                for r in 0..<m {
                    let i = (y + r) * wide + x, j = r * n
                    vDSP_dotpr(a + i, 1, t + j, 1, &d, count); both += d
                    vDSP_dotpr(a + i, 1, q + j, 1, &d, count); sum += d
                    vDSP_dotpr(s + i, 1, q + j, 1, &d, count); square += d
                }
                let v = square - sum * sum
                like[y * across + x] = v > 0.2 ? both / v.squareRoot() : 0
            } }
        } } } }
        var out: [(x: Double, y: Double, match: Float)] = []
        let near = max(2, min(n, m) / 3)
        while out.count < 3, case let i = Int(vDSP.indexOfMaximum(like).0), like[i] > max(0.25, (out.first?.match ?? 0) - 0.2) {
            let x = i % across, y = i / across
            out.append(((Double(x + x0) + Double(n) / 2) / k, (Double(y + y0) + Double(m) / 2) / k, like[i]))
            for v in max(0, y - near)...min(down - 1, y + near) { for u in max(0, x - near)...min(across - 1, x + near) { like[v * across + u] = -1 } }
        }
        return out
    }

    private static func alike(_ a: [Float], _ b: [Float]) -> Float {
        let x = vDSP.add(-vDSP.mean(a), a), y = vDSP.add(-vDSP.mean(b), b), k = (vDSP.sumOfSquares(x) * vDSP.sumOfSquares(y)).squareRoot()
        return k > 1 ? vDSP.dot(x, y) / k : 1
    }
}
