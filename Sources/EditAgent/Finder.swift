import EditCore
import EditRender
import Foundation

/// Something of a clip that can be set and animated: one of its own properties, or a setting of one of its effects or masks.
struct Slot {
    enum Owner: Equatable { case clip, effect(ID), mask(ID) }
    let owner: Owner
    let spec: ParamSpec
    /// Only the x (0) or the y (1) of a point.
    var part: Int?
    /// What it is called in messages: scale, scale.x, glow.amount.
    let name: String

    func prop(_ c: Clip) -> Prop {
        switch owner {
        case .clip: return c.prop(spec.id)
        case .effect(let id): return c.effects.first { $0.id == id }?.params[spec.id] ?? Prop(spec.def)
        case .mask(let id): return c.masks.first { $0.id == id }?.props[spec.id] ?? Prop(spec.def)
        }
    }

    /// What its errors and random numbers go by.
    func key(_ clip: ID) -> String {
        switch owner {
        case .clip: return "\(clip).\(spec.id)"
        case .effect(let id), .mask(let id): return "\(clip).\(id).\(spec.id)"
        }
    }

    func set(_ p: Prop, in c: inout Clip) {
        // Only what differs from the default is stored.
        let kept: Prop? = p == Prop(spec.def) ? nil : p
        switch owner {
        case .clip: c.props[spec.id] = kept
        case .effect(let id): if let i = c.effects.firstIndex(where: { $0.id == id }) { c.effects[i].params[spec.id] = kept }
        case .mask(let id): if let i = c.masks.firstIndex(where: { $0.id == id }) { c.masks[i].props[spec.id] = kept }
        }
    }

    /// The same value with only this slot's part replaced.
    func merged(_ new: Value, over old: Value) -> Value {
        guard let part else { return new }
        let p = old.point
        return .point(part == 0 ? Vec2(new.number, p.y) : Vec2(p.x, new.number))
    }

    /// Describes and reads one part of a point as a plain number.
    var reading: ParamSpec {
        guard part != nil else { return spec }
        return ParamSpec(id: spec.id, name: spec.name, kind: .number, def: .number(spec.def.point.x), range: spec.range, unit: spec.unit, help: spec.help)
    }

    /// The value, or only this slot's part of it.
    func reading(_ v: Value) -> Value { part.map { .number($0 == 0 ? v.point.x : v.point.y) } ?? v }

    func show(_ v: Value) -> String { part.map { reading.describe(.number($0 == 0 ? v.point.x : v.point.y)) } ?? Show.value(v, spec) }
}

/// Finds what a command talks about in a project: clips by id, name, lane or kind, media, moments, properties.
final class Finder {
    let project: Project
    /// The composition the clips are in. Clips in nested compositions are found too, and then it is that one: ask for the clips first.
    private(set) var comp: Comp
    let open: OpenState?
    private let call: Call
    private var settled = false
    /// Whether a part of a name has to be one of its words.
    private var isWhole = false
    /// Whether what is looked for is what is to be left out.
    private var isBut = false
    /// What “except” and “all but …” left out.
    private(set) var spared: Set<ID> = []
    /// Those of them that had been named.
    private(set) var omitted: Set<ID> = []
    /// Clips that a time named and that groups show here.
    private(set) var inside: [(clip: Clip, groups: [Clip])] = []

    init(project: Project, comp: Comp, open: OpenState?, call: Call) { self.project = project; self.comp = comp; self.open = open; self.call = call }

    /// For what is about the video as one sees it: a time that names a clip in a group is then the moment at which the group shows that clip.
    func here() -> Finder { settled = true; return self }

    // MARK: Clips

    /// The clips an argument names, in the order given. With `strict` a name that fits several clips is an error instead of all of them.
    func clips(_ arg: String = "clip", strict: Bool = false) throws -> [Clip] {
        guard let j = call[arg] else { throw CommandError("Say which clip. \(roster())") }
        let all = try clips(j, strict: strict)
        return try arg == "clip" ? call["except"].map { try less(all, $0, of: j) } ?? all : all
    }

    /// Clips without some of them. A title of which one part is to stay stays whole, and a picture keeps the sound that is linked to it, unless that was
    /// named itself.
    private func less(_ all: [Clip], _ but: JSON, of j: JSON) throws -> [Clip] {
        isBut = true
        defer { isBut = false }
        let list = try parts(but), edges = list.compactMap { w in edge(w, of: all).map { (word: w, clip: $0) } }, rest = list.filter { w in !edges.contains { $0.word == w } }
        let some = Titles.whole(try edges.map(\.clip) + (edges.isEmpty ? clips(but) : rest.isEmpty ? [] : clips(.list(rest))), comp), links = Set(some.compactMap(\.link)), said = Set(j.string().components(separatedBy: CharacterSet.alphanumerics.inverted))
        let along = all.filter { k in k.link.map(links.contains) ?? false && !some.contains { $0.id == k.id } && !said.contains(k.id) }
        let stay = Set((some + along).map(\.id)), left = all.filter { !stay.contains($0.id) }
        if left.isEmpty { throw CommandError("Nothing was changed: \(Finder.some(all)) \(all.count == 1 ? "is" : "are") all that was named, and \(all.count == 1 ? "it is" : "they are") to be left out.") }
        if !along.isEmpty { call.warn("\(Finder.some(along)) \(along.count == 1 ? "is" : "are") linked to what is left out, so \(along.count == 1 ? "it was" : "they were") left out, too.") }
        for (w, k) in edges where look(w).clips.map(\.id) != [k.id] { call.warn("“\(w)” was read as \(Titles.some(Titles.whole([k], comp), comp, 4).text), the \(w.lowercased().contains("first") ? "first" : "last") one of these clips.") }
        if left.count == all.count { call.warn("\(Finder.some(some, 4)) \(some.count == 1 ? "isn't" : "aren't") among the clips that were named, so nothing was left out.") }
        spared.formUnion(stay)
        omitted.formUnion(stay.intersection(all.map(\.id)))
        return left
    }

    /// "last" beside clips that are named is the last one of those: on the main lane, else the one that starts last. Alone it is the clip that was made
    /// last, which can be a song. (Where clips are deleted that is asked.)
    private func edge(_ w: String, of all: [Clip]) -> Clip? {
        // (A text can be called “The Last One”.)
        let k = Easing.key(w), isName = !["first", "last"].contains(k) && comp.clips.contains { [$0.name, $0.says].map(Easing.key).contains(k) }
        guard call.op.name != "delete_clips", Finder.isEdge(w), !isName else { return nil }
        let main = all.filter { $0.lane == 0 && !Timeline.isGap($0) }, row = (main.isEmpty ? all : main).sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
        return w.lowercased().contains("first") ? row.first : row.last
    }

