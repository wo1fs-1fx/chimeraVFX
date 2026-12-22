import AppKit
import VFXCore

// Working in the graph: selecting, dragging keyframes, their handles and the box around several, adding, scrolling, zooming.

extension CurveGraph {
    /// What is under the pointer.
    enum Hit: Equatable {
        case nothing, ruler
        /// A keyframe, and in the speed graph which of its two sides.
        case key(CurveID, Int, Bool?)
        /// A handle: its keyframe, and whether it is the one of the way in.
        case knob(CurveID, Int, Bool)
        /// The box around the selected keyframes: a handle, across and down from -1 to 1, or what is inside.
        case box(Int, Int), inside
        /// A curve: the keyframe before that place, and the time in the clip.
        case curve(CurveID, Int, Double)
    }

    /// What goes on while the mouse button is down.
    struct Gesture {
        let from: NSPoint
        /// Its place in the undo history; nil when it changes nothing in the project.
        var name: String?
        var hidesBox = false
        /// Begins with the button already, not only after the first few points.
        var atOnce = false
        /// Past an edge the graph scrolls on under it. (Not under the hand: that moves the graph itself.)
        var follows = true
        var moved: (NSPoint, NSEvent.ModifierFlags) -> Void
        /// Gets whether the pointer has moved: without that it was a click.
        var ended: (Bool) -> Void = { _ in }
        var started = false
        /// It can't get any further up or down.
        var stuck = false
        /// To go back to on Escape.
        var keys: Set<KeyRef> = [], parts: [KeyRef: Set<Int>] = [:]
    }

    // MARK: Finding

    func hit(_ p: NSPoint) -> Hit {
        if p.y < CurveGraph.ruler { return .ruler }
        var best = 8.0, found = Hit.nothing
        // Of two in the same place it is the later one, which lies on top.
        func offer(_ at: CGPoint, _ h: Hit, _ liked: Double) { let d = hypot(at.x - p.x, at.y - p.y) - liked; if d <= best { best = d; found = h } }
        for l in lines where !l.locked {
            let a = l.track.first(from: space.time(p.x - 9) - l.start), b = l.track.first(from: space.time(p.x + 9) - l.start)
            // In a crowd too dense to aim at, the line is hit instead.
            for i in a..<min(b, a + 12) { for s in spots(l, i) { offer(s.at, .key(l.id, i, s.into), (l.front ? 1.5 : 0) + (isChosen(l, i) ? 0.5 : 0)) } }
        }
        for k in knobs { offer(k.at, .knob(k.line, k.key, k.into), hypot(k.at.x - k.from.x, k.at.y - k.from.y) > 9 ? 1.5 : -1) }
        if found != .nothing { return found }
        let b = box
        if let b { for h in boxHandles(b) where abs(h.at.x - p.x) < 6 && abs(h.at.y - p.y) < 6 { return .box(h.x, h.y) } }
        if let c = curve(near: p), let l = line(c.id), let i = l.track.prop.segment(at: c.t) { return .curve(c.id, i, c.t) }
        return b?.contains(p) ?? false ? .inside : .nothing
    }

    /// The curve that passes closest to a point.
    private func curve(near p: NSPoint, locked: Bool = false) -> (id: CurveID, t: Double)? {
        var best = 6.0, found: (CurveID, Double)?
        for l in lines where l.locked == locked {
            guard let a = l.track.prop.keys.first?.t, let b = l.track.prop.keys.last?.t, b > a else { continue }
            var last: CGPoint?
            for n in 0...8 {
                let t = space.time(p.x + (Double(n) - 4) * 1.5) - l.start
                guard t >= a, t < b else { last = nil; continue }
                let q = point(l, t, l.track.height(t, l.dim, speed: speed))
                // The nearest point of the bit between two places, so steep curves are found too.
                if let o = last {
                    let v = CGPoint(x: q.x - o.x, y: q.y - o.y), len = v.x * v.x + v.y * v.y
                    let u = len > 0 ? min(1, max(0, ((p.x - o.x) * v.x + (p.y - o.y) * v.y) / len)) : 0
                    let d = hypot(o.x + v.x * u - p.x, o.y + v.y * u - p.y) - (l.front ? 1.5 : 0)
                    if d <= best { best = d; found = (l.id, (space.time(o.x + v.x * u) - l.start).clamped(a, b - 1e-6)) }
                }
                last = q
            }
        }
        return found
    }

