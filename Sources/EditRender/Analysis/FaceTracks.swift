import Accelerate
import EditCore
import Foundation

/// Whose face is where in a film: what was found in its frames, and what that says about those in between. Everything a frame gets comes from the
/// frames around it, never from what was asked for before. (Used with the finder's lock held.)
final class FaceTracks {
    /// What a frame shows by itself.
    struct Sight { let faces: [FacePlace], small: SmallPicture }

    let id: Int, count: Int
    /// Every so many pictures one is looked at for the others: 30 in a second are enough.
    let step: Int
    /// So many of those before and after a frame count for it.
    let reach: Int
    let aspect: Double
    var sights: [Int: Sight] = [:], busy: Set<Int> = [], settled: [Int: [FacePlace]] = [:]
    /// The frame that was asked for last, for each clip that shows the film at the moment: they can be at different places in it.
    private var places: [(number: Int, turn: Int)] = [], turn = 0

    init(_ p: SourceFrame.Place, aspect: Double) {
        id = p.film; count = p.count; self.aspect = aspect
        step = max(1, Int((p.rate / 30).rounded()))
        reach = max(2, min(24, Int((0.8 * p.rate / Double(step)).rounded())))
    }

    /// The pictures that are looked at after one or before it, the nearest first.
    func numbers(from n: Int, _ way: Int, _ far: Int) -> [Int] {
        let first = way > 0 ? (n / step + 1) * step : ((n + step - 1) / step - 1) * step
        return (0..<far).map { first + $0 * way * step }.filter { $0 >= 0 && $0 < count }
    }
    /// All that have to be known for a frame. (One more than count for it, to tell a cut from a flash and how somebody moves.)
    func around(_ n: Int) -> [Int] { numbers(from: n, -1, reach + 1) + numbers(from: n, 1, reach + 1) }
    /// Nothing that isn't known yet can change what a frame has.
    func isSure(_ n: Int) -> Bool { sights[n] != nil && around(n).allSatisfy { sights[$0] != nil } }

    /// A frame is asked for. Gives back the one before it in the same row, when there is one.
    func ask(_ n: Int) -> Int? {
        turn += 1
        places.removeAll { turn - $0.turn > 30 }
        let i = places.indices.filter { abs(places[$0].number - n) <= 6 * step }.min { abs(places[$0].number - n) < abs(places[$1].number - n) }, before = i.map { places.remove(at: $0).number }
        places.append((n, turn))
        if places.count > 8 { places.removeFirst() }
        return before
    }
    /// Somebody is about to ask for a frame that near to this one. After a jump nobody goes on where it was before.
    func isWanted(_ n: Int, within far: Int) -> Bool { places.contains { turn - $0.turn <= 2 * places.count && abs($0.number - n) <= far } }

    /// Small pictures of some seconds are kept, around every place.
    func tidy() {
        if settled.count > 100_000 { settled = [:] }
        guard sights.count > 60 + 100 * places.count else { return }
        let away = sights.keys.map { n in (number: n, by: places.reduce(count) { min($0, abs($1.number - n)) }) }, far = Set(away.sorted { $0.by > $1.by }.prefix(60).map(\.number))
        sights = sights.filter { !far.contains($0.key) }
        known.cuts = known.cuts.filter { !far.contains($0.key.a) }
        known.links = known.links.filter { !far.contains($0.key.a) }
        known.trails = known.trails.filter { !far.contains($0.key.from) }
    }

    private struct Pair: Hashable { let a: Int, b: Int }
    /// What follows from the finds, so that it is worked out only once.
    private struct Known { var cuts: [Pair: Bool] = [:], links: [Pair: [Int?]] = [:], trails: [Way: (steps: [Step], isOver: Bool)] = [:] }
    private var known = Known()

    // MARK: A frame

    private typealias Found = (number: Int, face: FacePlace)

