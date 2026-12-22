import AppKit
import UniformTypeIdentifiers
import VFXCore
import VFXRender

/// What is being dragged over the lanes: worked out once when it comes in, not at every step.
@MainActor
final class Incoming {
    enum Kind { case clips, onClip, transition }
    let load: Dragged.Load
    let kind: Kind
    /// New clips as they will look, in their arrangement: their starts count from the drop.
    var clips: [(clip: Clip, item: MediaItem?)] = []
    let snapper: Snapper
    /// Where letting go would put it.
    var place: Place?

    init?(_ load: Dragged.Load, _ m: AppModel, changed: @escaping @MainActor () -> Void) {
        self.load = load
        snapper = Snapper(Timeline.snapTargets(m.comp, playhead: m.player.time, keyframes: false))
        switch load {
        case .items(let list):
            var t = 0.0
            for i in list {
                guard let new = m.clips(for: i) else { continue }
                for var k in new { k.start += t; clips.append((k, m.project?.item(k.media))) }
                t = clips.map(\.clip.end).max() ?? t
            }
            if !clips.isEmpty { kind = .clips } else if case .transition? = list.first { kind = .transition } else { kind = .onClip }
        case .files(let urls):
            kind = .clips
            let usable = urls.filter { u in UTType(filenameExtension: u.pathExtension).map { t in t.conforms(to: .audiovisualContent) || t.conforms(to: .audio) || t.conforms(to: .image) } ?? false }
            guard !usable.isEmpty else { return nil }
            set(usable.map { u in m.project?.media.first { $0.path == u.path } ?? Incoming.guess(u) }, m)
            let known = Set(m.project?.media.map(\.path) ?? [])
            guard usable.contains(where: { !known.contains($0.path) }) else { return }
            // How long they really are is read in the background; the ghosts grow or shrink when it is known.
            DispatchQueue.global(qos: .userInitiated).async {
                let found = usable.map { u in try? MediaProbe.inspect(u) }
                DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                    self?.set(zip(usable, found).compactMap { u, i in m.project?.media.first { $0.path == u.path } ?? i }, m)
                    changed()
                } }
            }
        }
    }

    private static func guess(_ u: URL) -> MediaItem {
        let t = UTType(filenameExtension: u.pathExtension), kind: MediaKind = t?.conforms(to: .image) ?? false ? .image : (t?.conforms(to: .audio) ?? false ? .audio : .video)
        return MediaItem(id: "drop", name: u.deletingPathExtension().lastPathComponent, kind: kind, path: u.path)
    }

    private func set(_ items: [MediaItem], _ m: AppModel) {
        var t = 0.0
        clips = items.map { i in
            var k = m.clip(for: i)
            k.start = t
            t = k.end
            return (k, i)
        }
    }

    var end: Double { clips.map(\.clip.end).max() ?? 0 }
}

