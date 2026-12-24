@testable import EditAgent
import EditCore
import Foundation
import Testing

/// The table of commands: what the tools, the help and the docs are made from.
@Lane4 struct OpTableTests {
    @Test func namesAndAliasesAreUnique() {
        var seen: [String: String] = [:]
        for o in Op.all {
            for n in [o.name] + o.aliases {
                let k = Easing.key(n)
                #expect(seen[k] == nil, "“\(n)” is both \(seen[k] ?? "") and \(o.name)")
                seen[k] = o.name
                #expect(Op.find(n)?.name == o.name)
            }
            var args: Set<String> = []
            for a in o.args { for n in [a.name] + a.aliases { #expect(args.insert(Easing.key(n)).inserted, "\(o.name): “\(n)” is there twice") } }
        }
        #expect(Op.find("Add-Text")?.name == "add_text")
        #expect(Op.find("addText")?.name == "add_text")
        #expect(Op.find("nonsense") == nil)
    }

    @Test func examplesUseWhatIsDeclared() throws {
        for o in Op.all {
            let j = try JSON.parse(o.exampleJSON)
            #expect(j["op"]?.text == o.name)
            for k in (o.example.object ?? [:]).keys where k != "project" { #expect(o.args.contains { $0.name == k }, "\(o.name): the example has “\(k)”") }
            for a in o.args where a.required { #expect(o.example[a.name] != nil, "\(o.name): the example lacks “\(a.name)”") }
            for n in o.order { #expect(o.args.contains { $0.name == n }, "\(o.name): order has “\(n)”") }
            // The line for the shell says the same.
            let words = Line.split(o.exampleLine)
            #expect(words[0] == "chimeraedit")
            let c = try Line.command(Array(words.dropFirst()))
            #expect(c["op"]?.text == o.name)
            for (k, v) in o.example.object ?? [:] { #expect((c[k]?.text ?? c[k]?.string()) == (v.text ?? v.string()), "\(o.name): \(k)") }
        }
    }

    @Test func schemasAreFlatAndShort() {
        for o in Op.all {
            let s = o.schema
            #expect(s["type"] == "object")
            for (k, p) in s["properties"]?.object ?? [:] {
                #expect(["string", "number", "integer", "boolean", "array", "object"].contains(p["type"]?.text ?? ""), "\(o.name).\(k)")
                #expect((p["description"]?.text ?? "").count < 190, "\(o.name).\(k) is described at length")
                #expect(p["properties"] == nil && p["items"]?["properties"] == nil)
            }
            #expect(o.about.count < 260 && !o.about.hasSuffix("."), "\(o.name)")
            #expect((s["required"]?.strings?.contains("project") ?? false) == (o.use == .changes), "\(o.name)")
        }
    }

    /// Models send what is declared. The lines of a title were declared as objects once, and came back as objects with names that were made up.
    @Test func listsHoldWhatIsDeclared() {
        for o in Op.all {
            for a in o.args {
                guard let kind = a.schema["items"]?["type"]?.text else { continue }
                #expect(kind == ([.files, .lines].contains(a.kind) ? "string" : "object"), "\(o.name): \(a.name)")
                for v in o.example[a.name]?.array ?? [] { #expect((v.object == nil) == (kind == "string"), "\(o.name): the example for “\(a.name)” is something else than what is declared") }
            }
        }
        #expect(Op.find("add_title")?.arg("texts")?.schema["items"]?["type"] == "string")
    }

    /// What a model has in its head with every step: small models have room for few words.
    @Test func toolListsAreShort() {
        func size(_ c: MCPServer.Choice) -> Int { c.tools.reduce(0) { $0 + $1.op.name.count + $1.op.about.count + $1.op.schema($1.args).string().count } }
        #expect(size(.basic) < 15200, "\(size(.basic)) characters for the small set")
        #expect(size(.full) < 29700, "\(size(.full)) characters for the usual set")
        // Everything the guide's first page speaks of is in the small set, too.
        let shown = Set(ToolLists.basic.map(\.op.name)), named = Op.all.map(\.name).filter { n in Guide.start.contains(try! Regex("\\b\(n)\\b")) && !["ease", "reverse", "group"].contains(n) }
        #expect(named.count > 20 && named.allSatisfy(shown.contains), "\(named.filter { !shown.contains($0) }) can't be called with the small set")
        #expect(shown.isSubset(of: ToolLists.full.map(\.op.name)))
        for (op, args) in ToolLists.basic + ToolLists.full { for a in op.args where a.required { #expect(args.contains { $0.name == a.name }, "\(op.name) needs \(a.name)") } }
    }

    /// An app that only lets a model call what it was shown can do nothing with a hint to something else.
    @Test func listsNameOnlyWhatTheyHave() {
        for c in [MCPServer.Choice.basic, .full] {
            let have = Set(c.tools.map(\.op.name)), others = Set(Op.all.map(\.name).filter { $0.contains("_") && !have.contains($0) })
            for t in c.tools {
                let named = others.intersection("\(t.op.about) \(t.op.schema(t.args).string())".split { !$0.isLetter && $0 != "_" }.map(String.init))
                #expect(named.isEmpty, "\(t.op.name) speaks of \(named.sorted())")
            }
        }
        for k in ["motions", "titles", "looks", "easings"] { #expect(Library.kinds.contains(k)) }
    }

    @Test func helpNamesEverything() {
        for o in Op.all {
            let h = o.help()
            for a in o.args { #expect(h.contains(a.name), "\(o.name): \(a.name)") }
            #expect(h.contains("Example: "))
        }
        let all = Op.Group.allCases.map { Op.overview($0) }.joined()
        for o in Op.all { #expect(all.contains("  \(o.name)("), "\(o.name) is missing") }
        #expect(Reference.help("Motion")?.contains("animate(") == true)
        #expect(Reference.help("keyframes")?.hasPrefix("animate:") == true)
        #expect(Reference.help("nonsense") == nil)
    }
}
