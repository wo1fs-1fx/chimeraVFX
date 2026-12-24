import AppKit
import EditCore
import SwiftUI

/// Everything under the viewer: tools, ruler, lanes with their headers, the curve editor, and the navigator at the bottom.
/// It keeps the parts lined up, scrolls and zooms, and leads what is being dragged.
@MainActor
final class TimelinePane: NSView {
    let model: AppModel
    let scene = LaneScene()
    let overlay = TimelineOverlay()
    private(set) lazy var lanes = LanesView(model, self)
    private(set) lazy var ruler = RulerView(model, self)
    private(set) lazy var heads = HeadsView(model, self)
    private lazy var navigator = NavigatorView(model, self)
    private lazy var scroller = LaneScroller(self)
    private let strip: NSView, corner: NSView
    /// Made when it is opened for the first time. While it is closed it isn't in the window, so that it doesn't work along.
    private lazy var curves = CurvePane(model)
    private let divider = CurveDivider()
    private var watchers: [Watcher] = []
    private let mover = Ticker()

    private static let stripHeight: CGFloat = 30, navigatorHeight: CGFloat = 18
    private var state: TimelineState { model.timeline }
    /// What everything here is drawn from.
    private(set) var sight = Sight()

    init(_ model: AppModel) {
        func hosted<V: View>(_ v: V) -> NSView {
            let h = NSHostingView(rootView: v.tint(Theme.accent.ui))
            h.sizingOptions = []
            return h
        }
        self.model = model
        strip = hosted(ToolStrip(model: model))
        corner = hosted(TimeCorner(model: model))
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for v in [lanes, heads, ruler, corner, overlay, scroller, divider, navigator, strip] as [NSView] { addSubview(v) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Timeline")
        divider.drag = { [weak self] y in self?.setCurves(top: y) }
        divider.reset = { [weak self] in Saved.set("curveHeight", nil); self?.needsLayout = true }
        watch()
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }

    // MARK: Following the model

    private func watch() {
        let m = model, t = state
        watchers = [
            Watcher({ _ = (m.revision, m.trail, m.project?.id, t.opened, t.shown, t.rows) }, then: { [weak self] in self?.sync() }),
            Watcher({ _ = (t.left, t.perSecond, t.top) }, then: { [weak self] in self?.moved() }),
            Watcher({ _ = (m.selection, m.lead, m.transition, m.marker, m.edge, t.curves, m.panels.showCurves) }, then: { [weak self] in self?.chosen() }),
            Watcher({ _ = m.keys }, then: { [weak self] in self?.lanes.keysChanged(); self?.heads.keysChanged() }),
            Watcher({ _ = m.player.time }, then: { [weak self] in self?.followPlayhead() }),
            Watcher({ _ = m.player.calm }, then: { [weak self] in self?.heads.refresh() }),
            // Starting to play shows where that is.
            Watcher({ _ = m.player.playing }, then: { [weak self] in if let self, m.player.playing, !(0...t.width).contains(t.x(m.player.time)) { self.turnPage() } }),
            Watcher({ _ = t.guide }, then: { [weak self] in self?.guide = t.guide }),
            Watcher({ _ = m.glowing }, then: { [weak self] in if let self { self.lanes.glow.follow(m.glowing, self.lanes) } }),
            Watcher({ _ = m.files.changes }, then: { [weak self] in self?.lanes.strips.askAgain() }),
            Watcher({ _ = m.files.missing }, then: { [weak self] in self?.scene.gone = m.files.missing; self?.lanes.needsDisplay = true }),
            Watcher({ _ = t.tool }, then: { [weak self] in self?.lanes.toolChanged() }),
            // What the empty timeline says to do next.
            Watcher({ _ = m.gist }, then: { [weak self] in if let self, m.comp.clips.isEmpty { self.lanes.needsDisplay = true } }),
            Watcher({ _ = m.panels.showCurves }, then: { [weak self] in
                let on = m.panels.showCurves
                guard let self, self.divider.isHidden == on else { return }
                self.divider.isHidden = !on
                if on { self.addSubview(self.curves, positioned: .below, relativeTo: self.divider) } else { self.curves.removeFromSuperview() }
                self.needsLayout = true
            }),
            Watcher({ _ = t.renaming }, then: { [weak self] in
                guard let self, let id = t.renaming else { return }
                t.renaming = nil
                self.sync()
                self.lanes.rename(id)
            }),
        ]
    }

    private struct Seen: Equatable { var revision = -1; var project: ID?; var comp = ""; var opened: Set<ID> = []; var shown: Set<String>?; var rows = TimelineState.Rows.medium }
    private var seen = Seen()

    /// Takes in what changed since the last time. Drags call it right after a change, so that everything on screen belongs together.
    func sync() {
        chosen()
        moved()
        let now = Seen(revision: model.revision, project: model.project?.id, comp: model.compID, opened: state.opened, shown: state.shown, rows: state.rows)
        guard now != seen else { return }
        let fresh = now.project != seen.project || now.comp != seen.comp
        seen.revision = now.revision
        // Lanes that show the same way as before.
        let same = seen == now
        seen = now
        sight.opened = now.opened
        sight.shown = now.shown
        sight.rows = now.rows
        let top = sight.top
        Meter.measure("scene") { go(to: scene.update(model, sight, room: lanes.bounds.height, soft: press?.softens ?? true)) }
        if fresh { center() }
        moved()
        heads.refresh()
        if same, sight.top == top, let some = scene.altered {
            lanes.redraw(some.clips)
            // Where clips lie shows here too.
            if some.moved { heads.needsDisplay = true; navigator.changed(); lanes.glow.place(lanes) }
        } else { redraw() }
        animate()
        lanes.lookAgain()
    }

    /// All that is selected.
    struct Chosen: Equatable {
        var clips: Set<ID> = [], lead: ID?, keys: Set<KeyRef> = []
        var transition: TransitionRef?, marker: ID?, edge: ClipEdge?, effect: ID?, mask: ID?
    }
    /// What the timeline shows as selected: what the model says, or what it is going to hear in a moment.
    var selected: Chosen {
        let m = model
        return ahead ?? Chosen(clips: m.selection, lead: m.lead, keys: m.keys, transition: m.transition, marker: m.marker, edge: m.edge, effect: m.effect, mask: m.mask)
    }
    var ahead: Chosen? { didSet { if ahead != oldValue { chosen(); lanes.keysChanged() } } }

    /// Selects something: first it is on the screen here, then `tell` tells the model and with it the rest of the window. A click wants its
    /// answer at once, and with another clip the inspector is busy for two or three frames.
    func choose(_ c: Chosen, playhead: Double? = nil, _ tell: () -> Void) {
        ahead = c
        if let t = playhead { placePlayhead(t) }
        Meter.measure("answer") {
            displayIfNeeded()
            CATransaction.flush()
        }
        tell()
        ahead = nil
    }

    /// Something else is selected, or another curve is open.
    private func chosen() {
        var s = sight
        let c = selected
        s.selection = c.clips
        s.lead = c.lead
        s.transition = c.transition
        s.marker = c.marker
        s.edge = c.edge
        s.curves = model.panels.showCurves ? state.curves : []
        guard s != sight else { return }
        let was = sight
        sight = s
        if s.transition == was.transition, s.edge == was.edge, s.curves == was.curves {
            let turned = s.selection.symmetricDifference(was.selection).union([s.lead, was.lead].compactMap { $0 })
            lanes.redraw(turned.compactMap { scene.blocks[$0] })
        } else { lanes.needsDisplay = true }
        if s.marker != was.marker { ruler.needsDisplay = true }
        if s.edge != was.edge { lanes.lookAgain() }
        heads.refresh()
        navigator.read()
        if NSWorkspace.shared.isVoiceOverEnabled { NSAccessibility.post(element: lanes, notification: .selectedChildrenChanged) }
    }

    /// From top to bottom, as one sees it. (The views lie in another order, for what covers what.)
    override func accessibilityChildren() -> [Any]? {
        var all: [NSView] = [strip, corner, ruler, heads, lanes, scroller]
        if !divider.isHidden { all += [divider, curves] }
        all.append(navigator)
        if let card { all.append(card) }
        return NSAccessibility.unignoredChildren(from: all)
    }

    /// While something is dragged in from elsewhere, the lanes show what letting go would do; nil shows them as they are.
    func preview(_ next: Comp?, _ media: [MediaItem] = []) {
        scene.frozen = next != nil
        go(to: scene.update(model, sight, showing: next, media, room: lanes.bounds.height, soft: true))
        redraw()
        animate()
    }

    /// Where the lanes lie now that there is more or less room for them, or that a drag is over.
    private func arrange(soft: Bool, seeing wanted: ClosedRange<Int>? = nil) { go(to: scene.arrange(sight, room: lanes.bounds.height, soft: soft, seeing: wanted)) }

    /// Scrolls to where the lanes have to be, so that what someone looks at doesn't move.
    private func go(to top: Double) {
        guard top != sight.top else { return }
        state.top = top
        sight.top = top
        place()
    }

    func redraw() {
        lanes.needsDisplay = true
        heads.needsDisplay = true
        ruler.needsDisplay = true
        navigator.changed()
        scroller.follow()
        lanes.glow.place(lanes)
    }

    /// Shows clips and lanes on their way to new places.
    func animate() {
        guard scene.isMoving else { return }
        mover.start(in: self) { [weak self] _ in
            guard let self else { return false }
            let clips = self.scene.gliding, shifting = self.scene.layout != self.scene.goal
            let more = self.scene.advance()
            if shifting {
                self.lanes.needsDisplay = true
                self.heads.needsDisplay = true
                self.scroller.follow()
            } else { self.lanes.redraw(clips) }
            self.lanes.glow.place(self.lanes)
            return more
        }
    }

    /// The main lane in the middle of the view, when not everything fits.
    private func center() {
        let l = scene.goal, h = lanes.bounds.height
        guard let m = l.band(0) else { return }
        go(to: Double((m.y + m.height / 2 - h * 0.6).clamped(0, max(0, l.height - h))))
    }

    /// Takes over where the view was scrolled and zoomed to: at once when it was done here, else by the watcher.
    func moved() {
        let down = sight.top != state.top
        guard down || sight.left != state.left || sight.perSecond != state.perSecond else { return }
        sight.left = state.left
        sight.perSecond = state.perSecond
        sight.top = state.top
        lanes.needsDisplay = true
        ruler.needsDisplay = true
        if down { heads.needsDisplay = true }
        place()
        lanes.lookAgain()
    }

    /// Puts what lies over the lanes and around them where it belongs.
    private func place() {
        navigator.moved()
        scroller.follow()
        placePlayhead(shownTime)
        placeGuide()
        lanes.glow.place(lanes)
    }

    private var guide: TimelineState.Guide? { didSet { placeGuide() } }
    private func placeGuide() {
        guard guide != nil || !overlay.isClear else { return }
        let hand = scene.blocks[sight.lead ?? ""].map { overlay.convert(lanes.rect($0), from: lanes) }
        overlay.show(guide: guide, at: guide.map { CGFloat(sight.x($0.t)) } ?? 0, beside: hand)
    }

    // MARK: The playhead

    private func placePlayhead(_ t: Double) {
        overlay.movePlayhead(to: CGFloat(sight.x(t)))
        navigator.movePlayhead(to: t)
    }

    /// The time the playhead shows.
    private(set) var shownTime = 0.0
    /// The only place that follows the playhead's time as it runs: it moves two layers, nothing is drawn.
    private func followPlayhead() {
        let t = model.player.time, x = state.x(t), before = state.x(shownTime), w = state.width
        placePlayhead(t)
        if state.skim == nil { overlay.skim(at: nil) }
        guard t != shownTime else { return }
        shownTime = t
        guard press == nil, x < 0 || x > w else { return }
        if model.player.playing {
            // When it runs out of the view, not when someone has scrolled away from it.
            if before >= 0, before <= w { turnPage() }
        } else { state.reveal(t, margin: min(120, w / 4)) }
    }

    /// Turns to the page on which playing goes on: from the left edge, or backwards from the right one.
    private func turnPage() { state.left = clampLeft(model.player.time - (model.player.speed < 0 ? state.width - 40 : 40) / state.perSecond) }

    // MARK: Layout

    private var curveHeight: CGFloat { CGFloat(Saved.number("curveHeight", 210)) }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, side = CGFloat(TimelineState.header), top = TimelinePane.stripHeight, rulerHeight = RulerView.height
        strip.frame = CGRect(x: 0, y: 0, width: w, height: top)
        let bottom = h - TimelinePane.navigatorHeight, above = top + rulerHeight
        navigator.frame = CGRect(x: 0, y: bottom, width: w, height: TimelinePane.navigatorHeight)
        var end = bottom
        if !divider.isHidden {
            let c = min(max(110, curveHeight), max(80, bottom - above - 64)).rounded()
            end = bottom - c
            curves.frame = CGRect(x: 0, y: end + 1, width: w, height: c - 1)
            divider.frame = CGRect(x: 0, y: end - 3, width: w, height: 7)
        }
        corner.frame = CGRect(x: 0, y: top, width: side - 1, height: rulerHeight)
        ruler.frame = CGRect(x: side, y: top, width: max(10, w - side), height: rulerHeight)
        heads.frame = CGRect(x: 0, y: above, width: side, height: max(1, end - above))
        lanes.frame = CGRect(x: side, y: above, width: max(10, w - side), height: max(1, end - above))
        overlay.frame = CGRect(x: side, y: top, width: max(10, w - side), height: max(1, end - top))
        scroller.frame = CGRect(x: w - 11, y: above, width: 11, height: max(1, end - above))
        let wide = max(100, Double(w - side))
        if wide != sight.width { sight.width = wide; state.width = wide }
        if let s = window?.backingScaleFactor { Ink.scale = s }
        arrange(soft: false)
        go(to: clampTop(sight.top))
        redraw()
        place()
        // (Not from here: the pointer looks at more than layout may.)
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.lanes.lookAgain() } }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let s = window?.backingScaleFactor { Ink.scale = s; needsLayout = true }
    }

    private func setCurves(top y: CGFloat) {
        Saved.set("curveHeight", Double((bounds.height - TimelinePane.navigatorHeight - y).clamped(110, max(110, bounds.height - 190))))
        needsLayout = true
    }

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.setFillColor(Theme.window.cgColor)
        c.fill(bounds)
    }

    // MARK: Scrolling and zooming

    func clampLeft(_ l: Double) -> Double { l.clamped(state.leftmost, max(state.leftmost, scene.comp.duration - state.width * 0.35 / state.perSecond)) }
    func clampTop(_ t: Double) -> Double { t.clamped(0, max(0, Double(scene.goal.height - lanes.bounds.height))) }

    func zoom(by k: Double, at x: Double) {
        let z = model.zooms
        state.zoom(to: (state.perSecond * k).clamped(z.lowerBound, z.upperBound), at: x)
        state.left = clampLeft(state.left)
        moved()
    }

    func scrollBy(_ dx: Double, _ dy: Double) {
        if dx != 0 { let l = clampLeft(state.left - dx / state.perSecond); if l != state.left { state.left = l } }
        if dy != 0 { let t = clampTop(state.top - dy); if t != state.top { state.top = t } }
        moved()
    }

    private enum Axis { case free, across, down }
    private var axis = Axis.free, travelled = CGPoint.zero

    /// Two fingers or the wheel, over any part of the timeline. `x` is measured from the lanes' left edge.
    func scroll(_ e: NSEvent, at x: Double) {
        let f = e.modifierFlags, fine = e.hasPreciseScrollingDeltas
        var dx = Double(e.scrollingDeltaX), dy = Double(e.scrollingDeltaY)
        if !fine { dx *= 14; dy *= 14 }
        if f.contains(.command) || f.contains(.option) {
            // Fingers still rolling on after a scroll shouldn't turn into a zoom.
            guard e.momentumPhase == [] else { return }
            zoom(by: exp((abs(dy) >= abs(dx) ? dy : dx) * 0.012), at: x)
            return
        }
        let tall = scene.layout.height > lanes.bounds.height + 0.5
        // A plain wheel turns the only way there is something to see.
        if !fine, dx == 0, !tall || f.contains(.shift) { dx = dy; dy = 0 }
        // A finger never moves perfectly straight: the first few points decide for the way that is meant.
        if e.phase.contains(.began) { axis = .free; travelled = .zero }
        if fine, e.phase != [] || e.momentumPhase != [] {
            travelled.x += abs(CGFloat(dx)); travelled.y += abs(CGFloat(dy))
            if axis == .free, travelled.x + travelled.y > 4 { axis = travelled.x > travelled.y * 1.6 ? .across : (travelled.y > travelled.x * 1.6 ? .down : .free) }
            if axis == .across { dy = 0 } else if axis == .down { dx = 0 }
        }
        scrollBy(dx, tall ? dy : 0)
    }

    override func scrollWheel(with e: NSEvent) { scroll(e, at: Double(lanes.convert(e.locationInWindow, from: nil).x)) }
    override func magnify(with e: NSEvent) { zoom(by: exp(Double(e.magnification)), at: Double(lanes.convert(e.locationInWindow, from: nil).x)) }
    /// A double tap with two fingers: closer to the selection, or back to everything.
    override func smartMagnify(with e: NSEvent) {
        let all = max(1, scene.comp.duration), list = model.clips
        if state.width / state.perSecond > all * 0.98, let a = list.map(\.start).min() ?? scene.comp.clips.first?.start, let b = list.map(\.end).max() {
            state.fit(a, b)
        } else { state.fit(0, all) }
    }

    /// Selects what lies on a lane.
    func selectLane(_ l: Int, adding: Bool) {
        let ids = Set(scene.comp.clips.filter { $0.lane == l && !lanes.isLocked($0) }.map(\.id))
        guard !ids.isEmpty else { return }
        if adding { model.select(ids.isSubset(of: model.selection) ? model.selection.subtracting(ids) : model.selection.union(ids)) } else { model.select(ids) }
    }

    // MARK: The marker's card

    private var card: NSView?

    /// Opens the card of a marker under its flag.
    func showCard(_ id: ID) {
        closeCard()
        guard let m = scene.comp.markers.first(where: { $0.id == id }) else { return }
        model.select(marker: id)
        state.reveal(m.t)
        let v = NSHostingView(rootView: MarkerCard(model: model, id: id) { [weak self] in self?.closeCard() }.tint(Theme.accent.ui))
        v.sizingOptions = []
        let size = MarkerCard.size, x = ruler.frame.minX + CGFloat(state.x(m.t))
        v.frame = CGRect(x: (x - 20).clamped(8, max(8, bounds.width - size.width - 8)).rounded(), y: ruler.frame.maxY + 3, width: size.width, height: size.height)
        v.shadow = NSShadow()
        v.wantsLayer = true
        v.layer?.shadowColor = CGColor(gray: 0, alpha: 1)
        v.layer?.shadowOpacity = 0.5
        v.layer?.shadowRadius = 14
        v.layer?.shadowOffset = CGSize(width: 0, height: 6)
        addSubview(v)
        card = v
    }

    func closeCard() {
        guard let c = card else { return }
        card = nil
        // Its field gives up the focus first, so that keys work the timeline again.
        if let r = window?.firstResponder as? NSView, r.isDescendant(of: c) { window?.makeFirstResponder(lanes) }
        c.removeFromSuperview()
    }

    // MARK: Dragging

    /// What is being done with the button down. Nothing it showed ahead of the model outlives it.
    private(set) var press: Hold? { didSet { ahead = nil } }
    /// Past the threshold; and whether it has changed something by now.
    private var dragging = false, changing = false
    private var latest: NSPoint = .zero, flags: NSEvent.ModifierFlags = []
    private let roller = Ticker()

    private func pointer() -> Pointer { Pointer(lanes.convert(latest, from: nil), flags, sight) }
    func pointer(_ e: NSEvent) -> Pointer { Pointer(lanes.convert(e.locationInWindow, from: nil), e.modifierFlags, sight) }

    func start(_ p: Hold?, _ e: NSEvent) {
        press = p
        dragging = false
        changing = false
        latest = e.locationInWindow
        flags = e.modifierFlags
        p?.down()
    }

    func dragged(_ e: NSEvent) {
        latest = e.locationInWindow
        flags = e.modifierFlags
        guard let press else { return }
        if !dragging {
            let p = pointer()
            guard hypot(p.p.x - press.from.p.x, p.p.y - press.from.p.y) >= press.threshold else { return }
            dragging = true
            overlay.skim(at: nil)
            model.giveUp = { [weak self] in self?.giveUp() }
            press.begin()
        }
        carry()
        rollAtEdges()
    }

    /// The next bit of a drag.
    private func carry() {
        guard dragging, let press else { return }
        Meter.measure("drag") { press.move(pointer()) }
        placeGuide()
        guard changing, model.gesture == nil else { changing = model.gesture != nil; return }
        // Something else was changed in between, by an agent for example: what was dragged so far stays, and the rest of it does nothing.
        roller.stop()
        dragging = false
        self.press = nil
        model.giveUp = nil
        model.endGesture()
        finish()
    }

    /// A modifier key was pressed or let go while the pointer rests.
    func flagsMoved(_ f: NSEvent.ModifierFlags) {
        flags = f
        carry()
    }

    func released(_ e: NSEvent) {
        latest = e.locationInWindow
        flags = e.modifierFlags
        roller.stop()
        let p = press, was = dragging
        dragging = false
        model.giveUp = nil
        guard let p else { return }
        if was { p.end(pointer()) } else { p.click(pointer()) }
        press = nil
        finish()
    }

    private func giveUp() {
        roller.stop()
        guard let p = press else { return }
        dragging = false
        press = nil
        model.cancelGesture()
        p.cancel()
        finish()
    }

    /// Everything a drag showed goes away; clips that were in the hand glide to their places.
    private func finish() {
        overlay.clear()
        if state.guide != nil { state.guide = nil }
        lanes.ghosts = []
        model.player.peek(nil)
        sync()
        scene.release()
        scene.frozen = false
        // Lanes that are only there since this drag come into view, with what was put on them.
        let new = model.selection.compactMap { scene.blocks[$0]?.clip.lane }.filter { scene.layout.band($0) == nil }
        arrange(soft: true, seeing: LaneScene.span(new))
        heads.refresh()
        redraw()
        animate()
    }

    /// Near the edges the timeline scrolls by itself, faster the further out the pointer is.
    private func rollAtEdges() {
        guard let press, !press.scrolls.isEmpty else { return }
        func pull(_ v: CGFloat, _ size: CGFloat) -> CGFloat {
            let zone: CGFloat = 26
            if v < zone { return -min(1.6, (zone - v) / zone) }
            return v > size - zone ? min(1.6, (v - size + zone) / zone) : 0
        }
        let step: @MainActor (Double) -> Bool = { [weak self] dt in
            guard let self, self.dragging, let press = self.press else { return false }
            let p = self.lanes.convert(self.latest, from: nil), size = self.lanes.bounds.size
            var x = press.scrolls.contains(.across) ? pull(p.x, size.width) : 0
            let y = press.scrolls.contains(.down) ? pull(p.y, size.height) : 0
            // Nothing before the start to scroll to.
            if x < 0, self.state.left <= self.state.leftmost { x = 0 }
            guard x != 0 || y != 0 else { return false }
            let before = (self.state.left, self.state.top)
            self.scrollBeyond(Double(x * abs(x)) * 900 * dt, Double(y) * 420 * dt)
            if before != (self.state.left, self.state.top) { self.carry() }
            return true
        }
        let p = lanes.convert(latest, from: nil)
        let out = (press.scrolls.contains(.across) && pull(p.x, lanes.bounds.width) != 0) || (press.scrolls.contains(.down) && pull(p.y, lanes.bounds.height) != 0)
        if out { if !roller.isRunning { roller.start(in: self, step) } } else { roller.stop() }
    }

    /// Something from elsewhere is held near an edge. (Drags from outside keep reporting while they rest.)
    func rollForDrop(_ p: CGPoint) {
        let zone: CGFloat = 26, w = lanes.bounds.width, h = lanes.bounds.height
        let dx: CGFloat = p.x < zone && state.left > state.leftmost ? p.x - zone : (p.x > w - zone ? p.x - w + zone : 0)
        let dy: CGFloat = p.y < zone ? p.y - zone : (p.y > h - zone ? p.y - h + zone : 0)
        if dx != 0 || dy != 0 { scrollBeyond(Double(dx) * 0.6, Double(dy) * 0.4) }
    }

    /// While dragging it may go on past the last clip.
    func scrollBeyond(_ dx: Double, _ dy: Double) {
        state.left = max(state.leftmost, state.left + dx / state.perSecond)
        state.top = clampTop(state.top + dy)
        moved()
    }
}

