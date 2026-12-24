import AppKit
import AVFoundation
import EditCore
import EditRender

/// The picture, and over it everything that can be taken hold of. This view finds out what the pointer means and shows what is going
/// on; the kinds of handles (`BoxHandles`, `PathHandles`, `MaskHandles`…) know their own looks and movements.
@MainActor
final class ViewerView: NSView, KeyTaker {
    let model: AppModel
    private let glass = StageGlass()
    private var watchers: [Watcher] = []

    /// Where the frame lies in this view.
    private(set) var map = StageMap()
    /// What the bars around the picture have to know.
    let look = StageLook()
    /// The pointer, while it is over the view, and the keys that were held when it was last looked at.
    private(set) var pointer: ViewPoint? { didSet { model.viewer.isPointedAt = pointer != nil } }
    private(set) var held: NSEvent.ModifierFlags = []
    /// The handle under the pointer, and otherwise the clip.
    private(set) var grip: StageGrip?
    private(set) var over: ID?

    private var press: (grip: StageGrip?, where: StagePress)?
    private var drag: StageDrag?
    var isDragging: Bool { drag != nil }
    /// The last place a click picked a clip: another one there picks the clip below.
    private var picked: ViewPoint?
    /// Going on to the clip below, once it is clear that no double-click was meant.
    private var below: DispatchWorkItem?

    // What a drag has to say. Set by the handles, gone when the button goes up.
    var note: String?
    var guides: [StageGuide] = []
    var dragCursor: NSCursor?

    /// The clips as VoiceOver finds them.
    var parts: [StagePart] = []

    private(set) lazy var box = BoxHandles(self)
    private(set) lazy var paths = PathHandles(self)
    private(set) lazy var masks = MaskHandles(self)
    private(set) lazy var spots = SpotHandles(self)
    private(set) lazy var crop = CropHandles(self)
    private(set) lazy var follows = FollowHandles(self)
    private(set) lazy var form = FormTool(self)
    private(set) lazy var pen = PenTool(self)
    private(set) lazy var writer = TextTool(self)
    private(set) lazy var typing = TypingHandles(self)
    private(set) lazy var loupe = Loupe(self)

    /// What is being dragged over the picture, and what a drop would do here.
    var goods: StageGoods?
    var drop: StageDrop?

