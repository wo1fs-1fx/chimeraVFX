import AppKit
import EditCore

/// The graph: curves, keyframes and their handles, on the timeline's time axis.
@MainActor
final class CurveGraph: NSView {
    let model: AppModel
    let state: CurveState

    /// A curve as it shows now.
    struct Line {
        let id: CurveID
        /// The dimensions it stands for: x, or x and y together.
        let dims: [Int]
        var track: CurveTrack
        /// The clip's place in the composition. Keyframes count from its start.
        let start: Double, duration: Double
        let color: NSColor
        let name: String
        let front: Bool, locked: Bool
        /// From its values to the graph's: with "Normalize" every property fills the same height.
        var fit = GraphScale()

        var ref: PropRef { id.prop }
        var dim: Int { dims[0] }
        var scale: Double { fit.scale }
        func up(_ v: Double) -> Double { fit.up(v) }
        func down(_ g: Double) -> Double { fit.down(g) }
        func with(_ t: CurveTrack) -> Line { var l = self; l.track = t; return l }
        /// The dimensions of a keyframe that a click on this line means. The speed along a path stands for all of them.
        func own(_ speed: Bool) -> Set<Int> { speed && track.path ? Set(0..<track.dims) : Set(dims) }
    }

    /// The bar with the times.
    static let ruler = 20.0

    private(set) var lines: [Line] = []
    private(set) var space = GraphSpace()
    /// The selected keyframes, by property.
    private(set) var chosen: [PropRef: Set<Int>] = [:]
    var speed = false
    private var both = true

    // What the mouse is doing (see CurveGraph+Mouse).
    var gesture: Gesture?
    var gestures = 0
    var last = (p: NSPoint.zero, flags: NSEvent.ModifierFlags())
    var under = Hit.nothing
    var pointer: NSPoint?
    var marquee: NSRect?
    var guides: [GuideLine] = []
    var note: Tag?
    var edgeTimer: Timer?
    var scrollAxis: NSUserInterfaceLayoutOrientation?
    let spoken = HeardParts()

    /// A thin line that shows what a drag has snapped to.
    struct GuideLine { var time: Double?; var value: Double? }
    struct Tag { var text: [String]; var at: NSPoint }

    private let playhead = CAShapeLayer(), head = CAShapeLayer()
    /// Where the playhead's line is cut, and for which height.
    private var gaps: [ClosedRange<Double>] = [], gapsFor = 0.0
    private var watchers: [Watcher] = []
    private var framed = 0
    // Copies for drawing, which reads nothing that can change by itself: the system would watch it and draw a second time after every change.
    private var rate = AppModel.nothing.rate, markers: [Marker] = []

