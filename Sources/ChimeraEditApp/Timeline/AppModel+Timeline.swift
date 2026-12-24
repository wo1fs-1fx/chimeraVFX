import AppKit
import EditCore

// What only the timeline changes in the project.
extension AppModel {
    /// The widest and the closest zoom that make sense: everything in half the view, a frame wide enough to aim at.
    var zooms: ClosedRange<Double> {
        let near = max(400, gist.rate.value * 60), far = (timeline.width * 0.5 / max(10, gist.duration)).clamped(TimelineState.zooms.lowerBound, 60)
        return far...near
    }

    /// Zooms around the playhead, or around the middle when it is out of view.
    func zoom(by k: Double) {
        let t = timeline, x = t.x(player.time), z = zooms
        t.zoom(to: (t.perSecond * k).clamped(z.lowerBound, z.upperBound), at: x >= 0 && x <= t.width ? x : t.width / 2)
    }

    /// All of it, and again: back to where one was.
    func zoomToFit() { timeline.toggle(fit: 0, max(1, comp.duration), around: player.time) }
    /// What is selected, else the marked range, else the clip at the playhead; and again: back.
    func zoomToSelection() {
        let c = comp, list = aimed
        if clips.isEmpty, c.rangeIn != nil || c.rangeOut != nil { timeline.toggle(fit: c.rangeIn ?? 0, c.rangeOut ?? c.duration, around: player.time) } else if let a = list.map(\.start).min(), let b = list.map(\.end).max() { timeline.toggle(fit: a, b, around: player.time) }
    }

    /// Opens or closes the keyframe rows of clips.
    func showRows(_ ids: Set<ID>, _ on: Bool) {
        if on { timeline.shown = nil; timeline.opened.formUnion(ids) } else { timeline.opened.subtract(ids) }
    }

    /// Selected keyframes bring their clips along: what the inspector, the curve editor and pasting go by.
    func owners(of some: Set<KeyRef>) -> (clips: Set<ID>, lead: ID?) {
        let owners = Set(some.map(\.prop.clip))
        return owners.isEmpty ? (selection, lead) : (owners.isSubset(of: selection) ? selection : owners, leader(owners))
    }
    func selectOwners() {
        let mine = keys, now = owners(of: mine)
        // (“,” and “.” move them from now on, not the edge that was chosen before.)
        if !mine.isEmpty { edge = nil }
        guard now.clips != selection || now.lead != lead else { return }
        select(now.clips, lead: now.lead)
        keys = mine
    }

    /// Stretches or squeezes a group of keyframes around a moment of the timeline. They land on frames; others in their way are replaced.
    func stretchKeys(from start: Set<KeyRef>, around anchor: Double, by k: Double, gesture: String) {
        let groups = Dictionary(grouping: start, by: \.prop), id = compID, rate = comp.rate
        let made = drag("Stretch Keyframes", gesture) { p -> Set<KeyRef> in
            var made: Set<KeyRef> = []
            p.edit(id) { c in
                for (r, list) in groups {
                    guard let i = c.index(r.clip) else { continue }
                    let from = c.clips[i].start, long = c.clips[i].duration, q = c.clips[i].prop(r), picked = Set(list.compactMap { q.keyIndex(at: $0.t) })
                    var times: [Int: Double] = [:], last: (frame: Int, key: Int)?
                    for n in picked.sorted() {
                        let was = q.keys[n].t, to = rate.time(ofFrame: rate.nearestFrame(anchor + (from + was - anchor) * k))
                        let t = (to - from).clamped(min(0, was), max(long, was)), frame = rate.nearestFrame(from + t)
                        // Of two that come to lie on the same frame the one nearer to the anchor stays.
                        if let l = last, l.frame == frame { if from + was <= anchor + .sameTime { times[l.key] = nil } else { continue } }
                        times[n] = t
                        last = (frame, n)
                    }
                    c.clips[i].store(r, q.retimed(times, near: 0.51 / rate.value, without: picked.filter { times[$0] == nil }))
                    for t in times.values { made.insert(KeyRef(r, t)) }
                }
            }
            return made
        }
        if let made { keys = made }
    }

