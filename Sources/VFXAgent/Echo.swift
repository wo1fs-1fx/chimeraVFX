import Foundation
import VFXCore

/// What one client asked lately. Small models go in circles: they send the same call again and again and don't see that nothing comes of it.
/// They get another answer then, one that leads on.
struct Echo {
    /// `times` it was answered the same, and `sent` with nothing changed in between, whatever the answer.
    private struct Past { var answer: CommandResult, times: Int, sent: Int, at: Int, call: Int, when: Date, undone = false }
    private var past: [String: Past] = [:]
    /// All calls so far. Only the last ones of the last minutes count: what was asked before them may be forgotten, and is a new question. (Several
    /// conversations can share one server. The next one has seen nothing yet of what the one before it got.)
    private var calls = 0
    private static let recent = 8, fresh = 120.0
    /// The changes so far: something asked again after one is a new question.
    private var changes = 0
    /// The project of the last call, for those that forget to name one, and whether they were told that it was taken.
    private(set) var project: ID? { didSet { if project != oldValue { told = false } } }
    var told = false

    /// The files brought into a project last, as they were written. Whoever begins it anew needs them again.
    private var brought: (project: ID, files: [String])?

    /// Commands that do something once more each time.
    private static let making: Set<String> = ["add_clip", "add_text", "add_title", "add_shape", "add_solid", "add_adjustment", "add_generator"]
    private static let adding = making.union(["add_effect", "add_mask", "apply_stack", "copy_effects", "style", "duplicate", "delete_range", "insert_time", "freeze_frame", "cut_to_beat", "reverse", "slip"])
    /// Commands that are asked again and again for good reasons.
    private static let waiting: Set<String> = ["status", "export_status", "undo", "redo", "show", "save", "export_video"]

    /// How often the state of exports was asked for in a row, and the last change that was made.
    private var polls = 0, latest: String?

    /// Asking every few seconds uses up the steps an agent has: from the third time on the answer takes longer.
    mutating func patient(_ op: Op, _ args: [String: JSON]) -> [String: JSON] {
        guard op.name == "export_status" else { polls = 0; return args }
        polls += 1
        return polls > 2 && args["wait"].flatMap(Read.number)?.value ?? 0 < 45 ? args.merging(["wait": 45]) { $1 } : args
    }

    /// What the last trim kept, as long as nothing else was changed.
    private var kept: (from: Double, to: Double, at: Int)?

    /// The advice after a trim is to take it back and to delete the range instead. Small models only do the second half of it.
    func forgotUndo(_ op: Op, _ args: [String: JSON]) -> Bool {
        guard op.name == "delete_range", let kept, kept.at == changes else { return false }
        func time(_ name: String) -> Double? { args.first { op.arg($0.key)?.name == name }.flatMap { TimeText.read($0.value, rate: FrameRate(30), length: 0) } }
        guard let a = time("from"), let b = time("to") else { return false }
        return abs(a - kept.from) < 0.02 && abs(b - kept.to) < 0.02
    }

    /// The call that is to follow after an undo, as long as nothing else was changed. The other way round to the trim: a small model took its fade
    /// back, saw that something was gone, and took back one thing more.
    private var next: (call: String, at: Int)?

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

    /// How many steps were taken back in a project since something was changed in it. Emptied like that it was “created” six more times.
    private var back: (project: ID, steps: Int)?

    /// These words, before everything else, make a small model stop looking and answer: 12 times of 14 when the last line says that it has the
    /// picture already, 3 times without that line, rarely when they come last. (Tried out with a model of two billion parameters.)
    private static let end = "You are finished when the video is as it was asked for: then don't call a tool, but say what you did. export_video writes the file, if one is wanted."

    /// Commands that show how something looks.
    private static let looks: Set<String> = ["render_frame", "contact_sheet", "look_at_media"]

    /// The answer to a look that shows what was seen before. (“The answer is still the same” was read as "the picture has not come out right yet", and the
    /// same moment was asked for thirteen times.)
    private static func seen(_ op: Op, _ r: CommandResult, _ times: Int, _ id: ID?, long: Double) -> String {
        let time: Double? = op.name == "render_frame" ? r.data["time"]?.double : nil
        let what: String = time.map(Show.time) ?? (op.name == "look_at_media" ? "it" : "the video")
        let export: String = id.map { Show.call("export_video", ["project": .string($0)]) } ?? "export_video"
        // (Said like this, the same look came once more in 3 of 24 tries. After “Looking is finished: … don't call a tool, but say what you did” it did in 13.)
        guard times == 2 else { return "Your call was right, and nothing was changed since, so \(what) looks the same. Don't look again. Say now in one sentence what you made; if a file is wanted, first \(export)." }
        var more = ""
        if let time, let id, long > 1 {
            let all: [Double] = (0..<5).map { i -> Double in (long * (Double(i) + 0.5) / 5 * 10).rounded() / 10 }
            let others: [String] = all.filter { abs($0 - time) > long / 10 }.prefix(4).map(\.short)
            more = " Other moments: \(Show.call("render_frame", ["project": .string(id), "at": .string(others.joined(separator: ", "))]))."
        }
        return "Nothing was changed since, so \(what) looks the same as before. \(end)\(more)\n\(r.message)\nThe picture is the one you have already."
    }

