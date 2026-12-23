import Foundation

/// What a transition does to the timeline: which clips it mixes, and when.
public struct TransitionWindow: Hashable, Sendable {
    /// The outgoing clip, or nil when the incoming one appears from nothing.
    public let from: ID?
    /// The incoming clip, or nil when the outgoing one goes away.
    public let to: ID?
    public let start: Double
    public let end: Double
    public let transition: Transition
    /// The clip that owns it, and which side of it.
    public let owner: ID
    public let atStart: Bool

    /// True while it runs (its end belongs to what comes after it).
    public func contains(_ t: Double) -> Bool { t >= start - .sameTime && t < end - .sameTime }

    /// 0…1 through the transition, eased.
    public func progress(at t: Double) -> Double {
        guard end > start else { return 1 }
        let x = ((t - start) / (end - start)).clamped(0, 1)
        return Easing.named(transition.ease)?(x) ?? x
    }

    /// How far it gets while a camera's shutter is open, which is half a frame: what motion blur has to cover. Nothing at a jump and at
    /// both ends, where the pictures stand still.
    public func shutter(at t: Double, frame: Double) -> Double {
        let now = progress(at: t)
        return 2 * min(abs(now - progress(at: t - frame / 4)), abs(progress(at: t + frame / 4) - now))
    }
}

/// A time things can snap to, and what it is.
public struct SnapTarget: Hashable, Sendable {
    /// What people aim at first comes first.
    public enum Kind: Int, Sendable, Comparable {
        case playhead = 0, clipEdge, marker, range, boundary, bar, beat, transition, keyframe
        public static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }
    public let t: Double
    public let kind: Kind
    /// "end of Intro", "beat 12", "playhead".
    public let label: String
    public let clip: ID?
    public init(_ t: Double, _ kind: Kind, _ label: String, clip: ID? = nil) { self.t = t; self.kind = kind; self.label = label; self.clip = clip }
}

public enum Timeline {
    /// The shortest a clip can get: one frame.
    public static func minimum(_ c: Comp) -> Double { c.frame }

    // MARK: Looking things up

    /// Clips of a lane, left to right.
    public static func lane(_ i: Int, of c: Comp) -> [Clip] { c.clips.filter { $0.lane == i }.sorted { $0.start < $1.start } }

    /// The lanes in use, top to bottom, always with the main lane.
    public static func lanes(_ c: Comp) -> [Int] {
        let used = Set(c.clips.map(\.lane)).union([0])
        return Array(((used.min() ?? 0)...(used.max() ?? 0)).reversed())
    }

    /// The clip whose start (or end) touches this one's end (or start) on the same lane.
    public static func neighbor(_ clip: Clip, after: Bool, in c: Comp) -> Clip? {
        let e = c.frame * 0.51
        return c.clips.first { $0.lane == clip.lane && $0.id != clip.id && abs(after ? $0.start - clip.end : $0.end - clip.start) < e }
    }

    /// The same for many clips: knows which of them start and end where.
    private struct Edges {
        private struct Place: Hashable { let lane: Int, frame: Int }
        private let comp: Comp
        private var starts: [Place: [Int]] = [:], ends: [Place: [Int]] = [:]
        init(_ c: Comp) {
            comp = c
            for (i, k) in c.clips.enumerated() {
                starts[Place(lane: k.lane, frame: c.rate.nearestFrame(k.start)), default: []].append(i)
                ends[Place(lane: k.lane, frame: c.rate.nearestFrame(k.end)), default: []].append(i)
            }
        }
        func neighbor(_ k: Clip, after: Bool) -> Clip? {
            let edge = after ? k.end : k.start, n = comp.rate.nearestFrame(edge), e = comp.frame * 0.51
            return (n - 1...n + 1).flatMap { (after ? starts : ends)[Place(lane: k.lane, frame: $0)] ?? [] }.sorted().lazy.map { comp.clips[$0] }
                .first { $0.id != k.id && abs((after ? $0.start : $0.end) - edge) < e }
        }
    }

    /// True when nothing on the lane overlaps the span (apart from `except`).
    public static func isFree(_ lane: Int, _ a: Double, _ b: Double, in c: Comp, except: Set<ID> = []) -> Bool {
        let e = c.frame * 0.51
        return !c.clips.contains { $0.lane == lane && !except.contains($0.id) && $0.start < b - e && $0.end > a + e }
    }

    /// These clips and all that are linked to them.
    public static func linked(_ ids: Set<ID>, in c: Comp) -> Set<ID> {
        let links = Set(c.clips.filter { ids.contains($0.id) }.compactMap(\.link))
        return links.isEmpty ? ids : ids.union(c.clips.filter { $0.link.map(links.contains) ?? false }.map(\.id))
    }

    /// These clips and all they stay together with: what is linked to them, and what gives them their shape.
    public static func together(_ ids: Set<ID>, in c: Comp) -> Set<ID> {
        let groups = Groups(c.clips, magnetic: c.magnetic)
        var all = ids, n = 0
        while all.count > n {
            n = all.count
            let own = c.clips.filter { all.contains($0.id) }, names = Set(own.compactMap { groups[$0] })
            all.formUnion(own.compactMap { $0.matte?.clip } + c.clips.filter { groups[$0].map(names.contains) ?? false }.map(\.id))
        }
        return all
    }

    /// Those of some clips that stay as they are when a stretch of time is cut out and they aren't to be cut: what reaches into it, with all it
    /// stays together with. What only begins after it goes along with the pictures there.
    public static func kept(_ keep: Set<ID>, _ from: Double, _ to: Double, in c: Comp) -> Set<ID> {
        guard !keep.isEmpty else { return [] }
        let a = c.snapToFrame(max(0, from)), b = c.snapToFrame(to), e = c.frame * 0.51, all = together(keep, in: c)
        return together(Set(c.clips.filter { all.contains($0.id) && $0.start < b - e && $0.end > a + e }.map(\.id)), in: c)
    }

    /// What goes of a stretch of time when it is cut out: not the parts in which a clip of the magnetic main lane is kept.
    public static func free(_ keep: Set<ID>, _ from: Double, _ to: Double, in c: Comp) -> [(from: Double, to: Double)] {
        let a = c.snapToFrame(max(0, from)), b = c.snapToFrame(to), e = c.frame * 0.51, all = c.magnetic ? kept(keep, a, b, in: c) : []
        var out: [(from: Double, to: Double)] = [], t = a
        for k in lane(0, of: c) where all.contains(k.id) && k.start < b - e && k.end > a + e {
            if k.start > t + e { out.append((t, k.start)) }
            t = max(t, k.end)
        }
        if b > t + e { out.append((t, b)) }
        return out
    }

    /// The nearest lane with room, starting from `lane` and going up (or down for sound). Not one that is locked, and no other one that is
    /// hidden or muted: there the clip would be gone.
    public static func freeLane(from lane: Int, _ a: Double, _ b: Double, in c: Comp, down: Bool = false, except: Set<ID> = []) -> Int {
        var l = lane
        while !isFree(l, a, b, in: c, except: except) || c.lane(l).locked || (l != lane && !isOpen(l, in: c)) { l += down ? -1 : 1; if l == 0 { l += down ? -1 : 1 } }
        return l
    }
    public static func isOpen(_ l: Int, in c: Comp) -> Bool { let x = c.lane(l); return !(x.locked || x.hidden || x.muted) }

    /// Makes room above the main lane: what lies on `lane` and higher goes one up, together with the names and switches of its lanes.
    public static func openLane(_ lane: Int, in c: inout Comp) {
        guard lane > 0 else { return }
        for i in c.clips.indices where c.clips[i].lane >= lane { c.clips[i].lane += 1 }
        c.lanes = Dictionary(uniqueKeysWithValues: c.lanes.map { ($0 >= lane ? $0 + 1 : $0, $1) })
    }

    /// The lanes for a composition made of some clips, `down` by so many, when it lies on `lane` as a clip: what is hidden or muted with its
    /// lane stays so in there, unless all of it is by that lane.
    public static func lanes(for clips: [Clip], down: Int, on lane: Int, in c: Comp) -> [Int: Lane] {
        let out = c.lane(lane)
        return Dictionary(clips.map { ($0.lane, c.lane($0.lane)) }.map { n, l in (n - down, Lane(name: l.name, muted: l.muted && !out.muted, hidden: l.hidden && !out.hidden)) }, uniquingKeysWith: { a, _ in a })
            .filter { $1 != Lane() }
    }

    /// Longest a clip can be from its in-point, or nil when it can go on forever (pictures, text, shapes).
    public static func sourceLength(_ clip: Clip, in p: Project) -> Double? {
        guard clip.kind.hasSourceTime else { return nil }
        if clip.kind == .comp { return p.comp(clip.comp).map { $0.duration } }
        guard let m = p.item(clip.media), m.duration > 0 else { return nil }
        return m.duration
    }

    /// Unused source before and after what a clip shows, in timeline seconds.
    public static func handles(_ clip: Clip, in p: Project) -> (before: Double, after: Double) {
        guard let len = sourceLength(clip, in: p), clip.props["timeRemap"]?.keys.isEmpty ?? true else { return (.infinity, .infinity) }
        let head = clip.sourceIn / clip.speed, tail = (len - clip.sourceIn - clip.sourceDuration) / clip.speed
        return clip.reversed ? (max(0, tail), max(0, head)) : (max(0, head), max(0, tail))
    }

    // MARK: Transitions

    /// Every transition with the clips it mixes. A cut has at most one: the incoming clip's wins over the outgoing one's.
    /// With `time` only those that can run then.
    public static func transitions(_ c: Comp, near time: Double? = nil) -> [TransitionWindow] {
        var out: [TransitionWindow] = []
        /// They reach no farther from their edge than they are long.
        func matters(_ t: Transition, _ edge: Double) -> Bool { time.map { abs($0 - edge) <= t.duration + c.frame } ?? true }
        // Going through all clips for each of many would take long.
        let edges = time == nil && c.clips.reduce(0, { $0 + ($1.transitionIn == nil ? 0 : 1) + ($1.transitionOut == nil ? 0 : 1) }) > 12 ? Edges(c) : nil
        func neighbor(_ k: Clip, after: Bool, in c: Comp) -> Clip? { edges.map { $0.neighbor(k, after: after) } ?? Timeline.neighbor(k, after: after, in: c) }
        for k in c.clips {
            if let t = k.transitionIn, matters(t, k.start) {
                let prev = neighbor(k, after: false, in: c)
                let d = min(t.duration, k.duration, prev?.duration ?? .infinity)
                let a = prev == nil || t.align == .start ? k.start : (t.align == .end ? k.start - d : k.start - d / 2)
                out.append(TransitionWindow(from: prev?.id, to: k.id, start: a, end: a + d, transition: t, owner: k.id, atStart: true))
            }
            if let t = k.transitionOut, matters(t, k.end) {
                let next = neighbor(k, after: true, in: c)
                if next?.transitionIn != nil { continue }
                let d = min(t.duration, k.duration, next?.duration ?? .infinity)
                let a = next == nil || t.align == .end ? k.end - d : (t.align == .start ? k.end : k.end - d / 2)
                out.append(TransitionWindow(from: k.id, to: next?.id, start: a, end: a + d, transition: t, owner: k.id, atStart: false))
            }
        }
        return out
    }

    /// A new transition for an end of a clip, as its kind usually is, but never longer than half of a clip it joins: each should still be
    /// seen on its own. It takes over the place of the one that is there, and the length and curve somebody gave that.
    public static func newTransition(_ type: String, on k: Clip, atStart: Bool, duration: Double? = nil, params: [String: Prop] = [:], in c: Comp) -> Transition {
        let most = min(k.duration, neighbor(k, after: !atStart, in: c)?.duration ?? .infinity)
        func usual(_ type: String) -> Transition { var t = Transition(type: type, params: params); t.duration = min(t.duration, most / 2); return t }
        var t = usual(type)
        if let d = duration { t.duration = min(d, most) }
        guard let old = atStart ? k.transitionIn : k.transitionOut else { return t }
        let was = usual(old.type)
        t.align = old.align
        if abs(old.duration - was.duration) > 1e-6 { t.duration = old.duration }
        if old.ease != was.ease { t.ease = old.ease }
        return t
    }

