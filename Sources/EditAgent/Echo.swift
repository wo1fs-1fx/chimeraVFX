import EditCore
import Foundation

/// What one client asked lately. Small models go in circles: they send the same call again and again and don't see that nothing comes of it.
/// They get another answer then, one that leads on.
struct Echo: Codable {
    /// What goes along when a server starts anew. (Of what was asked lately only two minutes count, and it rested for as long.)
    private enum CodingKeys: String, CodingKey { case calls, changes, memory, names, project, told, brought, polls }

    /// `project` it was about. `times` it was answered the same, `sent` with nothing changed in between, whatever the answer, and `done` something each time,
    /// the last time during `step`.
    private struct Past { var answer: CommandResult, project: ID?, times: Int, sent: Int, done: Int, at: Int, call: Int, when: Date, step: Step?, undone = false, alone = false }
    private var past: [String: Past] = [:]
    /// All calls so far. Only the last ones of the last minutes count: what was asked before them may be forgotten, and is a new question. (Several
    /// conversations can share one server. The next one has seen nothing yet of what the one before it got.)
    private var calls = 0
    private static let recent = 8, fresh = 120.0
    /// The changes so far, in any project: something asked again after one is a new question.
    private var changes = 0

    /// When a call changed a project.
    private struct Step: Codable {
        var from: Double, to: Double
        /// Whether that is still its last change. (The person at the app, or another agent, can have taken it back or made something else of it. In the file
        /// there are whole seconds.)
        func stands(_ last: Double?) -> Bool { last.map { $0 > from - 1.01 && $0 < to + 0.01 } ?? true }
    }

    /// What happened in one project. Several can be worked on by turns, and what was done in one says nothing about another.
    private struct Memory: Codable {
        struct Kept: Codable { let from: Double, to: Double, at: Int }
        struct Next: Codable { let call: String, at: Int }
        struct Back: Codable { let steps: Int, clips: Bool, when: Double }
        /// The number of the last call that was about it, the changes so far, and the call that made the last one. (That is to be found among what was asked
        /// lately, which doesn't go along. It can be a whole film's captions.)
        var call = 0, changes = 0, latest: String?, step: Step?
        private enum CodingKeys: String, CodingKey { case call, changes, step, kept, next, back }
        /// What the last trim kept, as long as nothing else was changed.
        var kept: Kept?
        /// The call that is to follow after an undo, as long as nothing else was changed. The other way round to the trim: a small model took its fade
        /// back, saw that something was gone, and took back one thing more.
        var next: Next?
        /// How many steps were taken back since something was changed, whether clips went with them, and when. Emptied like that it was “created” six more times.
        var back: Back?
    }
    private var memory: [ID: Memory] = [:]
    /// What projects were called in the calls, with the ids that turned out to be meant.
    private var names: [String: ID] = [:]
    /// Whether that name has not meant this project so far. From now on it does.
    mutating func isNew(_ name: String, for id: ID) -> Bool { defer { names[name] = id }; return names[name] != id }
    private func changes(in id: ID?) -> Int { id.map { memory[$0]?.changes ?? 0 } ?? changes }
    /// The one of these that a call was about last.
    func last(of ids: [ID]) -> ID? { ids.filter { memory[$0] != nil }.max { memory[$0]?.call ?? 0 < memory[$1]?.call ?? 0 } }

    /// Who asks, by the name that is in the log of a project.
    var who = ""

    /// The project of the last call, for those that forget to name one, and whether they were told that it was taken.
    private(set) var project: ID? { didSet { if project != oldValue { told = false } } }
    var told = false

    /// The files brought into a project last, as they were written. Whoever begins it anew needs them again.
    private struct Brought: Codable { let project: ID, files: [String] }
    private var brought: Brought?

    /// Commands that make a new clip each time.
    static let making: Set<String> = ["add_clip", "add_text", "add_title", "add_shape", "add_solid", "add_adjustment", "add_generator"]
    /// Commands that are asked again and again for good reasons.
    private static let waiting: Set<String> = ["status", "export_status", "undo", "redo", "show", "save", "export_video"]

    /// How often the state of exports was asked for in a row.
    private var polls = 0

