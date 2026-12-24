import EditCore
import EditEffects
import EditRender
import Foundation

/// A title is made of several clips: words, boxes, lines, the window they slide through. For whoever put it there it is one thing. So its place,
/// size and time are those of the whole title, whichever of its clips is named. And texts keep off each other.
enum Titles {
    typealias Box = (min: Vec2, max: Vec2)

    // MARK: Belonging together

    /// The clips of the title that a clip is part of, from the lowest lane up. Empty when it stands for itself.
    static func parts(_ id: ID, _ c: Comp) -> [Clip] { c.clip(id)?.link.map { l in title(c.clips.filter { $0.link == l }) } ?? [] }

    /// The titles of a composition.
    static func all(_ c: Comp) -> [[Clip]] { Dictionary(grouping: c.clips.filter { $0.link != nil }) { $0.link ?? "" }.values.map(title).filter { !$0.isEmpty } }

    /// Clips that are linked, when they are what titles are made of. (A video is linked to its sound, too.)
    private static func title(_ linked: [Clip]) -> [Clip] {
        linked.count > 1 && linked.allSatisfy { [.text, .shape, .null].contains($0.kind) } ? linked.sorted { ($0.lane, $0.start) < ($1.lane, $1.start) } : []
    }

    /// Clips, with the rest of every title among them.
    static func whole(_ clips: [Clip], _ c: Comp) -> [Clip] {
        var out: [Clip] = [], seen: Set<ID> = []
        for k in clips where !seen.contains(k.id) { for x in [k] + parts(k.id, c) where seen.insert(x.id).inserted { out.append(x) } }
        return out
    }

    /// What can be seen of a title. A window is seen by what shows through it.
    static func seen(_ title: [Clip], _ c: Comp) -> [Clip] {
        let windows = Set(c.clips.compactMap { $0.matte?.clip })
        return title.filter { $0.kind != .null && !windows.contains($0.id) }
    }

    /// Clips for something that is done to a title as a whole: each title among them once, with those of its clips that are named.
    static func each(_ clips: [Clip], _ c: Comp) -> [(title: [Clip], named: [Clip])] {
        var seen: Set<ID> = []
        return clips.compactMap { k in
            guard seen.insert(k.id).inserted else { return nil }
            let t = parts(k.id, c)
            seen.formUnion(t.map(\.id))
            return (t, t.isEmpty ? [k] : clips.filter { x in t.contains { $0.id == x.id } })
        }
    }

    /// Says that more changed than was named. (Whoever says "title" means all of it.)
    static func tell(_ title: [Clip], _ named: [ID], _ what: String, _ call: Call) {
        let all = title.filter { !Carrier.isOne($0) }
        if named.contains(where: { i in !all.contains { $0.id == i } }) || named.count >= all.count || Easing.key(call["clip"]?.text ?? "").hasPrefix("title") { return }
        call.warn("\(ids(title)) are one title, so all of it \(what). To change \(named.count == 1 ? named[0] : "a part of it") alone, take it out first: \(Show.call("set", ["clip": .string(named.joined(separator: ", ")), "set": ["link": "none"]])).")
    }

    /// What a title says above all: its largest text, the first one of them. Of words that come one after the other it is the first.
    static func main(_ parts: [Clip]) -> Clip? {
        func size(_ x: Clip) -> Double { x.prop("size").value.number * abs(x.prop("scale").value.point.y) }
        let texts = parts.filter { $0.kind == .text }, most = texts.map(size).max() ?? 0, row = texts.sorted { $0.start < $1.start }
        if zip(row, row.dropFirst()).allSatisfy({ $0.end < $1.start + 0.01 }) { return row.first }
        return texts.first { size($0) > most * 0.95 }
    }

    /// What goes when clips are deleted. A second line of a title can go alone, and what belonged to it goes with it. Everything else takes the
    /// whole title along: without its window or its first line it would only be a ruin.
    static func gone(_ clips: [Clip], _ c: Comp) -> [Clip] {
        let named = Set(clips.map(\.id)), all = whole(clips.filter { k in
            // Without the clip that moves it a title only stands still.
            if Carrier.isOne(k) { return false }
            let t = parts(k.id, c)
            guard k.kind == .text, let main = main(t) else { return true }
            return named.contains(main.id) || t.contains { named.contains($0.id) && $0.kind != .text } || t.contains { !named.contains($0.id) && ($0.matte?.clip == k.id || $0.parent == k.id) }
        }, c) + clips, ids = Set(all.map(\.id))
        return all + each(all.filter { $0.kind == .text }, c).flatMap { t, own -> [Clip] in t.allSatisfy { ids.contains($0.id) } ? [] : (TitleUse.find(own[0].id, in: c)?.belongings(of: ids) ?? []).compactMap(c.clip) }
    }

    /// "c2–c5" when the numbers follow each other, else all of them.
    static func ids(_ parts: [Clip]) -> String {
        let parts = parts.filter { !Carrier.isOne($0) }, n = parts.compactMap { Int($0.id.dropFirst()) }.sorted()
        if n.count == parts.count, n.count > 2, let a = n.first, let b = n.last, b - a == n.count - 1 { return "c\(a)–c\(b)" }
        return Read.list(n.count == parts.count ? n.map { "c\($0)" } : parts.map(\.id))
    }

    /// Clips for an answer. A title that is there with all its clips is one thing, with the time and the lanes of all of it.
    static func grouped(_ clips: [Clip], _ c: Comp) -> [(name: String, span: String, lanes: String)] {
        let all = Set(clips.map(\.id))
        var seen: Set<ID> = []
        return clips.compactMap { k in
            guard seen.insert(k.id).inserted else { return nil }
            let title = parts(k.id, c), t = title.filter { !Carrier.isOne($0) }
            guard all.isSuperset(of: t.map(\.id)), let from = t.map(\.start).min(), let to = t.map(\.end).max() else { return (k.label, Show.span(k), "on " + Show.lane(k.lane)) }
            seen.formUnion(title.map(\.id))
            let says = main(t)?.says ?? ""
            return ("the title \(ids(t))\(says.isEmpty ? "" : " “\(says.count > 32 ? says.prefix(30) + "…" : says)”")", Show.span(from, to), lanes(t))
        }
    }

