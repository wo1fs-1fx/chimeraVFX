import EditCore
import Foundation

/// A ready-made title in a composition, found again among its clips. Its boxes, lines, sizes and line breaks were measured by the
/// words it was made with; here they follow when somebody types others.
///
/// Projects store nothing for this. The title is built once more with the words it has now: what looks the same in the composition
/// comes from the design and is worked out again. Everything else was changed by hand, and stays.
public struct TitleUse: Sendable {
    public let preset: TitlePreset
    /// What each of its fields says; nil for one that was left out.
    public let texts: [String?]
    /// The one color in it, if it has one.
    public let color: RGBA?
    /// Its clips, from the lowest lane up.
    public var clips: [ID] { was.values.sorted { $0.lane == $1.lane ? $0.start < $1.start : $0.lane < $1.lane }.map(\.id) }

    /// The clip that shows a field's words as they are: typed into it, the rest of the title follows. nil when only `rewrite` can change them,
    /// because the field was left out, or its words are cut into pieces.
    public func clip(of field: Int) -> ID? {
        guard field < texts.count, let says = texts[field] else { return nil }
        return was.filter { plan.fields[$0.key] == field && $0.value.says == says && $0.value.prop("text").keys.isEmpty }.values.max { $0.lane < $1.lane }?.id
    }

    private let plan: Plan, comp: Comp, start: Double, duration: Double
    /// Its parts as they are in the composition, and as the design makes them from the same words.
    private let was: [String: Clip], made: [String: Clip]
    private let place: Place
    /// How much of the design was left as it is, 0…1.
    private let likeness: Double

    // MARK: Finding

    /// The title that a clip belongs to.
    public static func find(_ id: ID, in comp: Comp) -> TitleUse? {
        guard let k = comp.clip(id) else { return nil }
        let group = k.link == nil ? [k] : comp.clips.filter { $0.link == k.link }
        // Those with the right parts come first; the others are only built when none of them is it.
        let list = PresetRegistry.shared.titles.compactMap { p -> (preset: TitlePreset, plan: Plan, off: Int)? in
            let plan = Plan.of(p)
            return plan.differences(group).map { (p, plan, $0) }
        }.sorted { $0.off < $1.off }
        var best: TitleUse?
        for c in list {
            let use = TitleUse(c.preset, c.plan, group, comp)
            guard use.was.values.contains(where: { $0.id == id }), use.likeness > best?.likeness ?? 0.6 else { continue }
            best = use
            if use.likeness > 0.97 { break }
        }
        return best
    }

    private init(_ preset: TitlePreset, _ plan: Plan, _ group: [Clip], _ comp: Comp) {
        let was = plan.parts(group), to = group.map(\.end).max() ?? 0, texts = plan.read(was, preset.fields.count)
        var from = group.map(\.start).min() ?? 0
        func build(_ long: Double, _ color: RGBA?) -> (parts: [String: Clip], place: Place, likeness: Double) {
            let made = TitleUse.design(preset, plan, texts, .init(comp: comp, start: from, duration: long, color: color)), place = Place(was, made)
            return (made, place, TitleUse.compare(was, made, place))
        }
        var long = to - from, best = build(long, nil)
        // What is left of a title can begin later and end sooner than all of it did.
        let left = best.parts.filter { was[$0.key] != nil }.values, late = (left.map(\.start).min() ?? from) - from, early = to - (left.map(\.end).max() ?? to)
        if late > .sameTime || early > .sameTime {
            from -= late; long += late + early
            let other = build(long, nil)
            if other.likeness > best.likeness { best = other } else { from += late; long -= late + early }
        }
        // Clips that were made longer or shorter afterwards still move as in the title they come from.
        if best.likeness < 0.97, abs(preset.duration - long) > .sameTime {
            let other = build(preset.duration, nil)
            if other.likeness > best.likeness { best = other; long = preset.duration }
        }
        // Where the design has its own color, the clips show which one it has here.
        let spots = best.parts.flatMap { part, b in b.specs.filter { b.prop($0.id).look == .color(Board.purple) }.compactMap { was[part]?.prop($0.id).look } }
        var color = spots.isEmpty ? nil : Board.purple
        let shown = TitleUse.common(spots, .color(Board.purple)) { $0.isLike($1) }
        if case .color(let c) = shown, !shown.isLike(.color(Board.purple)) {
            let other = build(long, c)
            if other.likeness > best.likeness { best = other; color = c }
        }
        self.preset = preset; self.plan = plan; self.texts = texts; self.color = color; self.comp = comp; self.was = was
        start = from; duration = long; made = best.parts; place = best.place; likeness = best.likeness
    }

