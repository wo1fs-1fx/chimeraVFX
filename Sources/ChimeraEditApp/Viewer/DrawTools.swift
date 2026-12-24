import AppKit
import EditCore
import EditRender

/// What a drawing tool draws on: the frame, where a new shape appears, or the picture of the selected clip, which gets a mask.
@MainActor
struct StageSheet {
    let rig: Rig?
    /// A drawn shape without points yet: the pen draws the shape itself, not a mask.
    let isBlank: Bool
    init(_ s: StageScene, cuts: Bool? = nil) {
        let r = StageSheet.maskable(s)
        isBlank = r?.clip.isBlankShape ?? false
        rig = isBlank || cuts ?? s.model.viewer.cuts ? r : nil
    }
    /// The clip that could get a mask.
    static func maskable(_ s: StageScene) -> Rig? { s.rigs.count == 1 && s.model.selection.count == 1 && s.rigs[0].clip.kind != .null && !s.isLocked(s.rigs[0].clip) ? s.rigs[0] : nil }

    /// From the frame to the sheet's own points, and back.
    func under(_ f: Vec2) -> Vec2? { rig.map { $0.picture.under(f) } ?? f }
    func seen(_ p: Vec2) -> Vec2? { rig.map { $0.picture.seen(p) } ?? p }
    /// The clip that gets the mask, so it is clear which one it is.
    func draw(_ ink: inout StageInk, _ s: StageScene) {
        if let c = rig?.corners?.map(s.map.view) { ink.path(c, closed: true, StageInk.color(Theme.accent, 0.8), width: 1, rim: 0.4, dash: (5, 4)) }
    }
    private var isMask: Bool { rig != nil && !isBlank }
    var tint: StageInk.Color { isMask ? StageInk.rose : StageInk.accent }
    var deep: StageInk.Color { isMask ? StageInk.roseDeep : StageInk.deep }
    func soft(_ a: Double) -> StageInk.Color { StageInk.color(isMask ? Theme.rose : Theme.accentBright, a) }
}

extension Clip {
    /// Its outline is still to be drawn.
    var isBlankShape: Bool { kind == .shape && prop("shape").value.text == "path" && !prop("path").isAnimated && prop("path").value.outline.points.isEmpty }
}

/// Where the next point would land while the pointer only hovers: it sticks to the same things as when the button is down.
@MainActor
final class StageAim {
    private var made: (scene: StageScene, snap: StageSnap)?

    func land(_ f: Vec2, _ s: StageScene, sticks: Bool) -> (at: Vec2, guides: [StageGuide]) {
        guard sticks else { return (f, []) }
        let snap = made.flatMap { $0.scene === s ? $0.snap : nil } ?? StageSnap(s, moving: [])
        snap.ticks = false
        made = (s, snap)
        return (f + snap.pull(point: f), snap.guides)
    }
}

