import Foundation
import VFXCore

/// A command while it runs: what it was given, the project it works on, and what there is to say about it.
/// Arguments are read leniently, and nothing is dropped in silence: what isn't understood or used ends up in the warnings.
final class Call {
    let op: Op
    let engine: CommandEngine
    let who: String
    /// Inside a batch: changes collect here and are kept all at once.
    let draft: Draft?
    let progress: @Sendable (Double, String) -> Void

    private var given: [String: JSON] = [:]
    private var used: Set<String> = []
    /// What no argument is called: properties of the clip for some commands, mistakes for others.
    private var rest: [String: JSON] = [:]
    private(set) var warnings: [String] = []
    /// The project as it was named, and the one that turned out to be.
    private var ref: String?
    private(set) var found: ID?

    init(_ op: Op, _ command: [String: JSON], engine: CommandEngine, who: String, draft: Draft? = nil, progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) throws {
        self.op = op; self.engine = engine; self.who = who; self.draft = draft; self.progress = progress
        var flat: [String: JSON] = [:]
        for (k, v) in command {
            // Some models put the arguments in a box of their own.
            if ["args", "arguments", "params", "parameters", "input", "kwargs"].contains(Easing.key(k)), op.arg(k) == nil, let o = Call.unpacked(v).object { flat.merge(o) { a, _ in a } } else { flat[k] = v }
        }
        for (k, v) in flat.sorted(by: { $0.key < $1.key }) {
            let key = Easing.key(k)
            if ["op", "command", "tool", "as", "who", "agent"].contains(key), op.arg(k) == nil { continue }
            if v == .null || v == .string("null") { continue }
            if op.use != .none, ["project", "projectid", "projectname"].contains(key) { ref = v.text?.trimmingCharacters(in: .whitespaces); continue }
            guard let a = op.arg(k) else { rest[k] = v; continue }
            // Many models fill in every argument, empty where they have nothing to say.
            if v == .string(""), !["text", "expression", "notes"].contains(a.name) { continue }
            let value = [.list, .object, .files, .clips, .value, .media].contains(a.kind) ? Call.unpacked(v) : v
            if given[a.name] != nil, Easing.key(k) != Easing.key(a.name) { warn("“\(k)” means the same as “\(a.name)”, which was given too, so it was ignored.") } else { given[a.name] = value }
        }
        let missing = op.args.filter { $0.required && given[$0.name] == nil }
        if !missing.isEmpty {
            let odd = rest.isEmpty ? "" : " It doesn't know \(Read.list(rest.keys.sorted().map { "“\($0)”" }))."
            throw CommandError("\(op.name) needs \(missing.map { "“\($0.name)” (\($0.help))" }.joined(separator: " and ")).\(odd) Example: \(op.exampleJSON)")
        }
    }

    /// JSON that arrived as text: "[1, 2]" is a list all the same.
    static func unpacked(_ j: JSON) -> JSON {
        guard case .string(let s) = j else { return j }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (t.hasPrefix("{") && t.hasSuffix("}")) || (t.hasPrefix("[") && t.hasSuffix("]")), let v = try? JSON.parse(t) else { return j }
        return v
    }

    func warn(_ s: String) { if !warnings.contains(s) { warnings.append(s) } }

    // MARK: Arguments

    func has(_ name: String) -> Bool { given[name] != nil }

    /// The argument as it came. Reading it counts as using it.
    subscript(_ name: String) -> JSON? { used.insert(name); return given[name] }

    func text(_ name: String) throws -> String? {
        guard let j = self[name] else { return nil }
        guard let s = j.text else { throw CommandError("“\(name)” should be text. Example: \(op.exampleJSON)") }
        return s
    }

    func number(_ name: String) throws -> Double? {
        guard let j = self[name] else { return nil }
        guard let n = Read.number(j) else { throw CommandError("“\(name)” should be a number, not \(Read.quoted(j)).") }
        return n.value
    }

