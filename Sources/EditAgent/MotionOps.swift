import EditCore
import EditRender
import Foundation

extension Op {
    static let motionOps: [Op] = [
        Op("animate", .motion, .changes, "Lets something change slowly, with keyframes: a clip grows, moves, turns or fades from one value to another", [
            .clips,
            .need("property", .text, "What changes: scale (how large), opacity, position, x, y, rotation, volume, reveal (text), \"glow.amount\" (effect setting)…", aliases: ["prop", "param", "attribute", "what", "properties"]),
            Arg("from", .value, "Value at the start; what it is now without it", aliases: ["start_value", "from_value"]),
            Arg("to", .value, "Value at the end; what it is now without it", aliases: ["end_value", "to_value", "value"]),
            Arg("start", .time, "Seconds from the clip's start; 0 without it. Negative counts from its end", aliases: ["at", "start_time", "begin", "from_time"]),
            Arg("end", .time, "Seconds from the clip's start; the clip's end without it", aliases: ["end_time", "until", "to_time"]),
            Arg("duration", .time, "Seconds it takes, instead of an end", aliases: ["length", "dur"]),
            Arg("ease", .text, "easyEase (default), easeOut, snappy, overshoot, bounce, linear… (list_effects: easings) or a cubic bezier \"0.2, 0.9, 0.1, 1\"", aliases: ["easing", "curve", "interpolation", "timing"]),
            Arg("keyframes", .list, "Instead of from and to: {\"time\": 0, \"value\": 100, \"ease\": \"snappy\"} for each; ease is how it goes on from there", aliases: ["keys", "frames", "points"]),
            Arg("loop", .choice(["no", "cycle", "pingpong"]), "Repeats it until the clip ends; pingpong goes back and forth", aliases: ["repeat"]), .comp,
        ], aliases: ["add_keyframes", "keyframe", "keyframes", "set_keyframes", "add_animation", "tween", "add_keyframe", "animate_property"], order: ["clip", "property", "from", "to"],
           example: ["clip": "c3", "property": "opacity", "from": 0, "to": 100, "duration": 0.5], reading: Motion.named, run: Motion.animate),
        Op("ease", .motion, .changes, "Changes how existing keyframes speed up and slow down", [
            .clips, Arg("property", .text, "Only this one; all animated ones without it", aliases: ["prop", "param"]),
            Arg("ease", .text, "easyEase, snappy, overshoot, linear, hold… or a cubic bezier \"0.2, 0.9, 0.1, 1\"", aliases: ["easing", "curve", "type", "preset", "name"]),
            Arg("influence", .number, "After Effects style instead: how far the slow-down reaches, 0.1 to 100 %"), Arg("speed", .number, "With influence: the speed at the keyframe, in units a second; 0 is a stop", aliases: ["velocity"]),
            Arg("keyframe", .integer, "Only this one, counted from 1; -1 is the last", aliases: ["key", "index", "number"]), Arg("side", .choice(["both", "in", "out"]), "in: how it arrives at the keyframe, out: how it leaves"), .comp,
        ], aliases: ["set_ease", "set_easing", "easy_ease", "set_velocity", "change_easing"], order: ["clip", "ease", "property"], example: ["clip": "c3", "property": "position", "ease": "snappy"], run: Motion.ease),
        Op("rove", .motion, .changes, "Spreads the middle keyframes of a position in time, so that the movement runs through them at an even speed, as in one single move. Where they are stays", [
            .clips, Arg("keyframes", .text, "Which ones, counted from 1: \"2, 3\" or \"2-4\"; all between the first and the last without it", aliases: ["keyframe", "keys", "numbers", "indexes"]), .comp,
        ], aliases: ["roving", "rove_keyframes", "rove_across_time", "even_speed"], order: ["clip", "keyframes"], example: ["clip": "c3"], run: Motion.rove),
        Op("clear_animation", .motion, .changes, "Removes keyframes and expressions; the clip stays as it is for most of its time", [
            .clips, Arg("property", .text, "Only this one; all without it", aliases: ["prop", "param", "properties", "parameter", "attribute"]), .comp,
        ], aliases: ["remove_animation", "remove_keyframes", "delete_keyframes", "clear_keyframes", "stop_animation"], order: ["clip", "property"], example: ["clip": "c3", "property": "scale"], run: Motion.clear),
        Op("apply_motion", .motion, .changes, "Gives clips a ready-made movement: how they arrive, leave, an accent, a slow camera move (list_effects: motions)", [
            .clips, .need("motion", .text, "Name of the motion, or several, like \"fade in, fade out\"", aliases: ["name", "preset", "animation", "type", "motions", "effect", "style"]),
            Arg("duration", .time, "Seconds it takes; of a loop: one round", aliases: ["length"]), Arg("amount", .number, "How strong; 1 is as designed, 2 twice as much", aliases: ["strength", "intensity"]),
            Arg("at", .time, "For accents: seconds from the clip's start", aliases: ["time", "start"]), .comp,
        ], aliases: ["motion", "add_motion", "apply_animation", "motion_preset", "animate_preset"], order: ["clip", "motion"], example: ["clip": "c3", "motion": "fade in"], reading: Motion.ways, run: Motion.apply),
        Op("list_motions", .motion, .none, "The ready-made movements", [Arg("query", .text, "Words, or a group: in, out, accent, camera, loop", aliases: ["search", "group", "filter", "category", "kind"])],
           aliases: ["motions", "motion_presets"], order: ["query"]) { try Library.motions($0) },
        Op("set_expression", .motion, .changes, "Lets JavaScript work out a property, as in After Effects: wiggle(2, 30), time * 90, loopOut(\"cycle\"), value + pathAngle(), 100 + audio() * 40, thisComp.layer(\"Card\").effect(\"Controls\")(\"Slider\"). All words: guide with topic expressions", [
            .clips, .need("property", .text, "Property or effect setting", aliases: ["prop", "param"]), .need("expression", .text, "The JavaScript; empty removes it", aliases: ["code", "expr", "formula", "script"]), .comp,
        ], aliases: ["expression", "add_expression"], order: ["clip", "property", "expression"], example: ["clip": "c3", "property": "rotation", "expression": "wiggle(1.5, 4)"], run: Motion.expression),
        Op("bake_expression", .motion, .changes, "Turns expressions into keyframes that do the same, to change them one by one or to make the movement independent of what it read", [
            .clips, Arg("property", .text, "Only this one; all with an expression without it", aliases: ["prop", "param", "properties"]), .comp,
        ], aliases: ["bake", "expression_to_keyframes", "convert_expression", "convert_expression_to_keyframes", "turn_into_keyframes"], order: ["clip", "property"], example: ["clip": "c3", "property": "rotation"], run: Motion.bake),
        Op("list_easings", .motion, .none, "The named curves between keyframes, and what they feel like", aliases: ["easings", "list_eases", "eases"]) { _ in Library.easings() },
    ]
}

/// Commands about movement.
enum Motion {
    static func curve(_ s: String, note: ((String) -> Void)? = nil) throws -> EaseCurve {
        if let e = Words.curve(s, note: note) { return e }
        throw CommandError("There is no ease “\(s)”.\(Words.meant(s, Easing.all.map(\.id))) Use \(Easing.all.map(\.id).joined(separator: ", ")), or a cubic bezier like \"0.2, 0.9, 0.1, 1\".")
    }

    /// The curve of an argument, if there is one.
    static func curve(of call: Call) throws -> EaseCurve? {
        guard let j = call["ease"] else { return nil }
        guard let s = curveName(j) else { throw CommandError("“ease” takes a name or the four numbers of a cubic bezier, like \"snappy\" or \"0.2, 0.9, 0.1, 1\", not \(Read.quoted(j)).") }
        return try curve(s, note: call.warn)
    }

    /// "snappy", [0.2, 0.9, 0.1, 1], [[0.2, 0.9], [0.1, 1]], {"x1": 0.2, "y1": 0.9, …} or {"type": "cubicBezier", "points": […]}.
    private static func curveName(_ j: JSON) -> String? {
        if let a = j.array {
            let n = a.flatMap { $0.array ?? [$0] }.compactMap(\.double)
            return n.count == 4 ? n.map(\.tidy.description).joined(separator: ", ") : a.count == 1 ? curveName(a[0]) : nil
        }
        guard j.object != nil else { return j.text }
        if let p = j.field("points", "values", "bezier", "cubic_bezier", "control_points") { return curveName(p) }
        let n = [j.field("x1"), j.field("y1"), j.field("x2"), j.field("y2")].compactMap { $0 }
        return n.count == 4 ? curveName(.array(n)) : j.field("type", "name", "ease", "curve").flatMap(curveName)
    }

    /// A curve in a sentence. The ones of other tools keep the name they have there.
    private static func said(_ c: EaseCurve) -> String { c.id != "custom" ? c.name.lowercased() : c.name == "Custom" ? "your curve" : c.name }

    /// Seconds from a clip's start. Times on the timeline are recognized when they can't be meant from the clip's start.
    static func time(_ j: JSON, _ name: String, _ k: Clip, _ f: Finder, note: (String) -> Void) throws -> Double { try times([(name, j)], k, f, note: note)[0] }

    /// Times that belong together: when one of them can only be a time on the timeline, all of them are.
    static func times(_ list: [(name: String, value: JSON)], _ k: Clip, _ f: Finder, note: (String) -> Void) throws -> [Double] {
        var read = try list.map { x -> (t: Double, plain: Bool) in
            // (“beat 8” and “end of c3” are on the timeline anyway, “50%” and -1 never.)
            let t = try f.time(x.value, x.name, in: k)
            return (t, t >= 0 && x.value.text?.contains("%") != true && TimeText.read(x.value, rate: f.comp.rate, length: k.duration) != nil)
        }
        func far(_ t: Double) -> Bool { t > k.duration + 0.02 }
        func there(_ t: Double) -> Bool { t >= k.start - 1e-6 && t <= k.end + 0.02 }
        // What the clock of a group can't have is a time of the video.
        let said = read.map(\.t), group = shift(f) ?? 0, plain = said.indices.filter { read[$0].plain }.map { said[$0] }, video = group != 0 && plain.contains { far($0) && !there($0) } && plain.allSatisfy { there($0 - group) }
        if video { read = read.map { $0.plain ? ($0.t - group, true) : $0 } }
        let all = plain.allSatisfy(there)
        var moved = read.map { $0.plain && there($0.t) && (video || far($0.t) || all && plain.contains(where: far)) }
        // Where the start is on the timeline the end is, too. One that is later than the clip's own is the clip's.
        if list.count == 2, list[1].name == "end", moved[0], !moved[1], read[1].plain, read[1].t > read[0].t { moved[1] = true }
        func out() -> [Double] { zip(read, moved).map { r, m in m ? min(r.t - k.start, max(k.duration, 0)) : r.t < 0 ? r.t + k.duration : r.t } }
        // One end for clips of different lengths: where a shorter one begins on the timeline, nothing would be left of its movement. That isn't meant.
        let o = out()
        if moved.indices.contains(where: { i in moved[i] && (i > 0 ? o[i] < o[i - 1] + 1e-6 && read[i].t > read[i - 1].t : list[i].name == "end" && o[i] < 1e-6) }) { moved = moved.map { _ in false } }
        if let i = moved.firstIndex(of: true) {
            let t = zip(said, moved).filter(\.1).map(\.0), at = zip(out(), moved).filter(\.1).map(\.0), own = "counts from the start of \(k.id), which is only \(Show.seconds(k.duration)) long."
            let last = moved.last == true && read[read.count - 1].t > k.end + f.comp.frame ? ", where it ends" : ""
            note(t.count == 1 ? "“\(list[i].name)” \(own) \(Show.time(t[0])) was read as a time on the timeline: \(Show.seconds(at[0])) into the clip."
                              : "Time in a clip \(own) \(Read.list(t.map(Show.time))) were read as times on the timeline: \(Read.list(at.map(Show.seconds))) into the clip\(last).")
        }
        return out()
    }

    /// How much later the video's clock is than the one of a group: nil when the group plays there several times or at another speed.
    private static func shift(_ f: Finder) -> Double? {
        guard f.comp.id != f.project.main else { return 0 }
        let uses = f.project.mainComp.clips.filter { $0.comp == f.comp.id }
        return uses.count == 1 && uses[0].speed == 1 && !uses[0].reversed && uses[0].props["timeRemap"] == nil ? uses[0].start - uses[0].sourceIn : nil
    }

    private static func slot(_ name: String, _ k: Clip, _ f: Finder, value: JSON? = nil) throws -> Slot {
        let s = try f.slot(name, k, value: value)
        guard s.spec.animatable else { throw CommandError("“\(s.name)” can't be animated; it is one value for the whole clip. Use set.") }
        return s
    }

    /// “transparency” is opacity the other way round: at 100 nothing is seen. A brightness counts as in `set`: 50 is one stop.
    private static func seen(_ j: JSON, _ name: String, _ s: Slot, of all: [JSON]? = nil, both: Bool = false, note: (String) -> Void) -> JSON {
        if s.spec.id == "exposure", s.owner != .clip { return Settings.value(j, s.spec, as: name, note: note) }
        if s.spec.id == "position", s.owner == .clip { return Read.parts(j, of: all ?? [j], both: both, name, note: note) }
        guard s.spec.id == "opacity", Easing.key(name).hasSuffix("transparency"), let n = Read.number(j), n.unit.isEmpty || n.unit == "%", (0...100).contains(n.value) else { return j }
        return .string("\((100 - (n.unit.isEmpty && n.value <= 1 ? n.value * 100 : n.value)).tidy.short)%")
    }

    /// Colors that drain away go “from 100 to 0”, and 0 is no color at all, as `set` reads it. Here nothing changes at 0, and none is left at the least it can be.
    private static func drained(_ all: [JSON], _ s: Slot, _ k: Clip, begins: Bool, note: (String) -> Void) -> ((JSON) -> JSON)? {
        guard case .effect = s.owner, s.spec.id == "saturation", s.spec.def.number == 0, let least = s.spec.range?.lowerBound, least < 0 else { return nil }
        let given = all.compactMap(Read.number), ends = given.map(\.value), one = ends.count == 1, q = s.prop(k)
        guard let top = ends.max(), ends.min() == 0, given.count == all.count, given.allSatisfy({ $0.unit.isEmpty || $0.unit == "%" }), one || top == 100 || top == 1 && given.allSatisfy(\.unit.isEmpty) else { return nil }
        // (Who made it 100 before counts as it does here.)
        if top != 1, (q.keys.map(\.v) + [q.value]).contains(where: { $0.number == 100 }) {
            note("“saturation” was 100% before, so \(one ? "0 was taken as it stands" : "both ends were taken as they stand"): at 0 nothing changes, and no color at all is \(least.short)%.")
            return nil
        }
        // (Alone it is where the colors go to, or come from, when they are the usual ones at the other end.)
        if one, now(s, k, at: begins ? k.duration : 0).number != 0 { return nil }
        note("“saturation” counts from 0, where nothing changes: \(one ? "0 was read as no color at all" : "\(top.short) was read as the usual colors, 0%, and 0 as no color at all"), \(least.short)%.")
        return { j in Read.number(j).map { .number(one ? least : (least - $0.value / top * least).tidy) } ?? j }
    }

    private static func now(_ s: Slot, _ k: Clip, at t: Double) -> Value { let q = s.prop(k); return q.keyed(at: t, path: q.followsPath(s.spec)) }

    // MARK: animate

    /// "at": "end" or "when": "out": whether it arrives or leaves that way.
    private static let ends = ["end": "out", "ending": "out", "out": "out", "exit": "out", "leave": "out", "leaving": "out", "outro": "out", "start": "in", "beginning": "in", "in": "in", "enter": "in", "entrance": "in", "arrive": "in", "intro": "in", "both": "in out", "inout": "in out", "startandend": "in out", "bothends": "in out"]

    /// Which end a word names: "in", "out" or "in out".
    static func end(of j: JSON?) -> String? { j?.text.flatMap { ends[Easing.key($0)] } }

