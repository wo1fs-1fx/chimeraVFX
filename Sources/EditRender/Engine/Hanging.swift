import EditCore
import simd

// Hanging a clip on another one, its parent, without moving it.

public extension Evaluator {
    /// What a clip's position counts in when it follows another one: the frame itself without one.
    func space(of up: Clip?, _ t: Double) -> simd_double4x4 { up.map { Geometry.world($0, self, time: t) } ?? matrix_identity_double4x4 }
}

public extension Clip {
    /// A time of the composition, or the nearest one at which the clip is there.
    func near(_ t: Double) -> Double { t.clamped(start, max(start, end - 1e-3)) }

    /// Gives it another parent without moving it: its own numbers are worked out anew, for all their keyframes. Places are right at all times;
    /// angles and sizes too, unless a parent is stretched or tilted: then they are where the picture shows it now.
    ///   - world: where the new parent lies at a time.
    mutating func hang(on id: ID?, _ e: Evaluator, at now: Double, world: (Double) -> simd_double4x4) {
        let time = near(now), new = world(time), old = e.space(of: e.comp.clip(parent), time)
        parent = id
        // (Nothing can be worked out from a parent that is as small as nothing.)
        guard abs(new.determinant) > 1e-9, case let m = new.inverse * old, (0..<4).contains(where: { simd_length(m[$0] - matrix_identity_double4x4[$0]) > 1e-9 }) else { return }
        let was = self, t = time - start
        func under(_ id: String, _ t: Double) -> Value { let p = was.prop(id); return p.keyed(at: t, path: was.spec(id).map(p.followsPath) ?? false) }
        func number(_ id: String, _ t: Double) -> Double { under(id, t).number }
        func turned(_ t: Double) -> Turned { Turned(m, z: number("rotation", t), tilt: Vec2(number("rotationX", t), number("rotationY", t)), skew: number("skew", t)) }
        func change(_ id: String, _ f: (Value, Double) -> Value, speed: ([Ease]) -> [Ease] = { $0 }) {
            guard spec(id) != nil else { return }
            var p = was.prop(id)
            p.value = f(p.keys.isEmpty ? p.value : p.keyed(at: t, path: false), t)
            for i in p.keys.indices {
                p.keys[i].v = f(p.keys[i].v, p.keys[i].t)
                p.keys[i].intoEase = speed(p.keys[i].intoEase); p.keys[i].outEase = speed(p.keys[i].outEase)
                p.keys[i].pathIn = p.keys[i].pathIn.map(along); p.keys[i].pathOut = p.keys[i].pathOut.map(along)
            }
            // (A property that is as it comes isn't kept.)
            if p != was.prop(id) { props[id] = !p.isAnimated && !p.split && p.value == spec(id)?.def ? nil : p }
        }
        func along(_ v: Vec2) -> Vec2 { Vec2(m[0].x * v.x + m[1].x * v.y, m[0].y * v.x + m[1].y * v.y).tidied }
        func faster(_ e: Ease, _ k: Double) -> Ease { Ease(speed: (e.speed * k).tidy, influence: e.influence) }
        let area = m[0].x * m[1].y - m[1].x * m[0].y, size = abs(area).squareRoot(), mirror: Double = area < 0 ? -1 : 1, grown = turned(t).size
        func there(_ p: Vec2, _ z: Double) -> SIMD4<Double> { m * SIMD4(p.x, p.y, z, 1) }
        change("position", { v, t in let q = there(v.point, number("depth", t)); return .point(Vec2(q.x, q.y).tidied) }, speed: { list in
            guard list.count == 2 else { return list.map { faster($0, size) } }
            let v = along(Vec2(list[0].speed, list[1].speed))
            return [Ease(speed: v.x, influence: list[0].influence), Ease(speed: v.y, influence: list[1].influence)]
        })
        change("depth", { v, t in .number(there(under("position", t).point, v.number).z.tidied) })
        change("rotation", { _, t in .number(turned(t).z.tidied) }, speed: { $0.map { faster($0, mirror) } })
        change("rotationX", { _, t in .number(turned(t).tilt.x.tidied) })
        change("rotationY", { _, t in .number(turned(t).tilt.y.tidied) })
        change("skew", { _, t in .number(turned(t).skew.tidied) })
        change("scale", { v, _ in .point(Vec2(v.point.x * grown.x, v.point.y * grown.y).tidied) }, speed: { list in
            list.enumerated().map { faster($1, $0 == 0 ? grown.x : grown.y) }
        })
    }
}

public extension Comp {
    /// Some clips are about to be deleted: what followed one of them follows what that followed, or nothing, and stays where it is.
    ///   - now: the moment at which it does. Without one it is the middle of its time.
    mutating func letGo(of gone: Set<ID>, _ e: Evaluator, at now: Double? = nil) {
        for i in clips.indices where !gone.contains(clips[i].id) && clips[i].parent.map(gone.contains) ?? false {
            var up = clip(clips[i].parent)
            while let u = up, gone.contains(u.id) { up = clip(u.parent) }
            let to = up
            clips[i].hang(on: to?.id, e, at: now ?? clips[i].start + clips[i].duration / 2) { e.space(of: to, $0) }
        }
    }
}

/// The angles of a flat picture after its space was turned, stretched or tilted, and how much larger it is then.
private struct Turned {
    var z: Double, tilt: Vec2, skew: Double, size: Vec2

    init(_ m: simd_double4x4, z: Double, tilt: Vec2, skew: Double) {
        let r = m * Geometry.rotate(x: tilt.x, y: tilt.y, z: z), slant = tan(skew * .pi / 180)
        func three(_ v: SIMD4<Double>) -> SIMD3<Double> { SIMD3(v.x, v.y, v.z) }
        let across = three(r[0]), down = three(r[1]) - across * slant, wide = simd_length(across)
        guard wide > 1e-9, case let a = across / wide, case let lean = simd_dot(down, a), case let rest = down - a * lean, simd_length(rest) > 1e-9 else {
            self.z = z; self.tilt = tilt; self.skew = skew; size = Vec2(1, 1)
            return
        }
        // Inside a mirrored parent it is mirrored itself, not seen from behind.
        let high = simd_length(rest) * (simd_dot(simd_cross(a, rest), three(r[2])) < 0 ? -1 : 1), b = rest / high, c = simd_cross(a, b)
        /// An angle as near as possible to what it was: turning three times stays that.
        func near(_ radians: Double, _ was: Double) -> Double { was + (radians * 180 / .pi - was).remainder(dividingBy: 360) }
        self.z = near(atan2(a.y, a.x), z)
        self.tilt = Vec2(near(atan2(b.z, c.z), tilt.x), near(asin((-a.z).clamped(-1, 1)), tilt.y))
        self.skew = atan(-lean / high) * 180 / .pi
        size = Vec2(wide, high)
    }
}

private extension Double {
    /// Without digits nobody asked for.
    var tidied: Double { (self * 1000).rounded() / 1000 }
}

private extension Vec2 {
    var tidied: Vec2 { Vec2(x.tidied, y.tidied) }
}
