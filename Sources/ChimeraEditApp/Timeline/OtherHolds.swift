import AppKit
import EditCore

/// Moves the selected keyframes. With Option the group stretches: the end that is further away stays where it is.
@MainActor
final class KeyHold: Hold {
    private let key: KeyRef
    private let onClick: () -> Void
    private var start: Set<KeyRef> = []
    private var snapper = Snapper([])
    /// How far they can go without leaving their clips.
    private var limits = -Double.infinity ... Double.infinity
    /// The first and the last of them, and the one in the hand, on the timeline.
    private var first = 0.0, last = 0.0, held = 0.0
    /// How much they can be stretched around the first and around the last one, for the same reason.
    private var most = (first: Double.infinity, last: Double.infinity)

    init(_ pane: TimelinePane, _ from: Pointer, _ key: KeyRef, onClick: @escaping () -> Void) { self.key = key; self.onClick = onClick; super.init(pane, from) }
    override var scrolls: Ways { .across }
    override var softens: Bool { false }
    override var threshold: CGFloat { 2 }
    override func click(_ p: Pointer) { onClick() }

    override func begin() {
        super.begin()
        start = model.keys
        var times: Set<Int> = [], lo = -Double.infinity, hi = Double.infinity
        first = .infinity; last = -.infinity
        for k in start {
            guard let c = base.clip(k.prop.clip) else { continue }
            let t = c.start + k.t
            times.insert(Int((t * 1000).rounded()))
            first = min(first, t); last = max(last, t)
            lo = max(lo, min(0, -k.t)); hi = min(hi, max(0, c.duration - k.t))
        }
        limits = min(lo, 0)...max(hi, 0)
        for k in start {
            guard let c = base.clip(k.prop.clip) else { continue }
            let t = c.start + k.t
            if t > first { most.first = min(most.first, max(1, (c.end - first) / (t - first))) }
            if t < last { most.last = min(most.last, max(1, (last - c.start) / (last - t))) }
        }
        held = (base.clip(key.prop.clip)?.start ?? 0) + key.t
        // Everything but where they come from.
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time).filter { $0.kind != .keyframe || !times.contains(Int(($0.t * 1000).rounded())) })
    }

    override func move(_ p: Pointer) {
        let f = base.frame
        var t = held + p.time - from.time, hit: SnapTarget?
        if p.option, last - first > f * 0.51 {
            let atStart = held - first < last - held, anchor = atStart ? last : first, most = atStart ? self.most.last : self.most.first
            if sticks(p), let s = snapper.snap([t], reach) { t += s.shift; hit = s.target }
            var k = max(f / (last - first), (t - anchor) / (held - anchor))
            if k > most { k = most; hit = nil }
            model.stretchKeys(from: start, around: anchor, by: k, gesture: "keys")
            stick(hit)
            tag([.init(text: "\(Int((k * 100).rounded())) %", color: Theme.accentBright), .init(text: base.clock((last - first) * k), color: Theme.text2)], p)
        } else {
            if sticks(p), let s = snapper.snap(first == last ? [t] : [t, t - held + first, t - held + last], reach) { t += s.shift; hit = s.target }
            let d = (t - held).clamped(limits.lowerBound, limits.upperBound)
            if abs(d - (t - held)) > f * 0.51 { hit = nil }
            model.moveKeys(by: d, from: start, gesture: "keys")
            stick(hit)
            let at = base.snapToFrame(held + d)
            tag([.init(text: base.clock(at)), .init(text: base.change(at - held), color: Theme.text2)], p)
        }
        pane.sync()
    }

    override func cancel() { model.keys = start }
}

/// A rectangle from an empty place: everything it touches is selected. From a keyframe row it takes keyframes, else clips; keyframes too when
/// it began beside a row and touches no clip.
@MainActor
final class MarqueeHold: Hold {
    private let inRows: Bool
    /// What was selected before.
    private var start = TimelinePane.Chosen()
    private var telling: DispatchWorkItem?
    init(_ pane: TimelinePane, _ from: Pointer, inRows: Bool) { self.inRows = inRows; super.init(pane, from) }
    override var scrolls: Ways { [.across, .down] }

    override func begin() {
        super.begin()
        start = pane.selected
    }

