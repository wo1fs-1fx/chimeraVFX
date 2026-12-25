import EditCore
import EditEffects
import EditRender
import Foundation

/// A command while it runs: what it was given, the project it works on, and what there is to say about it.
/// Arguments are read leniently, and nothing is dropped in silence: what isn't understood or used ends up in the warnings.
final class Call {
    let op: Op
    let engine: CommandEngine
    let who: String
    /// Inside a batch: changes collect here and are kept all at once.
    let draft: Draft?
    /// The files it puts into the project's own folder.
    let copies: Copies
    let progress: @Sendable (Double, String) -> Void

    private var given: [String: JSON] = [:]
    /// What its arguments were called: "to" for “end”.
    private(set) var written: [String: String] = [:]
    private var used: Set<String> = []
    /// What no argument is called: properties of the clip for some commands, mistakes for others.
    private(set) var rest: [String: JSON] = [:]
    private(set) var warnings: [String] = []
    /// Arguments that said what is usual without them, and count as not given.
    private(set) var usual: Set<String> = []
    /// What was said of the movements of a new clip: "fade in 1s".
    var pace = Motion.Pace()
    /// The project as it was named, and the one that turned out to be.
    private(set) var ref: String?
    private(set) var found: ID?
    /// Whether a project is another way now than before it. (The words of an answer can be the same both times.)
    var didChange = false
    /// Takes back all notes but the first ones: what they are about didn't come to be.
    func unsay(after n: Int) { warnings = Array(warnings.prefix(n)) }

    init(_ op: Op, _ command: [String: JSON], engine: CommandEngine, who: String, draft: Draft? = nil, copies: Copies? = nil, progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) throws {
        self.op = op; self.engine = engine; self.who = who; self.draft = draft; self.progress = progress
        self.copies = draft?.copies ?? copies ?? Copies()
        var flat = Call.opened(command.mapValues(Read.letters), op)
        if op.name == "add_transition", let n = Transitions.colored(&flat) { warn(n) }
        func take(_ a: Arg, _ k: String, _ v: JSON) throws {
            let loose = [.list, .lines, .object, .files, .clips, .value, .media].contains(a.kind), value = ["effect", "look", "stack", "preset", "motion", "transition"].contains(a.name) ? Call.percents(loose ? Call.unpacked(v) : v) : loose ? Call.unpacked(v) : v
            // A page of text isn't the name of anything, and looking for what it could mean takes very long.
            if !loose, let n = v.text?.utf8.count, n > 4000, !["text", "expression", "notes", "name", "label", "markers"].contains(a.name) { throw CommandError("“\(a.name)” is far too long: \(n) letters.") }
            guard given[a.name] != nil, Easing.key(k) != Easing.key(a.name) else { (given[a.name], written[a.name]) = (value, Easing.key(k)); return }
            // The id of an effect is no second name of its clip.
            if a.name == "clip", op.arg("effect") != nil, op.name != "add_effect", Effects.ids(value) != nil { rest[k] = v; return }
            // "generator": "stars", "name": "Sky" is what it is and what the new clip is called.
            let isName = Easing.key(k) == "name"
            if isName, op.arg("called") != nil { given["called"] = given["called"] ?? v } else if isName, op.name.hasPrefix("add_"), op.group == .clips { rest["name"] = v } else { warn("“\(k)” means the same as “\(a.name)”, which was given too, so it was ignored.") }
        }
        // Names that are certain go first, so a guess never takes their place.
        let order = flat.map { (key: $0.key, value: $0.value, rank: op.arg($0.key)?.rank(Easing.key($0.key)) ?? .max) }.sorted { ($0.rank, $0.key) < ($1.rank, $1.key) }
        for (k, v, _) in order {
            let key = Easing.key(k)
            if ["op", "command", "tool", "as", "who", "agent"].contains(key), op.arg(k) == nil { continue }
            if v == .null || v == .string("null") || !Missing.says(v, k, op.arg(k), of: op) { continue }
            if op.use != .none, ["project", "projectid", "projectname"].contains(key) { ref = (v.text ?? v.field("id", "name")?.text ?? v.strings?.first)?.trimmingCharacters(in: .whitespaces); continue }
            guard let a = op.arg(k) else {
                if let u = Call.unit(k, v), let a = op.arg(u.name) { try take(a, k, u.value) } else if let t = Call.time(k, v), flat[t.name] == nil { rest[t.name] = t.value } else { rest[k] = v }
                continue
            }
            // Where they have nothing to say, some models send what the description says about that.
            if a.isUsual(v), !["text", "expression", "notes"].contains(a.name) { usual.insert(a.name); continue }
            try take(a, k, v)
        }
        leaveOutZeros()
        // "all", "except": "c2". With that ignored c2 went as well.
        // (An empty list leaves out nothing, and "skip": 2 doesn't say which.)
        if let a = op.sparing {
            for (k, v) in rest.sorted(by: { $0.key < $1.key }) where op.spares(k, v) && v.flag == nil && !(Easing.key(k) == "skip" && Read.number(v) != nil) {
                rest[k] = nil
                // (Two of them leave out both.)
                let more = Call.unpacked(v)
                if more != .array([]), more != [:] { given[a] = given[a].map { .array(($0.array ?? [$0]) + (more.array ?? [more])) } ?? more }
            }
        }
        // {"text_id": "c5"}, {"layer": "c2"}: what has the id of a clip is one. (The example that asked for “clip” had another one in it.)
        let own = op.arg("clip").flatMap { [.clip, .clips].contains($0.kind) && given[$0.name] == nil ? $0.name : nil }
        let named = own == nil ? [] : rest.keys.sorted().filter { k in
            let w = Op.words(k).filter { !["id", "ids", "the"].contains($0) }
            return w.count == 1 && (Habits.things.contains(w[0]) || Habits.sounds.contains(w[0]) || ["element", "elements", "item", "items", "object", "objects", "segment", "segments"].contains(w[0])) && Finder.ids(rest[k]) != nil
        }
        if let own, named.count == 1, let v = rest.removeValue(forKey: named[0]) { given[own] = v; warn("“\(named[0])” was taken as “\(own)”.") }
        // ("layer" is the lane for some commands.)
        if let own, given[own] == nil, Finder.ids(given["lane"]) != nil, let v = given.removeValue(forKey: "lane") { given[own] = v; warn("“\(v.text ?? "")” is no lane, so it was taken as “\(own)”.") }
        if op.name != "apply_motion", op.arg("motion") != nil {
            pace = Motion.paced(&given, &rest)
            if let twice = pace.list.enumerated().first(where: { i, x in pace.list[..<i].contains { Easing.key($0.name) == Easing.key(x.name) && $0.own != x.own } })?.element.name {
                given["motion"] = .list(pace.list.map(\.name).reduce(into: []) { l, n in if !l.contains(where: { Easing.key($0) == Easing.key(n) }) { l.append(n) } })
                warn("A new clip gets “\(twice)” once, where it was named first. Another one is put on with apply_motion.")
            }
            for x in pace.list {
                if let long = x.own["duration"] { warn("“duration” of “\(x.name)” is a time, and \(Read.quoted(long)) isn't one, so it takes as long as usual.") }
                let odd = x.own.keys.filter { !["at", "amount", "duration"].contains($0) }.sorted()
                if !odd.isEmpty { warn("A movement takes “duration”, “at” and “amount”, so \(Read.list(odd.map { "“\($0)”" })) of “\(x.name)” \(odd.count == 1 ? "was" : "were") left out.") }
            }
        }
        do { try op.reading?(&given, &rest) } catch let d as Detour { throw d.about(ref, warnings) }
        lengthOfPart()
        for (k, v) in rest.sorted(by: { $0.key < $1.key }) {
            // "range": [2, 6] is a start and an end.
            if ["range", "timerange", "interval", "span", "timing", "timeframe", "window"].contains(Easing.key(k)), let from = op.arg("from") ?? op.arg("start"), let to = op.arg("to") ?? op.arg("end"), given[from.name] == nil, given[to.name] == nil, let s = Call.span(v) {
                (given[from.name], given[to.name], rest[k], written[to.name]) = (s.from, s.to, nil, "to")
                continue
            }
            // "frame": 45 is a moment.
            if ["frame", "framenumber", "frameindex", "atframe"].contains(Easing.key(k)), let n = v.double, let a = op.arg("at") ?? op.arg("time"), given[a.name] == nil { (given[a.name], rest[k]) = (.string("\(n.short)f"), nil); continue }
            let u = Call.unit(k, v)
            guard let a = op.meant(u?.name ?? k, given: given) else { continue }
            // ("to": 4 is a time. As the number of a clip it had the wrong one deleted.)
            if a.name == "clip", (op.takesAway ? ["to", "on", "onto", "source"] : ["to"]).contains(Easing.key(k)), Read.number(v) != nil { continue }
            rest[k] = nil
            try take(a, k, u?.value ?? v)
            // (What was called an effect and is one goes on as that.)
            if a.name == "motion", Easing.key(k) == "effect", let l = Call.unpacked(v).strings, !l.isEmpty, l.allSatisfy({ Adding.effect($0, self) != nil }) { continue }
            warn("“\(k)” was taken as “\(a.name)”.")
        }
        // What is left out is left out of everything, when no clip is named. (Of the sounds `duck` finds its own.)
        if let but = given["except"], given["clip"] == nil, op.sparing == "except", op.name != "duck" { given["clip"] = "all"; warn("No “clip” was named, so this was read as all clips but \(Read.list((but.array ?? [but]).map(Read.quoted))).") }
        stretches()
        // ("from": "end-2" are its last two seconds.)
        if op.name == "delete_range", given["to"] == nil, given["from"]?.text?.lowercased().hasPrefix("end-") ?? false { given["to"] = "end"; warn("No “to” was given, so it was read as the end of \(given["comp"]?.text.map { "“\($0)”" } ?? "the video").") }
        let missing = op.args.filter { $0.required && given[$0.name] == nil }
        if !missing.isEmpty, op.name == "delete_range" { throw CommandError("delete_range needs \(missing.map { "“\($0.name)” (\($0.help))" }.joined(separator: " and ")). \(Editing.ways(self, of: rest.first { Arg.clips.answers(to: Easing.key($0.key)) }?.value))") }
        if !missing.isEmpty {
            // (What `set` is to change lies there until it runs.)
            let odd = rest.isEmpty || op.name == "set" ? "" : " It got \(Read.list(rest.keys.sorted().map { "“\($0)”" })) instead."
            throw CommandError("\(op.name) needs \(missing.map { "“\($0.name)” (\($0.help))" }.joined(separator: " and ")).\(odd) \(example())")
        }
    }