    /// Which way it goes and how strongly, in words of their own: "motion": "slide", "direction": "left", "intensity": "high"; and "in": "fade", "out": "fade".
    @Sendable static func ways(_ given: inout [String: JSON], _ rest: inout [String: JSON]) throws {
        func take(_ words: Set<String>) -> String? { rest.keys.first { words.contains(Easing.key($0)) }.flatMap { rest.removeValue(forKey: $0)?.text } }
        // {"motion": "fade", "in": 0.5, "out": 1}, "fade in 1s, fade out 2s", {"in": "fade", "out": "slide"}, {"name": "Pulse", "at": 2}: what is said of each of them.
        let said = paced(&given, &rest).list
        if said.contains(where: { $0.long != nil || !$0.own.isEmpty }) { try each(said, &given, &rest) }
        if let m = given["motion"]?.text { given["motion"] = .string(going(m, &rest)) }
        // {"motion": "fade out", "to": "black"} is a “fade to black”.
        if let m = given["motion"]?.text, ["fade", "fade out"].contains(MotionWords.core(m)), let k = ["from", "to"].first(where: { ["black", "white"].contains(Easing.key(rest[$0]?.text ?? "")) }), let color = rest.removeValue(forKey: k)?.text { given["motion"] = .string("fade \(k) \(color)") }
        func end(_ j: JSON?) -> String? { j?.text.flatMap { ends[Easing.key($0)] } }
        let k = rest.keys.first { ["when", "where", "on", "phase", "timing", "position", "mode", "kind"].contains(Easing.key($0)) && end(rest[$0]) != nil }
        if let m = given["motion"]?.text, let s = end(given["at"]) ?? k.flatMap({ end(rest[$0]) }), let all = ways(m, s) {
            given["motion"] = .list(all)
            if end(given["at"]) != nil { given["at"] = nil } else if let k { rest[k] = nil }
        }
        if given["motion"] == nil {
            let a = take(["in", "entrance", "animationin", "enter"]), b = take(["out", "exit", "animationout", "leave"])
            let both = [a.map { Op.words($0).contains("in") ? $0 : $0 + " in" }, b.map { Op.words($0).contains("out") ? $0 : $0 + " out" }].compactMap { $0 }
            if !both.isEmpty { given["motion"] = .list(both) }
        }
        if let w = given["amount"]?.text.map(Easing.key), let n = Read.degrees[w]?.times { given["amount"] = .number(n) }
    }

    /// What a movement is called at this end, or at both: “fade” that is there when it leaves is Fade Out. nil when it is for no end. (A shake at the end is one there.)
    private static func ways(_ m: String, _ end: String) -> [String]? {
        let all = MotionWords.meant(Set(Op.words(m)).isDisjoint(with: ["in", "out"]) ? "\(m) \(end)" : m), groups = all.compactMap { PresetRegistry.shared.motion($0)?.group }
        return !all.isEmpty && groups == end.split(separator: " ").map({ $0 == "in" ? .enter : .leave }) ? all : nil
    }

    /// A movement with the words beside it that say which way it goes: {"name": "slide in", "from": "right"}. What says nothing of that stays there.
    private static func going(_ name: String, _ beside: inout [String: JSON]) -> String {
        var m = name
        for word in ["direction", "side", "way", "from", "to"] {
            guard let k = beside.keys.first(where: { Easing.key($0) == word }), let d = beside[k]?.text else { continue }
            let one = ["from", "to"].contains(word) ? "\(m) \(word) \(d)" : "\(m) \(d)"
            // (Beside “slide in and fade out” it doesn't say which of them.)
            if MotionWords.meant(m).count < 2, !MotionWords.meant(one).isEmpty { (m, beside[k]) = (one, nil) }
        }
        return m
    }

    /// Which ends a fade is for, and how long each takes, as far as that is said: {"in": 1, "out": 2}, {"type": "out"}, {"from": 0, "to": 100}. What says so is
    /// taken away. None at all: then two clips are to be joined, or nobody said it.
    static func fades(_ o: inout [String: JSON]) -> [(out: Bool, long: JSON?)] {
        let sides = ["in": false, "fadein": false, "induration": false, "fadeinduration": false, "out": true, "fadeout": true, "outduration": true, "fadeoutduration": true]
        let words: [String: [Bool]] = ["in": [false], "fadein": [false], "fromblack": [false], "fadefromblack": [false], "out": [true], "fadeout": [true], "toblack": [true], "fadetoblack": [true],
                                       "both": [false, true], "bothends": [false, true], "inout": [false, true], "inandout": [false, true], "fadeinout": [false, true], "fadeinandout": [false, true], "fadeinfadeout": [false, true]]
        var said: [Bool: [JSON]] = [:]
        for (k, v) in o.sorted(by: { $0.key < $1.key }) {
            let key = Easing.key(k), w = Easing.key(v.text ?? "")
            if let out = sides[key] {
                o[k] = nil
                // (What says no isn't wanted.)
                if v.flag == false || Read.number(v)?.value == 0 { continue }
                said[out, default: []] += v.flag == nil && Read.number(v) != nil ? [v] : []
            } else if ["type", "direction", "mode", "way", "kind", "style", "name", "transition", "fade", "ends"].contains(key), let l = words[w] {
                o[k] = nil
                for out in l { said[out, default: []] += [] }
            }
        }
        func key(_ s: String) -> String? { o.keys.first { Easing.key($0) == s } }
        // From nothing to all of it.
        if said.isEmpty, let a = key("from"), let b = key("to"), let x = o[a].flatMap(Read.number)?.value, let y = o[b].flatMap(Read.number)?.value, [x, y].contains(0), [1, 100].contains(max(x, y)) {
            (o[a], o[b]) = (nil, nil)
            said[y == 0] = []
        }
        return said.sorted { !$0.key && $1.key }.map { ($0.key, $0.value.first) }
    }

    /// The movements by their names alone, and what is said of each: "fade in 1s, fade out 0.5s", {"in": "fade", "out": "slide"}, {"type": "fade",
    /// "duration": 1}, {"name": "pulse", "at": 2}, "fade": true.
    static func paced(_ given: inout [String: JSON], _ rest: inout [String: JSON]) -> Pace {
        var pace = Pace(), isOdd = false
        func add(_ s: String, _ long: Double? = nil, _ own: [String: JSON] = [:]) {
            for (said, l) in MotionWords.timed(s) where !said.isEmpty {
                let (n, at) = called(said) ? (said, nil) : MotionWords.moment(said), all = called(n) ? [] : MotionWords.meant(n)
                for x in all.count > 1 ? all : [n] { pace.list.append((x, l ?? long, own.merging(at.map { ["at": $0] } ?? [:]) { $1 })) }
            }
        }
        func seconds(_ j: JSON?) -> Double? { j.flatMap { TimeText.read($0, rate: FrameRate(30), length: 0) }.flatMap { $0 > 0 ? $0 : nil } }
        func named(_ s: String, _ way: String) -> String { way.isEmpty || !Set(Op.words(s)).isDisjoint(with: ["in", "out"]) ? s : "\(s) \(way)" }
        // (What stands beside “in” and “out”, like a length, is for both, unless a side has its own.)
        func read(_ j: JSON, _ way: String = "", _ both: Double? = nil, _ more: [String: JSON] = [:]) {
            if let a = j.array { return a.forEach { read($0, way, both, more) } }
            if let s = j.text { return MotionWords.isNone(s) ? () : add(named(s, way), both, more) }
            guard var o = j.object else { isOdd = true; return }
            func take(_ words: [String], _ fits: (JSON) -> Bool) -> JSON? { o.keys.sorted().first { words.contains(Easing.key($0)) && o[$0].map(fits) ?? false }.flatMap { o.removeValue(forKey: $0) } }
            func length(_ words: String...) -> Double? { seconds(take(words) { seconds($0) != nil }) }
            /// What is left was said of the movement, by the names that apply_motion has for it.
            func own() -> [String: JSON] { Dictionary(o.map { k, v in (Op.find("apply_motion")?.arg(k).flatMap { $0.name == "motion" ? nil : $0.name } ?? k, v) }) { a, _ in a }.merging(more) { a, _ in a } }
            let long = length("duration", "length", "seconds") ?? both, words = ["name", "type", "motion", "preset", "animation", "effect", "style"]
            let name = (take(words) { $0.text.map { called($0) || !MotionWords.meant($0).isEmpty } ?? false } ?? take(words) { $0.text != nil })?.text
            if let name, way.isEmpty, MotionWords.isBareFade(name), case let both = fades(&o), !both.isEmpty { for e in both { add(e.out ? "Fade Out" : "Fade In", seconds(e.long) ?? long, own()) }; return }
            let lengths = ["in": length("induration", "durationin", "inlength"), "out": length("outduration", "durationout", "outlength")].compactMapValues { $0 }
            // ({"type": "fade", "in": 1, "out": 1}: there it is how long each side takes. Beside a name “start” is a moment.)
            var sides = o.filter { k, v in ["in", "out"].contains(ends[Easing.key(k)] ?? "") && (name == nil || v.flag != nil || !["start", "beginning", "end", "ending"].contains(Easing.key(k))) }.map { (way: ends[Easing.key($0)] ?? "", key: $0, value: $1) }.sorted { $0.way < $1.way }
            for s in sides { o[s.key] = nil }
            if name != nil, sides.isEmpty { sides = lengths.keys.sorted().map { ($0, "", true) } }
            if !sides.isEmpty {
                for s in sides where s.value.flag != false && (name == nil || Read.number(s.value)?.value != 0) {
                    let long = lengths[s.way] ?? long
                    if let name, s.value.flag == true || seconds(s.value) != nil { add(named(name, s.way), s.value.flag == nil ? seconds(s.value) : long, own()) } else if sides.count == 1, let t = s.value.text { let t = going(named(t, s.way), &o); add(t, long, own()) } else { read(s.value, s.way, long, own()) }
                }
                return
            }
            guard let name else { isOdd = true; return }
            // {"name": "fade", "when": "out"}
            var way = way
            if way.isEmpty, let k = o.keys.sorted().first(where: { k in ["direction", "side", "when", "at", "way", "type", "mode", "kind", "phase"].contains(Easing.key(k)) && end(of: o[k]).flatMap { ways(name, $0) } != nil }) { way = end(of: o.removeValue(forKey: k)) ?? "" }
            let n = going(named(name, way), &o)
            add(n, long, own())
        }
        if given["motion"] == nil, let k = rest.keys.first(where: { Easing.key($0) == "fade" }), let way = fade(rest[k]) {
            rest[k] = nil
            add(way)
        } else if let m = given["motion"].map(Call.unpacked) {
            // {"motion": "fade", "in": 1, "out": 1}
            if let s = m.text, MotionWords.isBareFade(s) || ["fadeinout", "fadeinandout"].contains(Easing.key(s)), case let both = fades(&rest), !both.isEmpty { for e in both { add(e.out ? "Fade Out" : "Fade In", seconds(e.long)) } } else { read(m) }
        }
        if isOdd { return Pace() }
        let names = pace.list.map(\.name)
        if !names.isEmpty { given["motion"] = names.count == 1 ? .string(names[0]) : .list(names) } else if given["motion"].map(Call.unpacked)?.object != nil { given["motion"] = "none" }
        return pace
    }

    /// What was said of single movements beside their names.
    struct Pace {
        typealias One = (name: String, long: Double?, own: [String: JSON])
        /// Each with how long it takes, and what else there was: “at”, “amount”.
        var list: [One] = []
        /// How long the one takes whose name `Easing.key` writes like this.
        subscript(_ key: String) -> Double? {
            get { list.first { $0.long != nil && Easing.key($0.name) == key }?.long }
            set { if let newValue { list.append((key, newValue, [:])) } }
        }
    }

    /// {"fade": true} and {"fade": "in"}, as a movement. (A number is how well a clip can be seen.)
    static func fade(_ v: JSON?) -> String? {
        if v?.flag == true { return "fade in and out" }
        return v?.text.flatMap { ends[Easing.key($0)] }.map { $0 == "in out" ? "fade in and out" : "fade \($0)" }
    }

    /// Movements, each with what was said of it. One apply_motion takes one length and one moment: those that differ are one each.
    private static func each(_ list: [Pace.One], _ given: inout [String: JSON], _ rest: inout [String: JSON]) throws {
        given["motion"] = list.count == 1 ? .string(list[0].name) : .list(list.map(\.name))
        let long = list.first { $0.long != nil }?.long, isPlain = list.allSatisfy(\.own.isEmpty)
        // (What is said of a movement itself counts, and not the same beside it.)
        func isSame(_ a: JSON?, _ b: JSON?) -> Bool { a == b || a.flatMap(Read.number)?.value == b.flatMap(Read.number)?.value }
        let idle = ["duration", "at", "amount"].filter { k in given[k] != nil && list.allSatisfy { x in (k == "duration" ? x.long.map(JSON.number) : x.own[k]).map { !isSame($0, given[k]) } ?? false } }
        if list.allSatisfy({ $0.own == list[0].own && $0.long == long }) {
            // {"name": "pulse", "at": 2}: the same words beside the name mean the same.
            for (k, v) in list[0].own { if Op.find("apply_motion")?.arg(k) != nil { given[k] = v } else { rest[k] = v } }
            if let long { given["duration"] = .number(long) }
            if !idle.isEmpty, let op = Op.find("apply_motion") { throw Detour(op: op, args: given.merging(rest) { a, _ in a }, note: "\(Read.list(idle.map { "“\($0)”" })) \(idle.count == 1 ? "was" : "were") said twice, so what was said of the movement itself was used.") }
            return
        }
        // (A fade goes along with another way in or out. One call after the other, the second took the place of the first. A zoom “from” 100 “to” 120 is no way in.)
        var steps: [[Pace.One]] = []
        func way(_ x: Pace.One) -> MotionPreset? { x.own["from"] == nil && x.own["to"] == nil ? try? preset(x.name) : nil }
        for x in list {
            func goes(_ y: Pace.One) -> Bool { way(x).flatMap { m in way(y).map { m.name != $0.name && m.group == $0.group && (isFade(m) || isFade($0)) } } ?? false }
            if let i = steps.firstIndex(where: { $0.contains(where: goes) }) { steps[i].append(x) } else { steps.append([x]) }
        }
        func names(_ l: [Pace.One]) -> JSON { .list(l.map { m in m.long.map { "\(m.name) \($0.tidy.short)s" } ?? m.name }) }
        if isPlain, steps.count < list.count { given["motion"] = names(list); return }
        guard let batch = Op.find("batch") else { return }
        let ops = steps.map { l -> JSON in
            let own = l.reduce(into: [String: JSON]()) { $0.merge($1.own) { a, _ in a } }, more: [String: JSON] = l.count == 1 ? ["motion": .string(l[0].name)].merging(l[0].long.map { ["duration": .number($0)] } ?? [:]) { $1 } : ["motion": names(l)]
            return .object(given.merging(own) { $1 }.merging(more) { $1 }.merging(["op": "apply_motion"]) { $1 })
        }
        let odd = (rest.keys + idle).sorted().map { "“\($0)”" }
        throw Detour(op: batch, args: ["ops": .array(ops)], note: "They have \(isPlain ? "lengths" : "settings") of their own, so each got an apply_motion.\(odd.isEmpty ? "" : " \(Read.list(odd)) beside them \(odd.count == 1 ? "was" : "were") left out.")")
    }

    /// Words in a keyframe that don't name a property.
    private static let own: Set<String> = ["time", "t", "at", "frame", "frametime", "timems", "timeseconds", "offset", "timestamp", "value", "v", "to", "val", "ease", "easing", "curve", "interpolation"]