    /// A line without letters, for designs. (A word joiner: it has no width and isn't a space.) At the end of a text it says that this is one piece.
    static let nothing = "\u{2060}"
    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: nothing, with: "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The parts of a title with these words. Without the words of a line everything looks as if it had been left out. But its text is
    /// still there, to be typed in again, and what belongs to it is only hidden.
    private static func design(_ preset: TitlePreset, _ plan: Plan, _ texts: [String?], _ ctx: TitlePreset.Context) -> [String: Clip] {
        // A single space leaves a field out. (Every part lies on frames, as on the timeline.)
        func parts(_ empty: String) -> [String: Clip] {
            plan.parts(preset.build(texts.map { t in t.map { plain($0).isEmpty ? empty : $0 } ?? " " }, ctx).map { k in
                var k = k
                k.start = ctx.comp.snapToFrame(k.start); k.duration = max(ctx.comp.frame, ctx.comp.snapToFrame(k.duration))
                return k
            })
        }
        let seen = parts(" ")
        guard texts.contains(where: { $0.map { plain($0).isEmpty } ?? false }) else { return seen }
        let all = parts(nothing), ids = Dictionary(seen.map { ($1.id, all[$0]?.id) }) { a, _ in a }
        return Dictionary(uniqueKeysWithValues: all.map { part, k in
            guard var n = seen[part] else { var k = k; k.enabled = plan.fields[part] != nil || Plan.isPiece(part); return (part, k) }
            n.id = k.id; n.lane = k.lane
            n.tie(to: { ids[$0] ?? nil })
            return (part, n)
        })
    }

    private static func compare(_ was: [String: Clip], _ made: [String: Clip], _ place: Place) -> Double {
        var same = 0, all = 0
        for (part, b) in made {
            guard let c = was[part] else { all += b.props.count + 2; continue }
            let b = place.moved(b, like: c)
            for id in Set(b.props.keys).union(c.props.keys) where id != "text" { all += 1; if c.prop(id).isLike(b.prop(id)) { same += 1 } }
            all += 2
            if abs(c.start - b.start) < .sameTime { same += 1 }
            if abs(c.duration - b.duration) < .sameTime { same += 1 }
        }
        return Double(same) / Double(max(1, all))
    }

    /// What most of them are; `usual` unless more agree on something else.
    fileprivate static func common<T>(_ list: [T], _ usual: T, _ near: (T, T) -> Bool) -> T {
        func votes(_ v: T) -> Int { list.filter { near($0, v) }.count }
        guard let top = list.max(by: { votes($0) < votes($1) }), votes(top) > votes(usual) else { return usual }
        return top
    }

    // MARK: Changing

    /// Call this after every change to a project, with the project as it was before. Where somebody typed other words into a title, or
    /// took a line of it away, or gave the frame another size, the rest of the title follows. What belongs to a line without words is hidden
    /// until there are some again. With `edges` that is so for a start or an end that was dragged, too. Without `lines` a text that is gone was cut away
    /// with its time, and the rest stays as it is; without `timed` it does when anything of it would come or go at another moment. Gives the clips that
    /// changed for all that.
    @discardableResult
    public static func follow(from before: Project, to after: inout Project, edges: Bool = false, lines: Bool = true, timed: Bool = true) -> [ID] {
        var changed: [ID] = []
        for now in after.comps {
            guard let old = before.comp(now.id), old.clips != now.clips || old.size != now.size else { continue }
            // (This runs with every step of a drag. Nearly always a clip is where it was in the list, and the same.)
            lazy var at = Dictionary(now.clips.enumerated().map { ($1.id, $0) }) { a, _ in a }
            let framed = old.size != now.size
            var done: Set<ID> = []
            for (n, k) in old.clips.enumerated() where k.kind == .text && !done.contains(k.id) {
                let i = n < now.clips.count && now.clips[n].id == k.id ? n : at[k.id]
                guard framed || i.map({ now.clips[$0].props != k.props && now.clips[$0].says(after: k) != k.says }) ?? (lines && k.link != nil) else { continue }
                let other = framed ? nil : i.map { now.clips[$0] }.flatMap { $0.sameSpan(k) ? nil : $0 }
                // (A count that got shorter begins with a lower number. Nobody typed that.)
                if let other, !k.prop("text").keys.isEmpty, !other.prop("text").keys.isEmpty { continue }
                guard let use = other.flatMap({ _ in find(k.id, in: unsaid(now, old)) }) ?? find(k.id, in: old) else { continue }
                done.formUnion(use.clips)
                let left = use.was.compactMapValues { c in at[c.id].map { now.clips[$0] } }, texts = use.plan.read(left, use.texts.count, over: use.was)
                guard framed || texts != use.texts, texts.contains(where: { $0 != nil }) else { continue }
                let typed = Set(left.filter { part, k in use.was[part].map { k.says(after: $0) != $0.says } ?? true }.map(\.value.id))
                if !framed, typed.isEmpty, !use.closes(texts, timed: timed, now) {
                    // Only what belonged to the line goes.
                    let idle = use.belongings(of: Set(use.clips.filter { at[$0] == nil })).filter { i in at[i].map { !now.isLocked(now.clips[$0]) } ?? false }
                    if !idle.isEmpty { Timeline.remove(Set(idle), comp: now.id, in: &after) }
                    continue
                }
                changed += use.rebuild(texts, use.color, typed: typed, turns: use.plan.closed(left), in: &after, now.id)
            }
            // (Where clips are new, something was cut in two: each half goes on as it was.)
            guard edges, !framed, now.clips.count == old.clips.count else { continue }
            for (n, k) in old.clips.enumerated() where (k.kind == .text || k.link != nil && k.kind != .audio && k.kind != .video) && !done.contains(k.id) {
                guard let i = n < now.clips.count && now.clips[n].id == k.id ? n : at[k.id], abs(now.clips[i].duration - k.duration) > .sameTime, let use = find(k.id, in: old) else { continue }
                done.formUnion(use.clips)
                changed += use.stretch(in: &after, now.id)
            }
        }
        return changed
    }