    /// The same as a list: "c2 “beach”, the title c7–c10 “Ada Lovelace” and 3 more", and how many that are.
    static func some(_ clips: [Clip], _ c: Comp, _ limit: Int) -> (text: String, count: Int) {
        let n = grouped(clips, c).map(\.name)
        return (n.count > limit ? n.prefix(limit - 1).joined(separator: ", ") + " and \(n.count - limit + 1) more" : Read.list(n), n.count)
    }

    static func lanes(_ parts: [Clip]) -> String {
        let parts = parts.filter { !Carrier.isOne($0) }
        guard let a = parts.map(\.lane).min(), let b = parts.map(\.lane).max(), a < b else { return "on " + Show.lane(parts.first?.lane ?? 0) }
        return "on lanes \(a) to \(b)"
    }

    /// The lane that clips go to together, and the one of theirs that gets there: the lowest, or below the main lane the highest. So none of them ends
    /// up in the main lane by the way, where it would push the pictures on. `up`: so many lanes higher; past the main lane they go as a whole.
    static func aim(_ clips: [Clip], _ lane: Int?, up: Int? = nil, _ c: Comp, _ call: Call) -> (from: Int, to: Int?) {
        let seen = clips.filter { $0.kind != .audio }, all = (seen.isEmpty ? clips : seen).map(\.lane)
        guard let low = all.min(), let high = all.max() else { return (0, lane) }
        if let up {
            // (With other clips beside it a title can lie on one side of the main lane, and those on the other.)
            let enters = clips.contains { $0.lane + up == 0 && !parts($0.id, c).isEmpty }
            return low < high && (enters || low * high > 0 && (low + up) * (high + up) <= 0) ? up < 0 ? (high, -1) : (low, 1) : (low, low + up)
        }
        if lane == 0, low != 0, low < high, clips.contains(where: { !parts($0.id, c).isEmpty }) {
            call.warn("The main lane shows one clip at a time, and a title has several at once, so it lies above the main lane.")
            return (low, 1)
        }
        let lane = Spot.layer(lane, clips, c, call)
        return (lane ?? 0 < 0 ? high : low, lane)
    }

    /// A clip of a title with the time of all of it, and its lowest lane: what comes after one of them comes after the title.
    /// - Parameter free: only those of it that aren't locked, for what was done without the others.
    static func asOne(_ k: Clip, _ c: Comp, free: Bool = false) -> Clip {
        let all = parts(k.id, c), some = free ? all.filter { !Carrier.isOne($0) && !c.isLocked($0) } : all, t = some.isEmpty ? all : some
        guard let a = t.map(\.start).min(), let b = t.map(\.end).max(), let low = t.map(\.lane).min() else { return k }
        var k = k
        (k.start, k.duration, k.lane) = (a, b - a, low)
        return k
    }

    /// What it says, then what else it is made of: "c4 text “Ada Lovelace”, c5 text “Mathematician”, c2 shape “Line”, c3 shape “Window”".
    static func contents(_ parts: [Clip]) -> String {
        let first = main(parts), texts = parts.filter { $0.id == first?.id } + parts.filter { $0.kind == .text && $0.id != first?.id }, rest = parts.filter { $0.kind != .text && !Carrier.isOne($0) }
        let list = (texts.count > 8 ? Array(texts.prefix(7)) : texts).map { k in "\(k.id) text “\(k.says.prefix(60))”\(marks(k))" }
        return (list + (texts.count > 8 ? ["\(texts.count - 7) more texts"] : []) + rest.map { "\($0.id) \($0.kind.rawValue) “\($0.name)”\(marks($0))" } + (Carrier.of(parts).map { ["\($0.id) moves all of it {\(Carrier.about($0))}"] } ?? [])).joined(separator: ", ")
    }

    /// The line of an outline: "title c2–c5 0:01.00–0:04.00 on lanes 1 to 4: c4 text “Ada Lovelace”, …".
    static func line(_ parts: [Clip]) -> String {
        let edges = [("starts", parts.compactMap(\.transitionIn)), ("ends", parts.compactMap(\.transitionOut))].compactMap { w, t in
            t.first.map { " <\(w) with \(EffectRegistry.shared[$0.type]?.name ?? $0.type) \(Show.seconds($0.duration))>" }
        }
        return "title \(ids(parts)) \(Show.span(parts.map(\.start).min() ?? 0, parts.map(\.end).max() ?? 0)) \(lanes(parts)): \(contents(parts))\(edges.joined())"
    }

    /// What somebody added to a part of it.
    private static func marks(_ k: Clip) -> String {
        let fx = k.effects.map { "\(Show.effect($0, k))\($0.enabled ? "" : " (off)")" }
        return (fx.isEmpty ? "" : " [effects: \(fx.joined(separator: ", "))]") + (k.enabled ? "" : " {switched off}") + (k.locked ? " {locked}" : "")
    }

    // MARK: Where it is

    /// The box around clips, each as it is in the middle of its time. Windows aren't seen, and a veil over the whole frame isn't anywhere.
    static func box(_ clips: [Clip], _ p: Project, _ c: Comp) -> Box? {
        let windows = Set(c.clips.compactMap { $0.matte?.clip })
        var out: Box?
        for k in clips where k.enabled && k.kind != .null && !windows.contains(k.id) && !(k.kind == .text && !Check.isText(k, c)) {
            guard let b = Sizing.box(k, p, c, at: k.start + k.duration / 2), b.max.x - b.min.x < c.size.x * 0.98 || b.max.y - b.min.y < c.size.y * 0.98 else { continue }
            out = out.map { (Vec2(min($0.min.x, b.min.x), min($0.min.y, b.min.y)), Vec2(max($0.max.x, b.max.x), max($0.max.y, b.max.y))) } ?? b
        }
        return out
    }

