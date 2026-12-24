import EditCore
import EditRender
import Foundation

/// Changes to a project that several commands share, on top of `Timeline`.
enum Edits {
    /// New ids for the effects and masks of a copied clip.
    static func fresh(_ c: Clip, id: ID, in p: inout Project) -> Clip {
        var k = Timeline.renewed(c) { p.newID($0) }
        k.id = id
        return k
    }

    /// What an edit of clips takes along because it is linked to them: a picture takes its sound, a part of a title the other parts. Sound
    /// that was taken off goes alone (that is what it was taken off for), and what is locked stays.
    static func partners(_ ids: Set<ID>, _ c: Comp) -> Set<ID> {
        let lead = ids.filter { c.clip($0).map { $0.kind != .audio } ?? false }
        return Timeline.linked(lead, in: c).filter { i in !ids.contains(i) && c.clip(i).map { !$0.locked && !c.lane($0.lane).locked } ?? false }
    }

    /// Those of them that play the same source, like a picture and its sound: when it is played later, faster or backwards they have to do that too.
    static func source(_ k: Clip, _ c: Comp) -> [ID] {
        let all = partners([k.id], c)
        return c.clips.filter { all.contains($0.id) && $0.kind.hasSourceTime && $0.media == k.media && $0.comp == k.comp }.map(\.id)
    }
    /// They go through their file together, so one that has no more of it holds up a clip that has. Which one that is, and the calls that help, with `then` for the
    /// seconds that can follow. nil when the clip is at the end itself.
    static func heldUp(_ id: ID, by rest: Double, _ c: Comp, _ p: Project, then: (Double) -> String) -> String? {
        guard let k = c.clip(id) else { return nil }
        let isLater = rest > 0
        /// How far it can go, in seconds of the timeline.
        func room(_ x: Clip) -> Double { max(0, isLater ? (Timeline.sourceLength(x, in: p) ?? .infinity) - x.sourceSeen.upperBound : x.sourceSeen.lowerBound) / x.speed }
        let go = min(abs(rest) / k.speed, room(k)), short = source(k, c).compactMap(c.clip).filter { room($0) < go - c.frame / 2 }, own = short.filter { room($0) < c.frame }
        guard !own.isEmpty else { return nil }
        // (Shorter at the end where it plays what it has too little of, it has as much as is needed.)
        let cuts = short.filter { !$0.hasTimeCurve && $0.duration - go + room($0) > c.frame }.map { x -> String in
            let less = go - room(x), end = isLater != x.reversed
            return Show.call("trim", ["clip": .string(x.id), end ? "end" : "start": .number((end ? x.end - less : x.start + less).tidy)])
        }
        let next = then((isLater ? go : -go) * k.speed), one = own.count == 1
        return "\(Finder.some(own)) \(one ? "is" : "are") linked to \(k.id) and \(one ? "plays" : "play") \(isLater ? "up to the end" : "from the start") of \(one ? "its" : "their") file."
            + (cuts.count == short.count ? " To make room: \(cuts.joined(separator: " and ")), then \(next)." : "")
            + " To let \(k.id) go without \(one ? "it" : "them"): \(Show.call("set", ["clip": .string(short.map(\.id).joined(separator: ", ")), "set": ["link": "none"]])), then \(next)."
    }
    /// The seconds of its file that a clip shows. A still has a curve for its time that stays where it is.
    static func shown(_ k: Clip) -> (from: Double, to: Double, isStill: Bool) {
        let s = k.sourceSeen
        return (s.lowerBound, s.upperBound, k.hasTimeCurve && s.upperBound - s.lowerBound < 0.001)
    }
    /// The part of its file that a clip plays, for the same part at another speed. What a curve for its time does outside the clip was cut off. (Less than
    /// a frame of it is the end that didn't fall on one: then the same change again comes to the same.)
    static func played(_ k: Clip, _ c: Comp) -> (from: Double, to: Double) {
        let seen = k.sourceSeen, all = [seen.lowerBound, seen.upperBound] + (k.props["timeRemap"]?.keys.filter { $0.t > -c.frame && $0.t < k.duration + c.frame }.map(\.v.number) ?? [])
        return ((all.min() ?? 0).tidy, (all.max() ?? 0).tidy)
    }
    /// Why a still has no speed.
    static func noSpeed(_ k: Clip) -> CommandError {
        CommandError("\(k.label) shows one frame all the time, so it has no speed. To let it play on from there: \(Show.call("clear_animation", ["clip": .string(k.id), "property": "timeRemap"])).")
    }
    static func ramp(_ k: Clip) -> String { "\(k.label) has a speed ramp and shows only \(Show.span(shown(k).from, shown(k).to)) of its file" }
    static func begins(_ was: (from: Double, to: Double, isStill: Bool), _ now: Double) -> String {
        was.isStill ? "shows \(Show.time(now)) of its file instead of \(Show.time(was.from))" : "source from \(Show.time(was.from)) → \(Show.time(now))"
    }
    /// Why a still has no part of its file to choose.
    static func noPart(_ k: Clip, _ s: Double) -> CommandError {
        let now = shown(k).from, other = abs(now - s) < 0.02 ? "" : " To show another one: \(Show.call("set", ["clip": .string(k.id), "set": ["in": .number(s.tidy)]]))."
        return CommandError("\(k.label) shows one picture of its file, the one at \(Show.time(now)), so “in” and “out” have no part of it to choose.\(other) For another length use “duration”.")
    }
    /// When on the timeline a clip shows a second of its file; the nearest end of the clip when it never does.
    static func moment(of s: Double, in k: Clip) -> Double {
        guard k.hasTimeCurve else { return k.start + (s - k.sourceIn) / k.speed }
        var a = 0.0, b = k.duration
        for _ in 0..<40 { let m = (a + b) / 2; if (k.sourceTime(at: m) < s) != k.playsBackwards { a = m } else { b = m } }
        return k.start + a
    }
    /// And the same stretch of it, at the same time: they can have the same time curve.
    static func twins(_ k: Clip, _ c: Comp) -> [Clip] {
        let all = source(k, c), e = c.frame * 0.51
        return c.clips.filter { all.contains($0.id) && abs($0.start - k.start) < e && abs($0.end - k.end) < e && abs($0.sourceTime(at: 0) - k.sourceTime(at: 0)) < e }
    }