    /// As it is now, with the words that its texts had before: for words that came together with another time.
    private static func unsaid(_ now: Comp, _ old: Comp) -> Comp {
        var c = now
        for k in old.clips where k.kind == .text { if let i = c.index(k.id) { c.clips[i].name = k.name; c.clips[i].props["text"] = k.props["text"] } }
        return c
    }

    /// Whether the design itself changes what this text says, like a number that counts down: all of it is made from the first one.
    public func counts(_ id: ID) -> Bool { made.contains { part, b in was[part]?.id == id && !b.prop("text").keys.isEmpty } }

    /// What it would be with these words, at the time it has now.
    private func with(_ texts: [String?]) -> [String: Clip] { TitleUse.design(preset, plan, texts, .init(comp: comp, start: start, duration: duration, color: color == Board.purple ? nil : color)) }

    /// What belongs to texts of it that go alone, like the box of a line: the design has no use for it without them.
    public func belongings(of gone: Set<ID>) -> [ID] {
        let left = was.filter { !gone.contains($0.value.id) }, texts = plan.read(left, self.texts.count)
        guard plan.pieces == nil, texts != self.texts, texts.contains(where: { $0 != nil }), case let next = with(texts) else { return [] }
        return left.filter { made[$0.key] != nil && next[$0.key] == nil }.map(\.value.id)
    }

    /// Whether the rest can be laid out anew when a line is gone. When it was cut in time it can't: a part of it would move away from the others.
    private func closes(_ texts: [String?], timed: Bool, _ c: Comp) -> Bool {
        if plan.pieces != nil { return timed }
        if !timed, clips.contains(where: { c.clip($0).map(c.isLocked) ?? false }) { return false }
        func alike(_ a: Prop, _ b: Prop) -> Bool { a.keys.count == b.keys.count && zip(a.keys, b.keys).allSatisfy { abs($0.t - $1.t) < .sameTime } }
        let next = with(texts)
        return was.allSatisfy { part, k in
            guard let b = made[part], let n = next[part], case let then = place.moved(n, like: k) else { return true }
            guard k.sameSpan(b), timed || n.sameSpan(b) else { return false }
            return place.moved(b, like: k).props.allSatisfy { id, q in q.keys.isEmpty || q.isLike(then.prop(id)) || q.isLike(k.prop(id)) && (timed || alike(q, then.prop(id))) }
        }
    }

    /// After somebody dragged the start or the end of one of its clips: the title begins or ends as much earlier or later, and is laid out anew
    /// for that time. Its parts don't come and go all at once, and words that take turns share the time. What was changed by hand keeps to
    /// its edge. A clip that begins or ends in the middle of the title only changes itself.
    private func stretch(in p: inout Project, _ id: ID) -> [ID] {
        let list = was.values.compactMap { k in p.comp(id)?.clip(k.id).map { (old: k, now: $0) } }
        let heads = list.filter { abs($0.now.end - $0.old.end) < .sameTime && abs($0.now.start - $0.old.start) > .sameTime && isFirst($0.old) }
        let tails = list.filter { abs($0.now.start - $0.old.start) < .sameTime && abs($0.now.end - $0.old.end) > .sameTime && isLast($0.old) }
        return layOut(late: heads.min { $0.old.start < $1.old.start }.map { $0.now.start - $0.old.start } ?? 0, more: tails.max { $0.old.end < $1.old.end }.map { $0.now.end - $0.old.end } ?? 0, in: &p, id)
    }

    /// Makes all of it last that long, from the start of its first clip to the end of its last.
    @discardableResult
    public func setLength(_ s: Double, in p: inout Project, comp: ID) -> [ID] { layOut(late: 0, more: s - (span.to - span.from), in: &p, comp) }

    private var span: (from: Double, to: Double) { (was.values.map(\.start).min() ?? start, was.values.map(\.end).max() ?? start) }
    /// So near to the start or the end that a clip begins or ends with the title.
    private var near: Double { max(0.3, (span.to - span.from) * 0.1) }
    private func isFirst(_ k: Clip) -> Bool { k.start - span.from < near }
    private func isLast(_ k: Clip) -> Bool { span.to - k.end < near }