    /// Every face in a frame, the main one first.
    /// - Parameter passing: what it shows when it couldn't be looked at properly. That counts for now.
    func faces(_ n: Int, passing: Sight? = nil) -> [FacePlace] {
        // (What follows from half of it isn't remembered.)
        let kept = known, isSure = isSure(n), isPassing = sights[n] == nil
        if isPassing { sights[n] = passing }
        defer { if !isSure { known = kept }; if isPassing { sights[n] = nil } }
        guard let now = sights[n] else { return [] }
        let before = shot(n, -1), after = shot(n, 1)
        var out = now.faces.indices.map { steadied(now.faces[$0], n, chain($0, n, before), chain($0, n, after)) }
        // Who isn't found here, but before or after it.
        func lost(_ side: [Int]) -> [(place: FacePlace, age: Double)] {
            side.enumerated().flatMap { k, o in sights[o]!.faces.indices.compactMap { i in
                guard let s = trail(o, i, to: n) else { return nil }
                var f = s.place
                (f.across, f.down) = size([(o, sights[o]!.faces[i])] + chain(i, o, Array(side[(k + 1)...])), seenFrom: n)
                return (f, Double(k + 1 + 3 * s.unsure))
            } }
        }
        var next = lost(after)
        for p in lost(before) {
            var f = p.place
            if let i = next.indices.min(by: { next[$0].place.distance(f, aspect: aspect) < next[$1].place.distance(f, aspect: aspect) }), next[i].place.distance(f, aspect: aspect) < 2, next[i].place.isLike(f) {
                let q = next.remove(at: i), k = p.age / (p.age + q.age)
                f = FacePlace(x: mix(f.x, q.place.x, k), y: mix(f.y, q.place.y, k), across: mix(f.across, q.place.across, k), down: mix(f.down, q.place.down, k), tilt: f.tilt)
            }
            out.append(f)
        }
        out += next.map(\.place)
        // While it can't be looked at nobody counts as gone: they are where they were in the nearest frame that is known, however long it takes.
        if isPassing, out.isEmpty, let o = sights.keys.filter({ $0 != n }).min(by: { (abs($0 - n), $0) < (abs($1 - n), $1) }), !isCut(o, n) { return faces(o) }
        return out.sorted(by: FacePlace.isBefore)
    }

