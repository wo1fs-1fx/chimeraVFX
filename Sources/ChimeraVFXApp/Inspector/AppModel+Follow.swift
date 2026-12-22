import simd
import VFXCore
import VFXRender

/// Following another clip, its parent.
extension AppModel {
    private var followers: [Clip] { clips.filter { $0.kind != .audio && $0.spec("position") != nil } }
    var canFollow: Bool { followers.contains { !isLocked($0) } }

    /// The selected clips follow another one from now on, or none. They stay where they are on the picture.
    func follow(_ id: ID?) {
        let list = unlocked(followers.filter { $0.parent != id }), up = comp.clip(id), e = evaluator, t = StageScene.shown(self)
        guard !list.isEmpty else { return }
        editComp(up.map { "Follow \($0.title)" } ?? "Follow Nothing") { c in
            for k in list { if let i = c.index(k.id) { c.clips[i].hang(on: id, e, at: t) { e.space(of: up, $0) } } }
        }
    }

    /// A null in the middle of the selected clips, as long as they are, that all of them follow: the handle of a group, or its camera.
    func followNull() {
        let list = unlocked(followers), e = evaluator, now = StageScene.shown(self), comp = compID
        guard let start = list.map(\.start).min(), let end = list.map(\.end).max(), let top = list.map(\.lane).max() else { return }
        let boxes = list.compactMap { k in let t = k.near(now); return Rig(k, e, time: t)?.visible(e, t) }, ups = Set(list.map(\.parent))
        let up = ups.count == 1 ? self.comp.clip(list[0].parent) : nil, m = StageBox(boxes)?.middle ?? .zero, p = e.space(of: up, now).inverse * SIMD4(m.x, m.y, 0, 1)
        var null = element("null")
        null.start = start; null.duration = end - start; null.lane = max(1, top + 1); null.parent = up?.id
        null.store(PropRef(null.id, "position"), Prop(.point(p.x.isFinite && p.y.isFinite ? Vec2(p.x.rounded(), p.y.rounded()) : .zero)))
        let id = edit("Follow a New Null") { q -> ID? in
            null.id = q.newID("c")
            return q.edit(comp) { c in
                null.name = c.freeName(null.name)
                let n = Timeline.place(null, .free, in: &c)
                for k in list { if let i = c.index(k.id) { c.clips[i].hang(on: n.id, e, at: now) { e.space(of: up, $0) * Geometry.local(n, e, at: 0) } } }
                return n.id
            }
        }
        if let id = id ?? nil { select([id]) }
    }

    // MARK: Turning along a path

    static let alongPath = "value + pathAngle()"
    private func turns(_ k: Clip) -> Bool { k.props["rotation"]?.expression?.contains("pathAngle(") ?? false }
    /// The selected clips that go somewhere.
    private var movers: [Clip] { clips.filter { $0.props["position"]?.isAnimated ?? false } }
    var canTurnAlongPath: Bool { !movers.isEmpty }
    var turnsAlongPath: Bool { !movers.isEmpty && movers.allSatisfy(turns) }

    /// The selected clips turn the way they go, like a car on its road, or stop doing that. Their own rotation comes on top.
    func turnAlongPath() {
        let off = turnsAlongPath, list = unlocked(movers.filter { off || !turns($0) })
        if !off, let k = list.first(where: { $0.props["rotation"]?.expression != nil }) { say("“\(k.title)” has an expression at Rotation already. Add “+ pathAngle()” to it."); return }
        guard !list.isEmpty else { return }
        editComp(off ? "Don’t Turn Along the Path" : "Turn Along the Path") { c in
            for k in list { if let i = c.index(k.id) { var p = k.prop("rotation"); p.expression = off ? nil : AppModel.alongPath; c.clips[i].store(PropRef(k.id, "rotation"), p) } }
        }
    }
}

private extension Evaluator {
    /// What a clip's position counts in when it follows another one: the frame itself without one.
    func space(of up: Clip?, _ t: Double) -> simd_double4x4 { up.map { Geometry.world($0, self, time: t) } ?? matrix_identity_double4x4 }
}

private extension Clip {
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
            if p != was.prop(id) { store(PropRef(self.id, id), p) }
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
