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
}

/// A time things can snap to, and what it is.
public struct SnapTarget: Hashable, Sendable {
    public enum Kind: Int, Sendable, Comparable {
        case playhead = 0, clipEdge, beat, marker, keyframe, range, boundary, sameLength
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

    /// True when nothing on the lane overlaps the span (apart from `except`).
    public static func isFree(_ lane: Int, _ a: Double, _ b: Double, in c: Comp, except: Set<ID> = []) -> Bool {
        let e = c.frame * 0.51
        return !c.clips.contains { $0.lane == lane && !except.contains($0.id) && $0.start < b - e && $0.end > a + e }
    }

    /// The nearest lane with room, starting from `lane` and going up (or down for sound).
    public static func freeLane(from lane: Int, _ a: Double, _ b: Double, in c: Comp, down: Bool = false, except: Set<ID> = []) -> Int {
        var l = lane
        while !isFree(l, a, b, in: c, except: except) || c.lane(l).locked { l += down ? -1 : 1; if l == 0 { l += down ? -1 : 1 } }
        return l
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
    public static func transitions(_ c: Comp) -> [TransitionWindow] {
        var out: [TransitionWindow] = []
        for k in c.clips {
            if let t = k.transitionIn {
                let prev = neighbor(k, after: false, in: c)
                let d = min(t.duration, k.duration, prev?.duration ?? .infinity)
                let a = prev == nil || t.align == .start ? k.start : (t.align == .end ? k.start - d : k.start - d / 2)
                out.append(TransitionWindow(from: prev?.id, to: k.id, start: a, end: a + d, transition: t, owner: k.id, atStart: true))
            }
            if let t = k.transitionOut {
                let next = neighbor(k, after: true, in: c)
                if next?.transitionIn != nil { continue }
                let d = min(t.duration, k.duration, next?.duration ?? .infinity)
                let a = next == nil || t.align == .end ? k.end - d : (t.align == .start ? k.end : k.end - d / 2)
                out.append(TransitionWindow(from: k.id, to: next?.id, start: a, end: a + d, transition: t, owner: k.id, atStart: false))
            }
        }
        return out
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
        var beat = 0
        for m in c.markers.sorted(by: { $0.t < $1.t }) {
            if m.kind == .beat { beat += 1 }
            out.append(SnapTarget(m.t, m.kind == .beat ? .beat : .marker, m.name.isEmpty ? (m.kind == .beat ? "beat \(beat)" : "marker") : m.name))
        }
        if let a = c.rangeIn { out.append(SnapTarget(a, .range, "range start")) }
        if let b = c.rangeOut { out.append(SnapTarget(b, .range, "range end")) }
        out.append(SnapTarget(0, .boundary, "start"))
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
            k.start = lane(k.lane, of: c).last?.end ?? 0
            c.clips.append(k)
        case .free where !magnetic:
            k.lane = freeLane(from: k.lane, k.start, k.end, in: c, down: k.lane < 0 || k.kind == .audio)
            c.clips.append(k)
        case .overwrite:
            clear(k.lane, k.start, k.end, in: &c)
            c.clips.append(k)
        case .insert, .free:
            // Goes in at the nearest cut, so no clip is split by surprise.
            if let under = c.clips.first(where: { $0.lane == k.lane && $0.start < k.start - 1e-6 && $0.end > k.start + 1e-6 }) {
                k.start = k.start - under.start < under.end - k.start ? under.start : under.end
            }
            shift(after: k.start, lane: k.lane, by: k.duration, in: &c)
            c.clips.append(k)
        }
        if magnetic { pack(&c) }
        return c.clip(k.id) ?? k
    }

    /// Moves the clips of a lane that start at or after `t` (and what is attached above them, on the main lane).
    static func shift(after t: Double, lane: Int, by d: Double, in c: inout Comp) {
        let e = c.frame * 0.51, all = lane == 0 && c.magnetic
        // Music from the very start stays there when a clip goes in before the first one.
        let first = all && t < e ? self.lane(0, of: c).first : nil
        for i in c.clips.indices where c.clips[i].start >= t - e && (c.clips[i].lane == lane || all) {
            if let first, c.clips[i].lane != 0, c.clips[i].start < e, !hangs(c.clips[i], on: first) { continue }
            c.clips[i].start = max(0, c.clips[i].start + d)
        }
    }

