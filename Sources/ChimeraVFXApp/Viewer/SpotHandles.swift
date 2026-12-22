import AppKit
import VFXCore
import VFXRender

/// The points of the selected effect: where a flare shines, a zoom comes from, a swirl turns. Each has a target on the picture with its
/// name. An effect with a single point shows its angle as a line from there.
@MainActor
final class SpotHandles: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }

    private struct Target { let rig: Rig; let ref: PropRef; let spec: ParamSpec; let value: Vec2; let at: ViewPoint }
    private struct Hand { let rig: Rig; let ref: PropRef; let spec: ParamSpec; let value: Double; let from: ViewPoint; let at: ViewPoint; let middle: Vec2 }

    private func targets(_ s: StageScene) -> (points: [Target], angle: Hand?) {
        guard let r = s.lead, let id = model.effect, let e = r.clip.effect(id), e.enabled, let def = EffectRegistry.shared[e.type], !s.isLocked(r.clip) else { return ([], nil) }
        let t = s.local(r.clip)
        func ref(_ p: ParamSpec) -> PropRef { PropRef(r.id, p.id, .effect(id)) }
        // Only settings that count now: others are hidden in the inspector too.
        let live = def.params.filter { p in p.condition.map { c in c.values.contains(model.value(PropRef(r.id, c.param, .effect(id)), at: t).text) } ?? true }
        let points = live.filter { $0.kind == .point }.compactMap { p -> Target? in
            let v = model.value(ref(p), at: t).point
            guard let f = r.picture.seen(p.unit == .percent ? r.point(percent: v) : v * s.comp.unit) else { return nil }
            return Target(rig: r, ref: ref(p), spec: p, value: v, at: s.map.view(f))
        }
        guard points.count == 1, points[0].spec.unit == .percent, let a = live.first(where: { $0.kind == .angle && ["angle", "direction", "rotation"].contains($0.id) }) else { return (points, nil) }
        let v = model.value(ref(a), at: t).number, middle = r.point(percent: points[0].value), way = Vec2(cos(v * .pi / 180), sin(v * .pi / 180))
        guard let f = r.picture.seen(middle + way * (min(r.size.x, r.size.y) * 0.1)) else { return (points, nil) }
        let u = (s.map.view(f) - points[0].at).unit
        return (points, Hand(rig: r, ref: ref(a), spec: a, value: v, from: points[0].at, at: points[0].at + u * 54, middle: middle))
    }

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        guard !view.isMoving else { return }
        let (points, angle) = targets(s)
        if let a = angle {
            ink.line(a.from + (a.at - a.from).unit * 8, a.at, StageInk.amber)
            ink.dot(a.at, 8, view.grip?.id == "angle" ? StageInk.white : StageInk.amber, edge: StageInk.amberDeep, border: 1)
        }
        for t in points {
            let c = view.grip?.id == t.ref.id ? StageInk.white : StageInk.amber, p = t.at
            // An offset is counted from the middle: a line shows from where.
            if t.spec.unit != .percent, let o = t.rig.picture.seen(.zero) { ink.line(s.map.view(o), p, StageInk.color(Theme.warn, 0.6), width: 0.5, dash: (3, 3)) }
            ink.dot(p, 13, StageInk.color(Theme.warn, 0.12), edge: c, border: 1.5)
            for d in [ViewPoint(1, 0), ViewPoint(-1, 0), ViewPoint(0, 1), ViewPoint(0, -1)] { ink.line(p + d * 4, p + d * 10, c) }
            ink.word(t.spec.name, .name, at: p + ViewPoint(14, 0), hang: (0, 0.5))
        }
    }

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        let (points, angle) = targets(s)
        for t in points.reversed() where (t.at - p).length < 12 {
            return StageGrip(id: t.ref.id, cursor: .arrow, drag: { [weak self] in self?.move(t, $0, s) }, click: { _ in }, menu: { [weak self] in
                let m = NSMenu()
                m.addItem(ActionItem("Center") { self?.model.set(t.ref, .point(t.spec.unit == .percent ? Vec2(50, 50) : .zero)) })
                m.addItem(ActionItem("Reset") { self?.model.reset([t.ref], "Reset \(t.spec.name)") })
                return m
            })
        }
        if let a = angle, (a.at - p).length < 9 { return StageGrip(id: "angle", cursor: StageCursor.turning((a.at - a.from).angle), drag: { [weak self] in self?.turn(a, $0, s) }) }
        return nil
    }

    private func move(_ t: Target, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let snap = StageSnap(s, moving: []), g = view.gesture("spot"), from = s.map.stage(t.at), plane = t.rig.picture, id = model.compID, at = s.local(t.rig.clip)
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var f = from + (to - press.at)
            if self.view.snaps(flags) { f = f + snap.pull(point: f) } else { snap.clear() }
            guard let q = plane.under(f) else { return }
            let raw = t.spec.unit == .percent ? t.rig.percent(q) : q * (1 / s.comp.unit), v = Vec2((raw.x * 10).rounded() / 10, (raw.y * 10).rounded() / 10)
            self.model.drag("Change \(t.spec.name)", g) { p in _ = p.edit(id) { $0.put(t.ref, .point(v), at: at) } }
            self.view.guides = snap.guides
            self.view.note = "\(BoxHandles.round(v.x)), \(BoxHandles.round(v.y))\(t.spec.unit == .percent ? " %" : "")"
        })
    }

    private func turn(_ a: Hand, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let plane = a.rig.picture, g = view.gesture("angle"), id = model.compID, at = s.local(a.rig.clip)
        return StageDrag(move: { [weak self] to, flags in
            guard let self, let q = plane.under(to) else { return }
            let d = q - a.middle, raw = atan2(d.y, d.x) * 180 / .pi
            // The turn closest to where it was, so 350° goes on to 370°.
            var v = a.value + (raw - a.value).remainder(dividingBy: 360)
            v = flags.contains(.shift) ? (v / 15).rounded() * 15 : v.rounded()
            self.model.drag("Change \(a.spec.name)", g) { p in _ = p.edit(id) { $0.put(a.ref, .number(v), at: at) } }
            self.view.note = "\(BoxHandles.round(v))°"
            self.view.dragCursor = StageCursor.turning(atan2(d.y, d.x))
        })
    }
}
