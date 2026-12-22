import Foundation
import VFXCore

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
    public static func command(_ words: [String], project: String? = nil, isProject: (String) -> Bool = { _ in true }) throws -> [String: JSON] {
        guard let name = words.first else { throw CommandError("Say what to do: chimeravfx <command> …") }
        guard let op = Op.find(name) else { throw CommandError(CommandEngine.unknown(name)) }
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
            } else { free.append(w) }
        }
        if op.use != .none, o["project"] == nil {
            if let project, free.isEmpty || !isProject(free[0]) { o["project"] = .string(project) } else if !free.isEmpty, op.use == .changes || isProject(free[0]) { o["project"] = .string(free.removeFirst()) }
        }
        for a in op.order where o[a] == nil && !free.isEmpty {
            // The last one takes everything that is left when it is a list.
            if a == op.order.last, let k = op.arg(a)?.kind, k == .files || k == .clips { o[a] = .list(free); free = [] } else { o[a] = value(free.removeFirst()) }
        }
        if !free.isEmpty {
            throw CommandError("“\(free[0])” has no name. Write arguments as name=value: \(op.args.map(\.name).joined(separator: ", ")).\nExample: \(op.exampleLine)")
        }
        o["op"] = .string(op.name)
        return o
    }

    /// Lists and objects are read as JSON; everything else stays text, which every argument understands.
    private static func value(_ s: String) -> JSON { Call.unpacked(.string(s)) }
}
