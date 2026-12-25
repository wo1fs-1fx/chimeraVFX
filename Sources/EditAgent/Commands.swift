import EditCore
import EditEffects
import EditRender
import Foundation
import os

/// The answer to a command.
public struct CommandResult: Sendable {
    public var ok: Bool
    /// What happened, or what is wrong and how to fix it, written to be read by people and agents.
    public var message: String
    public var project: ID?
    public var data: JSON
    public var warnings: [String]
    /// A picture that goes with it (PNG or JPEG): rendered frames, contact sheets.
    public var picture: Data?
    /// Whether a project is another way now than before the command. nil from an app that is too old to tell.
    public var changed: Bool?
    /// The command that did it in the end, where the one that was sent handed over: a batch names its steps by it.
    var by: String?
    public init(ok: Bool = true, _ message: String, project: ID? = nil, data: JSON = .null, warnings: [String] = [], picture: Data? = nil) {
        self.ok = ok; self.message = message; self.project = project; self.data = data; self.warnings = warnings; self.picture = picture
    }

    /// "image/png" or "image/jpeg"
    public var pictureType: String? { picture.map { $0.first == 0x89 ? "image/png" : "image/jpeg" } }
    /// The picture for a file of this name: what ends in .png is to be a PNG.
    public func picture(for name: String) -> Data? { picture.map { Tools.recoded($0, for: name) } }

    /// `{"ok", "message", "project", "data", "warnings", "changed"}`, with the picture as base64 when asked for.
    public func json(picture withPicture: Bool = false) -> JSON {
        var o: [String: JSON] = ["ok": .bool(ok), "message": .string(message), "project": .str(project), "data": data, "warnings": .list(warnings)]
        if let changed { o["changed"] = .bool(changed) }
        if withPicture, let p = picture { o["picture"] = ["type": .str(pictureType), "base64": .string(p.base64EncodedString())] }
        return .object(o)
    }

    /// An answer that came over the network.
    public init(json j: JSON) {
        let b64 = j["picture"]?["base64"]?.text
        self.init(ok: j["ok"]?.bool ?? false, j["message"]?.text ?? "The answer could not be read.", project: j["project"]?.text, data: j["data"] ?? .null,
                  warnings: j["warnings"]?.array?.compactMap(\.text) ?? [], picture: b64.flatMap { Data(base64Encoded: $0) })
        changed = j["changed"]?.bool
    }
}

/// Runs the commands that people's scripts and AI agents send, over any of the ways in (command line, MCP, HTTP, the app).
public final class CommandEngine: @unchecked Sendable {
    public typealias Progress = @Sendable (Double, String) -> Void

    public let host: CommandHost
    /// Seconds an export is waited for before the answer says that it goes on in the background.
    public var patience = 20.0
    let tools = Tools()
    let exports = Exports()
    /// Hears how the exports go that commands start, so that an app can show them. Called from any thread; set it before the first command.
    public var exportNews: (@Sendable (ExportNews) -> Void)? { get { exports.news } set { exports.news = newValue } }
    /// Long work that keeps what it has asks this now and then. Called from any thread; set it before the first command.
    public var stops: @Sendable () -> Bool = { false }
    public func stopExport(_ id: String) { exports.stop(id) }

    /// Projects that somebody asked for and was told are there already, with their timelines as they were then.
    private var told: [String: [Comp]] = [:]
    private let lock = NSLock()
    func tell(_ who: String, of p: Project) { lock.withLock { told[who + "/" + p.id] = p.comps } }
    /// Whoever was told and asks once more, with nothing changed in between, wants a new one. (Small models would ask for ever.)
    func insists(_ who: String, on p: Project) -> Bool { lock.withLock { told[who + "/" + p.id] == p.comps } }

