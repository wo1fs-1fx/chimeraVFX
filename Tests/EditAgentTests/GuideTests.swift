@testable import EditAgent
import EditCore
import Foundation
import Testing

/// What agents read before they start: every example in it has to work, and every name in it has to exist.
@Lane1 struct GuideTests {
    /// The commands written out in a text.
    private func examples(_ s: String) throws -> [JSON] {
        try s.components(separatedBy: "```json\n").dropFirst().map { try JSON.parse($0.components(separatedBy: "\n```")[0]) }.filter { $0["op"] != nil }
    }

    /// With files that are really there where the examples only say what belongs there.
    private func real(_ j: JSON) throws -> JSON {
        let holiday = Material.folder.appendingPathComponent("summer", isDirectory: true)
        if !FileManager.default.fileExists(atPath: holiday.path) {
            try FileManager.default.createDirectory(at: holiday, withIntermediateDirectories: true)
            for (name, u) in [("beach.mov", Material.beach), ("jump.mov", Material.beach), ("sunset.jpg", Material.sunset), ("tower.png", Material.tower)] { try FileManager.default.copyItem(at: u, to: holiday.appendingPathComponent(name)) }
        }
        let files = ["a video": Material.beach, "another video": Material.talk, "a picture": Material.sunset, "a song": Material.song, "a folder with videos and pictures": holiday, "a video of a jump": Material.beach,
                     "a video of a screen": Material.beach, "a video of a face": Material.talk, "a video of a person": Material.talk, "a video of somebody who speaks": Material.talk]
        var s = j.string()
        for (a, b) in files { s = s.replacingOccurrences(of: "\"<path of \(a)>\"", with: "\"\(b.path)\"") }
        #expect(!s.contains("<path of"), "a file nobody made: \(s)")
        return try JSON.parse(s)
    }

    /// Small models go on with a path they have read, whoever it belongs to. So there is none that looks like one, only words that say what belongs there.
    @Test func noPathLooksReal() throws {
        let b = Bench(), ways = #/(\/Users\/|\/home\/|~\/|\/path\/)\S*/#
        var texts = Guide.topics.map { t in ("the topic \(t.id)", b.ok(["op": "guide", "topic": .string(t.id)]).message) } + [("AGENTS.md", Guide.document), ("the first page", b.ok(["op": "guide"]).message)]
        texts += Op.all.map { ($0.name, $0.help() + $0.schema.string()) }
        // Where the finished videos go, and where the app keeps its own things.
        let own = ["~/Movies/chimeraEDIT", "~/Library/", "~/.local/", "~/.zshrc"]
        for (name, s) in texts { for m in s.matches(of: ways) where !own.contains(where: m.output.0.hasPrefix) { Issue.record("\(name) has the path \(m.output.0)") } }
        // Who copies the words gets told what they stand for.
        for p in ["<path of a video>", "/path/to/video.mp4", "path/to/video.mp4"] {
            b.id = b.ok(["op": "create_project", "name": "Copy"]).project ?? ""
            for j: JSON in [["op": "import_media", "files": [.string(p)]], ["op": "add_clip", "media": .string(p)], ["op": "cut_to_beat", "music": .string(p)], ["op": "look_at_media", "media": .string(p)]] { b.no(j, "only stands for a path", "you were given") }
        }
        b.no(["op": "import_media"], "needs “files”", "you were given")
        b.no(["op": "import_media", "files": ["/Users/nobody-here/Movies/beach.mov"]], "There is no “nobody-here” on this Mac", "you were given")
    }