/// The rectangle and ellipse tools: a drag draws one from corner to corner. Shift makes it even, Option draws from the middle.
@MainActor
final class FormTool: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }
    private var sketch: (form: StageForm, sheet: StageSheet)?
    private let aim = StageAim()

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        StageSheet(s).draw(&ink, s)
        guard let (f, sheet) = sketch else {
            // Which line the first corner would stick to.
            if let p = view.pointer { view.lines(&ink, aim.land(s.map.stage(p), s, sticks: view.snaps(view.held)).guides) }
            return
        }
        let p = f.line().compactMap { sheet.seen($0).map(s.map.view) }
        ink.area(p, sheet.soft(0.16))
        ink.path(p, closed: true, sheet.tint, ends: .round)
    }

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        StageGrip(id: "form", cursor: StageCursor.cross, follows: true, drag: { [weak self] in self?.sketch($0, s) }, click: { [weak self] in self?.place($0, s) })
    }

    private var ellipse: Bool { model.viewer.tool == .ellipse }

    private func sketch(_ press: StagePress, _ s: StageScene) -> StageDrag? {
        let sheet = StageSheet(s), snap = StageSnap(s, moving: []), oval = ellipse
        var first = view.snaps(press.flags) ? press.at + snap.pull(point: press.at) : press.at
        if sheet.rig == nil { first = Vec2(first.x.rounded(), first.y.rounded()) }
        guard let a = sheet.under(first) else { return nil }
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var f = to
            if self.view.snaps(flags) { f = f + snap.pull(point: f) } else { snap.clear() }
            // Shapes get whole pixels.
            if sheet.rig == nil { f = Vec2(f.x.rounded(), f.y.rounded()) }
            guard let b = sheet.under(f) else { return }
            var d = b - a
            if flags.contains(.shift) { let k = max(abs(d.x), abs(d.y)); d = Vec2(d.x < 0 ? -k : k, d.y < 0 ? -k : k) }
            let middle = flags.contains(.option)
            self.sketch = (StageForm(center: middle ? a : a + d * 0.5, half: Vec2(abs(d.x), abs(d.y)) * (middle ? 1 : 0.5), angle: 0, ellipse: oval), sheet)
            self.view.guides = flags.contains(.shift) ? [] : snap.guides
            self.view.note = self.sketch.map { "\(BoxHandles.round(($0.form.half.x * 2).rounded())) × \(BoxHandles.round(($0.form.half.y * 2).rounded()))" }
        }, end: { [weak self] in self?.finish() }, cancel: { [weak self] in self?.sketch = nil })
    }

    private func finish() {
        guard let (f, sheet) = sketch else { return }
        sketch = nil
        if f.half.x > 0.5, f.half.y > 0.5 { make(f, sheet) }
    }

    /// A click without a drag makes one of a usual size.
    private func place(_ press: StagePress, _ s: StageScene) {
        let sheet = StageSheet(s), size = sheet.rig.map { min($0.size.x, $0.size.y) * 0.25 } ?? min(s.comp.size.x, s.comp.size.y) * 0.15
        if let c = sheet.under(aim.land(press.at, s, sticks: view.snaps(press.flags)).at) { make(StageForm(center: c, half: Vec2(size, size), angle: 0, ellipse: ellipse), sheet) }
    }

    private func make(_ f: StageForm, _ sheet: StageSheet) {
        let oval = f.ellipse
        if let r = sheet.rig {
            let center = r.percent(f.center), size = Vec2(f.half.x * 200 / r.size.x, f.half.y * 200 / r.size.y)
            model.addMask(oval ? .ellipse : .rectangle, on: r.id, props: ["center": Prop(.point(center.tidied)), "size": Prop(.point(size.tidied))])
        } else {
            var k = model.element(oval ? "ellipse" : "rectangle")
            k.props["shapeSize"] = Prop(.point(Vec2(max(1, (f.half.x * 2).rounded()), max(1, (f.half.y * 2).rounded()))))
            k.props["position"] = Prop(.point(f.center.tidied))
            model.insert([k], at: .playhead, name: "Draw \(k.name)")
        }
        model.viewer.tool = .select
    }
}