/// The line over the curve editor: drag it to give the curves more room, double-click it for the usual height.
@MainActor
final class CurveDivider: NSView {
    var drag: (CGFloat) -> Void = { _ in }
    var reset: () -> Void = {}
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel("Height of the Curve Editor")
    }
    override func accessibilityPerformIncrement() -> Bool { drag(frame.midY - 20); return true }
    override func accessibilityPerformDecrement() -> Bool { drag(frame.midY + 20); return true }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override func draw(_ dirty: NSRect) { Theme.void.setFill(); NSRect(x: 0, y: 3, width: bounds.width, height: 1).fill() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { reset() } }
    override func mouseDragged(with e: NSEvent) { if let s = superview { drag(s.convert(e.locationInWindow, from: nil).y) } }
}

/// How far down the lanes are scrolled: a thin bar that shows while there is something to scroll and the pointer is near, or it moves.
@MainActor
final class LaneScroller: NSView {
    private unowned let pane: TimelinePane
    private let bar = CALayer()
    private var over = false, grab: CGFloat?
    private var hiding: DispatchWorkItem?
    private var lastTop = 0.0

    init(_ pane: TimelinePane) {
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        bar.backgroundColor = Theme.text2.cgColor
        bar.opacity = 0
        bar.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        layer?.addSublayer(bar)
        setAccessibilityRole(.scrollBar)
        setAccessibilityOrientation(.vertical)
        setAccessibilityLabel("Lanes in View")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }

