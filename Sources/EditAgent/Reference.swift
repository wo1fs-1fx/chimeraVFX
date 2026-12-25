import EditCore
import EditRender
import Foundation

/// Help and documents made from the op table, and other things the command line needs from it.
public enum Reference {
    /// All commands by group, one line each.
    public static func overview() -> String { Op.Group.allCases.map { Op.overview($0) }.joined(separator: "\n") }

    /// Help for a command, a group or an effect, with an example for the shell or as JSON; nil when there is none of that name.
    public static func help(_ s: String, line: Bool = true) -> String? {
        let k = Easing.key(s), o = Op.find(s)
        // "motion" is the whole group, though one command answers to it too.
        if let g = Op.Group.allCases.first(where: { $0.rawValue == k || Easing.key($0.name) == k }), o.map({ Easing.key($0.name) != k }) ?? true { return Op.overview(g) }
        if let o { return o.help(line: line) }
        _ = CommandEngine.library
        // Only by its name: "vhs" is an effect, but help for "speed up" isn't help for some effect that has to do with it.
        if let d = EffectRegistry.shared.all.first(where: { Easing.key($0.id) == k || Easing.key($0.name) == k }) { return Library.describe(d) }
        // What a command is called elsewhere works, so there is help for it as well.
        return Habits.op(s).map { "“\(s)” is called \($0.name) here.\n\($0.help(line: line))" }
    }

    /// Commands from a file: JSON, or one command on each line.
    public static func commands(_ d: Data) throws -> JSON {
        do { return try JSON.parse(d) } catch {
            let lines = String(decoding: d, as: UTF8.self).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("//") && !$0.hasPrefix("#") }
            guard lines.count > 1 else { throw CommandError("That isn't JSON: \(Show.error(error))") }
            return .array(try lines.map { l in try l.hasPrefix("{") ? JSON.parse(l) : .object(Line.command(Line.split(l), isProject: { _ in false })) })
        }
    }

    /// Makes paths whole, as seen from a folder: the app that gets the command stands somewhere else.
    public static func absolute(_ c: [String: JSON], from folder: String) -> [String: JSON] {
        guard let name = c.first(where: { ["op", "command", "tool"].contains($0.key) })?.value.text, let op = Op.find(name) ?? Habits.op(name) else { return c }
        var out = c
        func whole(_ s: String, always: Bool) -> String {
            if s.hasPrefix("/") || s.isEmpty || s.contains("\n") || s.count > 1000 { return s }
            if s.hasPrefix("~") { return (s as NSString).expandingTildeInPath }
            let full = URL(fileURLWithPath: s, relativeTo: URL(fileURLWithPath: folder, isDirectory: true)).standardizedFileURL.path
            return always || FileManager.default.fileExists(atPath: full) ? full : s
        }
        func each(_ v: JSON, _ f: (String) -> String) -> JSON {
            switch v {
            case .string(let s): return .string(f(s))
            case .array(let a): return .array(a.map { each($0, f) })
            default: return v
            }
        }
        for (k, v) in c {
            guard let a = op.arg(k) ?? op.meant(k, given: [:]) else { continue }
            switch a.kind {
            case .file: out[k] = each(v) { whole($0, always: true) }
            case .files: out[k] = each(v) { whole($0, always: false) }
            // Where there is a folder “Music”, “music” can still mean the songs of the project: by the “/./” one sees that it was only a word (see `Finder.meant`).
            case .media: out[k] = each(v) { s in
                let w = whole(s, always: false)
                return w == s || s.contains("/") || s.hasPrefix("~") || MediaProbe.kind(ending: (s as NSString).pathExtension) != nil ? w : "\(folder)/./\(s)"
            }
            case .value where op.name == "add_captions": out[k] = v.text.map { .string(whole($0, always: false)) } ?? v
            case .list where op.name == "batch": out[k] = .array((v.array ?? []).map { x in x.object.map { .object(absolute($0, from: folder)) } ?? x })
            default: break
            }
        }
        return out
    }

    /// What the last of these words can become, for the TAB key, with a few words about each. The first word is the command.
    public static func completions(_ words: [String], projects: [(id: String, name: String)] = []) -> [(word: String, about: String)] {
        let w = words.last ?? "", all = Op.all.map { (word: $0.name, about: gist($0.about)) }
        func begins(_ list: [(word: String, about: String)]) -> [(word: String, about: String)] { list.filter { $0.word.lowercased().hasPrefix(w.lowercased()) } }
        guard words.count > 1, let first = words.first else {
            return begins(all + [("apply", "Runs a file with commands as one step"), ("mcp", "The server for AI agents"), ("serve", "The web API without the app"), ("chimera", "Makes this a head of Chimera: add, remove"), ("completion", "This help with the TAB key, for zsh")]).sorted { $0.word < $1.word }
        }
        if first == "help" { return begins(all) }
        guard let op = Op.find(first) else { return [] }
        if let eq = w.firstIndex(of: "=") {
            let name = String(w[..<eq])
            var list: [(word: String, about: String)] = []
            if name == "project" { list = projects.map { ($0.id, $0.name) } } else if case .choice(let c)? = op.arg(name)?.kind { list = c.map { ($0, "") } } else { list = library(op.arg(name)?.name ?? name, op) }
            return begins(list.map { (name + "=" + $0.word, $0.about) })
        }
        let given = Set(words.dropFirst().dropLast().compactMap { w in w.firstIndex(of: "=").map { String(w[..<$0]) } })
        let args = op.args.filter { !given.contains($0.name) }.sorted { $0.required && !$1.required }.map { (word: $0.name + "=", about: gist($0.help)) }
        return begins((op.use != .none && words.count == 2 ? projects.map { (word: $0.id, about: $0.name) } : []) + args)
    }

    /// Names out of the library that an argument takes.
    private static func library(_ name: String, _ op: Op) -> [(word: String, about: String)] {
        _ = CommandEngine.library
        func effects(_ k: EffectDef.Kind) -> [(word: String, about: String)] { EffectRegistry.shared.all.filter { $0.kind == k }.map { ($0.id, $0.name) } }
        switch name {
        case "effect": return effects(.filter) + effects(.audio)
        case "generator": return effects(.generator)
        case "transition": return effects(.transition)
        case "motion": return PresetRegistry.shared.motions.map { ($0.name, "") }
        case "title" where op.name == "add_title": return PresetRegistry.shared.titles.map { ($0.name, "") }
        case "look": return LookStore.shared.all.map { ($0.name, "") }
        default: return []
        }
    }

    /// The first thing it says, for one line.
    private static func gist(_ s: String) -> String { s.components(separatedBy: CharacterSet(charactersIn: ".:;(")).first?.trimmingCharacters(in: .whitespaces) ?? s }

    /// AGENTS.md: the guide, and every command.
    public static func document() -> String { Guide.document }
}