    /// Removes what a lane shows between two times, trimming or splitting clips at the edges.
    public static func clear(_ lane: Int, _ a: Double, _ b: Double, in c: inout Comp, newID: () -> ID = { "c" + String(Int.random(in: 100_000...999_999)) }) {
        let e = c.frame * 0.51
        for k in c.clips where k.lane == lane && k.start < b - e && k.end > a + e {
            guard let i = c.index(k.id) else { continue }
            let head = k.start < a - e, tail = k.end > b + e
            if !head && !tail { c.clips.remove(at: i); continue }
            if head && tail, let right = split(k, at: b, id: newID()) { c.clips.append(right.1) }
            if head { c.clips[i] = trimmed(k, start: k.start, end: a) } else { c.clips[i] = trimmed(k, start: b, end: k.end) }
        }
    }

    /// Closes the gaps of the magnetic main lane. Clips on other lanes move with the main clip they start over.
    public static func pack(_ c: inout Comp) {
        guard c.magnetic else { return }
        let main = lane(0, of: c)
        var t = 0.0
        var moves: [(from: Double, to: Double, by: Double)] = []
        var starts: [ID: Double] = [:]
        for k in main {
            if abs(k.start - t) > 1e-9 { moves.append((k.start, k.end, t - k.start)) }
            starts[k.id] = t
            t += k.duration
        }
        guard !moves.isEmpty else { return }
        for i in c.clips.indices {
            if let s = starts[c.clips[i].id] { c.clips[i].start = s; continue }
            let s = c.clips[i].start, n = last(moves.count) { moves[$0].from <= s + 1e-6 }
            if let n, s < moves[n].to - 1e-6 { c.clips[i].start = max(0, s + moves[n].by) }
        }
    }

    /// The last of `count` things in order for which something holds that holds for all before it.
    private static func last(_ count: Int, _ holds: (Int) -> Bool) -> Int? {
        var lo = 0, hi = count
        while lo < hi { let m = (lo + hi) / 2; if holds(m) { lo = m + 1 } else { hi = m } }
        return lo > 0 ? lo - 1 : nil
    }

    // MARK: Cutting and trimming

    /// A clip with new edges. Its source and its keyframes stay where they are in time.
    public static func trimmed(_ clip: Clip, start: Double, end: Double) -> Clip {
        var k = clip
        let head = start - clip.start, tail = clip.end - end
        k.start = start
        k.duration = end - start
        if clip.kind.hasSourceTime { k.sourceIn = max(0, clip.sourceIn + (clip.reversed ? tail : head) * clip.speed) }
        if abs(head) > 1e-9 { k.eachProp { $1.shiftKeys(by: -head) } }
        return k
    }

    /// Two clips from one, or nil when the time isn't inside it. The left part keeps the id.
    public static func split(_ clip: Clip, at t: Double, id: ID) -> (Clip, Clip)? {
        guard t > clip.start + 1e-6, t < clip.end - 1e-6 else { return nil }
        // Movements by chance go on in the right part as they were, in copies of the two as well.
        var k = clip
        k.eachProp { if $1.expression != nil, $1.seed == nil { $1.seed = $0 } }
        var a = trimmed(k, start: clip.start, end: t), b = trimmed(k, start: t, end: clip.end)
        a.transitionOut = nil
        b.transitionIn = nil
        b.id = id
        if a.props["fadeOut"] != nil { a.props["fadeOut"] = nil }
        if b.props["fadeIn"] != nil { b.props["fadeIn"] = nil }
        return (a, b)
    }

    /// Cuts a clip in two and returns the new right part's id.
    @discardableResult
    public static func blade(_ id: ID, at t: Double, comp: ID, in p: inout Project) -> ID? {
        guard let c = p.comp(comp), let k = c.clip(id) else { return nil }
        guard let (a, b) = split(k, at: c.snapToFrame(t), id: id) else { return nil }
        // (Only now: taking an id already changes the project.)
        let new = p.newID("c")
        var right = b
        right.id = new
        // Effects and masks need ids of their own.
        for i in right.effects.indices { right.effects[i].id = p.newID("e") }
        for i in right.masks.indices {
            let old = right.masks[i].id, fresh = p.newID("k")
            right.masks[i].id = fresh
            for j in right.effects.indices where right.effects[j].mask == old { right.effects[j].mask = fresh }
        }
        p.edit(comp) { c in
            if let i = c.index(id) { c.clips[i] = a; c.clips.insert(right, at: i + 1) }
        }
        return new
    }