    private var content: CGFloat { pane.scene.layout.height }
    private var scrolls: Bool { content > bounds.height + 0.5 }
    override func hitTest(_ p: NSPoint) -> NSView? { scrolls ? super.hitTest(p) : nil }

    private var thumb: CGRect {
        let h = bounds.height - 4, size = max(24, h * bounds.height / max(1, content)), room = max(1, content - bounds.height)
        return CGRect(x: over || grab != nil ? 2 : 4, y: 2 + (h - size) * CGFloat(pane.sight.top) / room, width: over || grab != nil ? 7 : 5, height: size)
    }

    func follow() {
        guard scrolls else { bar.opacity = 0; return }
        bar.frame = thumb
        bar.cornerRadius = bar.frame.width / 2
        let top = pane.sight.top
        if abs(top - lastTop) > 0.5 { lastTop = top; show() }
    }

    private func show() {
        bar.opacity = over || grab != nil ? 0.75 : 0.5
        hiding?.cancel()
        guard !over, grab == nil else { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.bar.opacity = 0 } }
        hiding = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: w)
    }

    override func mouseEntered(with e: NSEvent) { over = true; follow(); if scrolls { show() } }
    override func mouseExited(with e: NSEvent) { over = false; follow(); if scrolls { show() } }
    override func mouseDown(with e: NSEvent) {
        let y = convert(e.locationInWindow, from: nil).y, t = thumb
        grab = t.contains(CGPoint(x: t.midX, y: y)) ? y - t.minY : t.height / 2
        mouseDragged(with: e)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let grab else { return }
        let y = convert(e.locationInWindow, from: nil).y - grab - 2, t = thumb, room = max(1, bounds.height - 4 - t.height)
        pane.model.timeline.top = pane.clampTop(Double(y / room * (content - bounds.height)))
        pane.moved()
        follow()
    }
    override func mouseUp(with e: NSEvent) { grab = nil; follow(); show() }
    override func scrollWheel(with e: NSEvent) { pane.scrollWheel(with: e) }

    override func isAccessibilityElement() -> Bool { scrolls }
    override func accessibilityValue() -> Any? { pane.sight.top / Double(max(1, content - bounds.height)) }
    override func accessibilityPerformIncrement() -> Bool { pane.scrollBy(0, -Double(bounds.height) * 0.8); return true }
    override func accessibilityPerformDecrement() -> Bool { pane.scrollBy(0, Double(bounds.height) * 0.8); return true }
}