    override func move(_ p: Pointer) {
        let t0 = min(from.time, p.time), t1 = max(from.time, p.time), y0 = min(from.y, p.y), y1 = max(from.y, p.y), top = CGFloat(state.top)
        overlay.show(band: CGRect(x: CGFloat(state.x(t0)), y: y0 - top, width: CGFloat((t1 - t0) * state.perSecond), height: y1 - y0))
        func touchedKeys() -> Set<KeyRef> {
            var found = from.adds ? start.keys : []
            for b in scene.layout.bands { for (i, row) in b.rows.enumerated() {
                let mid = b.rowsTop + (CGFloat(i) + 0.5) * LaneLayout.row
                guard mid + 4 > y0, mid - 4 < y1 else { continue }
                for r in row.refs {
                    guard let k = scene.blocks[r.clip]?.clip, k.end > t0, k.start < t1, !pane.lanes.isLocked(k), let q = k.stored(r) else { continue }
                    for x in q.keys where k.start + x.t >= t0 && k.start + x.t <= t1 { found.insert(KeyRef(r, x.t)) }
                }
            } }
            return found
        }
        var touched: Set<ID> = []
        if !inRows { for b in scene.layout.bands where b.y < y1 && b.y + b.height > y0 { for k in scene.blocks(b.lane, t0, t1) { touched.formUnion(pane.lanes.family(k.clip.id, p.flags)) } } }
        var now = from.adds || inRows ? start : .init()
        if !touched.isSubset(of: now.clips) {
            let all = now.clips.union(touched)
            now = .init(clips: all, lead: model.leader(all))
        }
        now.keys = touched.isEmpty ? touchedKeys() : []
        guard now != pane.selected else { return }
        // The lanes show it at once. The rest of the window hears of it when the hand rests or lets go: for hundreds of clips the inspector is
        // busy for several frames, and the band would stutter.
        pane.ahead = now
        telling?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.tell() } }
        telling = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    private func tell() {
        telling?.cancel()
        guard let c = pane.ahead else { return }
        if !inRows { model.select(c.clips, lead: c.lead) }
        if c.keys != model.keys { model.keys = c.keys }
        pane.ahead = nil
    }

    override func end(_ p: Pointer) { tell(); if inRows || !model.keys.isEmpty { model.selectOwners() } }
    /// A click on nothing: nothing is selected, and the playhead comes here. Between keyframes it only lets go of them.
    override func click(_ p: Pointer) {
        if inRows { model.keys = []; return }
        pane.choose(p.adds ? pane.selected : .init(), playhead: scene.comp.snapToFrame(max(0, p.time))) {
            if !p.adds { model.clearSelection() }
            model.player.seek(p.time)
        }
    }
    override func cancel() {
        pane.ahead = start
        tell()
        (model.transition, model.marker, model.edge, model.effect, model.mask) = (start.transition, start.marker, start.edge, start.effect, start.mask)
    }
}

/// The hand: the timeline goes with the pointer.
@MainActor
final class PanHold: Hold {
    private var left = 0.0, top = 0.0
    override var threshold: CGFloat { 1 }
    override func down() { left = state.left; top = state.top; NSCursor.closedHand.set() }
    override func move(_ p: Pointer) {
        state.left = pane.clampLeft(left - Double(p.p.x - from.p.x) / state.perSecond)
        state.top = pane.clampTop(top - Double(p.p.y - from.p.y))
    }
    override func end(_ p: Pointer) {}
    override func cancel() { state.left = left; state.top = top }
}

/// The magnifier: a click comes closer, with Option it goes away, a drag shows just that span.
@MainActor
final class ZoomHold: Hold {
    override func move(_ p: Pointer) {
        let a = min(from.p.x, p.p.x), b = max(from.p.x, p.p.x)
        overlay.show(band: CGRect(x: a, y: -1, width: b - a, height: pane.lanes.bounds.height + 2))
        tag([.init(text: scene.comp.clock(abs(p.time - from.time)))], p)
    }
    override func end(_ p: Pointer) {
        let a = max(0, min(from.time, p.time)), b = max(from.time, p.time), z = model.zooms
        state.fit(a, max(a + state.width / z.upperBound, b))
    }
    override func click(_ p: Pointer) { pane.zoom(by: p.option ? 0.5 : 2, at: Double(p.p.x)) }
}