    @Test func everyRecipeWorks() throws {
        let all = try examples(Guide.start) + examples(Guide.recipes)
        #expect(all.count == 9)
        for j in all {
            let b = Bench(), r = b.engine.run(try real(j), who: "tester"), name = j["ops"]?.array?.first?["name"]?.text ?? "?"
            #expect(r.ok, "\(name): \(r.message)")
            // Each one ends with a picture, and nothing in it is left over or ignored.
            #expect(r.picture != nil, "\(name) shows nothing")
            for w in r.warnings { #expect(w.contains("play twice") || w.contains("wider than the frame"), "\(name): \(w)") }
            guard let id = r.project else { Issue.record("\(name) made no project"); continue }
            b.id = id
            let c = b.ok(["op": "check"])
            #expect(c.message.hasPrefix("Nothing is broken"), "\(name): \(c.message)")
        }
    }

    @Test func theShaderExampleWorks() throws {
        let b = try Bench.colors()
        for j in try examples(Guide.shaders) {
            let r = b.ok(j)
            #expect(r.message.contains("softWave"))
        }
        b.ok(["op": "add_effect", "clip": "c1", "effect": "Soft Wave", "preset": "Gentle"])
        let r = b.ok(["op": "render_frame", "at": 1])
        #expect(r.warnings.isEmpty, "\(r.warnings)")
        b.ok(["op": "delete_custom_effect", "effect": "softWave"])
    }

    /// Every line of code in the topic about expressions does something, and its example draws a picture.
    @Test func theExpressionsWork() throws {
        let b = Bench()
        b.id = b.ok(["op": "create_project", "name": "Lines", "format": "landscape"]).project ?? ""
        let card = b.ok(["op": "add_shape", "shape": "rectangle", "name": "Card", "size": "300, 200", "position": "-300, 0", "duration": 4]).clip
        b.ok(["op": "add_effect", "clip": .string(card), "effect": "Slider Control", "settings": ["slider": 12, "point": "40, 50", "color": "#FF8000", "checkbox": true]])
        let own = b.ok(["op": "add_shape", "shape": "ellipse", "name": "Ball", "position": "200, 100", "duration": 4]).clip
        b.ok(["op": "animate", "clip": .string(own), "property": "position", "from": "200, 100", "to": "300, 200", "start": 0.5, "end": 2])
        b.ok(["op": "animate", "clip": .string(card), "property": "position", "from": "-300, 0", "to": "0, 100", "start": 0, "end": 3])
        b.ok(["op": "set", "clip": .string(own), "parent": .string(card)])
        b.ok(["op": "add_marker", "at": 1.5, "name": "hit"])
        let words = b.ok(["op": "add_text", "text": "Every word of it", "at": 0, "duration": 4]).clip
        var tried = 0
        for l in Guide.expressions.components(separatedBy: "\n") where l.hasPrefix("- ") && l.contains("`") {
            let property = String(l.dropFirst(2).prefix { $0 != ":" }), code = l.components(separatedBy: "`")[1], on = property == "text" ? words : own
            let r = b.ok(["op": "set_expression", "clip": .string(on), "property": .string(property), "expression": .string(code)])
            #expect(r.warnings.allSatisfy { $0.contains("Nothing can be heard") || $0.contains("waits for beats") }, "\(code): \(r.warnings)")
            b.ok(["op": "set_expression", "clip": .string(on), "property": .string(property), "expression": ""])
            tried += 1
        }
        #expect(tried == 25, "\(tried)")
        for j in try examples(Guide.expressions) {
            let r = Bench().engine.run(j, who: "tester")
            #expect(r.ok && r.picture != nil && r.warnings.isEmpty, "\(r.message) \(r.warnings)")
        }
    }

    @Test func namesInTheTextsExist() {
        _ = CommandEngine.library
        let text = [Guide.start, Guide.style, Guide.recipes, Guide.values, Guide.expressions, Guide.shaders].joined(separator: "\n"), known = Set(Op.all.flatMap { o in [o.name] + o.args.map(\.name) })
        // Words with an underscore are commands or arguments.
        let words = Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).map(String.init).filter { $0.contains("_") })
        #expect(words.count > 25)
        for w in words { #expect(known.contains(w), "\(w) is neither a command nor an argument") }
        for e in ["voiceBoost", "voiceIsolation", "lowCut", "vhs", "cutout", "roundCorners", "staticBurst", "crossfade"] {
            #expect(text.contains(e) && EffectRegistry.shared[e] != nil, "\(e)")
        }
        for e in ["linear", "easyEase", "easeIn", "easeOut", "overshoot", "bounce", "spring", "hold"] { #expect(text.contains(e) && Easing.all.contains { $0.id == e }, "\(e)") }
        for m in ["Slow Push In", "Ken Burns", "Soft Pop", "Punch Zoom", "Tracking Close", "Rise"] { #expect(text.contains(m) && PresetRegistry.shared.motions.contains { $0.name == m }, "\(m)") }
    }

    @Test func itStaysShort() throws {
        let b = Bench(), start = b.ok(["op": "guide"]).message
        // About a thousand tokens: small models read it before every job.
        #expect(start.count < 4300, "\(start.count)")
        for t in Guide.topics {
            #expect(start.contains("- \(t.id):"))
            let r = b.ok(["op": "guide", "topic": .string(t.id)])
            #expect(r.message.count > 1000 && r.message.count < 15_000, "\(t.id): \(r.message.count)")
        }
        #expect(b.ok(["op": "guide", "topic": "recipe"]).message == Guide.recipes)
        b.no(["op": "guide", "topic": "cooking"], "recipes", "shaders")
    }

    /// Lines for the shell in the document are commands with arguments that exist.
    @Test func linesForTheShell() throws {
        let lines = Guide.document.components(separatedBy: "\n").filter { $0.hasPrefix("chimeraedit ") }.map { $0.components(separatedBy: "  #")[0] }
        #expect(lines.count >= 8)
        for l in lines {
            let w = Array(Line.split(l).dropFirst())
            if ["guide", "ops", "apply"].contains(w[0]) { continue }
            let c = try Line.command(w.filter { !$0.hasPrefix("--") && $0 != "frame.jpg" }, isProject: { $0 == "trip-to-rome" })
            let op = try #require(Op.find(c["op"]?.text ?? ""), "\(l)")
            for k in c.keys where !["op", "project"].contains(k) { #expect(op.arg(k) != nil || op.name == "set", "\(k) in \(l)") }
            #expect(op.use != .changes || c["project"] != nil, "\(l)")
        }
    }

    /// Typed one after the other they work, with the ids that are in them.
    @Test func linesForTheShellWorkInTheirOrder() throws {
        let b = Bench()
        for l in Guide.document.components(separatedBy: "\n") where l.hasPrefix("chimeraedit ") {
            let w = Array(Line.split(l.components(separatedBy: "  #")[0]).dropFirst())
            if ["guide", "ops", "apply", "export_video"].contains(w[0]) { continue }
            var c = try Line.command(w.filter { !$0.hasPrefix("--") && $0 != "frame.jpg" }, isProject: { $0 == "trip-to-rome" })
            if c["media"] != nil { c["media"] = .string(Material.beach.path); c["in"] = 0.5 }
            let r = b.engine.run(.object(c), who: "tester")
            #expect(r.ok, "\(l): \(r.message)")
        }
    }

    @Test func theDocumentIsUpToDate() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AGENTS.md")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text == Guide.document + "\n", "AGENTS.md is older than the commands. Write it again: chimeraedit docs > AGENTS.md")
        for o in Op.all { #expect(text.contains("| `\(o.name)` |")) }
        for (name, choice) in [("basic", MCPServer.Choice.basic), ("full", .full)] {
            let there = try? String(contentsOf: file.deletingLastPathComponent().appendingPathComponent("docs/tools/\(name).json"), encoding: .utf8)
            #expect(there == MCPServer.definitions(choice) + "\n", "docs/tools/\(name).json is older than the commands. Write it again: chimeraedit ops \(name) --json > docs/tools/\(name).json")
        }
    }
}
