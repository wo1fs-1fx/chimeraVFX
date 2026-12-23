import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// What agents read before they start: every example in it has to work, and every name in it has to exist.
@Lane1 struct GuideTests {
    /// The commands written out in a text.
    private func examples(_ s: String) throws -> [JSON] {
        try s.components(separatedBy: "```json\n").dropFirst().map { try JSON.parse($0.components(separatedBy: "\n```")[0]) }.filter { $0["op"] != nil }
    }

    /// With files that are really there in the place of those of the examples.
    private func real(_ j: JSON) throws -> JSON {
        let holiday = Material.folder.appendingPathComponent("summer", isDirectory: true)
        if !FileManager.default.fileExists(atPath: holiday.path) {
            try FileManager.default.createDirectory(at: holiday, withIntermediateDirectories: true)
            for (name, u) in [("beach.mov", Material.beach), ("jump.mov", Material.beach), ("sunset.jpg", Material.sunset), ("tower.png", Material.tower)] { try FileManager.default.copyItem(at: u, to: holiday.appendingPathComponent(name)) }
        }
        let files = ["/Users/me/rome/forum.mov": Material.beach, "/Users/me/rome/market.mov": Material.talk, "/Users/me/rome/sunset.jpg": Material.sunset, "/Users/me/music/song.mp3": Material.song,
                     "/Users/me/talk.mov": Material.talk, "/Users/me/screen.mov": Material.beach]
        var s = j.string()
        for (a, b) in files { s = s.replacingOccurrences(of: "\"\(a)\"", with: "\"\(b.path)\"") }
        s = s.replacingOccurrences(of: "/Users/me/summer", with: holiday.path)
        #expect(!s.contains("/Users/me"), "a file nobody made: \(s)")
        return try JSON.parse(s)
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
            #expect(c.message.hasPrefix("No problems"), "\(name): \(c.message)")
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
        let lines = Guide.document.components(separatedBy: "\n").filter { $0.hasPrefix("chimeravfx ") }.map { $0.components(separatedBy: "  #")[0] }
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
        for l in Guide.document.components(separatedBy: "\n") where l.hasPrefix("chimeravfx ") {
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
        #expect(text == Guide.document + "\n", "AGENTS.md is older than the commands. Write it again: chimeravfx docs > AGENTS.md")
        for o in Op.all { #expect(text.contains("| `\(o.name)` |")) }
        for (name, choice) in [("basic", MCPServer.Choice.basic), ("full", .full)] {
            let there = try? String(contentsOf: file.deletingLastPathComponent().appendingPathComponent("docs/tools/\(name).json"), encoding: .utf8)
            #expect(there == MCPServer.definitions(choice) + "\n", "docs/tools/\(name).json is older than the commands. Write it again: chimeravfx ops \(name) --json > docs/tools/\(name).json")
        }
    }
}