    /// Changes the clips of a title that don't hang on another one of them: those come along by themselves.
    private static func change(_ parts: [Clip], _ comp: ID, in p: inout Project, _ f: (inout Clip) -> Void) {
        let ids = Set(parts.map(\.id))
        for x in parts where !(x.parent.map(ids.contains) ?? false) { Edits.change(x.id, comp, in: &p, f) }
    }

    static func shift(_ parts: [Clip], _ by: Vec2, _ comp: ID, in p: inout Project) { change(parts, comp, in: &p) { $0.props["position"] = $0.prop("position").grown(1, by) } }

    /// What stays where it is when a title gets another size. One in a corner grows away from the edges that it is close to. (One about as wide as
    /// the frame is close to both, and stays in the middle even when one of them is a hair closer.)
    private static func still(_ a: Double, _ b: Double, _ frame: Double) -> Double {
        let before = a + frame / 2, after = frame / 2 - b
        return abs(before - after) < frame * 0.1 ? (a + b) / 2 : before < after * 0.5 ? a : after < before * 0.5 ? b : (a + b) / 2
    }

    /// How many times larger it can get without sticking out of the frame.
    static func room(_ b: Box, _ c: Comp) -> Double {
        func most(_ a: Double, _ b: Double, _ frame: Double) -> Double {
            let m = still(a, b, frame)
            return min(m > a ? (m + frame / 2) / (m - a) : .infinity, b > m ? (frame / 2 - m) / (b - m) : .infinity)
        }
        return min(most(b.min.x, b.max.x, c.size.x), most(b.min.y, b.max.y, c.size.y))
    }

    /// How large a clip of a title is shown, with what it hangs on in there: 1.5 at a scale of 150 %. (What pops in begins with 0.)
    private static func shown(_ k: Clip, _ parts: [Clip]) -> Double {
        var by = 1.0, next: Clip? = k, seen: Set<ID> = []
        while let x = next, seen.insert(x.id).inserted { by *= abs(x.prop("scale").largest) / 100; next = x.parent.flatMap { i in parts.first { $0.id == i } } }
        return by
    }

    static func grow(_ parts: [Clip], _ k: Double, from b: Box, _ c: Comp, in p: inout Project) {
        let m = Vec2(still(b.min.x, b.max.x, c.size.x), still(b.min.y, b.max.y, c.size.y))
        change(parts, c.id, in: &p) { x in
            x.props["position"] = x.prop("position").grown(k, m * (1 - k))
            x.props["scale"] = x.prop("scale").grown(k)
        }
    }

    // MARK: Settings

    private enum Common { case place, scale, size, turn, start, end, duration, lane }
    private static func common(_ name: String) -> Common? {
        switch Easing.key(name) {
        case "position", "pos", "xy", "location", "translate", "x", "y", "positionx", "positiony", "center", "centered", "centre": return .place
        case "scale", "zoom": return .scale
        case "rotation", "rotate", "angle", "rotationz", "rotationx", "rotatex", "xrotation", "tilt", "rotationy", "rotatey", "yrotation", "swing", "depth", "z": return .turn
        case "start", "at", "starttime": return .start
        case "end": return .end
        case "duration", "length": return .duration
        case "lane", "track", "layer": return .lane
        default: return nil
        }
    }
    /// Whether a setting is one of the whole title. Colors, words and fonts belong to the clip that is named.
    static func isCommon(_ name: String) -> Bool { common(name) != nil }
    static func isPlace(_ name: String) -> Bool { common(name) == .place }

    /// Whether a setting is the size of all of a title: when that is what was named, as a title or with all of its lines. The same size for each of
    /// them would lay them over each other, and let them stick out of their boxes. One line by its name gets its size alone.
    static func isSize(_ name: String, of title: [Clip], _ ids: [ID], isNamed: Bool, _ c: Comp) -> Bool {
        guard ["size", "fontsize", "textsize"].contains(Easing.key(name)), case let seen = seen(title, c).compactMap({ c.clip($0.id) }), seen.count > 1, main(seen) != nil else { return false }
        // (Words that are there twice, like those that a karaoke fills with color, lie on each other with any size.)
        if seen.allSatisfy({ k in k.kind == .text && ["text", "size", "position", "scale"].allSatisfy { k.prop($0) == seen[0].prop($0) } }) { return false }
        let lines = seen.filter { $0.kind == .text }
        return (isNamed || lines.count > 1 ? lines : seen).allSatisfy { ids.contains($0.id) }
    }

    /// Whether a call means a title without naming its lines: as what was made last, or as what a step of its batch made.
    static func isMeant(_ title: [Clip], _ call: Call) -> Bool {
        let made = call.draft?.named ?? []
        return !title.isEmpty && (Finder.newest.contains(Easing.key(call["clip"]?.text ?? "")) || title.allSatisfy { Carrier.isOne($0) || made.contains($0.id) })
    }

