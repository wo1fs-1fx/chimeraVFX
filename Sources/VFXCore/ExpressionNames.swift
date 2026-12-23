import Foundation

extension Timeline {
    /// `layer("Card")`, with the composition it is asked of where that is named: `comp("Main").layer("Card")`.
    private static let layers = try! NSRegularExpression(pattern: #"(?:\bcomp\(\s*(["'`])((?:\\.|[^\\])*?)\1\s*\)\s*\.\s*)?\blayer\(\s*(["'`])((?:\\.|[^\\])*?)\3"#)

    /// Expressions know clips by their names. When one is called something else, by hand or because its words changed, or another one takes its name,
    /// what reads it goes on reading it.
    public static func namesFollow(from old: Project, to p: inout Project) {
        /// The clip a name means: ids come first, and of two with one name it is the first.
        func meaning(in c: Comp) -> (String) -> ID? {
            let ids = Set(c.clips.map(\.id)), names = Dictionary(c.clips.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
            return { ids.contains($0) ? $0 : names[$0] }
        }
        // The names that don't mean the same clip any more, in each composition, and what to write for it now.
        var new: [ID: [String: String]] = [:]
        for o in old.comps {
            guard let c = p.comp(o.id), c.clips.map(\.name) != o.clips.map(\.name) else { continue }
            let was = meaning(in: o), now = meaning(in: c), names = Dictionary(c.clips.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            for k in o.clips where was(k.name) == k.id && now(k.name) != k.id {
                if let n = names[k.id] { new[o.id, default: [:]][k.name] = !n.isEmpty && now(n) == k.id ? n : k.id }
            }
        }
        guard !new.isEmpty else { return }
        let comps = p.comps
        for i in comps.indices {
            for j in comps[i].clips.indices {
                p.comps[i].clips[j].eachProp { _, q in q.expression = q.expression.map { code in
                    let all = code as NSString, out = NSMutableString(string: code)
                    func name(_ r: NSRange) -> String? { r.location == NSNotFound ? nil : all.substring(with: r).replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression) }
                    for m in layers.matches(in: code, range: NSRange(location: 0, length: all.length)).reversed() {
                        let place = name(m.range(at: 2)).map { n in comps.first { $0.id == n || $0.name == n }?.id } ?? comps[i].id
                        guard let place, let n = name(m.range(at: 4)).flatMap({ new[place]?[$0] }) else { continue }
                        let mark = all.substring(with: m.range(at: 3))
                        out.replaceCharacters(in: m.range(at: 4), with: n.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: mark, with: "\\" + mark))
                    }
                    return out as String
                } }
            }
        }
    }
}