    init(_ model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.void.cgColor
        layer?.addSublayer(model.player.screen.layer)
        layer?.addSublayer(glass.layer)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Picture")
        registerForDraggedTypes([Dragged.type] + Dragged.files)
        watchers = [
            Watcher { [weak self] in
                guard let self else { return }
                _ = (self.model.viewer.zoom, self.model.viewer.pan, self.model.viewer.fullScreen, self.model.gist.width, self.model.gist.height)
                self.place()
            },
            Watcher { [weak self] in
                guard let self else { return }
                let m = self.model, v = m.viewer
                _ = (m.revision, m.compID, m.selection, m.lead, m.keys, m.effect, m.mask)
                _ = (v.tool, v.cuts, v.handles, v.guides, v.grid, v.fullScreen, v.typing, v.shaping, v.picking, v.following, m.timeline.tool)
                // While playing and trying out there are no handles, so nothing has to follow the playhead.
                if !m.player.playing, !m.player.trying { _ = (m.player.calm, m.player.peeking, m.player.looking) }
                self.changed()
            },
            Watcher { [weak self] in
                guard let m = self?.model else { return }
                let on = m.viewer.checker
                if m.player.screen.checker != on { m.player.screen.checker = on; m.player.refresh() }
            },
            Watcher { [weak self] in self?.tell() },
            Watcher { [weak self] in if let self { self.show(film: self.model.viewer.film) } },
            // Others ask for typing and cropping too: the inspector, the menus.
            Watcher { [weak self] in
                guard let self else { return }
                let m = self.model
                _ = (m.viewer.typing, m.viewer.tool, m.viewer.picking, m.selection, m.revision, m.compID, m.player.playing, m.player.trying)
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.follow() } }
            },
        ]
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    /// (While something is typed, clicks leave the focus with the text.)
    override var acceptsFirstResponder: Bool { typing.clip == nil }

    /// Tells the bars what is different for them.
    private func tell() {
        let m = model, c = m.comp, open = m.project != nil, length = StageClock.show(c.duration, m.viewer.clock, c.rate), hint = hint
        let maskable = maskable, some = m.compared
        let affected = some.contains { $0.effects.contains(where: \.enabled) } ? (m.selection.isEmpty ? "everything" : some.count == 1 ? "the selected clip" : "the selected clips") : nil
        if look.isOpen != open { look.isOpen = open }
        if look.length != length { look.length = length }
        if look.hint != hint { look.hint = hint }
        if look.maskable != maskable { look.maskable = maskable }
        if look.affected != affected { look.affected = affected }
    }

    /// A file of the library plays where the picture is.
    private var film: AVPlayerLayer?
    private func show(film p: AVPlayer?) {
        film?.removeFromSuperlayer()
        film = p.map { AVPlayerLayer(player: $0) }
        guard let film else { return }
        film.backgroundColor = .black
        film.frame = map.frame
        layer?.insertSublayer(film, below: glass.layer)
    }

    /// Brings the tools in line with what the rest of the app says.
    private func follow() {
        let v = model.viewer
        if v.tool != .select {
            // A tool works on a picture that stands still, and takes the place of the timeline's hand and magnifier.
            if model.player.playing { model.player.pause() }
            if model.timeline.tool == .hand || model.timeline.tool == .zoom { model.timeline.tool = .select }
            if v.tool == .crop, !crop.isUseful(scene) { v.tool = .select; model.say("Select a video or a picture to crop it.") }
            if v.tool == .follow, !(v.following.map(model.isThere) ?? false) { v.tool = .select }
        }
        typing.follow()
        crop.follow()
        loupe.follow()
        if model.viewer.tool != .pen, pen.isDrawing { pen.finish() }
        if let id = masks.shaping, model.selection != [id] { masks.shaping = nil }
        if let p = pointer, drag == nil { look(at: p, NSEvent.modifierFlags) }
    }

    // MARK: Where the picture lies

    override func layout() { super.layout(); place() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); place() }

    /// The largest size at which the whole frame shows, with a little air around it (not when there is only the picture).
    var fit: Double {
        let c = model.comp, air = model.viewer.fullScreen ? (0.0, 0.0) : (36, 32)
        return max(0.001, min((Double(bounds.width) - air.0) / Double(max(1, c.width)), (Double(bounds.height) - air.1) / Double(max(1, c.height))))
    }

    private func place() {
        let c = model.comp, k = Double(window?.backingScaleFactor ?? 2), screen = model.player.screen
        guard bounds.width > 20, bounds.height > 20, c.width > 0 else { return }
        let z = model.viewer.zoom ?? fit, w = (Double(c.width) * z * k).rounded() / k, h = (Double(c.height) * z * k).rounded() / k
        let pan = model.viewer.zoom == nil ? .zero : model.viewer.pan
        let x = ((Double(bounds.midX) + pan.x - w / 2) * k).rounded() / k, y = ((Double(bounds.midY) + pan.y - h / 2) * k).rounded() / k
        map = StageMap(frame: CGRect(x: x, y: y, width: w, height: h), size: Vec2(Double(c.width), Double(c.height)))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [screen.layer, glass.layer] { l.frame = bounds; l.contentsScale = k }
        film?.frame = map.frame
        CATransaction.commit()
        screen.place(CGRect(x: x * k, y: y * k, width: w * k, height: h * k), in: CGSize(width: Double(bounds.width) * k, height: Double(bounds.height) * k), pixelated: z * k >= 3)
        model.player.density = z * k
        let p = Int(percent.rounded()), fits = model.viewer.zoom == nil
        if look.percent != p { look.percent = p }
        if look.fits != fits { look.fits = fits }
        changed()
    }

    // MARK: What is there now

    private var known: StageScene?
    var scene: StageScene {
        if let s = known { return s }
        let s = StageScene(model, map)
        known = s
        return s
    }

    /// The scene after a change made this very moment: clicks and keys start from this, watchers tell of changes a little later.
    var freshScene: StageScene { known = nil; return scene }

    /// Something is different: work everything out anew and draw.
    func changed() {
        known = nil
        redraw()
    }

    /// A drag that moves the selection: its handles would only be in the way.
    private(set) var isMoving = false
    /// Handles can be hidden, but not what a tool needs. While playing there is only the picture, and while something is tried out
    /// or looked through in the library.
    private var showsHandles: Bool {
        guard model.project != nil, !model.player.playing, model.player.looking == nil, model.viewer.film == nil else { return false }
        if model.viewer.picking || typing.clip != nil { return true }
        // (The crop tool tries out the clip as a whole, and its frame belongs to that.)
        return (!model.player.trying || crop.bare != nil) && !model.viewer.fullScreen && (model.viewer.handles || model.viewer.tool != .select)
    }

    /// The kinds of handles that count now. The first ones lie on top and are asked first.
    func active(_ s: StageScene) -> [StageHandles] {
        if model.viewer.picking { return [loupe] }
        if typing.clip != nil { return [typing] }
        switch model.viewer.tool {
        case .select: return masks.isActive(s) ? [spots, paths, masks] : [spots, masks, paths, box]
        case .crop: return [crop]
        case .follow: return [follows]
        case .rectangle, .ellipse: return [form]
        case .pen: return pen.isDrawing ? [pen] : [masks, pen]
        case .text: return [writer]
        }
    }

    /// Sticking to things is on, unless ⌘ is held.
    func snaps(_ f: NSEvent.ModifierFlags) -> Bool { model.viewer.snapping != f.contains(.command) }

    private var strokes = 0
    /// A name for the next drag, so all its changes are one undo step.
    func gesture(_ what: String) -> String { strokes += 1; return "viewer \(what) \(strokes)" }

    // MARK: Drawing

    private var waiting = false
    func redraw() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { Meter.measure("viewer handles") { self?.paint() } } }
    }

    private func paint() {
        waiting = false
        guard bounds.width > 20, bounds.height > 20 else { return }
        var ink = StageInk(k: Double(window?.backingScaleFactor ?? 2), size: bounds.size)
        aids(&ink)
        // (What is dragged in from outside has the picture to itself.)
        if showsHandles, drop == nil {
            let s = scene
            if let id = over, drag == nil, !model.selection.contains(id), let k = s.comp.clip(id), let r = Rig(k, s.e, time: s.time), !covers(r, s), let c = r.corners?.map(map.view) {
                // (An outline around all of the picture says nothing.)
                ink.path(c, closed: true, StageInk.accent, width: 1, rim: 0.4, ends: .square)
            }
            for h in active(s).reversed() { h.draw(&ink, s) }
            if let b = band {
                let c = StageBox(b.0, b.1).corners.map(map.view)
                ink.area(c, StageInk.color(Theme.accent, 0.1))
                ink.path(c, closed: true, StageInk.accent, width: 0.5, ends: .square)
            }
        }
        lines(&ink, guides)
        drop?.draw(&ink, scene)
        if let t = note, let p = pointer { ink.word(t, .value, at: p + ViewPoint(16, 20), hang: (0, 0)) }
        glass.show(ink)
    }

    /// Safe areas, the grid and the middle.
    private func aids(_ ink: inout StageInk) {
        let v = model.viewer, size = map.size, half = size * 0.5
        guard model.project != nil, v.guides || v.grid else { return }
        let light = StageInk.color(.white, 0.42), soft = StageInk.color(.white, 0.2)
        if v.grid {
            for i in 0...1 { for at in StageSnap.grid(size, i) {
                let a = i == 0 ? Vec2(at, -half.y) : Vec2(-half.x, at), b = i == 0 ? Vec2(at, half.y) : Vec2(half.x, at)
                ink.line(map.view(a), map.view(b), soft, width: 0.5, rim: 0.12)
            } }
        }
        if v.guides {
            for (k, dash) in [(StageSnap.action, nil), (StageSnap.title, (on: 6.0, off: 4.0))] as [(Double, (on: Double, off: Double)?)] {
                let c = StageBox(half * -k, half * k).corners.map(map.view)
                for i in 0..<4 { ink.line(c[i], c[(i + 1) % 4], light, width: 0.5, rim: 0.3, dash: dash) }
            }
            let c = map.view(.zero)
            ink.line(c - ViewPoint(9, 0), c + ViewPoint(9, 0), light, width: 0.5, rim: 0.3)
            ink.line(c - ViewPoint(0, 9), c + ViewPoint(0, 9), light, width: 0.5, rim: 0.3)
        }
    }

    /// What a thing sticks to.
    func lines(_ ink: inout StageInk, _ list: [StageGuide]) {
        guard !list.isEmpty else { return }
        ink.raise()
        for g in list {
            let a = map.view(g.a), b = map.view(g.b), upright = abs(b.y - a.y) >= abs(b.x - a.x)
            if (b - a).length < 0.5 { ink.dot(a, 11, StageInk.none, edge: StageInk.bright, border: 1.5); continue }
            ink.line(a, b, StageInk.bright, width: 0.5, rim: 0.5)
            if g.isGap {
                let d = (b - a).unit.across * 4
                ink.line(a - d, a + d, StageInk.bright, width: 0.5); ink.line(b - d, b + d, StageInk.bright, width: 0.5)
            }
            if let n = g.distance, (b - a).length > 8 {
                ink.word("\(Int(n.rounded()))", .guide, at: (a + b) * 0.5 + (upright ? ViewPoint(6, 0) : ViewPoint(0, 6)), hang: upright ? (0, 0.5) : (0.5, 0))
            }
            if let n = g.name {
                let start = ViewPoint(a.x.clamped(4, Double(bounds.width) - 4), a.y.clamped(4, Double(bounds.height) - 4)), way = (b - a).unit
                ink.word(n.count > 22 ? n.prefix(21) + "…" : n, .guide, at: start + way * 5, hang: upright ? (0.5, way.y > 0 ? 0 : 1) : (way.x > 0 ? 0 : 1, 0.5))
            }
        }
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    private func point(_ e: NSEvent) -> ViewPoint { ViewPoint(convert(e.locationInWindow, from: nil)) }

    override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseExited(with e: NSEvent) {
        guard drag == nil else { return }
        pointer = nil; grip = nil; over = nil
        if box.onAnchor { box.onAnchor = false; tell() }
        redraw()
    }
    override func cursorUpdate(with e: NSEvent) { cursor.set() }
    /// Giving the Mac a pointer costs more than all the rest of a movement: only when it is another one.
    private func showCursor() { let c = cursor; if NSCursor.current !== c { c.set() } }
    override func mouseMoved(with e: NSEvent) { Meter.measure("viewer pointer") { look(at: point(e), e.modifierFlags) } }
    override func flagsChanged(with e: NSEvent) {
        if let d = drag, let p = pointer { d.move(map.stage(p), e.modifierFlags); changed(); showCursor() } else if let p = pointer { look(at: p, e.modifierFlags) }
        super.flagsChanged(with: e)
    }

    /// Finds what is under the pointer.
    private func look(at p: ViewPoint, _ flags: NSEvent.ModifierFlags) {
        pointer = p; held = flags
        let was = (grip?.id, over), on = box.onAnchor
        box.onAnchor = false
        grip = grip(at: p, flags)
        if box.onAnchor != on { tell() }
        over = grip == nil && picks && showsHandles && !masks.isActive(scene) ? scene.hits(map.stage(p)).first : nil
        if was != (grip?.id, over) || grip?.follows ?? false { redraw() }
        showCursor()
    }

    private var cursor: NSCursor { dragCursor ?? drag?.cursor ?? press?.grip?.cursor ?? grip?.cursor ?? .arrow }

    /// A click takes a clip (and not, for instance, draws a shape).
    private var picks: Bool { model.viewer.tool == .select && !model.viewer.picking && typing.clip == nil && model.timeline.tool != .hand && model.timeline.tool != .zoom }

    private func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags) -> StageGrip? {
        guard model.project != nil else { return nil }
        if model.timeline.tool == .hand { return StageGrip(id: "hand", cursor: .openHand, quick: true, drag: { [weak self] in self?.pan($0) }) }
        if model.timeline.tool == .zoom { return StageGrip(id: "zoom", cursor: flags.contains(.option) ? .zoomedOut : .zoomedIn, click: { [weak self] q in self?.zoom(by: q.flags.contains(.option) ? 0.5 : 2, at: q.point) }) }
        guard showsHandles else { return nil }
        let s = scene
        for h in active(s) { if let g = h.grip(at: p, flags, s) { return g } }
        return nil
    }

    // MARK: Clicks and drags

    override func mouseDown(with e: NSEvent) {
        if typing.clip == nil { window?.makeFirstResponder(self) }
        let p = point(e)
        below?.cancel(); below = nil
        // (Left over when the end of a drag got lost, as when the Mac put a dialog in front.)
        drag = nil
        known = nil
        look(at: p, e.modifierFlags)
        let w = StagePress(at: map.stage(p), point: p, flags: e.modifierFlags, count: e.clickCount)
        press = (grip, w)
        if grip?.quick ?? false { begin() }
    }

    override func mouseDragged(with e: NSEvent) {
        guard let q = press else { return }
        pointer = point(e)
        if drag == nil {
            guard let p = pointer, (p - q.where.point).length > 3 else { return }
            begin()
        }
        guard let d = drag, let p = pointer else { return }
        Meter.measure("viewer drag") { d.move(map.stage(p), e.modifierFlags) }
        changed()
        showCursor()
    }

    private func begin() {
        guard let q = press else { return }
        let s = scene
        over = nil
        if let g = q.grip { drag = g.drag?(q.where) } else if picks, showsHandles { drag = take(q.where, s) }
        if drag == nil { press = nil }
        changed()
    }

    /// A drag that starts on no handle: moves what is under the pointer, or draws a frame around clips to select them.
    private func take(_ q: StagePress, _ s: StageScene) -> StageDrag? {
        if let d = masks.marquee(q, s) { return d }
        let hits = s.hits(q.at)
        if hits.contains(where: { model.selection.contains($0) }) || s.onSelected(q.point) {
            isMoving = true
            return q.flags.contains(.option) ? copies(q, s) : box.move(q, s)
        }
        // What fills the whole frame is the background until it is selected: a drag there must not move it by accident.
        if let id = hits.first, let k = s.comp.clip(id), let r = Rig(k, s.e, time: s.time), !covers(r, s) {
            model.select(id, extending: q.flags.contains(.shift))
            changed()
            isMoving = true
            return box.move(q, scene)
        }
        return marquee(q, s)
    }

    /// Moves what is selected, for a drag that starts on something else that lies on it.
    func moveSelected(_ q: StagePress) -> StageDrag? {
        isMoving = true
        dragCursor = .arrow
        return box.move(q, scene)
    }

    /// Option-drag: the clips stay where they are, copies of them move, above them on the timeline.
    private func copies(_ q: StagePress, _ s: StageScene) -> StageDrag? {
        let list = s.movable.map(\.clip), g = gesture("copy")
        guard !list.isEmpty else { return box.move(q, s) }
        model.insertCopies(list, name: list.count == 1 ? "Duplicate Clip" : "Duplicate Clips", gesture: g, above: true)
        return box.move(q, freshScene, making: g)
    }

    private func covers(_ r: Rig, _ s: StageScene) -> Bool {
        StageBox(s.comp.size * -0.5, s.comp.size * 0.5).corners.allSatisfy { c in r.picture.under(c).map { $0.x >= r.low.x - 1 && $0.x <= r.high.x + 1 && $0.y >= r.low.y - 1 && $0.y <= r.high.y + 1 } ?? false }
    }

    var band: (Vec2, Vec2)?
    private func marquee(_ q: StagePress, _ s: StageScene) -> StageDrag? {
        let before = q.flags.contains(.shift) ? model.selection : [], live = s.comp.clips.filter { $0.contains(s.time) && $0.enabled && $0.kind != .adjustment && !s.isLocked($0) && !s.comp.lane($0.lane).hidden }
        let boxes = live.compactMap { k in Rig(k, s.e, time: s.time).flatMap { r in covers(r, s) ? nil : r.corners.flatMap { StageBox($0) } }.map { (k.id, $0) } }
        return StageDrag(move: { [weak self] to, _ in
            guard let self, let b = StageBox([q.at, to]) else { return }
            self.band = (b.low, b.high)
            let ids = before.union(boxes.filter { $0.1.low.x < b.high.x && $0.1.high.x > b.low.x && $0.1.low.y < b.high.y && $0.1.high.y > b.low.y }.map(\.0))
            if ids != self.model.selection { self.model.select(ids) }
        }, end: { [weak self] in self?.band = nil }, cancel: { [weak self] in self?.band = nil })
    }

    override func mouseUp(with e: NSEvent) {
        let q = press
        let was = drag
        press = nil
        drag = nil
        if let was { was.end(); finish(); return }
        guard let q, (point(e) - q.where.point).length <= 3 else { finish(); return }
        // A click on the moving picture stops it; with nothing else around it is the play button.
        if model.player.playing || (model.viewer.fullScreen && picks), q.grip == nil { if q.where.count == 1 { model.player.toggle() } } else if let c = q.grip?.click { c(q.where) } else if picks, showsHandles { click(q.where) } else if model.viewer.tool == .crop, q.grip == nil {
            // Beside the crop: goes on with the clip there, or ends it.
            if let id = scene.hits(q.where.at).first(where: { crop.takes($0, scene) }) { model.select(id) } else { model.viewer.tool = .select }
        }
        finish()
    }

    private func finish() {
        isMoving = false
        // (Clicks between the letters don't end what is being typed.)
        if typing.clip == nil { model.endGesture() }
        note = nil; guides = []; dragCursor = nil
        changed()
        // A drag may end anywhere, and beside the view the pointer means nothing here.
        if let p = pointer, bounds.contains(p.cg) { look(at: p, NSEvent.modifierFlags) } else { pointer = nil; grip = nil; over = nil }
    }

    /// Selects the front clip under the pointer; again at the same place, the one below it.
    private func click(_ q: StagePress) {
        let s = scene, hits = s.hits(q.at)
        if q.count == 2 { open(hits); return }
        guard q.count == 1 else { return }
        // Beside the mask: the whole clip again, then whatever was clicked.
        if masks.isActive(s) { while masks.leave() {}; if hits.contains(where: { $0 == model.lead }) { return } }
        if q.flags.adds { if let id = hits.first { model.select(id, extending: true) }; return }
        let again = picked.map { ($0 - q.point).length < 4 } ?? false
        picked = q.point
        guard !hits.isEmpty else { model.clearSelection(); return }
        guard again, let l = model.lead, let i = hits.firstIndex(of: l), model.selection.count == 1 else { model.select(hits[0]); return }
        let next = hits[(i + 1) % hits.count]
        guard opens(l) else { model.select(next); return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let m = self?.model, m.selection == [l] { m.select(next) } } }
        below = w
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: w)
    }

    /// A double-click on this clip does something.
    private func opens(_ id: ID) -> Bool { model.comp.clip(id).map { $0.kind == .text || $0.kind == .comp || ($0.kind == .shape && $0.prop("shape").value.text == "path") } ?? false }

    /// A double click: text can be typed, a nested composition opens.
    private func open(_ hits: [ID]) {
        guard let id = model.lead.flatMap({ hits.contains($0) ? $0 : nil }) ?? hits.first, let k = model.comp.clip(id) else { return }
        // (All of a text is selected then: most write another one. The next click puts the cursor between the letters.)
        if k.kind == .text { typing.write(in: id, at: nil) } else if k.kind == .comp, let c = k.comp { model.enter(c) } else if k.kind == .shape, k.prop("shape").value.text == "path" { openPoints(k) }
    }

    /// Shows the points of a drawn shape. When there are none yet, they are drawn.
    func openPoints(_ k: Clip) {
        model.select(k.id)
        if k.isBlankShape { model.viewer.tool = .pen } else { masks.shaping = k.id }
    }

    // MARK: Keys

    /// Escape gives a drag up, other keys wait until it is over; the handles have keys of their own.
    func take(_ e: NSEvent) -> Bool {
        if let d = drag {
            guard e.keyCode == 53 else { return true }
            d.cancel()
            drag = nil; press = nil
            model.cancelGesture()
            finish()
            return true
        }
        guard showsHandles else { return false }
        for h in active(freshScene) where h.key(e) { changed(); return true }
        return false
    }

    /// All points, while those of an outline are worked on.
    func selectEverything() -> Bool { showsHandles && masks.pickAll() }

    /// ⌘ and the arrows move what is selected by a pixel, with Shift by ten: wherever the focus is, except while something is typed.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .shift, .option, .control])
        guard !(window?.firstResponder is NSText), !model.selection.isEmpty, drag == nil, f == .command || f == [.command, .shift], picks, showsHandles else { return super.performKeyEquivalent(with: e) }
        let far = f.contains(.shift) ? 10.0 : 1, way: Vec2
        switch e.keyCode {
        case 123: way = Vec2(-far, 0)
        case 124: way = Vec2(far, 0)
        case 125: way = Vec2(0, far)
        case 126: way = Vec2(0, -far)
        default: return super.performKeyEquivalent(with: e)
        }
        let s = freshScene
        if !masks.nudge(way) { box.nudge(way, s) }
        changed()
        return true
    }

    // MARK: Zooming and panning

    static let steps = [25.0, 50, 75, 100, 150, 200, 400]
    /// How large the picture shows: at 100 % each of its pixels is one of the display's.
    var percent: Double { map.zoom * Double(window?.backingScaleFactor ?? 2) * 100 }
    func show(percent p: Double) { zoom(to: p / 100 / Double(window?.backingScaleFactor ?? 2), at: ViewPoint(Double(bounds.midX), Double(bounds.midY))) }

    /// Zooms around a point of the view, which stays where it is.
    func zoom(by k: Double, at p: ViewPoint) { zoom(to: map.zoom * k, at: p) }
    func zoom(to z: Double, at p: ViewPoint) {
        let under = map.stage(p), scale = Double(window?.backingScaleFactor ?? 2), new = z.clamped(0.02, 32 / scale * 2)
        let pan = Vec2(p.x - Double(bounds.midX) - under.x * new, p.y - Double(bounds.midY) - under.y * new)
        model.viewer.zoom = new
        model.viewer.pan = kept(pan, new)
    }

    /// Steps back far enough to show the whole frame and something that lies beside it.
    func show(_ b: StageBox) {
        let half = map.size * 0.5
        guard let all = StageBox([half * -1, half, b.low, b.high]) else { return }
        let z = max(0.02, min((Double(bounds.width) - 72) / all.size.x, (Double(bounds.height) - 64) / all.size.y))
        model.viewer.zoom = z
        model.viewer.pan = kept(all.middle * -z, z)
    }

    /// Keeps a part of the picture in sight.
    private func kept(_ pan: Vec2, _ z: Double) -> Vec2 {
        let c = model.comp, w = (Double(c.width) * z + Double(bounds.width)) / 2 - 60, h = (Double(c.height) * z + Double(bounds.height)) / 2 - 60
        return Vec2(pan.x.clamped(-max(0, w), max(0, w)), pan.y.clamped(-max(0, h), max(0, h)))
    }

    private func pan(_ q: StagePress) -> StageDrag? {
        let from = model.viewer.zoom == nil ? .zero : model.viewer.pan, start = q.point
        model.viewer.zoom = map.zoom
        return StageDrag(move: { [weak self] _, _ in
            guard let self, let p = self.pointer else { return }
            self.model.viewer.pan = self.kept(from + Vec2(p.x - start.x, p.y - start.y), self.map.zoom)
        }, cursor: .closedHand)
    }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) {
            let d = e.hasPreciseScrollingDeltas ? Double(e.scrollingDeltaY) * 0.01 : Double(e.scrollingDeltaY) * 0.1
            zoom(by: exp(d.clamped(-0.5, 0.5)), at: point(e))
            return
        }
        // A picture that fits stays put: there is nothing to scroll to.
        guard let z = model.viewer.zoom else { return }
        let k = e.hasPreciseScrollingDeltas ? 1.0 : 12
        model.viewer.pan = kept(model.viewer.pan + Vec2(Double(e.scrollingDeltaX) * k, Double(e.scrollingDeltaY) * k), z)
    }

    override func magnify(with e: NSEvent) { zoom(by: 1 + Double(e.magnification), at: point(e)) }
    /// A double tap with two fingers: closer, or back to the whole picture.
    override func smartMagnify(with e: NSEvent) { if model.viewer.zoom == nil { zoom(by: 2.5, at: point(e)) } else { fitView() } }
    func fitView() { model.viewer.zoom = nil; model.viewer.pan = .zero }

    override func otherMouseDown(with e: NSEvent) {
        guard press == nil, drag == nil else { return }
        window?.makeFirstResponder(self)
        let p = point(e)
        pointer = p
        drag = pan(StagePress(at: map.stage(p), point: p, flags: [], count: 1))
        showCursor()
    }
    override func otherMouseDragged(with e: NSEvent) { guard press == nil else { return }; pointer = point(e); if let d = drag, let p = pointer { d.move(map.stage(p), []) } }
    override func otherMouseUp(with e: NSEvent) { guard press == nil else { return }; drag = nil; finish() }
}

private extension NSCursor {
    static var zoomedIn: NSCursor { if #available(macOS 15, *) { return .zoomIn }; return .crosshair }
    static var zoomedOut: NSCursor { if #available(macOS 15, *) { return .zoomOut }; return .crosshair }
}