    /// Asking every few seconds uses up the steps an agent has: from the third time on the answer takes longer.
    mutating func patient(_ op: Op, _ args: [String: JSON]) -> [String: JSON] {
        guard op.name == "export_status" else { polls = 0; return args }
        polls += 1
        return polls > 2 && args["wait"].flatMap(Read.number)?.value ?? 0 < 45 ? args.merging(["wait": 45]) { $1 } : args
    }

    /// The advice after a trim is to take it back and to delete the range instead. Small models only do the second half of it. The project it is about, then.
    /// `changed` tells when a project was changed last. (When the person has taken the trim back already, once more would be the trim before it.)
    func forgotUndo(_ op: Op, _ args: [String: JSON], changed: (ID) -> Double?) -> ID? {
        guard op.name == "delete_range", let id = Missing.named(in: args).map({ names[$0] ?? $0 }) ?? project, let kept = memory[id]?.kept, kept.at == changes(in: id) else { return nil }
        guard memory[id]?.step?.stands(changed(id)) ?? true else { return nil }
        func time(_ name: String) -> Double? { args.first { op.arg($0.key)?.name == name }.flatMap { TimeText.read($0.value, rate: FrameRate(30), length: 0) } }
        guard let a = time("from"), let b = time("to") else { return nil }
        return abs(a - kept.from) < 0.02 && abs(b - kept.to) < 0.02 ? id : nil
    }

    /// Whether undo took back what somebody else did. (“Yesterday (by The Beatles)” is the name of a clip.)
    static func others(_ undid: String) -> Bool { undid.replacingOccurrences(of: "“[^”]*”", with: "", options: .regularExpression).contains(" (by ") }

