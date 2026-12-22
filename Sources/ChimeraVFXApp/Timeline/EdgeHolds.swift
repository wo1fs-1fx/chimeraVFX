import AppKit
import VFXCore

/// Drags an edge of a clip: more or less of its source shows. On the magnetic lane what follows comes along.
@MainActor
final class TrimHold: Hold {
    private let id: ID
    private let atStart: Bool
    private var clip = Clip(id: "", kind: .null)
    /// Clips that are trimmed with it: selected ones, or linked ones, whose edge is at the same time.
    private var others: [ID] = []
    /// Another clip touches it there, so it can only get shorter.
    private var blocked = false
    private var limits = 0.0...0.0
    private var snapper = Snapper([])
    private var grip = 0.0
    private var ripples = false
    /// Clips behind a start that is being trimmed on the magnetic lane: they wait where they are until it is let go.
    private var waiting: [ID: LaneScene.Place] = [:]

    init(_ pane: TimelinePane, _ from: Pointer, _ id: ID, atStart: Bool) {
        self.id = id
        self.atStart = atStart
        super.init(pane, from)
    }

    override var scrolls: Ways { .across }
    override var softens: Bool { false }

    override func begin() {
        guard let p = model.project, let k = model.comp.clip(id) else { return }
        super.begin()
        model.edge = ClipEdge(id, atStart: atStart)
        clip = k
        ripples = base.magnetic && k.lane == 0
        let e = base.frame * 0.51
        grip = from.time - (atStart ? k.start : k.end)
        others = from.option ? [] : model.partners(k, atStart: atStart).map(\.id)
        blocked = !ripples && !from.option && Timeline.neighbor(k, after: !atStart, in: base) != nil
        limits = Timeline.trimLimits(k, atStart: atStart, ripple: ripples, comp: base, in: p)
        for o in others {
            guard let x = base.clip(o) else { continue }
            let l = Timeline.trimLimits(x, atStart: atStart, ripple: ripples || (base.magnetic && x.lane == 0), comp: base, in: p)
            let lo = max(limits.lowerBound, l.lowerBound), hi = max(lo, min(limits.upperBound, l.upperBound))
            limits = lo...hi
        }
        // What moves along with the edge is nothing to line up with.
        let along = Set(ripples ? base.clips.filter { $0.start >= k.end - e }.map(\.id) : [])
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time, moving: along.union(others).union([id])))
        if ripples, atStart {
            for x in base.clips where x.start >= k.start - e && x.id != id && !others.contains(x.id) { waiting[x.id] = scene.place(x.lane, x.start) }
        }
        scene.frozen = true
    }

    override var isStill: Bool { model.comp.clip(id).map { abs(atStart ? $0.duration - clip.duration : $0.end - clip.end) < base.frame * 0.5 } ?? true }

    /// Pictures stay where they are on the timeline while the start moves over them.
    override func filmStart(_ i: ID) -> Double? { atStart && (i == id || others.contains(i)) && clip.kind == .video ? clip.start : nil }

    override func move(_ p: Pointer) {
        var t = p.time - grip, hit: SnapTarget?
        if sticks(p), let s = snapper.snap([t], reach) { t += s.shift; hit = s.target }
        let f = base.frame, at = hit == nil ? base.snapToFrame(t) : t
        let to = at.clamped(limits.lowerBound, limits.upperBound), stopped = abs(to - at) > f * 0.51
        // The source ends here, not just the room.
        let dry = stopped && (atStart ? at < limits.lowerBound : at > limits.upperBound) && model.project.map { q in
            let h = Timeline.handles(clip, in: q), left = atStart ? h.before - (clip.start - to) : h.after - (to - clip.end)
            return left < f
        } ?? false
        if stopped { hit = nil }
        stick(hit)

        let id = id, all = [id] + others, comp = base.id
        model.drag(atStart ? "Trim Start" : "Trim End", "trim", edges: !from.option) { [atStart] q in Timeline.trim(Set(all), atStart: atStart, to: to, comp: comp, in: &q) }
        let edge = atStart ? clip.start : clip.end, d = to - edge
        if ripples, atStart {
            var places = waiting
            for i in all { if let x = base.clip(i) { places[i] = scene.place(x.lane, x.start + d) } }
            pane.lanes.hold(places)
        }
        pane.sync()
        if let b = scene.blocks[id] {
            overlay.light(pane.lanes.rect(b), atStart: atStart, color: dry ? Theme.bad : Theme.accentBright)
            model.player.peek(atStart ? b.clip.start : b.clip.end - f)
        }
        let long = atStart ? clip.end - to : to - clip.start
        var parts = [TagLayer.Part(text: base.change(d)), .init(text: base.clock(long), color: Theme.text2)]
        if dry { parts.append(.init(text: "No more source", color: Theme.bad, small: true)) } else if stopped, blocked { parts.append(.init(text: "\u{2325} moves the cut", color: Theme.accentBright, small: true)) }
        tag(parts, p)
    }

    override func click(_ p: Pointer) { pane.lanes.pick(id, p.flags); model.edge = ClipEdge(id, atStart: atStart) }
}

