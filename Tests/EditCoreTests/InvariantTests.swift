@testable import EditCore
import Foundation
import Testing

/// What has to be true of every project, whatever was done to it.
enum Invariants {
    /// - rounded: the frame rate was changed. Then a clip can show its last picture for a frame more: at high speed half a frame is much of a source.
    static func faults(_ p: Project, rounded: Bool = false) -> [String] {
        var out: [String] = []
        func need(_ ok: Bool, _ s: @autoclosure () -> String) { if !ok { out.append(s()) } }
        func unique(_ a: [ID], _ s: String) { need(Set(a).count == a.count, "\(s) ids are there twice: \(Dictionary(grouping: a) { $0 }.filter { $1.count > 1 }.keys.sorted())") }
        let all = p.comps.flatMap(\.clips)
        unique(p.media.map(\.id), "media")
        unique(p.comps.map(\.id), "composition")
        unique(all.map(\.id) + all.flatMap { $0.effects.map(\.id) + $0.masks.map(\.id) } + p.comps.flatMap { $0.markers.map(\.id) }, "clip, effect, mask or marker")
        for c in p.comps {
            let e = 1e-6
            func whole(_ t: Double) -> Bool { abs(t - c.snapToFrame(t)) < e }
            for l in Set(c.clips.map(\.lane)).sorted() {
                let row = Timeline.lane(l, of: c)
                for (a, b) in zip(row, row.dropFirst()) { need(a.end <= b.start + e, "\(a.id) \(a.start)–\(a.end) and \(b.id) \(b.start)–\(b.end) lie over each other on lane \(l)") }
                guard l == 0, c.magnetic else { continue }
                need((row.first?.start ?? 0) == 0, "the main lane starts at \(row.first?.start ?? 0)")
                for (a, b) in zip(row, row.dropFirst()) { need(abs(b.start - a.end) < e, "a gap between \(a.id) and \(b.id)") }
            }
            for k in c.clips {
                need(k.start >= 0 && k.duration > c.frame - e, "\(k.id) starts at \(k.start) and is \(k.duration) long")
                need(whole(k.start) && whole(k.duration), "\(k.id) is between frames: \(k.start / c.frame), \(k.duration / c.frame) long")
                let first = c.rate.nearestFrame(k.start), last = c.rate.nearestFrame(k.end) - 1, on = [first - 1, first, last, last + 1].map { k.contains(c.rate.time(ofFrame: $0)) }
                need(on == [false, true, true, false], "\(k.id) shows in the wrong frames")
                need(k.sourceIn >= 0, "\(k.id) starts before its source")
                if k.props["timeRemap"]?.keys.isEmpty ?? true, let n = Timeline.sourceLength(k, in: p) {
                    // Every picture it shows is one the source has. (After another frame rate, up to one of the longest frames beyond.)
                    for t in [0, k.duration - c.frame] { let s = k.pictureTime(at: t, frame: c.frame); need(s > -e && s < n + (rounded ? 0.042 * k.speed : 0), "\(k.id) shows \(s) of \(n) s") }
                }
                need(k.media == nil || p.item(k.media) != nil, "the media of \(k.id) is gone")
                need(k.parent == nil || (k.parent != k.id && c.clip(k.parent) != nil), "the parent of \(k.id) is gone")
                need(k.matte == nil || (k.matte?.clip != k.id && c.clip(k.matte?.clip) != nil), "the matte of \(k.id) is gone")
                for (what, next) in [("follows", { $0.parent }), ("shows through", { $0.matte?.clip })] as [(String, (Clip) -> ID?)] where next(k) != nil {
                    var x = c.clip(next(k)), seen: Set<ID> = []
                    while let y = x, y.id != k.id, seen.insert(y.id).inserted { x = c.clip(next(y)) }
                    need(x?.id != k.id, "\(k.id) \(what) itself in the end")
                }
                for x in k.effects { need(x.mask == nil || k.masks.contains { $0.id == x.mask }, "the mask of \(x.id) on \(k.id) is gone") }
                if let i = k.comp { need(p.comp(i) != nil, "\(k.id) plays a composition that is gone"); need(i != c.id && !p.comp(i, contains: c.id), "\(k.id) plays the composition it is in") }
            }
            // Transitions are where the clips they mix meet, and neither longer than those nor outside of them.
            let runs = Timeline.transitions(c)
            for w in runs {
                guard let a = c.clip(w.from) ?? c.clip(w.to), let b = c.clip(w.to) ?? c.clip(w.from) else { out.append("the transition of \(w.owner) mixes nothing"); continue }
                need(a.id == b.id || a.lane == b.lane && abs(a.end - b.start) < e, "the transition of \(w.owner) isn't at a cut")
                need(w.start >= a.start - e && w.end <= b.end + e && w.end - w.start <= min(a.duration, b.duration) + e, "the transition of \(w.owner) runs from \(w.start) to \(w.end)")
            }
            need(Set(runs.map { [$0.from ?? "", $0.to ?? ""] }).count == runs.count, "a cut has two transitions")
        }
        return out
    }

    /// Pairs of linked clips that play the same moment of the same source at the same time, like a picture and its sound. (Of a sound that
    /// goes on over a cut only one of the two pictures can keep it, so it is in no pair.)
    static func pairs(_ c: Comp) -> [(ID, ID)] {
        Dictionary(grouping: c.clips.filter { $0.link != nil }) { $0.link ?? "" }.values.flatMap { g in
            g.compactMap { a -> (ID, ID)? in
                let with = g.filter { $0.id != a.id && $0.start < a.end - 1e-6 && $0.end > a.start + 1e-6 }
                guard with.count == 1, a.id < with[0].id, a.kind.hasSourceTime, with[0].kind.hasSourceTime, case let b = with[0],
                      g.filter({ $0.id != b.id && $0.start < b.end - 1e-6 && $0.end > b.start + 1e-6 }).count == 1 else { return nil }
                guard a.props["timeRemap"] == nil, b.props["timeRemap"] == nil else { return nil }
                return a.media == b.media && a.speed == b.speed && a.reversed == b.reversed && step(a, b) < 1e-3 ? (a.id, b.id) : nil
            }
        }
    }
    /// How far two clips are apart in their source.
    static func step(_ a: Clip, _ b: Clip) -> Double { abs(a.sourceTime(at: -a.start) - b.sourceTime(at: -b.start)) }
}

