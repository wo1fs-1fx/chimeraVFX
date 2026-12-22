import Foundation

// Beats on the timeline: where those of a song are heard, and how they stay with it.

extension Timeline {
    /// Beats, or other moments of a sound, by their number.
    private typealias Times = [(n: Int, t: Double)]
    /// A beat in the clip it is heard in. One clip can play it several times: along a time curve, or when the song is in it twice.
    private struct Place: Hashable { let clip: ID, beat: Int, turn: Int }

    /// When moments of its source are heard in a clip.
    private static func times(_ all: Times, in k: Clip, _ frame: Double) -> Times {
        guard k.hasTimeCurve else {
            return all.map { ($0.n, k.reversed ? k.end - ($0.t - k.sourceIn) / k.speed : k.start + ($0.t - k.sourceIn) / k.speed) }.filter { k.contains($0.1) }
        }
        // Along a time curve: in the frames that pass them. What it jumps over isn't heard.
        let all = all.sorted { $0.t < $1.t }
        var out: Times = [], a = k.sourceTime(at: 0)
        for i in 0..<Int((k.duration / frame).rounded()) {
            let b = k.sourceTime(at: Double(i + 1) * frame), low = min(a, b), high = max(a, b)
            defer { a = b }
            guard high > low, high - low < 5 * frame else { continue }
            var first = 0, last = all.count
            while first < last { let m = (first + last) / 2; if all[m].t < low { first = m + 1 } else { last = m } }
            for x in all[first...].prefix(while: { $0.t < high }) { out.append((x.n, k.start + (Double(i) + (x.t - a) / (b - a)) * frame)) }
        }
        return out
    }

    /// When moments of a file are heard in a composition: in each clip that plays it, directly or somewhere inside.
    private static func heard(_ all: [Double], of media: ID, in c: Comp, _ p: Project) -> [(clip: Clip, beats: Times)] {
        let own = all.enumerated().map { (n: $0.offset, t: $0.element) }
        /// Nested compositions are looked through once: one can be in another a hundred times. nil: the file doesn't play in there.
        var known: [ID: Times?] = [:]
        func inside(_ id: ID?) -> Times? {
            guard let n = p.comp(id) else { return nil }
            if let found = known[n.id] { return found }
            known[n.id] = .some(nil) // (One that is in itself adds nothing.)
            let there = each(n), found = there.isEmpty ? nil : there.flatMap(\.beats)
            known[n.id] = .some(found)
            return found
        }
        func each(_ c: Comp) -> [(clip: Clip, beats: Times)] {
            c.clips.compactMap { k in
                if k.media == media { return (k, times(own, in: k, c.frame)) }
                return inside(k.comp).map { (k, times($0, in: k, c.frame)) }
            }
        }
        return each(c)
    }

    /// Which moment of a file is heard at a time, and in which clip.
    private static func moment(of media: ID, at t: Double, in c: Comp, _ p: Project, _ depth: Int = 0) -> (clip: ID, t: Double)? {
        c.clips.lazy.filter { $0.contains(t) }.compactMap { k in
            let s = k.sourceTime(at: t - k.start)
            if k.media == media { return (k.id, s) }
            return depth < 12 ? p.comp(k.comp).flatMap { moment(of: media, at: s, in: $0, p, depth + 1) }.map { (k.id, $0.t) } : nil
        }.first
    }

    /// Where a moment of a nested composition shows. When it does in several places, the first one of them.
    public static func outside(_ comp: ID, at t: Double, in p: Project) -> (comp: ID, t: Double)? {
        for c in p.comps { for k in c.clips where k.comp == comp { if let at = times([(0, t)], in: k, c.frame).first { return (c.id, at.t) } } }
        return nil
    }

    // MARK: Marking them

