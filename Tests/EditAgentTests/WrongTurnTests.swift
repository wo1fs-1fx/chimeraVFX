import CoreGraphics
@testable import EditAgent
import EditCore
import EditRender
import Foundation
import Testing

/// Wrong turns that small models really took. The call that nearly fits is done, or the answer leads back in one step.
@Lane1 struct WrongTurnTests {
    // MARK: Names of another kind

    /// Names as long as a book come back short, and nobody looks long for what they could have meant.
    @Test func endlessNamesAreCut() throws {
        let b = try Bench.colors(), long = String(repeating: "abcdefghij ", count: 50_000), from = Date()
        #expect(b.no(["op": .string(long)]).message.utf8.count < 2000)
        #expect(b.no(["op": "set", "clip": .string(long), "opacity": 5]).message.utf8.count < 2000)
        for (op, name) in [("add_effect", "effect"), ("apply_look", "look"), ("apply_motion", "motion"), ("add_title", "title"), ("add_transition", "transition"), ("set", "font")] {
            #expect(b.no(["op": .string(op), "clip": "c1", name: .string(long)]).message.utf8.count < 5000)
        }
        b.ok(["op": "set", "clip": "c1", "name": .string(long)])
        #expect(b.ok(["op": "read_project"]).message.utf8.count < 6000)
        #expect(Date().timeIntervalSince(from) < 60)
    }

    @Test func whatHasTheNameIsUsed() throws {
        let b = try Bench.colors()
        // A generator instead of an effect: over the clip, as long as it.
        let snow = b.ok(["op": "add_effect", "clip": "c6", "effect": "Snow"]), k = try b.clip(snow.clip)
        #expect(k.kind == .solid && k.effects.map(\.type) == ["snow"] && k.lane > 0 && snow.warnings.contains { $0.contains("is a generator") }, "\(snow.all)")
        // Clips of one color can show it themselves.
        b.ok(["op": "add_effect", "clip": "c1", "effect": "generator", "settings": ["kind": "clouds"]])
        #expect(try b.clip("c1").effects.map(\.type) == ["clouds"])
        #expect(b.ok(["op": "apply_motion", "clip": "c2", "motion": "glow"]).warnings.contains { $0.contains("add_effect was used") })
        #expect(b.ok(["op": "apply_look", "clip": "c2", "look": "vhs"]).warnings.contains { $0.contains("add_effect was used") })
        #expect(try b.clip("c2").effects.map(\.type) == ["glow", "vhs"])
        #expect(b.ok(["op": "add_effect", "clip": "c3", "effect": "whip pan"]).warnings.contains { $0.contains("add_transition was used") })
        #expect(try b.clip("c3").transitionIn?.type == "whipPan")
        #expect(b.ok(["op": "add_transition", "clip": "c3", "transition": "Golden Reel"]).warnings.contains { $0.contains("apply_look was used") })
        #expect(b.ok(["op": "add_effect", "clip": "c4", "effect": "bounce in"]).warnings.contains { $0.contains("apply_motion was used") })
        // What can't be done without more is refused with where it belongs.
        b.no(["op": "add_effect", "effect": "whip pan"], "needs “clip”")
        // One undo step for each.
        let n = try b.project.log.count
        b.ok(["op": "add_effect", "clip": "c5", "effect": "slow push in"])
        #expect(try b.project.log.count == n + 1)
    }