/// Numbers that are the same in every run.
struct Dice {
    private var s: UInt64
    init(_ seed: Int) { s = UInt64(seed) &* 0x9E3779B97F4A7C15 &+ 0x1234567 }
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func int(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(next() % UInt64(r.count)) }
    mutating func number(_ r: ClosedRange<Double>) -> Double { r.lowerBound + Double(next() >> 11) / Double(1 << 53) * (r.upperBound - r.lowerBound) }
    mutating func chance(_ p: Double) -> Bool { number(0...1) < p }
    mutating func pick<T>(_ a: [T]) -> T { a[int(0...a.count - 1)] }
}

@Suite struct InvariantTests {
    static let rates = [23.976, 24, 25, 29.97, 30, 50, 59.94, 60]

    /// A film with pictures of several takes, sound that was detached, titles, music, a matte, a parent, and a composition that plays in it.
    static func film(_ d: inout Dice) -> Project {
        let fps = d.pick(rates)
        var p = Project(id: "p", name: "Film", fps: fps)
        p.media = [MediaItem(id: "m1", name: "Take", kind: .video, path: "/a.mov", duration: 20.02, width: 1920, height: 1080, fps: 29.97, hasAudio: true),
                   MediaItem(id: "m2", name: "Other", kind: .video, path: "/b.mov", duration: 7.31, width: 1280, height: 720, fps: 25, hasAudio: true),
                   MediaItem(id: "m3", name: "Song", kind: .audio, path: "/c.wav", duration: 63.7, hasAudio: true),
                   MediaItem(id: "m4", name: "Photo", kind: .image, path: "/d.png", width: 800, height: 600)]
        p.counter = 100
        var inner = Comp(id: "inner", name: "Inner", fps: d.pick(rates))
        inner.magnetic = false
        inner.clips = [Clip(id: "i1", kind: .solid, start: 0, duration: inner.snapToFrame(6)), Clip(id: "i2", kind: .text, lane: 1, start: inner.snapToFrame(1), duration: inner.snapToFrame(2))]
        p.comps.append(inner)
        p.comps[0].magnetic = d.chance(0.75)
        for n in 0..<d.int(3...6) {
            let id = "c\(n + 1)", kind = d.pick([ClipKind.video, .video, .video, .image, .comp, .solid])
            var k = Clip(id: id, kind: kind, name: id, lane: 0, start: 1000, duration: d.number(0.2...5))
            if kind == .image { k.media = "m4" }
            if kind == .comp { k.comp = "inner"; k.duration = d.number(0.5...3); k.sourceIn = d.number(0...2) }
            if kind == .video {
                k.media = d.pick(["m1", "m1", "m2"])
                k.speed = d.pick([1, 1, 1, 2, 0.5, 1.37])
                k.reversed = d.chance(0.2)
                k.sourceIn = d.number(0...(p.item(k.media)?.duration ?? 0) * 0.4)
                k.duration = min(k.duration, ((p.item(k.media)?.duration ?? 0) - k.sourceIn) / k.speed - p.comps[0].frame)
            }
            if d.chance(0.3) { k.transitionIn = Transition(type: "dissolve", duration: 0.5) }
            if d.chance(0.3) { k.effects = [Effect(id: "e\(id)", type: "blur", params: ["radius": Prop(0, keys: [Keyframe(0.2, 0), Keyframe(1, 20)])], mask: "k\(id)")]; k.masks = [Mask(id: "k\(id)", name: "M", shape: .ellipse)] }
            k = p.edit("main") { Timeline.place(k, .append, in: &$0) } ?? k
            guard kind == .video, d.chance(0.7) else { continue }
            // Its sound on a lane of its own, sometimes a little longer or shorter at the ends.
            var a = Clip(id: "a\(n + 1)", kind: .audio, name: id, start: k.start, duration: k.duration)
            a.media = k.media; a.sourceIn = k.sourceIn; a.speed = k.speed; a.reversed = k.reversed; a.link = "l\(n + 1)"
            p.edit("main") { c in
                a.lane = Timeline.freeLane(from: -1, a.start, a.end, in: c, down: true)
                c.clips.append(a)
                if let i = c.index(k.id) { c.clips[i].link = a.link }
            }
            if d.chance(0.5) { Timeline.trim(a.id, atStart: d.chance(0.5), to: d.number(a.start - 1...a.end + 1), comp: "main", in: &p) }
        }
        let end = p.comps[0].duration
        for n in 0..<d.int(2...5) {
            var k = Clip(id: "t\(n + 1)", kind: d.pick([.text, .shape]), name: "t\(n + 1)", lane: 1, start: d.number(0...end + 1), duration: d.number(0.1...3))
            k.props["opacity"] = Prop(100, keys: [Keyframe(0, 0), Keyframe(0.5, 100)])
            p.edit("main") { _ = Timeline.place(k, .free, in: &$0) }
        }
        var song = Clip(id: "s1", kind: .audio, name: "Song", lane: -1, start: d.chance(0.5) ? 0 : d.number(0...3), duration: d.number(3...30))
        song.media = "m3"
        p.edit("main") { _ = Timeline.place(song, .free, in: &$0) }
        if d.chance(0.5) { p.edit("main") { c in if let i = c.index("t1") { c.clips[i].parent = "t2" } } }
        if d.chance(0.3) { p.comps[0].lanes[d.pick([2, -2])] = d.pick([Lane(muted: true), Lane(hidden: true), Lane(locked: true)]) }
        if d.chance(0.5) {
            // A text that is filled with a picture: with one of its own, or a clip of the main lane. They don't always have the same ends.
            var v = Clip(id: "v1", kind: .solid, name: "Fill", lane: 3, start: 1, duration: 3), t = Clip(id: "v2", kind: .text, name: "Holes", lane: 4, start: 1, duration: 3)
            if d.chance(0.5), let k = p.comps[0].clips.first(where: { $0.kind == .video && $0.lane == 0 }) { v = k }
            t.start = max(0, v.start + d.pick([0, 0, -0.4, 0.3])); t.duration = v.duration + d.pick([0, 0, 0.7])
            p.edit("main") { c in
                _ = Timeline.place(t, .free, in: &c)
                if c.clip(v.id) == nil { _ = Timeline.place(v, .free, in: &c) }
                if let i = c.index(v.id) { c.clips[i].matte = Matte(clip: "v2") }
            }
        }
        return p
    }

    struct Edit {
        var what: String
        /// The clips it was about.
        var ids: Set<ID> = []
        /// It may take linked clips apart (only one of them was asked for), change what plays under a title, move clips of other lanes on purpose, or take clips away.
        var parts = false, changes = false, pushes = false, takes = false
        /// They play the other way round, or everything is on other frames.
        var turns = false, rates = false
    }

