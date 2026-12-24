import EditAgent
import EditCore
import EditRender

// Several pictures in one frame: a small one over another, or each in a part of its own.

extension AppModel {
    /// Small, in the corner at the bottom right, over what plays below.
    func pictureInPicture() {
        guard clips.contains(where: { $0.lane > 0 }) else { say("The main lane is what a small picture lies over. Move the clip up on the timeline first."); return }
        arrange("Picture in Picture") { r, frame in r.clip.lane > 0 ? r.inCorner(frame) : nil }
    }

    /// Clips that play at the same time share the frame: side by side, above each other when it is upright, four in the corners. One that is
    /// selected alone shares it with the clip below. While only some of them play these fill the frame as before, so they are cut there.
    func splitScreen() {
        let t = StageScene.shown(self), c = comp, id = compID, near = tolerance
        func counts(_ k: Clip) -> Bool { [.video, .image, .comp].contains(k.kind) && k.enabled && k.contains(t) }
        var list = clips.filter(counts)
        if list.count == 1, let below = c.clips.filter({ counts($0) && $0.lane < list[0].lane }).max(by: { $0.lane < $1.lane }) { list.append(below) }
        guard (2...4).contains(list.count), let from = list.map(\.start).max(), let to = list.map(\.end).min() else {
            say(list.count > 4 ? "Up to four clips can share the frame." : "Lay two clips above each other on the timeline: those that play at the same time can share the frame.")
            return
        }
        guard unlocked(list).count == list.count else { return }
        let lanes = Set(list.map(\.lane))
        let parts = edit("Split Screen") { p -> [ID] in
            func there(_ a: Double, _ b: Double) -> [Clip] { p.comp(id)?.clips.filter { lanes.contains($0.lane) && $0.start < a - near && $0.end > b + near } ?? [] }
            for cut in [from, to] { _ = Timeline.blade(Set(there(cut, cut).map(\.id)), at: cut, comp: id, in: &p) }
            let parts = there(to, from).sorted { $0.lane < $1.lane }
            for (i, k) in parts.enumerated() {
                guard let size = Stage.size(k, Evaluator(project: p, comp: c), at: 0) else { continue }
                let cell = AppModel.cell(i, of: parts.count, in: c.size)
                p.edit(id) { c in if let j = c.index(k.id) { c.clips[j].fill(cell.middle, cell.size, from: size) } }
            }
            return parts.map(\.id)
        }
        if let parts { select(Set(parts)) }
    }

    /// The part of the frame that the `i`th of `n` pictures gets.
    private static func cell(_ i: Int, of n: Int, in f: Vec2) -> (middle: Vec2, size: Vec2) {
        let across = n == 4 ? 2 : (f.x >= f.y ? n : 1), size = Vec2(f.x / Double(across), f.y / Double(n / across))
        return (Vec2((Double(i % across) + 0.5) * size.x - f.x / 2, (Double(i / across) + 0.5) * size.y - f.y / 2), size)
    }
}

extension Clip {
    /// Fills a part of the frame and is cut off at its edges. `own`: how large its picture is at 100 %.
    fileprivate mutating func fill(_ middle: Vec2, _ room: Vec2, from own: Vec2) {
        for s in ClipProps.transform + ClipProps.crop where s.id != "opacity" { props[s.id] = nil }
        parent = nil
        blurBars(false, "")
        let k = max(room.x / own.x, room.y / own.y), x = 50 - room.x / (own.x * k) * 50, y = 50 - room.y / (own.y * k) * 50
        props["scale"] = Prop(.point(Vec2(k, k) * 100))
        props["position"] = Prop(.point(middle))
        for (id, v) in [("cropLeft", x), ("cropRight", x), ("cropTop", y), ("cropBottom", y)] where v > 0.01 { props[id] = Prop(.number(v)) }
    }
}
