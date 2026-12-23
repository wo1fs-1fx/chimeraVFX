import CoreVideo
import Foundation
import simd
import VFXCore

/// Follows something in a video clip, picture by picture, and tells where in the composition it is: with everything that is done to the clip,
/// its place, size and turn, its speed, its time curve and what it hangs on itself. About a hundred pictures a second or more.
public enum Tracking {
    /// A box around the thing at a moment of the composition; its middle in composition pixels, (0, 0) in the middle of the frame.
    public struct Mark: Sendable, Equatable {
        public var middle: Vec2, size: Vec2, at: Double
        public init(middle: Vec2, size: Vec2, at: Double) { self.middle = middle; self.size = size; self.at = at }
    }

    public struct Place: Sendable {
        /// A moment of the composition, and the middle of the box then.
        public var t: Double, position: Vec2
        /// Compared with the moment of the mark: 1 is as large, 90 a quarter turn clockwise.
        public var scale = 1.0, turn = 0.0
    }

    /// Why something couldn't be followed any further: it left the picture, another shot begins, or it is covered or looks quite different.
    public enum Why: String, Sendable { case left, cut, hidden }

    public struct Found: Sendable {
        /// One for each frame of the composition, from the first in which it was seen to the last.
        public var places: [Place] = []
        /// Its last sight on the way back and on the way on, when it couldn't be followed as far as was asked.
        public var lostBefore: Double?, lostAfter: Double?
        /// What happened to it on the way on, else on the way back.
        public var why = Why.hidden
        /// Stretches in which something was in front of it; there it goes on as it must have gone.
        public var covered: [ClosedRange<Double>] = []
        public var wasStopped = false
    }

    /// The box around a part of a clip's picture, as it lies on the frame at a moment. The part is given from 0 to 1, from the upper left corner.
    public static func mark(around b: CGRect, in k: Clip, _ e: Evaluator, at t: Double) -> Mark? {
        let eye = Eye(clip: k, e: e, size: Vec2(1, 1), calm: Steadying.shared.places(of: k, e))
        guard let m = eye.seen(Vec2(b.midX, b.midY), nil, t), let x = eye.seen(Vec2(b.maxX, b.midY), nil, t), let y = eye.seen(Vec2(b.midX, b.maxY), nil, t) else { return nil }
        return Mark(middle: m, size: Vec2((x - m).length * 2, (y - m).length * 2), at: t)
    }