    /// One edit, at random.
    ///   - more: also what is done with files and their sound, sliding, gaps and ranges.
    static func edit(_ p: inout Project, _ d: inout Dice, more: Bool = false) -> Edit {
        let c = p.comps[0], k = d.pick(c.clips), end = c.duration
        var ids: Set<ID> = [k.id]
        while d.chance(0.4) { ids.insert(d.pick(c.clips).id) }
        let family = Timeline.linked(ids, in: c), mine = Timeline.linked([k.id], in: c), t = d.number(-1...end + 2)
        switch d.int(0...(more ? 43 : 22)) {
        case 23, 24, 25:
            // Another file in a clip, and in the sound that was taken off it, as the app does it.
            guard [.video, .image, .audio].contains(k.kind) else { return Edit(what: "nothing") }
            let m = d.pick(p.media.filter { ($0.kind == .audio) == (k.kind == .audio) }), from = d.chance(0.3) ? 0 : d.number(0...max(0.1, m.duration))
            let all = [k] + (m.hasAudio ? c.clips.filter { $0.id != k.id && $0.kind == .audio && $0.media == k.media && mine.contains($0.id) } : [])
            for x in all { Timeline.swap(x.id, to: m, from: from + (x.start - k.start) * k.speed, comp: c.id, in: &p) }
            return Edit(what: "show \(m.id) from \(from) in \(all.map(\.id))", ids: Set(all.map(\.id)), parts: true, changes: true)
        case 26, 27:
            let new = Timeline.detachAudio(c.clips.filter { ids.contains($0.id) }, comp: c.id, in: &p)
            return Edit(what: "take the sound off \(ids.sorted()): \(new)")
        case 28:
            let late = Timeline.endWithPicture(comp: c.id, in: &p)
            return Edit(what: "end \(late) with the picture", ids: Timeline.linked(Set(late), in: c))
        case 29, 30:
            let n = Timeline.markBeats((0..<8).map { Double($0) * 0.73 }, of: d.pick(p.media).id, in: &p)
            return Edit(what: "mark \(n) beats")
        case 31, 32, 33:
            let row = Timeline.lane(k.lane, of: c), i = row.firstIndex { $0.id == k.id } ?? 0, by = d.number(-3...3)
            let some = Set(row[i...min(row.count - 1, i + d.int(0...1))].map(\.id)), went = Timeline.slide(some, by: by, comp: c.id, in: &p)
            // (The two beside them get other lengths.)
            let all = Timeline.linked(some, in: c), beside = c.clips.filter { all.contains($0.id) }.flatMap { [Timeline.neighbor($0, after: false, in: c)?.id, Timeline.neighbor($0, after: true, in: c)?.id].compactMap { $0 } }
            return Edit(what: "slide \(some.sorted()) by \(by): \(went)", ids: Timeline.linked(all.union(beside), in: c))
        case 34:
            guard c.clips.count > 8 else { return Edit(what: "nothing") }
            Timeline.lift(family, comp: c.id, in: &p)
            return Edit(what: "lift \(family.sorted())", ids: family, takes: true)
        case 35:
            let a = max(0, c.snapToFrame(t)), b = c.snapToFrame(a + d.number(0.1...2)), l = d.pick(Array(Set(c.clips.map(\.lane))).sorted().filter { !(c.magnetic && $0 == 0) } + [5])
            Timeline.clear(l, a, b, keep: [], comp: c.id, in: &p)
            return Edit(what: "clear \(a)–\(b) on lane \(l)", takes: true)
        case 36, 37:
            let a = t, b = a + d.number(0.1...2), keep: Set<ID> = d.chance(0.5) ? ["s1"] : []
            // (Pictures that were put over somebody who talks stay in one piece, with their sound.)
            var whole: Set<ID> = d.chance(0.4) ? Timeline.linked(Set(c.clips.filter { $0.lane > 0 && !$0.locked }.map(\.id)), in: c) : []
            whole = whole.filter { !keep.contains($0) && c.clip($0)?.lane != 0 }
            guard end > 6 else { return Edit(what: "nothing") }
            Timeline.cutOut(a, b, keep: keep, whole: whole, comp: c.id, in: &p)
            return Edit(what: "cut \(a)–\(b) out of all\(keep.isEmpty ? "" : " but \(keep)")\(whole.isEmpty ? "" : ", \(whole.sorted()) in one piece")", ids: keep, parts: !keep.isEmpty, changes: true, pushes: true, takes: true)
        case 38:
            Timeline.part(k.lane, at: c.snapToFrame(t), comp: c.id, in: &p)
            return Edit(what: "part lane \(k.lane) at \(t)")
        case 39, 40:
            let by = d.chance(0.5) ? 0 : d.number(-4...4), dl = d.pick([1, -1, 2, -2])
            Timeline.move(family, by: by, lanes: dl, trading: true, comp: c.id, in: &p)
            return Edit(what: "move \(family.sorted()) by \(by), \(dl) lanes, trading", ids: family)
        case 41:
            // (With beats all over the film.)
            let every = d.number(0.2...0.9)
            for i in 0..<min(60, Int(end / every)) { let id = p.newID("b"); p.edit(c.id) { $0.markers.append(Marker(id: id, t: $0.snapToFrame(Double(i) * every), kind: .beat)) } }
            let n = Timeline.fitCuts(d.chance(0.5) ? family : [], comp: c.id, in: &p)
            return Edit(what: "\(n.moved) cuts to beats \(every) apart", ids: Set(c.clips.filter { $0.lane == 0 }.map(\.id)), pushes: true)
        case 42, 43:
            guard let k = c.clips.filter({ $0.kind == .comp }).randomElement(using: &d) else { return Edit(what: "nothing") }
            let a = Timeline.unnest(k.id, in: c.id, &p)
            return Edit(what: "unnest \(k.id): \(a?.clips ?? [])", ids: [k.id], takes: a != nil)
        case 0, 1, 2, 3:
            let s = d.chance(0.5), at = d.number((s ? k.start : k.end) - 2...(s ? k.start : k.end) + 2), r = d.chance(0.25), alone = d.chance(0.5)
            // Linked clips that have the same edge go with it, and those that also lie at that time.
            let list = Set(c.clips.filter { x in mine.contains(x.id) && (x.id == k.id || abs(s ? x.start - k.start : x.end - k.end) < 0.01 || k.contains(at) && x.contains(at)) }.map(\.id))
            if alone { Timeline.trim(k.id, atStart: s, to: at, ripple: r, comp: c.id, in: &p) } else { Timeline.trim(list, atStart: s, to: at, ripple: r, comp: c.id, in: &p) }
            return Edit(what: "trim \(alone ? k.id : "\(list.sorted())") \(s ? "start" : "end") to \(at)\(r ? ", ripple" : "")", ids: alone ? [k.id] : list, pushes: r)
        case 4:
            guard let n = Timeline.neighbor(k, after: true, in: c) else { return Edit(what: "nothing") }
            Timeline.roll(k.id, n.id, to: k.end + d.number(-2...2), comp: c.id, in: &p)
            return Edit(what: "roll \(k.id) \(n.id)", ids: [k.id, n.id])
        case 5:
            // (Half the time with what is linked to it. No throw for that: the sequences in `known` would become others.)
            let by = d.number(-3...3), all = Int(abs(by) * 1000) % 2 == 0 ? family : [k.id]
            Timeline.slip(all, by: by, comp: c.id, in: &p)
            return Edit(what: "slip \(all.sorted()) by \(by)", ids: all, parts: true, changes: true)
        case 6, 7, 8:
            let by = d.number(-6...6), dl = d.chance(0.6) ? 0 : d.int(-3...3)
            Timeline.move(family, by: by, lanes: dl, comp: c.id, in: &p)
            return Edit(what: "move \(family.sorted()) by \(by), \(dl) lanes", ids: family)
        case 9:
            guard c.magnetic, let n = Timeline.lane(0, of: c).filter({ !family.contains($0.id) }).randomElement(using: &d) else { return Edit(what: "nothing") }
            let after = d.chance(0.5)
            Timeline.move(family, nextTo: n.id, after: after, comp: c.id, in: &p)
            return Edit(what: "move \(family.sorted()) \(after ? "after" : "before") \(n.id)", ids: family)
        case 10:
            guard c.clips.count > 8 else { return Edit(what: "nothing") }
            let r = d.chance(0.5), list = d.chance(0.5) ? family : ids
            Timeline.remove(list, ripple: r, comp: c.id, in: &p)
            return Edit(what: "remove \(list.sorted())\(r ? ", ripple" : "")", ids: list, pushes: r, takes: true)
        case 11:
            let s = d.pick([0.25, 0.5, 1, 1.5, 2, 3.3, 16]), keep = d.chance(0.3), alone = d.chance(0.5)
            if alone { Timeline.setSpeed(k.id, s, keepLength: keep, comp: c.id, in: &p) } else { Timeline.setSpeed(mine, s, keepLength: keep, comp: c.id, in: &p) }
            return Edit(what: "speed \(alone ? k.id : "\(mine.sorted())") \(s)\(keep ? ", same length" : "")", ids: alone ? [k.id] : mine, parts: alone, changes: keep)
        case 12, 13:
            let at = d.number(k.start...k.end), f = d.chance(0.7) ? mine : [k.id]
            for x in f.sorted() { Timeline.blade(x, at: at, comp: c.id, in: &p) }
            return Edit(what: "blade \(f.sorted()) at \(at)")
        case 14, 15:
            let kind = d.pick([ClipKind.solid, .text, .audio, .image]), how = d.pick(Timeline.Placement.allCases)
            var n = Clip(id: p.newID("c"), kind: kind, name: "new", lane: kind == .audio ? d.int(-3 ... -1) : d.int(0...3), start: t, duration: d.number(0.1...3))
            if kind == .audio { n.media = "m3" }
            if kind == .image { n.media = "m4" }
            p.edit(c.id) { _ = Timeline.place(n, how, in: &$0) }
            return Edit(what: "place \(n.id) \(how) on \(n.lane) at \(t), \(n.duration) long", ids: [n.id], pushes: how == .insert && n.lane != 0, takes: how == .overwrite)
        case 16:
            // Copies, as pasting makes them.
            var names: [ID: ID] = [:]
            for i in family.sorted() { names[i] = p.newID("c") }
            let link = p.newID("l"), list = c.clips.filter { family.contains($0.id) }, from = list.map(\.start).min() ?? 0
            let new = list.map { k in
                var n = k
                n.id = names[k.id] ?? ""; n.start += max(0, t) - from; n.parent = nil; n.matte = nil
                n.link = k.link.map { link + $0 }
                for i in n.effects.indices { n.effects[i].id = p.newID("e"); n.effects[i].mask = nil }
                for i in n.masks.indices { n.masks[i].id = p.newID("k") }
                return n
            }
            p.edit(c.id) { _ = Timeline.place(new, in: &$0) }
            return Edit(what: "copy \(family.sorted()) to \(t)", ids: Set(names.values))
        case 17:
            if !k.kind.hasSourceTime {
                let long = 0.05 + abs(t) / 5
                Timeline.setLength(k.id, long, comp: c.id, in: &p)
                return Edit(what: "make \(k.id) \(long) long", ids: [k.id], changes: true)
            }
            // A time curve: twice as fast at first, then slower.
            guard k.kind == .video, k.props["timeRemap"] == nil, !k.reversed else { return Edit(what: "nothing") }
            let a = k.sourceIn, b = k.sourceIn + k.sourceDuration
            p.edit(c.id) { c in if let i = c.index(k.id) { c.clips[i].props["timeRemap"] = Prop(.number(a), keys: [Keyframe(0, .number(a)), Keyframe(k.duration * 0.3, .number(a + (b - a) * 0.6)), Keyframe(k.duration, .number(b))]) } }
            return Edit(what: "remap \(k.id)", ids: [k.id], parts: true, changes: true)
        case 18:
            guard k.kind == .video else { return Edit(what: "nothing") }
            let at = d.number(k.start...k.end), long = d.number(0.1...3)
            let still = Timeline.freeze(k.id, at: at, for: long, comp: c.id, in: &p)
            return Edit(what: "freeze \(k.id) at \(at) for \(long): \(still?.still ?? "nothing")", pushes: k.lane != 0)
        case 19:
            // Turned round with all that is linked to it, a pair stays one when both have the same edges.
            guard k.kind.hasSourceTime else { return Edit(what: "nothing") }
            p.edit(c.id) { c in for i in c.clips.indices where mine.contains(c.clips[i].id) { c.clips[i].reverse() } }
            return Edit(what: "turn round \(mine.sorted())", ids: mine, turns: true)
        case 20:
            guard !(k.lane == 0 && c.magnetic), let to = Timeline.lane(k.lane, of: c).first(where: { $0.start > k.end + c.frame / 2 })?.start, Timeline.isFree(k.lane, k.end, to, in: c) else { return Edit(what: "nothing") }
            p.edit(c.id) { Timeline.close(k.end...to, lane: k.lane, in: &$0) }
            return Edit(what: "close the gap after \(k.id)", pushes: true)
        case 21:
            let fps = d.pick(rates)
            p.edit(c.id) { $0.setRate(fps) }
            return Edit(what: "\(fps) fps", rates: true)
        default:
            p.edit(c.id) { $0.magnetic.toggle(); Timeline.pack(&$0) }
            return Edit(what: "magnet \(c.magnetic ? "off" : "on")")
        }
    }