    /// Lays it out anew: it begins `late` seconds later and ends `more` seconds later.
    private func layOut(late: Double, more: Double, in p: inout Project, _ id: ID) -> [ID] {
        guard late != 0 || more != 0, let c = p.comp(id) else { return [] }
        let list = was.compactMap { part, k in c.clip(k.id).map { (part: part, old: k, now: $0) } }
        guard list.count == was.count, !list.contains(where: { c.isLocked($0.now) }) else { return [] }
        let mine = Set(clips), end = abs(start + duration - span.to) < near ? start + duration : span.to
        var new: [Clip] = [], late = late, more = more, fits = false
        // Where one of them has less room than the one that was dragged, all of them stop there.
        for _ in 0..<4 where !fits {
            let next = TitleUse.design(preset, plan, texts, .init(comp: c, start: start + late, duration: end + more - start - late, color: color == Board.purple ? nil : color))
            var over = 0.0, under = 0.0
            new = list.map { part, old, now in
                var k = old
                k.lane = now.lane
                let b = made[part], n = next[part]
                if let b, let n, old.sameSpan(b) { k.start = n.start; k.duration = n.duration } else {
                    k.start = max(0, old.start + (isFirst(old) ? late : 0))
                    k.duration = max(c.frame, c.snapToFrame(old.end + (isLast(old) ? more : 0) - k.start))
                }
                let head = k.start - old.start
                if abs(head) > .sameTime { k.eachProp { $1.shiftKeys(by: -head) } }
                k.keepEnds(from: old.duration, head: head, frame: c.frame)
                if let b, let n {
                    TitleUse.take(&k, old, place.moved(b, like: old), place.moved(n, like: old))
                    if !b.prop("text").keys.isEmpty, old.prop("text").isLike(b.prop("text")) { k.props["text"] = n.props["text"] }
                }
                for x in c.clips where x.lane == k.lane && !mine.contains(x.id) && x.start < k.end - .sameTime && x.end > k.start + .sameTime {
                    if x.start < old.end - .sameTime { under = max(under, x.end - k.start) } else if !(c.magnetic && k.lane == 0) { over = max(over, k.end - x.start) }
                }
                return k
            }
            fits = over == 0 && under == 0
            more -= over; late += under
        }
        // On the magnetic lane clips begin where the one before them ends. Only the end of the last one can move, and what comes after it goes along.
        let main = c.magnetic ? new.filter { $0.lane == 0 }.sorted { $0.start < $1.start } : []
        let stays = main.allSatisfy { k in c.clip(k.id).map { abs($0.start - k.start) < .sameTime && (k.id == main.last?.id || abs($0.end - k.end) < .sameTime) } ?? false }
        // (There may be no such place when it was cut in pieces or some of them are gone: then only the clip that was dragged changes.)
        guard fits, stays, TitleUse.isSound(new) else { return [] }
        if let k = main.last { Timeline.trim(k.id, atStart: false, to: k.end, comp: id, in: &p) }
        p.edit(id) { c in
            for k in new { if let i = c.index(k.id) { c.clips[i] = k } }
            if !main.isEmpty { Timeline.pack(&c) }
        }
        return new.filter { c.clip($0.id) != $0 }.map(\.id)
    }

    /// None before the start of the timeline, and no two over each other on a lane.
    private static func isSound(_ list: [Clip]) -> Bool {
        list.indices.allSatisfy { i in
            let k = list[i]
            return k.start > -.sameTime && !list[..<i].contains { $0.lane == k.lane && $0.start < k.end - .sameTime && $0.end > k.start + .sameTime }
        }
    }

    /// Gives the title other words, one text for each field (nil leaves a field out), or another color. Parts come and go as the new
    /// words need them. Gives its clips.
    @discardableResult
    public func rewrite(_ texts: [String?], color: RGBA? = nil, in p: inout Project, comp: ID) -> [ID] {
        guard texts.contains(where: { $0.map { !TitleUse.plain($0).isEmpty } ?? false }) else { return clips }
        let all = preset.fields.indices.map { i in i < texts.count ? texts[i].flatMap { TitleUse.plain($0).isEmpty ? nil : $0 } : nil }
        let new = rebuild(all, color ?? self.color, in: &p, comp), left = Set(p.comp(comp)?.clips.map(\.id) ?? [])
        return Array(Set(clips + new).intersection(left))
    }

