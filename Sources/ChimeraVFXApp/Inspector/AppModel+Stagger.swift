import VFXCore

// One after another: clips that start a little later each, or keyframes that do.

extension AppModel {
    /// Things that move together: a clip with what is linked to it, or the keyframes of a clip.
    struct Turn<Item> { var items: [Item]; var at: Double }

    /// The clips that can start one after another, from the lowest lane up, those on one lane as they come.
    static func turns(_ list: [Clip], in c: Comp) -> [Turn<Clip>] {
        let free = list.filter { !$0.locked && !c.lane($0.lane).locked && !($0.lane == 0 && c.magnetic) }.sorted { ($0.lane < 0 ? 1 : 0, abs($0.lane), $0.start) < ($1.lane < 0 ? 1 : 0, abs($1.lane), $1.start) }
        var links: Set<ID> = []
        return free.compactMap { k in
            guard let l = k.link else { return Turn(items: [k], at: k.start) }
            return links.insert(l).inserted ? Turn(items: free.filter { $0.link == l }, at: k.start) : nil
        }
    }

    /// Keyframes clip by clip, in the same order; those of a single clip setting by setting.
    static func turns(_ keys: Set<KeyRef>, in c: Comp) -> [Turn<KeyRef>] {
        let ids = Set(keys.map(\.prop.clip)), clips = c.clips.filter { ids.contains($0.id) }
        guard clips.count > 1 else {
            guard let k = clips.first else { return [] }
            let all = Dictionary(grouping: keys, by: \.prop)
            return k.animated.compactMap { all[$0] }.map { l in Turn(items: l, at: k.start + (l.map(\.t).min() ?? 0)) }
        }
        return clips.sorted { ($0.lane, $0.start) < ($1.lane, $1.start) }.map { k in
            let l = keys.filter { $0.prop.clip == k.id }
            return Turn(items: Array(l), at: k.start + (l.map(\.t).min() ?? 0))
        }
    }

    /// How much later each of them comes than the one before. nil when that differs.
    static func gap(_ starts: [Double], _ frame: Double) -> Double? {
        guard starts.count > 1 else { return nil }
        let mean = (starts[starts.count - 1] - starts[0]) / Double(starts.count - 1)
        return starts.indices.allSatisfy { abs(starts[0] + mean * Double($0) - starts[$0]) < frame * 1.01 } ? mean : nil
    }

    var canStagger: Bool { keys.isEmpty ? AppModel.turns(clips, in: comp).count > 1 : AppModel.turns(keys, in: comp).count > 1 }

    /// Lets the selected clips, or the selected keyframes of several clips, begin one after another. The first stays where it is; with a time
    /// below zero the order is turned around. `from` are the keyframes as they were when a drag began.
    func stagger(by gap: Double, from: Set<KeyRef>? = nil, gesture: String? = nil) {
        stagger(from ?? keys, gesture) { list in
            let first = list.min() ?? 0
            return list.indices.map { first + abs(gap) * Double(gap < 0 ? list.count - 1 - $0 : $0) }
        }
    }

    /// Each on a beat of its own: the first on the one nearest to it, the others on those that follow.
    func staggerOnBeats() {
        let beats = comp.markers.filter { $0.kind == .beat }.map(\.t).sorted()
        guard !beats.isEmpty else { say("There are no beats yet. Press ⌥M on each beat while the music plays, or choose Find Beats on the song."); return }
        var short = 0
        stagger(keys, nil) { list in
            let first = list.min() ?? 0, n = beats.indices.min { abs(beats[$0] - first) < abs(beats[$1] - first) } ?? 0
            short = max(0, list.count - (beats.count - n))
            return list.indices.map { n + $0 < beats.count ? beats[n + $0] : list[$0] }
        }
        if short > 0 { say("There aren’t enough beats: \(short) stayed where \(short == 1 ? "it was" : "they were").") }
    }

    private func stagger(_ keys: Set<KeyRef>, _ gesture: String?, _ times: @escaping ([Double]) -> [Double]) {
        let id = compID, picked = selection, name = "Stagger"
        var moved: Set<KeyRef> = []
        func work(_ p: inout Project) {
            guard let c = p.comp(id) else { return }
            if keys.isEmpty {
                let list = AppModel.turns(c.clips.filter { picked.contains($0.id) }, in: c)
                for (t, to) in zip(list, times(list.map(\.at))) { Timeline.move(Set(t.items.map(\.id)), by: to - t.at, lanes: 0, comp: id, in: &p) }
                return
            }
            let list = AppModel.turns(keys, in: c), rate = c.rate
            p.edit(id) { c in
                for (t, to) in zip(list, times(list.map(\.at))) {
                    for (r, mine) in Dictionary(grouping: t.items, by: \.prop) {
                        guard let i = c.index(r.clip) else { continue }
                        let q = c.clips[i].prop(r), by = rate.time(ofFrame: rate.nearestFrame(to)) - t.at
                        let new = Dictionary(mine.compactMap { k in q.keyIndex(at: k.t).map { ($0, k.t + by) } }, uniquingKeysWith: { a, _ in a })
                        c.clips[i].store(r, q.retimed(new, near: 0.51 / rate.value))
                        for t in new.values { moved.insert(KeyRef(r, t)) }
                    }
                }
            }
        }
        if let gesture { drag(name, gesture, work) } else { edit(name, work) }
        if !keys.isEmpty { self.keys = moved }
    }
}