// Drops from the library and the Finder.
extension LanesView {
    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        guard scene.project != nil, let load = Dragged.load(info) else { return [] }
        incoming = Incoming(load, model) { [weak self] in
            guard let self, let at = self.dropPoint else { return }
            self.aim(at.0, at.1)
        }
        return draggingUpdated(info)
    }

    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        guard incoming != nil else { return [] }
        let f = NSEvent.modifierFlags.intersection([.command, .option, .shift]), at = info.draggingLocation
        pane.rollForDrop(convert(at, from: nil))
        return aim(at, f) ? .copy : []
    }

    override func draggingExited(_ info: NSDraggingInfo?) { endDrop() }
    override func draggingEnded(_ info: NSDraggingInfo) { endDrop() }
    override func prepareForDragOperation(_ info: NSDraggingInfo) -> Bool { incoming?.place != nil }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        guard let i = incoming, let place = i.place else { return false }
        endDrop()
        window?.makeFirstResponder(self)
        switch i.load {
        case .files(let u): model.place(files: u, at: place)
        case .items(let list):
            // Several clips go in one after another, as one step.
            if i.kind == .clips, list.count > 1 { model.insert(i.clips.map(\.clip), at: place, name: "Add \(i.clips.count) Clips") } else if let one = list.first { model.use(one, at: place) }
        }
        return true
    }

    private func endDrop() {
        guard incoming != nil else { return }
        incoming = nil
        dropPoint = nil
        ghosts = []
        targets = []
        pane.overlay.clear()
        if model.timeline.guide != nil { model.timeline.guide = nil }
    }

    /// Shows what letting go here would do. False when it would do nothing.
    @discardableResult
    private func aim(_ window: NSPoint, _ f: NSEvent.ModifierFlags) -> Bool {
        guard let i = incoming else { return false }
        dropPoint = (window, f)
        let p = Pointer(convert(window, from: nil), f, model.timeline)
        i.place = nil
        switch i.kind {
        case .clips: aimClips(i, p)
        case .onClip:
            let id = spot(at: p.p, [.option]).clip.flatMap { scene.blocks[$0] }.flatMap { isLocked($0.clip) ? nil : $0.clip.id }
            // On one of the selected clips it goes on all of them.
            targets = id.map { model.selection.contains($0) ? model.selection.map { .clip($0) } : [.clip($0)] } ?? []
            i.place = id.map { .clip($0) }
        case .transition:
            let e = nearestEdge(p)
            targets = e.map { [.edge($0)] } ?? []
            i.place = e.map { .edge($0) }
        }
        return i.place != nil
    }

    private func aimClips(_ i: Incoming, _ p: Pointer) {
        guard let first = i.clips.first?.clip else { return }
        let c = scene.comp, per = model.timeline.perSecond, whole = i.end, sticks = model.timeline.snapping && !p.command
        var lane = scene.layout.lane(at: p.y)
        let sound = i.clips.allSatisfy { $0.clip.kind == .audio }
        if sound { lane = min(lane, -1) } else if case .items(let l) = i.load, case .title? = l.first { lane = max(1, lane) } else if lane < 0 { lane = 0 }
        if c.lane(lane).locked { ghosts = []; pane.overlay.clear(); return }
        // The pointer holds them near their start.
        var t = max(0, p.time - 14 / per), hit: SnapTarget?
        let main = Timeline.lane(0, of: c), cuts = [0] + main.map(\.end), cut = cuts.min { abs($0 - t) < abs($1 - t) } ?? 0
        // Near a cut of the main lane they go in between; on the magnetic one always.
        let between = lane == 0 && !main.isEmpty && (c.magnetic || abs(cut - t) * per < 10)
        if sticks, !between, let s = i.snapper.snap([t, t + whole], 8 / per) { t = max(0, t + s.shift); hit = s.target } else { t = c.snapToFrame(t) }
        let g = hit.map { TimelineState.Guide(t: $0.t, label: $0.title) }
        if model.timeline.guide != g { if g != nil { Haptics.tick() }; model.timeline.guide = g }

        // Where each will lie, with the ones before it already there.
        var after = c, list: [Ghost] = []
        if between {
            i.place = .lane(0, cut, .insert)
            for n in i.clips { list.append(Ghost(lane: n.clip.kind == .audio ? -1 : 0, start: t + n.clip.start, duration: n.clip.duration, clip: n.clip, item: n.item)) }
            pane.overlay.show(insertionAt: CGFloat(model.timeline.x(cut)), rect(cut, 1, scene.layout.top(0), scene.layout.height(0)))
        } else {
            i.place = .lane(lane, t, .free)
            pane.overlay.show(insertionAt: nil)
            for (n, x) in i.clips.enumerated() {
                var k = x.clip
                k.id = "drop\(n)"
                k.start += t
                k.lane = k.kind == .audio && !sound ? -1 : (i.clips.count > 1 && x.clip.lane > first.lane ? lane + x.clip.lane - first.lane : lane)
                k = Timeline.place(k, .free, in: &after)
                list.append(Ghost(lane: k.lane, start: k.start, duration: k.duration, clip: x.clip, item: x.item))
            }
        }
        ghosts = list
        let at = between ? cut : t
        pane.overlay.show(tag: [.init(text: c.clock(at)), .init(text: c.clock(whole), color: Theme.text2)], at: pane.overlay.convert(p.p, from: self))
    }

    /// The cut or the free end of a clip nearest to the pointer. A cut belongs to the clip after it.
    private func nearestEdge(_ p: Pointer) -> TransitionRef? {
        let l = scene.layout.lane(at: p.y), per = model.timeline.perSecond, c = scene.comp
        var best: (TransitionRef, Double)?
        for b in scene.blocks(l, p.time - 60 / per, p.time + 60 / per) where b.clip.kind.isVisual && !isLocked(b.clip) {
            let k = b.clip
            for (t, start) in [(k.start, true), (k.end, false)] {
                let d = abs(p.time - t) * per
                // Anywhere on a clip its nearer end is meant; next to it only close by.
                guard k.contains(p.time) || d < 60, best.map({ d < $0.1 - 1e-6 }) ?? true else { continue }
                if !start, let n = Timeline.neighbor(k, after: true, in: c), n.kind.isVisual { best = (TransitionRef(n.id, atStart: true), d) } else { best = (TransitionRef(k.id, atStart: start), d) }
            }
        }
        return best?.0
    }
}
