import AppKit
import VFXCore
import VFXRender

/// What a drop would do at a place of the picture: go on the clip there, or appear at this place.
@MainActor
struct StageDrop {
    let text: String
    /// The clip it goes on.
    var clip: Rig?
    /// Where something new appears, and how large it is.
    var at: Vec2?, size: Vec2?

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        ink.raise()
        if let c = clip?.corners?.map(s.map.view) {
            ink.area(c, StageInk.color(Theme.accent, 0.18))
            ink.path(c, closed: true, StageInk.bright, width: 2, ends: .square)
            let top = c.min { $0.y < $1.y } ?? c[0], middle = c.reduce(ViewPoint.zero, +) * 0.25
            ink.word(text, .action, at: ViewPoint(middle.x, max(0, top.y) + 10), hang: (0.5, 0))
        } else if let at {
            let c = s.map.view(at)
            if let size {
                let b = StageBox(at - size * 0.5, at + size * 0.5).corners.map(s.map.view)
                ink.path(b, closed: true, StageInk.bright, width: 1, dash: (5, 3))
            }
            ink.line(c - ViewPoint(7, 0), c + ViewPoint(7, 0), StageInk.bright)
            ink.line(c - ViewPoint(0, 7), c + ViewPoint(0, 7), StageInk.bright)
            ink.word(text, .action, at: c + ViewPoint(0, 14), hang: (0.5, 0))
        }
    }
}

extension ViewerView {
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { draggingUpdated(i) }

    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation {
        guard model.project != nil, let load = Dragged.load(i) else { return [] }
        let p = ViewPoint(convert(i.draggingLocation, from: nil)), s = scene
        let new = look(load, at: p, s)
        if new?.at != drop?.at || new?.clip?.id != drop?.clip?.id || new?.text != drop?.text { drop = new; redraw() }
        return new == nil ? [] : .copy
    }

    override func draggingExited(_ i: NSDraggingInfo?) { drop = nil; redraw() }
    override func draggingEnded(_ i: NSDraggingInfo) { drop = nil; redraw() }

    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        guard let load = Dragged.load(i) else { return false }
        let p = ViewPoint(convert(i.draggingLocation, from: nil)), d = look(load, at: p, freshScene)
        drop = nil
        defer { changed() }
        guard let d else { return false }
        window?.makeFirstResponder(self)
        // It is put on the timeline at the playhead, which would go on without it.
        model.player.pause()
        switch load {
        case .files(let urls): model.place(files: urls, at: .picture(d.at ?? .zero))
        case .items(let list):
            for x in list { model.use(x, at: d.clip.map { .clip($0.id) } ?? .picture(d.at ?? .zero)) }
            if let id = d.clip?.id, !model.selection.contains(id) { model.select(id) }
            // A new text wants to be written.
            if case .element("text")? = list.first, list.count == 1, let k = model.clip, k.kind == .text { typing.write(in: k.id, at: nil) }
        }
        return true
    }

    /// Sticks to the frame's middle, thirds and edges like anything that is moved. What is as large as the frame stays in its middle.
    private func spot(_ p: ViewPoint, _ s: StageScene, _ size: Vec2? = nil) -> Vec2 {
        var f = map.stage(p)
        if snaps(NSEvent.modifierFlags) { f = f + StageSnap(s, moving: []).pull(point: f) }
        let frame = s.comp.size * 0.95
        return Vec2((size?.x ?? 0) >= frame.x ? 0 : f.x.rounded(), (size?.y ?? 0) >= frame.y ? 0 : f.y.rounded())
    }

    private func look(_ load: Dragged.Load, at p: ViewPoint, _ s: StageScene) -> StageDrop? {
        switch load {
        case .files(let u): return StageDrop(text: u.count == 1 ? "Add \(short(u[0].lastPathComponent))" : "Add \(u.count) Files", at: spot(p, s))
        case .items(let list):
            guard let x = list.first else { return nil }
            if let new = model.clips(for: x), let k = new.first {
                guard k.kind != .audio else { return StageDrop(text: "Add \(short(k.name))", at: .zero) }
                // The first footage starts the main lane and fills the frame; a title's parts are too many to outline.
                let first = !s.comp.clips.contains { $0.lane == 0 } && [.video, .image].contains(k.kind), size = k.kind == .adjustment ? s.comp.size : Stage.size(k, s.e, at: 0)
                return StageDrop(text: list.count == 1 ? "Add \(short(k.name))" : "Add \(list.count) Items", at: first ? .zero : spot(p, s, size), size: new.count == 1 ? size : nil)
            }
            // The rest goes on a clip: the front one here that can take it, or the selected one when it is here too.
            let hits = s.hits(map.stage(p)), id = hits.first { model.selection.contains($0) } ?? hits.first
            guard let k = id.flatMap({ s.comp.clip($0) }), !s.isLocked(k), let r = Rig(k, s.e, time: s.time) else { return nil }
            guard let n = words(x) else { return nil }
            return StageDrop(text: n, clip: r)
        }
    }

    private func words(_ x: LibraryItem) -> String? {
        switch x {
        case .effect(let t, _): return EffectRegistry.shared[t].map { "Apply \($0.name)" }
        case .stack(let id): return PresetRegistry.shared.stack(id).map { "Apply \($0.name)" }
        case .look(let id): return LookStore.shared.find(id).map { "Grade with \(short($0.name))" }
        case .motion(let id): return PresetRegistry.shared.motion(id).map { "Animate: \($0.name)" }
        default: return nil
        }
    }

    func short(_ s: String) -> String { s.count > 34 ? s.prefix(33) + "…" : s }
}