    // MARK: Snapping

    /// Everything a drag can snap to. `moving` clips don't snap to themselves.
    public static func snapTargets(_ c: Comp, playhead: Double? = nil, moving: Set<ID> = [], keyframes: Bool = true) -> [SnapTarget] {
        var out: [SnapTarget] = []
        if let p = playhead { out.append(SnapTarget(p, .playhead, "playhead")) }
        for k in c.clips where !moving.contains(k.id) {
            out.append(SnapTarget(k.start, .clipEdge, "start of \(k.name)", clip: k.id))
            out.append(SnapTarget(k.end, .clipEdge, "end of \(k.name)", clip: k.id))
            guard keyframes else { continue }
            let all = Array(k.props.values) + k.effects.flatMap { Array($0.params.values) } + k.masks.flatMap { Array($0.props.values) }, name = "keyframe on \(k.name)"
            // Several properties often have one at the same moment.
            var once: Set<Int> = []
            for q in all { for key in q.keys where key.t > 0 && key.t < k.duration && once.insert(Int(key.t * 1000)).inserted { out.append(SnapTarget(k.start + key.t, .keyframe, name, clip: k.id)) } }
        }
        for w in transitions(c) where ![w.owner, w.from, w.to].contains(where: { $0.map(moving.contains) ?? false }) {
            let name = EffectRegistry.shared[w.transition.type]?.name ?? "transition"
            out.append(SnapTarget(w.start, .transition, "start of \(name)", clip: w.owner))
            out.append(SnapTarget(w.end, .transition, "end of \(name)", clip: w.owner))
        }
        var beat = 0, bar = 0
        for m in c.markers.sorted(by: { $0.t < $1.t }) {
            var (kind, name) = (SnapTarget.Kind.marker, "marker")
            if m.kind == .beat {
                beat += 1; (kind, name) = (.beat, "beat \(beat)")
                if m.bar == true { bar += 1; (kind, name) = (.bar, "bar \(bar)") }
            }
            out.append(SnapTarget(m.t, kind, m.name.isEmpty ? name : m.name))
        }
        if let a = c.rangeIn { out.append(SnapTarget(a, .range, "range start")) }
        if let b = c.rangeOut { out.append(SnapTarget(b, .range, "range end")) }
        out.append(SnapTarget(0, .boundary, "start"))
        if let d = c.fixedDuration { out.append(SnapTarget(d, .boundary, "end")) }
        return out
    }

    /// The best target within `tolerance` seconds of any of the dragged edges: the shift to apply and what it lands on.
    /// The nearest one wins; among equally near ones the kind that matters most does.
    public static func snap(_ edges: [Double], to targets: [SnapTarget], tolerance: Double) -> (shift: Double, target: SnapTarget)? {
        var best: (Double, SnapTarget)?
        for t in targets {
            for e in edges {
                let d = t.t - e
                guard abs(d) <= tolerance else { continue }
                if let b = best {
                    let nearer = abs(d) < abs(b.0) - 1e-6, equal = abs(abs(d) - abs(b.0)) <= 1e-6
                    if nearer || (equal && t.kind < b.1.kind) { best = (d, t) }
                } else {
                    best = (d, t)
                }
            }
        }
        return best.map { (shift: $0.0, target: $0.1) }
    }

    // MARK: Adding

    public enum Placement: String, Sendable, CaseIterable {
        /// Goes to the nearest lane with room; nothing else moves.
        case free
        /// Pushes later clips on the lane to the right.
        case insert
        /// Replaces what is under it.
        case overwrite
        /// After the last clip on the lane.
        case append
    }

    /// Puts a clip on the timeline and returns where it ended up. On the magnetic main lane clips always sit end to end.
    @discardableResult
    public static func place(_ clip: Clip, _ how: Placement, in c: inout Comp) -> Clip {
        var k = clip
        k.start = max(0, c.snapToFrame(k.start))
        k.duration = max(c.frame, c.snapToFrame(k.duration))
        let magnetic = c.magnetic && k.lane == 0
        switch how {
        case .append:
            k.start = c.snapToFrame(lane(k.lane, of: c).last?.end ?? 0)
            c.clips.append(k)
        case .free where !magnetic:
            k.lane = freeLane(from: k.lane, k.start, k.end, in: c, down: k.lane < 0 || k.kind == .audio)
            c.clips.append(k)
        case .overwrite:
            if magnetic { k.start = joining(k.start, in: c) }
            clear(k.lane, k.start, k.end, in: &c)
            c.clips.append(k)
        case .insert, .free:
            k.start = cut(near: k.start, lane: k.lane, in: c)
            if magnetic { return insert([k], in: &c)[0] }
            push(c, [(k.lane, k.start, k.duration)], in: &c)
            c.clips.append(k)
            untangle(&c)
        }
        if magnetic { pack(&c) }
        return c.clip(k.id) ?? k
    }

    /// Where a clip begins that is written over the magnetic main lane: beyond its end it joins the last clip. (Put down where it was to begin and closed
    /// up afterwards, it took along all that lay there by itself.)
    public static func joining(_ t: Double, in c: Comp) -> Double { min(t, c.snapToFrame(lane(0, of: c).last?.end ?? 0)) }

    /// Puts several clips on the timeline as they lie to each other, like copies of some that belong together, and returns them as they
    /// lie then. On the magnetic main lane theirs go in at one cut, end to end, and the others keep their place over them.
    @discardableResult
    public static func place(_ clips: [Clip], in c: inout Comp) -> [Clip] {
        let row = Row(c.magnetic ? clips : []), main = row.clips
        var put: [ID: Clip] = [:], rest = clips
        if let first = main.first {
            var new = main.map { k in var n = k; n.duration = max(c.frame, c.snapToFrame(k.duration)); return n }
            new[0].start = cut(near: max(0, c.snapToFrame(first.start)), lane: 0, in: c)
            for k in insert(new, in: &c) { put[k.id] = k }
            rest = clips.filter { put[$0.id] == nil }.map { k in
                let m = row.owner(k) ?? main.last { $0.start <= row.head(k).start } ?? first
                return moved(k, to: k.start + (put[m.id]?.start ?? m.start) - m.start, cut: row.groups.keepsStep(k, with: m), c)
            }
        }
        for k in lay(rest, in: &c) { put[k.id] = k }
        return clips.compactMap { put[$0.id] }
    }

    /// Adds clips on the nearest lanes with room, from the main lane outwards. What lay in front of another one of them still does: a
    /// title doesn't end up behind its plate because something is in the way of the plate.
    @discardableResult
    private static func lay(_ list: [Clip], in c: inout Comp) -> [Clip] {
        var taken = Taken(c), put: [Clip] = []
        // Where those of a lane went, by the lane they came from.
        var went: [Int: [(start: Double, end: Double, lane: Int)]] = [:]
        for var k in list.sorted(by: { (abs($0.lane), $0.start) < (abs($1.lane), $1.start) }) {
            let l = k.lane
            k.start = max(0, c.snapToFrame(k.start))
            k.duration = max(c.frame, c.snapToFrame(k.duration))
            var from = l
            for (lower, row) in went where l > 0 && lower >= 0 && lower < l { for x in row where x.start < k.end - 1e-6 && x.end > k.start + 1e-6 { from = max(from, x.lane + 1) } }
            // (Below the main lane, too, but sound is in front of nothing.)
            for (higher, row) in went where higher < 0 && higher > l && k.kind != .audio { for x in row where x.start < k.end - 1e-6 && x.end > k.start + 1e-6 { from = min(from, x.lane - 1) } }
            while from != l, !isOpen(from, in: c) { from += l > 0 ? 1 : -1 }
            k.lane = taken.freeLane(from: from, k, down: l < 0 || k.kind == .audio)
            taken.add(k)
            if l >= 0 || k.kind != .audio { went[l, default: []].append((k.start, k.end, k.lane)) }
            put.append(k)
        }
        c.clips += put
        return put
    }

    /// The cut of a lane nearest to a time, so no clip is split by surprise. Between clips it is the time itself.
    private static func cut(near t: Double, lane: Int, in c: Comp) -> Double {
        guard let under = c.clips.first(where: { $0.lane == lane && $0.start < t - 1e-6 && $0.end > t + 1e-6 }) else { return t }
        return c.snapToFrame(t - under.start < under.end - t ? under.start : under.end)
    }

    /// Clips that go into the magnetic main lane together, from the start of the first one on. That has to be a cut.
    private static func insert(_ new: [Clip], in c: inout Comp, except: Set<ID> = []) -> [Clip] {
        let old = c, e = c.frame * 0.51, t = new.first?.start ?? 0, long = new.reduce(0) { $0 + $1.duration }
        for i in c.clips.indices where c.clips[i].lane == 0 && c.clips[i].start >= t - e { c.clips[i].start += long }
        var at = t
        for k in new { var n = k; n.start = at; at += k.duration; c.clips.append(n) }
        layOut(&c)
        follow(old, in: &c, except: except)
        untangle(&c)
        return new.map { c.clip($0.id) ?? $0 }
    }

    /// Removes what a lane shows between two times, trimming or splitting clips at the edges.
    public static func clear(_ lane: Int, _ a: Double, _ b: Double, in c: inout Comp, newID: () -> ID = { "c" + String(Int.random(in: 100_000...999_999)) }) {
        let gone = emptied(lane, a, b, keep: [], in: &c, newID)
        if !gone.isEmpty { forget(gone, in: &c) }
    }

    /// Returns the clips of which nothing is left. Others can still hang on them.
    private static func emptied(_ lane: Int, _ a: Double, _ b: Double, keep: Set<ID>, in c: inout Comp, _ newID: () -> ID) -> Set<ID> {
        let a = c.snapToFrame(a), b = c.snapToFrame(b), e = c.frame * 0.51
        /// The right part of a clip that is cut in two.
        func second(_ k: Clip, in c: Comp) -> Clip {
            var id = newID()
            while c.clip(id) != nil { id = newID() }
            var n = renewed(k) { $0 + newID().dropFirst() }
            n.id = id
            return n
        }
        /// What shows through a clip of which two parts are left is cut as well, and goes on showing through the second one.
        func through(_ id: ID, _ new: ID, in c: inout Comp) {
            guard mattes(c).contains(id) else { return }
            for u in c.clips where u.matte?.clip == id && u.end > b + e {
                guard let i = c.index(u.id) else { continue }
                guard u.start < b - e, let (x, y) = split(u, at: b, id: u.id, c) else { c.clips[i].matte?.clip = new; continue }
                var z = second(y, in: c)
                z.matte?.clip = new
                c.clips.replaceSubrange(i...i, with: [x, z])
                through(u.id, z.id, in: &c)
            }
            hideUnused([id, new], in: &c)
        }
        var gone: Set<ID> = []
        for x in c.clips where x.lane == lane && x.start < b - e && x.end > a + e && !keep.contains(x.id) {
            guard let i = c.index(x.id), case let k = c.clips[i], k.end > a + e else { continue }
            var left = k.start < a - e ? split(k, at: a, id: k.id, c)?.0 : nil
            var right = k.end > b + e ? split(k, at: b, id: k.id, c)?.1 : nil
            // Whose end is cut off has a new one, and music that faded out there still does. The same goes for a start.
            if right == nil, let d = k.props["fadeOut"] { left?.props["fadeOut"] = d }
            if left == nil, let d = k.props["fadeIn"] { right?.props["fadeIn"] = d }
            if left != nil, let r = right { right = second(r, in: c) }
            c.clips.replaceSubrange(i...i, with: [left, right].compactMap { $0 })
            if left == nil, right == nil { gone.insert(k.id) }
            if left != nil, let r = right { through(k.id, r.id, in: &c) }
        }
        return gone
    }

