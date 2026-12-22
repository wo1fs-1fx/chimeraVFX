import AppKit
import VFXCore

// Pointing, clicking and dragging on the lanes.
extension LanesView {
    // MARK: Selecting

    /// The clips that go together: a clip with those linked to it, unless Option is held.
    func family(_ id: ID, _ f: NSEvent.ModifierFlags) -> Set<ID> {
        guard !f.contains(.option), let l = scene.blocks[id]?.clip.link else { return [id] }
        return Set(scene.comp.clips.filter { $0.link == l }.map(\.id))
    }

    /// What a click on a clip selects.
    func pick(_ id: ID, _ f: NSEvent.ModifierFlags) {
        let all = family(id, f)
        if f.adds {
            let on = model.selection.contains(id)
            model.select(on ? model.selection.subtracting(all) : model.selection.union(all), lead: on ? nil : id)
        } else if model.selection != all || model.lead != id || !model.keys.isEmpty || model.edge != nil || model.transition != nil || model.marker != nil || model.effect != nil || model.mask != nil { model.select(all, lead: id) }
    }

    func pick(_ k: KeyRef, _ f: NSEvent.ModifierFlags) {
        if f.adds { if model.keys.contains(k) { model.keys.remove(k) } else { model.keys.insert(k) } } else { model.keys = [k] }
        model.selectOwners()
    }