    /// Marks the beats of a file wherever it plays, also inside nested compositions and in those that play under it. Each is on the frame it falls
    /// on: a flash is brightest there. Beats that were marked there before go. `bars`: those that begin a bar. Returns how many there are now.
    @discardableResult
    public static func markBeats(_ all: [Double], bars: [Double] = [], of media: ID, in p: inout Project) -> Int {
        let ones = Set(bars)
        var n = 0, marked: Set<ID> = []
        for (c, clips) in p.comps.map({ ($0, heard(all, of: media, in: $0, p)) }) where !clips.isEmpty {
            // (Two can fall on one frame.)
            let times = Dictionary(clips.flatMap(\.beats).map { (c.snapToFrame($0.t), ones.contains(all[$0.n])) }, uniquingKeysWith: { $0 || $1 }).sorted { $0.key < $1.key }
            let marks = zip(p.newIDs("b", times.count), times).map { Marker(id: $0, t: $1.key, kind: .beat, bar: $1.value ? true : nil) }
            _ = p.edit(c.id) { c in
                c.markers.removeAll { m in m.kind == .beat && clips.contains { m.t >= $0.clip.start - 0.01 && m.t <= $0.clip.end + 0.01 } }
                c.markers = (c.markers + marks).sorted { $0.t < $1.t }
            }
            n += marks.count
            marked.insert(c.id)
        }
        handDown(to: Set(p.comps.filter { c in !marked.contains(c.id) && !playsSong(c, p) && marked.contains { p.comp($0, contains: c.id) } }.map(\.id)), in: &p)
        return n
    }

    /// The beats that begin a bar. Where that isn't known, as with beats that somebody tapped, a bar has four.
    public static func bars(_ beats: [Marker]) -> [Double] {
        let ones = beats.filter { $0.bar == true }.map(\.t)
        return ones.isEmpty ? stride(from: 0, to: beats.count, by: 4).map { beats[$0].t } : ones
    }

    // MARK: Staying with the song

    /// The beats that were found in a song belong to it: they are marked wherever it plays, also after it was moved, cut, slowed, copied, pasted or
    /// nested, and where time is cut out above it. What somebody took off stays off. What was tapped by hand goes along. Two on one frame are one.
    public static func beatsFollow(from old: Project, to p: inout Project) {
        guard (p.comps + old.comps).contains(where: { $0.markers.contains { $0.kind == .beat } }) || p.media.contains(where: hasBeats) else { return }
        // (Those that were just found are marked already.)
        let songs = (p.media + old.media.filter { p.item($0.id) == nil }).filter { m in (m.isMusic || hasBeats(m)) && old.item(m.id).map { $0.beats == m.beats } ?? true }, ids = Set(songs.map(\.id))
        func players(_ p: Project) -> [[Clip]] { p.comps.map { $0.clips.filter { k in k.comp != nil || k.media.map(ids.contains) ?? false } } }
        let moved = players(old) != players(p)
        for o in old.comps {
            guard let c = p.comp(o.id), moved || c.rate != o.rate || c.markers != o.markers && c.clips != o.clips, !isGiven(o, old) else { continue }
            follow(songs, from: (o, old), to: c, &p)
        }
        guard moved || p.comps.map(\.markers) != old.comps.map(\.markers) || p.comps.map(\.rate) != old.comps.map(\.rate) else { return }
        // Clips that were just nested had the beats that are over them now. What somebody changes about the beats in there stays that way.
        handDown(to: Set(p.comps.filter { c in
            guard let was = old.comp(c.id) else { return frames(c).isEmpty }
            return !playsSong(c, p) && (was.rate != c.rate || frames(was) == frames(c)) && frames(was) == Set(over(was, in: old).keys)
        }.map(\.id)), in: &p)
    }

    private static func hasBeats(_ m: MediaItem) -> Bool { !(m.beats ?? []).isEmpty }

    /// What a song has of the beats in a composition.
    private struct Part {
        let song: MediaItem
        /// Its beats, and after them what was tapped while it played.
        var times: [Double]
        /// Where they were heard, with the marks that are there.
        var spots: [(place: Place, mark: Marker?)]
        var share: Double { spots.isEmpty ? 0 : Double(spots.reduce(0) { $0 + ($1.mark == nil ? 0 : 1) }) / Double(spots.count) }
    }

