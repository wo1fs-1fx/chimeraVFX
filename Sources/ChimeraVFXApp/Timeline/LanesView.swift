import AppKit
import VFXCore
import VFXRender

/// The lanes with their clips, transitions and keyframe rows. Draws only the part that is visible and changed.
@MainActor
final class LanesView: NSView {
    let model: AppModel
    unowned let pane: TimelinePane
    let strips = Strips()
    let spoken = HeardParts()
    private(set) var picked = PickedKeys()
    /// What the pointer is over.
    var hover: Spot = .none
    /// Shown while something is dragged: where the clips in the hand would lie, and the clips or the cut that a drop would change.
    var ghosts: [Ghost] = [] { didSet { if ghosts != oldValue { needsDisplay = true } } }
    var targets: [Target] = [] { didSet { if targets != oldValue { needsDisplay = true } } }
    var glow = GlowLayers()
    /// Where the pointer was last, while it is over the lanes.
    var lastPointer: Pointer?
    var aims: (revision: Int, playhead: Double, snapper: Snapper)?
    /// What is being dragged over the lanes from elsewhere, and where it was last.
    var incoming: Incoming?
    var dropPoint: (NSPoint, NSEvent.ModifierFlags)?
    /// Waits for dropped files to be read.
    var settling: Watcher?

    struct Ghost: Equatable { var lane: Int; var start: Double; var duration: Double }
    enum Target: Equatable { case clip(ID), edge(TransitionRef) }

    init(_ model: AppModel, _ pane: TimelinePane) {
        self.model = model
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        clipsToBounds = true
        strips.changed = { [weak self] in self?.needsDisplay = true }
        strips.made.changed = { [weak self] id in if let self, let b = self.scene.blocks[id] { self.setNeedsDisplay(self.rect(b)) } }
        strips.made.rests = { model.player.playing }
        registerForDraggedTypes([Dragged.type] + Dragged.files)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("Clips")
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var scene: LaneScene { pane.scene }
    private var state: Sight { pane.sight }

    func keysChanged() { picked = PickedKeys(model.keys); needsDisplay = true }

    // MARK: Geometry

    /// Where a clip is drawn, in this view.
    func rect(_ b: Block) -> CGRect {
        let p = scene.place(b)
        return rect(p.start, b.clip.duration, p.top, p.height)
    }
    func rect(_ start: Double, _ duration: Double, _ top: CGFloat, _ height: CGFloat) -> CGRect {
        let a = Ink.snap(CGFloat(state.x(start))), b = Ink.snap(CGFloat(state.x(start + duration)))
        // A hair of space between neighbors.
        let gap: CGFloat = b - a > 4 ? 1 : 0
        return CGRect(x: a, y: Ink.snap(top - CGFloat(state.top)), width: max(1 / Ink.scale, b - a - gap), height: height)
    }
    /// A transition's place over its cut: below the names, over the pictures.
    func rect(_ w: TransitionWindow) -> CGRect? {
        guard let b = scene.blocks[w.owner] else { return nil }
        let p = scene.place(b), shift = p.start - b.clip.start
        let r = rect(w.start + shift, w.end - w.start, p.top, p.height)
        return ClipPainter.content(r, state.rows)
    }
    func window(_ t: TransitionRef) -> TransitionWindow? { scene.transitions.first { $0.owner == t.clip && $0.atStart == t.atStart } }

    // MARK: Drawing

    /// Draws some clips again, and the keyframe rows they have a part in.
    func redraw(_ list: [Block]) {
        for b in list {
            setNeedsDisplay(rect(b).insetBy(dx: -2, dy: -2))
            if state.opened.contains(b.clip.id), let l = scene.layout.band(b.clip.lane) { setNeedsDisplay(CGRect(x: 0, y: l.y + l.height - CGFloat(state.top), width: bounds.width, height: l.open + 2)) }
        }
    }

    static let mainBand = Theme.hex(0x1E1C26)
    private static let beyond = Theme.hex(0x0F0E13, 0.38)

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let dirty = dirtyRect.intersection(bounds)
        guard !dirty.isEmpty else { return }
        Meter.measure("lanes") { draw(c, dirty) }
    }

    private func draw(_ c: CGContext, _ dirty: CGRect) {
        let top = CGFloat(state.top), size = state.rows, layout = scene.layout, comp = scene.comp
        ground(c, dirty, top, layout, comp)
        let paint = ClipPainter(c: c, scene: scene, strips: strips, size: size, left: state.left, per: state.perSecond, dirty: dirty, view: bounds)
        let rows = RowPainter(c: c, scene: scene, left: state.left, per: state.perSecond, dirty: dirty, view: bounds, picked: picked, hot: hover.key)
        let a = state.time(Double(dirty.minX) - 2), b = state.time(Double(dirty.maxX) + 2)

        for band in layout.bands {
            guard band.y - top < dirty.maxY + 4, band.bottom - top > dirty.minY - 4 else { continue }
            for k in scene.blocks(band.lane, a, b) where !scene.isAway(k) { clip(k, paint) }
            rows.band(band, top: top, opened: state.opened)
        }
        // Lanes that don't exist yet: something is about to be dropped there.
        for l in scene.lanes.keys where layout.band(l) == nil { for k in scene.blocks(l, a, b) where !scene.isAway(k) { clip(k, paint) } }
        for k in scene.gliding { if rect(k).intersects(dirty) { clip(k, paint) } }
        for w in scene.transitions where w.end > a && w.start < b && !scene.inHand(w) { if let r = rect(w), r.intersects(dirty) { paint.transition(w, r, look(w)) } }
        for (b, start) in marked { mark(b, atStart: start, c) }
        for g in ghosts { ghost(g, c, dirty) }
        for t in targets { light(t, c) }
        inHand(c, paint)
        if comp.clips.isEmpty { emptyNote(c) }
    }