    /// The range an edge can move in: at least one frame long, inside the source, and not over a neighbour (unless rippling).
    public static func trimLimits(_ clip: Clip, atStart: Bool, ripple: Bool, comp c: Comp, in p: Project) -> ClosedRange<Double> {
        let h = handles(clip, in: p), f = c.frame
        if atStart {
            var lo = max(ripple ? -.infinity : 0, clip.start - h.before)
            if !ripple, let prev = lane(clip.lane, of: c).last(where: { $0.id != clip.id && $0.end <= clip.start + f * 0.51 }) { lo = max(lo, prev.end) }
            return min(lo, clip.end - f)...(clip.end - f)
        }
        var hi = clip.end + h.after
        if !ripple, let next = lane(clip.lane, of: c).first(where: { $0.id != clip.id && $0.start >= clip.end - f * 0.51 }) { hi = min(hi, next.start) }
        return (clip.start + f)...max(hi, clip.start + f)
    }

    /// Drags one edge of a clip to a time. With `ripple` everything after it on the lane follows; the magnetic main lane always ripples.
    public static func trim(_ id: ID, atStart: Bool, to t: Double, ripple: Bool = false, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let k = c.clip(id) else { return }
        let follow = ripple || (c.magnetic && k.lane == 0)
        let lim = trimLimits(k, atStart: atStart, ripple: follow, comp: c, in: p)
        let at = c.snapToFrame(t).clamped(lim.lowerBound, lim.upperBound)
        let hanging = atStart && c.magnetic && k.lane == 0 ? hangers([k], in: c) : []
        p.edit(comp) { c in
            guard let i = c.index(id) else { return }
            if atStart {
                var n = trimmed(k, start: at, end: k.end)
                if follow { n.start = k.start }
                c.clips[i] = n
                if follow { shiftOthers(id, after: k.end, by: k.start - at, in: &c) }
                // What lies over it stays with the moment it was put on.
                for j in c.clips.indices where hanging.contains(c.clips[j].id) { c.clips[j].start = max(k.start, c.clips[j].start + k.start - at) }
            } else {
                c.clips[i] = trimmed(k, start: k.start, end: at)
                if follow { shiftOthers(id, after: k.end, by: at - k.end, in: &c) }
            }
            pack(&c)
            untangle(&c)
        }
    }

    private static func shiftOthers(_ id: ID, after t: Double, by d: Double, in c: inout Comp) {
        guard let k = c.clip(id), abs(d) > 1e-9 else { return }
        let e = c.frame * 0.51
        for i in c.clips.indices where c.clips[i].id != id && c.clips[i].start >= t - e && (c.clips[i].lane == k.lane || (k.lane == 0 && c.magnetic)) {
            c.clips[i].start = max(0, c.clips[i].start + d)
        }
    }

    /// Moves the cut between two clips that touch: one gets longer, the other shorter.
    public static func roll(_ left: ID, _ right: ID, to t: Double, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let a = c.clip(left), let b = c.clip(right) else { return }
        let ha = handles(a, in: p), hb = handles(b, in: p), f = c.frame
        let at = c.snapToFrame(t).clamped(max(a.start + f, b.start - hb.before), max(a.start + f, min(b.end - f, a.end + ha.after)))
        p.edit(comp) { c in
            if let i = c.index(left) { c.clips[i] = trimmed(a, start: a.start, end: at) }
            if let i = c.index(right) { c.clips[i] = trimmed(b, start: at, end: b.end) }
        }
    }

    /// Shows an earlier or later part of the source without moving the clip.
    public static func slip(_ id: ID, by d: Double, comp: ID, in p: inout Project) {
        guard let k = p.comp(comp)?.clip(id), k.kind.hasSourceTime else { return }
        let len = sourceLength(k, in: p) ?? .infinity
        let new = (k.sourceIn + d * k.speed).clamped(0, max(0, len - k.sourceDuration))
        p.edit(comp) { c in if let i = c.index(id) { c.clips[i].sourceIn = new } }
    }