    /// For how many frames clips show through their mattes, or those that have one for themselves. (The parts of one that was cut have its name.)
    static func through(_ c: Comp, own: Bool = false) -> [String: Int] {
        Dictionary(c.clips.compactMap { k in (own ? Timeline.ownMatte(k, in: c.clips) : c.clip(k.matte?.clip)).map { m in (k.name, c.rate.nearestFrame(max(0, min(k.end, m.end) - max(k.start, m.start)))) } }, uniquingKeysWith: +)
    }

    /// What went wrong between two states of a composition.
    static func losses(_ a: Comp, _ b: Comp, _ e: Edit) -> [String] {
        var out: [String] = []
        if !e.takes { let gone = Set(a.clips.map(\.id)).subtracting(b.clips.map(\.id)); if !gone.isEmpty { out.append("\(gone.sorted()) disappeared") } }
        for k in a.clips { if let n = b.clip(k.id), (n.kind == .audio) != (k.kind == .audio) { out.append("\(k.id) was \(k.kind) and is \(n.kind) now") } }
        // What only gives others their shape doesn't show by itself all at once, unless they are gone.
        func mattes(_ c: Comp) -> Set<ID> { Set(c.clips.compactMap { $0.matte?.clip }) }
        let shaping = mattes(a), now = mattes(b)
        for n in b.clips where n.enabled && !now.contains(n.id) && n.prop("opacity").value.number > 0 && !e.what.hasPrefix("copy") {
            // (Of a new clip: the one it was cut from.)
            let from = a.clips.filter { $0.name == n.name && $0.kind == n.kind && $0.media == n.media && $0.lane == n.lane }
            guard let m = a.clip(n.id) ?? (from.allSatisfy { shaping.contains($0.id) } ? from.first : nil), shaping.contains(m.id), m.enabled else { continue }
            if a.clips.contains(where: { $0.matte?.clip == m.id && b.clip($0.id) != nil }) { out.append("\(n.id) shows by itself, but \(m.id) was only a matte") }
        }
        if e.turns { return out }
        // What shows through another clip still does, unless one of the two was meant.
        let shown = through(b)
        let meant = e.ids.union(a.clips.filter { k in k.link != nil && a.clips.contains { $0.link == k.link && e.ids.contains($0.id) } && e.what.hasPrefix("trim") }.map(\.id))
        // (Or lost what would have come to lie before the start of the timeline. And what gives its shape to one clip and shows through another
        // one can't stay with both when the main lane moves them apart.)
        let shapes = Timeline.Groups(a.clips).pictures
        func isCut(_ k: Clip) -> Bool { b.clip(k.id).map { $0.start == 0 && $0.duration < k.duration - 1e-6 } ?? false || (b.magnetic && shapes[k.id] != nil && a.clip(k.matte?.clip)?.lane == 0) }
        for (name, n) in through(a, own: true) where !e.takes && !e.rates && shown[name] ?? 0 < n && !a.clips.contains(where: { $0.matte != nil && $0.name == name && (meant.contains($0.id) || meant.contains($0.matte?.clip ?? "") || isCut($0)) }) {
            out.append("\(name) shows through its matte for \(shown[name] ?? 0) frames instead of \(n)")
        }
        func fast(_ k: Clip) -> Double { k.props["timeRemap"] == nil ? k.speed : k.speed * 4 }
        // What is linked stays in step.
        for (i, j) in Invariants.pairs(a) where !(e.parts && e.ids.contains(i) != e.ids.contains(j)) {
            guard let v = a.clip(i), let w = a.clip(j), let x = b.clip(i), let y = b.clip(j), x.speed == y.speed else { continue }
            // (Where a still went in, they may play together in the parts after it.)
            func parts(_ k: Clip) -> [Clip] { [k] + b.clips.filter { e.what.hasPrefix("freeze") && a.clip($0.id) == nil && $0.kind == k.kind && $0.media == k.media && $0.props["timeRemap"] == nil } }
            let off = parts(x).flatMap { x in parts(y).map { Invariants.step(x, $0) } }.min() ?? 0
            // (Something from the very start of its source can't start earlier in it when it goes to a frame a little earlier. And of the last
            // bit of a source one frame stays.)
            let short = min(x.duration, y.duration) < 1.5 * b.frame
            if e.rates || short && e.what.hasPrefix("speed"), off <= b.frame * (short ? 1 : 0.5) * x.speed + 1e-6 { continue }
            // (All of it would lie before the start of the timeline: then it waits there.)
            if min(x.start, y.start) == 0, min(x.duration, y.duration) <= off / x.speed + 1e-6 { continue }
            if shapes[i] != nil || shapes[j] != nil, x.start == 0, y.start == 0, x.duration == v.duration, y.duration == w.duration { continue }
            // (Played faster for as long as before, a source ends sooner: there may be nothing left to play together with.)
            if e.changes, min(x.end, y.end) - max(x.start, y.start) < 1.5 * b.frame { continue }
            // (A source may end a hair before a whole frame.)
            if off > Invariants.step(v, w) + .sameTime * x.speed + 1e-6 { out.append("\(i) and \(j) are \(off) s apart") }
        }
        // What lay in front of something else still does, and what could be seen or heard still can. (Lanes that are locked or hidden keep
        // their clips.)
        let seen = a.clips.compactMap { k in b.clip(k.id).map { (k, $0) } }.filter { $0.0.kind != .audio && $0.0.lane >= 0 && $0.1.lane >= 0 && a.lane($0.0.lane) == Lane() }
        for (n, x) in seen.enumerated() {
            for y in seen.dropFirst(n + 1) where x.0.start < y.0.end - 1e-6 && x.0.end > y.0.start + 1e-6 && x.1.start < y.1.end - 1e-6 && x.1.end > y.1.start + 1e-6 && e.ids.contains(x.0.id) == e.ids.contains(y.0.id) {
                if (x.0.lane < y.0.lane) != (x.1.lane < y.1.lane) { out.append("\(x.0.id) and \(y.0.id) changed places: \(x.0.lane), \(y.0.lane) → \(x.1.lane), \(y.1.lane)") }
            }
        }
        func shows(_ k: Clip, _ c: Comp) -> Bool { k.kind == .audio ? k.enabled && !k.muted && !c.lane(k.lane).muted : k.enabled && !c.lane(k.lane).hidden }
        // (Where all of its matte is cut out, a clip was only seen in there: see `rangesComeOutWhole`.)
        for k in a.clips where !shaping.contains(k.id) && !(e.what.hasPrefix("cut ") && k.matte != nil) { if let n = b.clip(k.id), !e.ids.contains(k.id), shows(k, a) != shows(n, b) { out.append("\(k.id) went from lane \(k.lane) to \(n.lane) and \(shows(n, b) ? "shows" : "is gone")") } }
        guard a.magnetic, b.magnetic, !e.pushes, !e.rates else { return out }
        // What lies over a main clip stays with the picture it was put on. (Of linked ones the first; the others were looked at above.)
        let row = Timeline.Row(a.clips), after = Timeline.Groups(b.clips)
        for k in a.clips where k.lane != 0 && !e.ids.contains(k.id) && row.head(k).id == k.id {
            guard let m = row.owner(k), let n = b.clip(m.id), n.lane == 0, let x = b.clip(k.id), !(e.changes && e.ids.contains(m.id)) else { continue }
            // (What was between the two is gone.)
            if (row.groups.line(k) + row.groups.line(m)).contains(where: { b.clip($0.id) == nil }) { continue }
            if !row.hangs(k, on: m), row.head(k).start < a.frame / 2 || e.ids.contains(m.id) && e.what.hasPrefix("move") { if x.start != k.start, !(e.takes && x.duration < k.duration) { out.append("\(k.id) belongs to nothing but went from \(k.start) to \(x.start)") }; continue }
            // (Cut off: it waits at the start. Or something was laid over its own start.)
            if abs(x.start - n.start) < 1e-6 || x.start == 0 || e.takes && x.duration < k.duration { continue }
            let was = k.start - m.start, now = x.start - n.start
            // (Where a still went in, the picture may be in the part after it, or in another one of its group.)
            let parts = [n] + b.clips.filter { e.what.hasPrefix("freeze") && $0.lane == 0 && (a.clip($0.id) == nil && $0.contains(x.start) || after[$0] != nil && after[$0] == after[x]) }
            // (And of sound over several pictures each part keeps to one of them.)
            if e.what.hasPrefix("freeze"), k.link != nil, k.kind.hasSourceTime, m.kind.hasSourceTime {
                if k.speed != m.speed { continue }
                let mine = [x] + b.clips.filter { a.clip($0.id) == nil && $0.kind == k.kind && $0.media == k.media }
                if mine.contains(where: { x in parts.contains { abs(Invariants.step(x, $0) - Invariants.step(k, m)) < b.frame } }) { continue }
            }
            // (What begins before or after a clip keeps that distance. And a moment near its end is on its last frame.)
            if was < 0, !e.ids.contains(k.id), abs(was - now) < b.frame * 1.01 { continue }
            if was > m.duration - 1e-6, !e.ids.contains(k.id), abs(was - m.duration - now + n.duration) < b.frame * 1.01 { continue }
            if e.what.hasPrefix("speed"), was < m.duration, abs(now - n.duration + b.frame) < 1e-6 { continue }
            // (Between two of several new speeds it came to lie under what shows through it, and belongs to that since then.)
            if e.what.hasPrefix("speed"), after.pictures[k.id] != nil, row.groups.pictures[k.id] == nil { continue }
            let off = parts.map { n in (m.kind.hasSourceTime ? abs(m.sourceTime(at: was) - n.sourceTime(at: x.start - n.start)) : abs(was * m.speed - (x.start - n.start) * n.speed)) / max(fast(m), fast(n)) }.min() ?? 0
            // (The start of a linked clip goes to a frame, too. A clip without a source has no picture to tell its moments apart when its start moves.)
            if off > b.frame * (m.link != nil && e.what.hasPrefix("speed") ? 1.51 : 1.01) && !(!m.kind.hasSourceTime && (e.takes || ["trim", "roll", "slide"].contains { e.what.hasPrefix($0) })) { out.append("\(k.id) was over another moment of \(m.id): \(was) s in, now \(now)") }
        }
        return out
    }