    private static func follow(_ songs: [MediaItem], from old: (c: Comp, p: Project), to c: Comp, _ p: inout Project) {
        /// One beat after the other, with the clip it is in.
        func each(_ list: [(clip: Clip, beats: Times)]) -> [(place: Place, t: Double)] {
            list.flatMap { k, beats in
                var turns: [Int: Int] = [:]
                return beats.map { b in turns[b.n, default: 0] += 1; return (Place(clip: k.id, beat: b.n, turn: turns[b.n] ?? 0), b.t) }
            }
        }
        let beats = old.c.markers.filter { $0.kind == .beat }, at = Dictionary(beats.map { (old.c.rate.nearestFrame($0.t), $0) }, uniquingKeysWith: { a, _ in a })
        // Where several songs play at once, a mark is of the one that has most of its beats marked. A few beats of any song lie on marks by chance.
        var parts = songs.map { s in
            var a = Part(song: s, times: s.beats ?? [], spots: each(heard(s.beats ?? [], of: s.id, in: old.c, old.p)).map { ($0.place, at[old.c.rate.nearestFrame($0.t)]) })
            if a.share < 0.2 { for i in a.spots.indices { a.spots[i].mark = nil } }
            return (part: a, order: (a.share, a.song.isMusic ? 1 : 0, a.song.duration))
        }.sorted { $0.order > $1.order }.map(\.part)
        var free = Set(beats.map(\.id)), list = c.markers
        for i in parts.indices {
            for j in parts[i].spots.indices { if let m = parts[i].spots[j].mark, !free.contains(m.id) { parts[i].spots[j].mark = nil } }
            free.subtract(parts[i].spots.compactMap(\.mark?.id))
        }
        // The others were tapped: they go along with the music that plays there.
        for m in beats where free.contains(m.id) {
            for i in parts.indices {
                guard let s = moment(of: parts[i].song.id, at: m.t, in: old.c, old.p) else { continue }
                parts[i].spots.append((Place(clip: s.clip, beat: parts[i].times.count, turn: 1), m))
                parts[i].times.append(s.t)
                break
            }
        }
        for a in parts where !a.times.isEmpty {
            let now = heard(a.times, of: a.song.id, in: c, p), own = a.song.beats?.count ?? 0, bars = Set(a.song.bars ?? []), before = a.spots.filter { $0.place.beat < own }, known = Set(before.map(\.place.beat))
            let marks = Dictionary(a.spots.compactMap { s in s.mark.map { (s.place, $0) } }, uniquingKeysWith: { a, _ in a }), off = Set(a.spots.filter { $0.mark == nil }.map(\.place))
            let like = Dictionary(a.spots.compactMap { s in s.mark.map { (s.place.beat, $0) } }, uniquingKeysWith: { a, _ in a })
            // (What was tapped where the song doesn't play any more stays where it is.)
            let there = Set(now.flatMap(\.beats).map(\.n)), mine = Set(marks.filter { $0.key.beat < own || there.contains($0.key.beat) }.values.map(\.id))
            list.removeAll { mine.contains($0.id) }
            /// Whether beats that weren't heard before are marked there: as most of the others are, and those of a song that just came where no other is.
            func isOpen(_ k: Clip) -> Bool {
                before.isEmpty ? a.song.isMusic && !list.contains { $0.kind == .beat && k.contains($0.t) } : before.filter { $0.mark != nil }.count * 2 >= before.count
            }
            /// (One mark can stand for two beats on the same frame.)
            func beginsBar(_ b: Int) -> Bool { b < own && a.song.bars != nil ? bars.contains(a.times[b]) : like[b]?.bar ?? false }
            let open = Set(now.map(\.clip).filter(isOpen).map(\.id)), all = each(now).filter { !off.contains($0.place) }
            var taken = Set(list.filter { $0.kind == .beat }.map { c.rate.nearestFrame($0.t) }), used: Set<ID> = []
            for (place, t) in all.filter({ beginsBar($0.place.beat) }) + all.filter({ !beginsBar($0.place.beat) }) {
                let b = place.beat, f = c.rate.nearestFrame(t), whole = c.rate.time(ofFrame: f)
                guard like[b] != nil || !known.contains(b) && open.contains(place.clip), taken.insert(f).inserted else { continue }
                let was = marks[place].flatMap { used.insert($0.id).inserted ? $0 : nil }
                var m = was ?? like[b] ?? Marker(id: "", t: 0, kind: .beat)
                if was == nil { m.id = "" }
                m.bar = beginsBar(b) ? true : nil
                // (What was tapped stays exact between two frames: it would drift while a speed is changed step by step.)
                m.t = b < own || abs(t - whole) < 1e-6 ? whole : t
                list.append(m)
            }
        }
        // (All at once: there can be thousands of them, at every step of a drag.)
        let new = list.indices.filter { list[$0].id.isEmpty }
        for (i, id) in zip(new, p.newIDs("b", new.count)) { list[i].id = id }
        if Set(list) != Set(c.markers) { p.edit(c.id) { $0.markers = list.sorted { $0.t < $1.t } } }
    }