/// The pen: a click makes a corner, a drag a curve. A click on the first point closes the outline; Return or Escape finish it as it is,
/// Backspace takes the last point back.
@MainActor
final class PenTool: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }

    /// What is drawn so far, in the frame.
    private var points: [PathPoint] = []
    private var closing = false
    /// It became a mask or a shape by what was chosen while it was drawn, even when another tool ends it.
    private var cuts = false
    private let landing = StageAim()
    var isDrawing: Bool { !points.isEmpty }

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        let sheet = StageSheet(s), next = view.isDragging ? nil : view.pointer.map { land($0, view.held, s) }
        cuts = model.viewer.cuts
        sheet.draw(&ink, s)
        guard let first = points.first, let last = points.last else { view.lines(&ink, next?.guides ?? []); return }
        let o = Outline(points, closed: closing)
        if points.count > 1 { ink.path(o.line().map(s.map.view), closed: closing, sheet.tint) }
        // Where the next piece would run.
        if let p = view.pointer, let next {
            let near = isNear(first.p, p, s), to = near ? first : PathPoint(next.at)
            if !near { view.lines(&ink, next.guides) }
            let b = StageBend(a: last.p, b: last.p + last.out, c: to.p + to.into, d: to.p)
            ink.path((b.isStraight ? [0, 1] : (0...20).map { Double($0) / 20 }).map { s.map.view(b.at($0)) }, sheet.soft(0.75), width: 1, rim: 0.3)
        }
        for (i, p) in points.enumerated() where i == points.count - 1 || (closing && i == 0) {
            for h in [p.into, p.out] where h != .zero {
                ink.line(s.map.view(p.p), s.map.view(p.p + h), sheet.tint, width: 0.5)
                ink.dot(s.map.view(p.p + h), 6, sheet.tint, edge: sheet.deep, border: 1)
            }
        }
        for (i, p) in points.enumerated() {
            let v = s.map.view(p.p), lit = i == 0 && points.count > 1 && (view.pointer.map { isNear(p.p, $0, s) } ?? false)
            ink.handle(v, lit ? 9 : 7, lit ? 9 : 7, fill: i == points.count - 1 ? sheet.tint : StageInk.white, edge: i == points.count - 1 ? StageInk.white : sheet.deep, border: 1)
        }
    }

    private func isNear(_ f: Vec2, _ p: ViewPoint, _ s: StageScene) -> Bool { points.count > 1 && (s.map.view(f) - p).length < 9 }

    /// With Shift the next point lies straight or at 45° from the last.
    private func aim(_ p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> Vec2 {
        let f = s.map.stage(p)
        guard flags.contains(.shift), let l = points.last else { return f }
        return l.p + (f - l.p).stepped
    }

    /// The same, stuck to what is close by.
    private func land(_ p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> (at: Vec2, guides: [StageGuide]) {
        landing.land(aim(p, flags, s), s, sticks: view.snaps(flags) && !flags.contains(.shift))
    }

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        let closes = points.first.map { isNear($0.p, p, s) } ?? false
        return StageGrip(id: closes ? "pen close" : "pen", cursor: StageCursor.pen(closes ? .close : .plain), quick: true, follows: true, drag: { [weak self] in self?.add($0, closes, s) })
    }

    private func add(_ press: StagePress, _ closes: Bool, _ s: StageScene) -> StageDrag? {
        // A double click ends the line where it is.
        if press.count == 2, !closes, points.count > 1 { finish(); return nil }
        let i: Int
        if closes { closing = true; i = 0 } else {
            let f = land(press.point, press.flags, s).at
            points.append(PathPoint(Vec2((f.x * 10).rounded() / 10, (f.y * 10).rounded() / 10)))
            i = points.count - 1
        }
        let own = points[i]
        var far = false
        return StageDrag(move: { [weak self] to, flags in
            guard let self, self.points.indices.contains(i) else { return }
            var h = to - own.p
            // A click that shakes a little is still a click.
            if !far, h.length * s.map.zoom < 4 { return }
            far = true
            if flags.contains(.shift) { h = h.stepped }
            if closes { self.points[i].into = h * -1; if !flags.contains(.option), own.out == .zero || own.isSmooth { self.points[i].out = own.out == .zero ? .zero : h * (own.out.length / max(h.length, 1e-6)) } } else {
                self.points[i].out = h
                if !flags.contains(.option) { self.points[i].into = h * -1 }
            }
        }, end: { [weak self] in if closes { self?.finish() } }, cancel: { [weak self] in self?.closing = false; self?.finish() }, cursor: StageCursor.pen(closes ? .close : .plain))
    }

    func key(_ e: NSEvent) -> Bool {
        guard isDrawing else { return false }
        switch e.keyCode {
        case 36, 76, 53: finish()
        case 51, 117: points.removeLast(); view.changed()
        default: return false
        }
        return true
    }

    /// Makes the mask or the shape. A single point is nothing.
    func finish() {
        let list = points, closed = closing
        points = []; closing = false
        defer { view.changed() }
        guard list.count > 1 else { return }
        let sheet = StageSheet(view.scene, cuts: cuts)
        if let r = sheet.rig {
            // Handles are brought over as the points they end at, so it is right for tilted pictures too.
            let plane = r.picture, o = list.compactMap { p -> PathPoint? in
                guard let a = plane.under(p.p), let i = plane.under(p.p + p.into), let u = plane.under(p.p + p.out) else { return nil }
                let q = r.percent(a)
                return PathPoint(q.tidied, into: p.into == .zero ? .zero : (r.percent(i) - q).tidied, out: p.out == .zero ? .zero : (r.percent(u) - q).tidied)
            }
            if sheet.isBlank {
                let id = model.compID, at = view.scene.local(r.clip)
                model.edit("Draw Path") { p in _ = p.edit(id) { c in c.put(PropRef(r.id, "path"), .outline(Outline(o, closed: closed)), at: at); c.refit(r) } }
            } else {
                guard o.count > 2 || o.contains(where: { !$0.isCorner }) else { model.say("A mask needs at least three points."); return }
                model.addMask(.path, on: r.id, props: ["path": Prop(.outline(Outline(o)))])
            }
        } else { model.insert([shape(Outline(list, closed: closed))], at: .playhead, name: "Draw Shape") }
        model.viewer.tool = .select
    }

    /// A shape clip that looks like what was drawn: filled when it was closed, else a line.
    private func shape(_ o: Outline) -> Clip {
        var k = model.element("rectangle")
        k.name = o.closed ? "Shape" : "Line"
        let b = o.box ?? StageBox(.zero, .zero), u = model.comp.unit, size = Vec2(max(b.size.x, 1), max(b.size.y, 1)), low = b.low
        k.props = ["shape": Prop(.text("path")), "shapeSize": Prop(.point(size.tidied)), "position": Prop(.point(b.middle.tidied))]
        k.props["path"] = Prop(.outline(o.mapped({ Vec2(($0.x - low.x) / size.x * 100, ($0.y - low.y) / size.y * 100).tidied }, { Vec2($0.x / size.x * 100, $0.y / size.y * 100).tidied })))
        if !o.closed {
            k.props["fill"] = Prop(.color(.clear))
            k.props["stroke"] = Prop(.color(RGBA(hex: 0xB48EF7)))
            k.props["strokeWidth"] = Prop(.number((8 * u).rounded()))
        }
        return k
    }
}