    private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }

    /// Who trembles is held still, and who moves is followed at once: a find is moved towards the middle of those before and after it, the more
    /// the closer it is to that.
    private func steadied(_ own: FacePlace, _ n: Int, _ l: [Found], _ r: [Found]) -> FacePlace {
        var f = own
        (f.across, f.down) = size([(n, own)] + l + r, seenFrom: n)
        let near = min(4, l.count, r.count)
        guard near > 0 else { return f }
        /// Where it would be if it had gone straight from one to the other.
        func between(_ k: Int) -> Vec2 {
            let a = Double(n - l[k].number), b = Double(r[k].number - n)
            return Vec2(mix(l[k].face.x, r[k].face.x, a / (a + b)), mix(l[k].face.y, r[k].face.y, a / (a + b)))
        }
        var calm = Vec2(own.x, own.y), turn = Vec2(cos(2 * own.tilt), sin(2 * own.tilt)), all = 1.0
        for k in 0..<near {
            let w = 2 * (1 - Double(k + 1) / Double(near + 1))
            calm = calm + between(k) * w; all += w
            for t in [l[k].face.tilt, r[k].face.tilt] { turn = turn + Vec2(cos(2 * t), sin(2 * t)) * (w / 2) }
        }
        calm = calm * (1 / all)
        let quick = (Vec2(own.x, own.y) + between(0)) * 0.5
        f.x = calm.x; f.y = calm.y
        let k = ((f.distance(own, aspect: aspect) - 0.04) / 0.08).clamped(0, 1)
        f.x = mix(calm.x, quick.x, k); f.y = mix(calm.y, quick.y, k)
        f.tilt = atan2(turn.y, turn.x) / 2
        return f
    }

    /// How large it is, by all frames it was found in. The large finds count more, so that a cover doesn't keep growing and shrinking, and those at the
    /// edge of the picture hardly: what is seen of a face there is only a part.
    private func size(_ list: [Found], seenFrom n: Int) -> (Double, Double) {
        var a = 0.0, d = 0.0, all = 0.0
        for (m, f) in list {
            let c = cos(.pi / 2 * Double(abs(m - n)) / Double((reach + 1) * step)), isPart = min(f.x, 1 - f.x) < 1.3 * f.across || min(f.y, 1 - f.y) < 1.3 * f.down
            let w = c * c * (isPart ? 0.02 : 1)
            a += w * pow(f.across, 4); d += w * pow(f.down, 4); all += w
        }
        return all > 0 ? (pow(a / all, 0.25), pow(d / all, 0.25)) : (list[0].face.across, list[0].face.down)
    }

    // MARK: From frame to frame

    /// The frames of the same shot before or after one, the nearest first, as far as they are known.
    private func shot(_ n: Int, _ way: Int) -> [Int] {
        var out: [Int] = [], at = n
        for m in numbers(from: n, way, reach) {
            guard sights[m] != nil, !isCut(at, m) else { break }
            out.append(m)
            at = m
        }
        return out
    }

    /// Another shot begins between two that follow each other. When the camera swings around, the picture is still there, only shifted, and after a flash
    /// of light it is as it was before.
    private func isCut(_ x: Int, _ y: Int) -> Bool {
        let pair = Pair(a: min(x, y), b: max(x, y))
        if let there = known.cuts[pair] { return there }
        func differ(_ a: Int?, _ b: Int?) -> Bool {
            guard let a, let b, let p = sights[a]?.small, let q = sights[b]?.small else { return true }
            return SubjectFinder.difference(p.points, q.points) > 25 && p.follow(FacePlace(x: 0.5, y: 0.5, across: 0.3, down: 0.33), to: q, near: Vec2(0.5, 0.5), least: 0.8) == nil
        }
        let cut = differ(pair.a, pair.b) && differ(pair.a, numbers(from: pair.b, 1, 1).first) && differ(numbers(from: pair.a, -1, 1).first, pair.b)
        known.cuts[pair] = cut
        return cut
    }

    /// Which face of a frame is which in the next one, the closest two first. nil: it isn't found there.
    private func links(_ a: Int, _ b: Int) -> [Int?] {
        if let there = known.links[Pair(a: a, b: b)] { return there }
        guard let p = sights[a]?.faces, let q = sights[b]?.faces else { return [] }
        var out = [Int?](repeating: nil, count: p.count), pairs: [(d: Double, i: Int, j: Int)] = []
        for i in p.indices { for j in q.indices where p[i].isLike(q[j]) { let d = p[i].distance(q[j], aspect: aspect); if d < 2.5 { pairs.append((d, i, j)) } } }
        var taken: Set<Int> = []
        for x in pairs.sorted(by: { ($0.d, $0.i, $0.j) < ($1.d, $1.i, $1.j) }) where out[x.i] == nil && taken.insert(x.j).inserted { out[x.i] = x.j }
        known.links[Pair(a: a, b: b)] = out
        return out
    }

    /// The same face in the frames of a list, as long as it is found in each.
    private func chain(_ i: Int, _ n: Int, _ list: [Int]) -> [Found] {
        var out: [Found] = [], at = n, i = i
        for m in list {
            guard sights[m] != nil, let j = links(at, m)[i] else { break }
            out.append((m, sights[m]!.faces[j]))
            at = m; i = j
        }
        return out
    }

    /// On its way from a frame where a face was found through those where it isn't.
    private struct Step {
        var place: FacePlace
        /// How far it moves from one picture to the next.
        var speed: Vec2
        /// For so many frames nothing there looked like it.
        var unsure = 0
    }
    private struct Way: Hashable { let from: Int, index: Int, way: Int }

    /// Where a face found in one frame is in another, when it isn't found in any between them nor there.
    private func trail(_ o: Int, _ i: Int, to n: Int) -> Step? {
        let way = n > o ? 1 : -1, key = Way(from: o, index: i, way: way), path = numbers(from: o, way, reach + 1).prefix { way > 0 ? $0 <= n : $0 >= n }
        var t = known.trails[key] ?? ([start(o, i, way)], false)
        while !t.isOver, t.steps.count <= path.count {
            let k = t.steps.count
            if let s = next(t.steps[k - 1], k == 1 ? i : nil, k == 1 ? o : path[k - 2], path[k - 1], from: o, i) { t.steps.append(s) } else { t.isOver = true }
        }
        known.trails[key] = t
        guard t.steps.count > path.count else { return nil }
        let s = t.steps[path.count], at = path.last ?? o
        // (Between two that are looked at.)
        return at == n ? s : next(s, path.isEmpty ? i : nil, at, n, from: o, i)
    }

    private func start(_ o: Int, _ i: Int, _ way: Int) -> Step {
        let f = sights[o]!.faces[i]
        guard let b = chain(i, o, numbers(from: o, -way, 1)).last else { return Step(place: f, speed: .zero) }
        return Step(place: f, speed: Vec2(f.x - b.face.x, f.y - b.face.y) * (1 / Double(o - b.number)))
    }

    /// - Parameters:
    ///   - index: which face of `a` it is, when it was found there.
    ///   - o: the frame it was found in, and as which one.
    private func next(_ s: Step, _ index: Int?, _ a: Int, _ b: Int, from o: Int, _ i: Int) -> Step? {
        guard let origin = sights[o], let there = sights[b], !isCut(a, b) else { return nil }
        let same = links(a, b)
        if let index, same[index] != nil { return nil }
        var n = s
        let dt = Double(b - a)
        n.place.x += s.speed.x * dt; n.place.y += s.speed.y * dt
        if let at = origin.small.follow(origin.faces[i], to: there.small, near: Vec2(n.place.x, n.place.y)) {
            n.speed = s.speed * 0.5 + Vec2(at.x - s.place.x, at.y - s.place.y) * (0.5 / dt)
            n.place.x = at.x; n.place.y = at.y
            n.unsure = 0
        } else {
            // Something is in front of it, or it has turned away.
            n.unsure += 1
            if n.unsure > 6 { return nil }
        }
        let p = n.place, isNew = Set(there.faces.indices).subtracting(same.compactMap { $0 })
        if p.x < -0.8 * p.across || p.x > 1 + 0.8 * p.across || p.y < -0.8 * p.down || p.y > 1 + 0.8 * p.down { return nil }
        // It is found again, or was the same as another.
        if there.faces.indices.contains(where: { there.faces[$0].distance(p, aspect: aspect) < (isNew.contains($0) ? 1.2 : 0.5) }) { return nil }
        return n
    }
}