    /// A size that moves, for all of a title, as the scale of the title. nil when only a line of it is meant.
    static func scaled(_ name: String, _ clips: [Clip], _ f: Finder, _ call: Call) -> Detour? {
        let title = clips.first.map { parts($0.id, f.comp).filter { !Carrier.isOne($0) } } ?? [], ids = title.map(\.id), isNamed = ["title", "thetitle"].contains { Easing.key(call["clip"]?.text ?? "").hasPrefix($0) }
        guard clips.allSatisfy({ ids.contains($0.id) }), isSize(name, of: title, isMeant(title, call) ? ids : clips.map(\.id), isNamed: isNamed, f.comp), let k = main(title), case let size = k.prop("size").value.number * shown(k, title), size > 0.01 else { return nil }
        // (“200%” and “bigger” say the same of both.)
        func percent(_ j: JSON) -> JSON {
            let v = Call.unpacked(j).object?.first { Easing.key($0.key) == Easing.key(name) }?.value ?? j
            return "+-−*x×".contains(v.text?.first ?? " ") ? v : Read.number(v).flatMap { ["", "px"].contains($0.unit) ? .string("\(($0.value / size * 100).tidy)%") : nil } ?? v
        }
        var more: [String: JSON] = ["property": "scale", "clip": .string(title.filter { !f.comp.isLocked($0) }.map(\.id).joined(separator: ", "))]
        for n in ["from", "to"] { if let j = call[n] { more[n] = percent(j) } }
        if let j = call["keyframes"] {
            guard let list = try? Motion.points(j, name, all: true, note: { _ in }) else { return nil }
            more["keyframes"] = .array(list.map { x in .object((["time": x.time, "value": percent(x.value), "ease": x.ease.map { .string($0) }] as [String: JSON?]).compactMapValues { $0 }) })
        }
        return call.handed(to: "animate", without: "property", more, "“\(name)” of all of a title is its “scale”, so that its lines keep their proportions: at 100% \(k.label) is \(size.short) px large.")
    }

    /// What of a title can be changed. (The clip that moves it as a whole is nothing that anybody sees and locks.)
    static func free(_ title: [Clip], _ c: Comp) -> [Clip] { title.filter { Carrier.isOne($0) || !c.isLocked($0) } }

    /// Why a title can't do something while clips in it are locked, and the calls that unlock them.
    static func held(_ title: [Clip], _ shut: [Clip], _ what: String, _ f: Finder) -> CommandError {
        CommandError("The title \(ids(title)) can't \(what) while \(Finder.some(shut)) in it \(shut.count == 1 ? "is" : "are") locked. Unlock with \(f.unlock(shut)), if that is wanted.")
    }

    /// Those that are locked and wouldn't stay as they are when the rest of the title gets something else: they hang on it, or are seen through it.
    /// (Through a window that is there at another time nothing is seen, whichever of the two is locked.)
    private static func tied(_ what: Common, _ title: [Clip], _ c: Comp) -> [Clip] {
        let free = free(title, c), place = [.place, .scale, .size, .turn].contains(what)
        func through(_ a: Clip, _ b: Clip) -> Bool { a.matte?.clip == b.id }
        func hangs(_ a: Clip, _ b: Clip) -> Bool { through(a, b) || a.parent == b.id && (place || b.props.values.contains(where: \.isAnimated)) }
        return what == .lane ? [] : title.filter { k in !Carrier.isOne(k) && c.isLocked(k) && free.contains { hangs(k, $0) || through($0, k) || place && hangs($0, k) } }
    }

    /// Words that are seen through another clip of their title are gone from the picture when one of the two is locked and the other one goes to another time.
    static func stay(_ title: [Clip], _ c: Comp, _ what: String, _ f: Finder) throws {
        if case let tied = tied(.start, title, c), !tied.isEmpty { throw held(title, tied, what, f) }
    }

    /// Why a title can't be somewhere else in time. nil when what is free in it can go alone.
    static func stuck(_ title: [Clip], _ what: String, _ f: Finder) -> CommandError? {
        let tied = tied(.start, title, f.comp)
        return tied.isEmpty ? nil : held(title, tied, what, f)
    }

    /// One setting of a whole title. nil when it was like that already. What is locked in it stays as it is.
    static func set(_ name: String, _ v: JSON, _ title: [Clip], named: [ID], _ s: Setter, in p: inout Project) throws -> String? {
        guard let what = common(name) ?? (["size", "fontsize", "textsize"].contains(Easing.key(name)) ? .size : nil), let c = p.comp(s.comp), case let all = title.compactMap({ c.clip($0.id) }), !all.isEmpty else { return nil }
        let before = p, f = Finder(project: p, comp: c, open: s.call.open, call: s.call).here(), shut = all.filter { !Carrier.isOne($0) && c.isLocked($0) }, tied = tied(what, all, c)
        if !shut.isEmpty, free(all, c).allSatisfy(Carrier.isOne) { _ = try f.unlocked(shut) }
        let told = s.call.warnings.count, done = try set(what, name, v, all, named: named, s, f, in: &p)
        if !tied.isEmpty, !(done ?? "").isEmpty { p = before; s.call.unsay(after: told); throw held(all, tied, "get another “\(name)”", f) }
        return done
    }