    /// The beats that go along when clips are moved.
    public static func beats(with ids: Set<ID>, comp: ID, in p: Project) -> Set<ID> {
        var q = p
        q.edit(comp) { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i].start += 1e5 } }
        beatsFollow(from: p, to: &q)
        return Set(q.comp(comp)?.markers.filter { $0.kind == .beat && $0.t >= 1e5 }.map(\.id) ?? [])
    }

    // MARK: Nested compositions

    /// Nested compositions that no song with beats plays in have those over them: to cut to, and for what pulses with them.
    private static func handDown(to ids: Set<ID>, in p: inout Project) {
        // (What one gets can go on to another one in it.)
        for _ in 0..<12 {
            var done = true
            for inner in p.comps where ids.contains(inner.id) {
                let was = inner.markers.filter { $0.kind == .beat }
                let there = over(inner, in: p).sorted { $0.key < $1.key }, ids = was.map(\.id) + p.newIDs("b", max(0, there.count - was.count))
                let now = zip(ids, there).map { id, b in
                    Marker(id: id, t: inner.rate.time(ofFrame: b.key), name: b.value.name, kind: .beat, color: b.value.color, bar: b.value.bar)
                }
                guard now != was else { continue }
                p.edit(inner.id) { $0.markers = ($0.markers.filter { $0.kind != .beat } + now).sorted { $0.t < $1.t } }
                done = false
            }
            if done { break }
        }
    }

    private static func playsSong(_ c: Comp, _ p: Project) -> Bool { p.media.contains { hasBeats($0) && !heard([], of: $0.id, in: c, p).isEmpty } }

    private static func frames(_ c: Comp) -> Set<Int> { Set(c.markers.filter { $0.kind == .beat }.map { c.rate.nearestFrame($0.t) }) }

    /// The beats over a nested composition, by its own frames. Where two clips show the same part of it, those over the first.
    private static func over(_ inner: Comp, in p: Project) -> [Int: Marker] {
        var out: [Int: Marker] = [:], shown: [Range<Double>] = []
        for c in p.comps {
            for k in c.clips.filter({ $0.comp == inner.id }).sorted(by: { $0.start < $1.start }) {
                for m in c.markers where m.kind == .beat && k.contains(m.t) {
                    let t = k.sourceTime(at: m.t - k.start), f = inner.rate.nearestFrame(t)
                    if !shown.contains(where: { $0.contains(t) }) { out[f] = out[f] ?? m }
                }
                let a = k.sourceTime(at: 0), b = k.sourceTime(at: k.duration)
                shown.append(min(a, b)..<max(a, b))
            }
        }
        return out
    }

    /// Whether its beats are the ones over it.
    private static func isGiven(_ c: Comp, _ p: Project) -> Bool { let own = frames(c); return !own.isEmpty && !playsSong(c, p) && own == Set(over(c, in: p).keys) }
}
