import AppKit
import VFXCore
import VFXRender

/// Cropping: the whole picture shows, darkened where it is cut away, with a frame whose sides and corners are dragged. Dragging inside
/// moves the frame over the picture.
@MainActor
final class CropHandles: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }
    private static let sides = ["cropLeft", "cropTop", "cropRight", "cropBottom"]

    private func target(_ s: StageScene) -> Rig? { s.lead.flatMap { takes($0.id, s) ? $0 : nil } }

    /// Whether a clip can be cropped.
    func takes(_ id: ID, _ s: StageScene) -> Bool { s.comp.clip(id).map { !s.isLocked($0) && $0.spec("cropLeft") != nil } ?? false }
    func isUseful(_ s: StageScene) -> Bool { target(s) != nil }

    /// While cropping, the viewer draws the clip whole.
    private(set) var bare: ID?
    func follow() {
        let want = model.viewer.tool == .crop && !model.player.playing ? target(view.scene)?.id : nil
        // (Again, when the library has tried something else out meanwhile.)
        guard want != bare || want != nil && !model.player.trying else { return }
        bare = want
        model.player.tryOut(want.map { id in { c in if let i = c.index(id) { for p in ClipProps.crop { c.clips[i].props[p.id] = nil } } } })
    }

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        guard let r = target(s) else { return }
        let plane = r.picture, a = r.size * -0.5, b = r.size * 0.5, l = r.low, h = r.high
        func quad(_ p: Vec2, _ q: Vec2) -> [ViewPoint] { StageBox(p, q).corners.compactMap { plane.seen($0).map(s.map.view) } }
        let shade = StageInk.color(Theme.void, 0.62)
        for (p, q) in [(a, Vec2(b.x, l.y)), (Vec2(a.x, h.y), b), (Vec2(a.x, l.y), Vec2(l.x, h.y)), (Vec2(h.x, l.y), Vec2(b.x, h.y))] where q.x - p.x > 0.01 && q.y - p.y > 0.01 { ink.area(quad(p, q), shade) }
        ink.path(quad(a, b), closed: true, StageInk.color(.white, 0.3), width: 0.5, dash: (4, 3))
        let c = quad(l, h)
        guard c.count == 4 else { return }
        if view.isDragging {
            for k in [1.0 / 3, 2.0 / 3] {
                ink.line(c[0] + (c[1] - c[0]) * k, c[3] + (c[2] - c[3]) * k, StageInk.color(.white, 0.45), width: 0.5, rim: 0.25)
                ink.line(c[0] + (c[3] - c[0]) * k, c[1] + (c[2] - c[1]) * k, StageInk.color(.white, 0.45), width: 0.5, rim: 0.25)
            }
        }
        ink.path(c, closed: true, StageInk.white, ends: .square)
        for i in 0..<4 {
            let p = c[i], next = c[(i + 1) % 4], last = c[(i + 3) % 4], lit = view.grip?.id == "crop corner \(i)" ? StageInk.bright : StageInk.white
            for q in [next, last] where (q - p).length > 24 { ink.line(p, p + (q - p).unit * 14, lit, width: 3, ends: .square) }
            if (next - p).length > 70 { let m = (p + next) * 0.5, u = (next - p).unit * 9; ink.line(m - u, m + u, view.grip?.id == "crop side \(i)" ? StageInk.bright : StageInk.white, width: 3, ends: .round) }
        }
    }

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        guard let r = target(s), let c = r.corners?.map(s.map.view) else { return nil }
        let middle = c.reduce(ViewPoint.zero, +) * 0.25
        for i in 0..<4 where (p - c[i]).length < 11 { return StageGrip(id: "crop corner \(i)", cursor: StageCursor.resize((c[i] - middle).angle), drag: { [weak self] in self?.cut(r, BoxHandles.corners[i], $0, s) }) }
        for i in 0..<4 where p.distance(c[i], c[(i + 1) % 4]) < 7 { return StageGrip(id: "crop side \(i)", cursor: StageCursor.resize((c[(i + 1) % 4] - c[i]).across.angle), drag: { [weak self] in self?.cut(r, BoxHandles.sides[i], $0, s) }) }
        guard BoxHandles.inside(p, c) else { return nil }
        return StageGrip(id: "crop", cursor: .openHand, drag: { [weak self] in self?.slide(r, $0) }, click: { [weak self] in if $0.count == 2 { self?.model.viewer.tool = .select } })
    }

    private func write(_ r: Rig, _ low: Vec2, _ high: Vec2, _ g: String) {
        func share(_ v: Double) -> Double { (v * 1000).rounded() / 10 }
        let v = [low.x / r.size.x + 0.5, low.y / r.size.y + 0.5, 0.5 - high.x / r.size.x, 0.5 - high.y / r.size.y].map(share), id = model.compID, t = view.scene.local(r.clip), was = model.comp.clip(r.id)
        model.drag("Crop", g) { p in _ = p.edit(id) { c in for (n, x) in zip(CropHandles.sides, v) where was?.prop(n).isAnimated ?? false || x != 0 || was?.props[n] != nil { c.put(PropRef(r.id, n), .number(x), at: t) } } }
        view.note = "\(BoxHandles.round((high.x - low.x).rounded())) × \(BoxHandles.round((high.y - low.y).rounded()))"
    }

    /// Shift keeps the proportions, Option cuts both sides.
    private func cut(_ r: Rig, _ sign: Vec2, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let mid = (r.low + r.high) * 0.5, half = (r.high - r.low) * 0.5, hold = Vec2(mid.x + half.x * sign.x, mid.y + half.y * sign.y), plane = r.picture, g = view.gesture("crop"), snap = StageSnap(s, moving: [r.id])
        guard let start = plane.seen(hold) else { return nil }
        let off = start - press.at, edge = r.size * 0.5, least = Vec2(r.size.x * 0.01, r.size.y * 0.01), upright = !r.isTilted && abs(r.rotation) < 0.01 && r.clip.parent == nil
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var f = to + off
            if self.view.snaps(flags), upright { f = f + snap.pull(point: f, axes: Set((sign.x != 0 ? [0] : []) + (sign.y != 0 ? [1] : []))) } else { snap.clear() }
            guard let q = plane.under(f) else { return }
            var l = r.low, h = r.high
            let both = flags.contains(.option)
            if sign.x < 0 { l.x = q.x.clamped(-edge.x, h.x - least.x); if both { h.x = min(edge.x, 2 * mid.x - l.x) } }
            if sign.x > 0 { h.x = q.x.clamped(l.x + least.x, edge.x); if both { l.x = max(-edge.x, 2 * mid.x - h.x) } }
            if sign.y < 0 { l.y = q.y.clamped(-edge.y, h.y - least.y); if both { h.y = min(edge.y, 2 * mid.y - l.y) } }
            if sign.y > 0 { h.y = q.y.clamped(l.y + least.y, edge.y); if both { l.y = max(-edge.y, 2 * mid.y - h.y) } }
            if flags.contains(.shift), sign.x != 0, sign.y != 0, half.x > 0, half.y > 0 {
                // The larger of the two that still fits into the picture.
                let still = Vec2(mid.x - half.x * sign.x, mid.y - half.y * sign.y), room = Vec2(sign.x > 0 ? edge.x - still.x : still.x + edge.x, sign.y > 0 ? edge.y - still.y : still.y + edge.y)
                let k = min(max((h.x - l.x) / (2 * half.x), (h.y - l.y) / (2 * half.y)), room.x / (2 * half.x), room.y / (2 * half.y)), w = half.x * 2 * k, v = half.y * 2 * k
                l = Vec2(sign.x > 0 ? still.x : still.x - w, sign.y > 0 ? still.y : still.y - v)
                h = l + Vec2(w, v)
            }
            self.write(r, l, h, g)
            self.view.guides = flags.contains(.shift) ? [] : snap.guides
        })
    }

    private func slide(_ r: Rig, _ press: StagePress) -> StageDrag? {
        let plane = r.picture, g = view.gesture("crop"), edge = r.size * 0.5
        guard let from = plane.under(press.at) else { return nil }
        return StageDrag(move: { [weak self] to, _ in
            guard let q = plane.under(to) else { return }
            let d = Vec2((q.x - from.x).clamped(-edge.x - r.low.x, edge.x - r.high.x), (q.y - from.y).clamped(-edge.y - r.low.y, edge.y - r.high.y))
            self?.write(r, r.low + d, r.high + d, g)
        }, cursor: .closedHand)
    }

    func key(_ e: NSEvent) -> Bool {
        guard [36, 76].contains(e.keyCode) else { return false }
        model.viewer.tool = .select
        return true
    }
}