    private func ground(_ c: CGContext, _ dirty: CGRect, _ top: CGFloat, _ layout: LaneLayout, _ comp: Comp) {
        c.setFillColor(Theme.canvas.cgColor)
        c.fill(dirty)
        if let m = layout.band(0) {
            c.setFillColor(LanesView.mainBand.cgColor)
            c.fill(CGRect(x: dirty.minX, y: m.y - top - 4, width: dirty.width, height: m.height + 8))
        }
        for b in layout.bands where b.open > 0.5 {
            c.setFillColor(Theme.well.cgColor)
            c.fill(CGRect(x: dirty.minX, y: b.y + b.height - top + 1, width: dirty.width, height: b.open))
        }
        // The marked range, and what lies outside the composition.
        if comp.rangeIn != nil || comp.rangeOut != nil {
            let x0 = CGFloat(state.x(comp.rangeIn ?? 0)), x1 = CGFloat(state.x(comp.rangeOut ?? comp.duration))
            c.setFillColor(Theme.accent.withAlphaComponent(0.055).cgColor)
            c.fill(CGRect(x: x0, y: dirty.minY, width: max(0, x1 - x0), height: dirty.height).intersection(dirty))
        }
        if !comp.clips.isEmpty {
            c.setFillColor(LanesView.beyond.cgColor)
            let end = Ink.snap(CGFloat(state.x(comp.duration)))
            if end < dirty.maxX { c.fill(CGRect(x: end, y: dirty.minY, width: dirty.maxX - end, height: dirty.height).intersection(dirty)) }
            let zero = Ink.snap(CGFloat(state.x(0)))
            if zero > dirty.minX { c.fill(CGRect(x: dirty.minX, y: dirty.minY, width: zero - dirty.minX, height: dirty.height)) }
        }
        // Beats run through all lanes when they aren't too close.
        let beats = scene.beats
        guard beats.count > 1, let first = beats.first, let last = beats.last else { return }
        let room = (last - first) / Double(beats.count - 1) * state.perSecond
        guard room > 9 else { return }
        c.setFillColor(Theme.accent.withAlphaComponent(min(0.13, 0.04 + room / 900)).cgColor)
        for t in beats {
            let x = Ink.snap(CGFloat(state.x(t)))
            if x >= dirty.minX, x <= dirty.maxX { c.fill(CGRect(x: x, y: dirty.minY, width: 1 / Ink.scale, height: dirty.height)) }
        }
    }

    private func clip(_ b: Block, _ paint: ClipPainter, extra: ClipPainter.Look = []) {
        paint.block(b, rect(b), look(b).union(extra), grid: pane.press?.filmStart(b.clip.id).map { CGFloat(state.x($0)) })
    }

    private func look(_ b: Block) -> ClipPainter.Look {
        let k = b.clip, lane = scene.comp.lane(k.lane)
        var l: ClipPainter.Look = []
        if incoming?.clips.contains(where: { $0.id == k.id }) ?? false { l.insert(.selected) }
        if state.selection.contains(k.id) { l.insert(.selected); if state.lead == k.id, state.selection.count > 1 { l.insert(.lead) } }
        if !k.enabled || b.serves != nil || (lane.hidden && k.kind.isVisual) || (k.kind == .audio && lane.muted) { l.insert(.off) } else if k.kind == .audio, k.muted { l.insert(.silent) }
        if hover.clip == k.id { l.insert(.hovered) }
        if state.opened.contains(k.id) { l.insert(.open) }
        return l
    }
    private func look(_ w: TransitionWindow) -> ClipPainter.Look {
        let r = TransitionRef(w.owner, atStart: w.atStart)
        var l: ClipPainter.Look = state.transition == r ? .selected : []
        if hover.transition == r { l.insert(.hovered) }
        return l
    }

    /// The ends of clips that “,” and “.” move: one, or both sides of a cut that rolls.
    var marked: [(block: Block, atStart: Bool)] {
        guard let e = state.edge, let b = scene.blocks[e.clip], !scene.isAway(b) else { return [] }
        let other = e.rolls ? Timeline.neighbor(b.clip, after: !e.atStart, in: scene.comp).flatMap { scene.blocks[$0.id] } : nil
        return [(b, e.atStart)] + (other.map { [($0, !e.atStart)] } ?? [])
    }