    /// The call in "If the cut was meant: undo, then add_transition {…}".
    static func advised(_ text: String) -> String? {
        guard let u = text.range(of: "undo, then"), let m = text.range(of: #"[a-z_]+ \{"#, options: .regularExpression, range: u.upperBound..<text.endIndex),
              !text[u.upperBound..<m.lowerBound].contains(where: { $0 == "." || $0.isNewline }) else { return nil }
        var depth = 0, quoted = false, escaped = false
        for i in text[m.lowerBound...].indices {
            let c = text[i]
            if escaped { escaped = false; continue }
            if c == "\\" { escaped = true } else if c == "\"" { quoted.toggle() } else if !quoted, c == "{" { depth += 1 } else if !quoted, c == "}" {
                depth -= 1
                if depth == 0 { return String(text[m.lowerBound...i]) }
            }
        }
        return nil
    }

    /// These words, before everything else, make a small model stop looking and answer: 12 times of 14 when the last line says that it has the
    /// picture already, 3 times without that line, rarely when they come last. (Tried out with a model of two billion parameters.)
    private static let end = "You are finished when the video is as it was asked for: then don't call a tool, but say what you did. export_video writes the file, if one is wanted."

    /// Commands that show how something looks.
    private static let looks: Set<String> = ["render_frame", "contact_sheet", "look_at_media"]

    /// What to do instead of asking again while no project was named. `any` is a look at the one that was changed last, if there is one.
    private static func begin(_ any: CommandResult) -> String {
        guard any.ok, let p = any.project else { return "Nothing is made yet. Next: create_project with a “name” for the video." }
        return "Go on with a project: \(Show.call("read_project", ["project": .string(p)])) shows what is in that one. For a new video: create_project with a “name”."
    }

    /// The first thing that has to be put right, out of the lines of a check: “text → call {…}”.
    private static func wrong(_ lines: [String]) -> String? {
        guard let l = lines.first(where: { $0.contains(" → ") }) ?? lines.first else { return nil }
        let a = l.range(of: #" → (?=[a-z_]+ \{)"#, options: .regularExpression), what = l[..<(a?.lowerBound ?? l.endIndex)].trimmingCharacters(in: CharacterSet(charactersIn: ".: "))
        return "There is still a problem: \(what).\(a.map { " Next: \(l[$0.upperBound...])." } ?? "")"
    }

    /// The answer to a look that shows what was seen before. (“The answer is still the same” was read as "the picture has not come out right yet", and the
    /// same moment was asked for thirteen times.)
    /// - Parameter next: What there is to do, unless the video may be finished.
    private static func seen(_ op: Op, _ r: CommandResult, _ times: Int, _ id: ID?, long: Double, next: String?) -> String {
        let time: Double? = op.name == "render_frame" ? r.data["time"]?.double : nil
        let what: String = time.map(Show.time) ?? (op.name == "look_at_media" ? "it" : "the video")
        let export: String = id.map { Show.call("export_video", ["project": .string($0)]) } ?? "export_video"
        // (Said like this, the same look came once more in 3 of 24 tries. After “Looking is finished: … don't call a tool, but say what you did” it did in 13.)
        guard times == 2 else { return "Your call was right, and nothing was changed since, so \(what) looks the same. Don't look again. \(next ?? "Say now in one sentence what you made; if a file is wanted, first \(export).")" }
        var more = ""
        if next == nil, let time, let id, long > 1 {
            let all: [Double] = (0..<5).map { i -> Double in (long * (Double(i) + 0.5) / 5 * 10).rounded() / 10 }
            let others: [String] = all.filter { abs($0 - time) > long / 10 }.prefix(4).map(\.short)
            more = " Other moments: \(Show.call("render_frame", ["project": .string(id), "at": .string(others.joined(separator: ", "))]))."
        }
        return "Nothing was changed since, so \(what) looks the same as before. \(next ?? end)\(more)\n\(r.message)\(r.picture == nil ? "" : "\nThe picture is the one you have already.")"
    }

    /// The answer to a change that was sent once more and changed nothing: what else there may be to do. One sentence, the same every time and without a
    /// call in it, got the same transition 33 times in a row, while the song and the title were still missing.
    private static func onwards(_ r: CommandResult, _ idle: Bool, _ n: Int, _ id: ID, _ now: CommandResult) -> CommandResult {
        var out = r, lacks: [(what: String, call: String)] = (now.data["lacks"]?.array ?? []).compactMap { j in j["what"]?.text.flatMap { w in j["call"]?.text.map { (w, $0) } } }
        if n % 2 == 1 { lacks.reverse() }
        let missing = lacks.isEmpty ? "" : "The video has no \(Read.list(lacks.map(\.what), "and no")) yet. If \(lacks.map(\.what) == ["music"] ? "it was" : "they were") asked for: \(lacks.map(\.call).joined(separator: " or ")). "
        // (A batch with a step that fails each time isn't done.)
        let failed = r.message.split(whereSeparator: \.isNewline).map { $0.replacingOccurrences(of: #"^(\d+)\. FAILED (\w+):"#, with: "\u{1}Step $1 ($2):", options: .regularExpression) }.first { $0.hasPrefix("\u{1}") }?.dropFirst()
        let rest = failed.map { "\(n == 2 ? $0.prefix { $0 != ":" } + " failed again" : "\($0)\nIt fails each time"). Correct it, or leave it out." } ?? wrong(now.warnings) ?? "\(missing)If nothing\(lacks.isEmpty ? " that was asked for" : "") is missing, it is done: \(Show.call("export_video", ["project": .string(id)])) writes the file, if one is wanted."
        if n == 2 { out.message = "\(idle ? "" : "The same again changed nothing more. ")\(idle ? r.message : r.message.replacingOccurrences(of: CommandEngine.still + "the title", with: "The title").replacingOccurrences(of: CommandEngine.still, with: ""))\n\(rest)"; return out }
        out.message = "Nothing changed, and this was the \(n)\(n % 100 / 10 == 1 ? "th" : ["th", "st", "nd", "rd"][n % 10 < 4 ? n % 10 : 0]) time. Send another call now. \(rest)"
        out.warnings = []
        return out
    }

    /// How the last line of a list begins: the call that uses what is on it.
    static let use = "Use one: "
    private static let take = "Take one of them and use it: "

    /// The project of the conversation in that call, which the command itself doesn't know.
    func home(_ text: String) -> String {
        guard let project else { return text }
        return [Echo.use, Echo.take].reduce(text) { text, line in
            guard let l = text.range(of: line, options: .backwards), let b = text[l.upperBound...].firstIndex(of: "{"), !text[l.upperBound..<b].contains(where: \.isNewline) else { return text }
            return "\(text[...b])\"project\": \(JSON.string(project).string()), \(text[text.index(after: b)...])"
        }
    }

    private static func key(_ op: Op, _ args: [String: JSON]) -> String { op.name + (args.keys.contains { op.arg($0)?.name == "clip" } ? "" : op.said) + JSON.object(args.filter { $0.key != "op" }).string() }

    /// The project in which this same call did something just before. Whether somebody else has changed it since is only to be seen before it is sent.
    func again(_ op: Op, _ args: [String: JSON]) -> ID? { past[Echo.key(op, args)].flatMap { $0.done > 0 && $0.at == changes(in: $0.project) ? $0.project : nil } }

    /// Looks at an answer before it goes out. `read` tells what there is in a project, `from` when the call came in, and `left` when the project it did
    /// something in before was changed last then.
    mutating func hear(_ op: Op, _ args: [String: JSON], _ heard: CommandResult, from: Date? = nil, left: Double? = nil, at moment: Date = Date(), read: (ID) -> CommandResult) -> CommandResult {
        var r = heard
        calls += 1
        past = past.filter { calls - $0.value.call <= Echo.recent && moment.timeIntervalSince($0.value.when) < Echo.fresh }
        let isNew = r.project.map { memory[$0] == nil } ?? false
        if let p = r.project { project = op.name == "delete_project" ? (project == p ? nil : project) : p; memory[p, default: Memory()].call = calls }
        if let p = r.project, op.name != "duplicate_project", let name = Missing.named(in: args) { names[name] = p }
        // What it is about. (A list is about none, and a copy isn't the project that was copied.)
        let id = op.name == "duplicate_project" ? nil : r.project ?? (op.use == .none && op.name != "batch" ? nil : project)
        guard !Echo.waiting.contains(op.name) else {
            guard r.ok, op.use == .changes, let id else { return r }
            var m = memory[id] ?? Memory()
            // (Undo and redo say how many steps it was.)
            if let n = r.data["steps"]?.double.map({ Int($0) }) {
                let undo = op.name == "undo"
                // (Somebody else may have done something last. Then that is gone, and the calls of this one still stand.)
                if undo, !Echo.others(r.message) {
                    if let l = m.latest { past[l]?.undone = true; past[l]?.alone = n == 1; m.latest = nil }
                    if n == 1, let next = m.next, next.at == m.changes { r.message += "\nNext: \(next.call)" }
                }
                if !undo { for k in past.keys where past[k]?.project == id { past[k]?.undone = false } }
                // (Where nothing was on the timeline redo needn't lead to.)
                let had = r.data["had"]?.double != 0, steps = undo && !had && m.back == nil ? 0 : (m.back?.steps ?? 0) + (undo ? n : -n), clips = m.back?.clips ?? false || undo && had
                m.back = steps > 0 ? .init(steps: steps, clips: clips, when: moment.timeIntervalSince1970) : nil; m.step = nil
            }
            m.changes += 1; changes += 1
            memory[id] = m
            return r
        }
        if op.name == "import_media", r.ok, let id, let files = args.first(where: { op.arg($0.key)?.name == "files" }).map({ Call.unpacked($0.value) }) {
            // (A path with a comma in it is one, as it is for the import.)
            let paths = files.text.map { FileManager.default.fileExists(atPath: ($0 as NSString).expandingTildeInPath) ? [$0] : files.strings ?? [] } ?? files.strings ?? []
            let had = brought?.project == id ? brought?.files ?? [] : []
            brought = Brought(project: id, files: had + paths.filter { !had.contains($0) })
        }
        // (A batch that makes a project makes another one each time.)
        let key = Echo.key(op, args), makes = op.name == "batch" && isNew, old = past[key].flatMap { r.project == nil || makes || [nil, id].contains($0.project) ? $0 : nil }
        let reads = op.use != .changes && op.name != "batch", idle = r.ok && r.message.hasPrefix("Nothing ") && !r.message.hasPrefix(CommandEngine.still)
        let same = old.map { $0.answer.message == r.message && $0.answer.picture == r.picture && $0.answer.ok == r.ok } ?? false
        // (Somebody else can have changed what isn't in this picture.)
        let later = same && Echo.looks.contains(op.name) ? id.flatMap { read($0).data["modified"]?.double } : nil
        let still = old.map { $0.at == changes(in: $0.project) && later ?? 0 <= $0.when.timeIntervalSince1970 } ?? false
        // The words don't tell it: of two changes that take turns each is answered the same every time. (An app from before may not say what changed.)
        let did = r.ok && (r.changed ?? (!reads && !same && !idle)), back = id.flatMap { memory[$0]?.back }, step = Step(from: (from ?? moment).timeIntervalSince1970, to: moment.timeIntervalSince1970)
        // (A batch can be for several projects, and undo is for one of them.)
        let several = r.data["undo"]?.strings ?? []
        if did {
            // (One that has the id of another from before begins anew.)
            if let id, op.name == "delete_project" || op.name == "create_project" && r.data["changed"] == nil { memory[id] = nil; past = past.filter { $0.value.project != id } }
            changes += 1
            if let id, op.name != "delete_project" {
                var m = memory[id] ?? Memory()
                m.call = calls; m.changes += 1; m.latest = key; m.step = step; m.back = nil
                m.next = (r.warnings + [r.message]).lazy.compactMap(Echo.advised).first.map { .init(call: $0, at: m.changes) }
                if op.name == "trim", let k = r.data["kept"]?.array, let a = k.first?.double, let b = k.last?.double { m.kept = .init(from: a, to: b, at: m.changes) }
                memory[id] = m
                for p in several where p != id { memory[p, default: Memory()].changes += 1; memory[p]?.latest = nil; memory[p]?.step = step; memory[p]?.back = nil }
            }
        } else if r.ok, ["analyze_media", "batch"].contains(op.name), let id {
            // (What was found in a file is kept without a step for undo, and redo has nothing any more.)
            memory[id]?.back = nil
            memory[id]?.step?.to = step.to
            if let l = memory[id]?.latest { past[l]?.step?.to = step.to }
        }
        // Emptied by undo, it was asked for files that nobody had given: the clips had been there from the start. (After a change by somebody else redo has nothing.)
        var redo: String?
        if !did, let id, let b = back, b.clips, op.name == "read_project" || op.name == "import_media" || op.name == "create_project" || !r.ok && ["There is no clip", "There is no media", "is empty"].contains(where: r.message.contains), case let now = read(id).data, now["clips"]?.double == 0, now["modified"]?.double ?? 0 <= b.when {
            let one = b.steps == 1, call = Show.call("redo", ["project": .string(id), "steps": .num(min(b.steps, 30))])
            if op.name == "create_project" {
                past[key] = Past(answer: r, project: id, times: 1, sent: 1, done: 0, at: changes(in: id), call: calls, when: moment, step: still ? old?.step : nil)
                r.message = still
                    ? "Creating the project is finished: \(id) is ready, and empty. The next step is to have \(one ? "the step" : "the \(b.steps) steps") back that you took back with undo: \(call). Or put something new on it: add_clip for files, add_generator for a background, add_title for words."
                    : "The project \(id) is there, but empty: you took \(one ? "a step" : "\(b.steps) steps") back with undo. To have \(one ? "it" : "all of that") back: \(call).\n\(r.message)"
                if still { r.warnings = [] }
                return r
            }
            redo = "The timeline is empty, and \(one ? "one step was" : "\(b.steps) steps were") taken back with undo. To have \(one ? "it" : "them") back: \(call)."
            r.message = "\(redo ?? "")\n\(r.message)"
        }
        // (With another frame it was changed again, and redo has nothing any more.)
        if op.name == "create_project", did, let id, let v = r.data["version"], let b = back, b.clips { r.warnings.append("What you took back before is kept as an earlier version. To have it back: \(Show.call("versions", ["project": .string(id), "restore": v])).") }
        let anew = did && still && old.map { $0.done > 0 && !($0.step?.stands(left) ?? true) } ?? false
        let times = same && !did ? (old?.times ?? 0) + 1 : 1, sent = still && !anew ? (old?.sent ?? 0) + 1 : 1, done = (still && !anew ? old?.done ?? 0 : 0) + (did ? 1 : 0)
        past[key] = Past(answer: r, project: id, times: times, sent: sent, done: done, at: changes(in: id), call: calls, when: moment, step: did ? step : still ? old?.step : nil)
        /// Whether the last changes of it are all by the one who asks. (Undo takes back what others did as well.)
        func own(_ n: Int, in p: ID? = nil) -> Bool { (p ?? id).flatMap { read($0).data["authors"]?.strings }?.suffix(n).allSatisfy { $0 == who } ?? false }
        /// Whether a call from before deleted that clip.
        func deleted(_ clip: ID) -> Past? { past.values.first { $0.project == id && $0.answer.ok && !$0.undone && $0.answer.data["deleted"]?.strings?.contains(clip) == true } }
        // Whoever deletes a clip and goes on with it is told where it went.
        if !r.ok, let c = r.message.range(of: #"(?<=There is no clip “)c\d+(?=”)"#, options: [.regularExpression, .caseInsensitive]).map({ r.message[$0].lowercased() }), let x = deleted(c) {
            r.message += "\nYou deleted \(c) before.\(x.at == changes(in: id) && own(1) && x.step?.stands(id.flatMap { read($0).data["modified"]?.double }) ?? true ? " To have it back: undo." : " What is added new has a new id.")"
            return r
        }
        guard let old, !anew, same || !reads else { return r }
        var out = r
        // (The same words can stand for another video. Only when nothing but that one step was taken back is it the same.)
        if r.ok, old.undone { out.warnings.insert("You did exactly this before and took it back.\(same && old.alone && changes(in: id) == old.at + (did ? 2 : 1) ? " It came out the same this time." : "")", at: 0); return out }
        // Deleting twice: that it is gone was the wish. (What could go on the empty timeline now is what was deleted.)
        let isEmpty = !reads && (idle || !r.ok) && id.map { read($0).data["clips"]?.double == 0 } ?? false
        // (“last” is another clip now, and where it can be two of them that is asked. No answer from before fits that.)
        let asks = !r.ok && [" can be c", " can mean ", "which one is "].contains(where: r.message.contains)
        let isGone = !r.ok && !asks && (op.name.hasPrefix("delete_") || op.name.hasPrefix("remove_")) && r.message.contains(" no ")
        // (Of several only the first that is missing is named. One of the others may be there again.)
        let isPart = isGone && op.name != "delete_project" && r.message.contains("There is no ") && id.map { id in
            let there = read(id).message.lowercased()
            return args.values.compactMap { Call.unpacked($0).strings }.contains { l in l.count > 1 && l.contains { w in ["“\(w)”", " \(w) "].contains { there.contains($0.lowercased()) } } }
        } ?? false
        if old.answer.ok, !old.undone, !isPart, !old.answer.message.hasPrefix("Nothing "), isGone || isEmpty && old.answer.message.contains("The timeline is empty now") {
            past[key]?.answer = old.answer
            let rest = op.name == "delete_project" ? nil : id.map { " " + CommandEngine.withoutNext(read($0).message) }
            return CommandResult("That is done: the same call took it away before.\(rest ?? "")", project: r.project)
        }
        // The end is there already, or nothing is left after it: once more it can't be done, but it is. (Read as a failure, it was done in another way as well.)
        if !r.ok, !asks, old.answer.ok, still, old.done > 0, own(1), let id, old.step?.stands(read(id).data["modified"]?.double) ?? true {
            past[key]?.answer = old.answer
            let now = read(id), done = "That is done: the same call did it before."
            return isEmpty ? CommandResult("\(done) \(now.data["next"]?.text ?? "")", project: r.project) : Echo.onwards(CommandResult(done, project: r.project), true, sent, id, now)
        }
        if !r.ok {
            guard same else { return r }
            // The same mistake: all there is to know about the command, and what there is to use it on.
            out.message += "\nThis is the call you sent before, so it fails the same way. Change it, or do something else.\n\(op.help(mistake: true, example: r.data["example"]?.text))"
            if op.use != .none, let id { out.message += "\n\(read(id).message)" }
            return out
        }
        if did {
            if Echo.making.contains(op.name), let c = old.answer.data["clip"]?.text, r.data["clip"]?.text != c, deleted(c) != nil {
                // Adding, deleting, adding the same once more: that could go on for ever. (What is wrong is only said with the call that puts it right.)
                out.message = "You added exactly this before and deleted it (\(c)). \(id.flatMap { Echo.wrong(read($0).warnings.filter { $0.contains(" → ") }) } ?? Echo.end)\n\(r.message)"
            } else if done > 1, op.name == "cut_to_beat" && r.warnings.contains(where: { $0.contains("took their place") }) || args.contains(where: { op.arg($0.key)?.name == "replace" && $0.value.bool == true }) {
                out.warnings.insert("You sent exactly this just before. This took the place of that, so it is there once. Go on with something else.", at: 0)
            } else if done > 1, !["create_project", "import_media"].contains(op.name) {
                // The last clip, deleted twice, was two clips. (One way to put it right. With another one beside it both are taken, and nothing is left.)
                out.warnings.removeAll { $0.contains(" twice now") || $0.contains(" times now") }
                let more = min(done - 1, 30), all = more > 1 && several.allSatisfy { own(more, in: $0) }
                out.warnings.insert(op.name == "duplicate_project" || makes ? "You sent exactly this just before, so there is one \(makes ? "project" : "copy") more now. One is enough: go on with \(r.project ?? "it")."
                    : (done == 2 ? "You sent exactly this just before, so it was done twice." : "You sent exactly this \(done) times now, and it was done each time.")
                    + (!several.isEmpty ? " If once was meant\(all || done == 2 ? "" : ", take this one back"): \(Read.list(several.map { Show.call("undo", ["project": .string($0), "steps": all ? .num(more) : .null]) }))."
                       : more > 1 && own(more) ? " If once was meant: \(Show.call("undo", ["project": .str(id), "steps": .num(more)]))." : " If once was meant, take this one back with undo."), at: 0)
            }
            return out
        }
        guard still else { return r }
        let home = r.project ?? project, now = home.map(read), empty = now?.data["clips"]?.double == 0
        if op.name == "create_project" {
            // The files of the one before, which the answer names: with them as a call five of twelve went on, and one of twelve without.
            if empty, let id = r.project, let b = brought, b.project != id, r.warnings.contains(where: { $0.contains(b.project) }) {
                out.message = "The project is finished. Next: \(Show.call("import_media", ["project": .string(id), "files": .list(b.files)]))."
                out.warnings = []
                return out
            }
            guard times > 2, let id = r.project else { return r }
            // The next step as a call, and nothing that sounds like a mistake: that would be a reason to begin once more.
            let next = now?.data["next"]?.text ?? "", fill = next.hasPrefix("Next: ") ? "The next step is to fill it. Call \(next.dropFirst(6))" : "The next step is to fill it. Call add_generator with \(Show.call("add_generator", ["project": .string(id), "generator": "aurora", "duration": 5]).drop { $0 != "{" }), or another generator (gradient, starfield, synthHorizon, neonTunnel…). Files go on it with add_clip."
            out.message = "Creating the project is finished: \(id) is ready. \(empty ? fill : "Go on with a change: add_clip, set, add_title…")"
            return out
        }
        // Files that lie there unused: the next step is a call, and nothing is said beside it. "You are finished" was no answer to that, and the
        // same file was imported nine times in a row. (Tried out: five of seven went on importing, and none after this.)
        if op.name == "import_media", let next = r.message.range(of: "Next: ", options: .backwards) {
            out.message = "The import is finished. \(r.message[next.lowerBound...])"
            out.warnings = []
            return out
        }
        // Nothing is finished before it has begun, or while something is wrong.
        let any = home == nil ? read("") : nil, found = Int(r.data["problems"]?.double ?? 0)
        let bad = op.name == "check" ? r.message.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("- ") }.prefix(found).map { String($0.dropFirst(2)) } : now?.warnings ?? []
        let next = any.map(Echo.begin) ?? redo ?? (empty ? now?.data["next"]?.text : Echo.wrong(bad))
        // (After a list the video is anything but finished. Told so, a model listed the titles nineteen times.)
        let call = r.message.range(of: "\n\(Echo.use)", options: .backwards).map { Echo.take + r.message[$0.upperBound...] }
            ?? ([.effects, .transitions, .motion].contains(op.group) && op.use == .none ? "Take one of them and use it: add_effect, add_transition or apply_motion with its id." : nil)
        let on = (any?.ok == false ? nil : call) ?? next ?? Echo.end
        if !reads, !empty, let now, let home { return Echo.onwards(r, idle, sent, home, now) }
        // (Only what can be known here is said: somebody else may have changed something that isn't in this answer.)
        out.picture = nil
        if Echo.looks.contains(op.name) { out.message = Echo.seen(op, r, times, home, long: now?.data["duration"]?.double ?? 0, next: next); if times > 2 { out.warnings = [] }; return out }
        if times == 2 { out.message = "The answer is the same as before. \(redo == nil ? "\(on)\n" : "")\(r.message)"; return out }
        out.message = "\(reads ? "The answer is still the same." : "This is done.") \(on)"
        out.warnings = []
        return out
    }
}