    /// Finds out what moves when that is only said where the values are: {"time": 0, "scale": 100, "opacity": 0} or "from": {"opacity": 0, "y": 40}.
    @Sendable static func named(_ given: inout [String: JSON], _ rest: inout [String: JSON]) throws {
        Editing.liftClip(outOf: "keyframes", &given)
        func take(_ words: Set<String>) -> JSON? { rest.keys.first { words.contains(Easing.key($0)) }.flatMap { rest.removeValue(forKey: $0) } }
        func put(_ more: [String: JSON]) { for (k, v) in more { if v == .null { given.removeValue(forKey: k) } else if Op.find("animate")?.arg(k) != nil { given[k] = v } else { rest[k] = v } } }
        // "animations": [{"property": "scale", "from": 100, "to": 120}, …] are several of them.
        if let list = take(["animations", "tweens", "tracks"]).map(Call.unpacked)?.array, let one = Op.find("animate"), let batch = Op.find("batch") {
            let steps = list.map { j in JSON.object((j.object ?? [:]).merging(given) { a, _ in a }.merging(["op": "animate"]) { _, b in b }) }
            throw steps.count == 1 ? Detour(op: one, args: steps[0].object ?? [:], note: "One animation was read from the list.") : Detour(op: batch, args: ["ops": .array(steps)], note: "Several animations are an animate for each of them.")
        }
        // "properties": {"scale": [100, 120], "opacity": {"from": 0, "to": 100, "duration": 1}}
        if let o = given["property"].map(Call.unpacked)?.object, let one = Op.find("animate"), let batch = Op.find("batch") {
            var from: [String: JSON] = [:], to: [String: JSON] = [:], own: [String: [String: JSON]] = [:]
            for (n, v) in o {
                if let a = v.array, a.count > 1 { if a.count > 2 { own[n] = spread(a, given) } else { (from[n], to[n]) = (a[0], a[1]) }; continue }
                var more = Dictionary((v.object ?? [:]).filter { $0.value != .null }.map { k, v in Call.unit(k, v).map { ($0.name, $0.value) } ?? (k, v) }) { a, _ in a }
                func take(_ words: String...) -> JSON? { words.lazy.compactMap { w in more.keys.first { Easing.key($0) == w } }.first.flatMap { more.removeValue(forKey: $0) } }
                (from[n], to[n]) = (take("from", "start"), take("to", "end", "value"))
                // (Without a start and an end it is a value: {"x": 100, "y": 200}.)
                if from[n] == nil, to[n] == nil, !more.keys.contains(where: { one.arg($0)?.name == "keyframes" }) { to[n] = v } else if !more.isEmpty { own[n] = Dictionary(more.map { (one.arg($0.key)?.name ?? $0.key, $0.value) }) { a, _ in a } }
            }
            // What has a length or an ease of its own is a movement of its own.
            if !own.isEmpty, o.count > 1 {
                let shared = given.merging(rest) { a, _ in a }
                throw Detour(op: batch, args: ["ops": .array(o.keys.sorted().map { n in
                    .object(shared.merging(own[n] ?? [:]) { _, b in b }.merging(["op": "animate", "property": .string(n), "from": from[n] ?? .null, "to": to[n] ?? .null]) { _, b in b })
                })], note: "They have times or eases of their own, so each got an animate.")
            }
            own.values.first.map(put)
            given["property"] = .list(o.keys.sorted())
            if !from.isEmpty { given["from"] = .object(from) }
            if !to.isEmpty { given["to"] = .object(to) }
        }
        // "values": [100, 120], "times": [0, 2]
        if given["keyframes"] == nil, let v = take(["values"]).map(Call.unpacked)?.array, v.count > 1 {
            if let t = take(["times", "keytimes"]).map(Call.unpacked)?.array, t.count == v.count { given["keyframes"] = .array(zip(t, v).map { ["time": $0, "value": $1] }) } else if v.count > 2 { put(spread(v, given)) } else { (given["from"], given["to"]) = (v[0], v[1]) }
        }
        // "time": 1, "value": 120 is one keyframe, as scripts set them one by one.
        if given["keyframes"] == nil, given["from"] == nil, given["start"] == nil, given["end"] == nil, let v = given["to"], let t = take(["time", "attime", "t", "keytime"]) {
            given["keyframes"] = .array([["time": t, "value": v]])
            given["to"] = nil
        }
        if let list = given["keyframes"]?.array {
            given["keyframes"] = .array(list.map { k in
                guard var o = k.object else { return k }
                // {"time": 0, "property": "scale", "value": 100}
                if given["property"] == nil, let p = o.keys.first(where: { ["property", "prop", "attribute"].contains(Easing.key($0)) }), let n = o[p]?.text, let v = o.keys.first(where: { ["value", "v", "val", "to"].contains(Easing.key($0)) }) { (o[n], o[p], o[v]) = (o[v], nil, nil) }
                for (n, v) in o where ["properties", "props", "values", "style"].contains(Easing.key(n)) { if let p = v.object { o[n] = nil; o.merge(p) { a, _ in a } } }
                return .object(o)
            })
        }
        guard given["property"] == nil else { return }
        // "motion": "typewriter" is a ready-made one, "type": "opacity" is what moves.
        for k in rest.keys.sorted() where ["motion", "animation", "preset", "type", "style", "effect", "name", "kind"].contains(Easing.key(k)) {
            guard let w = rest[k]?.text else { continue }
            if Setter.known.contains(Easing.key(w)), given["from"] != nil || given["to"] != nil || given["keyframes"] != nil { (given["property"], rest[k]) = (.string(w), nil); return }
            if given["from"] == nil, given["to"] == nil, given["keyframes"] == nil, MotionWords.timed(w).allSatisfy({ called($0.name) || !MotionWords.meant($0.name).isEmpty }), let op = Op.find("apply_motion") { throw Detour(op: op, args: given.merging(rest) { a, _ in a }, note: "“\(w)” is a ready-made movement, so apply_motion was used.") }
        }
        let all = (given["keyframes"]?.array ?? []) + ["from", "to"].compactMap { given[$0].map(Call.unpacked) }
        let names = Set(all.flatMap { Array(($0.object ?? [:]).keys) }).filter { !own.contains(Easing.key($0)) }
        if !names.isEmpty { given["property"] = .list(names == ["x", "y"] ? ["position"] : names.sorted()) }
    }

    /// More than two values and no times, like [100, 120, 100]: evenly from the start of the movement to its end, which are used up by that.
    private static func spread(_ list: [JSON], _ given: [String: JSON]) -> [String: JSON] {
        func seconds(_ n: String) -> Double? { given[n].flatMap { TimeText.read($0, rate: FrameRate(30), length: 0) } }
        let a = seconds("start") ?? 0, end = (seconds("duration").map { a + $0 } ?? seconds("end")).flatMap { $0 > a && a >= 0 ? $0 : nil }
        let keys = list.enumerated().map { i, v -> JSON in
            let part = Double(i) / Double(list.count - 1)
            return ["time": end.map { .number(a + ($0 - a) * part) } ?? .string("\((100 * part).tidy)%"), "value": v]
        }
        return ["keyframes": .array(keys)].merging(end == nil ? [:] : ["start": .null, "end": .null, "duration": .null]) { a, _ in a }
    }

    static func animate(_ call: Call) throws -> CommandResult {
        let names = try call.names("property")
        guard !names.isEmpty else { throw CommandError("Say which property.") }
        if names.count == 1, Easing.key(names[0]) == "text", !["from", "to", "keyframes"].contains(where: call.has) {
            // (What has no words, or isn't there, is told that first.)
            let f = try call.finder(call.project())
            for k in try f.editable() where k.kind != .text { _ = try f.slot("text", k) }
            throw CommandError("Say the values. “text” are the words themselves; to let them appear letter by letter: \(call.again(["property": "reveal", "from": 0, "to": 100, "duration": 1])).")
        }
        guard call.has("from") || call.has("to") || call.has("keyframes") else { throw CommandError("Say the values: “from” and “to”, or “keyframes” with a time and a value each. \(call.example())") }
        let usual = try curve(of: call) ?? curve("easyEase"), loop = try call.choice("loop", ["no", "cycle", "pingpong"], also: ["true": "cycle", "yes": "cycle", "repeat": "cycle", "yoyo": "pingpong", "alternate": "pingpong", "false": "no", "none": "no"]) ?? "no"
        let (done, keys, comp, p): ([(clip: ID, changes: [String])], [JSON], ID, Project) = try call.edit { p in
            let f = try call.finder(p), clips = having(names, try f.editable(), f, call)
            if names.count == 1, let d = Titles.scaled(names[0], clips, f, call) { throw d }
            var done: [(clip: ID, changes: [String])] = [], keys: [JSON] = []
            func move(_ list: [String], _ k: Clip, in p: inout Project) throws -> String {
                keys = []
                return try list.compactMap { n -> String? in
                    guard let now = p.comp(f.comp.id)?.clip(k.id) else { return nil }
                    let r: (text: String, keys: JSON)
                    do { r = try track(n, alone: names.count == 1, one: clips.count == 1, now, f, call, usual: usual, loop: loop, in: &p) } catch let e as UnknownProperty where Easing.key(e.name) == "speed" && k.kind.hasSourceTime { throw pace(k, call) }
                    keys.append(["property": .string(n), "keyframes": r.keys])
                    return r.text
                }.joined(separator: "; ")
            }
            for (title, named) in Titles.each(clips, f.comp) {
                let whole = title.isEmpty ? [] : names.filter { Carrier.moves($0, title, named[0]) }, own = names.filter { !whole.contains($0) }
                if !own.isEmpty { for k in named { done.append((k.id, [try move(own, k, in: &p)])) } }
                if whole.isEmpty { continue }
                // One keyframe of its opacity belongs to those that are there already.
                func lone(_ n: String) -> JSON? {
                    guard Carrier.fades(n, title), !(call.has("from") && call.has("to")), let all = call["keyframes"].flatMap({ try? points($0, n, all: names.count == 1, note: { _ in }) }), all.count == 1 else { return nil }
                    return all[0].time
                }
                var said = try whole.compactMap { n in try lone(n).map { t in try Carrier.moment(title, f.comp.id, call, in: &p, at: { try time(t, "time", $0, f, note: { _ in }) }) { k, p in try move([n], k, in: &p) } } }
                let rest = whole.filter { lone($0) == nil }
                if !rest.isEmpty { said.append(try Carrier.change(title, seen: named.count == 1 && !namesSpot(call) ? named[0] : nil, f.comp.id, call, in: &p) { k, p in try move(rest, k, in: &p) }) }
                done += all(title, named, f.comp).map { ($0, [said.joined(separator: "; ")]) }
                Titles.tell(title, named.map(\.id), "moves", call)
            }
            return ((done, keys, f.comp.id, p), "Animate \(names.joined(separator: ", ")) of \(clips.count == 1 ? "“\(clips[0].name)”" : "\(clips.count) clips")")
        }
        return CommandResult(Editing.said(done, p.comp(comp)) + ".", data: Editing.data(done.map(\.clip), names.count == 1 ? keys.first?.object ?? [:] : ["properties": .array(keys)]))
    }

    /// A clip has one speed all through, or a ramp. For both animate was tried, and the answer was that a clip has no speed.
    private static func pace(_ k: Clip, _ call: Call) -> CommandError {
        func rate(_ name: String) -> Double? { call[name].flatMap(Read.number).map { $0.unit == "%" ? $0.value / 100 : $0.value }.flatMap { (0.05...20).contains($0) ? $0 : nil } }
        let clip = call["clip"] ?? .string(k.id), a = rate("from"), b = rate("to")
        if let a, let b, a != b { return CommandError("“speed” has no keyframes. One that changes while the clip plays: \(Show.call("speed_ramp", ["clip": clip, "points": [["time": 0, "speed": .number(a)], ["time": .number(k.duration.tidy), "speed": .number(b)]]])).") }
        return CommandError("“speed” has no keyframes. The same speed all through: \(Show.call("set", ["clip": clip, "set": ["speed": .number(b ?? a ?? 0.5)]])). One that changes is made by speed_ramp.")
    }

    /// The clips of a title for an answer: first those that were named.
    private static func all(_ title: [Clip], _ named: [Clip], _ c: Comp) -> [ID] {
        let first = named.filter { !Carrier.isOne($0) }.map(\.id)
        return first + title.filter { !Carrier.isOne($0) && !c.isLocked($0) && !first.contains($0.id) }.map(\.id)
    }

    /// "left", "bottom right": a place for all of a title, not for one of its clips.
    private static func namesSpot(_ call: Call) -> Bool {
        func spot(_ j: JSON) -> Bool { j.text.flatMap(ParamSpec.namedSpot) != nil || (j.object?.values.contains(where: spot) ?? j.array?.contains(where: spot) ?? false) }
        return ["from", "to", "keyframes"].contains { call[$0].map(spot) ?? false }
    }

