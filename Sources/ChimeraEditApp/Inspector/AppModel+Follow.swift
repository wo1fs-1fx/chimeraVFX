import EditCore
import EditRender
import simd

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
