import AppKit
import EditCore
import EditRender
import UniformTypeIdentifiers

/// What is being dragged over the lanes: worked out once when it comes in, not at every step.
@MainActor
final class Incoming {
    enum Kind { case clips, onClip, transition, captions }
    let load: Dragged.Load
    let kind: Kind
    /// New clips as they will look, in their arrangement: their starts count from the drop.
    private(set) var clips: [Clip] = []
    /// Files that aren't in the project yet.
    private(set) var media: [MediaItem] = []
    var snapper: Snapper
    /// The kind of transition it is.
    var transition: String? { if case .items(let l) = load, case .transition(let t, _)? = l.first { return t }; return nil }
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
                for var k in new { k.id = "drop\(clips.count)"; k.start += t; clips.append(k) }
                t = clips.map(\.end).max() ?? t
            }
            if !clips.isEmpty { kind = .clips } else if case .transition? = list.first { kind = .transition } else { kind = .onClip }
        case .files(let urls):
            kind = urls.allSatisfy(Intake.isCaptions) ? .captions : .clips
            if kind == .captions { return }
            let known = Dictionary((m.project?.media ?? []).map { ($0.path, $0) }) { a, _ in a }
            set(urls.compactMap { known[$0.path] ?? Incoming.guess($0) }, m)
            guard urls.contains(where: { known[$0.path] == nil }) else { return }
            // What they really are is read in the background; the ghosts grow or shrink when it is known.
            DispatchQueue.global(qos: .userInitiated).async {
                let looked = Intake(urls.filter { !Intake.isCaptions($0) }, for: nil), good = looked.found.map { known[$0.path] ?? $0 } + looked.foreign.compactMap(Incoming.guess)
                // (When none of them can be used, letting go says why.)
                DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.set(good, m); changed() } }
            }
        case .promised(let p):
            kind = .clips
            set(p.kinds.map { Incoming.guess($0, Promised.word($0)) }, m)
        }
    }

    /// By the ending of its name, which can be wrong. A folder counts as a video. nil when it says nothing.
    private nonisolated static func guess(_ u: URL) -> MediaItem? {
        let t = UTType(filenameExtension: u.pathExtension) ?? .data
        guard u.hasDirectoryPath || [.image, .pdf, .audiovisualContent].contains(where: t.conforms) || MediaProbe.convertible.contains(u.pathExtension.lowercased()) else { return nil }
        return guess(t, u.deletingPathExtension().lastPathComponent, u.path)
    }
    private nonisolated static func guess(_ t: UTType, _ name: String, _ path: String = "") -> MediaItem {
        MediaItem(id: "drop", name: name, kind: t.conforms(to: .image) || t.conforms(to: .pdf) ? .image : t.conforms(to: .audio) ? .audio : .video, path: path)
    }

    private func set(_ items: [MediaItem], _ m: AppModel) {
        var t = 0.0
        media = []
        clips = items.enumerated().map { n, item in
            var i = item
            if m.project?.item(i.id) != i { i.id = "drop\(n)"; media.append(i) }
            var k = m.clip(for: i)
            k.id = "drop\(n)"
            k.start = t
            t = k.end
            return k
        }
    }

    var end: Double { clips.map(\.end).max() ?? 0 }
    /// The one file of the project it is.
    var file: ID? { if case .items(let l) = load, l.count == 1, case .media(let id)? = l.first { return id }; return nil }
}