/// A small copy of a picture: in gray, to follow things in it, and a few hundred points in color, to tell shots apart.
struct SmallPicture: Sendable {
    let width: Int, height: Int
    let gray: [UInt8], points: [UInt8]

    /// Where what is around a face in this picture is in another one, near where it is expected. nil when it isn't there, or too plain to tell.
    /// - Parameter least: how alike they have to be, up to 1.
    func follow(_ f: FacePlace, to other: SmallPicture, near: Vec2, least: Float = 0.55) -> Vec2? {
        // A square one and a half times as high as the face, as 24 × 24 cells, on all places within 12 cells.
        let n = 24, room = 12, w = Double(width), h = Double(height), cell = max(0.2, f.down * h / 8)
        let a = piece(f.x * w, f.y * h, cell, n), b = other.piece(near.x * w, near.y * h, cell, n + 2 * room)
        var known: [Int: Float] = [:]
        func like(_ x: Int, _ y: Int) -> Float {
            guard x >= 0, y >= 0, x <= 2 * room, y <= 2 * room else { return -1 }
            if let k = known[y * 64 + x] { return k }
            // (Of two places that are as good the nearer one is right.)
            let far = Float((Double((x - room) * (x - room) + (y - room) * (y - room))).squareRoot()), v = SmallPicture.likeness(a, b, x, y) - 0.004 * far
            known[y * 64 + x] = v
            return v
        }
        var best = (x: room, y: room, v: like(room, room))
        for y in stride(from: 0, through: 2 * room, by: 2) { for x in stride(from: 0, through: 2 * room, by: 2) where like(x, y) > best.v { best = (x, y, like(x, y)) } }
        for y in best.y - 1...best.y + 1 { for x in best.x - 1...best.x + 1 where like(x, y) > best.v { best = (x, y, like(x, y)) } }
        guard best.v > least else { return nil }
        /// Between the cells: the top of a parabola through three of them.
        func top(_ l: Float, _ r: Float) -> Double { let d = l - 2 * best.v + r; return l > -1 && r > -1 && d < -1e-4 ? Double(0.5 * (l - r) / d).clamped(-0.5, 0.5) : 0 }
        let x = Double(best.x - room) + top(like(best.x - 1, best.y), like(best.x + 1, best.y)), y = Double(best.y - room) + top(like(best.x, best.y - 1), like(best.x, best.y + 1))
        return Vec2(near.x + x * cell / w, near.y + y * cell / h)
    }

