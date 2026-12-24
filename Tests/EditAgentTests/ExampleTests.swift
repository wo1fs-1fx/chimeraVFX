@testable import EditAgent
import EditCore
import Foundation
import Testing

/// The examples are what small models copy, so every one of them has to work.
@Lane1 struct ExampleTests {
    /// The example of a command, with a project it can be used on.
    private func ready(_ o: Op) throws -> (b: Bench, call: JSON) {
        let b = try Bench.full()
        var j = try JSON.parse(o.exampleJSON).object ?? [:]
        // Paths and ids that only exist in the example.
        switch o.name {
        case "import_media": j["files"] = .list([Material.folder.path, Material.voice.path])
        case "relink_media": j["file"] = .string(Material.street.path)
        case "export_video": j["file"] = .string(b.folder.appendingPathComponent("trip.mp4").path); j["to"] = 0.2
        case "delete_custom_effect": b.ok(try JSON.parse(try #require(Op.find("create_effect")).exampleJSON))
        case "redo": b.ok(["op": "add_markers", "at": 1]); b.ok(["op": "undo"])
        case "undo": b.ok(["op": "add_markers", "at": 1])
        case "bake_expression": b.ok(["op": "set_expression", "clip": "c3", "property": "rotation", "expression": "wiggle(1, 5)"])
        case "rove": b.ok(["op": "animate", "clip": "c3", "property": "position", "keyframes": [["time": 0, "value": [0, 0]], ["time": 0.5, "value": [300, 0]], ["time": 2, "value": [300, 200]]]])
        default: break
        }
        return (b, .object(j))
    }

    @Test func everyExampleWorks() throws {
        for o in Op.all where !["export_status", "cancel_export", "show"].contains(o.name) {
            let (b, j) = try ready(o), r = b.run(j)
            #expect(r.ok, "\(o.name): \(r.message)")
            #expect(!r.message.isEmpty)
            #expect(!r.warnings.contains { $0.contains("doesn't take") || $0.contains("had no effect here") || $0.contains("has no setting") }, "\(o.name): \(r.warnings)")
        }
        _ = CommandEngine.library
        try? CustomEffects.delete("warmLight")
    }

    /// The next call is made of the ids in an answer. So everything that is new is named in it, and nothing is that isn't there.
    @Test func answersNameWhatIsThere() throws {
        /// Everything in a project that has an id. (Beats are found by the hundred.) What a new clip has comes with that clip and goes by its id.
        func ids(_ b: Bench) throws -> Set<ID> {
            let p = try b.project, clips = p.comps.flatMap(\.clips)
            var all: [ID] = p.media.map(\.id) + p.comps.map(\.id)
            all += clips.flatMap { k in [k.id] + k.effects.map(\.id) + k.masks.map(\.id) }
            all += p.comps.flatMap(\.markers).filter { $0.kind != .beat }.map(\.id)
            return Set(all)
        }
        var made = 0
        for o in Op.all where o.use == .changes && !["undo", "redo", "delete_project", "show"].contains(o.name) {
            let (b, j) = try ready(o), old = try ids(b), r = b.run(j), now = try ids(b)
            var said = Set(r.all.matches(of: #/\b(c|e|k|m|comp)\d+\b/#).map { String($0.output.0) })
            for id in said { #expect(old.contains(id) || now.contains(id), "\(o.name) speaks of \(id), which isn't there: \(r.all)") }
            // "c8–c12" is all of them.
            for x in r.all.matches(of: #/\bc(\d+)–c(\d+)\b/#) { if let a = Int(x.output.1), let z = Int(x.output.2), a <= z { said.formUnion((a...z).map { "c\($0)" }) } }
            let own = try b.project.comps.flatMap(\.clips).filter { !old.contains($0.id) }.flatMap { $0.effects.map(\.id) + $0.masks.map(\.id) }
            let new = now.subtracting(old).subtracting(own)
            made += new.isEmpty ? 0 : 1
            #expect(new.isSubset(of: said), "\(o.name) doesn't name \(new.subtracting(said).sorted().joined(separator: ", ")): \(r.message)")
        }
        #expect(made > 20, "\(made)")
    }

    /// What is said when a command is sent twice is true: that it was done twice, or that nothing new came of it.
    @Test func theSecondTimeIsTold() throws {
        var same: [String] = [], twice: [String] = []
        for o in Op.all where o.use == .changes && !["import_media", "relink_media", "undo", "redo", "delete_project", "create_project"].contains(o.name) {
            let b = try Bench.full(), t = Talk(b, tools: .all), args = (try JSON.parse(o.exampleJSON).object ?? [:]).filter { $0.key != "op" }
            _ = t.call(o.name, .object(args))
            func read() -> String { b.ok(["op": "read_project"]).message }
            let before = read(), comps = try b.store.load("trip").comps, text = t.call(o.name, .object(args)).text
            if text.contains("The answer is the same") || text.hasPrefix("The same again changed nothing more.") || text.hasPrefix("Nothing ") { same.append(o.name); #expect(before == read(), "\(o.name): \(text)") }
            if text.contains("done twice") { twice.append(o.name); #expect(try comps != b.store.load("trip").comps, "\(o.name): \(text)") }
        }
        #expect(same.count > 8 && twice.count > 8, "\(same) \(twice)")
    }

    // MARK: Examples in errors

    /// The full project under another name and with other ids than the examples of the commands have.
    private func nine() throws -> Bench {
        let b = try Bench.full(), all = try JSONEncoder().encode(b.project), text = try #require(String(data: all, encoding: .utf8))
        let other = text.replacingOccurrences(of: #""c(\d+)""#, with: "\"c5$1\"", options: .regularExpression).replacingOccurrences(of: #""m(\d+)""#, with: "\"m7$1\"", options: .regularExpression)
        var p = try JSONDecoder().decode(Project.self, from: Data(other.utf8))
        p.id = "nine"; p.name = "Nine"
        try b.store.create(p)
        b.id = "nine"
        return b
    }

    /// The example in an error, if it has one.
    private func shown(_ s: String) throws -> JSON? { try s.range(of: "Example: ").map { try JSON.parse(String(s[$0.upperBound...].prefix { $0 != "\n" })) } }

    /// Small models copy the example of an error as it stands. So it names what is there, and works.
    @Test func examplesInErrorsAreReal() throws {
        var words: Set<String> = [], tried = 0
        for o in Op.all where o.use != .none {
            // (The id of an effect says on which clip it is.)
            for a in o.args where a.required && (o.name, a.name) != ("reorder_effects", "clip") {
                let b = try nine()
                var j = try JSON.parse(o.exampleJSON.replacingOccurrences(of: #"\bc(\d+)\b"#, with: "c5$1", options: .regularExpression).replacingOccurrences(of: #""m(\d+)""#, with: "\"m7$1\"", options: .regularExpression)).object ?? [:]
                j["project"] = "nine"; j[a.name] = nil
                if o.name == "relink_media", a.name != "file" { j["file"] = .string(Material.street.path) }
                // (By its id an effect says itself which clip it is on.)
                if o.name == "reorder_effects", a.name == "clip" { j["effect"] = "glow" }
                if o.name == "bake_expression" { b.ok(["op": "set_expression", "clip": "c53", "property": "rotation", "expression": "time"]) }
                if o.name == "rove" { b.ok(["op": "animate", "clip": "c53", "property": "position", "keyframes": [["time": 0, "value": [0, 0]], ["time": 0.5, "value": [300, 0]], ["time": 2, "value": [300, 200]]]]) }
                let r = b.no(.object(j), "\(o.name) needs “\(a.name)”")
                guard let e = try shown(r.message) else { words.insert("\(o.name).\(a.name)"); continue }
                tried += 1
                #expect(e["project"] == "nine", "\(r.message)")
                // What was given is still in it.
                for (k, v) in j where k != "clip" { #expect(e[k] == v, "\(o.name): “\(k)” is lost in \(r.message)") }
                let done = b.run(e)
                #expect(done.ok, "\(o.name) without “\(a.name)”: \(e.string()) → \(done.message)")
            }
        }
        #expect(tried > 40, "\(tried)")
        // Nothing can be shown for a file that only the person knows, and nobody is to delete what an example names, nor from when to when it says.
        #expect(words == ["import_media.files", "relink_media.file", "remove_media.media", "delete_clips.clip", "delete_range.from", "delete_range.to"], "\(words)")
    }

    /// “From second 2, for 4 seconds” doesn't go with a file that is three seconds long, nor with a picture.
    @Test func examplesFitTheFile() throws {
        for (file, part, long) in [(Material.sunset, false, 5.0), (Material.street, false, 3), (Material.beach, true, 4)] {
            let b = try Bench.trip()
            b.ok(["op": "import_media", "files": .string(file.path)])
            let r = b.no(["op": "add_clip"], "add_clip needs “media”"), e = try #require(try shown(r.message))
            #expect(e["media"] == "m1" && (e["in"] != nil) == part && (e["duration"] != nil) == part, "\(r.message)")
            #expect(try b.clip(b.ok(e).clip).duration == long)
        }
    }

    /// Some commands can do without each of their arguments, but not without all of them. Their examples are made in the same way.
    @Test func examplesFitWhatWasGiven() throws {
        for j: JSON in [
            ["op": "animate", "clip": "c53", "property": "position"], ["op": "animate", "clip": "c54", "property": "color", "duration": 1], ["op": "animate", "clip": "c56", "property": "volume", "ease": "snappy"],
            ["op": "animate", "clip": "c56"], ["op": "animate", "clip": "c55", "property": "scale", "duration": 1], ["op": "add_markers", "name": "Drop"], ["op": "add_markers", "name": "Drop", "markers": []],
            ["op": "add_text", "text": ["a": 1], "at": 1], ["op": "remove_effect", "effect": "glow"], ["op": "replace_media", "media": "m72"], ["op": "copy_effects", "to": "c51"],
        ] {
            let b = try nine(), r = b.no(j)
            if j["op"] == "copy_effects" { #expect(r.message.contains("No clip here has an effect"), "\(r.message)"); continue }
            let e = try #require(try shown(r.message), "\(r.message)"), done = b.run(e)
            #expect(done.ok, "\(r.message) → \(done.message)")
            for (k, v) in j.object ?? [:] where !["markers", "text"].contains(k) { #expect(e[k] == v, "\(r.message)") }
        }
        // What no clip has isn't sent back in an example, what one of them has is.
        for (given, want) in [(["blub": 3, "scale": 80], ["scale": 80]), (["set": ["blub": 3, "scale": 80]], ["scale": 80]), (["hflip": true], ["hflip": true]), (["blub": 3], nil)] as [(JSON, JSON?)] {
            let b = try nine(), e = try #require(try shown(b.no(.object((given.object ?? [:]).merging(["op": "set"]) { a, _ in a })).message))
            #expect(b.run(e).ok && e["set"]?["blub"] == nil && (want == nil || e["set"] == want), "\(e.string())")
        }
        // Which clip is meant only the one who asks can know.
        let many = try nine().no(["op": "add_effect", "effect": "vhs"]).message
        #expect(many.contains(" Clips: ") && many.contains("c53 “sunset”, c55 “tower”"), "\(many)")
    }

    /// However little was said, the example has all that it takes, and no settings of something else.
    @Test func examplesAreWhole() throws {
        for o in Op.all where o.use != .none && !["undo", "redo", "show", "delete_project", "export_video", "relink_media"].contains(o.name) {
            for (n, v) in o.example.object ?? [:] where n != "project" {
                let b = try nine(), given = try JSON.parse(v.string().replacingOccurrences(of: #"\bc(\d+)\b"#, with: "c5$1", options: .regularExpression).replacingOccurrences(of: #""m(\d+)""#, with: "\"m7$1\"", options: .regularExpression))
                let r = b.run(["op": .string(o.name), n: given])
                guard !r.ok, let e = try shown(r.message) else { continue }
                let done = b.run(e)
                #expect(done.ok && !done.warnings.contains { $0.contains("doesn't take") || $0.contains("has no setting") }, "\(o.name) with “\(n)”: \(e.string()) → \(done.all)")
            }
        }
    }

    /// Where there is nothing yet, no example makes up a clip or a file.
    @Test func nothingIsMadeUpInAnEmptyProject() throws {
        for o in Op.all where o.use != .none {
            for a in o.args where a.required {
                let b = try Bench.trip(), r = b.no(["op": .string(o.name)], "\(o.name) needs “")
                #expect(r.message.range(of: #""[cmek]\d+"|\.mov|\.mp3|/Users/"#, options: .regularExpression) == nil, "\(r.message)")
                if let e = try shown(r.message) { let done = b.run(e); #expect(done.ok, "\(o.name): \(e.string()) → \(done.message)") } else { #expect(r.message.contains("add_clip") || r.message.contains("import_media") || r.message.contains("There are no") || r.message.contains("given"), "\(o.name), \(a.name): \(r.message)") }
            }
        }
    }

    /// The same mistake twice is answered with all about the command, and that has an example that works here, too.
    @Test func anExampleForEveryCommand() throws {
        var none: Set<String> = []
        for o in Op.all where o.use != .none && !["undo", "redo", "show", "delete_project", "export_video"].contains(o.name) {
            let b = try nine(), c = try Call(try #require(Op.find("read_project")), ["project": "nine"], engine: b.engine, who: "tester")
            guard let e = try? Missing.example(o, [:], c.finder(c.project())) else { none.insert(o.name); continue }
            let done = b.run(try JSON.parse(e))
            #expect(done.ok, "\(e) → \(done.message)")
        }
        #expect(none == ["import_media", "relink_media", "remove_media", "delete_clips", "bake_expression", "rove"], "\(none)")
        let b = try nine(), t = Talk(b), wrong: JSON = ["project": "nine", "clip": "c1", "effect": "glow"]
        _ = t.call("add_effect", wrong)
        let again = t.call("add_effect", wrong).text
        #expect(again.contains("sent before") && again.contains(#"Example: {"op": "add_effect", "project": "nine", "clip": "c51""#), "\(again)")
    }

    /// What is wrong in a call isn't in the call that its error offers. Random calls found these two.
    @Test func wrongValuesAreNotOfferedAgain() throws {
        let b = try Bench.colors()
        let late = b.no(["op": "animate", "clip": "c2", "property": "opacity", "from": "all", "start": "end"], "is a number from 0 to 100%, not “all”")
        #expect(!late.all.contains("animate {"), "\(late.all)")
        let glow = b.no(["op": "animate", "clip": "c2", "property": "glow.amount", "from": "center"], "add_effect {", "a number as “from”, instead of “center”")
        #expect(!glow.all.contains("animate {"), "\(glow.all)")
        let keys = b.no(["op": "animate", "clip": "c2", "property": "vhs.wear", "keyframes": [["speed": 1, "time": 0], ["speed": 2, "time": 1]]], "add_effect {", "a “value” in each of the “keyframes”")
        #expect(!keys.all.contains("animate {"), "\(keys.all)")
        // A right one is offered as it was sent.
        b.no(["op": "animate", "clip": "c2", "property": "glow.amount", "from": 0, "to": 80], #""property": "glow.amount", "from": 0, "to": 80}"#)
    }

    @Test func showNeedsTheApp() throws {
        let b = try Bench.full()
        b.no(["op": "show", "time": 2], "app")
    }
}