    /// Clips in `typed` keep their text to the letter: somebody is typing there. `turns` says which part each one plays from now on,
    /// where that isn't the same as before.
    private func rebuild(_ texts: [String?], _ color: RGBA?, typed: Set<ID> = [], turns: [String: String] = [:], in p: inout Project, _ id: ID) -> [ID] {
        guard let c = p.comp(id) else { return [] }
        func now(_ part: String) -> String? { turns.isEmpty || !Plan.isPiece(part) ? part : turns[part] }
        func lane(_ part: String, _ l: Int, _ b: Clip, _ n: Clip) -> Int { Plan.isPiece(part) ? l + n.lane - b.lane : l }
        let was = Dictionary(self.was.compactMap { part, k in c.clip(k.id) == nil ? nil : now(part).map { ($0, k) } }) { a, _ in a }
        let made = Dictionary(self.made.compactMap { part, b in now(part).map { ($0, b) } }) { a, _ in a }
        let next = TitleUse.design(preset, plan, texts, .init(comp: c, start: start, duration: duration, color: color == Board.purple ? nil : color))
        let framed = c.size != comp.size, place = framed ? self.place.scaled(from: comp.size, to: c.size) : self.place, mine = Set(clips)

        // Words that take turns share the time between them, and where they overlap they alternate between lanes. That works only as long as
        // nobody moved one of them or locked it, and nothing is in the way.
        let moves = was.compactMap { part, old -> (from: Clip, to: Clip, alike: Bool)? in
            guard let b = made[part], let n = next[part], let k = c.clip(old.id) else { return nil }
            var to = k
            to.lane = lane(part, k.lane, b, n)
            if !n.sameSpan(b) { to.start = n.start; to.duration = n.duration }
            return (k, to, k.sameSpan(b))
        }
        // (A locked word stays also when there are fewer of them now.)
        let stays = Set(was.compactMap { part, old in next[part] == nil && c.clip(old.id).map(c.isLocked) ?? false ? old.id : nil })
        let timed = moves.allSatisfy { k, to, alike in
            if to.lane == k.lane, to.sameSpan(k) { return true }
            return alike && !c.isLocked(k) && !c.isLocked(to) && !(c.magnetic && (k.lane == 0 || to.lane == 0)) && c.lane(to.lane).hidden == c.lane(k.lane).hidden
                && Timeline.isFree(to.lane, to.start, to.end, in: c, except: mine.subtracting(stays))
        } && TitleUse.isSound(moves.map(\.to))
        var gone: Set<ID> = [], edits: [(Int, Clip)] = []
        for (part, old) in was {
            guard let b = made[part], let i = c.index(old.id), !c.isLocked(c.clips[i]) else { continue }
            guard let n = next[part] else { gone.insert(old.id); continue }
            var k = c.clips[i]
            merge(&k, old, self.place.moved(b, like: old), place.moved(n, like: old), timed: timed, framed: framed, typed: typed.contains(k.id))
            if timed { k.lane = lane(part, k.lane, b, n) }
            if k != c.clips[i] { edits.append((i, k)) }
        }
        p.edit(id) { c in for (i, k) in edits { c.clips[i] = k } }
        if !gone.isEmpty { Timeline.remove(gone, comp: id, in: &p) }
        // A text that somebody took away comes back with its words, also where the design is never without it.
        let new = next.filter { part, _ in made[part] == nil || was[part] == nil && plan.fields[part].map { self.texts[$0] == nil && texts[$0] != nil } ?? false }
        var ids = was.mapValues(\.id).filter { !gone.contains($0.value) }
        for part in new.keys { ids[part] = p.newID("c") }
        if !new.isEmpty { add(new.mapValues { place.moved($0, like: $0) }, to: next, ids, was, made, in: &p, id) }
        // What hangs on what can change, too: without its bubble a name stands for itself.
        let before = Ties.of(made), after = Ties.of(next), now = Ties.of(was)
        for (part, n) in next where was[part] != nil && before[part] != after[part] && now[part] == before[part] {
            p.edit(id) { c in
                guard let i = c.index(ids[part]), !c.isLocked(c.clips[i]) else { return }
                c.clips[i].parent = n.parent; c.clips[i].matte = n.matte
                c.clips[i].tie(to: { x in next.first { $0.value.id == x }.flatMap { ids[$0.key] } })
            }
        }
        let own = Set(ids.values)
        return p.comp(id)?.clips.filter { own.contains($0.id) && c.clip($0.id) != $0 }.map(\.id) ?? []
    }

    /// Takes over what the design changes with the words, unless somebody had changed it.
    private func merge(_ k: inout Clip, _ old: Clip, _ b: Clip, _ n: Clip, timed: Bool, framed: Bool, typed: Bool) {
        let turns = !n.sameSpan(b)
        if turns, timed { k.start = n.start; k.duration = n.duration }
        if k.enabled == b.enabled { k.enabled = n.enabled }
        // The app renames a clip that is called what it says. The name of a part has to stay, also when somebody typed just that.
        if typed, old.name == b.name, old.says.hasPrefix(old.name) { k.name = old.name }
        if k.name == old.name, old.name == b.name { k.name = n.name }
        // Where somebody is typing, the text stays to the letter. But numbers that count down are all made from the first one, once there is one.
        let says = k.says(after: old), counts = !k.prop("text").keys.isEmpty || !n.prop("text").keys.isEmpty, was = TitleUse.plain(old.says)
        if typed, TitleUse.plain(says).isEmpty { if counts { k.props["text"] = Prop(.text(says)) } }
        else if !typed || counts, typed && was.isEmpty || was == TitleUse.plain(b.says) { k.props["text"] = n.props["text"].map { $0.map { .text($0.text == TitleUse.nothing ? "" : $0.text) } } }
        TitleUse.take(&k, old, b, n) { was, now, b, n in !b.isLike(n) && (framed || now == was) && !(turns && !timed && !n.keys.isEmpty) }
    }

    /// Everything that is as the design had made it becomes what it makes now. `if` may keep some of it: it gets the property as it was and as it is,
    /// and what the design made and makes of it.
    private static func take(_ k: inout Clip, _ old: Clip, _ b: Clip, _ n: Clip, if may: (Prop?, Prop?, Prop, Prop) -> Bool = { _, _, _, _ in true }) {
        func take(_ now: inout [String: Prop], _ was: [String: Prop], _ b: [String: Prop], _ n: [String: Prop], _ usual: (String) -> Prop?) {
            for id in Set(b.keys).union(n.keys) where id != "text" {
                guard let mine = was[id] ?? usual(id), let first = b[id] ?? usual(id), let then = n[id] ?? usual(id), mine.isLike(first), may(was[id], now[id], first, then) else { continue }
                now[id] = n[id]
            }
        }
        take(&k.props, old.props, b.props, n.props) { old.spec($0).map { Prop($0.def) } }
        guard k.effects.count == old.effects.count, b.effects.map(\.type) == n.effects.map(\.type) else { return }
        for (i, e) in b.effects.enumerated() where i < old.effects.count && old.effects[i].type == e.type && k.effects[i].type == e.type {
            take(&k.effects[i].params, old.effects[i].params, e.params, n.effects[i].params) { id in EffectRegistry.shared[e.type]?.param(id).map { Prop($0.def) } }
        }
    }