/// Moves the cut between two clips: one gets longer, the other shorter.
@MainActor
final class RollHold: Hold {
    private let left: Clip, right: Clip
    /// The transition at the cut that it was taken by: that stays selected.
    private let under: TransitionRef?
    private var snapper = Snapper([]), grip = 0.0

    init(_ pane: TimelinePane, _ from: Pointer, _ left: Clip, _ right: Clip, under: TransitionRef? = nil) { self.left = left; self.right = right; self.under = under; super.init(pane, from) }
    override var scrolls: Ways { .across }
    override var softens: Bool { false }

    override func begin() {
        super.begin()
        click(from)
        grip = from.time - right.start
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time, moving: [left.id, right.id]))
        scene.frozen = true
    }

    override func move(_ p: Pointer) {
        var t = p.time - grip, hit: SnapTarget?
        if sticks(p), let s = snapper.snap([t], reach) { t += s.shift; hit = s.target }
        let a = left.id, b = right.id, comp = base.id
        model.drag("Roll Edit", "roll") { q in Timeline.roll(a, b, to: t, comp: comp, in: &q) }
        pane.sync()
        guard let now = model.comp.clip(b) else { return }
        let dry = abs(now.start - base.snapToFrame(t)) > base.frame * 0.51
        if dry { hit = nil }
        stick(hit)
        model.player.peek(now.start)
        if let k = scene.blocks[b] { var r = pane.lanes.rect(k); r.origin.x -= 2; overlay.light(r, atStart: true, color: dry ? Theme.bad : Theme.accentBright) }
        var parts = [TagLayer.Part(text: "Roll", color: Theme.accentBright, small: true), .init(text: base.change(now.start - right.start))]
        if dry { parts.append(.init(text: "No more source", color: Theme.bad, small: true)) }
        tag(parts, p)
    }

    override func click(_ p: Pointer) { if let under { model.select(transition: under) } else { model.edge = ClipEdge(right.id, atStart: true, rolls: true) } }
}

/// Moves clips between their two neighbors: what comes before gets longer or shorter, what comes after starts later or earlier.
@MainActor
final class SlideHold: Hold {
    private let id: ID, ids: Set<ID>
    private var first = 0.0, last = 0.0
    private var snapper = Snapper([])
    /// One of the two that would give way is locked.
    private var isHeld = false
    init(_ pane: TimelinePane, _ from: Pointer, _ id: ID, _ ids: Set<ID>) { self.id = id; self.ids = ids; super.init(pane, from) }
    override var scrolls: Ways { .across }
    override var softens: Bool { false }

    override func begin() {
        super.begin()
        let list = base.clips.filter { ids.contains($0.id) }, l = base.clip(id)?.lane, e = base.frame * 0.51
        first = list.map(\.start).min() ?? 0
        last = list.map(\.end).max() ?? 0
        // The two that give way are nothing to line up with.
        let beside = base.clips.filter { $0.lane == l && (abs($0.end - first) < e || abs($0.start - last) < e) }
        isHeld = beside.contains(where: model.isLocked)
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time, moving: ids.union(beside.map(\.id))))
        scene.frozen = true
        NSCursor.closedHand.set()
    }

    override func move(_ p: Pointer) {
        var d = p.time - from.time, hit: SnapTarget?
        if sticks(p), let s = snapper.snap([first + d, last + d], reach) { d += s.shift; hit = s.target }
        let ids = ids, comp = base.id
        var went = 0.0
        model.drag("Slide Clip", "slide") { q in went = Timeline.slide(ids, by: d, comp: comp, in: &q) }
        pane.sync()
        let stopped = abs(went - base.snapToFrame(d)) > base.frame * 0.51
        stick(stopped ? nil : hit)
        // The picture it is cut to now.
        model.player.peek(max(0, first + went - base.frame))
        var parts = [TagLayer.Part(text: "Slide", color: Theme.accentBright, small: true), .init(text: base.change(went))]
        if stopped { parts.append(.init(text: isHeld ? "Locked beside it" : "No more source beside it", color: Theme.bad, small: true)) }
        tag(parts, p)
    }

    override func click(_ p: Pointer) { pane.lanes.pick(id, p.flags.subtracting(.option)) }
}