    /// 50, "50%" and "0.5x" are all half.
    func percent(_ name: String) throws -> Double? {
        guard let j = self[name] else { return nil }
        guard let n = Read.number(j) else { throw CommandError("“\(name)” should be a number of percent, not \(Read.quoted(j)).") }
        return n.unit == "x" ? n.value * 100 : n.value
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

    /// Goes on as if an argument hadn't been given.
    func forget(_ name: String) { given[name] = nil }

    /// What was given beyond the arguments; the caller deals with it.
    func takeRest() -> [(name: String, value: JSON)] {
        defer { rest = [:] }
        return rest.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// Notes about what the command didn't do anything with. Called when it is done.
    func settle() {
        for k in rest.keys.sorted() {
            let near = Slug.nearest(k, in: op.args.map(\.name))
            warn("\(op.name) doesn't take “\(k)”, so it was ignored.\(near.map { " Did you mean “\($0)”?" } ?? "")\(op.args.isEmpty ? "" : " It takes: \(op.args.map(\.name).joined(separator: ", ")).")")
        }
        let idle = given.keys.filter { !used.contains($0) }.sorted()
        if !idle.isEmpty { warn("\(idle.map { "“\($0)”" }.joined(separator: ", ")) had no effect here.") }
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
        if let draft { return try draft.edit(id, engine.host, change) }
        _ = open
        let before = warnings
        return try engine.host.edit(id, who: who) { p in
            warnings = before
            return try change(&p)
        }
    }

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

/// The changes of a batch, made on copies of the projects and kept all at once.
final class Draft {
    private struct Entry { let base: Project?; var now: Project; var what: [String] = [] }
    private var entries: [ID: Entry] = [:]
    private var made: [ID] = []
    /// Things that can't be taken back (exports), for after the changes are safe.
    private(set) var after: [() -> Void] = []

    func afterwards(_ work: @escaping () -> Void) { after.append(work) }

    /// Clips that left bars in the frame when they were added.
    var bars: [(comp: ID, clip: ID)] = []

    /// Notes about them, if no later step changed that.
    func barsLeft(_ id: ID?) -> [String] {
        guard let p = id.flatMap({ entries[$0]?.now }) else { return [] }
        return bars.compactMap { b in
            guard let c = p.comp(b.comp), let k = c.clip(b.clip), let m = p.item(k.media), !c.clips.contains(where: { $0.link != nil && $0.link == k.link && $0.id != k.id && $0.fit == .fill }) else { return nil }
            return Adding.barsNote(k, m, c)
        }
    }

    func has(_ id: ID) -> Bool { entries[id] != nil }
    /// Projects the batch made itself, the newest last; nobody else can see them yet.
    var new: [Project] { made.compactMap { entries[$0]?.now } }
    func isNew(_ id: ID?) -> Bool { id.map(made.contains) ?? false }

    func add(_ p: Project) { entries[p.id] = Entry(base: nil, now: p); made.append(p.id) }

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

    /// The same project apart from its diary.
    private static func same(_ a: Project, _ b: Project) -> Bool {
        var x = a
        x.log = b.log
        x.modified = b.modified
        return x == b
    }

    /// Keeps everything, or throws `Stale` when it has to be worked out again.
    func commit(_ host: CommandHost, who: String, name: String?) throws {
        let changed = entries.filter { $0.value.base != $0.value.now }.sorted { $0.key < $1.key }
        for (id, e) in changed { if let base = e.base, Draft.same(try host.load(id), base) == false { throw Stale() } }
        var kept: [ID] = []
        for (id, e) in changed {
            guard let base = e.base else { try host.create(e.now, who: who); kept.append(id); continue }
            let label = name ?? (e.what.count == 1 ? e.what[0] : "\(e.what.count) changes: " + e.what.prefix(4).joined(separator: ", ") + (e.what.count > 4 ? "…" : ""))
            do {
                try host.edit(id, who: who) { p in
                    guard Draft.same(p, base) else { throw Stale() }
                    let log = p.log, modified = p.modified
                    p = e.now
                    p.log = log
                    p.modified = modified
                    return ((), label)
                }
            } catch is Stale where !kept.isEmpty {
                throw CommandError("“\(id)” was changed by someone else at the same moment, so its part of the batch wasn't kept. The changes to \(Read.list(kept)) were.")
            }
            kept.append(id)
        }
    }
}