/// The text tool: a click writes there, a drag makes room for lines of that width, a click on a text goes on writing in it.
@MainActor
final class TextTool: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }
    private var band: StageBox?
    private let aim = StageAim()

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        if view.grip?.id == "text", !view.isDragging, let p = view.pointer { view.lines(&ink, aim.land(s.map.stage(p), s, sticks: view.snaps(view.held)).guides) }
        if let id = view.grip.flatMap({ $0.id.hasPrefix("text ") ? String($0.id.dropFirst(5)) : nil }), let k = s.comp.clip(id), let c = Rig(k, s.e, time: s.time)?.corners { ink.path(c.map(s.map.view), closed: true, StageInk.accent, ends: .square) }
        if let b = band { ink.path(b.corners.map(s.map.view), closed: true, StageInk.accent, ends: .square) }
    }

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        if let id = s.hits(s.map.stage(p)).first(where: { s.comp.clip($0)?.kind == .text }) { return StageGrip(id: "text \(id)", cursor: .iBeam, click: { [weak self] q in self?.view.typing.write(in: id, at: q.at) }) }
        return StageGrip(id: "text", cursor: .iBeam, follows: true, drag: { [weak self] in self?.draw($0, s) }, click: { [weak self] q in
            guard let self else { return }
            self.view.typing.write(at: self.aim.land(q.at, s, sticks: self.view.snaps(q.flags)).at)
        })
    }

    /// A drag says how wide the text may get before it breaks into lines.
    private func draw(_ press: StagePress, _ s: StageScene) -> StageDrag? {
        let snap = StageSnap(s, moving: []), first = view.snaps(press.flags) ? press.at + snap.pull(point: press.at) : press.at
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var f = to
            if self.view.snaps(flags) { f = f + snap.pull(point: f) } else { snap.clear() }
            self.band = StageBox([first, f])
            self.view.guides = snap.guides
            self.view.note = self.band.map { "\(BoxHandles.round($0.size.x.rounded())) wide" }
        }, end: { [weak self] in
            guard let self, let b = self.band else { return }
            self.band = nil
            if b.size.x > 20 { self.view.typing.write(in: b) } else { self.view.typing.write(at: b.middle) }
        }, cancel: { [weak self] in self?.band = nil })
    }
}

extension Vec2 {
    /// Without digits nobody asked for.
    var tidied: Vec2 { Vec2((x * 1000).rounded() / 1000, (y * 1000).rounded() / 1000) }
}