/// Shows an earlier or later part of the source; the clip stays where it is.
@MainActor
final class SlipHold: Hold {
    private let id: ID
    private var all: [Clip] = []
    init(_ pane: TimelinePane, _ from: Pointer, _ id: ID) { self.id = id; super.init(pane, from) }
    override var softens: Bool { false }

    override func begin() {
        super.begin()
        guard let k = base.clip(id) else { return }
        all = base.clips.filter { ($0.id == id || ($0.link != nil && $0.link == k.link && !pane.lanes.isLocked($0))) && $0.kind.hasSourceTime && ($0.props["timeRemap"]?.keys.isEmpty ?? true) }
        NSCursor.closedHand.set()
        if all.isEmpty { model.say(k.kind.hasSourceTime ? "This clip's time is keyframed: move its time remap keyframes instead." : "Only video, sound and compositions can be slipped.") }
    }

    override func move(_ p: Pointer) {
        guard let k = all.first(where: { $0.id == id }) else { return }
        // The pictures go with the pointer: to the right means earlier ones.
        let d = -base.snapToFrame(p.time - from.time), list = Set(all.map(\.id)), comp = base.id
        model.drag("Slip Clip", "slip") { q in Timeline.slip(list, by: k.reversed ? -d : d, comp: comp, in: &q) }
        pane.sync()
        guard let now = model.comp.clip(id) else { return }
        model.player.peek(k.start)
        let moved = (now.sourceIn - k.sourceIn) / k.speed * (k.reversed ? -1 : 1)
        var parts = [TagLayer.Part(text: base.change(moved)), .init(text: "from \(base.clock(now.sourceTime(at: 0)))", color: Theme.text2)]
        if abs(moved - d) > base.frame * 0.51 { parts.append(.init(text: "No more source", color: Theme.bad, small: true)) }
        tag(parts, p)
    }

    override func click(_ p: Pointer) { pane.lanes.pick(id, p.flags) }
}

/// Stretches a clip in time: the same part of its source plays slower or faster. What is linked to it gets the same speed.
@MainActor
final class StretchHold: Hold {
    private let id: ID
    private let atStart: Bool
    private var clip = Clip(id: "", kind: .null), all: Set<ID> = [], snapper = Snapper([]), grip = 0.0
    init(_ pane: TimelinePane, _ from: Pointer, _ id: ID, atStart: Bool) { self.id = id; self.atStart = atStart; super.init(pane, from) }
    override var scrolls: Ways { .across }
    override var softens: Bool { false }

    override func begin() {
        super.begin()
        guard let k = base.clip(id) else { return }
        clip = k
        let family = Timeline.linked([id], in: base)
        all = [id]
        if k.kind.hasSourceTime { for x in base.clips where family.contains(x.id) && x.kind.hasSourceTime && !pane.lanes.isLocked(x) { all.insert(x.id) } }
        grip = from.time - (atStart ? k.start : k.end)
        let along = Set(base.magnetic && k.lane == 0 ? base.clips.filter { $0.start >= k.end - 1e-6 }.map(\.id) : [])
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time, moving: along.union(all)))
        scene.frozen = true
    }

    override func move(_ p: Pointer) {
        var t = p.time - grip, hit: SnapTarget?
        if sticks(p), let s = snapper.snap([t], reach) { t += s.shift; hit = s.target }
        let main = base.magnetic && clip.lane == 0, long = max(base.frame, base.snapToFrame(atStart ? clip.end - t : t - clip.start))
        let speed = (clip.speed * clip.duration / long).clamped(0.05, 20), k = clip, comp = base.id, atStart = atStart, all = all
        model.drag("Change Speed", "stretch") { q in
            Timeline.setSpeed(all, speed, comp: comp, in: &q)
            q.edit(comp) { c in
                guard let i = c.index(k.id) else { return }
                // Texts and shapes have no speed of their own: only their keyframes stretch.
                if !k.kind.hasSourceTime { c.clips[i].speed = k.speed }
                // From the start, the end is what stays.
                let by = c.snapToFrame(max(0, k.end - c.clips[i].duration)) - c.clips[i].start
                if atStart, !main { for j in c.clips.indices where all.contains(c.clips[j].id) { c.clips[j].start = max(0, c.snapToFrame(c.clips[j].start + by)) } }
            }
        }
        stick(hit)
        pane.sync()
        guard let b = scene.blocks[id] else { return }
        overlay.light(pane.lanes.rect(b), atStart: atStart)
        let percent = Calc.text(100 * k.speed * k.duration / b.clip.duration, digits: 1)
        tag([.init(text: "\(percent) %", color: Theme.accentBright), .init(text: base.clock(b.clip.duration), color: Theme.text2)], p)
    }

}