/// Drags the playhead along the ruler. It sticks lightly to cuts, markers, and the keyframes that are in sight.
@MainActor
final class ScrubHold: Hold {
    private var snapper = Snapper([])
    override var scrolls: Ways { .across }
    override var threshold: CGFloat { 0 }
    override func down() {
        snapper = Snapper(Timeline.snapTargets(model.comp, keyframes: !state.opened.isEmpty).filter { [state] in $0.kind != .keyframe || $0.clip.map(state.opened.contains) ?? false })
        go(from, scrubbing: true)
    }
    private func go(_ p: Pointer, scrubbing: Bool) {
        let t = max(0, p.time), hit = sticks(p) ? snapper.snap([t], 5 / state.perSecond) : nil
        stick(hit?.target)
        model.player.seek(t + (hit?.shift ?? 0), scrubbing: scrubbing)
    }
    override func move(_ p: Pointer) { go(p, scrubbing: true) }
    override func end(_ p: Pointer) { go(p, scrubbing: false) }
    override func click(_ p: Pointer) { go(p, scrubbing: false) }
    override func cancel() { model.player.seek(model.player.time) }
}

/// The marked range: its ends, all of it, or a new one from where the button went down.
@MainActor
final class RangeHold: Hold {
    enum Part { case start, end, all, new }
    private let part: Part
    private var snapper = Snapper([]), a = 0.0, b = 0.0
    init(_ pane: TimelinePane, _ from: Pointer, _ part: Part) { self.part = part; super.init(pane, from) }
    override var scrolls: Ways { .across }

    override func begin() {
        super.begin()
        a = base.rangeIn ?? 0
        b = base.rangeOut ?? base.duration
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time, keyframes: false).filter { $0.kind != .range })
        if part == .new { a = snapper.snap([from.time], sticks(from) ? reach : 0).map { from.time + $0.shift } ?? base.snapToFrame(max(0, from.time)) }
    }

    override func move(_ p: Pointer) {
        let d = p.time - from.time, f = base.frame
        /// Where an edge goes: to something near, or to the nearest frame.
        func place(_ t: Double) -> Double {
            if sticks(p), let s = snapper.snap([t], reach) { stick(s.target); return t + s.shift }
            stick(nil)
            return max(0, base.snapToFrame(t))
        }
        let x: Double, y: Double
        switch part {
        case .start: x = min(place(a + d), b - f).clamped(0, b); y = b
        case .end: x = a; y = max(a + f, place(b + d))
        case .new:
            let t = place(p.time)
            x = min(a, t); y = max(x + f, max(a, t))
        case .all:
            var s = d
            if sticks(p), let hit = snapper.snap([a + d, b + d], reach) { s += hit.shift; stick(hit.target) } else { stick(nil) }
            x = max(0, base.snapToFrame(a + s)); y = x + b - a
        }
        model.drag("Set Range", "range") { [base] q in q.edit(base.id) { $0.rangeIn = x; $0.rangeOut = y } }
        pane.sync()
        overlay.show(tag: [.init(text: "\(base.clock(x)) \u{2013} \(base.clock(y))"), .init(text: base.clock(y - x), color: Theme.text2)], at: CGPoint(x: p.p.x, y: RulerView.height + 52))
    }
    override func click(_ p: Pointer) { model.player.seek(p.time) }
}

/// Moves a marker.
@MainActor
final class MarkerHold: Hold {
    private let id: ID
    private var snapper = Snapper([]), at = 0.0
    init(_ pane: TimelinePane, _ from: Pointer, _ id: ID) { self.id = id; super.init(pane, from) }
    override var scrolls: Ways { .across }
    override func down() { pane.choose(.init(marker: id)) { model.select(marker: id) } }

    override func begin() {
        super.begin()
        at = base.markers.first { $0.id == id }?.t ?? 0
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time, keyframes: false).filter { $0.kind != .marker || abs($0.t - at) > 1e-6 })
    }
    override func move(_ p: Pointer) {
        var t = at + p.time - from.time, hit: SnapTarget?
        if sticks(p), let s = snapper.snap([t], reach) { t += s.shift; hit = s.target }
        t = max(0, base.snapToFrame(t))
        let id = id, to = t
        model.drag("Move Marker", "marker") { [base] q in
            q.edit(base.id) { c in
                guard let i = c.markers.firstIndex(where: { $0.id == id }) else { return }
                c.markers[i].t = to
                c.markers.sort { $0.t < $1.t }
            }
        }
        stick(hit)
        pane.sync()
        overlay.show(tag: [.init(text: base.clock(t)), .init(text: base.change(t - at), color: Theme.text2)], at: CGPoint(x: p.p.x, y: RulerView.height + 52))
    }
}