    /// Edits in any order leave a project that holds together: see `Invariants` and `losses`.
    @Test func anythingGoes() throws {
        try search(80, known: [129, 467, 2695, 5944, 7043, 11775, 14807, 15428, 21867, 22486, 24661, 28262, 34955, 35848, 36638, 93317, 105306])
    }

    /// The same where titles show through the main clip under them.
    @Test func mattesOnTheMainLane() throws {
        try search(60, known: [4394, 5567, 6878, 8469, 12147, 14484, 15711, 17407, 33515, 53337, 102194, 103800]) { c in
            for i in c.clips.indices where c.clips[i].kind == .text && c.clips[i].matte == nil {
                let used = Set(c.clips.compactMap { $0.matte?.clip }), t = c.clips[i].start
                c.clips[i].matte = c.clips.first { $0.lane == 0 && $0.kind != .audio && $0.matte == nil && !used.contains($0.id) && $0.contains(t) }.map { Matte(clip: $0.id) }
            }
        }
    }

    /// The same with clips that get other files, sound that is taken off, sliding, gaps and ranges.
    @Test func filesGapsAndRanges() throws {
        try search(80, more: true)
    }

    /// (SEEDS=5000 looks further, FIRST=80 from there.)
    ///   - known: these found something once.
    private func search(_ count: Int, known: [Int] = [], more all: Bool = false, _ change: (inout Comp) -> Void = { _ in }) throws {
        let given = ProcessInfo.processInfo.environment, more = given["SEEDS"].flatMap(Int.init), first = given["FIRST"].flatMap(Int.init) ?? 1
        var wrong = 0
        search: for seed in Array(first..<first + (more ?? count)) + (more == nil ? known : []) {
            var d = Dice(seed), p = Self.film(&d), log = ["\(p.comps[0].fps) fps\(p.comps[0].magnetic ? ", magnetic" : "")"]
            p.edit("main") { change(&$0) }
            try #require(Invariants.faults(p) == [], "seed \(seed), at first")
            var rounded = false
            for _ in 0..<25 where !p.comps[0].clips.isEmpty {
                let before = p, e = Self.edit(&p, &d, more: all)
                log.append(e.what)
                rounded = rounded || e.rates
                let bad = Invariants.faults(p, rounded: rounded) + Self.losses(before.comps[0], p.comps[0], e)
                guard bad.isEmpty else {
                    Issue.record("seed \(seed): \(bad.prefix(4).joined(separator: "; "))\nafter \(log.joined(separator: "\n      "))\nbefore: \(Self.show(before.comps[0]))\nafter:  \(Self.show(p.comps[0]))")
                    wrong += 1
                    if more != nil, wrong < 10 { continue search } else { return }
                }
            }
        }
    }