    private static func set(_ what: Common, _ name: String, _ v: JSON, _ title: [Clip], named: [ID], _ s: Setter, _ f: Finder, in p: inout Project) throws -> String? {
        let c = f.comp, parts = free(title, c), from = parts.map(\.start).min() ?? 0, to = parts.map(\.end).max() ?? 0, v = what == .place ? Read.parts(v, of: [v], name, note: s.call.warn) : v
        guard let first = parts.first else { return nil }
        let carrier = Carrier.of(parts)
        if what == .turn || what == .place && carrier != nil || what == .scale && carrier?.prop("scale").isAnimated ?? false {
            let middle = Easing.key(name).hasPrefix("cent"), v = middle ? "center" : v, one = parts.first { k in named.count == 1 && k.id == named[0] && !Carrier.isOne(k) }
            let seen = what == .scale ? one ?? main(parts) : v.text.flatMap(ParamSpec.namedSpot) == nil ? one : nil
            let value = what == .place && Setter.isPoint(name) ? box(parts, p, c).flatMap { s.corner(v, size: $0.max - $0.min, letters: true, c) } ?? v : v
            return try Carrier.change(title, seen: seen, s.comp, s.call, in: &p) { k, p in try s.set(k.id, middle ? "position" : name, value, in: &p) }
        }
        switch what {
        case .turn: return nil
        case .start:
            let t = max(0, try f.time(v["time"] ?? v, name)), until = try v["end"].map { try f.time($0, "end") } ?? t + to - from
            guard until > t else { throw CommandError("“end” (\(Show.time(until))) has to be after “start” (\(Show.time(t))).") }
            let moved = try trim(parts, start: t, end: until, s.call, s.comp, in: &p)
            return [moved, try v["lane"].flatMap { try set("lane", $0, title, named: named, s, in: &p) }].compactMap { $0 }.joined(separator: ", ")
        case .end: return try trim(parts, start: from, end: try f.time(v, name), s.call, s.comp, in: &p)
        case .duration:
            guard case let d = try f.time(v, name), d > 0 else { throw CommandError("“\(name)” has to be more than 0 seconds.") }
            return try trim(parts, start: from, end: from + d, s.call, s.comp, in: &p)
        case .lane:
            guard let n = Setter.lane(v, c, own: Set(parts.map(\.id))) else { throw CommandError("“lane” is a number: 0 is the main lane, 1, 2… lie above it, -1, -2… below.") }
            // (`lay` keeps their order where they have to give way.)
            let go = aim(parts, n, c, s.call), goal = go.to ?? n
            Timeline.move(Set(parts.map(\.id)), by: 0, lanes: goal - go.from, comp: s.comp, in: &p)
            guard let k = parts.first(where: { $0.lane == go.from }), let c = p.comp(s.comp), let now = c.clip(k.id)?.lane, now != go.from else { return nil }
            let new = parts.compactMap { c.clip($0.id) }, all = lanes(new), start = new.map(\.start).min() ?? from
            if now != goal { s.call.warn("Lane \(goal) has no room there, so the title is \(all).") }
            Spot.tellUnseen(new.map(\.id), since: nil, s.call, s.comp, in: p)
            return "moved to \(abs(start - from) > c.frame / 2 ? "\(Show.span(start, new.map(\.end).max() ?? to)) \(all)" : String(all.dropFirst(3)))"
        case .place:
            guard let b = box(parts, p, c) else { return nil }
            let size = b.max - b.min, middle = (b.min + b.max) * 0.5, v = Easing.key(name).hasPrefix("cent") ? "center" : v
            // One of its clips with numbers: that one goes there, and the rest keeps its distance. Else the whole title is what is placed.
            let one = named.count == 1 && v.text.flatMap(ParamSpec.namedSpot) == nil ? parts.first { k in k.id == named[0] && !parts.contains { $0.id == k.parent } } : nil
            let e = Evaluator(project: p, comp: c), old = one.map { e.value($0, "position", at: $0.duration / 2).point } ?? middle
            let k = one ?? first, slot = try f.slot(Easing.key(name).hasPrefix("cent") ? "position" : name, k, value: v)
            let scene = Read.Scene(frame: c.size, size: size, rate: c.rate, length: to - from)
            let value = slot.part == nil ? s.corner(v, size: size, letters: true, c) ?? v : v
            let new = slot.merged(try Read.value(value, slot.reading, old: slot.reading(.point(old)), name: slot.name, scene, note: s.call.warn), over: .point(old))
            guard (new.point - old).length > 0.005 else { return nil }
            shift(parts, new.point - old, s.comp, in: &p)
            return "\(slot.name) \(slot.show(.point(old))) → \(slot.show(new))"
        case .scale:
            guard let b = box(parts, p, c), let k = parts.first(where: { $0.kind == .text && named.contains($0.id) }) ?? parts.first(where: { $0.kind == .text }) ?? parts.first(where: { $0.kind != .null }) else { return nil }
            let slot = try f.slot(name, k, value: v), own = Evaluator(project: p, comp: c).value(k, "scale", at: k.duration / 2).point
            let old = Value.point(own * ((carrier?.prop("scale").value.point.x ?? 100) / 100))
            let new = try Read.value(v, slot.reading, old: old, name: slot.name, f.scene(k), note: s.call.warn)
            guard old.point.x > 0.01, new.point.x > 0.01 else { throw CommandError("A title can only get a scale above 0. To make it go use delete_clips, or fade it out.") }
            guard abs(new.point.x - old.point.x) > 0.005 else { return nil }
            grow(parts, new.point.x / old.point.x, from: b, c, in: &p)
            return "\(slot.name) \(slot.show(old)) → \(slot.show(new))"
        case .size:
            guard let b = box(parts, p, c), let k = main(parts) else { return nil }
            let slot = try f.slot(name, k, value: v), scale = shown(k, parts), old = Value.number(k.prop("size").value.number * scale)
            let new = try Read.value(v, slot.reading, old: old, name: slot.name, f.scene(k), note: s.call.warn)
            guard old.number > 0.01, new.number > 0.01, abs(new.number - old.number) > 0.05 else { return nil }
            grow(parts, new.number / old.number, from: b, c, in: &p)
            s.call.warn("\(k.label) is \(slot.show(new)) large now. All of the title was scaled, so the rest keeps its proportions.")
            let scales = try f.slot("scale", k), now = scale * new.number / old.number
            return "scale \(scales.show(.point(Vec2(scale, scale) * 100))) → \(scales.show(.point(Vec2(now, now) * 100)))"
        }
    }

    /// Where the clips of a title are with other edges, and the one that would have no time left.
    private static func edges(_ parts: [Clip], by: Double, long: Double, _ c: Comp) -> (plan: [ID: Clip]?, spans: [(start: Double, end: Double)], lost: Clip?) {
        let from = parts.map(\.start).min() ?? 0, to = parts.map(\.end).max() ?? 0, more = long - (to - from), late = max(0.3, (to - from) * 0.1)
        let plan = abs(more) > 1e-6 ? designed(parts, start: from + by, duration: long, c) : nil
        let now = parts.map { k -> (start: Double, end: Double) in
            if let d = plan?[k.id] { return (d.start, d.end) }
            return (k.start + by, max(0, to - k.end) < late ? k.end + by + more : min(k.end + by, from + by + long))
        }
        return (plan, now, zip(parts, now).first { $1.end < $1.start + c.frame * 0.5 }?.0)
    }