    /// Part of the picture as n × n numbers, and which of those are inside it.
    private struct Piece { let n: Int, values: [Float], x: Range<Int>, y: Range<Int> }

    private func piece(_ x: Double, _ y: Double, _ cell: Double, _ n: Int) -> Piece {
        let left = x - cell * Double(n) / 2, top = y - cell * Double(n) / 2, s = max(1, min(4, Int(cell.rounded())))
        var out = [Float](repeating: 0, count: n * n)
        /// For each column or row of samples: the pixels on both sides of it, and how much of the second.
        func places(_ from: Double, _ size: Int) -> [(Int, Int, Float)] {
            (0..<(n * s)).map { i in
                let p = (from + (Double(i) + 0.5) * cell / Double(s) - 0.5).clamped(0, Double(size - 1)), k = Int(p)
                return (k, min(size - 1, k + 1), Float(p - Double(k)))
            }
        }
        let xs = places(left, width), ys = places(top, height), part = 1 / Float(s * s)
        gray.withUnsafeBufferPointer { g in out.withUnsafeMutableBufferPointer { o in
            for (j, v) in ys.enumerated() {
                let p = v.0 * width, q = v.1 * width, row = j / s * n
                for (i, u) in xs.enumerated() {
                    let a = Float(g[p + u.0]) * (1 - u.2) + Float(g[p + u.1]) * u.2, b = Float(g[q + u.0]) * (1 - u.2) + Float(g[q + u.1]) * u.2
                    o[row + i / s] += (a * (1 - v.2) + b * v.2) * part
                }
            }
        } }
        func inside(_ from: Double, _ size: Int) -> Range<Int> {
            /// The first cell with its middle beyond a place.
            func first(_ at: Double) -> Int { max(0, min(n, Int((at / cell - 0.5).rounded(.up)))) }
            let a = first(-from)
            return a..<max(a, first(Double(size) - from))
        }
        return Piece(n: n, values: out, x: inside(left, width), y: inside(top, height))
    }

    /// How alike a piece and a part of a larger one are, -1…1, by what lies inside both pictures. Lighter or darker doesn't matter.
    private static func likeness(_ a: Piece, _ b: Piece, _ dx: Int, _ dy: Int) -> Float {
        let x0 = max(a.x.lowerBound, b.x.lowerBound - dx), x1 = min(a.x.upperBound, b.x.upperBound - dx), y0 = max(a.y.lowerBound, b.y.lowerBound - dy), y1 = min(a.y.upperBound, b.y.upperBound - dy)
        guard x1 - x0 > 6, y1 - y0 > 6, (x1 - x0) * (y1 - y0) * 3 > a.n * a.n else { return -1 }
        let w = vDSP_Length(x1 - x0), all = Float((x1 - x0) * (y1 - y0))
        var sumA: Float = 0, sumB: Float = 0, aa: Float = 0, bb: Float = 0, ab: Float = 0
        a.values.withUnsafeBufferPointer { p in b.values.withUnsafeBufferPointer { q in
            for y in y0..<y1 {
                let s = p.baseAddress! + y * a.n + x0, t = q.baseAddress! + (y + dy) * b.n + x0 + dx
                var v: Float = 0
                vDSP_sve(s, 1, &v, w); sumA += v
                vDSP_sve(t, 1, &v, w); sumB += v
                vDSP_svesq(s, 1, &v, w); aa += v
                vDSP_svesq(t, 1, &v, w); bb += v
                vDSP_dotpr(s, 1, t, 1, &v, w); ab += v
            }
        } }
        let va = aa / all - (sumA / all) * (sumA / all), vb = bb / all - (sumB / all) * (sumB / all)
        // (Where nothing is to be seen, noise is all there is to compare.)
        guard va > 6, vb > 3 else { return -1 }
        return (ab / all - sumA / all * sumB / all) / (va * vb).squareRoot()
    }
}
