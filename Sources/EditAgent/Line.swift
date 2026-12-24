import EditCore
import Foundation

/// Commands written as words: `add_text trip text="Hello" start=2 --size 120`.
public enum Line {
    /// Words of a line, as a shell would split them.
    static func split(_ s: String) -> [String] {
        var out: [String] = [], word = "", open: Character?, any = false, escaped = false
        for ch in s {
            if escaped { word.append(open == "\"" && ch != "\"" && ch != "\\" ? "\\\(ch)" : String(ch)); escaped = false; continue }
            if ch == "\\", open != "'" { escaped = true; any = true; continue }
            if let q = open { if ch == q { open = nil } else { word.append(ch) }; continue }
            if ch == "\"" || ch == "'" { open = ch; any = true; continue }
            if ch.isWhitespace { if any || !word.isEmpty { out.append(word) }; word = ""; any = false } else { word.append(ch) }
        }
        if any || !word.isEmpty { out.append(word) }
        return out
    }

    /// A command from its words. Words without a name fill the project and then the arguments that usually matter.
    /// `project` is used when none is named.
    public static func command(_ words: [String], project: String? = nil, isProject known: ((String) -> Bool)? = nil) throws -> [String: JSON] {
        let isProject = known ?? { Read.number(.string($0)) == nil }
        guard let name = words.first else { throw CommandError("Say what to do: chimeraedit <command> …") }
        guard let op = Op.find(name) ?? Habits.op(name) else { throw CommandError(CommandEngine.unknown(name)) }
        var o: [String: JSON] = [:], free: [String] = [], i = 1
        func put(_ key: String, _ v: JSON) {
            // set.scale=120 → {"set": {"scale": 120}}
            if let dot = key.firstIndex(of: "."), let a = op.arg(String(key[..<dot])), a.kind == .object {
                var inner = o[a.name]?.object ?? [:]
                inner[String(key[key.index(after: dot)...])] = v
                o[a.name] = .object(inner)
            } else if let old = o[key] { o[key] = .array((old.array ?? [old]) + [v]) } else { o[key] = v }
        }
        while i < words.count {
            let w = words[i]
            i += 1
            if w.hasPrefix("--"), w.count > 2 {
                let body = String(w.dropFirst(2))
                if let eq = body.firstIndex(of: "=") { put(String(body[..<eq]), value(String(body[body.index(after: eq)...]))); continue }
                let flag = op.arg(body)?.kind == .flag
                if i < words.count, !words[i].hasPrefix("--"), !flag || JSON.string(words[i]).bool != nil { put(body, value(words[i])); i += 1 } else { put(body, true) }
            } else if let eq = w.firstIndex(of: "="), eq > w.startIndex, w[..<eq].allSatisfy({ $0.isLetter || $0.isNumber || "_-.".contains($0) }), w[w.startIndex].isLetter {
                put(String(w[..<eq]), value(String(w[w.index(after: eq)...])))
            } else if w.hasPrefix("{"), let all = value(w).object {
                // add_clip '{"project": "trip", "media": "beach.mp4"}': the arguments as an agent has them.
                for (k, v) in all { put(k, v) }
            } else { free.append(w) }
        }
        if op.use != .none, o["project"] == nil {
            let open = op.order.filter { o[$0] == nil }, many = open.last.flatMap(op.arg).map { $0.kind == .files || $0.kind == .clips } ?? false
            // A word too many can only be the project, even one that isn't there: then the answer says which are. Where a project has to be
            // named it comes first, unless the only word is something the command can't do without.
            // (A path is a file: no project is named like that.)
            let path = free.first.map { ($0.contains("/") || $0.hasPrefix("~")) && !$0.hasSuffix(".json") } ?? false
            let extra = path ? false : project == nil && op.use == .changes ? free.count > 1 || !(open.first.flatMap(op.arg)?.required ?? false) : !many && free.count > open.count
            if !free.isEmpty, isProject(free[0]) || extra { o["project"] = .string(free.removeFirst()) } else if let project { o["project"] = .string(project) }
        }
        for a in op.order where o[a] == nil && !free.isEmpty {
            // The last one takes everything that is left when it is a list or words.
            let last = a == op.order.last, kind = op.arg(a)?.kind
            if last, kind == .files || kind == .clips { o[a] = .list(together(free)); free = [] }
            else if last, kind == .text, free.count > 1 { o[a] = .string(free.joined(separator: " ")); free = [] }
            else { o[a] = value(free.removeFirst()) }
        }
        if !free.isEmpty {
            throw CommandError("“\(free[0])” has no name. Write arguments as name=value: \(op.args.map(\.name).joined(separator: ", ")).\nExample: \(op.exampleLine)")
        }
        o["op"] = .string(op.name == "list_effects" || Op.find(name) == nil ? name : op.name)
        return o
    }

    /// "lane 2" without quotes is still one thing.
    private static func together(_ words: [String]) -> [String] {
        var out: [String] = []
        for w in words where words.count < 3 || w.lowercased() != "and" { if let l = out.last, ["lane", "track", "layer"].contains(l.lowercased()), Int(w) != nil { out[out.count - 1] = "\(l) \(w)" } else { out.append(w) } }
        return out
    }

    /// Lists and objects are read as JSON; everything else stays text, which every argument understands.
    private static func value(_ s: String) -> JSON { Call.unpacked(.string(s)) }
}