    /// Some models put the arguments in a box of their own. (What lies beside it goes first, but for the project: that may have been added by somebody who
    /// saw none.)
    static func opened(_ args: [String: JSON], _ op: Op?) -> [String: JSON] {
        func box(_ k: String, _ v: JSON) -> [String: JSON]? {
            ["args", "arguments", "params", "parameters", "input", "kwargs", "actioninput", "toolinput"].contains(Easing.key(k)) && op?.arg(k) == nil ? unpacked(v).object.map { opened($0, op) } : nil
        }
        var flat = args.filter { box($0.key, $0.value) == nil }
        for o in args.compactMap({ box($0.key, $0.value) }) { flat.merge(o.filter { flat[$0.key] == nil || Missing.project(in: [$0.key: $0.value]) }) { $1 } }
        // {"clip": "c7", "set": {"project": "trip", "opacity": 50}}: some put all they have into the box of the values. Where it goes belongs to the call.
        if let op, op.use != .none, let k = flat.keys.sorted().first(where: { op.arg($0).map { $0.kind == .object && ["set", "settings"].contains($0.name) } ?? false }), var o = flat[k].map(unpacked)?.object {
            let n = o.count, said = o.filter { Missing.project(in: [$0.key: $0.value]) }
            if said.count == 1, let p = said.first, let s = p.value.text, Missing.named(in: flat).map({ Easing.key($0) == Easing.key(s) }) ?? true {
                if !Missing.project(in: flat) { flat["project"] = p.value }
                o[p.key] = nil
            }
            if op.arg("clip")?.required ?? false, !flat.keys.contains(where: { op.arg($0)?.name == "clip" }), let c = o.first(where: { ["clip", "clips", "clipid", "clipids"].contains(Easing.key($0.key)) }) { (flat["clip"], o[c.key]) = (c.value, nil) }
            if o.count < n { flat[k] = o.isEmpty && op.arg(k)?.required != true ? nil : .object(o) }
        }
        return flat
    }