    /// Moves one property of a clip. Says how, and gives its keyframes.
    private static func track(_ name: String, alone: Bool, one: Bool, _ k: Clip, _ f: Finder, _ call: Call, usual: EaseCurve, loop: String, in p: inout Project) throws -> (text: String, keys: JSON) {
        /// The part of {"scale": 100, "opacity": 0} that is about this property.
        func mine(_ j: JSON?) -> JSON? {
            guard let o = j.map(Call.unpacked)?.object, let hit = o.first(where: { Easing.key($0.key) == Easing.key(name) })?.value else { return alone || j?.object == nil ? j : nil }
            return hit
        }
        let start = mine(call["from"])
        // "text" from 100 to 130 should make the letters bigger. The words were gone, and the two numbers showed instead.
        if Easing.key(name) == "text", k.kind == .text, !call.has("keyframes") {
            let words = k.prop("text").value.text, full = Easing.key(words), end = mine(call["to"]), ends = [start, end].map { $0.map { $0.text.map(Easing.key) ?? "?" } ?? "" }
            // From nothing to the words that it has: they are to appear one letter after the other.
            if alone, !full.isEmpty, ends == ["", full] || ends == [full, ""] {
                let come = ends[0].isEmpty, said = "“text” \(come ? "ends" : "begins") with the words that \(k.id) has, so it was read as “reveal”, which lets the letters \(come ? "appear" : "disappear") one after the other."
                if let d = call.handed(to: "animate", without: "property", ["property": "reveal", "from": come ? 0 : 100, "to": come ? 100 : 0], said) { throw d }
            }
            // (A text that is nothing but a number can count.)
            if let a = start, let b = end, let x = Read.number(a)?.value, let y = Read.number(b)?.value, words.contains(where: \.isLetter) || !words.contains(where: \.isNumber) {
                let come = x == 0, go = y == 0 && !come, more: [String: JSON] = come || go ? ["property": "reveal", "from": come ? 0 : 100, "to": come ? 100 : 0] : ["property": "scale"]
                let like = alone ? call.again(more) : Show.call("animate", .object(["clip": .string(k.id), "from": a, "to": b].merging(more) { $1 }))
                throw CommandError("“text” are the words themselves: \(k.id) would say \(Read.quoted(a)) and then \(Read.quoted(b)) instead of “\(words.prefix(40))”. To let it \(come || go ? "\(come ? "appear" : "disappear") letter by letter" : "grow or shrink"): \(like). If these are to be its words, give them as “keyframes”.")
            }
        }
        // "from": 100, "end": 120: a clip of six seconds has no second 120, so that is the value. "end": 0 is one, too.
        var late: JSON?
        if !call.has("to"), start != nil, !call.has("keyframes"), let j = call["end"], Double(j.text ?? "").map({ $0 > k.duration + 1 }) ?? false || Read.number(j)?.value == 0 { late = j }
        let goal = mine(call["to"]) ?? late
        // (“Blur” is a setting of an effect, which has to be there.)
        var k = k, f = f, real = name
        let told = call.warnings
        if Setter.comes(name), Finder.slot(name, k, note: { _ in }) ?? Setter.slot(name, k) == nil, let x = try Setter(call: call, comp: f.comp.id).moving((name, 1), k.id, in: &p), let c = p.comp(f.comp.id), let n = c.clip(k.id) {
            (real, k, f) = (x.name, n, Finder(project: p, comp: c, open: call.open, call: call).here())
            // (It was tried with a value that nobody gave, so only that it was put on is news.)
            call.hush(to: told + call.warnings.dropFirst(told.count).filter { $0.hasSuffix("which was put on for it.") })
        }
        let s = try slot(real, k, f, value: goal ?? start), scene = f.scene(k)
        // Where one loudness is below 0 all of them are in decibels: from -20 to 0 is from faint to as recorded, not to silence.
        let loud = [start, goal].compactMap { $0 } + (call["keyframes"].flatMap { try? points($0, name, all: alone, note: { _ in }) } ?? []).map(\.value)
        let decibels = s.spec.id == "volume" && s.owner == .clip && loud.contains { Read.number($0).map { $0.unit == "db" || $0.unit.isEmpty && $0.value < 0 } ?? false }
        let gray = drained(loud, s, k, begins: start != nil, note: call.warn)
        func unit(_ j: JSON) -> JSON { gray?(j) ?? (decibels ? Read.number(j).flatMap { $0.unit.isEmpty && (0...24).contains($0.value) ? .string("\($0.value.tidy.short)dB") : nil } ?? j : j) }
        let turns = loud.contains { Read.numbers($0)?.contains { $0.value < 0 } ?? false }
        // (x and y of one movement are one place.)
        let beside = ["x": "y", "y": "x"][Easing.key(name)].map { o in [call["from"], call["to"]].compactMap { $0.map(Call.unpacked)?.object?.first { Easing.key($0.key) == o }?.value } + (call["keyframes"].flatMap { try? points($0, o, all: false, note: { _ in }) } ?? []).map(\.value) } ?? []
        /// How much percent a size in pixels is.
        func share(_ j: JSON) throws -> JSON {
            var still = p, said: String?
            guard s.owner == .clip, s.part == nil, let px = Setter.pixels(name, j, k, of: loud, note: { said = $0 }), let new = try Setter(call: call, comp: f.comp.id).moving(("widthheight", px), k.id, in: &still) else { return j }
            if let said { call.warn(said) }
            return new.value
        }
        func value(_ j: JSON, at t: Double) throws -> Value {
            let j = try share(j), v = s.merged(try Read.value(unit(seen(j, name, s, of: loud + beside, both: !beside.isEmpty, note: call.warn)), s.reading, old: s.reading(now(s, k, at: t)), name: s.name, scene, note: call.warn), over: now(s, k, at: t))
            return turns ? v : Setter.facing(v, j, s, k, note: call.warn)
        }
        var list: [(t: Double, v: Value, ease: EaseCurve)] = []
        // (One keyframe moves nothing: with a start and a goal besides it, those are meant.)
        if let j = call["keyframes"], case var given = try points(j, name, all: alone, note: call.warn), given.count > 1 || start == nil || goal == nil {
            // An ease on the last keyframe alone can only be meant for the way there.
            if given.count > 1, given.last?.ease != nil, given.first?.ease == nil {
                for i in given.indices.dropLast() { given[i].ease = given[i + 1].ease }
                given[given.count - 1].ease = nil
                call.warn("“ease” belongs to the way on from a keyframe. The last one had one and the first had none, so each was used for the way to its keyframe.")
            }
            list = try zip(given, try times(given.map { ("time", $0.time) }, k, f, note: call.warn)).map { x, t in (t, try value(x.value, at: t), try x.ease.map { try curve($0, note: call.warn) } ?? usual) }
            if start != nil || goal != nil { call.warn("“keyframes” were given, so “from” and “to” were ignored.") }
        } else {
            // (A length of "end" is one until the clip ends.)
            var long = Adding.isAll(call) ? nil : try f.length("duration", in: k)
            // With a start and an end, a length that has no room after the start is the one of the clip.
            if let l = long, late == nil, let x = call["start"], let y = call["end"], case let t = try times([("start", x), ("end", y)], k, f, note: { _ in }), t[1] > t[0] + 1e-6, t[0] + l > k.duration + f.comp.frame {
                long = nil
                call.warn("“start” and “end” say how long it takes, so “duration” was left out.")
            }
            // As long as the video, for a clip that is shorter: its own whole length is meant.
            if let l = long, l > k.duration + f.comp.frame, abs(l - f.comp.duration) < f.comp.frame {
                long = nil
                call.warn("The video is \(Show.seconds(l)) long, but \(k.id) only \(Show.seconds(k.duration)), so the movement ends with the clip.")
            }
            let starts = call.has("start")
            let ends = ["start", "end"].compactMap { n in n == "end" && (long != nil && starts || late != nil) ? nil : call[n].map { (name: n, value: $0) } }, t = try times(ends, k, f, note: call.warn)
            var z = ends.last?.name == "end" ? t.last : nil
            // The same for an end that is the one of the video. (One time for several clips is meant as it is.)
            if let e = z, one, !starts || t[0] < f.comp.frame, e > k.duration + f.comp.frame, abs(e - f.comp.duration) < f.comp.frame {
                z = k.duration
                call.warn("The video is \(Show.seconds(e)) long, but \(k.id) only \(Show.seconds(k.duration)), so the movement ends with the clip.")
            }
            // An end and a length say when it starts, too.
            var a = starts ? t[0] : long.flatMap { l in z.map { max(0, $0 - l) } } ?? 0, b = z ?? long.map { a + $0 } ?? k.duration
            // What is gone after its first moments is seen no more: a fade to nothing is how a clip leaves, so it belongs to its end. (A white flash is another matter. What stands for a title is a shape with a link.)
            if let long, !starts, z == nil, !call.has("loop"), long < k.duration * 0.6, ["opacity", "volume", "reveal"].contains(s.name), [.text, .video, .image, .comp, .audio].contains(k.kind) || k.kind == .shape && k.link != nil, let goal, try value(goal, at: long).number == 0 {
                (a, b) = (k.duration - long, k.duration)
                call.warn("Without a “start” \(s.name == "reveal" ? "the letters of \(k.id) go" : "\(k.id) fades") at its end, from \(Show.seconds(a)) to \(Show.seconds(b)). Gone right after its beginning, it would be missing for the rest of its time; \"start\": 0 does that.")
            }
            if a > k.duration - f.comp.frame / 2 {
                // (What is no value isn't offered once more.)
                for v in [start, goal].compactMap({ $0 }) { _ = try value(v, at: 0) }
                // As long as it was meant to be, whatever its two times counted from.
                let said = try ends.map { try f.time($0.value, $0.name, in: k) }, l = min(k.duration, long ?? (said.count == 2 && said[1] > said[0] ? said[1] - said[0] : 0.5)), more = ["from": start, "to": goal].compactMapValues { $0 }
                throw CommandError("\(k.id) is over by then: it is \(Show.seconds(k.duration)) long, and “start” and “end” are seconds from its start. For its last \(Show.seconds(l)): \(Show.call("animate", .object(["clip": .string(k.id), "property": .string(name), "start": .number((k.duration - l).tidy), "end": .number(k.duration.tidy)].merging(more) { x, _ in x })))")
            }
            // Four seconds in a clip of three: what was asked for is where it ends, and cut off it would never get there. (Of what repeats itself one round is that
            // long, and one movement for several clips is the same in all of them.)
            if one, b > k.duration + f.comp.frame, !call.has("loop") {
                call.warn("\(k.id) is only \(Show.seconds(k.duration)) long, so the movement takes \(Show.seconds(k.duration - a)), until its end, and not \(Show.seconds(b - a)).")
                b = k.duration
            }
            guard b > a + 1e-6 else { throw CommandError("The movement has to end after it starts: \(Show.seconds(a)) to \(Show.seconds(b)) doesn't.") }
            let from = try start.map { try value($0, at: a) } ?? now(s, k, at: goal != nil ? a : b), to = try goal.map { try value($0, at: b) } ?? now(s, k, at: b)
            // "From 100 to 120" is how something gets bigger, and opacity ends at 100. “Nothing moves” was read as advice to begin at 80.
            // (From 0 to 255 is a fade in another unit.)
            if s.spec.id == "opacity", s.owner == .clip, case let ends = [start, goal].compactMap({ $0.flatMap(Read.number)?.value }), ends.max() ?? 0 > 100, min(ends.min() ?? 0, from.number, to.number) >= 50 {
                let more = ["start", "end", "duration", "ease"].reduce(into: ["clip": call["clip"] ?? .string(k.id), "property": "scale", "from": start.flatMap(Read.number).map { .number(max(100, $0.value).tidy) } ?? 100, "to": goal.flatMap(Read.number).map { .number(max(100, $0.value).tidy) } ?? 100] as [String: JSON]) { $0[$1] = call[$1] }
                let grows = "What gets bigger is “scale”: \(Show.call("animate", .object(more)))."
                if from == to { throw CommandError("Nothing was changed: opacity ends at 100%, so from \(s.show(from)) on nothing would move. \(grows)") }
                call.warn("Opacity is how well \(k.id) can be seen. \(grows)")
            }
            list = [(a, from, usual), (b, to, usual)]
            if let j = late { call.warn("“end” is a time, and \(Read.number(j)?.value == 0 ? "nothing ends at 0" : "\(k.id) is only \(Show.seconds(k.duration)) long"), so \(j.text ?? "") was taken as “to”.") }
            if from == to { call.warn("\(s.name) of \(k.id) is \(s.show(from)) at both ends, so nothing moves.") }
        }
        guard let last = list.map(\.t).max(), let first = list.map(\.t).min() else { throw CommandError("“keyframes” is empty.") }
        if first < -1e-6 { throw CommandError("“time” counts from the start of the clip and can't be less than 0.") }
        var q = s.prop(k)
        let before = q.keys.count
        Edits.animate(&q, s.spec, list)
        if loop != "no" { q.expression = "loopOut(\"\(loop)\")" } else if q.expression != nil { call.warn("\(s.name) of \(k.id) also has an expression, which runs on top of the keyframes (clear_animation removes both).") }
        Edits.change(k.id, f.comp.id, in: &p) { s.set(q, in: &$0) }
        let path = q.followsPath(s.spec), row = list.sorted { $0.t < $1.t }
        if last > k.duration + 0.02 {
            var note = cut(k, s, q, last)
            // As long as just one other clip: a text was moved for the six seconds of the video under it.
            let fits = one && first < f.comp.frame ? f.comp.clips.filter { $0.id != k.id && abs($0.duration - last) < f.comp.frame && $0.spec(s.spec.id) != nil && s.owner == .clip } : []
            if fits.count == 1 { note += call.otherwise("\(fits[0].label) is \(Show.seconds(last)) long. If that one was meant", call.again(["clip": .string(fits[0].id)])) }
            call.warn(note)
        }
        // How a clip arrives stays when it is to move otherwise as well: under a slow zoom it still came flying out of the dark.
        if s.spec.id == "scale", s.owner == .clip, let d = k.props["depth"]?.keys, let z = d.last, z.t < k.duration * 0.6, z.t < 3 {
            let clip = one ? call["clip"] ?? .string(k.id) : .string(k.id), title = k.kind == .shape && !Titles.parts(k.id, f.comp).isEmpty
            if !title, let m = MotionPreset.applied(.enter, to: k, comp: f.comp, size: Sizing.natural(k, p, f.comp)) {
                call.warn("\(k.id) also arrives with \(m.preset.name), in its first \(Show.seconds(m.duration)). To take that off: \(Show.call("clear_animation", ["clip": clip, "property": "arrival"])).")
            } else {
                // (What moves later as well, like a fade at the end, would go as a whole.)
                let with = ["depth", "opacity", "position", "rotation"].filter { k.props[$0]?.keys.last.map { $0.t <= z.t + 0.02 } ?? false }
                call.warn("\(k.id) also arrives with a movement: its \(Read.list(with)) \(with.count == 1 ? "moves" : "move") in its first \(Show.seconds(z.t)). To take that off: \(Show.call("clear_animation", ["clip": clip, "property": .string(with.joined(separator: ", "))])).")
            }
        }
        var text = "\(s.name) "
        if row.count == 1 { text += "\(s.show(q.keyed(at: first, path: path))) at \(Show.time(first)) of the clip" }
        else if row.count > 2 { text += row.map { "\(s.show($0.v)) at \(Show.time($0.t))" }.joined(separator: ", ") }
        else {
            // In the words people ask in ("during its last half second"), and by both clocks: the other times were taken for a mistake.
            let later = shift(f), at = k.start + (later ?? 0)
            let clocks = "\(Show.span(first, last)) of the clip\(at > f.comp.frame / 2 ? ", \(Show.span(at + first, at + last)) of \(later == nil ? "“\(f.comp.name)”" : "the video")" : "")"
            text += "\(s.show(q.keyed(at: first, path: path))) → \(s.show(q.keyed(at: last, path: path)))\(Show.part(first, last, of: k.duration).map { " \($0) (\(clocks))" } ?? ", \(clocks)")"
        }
        let ways = row.dropLast().map { said($0.ease) }, same = Set(ways).count < 2
        text += (row.count == 1 ? "" : ", \(same ? ways.first ?? said(usual) : ways.joined(separator: ", then "))") + (loop == "no" ? "" : loop == "cycle" ? ", repeating" : ", back and forth")
        if q.keys.count == 1 {
            let note = "One keyframe alone moves nothing: \(s.name) of \(k.id) is \(s.show(q.keyed(at: first, path: path))) all the time. A second one, at another time, makes it move."
            if let d = call.draft { d.lone.append((f.comp.id, k.id, { s.prop($0).keys.count }, note)) } else { call.warn(note) }
        }
        if before > 0, q.keys.count > list.count { text += " (now \(q.keys.count) keyframes: \(q.keys.map { "\(s.show($0.v)) at \(Show.time($0.t))" }.joined(separator: ", ")))" }
        return (text, .array(q.keys.map { ["time": .number($0.t.tidy), "value": s.reading($0.v).json] }))
    }

    /// A movement that goes on after its clip.
    private static func cut(_ k: Clip, _ s: Slot, _ q: Prop, _ last: Double) -> String {
        let path = q.followsPath(s.spec), got = s.show(q.keyed(at: k.duration, path: path)), goal = s.show(q.keyed(at: last, path: path))
        return "\(k.id) is only \(Show.seconds(k.duration)) long, so the movement (until \(Show.seconds(last))) is cut off by its end\(got == goal ? "" : ": \(s.name) gets to \(got) and not to \(goal)")."
    }

    /// Keyframes in the ways people write them: objects, pairs, or {"0": 0, "1.5": 100}. `all`: every one of them has to have a value for the property.
    static func points(_ j: JSON, _ name: String, all: Bool, note: (String) -> Void) throws -> [(time: JSON, value: JSON, ease: String?)] {
        if let o = j.object, o["time"] == nil, o["t"] == nil { return o.map { (.string($0.key), $0.value, nil) } }
        let list = j.array ?? (j.object != nil ? [j] : []), last = name.split(separator: ".").last.map(String.init) ?? name
        guard !list.isEmpty else { throw CommandError("“keyframes” is a list like [{\"time\": 0, \"value\": 0}, {\"time\": 1, \"value\": 100}].") }
        return try list.enumerated().compactMap { i, k in
            if let a = k.array, a.count >= 2 { return (a[0], a.count == 3 && a[2].double != nil ? .array([a[1], a[2]]) : a[1], a.count == 3 ? a[2].double == nil ? a[2].text : nil : nil) }
            let named = k.object?.first { Easing.key($0.key) == Easing.key(last) }, point: JSON? = k["x"] != nil && k["y"] != nil ? k : .none
            let v = k[name] ?? named?.value ?? k.field("value", "v", "to", "val") ?? point
            if v == nil, !all { return nil }
            guard let t = k.field("time", "t", "at", "frame_time", "offset", "timestamp") ?? k.field("frame").flatMap(\.double).map({ .string("\($0.short)f") }), let v else { throw CommandError("Keyframe \(i + 1) needs a “time” (seconds from the clip's start) and a “value”: {\"time\": 0.5, \"value\": 100}.") }
            if all, let more = k.object?.keys.filter({ !own.contains(Easing.key($0)) && Easing.key($0) != Easing.key(last) && $0 != name && !["x", "y"].contains($0) }).sorted(), !more.isEmpty {
                note("\(Read.list(more.map { "“\($0)”" })) in the keyframes \(more.count == 1 ? "was" : "were") ignored: they are for “\(name)”. To move several at once name them all in “property”.")
            }
            return (t, v, k.field("ease", "easing", "curve", "interpolation").flatMap(curveName))
        }
    }

    // MARK: Keyframes from `set`

    /// Sets keyframes at one moment. What isn't moving yet starts from the value it had.
    static func key(_ list: [(name: String, value: JSON)], at j: JSON, _ clips: [Clip], _ f: Finder, _ call: Call, in p: inout Project) throws -> [(clip: ID, changes: [String])] {
        let list = Setter.ordered(list)
        var done: [(clip: ID, changes: [String])] = []
        for (title, named) in Titles.each(clips, f.comp) {
            let whole = title.isEmpty ? [] : list.filter { Carrier.moves($0.name, title, named[0]) }, own = list.filter { x in !whole.contains { $0.name == x.name } }
            if !own.isEmpty { done += try key(own, at: j, each: named, f, call, in: &p) }
            if whole.isEmpty { continue }
            let spots = whole.contains { $0.value.text.flatMap(ParamSpec.namedSpot) != nil }, fades = whole.filter { Carrier.fades($0.name, title) }, rest = whole.filter { !Carrier.fades($0.name, title) }
            var said: [String] = []
            if !fades.isEmpty { said += try Carrier.moment(title, f.comp.id, call, in: &p, at: { try time(j, "at", $0, f, note: { _ in }) }) { k, p in try key(fades, at: j, each: [k], f, call, in: &p) }.first?.changes ?? [] }
            if !rest.isEmpty { said += try Carrier.change(title, seen: named.count == 1 && !spots ? named[0] : nil, f.comp.id, call, in: &p) { k, p in try key(rest, at: j, each: [k], f, call, in: &p) }.first?.changes ?? [] }
            if said.isEmpty { continue }
            done += all(title, named, f.comp).map { ($0, said) }
            Titles.tell(title, named.map(\.id), "moves", call)
        }
        return done
    }