    // MARK: Markers

    func deleteMarker(_ id: ID) {
        editComp("Remove Marker") { $0.markers.removeAll { $0.id == id } }
        if marker == id { marker = nil }
    }

    // MARK: Clips

    /// Whether something from the library can go on this kind of clip.
    func goes(_ i: LibraryItem, on k: Clip) -> Bool {
        switch i {
        case .effect(let type, _) where EffectRegistry.shared[type]?.kind == .audio: return hasSound(k)
        case .motion(let id): return PresetRegistry.shared.motion(id)?.kinds.contains(k.kind) ?? false
        default: return k.kind.isVisual
        }
    }

    /// Clips that are linked are selected, moved and cut together.
    func setLinked(_ on: Bool) {
        let ids = Set(unlocked(clips).map(\.id))
        edit(on ? "Link Clips" : "Unlink Clips") { p in
            let l: ID? = on ? p.newID("l") : nil
            p.edit(compID) { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i].link = l } }
        }
    }

    /// The label color of the selected clips; nil goes by their kind.
    func setColor(_ name: String?) {
        let ids = selection
        editComp("Label Color") { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i].color = name } }
    }

    /// Renames a clip.
    func rename(_ id: ID, _ name: String) { editClip(id, "Rename Clip") { $0.name = name } }

    /// Lanes between others that nothing lies on.
    var emptyLanes: Set<Int> { Set(Timeline.lanes(comp)).subtracting(comp.clips.map(\.lane)).subtracting([0]) }

    /// Takes empty lanes out: those further from the main lane move in, with their names and switches.
    func removeLanes(_ empty: Set<Int>) {
        let out = empty.intersection(emptyLanes)
        guard !out.isEmpty else { return }
        func now(_ l: Int) -> Int { l > 0 ? l - out.filter { $0 > 0 && $0 < l }.count : l + out.filter { $0 < 0 && $0 > l }.count }
        editComp(out.count == 1 ? "Remove Lane" : "Remove Lanes") { c in
            for i in c.clips.indices { c.clips[i].lane = now(c.clips[i].lane) }
            c.lanes = Dictionary(uniqueKeysWithValues: c.lanes.filter { !out.contains($0.key) }.map { (now($0.key), $0.value) })
        }
    }

    /// Closes the empty stretch of a lane at a time: what comes after it moves up.
    func closeGap(_ lane: Int, at t: Double) {
        guard !comp.lane(lane).locked, let g = gap(lane, at: t) else { return }
        editComp("Close Gap") { Timeline.close(g, lane: lane, in: &$0) }
    }

    /// The empty stretch between two clips of a lane, or before its first one.
    func gap(_ lane: Int, at t: Double) -> ClosedRange<Double>? {
        let list = Timeline.lane(lane, of: comp)
        guard !list.contains(where: { $0.contains(t) }), let next = list.first(where: { $0.start > t - 1e-6 }) else { return nil }
        let from = list.last { $0.end <= t + 1e-6 }?.end ?? 0
        return next.start - from > comp.frame * 0.51 ? from...next.start : nil
    }

    func hasGaps(_ lane: Int) -> Bool {
        // (The magnetic lane has only gaps that somebody wanted. The menu bar asks with every key.)
        if lane == 0, comp.magnetic { return comp.clips.contains { $0.lane == 0 && Timeline.isGap($0) } }
        var t = 0.0
        for k in Timeline.lane(lane, of: comp) { if Timeline.isGap(k) || k.start - t > comp.frame * 0.51 { return true }; t = max(t, k.end) }
        return false
    }

    /// Moves the clips of some lanes together, from the start on.
    func closeGaps(_ lanes: [Int]) {
        let id = compID, lanes = lanes.filter { !comp.lane($0).locked }, wanted = Set(comp.clips.filter { lanes.contains($0.lane) && Timeline.isGap($0) && !$0.locked }.map(\.id))
        edit("Close Gaps") { p in
            Timeline.remove(wanted, ripple: true, comp: id, in: &p)
            p.edit(id) { c in
                for lane in lanes {
                    var t = 0.0
                    for id in Timeline.lane(lane, of: c).map(\.id) {
                        if let k = c.clip(id), k.start - t > c.frame * 0.51 { Timeline.close(t...k.start, lane: lane, in: &c) }
                        t = max(t, c.clip(id)?.end ?? t)
                    }
                }
            }
        }
    }
    /// Where the menu bar closes gaps: on the lanes of the selected clips, else on the main lane.
    var gappyLanes: [Int] { (selection.isEmpty ? [0] : Set(clips.map(\.lane)).sorted()).filter { !comp.lane($0).locked && hasGaps($0) } }

    // MARK: Many at once

    /// What begins at a time or later, to make room in front of it.
    func select(after t: Double) { select(Set(clips(after: t).map(\.id))) }
    func clips(after t: Double) -> [Clip] { comp.clips.filter { $0.start >= t - 1e-6 && !isLocked($0) } }

    /// Around the selected clips, or around the one where commands act.
    func rangeAroundClips() {
        let list = clips.isEmpty ? under(now) : clips
        guard let a = list.map(\.start).min(), let b = list.map(\.end).max() else { say("Put the playhead on a clip first."); return }
        setRange(start: .some(a), end: .some(b))
    }

    /// Every cut of the main lane goes to the nearest beat, or those of several selected clips. Beats that aren't marked yet are found first.
    func fitCuts() {
        guard !comp.lane(0).locked else { say("The main lane is locked."); return }
        guard hasBeats else { findBeats(selected: false) { [weak self] in self?.fitCuts() }; return }
        guard let (n, off) = edit("Fit Cuts to Beats", { Timeline.fitCuts(selection, comp: compID, in: &$0) }) else { return }
        if n == 0 { say(off == 0 ? "The cuts are on the beats already." : "No beat is near enough to these cuts."); return }
        say("\(n) cut\(n == 1 ? "" : "s") moved to the nearest beat.\(off == 0 ? "" : " \(off) \(off == 1 ? "has" : "have") none nearby.")", [undoing])
    }
    var canFitCuts: Bool { (hasBeats || music != nil) && comp.clips.filter { $0.lane == 0 }.count > 1 }
    private var hasBeats: Bool { comp.markers.contains { $0.kind == .beat } }

    func clearMarkers(beats: Bool) { editComp(beats ? "Remove Beats" : "Remove Markers") { $0.markers.removeAll { ($0.kind == .beat) == beats } } }
}

extension Comp {
    /// The clips that are new or other than they were `before`, without those that only made room for them or went along: on a magnetic
    /// main lane only the order is somebody's choice, where its clips begin follows from it.
    func changed(since before: Comp) -> Set<ID> {
        let old = Dictionary(before.clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: Set<ID> = [], moved: [ID: Double] = [:]
        for k in clips {
            guard var was = old[k.id] else { out.insert(k.id); continue }
            let by = k.start - was.start
            was.start = k.start
            if was != k { out.insert(k.id) } else if by != 0 { moved[k.id] = by }
        }
        guard magnetic, !moved.isEmpty else { return out.union(moved.keys) }
        let order = Timeline.lane(0, of: self).map(\.id), changes = order.difference(from: Timeline.lane(0, of: before).map(\.id))
        let taken = Set(changes.insertions.compactMap { if case .insert(_, let id, _) = $0 { return id } else { return nil } })
        func slot(_ by: Double) -> Int { Int((by * 1000).rounded()) }
        let pushes = Set(order.filter { !taken.contains($0) }.compactMap { moved[$0].map(slot) })
        return out.union(moved.filter { taken.contains($0.key) || !pushes.contains(slot($0.value)) }.keys)
    }
}