    /// Puts parts on the timeline that weren't there before.
    private func add(_ new: [String: Clip], to next: [String: Clip], _ ids: [String: ID], _ was: [String: Clip], _ made: [String: Clip], in p: inout Project, _ id: ID) {
        guard let c = p.comp(id) else { return }
        let mine = Set(ids.values), here = c.clips.filter { mine.contains($0.id) }, link = here.compactMap(\.link).first ?? p.newID("l")
        let own = Dictionary(next.compactMap { part, n in ids[part].map { (n.id, $0) } }) { a, _ in a }
        func isOpen(_ l: Int) -> Bool { let x = c.lane(l); return !(x.locked || x.hidden || x.muted) }
        /// The lane each part is on, and the one it has in a design.
        func lanes(_ design: [String: Clip]) -> [(now: Int, then: Int)] {
            was.compactMap { part, k in c.clip(k.id).flatMap { k in design[part].map { (k.lane, $0.lane) } } }.sorted { ($0.now, $0.then) < ($1.now, $1.then) }
        }
        // Everything keeps its lane as long as it lies in front of what it has to, and a new part takes the nearest one with room. If
        // somebody had changed the order or locked a part, all new ones go on top.
        let order = lanes(made), top = here.map(\.lane).max() ?? 0
        let inOrder = zip(order, order.dropFirst()).allSatisfy { a, b in (a.now < b.now) == (a.then < b.then) } && !here.contains { $0.locked || !isOpen($0.lane) || c.magnetic && $0.lane == 0 }
        var rest = c, done: [(then: Int, clip: Clip)] = [], up = lanes(next).first.map { $0.now - $0.then } ?? 0
        if inOrder { rest.clips.removeAll { mine.contains($0.id) } }
        if order.first?.now ?? 1 > 0 { up = max(up, 1 - (next.values.map(\.lane).min() ?? 1)) }
        for (part, n) in next.sorted(by: { ($0.value.lane, $0.value.start) < ($1.value.lane, $1.value.start) }) {
            let old = c.clip(ids[part])
            guard let i = ids[part], old == nil || inOrder, var k = old ?? new[part] else { continue }
            // (What is left of a title can lie at the very start of the timeline: all of it would begin before that.)
            if k.start < 0 { k = Timeline.trimmed(k, start: 0, end: max(c.frame, k.end)) }
            var l = old?.lane ?? (inOrder ? n.lane + up : top + 1)
            for d in done where d.then < n.lane && d.clip.start < k.end - .sameTime && d.clip.end > k.start + .sameTime { l = max(l, d.clip.lane + 1) }
            while c.magnetic && l == 0 || !isOpen(l) || !Timeline.isFree(l, k.start, k.end, in: rest) { l += 1 }
            if old == nil {
                k.id = i
                k.tie(to: { own[$0] })
                for e in k.effects.indices { k.effects[e].id = p.newID("e") }
            }
            k.lane = l
            done.append((n.lane, k)); rest.clips.append(k)
        }
        p.edit(id) { c in
            for (_, k) in done { if let i = c.index(k.id) { c.clips[i].lane = k.lane } else { c.clips.append(k) } }
            for i in c.clips.indices where mine.contains(c.clips[i].id) { c.clips[i].link = link }
        }
    }
}

/// The parts that a part hangs on and shows through; an empty name for clips that aren't of the title.
private struct Ties: Equatable {
    var parent: String?, matte: String?

    static func of(_ list: [String: Clip]) -> [String: Ties] {
        let part = Dictionary(list.map { ($1.id, $0) }) { a, _ in a }
        return list.mapValues { Ties(parent: $0.parent.map { part[$0] ?? "" }, matte: ($0.matte?.clip).map { part[$0] ?? "" }) }
    }
}

// MARK: - What a design is made of

/// What can be known of a title before it is built with real words: what its parts are called, and which field each text shows.
private struct Plan: Sendable {
    /// The names of all its clips, apart from pieces.
    var names: Set<String> = []
    var fields: [String: Int] = [:]
    /// The field whose words are cut into pieces, each a clip that is called what it says.
    var pieces: Int?
    /// The type its texts are set in, by name; pieces under an empty one. Words in capitals can have another one.
    var faces: [String: [[String: Prop]]] = [:]

    /// The names of parts that are pieces of a text: only their order counts.
    static func piece(_ n: Int) -> String { "\n\(n)" }
    static func isPiece(_ part: String) -> Bool { part.hasPrefix("\n") }