    private static func key(_ list: [(name: String, value: JSON)], at j: JSON, each clips: [Clip], _ f: Finder, _ call: Call, in p: inout Project) throws -> [(clip: ID, changes: [String])] {
        var done: [(clip: ID, changes: [String])] = []
        for k in clips {
            let t = try time(j, "at", k, f, note: call.warn)
            var said: [String] = []
            for var x in k.kind.hasSourceTime ? Setter.parted(list) : list {
                guard var now = p.comp(f.comp.id)?.clip(k.id) else { continue }
                if let px = Setter.pixels(x.name, x.value, now, note: call.warn) { x = ("widthheight", px) }
                var there = Finder.slot(x.name, now, value: x.value, note: call.warn)
                if there == nil || x.value.object != nil && Setter.inEffect(x.name) != nil, let y = try Setter(call: call, comp: f.comp.id).moving(x, k.id, in: &p), let n = p.comp(f.comp.id)?.clip(k.id) { (x, now, there) = (y, n, Finder.slot(y.name, n, note: call.warn)) }
                guard let s = there, s.spec.animatable else {
                    // Names, times and flags have no keyframes.
                    let alone = "“\(x.name)” can't be animated, so it was set for the whole clip."
                    let r = try Setter(call: call, comp: f.comp.id).apply([x], to: [k.id], in: &p)
                    let new = Setter.effect(for: x.name) != nil && k.kind.isVisual ? "“\(x.name)” is new on \(k.id), so it was set for the whole clip. Now it can move, too." : alone
                    if let r = r.first(where: { $0.clip == k.id }) { said += r.changes; call.warn(there == nil ? Setter.inEffect(x.name).map { "“\(x.name)” was set for the whole clip. For keyframes name one setting: “\($0.id).\($0.amount)”." } ?? new : alone) }
                    continue
                }
                let old = Motion.now(s, now, at: t), v = Setter.facing(s.merged(try Read.value(seen(x.value, x.name, s, note: call.warn), s.reading, old: s.reading(old), name: s.name, f.scene(now), note: call.warn), over: old), x.value, s, now, note: call.warn)
                var q = s.prop(now)
                let path = q.followsPath(s.spec), fresh = q.keys.isEmpty && t > 0.001
                if fresh { q.setKey(0, q.value, path: path) }
                let had = q.keyIndex(at: t) != nil, i = q.setKey(t, v, path: path)
                if !had, i > 0 { q.setCurve(i - 1, try curve("easyEase"), path: path) }
                q.value = q.keys.last?.v ?? v
                Edits.change(k.id, f.comp.id, in: &p) { s.set(q, in: &$0) }
                if t > k.duration + 0.02 { call.warn(cut(k, s, q, t)) }
                said.append(fresh ? "\(s.name) goes from \(s.show(old)) at \(Show.time(0)) to \(s.show(v)) at \(Show.time(t)) of the clip" : "\(s.name) \(s.show(v)) at \(Show.time(t)) of the clip (\(Read.count(q.keys.count, "keyframe")))")
            }
            if !said.isEmpty { done.append((k.id, said)) }
        }
        return done
    }

    // MARK: ease, clear_animation

    /// Everything of a clip that has keyframes or an expression.
    static func moving(_ k: Clip) -> [Slot] {
        var out: [Slot] = []
        for s in k.specs { if k.props[s.id]?.isAnimated ?? false { out.append(Slot(owner: .clip, spec: s, name: s.id)) } }
        for e in k.effects { for s in EffectRegistry.shared[e.type]?.allParams ?? [] { if e.params[s.id]?.isAnimated ?? false { out.append(Slot(owner: .effect(e.id), spec: s, name: "\(e.type).\(s.id)")) } } }
        for m in k.masks { for s in ClipProps.mask { if m.props[s.id]?.isAnimated ?? false { out.append(Slot(owner: .mask(m.id), spec: s, name: "\(m.id).\(s.id)")) } } }
        return out
    }

    /// "arrival" and "exit": how a clip comes and goes, without what else moves on it.
    private static func end(_ name: String) -> MotionPreset.Group? {
        ["arrival": .enter, "arriving": .enter, "entrance": .enter, "enter": .enter, "intro": .enter, "in": .enter, "animationin": .enter,
         "exit": .leave, "leaving": .leave, "out": .leave, "outro": .leave, "animationout": .leave][Easing.key(name)]
    }

    private static func isAll(_ names: [String]) -> Bool { names.isEmpty || names.contains { ["all", "everything"].contains(Easing.key($0)) } }

    /// The animated properties with these names; all of them without any.
    private static func chosen(_ k: Clip, _ names: [String], _ f: Finder) throws -> [Slot] {
        let all = moving(k)
        // (The hold of a still is no movement.)
        if isAll(names) { return Edits.shown(k).isStill ? all.filter { $0.owner != .clip || $0.spec.id != "timeRemap" } : all }
        return try names.map { n in
            let s = try f.slot(n, k)
            guard s.prop(k).isAnimated else { throw CommandError("\(s.name) of \(k.label) has no keyframes.\(all.isEmpty ? " Nothing on it moves." : " These have: \(all.map(\.name).joined(separator: ", ")).")") }
            return s
        }
    }

    /// What a property stays at once nothing moves it: what it has for most of the time, else what it is on every new clip, else what it has for a while, and only
    /// then what it has in the middle. (There a short pulse is at its largest, and a spin stands askew.) Nothing stays gone.
    private static func rest(_ s: Slot, _ k: Clip) -> Value {
        let l = s.prop(k).keys, middle = now(s, k, at: k.duration / 2)
        guard let first = l.first, let last = l.last else { return middle }
        // (After a whole turn it stands as before.)
        func key(_ v: Value) -> Value { s.spec.kind == .angle ? .number((v.number - 360 * (v.number / 360).rounded(.down)).tidy) : v }
        var held: [Value: (v: Value, long: Double, order: Int)] = [:]
        func still(_ v: Value, _ a: Double, _ b: Double) {
            let n = held.count
            held[key(v), default: (v, 0, n)].long += max(0, min(b, k.duration) - max(a, 0))
        }
        still(first.v, 0, first.t)
        for (a, b) in zip(l, l.dropFirst()) where a.v == b.v || a.out == .hold { still(a.v, a.t, b.t) }
        still(last.v, last.t, k.duration)
        func gone(_ v: Value) -> Bool { ["opacity", "volume", "reveal"].contains(s.spec.id) && v.number == 0 || s.spec.id == "scale" && v.point.x * v.point.y == 0 }
        let most = held.values.filter { !gone($0.v) && $0.long > 0 }.max { ($0.long, -$0.order) < ($1.long, -$1.order) }
        if most?.long ?? 0 <= k.duration / 2, l.contains(where: { key($0.v) == key(s.spec.def) }) { return s.spec.def }
        return most?.v ?? middle
    }

    /// The clips whose keyframes are meant, each with the names of its properties; none are all of them. A title moves with one clip and fades with
    /// each of its own. What its design does on its own stays, unless that is asked for by name.
    private static func meant(_ clips: [Clip], _ names: [String], _ f: Finder, whole p: Project? = nil) throws -> [(clip: Clip, names: [String])] {
        let all = isAll(names), c = f.comp
        return try Titles.each(clips, c).flatMap { title, named -> [(clip: Clip, names: [String])] in
            let carrier = Carrier.of(title)
            // (What is locked and hangs on it would move in another way, too.)
            if p == nil, let h = carrier, case let shut = title.filter({ c.isLocked($0) && $0.parent == h.id }), !shut.isEmpty, all ? !moving(h).isEmpty : names.contains(where: { Finder.slot($0, h, note: { _ in })?.prop(h).isAnimated ?? false }) { throw Titles.held(title, shut, "get another place or movement", f) }
            // (`whole`: where nothing moves it as one thing, all of its clips are meant, not only the one that was named.)
            if all { return (carrier.flatMap { moving($0).isEmpty ? nil : [$0] } ?? (p != nil && !title.isEmpty ? title.filter { !Carrier.isOne($0) } : named)).map { ($0, []) } }
            var out: [(clip: Clip, names: [String])] = []
            for n in names {
                var to = named
                if let h = carrier, end(n) != nil || Finder.slot(n, h, note: { _ in })?.prop(h).isAnimated ?? false { to = [h] } else if Carrier.moves(n, title, named[0]), Finder.slot(n, named[0], note: { _ in })?.spec.id == "opacity" {
                    let fading = title.filter { $0.prop("opacity").isAnimated }
                    if !title.isEmpty, !fading.isEmpty { to = fading }
                } else if let p, let g = end(n), case let l = fade(g, title, c, p), l.contains(where: { $0.id == named[0].id }) { to = l }
                for k in to { if let i = out.firstIndex(where: { $0.clip.id == k.id }) { out[i].names.append(n) } else { out.append((k, [n])) } }
            }
            return out
        }
    }

    /// The clips of a title that fade in, or out, together: on all of them that is over, or begins, at one moment. Such a fade comes with most ways in and out.
    private static func fade(_ g: MotionPreset.Group, _ title: [Clip], _ c: Comp, _ p: Project) -> [Clip] {
        let all = Titles.seen(title, c).filter { !$0.locked && !c.lane($0.lane).locked }.compactMap { k -> (clip: Clip, at: Double)? in
            guard let l = MotionPreset.applied(g, to: k, comp: c, size: Sizing.natural(k, p, c)), isFade(l.preset) else { return nil }
            return (k, k.start + l.start + (g == .enter ? l.duration : 0))
        }
        // (What comes later, or goes sooner, by itself does that at another moment.)
        guard let first = all.min(by: { g == .enter ? $0.clip.start < $1.clip.start : $0.clip.end > $1.clip.end }) else { return [] }
        return all.filter { abs($0.at - first.at) < c.frame * 1.1 }.map(\.clip)
    }

    /// Who says "all" means those that have it: with a song among them nothing moved. Those that haven't are told.
    private static func having(_ names: [String], _ named: [Clip], _ f: Finder, _ call: Call) -> [Clip] {
        func has(_ k: Clip) -> Bool { names.contains { n in (try? f.slot(n, k)) != nil || (k.kind.hasSourceTime && Easing.key(n) == "speed") || k.kind.isVisual && Setter.comes(n) } || Titles.parts(k.id, f.comp).count > 1 && names.contains(where: Titles.isCommon) }
        let fit = named.count > 1 ? named.filter(has) : [], clips = fit.isEmpty ? named.filter(\.kind.isVisual) + named.filter { !$0.kind.isVisual } : fit, not = named.filter { k in !clips.contains { $0.id == k.id } && !Carrier.isOne(k) }
        if !not.isEmpty { call.warn("\(Finder.some(not)) \(not.count == 1 ? "has" : "have") no \(Read.list(names.map { "“\($0)”" }, "or")) and \(not.count == 1 ? "stayed as it was" : "stayed as they were").") }
        return clips
    }

    /// The clip that an answer is about: not the one that moves a title, which nobody knows, but the one of the title that was named.
    private static func asked(_ k: Clip, _ clips: [Clip], _ c: Comp) -> Clip {
        let title = Carrier.isOne(k) ? Titles.parts(k.id, c) : []
        return clips.first { x in x.id != k.id && title.contains { $0.id == x.id } } ?? Titles.main(title) ?? k
    }

    /// What was done to the clip that moves a title was done to the title.
    private static func spread(_ done: [(clip: ID, changes: [String])], _ c: Comp) -> [(clip: ID, changes: [String])] {
        done.flatMap { d -> [(clip: ID, changes: [String])] in
            guard let k = c.clip(d.clip), Carrier.isOne(k) else { return [d] }
            return Titles.parts(k.id, c).filter { !Carrier.isOne($0) }.map { ($0.id, d.changes) }
        }
    }

    static func ease(_ call: Call) throws -> CommandResult {
        let c = try curve(of: call), influence = try call.number("influence"), speed = try call.number("speed"), side = try call.choice("side", ["both", "in", "out"], also: ["into": "in", "incoming": "in", "outgoing": "out", "arrive": "in", "leave": "out"]) ?? "both"
        guard c != nil || influence != nil || speed != nil else { throw CommandError("Say which “ease”: \(Easing.all.prefix(10).map(\.id).joined(separator: ", "))…, a cubic bezier like \"0.2, 0.9, 0.1, 1\", or “influence” and “speed”.") }
        if c != nil, influence != nil || speed != nil { call.warn("“ease” was used; “influence” and “speed” are for setting the curve by hand and were ignored.") }
        let (done, ids, comp, p): ([(clip: ID, changes: [String])], [ID], ID, Project) = try call.edit { p in
            let f = try call.finder(p), clips = try f.editable()
            let all = try meant(clips, try call.names("property"), f)
            var done: [(clip: ID, changes: [String])] = [], still: [Clip] = [], failed: Error?
            for (k, names) in all {
                var list: [Slot] = []
                // (One without it is no reason to leave the others as they are.)
                do { list = try chosen(k, names, f).filter { $0.prop(k).keys.count > 1 } } catch { if all.count < 2 { throw error }; if failed == nil || failed is UnknownProperty { failed = error } }
                // (The clip that moves a title as a whole is nothing that anybody sees: its own clips are told.)
                if list.isEmpty { if !Carrier.isOne(k) || all.count < 2 { still.append(asked(k, clips, f.comp)) }; continue }
                for s in list {
                    var q = s.prop(k)
                    let path = q.followsPath(s.spec), n = q.keys.count
                    var one: Int?
                    if let i = try call.integer("keyframe", -99...999) {
                        let at = i < 0 ? n + i : i - 1
                        guard q.keys.indices.contains(at) else { throw CommandError("\(s.name) of \(asked(k, clips, f.comp).id) has \(n) keyframes; there is no number \(i).") }
                        one = at
                    }
                    if let c {
                        for i in 0..<(n - 1) where one == nil || (i == one && side != "in") || (i + 1 == one && side != "out") { q.setCurve(i, c, path: path) }
                    } else {
                        let e = Ease(speed: speed ?? 0, influence: (influence ?? 100.0 / 3).clamped(0.1, 100)), d = path ? 1 : q.keys[0].v.components?.count ?? 1
                        for i in q.keys.indices where one == nil || i == one {
                            q.setSide(i, into: side == "out" ? nil : .bezier, out: side == "in" ? nil : .bezier)
                            if side != "out" { q.keys[i].intoEase = Array(repeating: e, count: d) }
                            if side != "in" { q.keys[i].outEase = Array(repeating: e, count: d) }
                        }
                    }
                    Edits.change(k.id, f.comp.id, in: &p) { s.set(q, in: &$0) }
                }
                done.append((k.id, ["\(list.map(\.name).joined(separator: ", ")) \(list.count == 1 ? "moves" : "move") with \(c.map { $0.id == "custom" ? said($0) : "\($0.name) (\($0.about))" } ?? "influence \((influence ?? 100.0 / 3).short) %, speed \((speed ?? 0).short)")"]))
            }
            if done.isEmpty { throw failed ?? CommandError("\(Finder.some(still)) \(still.count == 1 ? "has" : "have") no movement to ease. Make some with animate or apply_motion.") }
            if !still.isEmpty { call.warn("\(Finder.some(still)) \(still.count == 1 ? "has" : "have") no keyframes\(failed == nil ? "" : " there") and stayed as before.") }
            done = spread(done, f.comp)
            return ((done, done.map(\.clip), f.comp.id, p), "Change easing")
        }
        return CommandResult(Editing.said(done, p.comp(comp)) + ".", data: Editing.data(ids))
    }

