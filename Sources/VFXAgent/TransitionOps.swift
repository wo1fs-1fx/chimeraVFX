import Foundation
import VFXCore
import VFXRender

extension Op {
    static let transitionOps: [Op] = [
        Op("list_transitions", .transitions, .none, "The transitions, or those that fit some words", [Arg("query", .text, "Words like \"zoom\", \"soft\", \"glitch\"", aliases: ["search", "name", "filter"])],
           aliases: ["transitions"], order: ["query"]) { try Library.effects($0, [.transition]) },
        Op("add_transition", .transitions, .changes, "Puts a transition, like a crossfade, on one cut or on all of them, or as a fade at the start or end of a clip", [
            Arg("transition", .text, "Which one, like \"crossfade\" (the one without it), \"wipe\" or \"slide\"", aliases: ["type", "name", "effect", "kind", "style"]),
            Arg("clip", .clips, "The clip that comes in; its cut to the one before gets the transition. \"all\" for every cut on the main lane", aliases: ["clips", "to", "id", "target", "clip_id", "clip_ids", "between"]),
            Arg("side", .choice(["start", "end", "both"]), "Which side of the clip; start without it", aliases: ["edge", "position", "place", "where"]),
            Arg("at", .time, "Or: the cut nearest to this time, several like \"3, 6, 9\"; \"end\" fades all of the video out", aliases: ["time", "times"]),
            Arg("every", .integer, "2: only every second cut", aliases: ["each", "nth", "step", "every_nth"]),
            Arg("duration", .time, "Seconds; as long as usual without it", aliases: ["length", "seconds"]), Arg("ease", .text, "The curve; without it the one it is made for", aliases: ["easing"]),
            Arg("align", .choice(["center", "start", "end"]), "Over the cut (center), after it (start) or before it (end); without it over the cut, or where there is footage for it"), .settings, .preset, .comp,
        ], aliases: ["transition", "apply_transition", "add_fade", "crossfade", "add_transitions", "fade"], order: ["clip", "transition"], example: ["clip": "c2", "transition": "crossfade", "duration": 0.5],
           reading: Transitions.pair, run: Transitions.add),
        Op("remove_transition", .transitions, .changes, "Takes transitions off", [
            .clips, Arg("side", .choice(["start", "end", "both"]), "Which side of the clip; both without it", aliases: ["edge", "position"]), .comp,
        ], aliases: ["delete_transition", "remove_transitions", "clear_transitions"], order: ["clip"], example: ["clip": "c2"], reading: { given, rest in
            Transitions.pair(&given, &rest)
            if given["clip"] == nil, let b = rest.removeValue(forKey: "between") { given["clip"] = b }
            // "at": 3 names a cut of its own.
            if let t = given.removeValue(forKey: "at") { rest["at"] = t }
            if given["clip"] == nil, rest.contains(where: { k, v in ["at", "time", "times"].contains(Easing.key(k)) || ["transition", "transitions"].contains(Easing.key(k)) && v == "all" }) { given["clip"] = "all" }
        }, run: Transitions.remove),
    ]
}

enum Transitions {
    /// One end of a clip.
    struct Edge: Hashable { let clip: ID; let start: Bool }

    static func def(_ name: String?, note: ((String) -> Void)? = nil) throws -> EffectDef {
        if let name, !name.isEmpty {
            return try Effects.def(name, [.transition], "transition", note: note)
        }
        guard let d = EffectRegistry.shared["crossfade"] ?? Effects.known([.transition]).first else { throw CommandError("There are no transitions in this version.") }
        return d
    }

    /// How many seconds of footage are missing beyond a cut: after the end of the clip that goes, before the start of the one that comes.
    private static func missing(_ place: Transition.Align, _ a: Clip, _ b: Clip, _ duration: Double, _ p: Project) -> Double {
        let after = place == .start ? duration : place == .end ? 0 : duration / 2
        return max(after - Timeline.handles(a, in: p).after, duration - after - Timeline.handles(b, in: p).before)
    }