    /// What is dragged goes to the nearest thing within reach, of two as near to the one that matters more, and never backwards while it is
    /// dragged on.
    @Test func snappingTakesTheNearest() {
        for seed in 1...60 {
            var d = Dice(seed), wrong: [String] = []
            let c = Self.film(&d).comps[0], k = d.pick(c.clips), all = Timeline.snapTargets(c, playhead: d.number(0...c.duration), moving: [k.id]), reach = d.pick([0.02, 0.1, 0.4])
            if all.contains(where: { $0.clip == k.id }) { wrong.append("it snaps to itself") }
            var before = -Double.infinity
            for n in 0..<300 {
                let x = k.start - 2 + Double(n) * 0.0137, edges = [x, x + k.duration], s = Timeline.snap(edges, to: all, tolerance: reach)
                func far(_ t: SnapTarget) -> Double { edges.map { abs(t.t - $0) }.min() ?? 0 }
                let near = all.map(far).min() ?? .infinity
                if (s != nil) != (near <= reach) { wrong.append("\(near) away: \(s != nil)") }
                if let s, abs(abs(s.shift) - near) > 2e-6 || !edges.contains(where: { abs($0 + s.shift - s.target.t) < 1e-9 }) || all.contains(where: { $0.kind < s.target.kind && far($0) < near + 1e-7 }) { wrong.append("at \(x) it goes to \(s.target.label) by \(s.shift), \(near) away") }
                let now = x + (s?.shift ?? 0)
                if now < before - 1e-9 { wrong.append("at \(x) it goes back from \(before) to \(now)") }
                before = now
            }
            #expect(wrong.isEmpty, "seed \(seed): \(wrong.prefix(3))")
        }
    }

