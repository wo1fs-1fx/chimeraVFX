import AppKit
import EditCore
import EditRender

/// The mask being worked on: its outline with handles, and a second line that shows how far its soft edge reaches. Rectangles and
/// ellipses have corners and sides, drawn masks have points with curve handles. The outline of a drawn shape is edited the same way.
@MainActor
final class MaskHandles: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }

    /// The drawn shape whose points show instead of its frame.
    var shaping: ID? {
        get { model.viewer.shaping }
        set { if newValue != shaping { model.viewer.shaping = newValue; picked = [] } }
    }
    /// The selected points of the outline.
    private var picked: Set<Int> = []
    private var pickedOn: PropRef?

    private struct Target {
        let rig: Rig
        /// nil for a shape's own outline.
        let mask: Mask?
        let outline: Outline, form: StageForm?
        let feather: Double, expansion: Double
        var owner: PropRef.Owner { mask.map { .mask($0.id) } ?? .clip }
        func ref(_ id: String) -> PropRef { PropRef(rig.id, id, owner) }
        var tint: StageInk.Color { mask == nil ? StageInk.accent : StageInk.rose }
        var deep: StageInk.Color { mask == nil ? StageInk.deep : StageInk.roseDeep }

        /// Its outline in points of the picture.
        var line: [Vec2] { form?.line() ?? outline.line().map { rig.point(percent: $0) } }
        func grown(_ d: Double) -> [Vec2] { form?.line(grown: d) ?? line.grown(d) }
    }

    /// What is being edited, if anything is.
    private func target(_ s: StageScene) -> Target? {
        guard let r = s.lead, !s.isLocked(r.clip) else { return nil }
        if let id = model.mask, let m = r.clip.mask(id) { return target(r, m, s) }
        guard shaping == r.id, r.clip.kind == .shape, r.clip.prop("shape").value.text == "path" else { return nil }
        return Target(rig: r, mask: nil, outline: model.value(PropRef(r.id, "path"), at: s.local(r.clip)).outline, form: nil, feather: 0, expansion: 0)
    }

    private func target(_ r: Rig, _ m: Mask, _ s: StageScene) -> Target {
        func v(_ id: String) -> Value { model.value(PropRef(r.id, id, .mask(m.id)), at: s.local(r.clip)) }
        let size = v("size").point
        let form = StageForm(center: r.point(percent: v("center").point), half: Vec2(size.x / 200 * r.size.x, size.y / 200 * r.size.y), angle: v("rotation").number, round: v("round").number, ellipse: m.shape == .ellipse)
        return Target(rig: r, mask: m, outline: m.shape == .path ? v("path").outline : Outline([]), form: m.shape == .path ? nil : form, feather: v("feather").number, expansion: v("expansion").number)
    }

    /// True while a mask or an outline is being edited: the clip's own handles step back.
    func isActive(_ s: StageScene) -> Bool { target(s) != nil }

    /// Gives up the points, then the mask. True when there was something to give up.
    func leave() -> Bool {
        if !picked.isEmpty { picked = []; view.changed(); return true }
        if shaping != nil { shaping = nil; view.changed(); return true }
        if model.mask != nil { model.mask = nil; return true }
        return false
    }

    // MARK: Drawing

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        func seen(_ r: Rig, _ p: [Vec2]) -> [ViewPoint] { let plane = r.picture; return p.compactMap { plane.seen($0).map(s.map.view) } }
        // The other masks of the clip, faintly: a click on one takes it up.
        if s.rigs.count == 1, let r = s.lead, !s.isLocked(r.clip) {
            for m in r.clip.masks where m.id != model.mask && m.enabled {
                let lit = view.grip?.id == "other \(m.id)"
                ink.path(seen(r, target(r, m, s).line), closed: true, lit ? StageInk.rose : StageInk.color(Theme.rose, 0.5), width: 1, rim: 0.3, dash: lit ? nil : (4, 3))
            }
        }
        guard let t = target(s) else { return }
        if pickedOn != t.ref("path") { picked = []; pickedOn = t.ref("path") }
        picked = picked.filter { t.outline.points.indices.contains($0) }
        // The clip it belongs to, and the frame its corners lie on.
        if let c = t.rig.corners { ink.path(c.map(s.map.view), closed: true, StageInk.faint, width: 0.5, rim: 0.3, ends: .square) }
        if let f = t.form, f.ellipse, !view.isMoving { ink.path(seen(t.rig, f.corners), closed: true, StageInk.color(Theme.rose, 0.5), width: 0.5, rim: 0.25, ends: .square) }
        let line = seen(t.rig, t.line)
        ink.path(line, closed: t.form != nil || t.outline.closed, t.tint, ends: .round)
        let far = t.expansion + t.feather
        if t.mask != nil, abs(far) > 0.01 { ink.path(seen(t.rig, t.grown(far)), closed: true, t.tint, width: view.grip?.id == "soft" ? 1 : 0.5, rim: 0.35, dash: (5, 3)) }
        guard !view.isMoving else { return }
        if t.mask != nil, let k = knob(t, s) {
            ink.line(k.foot, k.at, t.tint, width: 0.5)
            ink.dot(k.at, 8, view.grip?.id == "feather" ? StageInk.white : t.tint, edge: t.deep, border: 1)
        }
        if let f = t.form { BoxHandles.knobs(&ink, seen(t.rig, f.corners), sides: true, lit: view.grip?.id, prefix: "mask ", edge: t.deep, bright: t.tint) } else { points(&ink, t, s) }
        if view.grip?.id == "outline", let p = view.pointer, let spot = spot(t, p, s) { ink.dot(spot.at, 7, StageInk.none, edge: StageInk.white, border: 1) }
    }

    private func points(_ ink: inout StageInk, _ t: Target, _ s: StageScene) {
        for h in handles(t, s) {
            ink.line(h.point, h.at, t.tint, width: 0.5)
            ink.dot(h.at, 6, view.grip?.id == h.id ? StageInk.white : t.tint, edge: t.deep, border: 1)
        }
        for (i, p) in t.outline.points.enumerated() {
            guard let v = view(t, p.p, s) else { continue }
            let on = picked.contains(i), lit = view.grip?.id == "point \(i)", size = on || lit ? 8.0 : 7
            if p.isCorner { ink.handle(v, size, size, fill: on ? t.tint : StageInk.white, edge: on ? StageInk.white : t.deep, border: 1) } else { ink.dot(v, size, on ? t.tint : StageInk.white, edge: on ? StageInk.white : t.deep, border: 1) }
        }
    }

    private func view(_ t: Target, _ percent: Vec2, _ s: StageScene) -> ViewPoint? { t.rig.picture.seen(t.rig.point(percent: percent)).map(s.map.view) }

    private struct Hand { let id: String; let index: Int; let out: Bool; let point: ViewPoint; let at: ViewPoint }
    /// The curve handles of the selected points and of their neighbours.
    private func handles(_ t: Target, _ s: StageScene) -> [Hand] {
        let o = t.outline, n = o.points.count
        return o.points.indices.flatMap { i -> [Hand] in
            let next = (i + 1) % n, last = (i + n - 1) % n, p = o.points[i]
            guard picked.contains(i) || picked.contains(next) || picked.contains(last), let v = view(t, p.p, s) else { return [] }
            return [(p.into, false, last), (p.out, true, next)].compactMap { h, out, other in
                guard h != .zero, picked.contains(i) || picked.contains(other), let at = view(t, p.p + h, s) else { return nil }
                return Hand(id: "hand \(i) \(out)", index: i, out: out, point: v, at: at)
            }
        }
    }

    /// The small knob on a stem that pulls the edge soft: where the stem leaves the outline, where the knob is, and how many
    /// points of the view one pixel of feather is.
    private func knob(_ t: Target, _ s: StageScene) -> (foot: ViewPoint, at: ViewPoint, way: ViewPoint, scale: Double)? {
        let line = t.line, wide = t.grown(1)
        guard line.count > 2, let top = line.indices.max(by: { line[$0].x - line[$0].y < line[$1].x - line[$1].y }) else { return nil }
        var p = line[top], q = p
        if let f = t.form {
            // Between the handles of the side and of the corner there is room.
            let x = f.half.x * 0.5, y = -f.half.y * (f.ellipse ? 0.866 : 1)
            p = f.out(Vec2(x, y))
            q = f.out(Vec2(x, y - 1))
        } else if let near = wide.min(by: { ($0 - p).length < ($1 - p).length }) { q = near }
        guard let a = t.rig.picture.seen(p).map(s.map.view), let b = t.rig.picture.seen(q).map(s.map.view), (b - a).length > 1e-9 else { return nil }
        let way = (b - a).unit, scale = (b - a).length
        return (a, a + way * (18 + max(0, t.expansion + t.feather) * scale), way, scale)
    }

    // MARK: What is under the pointer

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        if let t = target(s), let g = grip(t, at: p, flags, s) { return g }
        guard s.rigs.count == 1, let r = s.lead, !s.isLocked(r.clip) else { return nil }
        for m in r.clip.masks.reversed() where m.id != model.mask && m.enabled {
            let line = target(r, m, s).line.compactMap { r.picture.seen($0).map(s.map.view) }
            if near(p, line, closed: true) { return StageGrip(id: "other \(m.id)", cursor: .pointingHand, click: { [weak self] _ in self?.model.mask = m.id }) }
        }
        return nil
    }

    private func near(_ p: ViewPoint, _ line: [ViewPoint], closed: Bool, _ reach: Double = 4) -> Bool {
        line.indices.contains { i in (closed || i + 1 < line.count) && p.distance(line[i], line[(i + 1) % line.count]) < reach }
    }

    private func grip(_ t: Target, at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        let plane = t.rig.picture
        if t.form == nil {
            for h in handles(t, s) where (h.at - p).length < 7 { return StageGrip(id: h.id, cursor: .arrow, drag: { [weak self] in self?.bend(t, h.index, out: h.out, $0) }) }
            for i in t.outline.points.indices.reversed() {
                guard let v = view(t, t.outline.points[i].p, s), (v - p).length < 8 else { continue }
                let bends = flags.contains(.option)
                return StageGrip(id: "point \(i)", cursor: bends ? StageCursor.pen(.bend) : .arrow, drag: { [weak self] in bends ? self?.pull(t, i, $0) : self?.move(t, i, $0, s) }, click: { [weak self] q in
                    guard let self else { return }
                    if bends { self.convert(t, [i]) } else if q.flags.adds { self.picked.formSymmetricDifference([i]) } else { self.picked = [i] }
                    self.view.changed()
                }, menu: { [weak self] in self?.menu(t, i) ?? NSMenu() })
            }
        }
        if t.mask != nil, let k = knob(t, s), (k.at - p).length < 8 { return StageGrip(id: "feather", cursor: StageCursor.resize(k.way.angle), drag: { [weak self] in self?.soften(t, by: k, $0) }) }
        if let f = t.form {
            let c = f.corners.compactMap { plane.seen($0).map(s.map.view) }
            guard c.count == 4 else { return nil }
            let middle = c.reduce(ViewPoint.zero, +) * 0.25, short = min((c[1] - c[0]).length, (c[3] - c[0]).length), inside = BoxHandles.inside(p, c), reach = short < 34 && inside ? 3.0 : 8
            for i in 0..<4 where (p - c[i]).length < reach { return StageGrip(id: "mask corner \(i)", cursor: StageCursor.resize((c[i] - middle).angle), drag: { [weak self] in self?.scale(t, f, BoxHandles.corners[i], $0, s) }) }
            for i in 0..<4 {
                let a = c[i], b = c[(i + 1) % 4]
                guard (b - a).length > 44, short > 14, (p - (a + b) * 0.5).length < 12, p.distance(a, b) < reach else { continue }
                return StageGrip(id: "mask side \(i)", cursor: StageCursor.resize((b - a).across.angle), drag: { [weak self] in self?.scale(t, f, BoxHandles.sides[i], $0, s) })
            }
            if !inside, let i = (0..<4).min(by: { (p - c[$0]).length < (p - c[$1]).length }), (p - c[i]).length < 24 {
                let away = (c[i] - middle).angle
                return StageGrip(id: "mask turn \(i)", cursor: StageCursor.turning(away), drag: { [weak self] in self?.turn(t, f, $0, away) })
            }
        } else if flags.isDisjoint(with: [.shift, .command]), spot(t, p, s) != nil {
            return StageGrip(id: "outline", cursor: StageCursor.pen(.add), follows: true, drag: { [weak self] q in
                guard let self, let i = self.insert(t, q.point, s), let now = self.target(self.view.freshScene) else { return nil }
                return self.move(now, i, q, self.view.scene, adding: true)
            }, click: { [weak self] q in _ = self?.insert(t, q.point, s); self?.model.endGesture() })
        }
        if t.mask != nil, t.feather > 0.5 {
            let soft = t.grown(t.expansion + t.feather).compactMap { plane.seen($0).map(s.map.view) }
            if near(p, soft, closed: true) {
                let c = (plane.seen(.zero).map(s.map.view) ?? p)
                return StageGrip(id: "soft", cursor: StageCursor.resize((p - c).angle), drag: { [weak self] in self?.soften(t, $0) })
            }
        }
        // Inside: the whole mask moves.
        if t.mask != nil, t.form != nil || t.outline.points.count > 2, BoxHandles.inside(p, t.line.compactMap { plane.seen($0).map(s.map.view) }) {
            return StageGrip(id: "mask", cursor: .arrow, drag: { [weak self] in self?.slide(t, $0, s) }, click: { [weak self] _ in self?.picked = []; self?.view.changed() })
        }
        return nil
    }

    // MARK: Writing

    private func write(_ t: Target, _ list: [(String, Value)], _ name: String, _ g: String) {
        let id = model.compID, at = view.scene.local(t.rig.clip)
        model.drag(name, g) { p in _ = p.edit(id) { c in
            for (n, v) in list { c.put(t.ref(n), v, at: at) }
            if t.mask == nil { c.refit(t.rig) }
        } }
    }
    private func write(_ t: Target, _ o: Outline, _ name: String, _ g: String) { write(t, [("path", .outline(o))], name, g) }

    // MARK: Rectangles and ellipses

    private func scale(_ t: Target, _ f: StageForm, _ sign: Vec2, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let plane = t.rig.picture, hold = Vec2(f.half.x * sign.x, f.half.y * sign.y), g = view.gesture("mask"), snap = StageSnap(s, moving: [])
        guard let start = plane.seen(f.out(hold)) else { return nil }
        let off = start - press.at
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var at = to + off
            if self.view.snaps(flags), sign.x != 0, sign.y != 0 { at = at + snap.pull(point: at) } else { snap.clear() }
            guard let q = plane.under(at) else { return }
            let l = f.into(q), both = flags.contains(.option)
            func half(_ v: Double, _ old: Double, _ k: Double) -> Double { k == 0 ? old : max(0.5, both ? v * k : (v * k + old) / 2) }
            var h = Vec2(half(l.x, f.half.x, sign.x), half(l.y, f.half.y, sign.y))
            if flags.contains(.shift), sign.x != 0, sign.y != 0, f.half.x > 0, f.half.y > 0 { let k = max(h.x / f.half.x, h.y / f.half.y); h = f.half * k }
            // The opposite side stays, or the middle with Option.
            let c = both ? f.center : f.out(Vec2(sign.x * (h.x - f.half.x), sign.y * (h.y - f.half.y)))
            self.write(t, [("center", .point(t.rig.percent(c).tidied)), ("size", .point(Vec2(h.x * 200 / t.rig.size.x, h.y * 200 / t.rig.size.y).tidied))], "Resize Mask", g)
            self.view.guides = snap.guides
            self.view.note = "\(BoxHandles.round((h.x * 2).rounded())) × \(BoxHandles.round((h.y * 2).rounded()))"
        })
    }

    private func turn(_ t: Target, _ f: StageForm, _ press: StagePress, _ away: Double) -> StageDrag? {
        let plane = t.rig.picture, g = view.gesture("mask")
        func angle(_ p: Vec2) -> Double? { plane.under(p).map { let d = $0 - f.center; return atan2(d.y, d.x) * 180 / .pi } }
        guard var last = angle(press.at) else { return nil }
        var by = 0.0
        return StageDrag(move: { [weak self] to, flags in
            guard let self, let a = angle(to) else { return }
            by += (a - last).remainder(dividingBy: 360)
            last = a
            var r = f.angle + by
            if flags.contains(.shift) { r = (r / 15).rounded() * 15 } else { let level = (r / 90).rounded() * 90; r = self.view.snaps(flags) && abs(r - level) < 1.6 ? level : (r * 10).rounded() / 10 }
            self.write(t, [("rotation", .number(r))], "Turn Mask", g)
            self.view.note = "\(BoxHandles.round(r))°"
            self.view.dragCursor = StageCursor.turning(away + (r - f.angle) * .pi / 180)
        })
    }

    /// Moves the whole mask.
    private func slide(_ t: Target, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let plane = t.rig.picture, g = view.gesture("mask"), snap = StageSnap(s, moving: [])
        guard let from = plane.under(press.at), let around = StageBox((t.form?.corners ?? t.line).compactMap { plane.seen($0) }) else { return nil }
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var d = to - press.at, axes: Set<Int> = [0, 1]
            if flags.contains(.shift) { if abs(d.x) >= abs(d.y) { d.y = 0; axes = [0] } else { d.x = 0; axes = [1] } }
            if self.view.snaps(flags) { d = d + snap.pull(around.moved(d), axes: axes) } else { snap.clear() }
            guard let q = plane.under(press.at + d) else { return }
            let by = q - from, percent = Vec2(by.x / t.rig.size.x * 100, by.y / t.rig.size.y * 100)
            if let f = t.form { self.write(t, [("center", .point(t.rig.percent(f.center + by).tidied))], "Move Mask", g) } else { self.write(t, t.outline.mapped({ ($0 + percent).tidied }, { $0 }), "Move Mask", g) }
            self.view.guides = snap.guides
        })
    }

    // MARK: The soft edge

    private func soften(_ t: Target, by k: (foot: ViewPoint, at: ViewPoint, way: ViewPoint, scale: Double), _ press: StagePress) -> StageDrag? {
        let g = view.gesture("feather"), map = view.map
        return StageDrag(move: { [weak self] to, _ in
            let d = map.view(to) - press.point
            self?.feather(t, t.feather + (d.x * k.way.x + d.y * k.way.y) / k.scale, g)
        })
    }

    private func soften(_ t: Target, _ press: StagePress) -> StageDrag? {
        let g = view.gesture("feather"), line = t.line, plane = t.rig.picture
        return StageDrag(move: { [weak self] to, _ in
            guard let q = plane.under(to) else { return }
            var far = Double.infinity, odd = false
            for i in line.indices {
                let a = line[i], b = line[(i + 1) % line.count]
                far = min(far, ViewPoint(q.x, q.y).distance(ViewPoint(a.x, a.y), ViewPoint(b.x, b.y)))
                if (a.y > q.y) != (b.y > q.y), q.x < (b.x - a.x) * (q.y - a.y) / (b.y - a.y) + a.x { odd.toggle() }
            }
            self?.feather(t, (odd ? -far : far) - t.expansion, g)
        })
    }

    private func feather(_ t: Target, _ v: Double, _ g: String) {
        let f = max(0, v.rounded())
        write(t, [("feather", .number(f))], "Feather", g)
        view.note = "Feather \(BoxHandles.round(f))"
    }

    // MARK: Drawn outlines

    private func move(_ t: Target, _ i: Int, _ press: StagePress, _ s: StageScene, adding: Bool = false) -> StageDrag? {
        if !picked.contains(i) { picked = press.flags.contains(.shift) ? picked.union([i]) : [i] }
        let list = picked, plane = t.rig.picture, g = adding ? model.gesture ?? view.gesture("point") : view.gesture("point"), snap = StageSnap(s, moving: []), o = t.outline, id = model.compID, at = s.local(t.rig.clip)
        guard let from = plane.seen(t.rig.point(percent: o.points[i].p)) else { return nil }
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var d = to - press.at, axes: Set<Int> = [0, 1]
            if flags.contains(.shift) { if abs(d.x) >= abs(d.y) { d.y = 0; axes = [0] } else { d.x = 0; axes = [1] } }
            var f = from + d
            if self.view.snaps(flags) { f = f + snap.pull(point: f, axes: axes) } else { snap.clear() }
            guard let q = plane.under(f) else { return }
            let by = t.rig.percent(q) - o.points[i].p
            var n = o
            for k in list { n.points[k].p = (o.points[k].p + by).tidied }
            // A point that was just added is part of the step that added it.
            if adding { self.model.edit("Add Point", gesture: g) { p in _ = p.edit(id) { c in c.put(t.ref("path"), .outline(n), at: at) } } } else { self.write(t, n, list.count == 1 ? "Move Point" : "Move Points", g) }
            self.view.guides = snap.guides
        }, end: { [weak self] in
            if adding, t.mask == nil { self?.model.edit("Add Point", gesture: g) { p in _ = p.edit(id) { $0.refit(t.rig) } } }
        })
    }

    /// Drags a curve handle. The other one turns along, unless Option is held or they weren't in line before.
    private func bend(_ t: Target, _ i: Int, out: Bool, _ press: StagePress) -> StageDrag? {
        let p = t.outline.points[i], own = out ? p.out : p.into, other = out ? p.into : p.out, plane = t.rig.picture, g = view.gesture("bend"), size = t.rig.size
        guard let start = plane.seen(t.rig.point(percent: p.p + own)) else { return nil }
        let off = start - press.at, joined = p.isSmooth
        // Lengths and angles are those of the picture, not of its percentages.
        func real(_ v: Vec2) -> Vec2 { Vec2(v.x * size.x / 100, v.y * size.y / 100) }
        func percent(_ v: Vec2) -> Vec2 { Vec2(v.x * 100 / size.x, v.y * 100 / size.y) }
        return StageDrag(move: { [weak self] to, flags in
            guard let self, let q = plane.under(to + off) else { return }
            var h = q - t.rig.point(percent: p.p)
            if flags.contains(.shift) { h = h.stepped }
            var n = t.outline
            if out { n.points[i].out = percent(h).tidied } else { n.points[i].into = percent(h).tidied }
            if joined, !flags.contains(.option), h.length > 1e-6 {
                let far = percent(h * (-real(other).length / h.length))
                if out { n.points[i].into = far } else { n.points[i].out = far }
            }
            self.write(t, n, "Curve Outline", g)
        })
    }

    /// Option-drag on a point pulls new handles out of it.
    private func pull(_ t: Target, _ i: Int, _ press: StagePress) -> StageDrag? {
        let plane = t.rig.picture, g = view.gesture("bend"), p = t.outline.points[i].p
        picked = [i]
        return StageDrag(move: { [weak self] to, _ in
            guard let self, let q = plane.under(to) else { return }
            var n = t.outline
            n.points[i].out = (t.rig.percent(q) - p).tidied
            n.points[i].into = n.points[i].out * -1
            self.write(t, n, "Curve Outline", g)
        }, cursor: StageCursor.pen(.bend))
    }

    /// A frame drawn around points selects them. (The clip would move by accident here.)
    func marquee(_ q: StagePress, _ s: StageScene) -> StageDrag? {
        guard let t = target(s), t.form == nil, !BoxHandles.inside(q.point, t.line.compactMap { t.rig.picture.seen($0).map(s.map.view) }) else { return nil }
        let was = picked, before = q.flags.contains(.shift) ? was : [], places = t.outline.points.map { t.rig.picture.seen(t.rig.point(percent: $0.p)) }
        return StageDrag(move: { [weak self] to, _ in
            guard let self, let b = StageBox([q.at, to]) else { return }
            self.view.band = (b.low, b.high)
            self.picked = before.union(places.indices.filter { i in places[i].map { $0.x >= b.low.x && $0.x <= b.high.x && $0.y >= b.low.y && $0.y <= b.high.y } ?? false })
        }, end: { [weak self] in self?.view.band = nil }, cancel: { [weak self] in self?.view.band = nil; self?.picked = was })
    }

    /// Selects all points of the outline. False when none is being edited.
    func pickAll() -> Bool {
        guard let t = target(view.freshScene), t.form == nil else { return false }
        picked = Set(t.outline.points.indices)
        view.changed()
        return true
    }

    private func convert(_ t: Target, _ list: [Int], smooth: Bool? = nil) {
        let make = smooth ?? list.allSatisfy { t.outline.points[$0].isCorner }
        var n = t.outline
        for i in list { n.smooth(i, make) }
        write(t, n, make ? "Smooth Point" : "Corner Point", view.gesture("convert"))
        model.endGesture()
        picked = Set(list)
    }

    /// The place on the outline under the pointer, where a click would add a point.
    private func spot(_ t: Target, _ p: ViewPoint, _ s: StageScene) -> (index: Int, part: Double, at: ViewPoint)? {
        for i in t.outline.pieces {
            let b = t.outline.bend(i), line = (b.isStraight ? [0, 1] : (0...16).map { Double($0) / 16 }).compactMap { view(t, b.at($0), s) }
            guard near(p, line, closed: false), let q = t.rig.picture.under(s.map.stage(p)) else { continue }
            let u = b.nearest(t.rig.percent(q))
            if let at = view(t, b.at(u), s), u > 0.001, u < 0.999 { return (i, u, at) }
        }
        return nil
    }

    private func insert(_ t: Target, _ p: ViewPoint, _ s: StageScene) -> Int? {
        guard let f = spot(t, p, s) else { return nil }
        var n = t.outline
        n.insert(on: f.index, at: f.part)
        write(t, n, "Add Point", view.gesture("add point"))
        picked = [f.index + 1]
        return f.index + 1
    }

    /// Takes the selected points away. A mask that has no area left goes too.
    private func deletePoints() -> Bool {
        guard !picked.isEmpty, let t = target(view.scene), t.form == nil else { return false }
        var n = t.outline
        n.points = n.points.enumerated().filter { !picked.contains($0.offset) }.map(\.element)
        picked = []
        if n.points.count < (t.mask == nil ? 2 : 3) { if let m = t.mask { model.removeMask(m.id, on: t.rig.id) } else { model.say("A shape needs at least two points. Delete the clip to remove it.") } } else {
            write(t, n, "Delete Points", view.gesture("delete points"))
            model.endGesture()
        }
        return true
    }

    func key(_ e: NSEvent) -> Bool {
        switch e.keyCode {
        case 51, 117: return deletePoints()
        case 53: return leave()
        case 36, 76: return shaping != nil && leave()
        default: return false
        }
    }

    /// Moves the selected points by pixels of the picture.
    func nudge(_ by: Vec2) -> Bool {
        guard !picked.isEmpty, let t = target(view.scene), t.form == nil else { return false }
        var n = t.outline
        for i in picked { n.points[i].p = n.points[i].p + Vec2(by.x / t.rig.size.x * 100, by.y / t.rig.size.y * 100) }
        write(t, n, "Nudge Points", view.gesture("nudge"))
        model.endGesture()
        return true
    }

    private func menu(_ t: Target, _ i: Int) -> NSMenu {
        if !picked.contains(i) { picked = [i]; view.changed() }
        let list = picked.sorted(), menu = NSMenu()
        menu.addItem(ActionItem("Smooth") { [weak self] in self?.convert(t, list, smooth: true) })
        menu.addItem(ActionItem("Corner", if: { list.contains { !t.outline.points[$0].isCorner } }) { [weak self] in self?.convert(t, list, smooth: false) })
        menu.addItem(.separator())
        menu.addItem(ActionItem(list.count == 1 ? "Delete Point" : "Delete Points") { [weak self] in _ = self?.deletePoints() })
        return menu
    }
}