    private static func isEdge(_ w: String) -> Bool { w.range(of: #"^\s*(the\s+)?(very\s+)?(last|first)([\s_-]*(one|clip))?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil }
    /// What is named, one by one. (“The first one and the last one” are two.)
    private func parts(_ j: JSON) throws -> [String] {
        try words(j).flatMap { s -> [String] in let l = Finder.apart(s); return l.count > 1 && l.allSatisfy(Finder.isEdge) && look(s).clips.isEmpty ? l : [s] }
    }

    /// "all but c2", "everything except the music": what is named, and what of it is left out. Something is only left out of several clips: a title can
    /// well be called “Not Without You”.
    private func parted(_ j: JSON) -> (all: String, but: String)? {
        let s = j.text ?? (j.strings ?? []).joined(separator: ", ")
        guard s.utf8.count < 400, let r = s.range(of: #"[\s,]+(but not|but|except for|except|excluding|besides|without|other than|apart from|not)[\s,:]+"#, options: [.regularExpression, .caseInsensitive]), r.lowerBound > s.startIndex, r.upperBound < s.endIndex else { return nil }
        let all = String(s[..<r.lowerBound]), but = String(s[r.upperBound...]), was = (comp, settled)
        defer { (comp, settled) = was }
        // ("all but one" doesn't say which.)
        guard Easing.key(but) != "one", look(s).clips.isEmpty, let l = try? words(.string(all)), !l.isEmpty, l.allSatisfy({ Stretch.isID($0) || look($0).group }) else { return nil }
        return (all, but)
    }

    /// What a word stands for, without going there: a question doesn't decide in which composition a command works.
    private func look(_ w: String, whole: Bool = false) -> (clips: [Clip], group: Bool) {
        let was = (comp, settled, isWhole)
        defer { (comp, settled, isWhole) = was }
        isWhole = whole
        return (try? find(w)) ?? ([], false)
    }

    func clip(_ arg: String = "clip") throws -> Clip {
        guard let j = call[arg] else { throw CommandError("Say which clip. \(roster())") }
        return try clip(j)
    }

    func clip(_ j: JSON) throws -> Clip {
        let all = try clips(j, strict: true)
        // Of a title that is named as a whole its main line.
        if all.count > 1, case let t = Titles.parts(all[0].id, comp), all.allSatisfy({ x in t.contains { $0.id == x.id } }), let main = Titles.main(t) { return main }
        guard all.count == 1 else { throw CommandError("This works on one clip at a time, and \(Read.quoted(j)) is \(all.count): \(Finder.some(all)). Name one of them.") }
        return all[0]
    }

    func clips(_ j: JSON, strict: Bool = false) throws -> [Clip] {
        var out: [Clip] = [], seen: Set<ID> = []
        if let w = parted(j) { return try less(clips(.string(w.all), strict: strict), .string(w.but), of: .string(w.all)) }
        var named = try parts(j)
        // Who has found nothing to change doesn't mean everything.
        guard !named.isEmpty else { throw CommandError("\(Read.quoted(j)) names no clip. \(roster())") }
        // "all, lane 1": more than all there isn't. (But what isn't there may have been what is to stay.)
        if let all = named.first(where: { Easing.key($0) == "all" }) {
            if let odd = named.first(where: { "-!".contains($0.prefix(1)) || look($0).clips.isEmpty }) { throw CommandError(missing(odd)) }
            named = [all]
        }
        // Beside others “last” is the last one of the video, or beside sounds the last of those, and not a song that was made after it.
        let ends = named.count > 1 ? named.filter(Finder.isEdge) : [], others = ends.isEmpty ? [] : named.filter { !ends.contains($0) }.flatMap { look($0).clips }, isHeard = !others.isEmpty && others.allSatisfy { $0.kind == .audio }
        for w in named {
            let isLast = w.lowercased().contains("last"), end = ends.contains(w) ? edge(w, of: comp.clips.filter { !Carrier.isOne($0) && (!isHeard || !isLast || $0.kind == .audio) }) : nil
            if isLast, let end, let new = look(w).clips.first, new.id != end.id { call.warn("“\(w)” was read as \(end.label), \(isHeard ? "the last sound" : end.lane == 0 ? "the last one on the main lane" : "which starts last"). \(new.label) was made last.") }
            let r = try end.map { (clips: [$0], group: false) } ?? find(w)
            if r.clips.isEmpty { throw CommandError(missing(w)) }
            if r.clips.count == 1 { try behind(w, r.clips[0]) }
            // Whatever is named next is in the same place, or it isn't what was meant.
            settled = true
            if r.clips.count > 1 && !r.group {
                let list = r.clips.prefix(12).map { "\($0.id) at \(Show.time($0.start))" }.joined(separator: ", ")
                let all = call.op.name == "delete_clips" ? " For all of them: \(call.again(["clip": .string(named.flatMap { $0 == w ? r.clips.map(\.id) : [$0] }.joined(separator: ", "))]))." : ""
                if strict { throw CommandError("“\(w)” fits \(r.clips.count) clips: \(list). Use the id of the one you mean.\(all)") }
                // (It is there in an answer that refuses the call as well.)
                call.warn("“\(w)” fits \(r.clips.count) clips (\(list)); \(isBut ? "all of them stayed as they were" : "it was read as all of them"). Use ids to pick.")
            }
            for c in r.clips where seen.insert(c.id).inserted { out.append(c) }
        }
        return out
    }

    /// The clips that are to stay as they are, if any. (All of their title and the sound that is linked to them stay with them: see `Timeline.kept`.)
    func kept() throws -> Set<ID> {
        guard let j = call["keep"], j != .array([]) else { return [] }
        isBut = true
        defer { isBut = false }
        let own = comp, told = call.warnings
        do { return Set(try clips(j).map(\.id)) } catch {
            // (Of a group nothing can stay by itself, so all that shows it here does.)
            call.hush(to: told)
            (comp, settled) = (own, false)
            defer { (comp, settled) = (own, true) }
            return Set(try words(j).flatMap { w -> [ID] in
                (comp, settled) = (own, false)
                let l = try clips(.string(w))
                if comp.id == own.id { return l.map(\.id) }
                let groups = l.flatMap { k in shown(k.start, k.end, of: comp.id, in: own).flatMap(\.groups) }.reduce(into: [Clip]()) { a, g in if !a.contains(where: { $0.id == g.id }) { a.append(g) } }
                if groups.isEmpty { throw error }
                call.onceDone("\(Finder.some(l)) \(l.count == 1 ? "is" : "are") in \(Finder.some(groups)), so all of \(groups.count == 1 ? "\(groups[0].id) stays" : "them stay").")
                return groups.map(\.id)
            })
        }
    }

    /// Clips that can be changed: people lock what is finished.
    func editable(_ arg: String = "clip", strict: Bool = false) throws -> [Clip] { try unlocked(try clips(arg, strict: strict)) }
    func editable(one arg: String) throws -> Clip { try unlocked([try clip(arg)])[0] }

    func unlocked(_ list: [Clip]) throws -> [Clip] {
        let free = list.filter { !comp.isLocked($0) }
        if free.count == list.count { return list }
        let shut = list.filter { c in !free.contains { $0.id == c.id } }
        let what = shut.allSatisfy { comp.lane($0.lane).locked } ? "on a locked lane" : "locked"
        if free.isEmpty { throw CommandError("\(Finder.some(shut)) \(shut.count == 1 ? "is" : "are") \(what), to keep \(shut.count == 1 ? "it" : "them") from being changed. Unlock with \(unlock(shut)), if that is wanted.") }
        // (On the main lane it can move nevertheless, when what comes before it gets shorter.)
        call.warn("\(Finder.some(shut)) \(shut.count == 1 ? "is" : "are") \(what), so \(shut.count == 1 ? "it was" : "they were") left out.")
        return free
    }

    /// The calls that unlock clips. On a locked lane it is the lane.
    func unlock(_ shut: [Clip]) -> String {
        // (“The title” is locked with all of its clips.)
        let isTitle = ["title", "thetitle"].contains { Easing.key(call["clip"]?.text ?? "").hasPrefix($0) }, all = Set((isTitle ? Titles.whole(shut, comp) : shut).map(\.id))
        let own = isTitle ? comp.clips.filter { $0.locked && all.contains($0.id) } : shut.filter(\.locked), lanes = Set(shut.map(\.lane).filter { comp.lane($0).locked }).sorted()
        return ((own.isEmpty ? [] : [Show.call("set", ["clip": .string(own.map(\.id).joined(separator: ", ")), "set": ["locked": false]])]) + lanes.map { Finder.unlock($0, comp, project) }).joined(separator: " and ")
    }
    static func unlock(_ lane: Int, _ c: Comp, _ p: Project) -> String {
        Show.call("set_lane", .object((["lane": .num(lane), "locked": false, "comp": c.id == p.main ? nil : .string(c.id)] as [String: JSON?]).compactMapValues { $0 }))
    }

    /// A call about times of the composition that the clips are in. Without “comp” those of a group would be taken for times of the whole video, and that
    /// would be cut in its place.
    func offer(_ op: String, _ args: [String: JSON]) -> String { Self.offer(op, args, comp, project) }
    static func offer(_ op: String, _ args: [String: JSON], _ c: Comp, _ p: Project) -> String { Show.call(op, .object(args.merging(["comp": c.id == p.main ? .null : .string(c.id)]) { a, _ in a })) }
    /// What such a call is about.
    func whole(_ video: String = "the video") -> String { comp.id == project.main ? video : "“\(comp.name)”" }

    /// A lane that is locked takes nothing new.
    static func open(_ lane: Int, _ c: Comp, _ p: Project, else other: String = "") throws {
        if c.lane(lane).locked { throw CommandError("\(Show.big(Show.lane(lane))) is locked, so nothing can be put there. To unlock it: \(unlock(lane, c, p)).\(other)") }
    }

    private func words(_ j: JSON) throws -> [String] {
        switch j {
        case .array(let a): return try a.flatMap { try words($0) }
        case .object: return j.field("id", "clip", "clip_id", "name").flatMap(\.text).map { [$0] } ?? []
        default:
            var s = (j.text ?? "").trimmingCharacters(in: .whitespaces)
            // ("from c5" alone can mean everything behind it, too.)
            s = s.replacingOccurrences(of: #"^((both|only|just|((the )?clips?[\s_]?)?ids?|(the )?clips?)[\s:=]+(?=[cC]\d+\b)|(from|between)\s+(?=[cC]\d+\s*(→|[-–=]+>|-|–|to|and)\s*[cC]\d+))"#, with: "", options: [.regularExpression, .caseInsensitive])
            s = s.replacingOccurrences(of: #"^[#@]?([cC]\d+)[.!?:]?$"#, with: "$1", options: .regularExpression)
            // "coast (c2)"
            if let r = s.range(of: #"\s*\([cC]\d+\)$"#, options: .regularExpression), let c = headed(String(s[r]).trimmingCharacters(in: CharacterSet(charactersIn: " ()"))), Easing.key(String(s[..<r.lowerBound])) == Easing.key(c.name) { return [c.id] }
            if let l = try sounding(s) ?? labels(s) { return l }
            // A line of an outline: "title c2–c5 1–4 s on lanes 1 to 4: …".
            if let r = s.range(of: #"^(the )?title [cC]\d+(–[cC]\d+|(, [cC]\d+)* and [cC]\d+)?(?= |:|$)"#, options: [.regularExpression, .caseInsensitive]) { s = String(s[r]).replacingOccurrences(of: "^(the )?title ", with: "", options: [.regularExpression, .caseInsensitive]) }
            // "c1 c2", "c1, c2 and c3", "c1-c4": ids can't be anything else.
            let parts = s.split(whereSeparator: { " ,&+;".contains($0) }).map(String.init).filter { $0.lowercased() != "and" }
            func isID(_ w: String) -> Bool { w.range(of: #"^[cC]\d+$"#, options: .regularExpression) != nil }
            if parts.count > 1, parts.allSatisfy(isID) { return parts }
            // (A whole page of text is no name of anything.)
            if s.utf8.count > 8000 { return [s] }
            // "c5 → c6 at 6 s" is how a cut is written in answers.
            if s.range(of: #"^[cC]\d+(\b[^→>]*(→|[-–=]+>)\s*[cC]\d+\b[^→>]*|(\s*[“"][^”"]*[”"])?\s*(-|–|into|to|through|\.\.+)\s*[cC]\d+(\s+at\s+[\d:.]+(\s*s)?|\s*[“"][^”"]*[”"])?)$"#, options: .regularExpression) != nil {
                let ends = s.components(separatedBy: CharacterSet.alphanumerics.inverted).flatMap { $0.components(separatedBy: "to") }.filter(isID)
                if ends.count == 2, let a = try byID(ends[0]), let b = try byID(ends[1]) {
                    if call.op.name == "delete_clips", s.range(of: "→|>|into", options: .regularExpression) != nil { throw CommandError("“\(s)” is the cut between two clips. To take its transition off: \(Show.call("remove_transition", ["clip": .string("\(a.id), \(b.id)")])). To delete both clips: \(call.again(["clip": .string("\(a.id), \(b.id)")])).") }
                    if a.lane == b.lane { return Timeline.lane(a.lane, of: comp).filter { $0.start >= min(a.start, b.start) && $0.start <= max(a.start, b.start) }.map(\.id) }
                    // On several lanes, like the clips of a title, only their numbers have an order.
                    let n = [number(a.id), number(b.id)].sorted()
                    return comp.clips.filter { number($0.id) >= n[0] && number($0.id) <= n[1] }.sorted { number($0.id) < number($1.id) }.map(\.id)
                }
            }
            // (“c5 “Hello”, white”: what is no clip tells of the one before it.)
            if headed(s) != nil { return [s] }
            // A name can have a comma in it, or an “and”.
            let and = s.range(of: #"\s(and|&|\+)\s"#, options: [.regularExpression, .caseInsensitive])
            if !s.contains(","), and == nil { return s.isEmpty ? [] : [s] }
            if !look(s).clips.isEmpty { return [s] }
            // “Salt & Pepper” is the clip “Salt and Pepper”.
            func bare(_ s: String) -> String { Easing.key(s.replacingOccurrences(of: #"\s(and|&|\+)\s"#, with: " ", options: [.regularExpression, .caseInsensitive])) }
            if let same = comp.clips.first(where: { bare($0.name) == bare(s) }) { return [same.name] }
            if s.contains(",") { return try s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.flatMap { try words(.string($0.replacingOccurrences(of: "^and\\s+", with: "", options: .regularExpression))) } }
            // (One splits off the next, which would go too deep for a long row. So those are looked up one by one.)
            if let row = row(s) { return row.isEmpty ? [s] : try row.flatMap { try words(.string($0)) } }
            // (Each part has to be there, and not only as a piece of a word. Else it is one name that isn't.)
            let was = (comp, settled), l = and.map { [String(s[..<$0.lowerBound]), String(s[$0.upperBound...])] } ?? [], sides = l.compactMap { try? words(.string($0)) }
            (comp, settled) = was
            return sides.count == 2 && sides.allSatisfy({ x in !x.isEmpty && x.allSatisfy { !look($0, whole: true).clips.isEmpty } }) ? try l.flatMap { try words(.string($0)) } : [s]
        }
    }

    /// More than nine names with an “and” between them, each with the most words that make a name: “Salt and Pepper” is one. None where one of them isn't there.
    private func row(_ s: String) -> [String]? {
        var ends: [Range<String.Index>] = [], from = s.startIndex
        while let r = s.range(of: #"\s(and|&|\+)\s"#, options: [.regularExpression, .caseInsensitive], range: from..<s.endIndex) { ends.append(r); from = r.upperBound }
        guard ends.count > 8 else { return nil }
        let first = [s.startIndex] + ends.map(\.upperBound), last = ends.map(\.lowerBound) + [s.endIndex]
        var out: [String] = [], i = 0
        while i < first.count {
            guard let n = (i..<min(i + 4, first.count)).reversed().first(where: { !look(String(s[first[i]..<last[$0]]), whole: true).clips.isEmpty }) else { return [] }
            out.append(String(s[first[i]..<last[n]]))
            i = n + 1
        }
        return out
    }

    /// "c5 “Hello” and the title c9–c12 “Ada”": clips as answers write them, each with its id. In “c5 and the song” there are two as well.
    private func labels(_ s: String) throws -> [String]? {
        func isOne(_ w: String) -> Bool { headed(w) != nil || w.range(of: #"^(the )?title [cC]\d+|\([cC]\d+\)$"#, options: [.regularExpression, .caseInsensitive]) != nil }
        guard isOne(s) else { return nil }
        // (A name can have an “and” in it. What a line of an outline tells of a clip is no other clip.)
        let bare = comp.clips.reduce(s) { t, k in Finder.apart(k.name).count > 1 ? t.replacingOccurrences(of: k.name, with: " ", options: .caseInsensitive) : t }
        let all = Finder.apart(bare), isLine = s.range(of: #"\d:\d\d|\|"#, options: .regularExpression) != nil
        guard all.count > 1, all.allSatisfy(isOne) || !isLine && (Stretch.isID(all[0]) || all.allSatisfy({ isOne($0) || !look($0, whole: true).clips.isEmpty })) else { return nil }
        return try all.flatMap { try words(.string($0)) }
    }

    /// "c2 and its audio": a clip with its own sound, which can be on another lane. “c2 and the audio” can mean every sound as well.
    private func sounding(_ s: String) throws -> [String]? {
        // "c2's audio", "the sound of c2". (Where clips are deleted that is told before.)
        if s.range(of: #"^((the )?(audio|sound)( track)? (of|from|in|on) [cC]\d+|[cC]\d+(['’]s)? (audio|sound)( track)?)$"#, options: [.regularExpression, .caseInsensitive]) != nil, let r = s.range(of: #"[cC]\d+"#, options: .regularExpression), let c = headed(String(s[r])), c.kind == .video || c.kind == .comp {
            let own = comp.clips.filter { $0.kind == .audio && $0.link != nil && $0.link == c.link }
            return own.isEmpty ? [c.id] : own.map(\.id)
        }
        guard let r = s.range(of: #"\s+(and|with|including|plus|&|\+)(\s+(its|the|own|linked))*\s+(audio|sound)$"#, options: [.regularExpression, .caseInsensitive]), Finder.apart(String(s[..<r.lowerBound])).count == 1, let c = headed(s), c.kind == .video || c.kind == .comp else { return nil }
        let all = comp.clips.filter { $0.kind == .audio }, own = all.filter { $0.link != nil && $0.link == c.link }, with = ([c] + own).map(\.id)
        if own.count == all.count || !Set(Op.words(String(s[r]))).isDisjoint(with: ["its", "own", "linked", "with", "including"]) { return with }
        guard call.op.takesAway, !own.isEmpty || !c.muted && project.item(c.media)?.hasAudio ?? false else { return nil }
        throw CommandError("“\(s)” can mean \(c.label) with its own sound or with every sound. For its own: \(call.again(["clip": .string(with.joined(separator: ", "))])). For every sound: \(call.again(["clip": .string(([c] + all).map(\.id).joined(separator: ", "))])).")
    }

    /// The clip whose id a text begins with.
    private func headed(_ s: String) -> Clip? {
        s.range(of: #"^[cC]\d+(?![\w-])"#, options: .regularExpression).flatMap { r in let id = s[r].lowercased(); return comp.clip(id) ?? project.comps.lazy.compactMap { $0.clip(id) }.first }
    }

    /// A text at its commas and at every “and”. What stands between quotation marks or brackets is one thing.
    private static func apart(_ s: String) -> [String] {
        let own = Array(s), ends: [Character: Character] = ["“": "”", "\"": "\"", "(": ")", "[": "]", "{": "}"]
        var bare = own, end: Character?
        for (i, c) in own.enumerated() {
            if let z = end { bare[i] = "_"; if c == z { end = nil } } else if let z = ends[c] { bare[i] = "_"; end = z }
        }
        let all = String(bare)
        var out: [String] = [], from = 0, seek = all.startIndex
        while let r = all.range(of: #"\s*[,;/|&+\n、，；]\s*((and|und|et)\s+)?|\s+(and|und|et|y|e|en|og|och|i|и|plus|then)\s+"#, options: [.regularExpression, .caseInsensitive], range: seek..<all.endIndex) {
            out.append(String(own[from..<all.distance(from: all.startIndex, to: r.lowerBound)]))
            (from, seek) = (all.distance(from: all.startIndex, to: r.upperBound), r.upperBound)
        }
        return (out + [String(own[from...])]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// What stands behind an id is the name of the clip, or what a line of an outline tells of it. “c5 or c6” and “c5 World” name another one there, and
    /// “c2 from 1 to 3” is only a part of it.
    private func behind(_ word: String, _ c: Clip) throws {
        guard let r = word.range(of: #"^\s*[cC]\d+(?=[\s:(“"])"#, options: .regularExpression), case let rest = String(word[r.upperBound...]), case let k = Easing.key(rest), !k.isEmpty, Easing.key(word) != Easing.key(c.name) else { return }
        let own = [c.name, c.says].map(Easing.key).filter { !$0.isEmpty }, w = Op.words(rest), bare = Easing.key(rest.replacingOccurrences(of: #"^[\s:(]*(and|or|the)\s"#, with: "", options: [.regularExpression, .caseInsensitive]))
        // (“c5, not c6” and “c5 over c2” are c5, and so is a line of an outline that tells in brackets where it comes from.)
        let plain = rest.replacingOccurrences(of: #"\[[^\]]*\]|\{[^}]*\}|<[^>]*>|“[^”]*”|"[^"]*"|\b(on|over|above|under|below|behind|before|after|beside|next to|on top of|in front of|from) (the )?(clip )?[cC]\d+\b"#, with: " ", options: [.regularExpression, .caseInsensitive]), ids = Op.words(plain)
        let isNot = plain.range(of: #"^[\s:(,]*(but not|not|without|except|instead of|rather than)\s"#, options: [.regularExpression, .caseInsensitive]) != nil
        if let other = own.contains(bare) ? nil : comp.clips.first(where: { $0.id != c.id && Easing.key($0.name) == bare }) ?? (isNot ? nil : comp.clips.first { $0.id != c.id && ids.contains($0.id) }) {
            guard call.op.takesAway else { return call.warn("“\(word)” was read as \(c.label).") }
            throw CommandError("“\(word)” names \(c.label) and \(other.label). For the first one: \(call.again(["clip": .string(c.id)])). For both: \(call.again(["clip": .string("\(c.id), \(other.id)")])).")
        }
        if isNot || own.contains(where: { $0.count > 2 ? k.contains($0) : w.contains($0) }) || own.contains(where: { k.count > 2 && $0.hasPrefix(k) }) { return }
        // (“c5 text” and “c5 at 1 s” are the same clip.)
        let isSame = w.allSatisfy { ["clip", "layer", "the", "at", "on", "lane", "from", "to", "s", "sec", "seconds"].contains($0) || Finder.kinds[$0] == c.kind || $0 == c.what || $0.allSatisfy(\.isNumber) }
            && owns(Finder.times(rest), c).all
        if !isSame { call.warn("“\(word)” was read as \(c.label).") }
    }

    /// Whether numbers behind an id only say of the clip where it is, and whether both its ends are among them.
    func owns(_ times: [String], _ c: Clip) -> (all: Bool, ends: Bool) {
        let t = times.map { TimeText.read(.string($0), rate: comp.rate, length: comp.duration) ?? -1 }
        func has(_ x: Double) -> Bool { t.contains { abs($0 - x) < 0.01 } }
        return (t.allSatisfy { x in [c.start, c.end, c.duration, Double(abs(c.lane))].contains { abs($0 - x) < 0.01 } }, has(c.start) && has(c.end))
    }

    /// "c2 audio, c4 audio": the texts in one that begin with the id of a clip each.
    func each(_ s: String) -> [String] { let l = Finder.apart(s); return l.allSatisfy { headed($0) != nil } ? l : [s] }

    /// The times and numbers in a text: "0:01.00–0:04.00", "1 to 3". (The number of an id is none.)
    static func times(_ s: String) -> [String] {
        var out: [String] = [], from = s.startIndex
        while let r = s.range(of: #"(?<![\w.])(\d+:\d\d(\.\d+)?|\d+(\.\d+)?)"#, options: .regularExpression, range: from..<s.endIndex) { out.append(String(s[r])); from = r.upperBound }
        return out
    }

    private static let kinds: [String: ClipKind] = [
        "video": .video, "image": .image, "photo": .image, "picture": .image, "audio": .audio, "sound": .audio, "music": .audio, "song": .audio, "text": .text, "title": .text, "shape": .shape,
        "solid": .solid, "adjustment": .adjustment, "adjustmentlayer": .adjustment, "comp": .comp, "composition": .comp, "group": .comp, "null": .null,
    ]

    /// Whether a word is a kind of clip: "text", "videos".
    static func isKind(_ w: String) -> Bool { kinds[w] != nil || w.hasSuffix("s") && kinds[String(w.dropLast())] != nil }

    /// "all texts", "every video", "text clips": the kind in it, in the plural when all of them are meant.
    private static func plain(_ k: String) -> String? {
        var w = k, many = false
        for p in ["allofthe", "allthe", "all", "everysingle", "every", "eachofthe", "each"] where w.hasPrefix(p) { (w, many) = (String(w.dropFirst(p.count)), true); break }
        let every = many
        for s in ["clip", "layer", "track", "element", "item", "object"] {
            if w.hasSuffix(s + "s") { (w, many) = (String(w.dropLast(s.count + 1)), true); break }
            if w.hasSuffix(s) { w = String(w.dropLast(s.count)); break }
        }
        if w == k { return nil }
        if w.isEmpty { return every ? "all" : nil }
        guard isKind(w) || ["caption", "captions", "subtitle", "subtitles", "overlay", "overlays", "generator", "generators"].contains(w) else { return nil }
        return many && !w.hasSuffix("s") ? w + "s" : w
    }

    static let newest: Set<String> = ["last", "newest", "latest", "lastclip", "it", "that"]

    /// What a word stands for. `group` is true when it means several clips by itself.
    private func find(_ word: String) throws -> (clips: [Clip], group: Bool) {
        if let c = try byID(word) { return ([c], false) }
        let k = Easing.key(word), clips = comp.clips.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
        if k.isEmpty { return ([], false) }
        switch k {
        case "all", "everything", "allclips", "every": return (clips, true)
        case "selected", "selection", "selectedclip", "selectedclips":
            guard let o = open else { throw CommandError("Nothing is selected: this project isn't open in the app. \(roster())") }
            guard !o.selection.isEmpty else { throw CommandError("Nothing is selected in the app. \(roster())") }
            if let c = project.comp(o.comp) { try enter(c) }
            return (o.selection.compactMap { comp.clip($0) }, true)
        case _ where Finder.newest.contains(k):
            let list = project.comps.flatMap(\.clips), real = list.filter { !Timeline.isGap($0) && !Carrier.isOne($0) }
            guard let c = (real.isEmpty ? list : real).max(by: { number($0.id) < number($1.id) }) else { return ([], false) }
            // The one that was made last needn't be the last one of the video, and only one of them is to go.
            if call.op.name == "delete_clips", k.hasPrefix("last"), let end = Timeline.lane(0, of: comp).last(where: { !Timeline.isGap($0) }), end.id != c.id {
                let isIt = [k, "the" + k].contains(Easing.key(call["clip"]?.text ?? ""))
                throw CommandError("“\(word)” can be \(c.label), which was made last, or \(end.label), the last one on the main lane. \(isIt ? "Send \(call.again(["clip": .string(c.id)])) or \(call.again(["clip": .string(end.id)]))." : "Use the id of the one that is meant.")")
            }
            if let home = project.comps.first(where: { $0.clip(c.id) != nil }) { try enter(home) }
            return ([c], false)
        case "first", "firstclip": return ((Timeline.lane(0, of: comp).first { !Timeline.isGap($0) } ?? clips.first).map { [$0] } ?? [], false)
        case "playhead", "current", "atplayhead":
            guard let t = open?.playhead else { break }
            return (clips.filter { $0.contains(t) && $0.kind.isVisual }.max { $0.lane < $1.lane }.map { [$0] } ?? [], false)
        default: break
        }
        // A clip that is really called “Main” or “Music” goes before what the word means otherwise. "texts" are all texts, unless one is called just that.
        // (In many designs the largest line is called “Title”, and the word means all of it.)
        let own = clips.filter { Easing.key($0.name) == k && (!k.hasSuffix("s") || $0.name == word) && (k != "title" || Titles.parts($0.id, comp).isEmpty) }
        if !own.isEmpty { return (own, false) }
        switch k {
        case "main", "mainlane", "maintrack", "primary", "storyline": return (Timeline.lane(0, of: comp), true)
        case "overlays", "above": return (clips.filter { $0.lane > 0 }, true)
        case "captions", "subtitles", "allcaptions", "caption", "subtitle": let m = clips.filter { $0.notes == Structure.note }; if !m.isEmpty { return (m, k.hasSuffix("s") || m.count == 1) }
        default: break
        }
        // "lane 1", "track -1", "lane:2"
        for w in ["lane", "track", "layer"] where k.hasPrefix(w) {
            let n = word.lowercased().drop { !$0.isNumber && $0 != "-" }
            if let i = Int(n.trimmingCharacters(in: .whitespaces)) {
                let m = Timeline.lane(i, of: comp)
                if m.isEmpty, !clips.isEmpty { throw CommandError("There is nothing on \(Show.lane(i)). \(lanes())") }
                return (m, true)
            }
        }
        // One title is one thing, whatever it is made of. Captions aren't meant by the word.
        func titles(_ clips: [Clip], _ c: Comp) -> (clips: [Clip], group: Bool)? {
            guard ["title", "titles", "thetitle", "maintitle"].contains(k) else { return nil }
            let all = clips.filter { $0.kind == .text && $0.notes != Structure.note }, made = all.filter { !Titles.parts($0.id, c).isEmpty }, m = made.isEmpty ? all : made
            return m.isEmpty ? nil : (m, k == "titles" || Titles.each(m, c).count == 1)
        }
        if let t = titles(clips, comp) { return t }
        if ["generator", "generators"].contains(k), case let m = clips.filter({ $0.what == "generator" }), !m.isEmpty { return (m, k == "generators" || m.count == 1) }
        // The sound of a video on a lane of its own is no music, and neither is a voice, where there is some.
        if ["music", "musics", "song", "songs"].contains(k), case let m = clips.filter({ $0.kind == .audio && project.item($0.media)?.isMusic ?? false }), !m.isEmpty { return (m, k != "song" || m.count == 1) }
        if let kind = Finder.kinds[k] { let m = clips.filter { $0.kind == kind }; if m.count == 1 { return (m, true) } else if !m.isEmpty { return (m, false) } }
        if k.hasSuffix("s"), let kind = Finder.kinds[String(k.dropLast())] { return (clips.filter { $0.kind == kind }, true) }
        if k == "music" || k == "sounds" { return (clips.filter { $0.kind == .audio }, true) }
        if let w = Finder.plain(k) { return try find(w) }
        // "3", "#3", "clip 3"; "0:03" is a time.
        if word.range(of: #"^\s*(clip)?[\s_#-]*\d+\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil, let n = Int(word.filter(\.isNumber)), let c = try byID("c\(n)") { return ([c], false) }
        // "e4" is an effect: the clip it is on. It can't be meant when clips are deleted.
        if word.range(of: #"^e\d+$"#, options: .regularExpression) != nil, let c = clips.first(where: { k in k.effects.contains { $0.id == word } }), let e = c.effects.first(where: { $0.id == word }) {
            if call.op.name == "delete_clips" {
                // (A moving picture without its generator is nothing.)
                let all = EffectRegistry.shared[e.type]?.kind == .generator && c.kind == .solid
                throw CommandError("\(word) is no clip but the effect “\(c.called(e))” on \(c.label). \(all ? "For the clip itself: \(Show.call("delete_clips", ["clip": .string(c.id)]))" : "To take it off: \(Show.call("remove_effect", ["clip": .string(c.id), "effect": .string(word)]))").")
            }
            call.warn("\(word) is no clip but the effect “\(c.called(e))” on \(c.label), so that clip was taken.")
            return ([c], false)
        }
        if let r = try beside(word, clips) { return r }
        // A line of an outline: the id comes first.
        if let head = word.split(whereSeparator: { " :“\"".contains($0) }).first, head.count < word.count, let c = try byID(String(head)) { return ([c], false) }
        let m = named(k, clips)
        if !m.isEmpty { return (m, false) }
        for c in project.comps where c.id != comp.id && !settled {
            let m = named(k, c.clips)
            if m.allSatisfy({ !Titles.parts($0.id, c).isEmpty }), let t = titles(c.clips, c) { try enter(c); return t }
            if !m.isEmpty { try enter(c); return (m, false) }
        }
        // "the coast", "my song", "background music"
        if let r = word.range(of: #"^\s*(the|my|our|this|background)\s+"#, options: [.regularExpression, .caseInsensitive]) { return try find(String(word[r.upperBound...])) }
        return ([], false)
    }

    /// “After c4”, “c4 onwards”, “from c4 on” and “everything before c6”: what stands beside a clip on its lane. Only c4 was deleted for “c4 onwards”.
    private func beside(_ word: String, _ clips: [Clip]) throws -> (clips: [Clip], group: Bool)? {
        func parts(_ pattern: String) -> [String]? {
            guard let x = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive), let m = x.firstMatch(in: word, range: NSRange(word.startIndex..., in: word)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: word).map { String(word[$0]) } ?? "" }
        }
        guard word.utf8.count < 200, named(Easing.key(word), clips).isEmpty else { return nil }
        let lead = #"^\s*(?:(?:all|everything|every|the|of|rest|clips?|others?)\s+)*"#
        let (side, one): (String, String)
        if let m = parts(lead + #"(after|behind|following|before|from|starting (?:at|from|with))\s+(.+?)(?:\s+(?:on|onwards?))?\s*$"#) { (side, one) = (m[0].lowercased(), m[1]) }
        else if let m = parts(#"^\s*(.+?)\s+(?:onwards?|and on|and later)\s*$"#) { (side, one) = ("from", m[0]) } else { return nil }
        let found = try find(one).clips
        guard found.count == 1, let k = found.first, k.kind != .null else { return nil }
        let row = Timeline.lane(k.lane, of: comp).filter { !Timeline.isGap($0) }, whole = Set([k.id] + Titles.parts(k.id, comp).map(\.id)), gap = comp.frame / 2
        let isBefore = side == "before", isWith = side.hasPrefix("from") || side.hasPrefix("starting")
        let list = row.filter { x in whole.contains(x.id) ? isWith && x.id == k.id : isBefore ? x.end <= k.start + gap : x.start >= k.end - gap }
        guard !list.isEmpty else { throw CommandError("There is nothing \(isBefore ? "before" : "after") \(k.label) on \(Show.lane(k.lane)).") }
        call.warn("“\(word)” was read as \(Finder.some(list)), \(isBefore ? "before it" : isWith ? "from there to the end" : "after it") on \(Show.lane(k.lane)).")
        return (list, true)
    }

    private func named(_ k: String, _ list: [Clip]) -> [Clip] {
        func bare(_ s: String) -> String { Easing.key((s as NSString).deletingPathExtension) }
        let exact = list.filter { Easing.key($0.name) == k || bare($0.name) == k || $0.media == k }
        if !exact.isEmpty { return exact }
        let items = Set(project.media.filter { Easing.key($0.id) == k || Easing.key($0.name) == k || bare($0.name) == k || Finder.file($0) == k }.map(\.id))
        let used = list.filter { $0.media.map(items.contains) ?? false }
        if !used.isEmpty { return used }
        return list.filter { c in k.count > 1 && [c.name, c.props["text"]?.value.text ?? ""].contains { holds($0, k) } }
    }

    /// Whether a name has this in it. For what is deleted a word of it has to begin like that at least: “end” isn't “Weekend”.
    private func holds(_ name: String, _ k: String) -> Bool {
        guard Easing.key(name).contains(k) else { return false }
        return !isWhole && !call.op.takesAway && k.count > 3 || Finder.begins(name, k) { [isWhole] in !isWhole || $0.allSatisfy(\.isNumber) }
    }

    /// Whether a word of a name begins like that: “a2”, the name of a text that is gone, isn't “zebra25”. `rest`: what may follow.
    private static func begins(_ name: String, _ k: String, _ rest: (Substring) -> Bool = { _ in true }) -> Bool {
        let w = Op.words(name)
        return w.indices.contains { i in
            var s = ""
            for x in w[i...] where s.count < k.count { s += x }
            return s.hasPrefix(k) && rest(s.dropFirst(k.count))
        }
    }

    /// The name of an item's file with its ending. Items are called without it, but it is what people see in a folder.
    static func file(_ m: MediaItem) -> String { Easing.key((m.place as NSString).lastPathComponent) }

    private func byID(_ s: String) throws -> Clip? {
        if let c = comp.clip(s) ?? comp.clip(s.lowercased()) { return c }
        guard let c = project.comps.first(where: { $0.clip(s) != nil }) else { return nil }
        try enter(c)
        return comp.clip(s)
    }

    /// Clips found so far decide which composition a command works in.
    private func enter(_ c: Comp) throws {
        if c.id == comp.id { return }
        if settled { throw CommandError("These clips are in different compositions (“\(comp.name)” and “\(c.name)”). Change them one composition at a time.") }
        comp = c
        settled = true
    }

    private func number(_ id: ID) -> Int { Int(id.drop { !$0.isNumber }) ?? -1 }

    /// "c5", "c5, c6", ["c5", "c6"]: clips by their ids, and nothing else.
    static func ids(_ j: JSON?) -> [ID]? { (j.map(Call.unpacked)?.strings).flatMap { l in !l.isEmpty && l.allSatisfy { $0.range(of: #"^[cC]\d+$"#, options: .regularExpression) != nil } ? l : nil } }

    /// Whether an argument that a command doesn't have names a clip, for what is put over it.
    static func isClip(_ arg: String) -> Bool { ["clip", "over", "on", "clipid", "above", "ontopof", "during", "target", "targetclip", "overclip", "onclip"].contains(Easing.key(arg)) }

    /// "texts" is no name: there are just none of them.
    func none(_ w: String) -> String? {
        let k = Easing.key(w), one = k.hasSuffix("s") ? String(k.dropLast()) : k, made = ["generator", "caption", "subtitle"].contains(one)
        guard made || Finder.kinds[one] != nil, (try? find(w))?.clips.isEmpty ?? true else { return nil }
        return Finder.kinds[one] == .audio ? "There is no clip on the timeline that is only a sound." : "There are no \(one == "adjustmentlayer" ? "adjustment layer" : one == "null" ? "null object" : one)s on the timeline."
    }

    /// A file of the project that no clip shows, by its name.
    func idle(_ w: String) -> MediaItem? {
        guard (try? find(w))?.clips.isEmpty ?? false, case let m = item(w), m.count == 1, !project.comps.contains(where: { $0.clips.contains { $0.media == m[0].id } }) else { return nil }
        return m[0]
    }

    /// Whether a name fits nothing at all: no clip, no kind or lane, and no file.
    func isUnknown(_ w: String) -> Bool { none(w) == nil && item(w).isEmpty && ((try? find(w))?.clips.isEmpty ?? false) }

    private func missing(_ w: String) -> String {
        let all = comp.clips
        if settled, let c = project.comps.first(where: { c in c.id != comp.id && !named(Easing.key(w), c.clips).isEmpty }) { return "These clips are in different compositions (“\(comp.name)” and “\(c.name)”). Change them one composition at a time." }
        if !all.isEmpty, let n = none(w) { return "\(n) \(roster())" }
        if all.isEmpty { return "There is no clip “\(w)”: \(comp.id == project.main ? "the timeline" : "“\(comp.name)”") is empty. Put something on it first with add_clip or add_text." }
        // "0:03", "3 s": what is there then.
        if w.range(of: #"^(\d+:\d\d(\.\d+)?|\d+(\.\d+)? ?s(ec|econds?)?)$"#, options: .regularExpression) != nil, let t = TimeText.read(.string(w), rate: comp.rate, length: comp.duration) {
            let then = all.filter { $0.contains(t) }
            return "“\(w)” is a time, not a clip. \(then.isEmpty ? "Nothing shows then." : "Then \(then.count == 1 ? "there is" : "there are") \(Finder.some(then)).") \(roster())"
        }
        // "m10": a file that isn't on the timeline yet.
        // (Also by its name, and as "c10": ids count everything in a project, so there is no clip of that number then.)
        let number = w.range(of: #"^[cC]\d+$"#, options: .regularExpression) != nil ? "m" + w.dropFirst() : w.lowercased()
        if let m = project.media.first(where: { $0.id == number || Easing.key($0.name) == Easing.key(w) }), !all.contains(where: { $0.media == m.id }) {
            if call.op.takesAway { return "There is no clip “\(w)”: \(m.label) is a file of the project, and no clip shows it. \(roster())" }
            let at = call.op.name == "move" ? call["to"] : call["at"]
            return "\(m.id == w.lowercased() ? "" : "There is no clip “\(w)”, but a file: ")\(m.label) is \(m.id == w.lowercased() ? "a file of the project that no clip shows yet" : "in the project and not on the timeline"). To put it there: \(Show.call("add_clip", .object((["media": .string(m.id), "at": at] as [String: JSON?]).compactMapValues { $0 }))). \(roster())"
        }
        if w.lowercased() != number, let m = project.media.first(where: { $0.id == number }), case let shown = all.filter({ $0.media == m.id }), !shown.isEmpty {
            return "There is no clip “\(w)”. The file \(m.label) is on the timeline as \(Self.some(shown, 4)). \(roster())"
        }
        let near = Words.near(w, all.map(\.name) + all.map(\.id)).flatMap { n in all.first { $0.name == n || $0.id == n } }
        // Ids count everything in a project; "c2" is often meant to be the second clip.
        let main = Timeline.lane(0, of: comp), n = w.range(of: #"^c(lip)?[ _-]?\d+$"#, options: [.regularExpression, .caseInsensitive]) == nil ? nil : Int(w.filter(\.isNumber)), nth = n.flatMap { (1...max(1, main.count)).contains($0) && !main.isEmpty ? main[$0 - 1] : nil }
        return "There is no clip “\(w)”.\(near.map { " Did you mean \($0.label)?" } ?? "")\(nth.map { " Clip \(n ?? 0) of the main lane is \($0.label)." } ?? "") \(roster())"
    }

    func roster() -> String {
        // (What the steps of a batch made is gone when one of them fails.)
        let all = comp.clips.filter { !Carrier.isOne($0) }.sorted { $0.start < $1.start }, lasting = call.draft?.lasting(project.id), old = all.filter { lasting?.contains($0.id) ?? true }, new = all.filter { !(lasting?.contains($0.id) ?? true) }
        if all.isEmpty { return "The timeline is empty: add something with add_clip or add_text." }
        return "\(old.isEmpty ? "" : "Clips: \(Finder.some(old)). ")\(new.isEmpty ? "" : "\(Finder.some(new)) \(new.count == 1 ? "is" : "are") only there once the whole batch works. ")Lanes (\"lane 1\"), kinds (\"texts\") and \"all\" work too."
    }

    /// What lies where: "On the main lane: c1 “beach”, c2 “walk”; on lane 1: c5 “Hello”."
    private func lanes() -> String {
        let all = Set(comp.clips.map(\.lane)).sorted { ($0 == 0 ? 0 : 1, $0) < ($1 == 0 ? 0 : 1, $1) }
        return "On " + all.prefix(6).map { "\(Show.lane($0)): \(Finder.some(Timeline.lane($0, of: comp), 8))" }.joined(separator: "; on ") + "."
    }

    /// "c1 “beach.mov”, c2 “walk.mov” and 9 more"
    static func some(_ list: [Clip], _ limit: Int = 14) -> String {
        list.count > limit ? list.prefix(limit - 1).map(\.label).joined(separator: ", ") + " and \(list.count - limit + 1) more" : Read.list(list.map(\.label))
    }

    // MARK: Media

    /// Media items by id, name, file or "all".
    func media(_ j: JSON) throws -> [MediaItem] {
        var out: [MediaItem] = []
        for w in Media.names(j, self, call) {
            let known = item(w), m = known.isEmpty && w.contains("/") ? copies(of: w) : known
            if m.isEmpty { throw CommandError(noMedia(w)) }
            if m.count > 1, !["all", "videos", "images", "photos", "audio", "sounds", "music"].contains(Easing.key(w)) { throw CommandError(several(w, m)) }
            for x in m where !out.contains(where: { $0.id == x.id }) { out.append(x) }
        }
        if out.isEmpty { throw CommandError("Say which media. \(stock())") }
        return out
    }

    /// “/where/one/works/./music” comes from the command line, when that folder has something called “music” in it. What the project has under that name comes first.
    func meant(_ w: String) -> String {
        guard let r = w.range(of: "/./", options: .backwards), case let s = String(w[r.upperBound...]), !s.isEmpty, !s.contains("/"), !item(s).isEmpty else { return w }
        return s
    }

    func item(_ name: String) -> [MediaItem] {
        let w = name.hasPrefix("asset:") ? String(name.dropFirst(6)) : name, all = project.media, k = Easing.key(w)
        func bare(_ s: String) -> String { Easing.key((s as NSString).deletingPathExtension) }
        if let m = all.first(where: { $0.id == w }) { return [m] }
        switch k {
        case "": return []
        case "all", "everything": return all
        case "videos": return all.filter { $0.kind == .video }
        case "images", "photos", "pictures": return all.filter { $0.kind == .image }
        case "audio", "sounds", "music": let m = all.filter { $0.kind == .audio }; if !m.isEmpty { return m }
        case "last", "newest", "latest": return all.last.map { [$0] } ?? []
        default: break
        }
        // "m10 “zebra25” video 1920×1080 4 s", "zebra25 (m10)": a line of the list as it stands there. (With two ids it is a list.)
        let words = Set(w.lowercased().split { !$0.isLetter && !$0.isNumber && !"/._-".contains($0) })
        if words.count > 1, case let m = all.filter({ words.contains($0.id.lowercased()[...]) }), m.count == 1, case let own = bare(m[0].name), k.contains(own) {
            // (Nor when another name is in it: “m2 hills 2” is m2 or “hills 2”.)
            let left = k.replacingOccurrences(of: own, with: " ").replacingOccurrences(of: m[0].id.lowercased(), with: " ")
            if !all.contains(where: { let n = bare($0.name); return $0.id != m[0].id && n.count > 1 && (left.contains(n) || n.count > own.count && n.contains(own) && k.contains(n)) }) { return m }
        }
        if w.contains("/") { let p = Tools.place(w).path; return all.filter { $0.path == p } }
        // “coast.wav” is another file than “coast.mp4”.
        let ending = (w as NSString).pathExtension, isFile = MediaProbe.kind(ending: ending) != nil
        func hasIt(_ m: MediaItem) -> Bool { !isFile || (m.place as NSString).pathExtension.lowercased() == ending.lowercased() }
        for test in [{ $0.id.lowercased() == w.lowercased() }, { Easing.key($0.name) == k }, { bare($0.name) == k }, { Finder.file($0) == k }, { bare($0.name) == bare(w) && hasIt($0) }, { "m\(k)" == $0.id }, { k.count > 3 && Easing.key($0.name).contains(k) || k.count > 1 && Finder.begins($0.name, k) }] as [(MediaItem) -> Bool] {
            let m = all.filter(test)
            // (Two that play the same file are the same.)
            if !m.isEmpty { return m.allSatisfy { $0.path == m[0].path } ? [m[0]] : m }
        }
        return []
    }

    /// What the project has of a file that lies elsewhere: its copy of it, or, when that file is gone by now, the one of that name.
    func copies(of w: String) -> [MediaItem] {
        let path = Tools.place(w).path, gone = !FileManager.default.fileExists(atPath: path)
        let own = project.media.filter { Places.file($0, project: project.id).map { Places.origins(of: $0).contains(path) } ?? false }, m = own.isEmpty && gone ? called(w) : own
        if gone, m.count == 1 { call.warn("There is no file at \(path), so \(m[0].label) of this project was taken.") }
        return m
    }

    /// Those whose file has this name, wherever it is said to be. `like`: also with another ending of the same kind, .mov for .mp4.
    func called(_ w: String, like: Bool = false) -> [MediaItem] {
        let name = (w as NSString).lastPathComponent, k = Easing.key(name), kind = MediaProbe.kind(ending: (name as NSString).pathExtension)
        func stem(_ s: String) -> String { Easing.key((s as NSString).deletingPathExtension) }
        // (“/a/x.mp4 then /a/y.mp4” are two, and the second alone would be half of what was asked for.)
        if (w as NSString).deletingLastPathComponent.split(whereSeparator: { " \t\"'”’`".contains($0) }).contains(where: { MediaProbe.kind(ending: ($0 as NSString).pathExtension) != nil }) { return [] }
        let m = k.isEmpty ? [] : project.media.filter { Finder.file($0) == k }
        return m.isEmpty && like && kind != nil ? project.media.filter { $0.kind == kind && [stem($0.name), stem(($0.place as NSString).lastPathComponent)].contains(stem(name)) } : m
    }

    /// A name that fits more than one of them. Where they are named alike, their files tell them apart.
    func several(_ w: String, _ m: [MediaItem]) -> String {
        let alike = Set(m.map(\.name)).count < m.count
        return "“\(w)” fits \(m.count) media items: \(m.prefix(12).map { alike ? "\($0.label) (\(($0.place as NSString).lastPathComponent))" : $0.label }.joined(separator: ", ")). Use the id of the one you mean."
    }

    func noMedia(_ w: String) -> String {
        if let s = Missing.stands(w) { return "\(s) \(stock())" }
        // "hills60.mp4" is a file, and where it is nobody said.
        if !w.hasPrefix("/"), !w.hasPrefix("~"), MediaProbe.kind(ending: (w as NSString).pathExtension) != nil {
            let stem = Easing.key((w as NSString).deletingPathExtension), other = project.media.first { Easing.key((($0.place as NSString).lastPathComponent as NSString).deletingPathExtension) == stem }
            let near = other.map { " (\($0.label) is \(($0.place as NSString).lastPathComponent))" } ?? ""
            return "The file “\(w)” isn't in this project\(call.op.takesAway ? "\(near)." : " yet\(near), and its name alone doesn't say where it is. Send its full path, from the first / on.") \(stock())"
        }
        return "There is no media “\(w)” in this project.\(Words.meant(w, project.media.map(\.name))) \(stock())"
    }

    func stock() -> String {
        let m = project.media
        if m.isEmpty { return "The project has no media yet: give the full path of a file, or bring files in with import_media." }
        return "Media: \(m.prefix(20).map(\.label).joined(separator: ", "))\(m.count > 20 ? " and \(m.count - 20) more" : ""). A full path works too."
    }

    // MARK: Moments

    /// A moment of the composition, or of a clip (seconds from its start): 3.5, "0:03.5", "12f", "50%", "end", "end-1", "playhead", "beat 8", "bar 3", a marker's name, "end of c3".
    func time(_ j: JSON, _ name: String = "time", in clip: Clip? = nil) throws -> Double {
        let s = (j.text ?? "").trimmingCharacters(in: .whitespaces)
        // Clips in a group are found by their names, and then its times are meant, not those of the video.
        if clip == nil, comp.id != project.main, !call.has("comp"), ["start", "end", "at", "to", "from"].contains(name) {
            let uses = project.mainComp.clips.filter { $0.comp == comp.id }, from = uses.count == 1 && uses[0].speed == 1 && !uses[0].reversed ? uses[0].start - uses[0].sourceIn : nil
            call.warn("“\(comp.name)” is a group, and times in it count from its own start\(from.map { ", which is at \(Show.time($0)) of the video" } ?? "").")
        }
        if let t = TimeText.read(j, rate: comp.rate, length: clip?.duration ?? comp.duration) {
            // "2:00" is two minutes. In a video that is much shorter somebody means two seconds.
            let whole = clip?.duration ?? comp.duration, parts = s.split(separator: ":").compactMap { Double($0) }
            guard t >= 60, whole < 60, s.contains(":"), parts.count == 2, parts[0] <= whole + 1, parts[1] < comp.fps else { return t }
            let v = parts[0] + parts[1] / comp.fps
            call.warn("“\(name)”: \"\(s)\" is \(Show.seconds(t)), but \(clip.map { "\($0.id) is only \(Show.seconds($0.duration))" } ?? "the video is only \(Show.seconds(whole))") long, so it was read as \(Show.seconds(v)). Plain seconds, like \(v.tidy.short), are always understood.")
            return v
        }
        if let t = try word(s, in: clip) { return t - (clip?.start ?? 0) }
        if let i = s.lastIndex(where: { "+-–−".contains($0) }), i > s.startIndex {
            let tail = JSON.string(String(s[s.index(after: i)...]))
            if let d = TimeText.read(tail, rate: comp.rate, length: comp.duration), let base = try? time(.string(String(s[..<i])), name, in: clip) { return s[i] == "+" ? base + d : base - d }
        }
        throw CommandError("“\(name)” is a time, and \(Read.quoted(j)) isn't one. Use seconds (3.5), \"0:03.5\", \"12f\" for frames, \"50%\", \"start\", \"end\", \"end-1\", \"beat 8\", the name of a marker or \"end of c3\".")
    }

    /// A second of a file. "end-2" is two before its end, as it is on the timeline.
    static func second(_ j: JSON, rate: FrameRate, length: Double) -> Double? {
        let s = j.text ?? "", less = s.range(of: #"^\s*end\s*[-–−]"#, options: [.regularExpression, .caseInsensitive]).map { JSON.string(String(s[$0.upperBound...])) }
        return TimeText.read(less ?? j, rate: rate, length: length).map { less == nil ? $0 : length - $0 }
    }

    private func word(_ s: String, in clip: Clip?) throws -> Double? {
        let k = Easing.key(s)
        if k.isEmpty { return nil }
        if ["playhead", "now", "here", "current", "cursor"].contains(k) {
            guard let t = open?.playhead else { throw CommandError("There is no playhead: this project isn't open in the app. Give a time in seconds.") }
            return t
        }
        let marks = comp.markers.sorted { $0.t < $1.t }
        if s.range(of: #"^(beat|bar)\s*#?\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil, let n = Int(k.filter(\.isNumber)) {
            let bar = k.hasPrefix("bar"), beats = try beats(s, bars: bar)
            guard n >= 1, n <= beats.count else { throw CommandError("There is no \(bar ? "bar" : "beat") \(n): the timeline has \(beats.count).") }
            return beats[n - 1]
        }
        if let m = marks.first(where: { !$0.name.isEmpty && (Easing.key($0.name) == k || "marker" + Easing.key($0.name) == k) }) ?? marks.first(where: { $0.id == s }) { return m.t }
        let s = s.replacingOccurrences(of: #"^(at\s+)?the\s+(very\s+)?(?=(start|beginning|end|middle) of )"#, with: "", options: [.regularExpression, .caseInsensitive]), l = s.lowercased()
        for (w, part) in [("start of ", 0.0), ("beginning of ", 0), ("before ", 0), ("end of ", 1), ("after ", 1), ("middle of ", 0.5)] where l.hasPrefix(w) {
            let name = String(s.dropFirst(w.count))
            if isWhole(name) { return comp.duration * part }
            // (A clip that isn't there should be told.)
            if let t = try moment(of: name, part, in: clip, s, isID: name.range(of: #"^c\d+$"#, options: .regularExpression) != nil) { return t }
        }
        for (w, part) in [(".start", 0.0), (".end", 1), (" start", 0), (" end", 1), ("'s end", 1), ("'s start", 0)] where l.hasSuffix(w) {
            let name = String(s.dropLast(w.count))
            if isWhole(name) { return comp.duration * part }
            if let t = try moment(of: name, part, in: clip, s) { return t }
        }
        if let c = comp.clip(s) { return c.start }
        return nil
    }

    /// "the video", "the whole timeline": all that plays, and not the one clip that is a video. (Unless a clip is called so.)
    private func isWhole(_ name: String) -> Bool {
        let k = Easing.key(name.replacingOccurrences(of: #"^\s*(the|this|my|our)\s+"#, with: "", options: [.regularExpression, .caseInsensitive]))
        let words = ["video", "film", "movie", "timeline", "project", "edit", "montage", "composition", "sequence"]
        return words.contains { k == $0 || ["whole", "entire", "full", "finished"].contains(k.replacingOccurrences(of: $0, with: "")) && k.hasSuffix($0) } && !comp.clips.contains { Easing.key($0.name) == k }
    }

    /// When a clip begins (0), ends (1), or is half over. Where the work is in one composition already, one in a group counts by when the group shows it there.
    private func moment(of name: String, _ part: Double, in clip: Clip?, _ said: String, isID: Bool = false) throws -> Double? {
        let own = comp, isHere = settled
        if isHere { settled = false }
        defer { if isHere { (comp, settled) = (own, true) } }
        guard let k = isID ? try self.clip(.string(name)) : try? self.clip(.string(name)) else { return nil }
        // A title of several clips begins and ends as a whole. Among themselves its clips have their own times.
        let c = clip?.id == k.id ? clip ?? k : k.link != nil && clip?.link == k.link ? k : Titles.asOne(k, comp)
        if !isHere || comp.id == own.id { return c.start + c.duration * part }
        let all = shown(c.start, c.end, of: comp.id, in: own), e = own.frame / 2
        guard let a = all.first, let z = all.last else {
            throw CommandError("\(k.label) isn't in “\(own.name)”, so “\(said)” is no time there. Give it in seconds\(own.id == project.main ? "" : ", counted from the start of “\(own.name)”").")
        }
        // (A group that was cut in two goes on in its next part, wherever that is.)
        guard all.count == 1 || part != 0.5 && zip(all, all.dropFirst()).allSatisfy({ abs($0.to - $1.from) < e || abs($0.from - $1.to) < e }) else {
            throw CommandError("\(k.label) is seen \(all.count) times, so “\(said)” can be \(Read.list(all.prefix(9).map { Show.time($0.start + ($0.end - $0.start) * part) }, "or")). Give the one you mean in seconds.")
        }
        inside.append((k, all.flatMap(\.groups)))
        return a.start + (z.end - a.start) * part
    }

    /// When a composition shows a stretch of another one that groups play in it: the times there, those groups, and what of the stretch it is.
    private func shown(_ a: Double, _ b: Double, of inner: ID, in c: Comp, _ deep: Int = 0) -> [(start: Double, end: Double, groups: [Clip], from: Double, to: Double)] {
        let e = c.frame / 2
        var out: [(start: Double, end: Double, groups: [Clip], from: Double, to: Double)] = []
        for g in c.clips.filter({ $0.comp != nil }).sorted(by: { ($0.start, $0.lane) < ($1.start, $1.lane) }) {
            let parts: [(start: Double, end: Double)] = g.comp == inner ? [(a, b)] : deep > 8 ? [] : project.comp(g.comp).map { shown(a, b, of: inner, in: $0, deep + 1).map { ($0.start, $0.end) } } ?? []
            for s in parts {
                let seen = g.sourceSeen, from = max(s.start, seen.lowerBound), to = min(s.end, seen.upperBound)
                guard to - from > e else { continue }
                let t = [from, to].map { s in g.reversed && !g.hasTimeCurve ? g.end - (s - g.sourceIn) / g.speed : Edits.moment(of: s, in: g) }.sorted()
                if let i = out.firstIndex(where: { abs($0.end - t[0]) < e && (abs($0.to - from) < e || abs($0.from - to) < e) }) { out[i] = (out[i].start, t[1], out[i].groups + [g], min(out[i].from, from), max(out[i].to, to)) } else { out.append((t[0], t[1], [g], from, to)) }
            }
        }
        return out
    }

    /// The beats on the timeline: those that are marked, or those of the music that is there.
    func beats(_ asked: String, bars: Bool = false) throws -> [Double] {
        let marks = comp.markers.filter { $0.kind == .beat }.sorted { $0.t < $1.t }, all = marks.isEmpty ? call.beats[comp.id] ?? [] : marks
        if !all.isEmpty { return bars ? Timeline.bars(all) : all.map(\.t) }
        let song = project.media.first { m in m.kind == .audio && !comp.clips.contains { $0.media == m.id } }
        throw CommandError("There is no music with a clear beat on the timeline, so “\(asked)” isn't known.\(song.map { " “\($0.name)” isn't on it yet: \(Show.call("add_clip", ["media": .string($0.id), "end": "end"]))." } ?? " Give the time in seconds, like 4.")")
    }

    /// The moment in an argument, not before the start of the timeline.
    func moment(_ arg: String) throws -> Double? {
        guard let j = call[arg] else { return nil }
        let t = try time(j, arg)
        if t < -1e-6, let s = j.text, Easing.key(s).hasPrefix("end") {
            // "end": "end", "duration": 10 of a video of four seconds: as much of it as there is.
            if arg == "at", call.op.name.hasPrefix("add_") {
                if comp.duration > 0 { call.warn("The video is only \(Show.seconds(comp.duration)) long, so it begins at 0.") }
                return 0
            }
            throw CommandError("The video is only \(Show.seconds(comp.duration)) long, so there is no moment \(Show.seconds(comp.duration - t)) before its end.")
        }
        guard t > -1e-6 else { throw CommandError("“\(arg)” is before the start: times count from 0. For a moment before the end write \"end-\((-t).short)\".") }
        return max(0, t)
    }

    /// A length in an argument: more than nothing. (“50%” is half of the clip, when it is about one.)
    func length(_ arg: String, in clip: Clip? = nil) throws -> Double? {
        guard let j = call[arg] else { return nil }
        let t = try time(j, arg, in: clip)
        guard t > 0 else { throw CommandError("“\(arg)” is a length in seconds and has to be more than 0.") }
        return t
    }

    // MARK: Properties

    /// The property, effect setting or mask setting a name stands for on a clip: opacity, x, scale.y, glow.amount, e5.amount, mask.feather.
    /// `value` helps where a word means two things: an outline of 4 is its width, an outline of "red" its color.
    func slot(_ name: String, _ c: Clip, value: JSON? = nil) throws -> Slot {
        if let s = Finder.slot(name, c, value: value, note: call.warn) ?? Setter.slot(name, c) { return s }
        // What comes from an effect moves as soon as that is there.
        let head = name.split(separator: ".").first.map(String.init) ?? name, own = head == name ? nil : String(name.dropFirst(head.count + 1))
        if ["animate", "set_expression"].contains(call.op.name), c.kind.isVisual, Finder.effect(head, c) == nil, let id = Setter.effect(for: head)?.id ?? (own == nil ? nil : EffectRegistry.shared[head]?.id),
           case let to = Finder.of(Effect(id: "", type: id), own ?? Setter.effect(for: head)?.amount ?? "amount", note: { _ in }), own == nil || to != nil {
            // ("from": "center" for a number would be refused then, too. Of {"scale": 100, "blur.radius": 0} it is what is about this one.)
            func mine(_ j: JSON) -> JSON { Call.unpacked(j).object?.first { Easing.key($0.key) == Easing.key(name) }?.value ?? j }
            let bad = to.flatMap { s in ["from", "to"].first { n in call[n].map { (try? Read.value(mine($0), s.reading, old: s.spec.def, name: s.name, scene(c), note: { _ in })) == nil } ?? false } }
            let isEmpty = call["keyframes"].map { (try? Motion.points($0, name, all: true, note: { _ in })) == nil } ?? false
            throw UnknownProperty(clip: c, name: name, near: nil, all: [], way: "it comes from an effect. First \(Show.call("add_effect", ["clip": call["clip"] ?? .string(c.id), "effect": .string(id)])), then \(bad.map { "animate with \(to?.spec.kind == .color ? "a color" : to?.spec.kind == .number ? "a number" : "another value") as “\($0)”, instead of \(Read.quoted(call[$0] ?? .null))" } ?? (isEmpty ? "animate with a “time” and a “value” in each of the “keyframes”" : call.again([:]))).")
        }
        var words = c.specs.map(\.id)
        for e in c.effects { if let d = EffectRegistry.shared[e.type] { words += d.allParams.map { "\(e.type).\($0.id)" } } }
        if let m = c.masks.first { words += ClipProps.mask.map { "\(m.id).\($0.id)" } }
        let tail = name.split(separator: ".").last.map(String.init) ?? name
        let near = Words.near(name, words) ?? words.first { $0.hasSuffix("." + tail) }
        if name.contains("."), c.effects.isEmpty, near == nil || !name.lowercased().hasPrefix("mask") {
            throw CommandError("\(c.label) has no effects, so there is no “\(name)”. Add one first with add_effect. Its own properties: \(c.specs.map(\.id).joined(separator: ", ")).")
        }
        throw UnknownProperty(clip: c, name: name, near: Easing.key(name) == "style" ? Optional<String>.none : near, all: words, style: Easing.key(name) == "style" ? value?.text : nil)
    }

    static func slot(_ name: String, _ c: Clip, value: JSON? = nil, note: (String) -> Void) -> Slot? {
        var parts = name.split(whereSeparator: { ".›/:".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count > 1, ["effect", "effects", "fx", "mask", "masks", "clip", "transform", "props", "properties", "text", "audio", "shape", "crop"].contains(Easing.key(parts[0])) {
            let head = Easing.key(parts[0])
            if head.hasPrefix("mask"), parts.count == 2, let m = c.masks.first { return of(m, parts[1]) }
            if head == "crop", let s = c.spec("crop" + parts[1].prefix(1).uppercased() + parts[1].dropFirst()) { return Slot(owner: .clip, spec: s, name: s.id) }
            if head.hasPrefix("effect") || head == "fx", parts.count == 2, c.effects.count == 1 { return of(c.effects[0], parts[1], note: note) }
            parts.removeFirst()
        }
        guard let last = parts.last else { return nil }
        if parts.count > 1 {
            let head = parts.dropLast().joined(separator: " ")
            // scale.x, position.y, size.width
            if let i = side(last), let s = own(head, c, value: nil), s.spec.kind == .point { return Slot(owner: s.owner, spec: s.spec, part: i, name: "\(s.spec.id).\(i == 0 ? "x" : "y")") }
            // e5.position.x, mask.center.y
            if parts.count > 2, let i = side(last), let whole = Finder.slot(parts.dropLast().joined(separator: "."), c, note: note), whole.spec.kind == .point, whole.part == nil {
                return Slot(owner: whole.owner, spec: whole.spec, part: i, name: whole.name + (i == 0 ? ".x" : ".y"))
            }
            if let e = effect(head, c) ?? Setter.effect(for: head).flatMap({ m in c.effects.last { $0.type == m.id } }) {
                let s = of(e, last, note: note)
                if let s, isKind(head, e, c), let o = holder(s.spec.id, e.type, c, named: e), o.id != e.id { return of(o, last, note: { _ in }) }
                return s
            }
            if let m = c.masks.first(where: { $0.id == head || Easing.key($0.name) == Easing.key(head) }) { return of(m, last) }
            return nil
        }
        // The angle of a generated picture is the one in it: turned as a whole its corners would be empty.
        if c.kind == .solid, Easing.key(last) == "angle", let g = c.effects.first, EffectRegistry.shared[g.type]?.kind == .generator, let s = of(g, last, note: note) { return s }
        if let s = own(last, c, value: value) { return s }
        if let m = Setter.effect(for: last), let e = holder(m.amount, m.id, c), let s = of(e, m.amount, note: note) { return s }
        // "glow amount", or just "threshold" when only one effect has such a setting.
        let k = Easing.key(last)
        for e in c.effects where k.hasPrefix(Easing.key(e.type)) && k.count > Easing.key(e.type).count {
            if let s = of(e, String(k.dropFirst(Easing.key(e.type).count)), note: { _ in }) { return s }
        }
        let hits = c.effects.compactMap { e in EffectRegistry.shared[e.type].flatMap { d in pick(last, d.params) }.map { Slot(owner: .effect(e.id), spec: $0, name: "\(e.type).\($0.id)") } }
        return hits.count == 1 ? hits[0] : nil
    }

    private static func side(_ s: String) -> Int? { ["x": 0, "width": 0, "w": 0, "horizontal": 0, "y": 1, "height": 1, "h": 1, "vertical": 1][s.lowercased()] }

    static func pick(_ name: String, _ specs: [ParamSpec]) -> ParamSpec? {
        let k = Easing.key(name)
        return specs.first { $0.id == name } ?? specs.first { Easing.key($0.id) == k } ?? specs.first { Easing.key($0.name) == k }
    }

    /// One of the clip's own properties.
    private static func own(_ name: String, _ c: Clip, value: JSON?) -> Slot? {
        func slot(_ id: String, _ part: Int? = nil) -> Slot? { c.spec(id).map { Slot(owner: .clip, spec: $0, part: part, name: part.map { "\(id).\($0 == 0 ? "x" : "y")" } ?? id) } }
        let k = Easing.key(name)
        // A few words mean something else on some kinds of clip.
        switch (c.kind, k) {
        case (.shape, "size"): return slot("shapeSize")
        case (.shape, "width"), (.shape, "w"): return slot("shapeSize", 0)
        case (.shape, "height"), (.shape, "h"): return slot("shapeSize", 1)
        case (.shape, "color"), (.shape, "background"), (.shape, "backgroundcolor"), (.shape, "colour"): return slot("fill")
        case (.shape, "strokecolor"), (.shape, "outlinecolor"), (.shape, "bordercolor"): return slot("stroke")
        case (.shape, "stroke"), (.shape, "outline"), (.shape, "border"): return slot(isColor(value) ? "stroke" : "strokeWidth")
        case (.text, "stroke"), (.text, "outline"), (.text, "border"): return slot(isColor(value) ? "strokeColor" : "strokeWidth")
        case (.text, "bordercolor"): return slot("strokeColor")
        case (.text, "fill"), (.text, "colour"): return slot("color")
        case (.text, "background"), (.text, "box"), (.text, "bg"): return slot("boxColor")
        case (.text, "title"), (.text, "headline"), (.text, "heading"), (.text, "words"), (.text, "message"): return slot("text")
        case (.solid, "fill"), (.solid, "background"), (.solid, "backgroundcolor"), (.solid, "colour"): return slot("color")
        case (.video, "round"), (.image, "round"), (.comp, "round"), (.solid, "round"): return slot("cropRound")
        default: break
        }
        if let s = pick(name, c.specs) { return slot(s.id) }
        if let a = ClipProps.aliases[k], let s = slot(a) { return s }
        if ClipProps.aliases[k] == "round", let s = slot("cropRound") { return s }
        if k == "feather" || k == "softedge", let s = slot("cropFeather") { return s }
        for (w, i) in [("x", 0), ("y", 1), ("width", 0), ("height", 1)] where k.hasSuffix(w) {
            let head = String(k.dropLast(w.count))
            if head.isEmpty, w.count == 1 { return slot("position", i) }
            if ["scale", "position", "pos", "anchor", "offset"].contains(head), let s = slot(["pos": "position", "offset": "position"][head] ?? head, i) { return s }
        }
        // xPosition, y_scale
        if let i = ["x": 0, "y": 1][k.prefix(1)], let id = ["position": "position", "pos": "position", "offset": "position", "scale": "scale", "anchor": "anchor"][k.dropFirst()] { return slot(id, i) }
        if k == "left" || k == "top" { return slot("position", k == "left" ? 0 : 1) }
        return nil
    }

    private static func isColor(_ v: JSON?) -> Bool { v.map(Settings.isColor) ?? false }

    /// An effect of a clip by its id, by what it is called there, or by its type.
    static func effect(_ s: String, _ c: Clip) -> Effect? {
        let k = Easing.key(s)
        if let e = c.effects.first(where: { $0.id == s || $0.id == s.lowercased() }) { return e }
        // "Bounce", which somebody called it, and "Glow 2". (“Glow”, written as the answers show it, is the one that they show by that name.)
        let names = c.effectNames
        if let e = c.effects.first(where: { names[$0.id] == s }) { return e }
        if let e = c.effects.first(where: { e in names[e.id].map { Easing.key($0) == k && (e.name != nil || $0 != e.title) } ?? false }) { return e }
        // “e5 Glow” and “Glow (e5)”, as the answers write it. (With the name of something else it isn't clear which one is meant.)
        if let r = s.range(of: #"\b[eE]\d+\b"#, options: .regularExpression), let e = c.effects.first(where: { $0.id == s[r].lowercased() }) {
            let rest = Op.words(s.replacingCharacters(in: r, with: " ")).filter { !["effect", "the", "id"].contains($0) }
            let d = EffectRegistry.shared[e.type], own = [e.type, d?.name, e.name, names[e.id], Show.look(e)].compactMap { $0 } + (d?.presets.map(\.name) ?? [])
            var one = c
            one.effects = [e]
            return Set(rest).isSubset(of: own.flatMap { Op.words($0) + [Easing.key($0)] }) ? e : effect(rest.joined(separator: " "), one)
        }
        // “Glow “Dreamy””, while there is something of that left.
        if let r = Words.ready(s, [.filter, .audio]), let p = r.def.presets.first(where: { $0.name == r.preset }), let e = c.effects.last(where: { e in e.type == r.def.id && p.values.contains { e.params[$0.key]?.value == $0.value } }) { return e }
        // The one added last is the one people talk about. (One with a name of its own is meant by its type when there is no other.)
        let same = c.effects.filter { Easing.key($0.type) == k || Easing.key(EffectRegistry.shared[$0.type]?.name ?? "") == k }
        if let e = same.last(where: { $0.name == nil }) ?? same.last { return e }
        // A look is known by its own name, and by the word it was found with.
        if let e = c.effects.last(where: { e in Show.look(e).map { Easing.key($0) == k || $0 == Words.look(s)?.name } ?? false }) { return e }
        if ["last", "effect", "it"].contains(k) { return c.effects.last }
        if let d = Words.known(s, [.filter, .audio]) ?? Words.preset(s, [.filter, .audio]), d.id != ChimeraFX.effect, case let all = c.effects.filter({ $0.type == d.id }), !all.isEmpty {
            // (“Warm” is the tool in which that is set, when there are two of them.)
            return (all.count > 1 && Effects.idle.contains(d.id) ? Words.about(s, d).flatMap { a in all.last { $0.params[a.setting] != nil } } : nil) ?? all.last
        }
        if let l = Words.lookCalled(s), let e = c.effects.last(where: { Show.look($0) == l.name }) { return e }
        // (By the name of another look it isn't meant.)
        if let e = c.effects.last(where: { $0.type == ChimeraFX.effect }) {
            if Words.look(s) != nil { return nil }
            if Effects.behind(s) == "" || ["lut", "filter", "colorgrading", "colorcorrection"].contains(k) { return e }
        }
        // Whole words of its name: “rain” isn't in Film Grain.
        let w = Set(Op.words(s)).subtracting(["effect", "filter", "the"])
        return w.isEmpty ? nil : c.effects.last { w.isSubset(of: Op.words(EffectRegistry.shared[$0.type]?.name ?? $0.type)) }
    }

    /// Whether a name is only that of its kind, so that another of them can be meant. (“Glow 2”, e5 and a name of its own are one of them.)
    static func isKind(_ s: String, _ e: Effect, _ c: Clip) -> Bool {
        let k = Easing.key(s)
        if [e.type, EffectRegistry.shared[e.type]?.name ?? ""].contains(where: { Easing.key($0) == k }) { return true }
        return Easing.key(c.called(e)) != k && Words.known(s, [.filter, .audio]).map { $0.id == e.type && Words.about(s, $0) == nil } ?? false
    }

    /// Of several effects of one kind the one in which a setting is set: in another it would come on top of that. `named`: the one that its name led to.
    static func holder(_ setting: String, _ type: String, _ c: Clip, named: Effect? = nil) -> Effect? {
        let all = c.effects.filter { $0.type == type }, on = all.filter(\.enabled)
        if let named, named.params[setting] != nil { return named }
        return on.last { $0.params[setting] != nil } ?? named ?? on.last ?? all.last
    }

    static func of(_ e: Effect, _ name: String, note: (String) -> Void) -> Slot? {
        guard let d = EffectRegistry.shared[e.type], let s = setting(name, d, note: note) else { return nil }
        return Slot(owner: .effect(e.id), spec: s, name: "\(e.type).\(s.id)")
    }

    /// The setting that is meant, with its value: a direction in words goes to whatever the effect has for it, in the numbers it counts in.
    static func setting(_ name: String, _ value: JSON, _ d: EffectDef, about: String? = nil, taken: Set<String> = [], note: (String) -> Void) -> Settings.Found? {
        let k = Easing.key(name), own = pick(name, d.allParams)
        if Way.names.contains(k) || own?.kind == .angle {
            if let own, own.kind == .choice, value.text.map({ own.coerce(.text($0)) != nil }) ?? true { return Settings.Found(spec: own, value: value) }
            if var w = value.text.flatMap(Way.read) {
                if w.lead == nil, w.side != nil { w.lead = k == "from" ? .from : ["to", "towards", "toward"].contains(k) ? .to : nil }
                if let own, let v = w.value(own) { return Settings.Found(spec: own, value: v, said: w.said(own)) }
                if Way.names.contains(k), let t = w.values(d).first { return Settings.Found(spec: t.spec, value: t.value, said: w.said(t.spec)) }
            }
            // Degrees, for the angle that is its direction.
            if own == nil, Read.number(value) != nil, let s = d.params.first(where: { $0.kind == .angle && Way(side: Vec2(1, 0)).value($0) != nil }) { return Settings.Found(spec: s, value: value) }
        }
        guard let s = Settings.named(name, value, d, about: about, taken: taken) else { return nil }
        let v = Settings.value(value, s, as: name, note: note)
        if s.id != own?.id, v == value { note("“\(name)” is called “\(s.id)” here.") }
        return Settings.Found(spec: s, value: v)
    }

    /// A setting of an effect, by its name or by what other tools call it.
    static func setting(_ name: String, _ d: EffectDef, note: (String) -> Void) -> ParamSpec? {
        guard let s = Settings.named(name, nil, d) else { return nil }
        if s.id != pick(name, d.allParams)?.id { note("“\(name)” is called “\(s.id)” here.") }
        return s
    }

    /// The place an effect has of its own, like the middle of a lens flare.
    static func place(_ d: EffectDef) -> ParamSpec? {
        d.params.contains { ["x", "y"].contains(Easing.key($0.id)) } ? nil : d.params.first { $0.kind == .point && $0.unit == .percent && !$0.isLinked }
    }

    private static func of(_ m: Mask, _ name: String) -> Slot? {
        let more = ["position": "center", "x": "center", "y": "center", "scale": "size", "width": "size", "height": "size", "softness": "feather", "soft": "feather", "blur": "feather", "grow": "expansion", "expand": "expansion", "radius": "round"]
        let k = Easing.key(name)
        guard let s = pick(name, ClipProps.mask) ?? more[k].flatMap({ pick($0, ClipProps.mask) }) else { return nil }
        let i = s.kind == .point ? side(k) : nil
        return Slot(owner: .mask(m.id), spec: s, part: i, name: "\(m.id).\(s.id)")
    }

    /// What values of a clip depend on: the frame, how large the clip is shown, its length.
    /// What values of a clip can refer to. Its size is the one in the middle of its time: at the start many titles are still tiny.
    func scene(_ c: Clip) -> Read.Scene {
        let t = c.duration / 2, letters = Sizing.letters(c, project, comp, at: t), all = Sizing.shown(c, project, comp, at: t), left = Sizing.left(c, Evaluator(project: project, comp: comp), at: t)
        return Read.Scene(frame: comp.size, size: letters.map { Vec2($0.wide, all.y) } ?? Vec2(all.x * left.width, all.y * left.height), off: letters.map { Vec2($0.off, 0) } ?? Vec2(all.x * (left.midX - 0.5), all.y * (left.midY - 0.5)), own: Sizing.natural(c, project, comp, at: t), rate: comp.rate, length: c.duration, media: { [self] w in try file(w) })
    }

    /// The file a setting takes: by its id or its name, by its path, or by a clip that shows it.
    private func file(_ w: String) throws -> ID {
        if let k = comp.clip(w) {
            guard let m = project.item(k.media) else { throw CommandError("\(k.label) is \(k.article) and shows no file.") }
            call.warn("\(k.id) is a clip, so the file that it shows was taken: \(m.label).")
            return m.id
        }
        let named = item(w), m = named.isEmpty && w.contains("/") ? copies(of: w) : named
        if m.count == 1 { return m[0].id }
        if !m.isEmpty { throw CommandError(several(w, m)) }
        // (A setting brings nothing in.)
        let stock = project.media.isEmpty ? "" : " Media: \(project.media.prefix(20).map(\.label).joined(separator: ", "))\(project.media.count > 20 ? " and \(project.media.count - 20) more" : "")."
        throw CommandError("“\(w)” is no file of this project.\(stock) Another one is brought in first: \(Show.call("import_media", ["project": .string(project.id), "path": .string(w.hasPrefix("/") || w.hasPrefix("~") ? w : "<its full path>")])).")
    }
}

/// How large clips are.
enum Sizing {
    /// A clip's picture at 100 %, in composition pixels. `e`: who goes through many clips has one evaluator for all of them, which knows what
    /// each of a row of clips that follow each other gave.
    static func natural(_ c: Clip, _ p: Project, _ comp: Comp, at t: Double = 0, _ e: Evaluator? = nil) -> Vec2 {
        switch c.kind {
        case .video, .image:
            guard let m = p.item(c.media), m.width > 0 else { return comp.size }
            return Geometry.fitted(Double(m.width), Double(m.height), c.fit, in: comp.size)
        case .comp: return p.comp(c.comp).map { Geometry.fitted(Double($0.width), Double($0.height), c.fit, in: comp.size) } ?? comp.size
        case .text: return TextDrawing.size((e ?? Evaluator(project: p, comp: comp)).values(c, at: t))
        case .shape: return ShapeDrawing.size((e ?? Evaluator(project: p, comp: comp)).values(c, at: t))
        case .solid, .adjustment: return comp.size
        case .audio, .null: return .zero
        }
    }

    /// The same with its scale.
    static func shown(_ c: Clip, _ p: Project, _ comp: Comp, at t: Double = 0) -> Vec2 {
        let n = natural(c, p, comp, at: t), s = Evaluator(project: p, comp: comp).value(c, "scale", at: t).point
        return c.spec("scale") == nil ? n : Vec2(n.x * abs(s.x) / 100, n.y * abs(s.y) / 100)
    }

    /// What is left of a clip's picture when its sides are cropped, as a part of it.
    static func left(_ c: Clip, _ e: Evaluator, at t: Double) -> CGRect {
        guard c.spec("cropLeft") != nil else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let cut = ["cropLeft", "cropTop", "cropRight", "cropBottom"].map { (e.value(c, $0, at: t).number / 100).clamped(0, 1) }
        return CGRect(x: cut[0], y: cut[1], width: max(0, 1 - cut[0] - cut[2]), height: max(0, 1 - cut[1] - cut[3]))
    }

    /// How wide the letters of a text are, and where their middle is from the clip's. Only when the block they are in is a lot wider.
    static func letters(_ c: Clip, _ p: Project, _ comp: Comp, at t: Double) -> (wide: Double, off: Double)? {
        guard c.kind == .text else { return nil }
        let e = Evaluator(project: p, comp: comp), v = e.values(c, at: t), all = TextDrawing.size(v).x, r = TextDrawing.layout(v).map(\.rect).filter { $0.width > 0 }
        guard let a = r.map(\.minX).min(), let b = r.map(\.maxX).max(), b - a < all * 0.95 else { return nil }
        let k = e.value(c, "scale", at: t).point.x / 100
        return ((b - a) * abs(k), ((a + b) / 2 - all / 2) * k)
    }

    /// The box around a clip in the frame (left, top, right, bottom from the frame's middle), with parents and turns. nil when it isn't there.
    /// Around the letters of a text: the block they are in can be a lot wider.
    static func box(_ c: Clip, _ p: Project, _ comp: Comp, at time: Double, _ known: Evaluator? = nil) -> (min: Vec2, max: Vec2)? {
        guard let q = corners(c, p, comp, at: time, known) else { return nil }
        let x = q.map(\.x), y = q.map(\.y)
        return (Vec2(x.min() ?? 0, y.min() ?? 0), Vec2(x.max() ?? 0, y.max() ?? 0))
    }

    /// The four corners of it, from the top left one on.
    static func corners(_ c: Clip, _ p: Project, _ comp: Comp, at time: Double, _ known: Evaluator? = nil) -> [Vec2]? {
        let e = known ?? Evaluator(project: p, comp: comp), t = time - c.start, n = natural(c, p, comp, at: t, e), place = Geometry.placement(c, size: n, e, time: time)
        let part = left(c, e, at: t)
        var r = CGRect(x: n.x * part.minX, y: n.y * part.minY, width: n.x * part.width, height: n.y * part.height)
        if c.kind == .text {
            let letters = TextDrawing.layout(e.values(c, at: t)).map(\.rect).filter { $0.width > 0 }
            if let first = letters.first { r = letters.reduce(first) { $0.union($1) } }
        }
        r = r.offsetBy(dx: -n.x / 2, dy: -n.y / 2)
        let q = [Vec2(r.minX, r.minY), Vec2(r.maxX, r.minY), Vec2(r.maxX, r.maxY), Vec2(r.minX, r.maxY)].compactMap { place.project($0) }
        return q.count == 4 ? q : nil
    }

    /// Whether it leaves nothing of the frame empty. One that is turned a little doesn't reach the corners, though the box around it does.
    static func fills(_ c: Clip, _ p: Project, _ comp: Comp, at time: Double, _ known: Evaluator? = nil) -> Bool {
        guard let q = corners(c, p, comp, at: time, known) else { return false }
        let w = comp.size.x / 2 - 2, h = comp.size.y / 2 - 2, sides = zip(q, q.dropFirst() + q.prefix(1))
        // (Each corner of the frame is on the same side of all four edges, whichever way round they go.)
        return [Vec2(-w, -h), Vec2(w, -h), Vec2(w, h), Vec2(-w, h)].allSatisfy { x in
            let s = sides.map { (a: Vec2, b: Vec2) -> Double in (b.x - a.x) * (x.y - a.y) - (b.y - a.y) * (x.x - a.x) }
            return s.allSatisfy { $0 > 0 } || s.allSatisfy { $0 < 0 }
        }
    }
}

/// A clip has nothing by this name. Commands that make clips go on without it.
struct UnknownProperty: Error, CustomStringConvertible {
    let clip: Clip, name: String, near: String?, all: [String]
    /// "style": "chrome", which is no style of letters.
    var style: String?
    /// How it gets that.
    var way: String?
    var description: String { way.map { "\(clip.label) has no “\(name)” yet: \($0)" } ?? "\(clip.label) is \(clip.article) clip and has no “\(name)”.\(near.map { " Did you mean “\($0)”?" } ?? "") It has: \(all.joined(separator: ", "))." }
    var short: String {
        if let style, Editing.isStyle(.string(style)) { return "“style” isn't a property of \(clip.article) clip, so “\(style)” was left out. To give it that look: \(Show.call("style", ["clip": .string(clip.id), "style": .string(style)]))." }
        return "“\(name)” isn't a property of \(clip.article) clip, so it was ignored.\(near.map { " Did you mean “\($0)”?" } ?? "") get_clip shows them all."
    }
}