    /// What went with a range and what comes after the cut, by its ids: the next command needs them.
    @Test func rangesTellWhatTheyTook() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "delete_range", "from": 3, "to": 7]).message.hasPrefix("Took out 3–7 s (4 s). c3 “Solid” was all in there, so it is gone. After the cut: c4 “Solid” 3–4 s, c5 “Solid” 4–6 s."))
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_range", "from": 2.5, "to": 3]).message.contains("(new) 2.5–3.5 s, c3 “Solid” 3.5–5.5 s"))
        b.ok(["op": "undo"])
        // A video that is too long: all of its clips can stay.
        let r = b.ok(["op": "delete_range", "from": 5, "to": "end"])
        #expect(r.warnings.contains { $0.contains("take this back with undo, then: trim {\"clip\": \"c1, c2, c3, c4, c5\", \"duration\": 1}") }, "\(r.all)")
        b.ok(["op": "undo"]); b.ok(["op": "trim", "clip": "c1, c2, c3, c4, c5", "duration": 1])
        #expect(try b.comp.duration == 5 && b.row() == "c1 0-1, c2 1-2, c3 2-3, c4 3-4, c5 4-5")
        b.no(["op": "delete_range", "from": 3, "to": 1], "delete_range {\"from\": 1, \"to\": 3}")
        b.no(["op": "trim", "in": "0:04", "out": "0:02"], "delete_range {\"from\": \"0:02\", \"to\": \"0:04\"}")
    }

    @Test func numbersThatAreNoIds() throws {
        let b = try Bench.colors()
        b.ok(["op": "delete_clips", "clip": "c2"])
        b.no(["op": "add_text", "text": "Hey", "at": "end of c2"], "There is no clip “c2”.", "Clip 2 of the main lane is c3 “Solid”.")
    }

    @Test func theSameWordsAgain() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_text", "text": "hello", "at": 5])
        #expect(r.warnings.contains { $0.contains("c6 “Hello” says the same already, at 0–2 s") }, "\(r.all)")
        #expect(!b.ok(["op": "add_text", "text": "Bye", "at": 8]).warnings.contains { $0.contains("says the same") })
    }

    @Test func settingsAreTold() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_effect", "clip": "c1", "effect": "vhs", "settings": ["tracking": 90]])
        #expect(r.message.contains("tracking 90%") && r.message.contains("Presets: "), "\(r.message)")
    }

    // MARK: Transitions

    @Test func transitionsFindTheirCut() throws {
        let b = try Bench.colors()
        func on(_ r: CommandResult) throws -> [ID] { let c = try b.comp; defer { b.ok(["op": "undo"]) }; return c.clips.filter { $0.transitionIn != nil }.map(\.id).sorted() }
        // A clip and a time: the side of the clip that is nearer to it.
        #expect(try on(b.ok(["op": "add_transition", "clip": "c2", "at": 4])) == ["c3"])
        #expect(try on(b.ok(["op": "add_transition", "clip": "c2", "at": 2])) == ["c2"])
        // The first clip has only the cut at its end.
        let first = b.ok(["op": "add_transition", "clip": "c1"])
        #expect(first.message.contains("c1 → c2 at 2 s") && first.message.contains("1 of the 4 cuts"), "\(first.message)")
        #expect(try on(first) == ["c2"])
        #expect(try on(b.ok(["op": "add_transition", "at": "2, 6, 8"])) == ["c2", "c4", "c5"])
        // The whole video starts and ends with a fade when that is asked for.
        #expect(try on(b.ok(["op": "add_transition", "clip": "c1", "side": "start"])) == ["c1"])
    }

    // MARK: Projects

    @Test func aProjectThatWasJustMadeComesBack() throws {
        let b = Bench()
        func make(_ who: String, _ more: [String: JSON] = [:]) -> CommandResult { b.engine.run(.object(["op": "create_project", "name": "City Night"].merging(more) { a, _ in a }), who: who) }
        let one = make("small"), two = make("small", ["format": "vertical"])
        #expect(one.project == two.project && two.message.contains("1080×1920"), "\(two.message)")
        _ = b.engine.run(["op": "add_text", "project": .str(one.project), "text": "Hi"], who: "small")
        let three = make("small")
        #expect(three.project == one.project && three.message.contains("c1"), "\(three.message)")
        // Somebody else's of the same name stays theirs.
        #expect(make("other").project != one.project)
        #expect(b.store.list().count == 2)
        // Asked again it says the same: "was there already" makes a small model want a fresh one, for ever. Then it says what comes next.
        let t = Talk(Bench()), new: JSON = ["name": "Dreams"], answers = (0..<3).map { _ in t.call("create_project", new) }
        #expect(!answers.contains(where: \.bad) && answers[0].text == answers[1].text && answers[2].text.contains("add_generator with {\"project\": \"dreams\""), "\(answers.map(\.text))")
        // With files in it the next step is to use them.
        _ = t.call("import_media", ["project": "dreams", "files": .string(Material.beach.path)])
        #expect((0..<3).map { _ in t.call("create_project", new) }.last?.text.contains("Call add_clip {\"project\": \"dreams\", \"media\": \"m1\"}") == true)
    }

    @Test func aBatchKnowsTheOnlyProject() throws {
        let b = try Bench.colors()
        #expect(b.engine.run(["op": "batch", "ops": [["op": "set", "clip": "c1", "opacity": 50]]], who: "x").project == "trip")
    }

    // MARK: Cutting

    @Test func trimmingWhenAPartShouldGo() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "trim", "clip": "c2", "start": 2.5, "end": 3.5])
        #expect(r.warnings.contains { $0.contains("undo, then delete_range {\"from\": 2.5, \"to\": 3.5}") }, "\(r.warnings)")
        b.ok(["op": "undo"])
        // On another lane it is cut out of that clip alone: delete_range takes the pictures along.
        let text = b.ok(["op": "trim", "clip": "c6", "start": 0.5, "end": 1.5])
        #expect(text.warnings.contains("This part is what stays; the rest of the clip is gone. If it should go and the rest stay: undo, then split {\"at\": \"0.5, 1.5\", \"clip\": \"c6\"}, then delete_clips with that part."), "\(text.warnings)")
        b.ok(["op": "undo"])
        b.no(["op": "trim", "start": 2, "end": 3.5], "delete_range {")
        b.no(["op": "trim", "clip": "all", "start": 2, "end": 3.5], "delete_range {\"from\": 2, \"to\": 3.5}")
        b.no(["op": "trim", "clip": "c2", "start": 3, "end": 3], "trim {\"clip\": \"c2\", \"duration\"")
        // Commands can be sent back as they are written in answers.
        #expect(b.run(.string("delete_range {\"project\": \"trip\", \"from\": 2.5, \"to\": 3.5}")).ok)
        #expect(try b.comp.duration == 9)
        // An end alone is one for the whole video.
        #expect(b.ok(["op": "trim", "out": "0:07"]).warnings.contains { $0.contains("whole video") })
        #expect(try b.comp.duration == 7)
    }

    /// Of "undo, then delete_range" only the second half comes: the trim is taken back all the same, but only when it was the last thing.
    @Test func theUndoIsForgotten() throws {
        let b = try Bench.colors(), t = Talk(b), range: JSON = ["project": "trip", "from": "2.5", "to": 3.5]
        // (A name isn't who did it.)
        b.ok(["op": "set", "clip": "c2", "name": "Yesterday (by The Beatles)"])
        _ = t.call("trim", ["project": "trip", "clip": "c2", "start": 2.5, "end": 3.5])
        let r = t.call("delete_range", range)
        #expect(!r.bad && r.text.contains("taken back first"), "\(r.text)")
        #expect(try b.comp.duration == 9)
        _ = t.call("undo", ["project": "trip"]); #expect(try b.comp.duration == 10)
        // Also when the project is called by its name.
        _ = t.call("trim", ["project": "Trip", "clip": "c2", "start": 2.5, "end": 3.5])
        #expect(t.call("delete_range", ["project_id": "Trip", "from": 2.5, "to": 3.5]).text.contains("taken back first")); _ = t.call("undo", ["project": "trip"])
        _ = t.call("trim", ["project": "trip", "clip": "c2", "start": 2.5, "end": 3.5])
        _ = t.call("set", ["project": "trip", "clip": "c1", "opacity": 50])
        #expect(!t.call("delete_range", range).text.contains("taken back"))
        #expect(try b.comp.duration == 8 && b.clip("c1").prop("opacity").value.number == 50)
        // What somebody else did after the trim stays, too.
        _ = t.call("trim", ["project": "trip", "clip": "c3", "start": 2.5, "end": 3.5])
        b.ok(["op": "set", "clip": "c1", "opacity": 30])
        #expect(!t.call("delete_range", range).text.contains("taken back"))
        #expect(try b.clip("c1").prop("opacity").value.number == 30)
        // Even when it was the same kind of thing.
        _ = t.call("trim", ["project": "trip", "clip": "c3", "start": 2.5, "end": 3.5])
        b.ok(["op": "trim", "clip": "c1", "duration": 1])
        #expect(!t.call("delete_range", range).text.contains("taken back"))
        #expect(try b.clip("c1").duration == 1)
    }

    /// The only project there is, or the one of the last call, isn't deleted because its name was forgotten.
    @Test func whatIsDeletedHasToBeNamed() throws {
        let b = try Bench.colors(), t = Talk(b, tools: .all)
        _ = t.call("read_project", ["project": "trip"])
        #expect(t.call("delete_project", [:]).bad && !b.engine.run(["op": "delete_project"], who: "t").ok)
        #expect(try b.comp.clips.count == 6)
        #expect(!t.call("delete_project", ["project": "trip"]).bad)
    }

    @Test func aSongWithoutItsBeginning() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "teal", "duration": 8])
        let id = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end", "out": "fadeOut"]).clip
        let r = b.ok(["op": "trim", "clip": .string(id), "in": "0:03"])
        #expect(r.warnings.contains { $0.contains("move {\"clip\": \"\(id)\", \"to\": 0}") }, "\(r.all)")
    }

    @Test func anEmptyLaneSaysWhereTheClipsAre() throws {
        let b = try Bench.colors()
        b.no(["op": "set", "clip": "lane 3", "opacity": 50], "nothing on lane 3", "main lane: c1", "lane 1: c6")
    }

    // MARK: Times and values

    @Test func minutesInAShortVideo() throws {
        let b = try Bench.colors(), t = try b.clip(b.ok(["op": "add_text", "text": "Hi", "at": "2:00", "duration": "1:15"]).clip)
        #expect(t.start == 2 && t.duration == 1.5)
        b.ok(["op": "animate", "clip": "c1", "property": "opacity", "from": 100, "to": 0, "start": "1:00", "end": "2:00"])
        #expect(try b.clip("c1").props["opacity"]?.keys.map(\.t) == [1, 2])
        // An hour long, a minute is a minute.
        b.ok(["op": "set", "clip": "c5", "duration": 300])
        #expect(try b.clip(b.ok(["op": "add_text", "text": "Hi", "at": "2:00"]).clip).start == 120)
    }

    @Test func valuesForAllAreForThoseThatHaveThem() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "set", "clip": "all", "fit": "fill"])
        #expect(!r.warnings.contains { $0.contains("fit") }, "\(r.warnings)")
        #expect(try b.clip("c1").fit == .fill && b.clip("c3").fit == .fill)
        b.no(["op": "set", "clip": "c6", "fit": "fill"], "“fit” is for videos and pictures")
        b.no(["op": "set", "clip": "texts", "fit": "fill"], "“fit” is for videos and pictures")
        // Less than silent can only be decibels.
        let v = b.ok(["op": "set", "clip": "c6", "volume": -6])
        #expect(try abs(b.clip("c6").prop("volume").value.number - 50.1) < 0.1 && v.warnings.contains { $0.contains("-6 dB") })
    }

    // MARK: Movement

    @Test func zoomsAsTheyAreMeant() throws {
        let b = try Bench.colors()
        let own = b.ok(["op": "apply_motion", "clip": "c1", "motion": "zoom", "from": 100, "to": 120, "duration": 2])
        #expect(own.warnings.contains { $0.contains("animate was used") })
        #expect(try b.clip("c1").props["scale"]?.keys.map(\.v) == [.point(Vec2(100, 100)), .point(Vec2(120, 120))])
        b.ok(["op": "set", "clip": "c2", "duration": 6])
        let slow = b.ok(["op": "apply_motion", "clip": "c2", "motion": "zoom in", "duration": 6])
        #expect(slow.message.contains("Slow Push In over the whole clip"), "\(slow.message)")
        #expect(b.ok(["op": "apply_motion", "clip": "c2", "motion": "zoom in"]).warnings.contains { $0.contains("only how c2 arrives, in its first 1 s") && $0.contains(#"animate {"clip": "c2", "property": "scale", "from": 100, "to": 120}"#) })
        // One keyframe moves nothing; the start and the goal beside it do.
        b.ok(["op": "animate", "clip": "c3", "property": "opacity", "from": 100, "to": 0, "keyframes": [["time": 2, "value": 0]]])
        #expect(try b.clip("c3").props["opacity"]?.keys.map(\.v.number) == [100, 0])
    }

    // MARK: Files

    @Test func filesThatAreThereAlready() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "import_media", "files": ["/Users/me/Desktop/beach.mov", "sunset.jpg"]])
        #expect(r.message.contains("m1 “beach.mov”") && r.message.contains("in the project already") && r.message.contains("add_clip {"), "\(r.message)")
        b.no(["op": "import_media", "files": ["/Users/me/Desktop/nothing.mov"]], "In the project already: m1")
    }

    // MARK: Generators

    /// Which ones cover what is under them is a list, because an answer can't wait for a picture. This looks at all of them.
    @Test func whichGeneratorsFillTheFrame() throws {
        let b = try Bench.trip(width: 160, height: 90), all = EffectRegistry.shared.all.filter { $0.kind == .generator && !CustomEffects.isMine($0.id) }
        #expect(all.count > 30)
        let g = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 640, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for d in all {
            let k = b.ok(["op": "add_generator", "generator": .string(d.id), "at": 0, "duration": 4, "lane": 1])
            let i = try b.engine.tools.frame(b.project, b.comp.id, at: 2, side: 160, transparent: true).image
            g.clear(CGRect(x: 0, y: 0, width: 160, height: 90))
            g.draw(i, in: CGRect(x: 0, y: 0, width: 160, height: 90))
            let px = try #require(g.data).assumingMemoryBound(to: UInt8.self), covered = (0..<160 * 90).reduce(0) { $0 + (px[$1 * 4 + 3] > 245 ? 1 : 0) }
            #expect((covered > 160 * 90 * 97 / 100) == Adding.filling.contains(d.id), "\(d.id) covers \(covered * 100 / (160 * 90)) % of the frame")
            b.ok(["op": "delete_clips", "clip": .string(k.clip)])
        }
    }

    @Test func generatorsInTheRow() throws {
        let b = try Bench.colors(), end = try #require(try b.comp.clips.filter { $0.lane == 0 }.map(\.end).max())
        // One that fills the frame goes on where the others end; it doesn't hide them.
        let next = b.ok(["op": "add_generator", "generator": "clouds", "duration": 3])
        #expect(try b.clip(next.clip).start == end && next.warnings.isEmpty, "\(next.all)")
        let snow = b.ok(["op": "add_generator", "generator": "snow", "lane": 0])
        #expect(try b.clip(snow.clip).start == end + 3 && snow.warnings.contains { $0.contains("move {") && $0.contains("\"lane\": 1") }, "\(snow.all)")
        let over = b.ok(["op": "add_generator", "generator": "clouds", "at": 0, "lane": 1, "duration": 1])
        #expect(over.warnings.contains { $0.contains("hides the main lane") }, "\(over.all)")
    }

    // MARK: Going in circles

    /// A model listed the titles nineteen times: nothing said how one is used, and the second time it was told that it was finished.
    @Test func listsEndWithTheirCall() throws {
        let b = try Bench.colors(), t = Talk(b)
        _ = t.call("read_project", ["project": "trip"])
        let asked: [(list: String, args: [String: JSON])] = [
            ("list_titles", [:]), ("list_titles", ["query": "Happy Birthday Mia"]), ("list_titles", ["query": "xylophone"]), ("list_motions", [:]), ("list_motions", ["query": "bounce"]), ("list_looks", [:]),
            ("list_looks", ["query": "warm vintage"]), ("list_stacks", [:]), ("list_stacks", ["query": "home video"]), ("list_transitions", [:]), ("list_transitions", ["query": "wipe"]), ("list_effects", [:]),
            ("list_effects", ["query": "glitch", "kind": "effects"]), ("list_effects", ["query": "fade", "kind": "effects"]), ("list_effects", ["kind": "generators"]), ("list_effects", ["category": "glitch"]), ("list_easings", [:]),
        ]
        for (list, args) in asked {
            let text = t.call(list, .object(args)).text, line = text.split(separator: "\n").last.map(String.init) ?? ""
            #expect(line.hasPrefix("Use one: "), "\(list) \(args): \(line)")
            let call = String(line.dropFirst(9)), name = String(call.prefix { $0 != " " })
            let again = t.call(list, .object(args)).text, third = t.call(list, .object(args)).text
            #expect(again.hasPrefix("The answer is the same as before. Take one of them and use it: \(call)\n") && !again.contains("finished"), "\(again.prefix(300))")
            #expect(third == "The answer is still the same. Take one of them and use it: \(call)")
            // With what is missing put in it works, on the project at hand.
            var o = try #require(try JSON.parse(String(call.dropFirst(name.count + 1))).object)
            #expect(o["project"] == "trip", "\(call)")
            let one: [String: JSON] = ["apply_motion": "Rise", "apply_look": "Silver", "apply_stack": "Basement Tape", "add_transition": "wipe", "add_effect": "glow", "add_generator": "clouds"]
            for (k, v) in o { if v.text?.hasPrefix("<") ?? false { o[k] = k == "clip" ? "c2" : one[name] } else if v.strings?.first?.hasPrefix("<") ?? false { o[k] = ["Mia is ten"] } }
            o["op"] = .string(name)
            b.ok(.object(o))
        }
        // Where effects and titles are found together, which one it has to be is the model's to say.
        #expect(!t.call("list_effects", ["query": "sparkle"]).text.contains("Use one"))
        #expect(t.call("list_titles", ["query": "captions"]).text.hasSuffix(#"Use one: add_captions {"project": "trip", "style": "Word Pop"}"#))
        // (The definition names all of them: there is no kind of titles to ask for.)
        let designs = PresetRegistry.shared.titles.filter { $0.group == .caption }.map(\.name), style = Op.find("add_captions")?.arg("style")?.help ?? ""
        #expect(!designs.isEmpty && designs.allSatisfy(style.contains), "\(designs)")
        // What an occasion is looked for with leads to a design that suits it.
        for (word, design) in [("birthday", "Big Headline"), ("Happy Birthday Mia", "Big Headline"), ("wedding", "Thin and Wide"), ("christmas", "Paper Label"), ("workout", "Outline Stack"), ("travel", "Cinematic")] {
            #expect(b.ok(["op": "list_titles", "query": .string(word)]).data["results"]?.strings?.first == design, "\(word)")
        }
    }

    /// The examples say "<your words>". Copied as it stands it would be on the screen; a tag may well be meant to be.
    @Test func whatStandsForWords() throws {
        let b = try Bench.colors()
        b.no(["op": "add_title", "title": "Big Headline", "texts": ["<your words>"]], "“<your words>” only stands for what it should say")
        b.no(["op": "add_title", "title": "Clean Line", "texts": ["Ada", "<her role>"]], "“<her role>” only stands")
        b.no(["op": "add_text", "text": "<the title of the video>"], "only stands for")
        for s in ["<h1>", "<3", "a < b > c", "<div class=\"card\">"] { let r = b.ok(["op": "add_text", "text": .string(s), "at": 1]); #expect(try b.clip(r.clip).prop("text").value.text == s) }
    }

    @Test func theSameCallAgain() throws {
        let b = try Bench.colors(), t = Talk(b), wrong: JSON = ["project": "trip", "clip": "c9", "opacity": 50]
        let first = t.call("set", wrong), again = t.call("set", wrong)
        #expect(first.bad && !first.text.contains("sent before"))
        #expect(again.bad && again.text.contains("sent before") && again.text.contains("Example: {\"op\": \"set\", \"project\": \"trip\"") && again.text.contains("main lane:"), "\(again.text)")
        // Another mistake is a new one, and so is a name that is about something else.
        #expect(!t.call("set", ["project": "trip", "clip": "c8", "opacity": 50]).text.contains("sent before"))
        let words = ["delete_text", "delete_title", "delete_text"].map { t.call($0, ["project": "trip"]).text.contains("sent before") }
        #expect(words == [false, false, true])
        let look: JSON = ["project": "trip", "at": 1, "width": 160]
        #expect(t.call("render_frame", look).parts.count == 2)
        let second = t.call("render_frame", look), third = t.call("render_frame", look)
        #expect(second.parts.count == 1 && second.text.hasPrefix("Nothing was changed since, so 1 s looks the same as before. You are finished when") && second.text.contains(#"Other moments: render_frame {"project": "trip", "at": ""#), "\(second.text)")
        #expect(second.text.contains("at 1 s") && second.text.hasSuffix("The picture is the one you have already."), "\(second.text)")
        #expect(third.text.hasPrefix("Your call was right, and nothing was changed since") && third.text.contains("Don't look again.") && third.text.contains(#"export_video {"project": "trip"}"#) && !third.text.contains("at 1 s"), "\(third.text)")
        // Long ago it is a new question.
        for i in 0..<9 { _ = t.call("get_clip", ["project": "trip", "clip": .string("c\(i % 5 + 1)")]) }
        #expect(t.call("render_frame", look).parts.count == 2)
        // After a change it is a new question, whoever made it.
        _ = t.call("set", ["project": "trip", "clip": "c1", "opacity": 50])
        #expect(t.call("render_frame", look).parts.count == 2)
        b.ok(["op": "set", "clip": "c1", "opacity": 20])
        #expect(t.call("render_frame", look).parts.count == 2)
        let copy: JSON = ["project": "trip", "clip": "c5"]
        #expect(!t.call("duplicate", copy).text.contains("done twice") && t.call("duplicate", copy).text.contains("done twice"))
        _ = t.call("undo", ["project": "trip"])
        #expect(t.call("duplicate", copy).text.contains("took it back"))
        // What is deleted already is no mistake.
        #expect(!t.call("delete_clips", ["project": "trip", "clip": "c5"]).bad)
        let gone = t.call("delete_clips", ["project": "trip", "clip": "c5"])
        #expect(!gone.bad && gone.text.contains("That is done"), "\(gone.text)")
        #expect(!t.call("delete_clips", ["project": "trip", "clip": "videos"]).bad)
        let glow: JSON = ["project": "trip", "clip": "c1", "effect": "glow"]
        _ = t.call("add_effect", glow)
        #expect(!t.call("remove_effect", glow).bad && t.call("remove_effect", glow).text.contains("That is done"))
        // A movement takes its own place: it isn't there twice.
        let fade: JSON = ["project": "trip", "clip": "c1", "effect": "fadeOut", "settings": ["duration": 1]], once = t.call("add_effect", fade), more = t.call("add_effect", fade)
        #expect(once.text.contains("its last 1 s") && !once.text.contains("settings") && more.text.hasPrefix("The same again changed nothing more."), "\(once.text) \(more.text)")
    }

    /// Each of two changes that take turns is answered in the same words every time, and does something every time.
    @Test func changesThatTakeTurns() throws {
        let b = try Bench.colors(), t = Talk(b)
        for i in 0..<8 {
            let k = i % 2 == 0 ? 50.0 : 80, r = t.call("set", ["project": "trip", "clip": "c1", "opacity": .number(k)]).text
            #expect(try r.hasPrefix("c1 “Solid”: opacity ") && b.clip("c1").prop("opacity").value.number == k, "\(r)")
        }
        // What is set once more changes nothing.
        #expect(t.call("set", ["project": "trip", "clip": "c1", "opacity": 80]).text.hasPrefix("Nothing to change"))
    }

    /// What goes on with every call is counted, and the undo that is offered leads back to where it was done once.
    @Test func doneOnceMoreEachTime() throws {
        let calls: [(String, [String: JSON])] = [("trim", ["clip": "c1", "start": 0.5]), ("move", ["clip": "c6", "by": 1]), ("move", ["clip": "c1, c2", "by": 3]), ("add_markers", ["at": "1, 2"]), ("add_solid", ["color": "teal", "duration": 1]), ("delete_clips", ["clip": "last"]), ("split", ["clip": "last", "at": "50%"]), ("ripple_delete", ["from": 1, "to": 2]), ("batch", ["ops": [["op": "add_solid", "color": "red", "duration": 1]]])]
        for (name, more) in calls {
            let b = try Bench.colors(), t = Talk(b), args = JSON.object(more.merging(["project": "trip"]) { a, _ in a })
            // (The text was made last, and “last” to delete is only certain without it.)
            if name == "delete_clips" { b.ok(["op": "delete_clips", "clip": "c6"]) }
            #expect(!t.call(name, args).text.contains("You sent"))
            let once = try b.comp, two = t.call(name, args).text, three = t.call(name, args).text
            #expect(two.contains("You sent exactly this just before, so it was done twice.") && !two.contains("twice now"), "\(two)")
            #expect(three.contains(#"You sent exactly this 3 times now, and it was done each time. If once was meant: undo {"project": "trip", "steps": 2}."#), "\(three)")
            _ = t.call("undo", ["project": "trip", "steps": 2])
            #expect(try b.comp == once, "\(name)")
        }
        // What somebody else did in between isn't to go with it.
        let d = try Bench.colors(), v = Talk(d), add: JSON = ["project": "trip", "color": "teal", "duration": 1]
        for _ in 0..<2 { _ = v.call("add_solid", add) }
        d.ok(["op": "add_text", "text": "Mine", "at": 5])
        #expect(v.call("add_solid", add).text.contains("3 times now, and it was done each time. If once was meant, take this one back with undo."))
        _ = v.call("delete_clips", ["project": "trip", "clip": "c1"]); d.ok(["op": "set", "clip": "c2", "opacity": 50])
        let gone = v.call("set", ["project": "trip", "clip": "c1", "opacity": 50]).text
        #expect(gone.contains("You deleted c1 before.") && !gone.contains("undo"), "\(gone)")
        // A copy can't be taken back with undo.
        let b = try Bench.colors(), t = Talk(b)
        _ = t.call("duplicate_project", ["project": "trip"])
        let r = t.call("duplicate_project", ["project": "trip"]).text
        #expect(r.contains("one copy more now. One is enough: go on with trip-copy-2.") && !r.contains("undo"), "\(r)")
        // A montage that takes the place of the one before is there once, and so are effects.
        let c = try Bench.trip(), u = Talk(c)
        c.ok(["op": "import_media", "files": [.string(Material.beach.path), .string(Material.street.path), .string(Material.song.path)]])
        for (name, args) in [("cut_to_beat", ["project": "trip", "beats": 4, "duration": 4]), ("style", ["project": "trip", "clip": "main lane", "style": "dreamy", "replace": true])] as [(String, JSON)] {
            _ = u.call(name, args)
            for _ in 0..<2 { let r = u.call(name, args).text; #expect(r.contains("This took the place of that, so it is there once.") && !r.contains("twice") && !r.contains("undo"), "\(r)") }
        }
    }

    /// “last” is another clip once the last one is gone. Where it can be two of them the same call asks which, and that something was done before is no answer.
    @Test func aQuestionIsNotDone() throws {
        for args in [["project": "trip", "clip": "last"], ["project": "trip", "ops": [["op": "delete_clips", "clip": "last"]]]] as [[String: JSON]] {
            let b = try Bench.colors(), t = Talk(b), name = args["ops"] == nil ? "delete_clips" : "batch"
            // (Words like those that say that something is gone.)
            b.ok(["op": "set", "clip": "c6", "text": "There is no end"])
            b.ok(["op": "add_solid", "color": "teal", "duration": 1])
            #expect(t.call(name, .object(args)).text.contains("Deleted c7"))
            for _ in 0..<2 { let r = t.call(name, .object(args)); #expect(r.bad && r.text.contains(#"“last” can be c6 “There is no end”, which was made last, or c5 “Solid”, the last one on the main lane. Send delete_clips {"project": "trip", "clip": "c6"} or"#), "\(r.text)") }
            #expect(try b.comp.clips.count == 6)
        }
    }

    /// The person took it back, deleted it or changed it by hand, and asked for it once more. “Done twice: take this one back with undo” took it away again.
    @Test func whatSomebodyElseChangedIsDoneAnew() throws {
        let hi: JSON = ["project": "trip", "text": "Hi", "at": 5, "duration": 1], half: JSON = ["project": "trip", "clip": "c1", "opacity": 50], end: JSON = ["project": "trip", "clip": "c5", "start_offset": 0.5, "end_offset": 0.5]
        let all: [(name: String, args: JSON, other: JSON)] = [("trim", end, ["op": "undo"]), ("add_text", hi, ["op": "delete_clips", "clip": "c7"]), ("set", half, ["op": "set", "clip": "c1", "opacity": 80])]
        let b = try all.map { _ in try Bench.colors() }, t = b.map { Talk($0) }
        let d = try Bench.colors(), v = Talk(d); _ = v.call("trim", ["project": "trip", "clip": "c1", "duration": 1])
        // (In the file there are whole seconds.)
        func wait() { Thread.sleep(forTimeInterval: 1.1) }
        wait(); for (i, c) in all.enumerated() { _ = t[i].call(c.name, c.args) }
        let look: JSON = ["project": "trip", "at": 5]; _ = t[2].call("render_frame", look)
        let c = try Bench.colors(), u = Talk(c); _ = u.call("set", half); _ = u.call("undo", ["project": "trip"])
        #expect(v.call("trim", ["project": "trip", "clip": "c2", "start": 1.5, "end": 2.5]).text.hasPrefix("c2")); d.ok(["op": "undo"])
        wait(); for (i, c) in all.enumerated() { b[i].ok(c.other) }
        // What undo took back is only there for redo as long as nobody changed anything.
        c.ok(["op": "delete_clips", "clip": "all"]); #expect(!u.call("read_project", ["project": "trip"]).text.contains("redo"))
        // The trim whose range is to go is taken back already, and the one before it stays.
        #expect(!v.call("delete_range", ["project": "trip", "from": 1.5, "to": 2.5]).text.contains("taken back"))
        #expect(try d.clip("c1").duration == 1)
        // (It isn't to be seen at that moment, and there is more to look at than that.)
        let seen = t[2].call("render_frame", look)
        #expect(seen.text.hasPrefix("The project “Trip” at 5 s") && seen.parts.count > 1 && t[2].call("render_frame", look).text.contains("nothing was changed since"), "\(seen.text)")
        for (i, c) in all.enumerated() { let r = t[i].call(c.name, c.args); #expect(!r.bad && !r.text.contains("You ") && !r.text.contains("undo."), "\(r.text)") }
        #expect(t[0].call("trim", end).text.hasPrefix("That is done: the same call did it before."))
        // With the clip itself gone it isn't done, and undo doesn't bring it back.
        b[0].ok(["op": "undo", "steps": 3])
        #expect(t[0].call("trim", end).text.hasPrefix("Error: There is no clip “c5”"))
        b[0].ok(["op": "redo"]); wait(); _ = t[0].call("delete_clips", ["project": "trip", "clip": "c5"]); b[0].ok(["op": "undo", "steps": 2])
        #expect(t[0].call("flip", ["project": "trip", "clip": "c5"]).text.contains("You deleted c5 before. What is added new has a new id."))
    }

    /// A command by the name another program has for it was as if nothing had happened: the undo after it was for the call before.
    @Test func otherNamesAreRememberedToo() throws {
        let b = try Bench.colors(), t = Talk(b), c3: JSON = ["project": "trip", "clip": "c3"], cut: JSON = ["project": "trip", "clip": "c5", "start": 8.5]
        _ = t.call("trim", cut); _ = t.call("flip", c3); _ = t.call("undo", ["project": "trip"])
        #expect(!t.call("trim", cut).text.contains("took it back"))
        #expect(t.call("flip", c3).text.contains("You did exactly this before and took it back."))
        // The same words aren't the same video when something else was done in between, or taken back with it.
        let fourth: JSON = ["project": "trip", "clip": "c4"], later: JSON = ["project": "trip", "clip": "c6", "by": 1]
        for (steps, between, same) in [(1, false, true), (1, true, false), (2, false, false)] {
            let b = try Bench.colors(), t = Talk(b)
            _ = t.call("move", later); _ = t.call("delete_clips", fourth); _ = t.call("undo", ["project": "trip", "steps": .num(steps)])
            if between { _ = t.call("move", later) }
            let r = t.call("delete_clips", fourth).text
            #expect(r.contains("You did exactly this before and took it back.") && r.contains("It came out the same this time.") == same, "\(r)")
        }
        // Both are done with set, and are two things all the same.
        #expect(!t.call("mute", c3).text.contains("You sent") && t.call("flip", ["clip": "c4"]).text.contains("c4 “Solid”: mirrored left to right, so scale.x is -100% now"))
        // The second half of "undo, then delete_range".
        _ = t.call("trim", ["project": "trip", "clip": "c2", "start": 2.5, "end": 3.5])
        #expect(t.call("ripple_delete", ["project": "trip", "from": 2.5, "to": 3.5]).text.contains("taken back first"))
        // What is seen after it is new, although it looks the same.
        let look: JSON = ["project": "trip", "at": 0.5]
        _ = t.call("render_frame", look); _ = t.call("flip", ["project": "trip", "clip": "c4"])
        #expect(!t.call("render_frame", look).text.contains("Nothing was changed"))
    }

    /// A song that was analyzed twice was “done twice”, with the advice to undo. Undo passes such a step by, and took the song away.
    @Test func whatIsFoundInAFileIsNoStep() throws {
        let b = try Bench.trip(), t = Talk(b), beats: JSON = ["project": "trip", "media": "m1", "find": "beats"], hi: JSON = ["project": "trip", "text": "Hi", "at": 0]
        _ = t.call("add_clip", ["project": "trip", "media": .string(Material.song.path)]); _ = t.call("add_text", hi)
        for _ in 0..<3 { let r = t.call("analyze_media", beats); #expect(!r.bad && !r.text.contains("undo") && !r.text.contains("twice"), "\(r.text)") }
        // It is the change before it that was taken back.
        #expect(t.call("undo", ["project": "trip"]).text.hasPrefix("Undid: Add text"))
        #expect(!t.call("analyze_media", beats).text.contains("took it back") && t.call("add_text", hi).text.contains("You did exactly this before and took it back."))
        // Neither does a batch save anything then, or keep a way back open.
        let c = try Bench.trip(), u = Talk(c), song: JSON = ["project": "trip", "files": .string(Material.song.path)]
        _ = u.call("import_media", song); _ = u.call("add_text", hi); _ = u.call("undo", ["project": "trip"])
        let one = u.call("batch", ["project": "trip", "label": "Listen", "ops": [["op": "analyze_media", "media": "m1", "find": "beats"]]]).text
        #expect(one.hasPrefix("“Listen”: 1 step done:\n"), "\(one)")
        #expect(u.call("redo", ["project": "trip"]).bad && !u.call("read_project", ["project": "trip"]).text.contains("redo"))
        #expect(try u.call("undo", ["project": "trip"]).text.hasPrefix("Undid: Import “song”") && c.project.media.isEmpty)
        // And a trim that somebody meant to take back is still the last thing.
        let d = try Bench.colors(), v = Talk(d)
        _ = v.call("import_media", song); _ = v.call("trim", ["project": "trip", "clip": "c2", "start": 2.5, "end": 3.5])
        Thread.sleep(forTimeInterval: 1.1); _ = v.call("analyze_media", beats)
        #expect(v.call("delete_range", ["project": "trip", "from": 2.5, "to": 3.5]).text.contains("taken back first"))
    }

    /// "You are finished", before anything was made or while something was wrong, was the end of the work.
    @Test func nothingIsFinishedYet() throws {
        let t = Talk(Bench()), end = "You are finished"
        for name in ["guide", "list_projects"] {
            for i in 0..<3 { let r = t.call(name, [:]).text; #expect(!r.contains(end) && (i == 0 || r.contains("Nothing is made yet. Next: create_project")), "\(r.prefix(300))") }
        }
        let b = try Bench.trip(), u = Talk(b)
        #expect(!u.call("list_titles", [:]).bad && u.call("list_projects", [:]).text.contains("trip") && u.call("list_projects", [:]).text.contains(#"Go on with a project: read_project {"project": "trip"}"#))
        // A file was looked at, and lies there unused.
        b.ok(["op": "import_media", "files": [.string(Material.sunset.path), .string(Material.song.path)]])
        for i in 0..<3 { let r = u.call("look_at_media", ["project": "trip", "media": "m2"]).text; #expect(!r.contains(end) && !r.contains("export_video") && !r.contains("The picture is the one") && (i == 0 || r.contains(#"Next: add_clip {"project": "trip", "media": "m1, m2""#)), "\(r)") }
        // Something is wrong. The call that puts it right stays in the answer.
        b.ok(["op": "add_clip", "media": "m1"]); b.ok(["op": "add_clip", "media": "m2", "at": 0, "duration": 9])
        let problem = b.ok(["op": "check", "quick": true]).message, call = try #require(problem.range(of: "→ ").map { String(problem[$0.upperBound...].prefix { $0 != "\n" }) })
        for i in 0..<3 { let r = u.call("check", ["project": "trip", "quick": true]).text; #expect(!r.contains(end) && (i == 0 || r.contains("There is still a problem: The picture ends at") && r.contains("Next: \(call).")), "\(r)") }
        for _ in 0..<2 { _ = u.call("update_project", ["project": "trip", "format": "vertical"]) }
        let again = u.call("update_project", ["project": "trip", "format": "vertical"]).text
        #expect(again.contains("There is still a problem: ") && !again.contains("export_video"), "\(again)")
    }

    /// The third time it was a mistake again, with the advice to change the call.
    @Test func deletedAgainAndAgain() throws {
        let b = try Bench.colors(), t = Talk(b, tools: .all)
        for (name, args) in [("delete_clips", ["project": "trip", "clip": "main lane"]), ("delete_project", ["project": "trip"])] as [(String, JSON)] {
            #expect(!t.call(name, args).bad)
            for _ in 0..<3 { let r = t.call(name, args); #expect(!r.bad && r.text.hasPrefix("That is done: the same call took it away before.") && !r.text.contains("Next:"), "\(r.text)") }
        }
        // With nothing left the next step would put back what was deleted.
        for (name, args) in [("delete_clips", ["project": "trip", "clip": "all"]), ("batch", ["project": "trip", "ops": [["op": "delete_clips", "clip": "c2"]]])] as [(String, JSON)] {
            let b = try Bench.trip(), t = Talk(b)
            _ = t.call("add_clip", ["project": "trip", "media": .string(Material.beach.path)])
            #expect(!t.call(name, args).bad)
            for _ in 0..<3 { let r = t.call(name, args); #expect(!r.bad && r.text.hasPrefix("That is done: the same call ") && r.text.contains("empty timeline") && !r.text.contains("Next:") && !r.text.contains("export_video"), "\(r.text)") }
        }
        // Where nothing was before either, it is still to be filled.
        let c = try Bench.trip(), v = Talk(c), one: JSON = ["project": "trip", "ops": [["op": "remove_media", "media": "m1"]]]
        _ = v.call("import_media", ["project": "trip", "files": [.string(Material.beach.path), .string(Material.street.path)]]); _ = v.call("batch", one)
        for _ in 0..<2 { let r = v.call("batch", one); #expect(!r.bad && r.text.hasPrefix("That is done: the same call did it before. ") && r.text.contains("Next: add_clip"), "\(r.text)") }
        // Nothing was taken away by a call that never had anything to delete.
        let e = try Bench.trip(), u = Talk(e)
        for _ in 0..<3 { #expect(!u.call("delete_clips", ["project": "trip", "clip": "all"]).text.contains("took it away")) }
        _ = u.call("delete_clips", ["project": "trip", "clip": "c9"]); e.ok(["op": "add_text", "text": "Hi"])
        #expect(u.call("delete_clips", ["project": "trip", "clip": "c9"]).text.hasPrefix("Error: There is no clip “c9”"))
        // One of two was brought back, or there is another one of that name: it isn't done.
        let g = try Bench.colors(), w = Talk(g), both: JSON = ["project": "trip", "clip": "c3, c4"], words: JSON = ["project": "trip", "clip": "Hello, Bye"]
        _ = w.call("delete_clips", both); _ = w.call("undo", ["project": "trip"]); g.ok(["op": "delete_clips", "clip": "c3"])
        #expect(w.call("delete_clips", both).text.hasPrefix("Error: There is no clip “c3”"))
        g.ok(["op": "add_text", "text": "Bye", "at": 4]); _ = w.call("delete_clips", words)
        #expect(w.call("delete_clips", words).text.hasPrefix("That is done: the same call took it away before."))
        g.ok(["op": "add_text", "text": "Bye", "at": 5])
        #expect(w.call("delete_clips", words).text.hasPrefix("Error: There is no clip “Hello”"))
    }

    /// The end is there already, or nothing is left after it: that isn't a mistake to put right.
    @Test func doneAndNotPossibleOnceMore() throws {
        let trim: JSON = ["project": "trip", "clip": "c2", "start_offset": 0.5, "end_offset": 0.5]
        for (name, args) in [("trim", trim), ("trim", ["project": "trip", "clip": "all", "end": 7]), ("delete_clips", ["project": "trip", "clip": "all", "except": "c2"]),
                             ("batch", ["project": "trip", "ops": [["op": "trim", "clip": "all", "end": 7], ["op": "set", "clip": "c1", "opacity": 50]]])] as [(String, JSON)] {
            let b = try Bench.colors(), t = Talk(b)
            #expect(!t.call(name, args).bad)
            let row = try b.row(), two = t.call(name, args), three = t.call(name, args)
            #expect(!two.bad && two.text.hasPrefix("That is done: the same call did it before.\nThe video has no "), "\(two.text)")
            #expect(!three.bad && three.text.hasPrefix("Nothing changed, and this was the 3rd time."), "\(three.text)")
            #expect(try b.row() == row)
        }
        // A batch with a step that fails isn't done, however often it is sent.
        let half: JSON = ["project": "trip", "atomic": false, "ops": [["op": "set", "clip": "c1", "opacity": 50], ["op": "add_clip", "media": "m9"]]], h = Talk(try Bench.colors())
        for i in 0..<4 { let r = h.call("batch", half).text; #expect(i == 0 || r.contains("Step 2 (add_clip)") && r.hasSuffix("Correct it, or leave it out.") && r.contains("There is no media “m9”") && !r.contains("it is done"), "\(r)") }
        // After something else it is a mistake, by whomever that was.
        for mine in [true, false] {
            let b = try Bench.colors(), t = Talk(b), other: JSON = ["project": "trip", "clip": "c4", "opacity": 50]
            _ = t.call("trim", trim)
            if mine { _ = t.call("set", other) } else { b.ok(["op": "set", "clip": "c4", "opacity": 50]) }
            #expect(t.call("trim", trim).text.hasPrefix("Error: c2 “Solid” would be empty"))
        }
    }

    /// "You are finished" was the answer to a file that was imported again and again, and lay there unused all the time.
    @Test func theSameImportAgain() throws {
        let b = try Bench.trip(), t = Talk(b), files: JSON = ["project": "trip", "files": [.string(Material.beach.path), .string(Material.street.path)]]
        #expect(t.call("import_media", files).text.contains("Next: add_clip"))
        for _ in 0..<2 {
            let again = t.call("import_media", files)
            #expect(!again.text.contains("You are finished") || again.text.contains("Next: add_clip"), "\(again.text)")
        }
        #expect(t.call("import_media", files).text.hasPrefix("The import is finished. Next: add_clip {\"project\": \"trip\", \"media\": \""))
    }

    /// Who begins a project anew needs its files again. That was a generator to begin with, and the same project was made ten times more.
    @Test func theSameProjectAgain() throws {
        let b = try Bench.trip(), t = Talk(b), new: JSON = ["name": "City Night", "format": "vertical", "fps": 30], path = Material.beach.path
        _ = t.call("create_project", new)
        _ = t.call("import_media", ["project": "city-night", "files": [.string(path)]])
        _ = t.call("add_clip", ["project": "city-night", "media": "m1"])
        #expect(t.call("create_project", new).text.contains("is there"))
        let fresh = t.call("create_project", new), again = t.call("create_project", new)
        #expect(fresh.text.contains("A new project") && again.text == "The project is finished. Next: import_media {\"project\": \"city-night-2\", \"files\": [\"\(path)\"]}.", "\(fresh.text)\n\(again.text)")
        #expect(!t.call("import_media", ["project": "city-night-2", "files": [.string(path)]]).bad)
        // Another one has other files. A path with a comma in it stays one.
        for _ in 0..<3 { #expect(!t.call("create_project", ["name": "Beach"]).text.contains(path)) }
        let comma = Material.folder.appendingPathComponent("Rome, Italy.mov"), rome: JSON = ["name": "Rome"]
        try? FileManager.default.copyItem(at: Material.beach, to: comma)
        _ = t.call("create_project", rome); _ = t.call("import_media", ["project": "rome", "files": .string(comma.path)]); _ = t.call("add_clip", ["project": "rome", "media": "m1"])
        let last = (0..<3).map { _ in t.call("create_project", rome).text }.last ?? ""
        #expect(last.contains("\"files\": [\"\(comma.path)\"]"), "\(last)")
    }

    /// Several conversations can share one server: the next one hasn't seen the picture that the one before it got.
    @Test func afterAWhileItIsANewQuestion() throws {
        let look = try #require(Op.find("render_frame")), args: [String: JSON] = ["project": "trip", "at": 1], from = Date()
        let picture = CommandResult("trip at 1 s", project: "trip", picture: Data([0x89, 1, 2]))
        var echo = Echo()
        func ask(_ after: Double) -> CommandResult { echo.hear(look, args, picture, at: from + after) { _ in CommandResult("one clip", data: ["clips": 1]) } }
        #expect(ask(0).picture != nil)
        #expect(ask(5).picture == nil)
        #expect(ask(100).picture == nil)
        #expect(ask(230).picture != nil)
    }

    /// When a server starts anew it still knows what project it worked on, by which names, and what advice it gave last.
    @Test func whatGoesAlong() throws {
        let trim = try #require(Op.find("trim")), cut = try #require(Op.find("delete_range")), now = Date()
        var echo = Echo()
        _ = echo.hear(trim, ["project": "My Trip", "from": 1, "to": 2], CommandResult("Kept 1–2 s.", project: "trip", data: ["kept": [1, 2]]), at: now) { _ in CommandResult("one clip") }
        echo.told = true
        let old = echo, new = try JSONDecoder().decode(Echo.self, from: JSONEncoder().encode(old))
        for e in [old, new] {
            #expect(e.project == "trip" && e.told && e.last(of: ["other", "trip"]) == "trip")
            #expect(e.forgotUndo(cut, ["project": "My Trip", "from": 1, "to": 2]) { _ in now.timeIntervalSince1970 } == "trip")
            #expect(e.forgotUndo(cut, ["from": 1, "to": 3]) { _ in now.timeIntervalSince1970 } == nil)
        }
        #expect(try JSONDecoder().decode(Echo.self, from: JSONEncoder().encode(Echo())).project == nil)
    }

    /// The same for its engine: what was taken out of a video on purpose isn't asked for again, and what a file shows isn't looked up twice.
    @Test func whatWasFoundOutGoesAlong() throws {
        let b = try Bench.trip(), check: JSON = ["op": "check", "project": "trip"], look: JSON = ["op": "analyze_media", "project": "trip", "media": "m1", "find": "content"]
        b.ok(["op": "import_media", "files": [.string(Material.beach.path), .string(Material.sunset.path)]])
        b.ok(["op": "delete_clips", "clip": .string(b.ok(["op": "add_clip", "media": "m1, m2"]).clips.last ?? "")])
        b.ok(look)
        func next(_ n: CommandEngine.Notes?) throws -> CommandEngine {
            let e = CommandEngine(host: FileHost(store: b.store))
            if let n { e.notes = try JSONDecoder().decode(CommandEngine.Notes.self, from: JSONEncoder().encode(n)) }
            return e
        }
        let new = try next(b.engine.notes), other = try next(nil)
        #expect(!b.ok(check).all.contains("isn't in the video") && !new.run(check, who: "tester").all.contains("isn't in the video") && other.run(check, who: "tester").all.contains("isn't in the video"))
        #expect(new.tools.found.seen.count == b.engine.tools.found.seen.count && other.tools.found.seen.isEmpty)
        #expect(new.run(look, who: "tester").message == b.ok(look).message)
    }

    @Test func aForgottenProject() throws {
        let b = try Bench.colors(), t = Talk(b)
        try b.store.create(Project(id: "later", name: "Later", width: 100, height: 100, fps: 30))
        #expect(t.call("set", ["clip": "c1", "opacity": 50]).text.contains("needs “project”"))
        _ = t.call("read_project", ["project": "trip"])
        let one = t.call("set", ["clip": "c1", "opacity": 50]), two = t.call("set", ["clip": "c1", "opacity": 60])
        #expect(!one.bad && one.text.contains("goes on with “trip”") && !two.bad && !two.text.contains("goes on"), "\(one.text) \(two.text)")
        #expect(!t.call("batch", ["ops": [["op": "set", "clip": "c1", "opacity": 70]]]).bad)
        #expect(try b.clip("c1").prop("opacity").value.number == 70)
        // The one it worked on is gone, and only another is left.
        b.ok(["op": "delete_project", "project": "later"]); _ = t.call("duplicate_project", ["project": "trip", "name": "Rest"]); _ = t.call("delete_project", ["project": "trip"])
        #expect(t.call("add_text", ["text": "New", "at": 5]).text.contains("goes on with “rest”"))
    }

    /// The project that is named is the one that changes, wherever its name stands: in a box with the other arguments, in a step of a batch, beside a fade that
    /// is two steps.
    @Test func theProjectThatIsNamed() throws {
        let b = try Bench.colors(), t = Talk(b)
        _ = t.call("duplicate_project", ["project": "trip", "name": "Other"])
        func clips(_ id: ID) throws -> [Clip] { try b.store.load(id).mainComp.clips }
        for (i, c) in ([("add_text", ["arguments": ["project": "trip", "text": "A", "at": 20]]), ("add_text", ["input": #"{"project": "trip", "text": "B", "at": 25}"#]), ("command", ["command": "add_text", "args": ["projectId": "trip", "text": "C", "at": 30]]),
                        ("batch", ["ops": [["name": "add_text", "arguments": ["project": "trip", "text": "D", "at": 35]]]]), ("batch", ["project": "other", "ops": [["op": "add_text", "params": ["project": "trip", "text": "E", "at": 40]]]])] as [(String, JSON)]).enumerated() {
            _ = t.call("read_project", ["project": "other"])
            let r = t.call(c.0, c.1)
            #expect(try !r.bad && !r.text.contains("Without “project”") && clips("trip").count == 7 + i && clips("other").count == 6, "\(c): \(r.text)")
        }
        // Without one a step goes on with the last one used, and after a step that names another with that.
        _ = t.call("read_project", ["project": "other"])
        let r = t.call("batch", ["ops": [["op": "add_text", "text": "F", "at": 20], ["op": "add_text", "project": "trip", "text": "G", "at": 45], ["op": "add_text", "text": "H", "at": 50]]])
        #expect(try !r.bad && clips("other").count == 7 && clips("trip").count == 13, "\(r.text)")
        _ = t.call("read_project", ["project": "other"])
        let one = t.call("fade", ["project": "trip", "in": 0.5, "out": 1]), isLeft = try clips("other").allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil }
        #expect(try !one.bad && isLeft && clips("trip").contains { $0.transitionIn?.duration == 0.5 } && clips("trip").contains { $0.transitionOut?.duration == 1 }, "\(one.text)")
        let two = t.call("batch", ["project": "other", "ops": [["op": "fade", "in": 0.5, "out": 1], ["op": "add_text", "text": "I", "at": 30]]])
        #expect(try two.text.hasPrefix("2 steps done") && two.text.contains("1. add_transition: The whole video fades in") && clips("other").contains { $0.transitionOut?.duration == 1 }, "\(two.text)")
    }

    /// The ids are the same ones in every project. What was done in one of them says nothing about another.
    @Test func twoProjectsByTurns() throws {
        let b = try Bench.colors(), t = Talk(b)
        func trip(_ name: String, _ args: [String: JSON] = [:]) -> String { t.call(name, .object(args.merging(["project": "trip"]) { a, _ in a })).text }
        func other(_ name: String, _ args: [String: JSON] = [:]) -> String { t.call(name, .object(args.merging(["project": "other"]) { a, _ in a })).text }
        _ = trip("duplicate_project", ["name": "Other"])
        // The trim that is taken back is one in the same project.
        _ = trip("trim", ["clip": "c5", "duration": 1]); _ = other("trim", ["clip": "c2", "start": 2.5, "end": 3.5])
        #expect(try !trip("delete_range", ["from": 2.5, "to": 3.5]).contains("taken back") && b.clip("c5").duration == 1)
        // So is the clip that was deleted.
        b.ok(["op": "delete_clips", "clip": "c6"]); _ = other("delete_clips", ["clip": "c6"])
        let gone = trip("set", ["clip": "c6", "opacity": 50])
        #expect(gone.contains("There is no clip “c6”") && !gone.contains("You deleted"), "\(gone)")
        // And what comes after an undo.
        let next = #"add_transition {"project": "trip", "transition": "crossfade", "clip": "all"}"#
        #expect(trip("add_transition", ["transition": "crossfade", "at": "end"]).contains("undo, then \(next)"))
        #expect(!other("undo").contains("Next:") && trip("undo").hasSuffix("\nNext: \(next)"))
        // Two empty ones: a text that was added and deleted, and the way back to one.
        let c = Bench(), u = Talk(c), hi: [String: JSON] = ["text": "Hi", "at": 0]
        for n in ["One", "Two"] { _ = u.call("create_project", ["name": .string(n)]); _ = u.call("add_text", .object(hi.merging(["project": .string(n.lowercased())]) { a, _ in a })) }
        _ = u.call("delete_clips", ["project": "two", "clip": "c1"]); _ = u.call("set", ["project": "one", "clip": "c1", "set": ["text": "Hallo"]])
        let more = u.call("add_text", .object(hi.merging(["project": "one"]) { a, _ in a })).text
        #expect(more.hasPrefix("Added c2") && !more.contains("deleted"), "\(more)")
        _ = u.call("undo", ["project": "one", "steps": 3]); _ = u.call("add_text", ["project": "two", "text": "Bye"])
        #expect(u.call("read_project", ["project": "one"]).text.hasPrefix(#"The timeline is empty, and 3 steps were taken back with undo. To have them back: redo {"project": "one", "steps": 3}."#))
        // A batch for one that only changes the other one is taken back there.
        let red = (0..<3).map { _ in u.call("batch", ["project": "one", "ops": [["op": "add_solid", "project": "two", "color": "red", "duration": 1]]]).text }
        #expect(red[2].contains(#"If once was meant: undo {"project": "two", "steps": 2}."#), "\(red[2])")
        // One for both is a change in each of them.
        let both = (0..<3).map { _ in u.call("batch", ["ops": .array(["one", "two"].map { ["op": "add_solid", "project": .string($0), "color": "blue", "duration": 1] })]).text }
        #expect(both[0].hasPrefix("2 steps done, saved as one change in each project (one, two):") && both[1].contains(#"If once was meant: undo {"project": "one"} and undo {"project": "two"}."#), "\(both)")
        #expect(both[2].contains(#"If once was meant: undo {"project": "one", "steps": 2} and undo {"project": "two", "steps": 2}."#), "\(both[2])")
    }

    /// The name of two projects means the one that was worked on last. Deleting goes by the id alone: sent twice, the call took the other one as well.
    @Test func twoProjectsOfOneName() throws {
        let b = Bench(), t = Talk(b, tools: .all), new: JSON = ["name": "Trip"]
        func add(_ project: JSON, _ text: String) -> String { t.call("add_text", ["project": project, "text": .string(text), "at": 0]).text }
        func texts(_ id: ID) throws -> [String] { try b.store.load(id).mainComp.clips.compactMap { $0.prop("text").value.text } }
        _ = t.call("create_project", new); _ = add("trip", "Old")
        for _ in 0..<2 { _ = t.call("create_project", new) }
        let r = add("Trip", "New")
        #expect(try texts("trip") == ["Old"] && texts("trip-2") == ["New"] && r.contains("“Trip” was taken as trip-2, the one you worked on last. trip is called that too."), "\(r)")
        // It is said once, and the id is the id.
        #expect(try !add("Trip", "More").contains("was taken as") && add("trip", "Very old").hasPrefix("Added") && texts("trip") == ["Old", "Very old"])
        // The steps of a batch mean the same one.
        _ = t.call("read_project", ["project": "trip-2"])
        for (i, j) in ([["project": "Trip", "ops": [["op": "add_text", "project": "Trip", "text": "A", "at": 9]]], ["ops": [["op": "add_text", "project": "trip-2", "text": "B", "at": 9], ["op": "add_text", "project": "Trip", "text": "C", "at": 9]]],
                       ["ops": [["op": "add_text", "arguments": ["project": "Trip", "text": "D", "at": 9]], ["op": "add_text", "text": "E", "at": 9]]]] as [JSON]).enumerated() {
            let r = t.call("batch", j)
            #expect(try !r.bad && texts("trip").count == 2 && texts("trip-2").count == 3 + 2 * i, "\(r.text)")
        }
        // Whoever didn't work on either is asked.
        #expect(!b.engine.run(["op": "add_text", "project": "Trip", "text": "?"], who: "x").ok)
        b.ok(["op": "duplicate_project", "project": "trip-2", "name": "Trip"])
        let which = t.call("delete_project", ["project": "Trip"])
        #expect(which.bad && which.text.contains("“Trip” fits 3 projects: ") && which.text.contains("If one of them is to go, name it by its id.") && b.store.list().count == 3, "\(which.text)")
        #expect(!t.call("delete_project", ["project": "trip"]).bad && t.call("delete_project", ["project": "trip"]).text.hasPrefix("That is done"))
        #expect(b.store.list().map(\.id).sorted() == ["trip-2", "trip-3"])
        // One that got another name isn't meant by its old one, as long as there is one that has it.
        let c = Bench(), u = Talk(c)
        _ = u.call("create_project", new); _ = u.call("add_text", ["project": "trip", "text": "Old"]); _ = u.call("update_project", ["project": "trip", "name": "Holiday"]); _ = u.call("create_project", new)
        #expect(u.call("add_text", ["project": "Trip", "text": "New"]).text.hasPrefix("Added c1"))
        let holiday = (0..<2).map { _ in u.call("delete_project", ["project": "Holiday"]).text }[1]
        #expect(holiday.contains("trip is called “Holiday”") && holiday.contains("project  Its id (needed)"), "\(holiday)")
    }

    // MARK: What two small models sent, again and again

    /// They fill in every argument: "at": "0" and "side": "start" say nothing next to a list of clips. Before, the first of them faded in and no cut had anything.
    @Test func filledInPlacesOfTransitions() throws {
        let b = try Bench.colors(), cuts: (Bench) throws -> [ID] = { try $0.comp.clips.filter { $0.transitionIn != nil }.map(\.id) }
        let r = b.ok(["op": "add_transition", "project": "Trip", "at": "0", "clip": "c1, c2, c3, c4", "side": "start", "transition": "crossfade"])
        #expect(try cuts(b) == ["c2", "c3", "c4"] && r.warnings.contains { $0.contains("3 cuts between them") }, "\(r.all)")
        for j in [["clip": "all", "at": 0, "side": "both"], ["clip": "c1, c2", "at": 0, "side": "both"]] as [[String: JSON]] {
            let b = try Bench.colors()
            b.ok(.object(j.merging(["op": "add_transition", "transition": "glitch"]) { a, _ in a }))
            #expect(try cuts(b) == (j["clip"] == "all" ? ["c2", "c3", "c4", "c5"] : ["c2"]) && b.comp.clips.allSatisfy { $0.transitionOut == nil }, "\(j)")
        }
        // A fade by its name stays where it was put. A crossfade joins, and there is nothing before the start: c6 came in alone, and the answer said that
        // all of the video did.
        let c = try Bench.colors()
        c.ok(["op": "add_transition", "at": "0", "clip": "c1, c2", "transition": "fade in"])
        #expect(try !cuts(c).contains("c2") && cuts(c).contains("c1"))
        c.ok(["op": "undo"])
        c.no(["op": "add_transition", "at": "0", "clip": "c1, c6", "transition": "crossfade"], "Nothing comes before c1", "fade from black")
        #expect(try cuts(c).isEmpty)
        c.ok(["op": "add_transition", "at": "0", "clip": "c1, c6", "transition": "fade in"])
        #expect(try Set(cuts(c)) == ["c1", "c6"])
    }

    /// "If the cuts were meant: undo, then add_transition {…}": the model took its fade back, saw that something was gone, and took its effect back as
    /// well. The undo says what comes now.
    @Test func whatFollowsAnUndo() throws {
        let b = try Bench.colors(), t = Talk(b), fade: JSON = ["project": "trip", "transition": "crossfade", "clip": "all", "at": "end"]
        let next = #"add_transition {"project": "trip", "transition": "crossfade", "clip": "all"}"#
        _ = t.call("add_effect", ["project": "trip", "clip": "c2", "effect": "vhs"])
        #expect(t.call("add_transition", fade).text.contains("undo, then \(next)"))
        let r = t.call("undo", ["project": "trip"]).text
        #expect(r.hasPrefix("Undid: ") && r.hasSuffix("\nNext: \(next)"), "\(r)")
        // Once. After that it is an undo like any other, also when something was changed in between.
        #expect(!t.call("redo", ["project": "trip"]).text.contains("Next:") && !t.call("undo", ["project": "trip"]).text.contains("Next:"))
        _ = t.call("add_transition", fade)
        _ = t.call("set", ["project": "trip", "clip": "c1", "opacity": 50])
        #expect(!t.call("undo", ["project": "trip"]).text.contains("Next:"))
        // The call goes to its last brace. Those in a text don't count, and neither does a call that comes later.
        #expect(Echo.advised(#"undo, then: trim {"clip": "c1", "set": {"text": "a } \" {"}}. See get_clip {"clip": "c1"}."#) == #"trim {"clip": "c1", "set": {"text": "a } \" {"}}"#)
        #expect(Echo.advised(#"undo, then add_generator with “after”. See get_clip {"clip": "c1"}"#) == nil && Echo.advised(#"undo, then trim {"clip": "c1""#) == nil && Echo.advised("undo brings it back") == nil)
    }

    /// Everything was taken back at once, and after that the project was “created” six times, each time with the advice to fill it.
    @Test func aProjectEmptiedByUndo() throws {
        let b = Bench(), t = Talk(b), dreams: JSON = ["name": "Dreams", "format": "1920x1080", "fps": 30]
        func clips() throws -> Int { try b.engine.host.load("dreams").mainComp.clips.count }
        _ = t.call("create_project", dreams)
        for s in ["One", "Two"] { _ = t.call("add_text", ["project": "dreams", "text": .string(s)]) }
        _ = t.call("undo", ["project": "dreams", "steps": 10])
        let back = #"The project dreams is there, but empty: you took 2 steps back with undo. To have all of that back: redo {"project": "dreams", "steps": 2}."#
        #expect(t.call("create_project", dreams).text.hasPrefix(back))
        // Said in the same words each time, and with “created” in them, it was created 29 times. From the second time on there is one step to take.
        for _ in 0..<3 {
            let r = t.call("create_project", dreams).text
            #expect(r == #"Creating the project is finished: dreams is ready, and empty. The next step is to have the 2 steps back that you took back with undo: redo {"project": "dreams", "steps": 2}. Or put something new on it: add_clip for files, add_generator for a background, add_title for words."#, "\(r)")
        }
        #expect(!t.call("redo", ["project": "dreams", "steps": 2]).bad)
        #expect(try clips() == 2)
        // One by one is as good, and what was brought back again doesn't count.
        for _ in 0..<2 { _ = t.call("undo", ["project": "dreams"]) }
        #expect(t.call("create_project", dreams).text.hasPrefix(back))
        #expect(t.call("create_project", dreams).text.hasPrefix("Creating the project is finished"))
        _ = t.call("redo", ["project": "dreams"]); _ = t.call("undo", ["project": "dreams"])
        #expect(t.call("create_project", dreams).text.hasPrefix(back))
        // With another frame it is changed, so there is nothing to bring back any more; and one that was made anew by somebody else is another story.
        let other = t.call("create_project", ["name": "Dreams", "format": "vertical"]).text, all = other.range(of: #"(?<="restore": )\d+"#, options: .regularExpression).flatMap { Double(other[$0]) } ?? 0
        #expect(!other.contains("redo") && other.contains("is kept as an earlier version. To have it back: versions {"), "\(other)")
        #expect(!Talk(b).call("create_project", ["name": "Dreams", "format": "vertical"]).text.contains("redo"))
        #expect(try !t.call("versions", ["project": "dreams", "restore": .number(all)]).bad && clips() == 2)
    }

    /// Redo is offered as long as it works and brings clips back.
    @Test func whatUndoTook() throws {
        let b = try Bench.trip(), t = Talk(b), beach: JSON = ["project": "trip", "files": [.string(Material.beach.path)]], trip: JSON = ["project": "trip"]
        func read() -> String { t.call("read_project", trip).text }
        // A setting of an empty project is missed by nobody.
        let navy: JSON = ["project": "trip", "background": "navy"]
        _ = t.call("update_project", navy)
        #expect(!t.call("undo", trip).text.contains("redo") && !read().contains("redo"))
        // The file goes with the clip it came with. Its id is unknown then, and its path is not.
        _ = t.call("add_clip", ["project": "trip", "media": .string(Material.beach.path)])
        let r = t.call("undo", trip).text, m = try #require(r.range(of: #"m\d+(?= “beach” is no longer in the project; its file is /)"#, options: .regularExpression).map { String(r[$0]) }, "\(r)")
        #expect(r.contains("/beach.mov. To bring it back: redo {") && t.call("add_clip", ["project": "trip", "media": .string(m)]).text.contains("redo {"))
        // Another change ends the way back, also one that was made before in the same words.
        #expect(!t.call("import_media", beach).text.contains("redo") && !read().contains("redo"))
        _ = t.call("add_text", ["project": "trip", "text": "Hi"]); _ = t.call("undo", trip)
        #expect(read().contains("redo"))
        _ = t.call("update_project", navy)
        #expect(!read().contains("redo"))
        // The frame that create_project gives it is a step as well, and the one that is taken back.
        _ = t.call("create_project", ["name": "Trip", "format": "vertical"]); _ = t.call("undo", trip)
        #expect(!t.call("import_media", beach).text.contains("took it back"))
        // After two steps back, what was to follow the last one is gone, too.
        for f in [Material.beach, Material.street] { _ = t.call("add_clip", ["project": "trip", "media": .string(f.path)]) }
        #expect(t.call("add_transition", ["project": "trip", "transition": "crossfade", "at": "end"]).text.contains("undo, then add_transition {"))
        let two = t.call("undo", ["project": "trip", "steps": 2]).text
        #expect(two.hasPrefix("Undid: ") && !two.contains("Next:"), "\(two)")
    }

    /// Oil Paint five times on one clip, each time with the same settings: "this is a second one" was no reason to stop.
    @Test func theSameEffectIsAddedOnce() throws {
        let b = try Bench.colors(), oil: JSON = ["op": "add_effect", "clip": "c2", "effect": "oil paint", "settings": ["size": 8]]
        let e = b.ok(oil).data["effect"]?.text ?? "", again = b.ok(oil)
        #expect(again.message.hasPrefix("Nothing was added: c2") && again.message.contains("has Oil Paint (\(e)) already") && again.message.contains(#"set_effect {"project": "trip", "clip": "c2", "effect": "\#(e)""#), "\(again.message)")
        #expect(try again.data["effect"]?.text == e && again.warnings.isEmpty && b.clip("c2").effects.count == 1)
        // It is no step to undo either.
        #expect(b.ok(["op": "undo"]).message.hasPrefix("Undid: Add Oil Paint")); b.ok(["op": "redo"])
        // Those that don't have it yet get it.
        let more = b.ok(["op": "add_effect", "clip": "c1, c2", "effect": "oil paint", "settings": ["size": 8]])
        #expect(more.message.contains("to c1") && more.warnings.contains { $0.hasPrefix("c2") && $0.contains("had it already") }, "\(more.all)")
        #expect(b.ok(["op": "add_effect", "clip": "c1, c2", "effect": "oil paint", "settings": ["size": 8]]).message.contains("have Oil Paint already"))
        // Other settings, a name of its own or another mask are a second one that is wanted. So is one beside another that is switched off or moves.
        for j in [["settings": ["size": 12]], ["settings": ["size": 8], "called": "Second"]] as [[String: JSON]] {
            let r = b.ok(.object(["op": "add_effect", "clip": "c2", "effect": "oil paint"].merging(j) { a, _ in a }))
            #expect(r.message.hasPrefix("Added "), "\(r.message)")
        }
        #expect(try b.clip("c1").effects.count == 1 && b.clip("c2").effects.count == 3)
        b.ok(["op": "set_effect", "clip": "c1", "effect": "oil paint", "enabled": false])
        #expect(b.ok(["op": "add_effect", "clip": "c1", "effect": "oil paint", "settings": ["size": 8]]).message.hasPrefix("Added "))
        // What it is changed with is a setting that it has.
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path)]).clip
        for e in ["reverb", "pitch", "glow"] {
            let add: JSON = ["op": "add_effect", "clip": e == "glow" ? "c4" : .string(song), "effect": .string(e)]
            b.ok(add)
            let twice = b.ok(add).message, call = try #require(twice.range(of: "To change it: set_effect ").map { String(twice[$0.upperBound...].prefix(through: twice.range(of: "}}")!.lowerBound)) + "}" }, "\(twice)")
            #expect(try !b.ok(.object(["op": "set_effect"].merging(JSON.parse(call).object ?? [:]) { $1 })).message.hasPrefix("Nothing"), "\(call)")
        }
        // Sent the third time in a row, it is time to do something else.
        let t = Talk(b), glow: JSON = ["project": "trip", "clip": "c3", "effect": "glow"]
        #expect(t.call("add_effect", glow).text.hasPrefix("Added Glow") && t.call("add_effect", glow).text.hasPrefix("Nothing was added") && t.call("add_effect", glow).text.hasPrefix("Nothing changed, and this was the 3rd time."))
    }

    /// apply_look {"effect": "Honey Hour"} was refused 35 times in a row with "A look has no “effect”. It can have: name, category, base…"
    @Test func aLookCalledAnEffect() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "apply_look", "clip": "c1", "effect": "Honey Hour"]).message.contains("c1") && b.ok(["op": "get_clip", "clip": "c1"]).message.contains("Honey Hour"))
        let r = b.ok(["op": "apply_look", "clip": "c2", "look": "Honey Hour", "effect": "chimeraFX", "settings": "{\"strength\": 70}"])
        #expect(r.message.contains("the look “Honey Hour” at 70%") && r.warnings.isEmpty, "\(r.all)")
        #expect(b.ok(["op": "apply_look", "clip": "c2", "effect": "chimerafx.look", "settings": ["strength": 40]]).message.contains("shows at 40% now"))
        #expect(b.ok(["op": "apply_look", "clip": "c3", "settings": ["exposure": 20, "warmth": 10]]).message.contains("Exposure"))
        // An effect is added as one, and with a look beside it both are put on. Two looks are one too many.
        #expect(b.ok(["op": "apply_look", "clip": "c4", "effect": "vhs"]).message.contains("Added VHS Tape"))
        b.ok(["op": "apply_look", "clip": "c5", "look": "Honey Hour", "effect": "vhs"])
        #expect(b.k("c5").effects.map(\.type) == ["chimeraFX", "vhs"])
        b.no(["op": "apply_look", "clip": "c5", "effects": ["Golden Reel", "Honey Hour", "vhs"]], "A clip has one look", #"apply_look {"clip": "c5", "look": "Golden Reel"} or apply_look {"clip": "c5", "look": "Honey Hour"}"#)
        b.no(["op": "apply_look", "clip": "c5", "look": "Silver", "effect": "blorp"], "There is no effect “blorp”")
        #expect(b.k("c5").effects.compactMap { Show.look($0) } == ["Honey Hour"])
        // The same in one name. (Words that only say what a look is like stay with it.)
        b.ok(["op": "apply_look", "clip": "c5", "look": "Golden Reel and glow", "strength": 50])
        #expect(b.k("c5").effects.map(\.type) == ["chimeraFX", "vhs", "glow"] && b.k("c5").effects[0].params["strength"]?.value.number == 50 && b.k("c5").effects[2].params.isEmpty)
        b.no(["op": "apply_look", "clip": "c5", "look": "Silver and Honey Hour"], "A clip has one look")
        #expect(b.ok(["op": "apply_look", "clip": "c5", "look": "cinematic and grain"]).all.contains("so “Golden Reel” was taken"))
        // And values: on top of the look, or alone.
        for (words, amount) in [("Honey Hour, contrast 20", "Contrast (+16%)"), ("Honey Hour but with more contrast", "Contrast (+38%)"), ("Honey Hour and grain 30", "Film Grain (30%")] {
            let m = b.ok(["op": "apply_look", "clip": "c6", "look": .string(words)]).message
            #expect(b.k("c6").effects.map(\.type) == ["chimeraFX"] && m.contains("the look “Honey Hour” with your changes") && m.contains(amount), "\(m)")
        }
        for call in [["look": "Honey Hour, strong vignette"], ["look": "Honey Hour", "effect": "strong vignette"]] as [[String: JSON]] {
            b.ok(.object(["op": "apply_look", "clip": "c4"].merging(call) { $1 }))
            #expect(b.k("c4").effects.map(\.type) == ["vhs", "chimeraFX", "vignette"] && b.k("c4").effects[2].params["amount"] != nil)
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "apply_look", "clip": "c4", "look": "exposure 20, grain: 30"]).message.contains("Film Grain (30%"))
        b.no(["op": "apply_look", "clip": "c5", "effect": "chimeraFX"], "which “look”")
    }

    /// A dissolve at an end of the video joins nothing. Who wanted the clips joined was told that it is done.
    @Test func aFadeSaysThatItJoinsNothing() throws {
        let b = try Bench.colors(), all = #"undo, then add_transition {"project": "trip", "transition": "crossfade", "clip": "all"}"#
        let end = b.ok(["op": "add_transition", "transition": "crossfade", "at": "end", "side": "both"])
        #expect(end.message.hasPrefix("The whole video fades to black in its last 1 s") && end.message.contains("No clips are joined by that.") && end.message.contains(all), "\(end.message)")
        b.ok(["op": "undo"])
        // At the start there is nothing to go over from, and both that can be meant are named.
        for j in [["at": "c1", "side": "start"], ["clip": "c1", "side": "start"], ["at": 0]] as [[String: JSON]] {
            b.no(.object(j.merging(["op": "add_transition", "transition": "crossfade"]) { a, _ in a }), "Nothing comes before c1", #""clip": "c2""#, #""transition": "fade from black""#)
        }
        #expect(try b.comp.clips.allSatisfy { $0.transitionIn == nil })
        for n in ["fade to black", "dipToColor"] { #expect(!b.ok(["op": "add_transition", "transition": .string(n), "at": "end"]).message.contains("joined")) }
        // The start of a title is no cut, and most often its end was meant.
        let r = b.ok(["op": "add_effect", "project": "Trip", "clip": "c6", "effect": "dipToColor"])
        #expect(r.message.contains(#""side": "end""#) && !r.message.contains("every second cut"), "\(r.message)")
    }

    /// "in" and "out" are seconds of the file. One is refused past its end, and a place on the timeline was meant.
    @Test func placesInsteadOfSecondsOfTheFile() throws {
        for more in [[:], ["duration": "2"]] as [[String: JSON]] {
            let b = try Bench.trip()
            b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
            let m = try #require(try b.project.media.first?.id)
            let r = b.ok(.object(more.merging(["op": "add_clip", "project": "trip", "media": .string(m), "in": "12", "out": "end"]) { a, _ in a })), k = try b.clip(r.clip)
            #expect(k.sourceIn == 0 && abs(k.duration - (more.isEmpty ? 6 : 2)) < 0.05 && r.warnings.contains { $0.contains("seconds of the file") }, "\(r.all)")
        }
    }

    @Test func movementsUntilTheEnd() throws {
        let b = try Bench.colors()
        func keys(_ p: String) throws -> [Double] { try b.clip("c6").prop(p).keys.map { ($0.t * 100).rounded() / 100 } }
        // As long as the clip, and not as the video.
        b.ok(["op": "animate", "project": "Trip", "clip": "c6", "property": "scale", "from": "100", "to": "120", "duration": "end", "ease": "easyEase"])
        #expect(try keys("scale") == [0, 2])
        b.ok(["op": "clear_animation", "clip": "c6"])
        #expect(b.ok(["op": "set", "duration": "0:10.00", "project": "trip", "clip": "c6", "scale": 120, "ease": "easyEase"]).warnings.contains { $0.contains("ends with the clip") })
        #expect(try keys("scale") == [0, 2])
        // "duration" is how long the clip is, once more: the start and the end say it all.
        b.ok(["op": "clear_animation", "clip": "c6"])
        #expect(b.ok(["op": "animate", "clip": "c6", "property": "opacity", "from": "100", "to": "0", "start": "0:01.50", "end": "0:02.00", "duration": "0:02.00", "ease": "easyEase"]).warnings.contains { $0.contains("“duration” was left out") })
        #expect(try keys("opacity") == [1.5, 2])
        // Gone after half a second was not what "fade out" means.
        let fade: [String: JSON] = ["op": "animate", "clip": "c6", "property": "opacity", "from": "100", "to": "0", "duration": "0.5"]
        #expect(b.ok(.object(fade)).warnings.contains { $0.contains("fades at its end") })
        #expect(try keys("opacity") == [1.5, 2])
        for (name, at) in [("end", "end"), ("end", "2"), ("start", "end-0.5")] {
            b.ok(["op": "clear_animation", "clip": "c6", "property": "opacity"])
            b.ok(.object(fade.merging([name: .string(at)]) { a, _ in a }))
            #expect(try keys("opacity") == [1.5, 2], "\(name) \(at)")
        }
        b.ok(["op": "clear_animation", "clip": "c6", "property": "opacity"])
        b.ok(.object(fade.merging(["start": 0]) { a, _ in a }))
        #expect(try keys("opacity") == [0, 0.5])
        // Something that blinks isn't leaving.
        b.ok(.object(fade.merging(["clip": "c6", "loop": "pingpong"]) { a, _ in a }))
        #expect(try keys("opacity").first == 0)
        // Behind its end nothing can move.
        b.no(["op": "animate", "clip": "c6", "property": "reveal", "from": "100", "to": "0", "start": "0:04", "end": "0:05"], "is over by then", #""start": 1, "end": 2"#)
    }

    /// What belongs to the clip isn't looked for among its effects.
    @Test func settingsOfTheClipItself() throws {
        for j in [["clip": "texts", "effect": "all"], ["clip": "texts", "effect": "text"], ["clip": "c6"]] as [[String: JSON]] {
            let b = try Bench.colors(), r = b.ok(.object(j.merging(["op": "set_effect", "project": "Trip", "settings": ["fadeOut": 0.5]]) { a, _ in a }))
            #expect(try b.clip("c6").prop("opacity").isAnimated && r.warnings.contains { $0.contains("set was used") }, "\(r.all)")
        }
        let b = try Bench.colors()
        b.no(["op": "set_effect", "clip": "c6", "settings": ["dropouts": 40]], "has no effects")
        // An effect that has such a setting keeps it, and other effects don't matter.
        b.ok(["op": "add_effect", "clip": "c6", "effect": "glow"])
        b.ok(["op": "set_effect", "clip": "c6", "effect": "all", "settings": ["opacity": 40]])
        #expect(try b.clip("c6").prop("opacity").value.number == 40)
    }

    /// The same text once more over itself: nothing is added, and nobody is sent to delete the older one, which was somebody's work.
    @Test func textThatIsThereAlready() throws {
        let b = try Bench.colors(), t = Talk(b), hello: JSON = ["project": "Trip", "text": "Hello", "at": "0:00", "color": "white", "duration": "2"]
        for _ in 0..<2 {
            let r = t.call("add_text", hello)
            #expect(r.text.contains("Nothing was added: c6 “Hello” is there already") && r.text.contains(#"set {"clip": "c6""#), "\(r.text)")
            #expect(!r.parts.contains { $0["text"]?.text?.contains("done twice") ?? false })
        }
        #expect(try b.comp.clips.count == 6)
        // (What it doesn't know is no reason to refuse it.)
        #expect(b.ok(["op": "add_text", "text": "Hello", "at": 0, "duration": 2, "mood": "happy"]).warnings.contains { $0.contains("mood") })
        b.ok(["op": "undo"])
        let red = t.call("add_text", ["project": "Trip", "text": "Hello", "at": "0:00", "color": "red", "duration": "2"]), all = red.parts.compactMap { $0["text"]?.text }.joined()
        #expect(try b.comp.clips.count == 7 && all.contains("says the same, at the same time") && all.contains(#"undo keeps the old one, delete_clips {"clip": "c6"} keeps the new one"#), "\(all)")
    }

    /// The same for a file: "take this one back with undo" took away the only one.
    @Test func whatWasNotAddedIsNotTakenBack() throws {
        let b = try Bench.trip(), t = Talk(b), beach: JSON = ["project": "trip", "media": .string(Material.beach.path), "at": 0]
        _ = t.call("add_clip", beach)
        let r = t.call("add_clip", beach), all = r.parts.compactMap { $0["text"]?.text }.joined()
        #expect(try all.contains("Nothing was added") && !all.contains("undo") && b.comp.clips.count == 1, "\(all)")
    }

    @Test func aDeletedClipIsRemembered() throws {
        let b = try Bench.colors(), t = Talk(b), fade: JSON = ["project": "trip", "clip": "c6", "set": ["fadeOut": 0.5]]
        _ = t.call("delete_clips", ["project": "trip", "clip": "c6"])
        #expect(t.call("set", fade).text.contains("You deleted c6 before. To have it back: undo."))
        _ = t.call("add_text", ["project": "trip", "text": "Bye", "at": 3])
        let r = t.call("set", ["project": "trip", "clip": "c6", "set": ["fadeOut": 0.6]])
        #expect(r.bad && r.text.contains("has a new id") && !r.text.contains("undo"), "\(r.text)")
        #expect(!t.call("set", ["project": "trip", "clip": "c99", "opacity": 5]).text.contains("deleted"))
    }

    /// "preset": "default" hid which presets there are.
    @Test func defaultIsNoPreset() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_effect", "project": "Trip", "clip": "c4", "effect": "vhs", "preset": "default"])
        #expect(r.message.contains("Presets: ") && r.message.contains("tracking 25%"), "\(r.message)")
        #expect(!b.ok(["op": "add_effect", "clip": "c5", "effect": "vhs", "preset": "Tracking Trouble"]).message.contains("Presets: "))
    }

    /// Looked for twelve times in a row: the answers named effects like Faded Film, and never how a video fades out.
    @Test func howAVideoFadesOut() throws {
        let b = try Bench.colors(), call = #"add_transition {"transition": "fade to black", "at": "end"}"#
        for q in ["fade", "fade out", "fade to black"] { for kind in ["effects", "transitions", nil] as [String?] {
            let r = b.ok(["op": "list_effects", "query": .string(q), "kind": .str(kind)])
            #expect(r.message.hasPrefix("To fade the whole video to black at its end: \(call)"), "\(q) \(kind ?? ""): \(r.message.prefix(200))")
        } }
        #expect(!b.ok(["op": "list_effects", "query": "faded colors"]).message.contains(call))
        b.ok(["op": "add_transition", "transition": "fade to black", "at": "end"])
        #expect(try b.clip("c5").transitionOut?.type == "dipToColor")
    }

    /// A cross fade, a fade in and the end of a song all got the call that fades the video to black at its end.
    @Test func everyFadeHasItsOwnCall() throws {
        let b = try Bench.full(), t = Talk(b, tools: .all)
        _ = t.call("read_project", ["project": "trip"])
        for (q, kind, call) in [("cross fade", "transitions", #"add_transition {"project": "trip", "transition": "crossfade", "clip": "<the clip after the cut>"}"#), ("fade between clips", "transitions", #"add_transition {"project": "trip", "transition": "crossfade", "clip": "<the clip after the cut>"}"#),
                                ("fade through black", "transitions", #"add_transition {"project": "trip", "transition": "dipToColor", "clip": "<the clip after the cut>"}"#), ("fade through white", "transitions", #"add_transition {"project": "trip", "transition": "fade through white", "clip": "<the clip after the cut>"}"#),
                                ("smooth fade", "transitions", #"add_transition {"project": "trip", "transition": "crossfade", "clip": "<the clip after the cut>"}"#), ("soft fade", "effects", #"add_transition {"project": "trip", "transition": "crossfade", "clip": "<the clip after the cut>"}"#), ("fade transition", "transitions", #"add_transition {"project": "trip", "transition": "crossfade", "clip": "<the clip after the cut>"}"#),
                                ("fade in", "transitions", #"add_transition {"project": "trip", "transition": "fade from black", "at": "start"}"#), ("fade from white", "transitions", #"add_transition {"project": "trip", "transition": "fade from white", "at": "start"}"#),
                                ("fade to white", "transitions", #"add_transition {"project": "trip", "transition": "fade to white", "at": "end"}"#), ("fade out music", "sounds", #"set {"project": "trip", "clip": "music", "set": {"fadeOut": 2}}"#), ("fade in", "sounds", #"set {"project": "trip", "clip": "music", "set": {"fadeIn": 2}}"#)] {
            let text = t.call("list_effects", ["query": .string(q), "kind": .string(kind)]).text
            #expect(text.hasSuffix("Use one: \(call)"), "\(q): \(text.suffix(200))")
            if !call.contains("<") { let i = call.firstIndex(of: "{") ?? call.startIndex; #expect(!t.call(call[..<i].trimmingCharacters(in: .whitespaces), try JSON.parse(String(call[i...]))).bad, "\(call)") }
        }
        for (q, start) in [("cross fade", "Transitions (add_transition"), ("fade in from black", "To fade the whole video in from black at its start: "), ("fade out the music", "To let the sound fade out at its end: "), ("fade in and out", "To fade the whole video to black at its end: ")] {
            #expect(b.ok(["op": "list_effects", "query": .string(q)]).message.hasPrefix(start), "\(q)")
        }
    }

    /// “Slide to Left” got the call for Slide from Left, and “sharpen” began with a blur: what is called exactly that comes first.
    @Test func anExactNameComesFirst() throws {
        let b = try Bench.colors(), r = PresetRegistry.shared
        var all: [(kind: String, name: String, id: String)] = r.motions.map { ("motions", $0.name, $0.name) } + r.titles.map { ("titles", $0.name, $0.name) } + r.stacks.map { ("stacks", $0.name, $0.name) } + LookStore.shared.all.map { ("looks", $0.name, $0.name) }
        all += EffectRegistry.shared.all.map { ([.filter: "effects", .transition: "transitions", .generator: "generators", .audio: "sounds"][$0.kind] ?? "", $0.name, $0.id) }
        for x in all {
            let m = b.ok(["op": "list_effects", "query": .string(x.name), "kind": .string(x.kind)]), use = m.message.split(separator: "\n").last ?? ""
            #expect(m.data["results"]?.strings?.first == x.id && use.contains("\"\(x.id)\""), "\(x): \(use)")
        }
        #expect(b.ok(["op": "list_effects", "query": "Slide to Left"]).data["results"]?.strings?.first == "Slide to Left" && b.ok(["op": "list_effects", "query": "grunge"]).data["results"]?.strings?.first == "grunge")
    }

    /// "slow_down" is a ramp, and was taken for half speed. Two clips are two ramps.
    @Test func rampsAreNoSlowMotion() throws {
        let b = try Bench.trip()
        for m in [Material.beach, Material.street] { b.ok(["op": "add_clip", "media": .string(m.path)]) }
        let ids = try b.comp.clips.map(\.id)
        let r = b.ok(["op": "speed_ramp", "project": "trip", "clip": .string(ids.joined(separator: ",")), "style": "slow_down"])
        #expect(try ids.allSatisfy { try b.clip($0).prop("timeRemap").isAnimated } && r.message.contains("This is a ramp") && r.message.contains(#""speed": 0.5"#), "\(r.all)")
        b.no(["op": "speed_ramp", "clip": "c99, c98", "style": "hero"], "There is no clip")
    }

    /// A generator has no file, so “in” 0 and “out” 4.5 are its length: refused eight times in one run.
    @Test func theLengthOfWhatHasNoFile() throws {
        let b = try Bench.colors(), r = b.ok(["op": "trim", "project": "Trip", "clip": "c1", "in": "0", "out": "1.5"])
        #expect(try b.clip("c1").duration == 1.5 && b.row().hasPrefix("c1 0-1.5, c2 1.5-3.5") && r.warnings.contains { $0.contains("has no file") }, "\(r.all)")
        b.no(["op": "trim", "clip": "c1", "in": "0.5", "out": "1"], "no file")
    }

    /// Where a file went that was only named: a full path was asked for in the end, and two of three runs left it out.
    @Test func aNameIsNoPlace() throws {
        let b = try Bench.colors()
        for (file, named) in [("a name \(UUID().uuidString).gif", true), (b.folder.path + "/a.gif", false)] {
            let r = b.ok(["op": "export_video", "file": .string(file), "size": "80x45", "to": 0.2, "wait": 60])
            #expect(r.warnings.contains { $0.contains("“file” is no full path") } == named, "\(r.all)")
            if named, let p = r.data["file"]?.text { try? FileManager.default.removeItem(atPath: p) }
        }
    }

    /// Asked what is there at second 7: a clip stands for its file, and a moment behind the file's end is one of the video.
    @Test func lookingAtAClip() throws {
        let b = try Bench.trip()
        for m in [Material.beach, Material.street] { b.ok(["op": "add_clip", "media": .string(m.path)]) }
        let k = try #require(try b.comp.clips.first), m = try #require(try b.project.media.first)
        #expect(b.ok(["op": "look_at_media", "project": "Trip", "media": .string(k.id)]).picture != nil)
        b.no(["op": "look_at_media", "media": .string(m.id), "time": "7"], "is only 6 s long", "of the timeline there is", #"render_frame {"project": "trip", "at": 7}"#)
        b.no(["op": "look_at_media", "media": .string(m.id), "time": "70"], "long.")
    }

    /// Music "after" the last clip begins when the pictures are over. The advice was to trim it to the moment it only begins at, and it got four times as long.
    @Test func musicAfterThePictures() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path), "duration": 3])
        let last = try #require(try b.comp.clips.first?.id)
        let r = b.ok(["op": "add_clip", "after": .string(last), "at": "0:02.00", "duration": "0:03.00", "fit": "fill", "lane": -1, "media": .string(Material.song.path)]), way = #"move {"clip": "\#(r.clip)", "to": 0}"#
        #expect(r.warnings.contains { $0.contains(way) } && !r.warnings.contains { $0.contains("trim") }, "\(r.all)")
        #expect(b.ok(["op": "check"]).message.contains(#""clip": "\#(r.clip)", "to": 0"#))
    }

    /// A song at volume 0, sent for "fading out at the end", is there and can't be heard.
    @Test func aSilentSong() throws {
        let b = try Bench.colors(), song: JSON = .string(Material.song.path)
        let r = b.ok(["op": "add_clip", "end": "end", "media": song, "out": "end", "project": "trip", "volume": 0])
        #expect(r.warnings.contains { $0.contains(#"If it was only to fade out at its end: set {"clip": "\#(r.clip)", "set": {"fadeOut": 2, "volume": 100}}"#) }, "\(r.all)")
        #expect(!b.ok(["op": "add_clip", "media": song, "at": 2, "duration": 1, "volume": 40]).warnings.contains { $0.contains("heard at") })
    }

    /// "after" names a clip, and a time there is the time it starts at.
    @Test func afterATime() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "add_generator", "after": "0:03.00", "at": "0:03.00", "duration": "0:04.00", "generator": "neonTunnel", "lane": 2, "project": "trip"]), k = try b.clip(r.clip)
        #expect(k.start == 3 && k.duration == 4 && k.lane == 2)
        #expect(try b.clip(b.ok(["op": "add_text", "text": "Later", "after": "0:05.50"]).clip).start == 5.5)
    }

    /// Small models send the example of a definition as it is: two videos were blended, half see-through and too large that way.
    @Test func anExampleChangesNothing() throws {
        let b = try Bench.colors(), said = try #require(Op.find("set")?.arg("set")?.help), a = try #require(said.firstIndex(of: "{")), z = try #require(said.firstIndex(of: "}"))
        let example = try JSON.parse(String(said[a...z]))
        #expect(b.ok(["op": "set", "clip": "c1", "set": example]).message.contains("Nothing to change"))
    }

    /// The answer to a montage said "add a title", and three of three got one that nobody wanted. How to have the transition at every second cut, which was
    /// asked for, it didn't say.
    @Test func whatFollowsAMontage() throws {
        let b = try Bench.trip(), files: [JSON] = [Material.beach, Material.street, Material.sunset].map { .string($0.path) }
        let r = b.ok(["op": "cut_to_beat", "duration": "8", "every": "4", "look": "glitch", "music": .string(Material.song.path), "media": .array(files)]), shots = try b.comp.clips.filter { $0.lane == 0 }
        func joined() throws -> Int { try b.comp.clips.filter { $0.lane == 0 && $0.transitionIn != nil }.count }
        #expect(try shots.count > 3 && joined() == shots.count - 1 && !r.message.contains("title"), "\(r.message)")
        #expect(r.message.contains("Glitch Cut is at all \(shots.count - 1) cuts, because “transition_every” was not given."), "\(r.message)")
        #expect(r.message.contains(#"that is still to do: add_transition {"project": "trip", "transition": "glitchCut", "clip": "all", "every": 2}"#), "\(r.message)")
        b.ok(["op": "add_transition", "project": "trip", "transition": "glitchCut", "clip": "all", "every": 2])
        #expect(try joined() == (shots.count - 1) / 2)
        #expect(!b.ok(["op": "cut_to_beat", "duration": 8, "every": 4, "replace": true, "transition": "glitch at every second cut"]).message.contains("still to do"))
        // Shots of one beat have no room for it, and nobody said so.
        #expect(b.ok(["op": "cut_to_beat", "duration": "4", "every": "1", "replace": true, "transition": "glitch"]).warnings.contains { $0.contains("No cut has Glitch Cut: shots of 0.5 s are too short") && $0.contains("“beats”") })
        #expect(try joined() == 0)
    }

    /// “Vhs” is what an effect is called, and that lies over all shots as a look does. A “style” or “mood” is a look when there is one for the word.
    @Test func whatLiesOverAMontage() throws {
        let b = try Bench.trip(), files: [JSON] = [Material.beach, Material.street].map { .string($0.path) }
        for (name, word, type, says) in [("style", "cinematic", "chimeraFX", "“Golden Reel” lies over all of it."), ("look", "vhs", "vhs", "“VHS Tape” lies over all of it."), ("effect", "subtle vhs", "vhs", "“VHS Tape” lies over all of it."), ("mood", "warm and moody", "chimeraFX", "“Candle Room” lies over all of it.")] {
            let r = b.ok(["op": "cut_to_beat", "duration": 4, "music": .string(Material.song.path), "media": .array(files), "replace": true, name: .string(word)]), all = try b.comp.clips
            #expect(all.last { $0.kind == .adjustment }?.effects.map(\.type) == [type] && all.allSatisfy { $0.transitionIn == nil } && r.message.contains(says), "\(name) \(word): \(r.all)")
        }
        // (It takes the place of the one before, and doesn't come on top of it.)
        #expect(try b.comp.clips.filter { $0.kind == .adjustment && $0.effects.map(\.type) == ["vhs"] }.count == 1)
    }

    /// "Music makes a big difference: add_clip with a sound file." Two of three models made up a file then, and one told the person that the video was not done.
    @Test func aSilentVideoIsNoTask() throws {
        let b = try Bench.colors(), r = b.ok(["op": "check"])
        #expect(r.message.contains("The video has no sound") && !r.message.contains("add_clip"), "\(r.message)")
        // A song that is in the project is another matter.
        b.ok(["op": "import_media", "files": .string(Material.song.path)])
        #expect(b.ok(["op": "check"]).message.contains("add_clip puts it under the video"))
    }

    /// One of five long paths with a figure too many: "4477130562" for "447130562". The video was made without that file, or not at all.
    @Test func aSlipInALongPath() throws {
        let b = try Bench.trip(), odd = Material.sunset.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("materiial/sunset.jpg").path
        let r = b.ok(["op": "import_media", "files": [.string(Material.beach.path), .string(odd), .string(Material.song.path)]])
        #expect(try b.project.media.map(\.path) == [Material.beach.path, Material.sunset.path, Material.song.path])
        #expect(r.warnings.contains { $0.contains(odd) && $0.contains(Material.sunset.path) }, "\(r.all)")
        // Alone it could be any file.
        try Bench.trip().no(["op": "import_media", "files": .string(odd)], "no file or folder")
    }

    /// A title takes a movement as a text does: "pops in with a bounce" was sent with add_title in four of six runs, and got lost.
    @Test func aTitleThatBounces() throws {
        let b = try Bench.colors()
        func title(_ more: JSON) -> CommandResult { b.ok(.object(["op": "add_title", "project": "trip", "at": 0, "duration": "3", "texts": ["Y2K DREAMS"]].merging(more.object ?? [:]) { $1 })) }
        let r = title(["title": "Clean Title", "motion": "bounce", "fade": 0, "opacity": 100])
        #expect(r.message.contains("It arrives with Bounce Drop") && r.warnings.contains { $0.contains("doesn't take “fade” or “opacity”, so they were") }, "\(r.all)")
        #expect(try b.clip(r.clip).props["position"]?.isAnimated ?? false || b.clip(r.clip).props["scale"]?.isAnimated ?? false)
        let fades = title(["title": "Clean Title", "texts": [["text": "Hello", "motion": "fade in, fade out"]]]).message
        #expect(fades.contains("arrives with Fade In (its first 0.5 s)") && fades.contains(" and leaves with Fade Out"), "\(fades)")
        // Made of several clips, it moves as one.
        let y = title(["title": "chrome", "motion": "bounce"])
        #expect(try y.message.contains("moves all of it") && b.comp.clips.filter { $0.props["position"]?.isAnimated ?? false && $0.start == 0 && $0.duration == 3 }.count <= 3, "\(y.message)")
        // "none" is none, and one that nobody knows costs nobody the title.
        #expect(title(["motion": "none"]).ok && !title(["motion": "none"]).message.contains("arrives"))
        #expect(title(["motion": "sparkling"]).warnings.contains { $0.contains("no motion “sparkling”") })
    }

    /// "lane": 0 is filled in without a thought: confetti came after the background instead of over it, and five seconds became ten.
    @Test func confettiOverThePicture() throws {
        let b = try Bench.colors(), long = try b.comp.duration
        let r = b.ok(["op": "add_generator", "at": 0, "duration": "5", "generator": "confetti", "lane": 0, "project": "trip", "settings": ["color": "#FFFFFF", "speed": 1]]), k = try b.clip(r.clip)
        #expect(try k.lane > 0 && k.start == 0 && b.comp.duration == long && r.warnings.contains { $0.contains("lies over them") }, "\(r.all)")
        // What fills the frame can stand in the row, and so can anything behind the last clip.
        #expect(try b.clip(b.ok(["op": "add_generator", "at": .number(long), "duration": 2, "generator": "confetti", "lane": 0]).clip).lane == 0)
    }

    /// Points of its own are no ramp from fast to slow, and the answer said they were.
    @Test func aRampByPoints() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        let k = try #require(try b.comp.clips.first?.id), r = b.ok(["op": "speed_ramp", "clip": .string(k), "style": "slow_down", "points": [["speed": 0.5, "time": "0"], ["speed": 1, "time": "0:04.50"], ["speed": 0.5, "time": "0:08.50"]]])
        #expect(!r.message.contains("starts fast") && r.message.contains(#""speed": 0.5"#), "\(r.message)")
    }

    /// Added, deleted, added, deleted, eighteen times.
    @Test func addingAndDeleting() throws {
        let b = try Bench.colors(), t = Talk(b), add: JSON = ["project": "Trip", "text": "Hello", "at": "0:06.00", "duration": "0.5", "color": "white", "size": 96, "font": "Archivo", "motion": "fade out"]
        _ = t.call("add_text", add)
        let first = try #require(try b.comp.clips.first { $0.prop("text").value.text == "Hello" && $0.start == 6 })
        // With the same movement at the same time it is the same text.
        #expect(t.call("add_text", add).text.hasPrefix("Nothing was added: \(first.label) is there already"))
        _ = t.call("delete_clips", ["clip": .string(first.id)])
        let again = t.call("add_text", add).text
        #expect(again.hasPrefix("You added exactly this before and deleted it (\(first.id)). You are finished when") && again.contains("\nAdded "), "\(again)")
        #expect(!t.call("add_text", ["project": "Trip", "text": "Bye", "at": 1]).text.contains("before"))
        // Nothing is finished while it is black behind the song.
        let c = try Bench.colors(), u = Talk(c), song: JSON = ["project": "trip", "media": .string(Material.song.path)]
        _ = u.call("add_clip", song); _ = u.call("delete_clips", ["project": "trip", "clip": "song"])
        let black = u.call("add_clip", song).text
        #expect(black.contains("deleted it (c8). There is still a problem: The picture ends at 10 s") && !black.contains("You are finished"), "\(black)")
    }

    /// "m1, m2, m3, m4" with a song among them: it came after the pictures, on the main lane, and was heard over a black frame. With "duration": 3
    /// it was three seconds long.
    @Test func picturesAndASong() throws {
        let b = try Bench.trip(), files: [JSON] = [.string(Material.beach.path), .string(Material.street.path), .string(Material.song.path)]
        // What is offered is both of them, or the montage instead.
        let next = b.ok(["op": "import_media", "project": "trip", "files": .array(files)]).message
        #expect(next.contains(#"add_clip {"project": "trip", "media": "m1, m2, m3"} puts them on the timeline, one after the other, each as long as its file: 9 s together, with the song under them. For only some seconds of each add “duration” to it."#), "\(next)")
        #expect(next.contains("cut_to_beat"), "\(next)")
        func clips(_ kind: ClipKind) throws -> [Clip] { try b.comp.clips.filter { $0.kind == kind }.sorted { $0.start < $1.start } }
        for media: JSON in ["m1, m2, m3", ["m3", "m1", "m2"], "all"] {
            let r = b.ok(["op": "add_clip", "project": "trip", "media": media, "duration": "3", "lane": 0]), song = try #require(try clips(.audio).first)
            #expect(try clips(.video).map(\.start) == [0, 3] && clips(.audio).count == 1 && song.lane < 0 && song.start == 0 && song.duration == 6, "\(r.all)")
            #expect(r.message.contains("on the main lane; \(song.label) 0–6 s on lane -1") && r.warnings.contains { $0.contains("ends with the pictures; the file goes on for 18 s") }, "\(r.all)")
            b.ok(["op": "undo"])
        }
        // The first sound is under all there is, and a second one follows it. For one that doesn't fit any more there is a call.
        b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "duration": 2])
        let r = b.ok(["op": "add_clip", "media": [files[0], .string(Material.voice.path), files[2]], "volume": 50])
        #expect(try clips(.audio).map(\.start) == [0] && clips(.audio)[0].duration == 8 && clips(.audio)[0].prop("volume").value.number == 50, "\(r.all)")
        #expect(r.warnings.contains { $0.contains("“song” was left out") && $0.contains(#""at": 0"#) }, "\(r.all)")
        // Sound alone is as long as it is.
        #expect(try b.clip(b.ok(["op": "add_clip", "media": files[2]]).clip).duration == 24)
    }

    /// Three clips of three seconds, and then a montage of the same three files behind them: "a birthday video, three seconds of each" had all of it twice.
    @Test func aMontageOfWhatIsThere() throws {
        let b = try Bench.trip()
        b.ok(["op": "import_media", "files": [.string(Material.beach.path), .string(Material.street.path), .string(Material.song.path)]])
        b.ok(["op": "add_clip", "media": "m1, m2", "duration": "3", "lane": 0])
        let before = try b.comp, r = b.no(["op": "cut_to_beat", "transition": "glitch", "motion": "slow zoom", "look": "dreamy", "project": "trip", "music": "m3", "every": "2"], "would be seen twice")
        #expect(try b.comp == before && r.message.contains(#"add_clip {"project": "trip", "media": "m3", "end": "end"}"#) && r.message.contains(#"cut_to_beat {"project": "trip", "music": "m3", "beats": "2", "transition": "glitch", "motion": "slow zoom", "look": "dreamy", "replace": true}"#), "\(r.message)")
        #expect(b.ok(["op": "cut_to_beat", "music": "m3", "duration": 4, "replace": false]).warnings.contains { $0.contains("comes after them, at 6 s") })
        // With the song under them there are two ways left.
        b.ok(["op": "undo"])
        b.ok(["op": "add_clip", "media": "m3", "end": "end"])
        #expect(!b.no(["op": "cut_to_beat", "music": "m3"], "would be seen twice").message.contains("only the music"))
        #expect(try b.ok(["op": "cut_to_beat", "music": "m3", "duration": 4, "replace": true]).ok && b.comp.duration < 4.2)
    }

    /// “In their place” is about the clips on the main lane. What was put over them or said under them, and the markers, went with them, without a word.
    @Test func aMontageInTheirPlace() throws {
        let b = try Bench.trip(), other = b.folder.appendingPathComponent("other.wav")
        try FileManager.default.copyItem(at: Material.song, to: other)
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"]).clip, voice = b.ok(["op": "add_clip", "media": .string(Material.voice.path), "at": 1, "duration": 2, "lane": -2]).clip
        let text = b.ok(["op": "add_text", "text": "Rome", "at": 1, "duration": 2]).clip, kept = try [voice, text].map(b.clip), main = try Timeline.lane(0, of: b.comp)
        b.ok(["op": "add_marker", "at": 1, "name": "Intro"])
        // Other music makes room for this one, and the offer says so.
        let offer = b.no(["op": "cut_to_beat", "music": .string(other.path), "duration": 6, "look": "Golden Reel"], "would be seen twice")
        #expect(offer.message.contains("It takes the place of \(song) “song”, too."), "\(offer.message)")
        b.ok(["op": "set", "clip": .string(main[0].id), "locked": true])
        b.no(["op": "cut_to_beat", "duration": 6, "replace": true], "\(main[0].id) “beach” is locked")
        b.ok(["op": "set", "clip": .string(main[0].id), "locked": false])
        let r = b.ok(["op": "cut_to_beat", "music": .string(other.path), "duration": 6, "look": "Golden Reel", "replace": true])
        #expect(r.warnings.contains("This montage took the place of \(main[0].id) “beach”, \(main[1].id) “street” and \(song) “song”; \(voice) “voice” and \(text) “Rome” stayed."), "\(r.all)")
        #expect(try kept == [voice, text].map(b.clip) && b.comp.markers.contains { $0.name == "Intro" } && b.comp.clips.filter { $0.kind == .audio }.count == 2)
        // A look over all of it stays over all of it, and is no longer than that.
        b.ok(["op": "cut_to_beat", "duration": 4])
        let c = try b.comp, look = c.clips.first { $0.kind == .adjustment }
        #expect(c.duration < 4.5 && look?.end == Timeline.lane(0, of: c).last?.end && c.clip(text) == kept[1], "\(c.clips.map(\.id)) \(c.duration)")
    }

    /// "Make the project Trip vertical" began with create_project in three of three runs. The note about its size was passed over, and it stayed as it was.
    @Test func aProjectThatIsThere() throws {
        let b = try Bench.colors()
        let r = b.no(["op": "create_project", "format": "vertical", "fps": 30, "background": "black", "name": "Trip"], "is there already")
        #expect(r.message.contains(#"It is 640×360. To make it 1080×1920: update_project {"project": "trip", "format": "1080x1920"}"#), "\(r.message)")
        // The rate and the color go along, and only where they are others.
        for (more, call, says) in [(["format": "vertical 60fps"], #""format": "1080x1920", "fps": 60}"#, "It is 640×360 with 30 fps. To make it 1080×1920 with 60 fps: "), (["format": "square", "fps": 24, "background": "navy"], #""format": "1080x1080", "fps": 24, "background": "navy"}"#, "with 24 fps and the background navy: ")] as [([String: JSON], String, String)] {
            b.no(.object(more.merging(["op": "create_project", "name": "Trip"]) { $1 }), says + #"update_project {"project": "trip", "# + call)
        }
        // The usual frame is written without being asked for.
        #expect(b.ok(["op": "create_project", "format": "1920x1080", "name": "Trip"]).message.contains("nothing new was made"))
        b.ok(["op": "update_project", "project": "trip", "format": "1080x1920"])
        #expect(b.ok(["op": "create_project", "format": "1920x1080", "name": "Trip"]).warnings.contains { $0.contains("It is 1080×1920, not 1920×1080") })
    }

    /// The app with a project on the screen.
    private final class Screen: CommandHost, @unchecked Sendable {
        let files: FileHost, on: ID
        init(_ files: FileHost, _ on: ID) { self.files = files; self.on = on }
        var store: ProjectStore { files.store }
        var open: OpenState? { OpenState(project: on, comp: "main", playhead: 0, selection: []) }
        func projects() throws -> [ProjectInfo] { try files.projects() }
        func load(_ id: ID) throws -> Project { try files.load(id) }
        func edit<R>(_ id: ID, who: String, _ change: (inout Project) throws -> (R, String)) throws -> R { try files.edit(id, who: who, change) }
        func create(_ p: Project, who: String) throws { try files.create(p, who: who) }
        func remove(_ id: ID, who: String) throws -> ProjectStore.Removed { try files.remove(id, who: who) }
        func undo(_ id: ID, redo: Bool, who: String) throws -> String? { try files.undo(id, redo: redo, who: who) }
        func show(project: ID?, comp: ID?, time: Double?, select: [ID]?) throws {}
    }

    /// The same with a project somebody else made. Is it on the screen, a second one of its name would be an empty video beside the one that is meant.
    @Test func theProjectOnTheScreen() throws {
        let b = try Bench.colors(), app = CommandEngine(host: Screen(FileHost(store: b.store), "trip"))
        let r = app.run(["op": "create_project", "name": "Trip", "format": "vertical"], who: "hydra")
        #expect(!r.ok && r.message.contains(#"open in the app, so nothing new was made. It is project trip, 640×360, 10 s long, with 6 clips. To change that one: update_project {"project": "trip", "format": "1080x1920"}. For a new video use another name: create_project {"name": "Trip 2", "format": "vertical"}."#), "\(r.message)")
        let rate = app.run(["op": "create_project", "name": "Trip", "format": "vertical 60fps"], who: "hydra").message
        #expect(rate.contains(#"To change that one: update_project {"project": "trip", "format": "1080x1920", "fps": 60}."#), "\(rate)")
        #expect(b.store.list().count == 1 && app.run(["op": "create_project", "name": "Trip 2"], who: "hydra").ok)
        // One that isn't on the screen stays what it is, and the new one is told apart by its id: asked which is meant, a model that was to make
        // a new video worked on the old one.
        let other = CommandEngine(host: Screen(FileHost(store: b.store), "trip-2")).run(["op": "create_project", "name": "Trip"], who: "hydra")
        #expect(other.ok && other.warnings == ["The one from before is kept as trip, with 6 clips."], "\(other.message)")
    }

    /// "Slow the video down to half speed": update_project with "speed", and the answer began with "it is like that already".
    @Test func whatClipsHaveForTheProject() throws {
        let b = try Bench.trip()
        b.no(["op": "update_project", "project": "Trip", "speed": 0.5], "no clip on the main lane yet")
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path), .string(Material.song.path)]])
        func clips(_ kind: ClipKind) throws -> [Clip] { try b.comp.clips.filter { $0.kind == kind } }
        let r = b.ok(["op": "update_project", "project": "Trip", "speed": 0.5])
        #expect(try clips(.video).map(\.speed) == [0.5, 0.5] && clips(.audio).map(\.speed) == [1] && r.warnings.contains { $0.contains("A project has no “speed”") }, "\(r.all)")
        let both = b.ok(["op": "update_project", "project": "Trip", "format": "vertical", "fit": "fill"])
        #expect(try b.comp.height == 1920 && clips(.video).allSatisfy { $0.fit == .fill } && !both.all.contains("fit_media"), "\(both.all)")
        b.no(["op": "update_project", "project": "Trip", "mood": "happy"], "Nothing was changed: a project has no “mood”")
        #expect(b.ok(["op": "update_project", "project": "Trip", "format": "vertical"]).message.contains("like that already"))
    }

    /// "Make it vertical, so that the pictures fill the frame": that they don't was passed over in five of five runs, as long as it wasn't a call.
    @Test func barsAfterAnotherFrame() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        let r = b.ok(["op": "update_project", "project": "Trip", "format": "1080x1920"])
        #expect(r.warnings.contains { $0.contains(#"Next: fit_media {"project": "trip", "style": "crop"}"#) }, "\(r.all)")
        b.ok(["op": "fit_media", "project": "trip", "style": "crop"])
        #expect(try b.comp.clips.allSatisfy { $0.fit == .fill })
        // Those on other lanes are named. A small picture never filled the frame, and one that is locked can't be cropped.
        let c = try Bench.trip(), main = c.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip, over = c.ok(["op": "add_clip", "media": .string(Material.beach.path), "lane": 1, "at": 1, "duration": 1]).clip
        let small = c.ok(["op": "add_clip", "media": .string(Material.beach.path), "lane": 2, "at": 1, "duration": 1]).clip
        c.ok(["op": "set", "clip": .string(small), "set": ["scale": 40]])
        #expect(c.ok(["op": "update_project", "format": "1080x1920"]).warnings.contains { $0.contains("2 clips no longer fill the frame. Next: fit_media {\"project\": \"trip\", \"clip\": \"\(main), \(over)\", \"style\": \"crop\"}") })
        c.ok(["op": "undo"])
        // In a batch only those are named that no other step took care of.
        for (k, left) in [(main, true), ("\(main), \(over)", false)] {
            let r = c.ok(["op": "batch", "ops": [["op": "update_project", "format": "1080x1920"], ["op": "fit_media", "clip": .string(k)]]])
            #expect(r.all.contains("1 clip no longer fills the frame. Next: fit_media {\"project\": \"trip\", \"clip\": \"\(over)\"") == left && r.all.contains("no longer fill") == left, "\(r.all)")
            c.ok(["op": "undo"])
        }
        c.ok(["op": "set", "clip": .string(main), "set": ["locked": true]])
        #expect(c.ok(["op": "update_project", "format": "1080x1920"]).warnings.contains { $0.contains("1 clip no longer fills the frame. Next: fit_media {\"project\": \"trip\", \"clip\": \"\(over)\"") })
    }

    /// "end": "end" and "fadeOut": 2 of the instructions, written as "out": "fadeOut: 2": refused five times, and then the song had no fade.
    @Test func theFadeAsAnOut() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        let r = b.ok(["op": "add_clip", "project": "trip", "media": .string(Material.song.path), "end": "end", "out": "fadeOut: 2"])
        #expect(try b.comp.clip(r.clip)?.prop("fadeOut").value.number == 2 && b.comp.clip(r.clip)?.end == b.comp.duration, "\(r.all)")
    }

    /// "The video should be 12 seconds long": what was too much was cut off everywhere, and the music stopped without its fade.
    @Test func theFadeAfterTheEndWasCutOff() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end", "fadeOut": "2", "fadeIn": 1]).clip
        func fades() throws -> [Double?] { let k = try b.comp.clip(song); return [k?.end, k?.prop("fadeIn").value.number, k?.prop("fadeOut").value.number] }
        b.ok(["op": "delete_range", "project": "trip", "from": "0:07", "to": "end"])
        #expect(try fades() == [7, 1, 2])
        b.ok(["op": "delete_range", "project": "trip", "from": 0, "to": 1])
        #expect(try fades() == [6, 1, 2])
        // A piece out of the middle leaves both ends, and no fade at the cut.
        b.ok(["op": "delete_range", "project": "trip", "from": 2, "to": 3])
        #expect(try b.comp.clips.filter { $0.kind == .audio }.sorted { $0.start < $1.start }.map { [$0.prop("fadeIn").value.number, $0.prop("fadeOut").value.number] } == [[1, 0], [0, 2]])
    }

    /// "in": "end-2", "out": "0:12" without a clip. Two calls were offered, the second one led to the next refusal, and that one to cutting a second out.
    @Test func fromTheEndToTheFront() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        let wrong = b.no(["op": "trim", "project": "trip", "in": "end-2", "out": "0:06"], #"To let the whole video end at 0:06: delete_range {"from": "0:06", "to": "end"}"#)
        #expect(!wrong.message.contains("out of it"), "\(wrong.message)")
        b.no(["op": "delete_range", "project": "trip", "from": "end-2", "to": "0:06"], #"To let the video end at 6 s: delete_range {"from": 6, "to": "end"}"#)
        b.no(["op": "trim", "project": "trip", "in": 1, "out": 3], "To let the whole video end at 3", "To take 1 to 3 out of it")
        #expect(!b.no(["op": "trim", "project": "trip", "in": "end-2", "out": "end"], "To take end-2 to end out of it").message.contains("whole video end"))
        // The video is 9 s long, and nothing can be done behind its end.
        let late = b.no(["op": "trim", "project": "trip", "start": 3, "end": 12], #"To keep only 3 to end of the video: delete_range {"from": 0, "to": 3}."#, #"delete_range {"from": 3, "to": "end"}"#)
        #expect(!late.message.contains("12"), "\(late.message)")
        #expect(!b.no(["op": "trim", "project": "trip", "start": 10, "end": 12], "The whole video is only 9 s long.").message.contains("delete_range"))
    }

    /// "all" moves what can move that way: with a song among the clips nothing had moved at all.
    @Test func allMeansThoseThatHaveIt() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        b.ok(["op": "add_text", "text": "Hello", "at": 1, "duration": 2])
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"]).clip
        let r = b.ok(["op": "animate", "clip": "all", "property": "scale", "from": 100, "to": 120])
        #expect(try b.comp.clips.filter { $0.id != song }.allSatisfy { $0.prop("scale").keys.count == 2 } && r.all.contains("has no “scale” and stayed as it was"), "\(r.all)")
        let loud = b.ok(["op": "animate", "clip": "all", "property": "volume", "from": 100, "to": 0])
        #expect(try b.comp.clip(song)?.prop("volume").keys.count == 2 && loud.all.contains("“Hello” has no “volume” and stayed as it was"), "\(loud.all)")
        b.no(["op": "animate", "clip": "all", "property": "flurb", "from": 0, "to": 1], "flurb")
        // One that can't is told so, whoever else is there.
        b.no(["op": "animate", "clip": .string(song), "property": "scale", "from": 100, "to": 120], "has no “scale”")
    }

    /// "Take off the last two seconds" came as "from the end, 2", and as a new end with the two seconds as the length: 38 seconds were cut off instead.
    @Test func theLastTwoSeconds() throws {
        let b = try Bench.colors(), long = try b.comp.duration
        #expect(long == 10)
        b.no(["op": "delete_range", "from": "end", "to": "2"], #"nothing to take out after 10 s. Its last 2 s are delete_range {"from": "end-2", "to": "end"}."#)
        #expect(!b.no(["op": "delete_range", "from": "end", "to": 8], "nothing to take out after").message.contains("end-8"))
        b.ok(["op": "delete_range", "from": "end-2", "to": "end"])
        #expect(try b.comp.duration == 8)
        b.ok(["op": "trim", "clip": "c4", "duration": 2])
        let r = b.ok(["op": "trim", "clip": "c4", "end": 7.5, "duration": "0.5"])
        #expect(try b.comp.clip("c4")?.duration == 1.5 && b.comp.duration == 7.5 && r.warnings.contains { $0.contains("read as what comes off") }, "\(r.all)")
        // Where they say the same there is nothing to say.
        #expect(try b.ok(["op": "trim", "clip": "c4", "end": 7, "duration": 1]).warnings.isEmpty && b.comp.clip("c4")?.duration == 1)
        // A length that is only near: the length counts, as ever.
        #expect(try b.ok(["op": "trim", "clip": "c1", "end": 1.5, "duration": 1]).warnings.contains { $0.contains("“end” was left out") } && b.comp.clip("c1")?.duration == 1)
    }

    /// Four calls that were really sent, and led nowhere or to something that nobody wanted.
    @Test func smallWrongTurns() throws {
        let b = try Bench.trip()
        b.ok(["op": "import_media", "files": [.string(Material.beach.path), .string(Material.song.path)]])
        let m = try #require(try b.project.media.first)
        // A line of the list, as it stands in read_project.
        b.ok(["op": "add_clip", "media": .string("\(m.id) \"\(m.name)\" video \(m.width)×\(m.height) 6 s 30 fps unused")])
        b.ok(["op": "add_clip", "media": .string("\(m.id) “\(m.name)” video")])
        b.no(["op": "add_clip", "media": .string("\(m.id) forest")], "There is no media")
        #expect(try b.comp.clips.map(\.media) == [m.id, m.id])
        // Without its effect a generator shows nothing, and a color is only that.
        let g = b.ok(["op": "add_generator", "generator": "clouds", "duration": 4]).clip, e = try #require(try b.clip(g).effects.first?.id)
        b.ok(["op": "add_effect", "clip": .string(g), "effect": "glow"])
        #expect(b.ok(["op": "remove_effect", "clip": .string(g), "effect": "glow"]).warnings.isEmpty)
        #expect(b.ok(["op": "remove_effect", "project": "trip", "clip": .string(g), "effect": .string(e)]).warnings.contains { $0.contains("shows nothing now: that effect was its picture") && $0.contains(#"delete_clips {"clip": "\#(g)"}"#) })
        let red = b.ok(["op": "add_solid", "color": "red", "duration": 2]).clip
        b.ok(["op": "add_effect", "clip": .string(red), "effect": "gradient"])
        #expect(b.ok(["op": "remove_effect", "clip": .string(red), "effect": "gradient"]).warnings.contains { $0.contains("is only a plain area of one color now") })
        // The words of a text don't grow from 100 to 130, and don't appear from 0 to 100.
        let t = b.ok(["op": "add_text", "text": "Good morning", "at": 1, "duration": 3]).clip
        for (from, to, what) in [("100", "130", #""property": "scale", "from": "100", "to": "130""#), ("0", "100", #""property": "reveal", "from": 0, "to": 100"#)] {
            let r = b.no(["op": "animate", "project": "trip", "clip": .string(t), "property": "text", "from": .string(from), "to": .string(to)], "instead of “Good morning”")
            #expect(r.message.contains(#""clip": "\#(t)", \#(what)}"#), "\(r.message)")
        }
        b.ok(["op": "animate", "clip": .string(t), "property": "text", "keyframes": [["time": 0, "value": "3"], ["time": 1, "value": "2"]]])
        b.ok(["op": "undo"])
        b.ok(["op": "animate", "clip": .string(t), "property": "text", "from": "Good", "to": "morning"])
        b.ok(["op": "undo"])
        // A text has no file. Its “in” and “out” are where it should be.
        b.no(["op": "trim", "project": "trip", "clip": .string(t), "in": "0:00.5", "out": "0:03.5"], "no file to trim", #"To have it at 0.5–3.5 s: move {"clip": "\#(t)", "to": 0.5}"#)
        let r = b.no(["op": "trim", "project": "trip", "clip": .string(t), "in": 2, "out": 3.5], #"set {"clip": "\#(t)", "set": {"#)
        #expect(r.message.contains(#""start": 2"#) && r.message.contains(#""duration": 1.5"#), "\(r.message)")
        #expect(b.no(["op": "trim", "clip": .string(t), "in": 2], "no file to trim").message.hasSuffix("Use “duration”."))
        b.no(["op": "delete_range", "from": "end", "to": "end"], #"Its last seconds begin at "end-<seconds>"."#)
    }

    /// Half speed led to the style "slow_down". Now a ramp is called what it does, and the old names still work.
    @Test func rampsAreCalledWhatTheyDo() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        func speeds(_ style: String) throws -> (String, [Double]) {
            let r = b.ok(["op": "speed_ramp", "clip": .string(k), "style": .string(style)]), keys = try b.clip(k).prop("timeRemap").keys
            b.ok(["op": "undo"])
            return (r.message, keys.map(\.v.number))
        }
        for (new, old) in [("fast_to_slow", "slow_down"), ("slow_to_fast", "speed_up")] {
            let a = try speeds(new), o = try speeds(old)
            #expect(a.1 == o.1 && a.1.count > 2 && !a.0.contains("This is a ramp"), "\(a.0)")
            #expect(o.0.contains("This is a ramp") == (old == "slow_down"), "\(o.0)")
        }
        b.no(["op": "speed_ramp", "clip": .string(k), "style": "sideways"], "fast_to_slow", "slow_to_fast")
    }

    /// A video without sound was taken for the song, and the answer spoke of the fade of its sound.
    @Test func theFadeOfASilentVideo() throws {
        let b = try Bench.trip(), r = b.ok(["op": "add_clip", "media": .string(Material.street.path), "end": "end", "fadeOut": "2"])
        #expect(r.warnings.contains { $0.contains("“fadeOut” is for sound, and \(r.clip) “street” is a video without any.") }, "\(r.all)")
    }

    /// Three lines, but not when each is shown: "leave them out" and "look for the silence" were taken up, and the pauses cut out of the video.
    @Test func linesWithoutTimes() throws {
        let b = try Bench.colors()
        let said = b.no(["op": "add_captions", "style": "plain box", "captions": .string(#"We drove all night\n\n\nThe sea was waiting\n\n\nAnd then the stripes"#), "clip": "all"], "3 lines without their times", #"{"start": 0, "end": 2, "text": "We drove all night"}"#)
        #expect(!said.all.contains("silence"))
    }

    /// A second background "at": 0, "lane": 0: the first one and the title over it went to 0:05 without a word, and the video was twice as long.
    @Test func whoMakesRoom() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_generator", "generator": "synthHorizon", "lane": 0, "at": 0, "duration": "5"])
        b.ok(["op": "add_text", "text": "Y2K DREAMS", "at": 0, "duration": 5])
        let r = b.ok(["op": "add_generator", "at": 0, "duration": "5", "generator": "neonTunnel", "lane": 0])
        #expect(r.warnings.contains { $0.contains("c1 “Synth Horizon”") && $0.contains("Y2K DREAMS") && $0.contains("begin 5 s later now, to make room for it.") }, "\(r.all)")
        let two = b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)], "at": 0, "lane": 0])
        #expect(two.warnings.contains { $0.contains("begin 9 s later now, to make room for them.") }, "\(two.all)")
        // Who asks for just that needs no word about it.
        #expect(!b.ok(["op": "add_solid", "color": "black", "at": 0, "how": "insert", "duration": 1]).all.contains("make room"))
        #expect(!b.ok(["op": "add_solid", "color": "black", "at": "end", "duration": 1]).all.contains("make room"))
    }

    /// A list without its brackets, and one that was written as if it stood in a text: refused nine times in three runs.
    @Test func listsWithoutBrackets() throws {
        let list = #"{"start":0,"end":2,"text":"We drove all night"},{"start":2,"end":5,"text":"The \"sea\" was waiting"},{"start":6,"end":9,"text":"And then the stripes"}"#
        let plain = #"[{\"start\":0,\"end\":2,\"text\":\"We drove all night\"},{\"start\":2,\"end\":5,\"text\":\"The sea was waiting\"},{\"start\":6,\"end\":9,\"text\":\"And then the stripes\"}]"#
        for s in [list, plain, String(plain.dropFirst().dropLast())] {
            let b = try Bench.colors()
            b.ok(["op": "add_captions", "project": "trip", "captions": .string(s), "style": "plain box"])
            #expect(try b.comp.clips.filter { $0.kind == .text && $0.lane > 1 }.map(\.start) == [0, 2, 6], "\(s)")
        }
    }

    /// The last bracket of the list is missing. As it was sent, twice.
    @Test func aLostBracket() throws {
        let b = try Bench.colors(), list = #"[{"start":0,"end":2,"text":"We drove [all] night"},{"start":2,"end":5,"text":"The sea was waiting"},{"start":6,"end":9,"text":"And then the stripes"}"#
        b.ok(["op": "add_captions", "captions": .string(list), "project": "trip", "style": "plain box"])
        #expect(try b.comp.clips.filter { $0.kind == .text && $0.start == 6 }.map { $0.prop("text").value.text } == ["And then the stripes"])
        // Cut off in the middle of a word nobody knows what is missing.
        b.no(["op": "add_captions", "captions": .string(String(list.dropLast(6)))], "is none of these")
    }

    /// "at": "end-2" stands in the definitions as an example of a time, and was sent beside four clips: one of three cuts got the transition.
    @Test func aMomentWithoutACut() throws {
        let b = try Bench.colors()
        func joined() throws -> [Double] { try b.comp.clips.filter { $0.lane == 0 && $0.transitionIn != nil }.map(\.start).sorted() }
        let r = b.ok(["op": "add_transition", "project": "trip", "at": "end-1", "clip": "c1,c2,c3,c4,c5", "transition": "crossfade", "side": "both"])
        #expect(try joined() == [2, 4, 6, 8] && r.warnings.contains { $0.contains("“at” is 9 s, where no cut is") }, "\(r.all)")
        b.ok(["op": "undo"])
        // Where there is one, it is meant; and the end of the video is its end.
        b.ok(["op": "add_transition", "at": 5.9, "clip": "c1,c2,c3,c4,c5", "transition": "crossfade"])
        #expect(try joined() == [6])
        b.ok(["op": "undo"])
        b.ok(["op": "add_transition", "at": "end", "clip": "c1,c2,c3,c4,c5", "transition": "crossfade"])
        #expect(try joined().isEmpty && b.clip("c5").transitionOut != nil)
    }

    /// "Play everything after it at half speed": animate with "property": "speed", and the answer was that a video clip has no speed.
    @Test func animatingTheSpeed() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        let ids = try b.comp.clips.map(\.id).joined(separator: ",")
        func no(_ more: [String: JSON]) -> String { b.no(.object(more.merging(["op": "animate", "project": "Trip", "clip": .string(ids), "property": "speed"]) { a, _ in a }), "has no keyframes").message }
        let half = "set {\"clip\": \"\(ids)\", \"set\": {\"speed\": 0.5}}"
        #expect(no(["start": "0", "end": "8.5", "to": "0.5"]).contains(half) && no(["from": "0:02.00", "to": "0:04.50", "ease": "linear"]).contains(half) && no(["to": "50%"]).contains(half))
        #expect(no(["from": "0.5", "to": "0.25"]).contains(#""points": [{"speed": 0.5, "time": 0}, {"speed": 0.25, "time":"#))
        b.ok(["op": "set", "clip": .string(ids), "set": ["speed": 0.5]])
        // A generator has one that can move.
        let g = b.ok(["op": "add_generator", "generator": "starfield", "duration": 3])
        b.ok(["op": "animate", "clip": .string(g.clip), "property": "speed", "from": 10, "to": 40])
    }

    /// "Fade the text “Hello” out" began with adding it once more, in three of three runs, and there were up to four of it.
    @Test func theSameWordsAtTheSameTime() throws {
        let b = Bench()
        b.ok(["op": "create_project", "name": "Trip"])
        b.ok(["op": "add_solid", "color": "navy", "duration": 10])
        let id = try #require(b.ok(["op": "add_text", "text": "Hello", "at": 1, "duration": 3]).clip), before = try b.comp.clips
        for more: [String: JSON] in [["at": "0:01"], [:], ["at": "0:01", "color": "white", "size": 96, "position": "center", "duration": "5"]] {
            let r = b.ok(.object(more.merging(["op": "add_text", "project": "Trip", "text": "Hello"]) { a, _ in a }))
            #expect(r.message.hasPrefix("Nothing was added: \(id) “Hello” says that already, at 1–4 s. For a second one say where or when, with “position” or “at”.") && r.clip == id, "\(more): \(r.all)")
            // One call for each wish. (With the fade alone it was copied by those who wanted the words to grow.)
            for w in [#"set {"clip": "\#(id)", "set": {"text": "<the new words>"}}"#, #"animate {"clip": "\#(id)", "property": "scale", "from": 100, "to": 120}"#, #"set {"clip": "\#(id)", "set": {"fadeOut": 0.5}}"#] { #expect(r.message.contains(w), "\(more): \(r.message)") }
        }
        #expect(try b.comp.clips == before)
        // At another time, in another place or with other looks it is another one.
        for more: [String: JSON] in [["at": 5], ["at": 1, "position": "top"], ["at": 1, "color": "red"], ["at": 1, "motion": "fade out"]] {
            #expect(b.ok(.object(more.merging(["op": "add_text", "text": "Hello"]) { a, _ in a })).message.hasPrefix("Added"), "\(more)")
            b.ok(["op": "undo"])
        }
    }

    /// First "in": 3, "out": 5, then "in": 0, "out": 3: “its end can't go to 3 s”. And 3 to 6 of a clip that is at 3–8 was refused as more than
    /// its file has, eight times in a row.
    @Test func anotherPartOfAFile() throws {
        let b = try Bench.colors(), id = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "in": 3, "out": 5]).clip
        func part(_ id: ID) throws -> [Double] { let k = try b.clip(id); return [k.start, k.end, k.sourceIn].map { ($0 * 100).rounded() / 100 } }
        b.ok(["op": "trim", "project": "trip", "clip": .string(id), "in": "0", "out": "3"])
        #expect(try part(id) == [10, 13, 0])
        b.ok(["op": "trim", "clip": .string(id), "in": "4", "out": "5"])
        #expect(try part(id) == [10, 11, 4])
        b.ok(["op": "trim", "clip": .string(id), "in": 0, "out": 6])
        let r = b.ok(["op": "trim", "clip": .string(id), "in": "10", "out": "13"])
        #expect(try part(id) == [10, 13, 0] && r.warnings.contains { $0.contains("So 10–13 s was read as times on the timeline") }, "\(r.all)")
        // On a lane of its own a clip can begin earlier. Where there is no room for that, it stays where it is.
        let top = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "at": 2, "lane": 3, "in": 3, "out": 5]).clip
        b.ok(["op": "trim", "clip": .string(top), "in": 2, "out": 5])
        #expect(try part(top) == [1, 4, 2])
        let s = b.ok(["op": "trim", "clip": .string(top), "in": 0, "out": 3])
        #expect(try part(top) == [1, 4, 0] && s.message.contains("3 s long as before (1–4 s), plays 0–3 s of the file") && s.warnings.isEmpty, "\(s.all)")
    }

    /// "side": "both" without a clip: the video faded in and out, and no cut had anything.
    @Test func bothSidesOfEveryClip() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_transition", "project": "trip", "side": "both", "transition": "crossfade"])
        #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id) == ["c2", "c3", "c4", "c5"] && b.comp.clips.allSatisfy { $0.transitionOut == nil }, "\(r.all)")
        #expect(r.warnings.contains { $0.contains(#"add_transition {"project": "trip", "transition": "dipToColor", "side": "both"}"#) }, "\(r.all)")
        b.ok(["op": "undo"])
        b.ok(["op": "add_transition", "project": "trip", "side": "both", "transition": "fade to black"])
        #expect(try b.clip("c1").transitionIn != nil && b.clip("c5").transitionOut != nil && b.clip("c2").transitionIn == nil)
    }

    /// The last picture and the song in one call, when the other pictures are there already: the song began with the last picture.
    @Test func theSongComesWithTheLastPicture() throws {
        let b = try Bench.colors(), files = JSON.string("\(Material.beach.path), \(Material.song.path)")
        b.ok(["op": "add_clip", "media": files])
        #expect(try b.comp.clips.filter { $0.kind == .audio }.map { [$0.start, $0.end] } == [[0, 16]])
        // The next one is for the pictures it came with.
        b.ok(["op": "add_clip", "media": .string("\(Material.beach.path), \(Material.voice.path)")])
        #expect(try b.comp.clips.filter { $0.kind == .audio && $0.start > 0 }.map { [$0.start, $0.end] } == [[16, 22]])
    }

    /// "Let me start fresh": create_project with the same name, eighteen times in a row, and each time the answer that it is there.
    @Test func whoWantsToBeginAgain() throws {
        let b = try Bench.trip(), t = Talk(b), args: JSON = ["name": "City Night", "format": "vertical (1080×1920)", "fps": 30]
        func new() -> String { t.call("create_project", args).text }
        func fill(_ id: String) { _ = t.call("add_solid", ["project": .string(id), "color": "red"]) }
        #expect(new().contains("Its id is city-night,"))
        fill("city-night")
        #expect(new().contains("so nothing new was made"))
        // Work that went on in between makes it a new question.
        fill("city-night")
        #expect(new().contains("so nothing new was made"))
        for _ in 0..<2 {
            let r = new()
            #expect(r.contains("A new project “City Night” is created: 1080×1920, 30 fps, empty. Its id is city-night-2,") && r.contains("The one from before is kept as city-night, with 2 clips"), "\(r)")
        }
        fill("city-night-2")
        #expect(new().contains("so nothing new was made") && new().contains("so nothing new was made") == false)
        #expect(b.store.list().filter { $0.id.hasPrefix("city-night") }.count == 3)
    }

    /// “For another project use another name”: "birthday_video" after "birthday-video" was answered with the first one, eleven times.
    @Test func anotherNameIsAnotherProject() throws {
        let b = Bench(), new: (String) -> CommandResult = { b.ok(["op": "create_project", "name": .string($0), "format": "1920x1080", "fps": 30]) }
        let first = new("birthday-video").project
        b.ok(["op": "add_solid", "color": "red", "project": .string(first ?? "")])
        #expect(new("Birthday-Video").project == first)
        let r = new("birthday_video")
        #expect(r.project != first && r.warnings == ["The one from before is kept as birthday-video, with 1 clip."], "\(r.all)")
        #expect(new("birthday-video").project == r.project)
    }

    /// "end": 12 behind clips that go until 10 is two seconds. It was counted from the start of the video, and five seconds were added. "end": "end"
    /// got the advice to add the clip once more, and that was done.
    @Test func anEndBehindTheOthers() throws {
        let b = try Bench.colors(), beach = JSON.string(Material.beach.path)
        let r = b.ok(["op": "add_clip", "media": beach, "end": "12"])
        #expect(try b.clip(r.clip).start == 10 && b.clip(r.clip).duration == 2, "\(r.all)")
        let all = b.ok(["op": "add_clip", "media": beach, "end": "end", "out": "end", "in": 1])
        #expect(try b.clip(all.clip).duration == 5 && all.warnings.isEmpty, "\(all.all)")
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "end": 20]).clip).duration == 3)
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "gradient", "end": 21]).clip).duration == 1)
        #expect(try b.clip(b.ok(["op": "add_text", "text": "Hi", "after": "c2", "end": 5]).clip).duration == 1)
        // What ends before it would begin is as long as that; and where a place was named, that is a mistake.
        let short = b.ok(["op": "add_clip", "media": beach, "end": 3])
        #expect(try b.clip(short.clip).duration == 3 && short.warnings.contains { $0.contains("“end” 3 s was read as its length") }, "\(short.all)")
        b.no(["op": "add_text", "text": "Hi", "at": 4, "end": 3], "has to be after the start")
        #expect(b.ok(["op": "add_clip", "media": beach, "at": 0, "lane": 3, "end": "end"]).warnings.filter { $0.contains("has only 6 s from there") }.count == 1)
    }

    /// "out": "end-2" was refused four times in one run. In a file it is what it is on the timeline.
    @Test func beforeTheEndOfAFile() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "in": "0", "out": "end-2"]).clip
        #expect(try b.clip(k).duration == 4 && b.clip(k).sourceIn == 0)
        b.ok(["op": "add_text", "text": "Hi", "at": 0, "duration": 20])
        b.ok(["op": "trim", "clip": .string(k), "in": "0", "out": "end-3"])
        #expect(try b.clip(k).duration == 3)
        b.ok(["op": "trim", "clip": .string(k), "in": "50%", "out": "end"])
        #expect(try b.clip(k).sourceIn == 3 && b.clip(k).duration == 3)
    }

    /// "disabled": true is "enabled": false. It was refused, as a setting that Glow doesn't have.
    @Test func switchedOffInOtherWords() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_effect", "clip": "c1", "effect": "glow"])
        func isOn() throws -> Bool { try b.clip("c1").effects.first?.enabled ?? false }
        for word in ["disabled", "bypass", "hidden", "off", "muted"] {
            for off in [true, false] {
                b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", .init(stringLiteral: word): .bool(off)])
                #expect(try isOn() == !off, "\(word) \(off)")
            }
        }
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "settings": ["disabled": true, "amount": 30]])
        #expect(try !isOn() && b.clip("c1").effects.first?.params["amount"]?.value.number == 30)
    }

    /// "out": "-2" takes two seconds off the end. A color has no file, but it has an end.
    @Test func offTheEndWithoutAFile() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_solid", "color": "navy", "duration": 6]).clip
        b.ok(["op": "trim", "clip": .string(k), "out": "-2"])
        #expect(try b.clip(k).duration == 4)
        b.no(["op": "trim", "clip": .string(k), "out": "-9"], "Use “duration”")
    }

    /// One speed is no ramp. It was left out, and the clip went fast, slow and fast.
    @Test func aRampOfOneSpeed() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        let r = b.ok(["op": "speed_ramp", "clip": .string(k), "speed": 0.5])
        #expect(try b.clip(k).speed == 0.5 && b.clip(k).props["timeRemap"] == nil && r.warnings.allSatisfy { !$0.contains("speed_ramp") && !$0.contains("no ramp") }, "\(r.all)")
        b.ok(["op": "undo"])
        // (Also “50%”, and for several clips at once.)
        b.ok(["op": "speed_ramp", "clip": .string(k), "speed": "200%"])
        #expect(try b.clip(k).speed == 2)
        b.ok(["op": "undo"])
        let both = b.ok(["op": "speed_ramp", "clip": .string(k), "style": "hero", "speed": 0.5])
        #expect(try b.clip(k).props["timeRemap"] != nil && both.warnings.contains { $0.contains("beside a “style” it was left out") }, "\(both.all)")
    }

    /// Models write texts as if they were web pages. What stood in the picture was “<b>Sale</b>”.
    @Test func tagsInTexts() throws {
        let b = try Bench.trip()
        func say(_ t: String, _ more: [String: JSON]) throws -> (String, Double, [String]) {
            let r = b.ok(.object((["op": "add_text", "text": .string(t), "duration": 1] as [String: JSON]).merging(more) { $1 })), k = try b.clip(r.clip)
            return (k.prop("text").value.text, k.prop("weight").value.number, r.warnings)
        }
        let all = try say("<b>Sale</b>", [:]), some = try say("<b>Milk</b><br>and <i class=\"x\">eggs</i>", [:]), own = try say("<strong>Thin</strong>", ["weight": 300])
        #expect(all.0 == "Sale" && all.1 == 800 && all.2 == ["Tags like <b> aren't shown: a text has one look all through. All of it is bold."], "\(all)")
        #expect(some.0 == "Milk\nand eggs" && some.1 < 800 && some.2.first?.contains("“weight”: 800") == true, "\(some)")
        #expect(own.0 == "Thin" && own.1 == 300, "\(own)")
        for t in ["I <3 you & a < b", "<name> goes here", "5 > 3", "x</b>"] { let r = try say(t, [:]); #expect(r.0 == t && !r.2.contains { $0.hasPrefix("Tags") }, "\(r)") }
    }
}
