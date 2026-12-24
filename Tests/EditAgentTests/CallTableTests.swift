@testable import EditAgent
import EditCore
import Foundation
import Testing

/// docs/tools/calls.json has broken calls and what each one means, for tests in other programs and languages. It has to be right, so all of it is
/// played here: every call on one project and its meaning on an equal one, and then the two are compared. The file says what its fields are.
@Lane2 struct CallTableTests {
    private static let table: JSON = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // “/clips” is a folder with the files that the table names, and nothing else.
        let clips = Bench.home.appendingPathComponent("clips", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
            for u in [Material.beach, Material.street, Material.song, Material.sunset, Material.tower] { try FileManager.default.linkItem(at: u, to: clips.appendingPathComponent(u.lastPathComponent)) }
            return try JSON.parse(String(contentsOf: root.appendingPathComponent("docs/tools/calls.json"), encoding: .utf8).replacingOccurrences(of: "/clips/", with: clips.path + "/"))
        } catch { Issue.record("docs/tools/calls.json can't be read: \(error)"); return .null }
    }()
    private static func list(_ name: String) -> [JSON] {
        let l = table[name]?.array ?? []
        #expect(!l.isEmpty, "“\(name)” is empty")
        return l
    }

    private typealias Answer = (text: String, bad: Bool, parts: [JSON])
    private static func call(_ c: JSON?, _ t: Talk) -> Answer { t.call(c?["name"]?.text ?? "?", c?["arguments"] ?? [:]) }

    // MARK: Projects

    /// The projects that the calls are about, each made once by its own calls.
    private static let projects: [String: [Project]] = (table["projects"]?.object ?? [:]).mapValues { p in
        let b = Bench(), t = Talk(b)
        for c in p["calls"]?.array ?? [] { let r = call(c, t); #expect(!r.bad, "\(c.string()) → \(r.text)") }
        return b.store.list().reversed().compactMap { try? b.store.load($0.id) }
    }

    private func bench(_ e: JSON) throws -> Bench {
        let b = Bench(), name = e["on"]?.text ?? "colors"
        for p in try #require(Self.projects[name], "There is no project “\(name)”") { try b.store.create(p) }
        return b
    }

    /// All there is, without what is new every time.
    private func state(_ b: Bench) throws -> JSON {
        .array(try b.store.list().map(\.id).sorted().map { id in
            var p = try b.store.load(id)
            (p.created, p.modified, p.counter, p.log) = (.distantPast, .distantPast, 0, [])
            return JSON.from(p)
        })
    }

    /// Where two states differ: “.0.comps.0.clips.5.props.opacity: 40, not 50”
    private func differences(_ a: JSON, _ b: JSON, _ at: String = "") -> [String] {
        switch (a, b) {
        case (.object(let x), .object(let y)): return Set(x.keys).union(y.keys).sorted().flatMap { differences(x[$0] ?? .null, y[$0] ?? .null, "\(at).\($0)") }
        case (.array(let x), .array(let y)) where x.count == y.count: return x.indices.flatMap { differences(x[$0], y[$0], "\(at).\($0)") }
        case (.number(let x), .number(let y)) where abs(x - y) < 1e-6: return []
        default: return a == b ? [] : ["\(at): \(a.string().prefix(300)), not \(b.string().prefix(300))"]
        }
    }

    // MARK: Calls

    /// What the table says of an answer.
    private func expect(_ e: JSON, _ r: Answer, _ what: String) {
        func words(_ k: String) -> [String] {
            let w = e[k]?.array?.compactMap(\.text) ?? []
            #expect(e[k] == nil || !w.isEmpty, "\(what): “\(k)” is a list of texts")
            return w
        }
        // A field that is written wrong would prove nothing.
        let odd = Set((e.object ?? [:]).keys).subtracting(["kind", "on", "sent", "means", "refused", "says", "saysNot", "same", "picture", "why"])
        #expect(odd.isEmpty, "\(what) has fields that nobody knows: \(odd.sorted())")
        #expect(r.bad == (e["refused"]?.bool ?? false), "\(what) → \(r.text)")
        for w in words("says") { #expect(r.text.contains(w), "\(what): “\(w)” isn't in the answer: \(r.text)") }
        for w in words("saysNot") { #expect(!r.text.contains(w), "\(what): “\(w)” is in the answer: \(r.text)") }
        if let p = e["picture"]?.bool { #expect((r.parts.count > 1) == p, "\(what) \(p ? "has no" : "has a") picture") }
    }

    /// Why a call isn't one as the tools want it, by their definitions: names, types, what is needed.
    private func faults(_ c: JSON) -> [String] {
        let name = c["name"]?.text ?? "?", args = c["arguments"]?.object ?? [:]
        guard let op = Op.find(name), op.name == name, let known = op.schema["properties"]?.object else { return ["there is no tool “\(name)”"] }
        var out = (op.schema["required"]?.strings ?? []).filter { args[$0] == nil }.map { "\(name) needs “\($0)”" }
        for (k, v) in args {
            guard let p = known[k], let type = p["type"]?.text else { out.append("\(name) has no “\(k)”"); continue }
            let fits: Bool
            switch v {
            case .null: fits = false
            case .bool: fits = type == "boolean"
            case .number(let n): fits = type == "number" || type == "integer" && n == n.rounded()
            case .string: fits = type == "string" && p["enum"]?.array?.contains(v) != false
            case .array: fits = type == "array"
            case .object: fits = type == "object"
            }
            if !fits { out.append("“\(k)” of \(name) is \(p.string()), not \(v.string())") }
        }
        for o in name == "batch" ? args["ops"]?.array ?? [] : [] {
            var a = o.object ?? [:]
            a["project"] = args["project"] ?? a["project"]
            out += faults(["name": a.removeValue(forKey: "op") ?? "?", "arguments": .object(a)])
        }
        return out
    }

    /// Plays the entries of a list. `send` hands over what was sent.
    private func play(_ name: String, _ send: (JSON, Bench) -> Answer) throws {
        for (i, e) in Self.list(name).enumerated() {
            let what = "\(name) \(i + 1), \(e["sent"]?.string() ?? "nothing")"
            let one = try bench(e), before = try state(one), r = send(e["sent"] ?? .null, one), now = try state(one)
            expect(e, r, what)
            guard let means = e["means"] else {
                #expect(e["refused"]?.bool == true, "\(what) has no meaning and isn't refused")
                #expect(now == before, "\(what) is refused and changed something: \(differences(now, before))")
                continue
            }
            let other = try bench(e), m = Self.call(means, Talk(other)), want = try state(other), wrong = faults(means), d = differences(now, want)
            #expect(!m.bad && wrong.isEmpty, "\(what) means \(means.string()): \(wrong) → \(m.text)")
            #expect(d.isEmpty, "\(what) isn't \(means.string()): \(d.joined(separator: "; "))")
            // A note tells how a call was read, or what to know about the result. What only the meaning is told says that it isn't plain itself.
            let told = r.text.components(separatedBy: "\nNote: "), more = m.text.components(separatedBy: "\nNote: ").dropFirst().filter { !told.contains($0) }
            #expect(more.isEmpty, "\(what) means \(means.string()), which had to be read, too: \(more)")
            // Who only looks sees the same.
            if want == before { #expect(m.text.hasPrefix(told[0]) && r.parts.dropFirst() == m.parts.dropFirst(), "\(what): \(r.text) instead of \(m.text)") }
            // A box is no mistake, so there is nothing to tell about it.
            if name == "wrapped" { #expect(r.text == m.text, "\(what): \(r.text) instead of \(m.text)") }
        }
    }

    @Test func callsInBoxes() throws {
        try play("wrapped") { sent, b in
            let c = MCPServer.content(b.engine.run(sent, who: "tester")), parts = c["content"]?.array ?? []
            return (parts.first?["text"]?.text ?? "", c["isError"]?.bool ?? true, parts)
        }
    }

    @Test func calls() throws {
        #expect(Set(Self.list("calls").map { $0["kind"]?.text ?? "?" }) == Set((Self.table["kinds"]?.object ?? [:]).keys))
        try play("calls") { sent, b in Self.call(sent, Talk(b)) }
    }

    @Test func talks() throws {
        for t in Self.list("talks") {
            let b = try bench(t), line = Talk(b, tools: .all), about = t["about"]?.text ?? "?"
            var last = ""
            for (i, c) in (t["calls"]?.array ?? []).enumerated() {
                let r = Self.call(c["sent"], line), what = "“\(about)” \(i + 1), \(c["sent"]?.string() ?? "nothing")"
                expect(c, r, what)
                if c["same"]?.bool == true { #expect(r.text == last, "\(what)") }
                last = r.text
            }
            guard let means = t["means"]?.array else { continue }
            let other = try bench(t)
            for c in means { let r = Self.call(c, Talk(other)); #expect(!r.bad && faults(c).isEmpty, "\(c.string()): \(faults(c)) → \(r.text)") }
            let d = differences(try state(b), try state(other))
            #expect(d.isEmpty, "“\(about)” ends in something else: \(d.joined(separator: "; "))")
        }
    }

    /// Whoever takes the table elsewhere looks the tools up in full.json. What isn't there is named.
    @Test func toolsThatAreNotShown() {
        let shown = Dictionary(uniqueKeysWithValues: ToolLists.full.map { ($0.op.name, Set(($0.op.schema($0.args)["properties"]?.object ?? [:]).keys)) })
        let projects = (Self.table["projects"]?.object ?? [:]).values.flatMap { $0["calls"]?.array ?? [] }, talks = Self.list("talks")
        let means = Self.list("calls").compactMap { $0["means"] } + talks.flatMap { $0["means"]?.array ?? [] } + projects
        // (In a talk much is sent as it should be. Its names have to be found as well.)
        let sent = talks.flatMap { $0["calls"]?.array ?? [] }.compactMap { $0["sent"]?["name"]?.text }.filter { Op.find($0)?.name == $0 }
        var used: [String: Set<String>] = Dictionary(sent.map { ($0, []) }, uniquingKeysWith: { a, _ in a })
        for m in means {
            used[m["name"]?.text ?? "?", default: []].formUnion((m["arguments"]?.object ?? [:]).keys)
            for o in m["arguments"]?["ops"]?.array ?? [] { used[o["op"]?.text ?? "?", default: []].formUnion((o.object ?? [:]).keys.filter { $0 != "op" }) }
        }
        let hidden = used.keys.filter { shown[$0] == nil }.sorted(), said = Self.table["about"]?["docs"]?.text ?? ""
        #expect(said.contains(Read.list(hidden, "and") + " aren't in it"), "\(hidden)")
        for (tool, args) in used { for a in args.subtracting(shown[tool] ?? args) { #expect(said.contains("“\(a)” of \(tool)"), "\(tool) isn't shown with “\(a)”") } }
    }

    @Test func toolsOfOtherPrograms() {
        _ = CommandEngine.library
        for (word, name) in Self.table["tools"]?.object ?? [:] {
            var none: [String: JSON] = [:]
            let op = Op.find(word) ?? Habits.command(word, &none)?.op
            #expect(op?.name == name.text, "\(word) leads to \(op?.name ?? "nothing")")
        }
    }
}
