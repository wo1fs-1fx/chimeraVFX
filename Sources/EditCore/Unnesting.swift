import Foundation

// A nested clip taken apart again: the clips in it go where it was.

extension Timeline {
    /// What became of a nested clip.
    public struct Apart {
        /// The clips that were in it, also as nulls what only led others there.
        public var clips: [ID] = []
        /// Others that followed it or showed through it, and stand alone now.
        public var loose: [Clip] = []
        /// What lay outside of the part that was shown and is gone for good.
        public var unseen: [Clip] = []
        /// Its transition at the start or end is gone: no clip is there.
        public var lostStart = false, lostEnd = false
    }

    /// Whether it plays what is in it as it is. At another speed or backwards its clips can't take its place.
    public static func isPlain(_ k: Clip) -> Bool { k.speed == 1 && !k.reversed && !(k.props["timeRemap"]?.isAnimated ?? false) }

    /// Its clips take over whether it was off, silent, followed another clip or showed through one. What else was set on it is gone. What lay over
    /// it or under it still does.
    public static func unnest(_ id: ID, in comp: ID, _ p: inout Project) -> Apart? {
        guard let c = p.comp(comp), let k = c.clip(id), k.kind == .comp, isPlain(k), var inner = p.comp(k.comp) else { return nil }
        var was = p
        var out = Apart()
        out.loose = c.clips.filter { $0.parent == k.id || $0.matte?.clip == k.id }
        // (It can play in several places. Then it stays, and its clips keep their ids for themselves.)
        let stays = inner.id == p.main || p.comps.contains { $0.clips.contains { $0.comp == inner.id && $0.id != k.id } }
        let others = p.comps.filter { stays || $0.id != inner.id }.flatMap(\.clips), links = Set(others.compactMap(\.link))
        var used = Set(others.map(\.id)), names: [ID: ID] = [:], linked: [ID: ID] = [:]
        for x in inner.clips {
            names[x.id] = used.contains(x.id) ? p.newID("c") : x.id; used.insert(names[x.id] ?? x.id)
            if let l = x.link, linked[l] == nil { linked[l] = links.contains(l) ? p.newID("l") : l }
        }
        if inner.rate != c.rate { inner.setRate(c.fps) }
        let from = c.snapToFrame(k.sourceIn), to = from + k.duration
        let seen = Set(inner.clips.filter { min($0.end, to) - max($0.start, from) > c.frame * 0.51 }.map(\.id))
        // Those that only give others their shape, and none of those is left.
        let alone = Set(inner.clips.compactMap { $0.matte?.clip }).subtracting(inner.clips.filter { seen.contains($0.id) }.compactMap { $0.matte?.clip })
        /// Who leads a clip from now on. Those that lay outside of the shown part do that, too, if they are anywhere else than in the middle.
        func leader(_ x: Clip) -> Clip? {
            var up = inner.clip(x.parent), line = [x.id]
            while let u = up, !line.contains(u.id) {
                if seen.contains(u.id) || u.spec("scale") != nil && ClipProps.specs(for: .null).contains(where: { s in u.props[s.id].map { $0.isAnimated || $0.value != s.def } ?? false }) { return u }
                line.append(u.id)
                up = inner.clip(u.parent)
            }
            return nil
        }
        func follows(_ x: Clip) -> ID? { leader(x).flatMap { names[$0.id] } ?? k.parent }
        var parts: [Clip] = inner.clips.compactMap { x in
            guard seen.contains(x.id) else { return nil }
            // (One that goes on beyond the edges doesn't fade there.)
            var n = split(x, at: from, id: x.id)?.1 ?? x
            n = split(n, at: to, id: x.id)?.0 ?? n
            if let new = names[x.id], new != x.id { fixChance(&n); n = renewed(n) { p.newID($0) }; n.id = new }
            n.link = n.link.flatMap { linked[$0] }
            n.start = c.snapToFrame(n.start + k.start - from); n.duration = c.snapToFrame(n.duration)
            // (What showed through a clip that lay outside wasn't to be seen.)
            if let m = n.matte, !seen.contains(m.clip) { n.matte = nil; if !m.inverted { hide(&n) } }
            if alone.contains(x.id) { hide(&n) }
            n.parent = n.kind == .audio ? n.parent.flatMap { seen.contains($0) ? names[$0] : nil } : follows(x)
            n.matte = n.matte.flatMap { m in names[m.clip].map { Matte(clip: $0, kind: m.kind, inverted: m.inverted) } } ?? (n.kind.isVisual ? k.matte : nil)
            return n
        }
        // Those that led without being seen stay as nulls: their movement goes on, and only that.
        var leads: [Clip] = []
        for x in inner.clips where seen.contains(x.id) && x.kind != .audio {
            var up = leader(x)
            while let u = up, !seen.contains(u.id), let id = names[u.id], !leads.contains(where: { $0.id == id }) {
                var n = Clip(id: u.id, kind: .null, name: u.name, start: u.start, duration: u.duration)
                n.props = u.props.filter { n.spec($0.key) != nil }
                fixChance(&n)
                n = trimmed(n, start: from, end: to)
                (n.id, n.parent, n.start, n.duration) = (id, follows(u), k.start, k.duration)
                leads.append(n)
                up = leader(u)
            }
        }
        // What copies read of each other in there they read of each other out here: as if they had had their new ids before.
        let copies = Set((parts + leads).map(\.id)).subtracting(inner.clips.map(\.id))
        if !copies.isEmpty {
            var all = parts + leads
            readCopies(&all, of: all.map { n in inner.clips.first { names[$0.id] == n.id } ?? n })
            parts = Array(all.prefix(parts.count)); leads = Array(all.dropFirst(parts.count))
            was.edit(inner.id) { c in for n in all { if let i = c.clips.firstIndex(where: { names[$0.id] == n.id }) { c.clips[i].id = n.id; c.clips[i].effects = n.effects } } }
        }
        // The top one goes to its lane and the others below that, as far as there is room down to the main lane. What sounds under the main lane
        // in there does so here.
        func sinks(_ n: Clip) -> Bool { n.kind == .audio && n.lane < 0 && k.lane >= 0 }
        let levels = parts.filter { !sinks($0) }.map(\.lane), low = levels.min() ?? 0, high = levels.max() ?? 0
        func hasRoom(_ up: Int) -> Bool {
            parts.allSatisfy { n in sinks(n) || n.lane + up >= k.lane || (n.lane + up..<k.lane).allSatisfy { isFree($0, n.start, n.end, in: c) && isOpen($0, in: c) } }
        }
        let up = k.lane == 0 ? 0 : (k.lane < 0 ? k.lane - high : (max(k.lane - high, 1 - low)...(k.lane - low)).first(where: hasRoom) ?? k.lane - low)
        for i in parts.indices {
            let was = inner.lane(parts[i].lane)
            if !sinks(parts[i]) { parts[i].lane += up }
            // What was off, with its lane in there or with the whole, stays off.
            let now = c.lane(parts[i].lane)
            if !k.enabled || was.hidden && !now.hidden { parts[i].enabled = false }
            if k.muted || was.muted && !now.muted { parts[i].muted = true }
        }
        if !stays { out.unseen = inner.clips.filter { x in !(parts + leads).contains { $0.id == names[x.id] } } }
        if k.lane == 0, c.magnetic {
            // Holes on the main lane are filled, so nothing slides out of place.
            var t = k.start
            for x in parts.filter({ $0.lane == 0 }).sorted(by: { $0.start < $1.start }) + [Clip(id: "", kind: .null, start: k.end, duration: 0)] {
                if x.start > t + c.frame * 0.51 { parts.append(gap(p.newID("c"), t, x.start - t)) }
                t = max(t, x.end)
            }
        }
        // Its transitions lead from and to the clips at its ends.
        if let t = k.transitionIn { if let i = parts.firstIndex(where: { $0.lane == up && abs($0.start - k.start) < c.frame * 0.51 }) { parts[i].transitionIn = t } else { out.lostStart = true } }
        if let t = k.transitionOut { if let i = parts.firstIndex(where: { $0.lane == up && abs($0.end - k.end) < c.frame * 0.51 }) { parts[i].transitionOut = t } else { out.lostEnd = true } }
        p.edit(c.id) { c in
            c.clips.removeAll { $0.id == k.id }
            forget([k.id], in: &c)
            giveWay(to: parts, up: false, in: &c)
            for var n in parts {
                if !isFree(n.lane, n.start, n.end, in: c) { n.lane = freeLane(from: n.lane, n.start, n.end, in: c, down: n.lane < 0) }
                c.clips.append(n)
                out.clips.append(n.id)
            }
            for var n in leads {
                n.lane = freeLane(from: max(1, k.lane), n.start, n.end, in: c)
                c.clips.append(n)
                out.clips.append(n.id)
            }
            // What was marked in there goes along when nothing else shows it. (Beats follow their song.)
            if !stays {
                c.markers += inner.markers.filter { $0.kind != .beat && $0.t > from - c.frame / 2 && $0.t < to - c.frame / 2 }.map { var m = $0; m.t = c.snapToFrame(m.t + k.start - from); return m }
                c.markers.sort { $0.t < $1.t }
            }
            pack(&c)
        }
        if !stays { p.comps.removeAll { $0.id == inner.id } }
        if !copies.isEmpty { namesFollow(from: was, to: &p, only: copies) }
        return out
    }
}