    /// Where the files of a project came from. (Of what lies in a folder for temporary things the project knows only its own copy.)
    private var folders: [ID: [String]] = [:]
    func folders(of project: ID) -> [String] { lock.withLock { folders[project] ?? [] } }
    func remember(filesOf paths: [String], in project: ID) {
        let new = paths.filter { $0.hasPrefix("/") }.map { ($0 as NSString).deletingLastPathComponent }
        lock.withLock { folders[project] = Array((folders[project] ?? []).filter { !new.contains($0) } + new.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }).suffix(8) }
    }

    /// Files whose clips somebody deleted: they aren't missing in the video.
    private var gone: [ID: Set<ID>] = [:]
    func dropped(_ media: [ID], of project: ID) { lock.withLock { gone[project, default: []].formUnion(media) } }
    func dropped(of project: ID) -> Set<ID> { lock.withLock { gone[project] ?? [] } }

    /// What a server that starts anew takes along of all this, with the last exports, and what took long to find out about files.
    struct Notes: Codable { var folders: [ID: [String]], gone: [ID: Set<ID>], exports: [Exports.Job], found: Tools.Found? }
    var notes: Notes {
        get { let done = exports.all.suffix(20), found = tools.found; return lock.withLock { Notes(folders: folders, gone: gone, exports: Array(done), found: found) } }
        set {
            lock.withLock { folders = newValue.folders; gone = newValue.gone }
            exports.remember(newValue.exports)
            if let f = newValue.found { tools.found = f }
        }
    }

    public init(host: CommandHost) {
        self.host = host
        _ = CommandEngine.library
    }

    /// The effects, looks and fonts, and what the person has made of them, made known once.
    public static let library: Void = {
        Fonts.register(Places.resources)
        if EffectRegistry.shared.all.isEmpty { EffectLibrary.install() }
        ChimeraFX.install()
        refresh()
    }()

    private static let read = OSAllocatedUnfairLock<[ProjectStore.Stamp?]?>(initialState: nil)
    /// Reads the person's own effects and stacks. Another program may have made some since the last time, or written into one: then the date of their folder
    /// or of a file is another.
    private static func refresh() {
        let now = [CustomEffects.folder, CustomStacks.folder].flatMap { f in [ProjectStore.Stamp(f)] + Places.names(in: f).map { ProjectStore.Stamp(f.appendingPathComponent($0)) } }
        guard read.withLock({ old in defer { old = now }; return old != now }) else { return }
        CustomEffects.load()
        CustomStacks.load()
    }

    /// One command: `{"op": "add_text", "project": "…", …}`. Never throws: errors come back as results.
    public func run(_ command: JSON, who: String) -> CommandResult { run(command, who: who) { _, _ in } }

    /// The same, with news about long work (0…1 and a few words) while it goes on.
    public func run(_ command: JSON, who: String, progress: @escaping Progress) -> CommandResult {
        CommandEngine.refresh()
        var r: CommandResult
        do {
            guard command.fits(24) else { throw CommandError("Lists and objects lie in each other more than 24 deep here, and no command needs that. Several clips are written as \"clip\": \"c1, c2\".") }
            let (op, args, note) = try CommandEngine.understand(command)
            r = perform(op, args, who: CommandEngine.author(who), draft: nil, progress: progress)
            if let note { r.warnings.insert(note, at: 0) }
        } catch { r = CommandResult(ok: false, Show.error(error)) }
        if !r.ok {
            r.changed = false
            // (What failed can't be taken back: undo would take what was done before it.)
            r.warnings = r.warnings.map { $0.replacingOccurrences(of: "undo, then ", with: "") }
        }
        r.message = Show.brief(r.message)
        r.warnings = r.warnings.map(Show.brief)
        return r
    }

    static func author(_ s: String) -> String {
        let t = s.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "agent" : String(t.prefix(40))
    }

    /// The command in what arrived, with a note when it was called something else. Models wrap calls in many ways: {"tool": …, "arguments": {…}},
    /// {"add_text": {…}}, a list of commands.
    static func understand(_ j: JSON) throws -> (op: Op, args: [String: JSON], note: String?) {
        let u = Call.unpacked(j)
        if case .array(let list) = u { return (Op.batch, ["ops": .array(list)], nil) }
        if case .string(let line) = u {
            // set {"clip": "c5", "fit": "fill"}: as commands are written in answers.
            if let i = line.firstIndex(of: "{"), case let name = line[..<i].trimmingCharacters(in: .whitespaces), !name.isEmpty, !name.contains(" "), let args = Call.unpacked(.string(String(line[i...]))).object {
                return try understand(.object(args.merging(["op": .string(name)]) { a, _ in a }))
            }
            return try understand(.object(try Line.command(Line.split(line))))
        }
        guard var o = u.object else { throw CommandError("A command is a JSON object like \(Op.sample).") }
        // {"jsonrpc": "2.0", "method": "tools/call", "params": {"name": …, "arguments": {…}}}
        if o["method"]?.text?.hasPrefix("tools/") == true, let inner = o["params"], inner.object != nil { return try understand(inner) }
        // Whole calls, as the APIs of models have them: {"type": "tool_use", "id": "toolu_1", "name": …, "input": {…}}, {"id": "call_1", "function": {"index": 0, "name": …, "arguments": {…}}}.
        // The number and the kind of the call are no arguments: “id” would be a clip.
        let ofTheCall = ["id", "call_id", "index", "type", "status"]
        if let t = o["type"]?.text, ["function", "functioncall", "tooluse", "toolcall"].contains(Easing.key(t)) { for k in ofTheCall { o[k] = nil } }
        // {"command": {"op": …}}: a command in a box.
        for k in ["function", "command", "op", "tool", "call", "function_call", "functionCall", "tool_call"] {
            guard var inner = o[k].map({ Call.unpacked($0) })?.object else { continue }
            o[k] = nil
            if inner["name"] != nil, (inner["arguments"] ?? inner["args"]) != nil { for k in ofTheCall { o[k] = nil; inner[k] = nil } }
            return try understand(.object(inner.merging(o) { a, _ in a }))
        }
        for k in ["op", "command", "tool", "action", "cmd", "method", "function", "tool_name", "operation", "name"] {
            guard let name = o[k]?.text, k != "name" || o["arguments"] != nil || o["args"] != nil || o["input"] != nil || o["parameters"] != nil else { continue }
            var own = o
            own[k] = nil
            if let h = Habits.fade(name, &own) { return (h.op, own, h.note) }
            guard let op = Op.find(name) else {
                // {"command": "add_text trip text=Hello"}: a line for the shell.
                let line = Line.split(name)
                o[k] = nil
                if line.count > 1, Op.find(line[0]) != nil { return try understand(.object(try Line.command(line).merging(o) { a, _ in a })) }
                o = Call.opened(o, nil)
                guard name.utf8.count < 400, let h = Habits.command(name, &o) else { throw CommandError(unknown(name)) }
                return (h.op, o, h.note)
            }
            o[k] = nil
            o = Call.opened(o, op)
            // "list_stacks" is list_effects with a kind. (Its own name says nothing: it looks everywhere.)
            if op.name == "list_effects", !o.keys.contains(where: { op.arg($0)?.name == "kind" }), let kind = Library.kinds.dropFirst().first(where: { Easing.key("list_" + $0) == Easing.key(name) }) { o["kind"] = .string(kind) }
            return (op.name == "delete_clips" ? Habits.taking(o, op) : op, o, nil)
        }
        // {"add_text": {…}}
        let bare = o.filter { Easing.key($0.key) != "project" }
        if bare.count == 1, let (k, v) = bare.first, let op = Op.find(k), let args = Call.unpacked(v).object { return (op, args.merging(o.filter { $0.key != k }) { a, _ in a }, nil) }
        // {"steps": […]}, {"operations": […]}
        if let k = o.keys.sorted().first(where: { Op.batch.arg($0)?.name == "ops" }) { return (Op.batch, o.filter { $0.key != k }.merging(["ops": o[k] ?? .null]) { a, _ in a }, nil) }
        // {"type": "add_text", …}, where nothing else says it.
        if let t = o["type"]?.text, Op.find(t) != nil { o["type"] = nil; return try understand(.object(o.merging(["op": .string(t)]) { a, _ in a })) }
        throw CommandError("Which command? Put its name in “op”, like \(Op.sample). Commands:\n\(Op.overview())")
    }

    static func unknown(_ name: String) -> String {
        _ = library
        if name.utf8.count > 400 { return "“\(name.prefix(60))…” isn't the name of a command. \"help\" lists them all." }
        if let a = Habits.advice(name) { return "There is no command “\(name)”. \(a)" }
        // (All of a project only goes when that is what is named.)
        let k = Easing.key(name), ops = Op.all.filter { $0.name != "delete_project" || k.contains("project") }, all = ops.map(\.name)
        let words = name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count > 2 }
        let near = Words.near(name, all)
        if let v = words.first, ["delete", "remove", "clear", "erase"].contains(v), !k.contains("project"), near.map({ Slug.distance(Easing.key($0), k) > 2 }) ?? true {
            // What takes something away is known by what that is.
            let what = words.dropFirst(), those = ops.filter { o in ([o.name] + o.aliases).contains { n in ["delete", "remove", "clear"].contains { n.hasPrefix($0) } && what.contains { n.contains($0) } } }.map(\.name)
            return "There is no command “\(name)”. " + (those.isEmpty ? "delete_clips takes out clips, delete_range a stretch of time, remove_effect an effect or a look, remove_transition a transition, clear_animation a movement and remove_media a file." : "Did you mean \(Read.list(Array(those.prefix(3)), "or"))?")
        }
        let like = ops.filter { o in words.contains { w in o.name.contains(w) || o.aliases.contains { $0.contains(w) } } }.map(\.name)
        let effect = Words.elsewhere(name, except: "")
        let tips = ([near].compactMap { $0 } + like.filter { $0 != near }).prefix(4)
        return "There is no command “\(name)”.\(effect)\(tips.isEmpty || k.isEmpty ? " \"help\" lists them all." : " Did you mean \(Read.list(Array(tips), "or"))?")"
    }

    func perform(_ op: Op, _ args: [String: JSON], who: String, draft: Draft?, progress: @escaping Progress, detours: Int = 3) -> CommandResult {
        var call: Call?, read: [String] = []
        /// Of a command on its own; those of a batch wait for its end.
        func tidy(_ ok: Bool) { if draft == nil { call?.copies.settle(host, all: ok) } }
        do {
            let c = try Call(op, args, engine: self, who: who, draft: draft, progress: progress)
            (call, read) = (c, c.warnings)
            c.listen()
            var r = try op.run(c)
            tidy(r.ok)
            c.settle()
            if draft == nil, let id = c.found { for m in host.remarks(id).prefix(5) { c.warn("In the project file: \(m).") } }
            r.warnings = Read.joined(c.warnings + r.warnings.filter { !c.warnings.contains($0) })
            r.project = r.project ?? c.found
            r.changed = r.changed ?? c.didChange
            CommandEngine.settle(&r, op)
            return r
        } catch let d as Detour where detours > 0 {
            tidy(false)
            var r = perform(d.op, d.args, who: who, draft: draft, progress: progress, detours: detours - 1)
            if d.op.name != "batch" { r.by = r.by ?? d.op.name }
            // (Of several that were made of one call none was done.)
            if !r.ok, d.op.name == "batch", op.name != "batch" { let why = CommandEngine.withoutSteps(r.message); r.message = draft != nil || why.hasPrefix("Nothing") ? why : "None of it was done: \(why)" } else { r.warnings = (d.note.isEmpty ? [] : [d.note]) + read.filter { !r.warnings.contains($0) && !d.note.contains($0) } + r.warnings }
            CommandEngine.settle(&r, d.op)
            return r
        } catch {
            tidy(false)
            // (A clip that this command made isn't there any more.)
            let known = call.flatMap { c in c.found == nil ? nil : try? c.project() }.map(Call.ids), text = Show.error(error)
            var said = (known.map { Call.strange(text, to: $0) } ?? []).reduce(text) { $0.replacingOccurrences(of: "\\b\($1) (?=“)", with: "", options: .regularExpression) }
            if let k = call?["clip"] { said = said.replacingOccurrences(of: "\"<the clip>\"", with: k.string()) }
            for id in known.map({ Call.strange(said, to: $0) }) ?? [] { said = said.replacingOccurrences(of: "\"clip\": \"\(id)\"", with: "\"clip\": \"<the clip>\"") }
            // (Who makes the same mistake again gets to see a call that works here.)
            let example = draft != nil || op.use == .none ? nil : call.flatMap { c in try? Missing.example(op, [:], try c.finder(try c.project())) }
            return CommandResult(ok: false, said, project: call?.found, data: (error as? SameName).map { ["projects": .list($0.projects), "called": .string($0.name)] } ?? example.map { ["example": .string($0)] } ?? .null, warnings: Read.joined(call?.notes(known: known) ?? []))
        }
    }

    // MARK: Which project

    /// Several projects have the name that was said. Who worked on one of them a moment ago means that one.
    struct SameName: Error, CustomStringConvertible { let projects: [ID], name: String, description: String }

    /// The project a word stands for.
    func projectID(_ ref: String?, for op: Op, draft: Draft?) throws -> ID {
        let open = host.open?.project
        guard let r = ref, !r.isEmpty else {
            if op.use == .reads, let id = try draft?.new.last?.id ?? open ?? host.projects().first?.id { return id }
            if op.use == .reads { throw CommandError(try listing()) }
            // There can be no doubt when there is only one. (Which one to delete has to be said.)
            let all = try host.projects()
            if all.count == 1, draft?.new.isEmpty ?? true, op.name != "delete_project" { return all[0].id }
            throw CommandError("\(op.name) needs “project”: which one to change\(all.first.map { ", like \"project\": \"\($0.id)\"" } ?? ""). \(try listing())")
        }
        if draft?.has(r) == true { return r }
        let k = Easing.key(r)
        if let p = draft?.new.first(where: { Easing.key($0.name) == k || Easing.key($0.id) == k }) { return p.id }
        let all = try host.projects()
        if let p = all.first(where: { $0.id == r }) { return p.id }
        if op.name == "delete_project" { return try deleted(r, all) }
        let same = all.filter { Easing.key($0.id) == k || Easing.key($0.name) == k }, named = same.filter { $0.name.lowercased() == r.lowercased() }
        // (One that is called exactly that goes before one whose id is like it: that may have got another name since.)
        if same.count == 1 || named.count == 1 { return (named.first ?? same[0]).id }
        if named.isEmpty, let p = same.first(where: { Easing.key($0.id) == k }) { return p.id }
        if same.count > 1 { throw SameName(projects: same.map(\.id), name: r, description: "\(same.count) projects are called “\(r)”: \(same.map { "\($0.id) (changed \(Show.ago($0.modified)))" }.joined(separator: ", ")). Use the id.") }
        if ["open", "current", "this", "active"].contains(k) {
            if let open { return open }
            throw CommandError("No project is open in the app. \(try listing())")
        }
        if ["last", "latest", "newest", "recent"].contains(k), let p = all.first { return p.id }
        // "trip.json", "the trip project". For looking a part of the name will do; changes only go where they are sent.
        let bare = ((r as NSString).lastPathComponent.lowercased().replacingOccurrences(of: ".json", with: "")).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { !["the", "project"].contains($0) }.joined()
        if let p = all.first(where: { Easing.key($0.id) == bare }) ?? all.first(where: { Easing.key($0.name) == bare }) { return p.id }
        // Its file is there and can't be read. What brings it back can be asked for all the same.
        if let p = host.store.problems().first(where: { [k, bare].contains(Easing.key($0.id)) || Easing.key($0.name) == k }) {
            if ["undo", "versions"].contains(op.name) { return p.id }
            throw CommandError(p.text)
        }
        let part = op.use == .reads && k.count > 2 ? all.filter { Easing.key($0.name).contains(k) } : []
        if part.count == 1 { return part[0].id }
        throw CommandError("There is no project “\(r)”.\(Words.meant(r, all.map(\.name) + all.map(\.id))) \(try listing())")
    }

    /// The one to delete. Only its id will do: by its name the same call, sent twice, took the next one that is called like that.
    private func deleted(_ r: String, _ all: [ProjectInfo]) throws -> ID {
        let words = [Easing.key(r), Easing.key((r as NSString).lastPathComponent.replacingOccurrences(of: ".json", with: ""))]
        let fits = all.filter { words.contains(Easing.key($0.id)) || words.contains(Easing.key($0.name)) }
        if fits.count == 1, words.contains(Easing.key(fits[0].id)) { return fits[0].id }
        if fits.isEmpty, let p = host.store.problems().first(where: { words.contains(Easing.key($0.id)) }) { return p.id }
        let what = fits.contains { words.contains(Easing.key($0.id)) } ? "“\(r)” fits \(fits.count) projects:" : "There is no project with the id “\(r)”."
        throw CommandError("\(what) " + (fits.isEmpty ? try listing() : "\(Read.list(fits.map { "\($0.id) is called “\($0.name)”" })). If \(fits.count == 1 ? "that one" : "one of them") is to go, name it by its id."))
    }

    func listing() throws -> String {
        let all = try host.projects()
        if all.isEmpty { return host.store.problems().isEmpty ? "There are no projects yet: make one with create_project." : "None of the projects can be opened: list_projects says why." }
        return "Projects: " + all.prefix(12).map { "\($0.id)\(Op.alike($0.id, $0.name) ? "" : " (“\($0.name)”)")" }.joined(separator: ", ") + (all.count > 12 ? " and \(all.count - 12) more" : "") + "."
    }

    // MARK: Several commands as one

    /// Runs commands for one that stands for several, as one undo step: all of them or none.
    func together(_ ops: [JSON], _ call: Call, label: String) throws {
        if let draft = call.draft {
            for j in ops {
                let (op, args, _) = try CommandEngine.understand(j)
                let r = perform(op, args.merging(["project": .string(try call.projectID())]) { a, _ in a }, who: call.who, draft: draft, progress: call.progress)
                r.warnings.forEach(call.warn)
                if !r.ok { throw CommandError(r.message) }
                call.didChange = call.didChange || r.changed == true
            }
        } else {
            let r = try batch(Call(Op.batch, ["project": .string(try call.projectID()), "ops": .array(ops), "label": .string(label)], engine: self, who: call.who, progress: call.progress))
            // (The steps are nobody's concern.)
            r.warnings.map { $0.replacingOccurrences(of: "^step \\d+: ", with: "", options: .regularExpression) }.forEach(call.warn)
            if !r.ok { throw CommandError(CommandEngine.withoutSteps(r.message)) }
            call.didChange = call.didChange || r.changed == true
        }
    }

    /// Runs commands on copies of the projects and keeps the result as one step, or nothing at all when one fails.
    func batch(_ call: Call) throws -> CommandResult {
        guard let list = call["ops"]?.array, !list.isEmpty else { throw CommandError("“ops” is a list of commands: [{\"op\": \"add_clip\", …}, {\"op\": \"add_text\", …}].") }
        let all = try call.flag("atomic") ?? true, name = try call.text("label")
        // (A step that turned out to be several.)
        if let draft = call.draft { return try steps(list, call, draft, all: true) }
        // Someone may change the project while a long batch works on its copy; then it is worked out again from the new version.
        var n = 0, tries: [Copies] = []
        let start = ProcessInfo.processInfo.systemUptime
        // (What the last try needs was often made by the first, so nothing goes before the end.)
        defer { for c in tries { c.settle(host, all: false) } }
        while n < 16 || ProcessInfo.processInfo.systemUptime - start < 10 {
            // Two that keep getting in each other's way are kept apart by waits of uneven length.
            if n > 0 { Thread.sleep(forTimeInterval: Double.random(in: 0.002...0.02) * Double(min(n, 8))) }
            n += 1
            let draft = Draft()
            defer { draft.letGo() }
            draft.isLoose = !all
            tries.append(draft.copies)
            var r = try steps(list, call, draft, all: all)
            if !r.ok { return r }
            do { try draft.commit(host, who: call.who, name: name) } catch is Draft.Stale { continue }
            draft.copies.settle(host, all: !draft.isPart)
            r.warnings += draft.after.compactMap { $0() }
            return r
        }
        throw CommandError("The project kept being changed by someone else, so the batch could not be saved. Try again in a moment.")
    }

    private func steps(_ list: [JSON], _ call: Call, _ draft: Draft, all: Bool) throws -> CommandResult {
        var refs = References(), said: [(step: String, text: String)] = [], warnings: [String] = [], data: [JSON] = [], picture: Data?, failed = 0, changes = false, changed = 0, undoable = 0
        var project = try call.text("project").map { try projectID($0, for: call.op, draft: draft) }
        // Without one of its own each step goes on with the project of the step before, as calls do.
        let isOpen = project == nil
        for (i, j) in list.enumerated() {
            let n = i + 1, told = warnings.count
            var name = "?", r: CommandResult, tag: String?, looks = false
            do {
                var (op, args, note) = try CommandEngine.understand(j)
                (name, looks) = (op.name, op.onlyLooks)
                changes = changes || op.use == .changes && name != "analyze_media" || name == "create_project"
                if let note { warnings.append("step \(n): \(note)") }
                if ["batch", "undo", "redo", "delete_project"].contains(name) { throw CommandError("\(name) can't be part of a batch. Send it on its own.") }
                tag = args["as"]?.text
                draft.named = refs.named(in: args, op)
                args = try refs.filled(args, op)
                if op.use != .none, !Missing.project(in: args), let project { args["project"] = .string(project) }
                r = draft.trying { perform(op, args, who: call.who, draft: draft) { k, s in call.progress((Double(i) + k) / Double(list.count), "\(n)/\(list.count) \(s)") } }
                if op.name == "create_project" || isOpen, let id = r.project { project = id }
            } catch { r = CommandResult(ok: false, Show.error(error)) }
            // Undo takes back all steps. What this one added goes alone when it is deleted.
            if list.count > 1, Echo.making.contains(name), let made = r.data["clips"]?.strings, !made.isEmpty {
                let away = Show.call("delete_clips", ["clip": .string(made.joined(separator: ", "))])
                func alone(_ s: String) -> String { ["undo, then ", "undo, and ", "undo keeps "].reduce(s) { $0.replacingOccurrences(of: $1, with: $1.replacingOccurrences(of: "undo", with: away)) } }
                r.message = alone(r.message); r.warnings = r.warnings.map(alone)
            }
            warnings += r.warnings.map { "step \(n): \($0)" }
            if !r.ok {
                failed += 1
                // (The other steps are taken back, and with them all that was said of them.)
                if all { return CommandResult(ok: false, "Step \(n) (\(r.by ?? name)) failed: \(r.message)\nNothing was changed. Correct that step and send the whole batch again.", project: draft.isNew(project) ? nil : project, data: .object(["failed": .num(n)].merging(r.data.object?.filter { ["projects", "called"].contains($0.key) } ?? [:]) { $1 }), warnings: warnings.dropFirst(told).filter { w in draft.lasting(project).map { Call.strange(w, to: $0).isEmpty } ?? true }) }
            }
            // (That a project was made is nothing undo takes back.)
            if r.changed == true { changed += 1; undoable += name != "create_project" || r.data["changed"] != nil ? 1 : 0 }
            refs.add(r, step: n, tag: tag)
            picture = r.picture ?? picture
            // (What comes next is in the batch already, and what was looked for is why it was sent.)
            let text = n < list.count ? CommandEngine.withoutNext(r.message) : r.message
            said.append(("\(n). \(r.ok ? "" : "FAILED ")\(r.by ?? name): ", looks ? text : CommandEngine.short(text)))
            data.append(r.ok ? r.data : ["error": .string(r.message)])
            call.progress(Double(n) / Double(list.count), "\(n) of \(list.count): \(name)")
        }
        let filled = draft.filled
        if !filled.isEmpty { warnings.removeAll { w in filled.contains(where: w.hasSuffix) } }
        if call.draft == nil { warnings += draft.unmask() + draft.told }
        warnings += Read.joined(draft.barsLeft(project)) + draft.waiting + draft.left + draft.loneLeft(project)
        let done = list.count - failed
        // (A later step can have taken away what an earlier one offers a call for.)
        if let known = draft.known(project) {
            func live(_ s: String) -> String { CommandEngine.without(s) { $0.range(of: "[a-z] \\{\"", options: .regularExpression) != nil && !Call.strange($0, to: known).isEmpty } }
            said = said.map { ($0.step, live($0.text)) }
            warnings = warnings.map(live).filter { $0.range(of: "^(step \\d+:)?$", options: .regularExpression) == nil }
        }
        // Undo takes back all of it, so what one step alone could be put right with isn't said.
        if undoable > 1 {
            said = said.map { ($0.step, CommandEngine.withoutUndo($0.text)) }
            warnings = warnings.map(CommandEngine.withoutUndo).filter { $0.range(of: "^(step \\d+:)?$", options: .regularExpression) == nil }
        }
        let places = changed > 0 && call.draft == nil ? draft.undoable : [], saved = changed > 0 && (call.draft != nil || !places.isEmpty)
        // (The person watching reads the first line of it.)
        let head = (try call.text("label").map { "“\($0)”: " } ?? "") + (failed > 0 ? "\(done) of \(list.count) steps done; \(failed) failed and changed nothing:"
            : changes && changed == 0 ? "Nothing was changed by \(list.count == 1 ? "this step" : "these \(list.count) steps"):" : "\(Read.count(list.count, "step")) done\(saved ? ", saved as one change\(places.count > 1 ? " in each project (\(places.joined(separator: ", ")))" : "")" : ""):")
        // (A step that turned out to be several is still one.)
        if call.draft != nil { warnings = warnings.map { $0.replacingOccurrences(of: "^step \\d+: ", with: "", options: .regularExpression) } }
        var r = CommandResult(ok: done > 0, call.draft != nil ? said.map(\.text).joined(separator: " ") : head + "\n" + said.map { $0.step + $0.text }.joined(separator: "\n"), project: call.draft == nil ? draft.about(project) : project, data: .object(["steps": .array(data)].merging(places.count > 1 ? ["undo": .list(places)] : [:]) { a, _ in a }), warnings: warnings, picture: picture)
        r.changed = changed > 0 && (call.draft != nil || draft.isChanged)
        return r
    }

    /// A text in its sentences and lines. Names and calls stay whole, whatever is in them.
    static func sentences(_ s: String) -> [String] {
        var out = [""], named = false, depth = 0, quoted = false, last: Character = " "
        for c in s {
            out[out.count - 1].append(c)
            if quoted { quoted = c != "\"" || last == "\\" } else if named { named = c != "”" } else if depth > 0 {
                if c == "\"" { quoted = true } else if c == "{" { depth += 1 } else if c == "}" { depth -= 1 }
            } else if c == "“" { named = true } else if c == "{" { depth = 1 } else if c.isNewline || c == " " && last == "." { out.append("") }
            last = c == "\\" && last == "\\" ? " " : c
        }
        return out
    }

    /// A long answer up to where a sentence or a line ends. (Cut anywhere, the calls in it ended in the middle.)
    static func short(_ s: String) -> String {
        guard s.count > 420 else { return s }
        var out = ""
        for x in sentences(s) { if !out.isEmpty, out.count + x.count > 417 { break }; out += x }
        return out.count < s.count ? out.trimmingCharacters(in: .whitespacesAndNewlines) + " …" : s
    }

    /// Without what comes next.
    static func withoutNext(_ s: String) -> String {
        let all = sentences(s)
        guard let i = all.firstIndex(where: { x in ["Next: ", "Not on the timeline yet: ", "Put something on its timeline now: "].contains(where: x.hasPrefix) }), i > 0 else { return s }
        return all[..<i].joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What went wrong in a batch that was made of one call: who sent that knows of no steps.
    private static func withoutSteps(_ s: String) -> String {
        s.replacingOccurrences(of: "^Step \\d+ \\(\\w+\\) failed: |\\nNothing was changed\\. Correct that step and send the whole batch again\\.$", with: "", options: .regularExpression)
    }

    /// A call that left everything as it was has nothing to undo: that would take back what came before it.
    private static func settle(_ r: inout CommandResult, _ op: Op) {
        guard r.ok, r.changed == false, op.use == .changes, !["undo", "redo"].contains(op.name) else { return }
        r.warnings = r.warnings.map(withoutUndo).filter { !$0.isEmpty }
        // (What it says is so, and was so before. Read as done just now, undo took back something else. A `style` without a clip only tells what fits.)
        if !["Nothing", "No ", "There is nothing", "That is done"].contains(where: r.message.hasPrefix), !r.message.contains("Nothing was changed"), !["analyze_media", "versions", "import_media", "relink_media"].contains(op.name) { r.message = still + (r.message.hasPrefix("The title ") ? "t" + r.message.dropFirst() : r.message) }
    }

    static let still = "Nothing to change, it is like that already: "

    /// Without “If only c3 was meant: undo, then set {…}.”
    private static func withoutUndo(_ s: String) -> String {
        guard s.contains("undo") else { return s }
        return without(s) { x in ["undo, then", "undo, and"].contains(where: x.contains) }
    }

    /// Without some of its sentences. Which step it is about stays.
    private static func without(_ s: String, _ isGone: (String) -> Bool) -> String {
        let step = s.range(of: #"^step \d+: "#, options: .regularExpression).map { String(s[$0]) } ?? "", all = sentences(String(s.dropFirst(step.count))), left = all.filter { !isGone($0) }
        return left.count == all.count ? s : (step + left.joined()).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What the steps of a batch made, for the ones after them: "$1.clip", "$title.clip", or just "title" where a clip is asked for.
struct References {
    private var made: [String: JSON] = [:]

    mutating func add(_ r: CommandResult, step: Int, tag: String?) {
        guard r.ok else { return }
        var d = r.data.object ?? [:]
        if let p = r.project { d["project"] = .string(p) }
        made[String(step)] = .object(d)
        made["last"] = .object(d)
        if let tag { made[tag.hasPrefix("$") ? String(tag.dropFirst()) : tag] = .object(d) }
    }

    /// All clips of the steps that a call names: “$1” is the main line of the title that was made there, and all of it where a title is one thing.
    func named(in args: [String: JSON], _ op: Op) -> Set<ID> {
        let said = args.filter { k, _ in Finder.isClip(k) || op.arg(k).map { [.clip, .clips].contains($0.kind) } ?? false }.values.flatMap { $0.strings ?? [] }
        // (“3” alone is a clip and no step.)
        return Set(said.filter { Int($0) == nil }.flatMap { w -> [ID] in
            let n = w.drop { $0 == "$" }
            return made[String(n.hasSuffix(".clip") ? n.dropLast(5) : n)]?["clips"]?.strings ?? []
        })
    }

    /// Words that are shown to people are left as they are: "$5" in a title is a price.
    private static let plain: Set<String> = ["text", "texts", "name", "notes", "fields", "label", "srt", "shader", "expression", "about"]
    /// What such words are sent as besides.
    private static let said = Adding.first.union(Adding.second).union(["content", "words", "caption", "title", "titles", "subtitles", "message", "string", "quote", "line", "lines", "sentence", "word", "body", "newtext", "newname", "newtitle", "comment"])

    /// - Parameter orClip: Nothing else says which clip is meant, and {"title": "$1"} does.
    private func isShown(_ k: String, _ v: JSON, in o: [String: JSON], orClip: Bool = false) -> Bool {
        let k = Easing.key(k)
        if References.plain.contains(k) { return true }
        // {"property": "text", "value": "$5"}
        guard References.said.contains(k) || ["value", "to", "new", "newvalue"].contains(k) && o.contains(where: { ["property", "prop", "attribute", "setting", "key"].contains(Easing.key($0.key)) && References.said.union(References.plain).contains(Easing.key($0.value.text ?? "")) }) else { return false }
        // (“$intro” and “$1.clip” are no prices.)
        func isStep(_ s: String) -> Bool { made.keys.contains { n in s == "$\(n)" && (orClip || Int(n) == nil) || s.hasPrefix("$\(n).") && !s.contains(" ") && s.dropFirst(n.count + 2).first?.isLetter == true } }
        return v.text.map { !isStep($0) } ?? v.array?.allSatisfy { $0.text != nil } ?? false
    }

    func filled(_ args: [String: JSON], _ op: Op) throws -> [String: JSON] {
        var out: [String: JSON] = [:]
        func isClip(_ a: Arg?) -> Bool { a?.kind == .clip || a?.kind == .clips }
        let isOpen = !Echo.making.contains(op.name) && op.args.contains(where: isClip) && !args.keys.contains { isClip(op.arg($0)) || Finder.isClip($0) }
        for (k, v) in args where k != "as" {
            let a = op.arg(k), isSet = op.name == "set"
            // (The new words of “replace_text” come under names that stand for clips elsewhere, and which clip gets them only “title” and “caption” can say.)
            if isShown(isSet && ["with", "replace", "replacewith", "replacement"].contains(Easing.key(k)) ? "content" : a?.name ?? k, v, in: args, orClip: isOpen && (!isSet || ["title", "caption"].contains(Easing.key(k)))) { out[k] = v; continue }
            // (The text of a file with captions, or a list. In [0, 1.8, "$5 off"] the words are the last.)
            if a?.name == "captions" {
                if let l = Call.unpacked(v).array { out[k] = .array(try l.map { c in try c.array.map { .array(try $0.dropLast().map(fill) + $0.suffix(1)) } ?? fill(c) }); continue }
                if let s = v.text, k == "text" || s.contains(where: \.isWhitespace) { out[k] = v; continue }
            }
            // (“last” is the clip that was made last, as it is outside of a batch. What the step before was about is "$last".)
            if let a, [.clip, .clips, .media].contains(a.kind), let s = v.text, let m = made[s], Int(s) == nil {
                let its: JSON? = s != "last" ? main(m) : a.kind == .media ? m.first("media", "file") : Optional<JSON>.none
                out[k] = its ?? v
                continue
            }
            out[k] = try fill(v)
        }
        return out
    }

    private func fill(_ v: JSON) throws -> JSON {
        switch v {
        case .array(let a): return .array(try a.map(fill))
        case .object(let o): return .object(Dictionary(uniqueKeysWithValues: try o.map { ($0, isShown($0, $1, in: o) ? $1 : try fill($1)) }))
        case .string(let s) where s.contains("$"):
            let u = Call.unpacked(v)
            return try u.text == nil ? fill(u) : fill(s)
        default: return v
        }
    }

    private func fill(_ s: String) throws -> JSON {
        // Files are called “A$AP” and “$1 party”.
        if ["/", "~/", "file:"].contains(where: s.hasPrefix) { return .string(s) }
        var out = "", rest = Substring(s)
        while let i = rest.firstIndex(of: "$") {
            out += rest[..<i]
            rest = rest[rest.index(after: i)...]
            let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
            // (Nothing that a step made is called “$5.99” or “$1,000”.)
            guard !name.isEmpty, rest.range(of: #"^\d+[.,]\d"#, options: .regularExpression) == nil else { out += "$"; continue }
            guard var at = made[name] else {
                // “like $100 bills” are words. What should be a step stands at the beginning, alone or with a part of it.
                guard out.isEmpty, rest.count == name.count || ".,".contains(rest.dropFirst(name.count).prefix(1)) else { out += "$"; continue }
                throw CommandError("“$\(name)” doesn't stand for anything yet. Steps are $1, $2… in their order (up to $\(made.keys.compactMap(Int.init).max() ?? 0) here), or $name for a step with \"as\": \"name\".")
            }
            rest = rest.dropFirst(name.count)
            var used = false
            while rest.first == "." {
                let part = String(rest.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                let next = Int(part).flatMap { n in at.array.flatMap { $0.indices.contains(n) ? $0[n] : nil } } ?? at[part]
                guard let next else { break }
                at = next
                used = true
                rest = rest.dropFirst(part.count + 1)
            }
            let v = used ? at : main(at) ?? .null
            if out.isEmpty, rest.isEmpty { return v }
            out += v.text ?? v.strings?.joined(separator: ", ") ?? ""
        }
        return .string(out + rest)
    }

    /// The thing a step made, when none of its results is named.
    private func main(_ d: JSON) -> JSON? { d.first("clip", "clips", "media", "effect", "mask", "marker", "file", "project") }
}