    /// The clips that give others their shape. They are never seen by themselves.
    private static func mattes(_ c: Comp) -> Set<ID> { Set(c.clips.compactMap { $0.matte?.clip }) }

    /// Of these clips, which were only there to give others their shape, those that nothing shows through any more: they stay unseen.
    private static func hideUnused(_ ids: Set<ID>, in c: inout Comp) {
        let used = mattes(c)
        for i in c.clips.indices where ids.contains(c.clips[i].id) && !used.contains(c.clips[i].id) { hide(&c.clips[i]) }
    }
    /// (What can be heard of it still is.)
    static func hide(_ k: inout Clip) { if k.kind.hasAudio, !k.muted { k.props["opacity"] = Prop(0) } else { k.enabled = false } }

    /// A second clip made from another one: the effects and masks on it need ids of their own.
    public static func renewed(_ clip: Clip, _ newID: (String) -> ID) -> Clip {
        var k = clip
        for i in k.effects.indices { k.effects[i].id = newID("e") }
        for i in k.masks.indices {
            let old = k.masks[i].id, new = newID("k")
            k.masks[i].id = new
            for j in k.effects.indices where k.effects[j].mask == old { k.effects[j].mask = new }
        }
        var copy = [k]
        readCopies(&copy, of: [clip])
        return copy[0]
    }

    // MARK: What goes along

    /// The clip that gives its shape to this one and, while it is there, to no other. They belong together as if they were linked: without
    /// it the other one couldn't be seen. (A clip that several show through lies where it lies.)
    static func ownMatte(_ k: Clip, in all: [Clip]) -> Clip? {
        guard let i = k.matte?.clip, let m = all.first(where: { $0.id == i }) else { return nil }
        return only(all.filter { $0.matte?.clip == i }, through: m)?.id == k.id ? m : nil
    }
    private static func only(_ users: [Clip], through m: Clip) -> Clip? {
        let now = users.filter { $0.start < m.end - 1e-6 && $0.end > m.start + 1e-6 }
        return now.count == 1 && now[0].id != m.id ? now[0] : nil
    }

    /// The names of groups that stay together, by clip: their link, or one of its own for a clip and its matte.
    struct Groups {
        private var names: [ID: ID] = [:]
        /// What shows through a clip that is only there for that. The picture leads: its matte goes where it goes, and so does the sound that
        /// is linked to the matte. (Not that of a clip on the magnetic main lane, which has a place of its own.)
        private(set) var pictures: [ID: Clip] = [:]

        init(_ all: [Clip], magnetic: Bool = true) {
            let users = Dictionary(grouping: all.filter { $0.matte != nil }) { $0.matte?.clip ?? "" }
            for m in all {
                // (Two that show through each other have no first one.)
                guard let k = users[m.id].flatMap({ only($0, through: m) }), !line(k).contains(where: { $0.id == m.id }) else { continue }
                let name = self[k] ?? "matte \(m.id)"
                if let l = self[m], l != name { for x in all where self[x] == l { names[x.id] = name } }
                names[k.id] = name; names[m.id] = name
                pictures[m.id] = k
            }
            for m in all where m.link != nil && !(magnetic && m.lane == 0) {
                guard let k = pictures[m.id] else { continue }
                let family = all.filter { linked($0, m) }
                for x in family where pictures[x.id] == nil && inStep(x, m) && partner(x, in: family)?.id == m.id && !line(k).contains(where: { $0.id == x.id }) { pictures[x.id] = k }
            }
        }
        subscript(_ k: Clip) -> ID? { names[k.id] ?? k.link }

        /// A clip, what shows through it, what shows through that, and so on. The last one says where all of them go.
        func line(_ k: Clip) -> [Clip] {
            var all = [k]
            while let x = pictures[all[all.count - 1].id] { all.append(x) }
            return all
        }
        /// True for a clip that has to stay with the very pictures of another one: its sound, or what gives it its shape.
        func isTied(_ k: Clip, to m: Clip) -> Bool { line(k).contains { $0.id == m.id || inStep($0, m) } }
        /// The same for all that can go along with a clip: if it would begin before the start of the timeline, it loses that part.
        func keepsStep(_ k: Clip, with m: Clip) -> Bool { pictures[k.id] != nil || inStep(k, m) }
    }

    /// The main lane as the clips of other lanes see it.
    struct Row {
        /// The main clips, from left to right.
        let clips: [Clip]
        let groups: Groups
        /// Main clips by their group, and of the other groups the first: all of them go where it goes.
        private var mains: [ID: [Clip]] = [:], firsts: [ID: Clip] = [:]
        /// Linked clips by their link.
        let families: [ID: [Clip]]

        init(_ all: [Clip], magnetic: Bool = true) {
            clips = all.filter { $0.lane == 0 }.sorted { $0.start < $1.start }
            groups = Groups(all, magnetic: magnetic)
            families = Dictionary(grouping: all.filter { $0.link != nil }) { $0.link ?? "" }
            for k in clips { if let l = groups[k] { mains[l, default: []].append(k) } }
            func rank(_ k: Clip) -> (Int, Double, ID) { (groups.pictures[k.id] == nil ? 0 : 1, k.start, k.id) }
            for k in all { if let l = groups[k], k.lane != 0, mains[l] == nil, firsts[l].map({ rank(k) < rank($0) }) ?? true { firsts[l] = k } }
        }

        /// The clip that says where another one belongs: the first of its group. In the group of a main clip each goes by itself, but a picture
        /// that only shows through that, its sound and what gives it its shape as one.
        func head(_ k: Clip) -> Clip {
            guard let l = groups[k] else { return k }
            if let first = firsts[l] { return first }
            let x = groups.line(k).last { $0.lane != 0 } ?? k
            guard let y = partner(x, in: families[x.link ?? ""] ?? []), y.lane != 0, inStep(x, y), !(mains[l]?.contains { inStep($0, x) } ?? false) else { return x }
            return (x.start, x.id) < (y.start, y.id) ? x : y
        }

        /// The main clip another one belongs to: the one of its group, or else the one it starts over. Words that begin a moment before
        /// another one, and lie over that for the most part, belong to that. (Not those from the very start: they open the video.)
        func owner(_ k: Clip) -> Clip? {
            guard k.lane != 0 else { return nil }
            // (A matte goes with its picture, whatever else that is linked to.)
            let line = groups.line(k), k = line[line.count - 1]
            if let m = line.first(where: { $0.lane == 0 }) { return m }
            let h = head(k), t = h.start
            // (Of several first the one it plays together with, or that gives it its shape.)
            func rank(_ m: Clip) -> (Int, Double) { (inStep(m, h) || groups.pictures[m.id]?.id == h.id ? 2 : (groups.isTied(m, to: h) ? 1 : 0), min(h.end, m.end) - max(h.start, m.start)) }
            if let l = groups[k], let m = mains[l]?.max(by: { rank($0) < rank($1) }) { return m }
            var lo = 0, hi = clips.count
            while lo < hi { let m = (lo + hi) / 2; if clips[m].start <= t + 1e-6 { lo = m + 1 } else { hi = m } }
            if t > 1e-6, [.text, .shape].contains(h.kind) || h.kind == .null && h.link != nil, let next = clips[lo...].prefix(while: { $0.start - t < 2 }).first(where: { min(h.end, $0.end) - $0.start > h.duration * 0.5 }) { return next }
            return lo > 0 && t < clips[lo - 1].end - 1e-6 ? clips[lo - 1] : nil
        }

        /// True for main clips and what is of a group with one: nothing but the main lane says where they are.
        func holds(_ k: Clip) -> Bool { k.lane == 0 || groups[k].map { mains[$0] != nil } ?? false }

        /// True when it is taken along when that main clip goes elsewhere: because it is of its group, or lies over it by at least half.
        /// Music or a grade that runs on over many clips belongs to none of them.
        func hangs(_ k: Clip, on m: Clip) -> Bool { let h = head(k); return (groups[k] != nil && groups[k] == groups[m]) || min(h.end, m.end) - h.start >= h.duration * 0.5 - 1e-6 }
    }

    static func linked(_ a: Clip, _ b: Clip) -> Bool { a.link != nil && a.link == b.link }
    /// Linked, and from the same source: a picture and its sound have to stay in step.
    private static func inStep(_ a: Clip, _ b: Clip) -> Bool { linked(a, b) && a.kind.hasSourceTime && b.kind.hasSourceTime && a.media == b.media && a.comp == b.comp }

    /// The one of some linked clips that another one plays together with: the one that lies over it most.
    private static func partner(_ k: Clip, in all: [Clip]) -> Clip? {
        func over(_ x: Clip) -> Double { min(k.end, x.end) - max(k.start, x.start) }
        return all.filter { $0.id != k.id && linked($0, k) && over($0) > 1e-6 }.max { over($0) < over($1) }
    }

    /// A clip at another time. There is nothing before the start of the timeline: what has to stay in step with others loses what would lie
    /// there (`cut`), anything else waits at the start.
    private static func moved(_ k: Clip, to t: Double, cut: Bool, _ c: Comp) -> Clip {
        guard abs(t - k.start) > 1e-9 else { return k }
        let e = c.frame * 0.51
        var n = k
        if cut, t < -e, k.duration + t > e { n = trimmed(k, start: k.start - t, end: k.end); n.duration = c.snapToFrame(n.duration) }
        n.start = max(0, c.snapToFrame(t))
        return n
    }

    /// A clip that a main clip takes along, when the one that says where it belongs (`h`) gets to `at`. All of a group go by the same number of
    /// frames, also when that one has to wait at the start of the timeline.
    private static func led(_ k: Clip, by h: Clip, to at: Double, cut: Bool, wait: Bool, _ c: Comp) -> Clip { moved(k, to: (wait ? max(0, at) : at) + k.start - h.start, cut: cut, c) }

    /// Puts the clips of the magnetic main lane end to end. (On the exact times of frames, like every edit: with sums a clip would be at
    /// another time in the last digit, and that counts as a change.)
    private static func layOut(_ c: inout Comp) {
        var t = 0.0
        for i in c.clips.indices.filter({ c.clips[$0].lane == 0 }).sorted(by: { (c.clips[$0].start, $0) < (c.clips[$1].start, $1) }) {
            c.clips[i].start = t
            t = c.snapToFrame(t + c.clips[i].duration)
        }
    }