    init(_ preset: TitlePreset) {
        let marks = preset.fields.indices.map { "Mark\($0)" }, type = ["font", "weight", "width", "italic", "case", "align", "leading"]
        func build(_ words: [String]) -> [Clip] { preset.build(words, .init(comp: Comp(id: "", name: "", width: 1920, height: 1080), start: 0, duration: preset.duration)) }
        func face(_ k: Clip) -> [String: Prop] { Dictionary(uniqueKeysWithValues: type.map { ($0, k.prop($0)) }) }
        for k in build(marks) {
            var name = k.name
            if k.kind == .text {
                // One that shows something made from a field is called like the field.
                let f = marks.firstIndex(of: k.says) ?? preset.fields.firstIndex { $0.name == k.name }
                if let f, k.name == k.says { pieces = f; name = "" } else { fields[k.name] = f }
                faces[name] = [face(k)]
            }
            if !name.isEmpty { names.insert(name) }
        }
        for k in build(marks.map { $0.uppercased() }) where k.kind == .text { faces[k.name == k.says ? "" : k.name]?.append(face(k)) }
        // The credits have their left column only when a line has a colon.
        faces["Roles"] = faces["Names"]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: Plan] = [:]
    static func of(_ p: TitlePreset) -> Plan {
        lock.lock(); let k = known[p.id]; lock.unlock()
        if let k { return k }
        let new = Plan(p)
        lock.lock(); known[p.id] = new; lock.unlock()
        return new
    }

    /// How many parts are missing or too many in these clips; nil when they can't be this title at all.
    func differences(_ group: [Clip]) -> Int? {
        var found: Set<String> = [], alike = 0, texts = 0
        for k in group {
            let piece = k.kind == .text && pieces != nil
            if !piece { found.insert(k.name) }
            guard k.kind == .text else { continue }
            texts += 1
            if let f = faces[piece ? "" : k.name], f.contains(where: { $0.filter { !k.prop($0.key).isLike($0.value) }.count < 3 }) { alike += 1 }
        }
        return alike * 2 > texts ? names.symmetricDifference(found).count : nil
    }

    /// Clips by the part they play. When a title was cut in two, the first of each counts.
    func parts(_ list: [Clip]) -> [String: Clip] {
        var out: [String: Clip] = [:], n = 0
        for k in list.sorted(by: { $0.start == $1.start ? $0.lane < $1.lane : $0.start < $1.start }) {
            let piece = pieces != nil && k.kind == .text, part = piece ? Plan.piece(n) : k.name
            if piece { n += 1 }
            if out[part] == nil { out[part] = k }
        }
        return out
    }

    /// Which piece each one is when some are gone.
    func closed(_ left: [String: Clip]) -> [String: String] {
        guard pieces != nil else { return [:] }
        return Dictionary(uniqueKeysWithValues: Plan.inTurn(left.filter { $0.value.kind == .text }).enumerated().map { ($1.key, Plan.piece($0)) })
    }

    private static func inTurn(_ list: [String: Clip]) -> [(key: String, value: Clip)] {
        list.sorted { $0.value.start == $1.value.start ? $0.value.lane < $1.value.lane : $0.value.start < $1.value.start }
    }

    /// What the fields say in these clips. Where several show the same field, the one that was changed counts, else the one in front.
    func read(_ parts: [String: Clip], _ count: Int, over was: [String: Clip]? = nil) -> [String?] {
        var out = [String?](repeating: nil, count: count), rank = [Int](repeating: .min, count: count)
        for (part, k) in parts {
            guard let f = fields[part], f < count else { continue }
            let old = was?[part], says = old.map { k.says(after: $0) } ?? k.says, level = k.lane + (old.map { $0.says != says } ?? false ? 100_000 : 0)
            if level > rank[f] { rank[f] = level; out[f] = says }
        }
        if let f = pieces, f < count {
            let list = Plan.inTurn(parts.filter { $0.value.kind == .text })
            out[f] = list.isEmpty ? nil : list.map { $0.value.says.isEmpty ? TitleUse.nothing : $0.value.says.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
            // (Alone it would be cut up into its words.)
            if list.count == 1, let s = out[f], Letter.words(in: s).count > 1 { out[f] = s + TitleUse.nothing }
        }
        // The two columns of the credits are one field.
        if let roles = parts["Roles"], let names = parts["Names"], let f = fields["Names"], f < count { out[f] = TitleMotion.rows(roles: roles.says, names: names.says) }
        return out
    }
}

/// Where somebody put a whole title, and how much larger they made it.
private struct Place: Sendable {
    var grow = 1.0, shift = Vec2.zero