    // MARK: Pressing

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        pane.closeCard()
        let p = pane.pointer(e)
        show(.none)
        guard scene.project != nil else { return }
        switch model.timeline.tool {
        case .hand: pane.start(PanHold(pane, p), e)
        case .zoom: pane.start(ZoomHold(pane, p), e)
        case .blade: pane.start(nil, e); cut(p)
        case .slip:
            guard let id = spot(at: p.p, [.option]).clip, let k = scene.blocks[id]?.clip else { pane.start(MarqueeHold(pane, p, inRows: false), e); break }
            if !model.selection.contains(id) { pick(id, p.flags.subtracting(.option)) }
            let ids = Set(model.clips.filter { $0.lane == k.lane && !isLocked($0) }.map(\.id))
            // What is locked says so: the clip itself, or one beside it that would have to give way.
            if let shut = isLocked(k) ? k : (p.option ? model.lockedBeside(ids) : nil) { pane.start(LockedHold(pane, p, shut), e) }
            else if p.option { pane.start(SlideHold(pane, p, id, ids), e) } else { pane.start(SlipHold(pane, p, id), e) }
        case .select:
            let s = spot(at: p.p, p.flags)
            if e.clickCount == 2, open(s) { pane.start(nil, e); return }
            pane.start(press(s, p), e)
        }
        cursor(p)
    }

    private func press(_ s: Spot, _ p: Pointer) -> Hold? {
        switch s {
        case .clip(let id):
            let on = model.selection.contains(id)
            // Dragging one of several selected clips takes them all; only letting go without a drag selects just this one.
            if !on { pick(id, p.flags) } else if model.lead != id, !p.adds { model.select(model.selection, lead: id) }
            guard let b = scene.blocks[id] else { return nil }
            if isLocked(b.clip) { return LockedHold(pane, p, b.clip) }
            // In a drag Command only keeps things from sticking: a clip that wasn't selected goes by itself then.
            let ids = !on && p.command && !p.shift ? family(id, p.flags) : model.selection
            return MoveHold(pane, p, ids, lead: id) { [weak self] in
                if on { self?.pick(id, p.flags) }
                // What is selected should be seen: the playhead comes along, unless it is on the clip already.
                if let self, !p.adds, !self.model.player.playing, let k = self.model.comp.clip(id), !k.contains(self.model.player.time) { self.model.player.seek(p.time) }
            }
        case .edge(let id, let start):
            guard let k = scene.blocks[id]?.clip else { return nil }
            if !model.selection.contains(id) { pick(id, p.flags.subtracting([.option, .shift, .command])) }
            if p.option, p.shift { return StretchHold(pane, p, id, atStart: start) }
            if p.option, let n = Timeline.neighbor(k, after: !start, in: scene.comp) { return isLocked(n) ? LockedHold(pane, p, n) : RollHold(pane, p, start ? n : k, start ? k : n) }
            return TrimHold(pane, p, id, atStart: start)
        case .transition(let t), .transitionEnd(let t, _):
            model.select(transition: t)
            if case .transitionEnd(_, let start) = s { return TransitionHold(pane, p, t, atStart: start) }
            // By its middle the cut under it moves.
            return cut(under: t).map { RollHold(pane, p, $0, $1, under: t) }
        case .volume(let id): return VolumeHold(pane, p, id, key: nil)
        case .volumeKey(let id, let t): return VolumeHold(pane, p, id, key: t)
        case .fade(let id, let start): return FadeHold(pane, p, id, atStart: start)
        case .key(let k):
            let on = model.keys.contains { $0.prop == k.prop && abs($0.t - k.t) < 1e-4 }
            if !on { pick(k, p.flags) }
            return KeyHold(pane, p, k) { [weak self] in if on { self?.pick(k, p.flags) } }
        case .row: return MarqueeHold(pane, p, inRows: true)
        case .none: return MarqueeHold(pane, p, inRows: false)
        }
    }

    /// The clips on both sides of a transition, when that can be moved between them.
    private func cut(under t: TransitionRef) -> (Clip, Clip)? {
        guard let w = window(t), let a = w.from.flatMap({ scene.blocks[$0]?.clip }), let b = w.to.flatMap({ scene.blocks[$0]?.clip }), !isLocked(a), !isLocked(b) else { return nil }
        return (a, b)
    }

    /// A double click: into a composition, the words of a text, a property's curve, or the keyframe rows. False for what is only clicked.
    func open(_ s: Spot) -> Bool {
        switch s {
        case .clip(let id), .edge(let id, _):
            guard let k = scene.blocks[id]?.clip else { return false }
            if k.kind == .comp, let c = k.comp { model.enter(c); return true }
            if k.kind == .text {
                pick(id, [.option])
                model.viewer.typing = id
                return true
            }
            model.showRows([id], !model.timeline.opened.contains(id))
            return true
        case .key(let k):
            pane.heads.showCurve(k.prop)
            return true
        case .row(let l, let i):
            if let r = pane.heads.ref(l, i) { pane.heads.showCurve(r) }
            return true
        case .fade(let id, let start):
            model.editClip(id, start ? "Remove Fade In" : "Remove Fade Out") { $0.props[start ? "fadeIn" : "fadeOut"] = nil }
            return true
        case .volume(let id):
            model.editClip(id, "Reset Volume") { $0.props["volume"] = nil }
            return true
        default: return false
        }
    }

    // MARK: The blade

    /// The time that is pointed at: at the pointer, or at a cut, marker or the playhead nearby.
    private func aimed(_ p: Pointer) -> (time: Double, at: SnapTarget?) {
        guard model.timeline.snapping, !p.command else { return (scene.comp.snapToFrame(p.time), nil) }
        let head = model.player.time
        if aims?.revision != model.revision || aims?.playhead != head { aims = (model.revision, head, Snapper(Timeline.snapTargets(scene.comp, playhead: head, keyframes: false))) }
        let s = aims?.snapper.snap([p.time], 6 / pane.sight.perSecond)
        return (scene.comp.snapToFrame(p.time + (s?.shift ?? 0)), s?.target)
    }

    /// The clips a cut goes through: the one under the pointer with those linked to it, or with Shift every one there is.
    private func bladeClips(_ p: Pointer, _ t: Double) -> [Clip] {
        let e = scene.comp.frame * 0.51
        func through(_ k: Clip) -> Bool { !isLocked(k) && t > k.start + e && t < k.end - e }
        if p.shift { return scene.comp.clips.filter(through) }
        guard let id = spot(at: p.p, [.option]).clip else { return [] }
        return family(id, p.flags).compactMap { scene.blocks[$0]?.clip }.filter(through)
    }

    private func cut(_ p: Pointer) {
        let t = aimed(p).time, list = bladeClips(p, t), id = model.compID
        guard !list.isEmpty else { return }
        model.edit(list.count == 1 ? "Split Clip" : "Split Clips") { q in for k in list { Timeline.blade(k.id, at: t, comp: id, in: &q) } }
        pane.sync()
        aimBlade(p)
    }

    /// The line the blade shows at the pointer, and what it is lined up with.
    private func aimBlade(_ p: Pointer?) {
        let (t, at) = p.map(aimed) ?? (0, nil), list = p.map { bladeClips($0, t) } ?? []
        let g = list.isEmpty ? nil : at.map { TimelineState.Guide(t: $0.t, label: $0.title) }
        if model.timeline.guide != g { model.timeline.guide = g }
        guard let p, !list.isEmpty else { pane.overlay.show(bladeAt: nil); return }
        let boxes = list.compactMap { scene.blocks[$0.id] }.map { rect($0) }, first = boxes[0]
        let r = p.shift ? CGRect(x: 0, y: 0, width: 1, height: bounds.height) : boxes.dropFirst().reduce(first) { $0.union($1) }
        pane.overlay.show(bladeAt: CGFloat(pane.sight.x(t)), r)
    }

    // MARK: Moving over it

    override func mouseMoved(with e: NSEvent) {
        let p = pane.pointer(e)
        guard pane.press == nil else { return }
        over(p)
    }

    /// The pointer rests or moves over the lanes with no button down. `again`: it has not moved since.
    func over(_ p: Pointer, again: Bool = false) {
        lastPointer = p
        guard bounds.contains(p.p) else { return }
        let tool = model.timeline.tool
        aimBlade(tool == .blade ? p : nil)
        show(tool == .select || tool == .slip ? spot(at: p.p, p.flags) : .none)
        cursor(p)
        // Skimming: the viewer shows what is under the pointer, until the playhead goes somewhere by a key.
        let t = model.timeline, skims = t.skimming && !model.player.playing && scene.project != nil && p.time >= 0 && (!again || t.skim != nil)
        t.skim = skims ? aimed(p).time : nil
        pane.overlay.skim(at: t.skim.map { CGFloat(pane.sight.x($0)) })
        if let at = t.skim { model.player.peek(at, heard: true) }
    }

    override func mouseExited(with e: NSEvent) {
        lastPointer = nil
        guard pane.press == nil else { return }
        show(.none)
        aimBlade(nil)
        pane.overlay.skim(at: nil)
        model.timeline.skim = nil
        model.player.peek(nil)
    }

    override func flagsChanged(with e: NSEvent) {
        super.flagsChanged(with: e)
        if pane.press != nil { pane.flagsMoved(e.modifierFlags) } else if let p = lastPointer { over(Pointer(p.p, e.modifierFlags, pane.sight), again: true) }
    }

    /// Lights up what is under the pointer; only what changes is drawn again.
    private func show(_ s: Spot) {
        guard s != hover else { return }
        let old = hover
        hover = s
        for x in [old, s] { if let r = area(x) { setNeedsDisplay(r.insetBy(dx: -3, dy: -3)) } }
        light()
        tip(s)
    }

    /// Lights up the edge under the pointer.
    private func light() {
        // (One with a bracket is bright already.)
        if case .edge(let id, let start) = hover, let b = scene.blocks[id], !marked.contains(where: { $0.block === b && $0.atStart == start }) { pane.overlay.light(rect(b), atStart: start) } else { pane.overlay.light(nil) }
    }

    /// The pointer rests, but what is under it has changed or moved.
    func lookAgain() {
        guard pane.press == nil, let p = lastPointer else { return }
        over(Pointer(p.p, p.flags, pane.sight), again: true)
        light()
    }

    private func area(_ s: Spot) -> CGRect? {
        if let id = s.clip { return scene.blocks[id].map { rect($0) } }
        if let t = s.transition { return window(t).flatMap { rect($0) } }
        if let k = s.key, let c = scene.blocks[k.prop.clip]?.clip {
            let x = CGFloat(pane.sight.x(c.start + k.t))
            return CGRect(x: x - 8, y: 0, width: 16, height: bounds.height)
        }
        return nil
    }

    // MARK: Words under the pointer

    private func tip(_ s: Spot) {
        removeAllToolTips()
        switch s {
        case .none, .row: break
        default: if let r = area(s) { addToolTip(r.intersection(bounds), owner: self, userData: nil) }
        }
    }

    @objc func view(_ v: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        let c = scene.comp
        switch hover {
        case .clip(let id), .volume(let id), .volumeKey(let id, _):
            guard let b = scene.blocks[id] else { return "" }
            let k = b.clip, r = rect(b)
            if let g = badge(b, r, at: point) { return g }
            if b.hasKeys, point.y > r.maxY - 11 {
                let t = pane.sight.time(Double(point.x)) - k.start, near = 5 / pane.sight.perSecond
                if let key = b.keys.min(by: { abs($0 - t) < abs($1 - t) }), abs(key - t) < near {
                    let names = k.animated.filter { r in k.prop(r).keys.contains { abs($0.t - key) < 1e-3 } }.map { k.title($0) }
                    return "Keyframe at \(c.clock(k.start + key)): \(names.joined(separator: ", ")). Double-click the clip to see its keyframes"
                }
            }
            var words = "\(b.name)\n\(Theme.word(k.kind)), \(c.clock(k.start)) to \(c.clock(k.end)), \(c.clock(k.duration)) long"
            if let m = b.item { words += "\n\((m.path as NSString).lastPathComponent)" }
            if !k.enabled { words += "\nSwitched off" }
            return words
        case .edge(let id, let start):
            let k = scene.blocks[id]?.clip, alone = k?.kind == .audio && c.clips.contains { $0.id != id && $0.kind != .audio && $0.link != nil && $0.link == k?.link }
            return "Drag to trim the \(start ? "start" : "end")\(alone ? " of the sound only" : ""), or click it and use , and . for single frames. Option: move the cut. Option-Shift: change the speed"
        case .fade(_, let start): return start ? "Drag to fade the sound in" : "Drag to fade the sound out"
        case .transition(let t), .transitionEnd(let t, _):
            guard let w = window(t) else { return "" }
            let name = EffectRegistry.shared[w.transition.type]?.name ?? w.transition.type, short = scene.missing(w) > 1e-3
            return "\(name), \(c.clock(w.end - w.start)). Drag an end to change its length\(cut(under: t) == nil ? "" : ", the middle to move the cut")" + (short ? "\nThe clips have no spare frames beyond this cut, so they slow down in it. Trim them a little to keep them going" : "")
        case .key(let r):
            guard let k = scene.blocks[r.prop.clip]?.clip, let s = k.spec(r.prop), let q = k.stored(r.prop), let i = q.keyIndex(at: r.t) else { return "" }
            return "\(k.title(r.prop)) \(s.describe(q.keys[i].v)) at \(c.clock(k.start + r.t))"
        case .none, .row: return ""
        }
    }

    /// What the sign under the pointer says.
    private func badge(_ b: Block, _ r: CGRect, at p: CGPoint) -> String? {
        let bar = ClipPainter.bar(b, r, pane.sight.rows, pane.sight.perSecond)
        guard p.y < bar.maxY else { return nil }
        return ClipPainter.badges(b, bar, on: scene.comp.lane(b.clip.lane), view: bounds).signs.first { p.x >= $0.x - 2 && p.x <= $0.x + $0.width + 2 }?.badge.help
    }

    // MARK: The pointer's shape

    func toolChanged() {
        aimBlade(nil)
        if let p = lastPointer { over(p) }
    }

    override func cursorUpdate(with e: NSEvent) { if pane.press == nil { cursor(pane.pointer(e)) } }

    private func cursor(_ p: Pointer) {
        switch model.timeline.tool {
        case .hand: (pane.press == nil ? NSCursor.openHand : .closedHand).set()
        case .zoom: (p.option ? Cursors.closer(false) : Cursors.closer(true)).set()
        case .blade: Cursors.blade.set()
        case .slip: (hover.clip == nil ? NSCursor.arrow : NSCursor.openHand).set()
        case .select:
            switch hover {
            case .edge(let id, let start):
                let k = scene.blocks[id]?.clip, both = p.option && !p.shift && k.flatMap { Timeline.neighbor($0, after: !start, in: scene.comp) } != nil
                (both ? NSCursor.resizeLeftRight : Cursors.trim(start)).set()
            case .transitionEnd, .fade: NSCursor.resizeLeftRight.set()
            case .transition(let t): (cut(under: t) == nil ? NSCursor.arrow : .resizeLeftRight).set()
            case .volume, .volumeKey: NSCursor.resizeUpDown.set()
            default: NSCursor.arrow.set()
            }
        }
    }

    // MARK: Dragging, scrolling

    override func mouseDragged(with e: NSEvent) { pane.dragged(e) }
    override func mouseUp(with e: NSEvent) { pane.released(e); over(pane.pointer(e)) }
    override func scrollWheel(with e: NSEvent) { pane.scrollWheel(with: e) }
    override func magnify(with e: NSEvent) { pane.magnify(with: e) }
}