    /// Follows what is in the box, back to `from` and on to `to`. `stop` ends it early; what is there by then is kept.
    public static func follow(_ mark: Mark, clip id: ID, in p: Project, comp: ID, from: Double? = nil, to: Double? = nil,
                              progress: @escaping @Sendable (Double) -> Void = { _ in }, stop: @escaping @Sendable () -> Bool = { false }) throws -> Found {
        guard let c = p.comp(comp), let k = c.clip(id) else { throw CommandError("That clip isn't there any more.") }
        guard k.kind == .video, let m = p.item(k.media) else { throw CommandError("Only what moves in a video can be followed, and “\(k.name)” is \(k.kind == .comp ? "a group: open it, and follow there" : "none").") }
        guard let u = Places.file(m, project: p.id), let file = VideoFile(u) else { throw CommandError("The file of “\(m.name)” can't be read, so nothing in it can be followed.") }
        let e = Evaluator(project: p, comp: c), first = c.rate.frame(at: max(k.start, from ?? k.start) + 1e-6), last = max(first, c.rate.frame(at: min(k.end, to ?? k.end) - c.frame / 2))
        let at = min(last, max(first, c.rate.frame(at: mark.at + 1e-6))), table = file.table
        /// The picture of the file that shows in a frame of the composition. Where new ones are made between two, also how far on the way to the next one it is.
        func look(_ f: Int) -> (n: Int, part: Double) {
            let m = e.moment(of: k, at: c.rate.time(ofFrame: f) - k.start, frame: c.frame) { t in table.way(at: t).map { ($0.next, $0.part, table.steady ? table.rate : 0) } }
            return (table.picture(at: m.now), m.next == nil ? 0 : m.part)
        }
        // The largest that is worth it: what is a tenth of a pixel off there, nobody sees.
        let shown = Vec2(Double(max(2, m.width)), Double(max(2, m.height))), small = min(1, 1920 / max(shown.x, shown.y))
        let w = max(8, Int((shown.x * small / 2).rounded()) * 2), h = max(8, Int((shown.y * small / 2).rounded()) * 2), size = Vec2(Double(w), Double(h))
        let eye = Eye(clip: k, e: e, size: size, calm: Steadying.shared.places(of: k, e, stop: stop))

        // The box as the file's picture sees it.
        let now = c.rate.time(ofFrame: at)
        guard let middle = eye.under(mark.middle, now), let across = eye.under(mark.middle + Vec2(1, 0), now), let down = eye.under(mark.middle + Vec2(0, 1), now) else { throw CommandError("The box doesn't lie on the picture of “\(k.name)”.") }
        guard middle.x > 0, middle.y > 0, middle.x < size.x, middle.y < size.y else { throw CommandError("The middle of the box lies outside the picture of “\(k.name)”.") }
        let x = across - middle, y = down - middle, turn = atan2(x.y, x.x)
        let box = Vec2((mark.size.x * x.length).clamped(12, size.x), (mark.size.y * y.length).clamped(12, size.y))
        let start = Pose(x: middle.x, y: middle.y, a: cos(turn), b: sin(turn))

        let row: [(n: Int, part: Double)] = (first...last).map { look($0) }, numbers = row.map { $0.n }, n0 = row[at - first].n
        let low = numbers.min() ?? n0, high = row.map { $0.n + ($0.part > 0 ? 1 : 0) }.max() ?? n0
        let film = Film(item: m, project: p.id, file: file, width: w, height: h), all = Double(max(1, high - low)), lock = NSLock()
        var done = 0, ways: [Way?] = [nil, nil], failed: Error?
        // On and back at the same time.
        DispatchQueue.concurrentPerform(iterations: 2) { i in
            do {
                let way = try film.follow(start, box, from: n0, to: i == 0 ? high : low, stop: stop) { lock.withLock { done += 1; if done % 8 == 0 { progress(Double(done) / all) } } }
                lock.withLock { ways[i] = way }
            } catch { lock.withLock { failed = failed ?? error } }
        }
        if let failed { throw failed }
        guard let on = ways[0], let back = ways[1] else { return Found() }

        // From the file's pictures to the composition's frames.
        var out = Found(), poses = back.poses.merging(on.poses) { $1 }
        poses[n0] = start
        /// Where it lies at a moment that shows a picture of the file, and there a pixel to the right of it and one down at the start.
        func lies(_ n: Int, _ t: Double) -> [Vec2]? {
            guard let q = poses[n] else { return nil }
            let c0 = cos(turn), s0 = sin(turn), a = q.a * c0 + q.b * s0, b = q.b * c0 - q.a * s0
            func moved(_ v: Vec2) -> Vec2 { Vec2(q.x + a * v.x - b * v.y, q.y + b * v.x + a * v.y) }
            guard let o = eye.seen(moved(.zero), n, t), let r = eye.seen(moved(x), n, t), let d = eye.seen(moved(y), n, t) else { return nil }
            return [o, r, d]
        }
        for (i, f) in (first...last).enumerated() {
            let t = c.rate.time(ofFrame: f), part = row[i].part
            guard var p = lies(row[i].n, t) else { continue }
            if part > 0 {
                guard let next = lies(row[i].n + 1, t) else { continue }
                for j in p.indices { p[j] = p[j] + (next[j] - p[j]) * part }
            }
            let o = p[0], right = p[1] - o, under = p[2] - o, was = out.places.last?.turn ?? 0, now = atan2(right.y, right.x) * 180 / .pi
            out.places.append(Place(t: t, position: o, scale: abs(right.x * under.y - right.y * under.x).squareRoot(), turn: was + (now - was).remainder(dividingBy: 360)))
        }
        // The first turn counted is the one at the mark.
        if let o = out.places.min(by: { abs($0.t - now) < abs($1.t - now) }) {
            let rounds = (o.turn / 360).rounded() * 360
            for i in out.places.indices { out.places[i].turn -= rounds }
        }
        fill(&out.places, c)
        func time(_ n: Int, _ onward: Bool) -> Double? { (onward ? numbers.lastIndex { $0 <= n } : numbers.firstIndex { $0 >= n }).map { c.rate.time(ofFrame: first + $0) } }
        if let a = out.places.first?.t, let b = out.places.last?.t {
            if a > c.rate.time(ofFrame: first) + c.frame / 2 { out.lostBefore = a }
            if b < c.rate.time(ofFrame: last) - c.frame / 2 { out.lostAfter = b }
            // (Played backwards, the way on through the clip is the way back through the file.)
            let turned = k.playsBackwards
            out.why = (out.lostAfter != nil) != turned ? on.why : back.why
        }
        for r in back.covered + on.covered {
            if let a = time(r.lowerBound, false), let b = time(r.upperBound, true) { out.covered.append(min(a, b)...max(a, b)) }
        }
        out.covered.sort { $0.lowerBound < $1.lowerBound }
        out.wasStopped = on.wasStopped || back.wasStopped
        return out
    }