    /// "from_clip" and "to_clip" name the cut between them.
    @Sendable static func pair(_ given: inout [String: JSON], _ rest: inout [String: JSON]) {
        // {"transition": {"type": "glitch", "duration": 0.5}}
        if let o = given["transition"].map({ Call.unpacked($0) })?.object, let k = o.keys.sorted().first(where: { ["type", "name", "transition", "kind", "style", "id", "effect"].contains(Easing.key($0)) }) {
            given["transition"] = o[k]
            for (n, v) in o where n != k { if let a = Op.find("add_transition")?.arg(n) { given[a.name] = given[a.name] ?? v } else { rest[n] = rest[n] ?? v } }
        }
        // “Crossfade 1s”
        if let n = given["transition"]?.text, case let all = MotionWords.timed(n), all.count == 1, let long = all[0].long {
            given["transition"] = .string(all[0].name)
            given["duration"] = given["duration"] ?? .number(long)
        }
        // "position": 6 is a time.
        if given["at"] == nil, let v = given["side"], v.text?.contains(where: \.isNumber) ?? true, Read.number(v) != nil || TimeText.read(v, rate: FrameRate(30), length: 0) != nil { (given["at"], given["side"]) = (v, nil) }
        // "at": "c5 → c6 at 0:06.00" is a cut as answers write it.
        func isCut(_ v: JSON?) -> Bool { v?.text?.range(of: #"^\s*[cC]\d+\b[^→>]*(→|[-–=]+>)\s*[cC]\d+"#, options: .regularExpression) != nil }
        if given["clip"] == nil, isCut(given["at"]) { given["clip"] = given.removeValue(forKey: "at") }
        if given["clip"] == nil, let k = rest.keys.sorted().first(where: { ["at", "cut"].contains(Easing.key($0)) && isCut(rest[$0]) }) { given["clip"] = rest.removeValue(forKey: k) }
        // How long it takes is no setting of it.
        if given["duration"] == nil, var s = given["settings"]?.object, let d = s.removeValue(forKey: "duration") { (given["duration"], given["settings"]) = (d, .object(s)) }
        if given["clip"] == nil, let k = rest.keys.first(where: { ["all", "allcuts", "allclips", "everycut"].contains(Easing.key($0)) }), rest[k]?.bool == true { (given["clip"], rest[k]) = ("all", nil); return }
        let firsts: Set<String> = ["from", "first", "1", "a", "left", "outgoing", "start", "before", "previous", "prev", "source"], seconds: Set<String> = ["to", "second", "2", "b", "right", "incoming", "end", "after", "next", "target"]
        var ends: [JSON?] = [nil, nil]
        for k in rest.keys.sorted() {
            // "clip1_id", "clipA", "from_clip"
            let w = Op.words(k).flatMap { s in s.count > 1 && s.last?.isNumber == true ? [String(s.dropLast()), String(s.suffix(1))] : [s] }, own = w.filter { !["clip", "clips", "id", "name", "the"].contains($0) }
            guard own.count == 1, let v = rest[k], let s = v.text, Read.number(v) == nil, !["left", "right", "top", "bottom", "up", "down"].contains(Easing.key(s)) else { continue }
            let word = own[0].replacingOccurrences(of: "clip", with: "")
            guard firsts.contains(word) || seconds.contains(word) else { continue }
            // “after_clip” is behind that clip, “clip_after” the one behind the cut.
            let turned = ["before", "after"].contains(word) && w[0] == word
            ends[firsts.contains(word) == turned ? 1 : 0] = v
            rest[k] = nil
        }
        // ("to" and "target" are other names for “clip”.)
        switch (ends[0] ?? (ends[1] == nil ? nil : given["clip"]), ends[1] ?? given["clip"]) {
        case let (a?, b?): given["clip"] = .array([a, b])
        case let (nil, b?): given["clip"] = b
        case let (a?, nil): given["clip"] = a; given["side"] = given["side"] ?? "end"
        default: break
        }
    }

    /// "to": "black" is no clip: a fade to black is at the end, one from black at the start. Says how it was read.
    static func colored(_ given: inout [String: JSON]) -> String? {
        func key(_ names: [String]) -> String? { given.keys.sorted().first { names.contains(Easing.key($0)) } }
        let named = key(["transition", "type", "name", "effect", "kind", "style"]), word = named.flatMap { given[$0]?.text } ?? ""
        let ways = ["from", "to"].compactMap { w in key([w]).flatMap { k in given[k]?.text.map(Easing.key).flatMap { ["black", "white"].contains($0) ? (way: w, key: k, color: $0) : nil } } }
        guard ways.count == 1, let x = ways.first, word.isEmpty || ["fade", "crossfade", "crossdissolve", "dissolve", "dip", "dipto", "diptocolor", "dipto\(x.color)", "fade\(x.way)", "fade\(x.way)\(x.color)", x.way == "to" ? "fadeout" : "fadein"].contains(Easing.key(word)) else { return nil }
        let name = "fade \(x.way) \(x.color)", clip = key(["clip", "clips", "id", "target", "clipid", "clipids", "between"]).flatMap { given[$0] }
        given[x.key] = nil
        given[named ?? "transition"] = .string(name)
        if let clip, !["all", "everything", "main", "mainlane", "lane0"].contains(Easing.key(clip.text ?? "")), key(["side", "edge", "position", "place", "where", "at", "time", "times"]) == nil { given["side"] = x.way == "to" ? "end" : "start" }
        return "“\(x.key)”: “\(x.color)” was read as “transition”: “\(name)”."
    }

    static func add(_ call: Call) throws -> CommandResult {
        let name = try call.text("transition")
        if ["none", "no", "off", "nothing", "notransition", "cut", "hardcut", "plaincut", "straightcut", "simplecut", "jumpcut", "smashcut", "matchcut"].contains(Easing.key(name ?? "")) {
            if try call.finder(try call.project()).comp.clips.allSatisfy({ $0.transitionIn == nil && $0.transitionOut == nil }) {
                call.op.args.forEach { _ = call[$0.name] }
                return CommandResult("Nothing to change: all cuts are plain ones.")
            }
            // All of them would go, which is more than was asked.
            let f = try call.finder(try call.project())
            if let n = try call.integer("every", 1...100), n > 1 {
                let row = cuts(f.comp).map(\.clip.id).enumerated().filter { ($0.offset + 1) % n == 0 }.map(\.element)
                throw CommandError("“every” is for putting transitions on, so nothing was taken off.\(row.isEmpty ? " There \(cuts(f.comp).count == 1 ? "is only one cut" : "are only \(cuts(f.comp).count) cuts") here." : " For every \(n == 2 ? "second" : n == 3 ? "third" : "\(n)th") cut: \(Show.call("remove_transition", ["clip": .string(row.joined(separator: ", ")), "side": "start"])).")")
            }
            // One clip of the main lane is its cut to the one before, here as well.
            var more: [String: JSON] = call.has("clip") ? [:] : ["clip": "all"]
            if call.has("clip"), !call.has("side"), !call.has("at"), let list = try? f.clips(), list.count == 1, list[0].lane == 0 {
                if Timeline.neighbor(list[0], after: false, in: f.comp) != nil { more["side"] = "start" } else if Timeline.neighbor(list[0], after: true, in: f.comp) != nil { more["side"] = "end" }
            }
            if let x = call.handed(to: "remove_transition", without: "transition", more, "A plain cut is one without a transition, so remove_transition was used.") { throw x }
        }
        let d = try call.detoured("transition") { try def(name, note: call.warn) }, dissolve = try def(nil)
        let curve = try Motion.curve(of: call), align = try call.choice("align", ["center", "start", "end"], also: ["middle": "center"])
        // A curve that has no name in the project is kept in numbers.
        let ease = curve.map { c in if c.id == "custom", case .bezier(let b) = c.shape { return "\(b.x1.tidy), \(b.y1.tidy), \(b.x2.tidy), \(b.y2.tidy)" } else { return c.id } }
        let asked = try call.choice("side", ["start", "end", "both"], also: ["in": "start", "out": "end", "begin": "start", "beginning": "start", "before": "start", "after": "end", "startandend": "both"])
        var settings = try call.settings()
        for r in call.takeRest() { settings[r.name] = r.value }
        if let n = try call.text("preset") { settings["preset"] = .string(n) }
        let every = try call.integer("every", 1...100) ?? 1
        let (text, edges, comp): (String, [Edge], ID) = try call.edit { p in
            let f = try call.finder(p)
            // "at": "c2", "side": "end" is where c2 ends, and not the start of the video.
            if !call.has("clip"), let s = call["at"]?.text?.trimmingCharacters(in: .whitespaces) {
                let named = f.comp.clips.filter { Stretch.isID(s) ? $0.id == s.lowercased() : Easing.key($0.name) == Easing.key(s) }
                if named.count == 1, Stretch.isID(s) || (try? f.time(.string(s))) == nil { call.put(.string(named[0].id), as: "clip"); call.forget("at") }
            }
            let list = try call.has("clip") ? f.editable() : [], c = f.here().comp, wish = try f.length("duration")
            // No transition lasts that long: 500 means milliseconds.
            let small = wish.map { w in w >= 50 && call["duration"].flatMap { $0.double ?? $0.text.flatMap(Double.init) } == w } ?? false, given = small ? wish.map { $0 / 1000 } : wish
            if small, let given {
                // (50 of them are over before anybody sees them, and nobody asks for that.)
                guard given >= 0.1 else { throw CommandError("“duration” is in seconds, and \(Read.quoted(call["duration"] ?? .null)) is too long for a transition: \(call.again(["duration": 0.5]))") }
                call.warn("“duration” was read as milliseconds: \(Show.seconds(given)).")
            }
            let long = given ?? d.length, main = Timeline.lane(0, of: c)
            guard !c.clips.isEmpty else { throw CommandError("The timeline is empty: there is no cut to put a transition on.") }
            var edges: [Edge] = [], side = asked, whole = false, over: Set<ID> = [], d = d
            func cut(_ k: Clip, start: Bool) { let n = start ? nil : Timeline.neighbor(k, after: true, in: c); let e = n.map { Edge(clip: $0.id, start: true) } ?? Edge(clip: k.id, start: start); if !edges.contains(e) { edges.append(e) } }
            /// A title comes and goes with all that can be seen of it.
            func ends(_ list: [Clip]) {
                for k in Titles.whole(list, c) {
                    let title = Titles.parts(k.id, c)
                    if !title.isEmpty, k.locked || !Titles.seen(title, c).contains(where: { $0.id == k.id }) { continue }
                    // (Words that follow each other in a title stay as they are.)
                    func open(_ after: Bool) -> Bool { !(Timeline.neighbor(k, after: after, in: c).map { n in title.contains { $0.id == n.id } } ?? false) }
                    if side != "end", open(false) { cut(k, start: true) }
                    if side == "end" || side == "both", open(true) { cut(k, start: false) }
                }
            }
            /// A cut that is found without its clip can be on a locked lane.
            func open() throws {
                let free = Set(try f.unlocked(c.clips.filter { k in edges.contains { $0.clip == k.id } }).map(\.id))
                edges.removeAll { !free.contains($0.clip) }
            }
            /// The start or the end of the whole video: all that is seen then comes or goes together, and sound with it.
            func outer(_ start: Bool) throws {
                let seen = c.clips.filter { $0.kind.isVisual && $0.enabled && !Timeline.isGap($0) }, edge = start ? 0 : seen.map(\.end).max() ?? c.duration
                func there(_ k: Clip) -> Bool { abs((start ? k.start : k.end) - edge) < c.frame * 1.5 }
                let now = seen.filter(there), rest = now.filter { !f.spared.contains($0.id) }
                if rest.isEmpty, !now.isEmpty { throw CommandError("Nothing was changed: \(Finder.some(now)), seen at the \(start ? "start" : "end") of the video, \(now.count == 1 ? "is" : "are") to be left out.") }
                let list = try f.unlocked(rest)
                side = start ? "start" : "end"
                whole = true
                ends(list)
                // It is the picture that fades to a color. Words over it would turn black by themselves, and an effect would make all of it black too soon:
                // they dissolve.
                let low = list.map(\.lane).min() ?? 0
                if [dissolve.id, "dipToColor"].contains(d.id) { over.formUnion(Titles.whole(list.filter { $0.lane > low && isLight($0, p, c, at: edge) }, c).map(\.id)) }
                for k in c.clips where k.kind == .audio && !k.locked && !f.spared.contains(k.id) && k.enabled && !k.muted && there(k) && k.prop(start ? "fadeIn" : "fadeOut") == Prop(.number(0)) {
                    Edits.change(k.id, c.id, in: &p) { $0.props[start ? "fadeIn" : "fadeOut"] = Prop(.number(min(long, k.duration / 2))) }
                    call.warn("\(k.label) fades \(start ? "in" : "out") with it.")
                }
                if edges.isEmpty { throw CommandError("Nothing can be seen at the \(start ? "start" : "end") of the video.") }
            }
            let titles = Titles.each(list, c), all = list.isEmpty || ["all", "everything", "main", "mainlane", "lane0"].contains(Easing.key(call["clip"]?.text ?? ""))
            // "at": 0 next to "clip": "c5, c6, c7" is only filled in: a fade of the first one is nothing to name several for, so their cuts are meant.
            let inner = list.filter { k in Timeline.neighbor(k, after: false, in: c).map { n in list.contains { $0.id == n.id } } ?? false }
            // (The word “start” is the start of each of them.)
            let ways = (call["at"].map(Read.several) ?? []).map { Motion.end(of: $0) ?? "" }
            let moment = call["at"].map(Read.several)?.count == 1 ? try f.moment("at") : nil, first = moment.map { t in t < c.frame && ways != ["in"] && list.contains { $0.start > c.frame } } ?? false
            // So is "at": "end-2", where none of them begins or ends.
            let astray = inner.count > 1 && moment.map { t in t < (c.clips.filter(\.kind.isVisual).map(\.end).max() ?? 0) - c.frame && !list.contains { abs($0.start - t) < 0.3 || abs($0.end - t) < 0.3 } } ?? false
            let filled = (first || astray) && titles.count > 1 && !inner.isEmpty && Transitions.side(of: name, d, last: true) == nil
            if filled { call.warn("“at” is \(first ? "the start of the video, where nothing is joined" : "\(Show.time(moment ?? 0)), where no cut is"). The clips that were named have \(Read.count(inner.count, "cut")) between them, so the transition is there.") }
            // “End” beside several clips is that of each of them, as beside one, and not the one of the video where none of them may be. (All of the row are the video.)
            let late = c.clips.filter(\.kind.isVisual).map(\.end).max() ?? 0, isRow = !main.isEmpty && (list.allSatisfy { $0.lane == 0 } ? main : c.clips.filter(\.kind.isVisual)).allSatisfy { k in Timeline.isGap(k) || list.contains { $0.id == k.id } }
            let away = moment.flatMap { t in t < c.frame && !list.contains { $0.start < c.frame } ? "in" : t > late - c.frame && !list.contains { $0.end > late - c.frame } ? "out" : nil }
            let each = all || filled || isRow || titles.count < 2 && (titles.isEmpty || ways.count < 2 || ways.contains("")) ? nil : (ways.isEmpty || ways.contains("") ? away : ways.joined(separator: " ")).map { w in w.contains("in") ? w.contains("out") ? "both" : "start" : "end" }
            if let each, let t = moment, ways == [""] { call.warn("\(Show.time(t)) is at neither end of these clips, so the transition is at the \(each) of each of them.") }
            if let each, let asked, ![each, "both"].contains(asked) { call.warn("“at” and “side” say different things: the transition is at \(each == "both" ? "both ends" : "the \(each)") of each clip.") }
            let sided = asked == "both" ? asked : each ?? asked
            // “start” is the usual side: said with all clips, or with every second one, it means their cuts and not the start of the video.
            // So does “both”, when it isn't a fade: each clip goes over into the next.
            let sides = all && asked == "both" && !call.has("at") && !cuts(c).isEmpty && d.id != "dipToColor" && Transitions.side(of: name, d, last: true) == nil
            if sides { call.warn("“both” was read as every cut. To let the video fade in at its start and out at its end: \(f.offer("add_transition", ["project": .string(p.id), "except": call["except"] ?? .null, "transition": "dipToColor", "side": "both"])).") }
            // The cuts of what is left out stay as they are, the one that leads to it and the one behind it, unless a side says whose they are.
            let owned = sided == "start" || sided == "end"
            func touches(_ k: Clip) -> Bool { f.omitted.contains(k.id) || !owned && Timeline.neighbor(k, after: false, in: c).map { f.omitted.contains($0.id) } ?? false }
            func nothing(_ cut: [Clip]) -> CommandError {
                let free = cut.filter { !f.omitted.contains($0.id) }.map(\.id)
                return CommandError("Nothing was changed: \(Read.list(cut.prefix(6).map { joint($0, c) })) \(cut.count == 1 ? "belongs" : "belong") to what is left out.\(free.isEmpty ? "" : " To put it where \(Read.list(free)) \(free.count == 1 ? "begins" : "begin") all the same: \(call.again(["clip": .string(free.joined(separator: ", ")), "except": .null, "at": .null, "every": .null, "side": free.count > 1 ? "start" : .null])).")")
            }
            let asked = filled || sides || all && asked == "start" && (call.has("clip") || call.has("every")) && !cuts(c).isEmpty ? nil : sided
            side = asked
            // Several clips and a moment: the cut there is meant. So it is with several moments, whatever clip is named beside them.
            let times = call["at"].map(Read.several) ?? []
            if times.count > 1, titles.count == 1, each == nil { call.warn("“at” has \(times.count) times, so the transition is at those cuts, and not only at \(list[0].id).") }
            if !times.isEmpty, !filled, each == nil, list.isEmpty || titles.count > 1 || times.count > 1 {
                // (“all” is every cut of the main lane. The song ended at 0:03, too, and got the transition of the first cut.)
                let near = list.isEmpty || all && !main.isEmpty ? c.clips.filter { $0.lane == 0 || main.isEmpty } : titles.count == 1 ? c.clips.filter { $0.lane == list[0].lane } : list, end = c.clips.filter(\.kind.isVisual).map(\.end).max() ?? 0
                let ends = near.flatMap { [(Edge(clip: $0.id, start: true), $0.start), (Edge(clip: $0.id, start: false), $0.end)] }
                for x in times {
                    let t = try f.time(x, "at")
                    // What plays at the start of the video ends at its cut to the next one.
                    if t < c.frame, asked == "end", Transitions.side(of: name, d, last: true) == nil, let first = main.first(where: { !Timeline.isGap($0) }), first.start < c.frame, let next = Timeline.neighbor(first, after: true, in: c) {
                        cut(next, start: true)
                        call.warn("\(first.id) plays at the start of the video, and “side” is “end”, so the transition is where \(next.id) follows it.\(call.otherwise("To let \(f.whole()) fade in from black instead", f.offer("add_transition", ["project": .string(p.id), "transition": "fade from black", "at": 0])))")
                        continue
                    }
                    // (“Fade to black” with “side”: “end” is the end of the video, even with an "at": 0 beside it, which is only filled in.)
                    let last = t < c.frame && asked == "end" && Transitions.side(of: name, d, last: true) == "end"
                    if last { call.warn("“at” is the start of the video, but “side” is “end”, so it is at the end of the video.\(call.otherwise("To let \(f.whole()) fade in instead", f.offer("add_transition", ["project": .string(p.id), "transition": "fade from black", "at": 0])))") }
                    if t < c.frame || t > end - c.frame { try outer(t < c.frame && !last); continue }
                    guard let near = ends.min(by: { abs($0.1 - t) < abs($1.1 - t) }), let k = c.clip(near.0.clip) else { throw CommandError("There is no cut near \(Show.time(t)).") }
                    if abs(near.1 - t) > 1 {
                        // (The start of the video is no cut: whoever is sent there makes a fade nobody asked for.)
                        guard let next = cuts(c).map(\.clip).min(by: { abs($0.start - t) < abs($1.start - t) }) else { throw CommandError("There is no cut near \(Show.time(t)); the nearest edge of a clip is at \(Show.time(near.1)).") }
                        throw CommandError("There is no cut near \(Show.time(t)). The nearest one is at \(Show.time(next.start)), where \(next.id) begins: \(f.offer("add_transition", (["project": .string(p.id), "clip": .string(next.id), "transition": .string(d.id), "duration": given.map { .number($0) }] as [String: JSON?]).compactMapValues { $0 })).")
                    }
                    cut(k, start: near.0.start)
                }
            } else if all, let asked {
                if asked != "end" { try outer(true) }
                if asked != "start" { try outer(false) }
            } else if call.has("clip") {
                let many = all || list.count > 2, pictures = list.filter { $0.kind.isVisual || $0.kind == .audio }
                // One clip and a moment: the side of it that is nearer is meant, whatever “side” says. (Its “end” is its own, not the one of the video.)
                let own = Motion.end(of: call["at"])
                if titles.count == 1, side != "both", let from = list.map(\.start).min(), let to = list.map(\.end).max(), let t = try own.map({ $0 == "in" ? from : to }) ?? f.moment("at") {
                    let a = abs(t - from), b = abs(t - to), near = a < b ? "start" : "end"
                    if min(a, b) < max(a, b) * 0.5 {
                        if let side, side != near { call.warn("\(Show.time(t)) is the \(near) of \(list[0].id), so the transition is there and not at its \(side).") }
                        side = near
                    }
                    if min(a, b) > 1 { call.warn("\(Show.time(t)) is at neither end of \(titles[0].title.isEmpty ? list[0].label : "the title \(Titles.ids(titles[0].title))") (\(Show.span(from, to))), and a transition is always at one of them.") }
                }
                // The name of a fade tells the side: "fade out" is the end. Over another picture it dissolves; words would turn black before they go.
                let last = list.max { $0.end < $1.end }.map { Timeline.neighbor($0, after: true, in: c) == nil } ?? false
                if titles.count == 1, let told = Transitions.side(of: name, d, last: last) {
                    side = side ?? told
                    let t = side == "end" ? (list.map(\.end).max() ?? 0) - c.frame : list.map(\.start).min() ?? 0, low = list.map(\.lane).min() ?? 0
                    let over = c.clips.contains { $0.lane < low && $0.kind.isVisual && $0.enabled && !Timeline.isGap($0) && $0.contains(t) }
                    if over, !["black", "white"].contains(where: Easing.key(name ?? "").contains) || list.allSatisfy({ isLight($0, p, c, at: t) }) { d = dissolve }
                }
                // Nothing comes before the first clip of a lane, so its cut to the next one is meant.
                if side == nil, list.count == 1, titles[0].title.isEmpty, Timeline.neighbor(list[0], after: false, in: c) == nil, let next = Timeline.neighbor(list[0], after: true, in: c) {
                    if touches(next) { throw nothing([next]) }
                    side = "end"
                    call.warn("No clip comes before \(list[0].id), so the transition is where \(next.id) follows it.\(call.otherwise("To let \(f.whole()) fade in from black instead", f.offer("add_transition", ["project": .string(p.id), "transition": "fade from black", "at": 0])))")
                }
                // Several of which one stands by itself aren't the cuts between them: each of them comes in with it.
                let alone = all || titles.count == 1 ? [] : pictures.filter { k in ![false, true].contains { after in Timeline.neighbor(k, after: after, in: c).map { n in list.contains { $0.id == n.id } } ?? false } }
                if titles.count == 1, !titles[0].title.isEmpty { ends(pictures) }
                else if side == nil, list.count == 2, let a = list.min(by: { $0.start < $1.start }), let b = list.max(by: { $0.start < $1.start }), Timeline.neighbor(a, after: true, in: c)?.id == b.id { cut(b, start: true) }
                else if many, side == nil, alone.isEmpty {
                    // Every cut between clips that touch; the two ends of the video stay clean.
                    for k in pictures { if let n = Timeline.neighbor(k, after: false, in: c), pictures.contains(where: { $0.id == n.id }) || owned && f.omitted.contains(n.id) { cut(k, start: true) } }
                    if edges.isEmpty, case let shut = cuts(c).map(\.clip).filter({ k in touches(k) && list.contains { $0.id == k.id || $0.id == Timeline.neighbor(k, after: false, in: c)?.id } }), !shut.isEmpty { throw nothing(shut) }
                    if edges.isEmpty, all, case let shut = cuts(c).map(\.clip).filter({ !f.omitted.contains($0.id) }), !shut.isEmpty, shut.allSatisfy(c.isLocked) { _ = try f.unlocked(shut) }
                    if edges.isEmpty { throw CommandError("There are no cuts between these clips: \(Finder.some(list)). To have it at the end of \(f.whole("the whole video")): \(f.offer("add_transition", ["project": .string(p.id), "clip": "all", "side": "end", "transition": .string(d.id)]))") }
                } else {
                    ends(pictures)
                    // Of several clips the cuts are meant, and not the start of the first one in the video.
                    func joins(_ e: Edge) -> Bool { c.clip(e.clip).flatMap { Timeline.neighbor($0, after: !e.start, in: c) } != nil }
                    let row = list.allSatisfy { $0.lane == 0 }, inner = edges.filter { e in joins(e) || !row && c.clip(e.clip)?.lane != 0 }
                    // (Where “side” says that it is their end, the last one of the video has its own.)
                    if each == nil, asked != "end", list.count > 1, row || many, !inner.isEmpty {
                        edges = inner
                        // (Nothing comes before the first clip, here as well.)
                        if asked == nil, let first = alone.first(where: { Timeline.neighbor($0, after: false, in: c) == nil }), let next = Timeline.neighbor(first, after: true, in: c), !touches(next) {
                            edges.insert(Edge(clip: next.id, start: true), at: 0)
                            call.warn("No clip comes before \(first.id), so the transition is where \(next.id) follows it.")
                        }
                    }
                }
            } else if let told = Transitions.side(of: name, d, last: true), !call.has("every") {
                // "fade to black" and nothing else is the end of the video, "fade in" its start.
                try outer(told == "start")
            } else {
                for k in main.dropFirst() where Timeline.neighbor(k, after: false, in: c) != nil { cut(k, start: true) }
                guard !edges.isEmpty else { throw CommandError("Say which “clip” the transition leads to. \(f.roster())") }
                if every == 1 { try open(); call.warn("No “clip” was named, so \(edges.count == 1 ? "the only cut" : "all \(edges.count) cuts") of the main lane got it.") }
            }
            // “Crossfade” joins two clips. At the start of the first one it was a fade out of black that nobody had asked for, and the cut stayed plain.
            if let n = name, d.id == dissolve.id, !Easing.key(n).hasPrefix("fade"), !Op.words(n).contains(where: ["in", "out"].contains), let first = main.first(where: { !Timeline.isGap($0) }), let i = edges.firstIndex(of: Edge(clip: first.id, start: true)),
               Timeline.neighbor(first, after: false, in: c) == nil, let next = cuts(c).first(where: { !$0.joined }) ?? cuts(c).first {
                // (Words that begin together with it would come in alone, and the answer said that the whole video did.)
                let begin = whole ? edges.filter { e in e.start && c.clip(e.clip).map { $0.start < c.frame * 1.5 } ?? false } : [edges[i]]
                if edges.count > begin.count { edges.removeAll(where: begin.contains); call.warn("Nothing comes before \(first.id), so there is nothing to join at its start.") } else {
                    throw CommandError("Nothing comes before \(first.id), so there is nothing to join at \(Show.time(first.start)). For the cut to \(next.clip.id): \(f.offer("add_transition", (["project": .string(p.id), "clip": .string(next.clip.id), "transition": .string(d.id), "duration": given.map { .number($0) }] as [String: JSON?]).compactMapValues { $0 })). To let the video fade in from black: \(f.offer("add_transition", ["project": .string(p.id), "transition": "fade from black", "at": 0]))")
                }
            }
            if !owned, case let mine = edges.filter({ e in !(e.start && c.clip(e.clip).map(touches) ?? false) }), mine.count < edges.count {
                if mine.isEmpty { throw nothing(edges.compactMap { c.clip($0.clip) }) }
                edges = mine
            }
            guard edges.count >= every else { throw CommandError("There \(edges.count == 1 ? "is only one cut" : "are only \(edges.count) cuts") here, so “every” can't be \(every).") }
            let row = edges
            edges = edges.enumerated().filter { ($0.offset + 1) % every == 0 }.map(\.element)
            try open()
            // Where every cut had it before, "every": 2 can only mean that the others lose it. (One that had it alone was put there by somebody.)
            if every > 1, case let had = cuts(c), had.allSatisfy({ k in k.clip.transitionIn?.type == d.id && row.contains(Edge(clip: k.clip.id, start: true)) }) {
                let spare = had.map(\.clip).filter { k in !edges.contains { $0.clip == k.id } && !c.isLocked(k) }.map(\.id)
                for id in spare { Edits.change(id, c.id, in: &p) { $0.transitionIn = nil } }
                if !spare.isEmpty { call.warn("The other cuts had \(d.name) as well; it was taken off there: \(Read.list(spare)).") }
            }
            var made = Effect(id: "", type: d.id)
            // "Slide from the left" and "fade to white" say something about the settings, too.
            let own = try Effects.fill(&made, d, settings, Read.Scene(frame: c.size, rate: c.rate), name: name ?? "", call).map(\.text)
            var said: [String] = [], joined = 0, along: [String] = [], tight: [String] = [], short: [String] = [], longest = 0.0, lack = 0.0
            // What other cuts had is easily lost by “all”.
            let others = edges.count < 2 ? [] : edges.compactMap { e -> (id: ID, name: String)? in
                guard let k = c.clip(e.clip), let o = Timeline.neighbor(k, after: !e.start, in: c), let t = e.start ? k.transitionIn ?? o.transitionOut : k.transitionOut ?? o.transitionIn, t.type != d.id else { return nil }
                return (e.start ? k.id : o.id, EffectRegistry.shared[t.type]?.name ?? t.type)
            }
            /// For whoever meant the cuts, and got the start or the end of the video.
            func between(_ joints: [(clip: Clip, joined: Bool)], orOne: Bool = false) -> String {
                let joints = joints.filter { k in !f.omitted.contains(k.clip.id) && !(Timeline.neighbor(k.clip, after: false, in: c).map { f.omitted.contains($0.id) } ?? false) }
                guard let first = joints.first?.clip else { return "" }
                let one = joints.count == 1, way = Show.call("add_transition", again(one ? [first.id] : f.omitted.isEmpty ? ["all"] : joints.map(\.clip.id), d, p, c, long: given, like: made))
                return call.otherwise("If \(one ? "the cut to \(first.id) at \(Show.time(first.start)) was" : "the \(joints.count) cuts between the clips were") meant", way + (one || !orOne ? "" : ", or for one of them \"clip\": \"\(first.id)\""))
            }
            for e in edges {
                guard let k = c.clip(e.clip) else { continue }
                let other = Timeline.neighbor(k, after: !e.start, in: c), least = min(k.duration, other?.duration ?? .infinity)
                // Its usual length leaves each clip half of its time for itself.
                let most = least * (given == nil ? 0.5 : other == nil ? 1 : 0.9), dur = max(c.frame * 2, min(long, most))
                if given != nil, long > most + 1e-6 { short.append(e.clip) }
                longest = max(longest, dur)
                let pair = other.map { e.start ? ($0, k) : (k, $0) }
                var place = align.flatMap(Transition.Align.init) ?? .center
                if let (a, b) = pair {
                    // Both pictures should move all the time, so it goes to the side of the cut where there is footage. A clip that starts with its file has none before.
                    if align == nil, let good = [Transition.Align.center, .start, .end].first(where: { missing($0, a, b, dur, p) < c.frame }) { place = good }
                    let l = missing(place, a, b, dur, p)
                    if l > c.frame { tight.append(k.id); lack = max(lack, l) }
                }
                // An effect or a look stays on until there is nothing left to see: the old colors would come back while the picture goes.
                let light = over.contains(k.id), usual = light && k.kind == .adjustment ? (e.start ? "snappy" : "rush") : (light ? dissolve : d).curve
                let t = Transition(type: light ? dissolve.id : d.id, duration: dur, align: place, ease: ease ?? usual, params: light ? [:] : made.params)
                Edits.change(k.id, c.id, in: &p) { if e.start { $0.transitionIn = t } else { $0.transitionOut = t } }
                // One cut has one transition.
                if e.start, let o = other { Edits.change(o.id, c.id, in: &p) { $0.transitionOut = nil } }
                if let (a, b) = pair { joined += 1; said.append("\(a.id) → \(b.id) at \(Show.time(b.start))"); continue }
                let title = Titles.parts(k.id, c), all = title.isEmpty ? [k] : title
                // (What is locked in it has none, and is told.)
                if title.contains(where: c.isLocked) { _ = try f.unlocked(title) }
                if light { let n = title.isEmpty ? k.label : "the title \(Titles.ids(title))"; if !along.contains(n) { along.append(n) }; continue }
                let from = e.start ? all.map(\.start).min() ?? k.start : (all.map(\.end).max() ?? k.end) - dur
                let end = "the \(e.start ? "start" : "end") of \(title.isEmpty ? k.id : "the title \(Titles.ids(title))") (\(Show.span(from, from + dur)))"
                if !said.contains(end) { said.append(end) }
            }
            // Sent once more: nothing about it is new, and that is all there is to say.
            if let now = p.comp(c.id), now.clips == c.clips {
                let one = edges.count == 1
                return (("Nothing changed: \(one ? said.first ?? along.first ?? "it" : "all \(edges.count) \(joined == edges.count ? "cuts" : "places")") \(one ? "has" : "have") \(d.name) already.", edges, c.id), "Add \(d.name)")
            }
            if !short.isEmpty { call.warn("Shorter than \(Show.seconds(long)) at \(short.joined(separator: ", ")): a transition can't be longer than the clips it joins.") }
            if !tight.isEmpty { call.warn("The files have no more footage beyond the \(tight.count == 1 ? "cut" : "cuts") at \(tight.count > 8 ? tight.prefix(8).joined(separator: ", ") + "…" : Read.list(tight)), so the pictures run slower during the transition. That is fine as it is; clips cut \(Show.seconds(lack)) shorter there would keep their speed.") }
            if !others.isEmpty {
                let plain = edges.compactMap { e in e.start && !others.contains { $0.id == e.clip } ? e.clip : nil }, kinds = others.reduce(into: [String]()) { if !$0.contains($1.name) { $0.append($1.name) } }
                call.warn("\(d.name) took the place of \(Read.list(kinds)) at \(Read.list(others.prefix(6).map(\.id)))\(others.count > 6 ? "…" : "").\(plain.isEmpty ? "" : call.otherwise("If only the plain cuts were meant", Show.call("add_transition", again(plain, d, p, c, long: given, like: made))))")
            }
            let took = Show.seconds(longest) + (given == nil ? ", its usual “duration”" : ""), what = "\(d.name) (\(([took] + own).joined(separator: ", ")))"
            // The start or the end of the whole video, in the words it is asked for. “Dip to Color on the end of c1” was taken for a fade of that clip alone.
            if whole, joined == 0, [dissolve.id, "dipToColor"].contains(d.id) {
                let to = d.id == "dipToColor" ? (made.params["color"]?.value.color ?? d.param("color")?.def.color) : c.background, color = to.map { $0 == RGBA(0, 0, 0, 1) ? "black" : $0 == RGBA(1, 1, 1, 1) ? "white" : $0.a < 0.01 ? "nothing" : $0.hex } ?? "black"
                let end = c.clips.filter { $0.kind.isVisual && $0.enabled && !Timeline.isGap($0) }.map(\.end).max() ?? c.duration
                let ways = [edges.contains(where: \.start) ? "fades in from \(color) in its first \(Show.seconds(longest)) (\(Show.span(0, longest)))" : nil, edges.contains { !$0.start } ? "fades to \(color) in its last \(Show.seconds(longest)) (\(Show.span(end - longest, end)))" : nil].compactMap { $0 }
                if longest > end * 0.5, end > 1.5 {
                    let start = edges.allSatisfy(\.start)
                    call.warn("That is most of \(f.whole()): it is \(start ? "still dark" : "getting darker") \(start ? "until \(Show.time(longest))" : "from \(Show.time(end - longest)) on").\(call.otherwise("For \(start ? "its first" : "its last") second only", f.offer("add_transition", ["project": .string(p.id), "transition": .string(start ? "fade from black" : "fade to black"), "at": start ? 0 : "end", "duration": 1])))")
                }
                let with = along.isEmpty ? "" : " \(Show.big(Read.list(along))) \(along.count == 1 ? "goes" : "go") with it."
                let joints = p.comp(c.id).map(cuts) ?? [], plain = joints.filter { !$0.joined }
                // Whoever wanted one clip to go over into the next has to hear that this isn't it. (Black there is no mistake.)
                let rest = d.id == "dipToColor" || plain.isEmpty || Transitions.side(of: name, d, last: true) != nil ? "" : " No clips are joined by that.\(between(joints))"
                return (("\(c.id == p.main ? "The whole video" : "All of “\(c.name)”") \(Read.list(ways)): \(what).\(with)\(rest)", edges, c.id), "Add \(d.name)")
            }
            // After one of several cuts: how it is with the others, for whoever wanted all of them.
            let joints = p.comp(c.id).map(cuts) ?? [], with = joints.filter(\.joined).count
            // A dissolve at an outer end is a fade. Whoever wanted one clip to go over into the next has to hear that, and how it is done. (Black there is no mistake.)
            let kept = joints.filter { k in !edges.contains(Edge(clip: k.clip.id, start: true)) && touches(k.clip) }, after = kept.filter { !$0.joined && !f.omitted.contains($0.clip.id) }.map(\.clip)
            let fades = edges.allSatisfy { e in c.clip(e.clip).map { $0.lane == 0 && Timeline.neighbor($0, after: !e.start, in: c) == nil } ?? false }
            let rest = (fades || whole) && with == 0 && !joints.isEmpty && d.id != "dipToColor" && Transitions.side(of: name, d, last: true) == nil
                ? " \(Show.big(f.whole())) fades \(edges.allSatisfy(\.start) ? "in" : edges.contains(where: \.start) ? "in and out" : "out") there; no clips are joined.\(between(joints, orOne: true))"
                : !kept.isEmpty ? "\(with == joints.count ? "" : " \(with) of the \(joints.count) cuts on the main lane \(with == 1 ? "has" : "have") one now.") Left as \(kept.count == 1 ? "it was" : "they were"): \(Read.list(kept.prefix(6).map { joint($0.clip, c) })).\(after.isEmpty ? "" : " To have it where \(Read.list(after.map(\.id))) \(after.count == 1 ? "begins" : "begin") as well: \(Show.call("add_transition", again(after.map(\.id), d, p, c, long: given, like: made))).")"
                : !call.has("every") && edges.count == 1 && with > 0 && with < joints.count ? " \(with) of the \(joints.count) cuts on the main lane \(with == 1 ? "has" : "have") one now. \(still(joints.filter { !$0.joined }.map(\.clip), c, d, p, long: given, like: made))"
                // (Nobody said which side, and a fade is wanted at the end more often.)
                : joined == 0 && !whole && asked == nil && side != "end" && edges.contains(where: \.start) && Transitions.side(of: name, d, last: false) == nil ? " \(edges.count == 1 ? "It comes in that way. To let it go out so" : "They come in that way. To let them go out so"): \"side\": \"end\"; for the end of \(f.whole("the whole video")): \(f.offer("add_transition", ["project": .string(p.id), "transition": .string(d.id), "at": "end"]))."
                // ("Fade to black" with all clips: dips between them, or the end of the video.)
                : joined > 1 && !call.has("every") && !whole && Transitions.side(of: name, d, last: true) != nil ? "\nIt is at \(joined == joints.count ? "all " : "")\(joined) cuts, between the clips.\(call.otherwise("If only the \(Transitions.side(of: name, d, last: true) == "start" ? "start" : "end") of \(f.whole("the whole video")) was meant", f.offer("add_transition", ["project": .string(p.id), "transition": .string(name ?? d.id), "at": Transitions.side(of: name, d, last: true) == "start" ? 0 : "end", "except": call["except"] ?? .null])))"
                // (Beside plain cuts nothing would be taken off any more.)
                : joined > 2 && joined == joints.count && !call.has("every") ? "\nIt is at all \(joined) cuts. If only every second one was to have it: the same with \"every\": 2." : along.isEmpty ? "" : " \(Show.big(Read.list(along))) \(along.count == 1 ? "dissolves" : "dissolve") with it."
            return (("\(what) on \(said.count == 1 ? said[0] : "\(said.count) places: \(said.prefix(16).joined(separator: ", "))\(said.count > 16 ? "…" : "")").\(rest)", edges, c.id), "Add \(d.name)")
        }
        _ = comp
        return CommandResult(text, data: Editing.data(edges.map(\.clip), ["transition": .string(d.id)]))
    }

    /// The same transition for other cuts: with "all" those that have another one would lose it, and without its settings a white flash became a black dip.
    private static func again(_ ids: [ID], _ d: EffectDef, _ p: Project, _ c: Comp, long: Double?, like made: Effect) -> JSON {
        var o: [String: JSON] = ["project": .string(p.id), "clip": .string(ids.joined(separator: ", ")), "transition": .string(d.id)]
        if let long { o["duration"] = .number(long.tidy) }
        // (Ids say themselves where they are.)
        if ids == ["all"], c.id != p.main { o["comp"] = .string(c.id) }
        // (Two clips that follow each other would be the cut between them.)
        if ids.count > 1 { o["side"] = "start" }
        let own = made.params.filter { k, v in d.param(k).map { $0.def != v.value } ?? false }.mapValues { p -> JSON in if case .color(let c) = p.value { return .string(c.hex) }; return p.value.json }
        if !own.isEmpty { o["settings"] = .object(own) }
        return .object(o)
    }

    /// The cuts without a transition after one that got one. Three calls were made for three cuts, one of them for the start of the video, and "2 of 3" didn't
    /// say which one was left.
    private static func still(_ plain: [Clip], _ c: Comp, _ d: EffectDef, _ p: Project, long: Double?, like made: Effect) -> String {
        let names = plain.prefix(3).map { k in "\(Timeline.neighbor(k, after: false, in: c)?.id ?? "") → \(k.id) at \(Show.time(k.start))" }, one = plain.count == 1
        return "Still plain: \(names.joined(separator: ", "))\(plain.count > 3 ? " and \(plain.count - 3) more" : ""). \(one ? "For that one" : "For all of them"): \(Show.call("add_transition", again(plain.map(\.id), d, p, c, long: long, like: made)))."
    }

    /// Where a clip fades by the name of it: "fade out" at its end, "fade in" and "from black" at its start. "Fade to black" is its end when no other
    /// clip follows, and else the cut that leads to it, as with all transitions.
    private static func side(of name: String?, _ d: EffectDef, last: Bool) -> String? {
        let k = Easing.key(name ?? "")
        guard ["crossfade", "dipToColor"].contains(d.id), !k.hasPrefix("dip") else { return nil }
        if k.hasSuffix("out") || k.contains("fadeoutto") || last && Words.colors.contains(where: { k.contains("to\($0)") }) { return "end" }
        return k.hasSuffix("in") || Words.colors.contains { k.contains("from\($0)") } ? "start" : nil
    }

    /// What lies over a picture without hiding it: words, effects, snow, a small picture in the picture.
    private static func isLight(_ k: Clip, _ p: Project, _ c: Comp, at t: Double) -> Bool {
        if [.text, .shape, .adjustment].contains(k.kind) || Output.isClear(k) { return true }
        guard let b = Sizing.box(k, p, c, at: t) else { return false }
        return b.max.x - b.min.x < c.size.x * 0.98 || b.max.y - b.min.y < c.size.y * 0.98
    }

    /// The cuts of the main lane, and which of them have a transition.
    private static func cuts(_ c: Comp) -> [(clip: Clip, joined: Bool)] {
        Timeline.lane(0, of: c).compactMap { k in Timeline.neighbor(k, after: false, in: c).map { (k, k.transitionIn != nil || $0.transitionOut != nil) } }
    }

    /// "c2 → c4 at 0:06.00", for a clip of the main lane that another one leads to.
    private static func joint(_ k: Clip, _ c: Comp) -> String { "\(Timeline.neighbor(k, after: false, in: c)?.id ?? "") → \(k.id) at \(Show.time(k.start))" }

    static func remove(_ call: Call) throws -> CommandResult {
        let told = try call.choice("side", ["start", "end", "both"], also: ["in": "start", "out": "end"]), side = told ?? "both"
        // Which one, by its name. (Ignored, “wipe” took a crossfade off.)
        let said = call.takeRest { ["transition", "transitions", "type", "name", "style", "kind", "effect"].contains(Easing.key($0)) }.first?.value.text
        let only = try said.flatMap { ["all", "any", "none", "transition", "transitions", "thetransition", "alltransitions", "anytransition", ""].contains(Easing.key($0)) ? nil : $0 }.map { try def($0) }
        let when = call.takeRest { ["at", "time", "times"].contains(Easing.key($0)) }.first?.value
        let (text, ids): (String, [ID]) = try call.edit { p in
            let f = try call.finder(p), clips = Titles.whole(try f.editable(), f.comp), c = f.comp
            struct Found { let clip: ID, start: Bool, type: String, at: Double, name: String, joins: Bool, lane: Int }
            var found: [Found] = [], left: [ID] = []
            /// One end of a clip, and that of the clip it touches there: either can keep the transition of a cut.
            func look(_ k: Clip, start: Bool) {
                let o = Timeline.neighbor(k, after: !start, in: c), title = Titles.parts(k.id, c)
                if f.omitted.contains(k.id) || o.map({ f.omitted.contains($0.id) }) ?? false {
                    if (start ? k.transitionIn ?? o?.transitionOut : k.transitionOut ?? o?.transitionIn) != nil { left.append(k.id) }
                    return
                }
                let name = o.map { "\(start ? $0.id : k.id) → \(start ? k.id : $0.id) at \(Show.time(start ? k.start : k.end))" } ?? "the \(start ? "start" : "end") of \(title.isEmpty ? k.id : "the title \(Titles.ids(title))")"
                for (x, s) in [(k, start)] + (o.map { [($0, !start)] } ?? []) {
                    guard let t = s ? x.transitionIn : x.transitionOut, !c.isLocked(x), !found.contains(where: { $0.clip == x.id && $0.start == s }) else { continue }
                    found.append(Found(clip: x.id, start: s, type: t.type, at: start ? k.start : k.end, name: name, joins: o != nil, lane: k.lane))
                }
            }
            for k in clips { if side != "end" { look(k, start: true) }; if side != "start" { look(k, start: false) } }
            if let only {
                let others = found.filter { $0.type != only.id }.reduce(into: [String]()) { l, x in if case let w = EffectRegistry.shared[x.type]?.name ?? x.type, !l.contains(w) { l.append(w) } }
                found.removeAll { $0.type != only.id }
                if found.isEmpty, !others.isEmpty { throw CommandError("Nothing was taken off: \(clips.count == 1 ? "\(clips[0].label) has" : "these \(clips.count) clips have") \(Read.list(others)) and no \(only.name). To take that off: \(call.again([:])).") }
            }
            if found.isEmpty, case let shut = Titles.whole(try f.clips(), c).filter({ c.isLocked($0) && ($0.transitionIn ?? $0.transitionOut) != nil }), !shut.isEmpty { _ = try f.unlocked(shut) }
            if found.isEmpty { throw CommandError(!left.isEmpty ? "Nothing was changed: there are no transitions but those of what is left out." : "\(clips.count == 1 ? "\(clips[0].label) has no transition" : "None of these \(clips.count) clips has a transition")\(side == "both" ? "" : " at the \(side)").") }
            func names(_ l: [Found]) -> [String] { l.reduce(into: []) { if !$0.contains($1.name) { $0.append($1.name) } } }
            var more = ""
            if let when {
                let near = try Read.several(when).flatMap { j -> [Found] in
                    let t = try f.time(j, "at")
                    guard let x = found.min(by: { (abs($0.at - t), abs($0.lane)) < (abs($1.at - t), abs($1.lane)) }), abs(x.at - t) <= 1 else { throw CommandError("There is no transition near \(Show.time(t)). These are there: \(names(found).prefix(8).joined(separator: ", ")).") }
                    // (At the start and the end of the video all that is seen has one.)
                    return x.joins ? [x] : found.filter { !$0.joins && abs($0.at - x.at) < c.frame }
                }
                found = near
            } else if told == nil, clips.count == 2, let a = clips.min(by: { $0.start < $1.start }), let b = clips.max(by: { $0.start < $1.start }), Timeline.neighbor(a, after: true, in: c)?.id == b.id, case let cut = found.filter({ $0.joins && $0.lane == b.lane && abs($0.at - b.start) < c.frame / 2 }), !cut.isEmpty, cut.count < found.count {
                // Two clips that follow each other are the cut between them, as for add_transition.
                found = cut
                more = " To take off the others of \(a.id) and \(b.id) as well: \(Show.call("remove_transition", ["project": .string(p.id), "clip": .string("\(a.id), \(b.id)"), "side": "both"]))."
            } else if told == nil, clips.count == 1, found.count == 2, found.allSatisfy(\.joins) {
                more = call.otherwise("If only the one at the start of \(clips[0].id) was meant", Show.call("remove_transition", ["project": .string(p.id), "clip": .string(clips[0].id), "side": "start"]))
            }
            for x in found { Edits.change(x.clip, c.id, in: &p) { if x.start { $0.transitionIn = nil } else { $0.transitionOut = nil } } }
            let gone = names(found)
            return (("Removed \(Read.count(gone.count, "transition"))\(gone.count > 4 ? "" : ": \(Read.list(gone))").\(more)", clips.map(\.id)), "Remove transitions")
        }
        return CommandResult(text, data: Editing.data(ids))
    }
}