/// Pointer shapes the system doesn't have.
@MainActor
enum Cursors {
    /// A bracket with an arrow: which side of a clip is trimmed.
    static func trim(_ atStart: Bool) -> NSCursor { atStart ? trimStart : trimEnd }
    private static let trimStart = bracket(true), trimEnd = bracket(false)
    static let blade = symbol("scissors", 15, at: CGPoint(x: 0.5, y: 0.5))
    static func closer(_ on: Bool) -> NSCursor { on ? zoomIn : zoomOut }
    private static let zoomIn = symbol("plus.magnifyingglass", 15, at: CGPoint(x: 0.42, y: 0.42)), zoomOut = symbol("minus.magnifyingglass", 15, at: CGPoint(x: 0.42, y: 0.42))

    private static func image(_ size: NSSize, _ draw: @escaping (CGContext) -> Void) -> NSImage {
        NSImage(size: size, flipped: false) { _ in if let c = NSGraphicsContext.current?.cgContext { draw(c) }; return true }
    }

    private static func symbol(_ name: String, _ size: CGFloat, at hot: CGPoint) -> NSCursor {
        func picture(_ color: NSColor, _ w: NSFont.Weight) -> NSImage? { NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: w).applying(.init(paletteColors: [color]))) }
        guard let front = picture(.white, .medium), let back = picture(.black, .medium) else { return .arrow }
        let s = NSSize(width: front.size.width + 4, height: front.size.height + 4)
        let i = image(s) { _ in
            // White with a black rim, like the system's.
            for (x, y) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-0.7, -0.7), (0.7, 0.7), (-0.7, 0.7), (0.7, -0.7)] as [(CGFloat, CGFloat)] { back.draw(at: NSPoint(x: 2 + x, y: 2 + y), from: .zero, operation: .sourceOver, fraction: 1) }
            front.draw(at: NSPoint(x: 2, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
        }
        return NSCursor(image: i, hotSpot: NSPoint(x: s.width * hot.x, y: s.height * hot.y))
    }

    private static func bracket(_ atStart: Bool) -> NSCursor {
        let s = NSSize(width: 22, height: 20)
        let i = image(s) { c in
            let p = CGMutablePath(), m = CGPoint(x: 11, y: 10), d: CGFloat = atStart ? 1 : -1
            // The bracket opens towards the clip.
            p.move(to: CGPoint(x: m.x + 3 * d, y: 17)); p.addLine(to: CGPoint(x: m.x - 0.5 * d, y: 17)); p.addLine(to: CGPoint(x: m.x - 0.5 * d, y: 3)); p.addLine(to: CGPoint(x: m.x + 3 * d, y: 3))
            let a = CGMutablePath()
            for side in [CGFloat(1), -1] {
                let x = m.x + side * (side == d ? 9 : 8)
                a.move(to: CGPoint(x: x, y: m.y)); a.addLine(to: CGPoint(x: x - side * 4, y: m.y + 3.2)); a.addLine(to: CGPoint(x: x - side * 4, y: m.y - 3.2)); a.closeSubpath()
            }
            c.setLineCap(.round); c.setLineJoin(.round)
            for (color, w) in [(CGColor.black, CGFloat(4)), (.white, 2)] {
                c.setStrokeColor(color); c.setFillColor(color)
                c.setLineWidth(w); c.addPath(p); c.strokePath()
                c.setLineWidth(w - 2 + 0.01); c.addPath(a); c.drawPath(using: .fillStroke)
            }
        }
        return NSCursor(image: i, hotSpot: NSPoint(x: 11, y: 10))
    }
}