    // MARK: Pressing, dragging, letting go

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil), f = e.modifierFlags
        if f.contains(.control) { if let m = menu(for: e) { NSMenu.popUpContextMenu(m, with: e, for: self) }; return }
        model.endGesture()
        switch model.timeline.tool {
        case .hand: start(pan(p), f); return
        case .zoom: let k = f.contains(.option) ? 0.5 : 2.0; timeline?.zoom(by: k, at: p.x); zoomScale(by: k, at: p.y); return
        default: break
        }
        let h = hit(p), adding = f.contains(.shift) || f.contains(.command)
        under = h
        note = nil
        switch h {
        case .ruler: start(scrub(p), f)
        case .key(let id, let i, let side): press(id, i, side, p, adding: adding, twice: e.clickCount == 2, f)
        case .knob(let id, let i, let into): if e.clickCount == 2 { easeAgain(id, i, into) } else if let g = turn(id, i, into, p) { start(g, f) }
        case .box(let x, let y): if let g = stretch(x, y, p) { start(g, f) }
        case .inside: start(move(p, nil, clicked: { [weak self] in self?.letGo(adding) }), f)
        case .curve(let id, let i, let t): pressCurve(id, i, t, p, twice: e.clickCount == 2, f)
        case .nothing:
            if let c = curve(near: p, locked: true), let k = model.comp.clip(c.id.prop.clip) { _ = model.unlocked([k]) }
            start(sweep(p, adding: adding), f)
        }
        needsDisplay = true
    }

    private func start(_ g: Gesture, _ f: NSEvent.ModifierFlags) {
        var g = g
        g.keys = model.keys
        g.parts = state.parts
        gesture = g
        last = (g.from, f)
        if g.atOnce { gesture?.started = true; g.moved(g.from, f) }
    }

    /// A gesture that changes the project: its own step in the undo history.
    private func changing(_ p: NSPoint, _ moved: @escaping (String, NSPoint, NSEvent.ModifierFlags) -> Void, ended: @escaping (Bool) -> Void = { _ in }) -> Gesture {
        gestures += 1
        let name = "curves \(gestures)"
        return Gesture(from: p, name: name, moved: { moved(name, $0, $1) }, ended: ended)
    }

    override func mouseDragged(with e: NSEvent) { Meter.measure("curves drag") { drag(to: convert(e.locationInWindow, from: nil), e.modifierFlags) } }
    override func flagsChanged(with e: NSEvent) { if let g = gesture, g.started { drag(to: last.p, e.modifierFlags) } else { super.flagsChanged(with: e) } }

    private func drag(to p: NSPoint, _ f: NSEvent.ModifierFlags) {
        guard let g = gesture else { return }
        last = (p, f)
        if !g.started {
            guard hypot(p.x - g.from.x, p.y - g.from.y) >= 3 else { return }
            gesture?.started = true
        } else if let n = g.name, model.gesture != nil, model.gesture != n { return }
        g.moved(g.follows ? inside(p) : p, f)
        if g.follows { followEdge(p) }
        needsDisplay = true
    }

    /// The nearest point of the graph: what is dragged stays in sight at the edge.
    private func inside(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x.clamped(6, max(6, bounds.width - 6)), y: p.y.clamped(space.top + 6, max(space.top + 6, bounds.height - 6))) }

    /// How hard a drag pulls at the edges, -1 to 1: more the farther out it is, as in the lanes above. Sideways it begins a little before the edge,
    /// because that may be the edge of the screen.
    private func pull(_ p: NSPoint) -> (x: Double, y: Double) {
        func out(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> Double { let k = Double((v < a ? v - a : max(0, v - b)) / 50).clamped(-1, 1); return k * abs(k) }
        return (out(p.x, 18, bounds.width - 18), out(p.y, space.top + 6, bounds.height - 6))
    }

    /// Past the edges of the graph, a drag scrolls it.
    private func followEdge(_ p: NSPoint) {
        guard pull(p) != (0, 0) else { edgeTimer?.invalidate(); edgeTimer = nil; return }
        guard edgeTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.edgeStep() } }
        RunLoop.main.add(t, forMode: .common)
        edgeTimer = t
    }

    private func edgeStep() {
        guard let g = gesture, g.started else { edgeTimer?.invalidate(); edgeTimer = nil; return }
        let out = pull(last.p)
        if out.x != 0 {
            let now = model.timeline.left, end = max(model.comp.duration, lines.map { $0.start + $0.duration }.max() ?? 0) + (60 - bounds.width) / space.perSecond
            model.timeline.left = (now + out.x * 15 / space.perSecond).clamped(model.timeline.leftmost, max(now, end))
        }
        // Up and down only while that gets it further: a value at its limit stays there, and a frame has nothing to find where everything shows.
        scrolled(left: model.timeline.left, by: g.stuck || marquee != nil && state.fitting ? 0 : -out.y * 7)
        g.moved(inside(last.p), last.flags)
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        guard let g = gesture else { refresh(); look(convert(e.locationInWindow, from: nil)); return }
        edgeTimer?.invalidate(); edgeTimer = nil
        gesture = nil
        guides = []; note = nil
        if model.timeline.guide != nil { model.timeline.guide = nil }
        g.ended(g.started && !g.atOnce)
        if g.name != nil { model.endGesture() }
        refresh()
        look(convert(e.locationInWindow, from: nil))
    }

    /// Escape while the button is down: everything as it was.
    func giveUp() {
        guard let g = gesture else { return }
        edgeTimer?.invalidate(); edgeTimer = nil
        gesture = nil
        guides = []; note = nil; marquee = nil
        model.timeline.guide = nil
        if let n = g.name, model.gesture == n { model.cancelGesture() }
        state.parts = g.parts
        model.keys = g.keys
        refresh()
    }

    // MARK: Selecting

    /// Selects one keyframe, or the part of it that belongs to this line.
    @discardableResult
    func choose(_ l: Line, _ i: Int) -> Bool {
        guard !l.locked else { return false }
        state.active = l.ref
        state.pick([KeyRef(l.ref, l.track.prop.keys[i].t): l.own(speed)])
        refresh()
        return true
    }

    private func press(_ id: CurveID, _ i: Int, _ side: Bool?, _ p: NSPoint, adding: Bool, twice: Bool, _ f: NSEvent.ModifierFlags) {
        guard let l = line(id) else { return }
        let k = KeyRef(l.ref, l.track.prop.keys[i].t), dims = l.own(speed), was = isChosen(l, i)
        state.active = l.ref
        if twice, !adding { model.player.seek(l.start + k.t); return }
        if !was { state.pick([k: dims], adding: adding) }
        // A selected one is let go of, or left alone selected, only when the button comes up without a drag.
        start(move(p, (l, i, side), clicked: { [weak self] in
            guard let self else { return }
            if was { if adding { self.state.unpick(k, dims) } else { self.state.pick([k: dims]) } }
            if f.contains(.option) { self.turnCorner(l, i) }
            // Whoever looks for handles here has to know why there are none.
            if l.track.path, !self.speed, !adding, l.track.prop.keys.count > 1 { self.state.hint() }
        }), f)
    }

    private func pressCurve(_ id: CurveID, _ i: Int, _ t: Double, _ p: NSPoint, twice: Bool, _ f: NSEvent.ModifierFlags) {
        guard let l = line(id) else { return }
        state.active = l.ref
        if twice || f.contains(.command) { add(l, t); return }
        let k = l.track.prop.keys, dims = l.own(speed), was = isChosen(l, i) && isChosen(l, i + 1)
        let both = [KeyRef(l.ref, k[i].t): dims, KeyRef(l.ref, k[i + 1].t): dims], adding = f.contains(.shift)
        if !was { state.pick(both, adding: adding) }
        start(move(p, (l, i, nil), clicked: { [weak self] in
            if was { if adding { both.keys.forEach { self?.state.unpick($0, dims) } } else { self?.state.pick(both) } }
        }), f)
    }

    /// Option-click: a corner becomes smooth, and a smooth keyframe a corner.
    private func turnCorner(_ l: Line, _ i: Int) {
        let k = l.track.prop.keys[i], sharp = (i == 0 || k.into == .linear) && (i == l.track.prop.keys.count - 1 || k.out == .linear || k.out == .hold)
        state.side(sharp ? .auto : .linear)
    }

    /// A new keyframe where the curve is, which doesn't change it.
    func add(_ l: Line, _ t: Double) {
        let at = model.comp.snapToFrame(l.start + t) - l.start
        if let k = model.insertKey(l.ref, at: at) { state.pick([k: Set(0..<l.track.dims)]) }
    }

    private func letGo(_ adding: Bool) { if !adding { state.parts = [:]; model.keys = [] } }

    /// Dragging over empty space selects what the frame touches.
    private func sweep(_ p: NSPoint, adding: Bool) -> Gesture {
        let t0 = space.time(p.x), v0 = space.value(p.y), before = adding ? (model.keys, state.parts) : ([], [:])
        return Gesture(from: p, moved: { [weak self] q, _ in
            guard let self else { return }
            let x = self.space.x(t0), y = self.space.y(v0)
            let r = NSRect(x: min(x, q.x), y: max(self.space.top, min(y, q.y)), width: abs(q.x - x), height: abs(q.y - y))
            self.marquee = r
            var list: [KeyRef: Set<Int>] = [:]
            for l in self.lines where !l.locked {
                let a = l.track.first(from: self.space.time(r.minX) - l.start), b = l.track.first(from: self.space.time(r.maxX) - l.start + 1e-9)
                for i in a..<max(a, b) where self.spots(l, i).contains(where: { r.contains($0.at) }) {
                    list[KeyRef(l.ref, l.track.prop.keys[i].t), default: []].formUnion(l.own(self.speed))
                }
            }
            self.state.parts = before.1
            self.model.keys = before.0
            self.state.pick(list, adding: true)
        }, ended: { [weak self] moved in
            self?.marquee = nil
            if !moved { self?.letGo(adding) }
        })
    }

    // MARK: Moving around

    private func scrub(_ p: NSPoint) -> Gesture {
        Gesture(from: p, atOnce: true, moved: { [weak self] q, _ in
            guard let self else { return }
            self.model.player.seek(self.space.time(q.x), scrubbing: true)
        }, ended: { [weak self] _ in if let m = self?.model { m.player.seek(m.player.time) } }, stuck: true)
    }

    private func pan(_ p: NSPoint) -> Gesture {
        let left = model.timeline.left, lo = space.lo, hi = space.hi, k = space.perPoint
        return Gesture(from: p, follows: false, moved: { [weak self] q, _ in
            guard let self else { return }
            self.model.timeline.left = max(self.model.timeline.leftmost, left - (q.x - p.x) / self.space.perSecond)
            if abs(q.y - p.y) > 4 || !self.state.fitting { self.setScale(lo + (q.y - p.y) * k, hi + (q.y - p.y) * k) }
            self.scrolled(left: self.model.timeline.left, by: 0)
        })
    }

    /// The timeline it lies in: it knows how far to scroll and zoom.
    private var timeline: TimelinePane? { sequence(first: self as NSView, next: \.superview).first { $0 is TimelinePane } as? TimelinePane }

    override func scrollWheel(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), f = e.modifierFlags
        var dx = Double(e.scrollingDeltaX), dy = Double(e.scrollingDeltaY)
        if !e.hasPreciseScrollingDeltas { dx *= 14; dy *= 14 }
        if f.contains(.command) || f.contains(.option) {
            // Fingers still rolling on after a scroll shouldn't turn into a zoom.
            guard e.momentumPhase.isEmpty else { return }
            let k = exp((abs(dy) >= abs(dx) ? dy : dx) * 0.012)
            if f.contains(.command) { timeline?.zoom(by: k, at: p.x) } else { zoomScale(by: k, at: p.y) }
            return
        }
        // One direction at a time: a finger never moves perfectly straight.
        if e.phase == .began || (e.phase.isEmpty && e.momentumPhase.isEmpty) { scrollAxis = nil }
        if scrollAxis == nil, dx != 0 || dy != 0 { scrollAxis = abs(dx) >= abs(dy) || f.contains(.shift) ? .horizontal : .vertical }
        if scrollAxis == .horizontal { timeline?.scrollBy(dx == 0 ? dy : dx, 0) } else if dy != 0 { moveScale(by: dy) }
        look(p)
    }

    override func magnify(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), k = exp(Double(e.magnification))
        if e.modifierFlags.contains(.option) { zoomScale(by: k, at: p.y) } else { timeline?.zoom(by: k, at: p.x) }
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) {
        // The button is up: should the graph have missed that, the drag ends now.
        if gesture != nil { mouseUp(with: e) } else { look(convert(e.locationInWindow, from: nil)) }
    }
    override func mouseExited(with e: NSEvent) { if gesture == nil { pointer = nil; under = .nothing; note = nil; needsDisplay = true; NSCursor.arrow.set() } }

    /// Shows what a press would take hold of.
    func look(_ p: NSPoint) {
        guard gesture == nil else { return }
        pointer = p
        let h = bounds.contains(p) ? hit(p) : .nothing
        cursor(h).set()
        var t: Tag?
        switch h {
        case .curve(let id, _, let at):
            if let l = line(id), let i = l.track.prop.segment(at: at) { t = Tag(text: [words(l, i, at), other(l, at), title(l)], at: place(l, at)) }
        case .key(let id, let i, let side):
            if let l = line(id), let s = spots(l, i).first(where: { $0.into == side }) { t = Tag(text: [speed ? words(l, l.down(space.value(s.at.y))) : words(l, i, l.track.prop.keys[i].t), model.comp.clock(l.start + l.track.prop.keys[i].t), title(l)], at: s.at) }
        case .knob(let id, let i, let into):
            if let l = line(id), let k = knobs.first(where: { $0.line == id && $0.key == i && $0.into == into }) { t = Tag(text: [ease(l, i, into)], at: k.at) }
        default: break
        }
        let same = h == under && t == nil && note == nil
        under = h
        note = t
        if !same { needsDisplay = true }
    }

    private func cursor(_ h: Hit) -> NSCursor {
        switch (model.timeline.tool, h) {
        case (.hand, _): return .openHand
        case (.zoom, _): return .crosshair
        case (_, .box(let x, let y)):
            if y == 0 { return .resizeLeftRight }
            if x == 0 { return .resizeUpDown }
            if #available(macOS 15, *) { return .frameResize(position: x == y ? .topLeft : .topRight, directions: .all) }
            return .crosshair
        case (_, .knob), (_, .key), (_, .curve): return .pointingHand
        case (_, .inside): return .openHand
        default: return .arrow
        }
    }

    // MARK: Words

    func words(_ l: Line, _ v: Double) -> String { CurveUnits(l.track.spec, l.track.nature, speed: speed).text(v, step: tidy(l)) }
    /// What the other graph would say: how fast it is there, or in the speed graph what it is.
    private func other(_ l: Line, _ t: Double) -> String {
        guard l.track.nature == .numbers else { return "" }
        let v = (speed ? l.own(true).sorted() : [l.dim]).map { l.track.height(t, $0, speed: !speed) }, u = CurveUnits(l.track.spec, speed: !speed)
        return speed ? v.map { u.text($0, step: abs($0) < 10 ? 0.1 : 1) }.joined(separator: ", ") : u.speed(v[0])
    }
    /// What it is at a time, behind the keyframe `i`.
    func words(_ l: Line, _ i: Int, _ t: Double) -> String {
        let k = l.track, v = k.height(t, l.dim, speed: speed)
        if k.nature == .switching { return k.spec?.describe(k.prop.keyed(at: t, path: false)) ?? "" }
        // How far an outline is on its way to the next one.
        if k.nature == .progress, !speed { return v == Double(i) ? "" : CurveUnits(k.spec, k.nature, speed: false).text(v - Double(i), step: 0.01) }
        return words(l, v)
    }
    func title(_ l: Line) -> String {
        let n = model.comp.clip(l.ref.clip)?.title(l.ref) ?? ""
        return l.name.isEmpty ? n : n + " " + l.name
    }
    private func ease(_ l: Line, _ i: Int, _ into: Bool) -> String {
        let e = l.track.prop.eases(i, into: into, path: l.track.path), x = e[min(l.dim, e.count - 1)]
        let u = CurveUnits(l.track.spec, l.track.nature, speed: true)
        return "\(into ? "In" : "Out")  \(Calc.text(x.influence, digits: 1))%   \(u.speed(x.speed))"
    }
    /// The smallest round step that can be seen: values stick to it while they are dragged, so they come out as 80 and not as 79.8.
    private func tidy(_ l: Line) -> Double {
        let k = CurveUnits(l.track.spec, l.track.nature, speed: speed).step(least: space.perPoint / abs(l.scale))
        return l.track.spec?.integer ?? false && !speed ? max(1, k) : k
    }

    // MARK: Snapping

    /// A time something dragged can stick to.
    private struct Stop { let t: Double, word: String, own: Bool }

    /// All of them in order, as they are when a drag begins: the playhead, both ends of the clips, markers, beats, keyframes.
    private func stops(_ own: Set<Double>) -> [Stop] {
        guard model.timeline.snapping else { return [] }
        let c = model.comp
        var out = [Stop(t: model.player.time, word: "Playhead", own: false)]
        for k in Set(lines.map(\.ref.clip)).compactMap({ c.clip($0) }) { out += [Stop(t: k.start, word: "Start of the clip", own: false), Stop(t: k.end, word: "End of the clip", own: false)] }
        out += c.markers.map { Stop(t: $0.t, word: $0.kind == .beat ? "Beat" : ($0.name.isEmpty ? "Marker" : $0.name), own: false) }
        for r in Set(lines.map(\.ref)) { if let l = lines.first(where: { $0.ref == r }) { out += l.track.prop.keys.map { Stop(t: l.start + $0.t, word: "Keyframe", own: own.contains(l.start + $0.t)) } } }
        // Where several come together, the first of this list gives its name.
        return out.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element)
    }

    /// The nearest stop, or the nearest frame. `own` is where it came from: that counts too, and so do the dragged keyframes when they are copied.
    private func stick(_ t: Double, _ list: [Stop], own: Double, free: Bool, copying: Bool = false) -> (t: Double, word: String?) {
        let c = model.comp, reach = 6 / space.perSecond
        guard !free else { return (c.snapToFrame(t), nil) }
        var best = reach, at = c.snapToFrame(t), word: String?
        func offer(_ x: Double, _ w: String?) { let d = abs(x - t); if d < best - 1e-9 { best = d; at = x; word = w } }
        if model.timeline.snapping { offer(own, nil) }
        var i = 0, end = list.count
        while i < end { let m = (i + end) / 2; if list[m].t < t - reach { i = m + 1 } else { end = m } }
        while i < list.count, list[i].t <= t + reach { if copying || !list[i].own { offer(list[i].t, list[i].word) }; i += 1 }
        return (c.snapToFrame(at), word)
    }

    /// The nearest value worth sticking to: where it was, zero, the default, other keyframes. Otherwise a round one.
    private func stick(_ l: Line, _ v: Double, own: Double, except: Set<Int>, free: Bool) -> (v: Double, word: String?) {
        let step = tidy(l), round = free ? (v / step * 10).rounded() * step / 10 : (v / step).rounded() * step
        guard !free else { return (round, nil) }
        var best = 5 * space.perPoint / abs(l.scale), at = round, word: String?
        func offer(_ x: Double, _ w: String?) { let d = abs(x - v); if d < best - 1e-12 { best = d; at = x; word = w } }
        offer(own, nil)
        guard model.timeline.snapping else { return (at, nil) }
        offer(0, "Zero")
        if speed { return (at, word) }
        if let d = l.track.spec?.def.components, d.count > l.dim { offer(d[l.dim], "Default") }
        for i in l.track.around(space.time(0) - l.start, space.time(bounds.width) - l.start).prefix(2000) where !except.contains(i) { offer(l.track.value(i, l.dim), "Keyframe") }
        return (at, word)
    }

    /// A tick in the trackpad when something new is lined up.
    private func show(_ g: [GuideLine]) {
        if g.count != guides.count || zip(g, guides).contains(where: { $0.time != $1.time || $0.value != $1.value }), !g.isEmpty { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        guides = g
    }

    // MARK: Dragging keyframes

    /// The selected keyframes of one property as they were when a drag began.
    private struct Held {
        let ref: PropRef, prop: Prop, spec: ParamSpec?, path: Bool, start: Double
        /// Which keyframes, and which of their dimensions may change: only those of lines that show.
        let list: [(i: Int, dims: [Int])]
        /// From values to the graph's.
        let fit: GraphScale
        /// How much lower and higher all of them can go together: the first one at its limit stops them, so they keep their shape.
        let room: ClosedRange<Double>

        init(ref: PropRef, prop: Prop, spec: ParamSpec?, path: Bool, start: Double, list: [(i: Int, dims: [Int])], fit: GraphScale) {
            (self.ref, self.prop, self.spec, self.path, self.start, self.list, self.fit) = (ref, prop, spec, path, start, list, fit)
            var a = -Double.infinity, b = Double.infinity
            if let r = spec?.range {
                for x in list {
                    let v = prop.keys[x.i].v.components ?? []
                    for d in x.dims where v.indices.contains(d) { a = max(a, r.lowerBound - v[d]); b = min(b, r.upperBound - v[d]) }
                }
            }
            room = min(a, 0)...max(b, 0)
        }

        func up(_ i: Int, _ d: Int) -> Double { let c = prop.keys[i].v.components ?? [0]; return fit.up(c[min(d, c.count - 1)]) }
        func reach(_ dv: Double) -> Double { dv.clamped(room.lowerBound, room.upperBound) }
    }

    private func held() -> [Held] {
        chosen.compactMap { r, set in
            guard let k = model.comp.clip(r.clip), !state.locked(r) else { return nil }
            let mine = lines.filter { $0.ref == r }, t = state.cache.track(r, k)
            let seen = Set(mine.flatMap(\.dims)), numbers = t.nature == .numbers
            // (As it is in the project, not a copy that is equal: then comparing them later takes no time, however many keyframes it has.)
            return Held(ref: r, prop: k.prop(r), spec: t.spec, path: t.path, start: k.start, list: set.sorted().map { i in
                (i, numbers || speed ? state.dims(KeyRef(r, t.prop.keys[i].t), of: t.dims).intersection(seen).sorted() : [])
            }, fit: mine.first?.fit ?? GraphScale())
        }
    }

    /// Stores properties in the middle of a drag. False when it's over: an agent has changed one of them in the meantime. What was dragged so far
    /// stays then, next to the agent's change, and the rest of the way does nothing.
    private func store(_ list: [(ref: PropRef, was: Prop, now: Prop)], _ words: String, _ name: String) -> Bool {
        struct Changed: Error {}
        let id = model.compID, done: Void? = try? model.drag(words, name) { p in
            _ = try p.edit(id) { c in
                for x in list {
                    guard let i = c.index(x.ref.clip), c.clips[i].prop(x.ref) == x.was else { throw Changed() }
                    c.clips[i].store(x.ref, x.now)
                }
            }
        }
        guard done == nil else { return true }
        edgeTimer?.invalidate(); edgeTimer = nil
        gesture = nil
        guides = []; note = nil
        model.timeline.guide = nil
        refresh()
        return false
    }

    /// Puts keyframes at new times and values, as one step for the whole drag. The function gets each property as it was and returns it changed,
    /// with the times its selected keyframes have now. False when the drag is over.
    @discardableResult
    private func put(_ name: String, _ words: String, _ list: [Held], _ f: (Held, Comp) -> (Prop, [Double])) -> Bool {
        var keys: Set<KeyRef> = [], parts: [KeyRef: Set<Int>] = [:]
        let c = model.comp, old = gesture?.parts ?? state.parts
        let new = list.map { h -> (ref: PropRef, was: Prop, now: Prop) in
            let (p, times) = f(h, c)
            for (n, t) in times.enumerated() {
                let k = KeyRef(h.ref, t)
                keys.insert(k)
                if let d = old[KeyRef(h.ref, h.prop.keys[h.list[n].i].t)] { parts[k] = d }
            }
            return (h.ref, h.prop, p)
        }
        guard store(new, words, name) else { return false }
        // (Most of the way from one frame to the next nothing changes, and nobody has to look again.)
        if state.parts != parts { state.parts = parts }
        if model.keys != keys { model.keys = keys }
        return true
    }

    /// Moves the selected keyframes in time and value; in the speed graph, up and down changes how fast they are passed.
    private func move(_ p: NSPoint, _ grabbed: (line: Line, key: Int, side: Bool?)?, clicked: @escaping () -> Void) -> Gesture {
        var list: [Held] = [], stops: [Stop] = [], base: (line: Line, key: Int)?
        let t0 = space.time(p.x), g0 = space.value(p.y), byHand = grabbed != nil
        return changing(p, { [weak self] name, q, f in
            guard let self else { return }
            // What is selected has settled only now: the press may have changed it. Everything counts from how it is at this moment.
            if list.isEmpty {
                self.refresh()
                list = self.held()
                stops = self.stops(Set(list.flatMap { h in h.list.map { h.start + h.prop.keys[$0.i].t } }))
                let front = list.first { $0.ref == self.state.front } ?? list.first
                base = grabbed.map { ($0.line, $0.key) } ?? self.lines.last { $0.ref == front?.ref }.map { ($0, front?.list.first?.i ?? 0) }
            }
            guard let (l, i) = base else { return }
            var dt = self.space.time(q.x) - t0, dg = self.space.value(q.y) - g0, dv = 0.0
            if f.contains(.shift) { if abs(q.x - p.x) >= abs(q.y - p.y) { dg = 0 } else { dt = 0 } }
            let free = f.contains(.command), copying = f.contains(.option) && !self.speed
            var lines: [GuideLine] = [], said: [String] = []
            let was = l.start + l.track.prop.keys[min(i, l.track.prop.keys.count - 1)].t
            if dt != 0 {
                let s = self.stick(was + dt, stops, own: was, free: free, copying: copying)
                dt = s.t - was
                if let w = s.word { lines.append(GuideLine(time: s.t)); said.append(w) }
                self.model.timeline.guide = s.word.map { TimelineState.Guide(t: s.t, label: $0, lanes: nil) }
            }
            if self.speed { self.push(name, list, l, i, grabbed?.side, dt, dg / l.scale, free, lines, said, q); return }
            let v0 = l.track.value(i, l.dim)
            if dg != 0, l.track.nature == .numbers {
                let hand = list.first { $0.ref == l.ref }
                let s = self.stick(l, v0 + dg / l.scale, own: v0, except: Set(hand?.list.map(\.i) ?? []), free: free)
                // What is in the hand goes until its limit. Other properties come along as far as each of them can.
                dv = hand?.reach(s.v - v0) ?? s.v - v0
                dg = dv * l.scale
                self.gesture?.stuck = dv != s.v - v0
                if dv == s.v - v0, let w = s.word { lines.append(GuideLine(value: l.up(s.v))); said.append(w) }
            } else { dg = 0; self.gesture?.stuck = l.track.nature != .numbers }
            self.show(lines)
            let on = self.put(name, copying ? "Copy Keyframes" : "Move Keyframes", list) { h, c in
                var to: [Int: (t: Double, v: Value)] = [:], times: [Double] = []
                let rate = c.rate, more = h.ref == l.ref ? dv : h.reach(dg / h.fit.scale)
                for x in h.list {
                    let k = h.prop.keys[x.i], t = dt == 0 ? k.t : rate.time(ofFrame: rate.nearestFrame(h.start + k.t + dt)) - h.start
                    var v = k.v
                    if more != 0, var n = v.components {
                        for d in x.dims where n.indices.contains(d) { n[d] += more }
                        v = h.spec?.coerce(v.with(components: n)) ?? v
                    }
                    to[x.i] = (t, v)
                    times.append(t)
                }
                return (h.prop.moving(to, tolerance: c.frame * 0.51, path: h.path, copying: copying && (dt != 0 || dg != 0)), times)
            }
            guard on else { return }
            // One in the hand says where it is, a whole group how far it has gone.
            let numbers = l.track.nature == .numbers
            let v = !numbers ? "" : (byHand ? self.words(l, v0 + dv) : (dv > 0 ? "+" : "") + self.words(l, dv)), t = byHand ? self.model.comp.clock(was + dt) : self.model.comp.change(dt)
            self.note = Tag(text: (numbers ? [v, t] : [t]) + [said.joined(separator: ", ")], at: byHand ? self.point(l, was + dt - l.start, v0 + dv) : q)
        }, ended: { moved in if !moved { clicked() } })
    }

    /// The speed graph's version of moving: times as ever, and both speeds of each keyframe, or the one side that was taken hold of.
    private func push(_ name: String, _ list: [Held], _ l: Line, _ i: Int, _ side: Bool?, _ dt: Double, _ rise: Double, _ free: Bool, _ guides: [GuideLine], _ said: [String], _ q: NSPoint) {
        var lines = guides, said = said, ds = rise
        let s0 = l.track.speeds(i, l.dim), was = (side == true ? s0.into : s0.out) ?? s0.into ?? 0
        if ds != 0, l.track.nature != .switching {
            let s = stick(l, was + ds, own: was, except: [], free: free)
            ds = s.v - was
            if let w = s.word { lines.append(GuideLine(value: l.up(s.v))); said.append(w) }
        } else { ds = 0 }
        show(lines)
        let on = put(name, ds == 0 ? "Move Keyframes" : "Change Speed", list) { h, c in
            let times = h.list.map { dt == 0 ? h.prop.keys[$0.i].t : c.snapToFrame(h.start + h.prop.keys[$0.i].t + dt) - h.start }
            var p = h.prop
            if ds != 0 {
                for x in h.list {
                    for into in [true, false] where side == nil || side == into {
                        guard into ? x.i > 0 : x.i < p.keys.count - 1, into ? h.prop.keys[x.i - 1].out != .hold : h.prop.keys[x.i].out != .hold else { continue }
                        for d in h.path ? [0] : x.dims {
                            let e = h.prop.eases(x.i, into: into, path: h.path)
                            p.setEase(x.i, into: into, dims: [d], speed: e[min(d, e.count - 1)].speed + ds * l.scale / h.fit.scale, path: h.path)
                        }
                    }
                }
            }
            if dt != 0 { p = p.moving(Dictionary(zip(h.list.map(\.i), zip(times, h.list.map { h.prop.keys[$0.i].v }).map { (t: $0, v: $1) }), uniquingKeysWith: { a, _ in a }), tolerance: c.frame * 0.51, path: h.path) }
            return (p, times)
        }
        guard on else { return }
        let t = l.track.prop.keys[i].t + dt
        note = Tag(text: [words(l, was + ds), model.comp.clock(l.start + t), said.joined(separator: ", ")], at: point(l, t, was + ds))
    }

    // MARK: Dragging handles

    /// Turns a handle: how fast the value moves at the keyframe, and how far that reaches.
    private func turn(_ id: CurveID, _ i: Int, _ into: Bool, _ p: NSPoint) -> Gesture? {
        guard let l = line(id), let base = model.comp.clip(l.ref.clip)?.prop(l.ref), let knob = knobs.first(where: { $0.line == id && $0.key == i && $0.into == into }) else { return nil }
        let path = l.track.path, keys = base.keys, s = into ? i - 1 : i, dt = keys[s + 1].t - keys[s].t, dims = path ? [0] : l.dims
        let now = base.eases(i, into: into, path: path), was = now[min(l.dim, now.count - 1)], off = CGPoint(x: knob.at.x - p.x, y: knob.at.y - p.y)
        // Both sides stay in line, as long as they are: a keyframe that is passed smoothly shouldn't get a corner by accident.
        let other = into ? keys[i].out : keys[i].into, there = into ? i < keys.count - 1 : i > 0, o = base.eases(i, into: !into, path: path)
        let joined = there && (other == .bezier || other == .auto) && abs(o[min(l.dim, o.count - 1)].speed - was.speed) < 1e-3 + abs(was.speed) * 1e-3
        let v0 = speed ? 0 : l.track.value(i, l.dim), units = CurveUnits(l.track.spec, l.track.nature, speed: true)
        state.active = l.ref
        return changing(p, { [weak self] name, q, f in
            guard let self else { return }
            let at = CGPoint(x: q.x + off.x, y: q.y + off.y), free = f.contains(.command)
            var reach = (self.space.time(at.x) - l.start - keys[i].t) * (into ? -1 : 1) / dt
            reach = ((reach * 1000).rounded() / 1000).clamped(0.001, 1)
            var lines: [GuideLine] = []
            let near = 4 / (dt * self.space.perSecond), stops = [1.0 / 6, 1.0 / 3, 0.5, 2.0 / 3, 0.75, 1]
            if !free, let r = stops.min(by: { abs($0 - reach) < abs($1 - reach) }), abs(r - reach) < near { reach = r }
            var speed = l.down(self.space.value(at.y))
            let zero = 4 * self.space.perPoint / abs(l.scale)
            if self.speed {
                if !free, abs(speed) < zero { speed = 0; lines = [GuideLine(value: l.up(0))] }
                if f.contains(.shift) { if abs(q.x - p.x) >= abs(q.y - p.y) { speed = was.speed } else { reach = was.influence / 100 } }
            } else {
                var rise = (speed - v0) * (into ? -1 : 1)
                // Shift: on the level, or along the present direction, whichever is closer.
                if f.contains(.shift) { let along = was.speed * reach * dt; rise = abs(rise) < abs(rise - along) ? 0 : along } else if !free, abs(rise) < zero { rise = 0 }
                if rise == 0 { lines = [GuideLine(value: l.up(v0))] }
                speed = rise / (reach * dt)
            }
            // As exact as a point of the way, not more: 40, not 39.911308.
            let fine = units.step(least: self.space.perPoint / abs(l.scale) / (self.speed ? 1 : reach * dt)) / (free ? 10 : 1)
            speed = ((speed / fine).rounded() * fine).tidy
            self.show(lines)
            var n = base
            n.setEase(i, into: into, dims: dims, speed: speed, influence: reach * 100, path: path)
            if joined, !f.contains(.option) { n.setEase(i, into: !into, dims: dims, speed: speed, path: path) }
            guard self.store([(l.ref, base, n)], "Change Ease", name) else { return }
            let x = keys[i].t + reach * dt * (into ? -1 : 1), y = self.speed ? speed : v0 + speed * reach * dt * (into ? -1 : 1)
            self.note = Tag(text: ["\(Calc.text(reach * 100, digits: 1))%", units.speed(speed)], at: self.point(l, x, y))
        })
    }

    /// A double-click on a handle: easy ease for that side, and for the other one if they are in line.
    private func easeAgain(_ id: CurveID, _ i: Int, _ into: Bool) {
        guard let l = line(id) else { return }
        let path = l.track.path, dims = path ? [0] : l.dims, base = l.track.prop, d = path ? 0 : l.dim
        func at(_ e: [Ease]) -> Double { e[min(d, e.count - 1)].speed }
        let joined = abs(at(base.eases(i, into: true, path: path)) - at(base.eases(i, into: false, path: path))) < 1e-3
        model.change(l.ref, "Easy Ease") { p in
            p.setEase(i, into: into, dims: dims, speed: 0, influence: 100.0 / 3, path: path)
            if joined, into ? i < p.keys.count - 1 : i > 0, into ? p.keys[i].out != .linear : p.keys[i].into != .linear { p.setEase(i, into: !into, dims: dims, speed: 0, path: path) }
        }
    }

    // MARK: The box

    /// Stretches the selected keyframes in time and value. Option keeps the middle where it is, Shift the proportions.
    private func stretch(_ x: Int, _ y: Int, _ p: NSPoint) -> Gesture? {
        guard let b = box?.insetBy(dx: 11, dy: 11) else { return nil }
        let a = space.time(b.minX), z = space.time(b.maxX), lo = space.value(b.maxY), hi = space.value(b.minY), list = held()
        let edge = NSPoint(x: x < 0 ? b.minX : b.maxX, y: y < 0 ? b.minY : b.maxY), off = NSPoint(x: edge.x - p.x, y: edge.y - p.y), stops = stops(Set(list.flatMap { h in h.list.map { h.start + h.prop.keys[$0.i].t } }))
        var g = changing(p, { [weak self] name, q, f in
            guard let self else { return }
            let mid = f.contains(.option), t0 = mid ? (a + z) / 2 : (x < 0 ? z : a), v0 = mid ? (lo + hi) / 2 : (y < 0 ? lo : hi), t1 = x < 0 ? a : z, v1 = y < 0 ? hi : lo
            var kx = 1.0, ky = 1.0, lines: [GuideLine] = [], said: [String] = []
            if x != 0, abs(t1 - t0) > 1e-9 {
                let s = self.stick(self.space.time(q.x + off.x), stops, own: t1, free: f.contains(.command))
                kx = max(0, (s.t - t0) / (t1 - t0))
                if let w = s.word { lines.append(GuideLine(time: s.t)); said.append(w) }
            }
            if y != 0, abs(v1 - v0) > 1e-12 {
                var v = self.space.value(q.y + off.y)
                if !f.contains(.command), let l = self.lines.last {
                    let step = self.tidy(l) * abs(l.scale)
                    v = abs(v) < 4 * self.space.perPoint ? 0 : (v / step).rounded() * step
                }
                ky = (v - v0) / (v1 - v0)
            }
            if x != 0, y != 0, f.contains(.shift) { let k = abs(kx - 1) > abs(ky - 1) ? kx : max(0, ky); kx = k; ky = k }
            self.show(lines)
            let on = self.put(name, "Stretch Keyframes", list) { h, c in
                var to: [Int: (t: Double, v: Value)] = [:], times: [Double] = [], before = -Double.infinity
                for i in h.list {
                    let k = h.prop.keys[i.i], from = h.start + k.t
                    // They keep their order, one frame apart at least.
                    let t = x == 0 ? k.t : max(c.snapToFrame(t0 + (from - t0) * kx) - h.start, before + c.frame)
                    before = t
                    var v = k.v
                    if y != 0, var n = v.components {
                        for d in i.dims where n.indices.contains(d) { let g = v0 + (h.up(i.i, d) - v0) * ky; n[d] = h.fit.down(g).tidy }
                        v = h.spec?.coerce(v.with(components: n)) ?? v
                    }
                    to[i.i] = (t, v)
                    times.append(t)
                }
                return (h.prop.moving(to, tolerance: c.frame * 0.51, path: h.path), times)
            }
            guard on else { return }
            self.note = Tag(text: [[x != 0 ? "\(Calc.text(kx * 100, digits: 0))% time" : "", y != 0 ? "\(Calc.text(ky * 100, digits: 0))% value" : ""].filter { !$0.isEmpty }.joined(separator: ", "), said.joined(separator: ", ")], at: q)
        })
        g.stuck = y == 0 || list.contains { $0.spec?.range != nil }
        return g
    }

    // MARK: Keys

    /// Arrow up and down change the value of the selected keyframes by one, with Shift by ten.
    func nudge(_ way: Double, big: Bool) -> Bool {
        let list = held().filter { h in h.list.contains { !$0.dims.isEmpty } }
        guard !speed, !list.isEmpty else { return false }
        put("nudge values", "Change Value", list) { h, _ in
            let r = h.spec?.range.map { $0.upperBound - $0.lowerBound } ?? 1000, step = h.reach(way * (r <= 2 ? 0.01 : (r <= 20 ? 0.1 : 1)) * (big ? 10 : 1))
            var to: [Int: (t: Double, v: Value)] = [:]
            for i in h.list {
                let k = h.prop.keys[i.i]
                guard var n = k.v.components else { continue }
                for d in i.dims where n.indices.contains(d) { n[d] = (n[d] + step).tidy }
                to[i.i] = (k.t, h.spec?.coerce(k.v.with(components: n)) ?? k.v)
            }
            return (h.prop.moving(to, tolerance: 1e-6, path: h.path), h.list.map { h.prop.keys[$0.i].t })
        }
        model.endGesture()
        return true
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        // Select All means the keyframes that show, while the graph is being worked in.
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: e) }
        let f = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if f == .command, e.charactersIgnoringModifiers == "a" { chooseAll(); return true }
        // F9 without selected keyframes is for the move under the playhead, like the panel with the eases, and it leaves x alone where only y is
        // selected. (The rest the menu does.)
        if e.keyCode == 101, model.keys.isEmpty ? !state.moves.isEmpty : state.inPart, [[], .shift, [.command, .shift]].contains(f) { state.ease(into: f != [.command, .shift], out: f != .shift); return true }
        return super.performKeyEquivalent(with: e)
    }

    func chooseAll() {
        var list: [KeyRef: Set<Int>] = [:]
        for l in lines where !l.locked { for k in l.track.prop.keys { list[KeyRef(l.ref, k.t), default: []].formUnion(l.own(speed)) } }
        state.pick(list)
    }
}

extension CurveGraph: KeyTaker {
    func take(_ e: NSEvent) -> Bool {
        if gesture != nil { if e.keyCode == 53 { giveUp() }; return true }
        switch e.keyCode {
        case 126: return !model.keys.isEmpty && nudge(1, big: e.modifierFlags.contains(.shift))
        case 125: return !model.keys.isEmpty && nudge(-1, big: e.modifierFlags.contains(.shift))
        default: return false
        }
    }
}