    /// What a project that was edited a lot looks like in a file is read as the same again, with nothing to put right.
    @Test func editedProjectsComeBack() throws {
        for seed in 1...25 {
            var d = Dice(seed), p = Self.film(&d)
            for _ in 0..<12 where !p.comps[0].clips.isEmpty { _ = Self.edit(&p, &d) }
            let write = JSONEncoder(), read = JSONDecoder(), notes = ReadingNotes()
            write.outputFormatting = .sortedKeys
            read.userInfo[ReadingNotes.key] = notes
            let text = try write.encode(p), q = try read.decode(Project.self, from: text)
            #expect(notes.lines == [], "seed \(seed)")
            #expect(try write.encode(q) == text, "seed \(seed)")
            // Also every frame of every clip.
            for (a, b) in zip(p.comps[0].clips, q.comps[0].clips) {
                let c = p.comps[0], shown = { (k: Clip) in (0...c.rate.nearestFrame(c.duration)).map { n in let t = c.rate.time(ofFrame: n); return k.contains(t) ? FrameRate(29.97).frame(at: k.pictureTime(at: t - k.start, frame: c.frame) + 1e-5) : -1 } }
                #expect(shown(a) == shown(b), "seed \(seed), \(a.id)")
            }
        }
    }

    /// Every place in some JSON, as the way to it.
    static func places(_ j: JSON, _ way: [String] = []) -> [[String]] {
        switch j {
        case .object(let o): return [way] + o.keys.sorted().flatMap { places(o[$0]!, way + [$0]) }
        case .array(let a): return [way] + a.indices.flatMap { places(a[$0], way + [String($0)]) }
        default: return [way]
        }
    }
    static func changed(_ j: JSON, at way: ArraySlice<String>, _ f: (JSON) -> [JSON]) -> [JSON] {
        guard let k = way.first else { return f(j) }
        switch j {
        case .object(var o): if let x = o[k] { o[k] = changed(x, at: way.dropFirst(), f).first }; return [.object(o)]
        case .array(var a): if let i = Int(k), a.indices.contains(i) { a.replaceSubrange(i...i, with: changed(a[i], at: way.dropFirst(), f)) }; return [.array(a)]
        default: return [j]
        }
    }

    /// Files with anything wrong in them: what can be read holds together, can be edited, and is the same when it is written and read again.
    @Test func anythingCanBeRead() throws {
        let odd: [JSON] = [.null, true, -1, 0, 0.5, 1e-7, 3.3333, 59, 1e6, 1e15, 1e30, -1e30, "", "x", "#FFFFFF", "c1", "50%", [], [:], [1, 2], [[1, 2]], ["t": 1]]
        let given = ProcessInfo.processInfo.environment, first = given["FIRST"].flatMap(Int.init) ?? 1
        for seed in first..<first + (given["SEEDS"].flatMap(Int.init) ?? 150) {
            var d = Dice(seed), film = Self.film(&d), log: [String] = []
            if d.chance(0.3) {
                let all = film.comps[0].clips.map(\.id)
                for i in all.indices where d.chance(0.3) { film.comps[0].clips[i].parent = d.pick(all); film.comps[0].clips[i].matte = d.chance(0.5) ? Matte(clip: d.pick(all)) : nil }
            }
            var j = JSON.from(film)
            for _ in 0..<d.int(1...8) {
                let way = d.pick(Self.places(j)), how = d.int(0...5), new = d.pick(odd)
                log.append("\(way.joined(separator: " › ")): \(how == 0 ? "gone" : (how == 1 ? "twice" : new.string()))")
                j = Self.changed(j, at: way[...]) { how == 0 ? [] : (how == 1 ? [$0, $0] : [new]) }.first ?? .null
            }
            guard var p = try? j.decode(Project.self) else { continue }
            /// (Which files there are, and what is in them, only the clips' owner knows.)
            func faults(_ p: Project) -> [String] { Invariants.faults(p).filter { !$0.contains(" shows ") && !$0.contains("the media of") && !$0.contains("composition that is gone") } }
            var bad = faults(p)
            let write = JSONEncoder(), read = JSONDecoder(), notes = ReadingNotes()
            write.outputFormatting = .sortedKeys
            read.userInfo[ReadingNotes.key] = notes
            let text = try write.encode(p), q = try read.decode(Project.self, from: text)
            bad += notes.lines.filter { !$0.contains("can't show it") }
            let next = try write.encode(q)
            if next != text {
                let n = max(0, zip(text, next).prefix { $0 == $1 }.count - 60), part = { (d: Data) in String(decoding: d.dropFirst(n).prefix(140), as: UTF8.self) }
                bad.append("read again it was something else: \(part(text)) → \(part(next))")
            }
            for _ in 0..<6 where bad.isEmpty && !p.comps[0].clips.isEmpty {
                let before = p
                log.append(Self.edit(&p, &d).what)
                bad = faults(p)
                if !bad.isEmpty { log += ["before: \(Self.show(before.comps[0]))", "after:  \(Self.show(p.comps[0]))"] }
            }
            if !bad.isEmpty { Issue.record("seed \(seed): \(bad.prefix(4).joined(separator: "; "))\nafter \(log.joined(separator: "\n      "))"); return }
        }
    }