    /// Whether a title can end at a moment. What comes in piece by piece needs its time.
    static func canEnd(_ parts: [Clip], at end: Double, _ c: Comp) -> Bool {
        guard let from = parts.map(\.start).min(), case let long = c.snapToFrame(end - from), long > c.frame / 2 else { return false }
        return edges(parts, by: 0, long: long, c).lost == nil
    }

    /// Gives a title other edges. A new start moves all of it, so what comes in piece by piece keeps its rhythm. A new end is that of the clips
    /// that last until the end; what shows only for a while keeps its time.
    static func trim(_ parts: [Clip], start: Double, end: Double, _ call: Call, _ comp: ID, in p: inout Project) throws -> String? {
        guard let c = p.comp(comp), let from = parts.map(\.start).min(), let to = parts.map(\.end).max() else { return nil }
        let by = c.snapToFrame(start) - from, long = c.snapToFrame(end - start), more = long - (to - from)
        guard abs(by) > 1e-6 || abs(more) > 1e-6 else { return nil }
        let (plan, now, lost) = edges(parts, by: by, long: long, c)
        if let k = lost { throw CommandError("\(Show.seconds(long)) is too short for this title: its “\(k.name)” only comes after \(Show.seconds(k.start - from)).") }
        // All of it goes up together where a lane has no room, or down below the main lane.
        let ids = Set(parts.map(\.id)), step = parts.allSatisfy { $0.lane < 0 } ? -1 : 1
        var up = 0
        while zip(parts, now).contains(where: { !Timeline.isFree($0.lane + up, $1.start, $1.end, in: c, except: ids) || c.lane($0.lane + up).locked }) { up += step }
        for (k, n) in zip(parts, now) {
            Edits.change(k.id, comp, in: &p) { x in
                if let d = plan?[k.id] { x = d }
                x.start = max(0, c.snapToFrame(n.start)); x.duration = max(c.frame, c.snapToFrame(n.end - n.start)); x.lane += up
                if plan?[k.id] == nil { x.keepEnds(from: k.duration, head: 0, frame: c.frame) }
            }
        }
        p.edit(comp) { Timeline.pack(&$0) }
        tellCount(p.comp(comp).map { c in parts.compactMap { c.clip($0.id) } } ?? [], from: count(parts), call)
        if up != 0 { call.warn("There was no room on its lanes, so the title went \(up > 0 ? "up" : "down") by \(Read.count(abs(up), "lane")).") }
        return "\(abs(more) > 1e-6 ? "\(Show.seconds(to - from)) → \(Show.seconds(long)) long" : "moved") (\(Show.span(from + by, from + by + long)))"
    }

    /// The number that a countdown begins with.
    static func count(_ parts: [Clip]) -> Int? { parts.first { $0.kind == .text && !$0.prop("text").keys.isEmpty }.flatMap { Int($0.says) } }

    /// What it is to count from: 10 in "10", "10 s", "0:10", "10-1" and "Starts in 10".
    static func countFrom(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains("%"), let d = TimeText.read(.string(t), rate: FrameRate(30), length: 0), d >= 0.5, d < 1e6 { return Int(d.rounded()) }
        let first = t.drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(first)
    }

    /// Each of its numbers shows for a moment at least, so one that is too short for all of them begins with a lower one.
    static func tellCount(_ parts: [Clip], from wanted: Int?, _ call: Call) {
        guard let wanted, let now = count(parts), now < wanted else { return }
        let steps = min(wanted, 99) + (parts.filter { $0.kind == .text }.count > 1 ? 1 : 0)
        call.warn("It counts from \(now), not from \(wanted): \(now == 99 ? "that is the most it can" : "a number shows for at least 0.12 s, so for \(min(wanted, 99)) it has to last \(Show.seconds((Double(steps) * 1.2).rounded(.up) / 10))").")
    }

    /// Another number for a countdown to begin with: all that come after it are made from it. nil for other texts, "" when it is that one already.
    static func recount(_ k: Clip, _ s: String, _ c: Comp, _ call: Call, in p: inout Project) throws -> String? {
        guard let use = TitleUse.find(k.id, in: c), use.counts(k.id) else { return nil }
        let row = use.clips.compactMap { c.clip($0) }, first = count([k]) ?? 3, from = row.map(\.start).min() ?? k.start, long = (row.map(\.end).max() ?? k.end) - from
        guard let n = countFrom(s), n > 0 else {
            let anew: JSON = ["title": .string(use.preset.name), "texts": .list([String(first), s]), "at": .number(from.tidy), "duration": .number(long.tidy)]
            let way = use.clip(of: 1).map { Show.call("set", ["clip": .string($0), "text": .string(s)]) } ?? "\(Show.call("delete_clips", ["clip": .string(k.id)])), then \(Show.call("add_title", anew))"
            throw CommandError("\(k.label) counts down, so it takes a number. To show “\(s)” after it: \(way).")
        }
        if n == first { return "" }
        let was = p
        Edits.change(k.id, c.id, in: &p) { $0.props["text"] = Prop(.text(String(n))) }
        TitleUse.follow(from: was, to: &p, lines: false)
        let now = p.comp(c.id).map { c in row.compactMap { c.clip($0.id) } } ?? []
        tellCount(now, from: n, call)
        return count(now).map { $0 == first ? "" : "counts from \($0) now" }
    }

    /// The design of a title knows when its words come and go, whatever its length. This gives its clips the times for another one. What
    /// somebody changed by hand stays. nil when they aren't as a design made them. `head` is how much is gone at their start.
    static func designed(_ parts: [Clip], start: Double, duration: Double, head: Double = 0, _ c: Comp) -> [ID: Clip]? { designed(parts, (start, duration), head, c, in: c)?.clips }