    /// ", c9 with it": for the answer.
    static func with(_ ids: some Sequence<ID>) -> String {
        let l = ids.sorted { ($0.count, $0) < ($1.count, $1) }
        return l.isEmpty ? "" : ", \(Read.list(Array(l.prefix(12))))\(l.count > 12 ? "…" : "") with it"
    }

    /// Says who else had to make room, or closed up. (In the outline all of them had other times, and nobody knew why.)
    static func tellMoved(_ was: Comp?, _ now: Comp?, but ids: Set<ID> = [], _ call: Call) {
        // (A picture that slid under words put these a lane higher, after it was said where they went.)
        var told: Set<ID> = []
        call.hush(to: call.warnings.compactMap { s in
            guard let r = s.range(of: #"(?<= so )c\d+ (went to|is on) lane -?\d+(?=\.$)"#, options: .regularExpression), let k = now?.clip(String(s[r].prefix { $0 != " " })) else { return s }
            // (It got there after all, or it was said before.)
            if s.hasPrefix("Lane \(k.lane) has") || s.contains("in the way on \(Show.lane(k.lane)),") || !told.insert(k.id).inserted { return nil }
            return s.replacingCharacters(in: r, with: s[r].replacingOccurrences(of: #"lane -?\d+$"#, with: Show.lane(k.lane), options: .regularExpression))
        })
        guard let was, let c = now, case let own = ids.union(partners(ids, was)) else { return }
        let pushed = elsewhere(was, c).filter { !own.contains($0.id) }
        // (In a batch the next step is fixed already, so at its end those are told that lie elsewhere then.)
        if let d = call.draft { return d.pushed(Set(pushed.map(\.id)), but: own.filter { was.clip($0)?.start != c.clip($0)?.start || was.clip($0)?.end != c.clip($0)?.end }, c.id, try? call.projectID()) }
        if let s = along(pushed, c) { call.warn(s) }
    }

    /// Clips that play at another time than before. (What only lost its beginning stayed where it is.)
    static func elsewhere(_ was: Comp, _ c: Comp) -> [Clip] {
        was.clips.filter { o in c.clip(o.id).map { min(abs($0.start - o.start), abs($0.end - o.end)) > c.frame / 2 } ?? false }.compactMap { c.clip($0.id) }
    }

    static func along(_ pushed: [Clip], _ c: Comp) -> String? {
        // A title is one thing.
        let all = Titles.each(pushed, c).flatMap { title, some -> [(lane: Int, start: Double, name: String)] in
            guard let main = Titles.main(title), let from = title.map(\.start).min(), some.count == title.count else { return some.map { ($0.lane, $0.start, $0.label) } }
            return [(main.lane, from, "the title \(Titles.ids(title)) “\(main.says)”")]
        }.sorted { ($0.lane == 0 ? 0 : 1, $0.start) < ($1.lane == 0 ? 0 : 1, $1.start) }
        return all.isEmpty ? nil : "Because of that others moved as well: \(all.prefix(3).map { "\($0.name) to \(Show.time($0.start))" }.joined(separator: ", "))\(all.count > 3 ? " and \(all.count - 3) more" : "")."
    }

    /// Says what clips that were put over others took from them.
    static func tellReplaced(_ was: Comp, _ now: Comp?, by new: [Clip], _ call: Call) {
        guard let now, case let e = now.frame / 2, let lane = new.first?.lane else { return }
        let row = was.clips.filter { $0.lane == lane }.sorted { $0.start < $1.start }, gone = row.filter { now.clip($0.id) == nil }.map(\.label)
        let cut: [String] = row.compactMap { o in
            guard let n = now.clip(o.id), case let head = n.start - o.start, case let tail = o.end - n.end else { return nil }
            // (Of one that was cut in the middle the second part is a new clip.)
            if let x = now.clips.first(where: { x in !new.contains { $0.id == x.id } && x.lane == lane && was.clip(x.id) == nil && x.start > n.end && abs(x.end - o.end) < e }) { return "\(Show.seconds(tail - x.duration)) of \(o.label), which goes on after \(new.count == 1 ? "it" : "them") as \(x.id)" }
            return tail > e ? "the last \(Show.seconds(tail)) of \(o.label)" : head > e ? "the first \(Show.seconds(head)) of \(o.label)" : nil
        }
        // (What is gone comes first: “the last 1 s of c2, c4” could be of both.)
        let all = (gone.count > 4 ? Array(gone.prefix(3)) + ["\(gone.count - 3) more clips"] : gone) + cut
        if !all.isEmpty { call.warn("\(Show.ids(new.map(\.id))) replaced \(Read.list(all)).") }
    }

    /// Says what plays at once now, or lies in front of another: of two that came one after the other the first stayed whole, and the second closed up.
    /// (About two texts Check tells.)
    static func tellMet(_ was: Comp, _ c: Comp, _ call: Call) {
        let e = c.frame / 2, moved = c.clips.filter { k in was.clip(k.id).map { $0.lane != k.lane } ?? false }, end = pictureEnd(c)
        func stays(_ k: Clip) -> Bool { was.clip(k.id).map { abs($0.start - k.start) < e } ?? false }
        var told: Set<Set<ID>> = []
        for k in moved where k.kind != .audio || k.link == nil || !moved.contains(where: { $0.link == k.link && $0.kind != .audio }) {
            guard let lane = was.clip(k.id)?.lane, let o = c.clips.first(where: { $0.id != k.id && was.clip($0.id)?.lane == lane && $0.start < k.end - e && $0.end > k.start + e }), !told.contains([k.id, o.id]) else { continue }
            let (low, high) = k.lane < o.lane ? (k, o) : (o, k), (first, next) = k.start < o.start ? (k, o) : (o, k), isSound = k.kind == .audio && o.kind == .audio
            guard isSound || ![.audio, .text, .shape, .null].contains(high.kind) && low.kind != .audio, !call.warnings.contains(where: { $0.contains("can't be seen") && $0.contains(low.label) }) else { continue }
            told.insert([k.id, o.id])
            if told.count > 2 { continue }
            let (stay, late) = stays(k) && !stays(o) ? (k, o) : (o, k), span = "from \(Show.time(next.start)) to \(Show.time(min(k.end, o.end)))"
            // (In a batch the next step is fixed already.)
            let way = call.draft != nil ? "" : !c.isLocked(late) && stay.end + late.duration < end + c.frame
                ? " To let \(late.id) come after \(stay.id): \(Show.call("move", ["clip": .string(late.id), "to": .number(stay.end.tidy)]))."
                : !c.isLocked(first) && next.start - first.start > 0.5 ? " To let \(first.id) end where \(next.id) begins: \(Show.call("trim", ["clip": .string(first.id), "end": .number(next.start.tidy)]))." : ""
            call.warn(isSound ? "\(first.label) and \(next.label) play at the same time now, \(span).\(way)" : "\(high.label) lies in front of \(low.label) now, \(span).\(way)")
        }
        if told.count > 2 { call.warn("So it is with \(told.count - 2) more.") }
    }

    static func change(_ id: ID, _ comp: ID, in p: inout Project, _ f: (inout Clip) throws -> Void) rethrows {
        try p.edit(comp) { c in if let i = c.index(id) { try f(&c.clips[i]) } }
    }

    /// Puts a clip over what a lane shows, cutting what sticks out on either side.
    static func overwrite(_ clip: Clip, _ comp: ID, in p: inout Project) -> Clip {
        guard let c = p.comp(comp) else { return clip }
        var k = clip
        k.start = max(0, c.snapToFrame(k.start))
        k.duration = max(c.frame, c.snapToFrame(k.duration))
        if c.magnetic, k.lane == 0 { k.start = Timeline.joining(k.start, in: c) }
        Timeline.clear(k.lane, k.start, k.end, keep: [], comp: comp, in: &p)
        p.edit(comp) { c in
            c.clips.append(k)
            Timeline.pack(&c)
        }
        return p.comp(comp)?.clip(k.id) ?? k
    }

    /// A media item of the project for a file: the one that is there, or a new one.
    static func media(_ m: MediaItem, in p: inout Project) -> MediaItem {
        if !m.id.isEmpty, let known = p.item(m.id) { return known }
        if let i = p.media.firstIndex(where: { $0.path == m.path }) {
            // It may have been changed since.
            if p.media[i].bytes != m.bytes, p.media[i].kind == m.kind { p.media[i] = p.media[i].playing(m) }
            return p.media[i]
        }
        var n = m
        n.id = p.newID("m")
        p.media.append(n)
        return n
    }

    /// A clip that shows a media item.
    static func clip(_ m: MediaItem, id: ID, _ c: Comp) -> Clip {
        var k = Clip(id: id, kind: m.kind == .video ? .video : (m.kind == .image ? .image : .audio), name: m.name, lane: m.kind == .audio ? -1 : 0, duration: m.kind == .image || m.duration <= 0 ? 5 : m.duration)
        k.media = m.id
        return k
    }

    /// Where the pictures on the main lane end.
    static func pictureEnd(_ c: Comp) -> Double { Timeline.lane(0, of: c).last?.end ?? 0 }

    /// How far a picture goes up, of which the lane is taken.
    enum Way { /// In front of all other pictures: nobody named a lane.
        case front
        /// No farther than it has to: to that lane, or right above a picture that is on it.
        case on
        /// Right above what is on that lane, which it is meant to cover: “up” would change nothing otherwise.
        case over }

    /// Puts pictures that lie over the main lane under the words and shapes of that time, which they would hide: where there is no room below
    /// those, they go one lane up. Other pictures and grades keep their place below, those that are in the `way`. Returns what is in front of them now.
    static func slideUnder(_ ids: [ID], from lane: Int, _ way: Way, _ comp: ID, in p: inout Project) -> [Clip] {
        guard let c = p.comp(comp), case let row = ids.compactMap({ c.clip($0) }), let high = row.map(\.lane).max(), row.allSatisfy({ $0.lane > 0 }) else { return [] }
        let e = c.frame / 2, there = c.clips.filter { o in !ids.contains(o.id) && o.enabled && o.lane >= lane && o.lane < high && row.contains { o.start < $0.end - e && o.end > $0.start + e } }
        func isWord(_ k: Clip) -> Bool { [.text, .shape, .null].contains(k.kind) || Output.isClear(k) }
        // An adjustment clip changes what is below it. So it goes under the pictures there as well, and over others of its kind, like one effect after another.
        let isLayer = row.allSatisfy { $0.kind == .adjustment }
        let taken = there.filter { k in isLayer ? !there.contains { $0.lane == k.lane && $0.kind != .adjustment } : !isWord(k) }.map(\.lane), first = max(1, lane), under = way == .over ? there.filter { $0.lane == first }.flatMap { Titles.parts($0.id, c) + [$0] } : []
        let low = switch way {
        case .front: max(first, (taken.max() ?? 0) + 1)
        case .on: isLayer ? (first...).first { !taken.contains($0) } ?? first : taken.contains(first) ? first + 1 : first
        case .over: 1 + (under.map(\.lane).max() ?? first)
        }
        // (Words can share a lane with a picture that stays below, and a title begin below. All of it goes up, but not what another picture covers already.)
        func isLoose(_ k: Clip) -> Bool {
            !k.locked && Timeline.isOpen(k.lane, in: c) && !under.contains { $0.id == k.id }
                && !c.clips.contains { o in !ids.contains(o.id) && o.lane > k.lane && o.lane < low && o.start < k.end - e && o.end > k.start + e && Check.hides(o, at: (max(o.start, k.start) + min(o.end, k.end)) / 2, p, c) }
        }
        let up = Set(there.filter(isWord).map { k in Titles.parts(k.id, c) + [k] }.filter { $0.allSatisfy(isLoose) }.joined().map(\.id))
        let above = Set(there.filter { $0.lane >= low }.map(\.id)).union(up), front = c.clips.filter { above.contains($0.id) && $0.kind != .null }
        guard !front.isEmpty else { return [] }
        p.edit(comp) { c in
            if !Timeline.isOpen(low, in: c) || !row.allSatisfy({ Timeline.isFree(low, $0.start, $0.end, in: c, except: Set(ids)) }) { Timeline.openLane(low, in: &c) }
            for id in ids { if let i = c.index(id) { c.clips[i].lane = low } }
            for (_, words) in Dictionary(grouping: c.clips.filter { up.contains($0.id) && $0.lane <= low }, by: \.lane).sorted(by: { $0.key > $1.key }) {
                if !Timeline.isOpen(low + 1, in: c) || !words.allSatisfy({ Timeline.isFree(low + 1, $0.start, $0.end, in: c) }) { Timeline.openLane(low + 1, in: &c) }
                for k in words { if let i = c.index(k.id) { c.clips[i].lane = low + 1 } }
            }
        }
        return front
    }

    /// The lane above what fills the frame between two moments: on a lower one nothing is seen.
    static func front(_ from: Double, _ to: Double, _ p: Project, _ c: Comp) -> Int {
        let e = c.frame / 2
        return 1 + (c.clips.filter { $0.lane > 0 && $0.start < to - e && $0.end > from + e && Check.hides($0, at: (max($0.start, from) + min($0.end, to)) / 2, p, c) }.map(\.lane).max() ?? 0)
    }

    /// A lane no clip uses, above everything. (None that is locked or hidden: nothing can be put there, or be seen.)
    static func top(_ c: Comp) -> Int {
        let high = max(0, c.clips.map(\.lane).max() ?? 0) + 1
        return (high...high + 99).first { Timeline.isOpen($0, in: c) } ?? high
    }

    // MARK: Motion

    /// Keyframes for a move from one value to another between two times of a clip.
    static func animate(_ prop: inout Prop, _ spec: ParamSpec, _ keys: [(t: Double, v: Value, ease: EaseCurve)]) {
        let path = prop.followsPath(spec)
        guard let a = keys.map(\.t).min(), let b = keys.map(\.t).max() else { return }
        // What was animated in this stretch gives way; the rest stays.
        prop.keys.removeAll { $0.t > a - 0.001 && $0.t < b + 0.001 }
        for k in keys.sorted(by: { $0.t < $1.t }) { prop.setKey(k.t, k.v, path: path) }
        for k in keys.sorted(by: { $0.t < $1.t }).dropLast() { if let i = prop.keyIndex(at: k.t) { prop.setCurve(i, k.ease, path: path) } }
        // The outer ends don't take on the style of older neighbors.
        if let i = prop.keyIndex(at: b), i == prop.keys.count - 1 { prop.setSide(i, out: .linear) }
        if let i = prop.keyIndex(at: a), i == 0 { prop.setSide(i, into: .linear) }
        prop.value = prop.keys.last?.v ?? prop.value
    }

    /// The parts of a clip's sound or picture put in place of others keep their look: everything but time, source and transitions.
    static func look(of a: Clip, on b: inout Clip) {
        for (k, v) in a.props where b.spec(k) != nil && k != "timeRemap" && k != "text" { b.props[k] = v }
        b.blend = a.blend
        b.fit = a.fit
        b.motionBlur = a.motionBlur
        if a.kind == b.kind { b.slowMotion = a.slowMotion }
    }
}
