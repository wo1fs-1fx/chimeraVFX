import Foundation

// What is done to the sound on the timeline, the same for people and for agents.

extension Timeline {
    /// True when the sound of a video lies on a lane of its own already.
    public static func isDetached(_ k: Clip, in c: Comp) -> Bool {
        k.link != nil && c.clips.contains { $0.kind == .audio && $0.link == k.link && $0.media == k.media && $0.start < k.end - 1e-6 && $0.end > k.start + 1e-6 }
    }

    /// Puts the sound of videos on lanes of its own, with what was set for it and the effects that are for the ear. The two stay linked.
    /// (Only once: twice the same sound would be twice as loud.)
    public static func detachAudio(_ clips: [Clip], comp: ID, in p: inout Project) -> [ID] {
        clips.compactMap { k in
            guard k.kind == .video, p.item(k.media)?.hasAudio ?? false, let c = p.comp(comp), !isDetached(k, in: c) else { return nil }
            let link = k.link ?? p.newID("l"), id = p.newID("c")
            var a = Clip(id: id, kind: .audio, name: k.name, start: k.start, duration: k.duration)
            a.media = k.media; a.sourceIn = k.sourceIn; a.speed = k.speed; a.reversed = k.reversed; a.keepPitch = k.keepPitch; a.link = link
            for s in ClipProps.audio + [ClipProps.timeRemap] { a.props[s.id] = k.props[s.id] }
            a.effects = k.effects.filter(isForTheEar)
            _ = p.edit(comp) { c in
                // (On a muted lane nobody would hear it any more.)
                a.lane = freeLane(from: c.audible(-1), a.start, a.end, in: c, down: true)
                c.clips.append(a)
                guard let i = c.index(k.id) else { return }
                c.clips[i].muted = true
                c.clips[i].link = link
                c.clips[i].effects.removeAll(where: isForTheEar)
            }
            return id
        }
    }

    private static func isForTheEar(_ e: Effect) -> Bool { EffectRegistry.shared[e.type]?.kind == .audio }

    /// Marks the beats of a file wherever it plays, also inside nested compositions. Each is on the frame it falls on: a flash is brightest
    /// there. Beats that were marked there before go. Returns how many there are now.
    @discardableResult
    public static func markBeats(_ beats: [Double], of media: ID, in p: inout Project) -> Int {
        /// The beats under each clip that plays the file, directly or somewhere inside.
        func found(in c: Comp, _ depth: Int = 0) -> [(clip: Clip, times: [Double])] {
            c.clips.filter { $0.props["timeRemap"]?.keys.isEmpty ?? true }.compactMap { k in
                var inside = beats
                if k.media != media {
                    guard depth < 12, let n = p.comp(k.comp), case let there = found(in: n, depth + 1), !there.isEmpty else { return nil }
                    inside = there.flatMap(\.times)
                }
                return (k, inside.map { b in k.playsBackwards ? k.end - (b - k.sourceIn) / k.speed : k.start + (b - k.sourceIn) / k.speed }.filter { $0 >= k.start - 1e-6 && $0 < k.end - 1e-6 })
            }
        }
        var n = 0
        for (c, clips) in p.comps.map({ ($0, found(in: $0)) }) where !clips.isEmpty {
            let marks = Set(clips.flatMap(\.times).map(c.snapToFrame)).sorted().map { Marker(id: p.newID("b"), t: $0, kind: .beat) }
            _ = p.edit(c.id) { c in
                c.markers.removeAll { m in m.kind == .beat && clips.contains { m.t >= $0.clip.start - 0.01 && m.t <= $0.clip.end + 0.01 } }
                c.markers = (c.markers + marks).sorted { $0.t < $1.t }
            }
            n += marks.count
        }
        return n
    }

    /// Moves the cuts of the main lane to the beats that are marked, each to the one nearest to where it was; with `ids` only those between
    /// these clips. A picture that has no more to show ends a beat earlier, and one that is shorter than a beat keeps its length. Music and
    /// voices stay where they are: the beats are theirs. Returns how many of the cuts are on a beat now.
    @discardableResult
    public static func cutsToBeats(_ ids: Set<ID>? = nil, comp: ID, in p: inout Project) -> (on: Int, of: Int) {
        guard let old = p.comp(comp), !old.lane(0).locked else { return (0, 0) }
        let beats = old.markers.filter { $0.kind == .beat }.map(\.t).sorted(), row = lane(0, of: old), e = old.frame * 0.51
        let cuts = zip(row, row.dropFirst()).filter { a, b in abs(a.end - b.start) < e && ids.map { $0.contains(a.id) && $0.contains(b.id) } ?? true }.map(\.0)
        var on = 0
        for was in cuts {
            guard let c = p.comp(comp), let k = c.clip(was.id) else { continue }
            let last = trimLimits(k, atStart: false, ripple: true, comp: c, in: p).upperBound + e
            // (A beat that the cut before has taken already is no place for another one.)
            if !k.locked, let near = beats.min(by: { abs($0 - was.end) < abs($1 - was.end) }), near > k.start + e, let t = beats.last(where: { $0 > k.start + e && $0 <= near && $0 < last }) {
                let along = c.clips.filter { linked($0, k) && abs($0.end - k.end) < e }.map(\.id)
                trim(Set(along + [k.id]), atStart: false, to: t, ripple: true, comp: comp, in: &p)
            }
            if let end = p.comp(comp)?.clip(k.id)?.end, beats.contains(where: { abs($0 - end) < e }) { on += 1 }
        }
        _ = p.edit(comp) { c in
            // (Not those that belong to a picture, and not the short ones that were put on a cut.)
            for k in old.clips where k.kind == .audio && k.link == nil && k.duration > 3 { if let i = c.index(k.id) { c.clips[i].start = k.start } }
            untangle(&c)
        }
        return (on, cuts.count)
    }

    /// Where the last clip ends that shows something.
    public static func pictureEnd(_ c: Comp) -> Double {
        let mattes = Set(c.clips.compactMap { $0.matte?.clip }), solo = c.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
        return c.clips.filter { k in
            guard k.enabled, k.kind.isVisual, k.kind != .adjustment, !c.lane(k.lane).hidden, !solo || k.solo, !mattes.contains(k.id) else { return false }
            return k.kind != .solid || !k.effects.isEmpty || k.prop("color").value.color.a > 0.01
        }.map(\.end).max() ?? 0
    }

    /// Sounds that go on over nothing after the last picture end with it, and fade out. Returns which.
    public static func endWithPicture(comp: ID, in p: inout Project) -> [ID] {
        guard let c = p.comp(comp) else { return [] }
        let end = pictureEnd(c), late = c.clips.filter { $0.kind == .audio && !$0.locked && !c.lane($0.lane).locked && $0.start < end - c.frame && $0.end > end + c.frame / 2 }
        for k in late { trim(k.id, atStart: false, to: end, comp: comp, in: &p) }
        _ = p.edit(comp) { c in
            for k in late { if let i = c.index(k.id) { c.clips[i].props["fadeOut"] = Prop(.number(max(k.prop("fadeOut").value.number, min(2, c.clips[i].duration / 3).rounded(to: 100)))) } }
        }
        return late.map(\.id)
    }
}

private extension Double {
    func rounded(to n: Double) -> Double { (self * n).rounded() / n }
}
