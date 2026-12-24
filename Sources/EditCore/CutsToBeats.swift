import Foundation

extension Timeline {
    /// Moves the cuts of the main lane to beats, from left to right, each to the one nearest to where it was: so a cut that was made for a place
    /// in the music stays there. A clip shows a little less or more, and what comes after it follows; one that has nothing more to show ends on
    /// a beat before. Music and voices don't move, for the beats are theirs. With several of its clips in `ids` only those are fitted.
    /// Returns how many cuts moved, and how many are on no beat because none is near enough.
    @discardableResult
    public static func fitCuts(_ ids: Set<ID> = [], comp: ID, in p: inout Project) -> (moved: Int, off: Int) {
        guard let old = p.comp(comp), !old.lane(0).locked else { return (0, 0) }
        let beats = old.markers.filter { $0.kind == .beat }.map(\.t).sorted(), row = lane(0, of: old), main = row.filter { !$0.locked }, some = main.filter { ids.contains($0.id) }
        guard !beats.isEmpty else { return (0, 0) }
        // No clip gets longer or shorter by more than a beat: where the music is over, or beats are marked only here and there, cuts stay.
        let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }.sorted(), list = some.count > 1 ? some : main, e = old.frame * 0.51, reach = min(1.5, gaps.isEmpty ? 1 : gaps[gaps.count / 2]) + e
        var moved = 0, off = 0
        for (i, was) in list.enumerated() {
            guard let c = p.comp(comp), let k = c.clip(was.id) else { continue }
            // Shorter than this nobody sees what it is.
            let room = trimLimits(k, atStart: false, ripple: true, comp: c, in: p), least = k.start + min(0.25, k.duration)
            guard let to = beats.filter({ $0 >= least && $0 < room.upperBound + e }).min(by: { abs($0 - was.end) < abs($1 - was.end) }), abs(to - k.end) < reach,
                  // A beat that suits the next cut better, and is the only one for it, is left to that one.
                  i + 1 == list.count || abs(list[i + 1].end - to) >= abs(was.end - to) || beats.contains(where: { $0 > to + e && abs($0 - list[i + 1].end) < reach }) else {
                if was.id != row.last?.id { off += 1 }
                continue
            }
            guard abs(to - k.end) > e else { continue }
            let along = c.clips.filter { linked($0, k) && abs($0.end - k.end) < e && !$0.locked && !c.lane($0.lane).locked }.map(\.id)
            trim(Set(along + [k.id]), atStart: false, to: to, ripple: true, comp: comp, in: &p)
            moved += 1
        }
        _ = p.edit(comp) { c in
            // (What belongs to a picture goes along with it, and so does a short sound that was put on a cut, and one on the main lane closes up like all there.)
            for k in old.clips where k.kind == .audio && k.lane != 0 && k.link == nil && k.duration > 3 { if let i = c.index(k.id) { c.clips[i].start = k.start } }
            untangle(&c)
        }
        return (moved, off)
    }
}