    /// A time curve can go where nobody looked: there it stays where it was.
    private static func fill(_ l: inout [Place], _ c: Comp) {
        guard let a = l.first, let b = l.last, case let n = c.rate.frame(at: b.t) - c.rate.frame(at: a.t) + 1, n > l.count else { return }
        var all: [Place] = [], i = 0
        for f in 0..<n {
            let t = c.rate.time(ofFrame: c.rate.frame(at: a.t) + f)
            while i + 1 < l.count, l[i + 1].t <= t + c.frame / 2 { i += 1 }
            var p = l[i]
            p.t = t
            all.append(p)
        }
        l = all
    }

    /// From the picture of a file to the composition and back.
    private struct Eye {
        let clip: Clip, e: Evaluator, size: Vec2
        /// Where each picture is put when the clip is steadied.
        let calm: ((Int?, Double) -> Moved?)?
        private func plane(_ t: Double) -> Placement3D? { Stage.placement(clip, e, time: t) }
        /// A point of one of the file's pictures, from its upper left corner, on the frame. Without a number: of the one that shows then.
        func seen(_ q: Vec2, _ n: Int?, _ t: Double) -> Vec2? {
            var u = Vec2(q.x / size.x, q.y / size.y)
            if let m = calm?(n, t - clip.start) { u = m(u) }
            return plane(t).flatMap { p in p.project(Vec2((u.x - 0.5) * p.size.x, (u.y - 0.5) * p.size.y)) }
        }
        func under(_ q: Vec2, _ t: Double) -> Vec2? {
            guard let p = plane(t), let on = p.unproject(q) else { return nil }
            var u = Vec2(on.x / p.size.x + 0.5, on.y / p.size.y + 0.5)
            if let m = calm?(nil, t - clip.start) { u = m.filmed(u) }
            return Vec2(u.x * size.x, u.y * size.y)
        }
    }

    /// Where it went from the first picture on: for each picture it was seen in, or must have been.
    private struct Way { var poses: [Int: Pose] = [:], covered: [ClosedRange<Int>] = [], why = Why.hidden, wasStopped = false }

    private struct Film {
        let item: MediaItem, project: ID, file: VideoFile, width: Int, height: Int
        /// How long it may be hidden before it counts as gone.
        static let patience = 1.0

        func follow(_ start: Pose, _ box: Vec2, from n0: Int, to end: Int, stop: () -> Bool, tick: () -> Void) throws -> Way {
            guard n0 != end else { return Way() }
            let g = GreyStack(width: width, height: height), limit = max(8, Int(file.table.rate * Film.patience))
            var f: Follower?, seen: [(n: Int, pose: Pose)] = [], way = Way()
            func look(_ n: Int, _ b: CVPixelBuffer) throws -> Bool {
                if stop() { way.wasStopped = true; return false }
                g.take(b, turns: file.turns, mirrored: file.mirrored)
                guard let f else {
                    let one = Follower(g, start, width: box.x, height: box.y, picture: b, way: orientation)
                    guard one.grip > 0.8 else { throw CommandError("There is nothing to hold on to in that box: it is too plain. Put it around something with edges or a pattern.") }
                    f = one; seen = [(n, start)]
                    return true
                }
                tick()
                if case .seen(let p, true) = f.next(g, picture: b) { seen.append((n, p)) }
                if f.missing == 1 { way.why = f.isAtEdge(g) ? .left : f.sawCut ? .cut : .hidden }
                // Nothing comes back from before a cut.
                return f.missing <= limit && !(f.missing > 0 && way.why == .cut)
            }
            try pictures(from: n0, to: end, look)
            guard f != nil else { throw CommandError("“\(item.name)” can't be read at that moment.") }
            for (i, s) in seen.enumerated() {
                way.poses[s.n] = s.pose
                guard i > 0, case let o = seen[i - 1], abs(s.n - o.n) > 1 else { continue }
                // It went on as it did before, and arrived as it goes on after.
                let long = Double(abs(s.n - o.n)), from = speed(seen, i - 1, -1), to = speed(seen, i, 1)
                for k in 1..<abs(s.n - o.n) {
                    let u = Double(k) / long, v = 1 - u, h0 = v * v * (1 + 2 * u), h1 = u * u * (3 - 2 * u), d0 = u * v * v * long, d1 = -u * u * v * long
                    var q = Pose(x: h0 * o.pose.x + h1 * s.pose.x + d0 * from.x + d1 * to.x, y: h0 * o.pose.y + h1 * s.pose.y + d0 * from.y + d1 * to.y)
                    q.a = v * o.pose.a + u * s.pose.a; q.b = v * o.pose.b + u * s.pose.b
                    way.poses[o.n + (s.n > o.n ? k : -k)] = q
                }
                if long > 3 { way.covered.append(min(o.n, s.n)...max(o.n, s.n)) }
            }
            return way
        }

