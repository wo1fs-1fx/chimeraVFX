import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXRender

/// Several commands as one, and the ways commands arrive in.
@Lane2 struct BatchTests {
    @Test func stepsUseWhatEarlierOnesMade() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "batch", "ops": [
            ["op": "add_text", "text": "Rome $5", "at": 1, "as": "title"],
            ["op": "add_effect", "clip": "$1.clip", "effect": "glow"],
            ["op": "set_effect", "clip": "$title", "effect": "$2.effect", "settings": ["amount": 30]],
            ["op": "animate", "clip": "title", "property": "opacity", "from": 0, "to": 100, "duration": 0.5],
            ["op": "set", "clip": "$last.clip", "set": ["name": "A $1 name"]],
        ]])
        let k = try #require(try b.comp.clips.first { $0.name == "A $1 name" })
        #expect(k.props["text"]?.value == .text("Rome $5"))
        #expect(k.effects.first?.params["amount"]?.value == .number(30) && k.props["opacity"]?.keys.count == 2)
        #expect(r.data["steps"]?.array?.count == 5)
        // One step back takes all of it back.
        b.ok(["op": "undo"])
        #expect(try b.comp.clips.count == 6)
        b.ok(["op": "redo"])
        #expect(try b.comp.clips.count == 7)
    }

    /// “last” is the clip that was made last, in a batch as well. There it was what the step before had to do with, and that one was deleted.
    @Test func lastIsTheSameClipInABatch() throws {
        for before in [["op": "set", "clip": "c1", "opacity": 50], ["op": "add_markers", "at": 1], ["op": "add_transition", "clip": "c2"], ["op": "update_project", "name": "Other"], ["op": "get_clip", "clip": "c2"]] as [JSON] {
            let b = try Bench.colors(), r = b.ok(["op": "batch", "ops": [before, ["op": "set", "clip": "last", "set": ["name": "New"]]]])
            #expect(try b.comp.clips.filter { $0.name == "New" }.map(\.id) == ["c6"], "\(r.message)")
            b.no(["op": "batch", "ops": [before, ["op": "delete_clips", "clip": "last"]]], "“last” can be c6 “Hello”, which was made last, or c5")
            b.ok(["op": "delete_clips", "clip": "c6"])
            b.ok(["op": "batch", "ops": [before, ["op": "delete_clips", "clip": "last"]]])
            #expect(try b.row() == "c1 0-2, c2 2-4, c3 4-6, c4 6-8")
        }
        // Of several that were made at once it is the last one, too. A file is the one of the step before.
        let b = try Bench.colors(), files: JSON = [.string(Material.sunset.path), .string(Material.tower.path)]
        let two = b.ok(["op": "batch", "ops": [["op": "add_clip", "media": files], ["op": "set", "clip": "last", "set": ["name": "New"]]]])
        #expect(try b.comp.clips.filter { $0.name == "New" }.map(\.id) == two.data["steps"]?.array?.first?["clips"]?.strings?.suffix(1).map { $0 }, "\(two.message)")
        #expect(b.ok(["op": "batch", "ops": [["op": "import_media", "path": .string(Material.sunset.path)], ["op": "add_clip", "media": "last"]]]).message.contains("“sunset"))
    }

    /// Words with a price come out the same in a batch as alone, whatever they are sent as. “$1 off” had the id of a clip in it, and “$5.99” was no step.
    @Test func aPriceIsNoStep() throws {
        let first: JSON = ["op": "set", "clip": "c1", "opacity": 50], calls: [JSON] = [
            ["op": "set", "clip": "c6", "set": ["content": "$1 off"]], ["op": "set", "clip": "c6", "set": ["newText": "$5.99"]], ["op": "set", "clip": "c6", "property": "text", "value": "$1"], ["op": "set", "clip": "c6", "set": #"{"text": "$1 off"}"#], ["op": "set_text", "clip": "c6", "to": "$1 off"], ["op": "set_text", "content": "$1"], ["op": "replace_text", "with": "$1"],
            ["op": "add_text", "message": "$1", "at": 3], ["op": "add_title", "title": "$5.99 Deals"], ["op": "add_title", "title": "Clean Line", "headline": "Only $1", "subtitle": "$9.99"], ["op": "add_markers", "markers": [["time": 1, "title": "$1 off"]]],
            ["op": "add_captions", "captions": [["start": 0, "end": 1, "content": "$1 off"], [1, 2, "$1"]]], ["op": "add_captions", "captions": "1\n00:00:00,500 --> 00:00:01,900\nOnly $1\n"],
        ]
        for j in calls {
            let one = try Bench.colors(), two = try Bench.colors()
            one.ok(first); one.ok(j)
            let r = two.ok(["op": "batch", "ops": [first, j]])
            #expect(try one.comp == two.comp && one.comp != Bench.colors().comp, "\(j.string()) → \(r.message)")
        }
        // What a step made is still found, also where a clip is named under “title”.
        let b = try Bench.colors()
        b.ok(["op": "batch", "ops": [["op": "add_text", "text": "$2 off", "at": 1, "duration": 2, "as": "t"], ["op": "add_text", "text": "Next", "at": "end of $t.clip"], ["op": "set", "clip": "$1, $2", "set": ["parent": "c1", "content": "$1"]], ["op": "move", "title": "$t", "at": 0], ["op": "add_captions", "captions": [["start": "$1.start", "end": "$1.end", "text": "$t"]]]]])
        #expect(try b.comp.clips.filter { $0.prop("text").value.text == "$1" && $0.parent == "c1" }.map(\.start).sorted() == [0, 3] && b.comp.clips.contains { $0.prop("text").value.text == "$t" && $0.start == 1 && $0.end == 3 })
    }

    /// Whoever took back more than one step reads how to get them again.
    @Test func undoNamesTheWayForward() throws {
        let b = try Bench.trip()
        for t in ["One", "Two", "Three"] { b.ok(["op": "add_text", "text": .string(t)]) }
        #expect(!b.ok(["op": "undo"]).message.contains("redo"))
        let all = b.ok(["op": "undo", "steps": 9]).message
        #expect(all.contains("There was no more.") && all.contains(#"To bring all of that back: redo {"project": "trip", "steps": 2}"#), "\(all)")
        b.ok(["op": "redo", "steps": 2])
        #expect(try b.comp.clips.count == 2)
    }

    /// "Saved as one change" was said when nothing was, and undo took back the batch before.
    @Test func aBatchThatChangesNothing() throws {
        let b = try Bench.colors(), steps: JSON = ["op": "batch", "ops": [["op": "set", "clip": "c1", "opacity": 50], ["op": "trim", "clip": "c5", "duration": 1]]]
        let one = b.ok(steps), two = b.ok(steps)
        #expect(one.message.hasPrefix("2 steps done, saved as one change:") && one.changed == true, "\(one.message)")
        #expect(two.message.hasPrefix("Nothing was changed by these 2 steps:") && two.changed == false, "\(two.message)")
        b.ok(["op": "undo"])
        #expect(try b.clip("c1").prop("opacity").value.number == 100 && b.clip("c5").duration == 2)
        // Looking is no change, and nobody expected one.
        #expect(b.ok(["op": "batch", "ops": [["op": "read_project"]]]).message.hasPrefix("1 step done:"))
    }

    /// What a batch puts into a project of its own is one change, which undo takes back. Sent once more it makes another project, and says so.
    /// “delete_clips: muted” would leave it open whether the clip is gone.
    @Test func aStepHasTheNameOfWhatDidIt() throws {
        let b = try Bench.full(), r = b.ok(["op": "batch", "ops": [["op": "remove_audio", "clip": "c6"], ["op": "remove_audio", "clip": "c1"], ["op": "animate_text", "clip": "c4", "motion": "typewriter"]]])
        for s in ["1. delete_clips: Deleted c6", "2. set: c1 ", "3. apply_motion: c4 "] { #expect(r.message.contains(s), "\(r.all)") }
    }

    @Test func aProjectMadeInABatch() throws {
        let b = Bench(), t = Talk(b), make: JSON = ["ops": [["op": "create_project", "name": "Two"], ["op": "add_solid", "color": "red"], ["op": "add_text", "text": "Hi"]]]
        func clips() throws -> Int { try b.store.load("two").mainComp.clips.count }
        #expect(try t.call("batch", make).text.hasPrefix("3 steps done, saved as one change:") && clips() == 2)
        for id in ["two-2", "two-3"] { let r = t.call("batch", make).text; #expect(r.contains("You sent exactly this just before, so there is one project more now. One is enough: go on with \(id)."), "\(r)") }
        #expect(try t.call("undo", ["project": "two"]).text.hasPrefix("Undid: 2 changes: ") && clips() == 0)
        #expect(try !t.call("redo", ["project": "two"]).bad && clips() == 2)
    }

    /// Undo takes back all steps at once. What one of them could be put right with leaves the others alone, and what comes next was in the batch.
    @Test func adviceInABatch() throws {
        let b = try Bench.colors(), beach = JSON.string(Material.beach.path)
        let r = b.ok(["op": "batch", "ops": [["op": "import_media", "files": [beach]], ["op": "add_clip", "media": beach], ["op": "add_text", "text": "New", "at": 0, "duration": 2]]])
        let new = r.data["steps"]?.array?.last?["clip"]?.text ?? "?", old = #"set {"clip": "c6", "set": {"text": "New"}}"#
        #expect(r.message.contains("Imported 1 file") && !r.all.contains("Next:") && !r.all.contains("undo") && r.all.contains(#"delete_clips {"clip": "\#(new)"}, then \#(old)"#), "\(r.all)")
        #expect(b.run(.string(#"delete_clips {"clip": "\#(new)"}"#)).ok && b.run(.string(old)).ok)
        #expect(try b.clip("c6").prop("text").value.text == "New" && b.comp.clips.contains { $0.kind == .video })
        // The last step says what comes next, as it does alone.
        #expect(b.ok(["op": "batch", "ops": [["op": "set", "clip": "c1", "opacity": 50], ["op": "import_media", "files": [.string(Material.street.path)]]]]).message.contains("Next: add_clip {"))
    }

    /// Who made room or closed up is told once, when all steps are done: where it lies then. Who was named, or lies where it lay, isn't.
    @Test func whatMovedAlongIsToldAtTheEnd() throws {
        let b = try Bench.colors()
        func told(_ ops: [JSON], _ op: String = "batch") -> [String] {
            let r = b.ok(["op": .string(op), "ops": .array(ops)])
            b.ok(["op": "undo"])
            return r.warnings.filter { $0.contains("others moved") }
        }
        let first: JSON = ["op": "set", "clip": "c1", "duration": 1], second: JSON = ["op": "set", "clip": "c2", "duration": 1]
        #expect(told([first, second]) == ["Because of that others moved as well: c3 “Solid” to 0:02.00, c4 “Solid” to 0:04.00, c5 “Solid” to 0:06.00."])
        #expect(told([["op": "move", "clip": "c5", "to": 0], ["op": "set", "clip": "c1", "opacity": 50]]) == ["Because of that others moved as well: c1 “Solid” to 0:02.00, c2 “Solid” to 0:04.00, c3 “Solid” to 0:06.00 and 2 more."])
        #expect(told([["op": "move", "clip": "c5", "to": 0], ["op": "move", "clip": "c5", "to": "end"], ["op": "set", "clip": "c1", "opacity": 50]]).isEmpty)
        // (What a step that failed had moved lies where it lay.)
        let r = b.ok(["op": "batch", "atomic": false, "ops": [["op": "set", "clip": "c5", "duration": 1], ["op": "set", "clip": "c1", "set": ["duration": 1, "nonsense": 1]]]])
        #expect(!r.all.contains("others moved"), "\(r.all)")
        // A step that is several says it once as well, alone and in a batch.
        let c = try Bench.trip(), row = c.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]]).clips, slow: JSON = ["op": "style", "clip": .string(row[0]), "style": "slow motion"]
        for j in [slow, ["op": "batch", "ops": [slow]]] as [JSON] { let r = c.ok(j); #expect(r.warnings.filter { $0.contains("others moved") } == ["Because of that others moved as well: \(row[1]) “street” to 0:12.00."], "\(r.all)"); c.ok(["op": "undo"]) }
    }

    /// What was asked for is told whole, and the rest up to the end of a sentence. Cut anywhere, the last call in it was half a call.
    @Test func longAnswersInABatch() throws {
        let b = try Bench.colors()
        for i in 0..<9 { b.ok(["op": "add_text", "text": .string("Word \(i)"), "at": .number(Double(i)), "duration": 0.5]) }
        let alone = b.ok(["op": "read_project"]).message
        #expect(alone.count > 420 && b.ok(["op": "batch", "ops": [["op": "read_project"], ["op": "set", "clip": "c1", "opacity": 50]]]).message.contains(CommandEngine.withoutNext(alone)))
        let one = #"Do this: set {"clip": "c1", "set": {"text": "No. 1 “a"}}. "#, cut = CommandEngine.short(String(repeating: one, count: 12))
        #expect(cut == String(repeating: one, count: cut.components(separatedBy: "Do this").count - 1) + "…" && cut.count > 350 && cut.count <= 420, "\(cut)")
        #expect(CommandEngine.withoutNext("Added “Next: a”. It is there.\nNext: add_clip {\"media\": \"m1\"} puts it there. Or not.") == "Added “Next: a”. It is there.")
    }

    /// The clip a split makes is the one between two cuts: “cut at 2 and 3.5, then delete $1.clip” took the end away.
    @Test func thePartBetweenTwoCuts() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_solid", "color": "navy", "duration": 6]).clip
        b.ok(["op": "batch", "ops": [["op": "split", "clip": .string(k), "at": "2, 3.5"], ["op": "delete_clips", "clip": "$1.clip"]]])
        #expect(try b.comp.clips.map(\.duration) == [2, 2.5])
        b.ok(["op": "undo"])
        b.ok(["op": "batch", "ops": [["op": "split", "clip": .string(k), "at": 2], ["op": "delete_clips", "clip": "$1.clip"]]])
        #expect(try b.comp.clips.map(\.duration) == [2])
    }

    /// The numbers of ids that were taken back stay taken. That isn't a change by someone else, which would keep the batch from being saved.
    @Test func aBatchAfterAnUndoIsSavedWithNewIDs() throws {
        let b = try Bench.colors(), steps: JSON = [["op": "add_text", "text": "Rome"], ["op": "set", "clip": "$1.clip", "set": ["opacity": 50]]]
        func made() -> ID { b.ok(["op": "batch", "ops": steps]).data["steps"]?.array?.first?["clip"]?.text ?? "" }
        var seen: Set<ID> = []
        for _ in 0..<3 {
            let id = made()
            #expect(b.k(id).name == "Rome" && b.k(id).props["opacity"]?.value == .number(50))
            #expect(seen.insert(id).inserted, "\(id) was given out twice")
            b.ok(["op": "undo"])
            #expect(b.c.clip(id) == nil)
        }
    }

    /// What lies in a folder for temporary things is copied into the project. When nothing comes of it the copy goes again, and with it the
    /// folder of a project that never came to be: the next one of that name would be called something else.
    @Test func whatFailsLeavesNoFilesBehind() throws {
        let b = Bench(), fm = FileManager.default, there = fm.temporaryDirectory.appendingPathComponent("leaving-\(UUID().uuidString)"), own = Places.assets("leaving")
        defer { for u in [there, own] { try? fm.removeItem(at: u) } }
        try fm.createDirectory(at: there, withIntermediateDirectories: true)
        for (i, n) in ["one", "two", "three"].enumerated() { try Material.picture(there.appendingPathComponent(n + ".png"), 320, 180, hue: 0.2 + 0.3 * Double(i)) }
        func add(_ n: String, at: String? = nil) -> JSON { .object(["op": "add_clip", "media": .string(there.appendingPathComponent(n + ".png").path), "at": at.map { .string($0) } ?? .null]) }
        func files() -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: own.path)) ?? []) }
        let make: JSON = ["op": "create_project", "name": "Leaving"], wrong: JSON = ["op": "set", "clip": "c99", "set": ["opacity": 3]]
        #expect(!b.engine.run(.array([make, add("one"), wrong]), who: "tester").ok)
        #expect(!fm.fileExists(atPath: own.path))
        let made = b.engine.run(.array([make, add("one")]), who: "tester")
        #expect(made.ok && made.project == "leaving" && files() == ["one.png"], "\(made.message)")
        // What the project uses stays, also when a batch that has it once more fails.
        b.id = "leaving"
        b.no(["op": "batch", "ops": .array([add("one"), add("two"), wrong])], "Step 3")
        #expect(files() == ["one.png"])
        // A command on its own.
        b.no(add("two", at: "end of c99"), "c99")
        #expect(files() == ["one.png"])
        // Steps that worked are kept with their files, and those that failed aren't.
        b.ok(["op": "batch", "atomic": false, "ops": .array([add("two", at: "end of c99"), add("three")])])
        #expect(files() == ["one.png", "three.png"])
        #expect(try b.project.media.allSatisfy { Places.file($0, project: "leaving") != nil })
    }

    @Test func allOrNothing() throws {
        let b = try Bench.colors(), before = try b.project
        let r = b.no(["op": "batch", "ops": [["op": "add_solid"], ["op": "set", "clip": "$1.clip", "set": ["nonsense": 3]], ["op": "add_solid"]]], "Step 2 (set) failed", "Nothing was changed")
        #expect(r.data["failed"] == 2)
        #expect(try b.project == before)
        b.no(["op": "batch", "ops": [["op": "add_solid"], ["op": "set", "clip": "$7.clip", "set": ["opacity": 3]]]], "“$7” doesn't stand for anything yet")
        b.no(["op": "batch", "ops": [["op": "undo"]]], "can't be part of a batch")
        b.no(["op": "batch", "ops": [["op": "batch", "ops": []]]], "can't be part of a batch")
        b.no(["op": "batch", "ops": []], "list of commands")
        b.no(["op": "batch"], "ops")
        #expect(try b.project == before)
        // Unless that is wanted.
        let some = b.ok(["op": "batch", "atomic": false, "ops": [["op": "add_solid"], ["op": "nonsense"], ["op": "add_solid"]]])
        #expect(some.message.contains("2 of 3 steps done; 1 failed"))
        #expect(try b.comp.clips.count == before.mainComp.clips.count + 2)
    }

    /// “Failed and changed nothing” is true for a step that is several commands inside, too.
    @Test func aStepThatFailsHalfwayLeavesNothing() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "batch", "atomic": false, "ops": [["op": "add_text", "text": "A"], ["op": "style", "clip": "c1", "style": "vhs, steady"]]])
        #expect(r.message.contains("1 failed and changed nothing"), "\(r.message)")
        #expect(try b.comp.clips.count == 7 && b.clip("c1").effects.isEmpty)
        // By itself it is no batch that could be sent again.
        #expect(try !Bench.full().no(["op": "style", "clip": "c6", "style": "vintage"], "c6 “song” is sound").message.contains("batch"))
    }

    /// What was done until an error came is gone with it, and with that all that was said of it: no notes, no calls, no clips that aren't there.
    @Test func whatWasTakenBackIsToldNoMore() throws {
        let b = try Bench.colors(), sparks: JSON = ["op": "add_generator", "generator": "sparks", "lane": 0, "duration": 4], miss: JSON = ["op": "delete_clips", "clip": "c99"]
        let r = b.no(["op": "batch", "ops": [sparks, miss]], "c4 “Solid” and c5 “Solid”. c7 “Sparks” is only there once the whole batch works.")
        #expect(r.warnings.isEmpty, "\(r)")
        // Without the rest of the batch it was done.
        let loose = b.ok(["op": "batch", "atomic": false, "ops": [sparks, miss]])
        #expect(loose.message.contains("c5 “Solid” and c7 “Sparks”.") && loose.warnings.contains { $0.hasPrefix("step 1: On the main lane it plays after the clips there") }, "\(loose)")
        b.ok(["op": "undo"])
        // How the step itself was read stays.
        let other = b.no(["op": "batch", "ops": [sparks, ["op": "add_effect", "clip": "c1", "effect": "Typewriter"]]], "“Typewriter” is for text clips; c1 “Solid” is a solid clip.")
        #expect(other.warnings.count == 1 && other.warnings[0].contains("apply_motion was used"), "\(other)")
        // One command alone.
        let text = b.no(["op": "add_text", "text": "Hi", "motion": "Draw On"], "“Draw On” is for shape clips; “Hi” is a text clip.")
        #expect(text.warnings.isEmpty && !b.ok(["op": "add_text", "text": "Hi"]).warnings.isEmpty, "\(text)")
        #expect(b.no(["op": "move", "clip": "Solid", "after": "c1"], "next to itself").warnings.contains { $0.contains("“Solid” fits 5 clips") && $0.hasSuffix("; it was read as all of them. Use ids to pick.") })
        // No call is offered for what a later step took away.
        let twice: JSON = ["op": "add_text", "text": "Hello", "at": 5, "duration": 2, "as": "x"], kept = b.ok(["op": "batch", "ops": [twice, ["op": "set", "clip": "$x.clip", "set": ["color": "gold"]]]])
        #expect(kept.warnings.contains { $0.contains("c6 “Hello” says the same already") && $0.contains("If that one was meant: delete_clips {\"clip\": ") }, "\(kept)")
        b.ok(["op": "undo"])
        let gone = b.ok(["op": "batch", "ops": [twice, ["op": "delete_clips", "clip": "$x.clip"]]])
        #expect(gone.warnings.contains { $0.contains("c6 “Hello” says the same already") && $0.contains("Other words: set {\"clip\": \"c6\"") } && !gone.all.contains("delete_clips {"), "\(gone)")
        #expect(gone.warnings.allSatisfy { $0.hasPrefix("step 1: ") } && Call.strange(#"“c1”: add_clip {"media": "/m4/c5.mov", "after": "c9"}"#, to: []) == ["c9"], "\(gone)")
    }

    /// Folders and songs are called “A$AP” and “$1 party”, and people write about “$100 bills”.
    @Test func dollarsInNamesAreNoSteps() throws {
        let b = try Bench.colors(), folder = b.folder.appendingPathComponent("A$AP"), file = folder.appendingPathComponent("$1 party.jpg")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Material.sunset, to: file)
        b.ok(["op": "batch", "ops": [["op": "add_text", "text": "Hi"], ["op": "add_clip", "media": .string(file.path), "as": "shot"], ["op": "set", "clip": "$shot.clip", "set": ["opacity": 50]]]])
        #expect(try b.comp.clips.contains { $0.name == "$1 party" && $0.prop("opacity").value.number == 50 })
        #expect(b.ok(["op": "batch", "ops": [["op": "list_effects", "query": "falling $100 bills"]]]).ok)
    }

    /// What is written after a batch was saved can fail, and then it isn't said to be done without a word about that.
    @Test func captionsThatCannotBeWrittenAreTold() throws {
        let b = try Bench.colors(), taken = b.folder.appendingPathComponent("a file")
        try "x".write(to: taken, atomically: true, encoding: .utf8)
        let r = b.run(["op": "batch", "ops": [["op": "add_captions", "captions": [["start": 0, "end": 1, "text": "Hello"]]], ["op": "export_video", "file": .string(taken.appendingPathComponent("words.srt").path)]]])
        #expect(!r.ok || r.warnings.contains { $0.contains("“words.srt” was not written") }, "\(r.message) \(r.warnings)")
    }

    @Test func aWholeVideoInOneBatch() throws {
        let b = Bench()
        let r = b.engine.run(["op": "batch", "ops": [
            ["op": "create_project", "name": "Short", "format": "vertical"],
            ["op": "add_clip", "media": .string(Material.beach.path), "duration": 3],
            ["op": "fit_media"],
            ["op": "add_text", "text": "Rome", "motion": "rise"],
            ["op": "read_project"],
        ]], who: "tester")
        #expect(r.ok, "\(r.message)")
        #expect(r.project == "short")
        // fit_media took care of the bars, so nobody has to hear about them.
        #expect(!r.warnings.contains { $0.contains("bars") }, "\(r.warnings)")
        let p = try b.store.load("short")
        #expect(p.mainComp.width == 1080 && p.mainComp.clips.count == 2)
        // One that fails leaves no project behind.
        #expect(!b.engine.run(["op": "batch", "ops": [["op": "create_project", "name": "Other"], ["op": "add_clip", "media": "/nowhere.mov"]]], who: "tester").ok)
        #expect(!b.store.exists("other"))
        #expect(b.engine.run(["op": "batch", "ops": [["op": "create_project", "name": "Bars", "format": "vertical"], ["op": "add_clip", "media": .string(Material.beach.path)]]], who: "tester").warnings.contains { $0.contains("bars") })
    }

    @Test func commandsArriveInManyWrappings() throws {
        let b = try Bench.colors()
        for j in [
            ["tool": "add_markers", "arguments": ["project": "trip", "at": 1]],
            ["name": "add_markers", "arguments": "{\"project\": \"trip\", \"at\": 1}"],
            ["function": ["name": "add_markers", "arguments": ["project": "trip", "at": 1]]],
            ["add_markers": ["project": "trip", "at": 1]],
            ["op": "add_markers", "args": ["project": "Trip", "at": "1"]],
            ["command": "addMarkers", "project": "TRIP", "at": 1, "name": "", "kind": .null],
            [["op": "add_markers", "project": "trip", "at": 1]],
            "add_markers trip 1",
            "{\"op\": \"add_markers\", \"project\": \"trip\", \"at\": 1}",
        ] as [JSON] {
            let n = try b.comp.markers.count, r = b.engine.run(j, who: "tester")
            #expect(r.ok, "\(j.string()): \(r.message)")
            #expect(try b.comp.markers.count == n + 1, "\(j.string())")
        }
        #expect(b.engine.run(["project": "trip"], who: "x").message.contains("Which command?"))
        #expect(b.engine.run(["op": "add_txt"], who: "x").message.contains("Did you mean add_text"))
        let vhs = b.engine.run(["op": "vhs"], who: "x")
        #expect(vhs.message.contains("add_effect needs “clip”") && vhs.warnings.contains { $0.contains("“vhs” is called add_effect here") }, "\(vhs.all)")
        #expect(b.engine.run(3, who: "x").message.contains("JSON object"))
    }

    @Test func theProjectHasToBeNamed() throws {
        let b = try Bench.colors()
        // There can be no doubt with only one.
        #expect(b.engine.run(["op": "add_markers", "at": 1], who: "x").project == "trip")
        #expect(b.engine.run(["op": "add_markers", "project": "tripp", "at": 1], who: "x").message.contains("Did you mean “Trip”"))
        #expect(b.engine.run(["op": "add_markers", "project": "trip2", "at": 1], who: "x").message.contains("no project “trip2”"))
        for s in ["trip.json", "the Trip project", "/some/where/trip.json"] { #expect(b.engine.run(["op": "add_markers", "project": .string(s), "at": 1], who: "x").ok) }
        // Looking is harmless: the newest will do.
        #expect(b.engine.run(["op": "read_project"], who: "x").project == "trip")
        #expect(b.engine.run(["op": "read_project", "project": "nope"], who: "x").message.contains("no project “nope”"))
        try b.store.create(Project(id: "trip-2", name: "Trip", width: 100, height: 100, fps: 30))
        #expect(b.engine.run(["op": "add_markers", "at": 1], who: "x").message.contains("needs “project”: which one to change, like \"project\": \"trip"))
        #expect(b.engine.run(["op": "add_markers", "project": "trip", "at": 1], who: "x").project == "trip")
        #expect(b.engine.run(["op": "add_markers", "project": "current", "at": 1], who: "x").message.contains("No project is open"))
        #expect(Bench().engine.run(["op": "read_project"], who: "x").message.contains("no projects yet"))
        // A file can be looked at all the same.
        for media: JSON in [.string(Material.beach.path), [.string(Material.beach.path)]] {
            let seen = Bench().engine.run(["op": "look_at_media", "media": media], who: "x")
            #expect(seen.ok && seen.picture != nil, "\(seen.message)")
        }
        #expect(Bench().engine.run(["op": "look_at_media", "media": "beach.mov"], who: "x").message.contains("no projects yet"))
    }

    @Test func nothingIsDroppedInSilence() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "read_project", "sparkle": true])
        #expect(r.warnings.contains { $0.contains("read_project doesn't take “sparkle”") })
        let two = b.ok(["op": "add_markers", "at": 1, "time": 2])
        #expect(two.warnings.contains { $0.contains("means the same as “at”") })
        // Notes that say the same about several clips are one.
        let many = b.ok(["op": "set", "clip": "main lane", "set": ["speed": 2, "opacity": 40]])
        #expect(many.warnings.count == 1 && many.warnings[0].contains("c1 “Solid”, c2 “Solid”, c3 “Solid”, c4 “Solid” and c5 “Solid” are solid clips"), "\(many.warnings)")
    }

    /// While a batch works on its copy someone else changes the project: both changes are kept.
    @Test func batchesDontOverwriteOthers() throws {
        let b = try Bench.colors(), other = CommandEngine(host: FileHost(store: ProjectStore(folder: b.store.folder)))
        let all = DispatchGroup()
        for i in 0..<4 {
            all.enter()
            Thread {
                let e = i % 2 == 0 ? b.engine : other
                for n in 0..<5 {
                    let r = i < 2 ? e.run(["op": "batch", "project": "trip", "ops": [["op": "add_markers", "at": .num(n)], ["op": "add_markers", "at": .num(n + 20)]]], who: "a\(i)") : e.run(["op": "add_markers", "project": "trip", "at": .num(n)], who: "a\(i)")
                    if !r.ok { Issue.record("\(r.message)") }
                }
                all.leave()
            }.start()
        }
        all.wait()
        let m = try b.comp.markers
        #expect(m.count == 2 * 5 * 2 + 2 * 5)
        #expect(Set(m.map(\.id)).count == m.count)
    }

    // MARK: Lines

    @Test func linesBecomeCommands() throws {
        func c(_ s: String, project: String? = nil, known: Set<String> = ["trip"]) throws -> [String: JSON] { try Line.command(Line.split(s), project: project) { known.contains($0) } }
        #expect(try c("add_text trip 'Hello there' 2 --size 80 color=gold") == ["op": "add_text", "project": "trip", "text": "Hello there", "at": "2", "size": "80", "color": "gold"])
        let s = try c("set trip c3 set.scale=120 set.opacity=50")
        #expect(s["set"] == ["scale": "120", "opacity": "50"], "\(JSON.object(s).string())")
        #expect(try c("animate trip c3 keyframes='[[0,1],[2,3]]' property=scale")["keyframes"] == [[0, 1], [2, 3]])
        #expect(try c("import_media trip /a/b.mov '/c d/e.mov'")["files"] == ["/a/b.mov", "/c d/e.mov"])
        #expect(try c("delete_clips c1 c2", project: "trip") == ["op": "delete_clips", "project": "trip", "clip": ["c1", "c2"]])
        #expect(try c("delete_clips trip lane 2")["clip"] == ["lane 2"])
        #expect(try c("apply_motion trip c1 pop out")["motion"] == "pop out")
        #expect(try c("import-media nope /a.mov")["project"] == "nope")
        #expect(try c("undo") == ["op": "undo"])
        // A path is a file and never the project, even where a project has to be named.
        #expect(try c("analyze_media /a/b.mov") == ["op": "analyze_media", "media": "/a/b.mov"])
        #expect(try c("look_at_media clips/b.mov 2") == ["op": "look_at_media", "media": "clips/b.mov", "time": "2"])
        #expect(try c("import_media ~/a.mov /b.mov") == ["op": "import_media", "files": ["~/a.mov", "/b.mov"]])
        #expect(try c("remove_silence trip --keep c1 --padding=0.2") == ["op": "remove_silence", "project": "trip", "keep": "c1", "padding": "0.2"])
        #expect(try c("import_media trip a.mov --describe") == ["op": "import_media", "project": "trip", "files": ["a.mov"], "describe": true])
        #expect(throws: CommandError.self) { try c("add_txt trip x") }
        #expect(throws: CommandError.self) { try c("") }
        #expect(Line.split(#"a "b \"c\" d" 'e f' g\ h"#) == ["a", "b \"c\" d", "e f", "g h"])
    }

    // MARK: Reading values

    @Test func clipsAreFoundHoweverTheyAreNamed() throws {
        let b = try Bench.colors(), p = try b.project
        let call = try Call(try #require(Op.find("get_clip")), ["project": "trip", "clip": "c1"], engine: b.engine, who: "x"), f = Finder(project: p, comp: p.mainComp, open: nil, call: call)
        func ids(_ j: JSON) -> [String] { (try? f.clips(j).map(\.id)) ?? ["none"] }
        #expect(ids("c1 c3") == ["c1", "c3"] && ids("c1, c3 and c5") == ["c1", "c3", "c5"] && ids("c2-c4") == ["c2", "c3", "c4"] && ids("c2 to c4") == ["c2", "c3", "c4"])
        #expect(ids(["c2", "Hello"]) == ["c2", "c6"] && ids([["id": "c2"]]) == ["c2"] && ids("c6 “Hello” 0:00–0:02") == ["c6"])
        #expect(ids("main") == ["c1", "c2", "c3", "c4", "c5"] && ids("first") == ["c1"] && ids("solids").count == 5 && ids("overlays") == ["c6"] && ids("3") == ["c3"])
        // Whoever names no clip has made a mistake: it doesn't mean all of them, and not "do nothing" either.
        #expect(ids("c9") == ["none"] && ids("") == ["none"] && ids([]) == ["none"] && ids("nothing") == ["none"])
    }

    @Test func momentsAreUnderstood() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_markers", "at": 3.5, "name": "Chorus"])
        b.ok(["op": "add_markers", "at": [1, 2], "kind": "beat"])
        let p = try b.project, call = try Call(try #require(Op.find("get_clip")), ["project": "trip", "clip": "c1"], engine: b.engine, who: "x"), f = Finder(project: p, comp: p.mainComp, open: nil, call: call)
        for (s, t) in ["3.5": 3.5, "0:03.5": 3.5, "15f": 0.5, "50%": 5, "end": 10, "end-1": 9, "start": 0, "Chorus": 3.5, "Chorus+0.5": 4, "beat 2": 2, "bar 1": 1, "end of c2": 4, "c3": 4, "c3.end": 6, "middle of c1": 1, "2s": 2] {
            let got = try f.time(.string(s))
            #expect(abs(got - t) < 1e-6, "\(s) → \(got)")
        }
        #expect(throws: CommandError.self) { try f.time("someday") }
        #expect(throws: CommandError.self) { try f.time("beat 7") }
        #expect(throws: CommandError.self) { try f.time("playhead") }
    }
}
