import CoreGraphics
import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXRender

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
        #expect(b.ok(["op": "delete_range", "from": 3, "to": 7]).message.hasPrefix("Took out 0:03.00–0:07.00 (4 s). c3 “Solid” was all in there, so it is gone. After the cut: c4 “Solid” 0:03.00–0:04.00, c5 “Solid” 0:04.00–0:06.00."))
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_range", "from": 2.5, "to": 3]).message.contains("(new) 0:02.50–0:03.50, c3 “Solid” 0:03.50–0:05.50"))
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
        #expect(r.warnings.contains { $0.contains("c6 “Hello” says the same already, at 0:00.00–0:02.00") }, "\(r.all)")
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
        #expect(first.message.contains("c1 → c2 at 0:02.00") && first.message.contains("1 of the 4 cuts"), "\(first.message)")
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
        #expect(try b.store.list().count == 2)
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
        _ = t.call("trim", ["project": "trip", "clip": "c2", "start": 2.5, "end": 3.5])
        let r = t.call("delete_range", range)
        #expect(!r.bad && r.text.contains("taken back first"), "\(r.text)")
        #expect(try b.comp.duration == 9)
        _ = t.call("undo", ["project": "trip"]); #expect(try b.comp.duration == 10)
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
        #expect(b.ok(["op": "apply_motion", "clip": "c2", "motion": "zoom in"]).warnings.contains { $0.contains("\"motion\": \"Slow Push In\"") })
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

    @Test func theSameCallAgain() throws {
        let b = try Bench.colors(), t = Talk(b), wrong: JSON = ["project": "trip", "clip": "c9", "opacity": 50]
        let first = t.call("set", wrong), again = t.call("set", wrong)
        #expect(first.bad && !first.text.contains("sent before"))
        #expect(again.bad && again.text.contains("sent before") && again.text.contains("Example: {\"op\": \"set\", \"project\": \"trip\"") && again.text.contains("main lane:"), "\(again.text)")
        // Another mistake is a new one.
        #expect(!t.call("set", ["project": "trip", "clip": "c8", "opacity": 50]).text.contains("sent before"))
        let look: JSON = ["project": "trip", "at": 1, "width": 160]
        #expect(t.call("render_frame", look).parts.count == 2)
        let second = t.call("render_frame", look), third = t.call("render_frame", look)
        #expect(second.parts.count == 1 && second.text.hasPrefix("The answer is the same as before.") && second.text.contains("You are finished") && second.text.contains("at 0:01") && second.text.contains("picture is the one you have"), "\(second.text)")
        #expect(third.text.contains("You are finished") && !third.text.contains("at 0:01"), "\(third.text)")
        // Long ago it is a new question.
        for i in 0..<9 { _ = t.call("get_clip", ["project": "trip", "clip": .string("c\(i % 5 + 1)")]) }
        #expect(t.call("render_frame", look).parts.count == 2)
        // After a change it is a new question, whoever made it.
        _ = t.call("set", ["project": "trip", "clip": "c1", "opacity": 50])
        #expect(t.call("render_frame", look).parts.count == 2)
        b.ok(["op": "set", "clip": "c1", "opacity": 20])
        #expect(t.call("render_frame", look).parts.count == 2)
        let text: JSON = ["project": "trip", "text": "Twice", "at": 3]
        #expect(!t.call("add_text", text).text.contains("done twice") && t.call("add_text", text).text.contains("done twice"))
        _ = t.call("undo", ["project": "trip"])
        #expect(t.call("add_text", text).text.contains("took it back"))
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
        #expect(once.text.contains("its last 1 s") && !once.text.contains("settings") && more.text.hasPrefix("The answer is the same"), "\(once.text) \(more.text)")
    }

    /// Several conversations can share one server: the next one hasn't seen the picture that the one before it got.
    @Test func afterAWhileItIsANewQuestion() throws {
        let look = try #require(Op.find("render_frame")), args: [String: JSON] = ["project": "trip", "at": 1], from = Date()
        let picture = CommandResult("trip at 0:01", project: "trip", picture: Data([0x89, 1, 2]))
        var echo = Echo()
        func ask(_ after: Double) -> CommandResult { echo.hear(look, args, picture, at: from + after) { _ in CommandResult("one clip", data: ["clips": 1]) } }
        #expect(ask(0).picture != nil)
        #expect(ask(5).picture == nil)
        #expect(ask(100).picture == nil)
        #expect(ask(230).picture != nil)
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
    }
}
