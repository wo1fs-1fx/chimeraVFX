import AppKit
import EditCore
import EditRender

/// What a drop would do at a place of the picture: go on the clip there, or appear at this place.
@MainActor
struct StageDrop {
    let text: String
    /// The clip it goes on.
    var clip: Rig?
    /// How far something new comes to lie from where it was made to lie, and the frame around it there.
    var at: Vec2?, box: StageBox?

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        ink.raise()
        if let c = clip?.corners?.map(s.map.view) {
            ink.area(c, StageInk.color(Theme.accent, 0.18))
            ink.path(c, closed: true, StageInk.bright, width: 2, ends: .square)
            let top = c.min { $0.y < $1.y } ?? c[0], middle = c.reduce(ViewPoint.zero, +) * 0.25
            ink.word(text, .action, at: ViewPoint(middle.x, max(0, top.y) + 10), hang: (0.5, 0))
        } else if let at {
            let c = s.map.view(box?.middle ?? at)
            if let box { ink.path(box.corners.map(s.map.view), closed: true, StageInk.bright, width: 1, dash: (5, 3)) }
            ink.line(c - ViewPoint(7, 0), c + ViewPoint(7, 0), StageInk.bright)
            ink.line(c - ViewPoint(0, 7), c + ViewPoint(0, 7), StageInk.bright)
            ink.word(text, .action, at: c + ViewPoint(0, 14), hang: (0.5, 0))
        }
    }
}

/// What is being dragged over the picture. It is looked at once, when it comes in: a title has many clips to build and to measure.
@MainActor
final class StageGoods {
    let load: Dragged.Load
    /// Something new that gets a place of its own; everything else goes on a clip.
    let isNew: Bool
    let name: String
    /// The frame around it when it lies where it was made to lie.
    let box: StageBox?
    /// It covers the frame, wherever it is dropped.
    let fills: Bool
    let snap: StageSnap

    init(_ load: Dragged.Load, _ s: StageScene) {
        self.load = load
        snap = StageSnap(s, moving: [])
        guard case .items(let list) = load else {
            if case .files(let u) = load { name = u.count == 1 ? u[0].lastPathComponent : "\(u.count) Files" } else if case .promised(let p) = load { name = p.name } else { name = "" }
            isNew = true; box = nil; fills = false
            return
        }
        let clips = list.first.flatMap { s.model.clips(for: $0) } ?? []
        isNew = !clips.isEmpty
        name = list.count == 1 ? list.first.flatMap(StageGoods.title) ?? clips.first?.name ?? "" : "\(list.count) Items"
        let around = StageGoods.frame(around: clips, s)
        // The first footage starts the main lane.
        let first = clips.first.map { [.video, .image].contains($0.kind) } ?? false && !s.comp.clips.contains { $0.lane == 0 }, most = s.comp.size * 0.95
        fills = first || clips.first?.kind == .audio || (around.map { $0.size.x >= most.x && $0.size.y >= most.y } ?? false)
        box = clips.first?.kind == .audio ? nil : around
    }

    private static func title(_ x: LibraryItem) -> String? {
        switch x {
        case .title(let id): return PresetRegistry.shared.title(id)?.name
        case .effect(let t, _): return EffectRegistry.shared[t]?.name
        case .stack(let id): return PresetRegistry.shared.stack(id)?.name
        case .look(let id): return LookStore.shared.find(id)?.name
        case .motion(let id): return PresetRegistry.shared.motion(id)?.name
        default: return nil
        }
    }

    /// Around everything that shows in the middle of its time, when a title has arrived and not yet left.
    private static func frame(around clips: [Clip], _ s: StageScene) -> StageBox? {
        guard let a = clips.map(\.start).min(), let b = clips.map(\.end).max() else { return nil }
        if clips.contains(where: { $0.kind == .adjustment }) { return StageBox(s.comp.size * -0.5, s.comp.size * 0.5) }
        var c = s.comp
        c.clips = clips
        let e = Evaluator(project: s.e.project, comp: c), t = (a + b) / 2, mattes = Set(clips.compactMap { $0.matte?.clip })
        return StageBox(clips.filter { !mattes.contains($0.id) && $0.kind != .null && $0.contains(t) }.compactMap { Rig($0, e, time: t)?.visible(e, t) })
    }
}