    init(_ model: AppModel, _ state: CurveState) {
        self.model = model
        self.state = state
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // (Also so that it hears of the pointer only over itself.)
        clipsToBounds = true
        // The timeline's playhead goes on through the curves.
        playhead.fillColor = ClipPainter.brightest.cgColor
        head.fillColor = ClipPainter.brightest.cgColor
        let p = CGMutablePath()
        // (Under the times, which it would cover.)
        p.addLines(between: [CGPoint(x: -4.5, y: 11.5), CGPoint(x: 4.5, y: 11.5), CGPoint(x: 4.5, y: 15.5), CGPoint(x: 0, y: 20), CGPoint(x: -4.5, y: 15.5)])
        p.closeSubpath()
        head.path = p
        for l in [playhead, head] { l.zPosition = 10; layer?.addSublayer(l) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        watchers = [
            Watcher { [weak self] in Meter.measure("curves refresh") { self?.refresh() } },
            Watcher { [weak self] in self?.placePlayhead() },
        ]
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func layout() {
        super.layout()
        guard bounds.size != laid else { return }
        laid = bounds.size
        snapScale = true
        refresh()
        placePlayhead()
    }
    private var laid = NSSize.zero

    /// While the editor is closed it isn't in the window. When it comes back there is nothing to glide from.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { giveUp(); stopGlide(); return }
        snapScale = true
        refresh()
    }

    /// The scale each property is drawn in, and the one it is on its way to.
    private var fits: [PropRef: GraphScale] = [:], goals: [PropRef: GraphScale] = [:]
    private var wasNormal = false

    // MARK: What shows

    /// Works out the lines and the scale again. Runs whenever something it reads has changed.
    func refresh() {
        guard model.panels.showCurves else { return }
        let c = model.comp, front = state.front, refs = state.shown, hidden = state.hidden, normal = state.normalized, fast = state.speed
        // Another graph, another clip: nothing to glide from.
        if fast != speed || normal != wasNormal || Set(refs).isDisjoint(with: fits.keys) { fits = [:]; snapScale = true }
        speed = fast
        both = state.both
        wasNormal = normal
        rate = c.rate
        markers = c.markers
        state.cache.keep(Set(refs))
        let picked = Dictionary(model.keyGroups.map { ($0.prop, Set($0.indexes)) }, uniquingKeysWith: { a, _ in a })
        if picked != chosen {
            chosen = picked
            if gesture == nil, NSWorkspace.shared.isVoiceOverEnabled { NSAccessibility.post(element: self, notification: .selectedChildrenChanged) }
        }
        // While something is dragged or the scale was set by hand, the ranges stay: nothing may move under the pointer by itself.
        let follows = gesture == nil && state.fitting || snapScale
        var list: [Line] = []
        for r in refs {
            guard let k = c.clip(r.clip) else { continue }
            let t = state.cache.track(r, k), path = speed && t.path, names = CurveColor.names(t.dims), locked = model.isLocked(k)
            let strands = (path ? [Array(0..<t.dims)] : t.strands).filter { s in !s.allSatisfy { hidden.contains(CurveID(prop: r, dim: $0)) } }
            guard !strands.isEmpty else { continue }
            if follows || fits[r] == nil { goals[r] = normal ? t.fitted(strands.flatMap { $0 }, speed: speed, expressed: t.prop.expression == nil ? [] : expressed[r] ?? []) : GraphScale() }
            if fits[r] == nil { fits[r] = goals[r] }
            for s in strands {
                list.append(Line(id: CurveID(prop: r, dim: s[0]), dims: s, track: t, start: k.start, duration: k.duration, color: path ? CurveColor.path : CurveColor.of(r, dims: t.dims, strand: s),
                                 name: s.count == t.dims ? "" : names[s[0]], front: r == front, locked: locked, fit: fits[r] ?? GraphScale()))
            }
        }
        // The property in front is drawn last, over the others.
        lines = list.filter { !$0.front } + list.filter(\.front)
        if fits.count > refs.count { let now = Set(refs); fits = fits.filter { now.contains($0.key) } }
        trial = [:]
        marked = state.trying == nil ? [] : state.moves
        if let e = state.trying {
            for (r, m) in Dictionary(grouping: marked, by: \.prop) {
                guard let t = state.track(r) else { continue }
                var p = t.prop
                for x in m where x.index + 1 < p.keys.count { p.setCurve(x.index, e, path: t.path, dims: x.dims) }
                trial[r] = CurveTrack(p, t.spec, after: t)
            }
        }
        // Before the time axis is read: a change made in here isn't noticed by itself.
        if state.framings != framed { framed = state.framings; frameKeys() }
        space.left = model.timeline.left
        space.perSecond = model.timeline.perSecond
        space.top = CurveGraph.ruler
        space.bottom = bounds.height
        sampleExpressions()
        aim()
        // What was under the pointer may have moved away from it.
        if let p = pointer { look(p) }
        redraw()
    }

    /// Draws again after curves or the scale have moved.
    private func redraw() { needsDisplay = true; placePlayhead() }

    // MARK: The vertical scale

    /// Where the scale is going.
    private var goal: (lo: Double, hi: Double)?
    private var snapScale = true
    private var glide: Timer?

    /// The range that shows all lines that are visible at this moment, with some air.
    private func wanted() -> (lo: Double, hi: Double)? {
        let a = space.time(0), b = space.time(bounds.width)
        var seen: [(line: Line, low: Double, high: Double)] = []
        for l in lines {
            let r = l.track.around(a - l.start, b - l.start), t = l.track
            // (The lines of a property follow each other.)
            if seen.last?.line.ref != l.ref { seen.append((l, .infinity, -.infinity)) }
            let n = seen.count - 1
            func see(_ x: Double) { seen[n].low = min(seen[n].low, x); seen[n].high = max(seen[n].high, x) }
            if r.count < 2 { see(r.isEmpty ? t.height(0, l.dim, speed: speed) : (speed ? 0 : t.value(r.lowerBound, l.dim))) } else {
                // With thousands of keyframes in view these say enough, and the ways between some of them.
                if r.count > 400 { for i in r { see(speed ? t.pace(i, l.dim) : t.value(i, l.dim)) } }
                for i in stride(from: r.lowerBound, to: r.upperBound - 1, by: max(1, r.count / 300)) {
                    let x = t.reach(i, l.dim, a - l.start, b - l.start, speed: speed)
                    see(x.lowerBound); see(x.upperBound)
                }
            }
        }
        var lo = speed ? 0 : Double.infinity, hi = speed ? 0 : -Double.infinity
        for s in seen where s.low <= s.high {
            let f = goals[s.line.ref] ?? s.line.fit, x = speed ? s.low...s.high : s.line.track.widened(s.low...s.high)
            lo = min(lo, f.up(x.lowerBound)); hi = max(hi, f.up(x.upperBound))
        }
        // What expressions make of them belongs to it.
        if !speed {
            for l in lines { let f = goals[l.ref] ?? l.fit; for s in expressed[l.ref] ?? [] where s.v.count > l.dim { let g = f.up(s.v[l.dim]); lo = min(lo, g); hi = max(hi, g) } }
        }
        guard lo <= hi else { return nil }
        if hi - lo < 1e-6 {
            let room = state.normalized ? 0.5 : (speed ? 1 : lines.last?.track.room(at: lo) ?? 1)
            lo -= room; hi += room
        }
        let air = min(20, (space.bottom - space.top) * 0.12), k = (hi - lo) / max(10, space.bottom - space.top - 2 * air)
        return (lo - air * k, hi + air * k)
    }

    /// Lets the scale follow what shows, unless it was set by hand or something is being dragged.
    private func aim() {
        guard state.fitting && gesture == nil || snapScale, bounds.height > 40, let w = wanted() else { return }
        goal = w
        if snapScale || isHiddenOrHasHiddenAncestor {
            snapScale = false
            stopGlide()
            space.lo = w.lo; space.hi = w.hi
            fits = goals.filter { fits[$0.key] != nil }
            refit()
            return
        }
        let near = (w.hi - w.lo) * 0.002
        guard abs(w.lo - space.lo) > near || abs(w.hi - space.hi) > near || fits.contains(where: { $0.value != goals[$0.key] }) else { return }
        if glide == nil {
            var then = CACurrentMediaTime()
            let t = Timer(timeInterval: 1.0 / 90, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    let now = CACurrentMediaTime()
                    self?.glideOn(1 - exp(-(now - then) / 0.045))
                    then = now
                }
            }
            RunLoop.main.add(t, forMode: .common)
            glide = t
        }
    }

    private func glideOn(_ k: Double) {
        guard let g = goal, gesture == nil, state.fitting else { stopGlide(); return }
        space.lo += (g.lo - space.lo) * k
        space.hi += (g.hi - space.hi) * k
        for (r, f) in fits { if let to = goals[r], to != f { fits[r] = f.toward(to, k) } }
        // How far off it is still, in parts of the height.
        let len = g.hi - g.lo, off = fits.reduce((abs(g.lo - space.lo) + abs(g.hi - space.hi)) / len) { most, f in
            guard let to = goals[f.key], to != f.value else { return most }
            return max(most, abs(f.value.scale / to.scale - 1), abs(f.value.shift - to.shift) / len)
        }
        let there = off < 0.002
        if there { space.lo = g.lo; space.hi = g.hi; fits = goals.filter { fits[$0.key] != nil }; stopGlide() }
        refit()
        if there, let p = pointer { look(p) }
        redraw()
    }

    private func refit() { for i in lines.indices { if let f = fits[lines[i].ref] { lines[i].fit = f } } }
    private func stopGlide() { glide?.invalidate(); glide = nil }

    /// Sets the scale by hand.
    func setScale(_ lo: Double, _ hi: Double) {
        guard lo.isFinite, hi.isFinite, hi - lo > 1e-7, hi - lo < 1e9 else { return }
        stopGlide()
        state.fitting = false
        space.lo = lo; space.hi = hi
        redraw()
    }

    /// A drag past the edge scrolls: at once, so what is dragged stays under the pointer.
    func scrolled(left: Double, by points: Double) {
        space.left = left
        let d = points * space.perPoint
        space.lo += d; space.hi += d
    }