        /// Pixels a picture, over a few pictures before or after one.
        private func speed(_ l: [(n: Int, pose: Pose)], _ i: Int, _ side: Int) -> Vec2 {
            var j = i
            while l.indices.contains(j + side), abs(l[j + side].n - l[i].n) <= 5, abs(l[j + side].n - l[j].n) == 1 { j += side }
            guard j != i else { return .zero }
            let n = Double(abs(l[j].n - l[i].n)) * Double(side)
            return Vec2((l[j].pose.x - l[i].pose.x) / n, (l[j].pose.y - l[i].pose.y) / n)
        }

        private var orientation: CGImagePropertyOrientation {
            switch (file.turns, file.mirrored) {
            case (0, false): return .up
            case (1, false): return .right
            case (2, false): return .down
            case (3, false): return .left
            case (0, true): return .upMirrored
            case (1, true): return .leftMirrored
            case (2, true): return .downMirrored
            default: return .rightMirrored
            }
        }

        /// The pictures one after the other, on or back. Files can only be read forward, so on the way back they come a few dozen at a time.
        private func pictures(from n0: Int, to end: Int, _ use: (Int, CVPixelBuffer) throws -> Bool) throws {
            let table = file.table, upright = file.turns % 2 == 0, w = upright ? width : height, h = upright ? height : width
            func read(_ a: Int, _ b: Int, _ use: (Int, CVPixelBuffer) throws -> Bool) throws {
                var last = a - 1
                try MediaReading.pictures(item, project: project, width: w, height: h, from: max(0, table.times[a] - 1e-3), to: table.times[b] + 1e-3) { p, t in
                    let n = table.picture(at: t + 1e-4)
                    guard n > last, n <= b else { return n <= b }
                    last = n
                    return try use(n, p)
                }
            }
            if end > n0 { return try read(n0, end, use) }
            var top = n0
            while top >= end {
                let low = max(end, top - 31)
                var some: [(Int, CVPixelBuffer)] = []
                try read(low, top) { some.append(($0, $1)); return true }
                for (n, b) in some.reversed() { if try !autoreleasepool(invoking: { try use(n, b) }) { return } }
                top = low - 1
            }
        }
    }
}

// MARK: - As a movement others can hang on

public extension Tracking.Found {
    /// Puts the movement on an invisible clip, with as few keyframes as it takes to stay within half a pixel, so that it can be eased and corrected by hand.
    /// What the clip did before the first place stays, so that one can go on where something was lost.
    ///   - size, turn: whether it also grows and turns like what it follows.
    func write(on null: inout Clip, _ c: Comp, size: Bool, turn: Bool) {
        guard let from = places.first?.t else { return }
        let goesOn = !(null.props["position"]?.keys.isEmpty ?? true), start = null.start
        func put(_ id: String, _ samples: [[Double]], near: Double, split: Bool = false, _ value: @escaping ([Double]) -> Value) {
            let new = Keyframe.through(samples, step: c.frame, near: near) { value(samples[$0]) }
            var p = goesOn ? null.prop(id) : Prop(value(samples[0]), split: split)
            // (What stays where it is needs a keyframe only when it was somewhere else before.)
            let old = p.keys.filter { $0.t < from - start - c.frame / 2 }
            p.keys = old + new.map { k in var k = k; k.t += from - start; return k }
            if p.keys.count == 1 || p.keys.allSatisfy({ $0.v == p.keys[0].v }) { p.value = p.keys[0].v; p.keys = [] }
            null.props[id] = p
        }
        put("position", places.map { [$0.position.x, $0.position.y] }, near: 0.4, split: true) { .point(Vec2($0[0].tidy, $0[1].tidy)) }
        // Going on, it is as large and as turned as it was there.
        let t = from - start, k = goesOn && size ? null.prop("scale").keyed(at: t, path: false).point.x : 100, a = goesOn && turn ? null.prop("rotation").keyed(at: t, path: false).number : 0
        if size { put("scale", places.map { [k * $0.scale] }, near: 0.25) { .point(Vec2($0[0].tidy, $0[0].tidy)) } }
        if turn { put("rotation", places.map { [a + $0.turn] }, near: 0.15) { .number($0[0].tidy) } }
    }
}