    /// And it knows where its lines go in any frame. `frame` is the same composition in another size, with its clips scaled for it. `moved`:
    /// somebody had put the title where it is.
    static func designed(_ parts: [Clip], _ c: Comp, in frame: Comp) -> (clips: [ID: Clip], moved: Bool)? { designed(parts, nil, 0, c, in: frame) }

    private static func designed(_ parts: [Clip], _ span: (start: Double, duration: Double)?, _ head: Double, _ c: Comp, in new: Comp) -> (clips: [ID: Clip], moved: Bool)? {
        let parts = parts.filter { !Carrier.isOne($0) }
        guard let first = parts.first, first.kind == .text || parts.count > 1, let use = TitleUse.find(first.id, in: c), let from = parts.map(\.start).min(), let to = parts.map(\.end).max() else { return nil }
        // A space leaves a line out.
        let texts = use.texts.map { t in t.flatMap { $0.isEmpty ? nil : $0 } ?? " " }
        func build(_ s: Double, _ d: Double, _ c: Comp) -> [Clip] {
            use.preset.build(texts, .init(comp: c, start: s, duration: d, color: use.color)).sorted { ($0.lane, $0.start) < ($1.lane, $1.start) }
        }
        let was = build(from, to - from, c), then = build(span?.start ?? from, span?.duration ?? to - from, new), near = c.frame * 0.6, frame = Vec2(new.size.x / c.size.x, new.size.y / c.size.y)
        guard was.count == parts.count, zip(parts, was).allSatisfy({ $0.kind == $1.kind && abs($0.start - $1.start) < near && abs($0.end - $1.end) < near }),
              then.count == was.count, zip(was, then).allSatisfy({ $0.kind == $1.kind && $0.name == $1.name }) else { return nil }
        // Somebody may have made it larger and put it elsewhere. (What pops in begins with a scale of 0.)
        let places = zip(parts, was).map { k, b -> (grow: Double, by: Vec2) in
            let mine = k.prop("scale").largest, theirs = b.prop("scale").largest, grow = theirs > 0.01 && mine > 0.01 ? mine / theirs : 1
            return (grow, k.prop("position").first - b.prop("position").first * grow)
        }
        var out: [ID: Clip] = [:]
        for (i, k) in parts.enumerated() {
            let b = was[i], n = then[i], (grow, by) = places[i]
            var x = new.clip(k.id) ?? k
            x.start = n.start; x.duration = n.duration
            // What isn't from the design goes along with the edge it is at, as everywhere.
            func byHand(_ key: String) -> Bool {
                let part = key.split(separator: ".").map(String.init), id = part.last ?? ""
                if part.count == 2 { return b.prop(id).keys.isEmpty }
                return k.effects.firstIndex { $0.id == part[1] }.map { $0 >= b.effects.count || b.effects[$0].params[id]?.keys.isEmpty ?? true } ?? true
            }
            if head != 0 { x.eachProp { key, q in if byHand(key) { q.shiftKeys(by: -head) } } }
            x.keepEnds(from: k.duration, head: head, frame: c.frame, byHand)
            for id in Set(b.props.keys).union(n.props.keys).union(b.parent == nil ? ["position", "scale"] : []) where id != "text" {
                guard let s = k.spec(id) else { continue }
                if b.prop(id).keys.isEmpty, !k.prop(id).keys.isEmpty { continue }
                let g = id == "position" || id == "scale" ? grow : 1, by = id == "position" ? by : .zero
                x.props[id] = k.prop(id).timed(like: b.prop(id), as: n.prop(id), g, by, Vec2(by.x * frame.x, by.y * frame.y), else: x.prop(id), path: id == "position")
                if x.props[id] == Prop(s.def) { x.props[id] = nil }
            }
            // A word that counts or changes by keyframes.
            if !k.prop("text").keys.isEmpty { x.props["text"] = k.prop("text").timed(like: b.prop("text"), as: n.prop("text"), else: x.prop("text")) }
            for (j, e) in b.effects.enumerated() where j < k.effects.count && j < n.effects.count && k.effects[j].type == e.type && n.effects[j].type == e.type {
                for (id, q) in e.params { if let mine = k.effects[j].params[id], mine.keys.isEmpty == q.keys.isEmpty, let z = n.effects[j].params[id], let now = x.effects[j].params[id] { x.effects[j].params[id] = mine.timed(like: q, as: z, else: now) } }
            }
            out[k.id] = x
        }
        return (out, zip(was, places).contains { $0.parent == nil && $1.by.length > 1 })
    }

    // MARK: Texts beside each other

    /// New text that nobody gave a place, and that would lie on text that is there at the same time, goes below that, or above it where there is no
    /// room. A title and its subtitle both come in the middle, and many designs have their lines where captions are.
    static func dodge(_ ids: [ID], _ comp: ID, in p: inout Project) -> (below: Bool, others: [Clip])? {
        guard let c = p.comp(comp) else { return nil }
        let own = ids.compactMap { c.clip($0) }, mine = Set(ids), hit = own.flatMap { Check.crossing($0, p, c, except: mine) }
        guard !hit.isEmpty, let b = box(own, p, c), b.max.x - b.min.x < c.size.x * 0.96, let from = own.map(\.start).min(), let to = own.map(\.end).max() else { return nil }
        // All that can be read during that time, each with the box it stands in.
        let texts = c.clips.filter { !mine.contains($0.id) && Check.isText($0, c) && min($0.end, to) - max($0.start, from) > 0.15 }
        let there = texts.compactMap { o in box([o] + parts(o.id, c).filter { $0.kind != .text && min($0.end, o.end) - max($0.start, o.start) > o.duration / 2 }, p, c) }
        let gap = c.size.y * 0.016, margin = Read.margins(c.size), high = margin.top - c.size.y / 2, low = c.size.y / 2 - margin.bottom
        func free(_ d: Double) -> Bool {
            let top = b.min.y + d, bottom = b.max.y + d
            return top >= high && bottom <= low && !there.contains { o in b.min.x < o.max.x && b.max.x > o.min.x && top < o.max.y + gap - 1 && bottom > o.min.y - gap + 1 }
        }
        let down = there.map { ($0.max.y + gap - b.min.y).rounded(.up) }.filter { $0 > 0 }.sorted(), up = there.map { ($0.min.y - gap - b.max.y).rounded(.down) }.filter { $0 < 0 }.sorted(by: >)
        guard let d = (down + up).first(where: free) else { return nil }
        shift(own, Vec2(0, d), comp, in: &p)
        var seen: Set<ID> = []
        return (d > 0, hit.filter { seen.insert($0.id).inserted })
    }