    func moveScale(by points: Double) { let d = points * space.perPoint; setScale(space.lo + d, space.hi + d) }

    func zoomScale(by k: Double, at y: Double) {
        let v = space.value(y)
        setScale(v - (v - space.lo) / k, v + (space.hi - v) / k)
    }

    /// Zooms the time axis to the keyframes that show, or to the selected ones.
    private func frameKeys() {
        var a = Double.infinity, b = -Double.infinity
        for l in lines {
            let k = l.track.prop.keys, sel = chosen[l.ref] ?? []
            for i in chosen.isEmpty ? Array(k.indices.prefix(1)) + Array(k.indices.suffix(1)) : Array(sel) where k.indices.contains(i) { a = min(a, l.start + k[i].t); b = max(b, l.start + k[i].t) }
        }
        guard a <= b else { return }
        // One keyframe alone gets a second around it. The first one stands clear of the scale's numbers.
        let len = max(b - a, 1), mid = (a + b) / 2, left = 84.0, room = max(60, bounds.width - left - 48)
        let z = model.zooms, p = (room / len).clamped(z.lowerBound, z.upperBound)
        model.timeline.perSecond = p
        model.timeline.left = max(model.timeline.leftmost, mid - (left + room / 2) / p)
        state.fitting = true
    }

    // MARK: Expressions

    /// What an expression makes of a property, worked out on the side: it may take a while.
    private var expressed: [PropRef: [(t: Double, v: [Double])]] = [:]
    private var asked = "", working = false
    private static let queue = DispatchQueue(label: "chimeraedit.curves.expressions", qos: .userInitiated)