    /// The answer to a change that was sent once more and changed nothing: what else there may be to do. One sentence, the same every time and without a
    /// call in it, got the same transition 33 times in a row, while the song and the title were still missing.
    private static func onwards(_ r: CommandResult, _ idle: Bool, _ n: Int, _ id: ID, _ now: CommandResult) -> CommandResult {
        var out = r, lacks: [(what: String, call: String)] = (now.data["lacks"]?.array ?? []).compactMap { j in j["what"]?.text.flatMap { w in j["call"]?.text.map { (w, $0) } } }
        if n % 2 == 1 { lacks.reverse() }
        let missing = lacks.isEmpty ? "" : "The video has no \(Read.list(lacks.map(\.what), "and no")) yet. If \(lacks.map(\.what) == ["music"] ? "it was" : "they were") asked for: \(lacks.map(\.call).joined(separator: " or ")). "
        let rest = "\(missing)If nothing\(lacks.isEmpty ? " that was asked for" : "") is missing, it is done: \(Show.call("export_video", ["project": .string(id)])) writes the file, if one is wanted."
        if n == 2 { out.message = "\(idle ? "" : "The same again changed nothing more. ")\(r.message)\n\(rest)"; return out }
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

    /// Looks at an answer before it goes out. `read` tells what there is in a project.
    mutating func hear(_ op: Op, _ args: [String: JSON], _ heard: CommandResult, at moment: Date = Date(), read: (ID) -> CommandResult) -> CommandResult {
        var r = heard
        calls += 1
        past = past.filter { calls - $0.value.call <= Echo.recent && moment.timeIntervalSince($0.value.when) < Echo.fresh }
        if let p = r.project { project = op.name == "delete_project" ? nil : p }
        guard !Echo.waiting.contains(op.name) else {
            if r.ok, op.name == "undo", let l = latest { past[l]?.undone = true; latest = nil }
            if r.ok, op.name == "redo" { past.keys.forEach { past[$0]?.undone = false } }
            if r.ok, op.name == "undo", let n = next, n.at == changes { r.message += "\nNext: \(n.call)" }
            if r.ok, op.use == .changes {
                changes += 1
                if let p = r.project, let n = r.data["steps"]?.double.map({ Int($0) }) {
                    let had = back?.project == p ? back?.steps ?? 0 : 0, now = op.name == "undo" ? had + n : had - n
                    back = now > 0 ? (p, now) : nil
                }
            }
            return r
        }
        if op.name == "import_media", r.ok, let id = r.project, let files = args.first(where: { op.arg($0.key)?.name == "files" }).flatMap({ Call.unpacked($0.value).strings }) {
            let had = brought?.project == id ? brought?.files ?? [] : []
            brought = (id, had + files.filter { !had.contains($0) })
        }
        // Emptied by undo, it was asked for files that nobody had given: the clips had been there from the start.
        if let b = back, b.project == (r.project ?? project), op.name == "read_project" || op.name == "import_media" || !r.ok && (r.message.contains("There is no clip") || r.message.contains("is empty")), read(b.project).data["clips"]?.double == 0 {
            r.message = "The timeline is empty, and \(b.steps == 1 ? "one step was" : "\(b.steps) steps were") taken back with undo. To have \(b.steps == 1 ? "it" : "them") back: \(Show.call("redo", ["project": .string(b.project), "steps": .num(min(b.steps, 30))])).\n\(r.message)"
        }
        let key = op.name + JSON.object(args.filter { $0.key != "op" }).string(), old = past[key], reads = op.use != .changes && op.name != "batch"
        let same = old.map { $0.answer.message == r.message && $0.answer.picture == r.picture && $0.answer.ok == r.ok } ?? false, times = same ? (old?.times ?? 0) + 1 : 1
        let still = old?.at == changes, sent = still ? (old?.sent ?? 0) + 1 : 1
        // (The same answer once more: this time it changed nothing. "Nothing was added: c2 is there already" says it.)
        let idle = r.ok && r.message.hasPrefix("Nothing ")
        if r.ok, !reads, !same, !idle {
            changes += 1; latest = key; back = nil
            next = (r.warnings + [r.message]).lazy.compactMap(Echo.advised).first.map { ($0, changes) }
        }
        // (With another frame it was changed again, and then there is nothing to bring back.)
        if op.name == "create_project", r.data["changed"]?.bool == true { back = nil }
        if r.ok, op.name == "create_project", let b = back, b.project == r.project, read(b.project).data["clips"]?.double == 0 {
            r.message = "The project \(b.project) is there, but empty: you took \(b.steps == 1 ? "a step" : "\(b.steps) steps") back with undo. To have \(b.steps == 1 ? "it" : "all of that") back: \(Show.call("redo", ["project": .string(b.project), "steps": .num(min(b.steps, 30))])).\n\(r.message)"
            return r
        }
        past[key] = Past(answer: r, times: times, sent: sent, at: changes, call: calls, when: moment)
        // Whoever deletes a clip and goes on with it is told where it went.
        if !r.ok, let id = r.message.range(of: #"(?<=There is no clip “)c\d+(?=”)"#, options: [.regularExpression, .caseInsensitive]).map({ r.message[$0].lowercased() }), let x = past.values.first(where: { $0.answer.ok && !$0.undone && $0.answer.data["deleted"]?.strings?.contains(id) == true }) {
            r.message += "\nYou deleted \(id) before.\(x.at == changes ? " To have it back: undo." : " What is added new has a new id.")"
            return r
        }
        if op.name == "trim", r.ok, let k = r.data["kept"]?.array, let a = k.first?.double, let b = k.last?.double { kept = (a, b, changes) }
        guard let old, same || !reads else { return r }
        var out = r
        if r.ok, old.undone { out.warnings.insert("You did exactly this before and took it back.\(same ? " It came out the same this time." : "")", at: 0); return out }
        // Deleting twice: that it is gone was the wish.
        if !r.ok, old.answer.ok, op.name.hasPrefix("delete_") || op.name.hasPrefix("remove_"), r.message.contains(" no ") {
            return CommandResult("That is done: the same call took it away before. \((r.project ?? project).map { read($0).message } ?? "")", project: r.project)
        }
        if !r.ok {
            guard same else { return r }
            // The same mistake: all there is to know about the command, and what there is to use it on.
            let home = op.use == .none ? nil : r.project ?? project
            out.message += "\nThis is the call you sent before, so it fails the same way. Change it, or do something else.\n\(op.help(mistake: true, example: r.data["example"]?.text))"
            if let h = home { out.message += "\n\(read(h).message)" }
        } else if r.ok, Echo.making.contains(op.name), let id = old.answer.data["clip"]?.text, r.data["clip"]?.text != id, past.values.contains(where: { $0.answer.ok && !$0.undone && $0.answer.data["deleted"]?.strings?.contains(id) == true }) {
            // Adding, deleting, adding the same once more: that could go on for ever.
            out.message = "You added exactly this before and deleted it (\(id)). \(Echo.end)\n\(r.message)"
        } else if still, !idle, Echo.adding.contains(op.name), old.answer.ok, !same || !op.name.hasPrefix("add_") {
            // (What is new has a new id. The same answer to an “add” means that a movement or a fade took its own place.)
            out.warnings.insert("You sent exactly this just before, so it was done twice. If once was meant, take this one back with undo.", at: 0)
        } else if reads || same || idle {
            guard still else { return r }
            let now = (r.project ?? project).map(read), empty = now?.data["clips"]?.double == 0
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
            // (After a list the video is anything but finished. Told so, a model listed the titles nineteen times.)
            let call = r.message.range(of: "\n\(Echo.use)", options: .backwards).map { Echo.take + r.message[$0.upperBound...] }
            let on = call ?? ([.effects, .transitions, .motion].contains(op.group) && op.use == .none ? "Take one of them and use it: add_effect, add_transition or apply_motion with its id."
                : empty ? now?.data["next"]?.text ?? Echo.end : Echo.end)
            if !reads, !empty, let now, let id = r.project ?? project { return Echo.onwards(r, idle, sent, id, now) }
            // (Only what can be known here is said: somebody else may have changed something that isn't in this answer.)
            out.picture = nil
            if Echo.looks.contains(op.name) { out.message = Echo.seen(op, r, times, r.project ?? project, long: now?.data["duration"]?.double ?? 0); if times > 2 { out.warnings = [] }; return out }
            if times == 2 { out.message = "The answer is the same as before. \(on)\n\(r.message)"; return out }
            out.message = "\(reads ? "The answer is still the same." : "This is done.") \(on)"
            out.warnings = []
        }
        return out
    }
}