    static func rove(_ call: Call) throws -> CommandResult {
        let numbers = try call.names("keyframes").flatMap { s -> [Int] in
            let ends = s.split(separator: "-").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let a = ends.first ?? nil, let b = ends.last ?? nil, ends.count < 3, a > 0, a <= b, b < 100_000 else { throw CommandError("“keyframes” takes numbers counted from 1, like \"2, 3\" or \"2-4\", not “\(s)”.") }
            return Array(a...b)
        }
        let (done, ids, comp, p): ([(clip: ID, changes: [String])], [ID], ID, Project) = try call.edit { p in
            let f = try call.finder(p), clips = try f.editable()
            var done: [(clip: ID, changes: [String])] = [], without: [Clip] = [], still: [String] = []
            for (k, _) in try meant(clips, ["position"], f) {
                var q = k.prop("position")
                let last = q.keys.count - 1, some = (numbers.isEmpty ? Array(q.keys.indices) : Set(numbers.map { $0 - 1 }).sorted()).filter { $0 > 0 && $0 < last }
                if last < 2 || !q.followsPath(k.spec("position")) {
                    without.append(asked(k, clips, f.comp))
                } else if some.isEmpty {
                    still.append("The first and the last keyframe of \(asked(k, clips, f.comp).label) keep their time; between them \(last > 2 ? "are 2 to \(last)" : "is only 2").")
                } else if q.rove(some) == 0 {
                    still.append("\(asked(k, clips, f.comp).label) stands still there, so there is nothing to spread.")
                } else {
                    Edits.change(k.id, f.comp.id, in: &p) { $0.props["position"] = q }
                    done.append((k.id, ["Position runs evenly through \(some.count == 1 ? "keyframe" : "keyframes") \(some.map { "\($0 + 1) at \(Show.time(q.keys[$0].t))" }.joined(separator: ", ")) of the clip"]))
                }
            }
            if !without.isEmpty { still.append("\(Finder.some(without)) \(without.count == 1 ? "has" : "have") no path with three keyframes or more; animate with property position makes one.") }
            if done.isEmpty { throw CommandError(still.joined(separator: " ")) }
            still.forEach(call.warn)
            done = spread(done, f.comp)
            return ((done, done.map(\.clip), f.comp.id, p), "Rove Across Time")
        }
        return CommandResult(Editing.said(done, p.comp(comp)) + ".", data: Editing.data(ids))
    }

    static func clear(_ call: Call) throws -> CommandResult {
        let (done, ids, comp, old, p): ([(clip: ID, changes: [String])], [ID], ID, Double, Project) = try call.edit { p in
            let f = try call.finder(p), clips = try f.editable()
            func stop(_ k: Clip, _ names: [String], in p: inout Project) throws -> [String] {
                var said: [String] = []
                let ways = names.filter { end($0) != nil && Finder.slot($0, k, note: { _ in }) == nil }, others = names.filter { !ways.contains($0) }
                for n in ways {
                    guard let g = end(n), let now = p.comp(f.comp.id)?.clip(k.id) else { continue }
                    let size = Sizing.natural(now, p, f.comp)
                    guard let m = MotionPreset.applied(g, to: now, comp: f.comp, size: size) else {
                        let all = moving(k).map(\.name)
                        throw CommandError("\(k.label) \(g == .enter ? "arrives" : "leaves") without a ready-made movement.\(all.isEmpty ? " Nothing on it moves." : " These have keyframes: \(all.joined(separator: ", ")).")")
                    }
                    Edits.change(k.id, f.comp.id, in: &p) { MotionPreset.remove(g, from: &$0, comp: f.comp, size: size) }
                    said.append("\(g == .enter ? "arrives" : "leaves") without \(m.preset.name) now")
                }
                let list = try ways.isEmpty || !others.isEmpty ? chosen(k, others, f) : []
                /// Without the moves of the camera and those that go on, where they only move what is named. What they brought along goes with them: a pan makes the
                /// picture larger, so that no edge is seen on the way.
                func free(_ k: Clip) -> Clip {
                    [MotionPreset.Group.camera, .loop].reduce(k) { k, g in
                        var x = k
                        MotionPreset.remove(g, from: &x, comp: f.comp, size: Sizing.natural(k, p, f.comp))
                        return moving(k).allSatisfy { s in s.prop(x) == s.prop(k) || list.contains { $0.name == s.name } } ? x : k
                    }
                }
                /// Whether it fills the frame the whole time, also when a property stays at one value.
                func fills(_ k: Clip, _ s: Slot? = nil, _ v: Value? = nil) -> Bool {
                    var x = k
                    if let s, let v { s.set(Prop(v), in: &x) }
                    let w = f.comp.size.x / 2 - 1, h = f.comp.size.y / 2 - 1
                    return (0...10).allSatisfy { i in
                        guard let b = Sizing.box(x, p, f.comp, at: x.start + x.duration * Double(i) / 10.01) else { return false }
                        return b.min.x <= -w && b.max.x >= w && b.min.y <= -h && b.max.y >= h
                    }
                }
                var still = free(k), calm = k
                // (A pulse on top of it hides how large it is.)
                for s in list where s.prop(still).isAnimated { s.set(Prop(rest(s, still)), in: &calm) }
                still = free(calm)
                for s in list {
                    if s.spec.id == "timeRemap", s.owner == .clip {
                        // Without its ramp the clip plays on from where it starts, the same way round, as long as there is footage.
                        let from = k.sourceTime(at: 0), back = k.playsBackwards, room = back ? from : (Timeline.sourceLength(k, in: p) ?? .infinity) - from
                        guard room > f.comp.frame else { throw CommandError("\(k.label) shows the last frame of its file, so there is nothing to play on with.") }
                        let twins = Edits.twins(k, f.comp).map(\.id), long = k.duration > room ? f.comp.rate.time(ofFrame: f.comp.rate.frame(at: room)) : k.duration
                        for i in [k.id] + twins {
                            Edits.change(i, f.comp.id, in: &p) { $0.props["timeRemap"] = nil; $0.sourceIn = back ? max(0, from - long) : from; $0.speed = 1; $0.reversed = back }
                            if long < k.duration { Timeline.setLength(i, long, comp: f.comp.id, in: &p) }
                        }
                        said.append("plays \(back ? "backwards " : "")at normal speed again\(Edits.with(twins))")
                        continue
                    }
                    var v = rest(s, still), why = ""
                    // (Ken Burns without its zoom still moves to the side: at its first size it would show an edge on the way.)
                    if s.owner == .clip, s.spec.id == "scale", !list.contains(where: { $0.name == "position" }), k.prop("position").isAnimated,
                       let top = s.prop(k).keys.map(\.v).max(by: { $0.point.x < $1.point.x }), fills(k), !fills(k, s, v), fills(k, s, top) { (v, why) = (top, ", so that it fills the frame while it moves") }
                    Edits.change(k.id, f.comp.id, in: &p) { s.set(Prop(v), in: &$0) }
                    said.append("\(s.name) stays at \(s.show(v))\(why)")
                }
                for s in k.specs.map({ Slot(owner: .clip, spec: $0, name: $0.id) }) where k.props[s.spec.id] != still.props[s.spec.id] && !list.contains(where: { $0.name == s.name }) {
                    Edits.change(k.id, f.comp.id, in: &p) { $0.props[s.spec.id] = still.props[s.spec.id] }
                    said.append("\(s.name) is \(s.show(s.prop(still).value)) again")
                }
                return said
            }
            var done: [(clip: ID, changes: [String])] = []
            // (“In and out” are both ends.)
            let asked = try call.names("property").flatMap { ends[Easing.key($0)] == "in out" || Easing.key($0) == "inandout" ? ["in", "out"] : [$0] }, all = isAll(asked)
            var shut: [Clip] = [], still: [Clip] = [], failed: Error?
            let list = try meant(clips, asked, f, whole: p)
            for (k, names) in list {
                if !Carrier.isOne(k), k.locked || f.comp.lane(k.lane).locked { if !moving(k).isEmpty { shut.append(k) }; continue }
                let title = Carrier.isOne(k) ? Titles.parts(k.id, f.comp) : [], named = clips.filter { x in title.contains { $0.id == x.id } }
                let before = p
                var said: [String] = []
                do { said = title.isEmpty ? try stop(k, names, in: &p) : try Carrier.change(title, seen: named.count == 1 ? named[0] : nil, f.comp.id, call, in: &p) { k, p in
                    // A fade that came with the way in or out, or is all of it, lies on the clips of the title.
                    var left = names, fades: [String] = []
                    for g in [MotionPreset.Group.enter, .leave] where all || names.contains(where: { end($0) == g }) {
                        let isMore = MotionPreset.applied(g, to: k, comp: f.comp, size: Sizing.natural(k, p, f.comp)) != nil, l = fade(g, title, f.comp, p), sizes = l.map { Sizing.natural($0, p, f.comp) }
                        if l.isEmpty || all && !isMore { continue }
                        for (x, size) in zip(l, sizes) { Edits.change(x.id, f.comp.id, in: &p) { MotionPreset.remove(g, from: &$0, comp: f.comp, size: size) } }
                        if all { fades.append("\(Read.list(l.map(\.id))) \(l.count == 1 ? "doesn't" : "don't") fade \(g == .enter ? "in" : "out") any more") }
                        if !isMore { left.removeAll { end($0) == g }; fades.append(g == .enter ? "arrives without Fade In now" : "leaves without Fade Out now") }
                    }
                    return (all || !left.isEmpty ? try stop(k, left, in: &p) : []) + fades
                } } catch {
                    if list.count < 2 { throw error }
                    p = before
                    // (That of a clip which has it says more.)
                    if failed == nil || failed is UnknownProperty { failed = error }
                    if !Carrier.isOne(k) { still.append(Motion.asked(k, clips, f.comp)) }
                    continue
                }
                let own = all && !said.isEmpty ? title.filter { x in !Carrier.isOne(x) && !f.comp.isLocked(x) && p.comp(f.comp.id)?.clip(x.id).map { !moving($0).isEmpty } ?? false }.map(\.id) : []
                if !own.isEmpty { call.warn("What its clips do by themselves goes on. To stop that, too: \(Show.call("clear_animation", ["clip": .string(own.joined(separator: ", "))])).") }
                if !said.isEmpty { done.append((k.id, said)) }
            }
            for (title, named) in Titles.each(clips, f.comp) where title.contains(where: { x in !Carrier.isOne(x) && !named.contains { $0.id == x.id } && done.contains { $0.clip == x.id } }) { Titles.tell(title.filter { x in !shut.contains { $0.id == x.id } }, named.map(\.id), all ? "stands still" : "changed", call) }
            if !shut.isEmpty { call.warn("\(Finder.some(shut)) \(shut.count == 1 ? "is locked and stayed as it was" : "are locked and stayed as they were").") }
            if done.isEmpty, let failed { throw failed }
            if !still.isEmpty { call.warn("\(Finder.some(still)) \(still.count == 1 ? "has no such movement and stayed as it was" : "have no such movement and stayed as they were").") }
            done = spread(done, f.comp)
            return ((done, clips.map(\.id), f.comp.id, f.comp.duration, p), "Clear animation")
        }
        if done.isEmpty { return CommandResult("Nothing moves there, so nothing was changed.", data: Editing.data(ids)) }
        return CommandResult(Editing.said(done, p.comp(comp)) + "." + Editing.length(old, p.comp(comp), p), data: Editing.data(ids))
    }

    // MARK: Presets

    /// The movements that are named. "fade in and out" is two, "none" is nothing.
    static func named(_ names: [String], note: (String) -> Void = { _ in }) -> [String] {
        let all = names.filter { !MotionWords.isNone($0) }.flatMap { n -> [String] in let m = called(n) ? [] : MotionWords.meant(n); return m.count > 1 ? m : [n] }
        guard all.count > 1 else { return all }
        // A clip arrives in one way, and most of them fade in as well: a plain fade after one of those would take its place. To the others it is
        // added, so it comes last.
        let sets = all.map { try? preset($0) }, list = zip(all, sets).filter { n, m in
            guard let m, isFade(m), let o = sets.compactMap({ $0 }).first(where: { $0.group == m.group && $0.name != m.name && fades($0) }) else { return true }
            note("\(o.name) fades \(m.group == .enter ? "in" : "out") as well, so “\(n)” needed nothing more.")
            return false
        }
        return (list.filter { !($0.1.map(isFade) ?? false) } + list.filter { $0.1.map(isFade) ?? false }).map(\.0)
    }

    private static func isFade(_ m: MotionPreset) -> Bool { ["Fade In", "Fade Out"].contains(m.name) }

    /// Whether a way to arrive or leave also changes how well a clip can be seen.
    private static func fades(_ m: MotionPreset) -> Bool {
        var k = Clip(id: "c1", kind: m.kinds.contains(.video) ? .video : .text, name: "", duration: 5)
        let c = Comp(id: "main", name: "")
        m.apply(&k, MotionPreset.Context(comp: c, size: c.size, duration: m.duration))
        return k.props["opacity"]?.keys.isEmpty == false
    }

    /// Whether there is a movement of exactly this name.
    private static func called(_ name: String) -> Bool { let k = Easing.key(name); return PresetRegistry.shared.motions.contains { Easing.key($0.id) == k || Easing.key($0.name) == k } }

    static func preset(_ name: String, note: (String) -> Void = { _ in }) throws -> MotionPreset {
        let all = PresetRegistry.shared.motions, k = Easing.key(name)
        func called(_ n: String) -> MotionPreset? { all.first { Easing.key($0.name) == Easing.key(n) || Easing.key($0.id) == Easing.key(n) } }
        if let m = called(name) ?? MotionWords.sure(name).flatMap(called) { return m }
        if all.isEmpty { throw CommandError("There are no ready-made motions in this version. Use animate with from and to instead.") }
        if let (from, to) = MotionWords.unclear(name), let m = called(from) { note("“\(name)” was read as “\(from)”: it comes in from there. “\(to)” sends it off there."); return m }
        // (Of "text" or "smooth" alone nobody can tell which one is meant.)
        if case let words = Set(Op.words(name)), case let core = MotionWords.core(name), !core.isEmpty {
            // The shortest name with these words in it.
            if k.count > 2, let m = all.filter({ words.isSubset(of: Op.words($0.name)) }).min(by: { $0.name.count < $1.name.count }) { return m }
            // Something else that is really called that goes before motions that only have to do with the word.
            let other = Words.place(name, except: "apply_motion"), elsewhere = other.map { Elsewhere(place: $0, description: "There is no motion “\(name)”. \($0.hint)") }
            if let elsewhere, other?.sure ?? false { throw elsewhere }
            if let m = called(core) ?? (MotionWords.sure(core) ?? MotionWords.meant(name).first).flatMap(called) ?? all.first(where: { $0.tags.contains { Easing.key($0) == k } }) { return m }
            if let elsewhere { throw elsewhere }
            // Part of a name; very short words are in too many of them.
            if k.count > 3, let m = PresetRegistry.shared.motion(name) { return m }
        }
        throw CommandError("There is no motion “\(name)”.\(Words.meant(name, all.map(\.name) + all.map(\.id))) \(MotionPreset.Group.allCases.map { g in "\(g.name): \(all.filter { $0.group == g }.map(\.name).joined(separator: ", "))" }.joined(separator: ". ")).")
    }