    // MARK: Moving and removing

    /// The lane a clip goes to when `moving` ones go `dl` lanes up. Sound stays below the main lane, and on its own lane when pictures
    /// move along with it.
    public static func landing(_ k: Clip, _ dl: Int, with moving: [Clip]) -> Int {
        guard k.kind == .audio, k.lane < 0 else { return k.lane + dl }
        return moving.contains { $0.kind != .audio } ? k.lane : min(-1, k.lane + dl)
    }

    /// Moves clips by a time and a number of lanes, keeping their arrangement. Where they would cover other clips they go to free lanes.
    /// On the magnetic main lane a clip goes in at the cut nearest to its start and the others close up. What lies over it, and what is
    /// linked to it, stays with it.
    public static func move(_ ids: Set<ID>, by d: Double, lanes dl: Int, comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            let moving = c.clips.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
            guard let first = moving.first?.start else { return }
            let shift = c.snapToFrame(max(-first, d))
            let main = c.magnetic ? moving.filter { landing($0, dl, with: moving) == 0 } : [], along = main.filter { $0.lane == 0 }
            let inMain = Set(main.map(\.id)), hanging = hangers(along, in: c).subtracting(ids)
            var rest = c
            rest.clips.removeAll { ids.contains($0.id) || hanging.contains($0.id) }
            if !main.isEmpty || (c.magnetic && moving.contains { $0.lane == 0 }) { pack(&rest) }
            for k in main {
                // With the others closed up, its old place is a cut too: a clip that hasn't moved stays.
                let held = max(0, k.start + shift), cuts = [0] + lane(0, of: rest).map(\.end)
                var n = k
                n.lane = 0
                n.start = cuts.min { abs($0 - held) < abs($1 - held) } ?? 0
                Timeline.shift(after: n.start, lane: 0, by: n.duration, in: &rest)
                rest.clips.append(n)
            }
            if !main.isEmpty { pack(&rest) }
            // How far main clips really went: others that belong to them go just as far.
            let packed = Dictionary(uniqueKeysWithValues: rest.clips.map { ($0.id, $0.start) })
            let went = along.map { k in (packed[k.id] ?? k.start) - k.start }
            let linked = Dictionary(zip(along, went).compactMap { k, by in k.link.map { ($0, by) } }, uniquingKeysWith: { a, _ in a })
            var taken = Taken(rest)
            for k in c.clips.filter({ (ids.contains($0.id) && !inMain.contains($0.id)) || hanging.contains($0.id) }).sorted(by: { $0.start < $1.start }) {
                let by = k.link.flatMap { linked[$0] } ?? owner(k, along).map { went[$0] } ?? shift
                let to = hanging.contains(k.id) ? k.lane : landing(k, dl, with: moving)
                var n = k
                n.start = max(0, k.start + by)
                n.lane = hanging.contains(k.id) && taken.isFree(to, n.start, n.end) ? to : taken.freeLane(from: to, n.start, n.end)
                taken.add(n)
                rest.clips.append(n)
            }
            // Keeps the order clips had in the file.
            let order = Dictionary(uniqueKeysWithValues: c.clips.enumerated().map { ($1.id, $0) })
            rest.clips = rest.clips.map { (order[$0.id] ?? 0, $0) }.sorted { $0.0 < $1.0 }.map(\.1)
            c = rest
            untangle(&c)
        }
    }

    /// True for a clip that belongs to one of the main lane: it starts over it, and at least half of it lies there. Music or a grade that
    /// runs on over many clips belongs to none of them.
    static func hangs(_ k: Clip, on m: Clip) -> Bool { k.lane != 0 && k.start >= m.start - 1e-6 && k.start < m.end - 1e-6 && min(k.end, m.end) - k.start >= k.duration * 0.5 - 1e-6 }
    /// Which of these main clips, in the order of time, a clip belongs to.
    private static func owner(_ k: Clip, _ main: [Clip]) -> Int? { last(main.count) { main[$0].start <= k.start + 1e-6 }.flatMap { hangs(k, on: main[$0]) ? $0 : nil } }
    /// What lies over these main clips.
    static func hangers(_ main: [Clip], in c: Comp) -> Set<ID> {
        let list = main.sorted { $0.start < $1.start }
        return list.isEmpty ? [] : Set(c.clips.filter { owner($0, list) != nil }.map(\.id))
    }