    /// What one sees or hears of a clip at some frame.
    struct Shown: Equatable {
        var what: String, at: Double, opacity: Double
        static func == (a: Shown, b: Shown) -> Bool { a.what == b.what && abs(a.at - b.at) < 1e-6 && abs(a.opacity - b.opacity) < 1e-6 }
    }
    static func shown(_ p: Project) -> [[Shown]] {
        let c = p.comps[0], mattes = Set(c.clips.compactMap { $0.matte?.clip })
        return (0..<c.rate.nearestFrame(c.duration)).map { n in
            let t = c.rate.time(ofFrame: n)
            let now = c.clips.filter { $0.contains(t) }
            return now.map { k in
                let matte = k.matte.flatMap { c.clip($0.clip) }.map { "through \($0.kind.rawValue) \($0.contains(t))" } ?? "", opacity = k.prop("opacity").keyed(at: t - k.start, path: false).number
                // (What only gives others their shape is seen where one of them is, and never by itself.)
                let shapes = now.contains { $0.matte?.clip == k.id }, seen = k.enabled && !mattes.contains(k.id) && opacity > 1e-6
                return Shown(what: "\(k.lane) \(k.kind.rawValue) \(k.media ?? "") \(k.kind == .audio || seen ? matte : (shapes ? "as a matte" : "unseen"))", at: k.kind.hasSourceTime ? k.pictureTime(at: t - k.start, frame: c.frame) : 0, opacity: seen || shapes ? opacity : 0)
            }.sorted { $0.what < $1.what }
        }
    }

    /// Where a range is cut out of everything, what was before it and after it is seen and heard as it was.
    @Test func rangesComeOutWhole() {
        for seed in 1...40 {
            var d = Dice(seed), p = Self.film(&d)
            for _ in 0..<4 { _ = Self.edit(&p, &d, more: true) }
            let c = p.comps[0], a = c.snapToFrame(d.number(0...c.duration)), b = c.snapToFrame(a + d.number(0.05...4)), was = Self.shown(p), from = c.rate.nearestFrame(a), to = min(c.rate.nearestFrame(b), was.count)
            Timeline.cutOut(a, b, comp: "main", in: &p)
            // (Nothing that shows is nothing at the end of the timeline.)
            func full(_ l: some Sequence<[Shown]>) -> [[Shown]] { var l = Array(l); while l.last?.isEmpty ?? false { l.removeLast() }; return l }
            let now = full(Self.shown(p)), should = full(was[..<from] + was[to...])
            if let n = zip(now, should).enumerated().first(where: { $1.0 != $1.1 })?.offset { Issue.record("seed \(seed), frames \(from)–\(to) cut out, frame \(n): \(should[n]) became \(now[n])\nbefore: \(Self.show(c))\nafter:  \(Self.show(p.comps[0]))") }
            #expect(now.count == should.count, "seed \(seed)")
        }
    }

    /// Cutting changes nothing one sees: every frame shows the same pictures with the same settings, and every matte is there.
    @Test func cutsDontShow() {
        for seed in 1...25 {
            var d = Dice(seed), p = Self.film(&d)
            for _ in 0..<4 { _ = Self.edit(&p, &d) }
            let before = Self.shown(p)
            for _ in 0..<4 {
                guard let k = p.comps[0].clips.randomElement(using: &d) else { break }
                Timeline.blade(k.id, at: d.number(k.start...k.end), comp: "main", in: &p)
            }
            let after = Self.shown(p)
            #expect(before.count == after.count)
            if let n = zip(before, after).enumerated().first(where: { $1.0 != $1.1 })?.offset { Issue.record("seed \(seed), frame \(n): \(before[n]) became \(after[n])") }
        }
    }

    /// An edit that leads nowhere is no change, so it leaves no empty step to undo.
    @Test func nothingHappensWhenNothingDoes() {
        for seed in 1...25 {
            var d = Dice(seed), p = Self.film(&d)
            for _ in 0..<8 where !p.comps[0].clips.isEmpty { _ = Self.edit(&p, &d) }
            for k in p.comps[0].clips {
                func same(_ what: String, _ f: (inout Project) -> Void) {
                    var q = p
                    f(&q)
                    if q != p { let x = zip(p.comps[0].clips, q.comps[0].clips).first { $0 != $1 }; Issue.record("seed \(seed): \(what) \(k.id) changed \(x.map { "\($0.id): \($0.start), \($0.duration) long, in \($0.sourceIn) → \($1.start), \($1.duration), \($1.sourceIn)" } ?? "the counter or the clips")") }
                }
                same("trim start") { Timeline.trim(k.id, atStart: true, to: k.start, comp: "main", in: &$0) }
                same("trim end") { Timeline.trim(k.id, atStart: false, to: k.end, comp: "main", in: &$0) }
                same("slip") { Timeline.slip(k.id, by: 0, comp: "main", in: &$0) }
                same("cut at the start") { Timeline.blade(k.id, at: k.start, comp: "main", in: &$0) }
                same("cut at the end") { Timeline.blade(k.id, at: k.end, comp: "main", in: &$0) }
                same("move") { Timeline.move([k.id], by: 0, lanes: 0, comp: "main", in: &$0) }
                if let n = Timeline.neighbor(k, after: true, in: p.comps[0]) { same("roll") { Timeline.roll(k.id, n.id, to: k.end, comp: "main", in: &$0) } }
                same("pack") { $0.edit("main") { Timeline.pack(&$0) } }
            }
        }
    }

    /// The clips by lanes with their frames, and what is special about them.
    static func show(_ c: Comp) -> String {
        func about(_ k: Clip) -> String {
            [k.matte.map { "through \($0.clip)" }, k.speed == 1 ? nil : "\(k.speed)×", k.reversed ? "backwards" : nil, k.props["timeRemap"] == nil ? nil : "remapped", k.sourceIn == 0 ? nil : "from \((k.sourceIn * 1000).rounded() / 1000)"].compactMap { $0 }.map { " " + $0 }.joined()
        }
        return Set(c.clips.map(\.lane)).sorted(by: >).map { l in "\(l): " + Timeline.lane(l, of: c).map { "\($0.id)\($0.link.map { "(\($0))" } ?? "") \(Int(($0.start / c.frame).rounded()))–\(Int(($0.end / c.frame).rounded()))\(about($0))" }.joined(separator: ", ") }.joined(separator: " | ")
    }
}

extension Dice: RandomNumberGenerator {}
