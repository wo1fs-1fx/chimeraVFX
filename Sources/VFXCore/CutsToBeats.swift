import Foundation

extension Timeline {
    /// Moves the cuts of the main lane to the beats nearest to them, from left to right: a clip shows a little less or more, and what comes after
    /// it follows. One that has nothing more to show ends on the beat before. With several of its clips in `ids` only those are fitted.
    /// Returns how many cuts moved; those that lie on a beat already, or have none in reach, stay.
    @discardableResult
    public static func fitCuts(_ ids: Set<ID> = [], comp: ID, in p: inout Project) -> Int {
        guard let c = p.comp(comp) else { return 0 }
        let beats = c.markers.filter { $0.kind == .beat }.map(\.t).sorted(), main = lane(0, of: c).filter { !$0.locked }, some = main.filter { ids.contains($0.id) }
        guard !beats.isEmpty, !c.lane(0).locked else { return 0 }
        var moved = 0
        for id in (some.count > 1 ? some : main).map(\.id) {
            guard let now = p.comp(comp), let k = now.clip(id) else { continue }
            // Shorter than this nobody sees what it is.
            let room = trimLimits(k, atStart: false, ripple: true, comp: now, in: p), least = k.start + min(0.25, k.duration)
            guard let to = beats.filter({ $0 >= least && room.contains($0) }).min(by: { abs($0 - k.end) < abs($1 - k.end) }), abs(to - k.end) > now.frame * 0.51 else { continue }
            trim(id, atStart: false, to: to, ripple: true, comp: comp, in: &p)
            moved += 1
        }
        return moved
    }
}
