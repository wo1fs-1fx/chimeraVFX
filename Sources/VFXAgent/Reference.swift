import Foundation
import VFXCore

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
        return EffectRegistry.shared.all.first { Easing.key($0.id) == k || Easing.key($0.name) == k }.map(Library.describe)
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
            case .files, .media: out[k] = each(v) { whole($0, always: false) }
            case .value where op.name == "add_captions": out[k] = v.text.map { .string(whole($0, always: false)) } ?? v
            case .list where op.name == "batch": out[k] = .array((v.array ?? []).map { x in x.object.map { .object(absolute($0, from: folder)) } ?? x })
            default: break
            }
        }
        return out
    }

    /// docs/AGENTS.md: the guide, and every command.
    public static func document() -> String { Guide.document }
}