    /// Clips on other lanes go along with the main clip they belong to, now that the main lane has changed; `old` is how it was. What has
    /// lost its clip stays where it is, and so does music from the very start. What stands after the last main clip keeps its distance to it.
    ///   - away: main clips that went elsewhere by themselves.
    ///   - except: clips that have their place already.
    ///   - moment: where a moment is in the new clip, from its place in the old one.
    private static func follow(_ old: Comp, in c: inout Comp, away: Set<ID> = [], except: Set<ID> = [], moment: (_ main: Clip, _ k: Clip, _ t: Double) -> Double = { $2 }) {
        guard c.magnetic else { return }
        let row = Row(old.clips), new = c.clips.filter { $0.lane == 0 }, now = Dictionary(new.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a }), e = c.frame * 0.51
        guard let end = row.clips.last?.end, let last = row.clips.last(where: { now[$0.id] != nil }) else { return }
        for i in c.clips.indices where c.clips[i].lane != 0 && !except.contains(c.clips[i].id) {
            let k = c.clips[i], h = row.head(k)
            if let m = row.owner(k) {
                guard let start = now[m.id], !away.contains(m.id), h.start > e || row.hangs(k, on: m) else { continue }
                c.clips[i] = led(k, by: h, to: c.snapToFrame(start + moment(m, h, h.start - m.start)), cut: row.groups.keepsStep(k, with: m), wait: !row.groups.keepsStep(h, with: m), c)
            } else if h.start > end - e, let stop = new.map(\.end).max() {
                c.clips[i] = moved(k, to: k.start + stop - last.end, cut: row.groups.pictures[k.id] != nil, c)
            }
        }
    }

    /// Moves what comes after some times on some lanes. A linked clip goes along with the one it played together with (`old` is how it was),
    /// by the most any of the two has to, but not to before the start of the timeline; a title as a whole; and a matte with its picture. The
    /// clips of the magnetic main lane stay, and so does what is of a group with one of them.
    private static func push(_ old: Comp, _ rows: [(lane: Int, after: Double, by: Double)], except: Set<ID> = [], in c: inout Comp) {
        let e = c.frame * 0.51, row = Row(old.clips, magnetic: old.magnetic)
        // (A title that has clips on both sides of such a time stays.)
        func own(_ k: Clip, of title: [Clip]) -> Double { except.contains(k.id) ? 0 : rows.reduce(0) { d, r in d + (r.lane == k.lane && k.start >= r.after - e && !title.contains { $0.lane == r.lane && $0.start < r.after - e } ? r.by : 0) } }
        for i in c.clips.indices where !except.contains(c.clips[i].id) {
            let k = c.clips[i], lead = row.groups.line(k).last ?? k, group = lead.link.flatMap { row.families[$0] } ?? [lead]
            if c.magnetic, row.holds(k) { continue }
            // (Words and boxes that are linked are one title, unless one of them is what is edited.)
            let isTitle = group.allSatisfy { [.text, .shape, .null].contains($0.kind) && !except.contains($0.id) }, with = isTitle ? group : [lead, partner(lead, in: group)].compactMap { $0 }
            let d = with.map { own($0, of: isTitle ? group : []) }.max { abs($0) < abs($1) } ?? 0
            c.clips[i] = moved(k, to: k.start + max(d, -(with.map(\.start).min() ?? 0)), cut: k.id != lead.id, c)
        }
    }

    /// Closes an empty stretch of a lane: what comes after it there moves up, and what is linked to that goes along.
    public static func close(_ gap: ClosedRange<Double>, lane: Int, in c: inout Comp) {
        push(c, [(lane, gap.upperBound, c.snapToFrame(gap.lowerBound) - c.snapToFrame(gap.upperBound))], in: &c)
        untangle(&c)
    }

    /// Closes the gaps of the magnetic main lane. Clips on other lanes move with the main clip they belong to.
    public static func pack(_ c: inout Comp) {
        guard c.magnetic else { return }
        let old = c
        layOut(&c)
        follow(old, in: &c)
        untangle(&c)
    }

    /// After others have moved, clips can come to lie over each other: the later one goes to another lane. What lay in front of a picture
    /// stays in front of it.
    static func untangle(_ c: inout Comp) {
        let e = c.frame * 0.51, row = c.clips.map { (lane: $0.lane, start: $0.start, end: $0.end) }.sorted { ($0.lane, $0.start) < ($1.lane, $1.start) }
        guard zip(row, row.dropFirst()).contains(where: { $0.lane == $1.lane && $1.start < $0.end - e }) else { return }
        var done = Taken(c, []), seen = done
        for var k in c.clips.sorted(by: { (abs($0.lane), $0.start) < (abs($1.lane), $1.start) }) {
            let was = k.lane, over = done.lanes(at: k), clash = over.contains(was)
            if !isOpen(was, in: c) {
                // What is hidden, muted or locked with its lane has to stay so: it gets another lane like that.
                var like = c.lane(was)
                like.name = nil
                while clash, k.lane == was || !isFree(k.lane, k.start, k.end, in: c) || (c.lane(k.lane) != like && (c.lanes[k.lane] != nil || c.clips.contains { $0.lane == k.lane })) { k.lane += was < 0 ? -1 : 1 }
                if clash { c.lanes[k.lane] = like }
            } else if was < 0 {
                // (Sound is in front of nothing, so it only needs room.)
                var under = k.kind == .audio ? was : seen.lanes(at: k).reduce(was) { min($0, $1 - 1) }
                while under != was, !isOpen(under, in: c) { under -= 1 }
                if clash || under != was { k.lane = freeLane(from: under, k.start, k.end, in: c, down: true, except: [k.id]) }
            } else {
                k.lane = over.reduce(was) { max($0, $1 + 1) }
                while k.lane != was, !isOpen(k.lane, in: c) { k.lane += 1 }
            }
            done.add(k)
            if k.kind != .audio { seen.add(k) }
            if k.lane != was, let i = c.index(k.id) { c.clips[i].lane = k.lane }
        }
    }

    /// Nothing follows clips that are gone, or shows through them.
    public static func forget(_ gone: Set<ID>, in c: inout Comp) {
        for i in c.clips.indices {
            if let x = c.clips[i].parent, gone.contains(x) { c.clips[i].parent = nil }
            if let m = c.clips[i].matte, gone.contains(m.clip) { c.clips[i].matte = nil }
        }
    }

    // MARK: Cutting and trimming

    /// A clip with new edges. Its source and its keyframes stay where they are in time.
    public static func trimmed(_ clip: Clip, start: Double, end: Double) -> Clip {
        var k = clip
        let head = start - clip.start, tail = clip.end - end, cut = clip.reversed ? tail : head
        if abs(head) < 1e-9 && abs(tail) < 1e-9 { return clip }
        k.start = start
        k.duration = end - start
        if clip.kind.hasSourceTime, abs(cut) > 1e-9 { k.sourceIn = max(0, clip.sourceIn + cut * clip.speed) }
        if abs(head) > 1e-9 { k.eachProp { $1.shiftKeys(by: -head) } }
        return k
    }

    /// The same for an edge that somebody drags: what the clip does as it arrives and as it leaves goes along with its ends.
    private static func resized(_ clip: Clip, start: Double, end: Double, _ c: Comp) -> Clip {
        var k = trimmed(clip, start: start, end: end)
        k.duration = c.snapToFrame(k.duration)
        k.keepEnds(from: clip.duration, head: start - clip.start, frame: c.frame)
        return k
    }

    /// Two clips from one, or nil when the time isn't inside it. The left part keeps the id.
    public static func split(_ clip: Clip, at t: Double, id: ID) -> (Clip, Clip)? {
        guard t > clip.start + 1e-6, t < clip.end - 1e-6 else { return nil }
        // Movements by chance go on in the right part as they were, in copies of the two as well.
        var k = clip
        fixChance(&k)
        var a = trimmed(k, start: clip.start, end: t), b = trimmed(k, start: t, end: clip.end)
        for i in b.effects.indices { b.effects[i].ahead = (b.effects[i].ahead + t - clip.start).tidyTime }
        a.transitionOut = nil
        b.transitionIn = nil
        b.id = id
        if a.props["fadeOut"] != nil { a.props["fadeOut"] = nil }
        if b.props["fadeIn"] != nil { b.props["fadeIn"] = nil }
        return (a, b)
    }

    /// Movements by chance stay the ones they are when the clip or its effects get other ids.
    static func fixChance(_ k: inout Clip) {
        k.eachProp { if $1.expression != nil, $1.seed == nil { $1.seed = $0 } }
        for i in k.effects.indices where k.effects[i].seed == nil { k.effects[i].seed = k.effects[i].id }
    }

    /// The right part of a clip that was cut in two where it ends now: what it would go on with.
    private static func rest(_ k: Clip, in c: Comp) -> Clip? {
        neighbor(k, after: true, in: c).flatMap { r in r.kind == k.kind && r.media == k.media && r.name == k.name && r.props["position"] == trimmed(k, start: r.start, end: r.end).props["position"] ? r : nil }
    }

    /// The same with lengths of whole frames.
    private static func split(_ clip: Clip, at t: Double, id: ID, _ c: Comp) -> (Clip, Clip)? {
        split(clip, at: t, id: id).map { a, b in
            var a = a, b = b
            a.duration = c.snapToFrame(a.duration); b.duration = c.snapToFrame(b.duration)
            return (a, b)
        }
    }

    /// Cuts a clip in two and returns the new right part's id. What shows through it is cut there too, so it goes on showing, and so is a clip
    /// that only gives this one its shape. When linked clips are cut at the same time, their right parts are linked to each other. What follows
    /// it and is only there after the cut follows the right part: when time is taken out in between, that is the one that still fits.
    @discardableResult
    public static func blade(_ id: ID, at t: Double, comp: ID, in p: inout Project) -> ID? {
        guard let c = p.comp(comp), let k = c.clip(id) else { return nil }
        guard let (a, b) = split(k, at: c.snapToFrame(t), id: id, c) else { return nil }
        // (Only now: taking an id already changes the project.)
        let new = p.newID("c")
        var right = b
        right.id = new
        // Effects and masks need ids of their own.
        right = renewed(right) { p.newID($0) }
        let at = right.start, e = c.frame * 0.51
        if let l = k.link {
            let others = c.clips.filter { $0.link == l && $0.id != id }
            // Right parts of those that were cut here before.
            let parts = others.filter { abs($0.end - at) < e }.compactMap { x in neighbor(x, after: true, in: c).flatMap { $0.link != nil && $0.kind == x.kind && $0.media == x.media && $0.name == x.name ? $0 : nil } }
            // What begins later goes on with the right part: the rest of its sound, when that was cut before.
            let later = others.filter { $0.start > at - e }
            if let done = parts.first(where: { $0.link != l }) { right.link = done.link } else if !parts.isEmpty || !later.isEmpty && !others.contains(where: { $0.start < at - e && $0.end > at + e }) {
                right.link = p.newID("l")
                p.edit(comp) { c in for x in later { if let i = c.index(x.id) { c.clips[i].link = right.link } } }
            } else if !others.contains(where: { $0.end > at + e }) { right.link = nil }
        }
        if let up = c.clip(k.parent), abs(up.end - at) < e, let r = rest(up, in: c) { right.parent = r.id }
        p.edit(comp) { c in
            if let i = c.index(id) { c.clips[i] = a; c.clips.insert(right, at: i + 1) }
            for i in c.clips.indices where c.clips[i].parent == id && c.clips[i].start > at - e { c.clips[i].parent = new }
        }
        for u in c.clips where u.matte?.clip == id && u.end > at + e {
            let later = u.start > at - e ? u.id : blade(u.id, at: at, comp: comp, in: &p)
            p.edit(comp) { c in if let i = c.index(later) { c.clips[i].matte?.clip = new } }
        }
        if mattes(c).contains(id) { p.edit(comp) { hideUnused([id, new], in: &$0) } }
        // (Whichever of the two is cut first, the other one is cut by it.)
        if let m = ownMatte(k, in: c.clips), !c.isLocked(m), let now = p.comp(comp)?.clip(m.id), now.start < at - e, now.end > at + e { blade(m.id, at: at, comp: comp, in: &p) }
        return new
    }

    /// Cuts those of several clips that run at a time, and returns the clips that are new. With all that is linked to a clip both sides of
    /// the cut stay in step.
    @discardableResult
    public static func blade(_ ids: Set<ID>, at t: Double, comp: ID, in p: inout Project) -> [ID] {
        guard let c = p.comp(comp) else { return [] }
        for k in c.clips where ids.contains(k.id) { blade(k.id, at: t, comp: comp, in: &p) }
        let old = Set(c.clips.map(\.id))
        return p.comp(comp)?.clips.map(\.id).filter { !old.contains($0) } ?? []
    }

    /// Makes sure that nothing on a lane runs on over a time: the clip there is cut in two, with what is linked to it and isn't locked.
    public static func part(_ lane: Int, at t: Double, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let k = c.clips.first(where: { $0.lane == lane && $0.start < t - 1e-6 && $0.end > t + 1e-6 }) else { return }
        blade(linked([k.id], in: c).filter { i in c.clip(i).map { !c.isLocked($0) } ?? false }, at: t, comp: comp, in: &p)
    }

    /// Holds a picture for some time. The clip is cut there, with what is linked to it and not locked, and a still goes in between: what comes
    /// after makes room. At its start or end nothing has to be cut. Returns the still and the clip that goes on after it.
    @discardableResult
    public static func freeze(_ id: ID, at time: Double, for length: Double, comp: ID, in p: inout Project) -> (still: ID, rest: ID?)? {
        guard let c = p.comp(comp), let k = c.clip(id), k.kind == .video || k.kind == .comp else { return nil }
        let at = c.snapToFrame(time), e = c.frame * 0.51
        guard at > k.start - e, at < k.end + e else { return nil }
        // (At the end the last picture is meant.)
        let shown = min(at, k.end - c.frame), then = Evaluator(project: p, comp: c), picture = then.still(k, at: shown - k.start)
        // What gives it its shape is held as well.
        let matte = c.clip(k.matte?.clip).flatMap { $0.contains(shown) ? then.still($0, at: shown - $0.start) : nil }
        let family = linked([id], in: c).filter { i in i == id || c.clip(i).map { !c.isLocked($0) } ?? false }
        // (The clip itself first: when it is the matte of another one, that is cut with it.)
        let rest = at > k.start + e && at < k.end - e ? blade(id, at: at, comp: comp, in: &p) : nil
        if rest != nil { blade(family, at: at, comp: comp, in: &p) }
        func still(_ k: Clip) -> Clip {
            var n = k
            n.id = p.newID("c")
            n = renewed(n) { p.newID($0) }
            n.name += " (still)"
            n.start = at; n.duration = max(c.frame, c.snapToFrame(length))
            n.muted = true; n.link = nil; n.transitionIn = nil; n.transitionOut = nil
            return n
        }
        var n = still(picture)
        let shape = matte.map(still)
        if let s = shape { n.matte?.clip = s.id }
        // What began before that moment stays with it, also words that lie over the part after it for longer.
        let row = Row(c.clips, magnetic: c.magnetic), began = c.clips.filter { x in x.lane != 0 && (row.groups[x] == nil || row.groups[x] != row.groups[k]) && row.head(x).start < at - e && row.owner(x)?.id == id }
        p.edit(comp) { c in
            _ = c.magnetic && n.lane == 0 ? insert([n], in: &c, except: Set(began.map(\.id)))[0] : place(n, .insert, in: &c)
            if let s = shape { _ = place(s, .free, in: &c) }
        }
        return (n.id, rest)
    }

    /// The range an edge can move in, in whole frames: at least one frame long, inside the source, and not over a neighbour (unless rippling).
    public static func trimLimits(_ clip: Clip, atStart: Bool, ripple: Bool, comp c: Comp, in p: Project) -> ClosedRange<Double> {
        let h = handles(clip, in: p), f = c.frame
        if atStart {
            var lo = max(ripple ? -.infinity : 0, earliest(clip.start, h.before, c))
            if !ripple, let prev = lane(clip.lane, of: c).last(where: { $0.id != clip.id && $0.end <= clip.start + f * 0.51 }) { lo = max(lo, prev.end) }
            return min(lo, clip.end - f)...(clip.end - f)
        }
        var hi = latest(clip.end, h.after, c)
        if !ripple, let next = lane(clip.lane, of: c).first(where: { $0.id != clip.id && $0.start >= clip.end - f * 0.51 }) { hi = min(hi, next.start) }
        return (clip.start + f)...max(hi, clip.start + f)
    }

    /// How far an edge can go into spare source: to the last whole frame, and at least it can stay.
    private static func latest(_ edge: Double, _ spare: Double, _ c: Comp) -> Double {
        let t = edge + spare
        return t.isFinite ? max(edge, c.rate.time(ofFrame: c.rate.frame(at: t))) : t
    }
    private static func earliest(_ edge: Double, _ spare: Double, _ c: Comp) -> Double {
        let t = edge - spare
        return t.isFinite ? min(edge, 0 - c.rate.time(ofFrame: c.rate.frame(at: -t))) : t
    }

    /// Drags one edge of a clip to a time. With `ripple` everything after it on the lane follows; the magnetic main lane always ripples.
    public static func trim(_ id: ID, atStart: Bool, to t: Double, ripple: Bool = false, comp: ID, in p: inout Project) {
        trim(id, with: [], atStart: atStart, to: t, ripple: ripple, comp: comp, in: &p)
    }

    /// Drags the same edge of several clips to one time, each as it lies now. One after the other wouldn't do: when a clip of the magnetic
    /// lane is trimmed the others move, and then the time is another place in them.
    public static func trim(_ ids: Set<ID>, atStart: Bool, to t: Double, ripple: Bool = false, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp) else { return }
        let list = c.clips.filter { ids.contains($0.id) }.sorted { $0.start > $1.start }, main = list.filter { c.magnetic && $0.lane == 0 }
        if main.isEmpty, !ripple {
            let ends = list.map { reach($0, among: list, atStart: atStart, to: t, ripple: false, c, p) }
            for (k, to) in zip(list, ends) { trim(k.id, atStart: atStart, to: to, comp: comp, in: &p) }
            return
        }
        guard let lead = main.first ?? list.first else { return }
        trim(lead.id, with: Set(list.map(\.id)).subtracting(main.map(\.id)).subtracting([lead.id]), atStart: atStart, to: t, ripple: ripple, comp: comp, in: &p)
        for k in main.dropFirst() { trim(k.id, atStart: atStart, to: t, comp: comp, in: &p) }
    }

    /// Where an edge of a clip comes to when it is dragged to a time together with others. A picture and its sound go equally far: what stops one
    /// of them stops both.
    private static func reach(_ k: Clip, among all: [Clip], atStart: Bool, to t: Double, ripple: Bool, _ c: Comp, _ p: Project) -> Double {
        func edge(_ x: Clip) -> Double { atStart ? x.start : x.end }
        let own = all.filter { $0.id == k.id || inStep($0, k) && abs(edge($0) - edge(k)) < c.frame * 0.51 }.map { trimLimits($0, atStart: atStart, ripple: ripple, comp: c, in: p) }
        let lo = own.map(\.lowerBound).max() ?? -.infinity, hi = own.map(\.upperBound).min() ?? .infinity
        return c.snapToFrame(t.clamped(lo, max(lo, hi)))
    }

    private static func trim(_ id: ID, with others: Set<ID>, atStart: Bool, to t: Double, ripple: Bool, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let k = c.clip(id) else { return }
        let main = c.magnetic && k.lane == 0, list = [k] + c.clips.filter { others.contains($0.id) }, all = Set(list.map(\.id)), row = Row(c.clips, magnetic: c.magnetic), groups = row.groups
        // What belongs together with a clip of the magnetic lane can't leave it, so there the start itself moves.
        let held = atStart && c.magnetic && list.contains(where: row.holds)
        let follows = main || (ripple && !held)
        func edge(_ x: Clip) -> Double { reach(x, among: list, atStart: atStart, to: t, ripple: follows, c, p) }
        let at = edge(k), longer = atStart ? k.start - at : at - k.end
        let new = list.map { x in
            // (Nothing can start before 0 when it goes along with the first clip. And a frame of it always stays.)
            let to = x.id == id ? at : (atStart && follows ? min(max(edge(x), at - k.start), x.end - c.frame) : edge(x))
            var n = atStart ? resized(x, start: to, end: x.end, c) : resized(x, start: x.start, end: to, c)
            // When the rest follows, the start stays and the source moves under it.
            if atStart, follows { n.start = max(0, c.snapToFrame(k.start + to - at)) }
            return n
        }
        /// Where something goes that lies `t` after a clip whose start is trimmed. It stays with the moment it was put on; when that is gone it
        /// waits at the start. What begins before the clip stays there, unless it has to keep to the pictures.
        func there(_ t: Double, tied: Bool) -> Double { tied ? t + longer : (t < -c.frame * 0.51 ? t : max(0, t + longer)) }
        p.edit(comp) { c in
            let old = c
            for n in new { if let i = c.index(n.id) { c.clips[i] = n } }
            guard follows else { return }
            if main {
                layOut(&c)
                follow(old, in: &c, except: others) { m, x, t in atStart && m.id == id ? there(t, tied: groups.isTied(x, to: m)) : t }
                // (What goes along with something in the pictures would be late if it waited: it loses what they lost.)
                for x in old.clips where atStart && x.tracks(k) && !others.contains(x.id) && row.owner(x)?.id == id {
                    let late = k.start - x.start - longer
                    guard late > c.frame * 0.51, late < x.duration - c.frame * 0.51, let i = c.index(x.id), case let n = c.clips[i] else { continue }
                    c.clips[i] = trimmed(n, start: n.start + late, end: n.end)
                    (c.clips[i].start, c.clips[i].duration) = (n.start, c.snapToFrame(n.duration - late))
                }
            } else {
                let along = atStart ? c.clips.filter { x in !all.contains(x.id) && groups.line(x).contains { y in list.contains { $0.id == y.id || linked($0, y) } } } : []
                push(old, Dictionary(list.map { ($0.lane, $0.end) }, uniquingKeysWith: min).map { ($0.key, $0.value, longer) }, except: all.union(along.map(\.id)), in: &c)
                for x in along { if let i = c.index(x.id) { let tied = list.contains { groups.isTied(x, to: $0) }; c.clips[i] = moved(x, to: k.start + there(x.start - k.start, tied: tied), cut: tied, c) } }
            }
            untangle(&c)
        }
    }

    /// The clips that touch a row of others: what gives way when those are slid.
    public static func beside(_ ids: Set<ID>, in c: Comp) -> [Clip] {
        let row = c.clips.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
        return [row.first.flatMap { neighbor($0, after: false, in: c) }, row.last.flatMap { neighbor($0, after: true, in: c) }].compactMap { $0 }
    }

    /// Moves the cut between two clips that touch: one gets longer, the other shorter. Not when one of them is locked.
    public static func roll(_ left: ID, _ right: ID, to t: Double, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let a = c.clip(left), let b = c.clip(right), a.lane == b.lane, abs(a.end - b.start) < c.frame * 0.51, !c.isLocked(a), !c.isLocked(b) else { return }
        let f = c.frame, lo = max(a.start + f, earliest(b.start, handles(b, in: p).before, c)), hi = min(b.end - f, latest(a.end, handles(a, in: p).after, c))
        let at = c.snapToFrame(t.clamped(lo, max(lo, hi)))
        p.edit(comp) { c in
            for n in [resized(a, start: a.start, end: at, c), resized(b, start: at, end: b.end, c)] {
                if let i = c.index(n.id) { c.clips[i] = n }
            }
        }
    }

    /// Moves clips that lie end to end between the two that touch them: the one before gets longer or shorter at its end, the one after at its
    /// start, and nothing else moves. What is linked to those two and has its edge there too goes along. Returns how far they went: only as far
    /// as there is source, or room where nothing touches them, and nowhere when one of the two is locked. Sound that is linked to clips of the
    /// magnetic main lane goes with those, and elsewhere clips of a lane that are linked are slid as one.
    @discardableResult
    public static func slide(_ ids: Set<ID>, by d: Double, comp: ID, in p: inout Project) -> Double {
        guard let c = p.comp(comp), let one = c.clips.first(where: { ids.contains($0.id) })?.lane else { return 0 }
        let all = linked(ids, in: c), held = c.magnetic && one != 0 ? Set(c.clips.filter { $0.lane == 0 && all.contains($0.id) }.map(\.id)) : []
        let l = held.isEmpty ? one : 0, ids = held.isEmpty ? (c.magnetic && l == 0 ? ids : all) : held
        let f = c.frame, e = f * 0.51, main = c.magnetic && l == 0, row = lane(l, of: c), some = row.filter { ids.contains($0.id) }
        guard let first = some.first, let last = some.last, zip(some, some.dropFirst()).allSatisfy({ abs($0.end - $1.start) < e }) else { return 0 }
        func touching(_ k: Clip, after: Bool) -> [Clip] {
            guard let n = neighbor(k, after: after, in: c) else { return [] }
            // (Not the picture on the magnetic lane when only its sound is touched: others would have to move.)
            return c.clips.filter { x in
                x.id == n.id || linked(x, n) && !c.isLocked(x) && !(c.magnetic && !main && x.lane == 0) && !some.contains { linked($0, x) } && abs(after ? x.start - n.start : x.end - n.end) < e
            }
        }
        let before = touching(first, after: false), after = touching(last, after: true)
        guard !(before + after).contains(where: c.isLocked) else { return 0 }
        var lo = before.map { $0.start + f - $0.end }.max() ?? ((row.last { $0.end < first.start }?.end ?? 0) - first.start)
        var hi = after.map { $0.end - f - $0.start }.min() ?? ((row.first { $0.start > last.end }?.start ?? .infinity) - last.end)
        for x in before { hi = min(hi, latest(x.end, handles(x, in: p).after, c) - x.end) }
        for x in after { lo = max(lo, earliest(x.start, handles(x, in: p).before, c) - x.start) }
        // (The first clip of the magnetic lane begins at the start. Elsewhere nothing that goes along can go to before it.)
        if main { if before.isEmpty { hi = 0 } } else { for x in c.clips where all.contains(x.id) { lo = max(lo, -x.start) } }
        let by = c.snapToFrame(d.clamped(min(lo, 0), max(hi, 0)))
        guard abs(by) > e else { return 0 }
        p.edit(comp) { c in
            let old = c, along = main ? Set(some.map(\.id)) : linked(Set(some.map(\.id)), in: c), later = Set(after.map(\.id))
            for x in before + after {
                var n = later.contains(x.id) ? resized(x, start: x.start + by, end: x.end, c) : resized(x, start: x.start, end: x.end + by, c)
                n.start = c.snapToFrame(n.start)
                if let i = c.index(x.id) { c.clips[i] = n }
            }
            for i in c.clips.indices where along.contains(c.clips[i].id) { c.clips[i].start = max(0, c.snapToFrame(c.clips[i].start + by)) }
            // What lies over the one after them stays where it is: that one only starts at another moment.
            if main { layOut(&c); follow(old, in: &c, except: Set(before.map(\.id)).union(later)) { m, _, t in later.contains(m.id) ? t - by : t } }
            untangle(&c)
        }
        return by
    }

    /// Shows an earlier or later part of the source without moving the clip.
    public static func slip(_ id: ID, by d: Double, comp: ID, in p: inout Project) { slip([id], by: d, comp: comp, in: &p) }

    /// The same for several clips. All of them go as far as each can, so that linked ones stay in step.
    public static func slip(_ ids: Set<ID>, by d: Double, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp) else { return }
        var by = d
        for k in c.clips where ids.contains(k.id) && k.kind.hasSourceTime {
            let len = sourceLength(k, in: p) ?? .infinity, seen = k.sourceSeen
            by = by.clamped(min(0, -seen.lowerBound / k.speed), max(0, (len - seen.upperBound) / k.speed))
        }
        p.edit(comp) { c in
            for i in c.clips.indices where ids.contains(c.clips[i].id) && c.clips[i].kind.hasSourceTime {
                let was = c.clips[i], d = by * was.speed
                guard var r = was.props["timeRemap"], !r.keys.isEmpty else { c.clips[i].sourceIn = max(0, was.sourceIn + d); keepUp(with: was, in: &c); continue }
                // Its keyframes say what plays when, so they move through the source.
                for n in r.keys.indices { r.keys[n].v = .number(r.keys[n].v.number + d) }
                c.clips[i].props["timeRemap"] = r
            }
        }
    }

    /// Plays a clip backwards, or forwards again.
    public static func reverse(_ id: ID, in c: inout Comp) {
        guard let i = c.index(id), case let was = c.clips[i] else { return }
        c.clips[i].reverse()
        keepUp(with: was, in: &c)
    }

    /// A clip shows its pictures at other moments than before: what goes along with something in them does so then. (With a time curve there is
    /// no telling when.)
    private static func keepUp(with was: Clip, in c: inout Comp) {
        guard let k = c.clip(was.id), !k.hasTimeCurve else { return }
        let by = (k.sourceIn - was.sourceIn) / k.speed * (k.reversed ? 1 : -1)
        for i in c.clips.indices where c.clips[i].tracks(k) && k.contains(c.clips[i].start) {
            let whole = k.duration - c.frame - 2 * (c.clips[i].start - k.start)
            for (id, var p) in c.clips[i].props {
                guard let a = p.keys.first?.t, let b = p.keys.last?.t else { continue }
                if k.reversed != was.reversed { p.reverseKeys(path: p.followsPath(c.clips[i].spec(id))); p.shiftKeys(by: whole - a - b) }
                p.shiftKeys(by: by)
                c.clips[i].props[id] = p
            }
        }
    }

    // MARK: Moving and removing

    /// The lane a clip goes to when `moving` ones go `dl` lanes up. Sound stays below the main lane, and on its own lane when pictures
    /// move along with it.
    public static func landing(_ k: Clip, _ dl: Int, with moving: [Clip]) -> Int {
        guard k.kind == .audio, k.lane < 0 else { return k.lane + dl }
        return moving.contains { $0.kind != .audio } ? k.lane : min(-1, k.lane + dl)
    }

    /// Moves clips by a time and a number of lanes, keeping their arrangement. Where they would cover other clips they go to free lanes, or
    /// with `trading` they change places with those: layers get in front of each other and behind.
    /// On the magnetic main lane a clip goes in at the cut nearest to its start and the others close up. What lies over it, and what is
    /// linked to it, stays with it.
    public static func move(_ ids: Set<ID>, by d: Double, lanes dl: Int, trading: Bool = false, comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            let moving = c.clips.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
            guard let first = moving.first?.start else { return }
            let shift = c.snapToFrame(max(-first, d))
            carry(moving, by: shift, lanes: dl, trading: trading && dl != 0, in: &c) { main, rest in
                // Each at the cut nearest to where it is held, one after the other. With the rest closed up its old place is a cut too: a
                // clip that hasn't moved stays.
                var row: [Clip] = [], i = 0, t = 0.0
                for k in main {
                    let held = max(0, k.start + shift)
                    while i < rest.count, abs(t + rest[i].duration - held) < abs(t - held) - 1e-6 { t += rest[i].duration; row.append(rest[i]); i += 1 }
                    row.append(k)
                    t += k.duration
                }
                return row + rest[i...]
            }
        }
    }

    /// Puts clips right after (or before) another one on the magnetic main lane, one behind the other, by the same rules.
    public static func move(_ ids: Set<ID>, nextTo other: ID, after: Bool = true, lanes dl: Int = 0, comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            let moving = c.clips.filter { ids.contains($0.id) && $0.id != other }.sorted { $0.start < $1.start }
            guard c.clip(other)?.lane == 0, !moving.isEmpty else { return }
            carry(moving, by: nil, lanes: dl, in: &c) { main, rest in
                let i = (rest.firstIndex { $0.id == other } ?? 0) + (after ? 1 : 0)
                return rest[..<i] + main + rest[i...]
            }
        }
    }

    /// The common part of both: `order` puts those that go into the main lane between the rest of it. Without `shift` the others move as far
    /// as the first of those.
    private static func carry(_ moving: [Clip], by shift: Double?, lanes dl: Int, trading: Bool = false, in c: inout Comp, order: (_ main: [Clip], _ rest: [Clip]) -> [Clip]) {
        let old = c, ids = Set(moving.map(\.id)), row = Row(c.clips, magnetic: c.magnetic)
        let main = c.magnetic ? moving.filter { landing($0, dl, with: moving) == 0 } : [], inMain = Set(main.map(\.id)), new = main.filter { $0.lane != 0 && row.groups[$0] != nil }
        let leaving = main.isEmpty ? [] : moving.filter { $0.lane == 0 && !inMain.contains($0.id) }
        /// What leaves the main lane, for its sound: that goes where it goes.
        func picture(_ k: Clip) -> Clip? { k.lane == 0 ? nil : partner(k, in: leaving).flatMap { inStep($0, k) ? $0 : nil } }
        /// The main clip that takes another one along.
        func taker(_ k: Clip) -> Clip? {
            guard !main.isEmpty else { return nil }
            if let m = row.owner(k), inMain.contains(m.id), row.hangs(k, on: m) { return m }
            return partner(k, in: new) ?? new.first { n in linked(k, n) || row.groups.line(k).contains { $0.id == n.id } } ?? picture(k).flatMap(taker)
        }
        let along = c.clips.filter { $0.lane != 0 && !ids.contains($0.id) && taker($0) != nil }, taken = ids.union(along.map(\.id))
        c.clips.removeAll { taken.contains($0.id) }
        var starts: [ID: Double] = [:]
        if c.magnetic, !main.isEmpty || moving.contains(where: { $0.lane == 0 }) {
            var t = 0.0
            for k in order(main, lane(0, of: c)) { starts[k.id] = t; t = c.snapToFrame(t + k.duration) }
            c.clips += main.map { k in var n = k; n.lane = 0; return n }
            for i in c.clips.indices { if let t = starts[c.clips[i].id] { c.clips[i].start = t } }
            follow(old, in: &c, away: ids)
        }
        // How far main clips really went: others that belong to them go just as far.
        func went(_ k: Clip) -> Double { (starts[k.id] ?? k.start) - k.start }
        // (Not to before the start of the timeline: they keep their arrangement there.)
        let loose = moving.filter { !inMain.contains($0.id) && taker($0) == nil }, first: Double = loose.map(\.start).min() ?? 0
        let far: Double = max(shift ?? main.first.map(went) ?? 0, -first)
        func there(_ k: Clip) -> Clip {
            guard let m = taker(k) else { return moved(k, to: k.start + far, cut: false, c) }
            // (What plays together with that one goes just as far.)
            let p = picture(k) ?? k, h = inStep(p, m) ? p : row.head(p)
            return led(k, by: h, to: h.start + went(m), cut: row.groups.keepsStep(p, with: m), wait: !row.groups.keepsStep(h, with: m), c)
        }
        // What is taken along keeps its lanes, and `untangle` makes room. What was asked for goes where there is room.
        c.clips += along.map(there)
        let landed = moving.filter { !inMain.contains($0.id) }.map { k in var n = there(k); n.lane = landing(k, dl, with: moving); return n }
        if trading { giveWay(to: landed, up: dl > 0, in: &c) }
        lay(landed, in: &c)
        // Keeps the order clips had in the file.
        let place = Dictionary(old.clips.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        c.clips.sort { (place[$0.id] ?? 0) < (place[$1.id] ?? 0) }
        if c.magnetic { untangle(&c) }
    }

    /// Makes room on the lanes that clips go to. When they go down, what is in the way there rises until it is in front of them, and what is
    /// in the way of that rises too: everything else keeps its order. When they go up, it falls behind them, if nothing is there; otherwise
    /// they have to go further up themselves. What is locked, or lies on a closed lane, stays.
    static func giveWay(to new: [Clip], up: Bool, in c: inout Comp) {
        let e = c.frame * 0.51, low = c.magnetic ? 1 : 0, all = c, coming = new.filter { $0.kind != .audio && $0.lane >= low }
        /// Clips of a lane that transitions tie to each other go together.
        struct Run { var clips: [Clip], lane: Int; let stays: Bool }
        func meet(_ a: [Clip], _ b: [Clip]) -> Bool { a.contains { x in b.contains { x.start < $0.end - e && x.end > $0.start + e } } }
        guard coming.contains(where: { k in all.clips.contains { $0.lane == k.lane && meet([$0], [k]) } }) else { return }
        let tied = Set(transitions(c).filter { $0.from != nil }.compactMap(\.to))
        var runs: [Run] = []
        for k in c.clips.filter({ $0.lane >= low }).sorted(by: { ($0.lane, $0.start) < ($1.lane, $1.start) }) {
            if tied.contains(k.id), let last = runs.last, last.lane == k.lane { runs[runs.count - 1] = Run(clips: last.clips + [k], lane: k.lane, stays: last.stays || k.locked) } else {
                runs.append(Run(clips: [k], lane: k.lane, stays: k.locked || !isOpen(k.lane, in: c)))
            }
        }
        func inWay(_ k: Clip) -> [Int] { runs.indices.filter { runs[$0].lane == k.lane && meet(runs[$0].clips, [k]) } }
        if up {
            for k in coming.sorted(by: { $0.lane > $1.lane }) {
                let way = inWay(k), falls: [Int] = way.compactMap { i in
                    guard !runs[i].stays else { return nil }
                    for l in stride(from: k.lane - 1, through: low, by: -1) {
                        guard isOpen(l, in: all), !runs.contains(where: { $0.lane == l && meet($0.clips, runs[i].clips) }) else { return nil }
                        if !coming.contains(where: { $0.lane == l && meet([$0], runs[i].clips) }) { return l }
                    }
                    return nil
                }
                if falls.count == way.count { for (i, l) in zip(way, falls) { runs[i].lane = l } }
            }
        } else {
            let fixed = coming.filter { k in !inWay(k).contains { runs[$0].stays } }.map { Run(clips: [$0], lane: $0.lane, stays: true) } + runs.filter(\.stays)
            var risen: [Run] = []
            for i in runs.indices where !runs[i].stays {
                let was = runs[i].lane
                while true {
                    let l = runs[i].lane
                    if let under = risen.filter({ $0.lane >= l && meet($0.clips, runs[i].clips) }).map(\.lane).max() { runs[i].lane = under + 1 } else if
                        (l != was && !isOpen(l, in: all)) || fixed.contains(where: { $0.lane == l && meet($0.clips, runs[i].clips) }) { runs[i].lane = l + 1 } else { break }
                }
                if runs[i].lane != was { risen.append(runs[i]) }
            }
        }
        let lanes = Dictionary(runs.flatMap { r in r.clips.map { ($0.id, r.lane) } }, uniquingKeysWith: { a, _ in a })
        for i in c.clips.indices { if let l = lanes[c.clips[i].id] { c.clips[i].lane = l } }
    }

    /// Removes clips. With `ripple` what follows on their lanes closes up; the magnetic main lane always does.
    public static func remove(_ ids: Set<ID>, ripple: Bool = false, comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            let magnetic = c.magnetic, row = Row(magnetic ? c.clips : []), gone = c.clips.filter { ids.contains($0.id) }
            c.clips.removeAll { ids.contains($0.id) && !(magnetic && $0.lane == 0) }
            forget(ids, in: &c)
            // (Where a main clip goes with them, its lane closes the gap.)
            if ripple { push(c, gone.filter { !(magnetic && $0.lane == 0) && !(row.owner($0).map { ids.contains($0.id) } ?? false) }.map { ($0.lane, $0.end, -$0.duration) }, in: &c) }
            let old = c
            c.clips.removeAll { ids.contains($0.id) }
            if magnetic { layOut(&c); follow(old, in: &c) }
            if magnetic || ripple { untangle(&c) }
        }
    }

    // MARK: Gaps

    /// Time on the magnetic main lane in which nothing is shown, on purpose: a clear clip, so what comes after it stays where it is.
    public static func gap(_ id: ID, _ start: Double, _ duration: Double) -> Clip {
        var k = Clip(id: id, kind: .solid, name: "Gap", start: start, duration: duration)
        k.props["color"] = Prop(.color(.clear))
        return k
    }

    /// Clear solids carry generators; on their own they are gaps.
    public static func isGap(_ k: Clip) -> Bool { k.kind == .solid && k.effects.isEmpty && k.prop("color").value.color.a <= 0.01 }

    /// Gaps next to each other are one gap, and one at the very end is none. (One that is locked stays as it is.)
    public static func joinGaps(_ c: inout Comp) {
        var before: ID?, gone: Set<ID> = []
        for k in lane(0, of: c) {
            guard isGap(k), k.name == "Gap", !c.isLocked(k) else { before = nil; continue }
            if let b = before, let i = c.index(b) { c.clips[i].duration = c.snapToFrame(c.clips[i].duration + k.duration); gone.insert(k.id) } else { before = k.id }
        }
        if let b = before { gone.insert(b) }
        c.clips.removeAll { gone.contains($0.id) }
        forget(gone, in: &c)
    }

    /// Takes clips out and leaves everything else where it is, also on the magnetic main lane: there a gap takes their place.
    public static func lift(_ ids: Set<ID>, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp) else { return }
        let gaps = Dictionary(uniqueKeysWithValues: c.clips.filter { c.magnetic && $0.lane == 0 && ids.contains($0.id) }.map { ($0.id, gap(p.newID("c"), $0.start, $0.duration)) })
        p.edit(comp) { c in
            c.clips = c.clips.compactMap { gaps[$0.id] ?? (ids.contains($0.id) ? nil : $0) }
            forget(ids, in: &c)
            if !gaps.isEmpty { joinGaps(&c) }
        }
    }

    /// Empties a part of a lane without closing it. Clips in `keep` stay whole.
    public static func clear(_ lane: Int, _ a: Double, _ b: Double, keep: Set<ID>, comp: ID, in p: inout Project) {
        guard var c = p.comp(comp) else { return }
        let gone = emptied(lane, a, b, keep: keep, in: &c) { p.newID("c") }
        forget(gone, in: &c)
        p.edit(comp) { $0 = c }
    }

    /// Takes a stretch of time out of everything. Two clips that still meet keep the transition between them; those that lost theirs are given back.
    /// Where a clip of the magnetic main lane is kept its time stays, with all that lies over it.
    @discardableResult public static func deleteRange(_ from: Double, _ to: Double, keep: Set<ID> = [], comp: ID, in p: inout Project) -> [(left: ID, right: ID)] {
        guard let c = p.comp(comp) else { return [] }
        let joined = c.clips.filter { $0.start > from - 0.01 && $0.start < to + 0.01 }.compactMap { k -> (left: ID, right: ID, how: Transition)? in
            guard let l = neighbor(k, after: false, in: c), let t = k.transitionIn ?? l.transitionOut else { return nil }
            return (l.id, k.id, t)
        }
        let all = kept(keep, from, to, in: c), row = c.magnetic ? lane(0, of: c).filter { all.contains($0.id) } : []
        for r in free(keep, from, to, in: c).reversed() {
            // (What is kept behind the cut moves up with its sound. Before it nothing moves, so sound that goes on from there stays as long as it is.)
            let own = together(Set(row.filter { $0.end > r.from + c.frame * 0.51 }.map(\.id)), in: c)
            cutOut(r.from, r.to, keep: all.subtracting(own), whole: own, comp: comp, in: &p)
        }
        var lost: [(left: ID, right: ID)] = []
        for x in joined {
            guard let c = p.comp(comp), let l = c.clip(x.left), let r = c.clip(x.right), abs(l.end - r.start) < 0.01 else { lost.append((x.left, x.right)); continue }
            guard l.transitionOut == nil, r.transitionIn == nil else { continue }
            var t = x.how
            t.duration = min(t.duration, l.duration, r.duration)
            p.edit(comp) { c in if let i = c.index(r.id) { c.clips[i].transitionIn = t } }
        }
        return lost
    }

    /// Takes a stretch of time out of everything and closes the gap. Clips in `keep` that reach into it (music under it all) stay as they are,
    /// with what is linked to them. Those in `whole` aren't cut in two: they begin with what they began with, and get shorter at their end.
    /// Their sound, and what gives them their shape, stays with them.
    public static func cutOut(_ from: Double, _ to: Double, keep: Set<ID> = [], whole: Set<ID> = [], comp: ID, in p: inout Project) {
        guard let c = p.comp(comp) else { return }
        let a = c.snapToFrame(max(0, from)), b = c.snapToFrame(to), d = b - a, e = c.frame * 0.51, row = whole.isEmpty ? nil : Row(c.clips, magnetic: c.magnetic)
        guard d > e else { return }
        let keep = kept(keep, a, b, in: c)
        /// The picture that a sound, or a matte, belongs to.
        func picture(_ k: Clip) -> ID? {
            guard let row, let x = row.groups.line(k).last else { return nil }
            let l = x.kind == .audio ? partner(x, in: (row.families[x.link ?? ""] ?? []).filter { $0.kind != .audio && inStep($0, x) }) ?? x : x
            return l.id == k.id ? nil : l.id
        }
        let whole = whole.union(c.clips.filter { picture($0).map(whole.contains) ?? false }.map(\.id)).subtracting(keep), spared = keep.union(whole)
        // Where both ends stay all lanes are cut at once: on each side linked clips are linked to each other then, not across the cut.
        var shapes = mattes(c)
        let middle = blade(Set(c.clips.filter { !spared.contains($0.id) && $0.start < a - e && $0.end > b + e }.map(\.id)), at: a, comp: comp, in: &p)
        shapes.formUnion(p.comp(comp).map(mattes) ?? [])
        blade(Set(middle), at: b, comp: comp, in: &p)
        guard var now = p.comp(comp) else { return }
        shapes.formUnion(mattes(now))
        // What began in the part that goes follows what comes after it.
        for x in middle {
            guard let r = now.clip(x).flatMap({ Self.rest($0, in: now) }) else { continue }
            for i in now.clips.indices where now.clips[i].parent == x { now.clips[i].parent = r.id }
        }
        // What remains of clips that others show through.
        var gone = Set(middle), rest: [ID: ID] = [:]
        for k in now.clips where shapes.contains(k.id) && k.start > a - e && k.end < b + e {
            rest[k.id] = now.clips.first { $0.lane == k.lane && $0.name == k.name && (abs(k.start - a) < e && abs($0.end - a) < e || abs(k.end - b) < e && abs($0.start - b) < e) }?.id
        }
        now.clips.removeAll { gone.contains($0.id) }
        for l in Set(c.clips.map(\.lane)).sorted() { gone.formUnion(emptied(l, a, b, keep: spared, in: &now) { p.newID("c") }) }
        func moved(_ t: Double) -> Double { t < b - e ? min(t, a) : max(0, c.snapToFrame(t - d)) }
        let there = now
        for i in now.clips.indices where !keep.contains(now.clips[i].id) && now.clips[i].end > a + e {
            let k = now.clips[i]
            var start = moved(k.start), end = moved(k.end)
            if whole.contains(k.id) {
                // With a picture that isn't cut it goes just as far as that, and it only gets shorter where that does.
                if let m = there.clip(picture(k)), whole.contains(m.id) || m.start > b - e || m.end < a + e, moved(m.end) - moved(m.start) > e {
                    start = k.start + moved(m.start) - m.start
                    if k.end < m.end - e { end = min(k.end + moved(m.start) - m.start, moved(m.end)) }
                }
                // (Nothing is before the start of the timeline.)
                let first = max(0, start), length = c.snapToFrame(end - first)
                if length < e { gone.insert(k.id); continue }
                if length < k.duration - e { now.clips[i] = trimmed(k, start: k.start + first - start, end: k.start + first - start + length) }
                start = c.snapToFrame(first)
            }
            now.clips[i].start = start
        }
        now.clips.removeAll { gone.contains($0.id) }
        // What isn't there any more to be shown through, or to show through others, leaves nothing to be seen that wasn't before.
        for i in now.clips.indices {
            guard let m = now.clips[i].matte?.clip, gone.contains(m) else { continue }
            if let r = rest[m], now.clip(r) != nil { now.clips[i].matte?.clip = r } else { hide(&now.clips[i]) }
        }
        forget(gone, in: &now)
        hideUnused(shapes, in: &now)
        p.edit(comp) { c in
            c = now
            c.markers.removeAll { $0.t > a + e && $0.t < b - e }
            for i in c.markers.indices where c.markers[i].t >= b - e { c.markers[i].t = max(0, c.markers[i].t - d) }
            (c.rangeIn, c.rangeOut) = (c.rangeIn.map(moved), c.rangeOut.map(moved))
            if let from = c.rangeIn, let to = c.rangeOut, to - from < e { (c.rangeIn, c.rangeOut) = (nil, nil) }
            pack(&c)
            // (What stays can be in the way of what comes after it.)
            untangle(&c)
        }
    }

    // MARK: Speed and length

    /// Changes how fast a clip plays; it gets shorter or longer to show the same part of the source. Its keyframes keep their place in the
    /// picture, and on the magnetic main lane so does what lies over it.
    public static func setSpeed(_ id: ID, _ speed: Double, keepLength: Bool = false, comp: ID, in p: inout Project) { setSpeed(id, speed, keepLength, with: [id], comp, in: &p) }

    ///   - with: all that get this speed.
    private static func setSpeed(_ id: ID, _ speed: Double, _ keepLength: Bool, with ids: Set<ID>, _ comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let k = c.clip(id) else { return }
        let s = speed.clamped(Clip.speeds.lowerBound, Clip.speeds.upperBound), remapped = !(k.props["timeRemap"]?.keys.isEmpty ?? true)
        // The source there is from the first picture on. (At high speeds whole frames are a lot of it: a clip can seem to use more.)
        let source = sourceLength(k, in: p).map { k.reversed ? min($0, k.sourceIn + k.sourceDuration) : $0 - k.sourceIn } ?? .infinity
        // (Backwards the end can't lie before the first picture, or all of it would play something else.)
        let room = remapped || !source.isFinite ? .infinity : k.reversed ? c.rate.time(ofFrame: c.rate.frame(at: source / s)) : source / s
        var n = k
        n.speed = s
        if keepLength {
            // A time remap says itself what plays when, and holds its last picture at the end.
            if remapped { n.props["timeRemap"]?.stretchKeys(by: k.speed / s) }
            n.duration = max(c.frame, c.snapToFrame(min(k.duration, room)))
        } else {
            n.duration = max(c.frame, c.snapToFrame(min(k.duration * k.speed / s, room)))
            let f = n.duration / k.duration
            n.eachProp { $1.stretchKeys(by: f) }
        }
        if k.reversed, !remapped, source.isFinite { n.sourceIn = max(0, source - n.sourceDuration) }
        p.edit(comp) { c in
            // The pictures go at another pace, and so does what goes along with something in them.
            let row = Row(c.clips, magnetic: c.magnetic)
            for i in c.clips.indices where c.magnetic && c.clips[i].tracks(k) && row.owner(c.clips[i])?.id == id {
                c.clips[i].duration = max(c.frame, c.snapToFrame(c.clips[i].duration * k.speed / s))
                c.clips[i].eachProp { $1.stretchKeys(by: k.speed / s) }
            }
            replace(k, by: n, in: &c) { x, t in
                if keepLength, !x.tracks(k) { return t }
                // (What begins before or after the clip keeps that distance, unless it's a partner that gets the same speed.)
                if t >= 0 && t < k.duration || ids.contains(x.id) { return t * k.speed / s }
                return t < 0 ? t : t + n.duration - k.duration
            }
        }
    }

    /// Gives a clip another length and leaves everything in it as it is, like a new time curve needs it. What follows it on the magnetic main
    /// lane makes room or closes up.
    public static func setLength(_ id: ID, _ d: Double, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let k = c.clip(id) else { return }
        var n = k
        n.duration = max(c.frame, c.snapToFrame(d))
        p.edit(comp) { replace(k, by: n, in: &$0) { $1 } }
    }

    /// Shows another file in a clip, from some second of it on. Its place, movement and effects stay, and so does its length as far as there
    /// is enough of the file. Sound that is heard before its picture may begin before the file does (`from` below 0): it starts later then.
    public static func swap(_ id: ID, to m: MediaItem, from: Double = 0, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let k = c.clip(id) else { return }
        var n = k
        // (Sound that was taken off a video stays sound.)
        n.kind = k.kind == .audio || m.kind == .audio ? .audio : (m.kind == .video ? .video : .image)
        n.media = m.id
        if k.name == p.item(k.media)?.name { n.name = m.name }
        n.props = k.props.filter { n.spec($0.key) != nil && $0.key != "timeRemap" }
        n.reversed = false
        n.sourceIn = 0
        if m.kind == .image { n.speed = 1 } else {
            // (A frame stays, also where there is nothing of the file.)
            n.sourceIn = m.duration > 0 ? min(from, max(0, m.duration - c.frame * n.speed)) : from
            if from < 0, !(c.magnetic && k.lane == 0) {
                let late = c.rate.time(ofFrame: Int((-from / n.speed / c.frame - 0.01).rounded(.up)))
                n = trimmed(n, start: c.snapToFrame(min(k.start + late, k.end - c.frame)), end: k.end)
                n.duration = c.snapToFrame(n.duration)
            }
            n.sourceIn = max(0, n.sourceIn)
        }
        p.edit(comp) { c in if let i = c.index(id) { c.clips[i] = n } }
        if let all = sourceLength(n, in: p), case let room = (all - n.sourceIn) / n.speed, room < n.duration - c.frame + 1e-6 { setLength(id, c.rate.time(ofFrame: c.rate.frame(at: room)), comp: comp, in: &p) }
    }

    /// A clip whose length has changed. On the magnetic main lane the others make room, and what lies over it goes where its `moment` is now.
    private static func replace(_ k: Clip, by n: Clip, in c: inout Comp, moment: (_ over: Clip, _ t: Double) -> Double) {
        guard let i = c.index(k.id) else { return }
        let old = c
        c.clips[i] = n
        if c.magnetic && k.lane == 0 {
            layOut(&c)
            let last = n.duration - c.frame
            follow(old, in: &c) { m, x, t in
                guard m.id == k.id else { return t }
                // (On whole frames a moment near its end could come to be after it.)
                let now = moment(x, t)
                return now < n.duration - 1e-6 ? min(now, last) : now
            }
            untangle(&c)
        } else if !isFree(k.lane, n.start, n.end, in: c, except: [k.id]) {
            c.clips[i].lane = freeLane(from: k.lane, n.start, n.end, in: c, down: k.lane < 0, except: [k.id])
        }
    }

    /// The same for several clips. Linked ones stay in step: one that starts a little later than the other still starts at the same place
    /// of the source, or with `keepLength` at the same time.
    public static func setSpeed(_ ids: Set<ID>, _ speed: Double, keepLength: Bool = false, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp) else { return }
        let list = c.clips.filter { ids.contains($0.id) }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let lengths = Dictionary(list.compactMap { k in sourceLength(k, in: p).map { (k.id, $0) } }, uniquingKeysWith: { a, _ in a })
        for k in list {
            if keepLength, let first = partner(k, in: list), inStep(first, k), first.start < k.start - 1e-6, first.reversed == k.reversed, let now = p.comp(comp)?.clip(first.id) {
                let at = now.sourceTime(at: k.start - first.start)
                if k.reversed ? at > .sameTime : at < (sourceLength(k, in: p) ?? .infinity) - .sameTime {
                    p.edit(comp) { c in if let i = c.index(k.id) { c.clips[i].sourceIn = k.reversed ? at - k.sourceDuration : at } }
                }
            }
            setSpeed(k.id, speed, keepLength, with: ids, comp, in: &p)
        }
        p.edit(comp) { c in
            for k in list where !keepLength {
                // From the one it plays together with, or else from the first. (With a clip of the magnetic lane they have moved already.)
                let with = partner(k, in: list).flatMap { inStep($0, k) && ($0.start, $0.id) < (k.start, k.id) ? $0 : nil }
                guard let first = with ?? list.first(where: { linked($0, k) }), first.id != k.id, !(c.magnetic && c.clips.contains { $0.lane == 0 && linked($0, k) }),
                      let i = c.index(k.id), let now = c.clip(first.id) else { continue }
                var n = c.clips[i]
                n.start = c.snapToFrame(now.start + (k.start - first.start) * first.speed / now.speed)
                if !isFree(n.lane, n.start, n.end, in: c, except: [n.id]) { n.lane = freeLane(from: n.lane, n.start, n.end, in: c, down: n.lane < 0, except: [n.id]) }
                c.clips[i] = n
            }
            // A start can only be on a frame, and at some speeds that is a bit off. The source makes up for it, or it would add up. The end
            // goes to the frame nearest to where it is now, too: where the two ended together they still do.
            for k in list {
                guard let x = partner(k, in: list), (x.start, x.id) < (k.start, k.id), inStep(x, k), x.speed == k.speed, k.props["timeRemap"] == nil, x.props["timeRemap"] == nil,
                      let i = c.index(k.id), let now = c.clip(x.id), case let n = c.clips[i], n.speed == now.speed else { continue }
                let was = k.sourceTime(at: 0) - x.sourceTime(at: k.start - x.start), most = max((lengths[k.id] ?? .infinity) + c.frame / 2 * n.speed, n.sourceIn + n.sourceDuration)
                func fitted(_ n: Clip) -> Clip? {
                    let by = now.sourceTime(at: n.start - now.start) + was - n.sourceTime(at: 0)
                    var m = n
                    if abs(by) > 1e-9 { m.sourceIn += by }
                    return abs(by) < 2 * c.frame * n.speed && m.sourceIn >= 0 && m.sourceIn + m.sourceDuration <= most + 1e-9 ? m : nil
                }
                var m = n
                m.duration = c.snapToFrame(now.start + (k.end - x.start) * x.speed / now.speed - n.start)
                let main = c.magnetic && n.lane == 0
                let better = !keepLength && abs(m.duration - n.duration) < 1.5 * c.frame && m.duration > c.frame / 2 && (main || isFree(m.lane, m.start, m.end, in: c, except: [m.id]))
                // (Where the source has nothing left for that, a frame less makes room.)
                var less = n
                less.duration = max(c.frame, c.snapToFrame(n.duration - c.frame))
                let fit = (better ? fitted(m) : nil) ?? fitted(n) ?? fitted(less) ?? n
                if main { replace(n, by: fit, in: &c) { $1 } } else { c.clips[i] = fit }
            }
        }
    }
}