    /// “At” puts an accent in its place. What belongs to an end of the clip, or to all of it, is there all the same: that is said, with the call for a zoom, a fade
    /// or an accent right then. `undo` says whether undo takes back this movement and nothing else.
    private static func misplaced(_ t: Double?, _ m: MotionPreset, _ k: Clip, _ long: Double?, _ clip: JSON, undo: Bool, _ call: Call) -> String? {
        let all = named((try? call.names("motion")) ?? []).compactMap { try? preset($0) }
        guard let t, m.group != .emphasis, !all.contains(where: { $0.group == .emphasis }) else { return nil }
        // (Where it is anyway, by the clock of the clip or of the timeline.)
        let clock = [t, t - k.start], isFirst = clock.contains { abs($0) < 0.1 }
        func fits(_ m: MotionPreset) -> Bool { m.group == .leave ? clock.contains { abs($0 - k.duration) < min(long ?? m.duration, k.duration / 2) + 0.1 } : isFirst }
        if fits(m) || all.contains(where: fits) { return nil }
        let said = "“at” was left out: \(m.name) \(m.whole ? "goes on over the whole clip" : m.group == .enter ? "is how a clip arrives, so it is at its start" : "is how a clip leaves, so it is at its end")."
        let room = k.duration - t, out = m.name.contains("Out"), zooms = ["Zoom In", "Zoom Out", "Slow Push In", "Slow Pull Out"].contains(m.name), n = zooms ? "scale" : isFade(m) ? k.kind == .audio ? "volume" : "opacity" : nil
        // (One call for several has to be right for each of them.)
        let clips = (try? call.finder(call.project()).editable()) ?? []
        guard undo, all.count == 1, !isFirst, room > 0.1, clips.count < 2 || clips.allSatisfy({ x in x.duration > t + 0.1 && n.map { x.prop($0) == k.prop($0) } ?? true }) else { return said }
        let into = "\(Show.seconds(t)) into the clip: undo, then"
        if ["Pop", "Soft Pop", "Elastic", "Bounce Drop"].contains(m.name) { return said + " For an accent \(into) \(Show.call("apply_motion", ["clip": clip, "motion": "Pulse", "at": .number(t.tidy)]))." }
        guard let n, case let own = k.prop(n), !own.isAnimated, !zooms || own.value.point.x == own.value.point.y && own.value.point.x > 0 else { return said }
        let full = zooms ? JSON.number(own.value.point.x) : own.value.json, far: JSON = zooms ? .number((own.value.point.x * 1.2).tidy) : 0, ends = zooms != out ? (full, far) : (far, full)
        return said + " For a \(zooms ? "zoom" : "fade") \(into) \(Show.call("animate", ["clip": clip, "property": .string(n), "from": ends.0, "to": ends.1, "start": .number(t.tidy), "duration": .number(min(long ?? (m.whole ? 1 : m.duration), room).tidy)]))."
    }