    private func sampleExpressions() {
        let list = speed ? [] : lines.filter { l in l.track.prop.expression?.isEmpty == false && l.track.nature == .numbers }
        guard !list.isEmpty else { if !expressed.isEmpty { expressed = [:] }; asked = ""; return }
        let a = space.time(0), b = space.time(bounds.width), key = "\(model.revision) \(a) \(b) \(list.map(\.id.prop.id))"
        guard asked != key, !working, let p = model.project else { return }
        asked = key
        working = true
        let c = model.comp, refs = Array(Set(list.map(\.ref))), sound = model.mixer, n = max(2, Int(bounds.width / 3))
        CurveGraph.queue.async {
            let e = Evaluator(project: p, comp: c, sound: { sound.loudness(p, comp: $0, at: $1) })
            var out: [PropRef: [(t: Double, v: [Double])]] = [:]
            for r in refs {
                guard let k = c.clip(r.clip), let s = k.spec(r) else { continue }
                let from = max(a, k.start), to = min(b, k.end)
                guard to > from else { continue }
                out[r] = (0...n).map { i in
                    let t = from + (to - from) * Double(i) / Double(n) - k.start
                    return (t, e.value(k.stored(r), s, clip: k, at: t, key: k.key(r)).components ?? [])
                }
            }
            DispatchQueue.main.async { [weak self, out] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.working = false
                    self.expressed = out
                    // (It asks again when something has changed in the meantime.)
                    self.refresh()
                }
            }
        }
    }

    // MARK: Places

    func line(_ id: CurveID) -> Line? { lines.first { $0.id == id } }

    func point(_ l: Line, _ t: Double, _ v: Double) -> CGPoint { CGPoint(x: space.x(l.start + t), y: space.y(l.up(v))) }

    /// The place on a curve that is next to the pointer. Where it is steep or jumps, that is at the pointer's height.
    func place(_ l: Line, _ t: Double) -> CGPoint {
        var p = point(l, t, l.track.height(t, l.dim, speed: speed))
        if let q = pointer, abs(q.y - p.y) > 9 { p.y = q.y }
        return p
    }

    /// Where a keyframe shows: once in the value graph; in the speed graph once for each side whose speed is different.
    func spots(_ l: Line, _ i: Int) -> [(at: CGPoint, into: Bool?)] {
        let t = l.track.prop.keys[i].t
        guard speed else { return [(point(l, t, l.track.value(i, l.dim)), nil)] }
        let s = l.track.speeds(i, l.dim)
        guard let a = s.into, let b = s.out, abs(a - b) * l.scale > space.perPoint * 1.5 else { return [(point(l, t, s.out ?? s.into ?? 0), nil)] }
        return [(point(l, t, a), true), (point(l, t, b), false)]
    }

    func isChosen(_ l: Line, _ i: Int) -> Bool {
        guard chosen[l.ref]?.contains(i) ?? false else { return false }
        if state.parts.isEmpty { return true }
        guard let d = state.parts[KeyRef(l.ref, l.track.prop.keys[i].t)] else { return true }
        return speed && l.track.path || !d.isDisjoint(with: l.dims)
    }

    /// The selected keyframes of a line in some part of it. (Of thousands that show it is mostly one.)
    private func chosen(_ l: Line, in r: Range<Int>) -> [Int] {
        guard let set = chosen[l.ref] else { return [] }
        return (set.count < r.count ? set.filter(r.contains).sorted() : r.filter(set.contains)).filter { isChosen(l, $0) }
    }

    /// A handle of a selected keyframe.
    struct Knob { let line: CurveID, key: Int, into: Bool; let from: CGPoint, at: CGPoint; let quiet: Bool, still: Bool }

    var knobs: [Knob] {
        guard !chosen.isEmpty else { return [] }
        var out: [Knob] = []
        for l in lines where !l.locked && l.track.nature != .switching && !(l.track.path && !speed) {
            let keys = l.track.prop.keys, seen = l.track.around(space.time(-200) - l.start, space.time(bounds.width + 200) - l.start), d = speed && l.track.path ? 0 : l.dim
            for i in chosen(l, in: seen) {
                for into in [true, false] {
                    let s = into ? i - 1 : i
                    guard s >= 0, s < keys.count - 1 else { continue }
                    guard let c = speed ? l.track.piece(s).speed[d] : l.track.piece(s).value[d], !c.hold, c.function == nil else { continue }
                    let h = into ? c.h1 : c.h0, v = into ? c.v1 : c.v0, t = into ? c.t1 : c.t0
                    let side = into ? keys[i].into : keys[i].out, still = rests(l, s)
                    if speed {
                        let s = (h.v - v) / (h.t - t)
                        out.append(Knob(line: l.id, key: i, into: into, from: point(l, t, s), at: point(l, h.t, s), quiet: side != .bezier, still: still))
                    } else {
                        out.append(Knob(line: l.id, key: i, into: into, from: point(l, t, l.track.value(i, l.dim)), at: point(l, h.t, h.v), quiet: side != .bezier, still: still))
                    }
                }
            }
            if out.count > 160 { return [] }
        }
        // What moves lies on top.
        return out.filter(\.still) + out.filter { !$0.still }
    }
    /// Whether a line stays where it is from one keyframe to the next: Y, while X slides. Where both have something in the same place, the one that
    /// moves is meant.
    func rests(_ l: Line, _ s: Int) -> Bool { l.track.piece(s).value[l.dim].map { $0.v0 == $0.v1 } ?? false }

    /// The box around several selected keyframes.
    var box: NSRect? {
        guard chosen.values.reduce(0, { $0 + $1.count }) > 1 else { return nil }
        var a = CGPoint(x: Double.infinity, y: Double.infinity), b = CGPoint(x: -Double.infinity, y: -Double.infinity)
        for l in lines where !l.locked {
            for i in chosen[l.ref] ?? [] where l.track.prop.keys.indices.contains(i) && isChosen(l, i) {
                for s in spots(l, i) { a.x = min(a.x, s.at.x); a.y = min(a.y, s.at.y); b.x = max(b.x, s.at.x); b.y = max(b.y, s.at.y) }
            }
        }
        guard max(b.x - a.x, b.y - a.y) > 3 else { return nil }
        return NSRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).insetBy(dx: -11, dy: -11)
    }

    private func placePlayhead() {
        guard model.panels.showCurves else { return }
        let x = Double(Ink.snap(model.timeline.x(model.player.time))), h = Double(bounds.height)
        let off = x < -5 || x > bounds.width + 5 || model.gist.id == nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playhead.position = CGPoint(x: x, y: 0)
        head.position = CGPoint(x: x, y: 0)
        playhead.isHidden = off; head.isHidden = off
        // It passes behind the keyframes it stands on: they are what one comes here to see.
        let cuts = off ? [] : keys(at: x)
        if cuts != gaps || h != gapsFor || playhead.path == nil {
            gaps = cuts; gapsFor = h
            let p = CGMutablePath()
            var y = 17.0
            for c in cuts + [h...(h + 1)] where c.lowerBound > y { p.addRect(CGRect(x: -0.75, y: y, width: 1.5, height: c.lowerBound - y)); y = c.upperBound }
            playhead.path = p
        }
        CATransaction.commit()
    }

    /// From where to where the keyframes at one place are drawn, from top to bottom.
    private func keys(at x: Double) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for l in lines {
            let k = l.track.prop.keys, t = space.time(x) - l.start, i = l.track.first(from: t - 1 / space.perSecond)
            guard i < k.count, abs(k[i].t - t) * space.perSecond <= 1, isChosen(l, i) || !isCrowded(l) else { continue }
            let e = (isChosen(l, i) || l.front ? 7 : 5) / 2 + 1.5
            for s in spots(l, i) where s.at.y > space.top { out.append(s.at.y - e...s.at.y + e) }
        }
        out.sort { $0.lowerBound < $1.lowerBound }
        // (No crumbs of the line between two that are close.)
        return out.reduce(into: []) { list, r in if let l = list.last, r.lowerBound <= l.upperBound + 3 { list[list.count - 1] = l.lowerBound...max(l.upperBound, r.upperBound) } else { list.append(r) } }
    }

    /// The keyframes of a line that show, and one more on each side.
    private func seen(_ l: Line) -> Range<Int> { l.track.around(space.time(-8) - l.start, space.time(bounds.width + 8) - l.start) }

    /// Squares that would touch each other are left out, except selected ones.
    private func isCrowded(_ l: Line) -> Bool {
        let k = l.track.prop.keys, r = seen(l)
        return r.count > 1 && (k[r.upperBound - 1].t - k[r.lowerBound].t) * space.perSecond / Double(r.count) < 5
    }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) { if let g = NSGraphicsContext.current?.cgContext { Meter.measure("curves") { paint(g) } } }

    private func paint(_ g: CGContext) {
        Theme.canvas.setFill()
        bounds.fill()
        let front = lines.last { $0.front } ?? lines.last, scale = numbers(front)
        drawGrid(g, front, scale)
        g.saveGState()
        g.clip(to: CGRect(x: 0, y: space.top, width: bounds.width, height: space.bottom - space.top))
        drawMarked()
        if both { drawOther(g) }
        for l in lines { draw(l, g) }
        drawNumbers(g, front, scale)
        if gesture?.hidesBox != true { drawBox(g) }
        for l in lines { drawKeys(l, g, chosen: false) }
        // Selected ones lie on top: x and y are often in the same place.
        if !chosen.isEmpty { for l in lines { drawKeys(l, g, chosen: true) } }
        if let f = front { drawWords(f) }
        drawKnobs(g)
        drawPointer(g)
        g.restoreGState()
        drawGuides(g)
        drawRuler(g)
        drawTag(g)
    }

    private func half(_ x: Double) -> Double { (x * 2).rounded() / 2 }
    /// The same marks as in the timeline's ruler.
    private var ticks: RulerScale { RulerScale(rate, per: space.perSecond) }
    /// The first mark at or before the left edge.
    private func first(_ step: Int) -> Int { Int((Double(rate.frame(at: space.left)) / Double(step)).rounded(.down)) * step }

    private var units: CurveUnits {
        let l = lines.last { $0.front } ?? lines.last
        return CurveUnits(l?.track.spec, l?.track.nature ?? .numbers, speed: speed)
    }

    /// The round values of the scale: in the units of the property in front.
    private func levels(_ l: Line?) -> (step: Double, list: [Double]) {
        // A switch is off or on. Texts and choices have no scale: their keyframes say what they are.
        if let t = l?.track, t.nature == .switching { return (1, speed ? [0] : (t.isToggle ? [0, 1] : [])) }
        let k = abs(l?.scale ?? 1), steps = l?.track.nature == .progress && !speed
        let step = max(steps ? 1 : 0, units.step(least: (space.bottom - space.top < 220 ? 26 : 38) * space.perPoint / k))
        let a = l?.down(space.lo) ?? space.lo, b = l?.down(space.hi) ?? space.hi
        let from = Int((min(a, b) / step).rounded(.up).clamped(-1e12, 1e12)), to = Int((max(a, b) / step).rounded(.down).clamped(-1e12, 1e12))
        return (step, from <= to && to - from < 80 ? (from...to).map { Double($0) * step } : [])
    }

    private func drawGrid(_ g: CGContext, _ front: Line?, _ scale: [Mark]) {
        let h = bounds.height, w = bounds.width
        // Outside the clip nothing of the curve can be seen in the picture.
        if let f = front {
            Theme.void.faded(CurveGraph.shade).setFill()
            let a = space.x(f.start), b = space.x(f.start + f.duration)
            if a > 0 { NSRect(x: 0, y: space.top, width: min(w, a), height: h).fill() }
            if b < w { NSRect(x: max(0, b), y: space.top, width: w - max(0, b), height: h).fill() }
        }
        let t = ticks, end = rate.frame(at: space.time(w)) + 1
        for strong in [false, true] {
            (strong ? Theme.edge.faded(0.55) : Theme.edge.faded(0.24)).setFill()
            for n in stride(from: first(t.long), through: end, by: t.long) where (n % t.label == 0) == strong { NSRect(x: half(space.x(rate.time(ofFrame: n))), y: space.top, width: 0.5, height: h).fill(using: .sourceOver) }
        }
        // Beats and markers, for lining keyframes up with the music.
        for m in markers {
            let x = space.x(m.t)
            guard x > -2, x < w + 2 else { continue }
            (m.kind == .beat ? Theme.ice.faded(0.13) : (Theme.color(named: m.color) ?? Theme.accent).faded(0.3)).setFill()
            NSRect(x: half(x), y: space.top, width: m.kind == .beat ? 0.5 : 1, height: h).fill(using: .sourceOver)
        }
        for n in scale {
            // (For time remapping normal speed matters as much as standing still.)
            let zero = abs(n.value) < 1e-9 || units.unit == "×" && abs(n.value - 1) < 1e-9
            (zero ? Theme.edgeHover.faded(0.9) : Theme.edge.faded(0.5)).setFill()
            NSRect(x: 0, y: half(n.y), width: w, height: zero ? 1 : 0.5).fill(using: .sourceOver)
        }
        if let f = front {
            Theme.edgeHover.faded(0.7).setFill()
            for x in [space.x(f.start), space.x(f.start + f.duration)] where x > 0 && x < w { NSRect(x: half(x), y: space.top, width: 0.5, height: h).fill(using: .sourceOver) }
        }
    }

    /// The numbers begin a little to the right of a keyframe at the very start.
    private static let margin = 18.0
    private static let digits = Theme.digits(9.5), ink = Theme.text2.faded(0.9)
    /// How dark it is outside the clip.
    private static let shade = 0.6

    /// The lines of the scale, with their numbers as long as there is room for them.
    private typealias Mark = (value: Double, y: Double, text: Ink.Line?)
    private func numbers(_ front: Line?) -> [Mark] {
        guard let l = front else { return [] }
        let u = units, all = levels(l)
        return all.list.map { v in
            let y = space.y(l.up(v)), room = y > space.top + 13 && y <= space.bottom
            guard room, !(speed && l.track.nature == .switching) else { return (v, y, nil) }
            // Outlines are counted: the first, the second…
            let word = l.track.isToggle ? (v == 0 ? "off" : "on") : (l.track.nature == .progress && !speed ? "\(Int(v) + 1)" : u.text(v, step: all.step))
            return (v, y, Ink.line(word, CurveGraph.digits, CurveGraph.ink))
        }
    }

    /// They stand on their lines, clear of the keyframes and handles that lie on one. Curves go behind them with a gap: a line right through a number
    /// would look crossed out.
    private func drawNumbers(_ g: CGContext, _ front: Line?, _ scale: [Mark]) {
        let at = space.time(CurveGraph.margin + 10), inside = front.map { at >= $0.start && at < $0.start + $0.duration } ?? true
        let ground = inside ? Theme.canvas : Theme.canvas.blended(withFraction: CurveGraph.shade, of: Theme.void) ?? Theme.canvas
        for n in scale {
            guard let s = n.text else { continue }
            // (What passes behind stays visible, faintly: a curve that stops there would look broken.)
            ground.faded(0.78).setFill()
            NSBezierPath(roundedRect: NSRect(x: CurveGraph.margin - 3, y: n.y - 12.5, width: s.width + 6, height: 10), xRadius: 3, yRadius: 3).fill()
            Ink.draw(s, at: CGPoint(x: CurveGraph.margin, y: half(n.y - 4.5)), in: g)
        }
    }

    private func drawRuler(_ g: CGContext) {
        let w = bounds.width, t = ticks
        Theme.window.setFill()
        NSRect(x: 0, y: 0, width: w, height: CurveGraph.ruler).fill()
        Theme.edgeSoft.setFill()
        NSRect(x: 0, y: CurveGraph.ruler - 0.5, width: w, height: 0.5).fill()
        for n in stride(from: max(0, first(t.label)), through: rate.frame(at: space.time(w)) + 1, by: t.label) {
            let x = space.x(rate.time(ofFrame: n))
            Theme.edgeHover.faded(0.7).setFill()
            NSRect(x: half(x), y: 11, width: 0.5, height: CurveGraph.ruler - 11).fill()
            Ink.draw(Ink.line(t.text(n), CurveGraph.digits, n % t.base == 0 ? Theme.text2 : Theme.text3), at: CGPoint(x: x + 4, y: 9.5), in: g)
        }
        // Markers hang from the ruler: on it they would cover the times.
        for m in markers where m.kind != .beat {
            let x = half(space.x(m.t)) + 0.5, y = CurveGraph.ruler
            guard x > -8, x < w + 8 else { continue }
            (Theme.color(named: m.color) ?? Theme.accent).setFill()
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x - 3.5, y: y)); p.line(to: NSPoint(x: x + 3.5, y: y)); p.line(to: NSPoint(x: x, y: y + 5)); p.close()
            p.fill()
        }
    }

    /// What the other graph's scale shows, from before the drag.
    private var behind: (lo: Double, hi: Double)?

    /// The other graph of what is in front, faint and in a scale of its own: how fast it changes behind the value, the value behind the speed.
    private func drawOther(_ g: CGContext) {
        // With an ease that is tried out it is what that would make of it.
        let front = lines.filter { $0.front && $0.track.nature == .numbers && $0.track.prop.keys.count > 1 }.map { l in trial[l.ref].map(l.with) ?? l }
        guard let f = front.first else { return }
        let t = f.track, a = space.time(0) - f.start, b = space.time(bounds.width) - f.start, seen = t.around(a, b)
        guard seen.count > 1, seen.count < 200 else { return }
        // A place has one speed along its path, and two numbers.
        let list = !t.path ? front : (speed ? (0..<t.dims).map { d in Line(id: CurveID(prop: f.ref, dim: d), dims: [d], track: t, start: f.start, duration: f.duration, color: CurveColor.of(f.ref, dims: t.dims, strand: [d]), name: "", front: true, locked: f.locked) } : [f])
        var lo = speed ? Double.infinity : 0, hi = speed ? -Double.infinity : 0
        for l in list { for i in seen.dropLast() { let r = t.reach(i, l.dim, a, b, speed: !speed); lo = min(lo, r.lowerBound); hi = max(hi, r.upperBound) } }
        guard hi - lo > 1e-9 else { return }
        // During a drag it rests like the graph itself, unless a curve needs more room: what isn't touched doesn't move.
        if gesture == nil { behind = (lo, hi) } else if let r = behind { lo = min(lo, r.lo); hi = max(hi, r.hi) }
        // Within the graph's height, whatever its scale is.
        let air = 24 * space.perPoint, k = (space.hi - space.lo - 2 * air) / (hi - lo)
        g.setLineWidth(1)
        g.setLineDash(phase: 0, lengths: [1.5, 2.5])
        for l in list {
            var l = l
            l.fit = GraphScale(scale: k, shift: space.lo + air - lo * k)
            g.setStrokeColor((t.path && !speed ? CurveColor.path : l.color.blended(withFraction: 0.5, of: .white) ?? l.color).faded(0.5).cgColor)
            g.addPath(paths(l, speed: !speed).moving)
            g.strokePath()
        }
        g.setLineDash(phase: 0, lengths: [])
    }

    /// A line as paths: what moves, and the rest before and after it. Only the part that shows: the dashes along a move that goes on for minutes
    /// outside of it would take seconds.
    func paths(_ l: Line, speed: Bool) -> (moving: CGPath, rest: CGPath) {
        let moving = CGMutablePath(), rest = CGMutablePath(), k = l.track.prop.keys, w = bounds.width, t = l.track
        let a = space.time(-30) - l.start, b = space.time(w + 30) - l.start
        guard let first = k.first, let last = k.last else {
            let v = t.height(0, l.dim, speed: speed)
            if a < l.duration, b > 0 { rest.move(to: point(l, max(0, a), v)); rest.addLine(to: point(l, min(l.duration, b), v)) }
            return (moving, rest)
        }
        if first.t > a { let v = speed ? 0 : t.value(0, l.dim); rest.move(to: point(l, a, v)); rest.addLine(to: point(l, min(first.t, b), v)) }
        if last.t < b { let v = speed ? 0 : t.value(k.count - 1, l.dim); rest.move(to: point(l, max(last.t, a), v)); rest.addLine(to: point(l, b, v)) }
        let r = t.around(a, b)
        guard r.count > 1 else { return (moving, rest) }
        // More keyframes than points across: straight lines between them look the same.
        if Double(r.count) > w * 0.6 {
            for i in r {
                let p = point(l, k[i].t, speed ? t.pace(i, l.dim) : t.value(i, l.dim))
                if i == r.lowerBound { moving.move(to: p) } else { moving.addLine(to: p) }
            }
            return (moving, rest)
        }
        let limit = 4000.0
        func low(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: Double(p.y).clamped(-limit, limit)) }
        var started = false
        func go(_ p: CGPoint) { if started { moving.addLine(to: p) } else { moving.move(to: p); started = true } }
        for i in r.dropLast() {
            let p = t.piece(i), along = p.speed[t.path ? 0 : l.dim], from = max(a, along.t0), to = min(b, along.t1)
            guard to >= from else { continue }
            let wide = (to - from) * space.perSecond
            if speed {
                if along.hold { go(point(l, from, 0)); go(point(l, to, 0)); continue }
                if along.function != nil {
                    let n = max(6, Int(wide / 1.5)), dt = (to - from) / Double(n)
                    for x in 0..<n { let s = from + dt * Double(x); go(low(point(l, s + dt / 2, (along.value(at: s + dt) - along.value(at: s)) / dt))) }
                    continue
                }
                // Even steps along the curve, not in time: where it is steep they come close together by themselves.
                let len = max(1e-9, along.t1 - along.t0), x1 = (along.h0.t - along.t0) / len, x2 = (along.h1.t - along.t0) / len
                let u0 = from > along.t0 ? CubicEase.solve((from - along.t0) / len, x1, x2) : 0, u1 = to < along.t1 ? CubicEase.solve((to - along.t0) / len, x1, x2) : 1
                let n = max(10, min(400, Int(wide / 2.5)))
                for x in 0...n {
                    let u = u0 + (u1 - u0) * Double(x) / Double(n)
                    let dt = CubicEase.slope(u, 0, x1, x2, 1) * len, dv = CubicEase.slope(u, along.v0, along.h0.v, along.h1.v, along.v1)
                    let s = abs(dt) > 1e-7 * len ? dv / dt : along.speed(at: along.t0 + len * u)
                    go(low(point(l, along.t0 + CubicEase.bezier(u, 0, x1, x2, 1) * len, s)))
                }
                continue
            }
            guard let c = p.value[l.dim] else {
                let n = max(8, Int(wide / 2))
                for x in 0...n { let s = from + (to - from) * Double(x) / Double(n); go(point(l, s, t.height(min(s, along.t1 - 1e-9), l.dim, speed: false))) }
                continue
            }
            if c.hold {
                go(point(l, from, c.v0)); go(point(l, to, c.v0))
                if to == c.t1 { go(point(l, to, c.v1)) }
            } else if c.function != nil {
                if from == c.t0 { go(point(l, from, c.v0)) }
                let n = max(8, Int(wide / 1.25))
                var last: CGPoint?
                // Where it jumps, closer and closer: steps have upright edges.
                func see(_ t: Double, _ before: Double, _ depth: Int) {
                    let p = point(l, t, c.value(at: t))
                    if let q = last, depth < 7, abs(p.y - q.y) > 3 { let m = (before + t) / 2; see(m, before, depth + 1); see(t, m, depth + 1) } else { go(p); last = p }
                }
                var before = from
                for x in 0...n { let s = from + (to - from) * Double(x) / Double(n); see(s, before, 0); before = s }
                if to == c.t1 { go(point(l, to, c.v1)) }
            } else {
                let q = c.part(from, to).map { point(l, $0.t, $0.v) }
                go(low(q[0]))
                // (One that goes endlessly far up is as good as cut off.)
                if q.allSatisfy({ abs($0.y) < limit }) { moving.addCurve(to: q[3], control1: q[1], control2: q[2]); continue }
                for n in 1...200 { let u = Double(n) / 200; go(low(CGPoint(x: CubicEase.bezier(u, q[0].x, q[1].x, q[2].x, q[3].x), y: CubicEase.bezier(u, q[0].y, q[1].y, q[2].y, q[3].y)))) }
            }
        }
        return (moving, rest)
    }

    private func draw(_ l: Line, _ g: CGContext) {
        guard let tried = trial[l.ref] else { draw(l, g, faint: false); return }
        // The moves an ease is tried on: the curve they have steps back for the one they would get. The others stay as they are.
        let spans = spans(l), all = CGRect(x: 0, y: space.top, width: bounds.width, height: space.bottom - space.top)
        g.saveGState()
        g.addRect(all); g.addRects(spans); g.clip(using: .evenOdd)
        draw(l, g, faint: false)
        g.restoreGState()
        g.saveGState()
        g.clip(to: spans)
        draw(l, g, faint: true)
        g.setStrokeColor(Theme.accentBright.cgColor)
        g.setLineWidth(1.75)
        g.addPath(paths(l.with(tried), speed: speed).moving)
        g.strokePath()
        g.restoreGState()
    }

    private func draw(_ l: Line, _ g: CGContext, faint: Bool) {
        let p = paths(l, speed: speed), lit = l.front && !l.locked && !faint, hot: Bool
        if case .curve(let id, _, _) = under, gesture == nil { hot = id == l.id } else { hot = false }
        g.setLineJoin(.round)
        g.setLineCap(.butt)
        g.setStrokeColor(l.color.faded(lit ? 0.42 : 0.2).cgColor)
        g.setLineWidth(1)
        if !l.track.isAnimated { g.setLineDash(phase: 0, lengths: [4, 3]) }
        g.addPath(p.rest)
        g.strokePath()
        g.setLineDash(phase: 0, lengths: [])
        g.setStrokeColor(l.color.faded(lit ? 1 : (hot ? 0.85 : 0.45)).cgColor)
        g.setLineWidth(lit || hot ? 1.75 : 1.25)
        g.addPath(p.moving)
        g.strokePath()
        // What an expression makes of it.
        if !speed, let e = expressed[l.ref], e.count > 1 {
            let q = CGMutablePath()
            q.addLines(between: e.compactMap { s in s.v.count > l.dim ? point(l, s.t, s.v[l.dim]) : nil })
            g.setStrokeColor(l.color.blended(withFraction: 0.45, of: .white)?.faded(lit ? 0.8 : 0.35).cgColor ?? l.color.cgColor)
            g.setLineWidth(1)
            g.addPath(q)
            g.strokePath()
        }
    }

    /// The moves an ease would change, marked while the pointer is over it, and what they would look like with it.
    private var marked: [CurveState.Move] = []
    private var trial: [PropRef: CurveTrack] = [:]

    /// The marked moves of a line, from top to bottom.
    private func spans(_ l: Line) -> [CGRect] {
        let k = l.track.prop.keys
        return marked.filter { $0.prop == l.ref && $0.index + 1 < k.count }.map { m in
            let a = space.x(l.start + k[m.index].t), b = space.x(l.start + k[m.index + 1].t)
            return CGRect(x: a, y: space.top, width: b - a, height: space.bottom - space.top)
        }
    }

    private func drawMarked() {
        guard !marked.isEmpty else { return }
        Theme.accent.faded(0.09).setFill()
        for r in Set(marked.map(\.prop)) { if let l = lines.first(where: { $0.ref == r }) { for s in spans(l) { s.fill(using: .sourceOver) } } }
    }

    private func drawKeys(_ l: Line, _ g: CGContext, chosen on: Bool) {
        guard on || !isCrowded(l) else { return }
        let size = l.front ? 7.0 : 5.0, ink = l.color.faded(l.locked ? 0.4 : (l.front ? 1 : 0.6))
        for i in on ? chosen(l, in: seen(l)) : seen(l).filter({ !isChosen(l, $0) }) {
            let list = spots(l, i)
            if list.count == 2 {
                g.setStrokeColor(ink.faded(0.7).cgColor); g.setLineWidth(1)
                g.move(to: list[0].at); g.addLine(to: list[1].at); g.strokePath()
            }
            for s in list {
                guard s.at.x > -8, s.at.x < bounds.width + 8 else { continue }
                var hot = false
                if gesture == nil, case .key(let id, let j, _) = under, j == i, id == l.id { hot = true }
                let e = on || hot ? max(size, 7) + (hot ? 2 : 0) : size
                let q = CGRect(x: half(s.at.x - e / 2), y: half(s.at.y - e / 2), width: e, height: e)
                g.setFillColor(Theme.canvas.cgColor)
                g.fill(q.insetBy(dx: -1.5, dy: -1.5))
                if on {
                    g.setFillColor(Theme.accentBright.cgColor); g.fill(q)
                } else {
                    g.setStrokeColor((hot ? l.color : ink).cgColor); g.setLineWidth(1.5); g.stroke(q.insetBy(dx: 0.75, dy: 0.75))
                }
            }
        }
    }

    /// Texts and choices have no height: what they change to stands over each keyframe, as long as there is room until the next one.
    private func drawWords(_ l: Line) {
        guard l.track.nature == .switching, !l.track.isToggle || speed, !isCrowded(l) else { return }
        let k = l.track.prop.keys, r = seen(l), cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        let look: [NSAttributedString.Key: Any] = [.font: Theme.font(10.5, 520), .foregroundColor: Theme.text2, .paragraphStyle: cut]
        for i in r {
            // (Beside the line of a playhead that stands on it.)
            let at = spots(l, i)[0].at, x = at.x + 5, room = min(180, (i + 1 < k.count ? space.x(l.start + k[i + 1].t) : bounds.width) - x - 4)
            guard room > 10 else { continue }
            let word = (l.track.spec?.describe(k[i].v) ?? k[i].v.text).replacingOccurrences(of: "\n", with: " ") as NSString
            // (Of one that doesn't fit, a few letters have to.)
            guard room > min(28, word.size(withAttributes: look).width) else { continue }
            word.draw(with: NSRect(x: x, y: at.y - 20, width: room, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: look)
        }
    }

    private func drawKnobs(_ g: CGContext) {
        for k in knobs {
            var hot = false
            if case .knob(let id, let i, let into) = under { hot = id == k.line && i == k.key && into == k.into }
            let ink = Theme.accentBright.faded(k.quiet && !hot ? 0.5 : 1)
            g.setStrokeColor(ink.faded(0.75).cgColor)
            g.setLineWidth(1)
            g.move(to: k.from); g.addLine(to: k.at); g.strokePath()
            let r = hot ? 4.5 : 3.5, q = CGRect(x: k.at.x - r, y: k.at.y - r, width: 2 * r, height: 2 * r)
            g.setFillColor((k.quiet ? Theme.canvas : ink).cgColor)
            g.fillEllipse(in: q)
            if k.quiet { g.setStrokeColor(ink.cgColor); g.setLineWidth(1.25); g.strokeEllipse(in: q.insetBy(dx: 0.6, dy: 0.6)) }
        }
    }

    /// The handles of the box: across and down, -1 to 1.
    func boxHandles(_ b: NSRect) -> [(x: Int, y: Int, at: NSPoint)] {
        var out: [(Int, Int, NSPoint)] = []
        let flat = b.height < 26 || !lines.contains { chosen[$0.ref] != nil && $0.track.nature == .numbers && !$0.locked }, thin = b.width < 26
        for x in -1...1 { for y in -1...1 where x != 0 || y != 0 {
            if speed && y != 0 || flat && y != 0 || thin && x != 0 { continue }
            out.append((x, y, NSPoint(x: b.midX + b.width / 2 * Double(x), y: b.midY + b.height / 2 * Double(y))))
        } }
        return out
    }

    private func drawBox(_ g: CGContext) {
        if let m = marquee {
            Theme.accent.faded(0.12).setFill(); m.fill(using: .sourceOver)
            Theme.accent.faded(0.8).setStroke()
            let p = NSBezierPath(rect: m.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 1; p.stroke()
            return
        }
        guard let b = box else { return }
        g.setStrokeColor(Theme.accent.faded(0.45).cgColor)
        g.setLineWidth(1)
        g.stroke(CGRect(x: half(b.minX) + 0.5, y: half(b.minY) + 0.5, width: b.width.rounded(), height: b.height.rounded()))
        for h in boxHandles(b) {
            var hot = false
            if case .box(let x, let y) = under { hot = x == h.x && y == h.y }
            let e = hot ? 8.0 : 6.0, q = CGRect(x: half(h.at.x - e / 2 + 0.5), y: half(h.at.y - e / 2 + 0.5), width: e, height: e)
            g.setFillColor(Theme.canvas.cgColor); g.fill(q)
            g.setStrokeColor((hot ? Theme.accentBright : Theme.accent).cgColor); g.stroke(q.insetBy(dx: 0.5, dy: 0.5))
        }
    }

    private func drawGuides(_ g: CGContext) {
        Theme.accent.faded(0.9).setFill()
        for s in guides {
            if let t = s.time { NSRect(x: half(space.x(t)), y: space.top, width: 1, height: bounds.height).fill(using: .sourceOver) }
            if let v = s.value { NSRect(x: 0, y: half(space.y(v)), width: bounds.width, height: 1).fill(using: .sourceOver) }
        }
    }

    /// What is under the pointer: a dot on the curve with its value.
    private func drawPointer(_ g: CGContext) {
        guard gesture == nil, case .curve(let id, _, let t) = under, let l = line(id) else { return }
        let p = place(l, t)
        g.setFillColor(Theme.canvas.cgColor); g.fillEllipse(in: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
        g.setFillColor(l.color.cgColor); g.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
    }

    private static let strong = Theme.digits(10.5, .medium), quiet = Theme.font(10.5, 500)
    /// A small label next to the pointer: what is dragged and where it is, or the curve under the pointer.
    private func drawTag(_ g: CGContext) {
        guard let t = note else { return }
        let words = t.text.enumerated().filter { !$0.element.isEmpty }.map { i, x in Ink.line(x, i == 0 ? CurveGraph.strong : CurveGraph.quiet, i == 0 ? Theme.text : Theme.text2) }
        let gap = 7.0, w = words.reduce(16 - gap) { $0 + $1.width + gap }, h = 21.0
        var r = NSRect(x: t.at.x + 12, y: t.at.y - h - 10, width: w, height: h)
        if r.maxX > bounds.width - 4 { r.origin.x = t.at.x - w - 12 }
        if r.minY < space.top + 3 { r.origin.y = t.at.y + 14 }
        r.origin.x = Double(r.minX).clamped(4, max(4, bounds.width - w - 4)).rounded()
        r.origin.y = Double(r.minY).clamped(space.top + 3, max(space.top + 3, bounds.height - h - 3)).rounded()
        Theme.void.faded(0.94).setFill()
        let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.25, dy: 0.25), xRadius: 5, yRadius: 5)
        p.fill()
        Theme.edgeHover.faded(0.8).setStroke()
        p.lineWidth = 0.5
        p.stroke()
        var x = r.minX + 8
        for s in words { Ink.draw(s, at: CGPoint(x: x, y: r.midY + 4), in: g); x += s.width + gap }
    }
}

private extension SegmentCurve {
    /// The curve between two of its moments, as the four points of a Bézier.
    func part(_ a: Double, _ b: Double) -> [(t: Double, v: Double)] {
        let len = max(1e-9, t1 - t0), x1 = (h0.t - t0) / len, x2 = (h1.t - t0) / len
        let u0 = a > t0 ? CubicEase.solve((a - t0) / len, x1, x2) : 0, u1 = b < t1 ? CubicEase.solve((b - t0) / len, x1, x2) : 1
        /// Three times half way, each time by another share.
        func at(_ shares: [Double], _ p: [Double]) -> Double { shares.reduce(p) { p, k in zip(p, p.dropFirst()).map { $0 + ($1 - $0) * k } }[0] }
        return [[u0, u0, u0], [u0, u0, u1], [u0, u1, u1], [u1, u1, u1]].map { (at($0, [t0, h0.t, h1.t, t1]), at($0, [v0, h0.v, h1.v, v1])) }
    }
}