    /// “Golden hour at 40 percent” and “40% golden hour” in the place of a name are “golden hour 40%”. (A file is called what it is called.)
    static func percents(_ j: JSON) -> JSON {
        if let a = j.array { return .array(a.map(percents)) }
        guard case .string(let s) = j, !"/~".contains(s.prefix(1)), !s.lowercased().hasSuffix(".cube"), s.range(of: #"(?i)\d\s*(%|percent|per cent|pct)"#, options: .regularExpression) != nil else { return j }
        return .string(s.replacingOccurrences(of: #"(?i)(\d)\s*(percent|per cent|pct)\b"#, with: "$1%", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\s+(at|with|by)\s+(\d+(\.\d+)?\s*%)"#, with: " $2", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)^\s*(\d+(\.\d+)?\s*%)\s+(of\s+)?([^,;%]+?)\s*$"#, with: "$4 $1", options: .regularExpression))
    }

    /// (Made once: that takes longer than most commands need for all the rest.)
    nonisolated(unsafe) private static let twoTimes: Regex<AnyRegexOutput>? = {
        let t = #"(\d+(?:\.\d+)?|(?:\d+:)?\d+:\d\d(?:\.\d+)?)\s*(s|secs?|seconds?|ms|f|frames?|min|minutes?|%)?"#
        return try? Regex(#"(?i)^\s*(?:from\s+)?"# + t + #"\s*(?:–|—|-|\bto\b|\buntil\b|\.\.\.?|…)\s*"# + t + #"\s*$"#)
    }()

    /// "2–4.5 s" is how the answers write a stretch, and "2-4.5" is one as well: "5-2" can be reckoned out, but nothing is at −2.5 seconds.
    static func stretch(_ j: JSON?) -> (from: String, to: String)? {
        guard case .string(let s)? = j, let m = try? twoTimes?.wholeMatch(in: s) else { return nil }
        let p = (1...4).map { m.output[$0].substring.map(String.init) ?? "" }, a = p[0] + (p[1].isEmpty && !p[0].contains(":") ? p[3] : p[1]), b = p[2] + p[3]
        func second(_ x: String) -> Double { TimeText.read(.string(x), rate: FrameRate(30), length: 100) ?? 0 }
        return second(a) < second(b) ? (a, b) : nil
    }

    /// "at": "3–4.5 s" and "from": "2–4 s", copied from an answer: where one moment is asked for, a stretch says where it starts, and its end goes where an end belongs.
    private func stretches() {
        for (a, b) in [("from", "to"), ("start", "end"), ("in", "out")] {
            guard let x = op.arg(a), let y = op.arg(b), x.name == a, y.name == b, x.kind == .time, y.kind == .time else { continue }
            let first = Call.stretch(given[a]), last = Call.stretch(given[b])
            guard let one = first ?? last else { continue }
            if first != nil || given[a] == nil { given[a] = .string(one.from) }
            // (Its length says where it ends as well.)
            if let last { given[b] = .string(last.to) } else if given[b] == nil, !["duration", "length"].contains(where: { op.arg($0) != nil && given[$0] != nil }) { given[b] = .string(one.to) }
        }
        if let d = op.arg("duration"), d.kind == .time, let s = Call.stretch(given[d.name]) { given[d.name] = Call.length(s) }
        for name in ["at", "time", "to"] {
            guard let a = op.arg(name), a.name == name, let s = Call.stretch(given[name]) else { continue }
            if op.name == "split" { given[name] = .string("\(s.from), \(s.to)"); continue }
            let was = Read.quoted(given[name] ?? .null)
            given[name] = .string(s.from)
            if name == "at", let d = op.arg("duration"), d.kind == .time, given["duration"] == nil, !["end", "out"].contains(where: { given[$0] != nil }), op.name != "add_transition" { given["duration"] = Call.length(s) } else if name != "to" { warn("“\(name)” is one moment, so the start of \(was) was taken.") }
        }
    }

    private static func length(_ s: (from: String, to: String)) -> JSON {
        func second(_ x: String) -> Double { TimeText.read(.string(x), rate: FrameRate(30), length: 100) ?? 0 }
        return .number((second(s.to) - second(s.from)).tidy)
    }

    /// "from": 2, "duration": 3 is from 2 to 5, where a command only knows the two ends.
    private func lengthOfPart() {
        guard let from = op.arg("from"), let to = op.arg("to"), from.kind == .time, to.kind == .time, let k = rest.keys.first(where: { ["duration", "length", "seconds", "dur"].contains(Easing.key($0)) && op.arg($0) == nil }),
              let v = rest[k], let long = TimeText.read(v, rate: FrameRate(30), length: 1), long > 0 else { return }
        if given[from.name] == nil, let at = rest.keys.first(where: { ["at", "time", "starttime", "begin"].contains(Easing.key($0)) }) { given[from.name] = rest.removeValue(forKey: at) }
        let isEnd = given[to.name] == nil
        guard given[from.name] == nil ? !isEnd || !from.required : isEnd else { return }
        let base = given[isEnd ? from.name : to.name] ?? 0
        rest[k] = nil
        given[isEnd ? to.name : from.name] = base.double.flatMap { b in v.double.map { .number((isEnd ? b + $0 : b - $0).tidy) } } ?? .string("\(base.text ?? "0")\(isEnd ? "+" : "-")\(v.text ?? "0")")
    }

    /// A 0 that can't be meant counts as not given, unless it is all there is to go by.
    private func leaveOutZeros() {
        var none: [String] = []
        for a in op.args {
            guard let v = given[a.name], Missing.isNone(v, a, of: op) else { continue }
            // "from": 100, "end": 0 of an animation is its goal.
            if op.name == "animate", a.name == "end", given["to"] == nil, given["keyframes"] == nil { continue }
            none.append(a.name)
        }
        if op.name == "trim", !["start", "end", "in", "out", "duration"].contains(where: { given[$0] != nil && !none.contains($0) }) { return }
        guard !none.isEmpty else { return }
        for n in none { given[n] = nil }
        warn("\(Read.list(none.map { "“\($0)”" })) \(none.count == 1 ? "was" : "were") 0, which can't be, so \(none.count == 1 ? "it was" : "they were") left out.")
    }

    /// The beats of the music in each composition, for times like "beat 8" when nobody has marked them.
    private(set) var beats: [ID: [Marker]] = [:]

    /// Finds them before the project is held for a change, and for a look at it as well, because listening to a long song takes a while.
    func listen() {
        func asks(_ j: JSON) -> Bool { j.text.map { Easing.key($0).range(of: #"^(every)?(beat|bar)s?(\d.*)?$"#, options: .regularExpression) != nil } ?? j.array?.contains(where: asks) ?? j.object?.values.contains(where: asks) ?? false }
        guard op.use != .none, given.values.contains(where: asks) || rest.values.contains(where: asks), var p = try? project(), !p.comps.contains(where: { $0.markers.contains { $0.kind == .beat } }) else { return }
        guard let (m, b) = try? Analysis.music(p.music(for: p.mainComp), project: p.id) else { return }
        Timeline.markBeats(b.beats, bars: b.bars, of: m.id, in: &p)
        for c in p.comps { beats[c.id] = c.markers.filter { $0.kind == .beat } }
    }

    /// What comes in, or has an in point. Nothing of it is a length or a time, so none of it can be "in seconds".
    private static let ins = Habits.things.union(Habits.sounds).union(["fade", "source", "trim", "clip", "clips", "media", "file", "animation", "animate", "anim", "motion", "transition", "zoom", "slide", "push", "pop", "ease", "cut", "mark"]),
        ofTime: Set = ["seconds", "secs", "sec", "s", "ms", "millis", "milliseconds", "frame", "frames"], times: Set = ["in", "out", "inpoint", "outpoint", "fadein", "fadeout", "duration", "length", "at", "time"]

    /// The same for a time alone. Those are looked for by their names, two of them as a stretch, so they are given the usual ones first.
    static func time(_ name: String, _ v: JSON) -> (name: String, value: JSON)? {
        guard let last = Op.words(name).last, ofTime.contains(last), let u = unit(name, v), Stretch.isEnd(u.name) || times.contains(Easing.key(u.name)) else { return nil }
        return u
    }

    /// "start_ms": 1500 is a start of 1.5 seconds: a unit at the end of a name belongs to the value.
    static func unit(_ name: String, _ v: JSON) -> (name: String, value: JSON)? {
        var w = Op.words(name)
        guard w.count > 1, let unit = w.popLast() else { return nil }
        // durationInFrames. (In “fade_in_ms” and “source_in_seconds” it belongs to the name.)
        if w.count > 1, w.last == "in", !(ins.contains(w[w.count - 2]) && ofTime.contains(unit)) { w.removeLast() }
        let bare = w.joined(separator: "_"), n = v.double
        switch unit {
        case "seconds", "secs", "sec", "s", "px", "pixels", "degrees", "deg": return (bare, v)
        case "ms", "millis", "milliseconds": return n.map { (bare, .number($0 / 1000)) }
        case "frame", "frames": return n.map { (bare, .string("\($0.short)f")) }
        case "percent", "percentage", "pct": return n.map { (bare, .string("\($0.tidy)%")) }
        case "db", "decibels": return n.map { (bare, .string("\($0.tidy)dB")) }
        default: return nil
        }
    }

    /// The two ends of [2, 6], "2-6", "0:02 to 0:06" or {"start": 2, "end": 6}.
    static func span(_ j: JSON) -> (from: JSON, to: JSON)? {
        let u = unpacked(j)
        if let a = u.field("from", "start", "in", "begin", "start_time"), let b = u.field("to", "end", "out", "end_time") { return (a, b) }
        let ends = u.array ?? u.text?.replacingOccurrences(of: " to ", with: "–").split(whereSeparator: { "-–,;…".contains($0) }).map { .string($0.trimmingCharacters(in: .whitespaces)) } ?? []
        return ends.count == 2 ? (ends[0], ends[1]) : nil
    }

    /// JSON that arrived as text: "[1, 2]" is a list all the same.
    static func unpacked(_ j: JSON) -> JSON {
        guard case .string(let s) = j else { return j }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let a = t.first, let z = t.last, "{[".contains(a), "}]".contains(z) else { return j }
        return (try? JSON.parse(t)) ?? closed(t).flatMap { try? JSON.parse($0) } ?? (a == "{" ? try? JSON.parse("[\(t)]") : nil) ?? bare(t) ?? j
    }

    /// [{\"start\": 0}]: written as if it stood in a text once more.
    private static func bare(_ t: String) -> JSON? {
        guard t.contains("\\\""), let inner = (try? JSON.parse("\"\(t)\""))?.text, inner != t, case let j = unpacked(.string(inner)), j.text == nil else { return nil }
        return j
    }

    /// Small models lose count of the brackets: [{"text": "Hello"} is a list whose last one is missing.
    private static func closed(_ t: String) -> String? {
        var open: [Character] = [], quoted = false, escaped = false
        for c in t {
            if quoted { if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { quoted = false } } else if c == "\"" { quoted = true } else if c == "{" { open.append("}") } else if c == "[" { open.append("]") } else if c == "}" || c == "]" {
                guard open.popLast() == c else { return nil }
            }
        }
        return quoted || open.isEmpty ? nil : t + String(open.reversed())
    }

    func warn(_ s: String) { if !warnings.contains(s) { warnings.append(s) } }
    /// Takes back what was said since then: the attempt it was about was withdrawn.
    func hush(to list: [String]) { warnings = list }
    /// Whether something couldn't become as long as it was to be. (Told by a note then, and never by “it is that long already”.)
    var limited = false
    /// When clips were to start that went into the row of the main lane, where nothing starts when it likes.
    var due: [ID: Double] = [:]
    /// The effects and movements that a new clip got in the same call, for the answer.
    var got: [String] = []

    /// A sentence for who meant it differently: “ If only c3 was meant: undo, then set {…}.” In a batch undo would take back all of its steps, so there
    /// the clips that were `made` go instead. Where nothing was made nothing is said.
    func otherwise(_ when: String, _ then: String, made: [ID] = []) -> String {
        if draft == nil { return " \(when): undo, then \(then)." }
        return made.isEmpty ? "" : " \(when): \(Show.call("delete_clips", ["clip": .string(made.joined(separator: ", "))])), then \(then)."
    }

    // MARK: Arguments

    func has(_ name: String) -> Bool { given[name] != nil }

    /// The argument as it came. Reading it counts as using it.
    subscript(_ name: String) -> JSON? { used.insert(name); return given[name] }

    func text(_ name: String) throws -> String? {
        guard let j = self[name] else { return nil }
        // (["glow"] is "glow".)
        guard let s = j.text ?? j.array.flatMap({ $0.count == 1 ? $0[0].text : nil }) else { throw CommandError("“\(name)” should be text. \(example(without: name))") }
        return s
    }

    func number(_ name: String) throws -> Double? {
        guard let j = self[name] else { return nil }
        guard let n = Read.number(j) else { throw CommandError("“\(name)” should be a number, not \(Read.quoted(j)).") }
        return n.value
    }

    /// 50, "50%", "0.5x", "-6 dB" and 0.5 are all half. `most`: fractions go up to here.
    func percent(_ name: String, fractions most: Double = 1) throws -> Double? {
        guard let j = self[name] else { return nil }
        guard let n = Read.number(j) else { throw CommandError("“\(name)” should be a number of percent, not \(Read.quoted(j)).") }
        return Read.percent(n, name, fractions: most, note: warn)
    }

    /// A length in seconds that may be 0.
    func time(_ name: String, _ f: Finder) throws -> Double? {
        guard let j = self[name] else { return nil }
        guard let t = TimeText.read(j, rate: f.comp.rate, length: f.comp.duration), t >= 0 else { throw CommandError("“\(name)” is a number of seconds, not \(Read.quoted(j)).") }
        return t
    }

    func integer(_ name: String, _ range: ClosedRange<Int>) throws -> Int? {
        guard let d = try number(name) else { return nil }
        let i = Int(d.rounded().clamped(Double(range.lowerBound), Double(range.upperBound)))
        if Double(i) != d { warn("“\(name)” was set to \(i): it takes whole numbers from \(range.lowerBound) to \(range.upperBound).") }
        return i
    }

    func flag(_ name: String) throws -> Bool? {
        guard let j = self[name] else { return nil }
        guard let b = j.bool else { throw CommandError("“\(name)” is on or off: use true or false, not \(Read.quoted(j)).") }
        return b
    }

    /// One of a few words, by its start or by another name for it.
    func choice(_ name: String, _ options: [String], also: [String: String] = [:]) throws -> String? {
        guard let j = self[name] else { return nil }
        let k = Easing.key(j.text ?? "")
        if let o = options.first(where: { Easing.key($0) == k }) ?? also[k] ?? options.first(where: { k.count > 1 && Easing.key($0).hasPrefix(k) }) { return o }
        throw CommandError("“\(name)” can be \(Read.list(options, "or")), not \(Read.quoted(j)).")
    }

    /// Names in a list or with commas between them.
    func names(_ name: String) throws -> [String] {
        guard let g = self[name] else { return [] }
        let j = Call.unpacked(g)
        if let odd = (j.array ?? [j]).first(where: { $0.text == nil }) { throw CommandError("“\(name)” takes names, like \"a, b\", not \(Read.quoted(odd)).") }
        return j.strings ?? []
    }

    /// Settings by their names. (An empty list is what some languages make of an empty object.)
    func settings(_ name: String = "settings", like example: String = "{\"amount\": 40}") throws -> [String: JSON] {
        guard let j = self[name], j != .array([]) else { return [:] }
        // [{"name": "noise", "value": 85}] and "noise=85, mix=40" say it as well.
        guard let o = j.object ?? Spoken.pairs(j)?.object ?? j.text.flatMap({ try? Editing.pairs($0) }).map({ Dictionary($0.map { ($0.name, $0.value) }) { a, _ in a } }) else { throw CommandError("“\(name)” is an object like \(example), not \(Read.quoted(j)).") }
        return o.filter { Missing.says($1, $0) }
    }

    /// The lane that is meant, if one was named.
    func lane(_ c: Comp, own: Set<ID> = []) throws -> Int? {
        guard let j = self["lane"] else { return nil }
        guard let l = Setter.lane(j, c, own: own) else { throw CommandError("“lane” is a number: 0 is the main lane, 1, 2… lie above it, -1, -2… below.") }
        return l
    }

    /// Goes on as if an argument hadn't been given.
    func forget(_ name: String) { given[name] = nil }
    func put(_ v: JSON, as name: String) { given[name] = v }
    /// One argument turned out to be another.
    func take(_ name: String, as other: String) { given[other] = given.removeValue(forKey: name) }
    /// All that was given for its arguments, but not for which project.
    var asked: [String: JSON] { given.filter { $0.key != "project" } }

    /// What was given beyond the arguments, or only some of it; the caller deals with it.
    func takeRest(_ which: (String) -> Bool = { _ in true }) -> [(name: String, value: JSON)] {
        let taken = rest.filter { which($0.key) }
        for k in taken.keys { rest[k] = nil }
        return taken.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// What was said to a command that takes something away and that it doesn't know. It can be what is to stay, or what exactly is to go.
    var limits: [String] {
        guard op.takesAway else { return [] }
        let remarks: Set = ["reason", "reasoning", "rationale", "justification", "comment", "comments", "note", "notes", "why", "explanation", "description", "message", "thought", "thoughts", "intent", "purpose", "goal", "summary", "confirm", "confirmed", "confirmation", "force", "sure"]
        // ("effects": true beside a clip can mean that only those are to go.)
        let parts: Set = ["keep", "only", "except", "without", "exclude", "preserve", "audio", "sound", "effect", "effects", "mask", "masks", "transition", "transitions", "animation", "animations", "keyframes"]
        return rest.filter { k, v in
            if !remarks.isDisjoint(with: Op.words(k)) || [.null, .string(""), .array([])].contains(v) { return false }
            return v.flag.map { $0 && !parts.isDisjoint(with: Op.words(k)) } ?? true
        }.keys.sorted()
    }

    /// Notes that are only true when the command comes to its end.
    private var later: [String] = []
    func onceDone(_ s: String) { later.append(s) }

    /// Notes about what the command didn't do anything with. Called when it is done.
    func settle() {
        later.forEach(warn)
        let odd = rest.keys.sorted()
        if !odd.isEmpty {
            let near = odd.count == 1 ? Words.meant(odd[0], op.args.map(\.name)) : ""
            warn("\(op.name) doesn't take \(Read.list(odd.map { "“\($0)”" }, "or")), so \(odd.count == 1 ? "it was" : "they were") ignored.\(near)\(op.args.isEmpty ? "" : " It takes: \(op.args.map(\.name).joined(separator: ", ")).")")
        }
        let idle = given.keys.filter { !used.contains($0) }.sorted()
        if !idle.isEmpty { warn("\(idle.map { "“\($0)”" }.joined(separator: ", ")) had no effect here.") }
    }

    /// This call for the command that puts something of this name in place, when it is in the library as another kind of thing.
    func detour(_ arg: String, _ name: String) -> Detour? { Words.place(name, except: op.name, onto: given["clip"] != nil).flatMap { detour(arg, $0) } }

    func detour(_ arg: String, _ x: Words.Place) -> Detour? {
        var more = [x.arg: JSON.string(x.said)]
        // An end of a clip is meant when no other clip was named; and a title without words would say those of its design.
        if x.command == "add_transition", given["side"] == nil, op.name == "apply_motion" { more["side"] = Op.words(x.said).contains { ["out", "exit"].contains($0) } || Words.colors.contains { Easing.key(x.said).contains("to\($0)") } ? "end" : "start" }
        if x.command == "add_title", let texts = Op.find(x.command)?.arg("texts"), !(Array(given.keys) + rest.keys).contains(where: { texts.answers(to: Easing.key($0)) }) { return nil }
        var note = "“\(x.command == "add_transition" ? x.said : x.name)” is \(x.what), so \(x.command) was used."
        if x.command == "apply_motion", op.name != "apply_motion" {
            let own = given["settings"].map(Call.unpacked)?.object ?? [:]
            // {"effect": "slide out", "direction": "right"}: the way is said beside it, so it is looked for with the words that were given.
            if let w = given[arg]?.text, own.merging(rest, uniquingKeysWith: { a, _ in a }).contains(where: { ["direction", "side", "from", "way"].contains(Easing.key($0.key)) && $0.value.text != nil }) { (more[x.arg], note) = (.string(w), "“\(w)” is \(x.what), so \(x.command) was used.") }
            if MotionWords.isBareFade(given[arg]?.text ?? x.said) { return fade(own, more, without: arg, note) }
        }
        return handed(to: x.command, without: arg, more, note)
    }

    /// {"effect": "fade", "settings": {"in": 1, "out": 2}}: which end of the clip is said beside it, and how long it takes there; or not at all.
    private func fade(_ own: [String: JSON], _ more: [String: JSON], without arg: String, _ note: String) -> Detour? {
        let ends: [(motion: String, keys: Set<String>, words: Set<String>)] = [("Fade In", ["in", "fadein", "atstart"], ["in", "fadein", "start", "fromblack", "enter"]), ("Fade Out", ["out", "fadeout", "atend"], ["out", "fadeout", "end", "toblack", "leave"])]
        let beside = own.merging(rest) { a, _ in a }.sorted { $0.key < $1.key }
        var said: [(motion: String, long: JSON?)] = [], left = own, more = more
        for e in ends {
            for (k, v) in beside {
                let key = Easing.key(k), w = v.text.map(Easing.key) ?? "", isEnd = e.keys.contains(key)
                guard isEnd || e.words.contains(w) && ["direction", "type", "mode", "way", "side", "kind", "style"].contains(key) else { continue }
                left[k] = nil
                if rest[k] != nil { more[k] = .null }
                // (What says no isn't wanted.)
                if said.last?.motion != e.motion, !["false", "0", "no"].contains(w) { said.append((e.motion, isEnd && v.flag == nil && Read.number(v) != nil ? v : nil)) }
            }
        }
        let note = said.isEmpty ? note : "\(said.map { "“\($0.motion)”" }.joined(separator: " and ")) \(said.count == 1 ? "is a motion" : "are motions"), so apply_motion was used."
        if !beside.contains(where: { ["duration", "length"].contains(Easing.key($0.key)) }) {
            // (Each as long as was said.)
            if said.count == 2, said[0].long != said[1].long, let batch = Op.find("batch"), let project = try? projectID() {
                let clips = asked.filter { ["clip", "except", "comp"].contains($0.key) }
                let steps = said.map { e -> JSON in .object(clips.merging((["op": "apply_motion", "motion": .string(e.motion), "duration": e.long] as [String: JSON?]).compactMapValues { $0 }) { $1 }) }
                return Detour(op: batch, args: ["project": .string(project), "ops": .array(steps)], note: note)
            }
            if let long = said.first?.long { left["duration"] = long }
        }
        more["settings"] = left.isEmpty ? .null : .object(left)
        more["motion"] = said.isEmpty ? "fade" : .string(said.map(\.motion).joined(separator: ", "))
        return handed(to: "apply_motion", without: arg, more, note)
    }

    /// This call as it would be right, with what is in the project; in words when nothing there fits.
    func example(without wrong: String...) -> String {
        do {
            var said = given.filter { !wrong.contains($0.key) }
            // (With other values in it than those that were asked for it was sent as it stood.)
            let f = op.use == .none ? nil : try finder(try project())
            if op.name == "set", let o = said["set"].map(Call.unpacked)?.object ?? (said["set"] == nil && wrong.isEmpty ? rest : nil), case let real = o.filter({ n, v in f.map { fits(n, v, $0) } ?? true }) { said["set"] = real.isEmpty ? nil : .object(real) }
            if said["clip"] == "?" { said["clip"] = f.flatMap { Habits.one(op.said, $0.comp) }.map(JSON.string) }
            let e = try Missing.example(op, said, f)
            // Which clip is meant only the one who asks can know.
            let choice = f.flatMap { f in op.arg("clip")?.required ?? false && given["clip"] == nil && f.comp.clips.count > 1 ? "Clips: \(Finder.some(f.comp.clips.filter { !Carrier.isOne($0) }.sorted { $0.start < $1.start })). " : nil } ?? ""
            return "\(choice)Example: \(e)"
        } catch { return Show.error(error) }
    }

    /// Whether `set` could do that to a clip of some kind. With a property that nobody has in it the example failed as well.
    private func fits(_ name: String, _ v: JSON, _ f: Finder) -> Bool {
        let n = warnings.count
        defer { unsay(after: n) }
        return Dictionary(f.comp.clips.map { ($0.kind, $0.id) }) { a, _ in a }.values.contains { id in
            var p = f.project
            return (try? Setter(call: self, comp: f.comp.id).apply([(name, v)], to: [id], in: &p)) != nil
        }
    }

    /// This call with another value for one argument.
    func but(_ arg: String, _ value: JSON) throws -> Call {
        var args = given.merging(rest) { a, _ in a }
        args[arg] = value
        args["project"] = ref.map { .string($0) }
        return try Call(op, args, engine: engine, who: who, draft: draft, copies: copies, progress: progress)
    }

    /// What a call that did a part of this one has used and changed.
    func join(_ one: Call, changed: Bool?) { used.formUnion(one.used); didChange = didChange || changed ?? one.didChange }

    /// This call as text to send, with something added or changed.
    func again(_ more: [String: JSON]) -> String { Show.call(op.name, .object(given.merging(ref.map { ["project": .string($0)] } ?? [:]) { $1 }.merging(more) { $1 })) }

    /// This call for another command, with something else in place of one argument.
    func handed(to name: String, without arg: String, _ more: [String: JSON], _ note: String) -> Detour? {
        guard let other = Op.find(name) else { return nil }
        var args = given.merging(rest) { a, _ in a }
        args[arg] = nil
        args.merge(more) { _, b in b }
        args["project"] = ref.map { .string($0) }
        // ("settings": {"duration": 1} for a command without settings: they are its arguments.)
        if other.arg("settings") == nil, let s = args["settings"]?.object { args["settings"] = nil; args.merge(s) { a, _ in a } }
        // ("over": "c2" is its clip.)
        if let c = other.arg("clip"), !args.keys.contains(where: { c.answers(to: Easing.key($0)) }), let k = args.keys.first(where: Finder.isClip) { args["clip"] = args.removeValue(forKey: k) }
        guard other.args.allSatisfy({ a in !a.required || args.keys.contains { a.answers(to: Easing.key($0)) } }) else { return nil }
        return Detour(op: other, args: args, note: note)
    }

    /// What `find` finds for an argument. Is it there as something else, the command that puts that in place takes over.
    func detoured<T>(_ arg: String, _ find: () throws -> T) throws -> T {
        do { return try find() } catch let e as Elsewhere { if let d = detour(arg, e.place) { throw d }; throw CommandError(e.description) }
    }

    // MARK: The project

    /// The project the command is about.
    func projectID() throws -> ID {
        if let found { return found }
        let id = try engine.projectID(ref, for: op, draft: draft)
        found = id
        return id
    }

    /// The project as it is now.
    func project() throws -> Project {
        let id = try projectID()
        return try draft?.project(id, engine.host) ?? engine.host.load(id)
    }

    /// Changes the project: one undo step, or part of the batch. The closure also says what it did, in a few words, for the undo menu.
    /// It can run again when someone else changed the project at the same time, so it must work from what it is given.
    func edit<R>(_ change: (inout Project) throws -> (R, String)) throws -> R {
        let id = try projectID()
        var isOther = false
        defer { didChange = didChange || isOther }
        undone = warnings.count
        func changed(_ p: inout Project) throws -> (R, String) {
            let old = p, r = try change(&p)
            if case let l = limits, !l.isEmpty {
                // "keep": true
                if let k = l.first(where: { op.spares($0) }), rest[k]?.flag == true { throw CommandError("Nothing was changed: “\(k)” takes the clips that are to stay, like \"c2\" or \"music\".") }
                // ("sauf": "c2" is what is to stay, in whatever language.)
                let v = rest[l[0]] ?? .null, told = warnings, isName = l.count == 1 && given["clip"] != nil && given["except"] == nil && op.sparing == "except" && v.string().contains(where: \.isLetter) && v.flag == nil
                let other = isName ? (try? finder(old).clips(v)) ?? [] : []
                let f = try finder(old), part = op.name == "delete_clips" ? given["clip"].flatMap { k in l.lazy.compactMap { Editing.only($0, self.rest[$0], k, f) }.first } : nil
                hush(to: told)
                let way = other.isEmpty || part != nil ? "\(part.map { $0 + " " } ?? "")\(op.name == "delete_clips" && given["except"] == nil && given["clip"].map(Editing.isAll) ?? false ? "To empty the whole timeline" : "To do it all the same"): \(again([:]))." : "If \(Finder.some(other, 4)) \(other.count == 1 ? "is" : "are") to stay: \(again(["except": v])). If all of it is to go: \(again([:]))."
                throw CommandError("Nothing was changed: \(op.name) doesn't take \(Read.list(l.map { "“\($0)”" }, "or")), and without \(l.count == 1 ? "it" : "them") more could go than was meant. \(way)")
            }
            // The boxes and lines of a title are as wide as its words. (For another frame Reframe has laid them out. What was cut away leaves the rest as it is.)
            if !p.comps.contains(where: { c in old.comp(c.id).map { $0.size != c.size } ?? false }) { Carrier.attach(TitleUse.follow(from: old, to: &p, lines: false), in: &p) }
            Timeline.namesFollow(from: old, to: &p)
            Timeline.beatsFollow(from: old, to: &p)
            // (In a batch a later step can still want the mask.)
            if draft == nil { Effects.unmask(from: old, to: &p).forEach(warn) }
            isOther = !p.isSaved(as: old)
            (base, edited) = (old, p)
            // (A batch looks at the end: what is missing may still come.)
            if draft == nil {
                Effects.waiting(p, since: old).forEach { warn($0.item(p).line) }
                let over = Check.crossed(p, since: old)
                over.forEach(warn)
                crossed = !over.isEmpty
                (Check.buried(p, since: old) + Check.leftBehind(p, since: old) + Editing.outgrown(p, since: old).map(\.line) + Editing.shortened(p, since: old)).forEach(warn)
                outlasting = Check.outlasting(p, since: old)
                outlasting.forEach(warn)
            }
            return r
        }
        if let draft { let r = try draft.edit(id, engine.host, changed); undone = nil; return r }
        _ = open
        let before = warnings
        let r = try engine.host.edit(id, who: who) { p in
            warnings = before
            return try changed(&p)
        }
        undone = nil
        return r
    }

    /// How many notes there were before a change that an error took back.
    private var undone: Int?

    /// The notes that still hold beside an error, with these things in the project. What was said on the way to it is about something that was taken
    /// back. How the call was read can still help.
    func notes(known: Set<ID>?) -> [String] {
        warnings.enumerated().filter { i, s in
            let isReading = !s.contains("undo") && !s.contains("{") && [" read as ", " taken as ", " fits ", " ignored", " left out"].contains(where: s.contains)
            return (i < undone ?? .max || isReading) && known.map { Call.strange(s, to: $0).isEmpty } ?? true
        }.map(\.element)
    }

    /// The ids of clips, files and effects in a text that are none of these. What stands in “ ” is a name, or what was asked for, and a folder can be called “m4”.
    static func strange(_ s: String, to known: Set<ID>) -> Set<ID> {
        let bare = s.replacingOccurrences(of: #"“[^”]*”|"[^"]*/[^"]*""#, with: "“”", options: .regularExpression)
        return Set(bare.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { w in w.first.map { "cem".contains($0) } ?? false && w.count > 1 && w.dropFirst().allSatisfy(\.isNumber) }).subtracting(known)
    }

    static func ids(_ p: Project) -> Set<ID> { Set(p.media.map(\.id) + p.comps.flatMap(\.clips).flatMap { [$0.id] + $0.effects.map(\.id) } + p.comps.flatMap(\.markers).map(\.id)) }

    /// The project as the last change left it, and as it was before that.
    private(set) var edited: Project?
    private(set) var base: Project?
    /// Whether that put words over others.
    private(set) var crossed = false
    /// What was said about clips that go on after the last picture now.
    private(set) var outlasting: [String] = []

    /// What is on screen in the app.
    private(set) lazy var open: OpenState? = engine.host.open

    /// Finds clips, media, moments and properties in a state of the project. `comp` names another composition than the main one.
    func finder(_ p: Project) throws -> Finder {
        var c = p.mainComp
        if op.arg("comp") != nil, let q = try text("comp") {
            guard let x = p.comps.first(where: { $0.id == q }) ?? p.comps.first(where: { Easing.key($0.name) == Easing.key(q) }) else {
                throw CommandError("There is no composition “\(q)” in this project. It has: \(p.comps.map { "\($0.id) “\($0.name)”" }.joined(separator: ", ")).")
            }
            c = x
        }
        // The window can only be asked outside of changes, which may run on the main thread.
        return Finder(project: p, comp: c, open: open?.project == p.id ? open : nil, call: self)
    }
}

/// What was asked for is in the library as another kind of thing.
struct Elsewhere: Error, CustomStringConvertible { let place: Words.Place, description: String }

/// What was asked for is there, but another command does it. It is done all the same, with a note.
struct Detour: Error, CustomStringConvertible {
    let op: Op, args: [String: JSON], note: String
    var description: String { note }

    /// The same for the project that was named, and with what was said of the arguments.
    func about(_ project: String?, _ said: [String] = []) -> Detour { Detour(op: op, args: project.map { args.merging(["project": .string($0)]) { a, _ in a } } ?? args, note: ([note] + said).joined(separator: " ")) }
}

/// The changes of a batch, made on copies of the projects and kept all at once.
final class Draft {
    /// `empty` is a new one as it was made.
    private struct Entry { let base: Project?; var now: Project; var what: [String] = []; var empty: Project? }
    private var entries: [ID: Entry] = [:]
    private var made: [ID] = []
    /// Things that can't be taken back (exports), for after the changes are safe. They say what went wrong with them.
    private(set) var after: [() -> String?] = []
    /// Files that the steps put into the projects' folders.
    let copies = Copies()
    /// A step failed, and the others were kept all the same.
    private(set) var isPart = false
    /// Whether they are kept then.
    var isLoose = false
    /// The clips that the step which is at work names by the steps that made them.
    var named: Set<ID> = []

    /// The ids of all that is there whatever becomes of the batch. nil when nothing goes with a step that fails.
    func lasting(_ id: ID?) -> Set<ID>? { isLoose ? nil : id.flatMap { entries[$0] }.map { $0.base.map(Call.ids) ?? [] } }

    /// The ids of all that is there by now. nil when the steps are about several projects.
    func known(_ id: ID?) -> Set<ID>? { entries.count == 1 ? id.flatMap { entries[$0] }.map { Call.ids($0.now) } : nil }

    func afterwards(_ work: @escaping () -> String?) { after.append(work) }

    /// The same for work that throws.
    func afterwards(_ what: String, _ work: @escaping () throws -> Void) { afterwards { do { try work(); return nil } catch { return "\(what): \(Show.error(error))" } } }
    /// All of it is done, or isn't wanted any more: names of files that were kept for it are free again.
    func letGo() { after = [] }

    /// A step that fails halfway leaves nothing of itself behind.
    func trying(_ step: () -> CommandResult) -> CommandResult {
        let old = (entries, made, after, bars, lone), more = (late, moved), r = step()
        if !r.ok { (entries, made, after, bars, lone) = old; (late, moved) = more; isPart = true }
        return r
    }

    /// Clips that left bars in the frame when they were added.
    var bars: [(comp: ID, clip: ID)] = []

    /// Notes about them, if no later step changed that.
    func barsLeft(_ id: ID?) -> [String] {
        guard let p = id.flatMap({ entries[$0]?.now }) else { return [] }
        // (They are new together, so none of them is told to be like the others.)
        let new = Set(bars.map(\.clip))
        return bars.compactMap { b in
            guard let c = p.comp(b.comp), let k = c.clip(b.clip), let m = p.item(k.media) else { return nil }
            var old = c
            old.clips.removeAll { new.contains($0.id) }
            return Adding.barsNote(k, m, old, p)
        }
    }

    /// Notes that are only true if no later step changed what they are about.
    var late: [(project: ID, note: (Project) -> String?)] = []

    /// Clips that made room or closed up in a step, and those whose time a step was about.
    private var moved: [(project: ID, comp: ID, others: Set<ID>, own: Set<ID>)] = []
    func pushed(_ others: Set<ID>, but own: Set<ID>, _ comp: ID, _ project: ID?) { if let project, !(others.isEmpty && own.isEmpty) { moved.append((project, comp, others, own)) } }

    /// What was put off until the end: who lies elsewhere then because of others, and the notes that still hold.
    var told: [String] {
        entries.sorted { $0.key < $1.key }.flatMap { id, e -> [String] in
            let along = e.now.comps.compactMap { c -> String? in
                let some = moved.filter { $0.project == id && $0.comp == c.id }, own = some.reduce(into: Set<ID>()) { $0.formUnion($1.own) }, others = some.reduce(into: Set<ID>()) { $0.formUnion($1.others) }
                return e.base?.comp(c.id).flatMap { was in Edits.along(Edits.elsewhere(was, c).filter { others.contains($0.id) && !own.contains($0.id) }, c) }
            }
            return late.filter { $0.project == id }.compactMap { $0.note(e.now) }.reduce(into: along) { if !$0.contains($1) { $0.append($1) } }
        }
    }

    /// Movements that had one keyframe when they were made: many set them one after the other.
    var lone: [(comp: ID, clip: ID, keys: (Clip) -> Int, note: String)] = []

    /// Notes about them, if no later step added another.
    func loneLeft(_ id: ID?) -> [String] {
        guard let p = id.flatMap({ entries[$0]?.now }) else { return [] }
        return lone.compactMap { x in p.comp(x.comp)?.clip(x.clip).map(x.keys) == 1 ? x.note : nil }
    }

    /// Takes off the masks that were only there for effects which are gone at the end, and says so.
    func unmask() -> [String] {
        entries.sorted { $0.key < $1.key }.flatMap { id, e -> [String] in
            guard let base = e.base, base != e.now else { return [] }
            var p = e.now
            let said = Effects.unmask(from: base, to: &p)
            if !said.isEmpty { entries[id]?.now = p }
            return said
        }
    }

    /// Effects that did nothing when they were put on, with what was said of it.
    var idle: [(effect: ID, note: String)] = []
    /// The same for those that a later step gave something to do.
    var filled: [String] {
        guard !idle.isEmpty else { return [] }
        let still = Set(entries.values.flatMap { $0.now.comps }.flatMap(\.clips).flatMap(\.effects).filter(Effects.isIdle).map(\.id))
        return idle.filter { !still.contains($0.effect) }.map(\.note)
    }

    /// What was put in and waits for beats or sound that no step brought.
    var waiting: [String] { entries.sorted { $0.key < $1.key }.flatMap { _, e in e.base == e.now ? [] : Effects.waiting(e.now, since: e.base).map { $0.item(e.now).line } } }

    /// How long the groups were that a step made, by project and composition.
    var groups: [ID: [ID: Double]] = [:]

    /// Words that all of it together put over others, what it hides, and what goes on after the last picture now.
    var left: [String] {
        entries.sorted { $0.key < $1.key }.flatMap { id, e -> [String] in
            let grown: [String] = Editing.outgrown(e.now, since: e.base, made: groups[id] ?? [:]).map(\.line) + (e.base.map { Editing.shortened(e.now, since: $0) } ?? [])
            return (e.base.map { Check.crossed(e.now, since: $0) + Check.leftBehind(e.now, since: $0) } ?? []) + Check.buried(e.now, since: e.base) + Check.outlasting(e.now, since: e.base) + grown
        }
    }

    func has(_ id: ID) -> Bool { entries[id] != nil }
    /// A project as it was before the first step.
    func before(_ id: ID) -> Project? { entries[id]?.base }
    /// Projects the batch made itself, the newest last; nobody else can see them yet.
    var new: [Project] { made.compactMap { entries[$0]?.now } }
    func isNew(_ id: ID?) -> Bool { id.map(made.contains) ?? false }

    func add(_ p: Project) { entries[p.id] = Entry(base: nil, now: p, empty: p); made.append(p.id) }

    /// Whether it makes or changes a project, and in which ones undo finds something to take back then.
    var isChanged: Bool { entries.values.contains { e in e.base.map { !e.now.isSaved(as: $0) } ?? true } }
    var undoable: [ID] { entries.filter { _, e in !e.now.isSaved(as: e.base ?? e.empty ?? e.now) }.keys.sorted() }
    /// The project it was sent for, or when only others were changed, one of them: that is where undo takes it back.
    func about(_ id: ID?) -> ID? { let l = entries.filter { $0.value.base != $0.value.now }.keys.sorted(); return l.isEmpty || l.contains(id ?? "") ? id : l[0] }

    func project(_ id: ID, _ host: CommandHost) throws -> Project {
        if let e = entries[id] { return e.now }
        let p = try host.load(id)
        entries[id] = Entry(base: p, now: p)
        return p
    }

    func edit<R>(_ id: ID, _ host: CommandHost, _ change: (inout Project) throws -> (R, String)) throws -> R {
        var p = try project(id, host)
        let before = p
        let (r, what) = try change(&p)
        if p != before { entries[id]?.now = p; entries[id]?.what.append(what) }
        return r
    }

    /// Someone else changed a project while the batch was at work on it.
    struct Stale: Error {}

    /// Keeps everything, or throws `Stale` when it has to be worked out again.
    func commit(_ host: CommandHost, who: String, name: String?) throws {
        let changed = entries.filter { $0.value.base != $0.value.now }.sorted { $0.key < $1.key }
        for (id, e) in changed { if let base = e.base, try !host.load(id).same(as: base) { throw Stale() } }
        var kept: [ID] = []
        for (id, e) in changed {
            // (What was only found out undo passes by, whatever the batch is called.)
            let found = e.what.allSatisfy { $0.hasPrefix(Media.looked) } ? e.what.first : nil
            let label = found ?? name ?? (e.what.count == 1 ? e.what[0] : "\(e.what.count) changes: " + e.what.prefix(4).joined(separator: ", ") + (e.what.count > 4 ? "…" : ""))
            func save(over base: Project?) throws {
                try host.edit(id, who: who) { p in
                    if let base, !p.same(as: base) { throw Stale() }
                    let old = p
                    p = e.now
                    (p.log, p.modified, p.counter) = (old.log, old.modified, max(old.counter, p.counter))
                    return ((), label)
                }
            }
            guard let base = e.base else {
                // First as it was made: what the other steps did to it is a change, which undo takes back.
                let empty = e.empty ?? e.now
                // (Someone else may have made one by that name in the meantime.)
                do { try host.create(empty, who: who) } catch is ProjectExists where kept.isEmpty { throw Stale() }
                do { if !e.now.same(as: empty) { try save(over: nil) } } catch { _ = try? host.remove(id, who: who); throw error }
                kept.append(id)
                continue
            }
            do { try save(over: base) } catch is Stale where !kept.isEmpty {
                throw CommandError("“\(id)” was changed by someone else at the same moment, so its part of the batch wasn't kept. The changes to \(Read.list(kept)) were.")
            }
            kept.append(id)
        }
    }
}

extension JSON {
    /// Said with yes or no. (A number is none of them here.)
    var flag: Bool? { if case .number = self { return nil }; return text.flatMap(Double.init) == nil ? bool : nil }
}