    /// Puts a ready-made movement on a clip and says what it did. `new` are the clips that this command makes: undo would take them away again.
    static func apply(_ name: String, to id: ID, _ comp: ID, duration: Double? = nil, amount: Double = 1, at: Double? = nil, new: [ID] = [], _ call: Call, in p: inout Project) throws -> String {
        var m = try preset(name, note: call.warn)
        guard let c = p.comp(comp), let k = c.clip(id) else { return "" }
        // (A new clip gets what was said of each of its movements: {"name": "pulse", "at": 2}.)
        let own = call.pace.list.first { Easing.key($0.name) == Easing.key(name) }?.own ?? [:]
        let at = try at ?? own["at"].map { try time($0, "at", k, call.finder(p), note: call.warn) }, amount = try own["amount"].map { try Motion.much($0, call) } ?? amount
        // “Zoom In” is a way to arrive. One that goes on while the clip plays is a move of the camera.
        let slow = m.group == .enter && m.name.hasPrefix("Zoom") && k.kind != .text && k.duration > 2.5 ? ["Zoom In": "Slow Push In", "Zoom Out": "Slow Pull Out"][m.name] : nil
        if let slow, let duration, duration > k.duration * 0.55, let push = PresetRegistry.shared.motion(slow) {
            call.warn("“\(m.name)” is a short way to arrive. For a zoom of \(Show.seconds(duration)) “\(slow)” was used: it runs over the whole clip.")
            m = push
        }
        // Sound comes and goes by its volume.
        if k.kind == .audio, let s = ["fadein": "fadeIn", "fadeout": "fadeOut"][Easing.key(m.name)] {
            let long = min(duration ?? 1, k.duration / 2)
            let isNew = k.props[s] != Prop(.number(long)) && call.draft == nil
            Edits.change(id, comp, in: &p) { $0.props[s] = Prop(.number(long)) }
            if let at = misplaced(at, m, k, duration, call["clip"] ?? .string(id), undo: isNew, call) { call.warn(at) }
            return "\(m.name) of the sound (\(Show.seconds(long)))"
        }
        guard m.kinds.contains(k.kind) else { throw CommandError("“\(m.name)” is for \(Read.list(m.kinds.map(\.rawValue).sorted(), "or")) clips; \(k.label) is \(k.article) clip.") }
        let names = named((try? timed(call).names) ?? [])
        if isFade(m), let s = k.spec("opacity"), names.contains(where: { (try? preset($0)).map { $0.group == m.group && $0.name != m.name } ?? false }) {
            let come = m.group == .enter, l = c.snapToFrame(min(duration ?? m.duration, k.duration / 2)), a = come ? 0 : k.duration - l, b = a + l
            var q = k.prop("opacity")
            let full = q.keyed(at: come ? b : a, path: false), ease = try curve("easyEase")
            Edits.animate(&q, s, come ? [(a, .number(0), ease), (b, full, ease)] : [(a, full, ease), (b, .number(0), ease)])
            Edits.change(id, comp, in: &p) { $0.props["opacity"] = q }
            if let at = misplaced(at, m, k, duration, .string(id), undo: false, call) { call.warn(at) }
            return "fades \(come ? "in (its first" : "out (its last") \(Show.seconds(l)))"
        }
        // Coming and going together take at most the whole clip.
        let long = m.whole ? duration ?? m.duration : min(duration ?? m.duration, k.duration * (m.group == .emphasis ? 1 : 0.5))
        // (An accent lies inside of its clip: near the end it gets shorter, and one that would begin too late for that is the last thing in it.)
        let size = Sizing.natural(k, p, c), isAccent = m.group == .emphasis, late = isAccent && (at ?? 0) > k.duration - long * 0.4 + 1e-6, t = late ? max(0, k.duration - long) : at ?? max(0, k.duration / 2 - long / 2), real = isAccent ? min(long, k.duration - t) : long
        if let duration, !m.whole, duration > real + 0.005 {
            call.warn("“\(m.name)” takes \(Show.seconds(real)) instead of \(Show.seconds(duration)): \(real < long - 0.005 ? "from \(Show.time(t)) on only \(Show.seconds(real)) of \(k.id) is left" : "\(k.id) is only \(Show.seconds(k.duration)) long").")
        }
        // (There is one way to arrive, one to leave and one move of the camera.)
        var n = k, old = [.enter, .leave].contains(m.group) ? free(m.group, &n, c, size, but: [m.name]) : []
        if m.group == .camera, let o = MotionPreset.applied(m.group, to: k, comp: c, size: size)?.preset.name, o != m.name { old = [o] }
        let instead = old.isEmpty ? "" : " instead of \(Read.list(old))"
        let much = amount.clamped(0, 10)
        var usual = n, strength = ""
        func put(_ much: Double, on n: inout Clip) { m.apply(&n, MotionPreset.Context(comp: c, size: size, duration: max(c.frame, long), amount: much, at: min(t, max(0, k.duration - c.frame)))) }
        put(much, on: &n)
        if much != 1 {
            put(1, on: &usual)
            if JSON.from(usual) == JSON.from(n) { call.warn("“\(m.name)” has only one strength, so “amount” was left out.") } else { strength = ", at \((much * 100).tidy.short)% of its usual strength" }
        }
        Edits.change(id, comp, in: &p) { $0 = n }
        // What else the word can mean, as a call that does it. Undo stands before it only where this command did nothing else that undo would take back.
        // (What stands for a whole title while that is moved is a rectangle that nobody knows by its number.)
        let title = k.kind == .shape ? Titles.parts(k.id, c) : [], seen = Titles.main(title)?.id ?? k.id, back = new.isEmpty && call.draft == nil && JSON.from(n) != JSON.from(k)
        let clip = new.isEmpty ? call["clip"] ?? .string(seen) : .string(title.isEmpty ? new.joined(separator: ", ") : seen)
        // (What is offered for several has to be right for each of them, as they were before.)
        func all(_ p: Project) -> [Clip] { new.isEmpty ? (try? call.finder(call.project()).editable()) ?? [k] : new.compactMap { $0 == k.id ? k : p.comp(comp)?.clip($0) } }
        let aside = misplaced(at, m, k, duration, clip, undo: back, call)
        if let aside { call.warn(aside) }
        if late, let at { call.warn("\(seen) is only \(Show.seconds(k.duration)) long, so \(m.name) is in its last \(Show.seconds(real)) and not at \(Show.time(at)).") }
        if let duration, !m.timed, abs(duration - k.duration) > c.frame {
            // (Under a move that goes on another size would show the edge of the picture, so only a push has a shorter one.)
            var how = ""
            if ["Slow Push In", "Slow Pull Out"].contains(m.name), duration < k.duration, names.count < 2, aside?.contains("undo") != true, new.isEmpty || id == new.first || !title.isEmpty,
               let z = zooms(m, all(p), clip, duration, amount, c, call), !call.warnings.contains(where: { $0.contains(z.call) }) {
                how = " For one of \(Show.seconds(duration)): \(back && z.isAll ? "undo" : Show.call("clear_animation", ["clip": z.clip, "property": "scale"])), then \(z.call)."
            }
            let why = "“\(m.name)” always takes as long as its clip (\(Show.seconds(k.duration)))."
            if !how.isEmpty || !call.warnings.contains(where: { $0.hasPrefix(why) }) { call.warn(why + how) }
        }
        // (For several new ones it is said once.)
        let many = new.count > 1 && title.isEmpty, who = many ? Read.list(new) : seen, tell = !many || id == new.first
        func other(_ m: String) -> String { Show.call("apply_motion", ["clip": clip, "motion": .string(names.count > 1 ? names.map { $0 == name ? m : $0 }.joined(separator: ", ") : m)]) }
        if tell, let slow, duration == nil, aside == nil, !names.contains(where: { (try? preset($0))?.name == slow }) {
            // (The movement of that name begins with the size that each clip has.)
            let away = slow == "Slow Pull Out", isFull = all(p).allSatisfy { k in k.kind == .audio || (k.props["scale"].map { $0.keys.first?.v ?? $0.value } ?? .point(Vec2(100, 100))) == .point(Vec2(100, 100)) }
            let zoom = names.count > 1 || !isFull ? other(slow) : Show.call("animate", ["clip": clip, "property": "scale", "from": away ? 120 : 100, "to": away ? 100 : 120])
            let how = back ? "If a slow zoom while it plays was meant: undo, then \(zoom)." : new.isEmpty ? "For a slow zoom while it plays: \(zoom)." : "If a slow zoom while it plays was meant: \(Show.call("clear_animation", ["clip": clip])), then \(zoom)."
            call.warn("“\(m.name)” is only how \(who) \(many ? "arrive, in their" : "arrives, in its") first \(Show.seconds(long)). \(how)")
        }
        if tell, m.name == "Fade In", MotionWords.isBareFade(name) {
            let how = back ? " If it was to disappear softly at its end: undo, then \(other("fade out"))." : leaves(n) ? "" : " To let \(many ? "them disappear softly at their" : "it disappear softly at its") end as well: \(Show.call("apply_motion", ["clip": clip, "motion": "fade out"]))."
            call.warn("“\(name)” was read as Fade In: \(who) \(many ? "appear" : "appears") softly.\(how)")
        }
        // Keyframes that somebody made stay, and the move comes on top of them: a slow pull out of a growing picture still grows. (Not those of the same move from before.)
        if m.group == .camera, MotionPreset.applied(.camera, to: k, comp: c, size: size) == nil, let own = k.props["scale"]?.keys, let a = own.first, let z = own.last, z.t - a.t > k.duration / 2, let new = n.props["scale"]?.keys, let x = new.first?.v.point.x, let y = new.last?.v.point.x {
            call.warn("\(seen) has keyframes for the scale already (\(a.v.point.x.short)% to \(z.v.point.x.short)%), and both work together: it goes from \(x.short)% to \(y.short)% now. For \(m.name) alone: \(Show.call("set", ["clip": .string(seen), "set": ["scale": 100]])), then \(other(name)).")
        }
        if case let lacks = p.missing(m.needs, in: c), !lacks.isEmpty { call.warn("“\(m.name)” stands still for now. \(EffectNeed.tell(lacks))") }
        switch m.group {
        case .enter: return "arrives with \(m.name) (its first \(Show.seconds(long))\(strength))\(instead)"
        case .leave: return "leaves with \(m.name) (its last \(Show.seconds(long))\(strength))\(instead)"
        case .emphasis: return "\(m.name) (\(Show.seconds(real)) at \(Show.time(t))\(strength))"
        case .camera, .loop: return "\(m.name) over the whole clip\(m.timed ? " (\(Show.seconds(long)) a round)" : "")\(strength)\(instead)"
        }
    }

    /// Zooms that are shorter than their clips, each from the size its clip has: one call for clips of the same size, a batch for several sizes. `clip` are those
    /// it is for, and `isAll` says that no other one got the movement: a clip that grows already, or has two sizes for its sides, has no such zoom.
    private static func zooms(_ m: MotionPreset, _ clips: [Clip], _ given: JSON, _ long: Double, _ amount: Double, _ c: Comp, _ call: Call) -> (call: String, clip: JSON, isAll: Bool)? {
        var sizes: [(size: Double, clips: [ID])] = [], isAll = true, isGiven = true
        for (title, named) in Titles.each(clips, c) {
            for x in title.isEmpty ? named : [named[0]] {
                let q = title.isEmpty ? x.prop("scale") : Carrier.of(title)?.prop("scale") ?? Prop(.point(Vec2(100, 100))), v = q.value.point, ids = title.isEmpty ? [x.id] : named.map(\.id)
                if title.isEmpty, !m.kinds.contains(x.kind) { isGiven = false; continue }
                guard !q.isAnimated, abs(v.x) == abs(v.y), v.x != 0 else { (isAll, isGiven) = (false, false); continue }
                if let i = sizes.firstIndex(where: { $0.size == abs(v.x) }) { sizes[i].clips += ids } else { sizes.append((abs(v.x), ids)) }
            }
        }
        guard let first = sizes.first else { return nil }
        // (“To 120%” is as far as that, and not the usual bit.)
        var one = clips[0], much = 1.15
        if amount != 1 {
            m.apply(&one, MotionPreset.Context(comp: c, size: c.size, duration: max(c.frame, one.duration), amount: amount, at: 0))
            let l = one.prop("scale").keys.map(\.v.point.x)
            if let a = l.first, let b = l.last, min(abs(a), abs(b)) > 0, a != b { much = max(abs(a), abs(b)) / min(abs(a), abs(b)) }
        }
        func zoom(_ clip: JSON, _ size: Double) -> [String: JSON] {
            let far = JSON.number(size.tidy), near = JSON.number((size * much).tidy), push = m.name == "Slow Push In"
            return ["clip": clip, "property": "scale", "from": push ? far : near, "to": push ? near : far, "duration": .number(long.tidy)]
        }
        func list(_ ids: [ID]) -> JSON { .string(ids.joined(separator: ", ")) }
        let all = isGiven ? given : list(sizes.flatMap(\.clips))
        if sizes.count == 1 { return (Show.call("animate", .object(zoom(all, first.size))), all, isAll) }
        let steps = sizes.map { JSON.object(zoom(list($0.clips), $0.size).merging(["op": "animate"]) { $1 }) }, whose: [String: JSON] = call.ref.map { ["project": .string($0)] } ?? [:]
        return (Show.call("batch", .object(whose.merging(["ops": .array(steps)]) { $1 })), all, isAll)
    }

    /// What a movement does, behind “It”.
    static func does(_ said: String) -> String { said.first?.isUppercase ?? false ? (said.contains(" of the sound") ? "has " : "moves with ") + said : said }

    /// Whether a clip can be seen less and less at its end.
    static func leaves(_ k: Clip) -> Bool {
        if k.transitionOut != nil { return true }
        let l = k.prop("opacity").keys
        guard let a = l.dropLast().last, let b = l.last else { return false }
        return b.v.number < 5 && a.v.number > b.v.number && b.t > k.duration - 0.2
    }

    /// {"motion": "zoom", "from": 100, "to": 120} is a movement of one's own.
    private static func own(_ name: String, _ call: Call) -> Detour? {
        let k = Easing.key(name), given = Set(call.rest.keys.map(Easing.key))
        guard !given.isDisjoint(with: ["from", "to"]), let way = [("zoom", "scale"), ("push", "scale"), ("scale", "scale"), ("fade", "opacity"), ("rotat", "rotation"), ("spin", "rotation")].first(where: { k.contains($0.0) }) else { return nil }
        return call.handed(to: "animate", without: "motion", ["property": .string(way.1)], "With “from” and “to” it is a movement of your own, so animate was used.")
    }

    /// How strong: 1 is as it was made. 50 times as strong is more than there is, so that is in percent.
    private static func much(_ call: Call) throws -> Double { try call.number("amount") == nil ? 1 : much(call["amount"] ?? 1, call) }
    private static func much(_ j: JSON, _ call: Call) throws -> Double {
        guard let (n, unit) = Read.number(j) ?? Read.degrees[Easing.key(j.text ?? "")].map({ ($0.times, "") }) else { throw CommandError("“amount” is how strong a movement is: 1 is as strong as usual, 2 twice as strong. Not \(Read.quoted(j)).") }
        if unit == "%" { return n / 100 }
        if n > 10 { call.warn("“amount” 1 is as strong as usual and 10 is the most, so \(n.short) was read as \(n.short)%.") }
        return n > 10 ? n / 100 : n
    }

    /// The movements of a call, and the lengths that stand behind some of them: "Fade In 0.5s".
    private static func timed(_ call: Call) throws -> (names: [String], pace: [String: Double]) {
        let all = try call.names("motion").flatMap { n in called(n) ? [(name: n, long: nil)] : MotionWords.timed(n) }.filter { !$0.name.isEmpty }
        return (all.map(\.name), Dictionary(all.compactMap { n in n.long.map { (Easing.key(n.name), $0) } }) { a, _ in a })
    }

    static func apply(_ call: Call) throws -> CommandResult {
        let (given, pace) = try timed(call), names = named(given, note: call.warn), amount = try much(call)
        if given.count == 1, let d = try Track.meant(by: "motion", given[0], call) { throw d }
        guard !names.isEmpty else { throw CommandError(given.isEmpty ? "Say which motion. All of them: \(Show.call("list_effects", ["kind": "motions"]))." : "Nothing was changed. clear_animation takes the movement off a clip.") }
        if names.count == 1, let d = own(names[0], call) { throw d }
        if names.count == 1 { _ = try call.detoured("motion") { try preset(names[0]) } }
        let (done, comp, p): ([(clip: ID, changes: [String])], ID, Project) = try call.edit { p in
            let f = try call.finder(p), clips = try f.editable(), long = try f.length("duration")
            let (done, odd) = try give(names, clips, f.comp, call, in: &p) { list, k, p in
                // (How the time was read is only told where it is used.)
                let isUsed = try names.contains { try preset($0).group == .emphasis }, at = try call["at"].map { try time($0, "at", k, f, note: isUsed ? call.warn : { _ in }) }
                return try list.map { try apply($0, to: k.id, f.comp.id, duration: pace[Easing.key($0)] ?? long, amount: amount, at: at, call, in: &p) }
            }
            let some = odd.filter { k in done.contains { $0.clip == k.id } }, none = odd.filter { k in !some.contains { $0.id == k.id } }
            if !none.isEmpty { call.warn("\(Finder.some(none)) can't move like that and stayed as \(none.count == 1 ? "it was" : "they were").") }
            if !some.isEmpty { call.warn("\(Finder.some(some)) can't do all of that, so \(some.count == 1 ? "it" : "they") got only what is told above.") }
            if done.isEmpty { throw CommandError("None of these clips can move like that. \(try preset(names[0]).name) is for \(Read.list(try preset(names[0]).kinds.map(\.rawValue).sorted(), "or")) clips.") }
            return ((done, f.comp.id, p), "\(names.joined(separator: ", ").prefix(1).uppercased() + names.joined(separator: ", ").dropFirst()) on \(clips.count == 1 ? "“\(clips[0].name)”" : "\(clips.count) clips")")
        }
        return CommandResult(Editing.said(done, p.comp(comp)) + ".", data: Editing.data(done.map(\.clip)))
    }

    /// Takes the ready-made ways in, or out, off a clip, and says which. It can have two at once: its own, and the fade of its title.
    private static func free(_ g: MotionPreset.Group, _ k: inout Clip, _ c: Comp, _ size: Vec2, but keep: [String]) -> [String] {
        var gone: [String] = []
        while let o = MotionPreset.applied(g, to: k, comp: c, size: size)?.preset.name, !keep.contains(o), !gone.contains(o) {
            gone.append(o)
            MotionPreset.remove(g, from: &k, comp: c, size: size)
        }
        return gone
    }

    /// A design comes and goes in its own way, and another one takes the place of that: under its flight out of the depth nobody saw a title bounce.
    /// What comes later or goes sooner than the rest stays as it is, and so do letters that are typed: that is the design. Says what gave way.
    private static func yield(_ g: MotionPreset.Group, _ title: [Clip], _ c: Comp, in p: inout Project) -> String? {
        let rest = title.filter { !Carrier.isOne($0) }, from = rest.map(\.start).min() ?? 0, to = rest.map(\.end).max() ?? 0
        var gone: [String] = []
        for k in rest where !k.locked && !c.lane(k.lane).locked && abs(g == .enter ? k.start - from : to - k.end) < 0.12 {
            guard var now = p.comp(c.id)?.clip(k.id), case let l = free(g, &now, c, Sizing.natural(now, p, c), but: ["Typewriter", "Delete Text"]), !l.isEmpty else { continue }
            Edits.change(k.id, c.id, in: &p) { $0 = now }
            gone += l.filter { !gone.contains($0) }
        }
        return gone.isEmpty ? nil : Read.list(gone)
    }

    /// Whether a clip still comes in a way of its own: it isn't there from its first moment on.
    private static func comes(_ k: Clip) -> Bool {
        ["opacity", "scale", "reveal", "depth", "position"].contains { n in
            guard let q = k.props[n], let a = q.keys.first, a.t < 0.05, let b = q.keys.dropFirst().first, b.t < 1.5 else { return false }
            return a.v != b.v
        }
    }

    /// Moves each clip, and what is one title as a whole. `odd` are those that can't move like that.
    static func give(_ names: [String], _ clips: [Clip], _ c: Comp, _ call: Call, in p: inout Project, _ move: ([String], Clip, inout Project) throws -> [String]) throws -> (done: [(clip: ID, changes: [String])], odd: [Clip]) {
        var done: [(clip: ID, changes: [String])] = [], odd: [Clip] = [], held: Error?
        for (title, named) in Titles.each(clips, c) {
            // (Letters that come one by one are the text's own business, and an outline that draws itself is the shape's.)
            let whole = title.isEmpty ? [] : try names.filter { let m = try preset($0); return m.kinds != [.text] && m.kinds != [.shape] && m.kinds.contains(.shape) }, own = names.filter { !whole.contains($0) }
            for k in named where !own.isEmpty {
                let list = clips.count > 1 ? try own.filter { let m = try preset($0); return m.kinds.contains(k.kind) || k.kind == .audio && isFade(m) } : own
                if list.count < own.count { odd.append(k) }
                if !list.isEmpty { done.append((k.id, try move(list, k, &p))) }
            }
            if whole.isEmpty { continue }
            let before = p, ways = whole.map { n in (try? preset(n)).flatMap { [.enter, .leave].contains($0.group) ? $0 : nil } }, gone = ways.map { m in m.flatMap { Motion.yield($0.group, title, c, in: &p) } }
            let main = Titles.main(title).flatMap { k in p.comp(c.id)?.clip(k.id) }, late = main.map { k in k.start - (title.map(\.start).min() ?? k.start) } ?? 0, comes = main.map(Motion.comes) ?? false
            var said: [String], had = Set<MotionPreset.Group>()
            do {
                said = try Carrier.change(title, c.id, call, in: &p) { k, p in
                    // (Where all of it came or went in one way already, a fade on its clips belongs to that.)
                    had = Set(ways.compactMap { $0?.group }.filter { MotionPreset.applied($0, to: k, comp: c, size: Sizing.natural(k, p, c)) != nil })
                    return try move(whole, k, &p)
                }
            } catch {
                p = before
                // (Others that are named beside it go on without a title that is held by what is locked in it.)
                guard title.contains(where: c.isLocked), clips.contains(where: { k in !title.contains { $0.id == k.id } }) else { throw error }
                held = error
                call.warn(Show.error(error))
                continue
            }
            for (i, m) in ways.enumerated() where said.indices.contains(i) {
                if let m, let old = gone[i], old != m.name, !had.contains(m.group), !said[i].contains(" instead of ") { said[i] += " instead of \(old)" }
                if let m, m.group == .enter, late > 0.12 || comes { call.warn("The words of this design \(late > 0.12 ? "come \(Show.seconds(late)) later, in a way of their own" : "also come in their own way"), so not much of \(m.name) is seen on them.") }
            }
            done += all(title, named, c).map { ($0, said) }
            Titles.tell(title, named.map(\.id), "moves", call)
        }
        if done.isEmpty, let held { throw held }
        return (done, odd)
    }

    // MARK: Expressions

    static func bake(_ call: Call) throws -> CommandResult {
        let names = try call.names("property"), mixer = call.engine.tools.mixer
        func driven(_ p: Project) throws -> (f: Finder, list: [(clip: Clip, slots: [Slot])]) {
            let f = try call.finder(p)
            return (f, try meant(having(names, try f.editable(), f, call), names, f).map { k, n in (k, try (n.isEmpty ? moving(k) : n.map { try f.slot($0, k) }).filter { $0.prop(k).expression != nil }) })
        }
        // Worked out before the project is changed: listening to the sound, which some of them follow, can take a while.
        let now = try call.project(), (f, list) = try driven(now), e = Evaluator(project: now, comp: f.comp, sound: { mixer.loudness(now, comp: $0, at: $1) })
        var made: [String: (old: Prop, new: Prop)] = [:]
        for (k, slots) in list {
            for s in slots {
                let key = s.key(k.id)
                guard let new = e.baked(s.prop(k), s.spec, clip: k, key: key) else { throw CommandError("The expression on \(s.name) of \(k.label) doesn't work: \(e.errors[key] ?? "it has no value"). Correct it with set_expression first.") }
                made[key] = (s.prop(k), new)
            }
        }
        let (done, ids, comp, p): ([(clip: ID, changes: [String])], [ID], ID, Project) = try call.edit { p in
            let (f, list) = try driven(p)
            var done: [(clip: ID, changes: [String])] = [], still: [Clip] = []
            for (k, slots) in list {
                var said: [String] = []
                for s in slots {
                    guard let m = made[s.key(k.id)], m.old == s.prop(k) else { continue }
                    Edits.change(k.id, f.comp.id, in: &p) { s.set(m.new, in: &$0) }
                    said.append(m.new.keys.isEmpty ? "\(s.name) stays at \(s.show(m.new.value)): its expression moved nothing" : "\(s.name) has \(m.new.keys.count) keyframes in place of its expression")
                }
                if said.isEmpty { still.append(k) } else { done.append((k.id, said)) }
            }
            if done.isEmpty { throw CommandError("\(Finder.some(still)) \(still.count == 1 ? "has" : "have") no expression\(names.isEmpty ? "" : " on \(names.joined(separator: ", "))") to turn into keyframes.") }
            if !still.isEmpty { call.warn("\(Finder.some(still)) \(still.count == 1 ? "has" : "have") no expression there and stayed as before.") }
            done = spread(done, f.comp)
            return ((done, done.map(\.clip), f.comp.id, p), "Turn into Keyframes")
        }
        return CommandResult(Editing.said(done, p.comp(comp)) + ".", data: Editing.data(ids))
    }

    static func expression(_ call: Call) throws -> CommandResult {
        guard let name = try call.text("property"), let code = try call.text("expression")?.trimmingCharacters(in: .whitespacesAndNewlines) else { throw CommandError("Say the property and the expression.") }
        func tried(_ s: Slot, _ k: Clip, _ e: Evaluator, _ times: [Double]) -> [Value] {
            times.map { t in s.owner == .clip && s.spec.id == "timeRemap" ? .number(e.sourceTime(k, at: t)) : e.value(s.prop(k), s.spec, clip: k, at: t, key: s.key(k.id)) }
        }
        let (list, comp, p): ([(clip: ID, changes: [String])], ID, Project) = try call.edit { p in
            let f = try call.finder(p), clips = having([name], try f.editable(), f, call)
            func put(_ k: Clip, in p: inout Project) throws -> String {
                let s = try slot(name, k, f)
                if s.part != nil { throw CommandError("An expression works on all of “\(s.spec.id)”: return both numbers, like [value[0] + 10, value[1]].") }
                var q = s.prop(k)
                q.expression = code.isEmpty ? nil : code
                Edits.change(k.id, f.comp.id, in: &p) { s.set(q, in: &$0) }
                if code.isEmpty { return "\(s.name) has no expression now" }
                guard let c = p.comp(f.comp.id), let n = c.clip(k.id) else { return "" }
                // Tried out at once, so a mistake is found here and not in the export.
                let e = Evaluator(project: p, comp: c), v = tried(s, n, e, [0, k.duration / 2, max(0, k.duration - c.frame)])
                if let bad = e.errors[s.key(k.id)] ?? e.errors.first?.value {
                    // JavaScript only says that it doesn't know a word. The messages of our own tell what is there instead.
                    let own = !bad.contains("Error: ")
                    throw CommandError("The expression doesn't work: \(bad)\(bad.hasSuffix("?") ? "" : ".")\(own ? "" : " It knows After Effects' words (time, value, wiggle, loopOut, linear, ease, valueAtTime, key, thisComp.layer(\"name\"), effect(\"name\")(\"setting\"), parent, toComp, marker…), audio(), beat(), and all of JavaScript's Math: \(Show.call("guide", ["topic": "expressions"])) explains them.")")
                }
                if abs(q.ahead) > 1e-6, code.contains("time") {
                    call.warn("“time” begins at \(Show.seconds(q.ahead)) on \(k.id): it was cut off a longer clip, and expressions run on through a cut. time - inPoint begins at 0.")
                }
                let when = ["at the start", "in the middle", "at the end"]
                return "\(s.name) is \(Set(v).count == 1 ? "\(s.show(v[0])) \(Read.list(when))" : Read.list(zip(v, when).map { "\(s.show($0)) \($1)" }))"
            }
            var done: [(clip: ID, changes: [String])] = []
            for (title, named) in Titles.each(clips, f.comp) {
                guard !title.isEmpty, Carrier.moves(name, title, named[0]), Finder.slot(name, named[0], note: { _ in })?.spec.id != "opacity" else { for k in named { done.append((k.id, [try put(k, in: &p)])) }; continue }
                let said = try Carrier.change(title, f.comp.id, call, in: &p) { k, p in try put(k, in: &p) }
                done += all(title, named, f.comp).map { ($0, [said]) }
                Titles.tell(title, named.map(\.id), "moves", call)
            }
            return ((done, f.comp.id, p), code.isEmpty ? "Remove an expression" : "Expression on \(name)")
        }
        var done = list
        // What follows the sound is looked at with the sound, or it would seem to do nothing. Listening takes a moment, so not while the
        // project is being changed.
        if code.contains("audio(") || code.contains("audioLevel"), let c = p.comp(comp) {
            let mixer = call.engine.tools.mixer, f = try call.finder(p), e = Evaluator(project: p, comp: c, sound: { mixer.loudness(p, comp: $0, at: $1) })
            func size(_ v: Value) -> Double { (v.components ?? []).reduce(0, +) }
            for i in done.indices {
                guard let named = c.clip(done[i].clip) else { continue }
                let carrier = Carrier.of(Titles.parts(named.id, c)).flatMap { h in Finder.slot(name, h, note: { _ in })?.prop(h).expression == nil ? nil : h }, k = carrier ?? named
                let s = try slot(name, k, f), times = (0..<60).map { k.duration * Double($0) / 60 }, v = tried(s, k, e, times).sorted { size($0) < size($1) }
                if let low = v.first, let high = v.last, low != high { done[i].changes = ["\(s.name) goes from \(s.show(low)) to \(s.show(high)) with the sound"] }
                if !times.contains(where: { mixer.loudness(p, comp: comp, at: k.start + $0) > 0 }) { call.warn("Nothing can be heard while \(k.id) shows, so audio() is 0.") }
            }
        }
        return CommandResult(Editing.said(done, p.comp(comp)) + ".", data: Editing.data(done.map(\.clip)))
    }
}