    /// A bracket along the outline of a clip.
    private func mark(_ b: Block, atStart: Bool, _ c: CGContext) {
        let r = rect(b), line = r.insetBy(dx: 1.5, dy: 1.5), arm = min(9, r.width / 2)
        c.saveGState()
        c.clip(to: CGRect(x: atStart ? r.minX : r.maxX - arm, y: r.minY, width: arm, height: r.height))
        c.setFillColor(ClipPainter.brightest.cgColor)
        c.setStrokeColor(ClipPainter.brightest.cgColor)
        c.setLineWidth(3)
        if r.width > 4 {
            let round = min(3.5, line.width / 2)
            c.addPath(CGPath(roundedRect: line, cornerWidth: round, cornerHeight: round, transform: nil))
            c.strokePath()
        } else { c.fill(r) }
        c.restoreGState()
    }

    /// Clips that are being dragged float over the others.
    private func inHand(_ c: CGContext, _ paint: ClipPainter) {
        let list = scene.held.keys.compactMap { scene.blocks[$0] }.filter { rect($0).insetBy(dx: -12, dy: -12).intersects(paint.dirty) }
        guard !list.isEmpty else { return }
        let lifted = pane.press?.lifts ?? false
        for b in list.sorted(by: { $0.clip.start < $1.clip.start }) {
            if lifted {
                let r = rect(b)
                c.saveGState()
                if list.count <= 24 { c.setShadow(offset: CGSize(width: 0, height: -5), blur: 12, color: CGColor(gray: 0, alpha: 0.55)) }
                c.setFillColor(b.tint.body.cgColor)
                c.addPath(CGPath(roundedRect: r, cornerWidth: min(5, r.width / 2), cornerHeight: min(5, r.width / 2), transform: nil))
                c.fillPath()
                c.restoreGState()
            }
            clip(b, paint, extra: .held)
        }
    }

    private func ghost(_ g: Ghost, _ c: CGContext, _ dirty: CGRect) {
        let r = rect(g.start, g.duration, scene.layout.top(g.lane), scene.layout.height(g.lane))
        guard r.intersects(dirty) else { return }
        let s = CGPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerWidth: min(4.5, r.width / 2), cornerHeight: min(4.5, r.width / 2), transform: nil)
        c.setFillColor(Theme.accent.withAlphaComponent(0.14).cgColor)
        c.addPath(s)
        c.fillPath()
        c.setStrokeColor(Theme.accent.withAlphaComponent(0.85).cgColor)
        c.setLineWidth(1.5)
        c.setLineDash(phase: 0, lengths: [4, 3])
        c.addPath(s)
        c.strokePath()
        c.setLineDash(phase: 0, lengths: [])
    }

    /// The clip or the cut that a drop would change.
    private func light(_ t: Target, _ c: CGContext) {
        let r: CGRect
        switch t {
        case .clip(let id): guard let b = scene.blocks[id] else { return }; r = rect(b)
        case .edge(let e):
            // Where the transition will lie. Far out it would hardly be seen, so it is at least 12 points wide.
            guard let i = scene.comp.index(e.clip) else { return }
            var next = scene.comp
            let new = Timeline.newTransition(incoming?.transition ?? "", on: next.clips[i], atStart: e.atStart, in: next)
            if e.atStart { next.clips[i].transitionIn = new } else { next.clips[i].transitionOut = new }
            guard let w = Timeline.transitions(next).first(where: { $0.owner == e.clip && $0.atStart == e.atStart }), let q = rect(w) else { return }
            r = q.width < 12 ? CGRect(x: q.midX - 6, y: q.minY, width: 12, height: q.height) : q
        }
        let s = CGPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerWidth: min(5, r.width / 2), cornerHeight: min(5, r.width / 2), transform: nil)
        c.setFillColor(Theme.accentBright.withAlphaComponent(0.28).cgColor)
        c.addPath(s)
        c.fillPath()
        c.setStrokeColor(ClipPainter.brightest.cgColor)
        c.setLineWidth(2)
        c.addPath(s)
        c.strokePath()
    }

    private func emptyNote(_ c: CGContext) {
        guard let m = scene.layout.band(0) else { return }
        let r = CGRect(x: 12, y: m.y - CGFloat(state.top), width: min(560, bounds.width - 24), height: m.height)
        c.setStrokeColor(Theme.edgeHover.withAlphaComponent(0.7).cgColor)
        c.setLineWidth(1)
        c.setLineDash(phase: 0, lengths: [5, 4])
        c.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.strokePath()
        c.setLineDash(phase: 0, lengths: [])
        let l = Ink.line(model.gist.media.isEmpty ? "Drop videos, pictures or music here, or add a text with the buttons above." : "Drag your files here from the library, or double-click them there.", Theme.font(12, 500), Theme.text2)
        Ink.draw(l, at: CGPoint(x: r.minX + 16, y: Ink.snap(r.midY + 4)), width: r.width - 24, ground: LanesView.mainBand, in: c)
    }
}