public extension Clip {
    /// The note on an invisible clip that goes along with something in a video. Its keyframes fit the pictures of that one, and no others.
    static func track(in video: Clip) -> String { "Goes along with something in the video \(video.media ?? video.id)." }
}
private extension Clip {
    func tracks(_ video: Clip) -> Bool { kind == .null && notes == Clip.track(in: video) }
}

/// Which stretches of the lanes are taken: for placing many clips without going through all the others for each of them.
private struct Taken {
    /// In the order of their starts, each with the latest end up to there.
    private var spans: [Int: [(start: Double, last: Double)]] = [:]
    private let lanes: [Int: Lane], e: Double

    init(_ c: Comp, _ clips: [Clip]? = nil) {
        lanes = c.lanes
        e = c.frame * 0.51
        for k in clips ?? c.clips { add(k) }
    }
    mutating func add(_ k: Clip) {
        func put(into list: inout [(start: Double, last: Double)]) {
            let i = Taken.count(list, before: k.start)
            list.insert((k.start, i > 0 ? max(k.end, list[i - 1].last) : k.end), at: i)
            for j in i + 1..<list.count { if list[j].last >= k.end { break }; list[j].last = k.end }
        }
        put(into: &spans[k.lane, default: []])
    }
    private static func count(_ list: [(start: Double, last: Double)], before t: Double) -> Int {
        var a = 0, b = list.count
        while a < b { let m = (a + b) / 2; if list[m].start < t { a = m + 1 } else { b = m } }
        return a
    }

    private func isFree(_ lane: Int, _ k: Clip) -> Bool {
        guard let list = spans[lane], case let n = Taken.count(list, before: k.end - e), n > 0 else { return true }
        return list[n - 1].last <= k.start + e
    }
    /// The lanes on its side of the main lane where something lies at the time of a clip.
    func lanes(at k: Clip) -> [Int] { spans.keys.filter { ($0 < 0) == (k.lane < 0) && !isFree($0, k) } }

    /// The nearest lane with room, by the rules of `Timeline.freeLane`.
    func freeLane(from lane: Int, _ k: Clip, down: Bool) -> Int {
        func isShut(_ l: Int) -> Bool { lanes[l].map { $0.locked || (l != lane && ($0.hidden || $0.muted)) } ?? false }
        var l = lane
        while !isFree(l, k) || isShut(l) { l += down ? -1 : 1; if l == 0 { l += down ? -1 : 1 } }
        return l
    }
}
