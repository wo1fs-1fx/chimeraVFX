import Foundation
import Testing
@testable import VFXAgent
import VFXCore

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
            #expect(words[0] == "chimeravfx")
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
        func tokens(_ c: MCPServer.Choice) -> Int { JSON.array(c.ops.map(MCPServer.tool)).data(pretty: false).count / 4 }
        #expect((14...17).contains(MCPServer.Choice.basic.ops.count))
        #expect((30...40).contains(MCPServer.Choice.full.ops.count))
        #expect(tokens(.basic) < 4500, "\(tokens(.basic)) tokens for the small set")
        #expect(tokens(.full) < 11000, "\(tokens(.full)) tokens for the usual set")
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