/// Changes how long a transition takes. Centered ones grow on both sides of the cut.
@MainActor
final class TransitionHold: Hold {
    private let ref: TransitionRef
    /// The end that is dragged.
    private let atStart: Bool
    private var window: TransitionWindow?, snapper = Snapper([])
    init(_ pane: TimelinePane, _ from: Pointer, _ ref: TransitionRef, atStart: Bool) { self.ref = ref; self.atStart = atStart; super.init(pane, from) }
    override var softens: Bool { false }
    override func begin() {
        super.begin()
        window = pane.lanes.window(ref)
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time, moving: Set([window?.from, window?.to].compactMap { $0 })))
        model.select(transition: ref)
    }

    override func move(_ p: Pointer) {
        guard let w = window else { return }
        let edge = atStart ? w.start : w.end, hit = sticks(p) ? snapper.snap([edge + p.time - from.time], reach) : nil
        stick(hit?.target)
        let cut = w.from != nil && w.to != nil, d = (p.time - from.time + (hit?.shift ?? 0)) * (atStart ? -1 : 1)
        // One that starts or ends at its cut, or at the free end of a clip, grows on one side only.
        let both = cut && w.transition.align == .center
        let longest = min(base.clip(w.from)?.duration ?? .infinity, base.clip(w.to)?.duration ?? .infinity), f = base.frame
        let long = base.snapToFrame(w.end - w.start + d * (both ? 2 : 1)).clamped(f * 2, max(f * 2, longest))
        let ref = ref, comp = base.id
        model.drag("Transition Length", "transition length") { q in
            q.edit(comp) { c in
                guard let i = c.index(ref.clip) else { return }
                if ref.atStart { c.clips[i].transitionIn?.duration = long } else { c.clips[i].transitionOut?.duration = long }
            }
        }
        pane.sync()
        tag([TagLayer.Part(text: base.clock(long)), .init(text: base.change(long - (w.end - w.start)), color: Theme.text2)], p)
    }

    override func click(_ p: Pointer) { model.select(transition: ref) }
}

/// The volume line of a sound: up is louder. A keyframe on it moves by itself, the line between two takes both along.
@MainActor
final class VolumeHold: Hold {
    private let id: ID
    private let key: Double?
    private var prop = Prop(.number(100)), rect = CGRect.zero, start = 100.0, duration = 0.0, snapper = Snapper([])
    init(_ pane: TimelinePane, _ from: Pointer, _ id: ID, key: Double?) { self.id = id; self.key = key; super.init(pane, from) }
    override var softens: Bool { false }