extension ViewerView {
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { goods = nil; return draggingUpdated(i) }

    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation {
        guard model.project != nil, let load = Dragged.load(i) else { return [] }
        let new = look(load, at: ViewPoint(convert(i.draggingLocation, from: nil)), scene)
        if new?.at != drop?.at || new?.clip?.id != drop?.clip?.id || new?.text != drop?.text { redraw() }
        drop = new
        guard new != nil else { return [] }
        // With ⌘ held, which turns sticking off, only some kinds of drops are left to choose from.
        return [.copy, .generic, .move].first { i.draggingSourceOperationMask.contains($0) } ?? []
    }

    override func draggingExited(_ i: NSDraggingInfo?) { forget() }
    override func draggingEnded(_ i: NSDraggingInfo) { forget() }
    private func forget() { drop = nil; goods = nil; guides = []; redraw() }

    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        guard let load = Dragged.load(i) else { return false }
        let d = look(load, at: ViewPoint(convert(i.draggingLocation, from: nil)), freshScene)
        forget()
        defer { changed() }
        guard let d else { return false }
        window?.makeFirstResponder(self)
        // It is put on the timeline at the playhead, which would go on without it.
        model.player.pause()
        switch load {
        case .files(let urls): model.place(files: urls, at: .picture(d.at ?? .zero))
        case .promised(let p): model.wait(for: p) { [model] in model.place(files: $0, at: .picture(d.at ?? .zero)) }
        case .items(let list):
            for x in list { model.use(x, at: d.clip.map { .clip($0.id) } ?? .picture(d.at ?? .zero)) }
            if let id = d.clip?.id, !model.selection.contains(id) { model.select(id) }
            // A new text wants to be written.
            guard list.count == 1 else { break }
            if case .element("text") = list[0], let k = model.clip, k.kind == .text { typing.write(in: k.id, at: nil) } else if case .title = list[0] { model.writeTitle() }
        }
        return true
    }

    private func look(_ load: Dragged.Load, at p: ViewPoint, _ s: StageScene) -> StageDrop? {
        let g = goods ?? StageGoods(load, s)
        goods = g
        guides = []
        if g.isNew { return place(g, at: p) }
        guard case .items(let list) = load, let x = list.first else { return nil }
        // The rest goes on a clip: the front one here that can take it, or the selected one when it is here too.
        let hits = s.hits(map.stage(p)), id = hits.first { model.selection.contains($0) } ?? hits.first
        guard let k = id.flatMap({ s.comp.clip($0) }), !s.isLocked(k), let r = Rig(k, s.e, time: s.time) else { return nil }
        let n = short(g.name)
        switch x {
        case .effect, .stack: return StageDrop(text: "Apply \(n)", clip: r)
        case .look: return StageDrop(text: "Grade with \(n)", clip: r)
        case .motion: return StageDrop(text: "Animate: \(n)", clip: r)
        default: return nil
        }
    }

    /// Something new comes to lie with its middle under the pointer. Its edges and its middle stick to the frame and to other
    /// clips, like those of anything that is moved.
    private func place(_ g: StageGoods, at p: ViewPoint) -> StageDrop {
        let text = "Add \(short(g.name))"
        guard !g.fills else { return StageDrop(text: text, at: .zero, box: g.box.map { $0.moved($0.middle * -1) }) }
        let f = map.stage(p), home = g.box?.middle ?? .zero, sticks = snaps(NSEvent.modifierFlags)
        var at = f - home
        if !sticks { g.snap.clear() } else if let b = g.box { at = at + g.snap.pull(b.moved(at)) } else { at = at + g.snap.pull(point: f) }
        guides = g.snap.guides
        at = Vec2(at.x.rounded(), at.y.rounded())
        return StageDrop(text: text, at: at, box: g.box?.moved(at))
    }

    func short(_ s: String) -> String { s.count > 34 ? s.prefix(33) + "…" : s }
}
