import AppKit
import VFXCore

// What only the timeline changes in the project.
extension AppModel {
    /// The widest and the closest zoom that make sense: everything in half the view, a frame wide enough to aim at.
    var zooms: ClosedRange<Double> {
        let near = max(400, comp.rate.value * 60), far = (timeline.width * 0.5 / max(10, comp.duration)).clamped(0.5, 60)
        return far...near
    }

    /// Zooms around the playhead, or around the middle when it is out of view.
    func zoom(by k: Double) {
        let t = timeline, x = t.x(player.time), z = zooms
        t.zoom(to: (t.perSecond * k).clamped(z.lowerBound, z.upperBound), at: x >= 0 && x <= t.width ? x : t.width / 2)
    }

    /// Opens or closes the keyframe rows of clips.
    func showRows(_ ids: Set<ID>, _ on: Bool) {
        if on { timeline.shown = nil; timeline.opened.formUnion(ids) } else { timeline.opened.subtract(ids) }
    }

    /// Stretches or squeezes a group of keyframes around a moment of the timeline. They land on frames; others in their way are replaced.
    func stretchKeys(from start: Set<KeyRef>, around anchor: Double, by k: Double, gesture: String) {
        var made: Set<KeyRef> = []
        let groups = Dictionary(grouping: start, by: \.prop), id = compID
        drag("Stretch Keyframes", gesture) { p in
            p.edit(id) { c in
                for (r, list) in groups {
                    guard let i = c.index(r.clip) else { continue }
                    let from = c.clips[i].start, long = c.clips[i].duration, near = c.frame * 0.51
                    let q = c.clips[i].prop(r), path = q.followsPath(c.clips[i].spec(r))
                    var times: [Int: Double] = [:], used: Set<Int> = []
                    // From the anchor outwards; two that come to lie on the same frame become one.
                    for n in Set(list.compactMap { q.keyIndex(at: $0.t) }).sorted(by: { abs(from + q.keys[$0].t - anchor) < abs(from + q.keys[$1].t - anchor) }) {
                        let t = (c.snapToFrame(anchor + (from + q.keys[n].t - anchor) * k) - from).clamped(min(0, q.keys[n].t), max(long, q.keys[n].t))
                        if used.insert(c.rate.nearestFrame(from + t)).inserted { times[n] = t }
                    }
                    let picked = Set(list.compactMap { q.keyIndex(at: $0.t) })
                    let gone = Set(q.keys.indices.filter { n in picked.contains(n) ? times[n] == nil : times.values.contains { abs($0 - q.keys[n].t) < near } })
                    c.clips[i].store(r, q.retimed(times, removing: gone, path: path))
                    for t in times.values { made.insert(KeyRef(r, t)) }
                }
            }
        }
        keys = made
    }

    // MARK: Markers

    func deleteMarker(_ id: ID) {
        editComp("Remove Marker") { $0.markers.removeAll { $0.id == id } }
        if marker == id { marker = nil }
    }

    // MARK: Clips

    /// Clips that are linked are selected, moved and cut together.
    func setLinked(_ on: Bool) {
        let ids = selection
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

    /// Closes the empty stretch of a lane at a time: what comes after it moves up.
    func closeGap(_ lane: Int, at t: Double) {
        guard let g = gap(lane, at: t) else { return }
        editComp("Close Gap") { c in for i in c.clips.indices where c.clips[i].lane == lane && c.clips[i].start >= g.upperBound - 1e-6 { c.clips[i].start -= g.upperBound - g.lowerBound } }
    }

    /// The empty stretch between two clips of a lane, or before its first one.
    func gap(_ lane: Int, at t: Double) -> ClosedRange<Double>? {
        let list = Timeline.lane(lane, of: comp)
        guard !list.contains(where: { $0.contains(t) }), let next = list.first(where: { $0.start > t - 1e-6 }) else { return nil }
        let from = list.last { $0.end <= t + 1e-6 }?.end ?? 0
        return next.start - from > comp.frame * 0.51 ? from...next.start : nil
    }

    func hasGaps(_ lane: Int) -> Bool {
        var t = 0.0
        for k in Timeline.lane(lane, of: comp) { if k.start - t > comp.frame * 0.51 { return true }; t = max(t, k.end) }
        return false
    }

    /// Moves the clips of a lane together, from the start on.
    func closeGaps(_ lane: Int) {
        editComp("Close Gaps") { c in
            var t = 0.0
            for k in Timeline.lane(lane, of: c) { if let i = c.index(k.id) { c.clips[i].start = t; t += k.duration } }
        }
    }
}