    /// The same, with a note about it.
    static func dodge(_ ids: [ID], _ comp: ID, _ call: Call?, in p: inout Project) {
        guard let r = dodge(ids, comp, in: &p), let c = p.comp(comp) else { return }
        let who = ids.count == 1 ? c.clip(ids[0])?.label ?? ids[0] : "The title"
        call?.warn("\(who) stands \(r.below ? "below" : "above") \(Finder.some(r.others, 3)), because both show at the same time. “position” puts it elsewhere, “at” to another time.")
    }

    /// After the frame got another shape: texts that lie on each other now and didn't before make way, captions first.
    static func settle(from old: Project, _ comp: ID, _ call: Call?, in p: inout Project) {
        guard let a = old.comp(comp), let b = p.comp(comp) else { return }
        var captions: [[ID]] = [], others: [[ID]] = [], seen: Set<ID> = []
        for k in b.clips.sorted(by: { ($0.lane, $1.start) > ($1.lane, $0.start) }) where k.kind == .text && !seen.contains(k.id) {
            let t = parts(k.id, b), ids = t.isEmpty ? [k.id] : t.map(\.id), all = Set(ids)
            seen.formUnion(ids)
            guard ids.compactMap(a.clip).allSatisfy({ Check.crossing($0, old, a, except: all).isEmpty }) else { continue }
            if k.notes == Structure.note { captions.append(ids) } else { others.append(ids) }
        }
        dodge(captions: captions, comp, call, in: &p)
        for ids in others { dodge(ids, comp, call, in: &p) }
    }

    /// Dodging for captions: only those that something else is in the way of go up, and one note tells about all of them.
    static func dodge(captions: [[ID]], _ comp: ID, _ call: Call?, in p: inout Project) {
        var moved: [ID] = [], below = false, others: [Clip] = []
        for ids in captions {
            guard let r = dodge(ids, comp, in: &p), let first = ids.first else { continue }
            moved.append(first); below = r.below
            for o in r.others where !others.contains(where: { $0.id == o.id }) { others.append(o) }
        }
        if moved.isEmpty { return }
        call?.warn("\(moved.count == captions.count ? "The captions stand" : "\(Read.count(moved.count, "caption")) (\(moved.prefix(4).joined(separator: ", "))\(moved.count > 4 ? "…" : "")) \(moved.count == 1 ? "stands" : "stand")") \(below ? "below" : "above") \(Finder.some(others, 3)), because both show at the same time. “position” puts them elsewhere.")
    }
}

extension Prop {
    /// Where it begins.
    fileprivate var first: Vec2 { (keys.first?.v ?? value).point }
    fileprivate var largest: Double { keys.map { abs($0.v.point.x) }.max() ?? abs(value.point.x) }

    /// What a design makes of this for another length or frame, where this is what it had made: `was` became `new`. All of the title may be `k` times
    /// as large and moved `by` so much, which is `then` in the new frame. Where somebody had changed the values, `usual` is what they are now, and only
    /// the times are taken over.
    fileprivate func timed(like was: Prop, as new: Prop, _ k: Double = 1, _ by: Vec2 = .zero, _ then: Vec2 = .zero, else usual: Prop, path: Bool = false) -> Prop {
        if was == new, by == then { return self }
        guard expression == was.expression, keys.count == was.keys.count, zip(keys, was.keys).allSatisfy({ abs($0.t - $1.t) < 0.002 }) else { return usual }
        func placed(_ p: Prop, _ by: Vec2) -> Prop { k != 1 || by != .zero ? p.grown(k, by) : p }
        if isNear(placed(was, by)) { return placed(new, then) }
        var p = usual
        p.retime(new.keys.map(\.t), path: path)
        return p
    }

    /// The same values, whenever they are. (Files round them.)
    fileprivate func isNear(_ o: Prop) -> Bool {
        func near(_ x: Value, _ y: Value) -> Bool {
            guard let p = x.components, let q = y.components, p.count == q.count else { return x == y }
            return zip(p, q).allSatisfy { abs($0 - $1) <= 0.02 + 0.002 * abs($0) }
        }
        return keys.isEmpty ? o.keys.isEmpty && near(value, o.value) : keys.count == o.keys.count && zip(keys, o.keys).allSatisfy { near($0.v, $1.v) }
    }

    /// Every point it goes through `k` times as far from the middle, then moved. Its speeds grow with it.
    func grown(_ k: Double, _ by: Vec2 = .zero) -> Prop {
        var p = self
        func faster(_ e: [Ease]) -> [Ease] { k == 1 ? e : e.map { Ease(speed: $0.speed * k, influence: $0.influence) } }
        p.value = .point(value.point * k + by)
        for i in p.keys.indices {
            p.keys[i].v = .point(keys[i].v.point * k + by)
            p.keys[i].intoEase = faster(keys[i].intoEase)
            p.keys[i].outEase = faster(keys[i].outEase)
            p.keys[i].pathIn = keys[i].pathIn.map { $0 * k }
            p.keys[i].pathOut = keys[i].pathOut.map { $0 * k }
        }
        return p
    }
}