    /// After main clips have moved, others that went along can come to lie over each other: the later one goes to a free lane.
    static func untangle(_ c: inout Comp) {
        guard c.magnetic else { return }
        let e = c.frame * 0.51, clips = c.clips, lanes = Dictionary(grouping: clips.indices.filter { clips[$0].lane != 0 }) { clips[$0].lane }
        for (l, list) in lanes.sorted(by: { abs($0.key) < abs($1.key) }) {
            var end = -Double.infinity
            for i in list.sorted(by: { clips[$0].start < clips[$1].start }) {
                let k = clips[i]
                if k.start < end - e { c.clips[i].lane = freeLane(from: l, k.start, k.end, in: c, down: l < 0, except: [k.id]) } else { end = max(end, k.end) }
            }
        }
    }

    /// Removes clips. With `ripple` what follows on their lanes closes up; the magnetic main lane always does.
    public static func remove(_ ids: Set<ID>, ripple: Bool = false, comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            let gone = c.clips.filter { ids.contains($0.id) }.sorted { $0.start > $1.start }
            c.clips.removeAll { ids.contains($0.id) }
            for i in c.clips.indices {
                if let x = c.clips[i].parent, ids.contains(x) { c.clips[i].parent = nil }
                if let m = c.clips[i].matte, ids.contains(m.clip) { c.clips[i].matte = nil }
            }
            for k in gone where ripple && !(c.magnetic && k.lane == 0) {
                for i in c.clips.indices where c.clips[i].lane == k.lane && c.clips[i].start >= k.end - 1e-6 { c.clips[i].start = max(0, c.clips[i].start - k.duration) }
            }
            pack(&c)
            untangle(&c)
        }
    }

    /// Changes how fast a clip plays; it gets shorter or longer to show the same part of the source. Its keyframes keep their place in the picture.
    public static func setSpeed(_ id: ID, _ speed: Double, keepLength: Bool = false, comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), let k = c.clip(id) else { return }
        let s = speed.clamped(0.01, 100)
        var n = k
        n.speed = s
        if keepLength {
            // A time remap says itself what plays when, and holds its last picture at the end.
            if !(k.props["timeRemap"]?.keys.isEmpty ?? true) { n.props["timeRemap"]?.stretchKeys(by: k.speed / s) }
            else if let len = sourceLength(k, in: p) { n.duration = max(c.frame, min(k.duration, (len - k.sourceIn) / s)) }
        } else {
            n.duration = max(c.frame, c.snapToFrame(k.duration * k.speed / s))
            let f = n.duration / k.duration
            n.eachProp { $1.stretchKeys(by: f) }
        }
        n.duration = c.snapToFrame(n.duration)
        p.edit(comp) { c in
            guard let i = c.index(id) else { return }
            c.clips[i] = n
            if c.magnetic && k.lane == 0 {
                shiftOthers(id, after: k.end, by: n.duration - k.duration, in: &c)
                pack(&c)
                untangle(&c)
            } else if !isFree(k.lane, n.start, n.end, in: c, except: [id]) {
                c.clips[i].lane = freeLane(from: k.lane, n.start, n.end, in: c, down: k.lane < 0, except: [id])
            }
        }
    }
}

/// Which stretches of the lanes are taken: for placing many clips without going through all the others for each of them.
struct Taken {
    private var spans: [Int: [(start: Double, end: Double)]] = [:]
    private let locked: Set<Int>, e: Double

    init(_ c: Comp) {
        locked = Set(c.lanes.filter { $0.value.locked }.keys)
        e = c.frame * 0.51
        for k in c.clips { add(k) }
    }
    mutating func add(_ k: Clip) { spans[k.lane, default: []].append((k.start, k.end)) }

    func isFree(_ lane: Int, _ a: Double, _ b: Double) -> Bool { !(spans[lane] ?? []).contains { $0.start < b - e && $0.end > a + e } }

    /// The nearest lane with room, going away from the main lane.
    func freeLane(from lane: Int, _ a: Double, _ b: Double) -> Int {
        let step = lane < 0 ? -1 : 1
        var l = lane
        while !isFree(l, a, b) || locked.contains(l) { l += step }
        return l
    }
}