    override func begin() {
        super.begin()
        guard let b = scene.blocks[id], let s = pane.lanes.soundRect(b, pane.lanes.rect(b)) else { return }
        prop = b.clip.prop("volume")
        rect = s
        duration = b.clip.duration
        start = key.flatMap { k in prop.keyIndex(at: k).map { prop.keys[$0].v.number } } ?? prop.keyed(at: from.time - b.clip.start, path: false).number
        if let key {
            let at = b.clip.start + key
            snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time).filter { $0.kind != .keyframe || abs($0.t - at) > 1e-3 })
        }
        NSCursor.resizeUpDown.set()
    }

    override func move(_ p: Pointer) {
        guard rect.height > 0, let k = base.clip(id) else { return }
        // Fine steps with Option; full volume holds on lightly.
        let dy = (p.p.y - from.p.y) * (p.option ? 0.2 : 1), at = ClipPainter.height(ofVolume: start, in: rect, most: 400) + dy
        var v = ClipPainter.volume(atHeight: at, in: rect).rounded()
        if !p.command, abs(ClipPainter.height(ofVolume: 100, in: rect) - at) < 2 { v = 100 }
        let gain = v - start, here = from.time - k.start
        var q = prop
        if let key, let i = q.keyIndex(at: key) {
            q.keys[i].v = .number(v)
            let to = k.start + key + p.time - from.time, hit = sticks(p) && !p.shift ? snapper.snap([to], reach) : nil
            stick(hit?.target)
            let t = p.shift ? key : base.snapToFrame(to + (hit?.shift ?? 0)) - k.start
            let lo = i > 0 ? q.keys[i - 1].t + base.frame : 0, hi = i + 1 < q.keys.count ? q.keys[i + 1].t - base.frame : duration
            q.keys[i].t = t.clamped(lo, max(lo, hi))
        } else if q.keys.isEmpty { q.value = .number(v) } else {
            // The keyframes at both sides of the pointer.
            let next = q.keys.firstIndex { $0.t > here } ?? q.keys.count
            for i in [next - 1, next] where q.keys.indices.contains(i) { q.keys[i].v = .number((q.keys[i].v.number + gain).clamped(0, 400)) }
        }
        let id = id, comp = base.id
        model.drag("Change Volume", "volume") { r in r.edit(comp) { c in if let i = c.index(id) { c.clips[i].store(PropRef(id, "volume"), q) } } }
        pane.sync()
        tag([.init(text: "\(Int(v)) %"), .init(text: VolumeHold.decibels(v), color: Theme.text2)], p)
    }

    static func decibels(_ percent: Double) -> String {
        guard percent > 0.05 else { return "silent" }
        let d = 20 * log10(percent / 100)
        return (d >= 0.05 ? "+" : (d <= -0.05 ? "\u{2212}" : "")) + String(format: "%.1f dB", abs(d))
    }

    override func click(_ p: Pointer) {
        guard p.option, key == nil, let k = model.comp.clip(id) else { pane.lanes.pick(id, p.flags); return }
        // Option-click puts a keyframe on the line.
        let t = model.comp.snapToFrame(p.time) - k.start, v = prop(k).keyed(at: t, path: false)
        model.change(PropRef(id, "volume"), "Add Keyframe") { $0.setKey(t, v, path: false, tolerance: model.tolerance) }
    }
    private func prop(_ k: Clip) -> Prop { k.prop("volume") }
}

/// How long a sound takes to come up or go away.
@MainActor
final class FadeHold: Hold {
    private let id: ID
    private let atStart: Bool
    private var snapper = Snapper([])
    init(_ pane: TimelinePane, _ from: Pointer, _ id: ID, atStart: Bool) { self.id = id; self.atStart = atStart; super.init(pane, from) }
    override var softens: Bool { false }
    override var threshold: CGFloat { 1 }
    override func begin() {
        super.begin()
        // (The end of what the fade begins with is no fade at all.)
        snapper = Snapper(Timeline.snapTargets(base, playhead: model.player.time, moving: [id]))
        NSCursor.resizeLeftRight.set()
    }

    override func move(_ p: Pointer) {
        guard let k = base.clip(id) else { return }
        let other = k.prop(atStart ? "fadeOut" : "fadeIn").value.number
        // The first few points mean none at all.
        let none = (atStart ? p.time - k.start : k.end - p.time) * state.perSecond < 7, hit = sticks(p) && !none ? snapper.snap([p.time], reach) : nil
        stick(hit?.target)
        let at = p.time + (hit?.shift ?? 0), t = none ? 0 : base.snapToFrame(atStart ? at - k.start : k.end - at).clamped(0, max(0, k.duration - other))
        let name = atStart ? "fadeIn" : "fadeOut", id = id, comp = base.id
        model.drag(atStart ? "Fade In" : "Fade Out", "fade") { q in q.edit(comp) { c in if let i = c.index(id) { c.clips[i].store(PropRef(id, name), Prop(.number(t))) } } }
        pane.sync()
        tag([.init(text: atStart ? "Fade in" : "Fade out", color: Theme.text2, small: true), .init(text: base.clock(t))], p)
    }

    override func click(_ p: Pointer) { pane.lanes.pick(id, p.flags) }
}