    init(_ was: [String: Clip], _ made: [String: Clip]) {
        let pairs = made.sorted { $0.key < $1.key }.compactMap { part, b in b.parent == nil ? was[part].map { (now: $0, made: b) } : nil }
        func ratio(_ a: Prop, _ b: Prop) -> Double? {
            guard a.keys.count == b.keys.count, let (x, y) = zip(a.all, b.all).first(where: { abs($1.x) > 1 && abs($1.y) > 1 }) else { return nil }
            return abs(x.x / y.x - x.y / y.y) < 2e-3 ? x.x / y.x : nil
        }
        grow = TitleUse.common(pairs.compactMap { k, b in
            let r = ratio(k.prop("scale"), b.prop("scale"))
            return b.kind == .shape && r.map { abs($0 - 1) < 2e-3 } ?? true ? ratio(k.prop("shapeSize"), b.prop("shapeSize")) : r
        }, 1) { abs($0 - $1) < 2e-3 }
        let by = grow
        shift = TitleUse.common(pairs.compactMap { k, b in
            let a = k.prop("position"), o = b.prop("position")
            guard a.keys.count == o.keys.count, let x = a.all.first, let y = o.all.first else { return nil }
            return x - y * by
        }, .zero) { ($0 - $1).length < 0.05 }
    }

    /// The same place in a frame of another size.
    func scaled(from a: Vec2, to b: Vec2) -> Place {
        var p = self
        p.shift = Vec2(shift.x * b.x / max(1, a.x), shift.y * b.y / max(1, a.y))
        return p
    }

    /// A part of the design where it is after that. Shapes are made larger by their size, so that their lines stay as thick as they are.
    func moved(_ b: Clip, like k: Clip) -> Clip {
        guard b.parent == nil, grow != 1 || shift != .zero else { return b }
        var c = b
        c.props["position"] = b.prop("position").grown(grow, shift)
        guard grow != 1 else { return c }
        for id in b.kind == .shape && k.prop("scale").isLike(b.prop("scale")) ? ["shapeSize", "anchor"] : ["scale"] { c.props[id] = b.prop(id).grown(grow) }
        return c
    }
}

private extension Clip {
    /// What a text clip says, at its start.
    var says: String { let p = prop("text"); return (p.keys.first?.v ?? p.value).text }
    /// The same after somebody typed. Where texts take turns, the app puts a keyframe at the playhead: while the first one is shown, it is
    /// meant for that one.
    func says(after old: Clip) -> String {
        let now = prop("text").keys, was = old.prop("text").keys
        guard let first = was.first, now.count == was.count + 1, now[0].v == first.v, now[1].t < (was.count > 1 ? was[1].t : old.duration) - .sameTime else { return says }
        return now[1].v.text
    }
    func sameSpan(_ o: Clip) -> Bool { abs(start - o.start) < .sameTime && abs(duration - o.duration) < .sameTime }
    /// Hangs on and shows through the same clips, by their new ids.
    mutating func tie(to new: (ID) -> ID?) {
        parent = parent.flatMap(new)
        matte = matte.flatMap { m in new(m.clip).map { Matte(clip: $0, kind: m.kind, inverted: m.inverted) } }
    }
}

extension Prop {
    /// What it is at the start.
    var look: Value { keys.first?.v ?? value }
    /// All points it goes through.
    fileprivate var all: [Vec2] { keys.isEmpty ? [value.point] : keys.map(\.v.point) }

    func map(_ f: (Value) -> Value) -> Prop {
        var p = self
        p.value = f(value)
        for i in keys.indices { p.keys[i].v = f(keys[i].v) }
        return p
    }

    /// Points `k` times as far from the middle, then moved.
    func grown(_ k: Double, _ shift: Vec2 = .zero) -> Prop {
        var p = map { .point($0.point * k + shift) }
        func faster(_ e: [Ease]) -> [Ease] { e.map { Ease(speed: $0.speed * k, influence: $0.influence) } }
        for i in p.keys.indices {
            p.keys[i].intoEase = faster(keys[i].intoEase); p.keys[i].outEase = faster(keys[i].outEase)
            p.keys[i].pathIn = keys[i].pathIn.map { $0 * k }; p.keys[i].pathOut = keys[i].pathOut.map { $0 * k }
        }
        return p
    }

    /// The same apart from what files and handles round.
    func isLike(_ o: Prop) -> Bool {
        guard keys.count == o.keys.count, expression == o.expression else { return false }
        if keys.isEmpty { return value.isLike(o.value) }
        func near(_ a: [Ease], _ b: [Ease]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0.speed - $1.speed) <= 2e-3 * max(1, abs($0.speed)) && abs($0.influence - $1.influence) < 0.01 } }
        return zip(keys, o.keys).allSatisfy { a, b in
            guard abs(a.t - b.t) < .sameTime, a.v.isLike(b.v), a.into == b.into, a.out == b.out, a.curve == b.curve else { return false }
            return (a.into != .bezier || near(a.intoEase, b.intoEase)) && (a.out != .bezier || near(a.outEase, b.outEase))
        }
    }
}

private extension Value {
    func isLike(_ o: Value) -> Bool {
        if case .color(let a) = self, case .color(let b) = o { return max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b), abs(a.a - b.a)) < 0.0025 }
        if case .outline(let a) = self, case .outline(let b) = o { return a.closed == b.closed && a.points.count == b.points.count && zip(a.points, b.points).allSatisfy { ($0.p - $1.p).length + ($0.into - $1.into).length + ($0.out - $1.out).length < 1e-3 } }
        guard let a = components, let b = o.components, a.count == b.count else { return self == o }
        return zip(a, b).allSatisfy { abs($0 - $1) <= 1e-3 * max(1, abs($0)) }
    }
}