// Drops from the library and the Finder.
extension LanesView {
    /// Keys that a test holds down while it drags.
    static var held: NSEvent.ModifierFlags?

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        guard scene.project != nil, let load = Dragged.load(info) else { return [] }
        incoming = Incoming(load, model) { [weak self] in
            guard let self, let at = self.dropPoint else { return }
            self.incoming?.place = nil
            self.aim(at.0, at.1)
        }
        settling = nil
        return draggingUpdated(info)
    }

    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        guard incoming != nil else { return [] }
        let f = (LanesView.held ?? NSEvent.modifierFlags).intersection([.command, .option, .shift]), at = info.draggingLocation
        pane.rollForDrop(convert(at, from: nil))
        // (Files from the Finder: with Command held a plain copy isn't among what it allows.)
        return aim(at, f) ? [.copy, .generic, .link].first(where: info.draggingSourceOperationMask.contains) ?? [] : []
    }

    override func draggingExited(_ info: NSDraggingInfo?) { endDrop() }
    override func draggingEnded(_ info: NSDraggingInfo) { if settling == nil { endDrop() } }
    override func prepareForDragOperation(_ info: NSDraggingInfo) -> Bool { incoming?.place != nil }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        guard let i = incoming, let place = i.place else { return false }
        window?.makeFirstResponder(self)
        clearDrop()
        switch i.load {
        case .files, .promised:
            if case .promised(let p) = i.load { model.wait(for: p) { [model] in model.place(files: $0, at: place) } } else if case .files(let u) = i.load { model.place(files: u, at: place) }
            // They stay in sight until they are in the project, or turn out to be unreadable.
            settling = Watcher { [weak self] in if let self, self.model.importing == 0 { self.settling = nil; self.endDrop() } }
        case .items(let list):
            // Several clips go in one after another, as one step.
            if i.kind == .clips, list.count > 1 { model.insert(i.clips, at: place, name: "Add \(i.clips.count) Clips") } else if let one = list.first { model.use(one, at: place) }
            endDrop()
        }
        return true
    }

    private func clearDrop() {
        dropPoint = nil
        targets = []
        pane.overlay.clear()
        if model.timeline.guide != nil { model.timeline.guide = nil }
    }

    private func endDrop() {
        guard incoming != nil else { return }
        clearDrop()
        incoming = nil
        pane.preview(nil)
    }

    /// Shows what letting go here would do. False when it would do nothing.
    @discardableResult
    private func aim(_ window: NSPoint, _ f: NSEvent.ModifierFlags) -> Bool {
        guard let i = incoming else { return false }
        dropPoint = (window, f)
        let p = Pointer(convert(window, from: nil), f, pane.sight)
        switch i.kind {
        case .clips: aimClips(i, p)
        case .onClip:
            // On one of the selected clips it goes on all of them that can have it.
            func takes(_ id: ID) -> Bool {
                guard let k = scene.blocks[id]?.clip, !isLocked(k), case .items(let l) = i.load, let one = l.first else { return false }
                return model.goes(one, on: k)
            }
            let id = spot(at: p.p, [.option]).clip.flatMap { takes($0) ? $0 : nil }
            targets = id.map { model.selection.contains($0) ? model.selection.filter(takes).map { .clip($0) } : [.clip($0)] } ?? []
            i.place = id.map { .clip($0) }
        case .captions:
            i.place = .playhead
            pane.overlay.show(tag: [.init(text: "Captions"), .init(text: "each at its own time", color: Theme.text2)], at: pane.overlay.convert(p.p, from: self))
        case .transition:
            let e = nearestEdge(p)
            targets = e.map { [.edge($0)] } ?? []
            i.place = e.map { .edge($0) }
        }
        return i.place != nil
    }

    private func aimClips(_ i: Incoming, _ p: Pointer) {
        let c = model.comp, per = model.timeline.perSecond, whole = i.end, sticks = model.timeline.snapping && !p.command
        let sound = i.clips.allSatisfy { $0.kind == .audio }, title: Bool
        if case .items(let l) = i.load, case .title? = l.first { title = true } else { title = false }
        // With Option it goes into the clip under the pointer, in place of what that plays.
        let under = i.file == nil ? nil : spot(at: p.p, [.option]).clip.flatMap { c.clip($0) }.flatMap { k in !isLocked(k) && (sound ? k.kind == .audio : k.kind == .video || k.kind == .image) ? k : nil }
        if p.option, let k = under {
            if i.place != .clip(k.id) { i.place = .clip(k.id); pane.overlay.clear(); pane.preview(nil) }
            targets = [.clip(k.id)]
            if model.timeline.guide != nil { model.timeline.guide = nil }
            pane.overlay.show(tag: [.init(text: "Replace “\(k.name)”", color: Theme.accentBright, small: true)], at: pane.overlay.convert(p.p, from: self))
            return
        }
        targets = []
        // Sound lies below the main lane, titles above it.
        let over = scene.layout.lane(at: p.y), lane = sound ? min(over, -1) : max(title ? 1 : 0, over)
        if i.clips.isEmpty || c.lane(lane).locked {
            // Files that don't look usable can be let go all the same: then it says what is wrong with them.
            let to: Place? = if case .files = i.load, !c.lane(lane).locked { .lane(lane, c.snapToFrame(max(0, p.time)), .free) } else { nil }
            if i.place != to { i.place = to; pane.overlay.clear(); pane.preview(nil) }
            return
        }
        // The pointer holds them near their start.
        var t = max(0, p.time - 14 / per), hit: SnapTarget?
        let main = Timeline.lane(0, of: c), cuts = [0] + main.map(\.end), cut = cuts.min { abs($0 - t) < abs($1 - t) } ?? 0
        // Near a cut of the main lane they go in between; on the magnetic one always.
        let between = lane == 0 && !main.isEmpty && (c.magnetic || abs(cut - t) * per < 10)
        if sticks, !between, let s = i.snapper.snap([t, t + whole], 8 / per) { t = max(0, t + s.shift); hit = s.target } else { t = c.snapToFrame(t) }
        let g = hit.map { TimelineState.Guide(t: $0.t, label: $0.title) }
        if model.timeline.guide != g { if g != nil { Haptics.tick() }; model.timeline.guide = g }

        // The lanes show how it would be, with the others making room.
        let to = between ? Place.lane(0, cut, .insert) : .lane(lane, t, .free)
        if i.place != to || scene.blocks[i.clips[0].id] == nil {
            i.place = to
            var next = c
            if title { next.clips += model.inOnePiece(i.clips.map { k in var n = k; n.start += t; return n }, from: lane) } else { _ = model.lineUp(i.clips, at: to, in: &next) }
            pane.preview(next, i.media)
        }
        let at = scene.blocks[i.clips[0].id]?.clip.start ?? t
        pane.overlay.show(insertionAt: between ? CGFloat(model.timeline.x(cut)) : nil, rect(cut, 1, scene.layout.top(0), scene.layout.height(0)))
        pane.overlay.show(tag: [.init(text: c.clock(at)), .init(text: c.clock(whole), color: Theme.text2)] + (under == nil ? [] : [.init(text: "\u{2325} replaces", color: Theme.text2, small: true)]), at: pane.overlay.convert(p.p, from: self))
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
