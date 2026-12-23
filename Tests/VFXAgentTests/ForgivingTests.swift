import CoreGraphics
import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// Calls that say what is meant, only not the way the command has it. Small models really sent them.
@Lane4 struct ForgivingTests {
    @Test func framesInWords() throws {
        #expect(Format.size("vertical (1080x1920)")! == (1080, 1920) && Format.size("landscape (1920×1080)")! == (1920, 1080))
        #expect(Format.size("4K 9:16")! == (2160, 3840) && Format.size("Full HD portrait")! == (1080, 1350) && Format.size("720p vertical")! == (720, 1280))
        for (s, w, h) in [("9x16", 1080, 1920), ("16 x 9", 1920, 1080), ("9 by 16", 1080, 1920), ("4x5", 1080, 1350), ("1x1", 1080, 1080), ("21x9", 2560, 1080), ("3:2", 1620, 1080), ("2.39:1", 2582, 1080)] { #expect(Format.size(s).map { [$0.w, $0.h] } == [w, h], "\(s)") }
        #expect(Format.size("10x10") == nil && Format.size("9/10") == nil && Format.size("1:30") == nil)
        for (s, fps, rest) in [("1080p60", 60, "1080p"), ("1080p60fps", 60, "1080p"), ("1080p24p", 24, "1080p"), ("1080p at 60 fps", 60, "1080p"), ("4K @ 30", 30, "4K"), ("1920x1080@24", 24, "1920x1080"), ("vertical, 60 fps", 60, "vertical"), ("16:9 23.976 fps", 23.976, "16:9"), ("60 fps", 60, "")] { #expect(Format.rate(s).map { $0 == (fps, rest) } == true, "\(s)") }
        for s in ["1080p", "1080p 16:9", "1080p 10-bit", "1080p 25%", "1080p 24 MB", "1920x1080", "30"] { #expect(Format.rate(s) == nil, "\(s)") }
        let b = Bench(), r = b.ok(["op": "create_project", "name": "Fast", "format": "1080p60"])
        #expect(r.message.contains("1920×1080, 60 fps") && b.ok(["op": "update_project", "project": "fast", "format": "vertical, 25 fps"]).message == "Changed frame 1920×1080 → 1080×1920; 60 → 25 fps.")
        #expect(b.ok(["op": "create_project", "name": "Slow", "format": "1080p60", "fps": 24]).warnings == ["“fps” is 24, so the 60 in “1080p60” was left out."])
        #expect(Format.size("youtube shorts")! == (1080, 1920) && Format.size("very big") == nil && Format.size("big wide one")! == (1920, 1080))
        // Instagram shows more than one shape: a word beside it says which, and how fine it is says nothing about that.
        for (s, w, h) in [("Instagram Reels", 1080, 1920), ("instagram story", 1080, 1920), ("Instagram Reels 9:16", 1080, 1920), ("Reels 4K (Instagram)", 2160, 3840), ("instagram square", 1080, 1080), ("post 1:1", 1080, 1080), ("instagram landscape", 1920, 1080),
                          ("Instagram", 1080, 1350), ("Instagram post", 1080, 1350), ("instagram portrait", 1080, 1350), ("instagram film 1080p", 1080, 1350), ("Instagram 4k", 2160, 2700)] { #expect(Format.size(s).map { [$0.w, $0.h] } == [w, h], "\(s)") }
        // An upright video is right for it as it is.
        let tall = Comp(id: "main", name: "Main", width: 1080, height: 1920)
        for (s, w, h) in [("Instagram Reels", 1080, 1920), ("instagram", 1080, 1920), ("instagram story 720p", 720, 1280), ("Instagram post 4K", 2160, 3840)] { #expect(try Output.size(s, tall) == (w, h), "\(s)") }
        #expect(throws: CommandError.self) { try Output.size("instagram square", tall) }
    }

    // MARK: Nothing, and the wrong kind of thing

    /// An empty list is what a search that found nothing leaves behind. It isn't everything, and it once ended the program.
    @Test func noClipAtAll() throws {
        let b = try Bench.colors(), before = try b.project
        for none: JSON in [[], [[]], [""], [.null], [[:]], [:], " ", ","] {
            for call: JSON in [["op": "get_clip"], ["op": "remove"], ["op": "duplicate"], ["op": "set", "opacity": 50], ["op": "add_effect", "effect": "glow"], ["op": "set_matte", "by": "c6"]] {
                let r = b.no(.object((call.object ?? [:]).merging(["clip": none]) { a, _ in a }), "names no clip")
                #expect(r.message.contains("c1"), "\(r.message)")
            }
        }
        #expect(try b.project == before)
        // Nothing that has to stay is another matter.
        b.ok(["op": "delete_range", "from": 1, "to": 2, "keep": []])
    }

    /// One thing where a list belongs is a list of one. What can't be read is refused: it was left out, and the answer said that all went well.
    @Test func notAList() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_markers", "markers": ["time": 3, "name": "X"]])
        b.ok(["op": "add_markers", "markers": "1, 2"])
        #expect(try b.comp.markers.map(\.t) == [1, 2, 3])
        for by: JSON in [["c6"], ["id": "c6"]] {
            b.ok(["op": "set_matte", "clip": "c1", "by": by])
            #expect(try b.clip("c1").matte?.clip == "c6")
            b.ok(["op": "set_matte", "clip": "c1", "by": "none"])
        }
        #expect(b.ok(["op": "read_project", "project": ["id": "trip"]]).message.contains("trip"))
        let before = try b.project
        b.no(["op": "add_markers", "markers": []], "no time")
        b.no(["op": "add_markers", "markers": ["a": 1]], "“time”")
        b.no(["op": "add_generator", "generator": "stars", "settings": ["c1", 5]], "“settings” is an object")
        b.no(["op": "add_transition", "clip": "c2", "transition": "dissolve", "settings": [true]], "“settings” is an object")
        b.no(["op": "add_adjustment", "lane": [true]], "“lane” is a number")
        b.no(["op": "duplicate", "clip": "c1", "lane": ["x": "a"]], "“lane” is a number")
        b.no(["op": "set_matte", "clip": "c1", "by": [true]], "no clip “true”")
        b.no(["op": "apply_look", "clip": "c1", "look": [:]], "which “look”")
        b.no(["op": "add_effect", "clip": "c1", "effect": [""]], "which effect")
        #expect(try b.project == before)
    }

    // MARK: Transitions

    @Test func theMomentDecides() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_transition", "clip": "c2", "side": "start", "at": 4])
        #expect(r.message.contains("c2 → c3 at 0:04.00") && r.warnings.contains { $0.contains("the end of c2") }, "\(r.all)")
        b.ok(["op": "undo"])
        // Several clips and one moment: only the cut there.
        b.ok(["op": "add_transition", "clip": ["c2", "c3", "c4"], "at": 6])
        #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id) == ["c4"])
        // Nowhere near a cut: the nearest one is named with the call for it, and never the start of the video.
        let c = try Bench.trip()
        for color in ["teal", "navy"] { c.ok(["op": "add_solid", "color": .string(color), "duration": 6]) }
        c.no(["op": "add_transition", "at": 2.5, "transition": "crossfade", "duration": 0.5], "The nearest one is at 0:06.00, where c2 begins: add_transition {\"project\": \"trip\", \"transition\": \"crossfade\", \"clip\": \"c2\", \"duration\": 0.5}")
    }

    /// "side" is no moment, though "start" and "end" can be both.
    @Test func sidesOfClips() throws {
        let b = try Bench.colors()
        func cuts() throws -> [ID] { let l = try b.comp.clips.filter { $0.transitionIn != nil || $0.transitionOut != nil }.map(\.id).sorted(); b.ok(["op": "undo"]); return l }
        b.ok(["op": "add_transition", "clip": "c2", "side": "end"])
        #expect(try cuts() == ["c3"])
        b.ok(["op": "add_transition", "clip": "c4", "side": "start"])
        #expect(try cuts() == ["c4"])
        b.ok(["op": "add_transition", "clip": "c1, c2, c3, c4, c5", "side": "start"])
        #expect(try cuts() == ["c2", "c3", "c4", "c5"])
        b.ok(["op": "add_transition", "clip": ["c3", "c4"], "side": "start"])
        #expect(try cuts() == ["c3", "c4"])
        b.ok(["op": "add_transition", "clip": "c1", "side": "start"])
        #expect(try cuts() == ["c1"])
    }

    /// Of clips in a row the cuts between them are meant. Where one stands apart from the others, each of them comes in with the transition.
    @Test func listsWithoutASide() throws {
        for (list, those) in [("c2, c3, c4", ["c3", "c4"]), ("c2, c4, c5", ["c2", "c4", "c5"]), ("c1, c3, c5", ["c2", "c3", "c5"]), ("c1, c4", ["c2", "c4"]), ("c3, c5, c6", ["c3", "c5", "c6"])] as [(String, [ID])] {
            let b = try Bench.colors(), r = b.ok(["op": "add_transition", "clip": .string(list), "transition": "slide"])
            #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted() == those, "\(list) \(r.all)")
            #expect(r.warnings.contains { $0.contains("No clip comes before c1, so the transition is where c2 follows it.") } == list.hasPrefix("c1"), "\(r.all)")
        }
        // Two cuts in a row that were forgotten: what the check offers is for both.
        let b = try Bench.trip()
        for _ in 0..<8 { b.ok(["op": "add_solid", "color": "navy", "duration": 2]) }
        b.ok(["op": "add_transition", "clip": "all", "transition": "slide"])
        b.ok(["op": "remove_transition", "clip": "c4, c5", "side": "start"])
        let told = Check.plainCut(try b.project, try b.comp) ?? ""
        #expect(told.contains(#"add_transition {"project": "trip", "transition": "slide", "clip": "c4, c5", "side": "start"}"#), "\(told)")
    }

    @Test func theWholeVideoFades() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_text", "text": "The End", "at": 8, "duration": 2])
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"])
        func ends() throws -> [ID] { let l = try b.comp.clips.filter { $0.transitionOut != nil }.map(\.id).sorted(); b.ok(["op": "undo"]); return l }
        let song = try #require(try b.comp.clips.first { $0.kind == .audio }?.id), title = try #require(try b.comp.clips.first { $0.says == "The End" }?.id)
        for call: JSON in [["clip": "all", "side": "end"], ["side": "end"], ["at": "end"], ["at": 10]] {
            let r = b.ok(.object(["op": "add_transition", "transition": "fade to black"].merging(call.object ?? [:]) { a, _ in a }))
            #expect(try b.clip(song).prop("fadeOut").value.number == 1 && r.warnings.contains { $0.contains("fades out with it") }, "\(r.all)")
            #expect(try ends() == ["c5", title].sorted(), "\(call) \(r.all)")
        }
        // Only the picture dips to black. Words would turn black by themselves before it, so they dissolve, and so does the look when all is dark.
        b.ok(["op": "add_adjustment", "look": "Teal Punch"])
        let look = try #require(try b.comp.clips.first { $0.kind == .adjustment }?.id), r = b.ok(["op": "add_transition", "transition": "fade to black", "at": "end", "duration": 1.5])
        #expect(try b.clip("c5").transitionOut?.type == "dipToColor" && b.clip(title).transitionOut?.type == "crossfade" && b.clip(title).transitionOut?.duration == 1.5 && b.clip(look).transitionOut?.type == "crossfade" && b.clip(look).transitionOut?.ease == "rush", "\(r.all)")
        #expect(r.message.contains("“The End” and \(look) “Teal Punch” go with it.") && !r.message.contains("every"), "\(r.message)")
        b.ok(["op": "add_transition", "at": "end"])
        #expect(try b.clip("c5").transitionOut?.type == "crossfade" && b.clip(look).transitionOut?.ease == "rush")
        b.ok(["op": "add_transition", "transition": "fade from black", "at": 0])
        #expect(try b.clip("c1").transitionIn?.type == "dipToColor" && b.clip("c6").transitionIn?.type == "crossfade")
        // Nothing to join: the way to a fade is told, and works.
        let c = try Bench.trip()
        c.ok(["op": "add_solid", "color": "teal", "duration": 4])
        #expect(c.no(["op": "add_transition", "clip": "all", "transition": "dipToColor"]).message.contains("add_transition {\"project\": \"trip\", \"transition\": \"dipToColor\", \"clip\": \"all\", \"side\": \"end\"}"))
    }

    /// The movements of a new clip had no length of their own, and “fade in 1s” cost the whole clip.
    @Test func howLongANewClipTakesToCome() throws {
        let b = try Bench.colors()
        func of(_ k: Clip) -> [String] {
            let size = Sizing.natural(k, b.p, b.c)
            return [MotionPreset.Group.enter, .leave].compactMap { MotionPreset.applied($0, to: k, comp: b.c, size: size) }.map { "\($0.preset.name) \(Show.seconds($0.duration))" }
        }
        for (more, both) in [(["motion": "fade in 1s, fade out 0.4s"], ["Fade In 1 s", "Fade Out 0.4 s"]), (["motion": "fade", "in": 0.4, "out": 0.6], ["Fade In 0.4 s", "Fade Out 0.6 s"]), (["motion": "slide in over 0.4s"], ["Slide from Left 0.4 s"]),
                             (["animation": ["in": "fade", "out": "slide"]], ["Fade In 0.5 s", "Slide to Left 0.7 s"]), (["animation": ["in": ["type": "fade", "duration": 0.3], "out": "none"]], ["Fade In 0.3 s"]),
                             (["animation": ["type": "fade", "duration": 0.8]], ["Fade In 0.8 s"]), (["animation": ["type": "slide", "direction": "right"]], ["Slide from Right 0.9 s"]), (["fade": true], ["Fade In 0.5 s", "Fade Out 0.5 s"]), (["fade": "out"], ["Fade Out 0.5 s"]),
                             (["motion": "fade in and out 0.3s"], ["Fade In 0.3 s", "Fade Out 0.3 s"]), (["motion": ["fade in", "slide out"]], ["Fade In 0.5 s", "Slide to Left 0.7 s"])] as [(JSON, [String])] {
            let r = b.ok(.object(["op": "add_text", "text": "Hi there", "at": 4, "duration": 3].merging(more.object ?? [:]) { $1 })), k = try b.clip(r.clip)
            #expect(of(k) == both && !r.all.contains("ignored"), "\(more.string()): \(of(k)) \(r.all)")
            b.ok(["op": "undo"])
        }
        // A look keeps its share there, too, and a number is how well a clip can be seen.
        let r = b.ok(["op": "add_solid", "color": "teal", "duration": 2, "look": "golden hour at 40 percent"])
        #expect(try b.clip(r.clip).effects.isEmpty || !r.all.contains("“golden hour at 40 percent”"), "\(r.all)")
        let faint = b.ok(["op": "add_text", "text": "Hi", "at": 0, "fade": 50])
        #expect(b.k(faint.clip).prop("opacity").value.number == 50)
        let c = try Bench.trip()
        let shot = c.ok(["op": "add_clip", "media": .string(Material.beach.path), "look": "golden hour at 40 percent", "motion": "fade in 0.4s"])
        #expect(shot.message.contains("Honey Hour") && shot.message.contains("40%") && shot.message.contains("Fade In (its first 0.4 s)"), "\(shot.all)")
    }

    /// “Crossfade 1s”, “fade in 1s” as an effect, a stack “without” a part of it: what stands in a name or beside it is read, not left out.
    @Test func whatStandsInOrBesideAName() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "add_transition", "clip": "c2", "transition": "crossfade 0.8s"]).message.hasPrefix("Cross Dissolve (0.8 s) on c1 → c2"))
        #expect(b.ok(["op": "set", "clip": "c3", "transition": ["type": "glitch", "duration": 0.4]]).message.hasPrefix("Glitch Cut (0.4 s) on c2 → c3"))
        let t = b.ok(["op": "add_text", "text": "Hey", "at": 3, "effect": "fade in 0.4s, glow"])
        #expect(t.message.contains("arrives with Fade In (its first 0.4 s)") && b.k(t.clip).effects.map(\.type) == ["glow"], "\(t.all)")
        let j = b.ok(["op": "add_text", "text": "Jump", "at": 6, "effect": "bounce"])
        #expect(j.message.contains("Bounce Drop") && b.k(j.clip).effects.isEmpty, "\(j.all)")
        b.ok(["op": "style", "clip": "c4", "style": "vintage film", "without": "grain"])
        #expect(b.k("c4").effects.first?.params["grain"]?.value.number == 0)
        b.ok(["op": "apply_stack", "clip": "c5", "stack": "Dream Diary", "without": "glow"])
        #expect(b.k("c5").effects.count > 1 && b.k("c5").effects[0].params["glow"]?.value.number == 0)
        b.no(["op": "remove_look", "clip": "c1"], "c1 “Solid” has no look to remove.")
    }

    /// What stands beside a clip on its lane: only c4 was deleted for “c4 onwards”.
    @Test func longTextsInThePlaceOfAClip() throws {
        let b = try Bench.colors()
        // A page of text ends in an answer, and nothing else.
        for word in [String(repeating: "long words and more ", count: 100), String(repeating: "long words and more ", count: 5000), Array(repeating: "Hello", count: 90).joined(separator: " and ") + " and nobody"] {
            for op in ["fit_media", "clear_animation", "delete_clips"] { #expect(b.run(["op": .string(op), "clip": .string(word)]).message.utf8.count < 3000, "\(op)") }
        }
        // Lists in lists are read, and refused when they go on for ever.
        for n in [3, 28, 60, 3000] {
            let list = String(repeating: "[", count: n) + "\"c1\"" + String(repeating: "]", count: n)
            for op in ["set {\"opacity\": 60, \"clip\": \(list)}", "delete_clips {\"clip\": \"c2\", \"except\": \(list)}", "move {\"clip\": \"c2\", \"after\": \(list)}"] {
                let r = b.run(.string(op))
                #expect(r.message.utf8.count < 3000 && (n < 30 || !r.ok), "\(n) \(op.prefix(12)): \(r.message.prefix(300))")
                if r.ok, r.changed ?? true { b.ok(["op": "undo"]) }
            }
        }
        // As many as there are, each by its name.
        for i in 1...12 { b.ok(["op": "add_text", "text": .string("Word \(i)"), "at": 3, "duration": 1]) }
        let all = (1...12).map { "Word \($0)" }.joined(separator: " and "), r = b.ok(["op": "set", "clip": .string(all), "set": ["opacity": 40]])
        #expect(r.clips.count == 12, "\(r.all)")
        #expect(b.c.clips.filter { $0.prop("opacity").value.number == 40 }.count == 12)
        // (“e”, “i” and “y” are an “and” in other languages, and here the ends of names.)
        let letters = "ABCDEFGHIJKLMNOP".map { "Take \($0)" } + ["Salt and Pepper"]
        for n in letters { b.ok(["op": "add_text", "text": .string(n), "at": 0, "duration": 1]) }
        let row = b.ok(["op": "set", "clip": .string(letters.joined(separator: " and ")), "set": ["opacity": 60]])
        #expect(row.clips.count == letters.count, "\(row.all)")
    }

    /// Seen in the calls of small models: one of them lost the whole title to a “project” in the wrong box, seven times in a row.
    @Test func theProjectInTheBoxOfTheValues() throws {
        let b = try Bench.colors(), e = b.engine
        func run(_ c: JSON) -> CommandResult { e.run(c, who: "Claude") }
        #expect(run(["op": "set", "clip": "c6", "set": ["project": "trip", "opacity": 50]]).ok)
        #expect(run(["op": "set", "project": "trip", "clip": "c6", "set": ["project": "Trip", "size": 80]]).ok)
        #expect(run(["op": "set", "set": ["project_id": "trip", "clip": "c6", "color": "gold"]]).ok)
        let k = try b.clip("c6")
        #expect(k.prop("opacity").value.number == 50 && k.prop("size").value.number == 80 && k.prop("color").value.color.hex == "#FFD700")
        let glow = run(["op": "add_effect", "effect": "glow", "settings": ["amount": 40, "project": "trip", "clip": "c2"]])
        #expect(glow.ok && glow.warnings.isEmpty, "\(glow.all)")
        #expect(try b.clip("c2").effects.map(\.type) == ["glow"])
        // Another one than the call names is no box around it, and what stays is no reason to change anything.
        #expect(!run(["op": "set", "project": "trip", "clip": "c6", "set": ["project": "other", "opacity": 10]]).ok)
        #expect(!run(["op": "set", "project": "trip", "clip": "c6", "set": ["project": "trip"]]).ok)
        #expect(try b.clip("c6").prop("opacity").value.number == 50)
    }

    @Test func aLengthForEach() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "trim", "clip": "c1, c2, c3", "duration": "1, 1.5, 0.5"])
        #expect(["c1", "c2", "c3", "c4"].map { b.c.clip($0)?.duration ?? 0 } == [1, 1.5, 0.5, 2], "\(r.all)")
        b.no(["op": "trim", "clip": "all", "duration": [1, 1]], "“duration” has 2 lengths for 5 clips.")
        b.ok(["op": "trim", "clip": "all", "duration": [1, 1, 1, 1, 1]])
        #expect(b.c.clips.filter { $0.lane == 0 }.allSatisfy { $0.duration == 1 } && b.c.clip("c6")?.duration == 2)
        let l = Bench()
        l.ok(["op": "create_project", "name": "Trip"])
        l.ok(["op": "add_clip", "media": .list([Material.beach.path, Material.street.path, Material.song.path]), "duration": "1, 0.5, 30", "at": "0", "lane": 0])
        #expect(l.c.clips.filter { $0.lane == 0 }.map(\.duration) == [1, 0.5] && l.c.clips.first { $0.kind == .audio }?.end == 1.5)
        l.no(["op": "add_clip", "media": .list([Material.beach.path, Material.street.path]), "durations": [1, 2, 3]], "“duration” has 3 lengths for 2 files.")
    }

    /// Cuts are at 2, 4, 6 and 8 s.
    @Test func whereATransitionIsMeant() throws {
        func cuts(_ c: JSON, _ f: (Bench, CommandResult) throws -> Void = { _, _ in }) throws -> [String] {
            let b = try Bench.colors(), r = b.ok(c)
            try f(b, r)
            return b.c.clips.sorted { $0.start < $1.start }.flatMap { k in (k.transitionIn.map { ["\(k.id) in \($0.type)"] } ?? []) + (k.transitionOut.map { ["\(k.id) out \($0.type)"] } ?? []) }
        }
        let two = ["c2 in crossfade", "c3 in crossfade"]
        // Several times are those cuts, whatever clip stands beside them.
        let several = try cuts(["op": "add_transition", "at": "0:02.00,0:04.00", "clip": "c1", "transition": "crossfade"]) { _, r in #expect(r.warnings.contains { $0.contains("“at” has 2 times") }, "\(r.all)") }
        #expect(several == two)
        #expect(try cuts(["op": "add_transition", "at": [2, 4], "clip": "c4", "transition": "crossfade"]) == two)
        // A clip in the place of a time: its end is the end of that clip.
        #expect(try cuts(["op": "add_transition", "at": "c1", "side": "end", "transition": "wipe"]) == ["c2 in wipe"])
        #expect(try cuts(["op": "add_transition", "at": "c1", "transition": "crossfade"]) == ["c2 in crossfade"])
        #expect(try cuts(["op": "add_transition", "at": "c3", "transition": "crossfade"]) == ["c3 in crossfade"])
        #expect(try cuts(["op": "add_transition", "at": "Hello", "side": "end", "transition": "crossfade"]) == ["c6 out crossfade"])
        // The end of what plays at 0 is its cut to the next one.
        let end = try cuts(["op": "add_transition", "at": "0", "side": "end", "transition": "crossfade"]) { _, r in #expect(r.warnings.contains { $0.contains("so the transition is where c2 follows it") }, "\(r.all)") }
        #expect(end == ["c2 in crossfade"])
        // “To black” and “end” are two, and a 0 is easily filled in.
        #expect(try cuts(["op": "add_transition", "at": 0, "side": "end", "transition": "fade to black"]) == ["c5 out dipToColor"])
        #expect(try cuts(["op": "add_transition", "at": 0, "side": "start", "transition": "fade from black"]).contains("c1 in dipToColor"))
        let b = try Bench.colors()
        b.no(["op": "add_transition", "at": 0, "side": "start", "transition": "crossfade"], "Nothing comes before c1")
    }

    /// Seen for “make the clouds black and white”: an effect that isn't there and "enabled": false, both filled in, beside a “preset” that says what is wanted.
    @Test func anEffectInThePlaceOfAPreset() throws {
        let b = try Bench.colors()
        b.no(["op": "set_effect", "clip": "c3", "effect": "grain", "preset": "black_white", "enabled": false], "no effect “grain”, and “black_white” is an effect of its own. To put that on: add_effect {\"project\": \"trip\", \"clip\": \"c3\", \"effect\": \"blackWhite\"}.")
        b.no(["op": "set_effect", "clip": "c2, c3", "effect": "glow", "preset": "vhs", "enabled": false], "have no effect “glow”", "add_effect {\"project\": \"trip\", \"clip\": \"c2, c3\", \"effect\": \"vhs\"}.")
        #expect(try b.clip("c2").effects.isEmpty && b.clip("c3").effects.isEmpty)
        // What is a preset of it is none of that, and neither is nothing at all.
        for c in [["op": "set_effect", "clip": "c3", "effect": "glow", "preset": "Dreamy", "enabled": false], ["op": "set_effect", "clip": "c3", "effect": "glow", "enabled": false]] as [JSON] { #expect(!b.run(c).all.contains("of its own"), "\(c.string())") }
        // A new one comes without a preset, and says what the word is.
        let r = b.ok(["op": "add_effect", "clip": "c3", "effect": "grain", "preset": "black_white"])
        #expect(r.warnings.contains { $0.contains("so none is on.") && $0.hasSuffix("“black_white” is an effect of its own: add_effect {\"clip\": \"c3\", \"effect\": \"blackWhite\"}.") }, "\(r.all)")
        b.no(["op": "set_effect", "clip": "c3", "effect": "grain", "preset": "vhs"], "“vhs” is an effect of its own: add_effect {\"clip\": \"c3\", \"effect\": \"vhs\"}.")
        #expect(b.no(["op": "set_effect", "clip": "c3", "effect": "grain", "preset": "Gold Dust"], "has no preset “Gold Dust”").message.contains("of its own") == false)
    }

    /// “Corner” was no word for a place, so the logo was as small as for a corner and in the middle of the picture.
    @Test func aCornerIsAPlace() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_text", "text": "Up here", "corner": "top left"])
        b.ok(["op": "set", "clip": "c2", "set": ["corner": "bottom right", "scale": 30]])
        let (a, z) = (b.k("c7").prop("position").value.point, b.k("c2").prop("position").value.point)
        #expect(a.x < -100 && a.y < -50 && z.x > 100 && z.y > 50, "\(a) \(z)")
    }

    /// A title with one locked part next to a single other clip: all of it was refused, only because there were as many clips as the title has parts.
    @Test func aLockedPartStopsOnlyItsTitle() throws {
        let b = Bench.full()
        b.ok(["op": "add_solid", "color": "blue", "duration": 6])
        b.ok(["op": "add_title", "title": "Lower Third", "texts": ["Ana", "Baker"], "at": 1, "duration": 3])
        let parts = b.c.clips.filter { $0.link != nil }, solid = try #require(b.c.clips.first { $0.link == nil }), one = try #require(parts.first { $0.kind == .shape && $0.lane == 2 })
        b.ok(["op": "set", "clip": .string(one.id), "set": ["locked": true]])
        let r = b.ok(["op": "set", "clip": "all", "set": ["scale": 120]])
        #expect(b.k(solid.id).prop("scale").value.point.x == 120 && r.all.contains("\(one.id) “") && r.all.contains("is locked"), "\(r.all)")
    }

    /// The same words mean the same each time: the second “saturation: 0” brought the colors back.
    @Test func noColorTwice() throws {
        let b = try Bench.colors(), c: JSON = ["op": "set", "clip": "c3", "set": ["saturation": 0]]
        func now() -> Double? { b.k("c3").effects.first?.params["saturation"]?.value.number }
        b.ok(c)
        #expect(now() == -100)
        let r = b.ok(c), id = b.k("c3").effects.first?.id ?? ""
        #expect(now() == -100 && r.all.contains("For its usual colors: set {") && r.all.contains("\(id).saturation"), "\(r.all)")
        b.ok(["op": "set", "clip": "c3", "set": .object(["\(id).saturation": 0])])
        #expect(now() ?? 0 == 0)
        // “To 120%” is that far in the call for a shorter zoom as well.
        let s = b.ok(["op": "style", "clip": "c4", "style": "zoom in to 130% over 1 second"])
        #expect(s.all.contains(#""from": 100, "to": 130, "duration": 1}"#), "\(s.all)")
    }

    /// Longer than its clip a movement would never get to where it was to go: 125% instead of 130%.
    @Test func aMovementEndsWithItsClip() throws {
        for c in [["duration": 4], ["start": 0, "duration": 9], ["start": 1, "duration": 3], ["end": 40]] as [[String: JSON]] {
            let b = try Bench.colors(), r = b.ok(.object(c.merging(["op": "animate", "clip": "c3", "property": "scale", "from": 100, "to": 130]) { $1 })), k = b.k("c3").prop("scale").keys
            #expect(k.count == 2 && k[1].t == 2 && k[0].t == (c["start"]?.double ?? 0) && r.warnings.contains { $0.hasPrefix("c3 is only 2 s long, so the movement takes ") }, "\(c): \(r.all)")
        }
        // Keyframes stay where they are put, and a round of what repeats itself is as long as it is.
        let b = try Bench.colors()
        b.ok(["op": "animate", "clip": "c3", "property": "scale", "keyframes": [["time": 0, "value": 100], ["time": 4, "value": 130]]])
        #expect(b.k("c3").prop("scale").keys.last?.t == 4)
        b.ok(["op": "animate", "clip": "c4", "property": "rotation", "from": 0, "to": 20, "duration": 3, "loop": "pingpong"])
        #expect(b.k("c4").prop("rotation").keys.last?.t == 3)
    }

    /// One clip and both of its ends: the whole video faded in and out, and the clip got nothing.
    @Test func whoseEndsAreMeant() throws {
        func ends(_ c: JSON, group: Bool = false) throws -> (Bench, String) {
            let b = try Bench.colors()
            b.ok(["op": "add_text", "text": "Second", "at": 5, "duration": 3])
            if group { b.ok(["op": "group", "clip": "c4, c5", "name": "One"]) }
            return (b, b.ok(c).all)
        }
        for at in ["start, end", ["start", "end"]] as [JSON] {
            let (b, said) = try ends(["op": "fade", "clip": "c6", "at": at]), k = b.k("c6")
            #expect(k.transitionIn != nil && k.transitionOut != nil && b.k("c1").transitionIn == nil && b.k("c5").transitionOut == nil, "\(said)")
        }
        // “side” is that of each clip that is named, and so is the word “start”. A 0 is only filled in.
        var (b, said) = try ends(["op": "fade", "clip": "c2, c5", "side": "end"])
        #expect(b.k("c3").transitionIn != nil && b.k("c5").transitionOut != nil, "\(said)")
        (b, said) = try ends(["op": "fade", "clip": "c2, c3", "at": "start"])
        #expect(b.k("c2").transitionIn != nil && b.k("c3").transitionIn != nil && b.k("c1").transitionIn == nil, "\(said)")
        (b, said) = try ends(["op": "fade", "clip": "c6, c7", "at": 8])
        #expect(b.k("c7").transitionOut != nil && !said.contains("To let it go out so"), "\(said)")
        // In a group it is the end of that group, and so are the calls that are offered.
        (b, said) = try ends(["op": "add_transition", "comp": "One", "transition": "crossfade", "at": "end"], group: true)
        #expect(said.contains("All of “One” fades to nothing in its last ") && !said.contains("#00"), "\(said)")
        (b, said) = try ends(["op": "add_transition", "comp": "One", "transition": "crossfade", "clip": "c4"], group: true)
        #expect(said.contains("To let “One” fade in from black instead: undo, then add_transition {") && said.contains(#""at": 0, "comp": ""#), "\(said)")
    }

    /// The answers write a stretch as “2–4 s”, so it comes back that way. As a moment it was reckoned out: two minus four.
    @Test func aStretchInThePlaceOfAMoment() throws {
        for s in ["3–4.5 s", "0:03.00–0:04.50", "3-4.5", "3 to 4.5", "3 s – 4.5 s", "3..4.5"] {
            let b = try Bench.colors(), t = try b.clip(b.ok(["op": "add_text", "text": "Now", "at": .string(s)]).clip)
            #expect(t.start == 3 && t.duration == 1.5, "\(s)")
        }
        // Without the ends of a range it is what it was: ten minus two.
        let five = try Bench.colors()
        #expect(try five.clip(five.ok(["op": "add_text", "text": "Now", "at": "5-2"]).clip).start == 3)
        #expect(try five.clip(five.ok(["op": "add_text", "text": "Now", "at": "end-2"]).clip).start == 8)
        for c in [["from": "2–4 s"], ["from": "2–4 s", "to": "2–4 s"], ["to": "2–4 s"], ["range": "2–4 s"], ["from": "2", "to": "2–4 s"]] as [[String: JSON]] {
            let b = try Bench.colors()
            b.ok(.object(c.merging(["op": "delete_range"]) { $1 }))
            #expect(b.c.clip("c2") == nil && b.c.duration == 8, "\(c)")
        }
        let b = try Bench.colors(), seen = b.ok(["op": "read_project", "from": "2–4 s"]).message
        #expect(seen.contains("c2 ") && !seen.contains("c3 ") && !seen.contains("gap"), "\(seen)")
        #expect(b.ok(["op": "read_project", "from": -2]).message.contains("c5 ") && !b.ok(["op": "read_project", "from": -2]).message.contains("c3 "))
        #expect(b.ok(["op": "render_frame", "at": "3–5 s"]).all.contains("“at” is one moment, so the start of “3–5 s” was taken."))
        b.ok(["op": "split", "at": "2.5–3.5 s"])
        #expect(b.c.clips.filter { $0.lane == 0 }.map(\.start).sorted() == [0, 2, 2.5, 3.5, 4, 6, 8])
        b.ok(["op": "trim", "clip": "c5", "duration": "8–9.5 s"])
        #expect(try b.clip("c5").duration == 1.5)
    }

    /// “A2” is no clip any more, and “zebra25” isn't it. (Two of them were moved.)
    @Test func aShortNameBeginsAWord() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c2", "name": "Zebra25"]); b.ok(["op": "set", "clip": "c3", "name": "Old Harbor"])
        for n in ["A2", "ra", "25", "ld"] { b.no(["op": "move", "clip": .string(n), "to": 0], "There is no clip “\(n)”") }
        for (n, id) in [("zeb", "c2"), ("ha", "c3"), ("harbor", "c3"), ("arbor", "c3"), ("oldh", "c3")] { #expect(b.ok(["op": "set", "clip": .string(n), "set": ["opacity": 80]]).message.contains("\(id) “") || b.k(id).prop("opacity").value == .number(80), "\(n)") }
        b.no(["op": "add_clip", "media": "A2"])
    }

    /// Seen 35 times in a row: “say which clip” was answered with a clip in each point.
    @Test func aClipInItsPoints() throws {
        func run(_ c: JSON) throws -> Clip { let b = Bench(); b.ok(["op": "create_project", "name": "Trip"]); b.ok(["op": "add_clip", "media": .string(Material.beach.path)]); b.ok(c); return try #require(b.c.clip("c2")) }
        let half = try run(["op": "speed_ramp", "points": [["clip": "c2", "speed": 0.5, "time": "3"]]])
        #expect(half.speed == 0.5 && half.duration == 12)
        let ramp = try run(["op": "speed_ramp", "points": .string(#"[{"clip_id": "c2", "speed": 0.5, "time": 0}, {"clip_id": "c2", "speed": 2, "time": 3}]"#)])
        #expect(ramp.prop("timeRemap").isAnimated && ramp.duration < 6)
        let fade = try run(["op": "animate", "property": "opacity", "keyframes": [["clip": "c2", "time": 0, "value": 0], ["clip": "c2", "time": 1, "value": 100]]])
        #expect(fade.prop("opacity").keys.map(\.t) == [0, 1])
        let b = try Bench.colors()
        b.no(["op": "animate", "property": "opacity", "keyframes": [["clip": "c2", "time": 0, "value": 0], ["clip": "c3", "time": 1, "value": 100]]])
    }

    @Test func whatHasNoEndsAndNoMotion() throws {
        let b = try Bench.colors()
        // "to": "center" is filled in for a star as well.
        let star = b.ok(["op": "add_shape", "shape": "star", "to": "center", "position": "top left", "size": "100, 100"])
        #expect(try b.clip(star.clip).prop("position").value.point.x < 0)
        #expect(star.warnings.contains { $0.contains("are the ends of a line, and “position” says where this shape goes") }, "\(star.all)")
        let ring = b.ok(["op": "add_shape", "shape": "ring", "from": "75%, 75%", "to": "75%, 75%", "size": "100, 100", "at": 3])
        #expect(try b.clip(ring.clip).prop("position").value.point == Vec2(160, 90))
        #expect(try b.clip(ring.clip).prop("shapeSize").value.point == Vec2(100, 100))
        b.no(["op": "add_shape", "shape": "arrow", "to": "center"], "“from” and “to” belong together")
        b.no(["op": "add_shape", "shape": "line", "from": "center", "to": "center"], "are the same place")
        // What is drawn by a generator is no shape, and "motion": "none" no color.
        let c = b.ok(["op": "add_shape", "shape": "confetti", "size": "100, 100", "to": "center", "motion": "none", "fill": "#ffffff", "at": 0, "duration": 5])
        #expect(try b.clip(c.clip).effects.map(\.type) == ["confetti"] && b.clip(c.clip).effects[0].params.isEmpty, "\(c.all)")
        let a = b.ok(["op": "add_adjustment", "effect": "glow", "motion": "none"])
        #expect(try b.clip(a.clip).effects[0].params.isEmpty, "\(a.all)")
        b.ok(["op": "add_effect", "clip": "c2", "effect": "glow", "settings": ["amount": 30, "motion": "none"]])
        #expect(try Set(b.clip("c2").effects[0].params.keys) == ["amount"])
        b.ok(["op": "set_effect", "clip": "c2", "effect": "glow", "settings": ["tint": "none"]])
        #expect(try b.clip("c2").effects[0].params["tint"]?.value.color.a == 0)
    }

    @Test func neighborsOfAClip() throws {
        for (word, ids) in [("c4 onwards", ["c4", "c5"]), ("from c3 on", ["c3", "c4", "c5"]), ("everything after c3", ["c4", "c5"]), ("before c3", ["c1", "c2"]), ("all clips before c2", ["c1"]), ("starting from c5", ["c5"])] {
            let b = try Bench.colors(), r = b.ok(["op": "set", "clip": .string(word), "opacity": 40])
            #expect(b.c.clips.filter { $0.prop("opacity").value.number == 40 }.sorted { $0.start < $1.start }.map(\.id) == ids, "\(word): \(r.all)")
            #expect(r.warnings.contains { $0.contains("“\(word)” was read as") }, "\(word): \(r.all)")
        }
        let b = try Bench.colors()
        b.no(["op": "delete_clips", "clip": "after c5"], "There is nothing after c5 “Solid” on the main lane.")
        b.ok(["op": "delete_clips", "clip": "c4 onwards"])
        #expect(b.c.clips.filter { $0.lane == 0 }.count == 3 && b.c.clip("c4") == nil && b.c.clip("c5") == nil)
        #expect(b.ok(["op": "apply_motion", "clip": "c1, c2", "motion": "fade in"]).message.contains("arrive with Fade In (their first 0.5 s)"))
    }

    /// The names other programs have for the music and the format, with a bare value.
    @Test func valuesWithoutAName() throws {
        let b = try Bench.colors(), m = b.ok(["op": "add_clip", "media": .string(Material.song.path), "lane": -1]).clip
        b.ok(["op": "lower_music", "by": 20])
        #expect(b.k(m).prop("volume").value.number == 80)
        b.ok(["op": "turn_down_music", "to": 30])
        #expect(b.k(m).prop("volume").value.number == 30 && b.k(m).effects.isEmpty)
        #expect(b.ok(["op": "lower_music"]).message.contains("while somebody speaks"))
        #expect(b.ok(["op": "music_fade_out"]).message.contains("fadeOut 0 s → 1 s"))
        b.ok(["op": "set_aspect_ratio", "value": "1:1"]); b.ok(["op": "set_fps", "value": 25]); b.ok(["op": "rename_project", "to": "Holiday"])
        #expect(b.p.mainComp.width == b.p.mainComp.height && b.p.mainComp.fps == 25 && b.p.name == "Holiday")
        #expect(b.ok(["op": "set", "clip": "background music", "volume": 50]).message.contains("volume"))
        let r = b.ok(["op": "add_mask", "clip": .string("c1, \(m)"), "shape": "ellipse"])
        #expect(b.k("c1").masks.count == 1 && b.k(m).masks.isEmpty && r.warnings.contains { $0.contains("is sound and got no mask") }, "\(r.all)")
    }

    /// Words that led nowhere, and “40 percent”, which was lost where “40%” wasn't.
    @Test func percentsAndShapesInWords() throws {
        let b = try Bench.colors()
        for w in ["golden hour 40 percent", "golden hour at 40 percent", "golden hour at 40%", "golden hour (40 pct)"] {
            let r = b.ok(["op": "apply_look", "clip": "c1", "look": .string(w)])
            #expect(r.message.contains("has the look “Honey Hour” at 40%"), "\(w): \(r.all)")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "add_effect", "clip": "c1", "effect": "glow at 40 percent"]).message.contains("amount 40%"))
        b.ok(["op": "undo"])
        for (word, more, size) in [("reframe", ["aspect": "9:16"], [1080, 1920]), ("crop_to_square", [:], [1080, 1080]), ("crop", ["aspect_ratio": "1:1"], [1080, 1080]), ("convert_to_landscape", [:], [1920, 1080]), ("resize_canvas", ["width": 1280, "height": 720], [1280, 720])] as [(String, JSON, [Int])] {
            let r = b.ok(.object(["op": .string(word)].merging(more.object ?? [:]) { $1 }))
            #expect([b.c.width, b.c.height] == size && r.all.contains("called update_project here"), "\(word): \(r.all)")
            b.ok(["op": "undo"])
        }
        b.no(["op": "crop_to_square", "clip": "c2"], "There is no command “crop_to_square”")
        // Behind a look, a stack, an effect by another name, and a property, and in front of them.
        for (op, word, says) in [("add_effect", "honey hour at 50 percent", "has the look “Honey Hour” at 50%"), ("add_effect", "dream diary at 50 percent", "the effects Dream Diary with mix 50%"), ("apply_stack", "Dream Diary 50%", "the effects Dream Diary with mix 50%"),
                                 ("add_effect", "cinematic 50%", "Added Film Tone (e"), ("add_effect", "50% glow", "with amount 50%"), ("add_effect", "opacity 50%", "opacity is 50% now"), ("add_effect", "saturation 50%", "with saturation 50%")] {
            let r = b.ok(["op": .string(op), "clip": "c1", op == "add_effect" ? "effect" : "stack": .string(word)])
            #expect(r.message.contains(says), "\(word): \(r.all)")
            b.ok(["op": "undo"])
        }
        let c = try Bench.trip()
        c.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        c.ok(["op": "time_lapse", "clip": "all"])
        let speed = try c.comp.clips.first { $0.lane == 0 }?.speed
        #expect(speed == 8)
        for w in ["in and out", "both", "in, out"] {
            b.ok(["op": "apply_motion", "clip": "c6", "motion": "fade in, fade out"])
            let r = b.ok(["op": "clear_animation", "clip": "c6", "property": .string(w)])
            #expect(b.k("c6").props["opacity"]?.keys.isEmpty ?? true, "\(w): \(r.all)")
        }
    }

    /// "fade" was the crossfade of two clips, whatever stood beside it.
    @Test func aFadeKnowsItsEnds() throws {
        let b = try Bench.colors()
        func of(_ id: String) throws -> [String] {
            let k = try b.clip(id), size = Sizing.natural(k, b.p, b.c)
            return [MotionPreset.Group.enter, .leave].compactMap { MotionPreset.applied($0, to: k, comp: b.c, size: size) }.map { "\($0.preset.name) \(Show.seconds($0.duration))" }
        }
        for (call, both) in [(["op": "fade", "clip": "c6", "in": 0.4, "out": 0.6], ["Fade In 0.4 s", "Fade Out 0.6 s"]), (["op": "fade", "clip": "c6", "type": "in and out", "duration": 0.3], ["Fade In 0.3 s", "Fade Out 0.3 s"]),
                             (["op": "fade", "clip": "c6", "direction": "out", "duration": 0.4], ["Fade Out 0.4 s"]), (["op": "fade", "clip": "c6", "from": 0, "to": 100], ["Fade In 0.5 s"]), (["op": "fade_in_out", "clip": "c6"], ["Fade In 0.5 s", "Fade Out 0.5 s"]),
                             (["op": "fade", "clip": "c6", "in": true, "out": false], ["Fade In 0.5 s"]), (["op": "apply_motion", "clip": "c6", "motion": "fade", "in": 0.4, "out": 0.6], ["Fade In 0.4 s", "Fade Out 0.6 s"]),
                             (["op": "apply_motion", "clip": "c6", "motion": "fade in 0.4s, fade out 0.6 seconds"], ["Fade In 0.4 s", "Fade Out 0.6 s"]), (["op": "apply_motion", "clip": "c6", "motion": "slide in over 0.4s and fade out for 0.6s"], ["Slide from Left 0.4 s", "Fade Out 0.6 s"]),
                             (["op": "apply_motion", "clip": "c6", "motion": "fade in and out 0.3s"], ["Fade In 0.3 s", "Fade Out 0.3 s"]), (["op": "apply_motion", "clip": "c6", "motion": ["in": "fade", "out": "slide"]], ["Fade In 0.5 s", "Slide to Left 0.7 s"]),
                             (["op": "apply_motion", "clip": "c6", "motion": ["type": "fade", "duration": 0.3]], ["Fade In 0.3 s"]), (["op": "apply_motion", "clip": "c6", "motion": ["in": "fade", "out": "fade", "duration": 0.4]], ["Fade In 0.4 s", "Fade Out 0.4 s"]),
                             (["op": "apply_motion", "clip": "c6", "motion": ["in": ["type": "fade", "duration": 0.3], "out": "slide", "duration": 0.4]], ["Fade In 0.3 s", "Slide to Left 0.4 s"]), (["op": "apply_motion", "clip": "c6", "motion": ["type": "fade", "in": 0.4, "out": 0.6]], ["Fade In 0.4 s", "Fade Out 0.6 s"]), (["op": "apply_motion", "clip": "c6", "motion": ["type": "fade", "in": 0, "out": 0.6]], ["Fade Out 0.6 s"]),
                             (["op": "apply_motion", "clip": "c6", "motion": ["name": "fade", "at": "end"]], ["Fade Out 0.5 s"]), (["op": "animate", "clip": "c6", "motion": "fade in 0.4s"], ["Fade In 0.4 s"]), (["op": "set", "clip": "c6", "animation": ["in": "fade", "out": "fade"]], ["Fade In 0.5 s", "Fade Out 0.5 s"]),
                             (["op": "set", "clip": "c6", "fade": true], ["Fade In 0.5 s", "Fade Out 0.5 s"]), (["op": "set", "clip": "c6", "fade": "out"], ["Fade Out 0.5 s"])] as [(JSON, [String])] {
            let r = b.ok(call), now = try of("c6")
            #expect(now == both && !r.all.contains("ignored"), "\(call.string()): \(now) \(r.all)")
            b.ok(["op": "undo"])
        }
        // Without a clip it is the whole video.
        #expect(b.ok(["op": "fade", "in": 1, "out": 1]).message.contains("fades in from black in its first 1 s") && b.c.clips.filter { $0.lane == 0 }.map { [$0.transitionIn != nil, $0.transitionOut != nil] }.joined().filter { $0 }.count == 2)
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "fade", "type": "out", "duration": 0.5]).message.contains("The whole video fades to black in its last 0.5 s"))
        b.ok(["op": "undo"])
        // And alone it joins two clips, as it did.
        #expect(b.ok(["op": "fade", "clip": "c2"]).message.contains("on c1 → c2"))
        #expect(MotionWords.timed("spin 360 in 2 s").map(\.name) == ["spin 360"] && MotionWords.timed("fade in 1 s").map(\.name) == ["fade in"] && MotionWords.timed("fade 500ms").map(\.long) == [0.5])
        #expect(MotionWords.timed("Spin 360").map(\.long) == [nil] && MotionWords.timed("slide in").map(\.name) == ["slide in"])
    }

    /// A fade with a length of its own goes along with another way in, and a time beside the name of a movement is its time.
    @Test func lengthsAndTimesBesideAName() throws {
        let b = try Bench.colors()
        for words: JSON in ["slide in 0.8s, fade in 0.4s", ["fade in 0.4s", "slide in 0.8s"], ["fade in 0.4s", "slide in 0.8s", "fade out 0.3s"]] {
            let r = b.ok(["op": "apply_motion", "clip": "c6", "motion": words]), k = b.k("c6"), t = k.prop("opacity").keys.map { ($0.t * 100).rounded() / 100 }
            #expect(k.prop("position").keys.map { ($0.t * 100).rounded() / 100 } == [0, 0.8] && t == (words.array?.count == 3 ? [0, 0.4, 1.7, 2] : [0, 0.4]) && r.message.contains("Slide from Left (its first 0.8 s), fades in (its first 0.4 s)"), "\(words.string()): \(r)")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": ["name": "Pulse", "at": 1.2]]).message.hasSuffix("Pulse (0.5 s at 0:01.20)."))
        b.ok(["op": "undo"])
    }

    /// A word means the same beside the name of a movement, in an object, in a list and beside “motion”. What has no use is told.
    @Test func wordsBesideAMovement() throws {
        let b = try Bench.colors(), pulse = "Pulse (0.5 s at 0:01.00)", slide = "arrives with Slide from Right (its first 1 s)"
        for (motion, said) in [([["name": "Pulse", "at": 1]], [pulse]), ([["name": "pop"], ["name": "pulse", "at": 1], ["name": "fade out", "duration": 0.4]], ["Pop (its first", pulse, "Fade Out (its last 0.4 s)"]), ("pop, pulse at 1s, fade out 0.4s", ["Pop (its first", pulse, "Fade Out (its last 0.4 s)"]),
                               ([["name": "pulse", "at": 1], ["name": "pulse", "at": 0.2]], [pulse, "Pulse (0.5 s at 0:00.20)"]), ("pulse at 1s", [pulse]), ("pulse at 0:01 for 0.5s", [pulse]), (["name": "pulse", "time": 1], [pulse]), (["name": "pulse", "start": 1, "duration": 0.4], ["Pulse (0.4 s at 0:01.00)"]), (["name": "pulse", "at": 1, "strength": 2], ["Pulse (0.5 s at 0:01.00, at 200%"]),
                               (["in": "fade", "out": "fade", "inDuration": 0.4, "outDuration": 0.6], ["Fade In (its first 0.4 s)", "Fade Out (its last 0.6 s)"]), (["name": "fade", "inDuration": 0.4, "outDuration": 0.6], ["Fade In (its first 0.4 s)", "Fade Out (its last 0.6 s)"]),
                               (["name": "slide in", "from": "right", "duration": 1], [slide]), ([["name": "slide in", "from": "right", "duration": 1]], [slide]), (["in": ["name": "slide", "from": "right", "duration": 1]], [slide]), (["in": ["name": "slide", "direction": "right"], "out": ["name": "slide", "to": "top"]], ["Slide from Right (", "Slide to Top ("]),
                               (["name": "slide in", "from": "bottom"], ["Slide from Bottom ("]), ([["name": "slide in", "from": "top"], ["name": "shake"]], ["Slide from Top (", "Shake ("])] as [(JSON, [String])] {
            let r = b.ok(["op": "apply_motion", "clip": "c6", "motion": motion])
            #expect(said.allSatisfy(r.message.contains) && !r.all.contains("ignored"), "\(motion.string()): \(r)")
            b.ok(["op": "undo"])
            // A new clip has them, too.
            let new = b.ok(["op": "add_text", "text": "New", "at": 4, "duration": 2, "motion": motion])
            #expect(said.allSatisfy { new.message.contains($0.replacingOccurrences(of: "arrives with ", with: "")) || motion.array?.count == 2 && motion.array?[0]["name"] == motion.array?[1]["name"] }, "\(motion.string()): \(new)")
            b.ok(["op": "undo"])
        }
        let odd: JSON = ["name": "pop", "direction": "sideways", "easing": "easeOut"]
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": odd]).warnings.contains { $0.contains("doesn't take “direction” or “easing”, so they were ignored") })
        #expect(b.ok(["op": "add_text", "text": "Odd", "at": 4, "duration": 2, "motion": odd]).warnings.contains("A movement takes “duration”, “at” and “amount”, so “direction” and “easing” of “pop” were left out."))
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": ["name": "zoom", "from": 100, "to": 120]]).message.contains("scale 100% → 120%"))
        // Said twice, that of the movement itself counts.
        let twice = b.ok(["op": "apply_motion", "clip": "c6", "motion": ["name": "pulse", "at": 1, "duration": 0.4], "at": 0.2, "duration": 2])
        #expect(twice.message.contains("Pulse (0.4 s at 0:01.00)") && twice.warnings == ["“duration” and “at” were said twice, so what was said of the movement itself was used."], "\(twice)")
        let each = b.ok(["op": "apply_motion", "clip": "c6", "motion": "fade in 0.4s, fade out 0.6s", "duration": 1])
        #expect(each.message.contains("Fade In (its first 0.4 s)") && each.message.contains("Fade Out (its last 0.6 s)") && each.warnings.contains { $0.contains("“duration” beside them was left out") }, "\(each)")
        #expect(b.ok(["op": "add_text", "text": "Short", "at": 4, "duration": 2, "motion": ["name": "pop", "duration": "short"]]).warnings.contains("“duration” of “pop” is a time, and “short” isn't one, so it takes as long as usual."))
        let both = b.ok(["op": "apply_motion", "clip": "c6", "motion": [["name": "zoom", "from": 100, "to": 130], ["name": "fade in", "duration": 0.4]]])
        #expect(both.message.contains("→ 130%") && both.message.contains("Fade In (its first 0.4 s)"), "\(both)")
        #expect(b.ok(["op": "add_text", "text": "Twice", "at": 4, "duration": 2, "motion": [["name": "pulse", "at": 1], ["name": "pulse", "at": 0.2]]]).warnings.contains("A new clip gets “pulse” once, where it was named first. Another one is put on with apply_motion."))
    }

    /// The name of a fade says at which end of a clip it is.
    @Test func fadesAreAtTheEndTheyAreNamedFor() throws {
        func got(_ name: String, _ clip: ID) throws -> String {
            let b = try Bench.colors(), r = b.ok(["op": "add_transition", "clip": .string(clip), "transition": .string(name), "duration": 0.5])
            return try b.comp.clips.flatMap { k in [k.transitionIn.map { "\($0.type) at the start of \(k.id)" }, k.transitionOut.map { "\($0.type) at the end of \(k.id)" }].compactMap { $0 } }.joined(separator: ", ") + (r.warnings.isEmpty ? "" : " \(r.warnings)")
        }
        for (name, clip, place) in [("fade to black", "c5", "dipToColor at the end of c5"), ("fade out", "c5", "dipToColor at the end of c5"), ("fade from black", "c1", "dipToColor at the start of c1"), ("fadeIn", "c1", "dipToColor at the start of c1"),
                                 // Between two clips it is the cut at that side.
                                 ("fade out", "c2", "dipToColor at the start of c3"), ("fade to black", "c2", "dipToColor at the start of c2"), ("fade from black", "c2", "dipToColor at the start of c2"), ("dip to black", "c2", "dipToColor at the start of c2"),
                                 // Words over a picture just go.
                                 ("fade out", "c6", "crossfade at the end of c6"), ("fade to black", "c6", "crossfade at the end of c6"), ("fade_in", "c6", "crossfade at the start of c6")] { #expect(try got(name, clip) == place, "\(name) on \(clip)") }
        // As an effect it is the movement of that name.
        let b = try Bench.colors()
        #expect(b.ok(["op": "set_effect", "clip": "c6", "effect": "fadeOut"]).message.contains("leaves with Fade Out"))
        #expect(try b.clip("c6").transitionIn == nil)
        #expect(b.ok(["op": "add_effect", "clip": "c6", "effect": "fade", "settings": ["duration": 0.4]]).message.contains("Fade In (its first 0.4 s)"))
        // Of a song it is the sound that fades.
        b.ok(["op": "add_clip", "media": .string(Material.song.path)])
        let song = try #require(try b.comp.clips.first { $0.kind == .audio }?.id)
        b.ok(["op": "set_effect", "clip": .string(song), "effect": "fadeOut", "settings": ["duration": 2]])
        #expect(try b.clip(song).prop("fadeOut").value == .number(2) && b.clip(song).transitionIn == nil)
        // How long a transition takes can stand among its settings. Without any it says so.
        let long = b.ok(["op": "add_transition", "clip": "c2", "transition": "crossfade", "settings": ["duration": 0.6, "amount": 5]])
        #expect(try b.clip("c2").transitionIn?.duration == 0.6 && long.warnings.contains("“Cross Dissolve” has no settings, so “amount” was ignored."), "\(long.all)")
    }

    /// A fade to a color is the same one, whether it is asked for as a movement, as an effect or as a transition.
    @Test func fadesToAColorFromEverywhere() throws {
        for (name, clip, place, color) in [("fade out to black", "c5", "end of c5", "#000000"), ("fade out to black", "c2", "start of c3", "#000000"), ("fade in from black", "c2", "start of c2", "#000000"), ("fade to red", "c5", "end of c5", "#FF0000"), ("fade out to white", "c5", "end of c5", "#FFFFFF")] {
            for (op, arg) in [("apply_motion", "motion"), ("add_effect", "effect"), ("add_transition", "transition")] {
                let b = try Bench.colors()
                b.ok(.object(["op": .string(op), "clip": .string(clip), arg: .string(name)]))
                let on = try b.comp.clips.flatMap { k in [k.transitionIn.map { ("start of \(k.id)", $0) }, k.transitionOut.map { ("end of \(k.id)", $0) }].compactMap { $0 } }
                #expect(on.map(\.0) == [place] && on.allSatisfy { $0.1.type == "dipToColor" && ($0.1.params["color"]?.value.color.hex ?? "#000000") == color }, "\(op) \(name) on \(clip): \(on)")
            }
        }
        // Words over a picture just go. The call that is offered for one of several still knows the color.
        let b = try Bench.colors()
        #expect(b.ok(["op": "apply_motion", "clip": "c6", "motion": "fade out to black"]).warnings == ["“fade out to black” is a transition for a cut, so add_transition was used."])
        #expect(try b.clip("c6").transitionOut?.type == "crossfade" && b.clip("c6").transitionIn == nil)
        b.no(["op": "apply_motion", "clip": "c2", "motion": "fade in from white, pop"], #"add_transition {"transition": "fade in from white", "#)
    }

    /// “End” beside a clip is its own end, and a color is no clip.
    @Test func fadesAtTheEndOfAClip() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c6", "set": ["start": 1, "duration": 4]])
        for (call, place) in [(["op": "fade", "clip": "c6", "at": "end"], "crossfade at the end of c6"), (["op": "add_transition", "clip": "c6", "transition": "crossfade", "at": "start"], "crossfade at the start of c6"),
                              (["op": "fade", "clip": "c5", "to": "black"], "dipToColor at the end of c5"), (["op": "add_transition", "clip": "c2", "transition": "fade", "to": "white"], "dipToColor at the start of c3"),
                              (["op": "fade", "clip": "c1", "from": "black"], "dipToColor at the start of c1"), (["op": "fade", "clip": "c6", "to": "black"], "crossfade at the end of c6"), (["op": "fade", "to": "black"], "dipToColor at the end of c5"),
                              (["op": "add_transition", "from": "c2", "to": "c3", "transition": "fade"], "crossfade at the start of c3")] as [(JSON, String)] {
            let r = b.ok(call), now = b.c.clips.flatMap { k in [k.transitionIn.map { "\($0.type) at the start of \(k.id)" }, k.transitionOut.map { "\($0.type) at the end of \(k.id)" }].compactMap { $0 } }.joined(separator: ", ")
            #expect(now == place, "\(call.string()): \(r)")
            b.ok(["op": "undo"])
        }
        // A time at neither end is told, and the end of the whole video has a call of its own.
        let r = b.ok(["op": "add_transition", "clip": "c6", "transition": "crossfade", "at": 3])
        #expect(r.message.contains("on the start of c6") && r.message.contains(#"for the end of the whole video: add_transition {"project": "trip", "transition": "crossfade", "at": "end"}."#) && r.warnings.contains("0:03.00 is at neither end of c6 “Hello” (0:01.00–0:05.00), and a transition is always at one of them."), "\(r)")
        #expect(b.ok(["op": "add_transition", "project": "trip", "transition": "crossfade", "at": "end"]).message.hasPrefix("The whole video fades to black"))
    }

    /// Beside several clips it is the end of each of them, and never that of a clip that wasn't named.
    @Test func fadesAtTheEndOfSeveralClips() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c6", "set": ["start": 1, "duration": 4]]); b.ok(["op": "add_text", "text": "Bye", "at": 6, "duration": 2])
        for (call, places) in [(["clip": "texts", "at": "end"], "the end of c6, the end of c7"), (["clip": "c6, c7", "at": "start"], "the start of c6, the start of c7"), (["clip": "c2, c5", "at": "end"], "the start of c3, the end of c5"),
                               (["clip": "c2, c7", "at": "end", "side": "start"], "the start of c3, the end of c7"), (["clip": "texts", "at": 0], "the start of c6, the start of c7"), (["clip": "texts", "at": ["start", "end"]], "the start of c6, the end of c6, the start of c7, the end of c7"),
                               (["clip": "texts", "at": "end", "to": "black"], "the end of c6, the end of c7"), (["clip": "c1, c2, c3, c4, c5", "at": "end"], "the end of c5")] as [([String: JSON], String)] {
            for op in ["fade", "add_transition"] {
                let r = b.ok(.object(call.merging(op == "fade" ? ["op": "fade"] : ["op": "add_transition", "transition": "crossfade"]) { a, _ in a })), now = b.c.clips.flatMap { k in [k.transitionIn.map { _ in "the start of \(k.id)" }, k.transitionOut.map { _ in "the end of \(k.id)" }].compactMap { $0 } }.joined(separator: ", ")
                #expect(now == places && r.message.contains("The whole video") == (places == "the end of c5"), "\(call): \(r)")
                #expect(r.warnings.contains { $0.hasPrefix("“at” and “side” say different things") } == call.keys.contains("side") && r.warnings.contains { $0.hasPrefix("0:00.00 is at neither end of these clips") } == (call["at"] == 0), "\(r)")
                b.ok(["op": "undo"])
            }
        }
    }

    /// Several sounds fade like one alone, also where pictures are named with them.
    @Test func soundsFadeTogether() throws {
        let b = try Bench.colors(), two = try ["song", "voice"].map { n in try #require(b.ok(["op": "add_clip", "media": .string((n == "song" ? Material.song : Material.voice).path), "at": 0, "duration": 2]).clip) }
        func fades() -> [[Double]] { two.map { k in ["fadeIn", "fadeOut"].map { b.k(k).prop($0).value.number } } }
        let both = b.ok(["op": "fade", "clip": .list(two), "in": 0.5, "out": 0.5])
        #expect(both.message.contains("Fade In of the sound (0.5 s), Fade Out of the sound (0.5 s)") && fades() == [[0.5, 0.5], [0.5, 0.5]], "\(both) \(fades())")
        b.ok(["op": "undo"])
        let r = b.ok(["op": "apply_motion", "clip": "all", "motion": "fade out 0.5s"])
        #expect(fades() == [[0, 0.5], [0, 0.5]] && r.warnings.isEmpty && b.k("c1").prop("opacity").keys.count == 2, "\(r)")
        // What only pictures can do is still told, and what a sound got of it is no “stayed as it was”.
        #expect(b.ok(["op": "apply_motion", "clip": "all", "motion": "zoom in"]).warnings.contains { $0.contains("can't move like that and stayed as they were") })
        let part = b.ok(["op": "apply_motion", "clip": .list(["c6", two[0]]), "motion": "slide in 0.8s, fade in 0.4s"])
        #expect(b.k(two[0]).prop("fadeIn").value.number == 0.4 && part.warnings == ["\(b.k(two[0]).label) can't do all of that, so it got only what is told above."], "\(part)")
    }

    @Test func everySecondCut() throws {
        let b = try Bench.colors(), r = b.ok(["op": "add_transition", "every": 2, "transition": "glitch cut"])
        #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted() == ["c3", "c5"] && r.warnings.isEmpty, "\(r.all)")
        b.no(["op": "add_transition", "clip": "all", "every": 9], "only 4 cuts")
        // The usual side, said together with all clips: their cuts, and not the start of the video.
        for (call, those) in [(["clip": "all", "side": "start"], ["c2", "c3", "c4", "c5"]), (["every": 2, "side": "start"], ["c3", "c5"]), (["side": "start"], ["c1", "c6"])] as [(JSON, [ID])] {
            let b = try Bench.colors(), r = b.ok(.object(["op": "add_transition", "transition": "glitch cut"].merging(call.object ?? [:]) { a, _ in a }))
            #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted() == those, "\(call) \(r.all)")
        }
        // After all of them had it, the others lose it.
        #expect(b.ok(["op": "add_transition", "clip": "all", "transition": "crossfade"]).message.hasSuffix("the same with \"every\": 2."))
        #expect(b.ok(["op": "add_transition", "every": 2, "transition": "crossfade"]).warnings.contains { $0.contains("taken off there: c2 and c4") })
        // Every second one without can't be said this way. All of them would be gone.
        let before = try b.comp
        b.no(["op": "add_transition", "clip": "all", "every": 2, "transition": "none"], "nothing was taken off", "remove_transition")
        #expect(try b.comp == before)
        #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted() == ["c3", "c5"])
    }

    // MARK: Effects

    @Test func whatEveryClipHas() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "add_effect", "clip": "c1", "effect": "opacity", "settings": ["amount": 40]]).warnings.contains { $0.contains("set was used") })
        #expect(b.ok(["op": "set_effect", "clip": "c1", "effect": "scale", "scale": 130]).warnings.contains { $0.contains("set was used") })
        #expect(try b.clip("c1").prop("opacity").value.number == 40 && b.clip("c1").prop("scale").value.point.x == 130 && b.clip("c1").effects.isEmpty)
        #expect(b.no(["op": "add_effect", "clip": "c1", "effect": "opacity"]).message.contains("set {\"project\": \"trip\", \"clip\": \"c1\", \"set\": {\"opacity\": 50}}"))
        #expect(b.no(["op": "set", "clip": "c1", "fit": "blur"]).message.contains("“fit” is for videos"))
    }

    /// Values where times or effects belong.
    /// Where a movement belongs can be said beside it.
    @Test func arrivingAndLeaving() throws {
        let b = try Bench.colors()
        func said(_ more: [String: JSON]) -> String { b.ok(.object(more.merging(["op": "apply_motion", "clip": "c1"]) { a, _ in a })).message }
        #expect(said(["motion": "fade", "when": "end"]).contains("leaves with Fade Out") && said(["motion": "fade out", "at": "end"]).contains("leaves with Fade Out"))
        #expect(said(["motion": "fade", "at": "start"]).contains("arrives with Fade In") && said(["motion": "pop", "mode": "out"]).contains("leaves with Pop Out"))
        let both = said(["motion": "fade", "at": "both"])
        #expect(both.contains("arrives with Fade In") && both.contains("leaves with Fade Out") && said(["motion": "shake", "at": "end"]).contains("Shake ("))
        b.no(["op": "freeze_frame", "clip": "c1", "at": 0.5], "is a solid clip")
    }

    @Test func fromAndEnd() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "animate", "clip": "c1", "property": "scale", "from": "100", "end": "120"]).warnings.contains { $0.contains("120 was taken as “to”") })
        #expect(b.ok(["op": "set_effect", "clip": "c2", "effect": "scale", "settings": ["amount": 1, "start": 100, "end": 120, "duration": 2]]).warnings.contains { $0.contains("animate was used") })
        for id in ["c1", "c2"] { #expect(try b.clip(id).prop("scale").keys.map { [$0.t, $0.v.point.x] } == [[0, 100], [2, 120]]) }
        // From one value to what it is now stays what it was.
        b.ok(["op": "animate", "clip": "c3", "property": "opacity", "from": 0, "end": 1])
        #expect(try b.clip("c3").prop("opacity").keys.map { [$0.t, $0.v.number] } == [[0, 0], [1, 100]])
        // Nothing ends at 0, so that is the value.
        for (end, id) in [(0, "c4"), ("0%", "c5")] as [(JSON, ID)] {
            #expect(b.ok(["op": "animate", "clip": .string(id), "property": "opacity", "from": "100%", "end": end, "duration": 1]).warnings.contains { $0.contains("nothing ends at 0") })
            #expect(try b.clip(id).prop("opacity").keys.map { [$0.t, $0.v.number] } == [[0, 100], [1, 0]])
        }
    }

    /// A property sent as an effect takes everything along: values as values, times as times, and what isn't said is what the clip has now.
    @Test func propertiesSentAsEffects() throws {
        let b = try Bench.colors()
        func keys(_ effect: String, _ settings: JSON, _ prop: String = "scale", on clip: ID = "c1") throws -> [[Double]] {
            let r = b.ok(["op": "add_effect", "clip": .string(clip), "effect": .string(effect), "settings": settings]), q = try b.clip(clip).prop(prop)
            #expect(r.warnings.first?.contains("“\(effect)\(settings["direction"]?.text.map { " " + $0 } ?? "")” is no effect") == true, "\(r.all)")
            b.ok(["op": "undo"])
            func n(_ v: Value) -> Double { prop == "scale" || prop == "position" ? v.point.x : v.number }
            return q.keys.isEmpty ? [[n(q.value)]] : q.keys.map { [$0.t, n($0.v)] }
        }
        // (In a new order in each process: a duration was the goal of every other one.)
        #expect(try keys("zoom", ["scale": 1.5, "duration": 1, "ease": "easeInOut"]) == [[0, 100], [1, 150]] && keys("zoom", ["to": 120, "duration": 1, "ease": "linear"]) == [[0, 100], [1, 120]])
        #expect(try keys("rotate", ["angle": 90, "duration": 1, "ease": "linear"], "rotation") == [[0, 0], [1, 90]] && keys("position", ["x": 100, "y": 50, "duration": 1], "position") == [[0, 0], [1, 100]])
        #expect(try keys("zoom", ["scale": 120, "start": 0, "end": 1]) == [[0, 100], [1, 120]] && keys("zoom", ["from": 100, "to": 120, "start": 0.5, "duration": 1]) == [[0.5, 100], [1.5, 120]])
        #expect(try keys("zoom", ["scale": 120, "from": 1, "to": 2]) == [[1, 100], [2, 120]] && keys("zoom", ["start_scale": 1, "end_scale": 1.2]) == [[0, 100], [2, 120]] && keys("zoom", ["scale": 120, "direction": "out"]) == [[0, 120], [2, 100]])
        #expect(try keys("zoom", ["amount": 20]) == [[120]] && keys("zoom", ["amount": 20, "ease": "easeInOut"]) == [[0, 100], [2, 120]] && keys("transparency", ["transparency": 100, "start": 0, "duration": 1], "opacity") == [[0, 100], [1, 0]])
        // A word that says which way it goes is about the same property, and “zoom in” is a movement also when nobody says how long.
        #expect(try keys("zoom in", ["scale": 150, "duration": 1]) == [[0, 100], [1, 150]] && keys("zoomIn", ["amount": 20]) == [[0, 100], [2, 120]] && keys("zoom_out", ["scale": 130]) == [[0, 130], [2, 100]] && keys("zoom in", [:]).count == 2 && keys("zoom in", ["intensity": "strong"]).count == 2)
        #expect(try keys("zoom", ["direction": "in", "amount": 20]) == [[0, 100], [2, 120]] && keys("zoom", ["direction": "out"]).map { $0[1] > 100 } == [true, false])
        // “Gentle zoom in” is the ready-made one, and less of it.
        let far = try ["zoom in", "gentle zoom in", "strong zoom in"].map { w in b.ok(["op": "add_effect", "clip": "c1", "effect": .string(w)]); defer { b.ok(["op": "undo"]) }; return try b.clip("c1").prop("scale").keys.last?.v.point.x ?? 0 }
        #expect(far[1] > 100 && far[1] < far[0] && far[0] < far[2], "\(far)")
        #expect(try keys("bigger", ["scale": 140, "duration": 1]) == [[0, 100], [1, 140]] && keys("bigger", ["amount": 20]) == [[120]] && keys("smaller", ["amount": 40]) == [[60]] && keys("zoom in", ["scale": 20]) == [[0, 100], [2, 120]] && keys("flip horizontal", [:]) == [[-100]] && keys("crop", ["left": 10], "cropLeft") == [[10]])
        b.ok(["op": "set", "clip": "c2", "scale": 40])
        #expect(try keys("scale", ["scale": 50, "ease": "linear"], on: "c2") == [[0, 40], [2, 50]] && keys("zoom", ["amount": 20], on: "c2") == [[48]])
        // Without a value it is asked for, and the times stay in the call.
        b.no(["op": "add_effect", "clip": "c1", "effect": "zoom", "settings": ["duration": 1, "ease": "linear"]], "\"property\": \"scale\", \"to\": 120, \"duration\": 1, \"ease\": \"linear\"}")
        b.no(["op": "add_effect", "clip": "c1", "effect": "opacity", "settings": ["start": 0.5, "end": 1.5]], "\"to\": 50, \"start\": 0.5, \"end\": 1.5}")
        for none in [0, "strong"] as [JSON] { b.no(["op": "add_effect", "clip": "c1", "effect": "zoom", "settings": ["amount": none]], "Say how much, like set {", "{\"scale\": 120}}") }
        // The example is another value than now, and what the clip can't have is no example.
        b.no(["op": "add_effect", "clip": "c1", "effect": "position"], "\"position\": [100, 50]}"); b.no(["op": "add_effect", "clip": "c1", "effect": "duration"], "\"duration\": 3}")
        for (c, e, why) in [("c1", "volume", "is a solid clip and has no “volume”"), ("c6", "louder", "is a text clip and has no “volume”"), ("c1", "reverse", "can play backwards"), ("c6", "slowmotion", "have a speed")] {
            let r = b.no(["op": "add_effect", "clip": .string(c), "effect": .string(e)], why)
            #expect(!r.all.contains("every clip has") && r.warnings.isEmpty, "\(r.all)")
        }
        // What else was given goes along, for the clips that were named.
        b.ok(["op": "add_effect", "clip": "all", "except": "c2", "effect": "opacity", "settings": ["opacity": 30, "blend": "screen"]])
        let r = b.ok(["op": "add_effect", "clip": "c3", "effect": "zoom", "settings": ["scale": 120, "duration": 1, "blend": "add", "sparkle": 3]])
        #expect(try b.comp.clips.filter { $0.prop("opacity").value.number == 30 }.count == 5 && b.clip("c2").blend == .normal && b.clip("c1").blend == .screen && b.clip("c3").blend == .add && b.clip("c3").prop("scale").keys.count == 2 && r.warnings[0].contains("“sparkle” was ignored"), "\(r.all)")
        let t = try Bench.trip(), k = t.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        t.ok(["op": "add_effect", "clip": .string(k), "effect": "speed", "settings": ["factor": 2, "ease": "linear"]])
        #expect(try t.clip(k).speed == 2)
        for op in ["add_effect", "set_effect"] {
            for (word, given, speed) in [("slow down", ["speed": 0.25], 0.25), ("slower", ["factor": 2], 0.5), ("slow motion", ["factor": 2], 0.5), ("slower", ["speed": 50], 0.5), ("faster", ["amount": 20], 1.2), ("faster", ["speed": 0.5], 1.5), ("fast forward", ["speed": 4], 4)] as [(String, JSON, Double)] {
                t.ok(["op": "set", "clip": .string(k), "speed": 1]); t.ok(["op": .string(op), "clip": .string(k), "effect": .string(word), "settings": given])
                #expect(try t.clip(k).speed == speed, "\(op) \(word)")
            }
            for (word, given, volume) in [("louder", ["volume": 130], 130), ("louder", ["volume": 20], 120), ("quieter", ["by": 20], 80), ("quieter", ["factor": 2], 50), ("volume", ["db": 6], 199.5), ("louder", ["db": 6], 199.5), ("quieter", ["db": 6], 50.1)] as [(String, JSON, Double)] {
                t.ok(["op": "set", "clip": .string(k), "volume": 100]); t.ok(["op": .string(op), "clip": .string(k), "effect": .string(word), "settings": given])
                #expect(try abs(t.clip(k).prop("volume").value.number - volume) < 0.05, "\(op) \(word)")
            }
        }
        #expect(try t.clip(k).effects.isEmpty && !t.ok(["op": "add_effect", "clip": .string(k), "effect": "slowmo", "settings": ["speed": 0.25]]).all.contains("0.5"))
        t.ok(["op": "set", "clip": .string(k), "muted": true]); t.ok(["op": "set_effect", "clip": .string(k), "effect": "mute", "enabled": false])
        #expect(try !t.clip(k).muted)
    }

    /// Several names in one text are several things, and each goes its own way: effects, movements, properties.
    @Test func severalNamesInOne() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        for (names, effects, opacity) in [("vhs and glow", ["vhs", "glow"], []), ("film grain and vignette", ["filmGrain", "vignette"], []), ("black and white", ["blackWhite"], []), ("reverse, vhs + fade in", ["vhs"], [0, 100]), ("fade, vhs", ["vhs"], [0, 100]),
                                          ("fade in and out", [], [0, 100, 100, 0]), ("vhs, vhs", ["vhs"], []), ("brightness, contrast", ["colorAdjust"], []), ("black and white and grain", ["blackWhite", "filmGrain"], []), ("slide in and fade out", [], [100, 0]),
                                          ("fade in and blur", ["gaussianBlur"], [0, 100]), ("glow with fade in", ["glow"], [0, 100]), ("fade in and zoom in", [], [0, 100]),
                                          ("strong vhs and glow", ["vhs", "glow"], []), ("golden glow and grain", ["glow", "filmGrain"], []), ("Golden Reel and vhs", ["chimeraFX", "vhs"], []), ("Golden Reel 50% and vhs 30%", ["chimeraFX", "vhs"], []), ("opacity 50% and vhs", ["vhs"], []), ("warm and golden", ["chimeraFX"], []), ("vintage and faded", ["chimeraFX"], [])] as [(String, [String], [Double])] {
            let r = b.ok(["op": "add_effect", "clip": .string(k), "effect": .string(names), "settings": names == "brightness, contrast" ? ["brightness": 20, "contrast": 10] : [:]]), c = try b.clip(k)
            #expect(c.effects.map(\.type) == effects && c.prop("opacity").keys.map(\.v.number) == opacity && c.reversed == names.hasPrefix("reverse"), "\(names): \(r.all)")
            #expect(!r.all.contains("already") && r.all.contains("was put on once") == (names == "vhs, vhs"), "\(r.all)")
            // What went on in one call comes off in one.
            if !["vhs, vhs", "brightness, contrast", "fade in and zoom in", "opacity 50% and vhs"].contains(names) { b.ok(["op": "remove_effect", "clip": .string(k), "effect": .string(names)]); #expect(try b.clip(k).effects.isEmpty && !b.clip(k).reversed && b.clip(k).props.values.allSatisfy(\.keys.isEmpty), "\(names)"); b.ok(["op": "undo"]) }
            b.ok(["op": "undo"])
        }
        // Each gets what is said of it, also inside a batch where only that names the project.
        b.ok(["op": "create_project", "name": "Other"])
        let step = b.ok(["op": "batch", "project": "trip", "ops": [["op": "add_effect", "clip": .string(k), "effect": "glow, opacity, fade in", "settings": ["opacity": 60, "radius": 20, "duration": 1]]]]), c = try b.clip(k)
        #expect(step.message.split(separator: "\n").count == 2 && !step.warnings.contains { $0.contains("step 1: step") }, "\(step.all)")
        #expect(c.effects.map(\.params) == [["radius": Prop(.number(20))]] && c.prop("opacity").keys.map(\.t) == [0, 1] && c.props["cropRound"] == nil)
        // Where one of them can't be, none is, and the answer says so.
        b.no(["op": "add_effect", "project": "trip", "clip": .string(k), "effect": "vhs and louder"], "None of it was done: “louder” is no effect", "\"volume\": 150}}")
        b.no(["op": "remove_effect", "project": "trip", "clip": .string(k), "effect": "glow, fade out"], "None of it was done: ", "has no effect “fade out”. It has: \(c.effects[0].id) Glow.")
        #expect(try b.clip(k) == c)
    }

    /// Settings beside several effects go to the one that has them, and how much of it to each.
    @Test func whatIsSaidOfSeveral() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip, clip = JSON.string(k)
        func now() throws -> [[String: Double]] { try b.clip(k).effects.map { $0.params.mapValues(\.value.number) } }
        for (op, notes) in [("add_effect", 0), ("set_effect", 1)] {
            let r = b.ok(["op": .string(op), "clip": clip, "effect": "vhs and glow", "settings": ["noise": 90, "radius": 20, "mix": 40]])
            #expect(try now() == [["noise": 90, "mix": 40], ["radius": 20, "mix": 40]], "\(r.all)")
            #expect(r.warnings.count == notes && r.warnings.allSatisfy { $0.contains("had no VHS Tape or Glow yet, so add_effect was used") }, "\(r.all)")
            b.ok(["op": "undo"])
        }
        // {"glow": 60} is how much of the glow.
        b.ok(["op": "add_effect", "clip": clip, "effect": "vhs, glow", "settings": ["vhs": 40, "glow": 60]])
        #expect(try now() == [["wear": 40], ["amount": 60]])
        b.ok(["op": "set_effect", "clip": clip, "effect": "vhs, glow, fade in", "settings": ["vhs": 30, "glow": 50, "noise": 80, "duration": 2]])
        #expect(try now() == [["wear": 30, "noise": 80], ["amount": 50]] && b.clip(k).prop("opacity").keys.map(\.t) == [0, 2])
        b.ok(["op": "set_effect", "clip": clip, "settings": ["glow": 70]])
        #expect(try now() == [["wear": 30, "noise": 80], ["amount": 70]])
        #expect(b.ok(["op": "set_effect", "clip": clip, "settings": ["glow": 20, "noise": 60]]).all.contains("These settings are not all of one effect"))
        #expect(try now() == [["wear": 30, "noise": 60], ["amount": 20]])
        // The “delay” of an echo is its time, and the “room” of a reverb its size.
        let s = b.ok(["op": "add_clip", "media": .string(Material.song.path)]).clip
        for (e, v) in [("echo", ["delay": 0.4, "amount": 60]), ("reverb", ["reverb": 40, "room": 80])] as [(JSON, JSON)] { b.ok(["op": "add_effect", "clip": .string(s), "effect": e, "settings": v]) }
        #expect(try b.clip(s).effects.map { $0.params.mapValues(\.value.number) } == [["time": 0.4, "amount": 60], ["amount": 40, "size": 80]])
        // Each with its own beside it, as add_effect takes them.
        b.ok(["op": "set_effect", "clip": clip, "effects": [["effect": "vhs", "settings": ["noise": 10]], ["type": "glow", "radius": 30]]])
        #expect(try now() == [["wear": 30, "noise": 10], ["amount": 20, "radius": 30]])
        // What isn't there can't go off, and a name is for one.
        b.no(["op": "set_effect", "clip": clip, "effect": "vhs and blur", "enabled": false], "has no effect “blur”")
        #expect(b.ok(["op": "add_effect", "clip": clip, "effect": "blur, grain", "called": "soft"]).all.contains("so “soft” was ignored"))
    }

    /// “Strong vhs”, “golden glow” and “vhs with strong noise” are an effect and how it should be, wherever its name stands.
    @Test func howItShouldBeStandsInTheName() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip, clip = JSON.string(k)
        func now(_ k: String) throws -> [[String: Double]] { try b.clip(k).effects.map { $0.params.compactMapValues(\.value.number) } }
        for op in ["add_effect", "set_effect"] {
            for (name, params) in [("vhs with strong noise", [["noise": 70]]), ("glow with a radius of 20", [["radius": 20]]), ("strong vhs with noise 80%", [["noise": 80, "wear": 75]]), ("more contrast and less saturation", [["contrast": 35, "saturation": -40]]), ("strong vhs and glow", [["wear": 75], [:]]), ("vhs 80% and glow 30%", [["wear": 80], ["amount": 30]])] as [(String, [[String: Double]])] {
                let r = b.ok(["op": .string(op), "clip": clip, "effect": .string(name)])
                #expect(try now(k) == params, "\(op) \(name): \(r.all)")
                b.ok(["op": "undo"])
            }
        }
        // The same on what is there.
        b.ok(["op": "add_effect", "clip": clip, "effect": "Golden Reel, vhs, glow"])
        b.ok(["op": "set_effect", "clip": clip, "effect": "strong vhs and golden glow"]); b.ok(["op": "set_effect", "clip": clip, "effect": "Golden Reel 50%"]); b.ok(["op": "set_effect", "clip": clip, "effect": "vhs with low noise"])
        #expect(try now(k)[0]["strength"] == 50 && now(k)[1] == ["wear": 75, "noise": 24] && now(k)[2]["radius"] == 80)
        b.ok(["op": "set_effect", "clip": clip, "effect": "vhs 60% and glow 30%"])
        #expect(try now(k)[1]["wear"] == 60 && now(k)[2]["amount"] == 30)
        // Where the call says what to change, that is only what the effect is called.
        for more in [["settings": ["mix": 70]], ["enabled": false], ["preset": "Third Copy"]] as [[String: JSON]] {
            let r = b.ok(.object(["op": "set_effect", "clip": clip, "effect": "strong vhs"].merging(more) { $1 }))
            #expect(r.all.contains("“strong” in “strong vhs” was left out, because the call already says what to change.") && (try? now(k)[1]["wear"]) == (more["preset"] == nil ? 60 : 55), "\(r.all)")
        }
        // A look isn't all that such a name says, and what isn't there is told.
        b.ok(["op": "remove_effect", "clip": clip, "effect": "Golden Reel and strong vhs"])
        #expect(try b.clip(k).effects.map(\.type) == ["glow"])
        b.ok(["op": "add_effect", "clip": clip, "effect": "Honey Hour"])
        b.no(["op": "remove_effect", "clip": clip, "effect": "Honey Hour and vhs"], "has no effect “vhs”. It has: ")
        // “Contrast” and “warmer” are the tool for colors and what is meant of it, from where it is.
        b.ok(["op": "remove_effect", "clip": clip, "effect": "all"]); b.ok(["op": "add_effect", "clip": clip, "effect": "colorAdjust", "settings": ["contrast": 20]])
        b.ok(["op": "set_effect", "clip": clip, "effect": "contrast", "value": 40]); b.ok(["op": "set_effect", "clip": clip, "effect": "more contrast"]); b.ok(["op": "set_effect", "clip": clip, "effect": "cool", "settings": ["amount": 30]])
        #expect(try now(k) == [["contrast": 75, "temperature": -30]])
        // Only that goes again, and of two of them it is the one where it is set.
        b.ok(["op": "remove_effect", "clip": clip, "effect": "strong contrast"]); b.ok(["op": "add_effect", "clip": clip, "effect": "colorAdjust", "called": "Second", "settings": ["contrast": 20]])
        #expect(try now(k) == [["temperature": -30], ["contrast": 20]])
        b.ok(["op": "remove_effect", "clip": clip, "effect": "cool"])
        #expect(try now(k) == [["contrast": 20]])
        b.no(["op": "set_effect", "clip": clip, "effect": "contrast"], "like set_effect {\"project\": \"trip\", \"clip\": \"\(k)\", \"effect\": \"contrast\", \"settings\": {\"contrast\": 20}}")
        // With all that is set in it the tool goes, and what wasn't set is told.
        #expect(try b.ok(["op": "remove_effect", "clip": clip, "effect": "warm, contrast"]).warnings.contains { $0.hasPrefix("“warm” wasn't set in ") } && now(k).isEmpty)
        // New clips and words read it as well.
        #expect(try b.clip(b.ok(["op": "add_text", "text": "Hi", "effect": "vhs and strong glow"]).clip).effects.map(\.type) == ["vhs", "glow"])
    }

    /// What add_effect made a movement or a property of comes off with remove_effect as well.
    @Test func whatWentOnAsAnEffectComesOffAsOne() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip, clip = JSON.string(k)
        b.ok(["op": "add_effect", "clip": clip, "effect": "fade in"]); b.ok(["op": "add_effect", "clip": clip, "effect": "fade out"]); b.ok(["op": "add_effect", "clip": clip, "effect": "reverse"])
        b.no(["op": "remove_effect", "clip": clip, "effect": "pop"], "has no effect “pop”")
        #expect(b.ok(["op": "remove_effect", "clip": clip, "effect": "fade out"]).message.contains("leaves without Fade Out"))
        #expect(try b.clip(k).prop("opacity").keys.map(\.v.number) == [0, 100] && b.clip(k).reversed)
        // It is at 100% when it has come, so only the movement has to go.
        b.no(["op": "remove_effect", "clip": clip, "effect": "opacity"], "clear_animation {\"project\": \"trip\", \"clip\": \"\(k)\", \"property\": \"opacity\"}")
        b.ok(["op": "remove_effect", "clip": clip, "effect": "fade"]); b.ok(["op": "remove_effect", "clip": clip, "effect": "reverse"])
        #expect(try b.clip(k).prop("opacity").keys.isEmpty && !b.clip(k).reversed)
        b.ok(["op": "set", "clip": clip, "speed": 0.5, "blend": "screen", "scale": 150])
        for (e, call) in ["slow motion": "{\"speed\": 1}}", "blend": "{\"blend\": \"normal\"}}", "zoom": "{\"scale\": 100}}", "bigger": "{\"scale\": 100}}", "zoom in": "{\"scale\": 100}}"] { b.no(["op": "remove_effect", "clip": clip, "effect": .string(e)], "To set it back: set {", call) }
        b.ok(["op": "add_effect", "clip": clip, "effect": "crop", "settings": ["left": 10]]); b.ok(["op": "add_effect", "clip": clip, "effect": "flip horizontal"])
        for (e, call) in ["crop": "{\"crop\": 0}}", "flip horizontal": "{\"flip\": \"none\"}}"] { b.no(["op": "remove_effect", "clip": clip, "effect": .string(e)], "To set it back: set {", call) }
        // All the clips that were named and have it are in the call.
        let more = b.ok(["op": "duplicate_clips", "clip": clip]).clip, still = b.ok(["op": "add_solid", "color": "red", "duration": 2]).clip
        for e in ["zoom", "slow motion", "blend", "crop", "flip horizontal"] { b.no(["op": "remove_effect", "clip": .string("\(k), \(still), \(more)"), "effect": .string(e)], "\"clip\": \"\(k), \(more)\"") }
        // A motion that goes on all the while is only keyframes: what moves is named. (A fade that isn't there is no reason to take the other one off.)
        b.ok(["op": "add_effect", "clip": .string(still), "effect": "slow push in"])
        b.no(["op": "remove_effect", "clip": .string(still), "effect": "slow push in"], "has no effect “slow push in”. If the motion is meant: on \(still)", "scale moves. To stop that: clear_animation {\"project\": \"trip\", \"clip\": \"\(still)\", \"property\": \"scale\"}.")
        b.no(["op": "remove_effect", "clip": .string(still), "effect": "fade out"], "has no effect “fade out” to remove.")
        // What holds all the time goes on before the fade, so that comes to it.
        b.ok(["op": "add_effect", "clip": .string(still), "effect": "fade in, vhs, opacity", "settings": ["opacity": 50]])
        #expect(try b.clip(still).prop("opacity").keys.map(\.v.number) == [0, 50])
        b.no(["op": "remove_effect", "clip": .string(still), "effect": "fade in, vhs, opacity"], "None of it was done: “opacity” is no effect", "\"clip\": \"\(still)\", \"set\": {\"opacity\": 100}}")
    }

    /// Settings for an effect that isn't there yet put it there; one that is somewhere else is told.
    @Test func settingsBringTheirEffect() throws {
        // (The preset among them comes along.)
        let g = try Bench.colors(), tight = g.ok(["op": "set_effect", "clip": "c2", "effect": "glow", "settings": ["preset": "Tight"]])
        #expect(tight.message.hasPrefix("Added Glow “Tight”") && g.k("c2").effects.first?.params["radius"]?.value.number == 12, "\(tight.all)")
        let b = try Bench.colors(), r = b.ok(["op": "set_effect", "clip": "c2", "effect": "vhs", "settings": ["tracking": 80]])
        #expect(try b.clip("c2").effects.map(\.type) == ["vhs"] && b.clip("c2").effects[0].params["tracking"]?.value.number == 80 && r.warnings.contains { $0.contains("had no VHS Tape yet") }, "\(r.all)")
        let id = try b.clip("c2").effects[0].id
        #expect(b.no(["op": "set_effect", "clip": "c1", "effect": .string(id), "settings": ["tracking": 10]]).message.contains("is VHS Tape on c2 “Solid”, not on c1"))
        b.ok(["op": "set_effect", "clip": "c2", "effect": "vhs", "settings": ["enabled": false]])
        #expect(try !b.clip("c2").effects[0].enabled)
        #expect(try b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "enabled": false]).message == "Nothing to switch off: c1 “Solid” has no effects." && b.clip("c1").effects.isEmpty)
        let t = try Bench.trip(width: 360, height: 640), k = t.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        t.ok(["op": "set_effect", "clip": .string(k), "effect": "fill", "settings": ["fit": "fill"]])
        #expect(try t.clip(k).fit == .fill)
        // On a sound it is another effect.
        let song = t.ok(["op": "add_clip", "media": .string(Material.song.path)]).clip, tape = t.ok(["op": "set_effect", "clip": .string(song), "effect": "vhs"])
        #expect(tape.message.contains("Added Tape Wobble") && tape.warnings.contains { $0.contains("had no Tape Wobble yet") }, "\(tape.all)")
    }

    /// A setting that is to go from one value to another does that, whether the effect is there already or comes with it.
    @Test func aSettingCanMove() throws {
        func keys(_ b: Bench, _ n: String) throws -> [[Double]] { try b.clip("c1").effects.last { $0.type == "vhs" }?.params[n]?.keys.map { [$0.t, $0.v.number ?? -1] } ?? [] }
        for (n, x) in ([["settings": ["noise": ["from": 0, "to": 85, "duration": 1]]], ["noise": ["from": 0, "to": 85], "duration": 1], ["setting": "noise", "from": 0, "to": 85, "duration": 1], ["settings": ["noise": ["start": 0, "end": 85], "duration": 1]],
                        ["settings": ["noise": ["keyframes": [["time": 0, "value": 0], ["time": 1, "value": 85]]]]]] as [[String: JSON]]).enumerated() {
            for op in ["add_effect", "set_effect"] {
                let (b, _, _, _) = try withEffects()
                if op == "add_effect" { b.ok(["op": "remove_effect", "clip": "c1", "effect": "all"]) }
                let r = b.ok(.object(x.merging(["op": .string(op), "clip": "c1", "effect": "vhs"]) { $1 }))
                #expect(try keys(b, "noise") == [[0, 0], [1, 85]] && b.clip("c1").effects.count == (op == "add_effect" ? 1 : 2) && r.all.contains("so animate was used"), "\(op) \(n): \(r.all)")
            }
        }
        // What stays the same beside it is set, and it is one change.
        let (b, vhs, _, _) = try withEffects(), was = try b.project
        b.ok(["op": "set_effect", "clip": "c1", "effect": .string(vhs), "settings": ["noise": ["from": 0, "to": 85], "mix": 50], "at": 1])
        #expect(try keys(b, "noise").first == [1, 0] && b.clip("c1").effects[0].params["mix"]?.value.number == 50)
        b.ok(["op": "undo"])
        #expect(try b.project.comps == was.comps)
        // Sent once more nothing is added; one with a name of its own is another one.
        let blur: [String: JSON] = ["op": "add_effect", "clip": "c4", "effect": "blur", "settings": ["radius": ["from": 0, "to": 40]]]
        for _ in 1...2 { b.ok(.object(blur)) }
        #expect(try b.clip("c4").effects.count == 1)
        for _ in 1...2 { b.ok(.object(blur.merging(["called": "Second", "settings": ["radius": ["from": 9, "to": 1]]]) { $1 })) }
        #expect(try b.clip("c4").effects.map { $0.params["radius"]?.keys.map { $0.v.number ?? -1 } } == [[0, 40], [9, 1]])
        // (Without a name it is how much of it; the times of an effect itself are none of its values.)
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "settings": ["from": 0, "to": 60, "duration": 1]])
        #expect(try b.clip("c1").effects[1].params["amount"]?.keys.map { [$0.t, $0.v.number ?? -1] } == [[0, 0], [1, 60]])
        b.ok(["op": "add_effect", "clip": "c3", "effect": "vhs", "from": 0.5, "to": 1])
        #expect(try b.clip("c3").effects.isEmpty && b.comp.clips.contains { $0.kind == .adjustment && $0.effects.first?.params.isEmpty == true })
        b.no(["op": "set_effect", "clip": "c1", "effect": "vhs", "settings": ["noise": ["from": 0, "to": "loud"]]], "is a number from 0 to 100%, not “loud”")
    }

    /// What an effect does moves in `set` as what the clip has itself does, and no effect is left behind for words that none of its settings is called.
    @Test func whatAnEffectDoesMovesInSet() throws {
        let b = try Bench.full()
        for (word, type, id, to) in [("contrast", "colorAdjust", "contrast", 50), ("blur", "gaussianBlur", "radius", 20), ("temperature", "colorAdjust", "temperature", 30), ("glow", "glow", "amount", 80)] as [(String, String, String, Double)] {
            for inBatch in [false, true] {
                let call: JSON = ["op": "set", "clip": "c2", "set": .object([word: ["from": 0, "to": .number(to)]])], r = b.ok(inBatch ? ["op": "batch", "steps": [call]] : call), on = b.k("c2").effects
                #expect(on.map(\.type) == [type] && on.last?.params[id]?.keys.map(\.v.number) == [0, to] && !r.all.contains("ignored"), "\(word): \(r.all)")
                b.ok(["op": "undo"])
            }
        }
        b.ok(["op": "set", "clip": "c2", "set": ["scale": 110, "blur": ["from": 0, "to": 20]]])
        #expect(b.k("c2").prop("scale").value.point.x == 110 && b.k("c2").effects.last?.params["radius"]?.keys.count == 2)
        b.no(["op": "set", "clip": "c4", "set": ["scale": 120, "glow": ["wideness": 3]]], "“wideness”")
        #expect(b.k("c4").effects.isEmpty && b.k("c4").prop("scale").value.point.x == 100)
    }

    /// What stands beside the name goes along to the command that such a thing is for.
    @Test func whatStandsBesideTheEffect() throws {
        for op in ["add_effect", "set_effect"] {
            let b = try Bench.colors()
            for (args, words) in [(["clip": "c1", "effect": "fade out", "duration": 1], "leaves with Fade Out (its last 1 s)"), (["clip": "c6", "effect": "fade", "direction": "out"], "leaves with Fade Out"), (["clip": "c2", "effect": "crossfade", "duration": 1.2], "Cross Dissolve (1.2 s)"),
                                  (["clip": "c4", "effect": "wipe", "preset": "Down", "softness": 20], "“Down”, softness 20 px"), (["clip": "c3", "effect": "Golden Reel", "strength": 40], "“Golden Reel” at 40%"),
                                  (["clip": "c5", "effect": "flip", "direction": "vertical"], "scale.y is -100%"), (["clip": "c5", "effect": "horizontal flip"], "scale.x is -100%"),
                                  (["clip": "c5", "effect": "fade", "settings": ["type": "out", "duration": 1]], "leaves with Fade Out (its last 1 s)"), (["clip": "c5", "effect": "fade", "settings": ["fade_in": 0.4, "fade_out": 0.4]], "Fade In (its first 0.4 s), leaves with Fade Out (its last 0.4 s)"),
                                  (["clip": "c5", "effect": "fade", "in": 0.5, "out": 1], "Fade In (its first 0.5 s).\n2. apply_motion: c5 “Solid”: leaves with Fade Out (its last 1 s)"), (["clip": "c5", "effect": "fade", "settings": ["in": true, "out": false]], "arrives with Fade In (its first 0.5 s)."),
                                  (["clip": "c1", "effect": "slide out", "direction": "right"], "leaves with Slide to Right"), (["clip": "c1", "effect": "slide in", "settings": ["from": "bottom"]], "arrives with Slide from Bottom"), (["clip": "c5", "effect": "fade out", "to": "black"], "Dip to Color (1 s")] as [([String: JSON], String)] {
                let r = b.ok(.object(args.merging(["op": .string(op)]) { a, _ in a }))
                #expect(r.message.contains(words), "\(op) \(args): \(r.all)")
                // (Told by the words that came, where the way beside them makes it another one.)
                if args["effect"] == "slide out" { #expect(r.warnings.contains("“slide out” is a motion, so apply_motion was used."), "\(r.all)") }
            }
        }
    }

    /// {"effect": "wipe"} for a cut that has one changes that wipe, and what isn't said stays.
    @Test func aTransitionAsAnEffect() throws {
        let b = try Bench.colors(), was = Transition(type: "wipe", duration: 0.8, align: .start, ease: "linear", params: ["angle": Prop(90), "softness": Prop(60)])
        b.ok(["op": "add_transition", "clip": "c2", "transition": "wipe", "preset": "Down", "duration": 0.8, "ease": "linear", "align": "start"])
        #expect(b.k("c2").transitionIn == was)
        func set(_ more: [String: JSON], _ change: (inout Transition) -> Void) { var t = was; change(&t); let r = b.ok(.object(more.merging(["op": "set_effect", "clip": "c2", "effect": "wipe"]) { a, _ in a })); #expect(b.k("c2").transitionIn == t, "\(more): \(r.all)"); b.ok(["op": "undo"]) }
        let r = b.ok(["op": "set_effect", "clip": "c2", "effect": "wipe", "preset": "more softness"]), more = b.k("c2").transitionIn
        #expect(more?.params["softness"]?.value.number ?? 0 > 60 && more?.params["angle"] == Prop(90) && more?.duration == 0.8, "\(r.all)")
        b.ok(["op": "undo"])
        set(["settings": ["softness": 20, "duration": 0.5]]) { $0.params["softness"] = Prop(20); $0.duration = 0.5 }
        // (By the clip before the cut, too.)
        set(["clip": "c1", "ease": "easeOut"]) { $0.ease = "easeOut" }
        b.no(["op": "set_effect", "clip": "c2", "effect": "wipe", "preset": "Blue Moon"], "Nothing was changed: “Wipe” has no preset “Blue Moon”. Presets: ", "Down")
        b.no(["op": "set_effect", "clip": "c2", "effect": "wipe", "enabled": false], #""clip": "c2", "transition": "wipe"}"#)
        #expect(b.k("c2").transitionIn == was)
        // A “dissolve” is the one at the cut where there is one, and a movement elsewhere.
        b.ok(["op": "add_transition", "clip": "c4", "transition": "dissolve"]); b.ok(["op": "set_effect", "clip": "c4", "effect": "dissolve", "duration": 0.4]); b.ok(["op": "set_effect", "clip": "c6", "effect": "dissolve", "duration": 0.4])
        #expect(b.k("c4").transitionIn?.duration == 0.4 && b.k("c4").prop("opacity").keys.isEmpty && b.k("c6").prop("opacity").keys.map(\.t) == [0, 0.4])
        b.ok(["op": "remove_effect", "clip": "c3", "effect": "dissolve"])
        #expect(b.k("c4").transitionIn == nil)
        // An effect of that name is switched off, whatever is at the cut.
        b.ok(["op": "add_transition", "clip": "c5", "transition": "glitch"]); b.ok(["op": "add_effect", "clip": "c5", "effect": "glitch"]); b.ok(["op": "set_effect", "clip": "c5", "effect": "glitch", "enabled": false])
        #expect(b.k("c5").effects.map(\.enabled) == [false] && b.k("c5").transitionIn != nil)
    }

    /// true is no 1%, and “2x” is no 200% where that isn't twice of what it was.
    @Test func onOffAndTimes() throws {
        let b = try Bench.colors(), id = JSON.string(b.ok(["op": "add_effect", "clip": "c1", "effect": "vhs", "settings": ["noise": 30]]).data["effect"]?.text ?? "")
        for (say, v) in [(true, 40), ("on", 40), (false, 0), ("off", 0), ("0.5x", 15), ("2x", 60), (1, 1), ("1", 1)] as [(JSON, Double)] {
            let r = b.ok(["op": "set_effect", "clip": "c1", "effect": id, "settings": ["noise": say]])
            #expect((b.k("c1").effects[0].params["noise"]?.value.number ?? 40) == v && (v == 1 || r.warnings.contains { $0.contains("was read as") }), "\(say): \(r.all)")
            b.ok(["op": "undo"])
        }
        // Of the thing itself it is a share.
        b.ok(["op": "set_effect", "clip": "c1", "effect": id, "settings": ["mix": 80]]); b.ok(["op": "set_effect", "clip": "c1", "effect": id, "settings": ["mix": "0.5x"]])
        #expect(b.k("c1").effects[0].params["mix"]?.value.number == 50)
        // Nothing is usual where nothing changes.
        b.no(["op": "add_effect", "clip": "c2", "effect": "colorAdjust", "settings": ["saturation": true]], "is a number from -100 to 200%")
    }

    /// c1 has VHS (its id comes back) and Glow, c2 has CRT.
    private func withEffects() throws -> (b: Bench, vhs: ID, glow: ID, crt: ID) {
        let b = try Bench.colors()
        func add(_ clip: ID, _ name: String) -> ID { b.ok(["op": "add_effect", "clip": .string(clip), "effect": .string(name)]).data["effect"]?.text ?? "" }
        return (b, add("c1", "vhs"), add("c1", "glow"), add("c2", "crt"))
    }

    /// The id of an effect says which one is meant wherever it stands, and nothing else on the clip is touched.
    @Test func theIdOfAnEffectCounts() throws {
        let (b, vhs, glow, crt) = try withEffects(), e = JSON.string(vhs)
        func types(_ id: ID) throws -> [String] { try b.clip(id).effects.map(\.type) }
        for (n, j) in ([["clip": e], ["clip": "c1", "id": e], ["effect": e], ["clip": "c1", "id": e, "effect": "vhs"], ["clip": "c1", "settings": ["id": e]]] as [[String: JSON]]).enumerated() {
            b.ok(.object(j.merging(["op": "set_effect", "noise": .number(Double(50 + n))]) { a, _ in a }))
            #expect(try b.clip("c1").effects.map { $0.params["noise"]?.value.number } == [Double(50 + n), nil], "\(j)")
        }
        #expect(b.ok(["op": "set_effect", "clip": e, "enabled": false]).all.contains("\(vhs) is VHS Tape on c1 “Solid”, so that effect was taken"))
        #expect(try b.clip("c1").effects.map(\.enabled) == [false, true] && b.clip("c2").effects[0].enabled)
        // On another clip than the one that is named, or beside another name, it is refused with a call for each.
        let was = try b.project
        b.no(["op": "remove_effect", "clip": "c2", "id": e], "\(vhs) is VHS Tape on c1", "\"clip\": \"c1\", \"effect\": \"\(vhs)\"}", "\"clip\": \"c2\", \"effect\": \"\(crt)\"}")
        b.no(["op": "set_effect", "clip": "c1", "id": e, "effect": "glow", "settings": ["mix": 30]], "“effect” says “glow”", "\"effect\": \"\(vhs)\", \"settings\": {\"mix\": 30}}", "\"effect\": \"\(glow)\", \"settings\": {\"mix\": 30}}")
        b.no(["op": "remove_effect", "clip": e, "effect": "all"], "“effect” says “all”"); b.no(["op": "set_effect", "clip": "c1", "id": "e99", "enabled": false], "no effect “e99”")
        #expect(try b.project == was)
        b.ok(["op": "reorder_effects", "clip": .string(glow), "to": "first"]); b.ok(["op": "copy_effects", "from": e, "to": "c3"])
        #expect(try types("c1") == ["glow", "vhs"] && types("c3") == ["vhs"])
        b.ok(["op": "add_mask", "clip": e, "shape": "ellipse"])
        #expect(try b.clip("c1").effects.map { $0.mask != nil } == [false, true])
        b.ok(["op": "set_effect", "clip": ["\(vhs)", "\(glow)"], "settings": ["mix": 20]])
        #expect(try b.clip("c1").effects.map { $0.params["mix"]?.value.number } == [20, 20])
        // As answers write it, with its name; and two in one.
        for (n, w) in ["\(vhs) VHS Tape", "VHS Tape (\(vhs))", "effect \(vhs)"].enumerated() { b.ok(["op": "set_effect", "clip": "c1", "effect": .string(w), "settings": ["mix": .number(Double(30 + n))]]); #expect(try b.clip("c1").effects.map { $0.params["mix"]?.value.number } == [20, Double(30 + n)], "\(w)") }
        b.no(["op": "remove_effect", "clip": "c1", "effect": "\(vhs) Glow"], "has no effect “\(vhs) Glow”")
        for (n, w) in ["vhs and glow", "\(vhs) & \(glow)"].enumerated() { b.ok(["op": "set_effect", "clip": "c1", "effect": .string(w), "settings": ["mix": .number(Double(40 + n))]]); #expect(try b.clip("c1").effects.map { $0.params["mix"]?.value.number } == [Double(40 + n), Double(40 + n)], "\(w)") }
        // (The mask stays behind, and that is told.)
        #expect(b.ok(["op": "copy_effects", "from": "c1", "to": "c4", "effect": "vhs and glow"]).warnings.contains { $0.hasPrefix("VHS Tape works only inside a mask on c1. A mask isn't copied, so on c4") })
        b.ok(["op": "add_effect", "clip": "c4", "effect": "blackWhite"])
        #expect(b.ok(["op": "remove_effect", "clip": "c4", "effect": "black and white and glow and vhs"]).message.contains("Black & White, Glow, VHS Tape removed") && b.k("c4").effects.isEmpty)
        b.ok(["op": "batch", "ops": [["op": "set_effect", "clip": e, "enabled": true], ["op": "remove_effect", "clip": "c1", "id": .string(glow)]]])
        #expect(try types("c1") == ["vhs"] && b.clip("c1").effects[0].enabled && types("c2") == ["crt"])
    }

    /// What is named and isn't there is never replaced by what is.
    @Test func whatIsNamedElsewhere() throws {
        let (b, vhs, _, crt) = try withEffects(), was = try b.project
        for (n, v) in ["look": "Golden Reel", "motion": "fade in", "generator": "snow", "fx": "glow"] as [String: JSON] { b.no(["op": "remove_effect", "clip": "c2", .init(stringLiteral: n): v], "c2 “Solid” has no effect", "\(crt) CRT Screen") }
        b.no(["op": "remove_effect", "clip": "c2", "settings": ["mix": 20]], "\"effect\": \"\(crt)\"}"); b.no(["op": "remove_effect", "clip": "c1", "settings": ["effect": "vhs"]], "Glow. Say which with “effect”, or \"all\"."); b.no(["op": "set_effect", "clip": "c1", "motion": "fade in", "enabled": false], "no effect “fade in”")
        #expect(try b.project == was)
        b.ok(["op": "set_effect", "clip": "c1", "look": "vhs", "enabled": false]); b.ok(["op": "remove_effect", "clip": "c2", "look": "crt"])
        #expect(try b.clip("c1").effects.map(\.enabled) == [false, true] && b.clip("c2").effects.isEmpty)
        b.ok(["op": "set_effect", "clip": "c2", "look": "Golden Reel"])
        #expect(try b.clip("c2").effects.map(\.type) == ["chimeraFX"])
        b.ok(["op": "add_transition", "clip": "c3", "transition": "crossfade"]); b.ok(["op": "remove_effect", "clip": "c3", "effect": "crossfade"])
        #expect(try b.clip("c3").transitionIn == nil && b.clip("c2").transitionOut == nil && b.clip("c1").effects[0].id == vhs)
        b.ok(["op": "add_effect", "clip": "c3", "effect": "zoom", "settings": ["scale": 130]]); b.no(["op": "remove_effect", "clip": "c3", "effect": "zoom"], "\"clip\": \"c3\", \"set\": {\"scale\": 100}}")
    }

    /// "vhs.mix" is the mix of the VHS, and a setting that only one effect of the clip has is about that one.
    @Test func settingsFindTheirEffect() throws {
        let (b, vhs, glow, _) = try withEffects()
        func now(_ n: String) throws -> [Double?] { try b.clip("c1").effects.map { $0.params[n]?.value.number } }
        for (n, j) in ([["vhs.mix": 10], ["\(vhs).mix": 11], ["vhs": ["mix": 12]]] as [JSON]).enumerated() { b.ok(["op": "set_effect", "clip": "c1", "settings": j]); #expect(try now("mix") == [Double(n + 10), nil]) }
        // The name of a setting beside its value, and lists and texts of them.
        for (n, j) in ([["setting": "noise", "value": 31], ["settings": ["name": "noise", "value": 32]], ["settings": [["name": "noise", "value": 33]]], ["settings": "noise: 34, wear=40"], ["property": "vhs.noise", "to": 35]] as [JSON]).enumerated() { b.ok(.object((j.object ?? [:]).merging(["op": "set_effect", "clip": "c1", "effect": n == 4 ? .null : "vhs"]) { a, _ in a })); #expect(try now("noise") == [Double(n + 31), nil], "\(j)") }
        b.ok(["op": "set_effect", "clip": "c1", "effect": "vhs.mix", "value": 14]); b.ok(["op": "set_effect", "clip": "c1", "settings": ["vhs.noise": 15, "glow.mix": 16]])
        #expect(try now("mix") == [14, 16] && now("noise") == [15, nil])
        // Given twice, one of them counts, always the same one, and it is told.
        for (op, clip) in [("set_effect", "c1"), ("add_effect", b.ok(["op": "add_solid", "color": "navy", "duration": 1]).clip)] {
            let r = b.ok(["op": .string(op), "clip": .string(clip), "effect": "vhs", "settings": ["vhs": 80, "wear": 24]])
            #expect(try r.all.contains("“wear” was given twice, so 24 was taken and 80 was left out.") && b.clip(clip).effects.first?.params["wear"]?.value.number == 24, "\(r.all)")
        }
        b.no(["op": "set_effect", "clip": "c1", "effect": "glow", "settings": ["vhs.mix": 85]], "“effect” says “glow”", "\"effect\": \"vhs\", \"settings\": {\"mix\": 85}}", "\"effect\": \"glow\", \"settings\": {\"mix\": 85}}")
        let only = b.no(["op": "set_effect", "clip": "c1", "effect": "glow", "settings": ["vhs.noise": 85]], "For vhs: set_effect {").message
        #expect(!only.contains("For glow"), "\(only)")
        // Settings for both, and what stands beside the name is about that one.
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "preset": "Tight", "settings": ["amount": 21, "vhs.wear": 22]])
        #expect(try now("amount") == [nil, 21] && now("radius") == [nil, 12] && now("wear") == [22, nil])
        let none = b.no(["op": "set_effect", "clip": "c1", "effect": "glow", "preset": "Blorp", "settings": ["vhs.wear": 23]], "has no preset “Blorp”")
        #expect(try now("wear") == [22, nil] && !["tep ", "batch", "was set"].contains(where: none.all.contains), "\(none.all)")
        // Without a name: the last one, unless it hasn't got it.
        b.ok(["op": "set_effect", "clip": "c1", "mix": 17]); #expect(b.ok(["op": "set_effect", "clip": "c1", "settings": ["noise": 90]]).all.contains("“noise” is a setting of VHS Tape (\(vhs)), so that effect was taken"))
        #expect(try now("mix") == [14, 17] && now("noise") == [90, nil])
        b.ok(["op": "set_effect", "clip": "c1", "preset": "Clean Playback"]); #expect(try now("tracking") == [0, nil])
        b.no(["op": "set_effect", "clip": "c1", "settings": ["brightness": 20]], "no effect on c1 “Solid” has a setting “brightness”", "\(vhs) VHS Tape has: ", "\(glow) Glow has: ")
        b.ok(["op": "add_effect", "clip": "c1", "effect": "sharpen"]); b.ok(["op": "add_effect", "clip": "c1", "effect": "blackWhite"])
        b.no(["op": "set_effect", "clip": "c1", "settings": ["radius": 9]], "“radius” is a setting of 2 effects on c1 “Solid”", "\"effect\": \"\(glow)\", \"settings\": {\"radius\": 9}}")
        b.ok(["op": "set_effect", "clip": "c2", "settings": ["vignette.amount": 60]]); #expect(try b.clip("c2").effects.map(\.type) == ["crt", "vignette"])
        b.ok(["op": "set_effect", "clip": "c2", "settings": ["sepia.mix": 70]]); #expect(try b.clip("c2").effects.map { $0.params["mix"]?.value.number } == [nil, nil, 70])
        // The same for a new one, also where the name stands only there.
        for (n, j) in ([["effect": "vhs, sharpen", "settings": ["vhs.mix": 30, "sharpen.amount": 20]], ["settings": ["vhs": ["mix": 30], "sharpen": ["amount": 20]]], ["vhs.mix": 30, "sharpen.amount": 20]] as [[String: JSON]]).enumerated() {
            b.ok(.object(j.merging(["op": "add_effect", "clip": .string("c\(n + 3)")]) { a, _ in a }))
            #expect(try b.clip("c\(n + 3)").effects.sorted { $0.type > $1.type }.map { $0.params.mapValues(\.value.number) } == [["mix": 30], ["amount": 20]], "\(j)")
        }
        b.no(["op": "add_effect", "clip": "c1", "effect": "crt", "settings": ["vhs.noise": 85, "glow": 30]], "“vhs” is an effect of its own", "set_effect {\"project\": \"trip\", \"clip\": \"c1\", \"effect\": \"\(vhs)\", \"settings\": {\"noise\": 85}}", "\"effect\": \"crt\", \"settings\": {\"glow\": 30}}")
        b.ok(["op": "add_effect", "clip": "c6", "settings": ["effect": "glow", "mix": 30]]); b.ok(["op": "add_effect", "clip": "c6", "look": "vignette"])
        #expect(try b.clip("c6").effects.map(\.type) == ["glow", "vignette"])
    }

    @Test func presetsAndIdsOfEffects() throws {
        let b = try Bench.colors(), e = b.ok(["op": "add_effect", "clip": "c1", "effect": "vhs", "preset": "default", "tracking": 90]).data["effect"]?.text ?? ""
        b.ok(["op": "set_effect", "clip": "c1", "effect": "vhs", "preset": "default"])
        #expect(try b.clip("c1").effects.map(\.params) == [[:]])
        let m = b.no(["op": "add_effect", "clip": "all", "effect": .string(e)]).message
        #expect(m.contains("\(e) is the VHS Tape that c1") && m.contains("set_effect {"), "\(m)")
        // Nothing to set, or a preset where there are none: the effect or the transition is still what was meant.
        b.ok(["op": "set_effect", "clip": "c2", "effect": "vhs"]); b.ok(["op": "set_effect", "clip": "all", "effect": "crossfade"])
        #expect(try b.k("c2").effects.map(\.type) == ["vhs"] && b.comp.clips.filter { $0.transitionIn?.type == "crossfade" }.count == 4)
        #expect(b.ok(["op": "add_effect", "clip": "c3", "effect": "crossfade", "preset": "smooth"]).warnings.contains { $0.contains("has no presets") })
        // “Subtle” is how much of a look, wherever it stands, and the usual one is all of it.
        for (j, much) in [(["op": "add_effect", "effect": "Golden Reel", "preset": "subtle"], 60), (["op": "set_effect", "effect": "Golden Reel", "preset": "default"], 100), (["op": "set_effect", "effect": "Golden Reel (subtle)"], 60), (["op": "apply_look", "look": "Golden Reel (very subtle)"], 30), (["op": "set_effect", "effect": "Golden Reel", "preset": "subtle"], 60)] as [([String: JSON], Double)] {
            let r = b.ok(.object(j.merging(["clip": "c4"]) { $1 })), e = b.k("c4").effects
            #expect(e.count == 1 && e.first.flatMap(Show.look) == "Golden Reel" && (e.first?.params["strength"]?.value.number ?? 100) == much && !r.all.contains("ignored"), "\(j): \(r.all)")
        }
        let oval = b.ok(["op": "add_mask", "clip": "c3", "shape": "ellipse"]).data["mask"] ?? .null, subtle: JSON = ["type": "Silver", "preset": "subtle"]
        for j in [["op": "add_effect", "clip": "c3", "effect": subtle, "mask": oval], ["op": "add_adjustment", "at": 0, "duration": 1, "effect": subtle], ["op": "add_text", "text": "Hi", "effect": subtle]] as [JSON] {
            let r = b.ok(j)
            #expect(try b.clip(r.clip).effects.last?.params["strength"] == Prop(60), "\(r.all)")
        }
        // A preset in brackets goes on, and a mask of “none” is none.
        for j in [["op": "add_effect", "clip": "c5", "effect": "glow (golden)", "mask": "none"], ["op": "set_effect", "clip": "c5", "effect": "glow (golden)"]] as [JSON] {
            b.ok(j)
            #expect(try b.clip("c5").effects.map { $0.params["radius"] } == [Prop(80)])
            b.ok(["op": "undo"])
        }
    }

    // MARK: Words and times

    @Test func textsOfATitle() throws {
        let b = try Bench.colors()
        func says(_ title: String, _ texts: JSON) throws -> [String] {
            let r = b.ok(["op": "add_title", "title": .string(title), "texts": texts, "at": 1])
            defer { b.ok(["op": "undo"]) }
            return try r.clips.map { try b.clip($0) }.filter { $0.kind == .text }.map(\.says)
        }
        #expect(try says("Big Headline", [["Name": "CITY", "Role": "Headline"], ["Name": "NIGHT", "Role": "Headline"]]) == ["CITY NIGHT"])
        #expect(try says("Big Headline", ["Name": "Headline", "Role": "CITY NIGHT"]) == ["CITY NIGHT"])
        #expect(try says("Big Headline", [["text": "CITY NIGHT"]]) == ["CITY NIGHT"])
        #expect(try Set(says("Clean Line", ["Name": "Ada", "Role": "Name"])) == ["Ada", "Name"])
        #expect(try Set(says("Clean Line", [["text": "Ada"], ["text": "Mathematician"]])) == ["Ada", "Mathematician"])
        // A list of lines is what is asked for, and everything else that was ever sent instead is still understood.
        let ways: [JSON] = [["Ada", "Mathematician"], "Ada\nMathematician", #"Ada\nMathematician"#, "Ada | Mathematician", "Ada, Mathematician", #"["Ada", "Mathematician"]"#,
                            [["title": "Ada"], ["title": "Mathematician"]], #"[{"title": "Ada"}, {"text": "Mathematician"}]"#, [#"{"title": "Ada"}"#, #"{"title": "Mathematician"}"#], ["Name": "Ada", "Role": "Mathematician"]]
        for w in ways { #expect(try Set(says("Clean Line", w)) == ["Ada", "Mathematician"], "\(w.string())") }
        #expect(try says("Big Headline", "[LIVE]") == ["[LIVE]"])
    }

    /// Many models send every argument there is, empty where they have nothing to say. That must not become an error that speaks of something else.
    @Test func anEmptyTextIsNotGiven() throws {
        let b = try Bench.full()
        // Arguments of a command, and names that it only knows from elsewhere.
        for j: JSON in [
            ["op": "add_text", "text": "Hi", "at": 1, "clip": "", "size": "", "color": "", "animation": "", "name": "", "parent": "", "end": ""],
            ["op": "add_clip", "media": "m1", "fadeIn": "", "volume": "", "in": "", "look": "", "text": ""],
            ["op": "add_generator", "generator": "aurora", "speed": "", "settings": ["speed": "", "nonsense": ""]],
            ["op": "add_title", "texts": ["Hi"], "subtitle": "", "position": "", "clip": ""],
            ["op": "add_effect", "clip": "c1", "effect": "vhs", "settings": ["tracking": "", "bleed": 20], "from": "", "preset": "", "mask": ""],
            ["op": "add_transition", "transition": "crossfade", "at": "", "clip": "", "side": "", "settings": ["softness": ""]],
            ["op": "add_captions", "captions": [["start": 0, "end": 1, "text": "Hi"]], "srt": "", "style": "", "clip": "", "text": ""],
            ["op": "animate", "clip": "c5", "property": "scale", "from": 80, "to": 100, "keyframes": "", "ease": "", "at": "", "duration": ""],
            ["op": "apply_look", "clip": "c1", "exposure": 10, "look": "", "contrast": "", "preset": ""],
            ["op": "set", "clip": "c1", "set": ["opacity": "", "scale": 90, "fadeIn": .null, "speed": ""], "at": "", "position": ""],
            ["op": "add_mask", "clip": "c1", "shape": "ellipse", "feather": "", "points": ""], ["op": "check", "clip": "", "range": ""],
        ] {
            let r = b.ok(j)
            #expect(!r.warnings.contains { w in ["doesn't take", "had no effect", "has no setting", "no property"].contains(where: w.contains) }, "\(j.string()): \(r.warnings)")
        }
        #expect(try b.clip("c1").prop("scale").value.point == Vec2(90, 90) && b.clip("c1").prop("opacity") == Prop(.number(100)))
        // Without a clip it is the moment somebody names, or the one it takes by itself.
        #expect(b.ok(["op": "render_frame", "clip": "", "at": ""]).picture != nil)
        // Nothing is left to do then, and that is said.
        b.no(["op": "set", "clip": "c1", "set": ["opacity": ""]], "Say what to change")
        b.no(["op": "add_effect", "clip": "", "effect": "glow"], "needs “clip”")
        b.no(["op": "add_text", "text": ""], "what should it say")
    }

    /// Words and names can be taken away, and that is said with an empty text.
    @Test func anEmptyTextTakesAway() throws {
        let b = try Bench.full()
        b.ok(["op": "set", "clip": "c4", "set": ["name": "Greeting", "notes": "Short", "label": "violet", "parent": "c3"]])
        let k = try b.clip("c4")
        #expect(k.name == "Greeting" && k.notes == "Short" && k.color == "violet" && k.parent == "c3")
        b.ok(["op": "set", "clip": "c4", "text": "", "name": "", "notes": "", "label": "", "parent": ""])
        let bare = try b.clip("c4")
        #expect(bare.says == "" && bare.name == "" && bare.notes == nil && bare.color == nil && bare.parent == nil)
        b.ok(["op": "set_lane", "lane": 1, "name": "Words"])
        #expect(try b.comp.lane(1).name == "Words")
        b.ok(["op": "set_lane", "lane": 1, "name": ""])
        #expect(try b.comp.lane(1).name == nil)
        b.ok(["op": "set_effect", "clip": "c1", "effect": "glow", "called": "Shine"])
        #expect(try b.clip("c1").effects.contains { $0.name == "Shine" })
        b.ok(["op": "set_effect", "clip": "c1", "effect": "Shine", "called": ""])
        #expect(try !b.clip("c1").effects.contains { $0.name == "Shine" })
        b.ok(["op": "set_expression", "clip": "c5", "property": "rotation", "expression": "time * 10"])
        b.ok(["op": "set_expression", "clip": "c5", "property": "rotation", "expression": ""])
        #expect(try b.clip("c5").prop("rotation").expression == nil)
        // The title of a drawn window is a setting that can be empty.
        b.ok(["op": "add_effect", "clip": "c5", "effect": "digicam", "settings": ["date": ""]])
        #expect(try b.clip("c5").effects.first { $0.type == "digicam" }?.params["date"]?.value.text == "")
    }

    /// An empty project is none: the call goes on with the one it was about, as if nothing had been said.
    @Test func anEmptyProjectIsNotGiven() throws {
        let b = try Bench.full(), t = Talk(b)
        _ = t.call("create_project", ["name": "Other"])
        let r = t.call("add_solid", ["project": "", "color": "red", "duration": 2])
        #expect(!r.bad && r.parts.contains { $0["text"]?.text?.contains("Without “project” it goes on with “other”") ?? false }, "\(r.parts)")
        #expect(try b.store.load("other").mainComp.clips.count == 1)
        b.ok(["op": "batch", "project": "other", "ops": [["op": "add_solid", "project": "", "color": "blue", "duration": 2], ["op": "add_text", "projectId": "", "text": "Hi", "at": 0]]])
        #expect(try b.store.load("other").mainComp.clips.count == 3)
    }

    @Test func timesThatBelongTogether() throws {
        let b = try Bench.colors()
        let k = b.ok(["op": "add_text", "text": "Later", "at": 3, "duration": 3]).clip
        func keys() throws -> [Double] { try b.clip(k).prop("opacity").keys.map(\.t) }
        #expect(b.ok(["op": "animate", "clip": .string(k), "property": "opacity", "from": 0, "to": 100, "start": 3, "end": 6]).warnings.count == 1)
        #expect(try keys() == [0, 3])
        b.ok(["op": "animate", "clip": .string(k), "property": "scale", "keyframes": [["time": 3, "value": 0], ["time": 4, "value": 100], ["time": 5.5, "value": 0]]])
        #expect(try b.clip(k).prop("scale").keys.map(\.t) == [0, 1, 2.5])
        // Both ways are possible: then the clip's own time it is.
        b.ok(["op": "animate", "clip": "c2", "property": "opacity", "from": 0, "to": 100, "start": 0.5, "end": 2])
        #expect(try b.clip("c2").prop("opacity").keys.map(\.t) == [0.5, 2])
        #expect(b.no(["op": "freeze_frame", "clip": "c1", "at": 1, "duration": "50%"]).message.contains("only videos"))
        #expect(b.no(["op": "delete_range", "from": 10, "to": "end"]).message.contains("ends at 0:10.00"))
        #expect(b.no(["op": "add_clip", "media": "c6"]).message.contains("is on the timeline already"))
    }

    // MARK: Pictures and sound

    @Test func theLongWayToAMontage() throws {
        let b = try Bench.trip(), files: [JSON] = [.string(Material.beach.path), .string(Material.street.path), .string(Material.song.path)]
        b.ok(["op": "import_media", "files": .array(files)])
        for f in files { b.ok(["op": "add_clip", "media": f, "lane": 0]) }
        #expect(try b.comp.clips.first { $0.kind == .audio }?.lane == -1 && b.comp.clips.filter { $0.lane == 0 }.count == 2)
        let r = b.ok(["op": "cut_to_beat", "duration": 8, "beats": 4, "look": "crossfade"]), c = try b.comp
        #expect(c.duration < 8.2 && c.clips.filter { $0.kind == .audio }.count == 1 && r.warnings.contains { $0.contains("took their place") }, "\(r.all)")
        #expect(c.clips.contains { $0.transitionIn?.type == "crossfade" } && !c.clips.contains { $0.kind == .adjustment })
        // Once more takes the place of the first try; the title over it stays.
        let title = b.ok(["op": "add_title", "texts": "Rome"]).clip, again = b.ok(["op": "cut_to_beat", "duration": 6]), d = try b.comp
        #expect(d.duration < 6.2 && d.clip(title) != nil && d.clips.filter { $0.kind == .audio }.count == 1 && again.warnings.contains { $0.contains("took their place") }, "\(again.all)")
        // What somebody worked on stays, and whether all of it is to be seen twice is asked.
        b.ok(["op": "add_effect", "clip": .string(Timeline.lane(0, of: d)[0].id), "effect": "vhs"])
        b.no(["op": "cut_to_beat", "duration": 8], "would be seen twice")
        #expect(b.ok(["op": "cut_to_beat", "duration": 8, "replace": false]).warnings.contains { $0.contains("comes after them") })
    }

    /// Whole videos under a song that was cut to their length were never edited. A transition can say how often it comes.
    @Test func uncutVideosAndAShortSong() throws {
        let b = try Bench.trip()
        for m in [Material.beach, Material.street] { b.ok(["op": "add_clip", "media": .string(m.path)]) }
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end", "volume": 60])
        b.ok(["op": "cut_to_beat", "duration": 8, "every": 2, "transition": "glitch at every second cut"])
        let main = try Timeline.lane(0, of: b.comp), joined = main.indices.filter { main[$0].transitionIn != nil }
        #expect(try b.comp.duration < 8.2 && joined == main.indices.filter { $0 > 0 && $0 % 2 == 0 }, "\(joined)")
        // Said beside it, as a number or in words. "every" is a word for both, and was sent for the wrong one: the beats have a name of their own.
        for (every, n) in [(2, 2), ("3", 3), ("every second cut", 2), ("other", 2), ("all", 1)] as [(JSON, Int)] {
            let r = b.ok(["op": "cut_to_beat", "duration": 8, "beats": 2, "transition": "glitch", "transition_every": every]), row = try Timeline.lane(0, of: b.comp)
            #expect(row.indices.filter { row[$0].transitionIn != nil } == row.indices.filter { $0 > 0 && $0 % n == 0 } && r.warnings.allSatisfy { !$0.contains("transition_every") }, "\(every.string()): \(r.all)")
        }
        #expect(b.ok(["op": "cut_to_beat", "duration": 8, "beats": 2, "transition_every": 2]).warnings.contains { $0.contains("there is none") })
        b.no(["op": "cut_to_beat", "duration": 8, "transition": "glitch", "transition_every": "sometimes"], "“transition_every” is a number")
    }

    /// "to" is a time, and for others the place of the file.
    @Test func whereTheFileGoes() throws {
        let b = try Bench.trip(width: 160, height: 90), u = b.folder.appendingPathComponent("a b.mp4")
        b.ok(["op": "add_solid", "color": "teal", "duration": 1])
        b.ok(["op": "export_video", "to": .string(u.path), "quality": "small"])
        #expect(FileManager.default.fileExists(atPath: u.path))
    }

    /// Clips that are named to be cut are cut, with what they had behind them, and still fill the frame.
    @Test func clipsBecomeAMontage() throws {
        let b = try Bench.trip(width: 360, height: 640)
        let ids = [Material.beach, Material.sunset].map { b.ok(["op": "add_clip", "media": .string($0.path), "duration": 2]).clip }
        b.ok(["op": "fit_media"])
        b.ok(["op": "cut_to_beat", "media": .list(ids), "music": .string(Material.song.path), "duration": 4])
        #expect(try b.comp.clips.allSatisfy { !ids.contains($0.id) } && b.comp.duration < 4.2)
        b.ok(["op": "cut_to_beat", "duration": 4, "fit": "cover"])
        #expect(try Timeline.lane(0, of: b.comp).allSatisfy { $0.fit == .fill && !$0.blursBars } && Set(b.comp.clips.map(\.lane)) == [0, -1])
        b.ok(["op": "cut_to_beat", "duration": 5])
        #expect(try Timeline.lane(0, of: b.comp).allSatisfy { $0.fit == .fill })
    }

    @Test func oneSoundAtATime() throws {
        let b = try Bench.trip(), song = JSON.string(Material.song.path)
        b.ok(["op": "add_solid", "color": "teal", "duration": 8])
        let one = b.ok(["op": "add_clip", "media": song, "end": "end"]).clip
        // The same once more is there already. With other settings it is a second one.
        #expect(try b.ok(["op": "add_clip", "media": song, "end": "end"]).message.hasPrefix("Nothing was added: \(one) “song” is there already") && b.comp.clips.count == 2)
        let r = b.ok(["op": "add_clip", "media": song, "end": "end", "fadeOut": 2]), fix = "delete_clips {\"clip\": \"c2\"}"
        #expect(r.warnings.contains { $0.contains("heard twice") } && b.ok(["op": "check"]).message.contains("are the same sound at the same time"), "\(r.all)")
        #expect(r.warnings.contains { $0.contains(fix) } || r.warnings.contains { $0.contains("delete_clips {") })
        #expect(try b.ok(["op": "add_clip", "media": song, "end": "end", "fadeOut": 2]).message.hasPrefix("Nothing was added: \(r.clip) ") && b.comp.clips.count == 3)
        // A piece laid over the end of the first makes a song longer.
        let c = try Bench.trip()
        c.ok(["op": "add_solid", "color": "teal", "duration": 30])
        c.ok(["op": "add_clip", "media": song, "at": 0]); let l = c.ok(["op": "add_clip", "media": song, "at": 22, "duration": 8, "how": "over"])
        #expect(!l.warnings.contains { $0.contains("heard twice") }, "\(l.all)")
    }

    /// The beats of the song that is there count without being marked first.
    @Test func beatsNeedNoMarkers() throws {
        let b = try Bench.colors()
        #expect(b.no(["op": "add_text", "text": "Hey", "at": "beat 5"]).message.contains("no music with a clear beat"))
        b.ok(["op": "import_media", "files": .string(Material.song.path)])
        #expect(b.no(["op": "add_text", "text": "Hey", "at": "beat 5"]).message.contains("isn't on it yet: add_clip {"))
        b.ok(["op": "add_clip", "media": "song", "end": "end"])
        let k = b.ok(["op": "add_text", "text": "Hey", "at": "beat 5", "duration": 1]).clip
        #expect(try abs(b.clip(k).start - 2) < 0.05 && b.comp.markers.isEmpty)
        // Who only looks hears it as well.
        #expect(b.ok(["op": "read_project", "from": "beat 5", "to": "beat 6"]).message.contains("“Hey”"))
        b.ok(["op": "analyze_media", "media": "song", "find": "markers"])
        #expect(try b.comp.markers.count > 15)
    }

    // MARK: Pictures that are saved

    @Test func nothingIsWrittenOverAVideo() throws {
        let b = try Bench.colors(), film = b.folder.appendingPathComponent("trip.mp4"), own = b.folder.appendingPathComponent("own.png")
        try Data("a video".utf8).write(to: film)
        try FileManager.default.copyItem(at: Material.wall, to: own)
        let r = b.ok(["op": "render_frame", "file": .string(film.path), "width": 320])
        #expect(r.warnings.contains { $0.contains("Nothing was written") } && r.picture != nil, "\(r.all)")
        #expect(try Data(contentsOf: film) == Data("a video".utf8))
        b.ok(["op": "add_clip", "media": .string(own.path)])
        let was = try Data(contentsOf: own)
        #expect(b.ok(["op": "render_frame", "file": .string(own.path)]).all.contains("There already is a “own.png”, so this one is “own 2.png”."))
        #expect(try Data(contentsOf: own) == was)
    }

    @Test func framesThatAreFull() throws {
        let b = try Bench.trip()
        let k = b.ok(["op": "add_clip", "media": .string(Material.street.path)]).clip
        b.ok(["op": "fit_media", "style": "crop"])
        #expect(b.ok(["op": "fit_media", "style": "crop"]).message.contains("Nothing to do"))
        // Another wish: all of it shows again, with a copy behind it.
        b.ok(["op": "fit_media", "clip": .string(k), "style": "blur"])
        #expect(try b.clip(k).fit == .fit && b.clip(k).blursBars && b.comp.clips.count == 1)
        // One more way to fit, for those who only know “set”.
        #expect(b.ok(["op": "set", "clip": .string(k), "fit": "fill"]).message.contains("fit blur → fill"))
        #expect(try b.clip(k).fit == .fill && !b.clip(k).blursBars)
        b.ok(["op": "set", "clip": .string(k), "fit": "blur"])
        #expect(try b.clip(k).fit == .fit && b.clip(k).blursBars)
        #expect(b.no(["op": "set", "clip": .string(k), "fit": "tight"]).message.contains("none or blur"))
        // The next one of another shape is like those that are there.
        let r = b.ok(["op": "add_clip", "media": .string(Material.street.path)])
        #expect(try b.clip(r.clip).blursBars && r.warnings.contains { $0.contains("“fit”: “blur”") }, "\(r.warnings)")
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(Material.street.path), "fit": "fit"]).clip).blursBars == false)
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(Material.street.path), "fit": "blur"]).clip).blursBars)
    }

    /// Answers for what was meant differently: everything a second time, one keyframe alone, more seconds than a file has.
    @Test func answersThatHelpOn() throws {
        let b = try Bench.trip()
        for u in [Material.beach, Material.street] { b.ok(["op": "import_media", "files": [.string(u.path)]]) }
        b.ok(["op": "add_clip", "media": "beach"])
        // Only what isn't there yet, and then nothing more.
        let rest = b.ok(["op": "add_clip", "media": "all"])
        #expect(try b.comp.clips.map(\.name) == ["beach", "street"] && rest.warnings.contains { $0.contains("on the timeline already") }, "\(rest.warnings)")
        #expect(b.ok(["op": "concat", "clips": "all"]).message.contains("Nothing to add"))
        #expect(try b.comp.clips.count == 2)
        let one = b.ok(["op": "animate", "clip": "beach", "property": "opacity", "keyframes": [["time": 1, "value": 0]]])
        #expect(one.message.contains("opacity 0% at 0:01.00") && !one.message.contains("→") && one.warnings.contains { $0.contains("moves nothing") }, "\(one.message)")
        // Set one after the other in a batch, nothing is missing at its end.
        func batch(_ times: Double...) -> [String] { b.run(["op": "batch", "ops": .array(times.map { ["op": "add_keyframe", "clip": "street", "property": "scale", "time": .number($0), "value": .number(100 + $0 * 20)] })]).warnings }
        #expect(batch(0).contains { $0.contains("moves nothing") })
        #expect(batch(0, 1).isEmpty)
        // The same effect on several clips is named once, with its preset.
        #expect(b.ok(["op": "add_effect", "clip": "all", "effect": "vhs", "settings": ["amount": 40]]).message.hasPrefix("Added VHS Tape with wear 40% to c"))
        let m = try #require(try b.project.media.first { $0.name == "beach" }), long = b.ok(["op": "add_clip", "media": "beach", "duration": .number(m.duration * 1.5)])
        #expect(long.warnings.contains { $0.contains("“speed”: 0.66") }, "\(long.warnings)")
    }

    /// Everything on a clip looks like a property of it to somebody who only knows “set”. (Heard from a small local model.)
    @Test func setLeadsToTheOtherCommands() throws {
        let b = try Bench.trip()
        for u in [Material.beach, Material.street] { b.ok(["op": "add_clip", "media": .string(u.path)]) }
        let ids = try b.comp.clips.map(\.id), one = ids[0], two = ids[1]
        let tape = b.ok(["op": "set", "clip": .string(two), "set": ["effect": "VHS", "preset": "Tracking Trouble", "settings": ["wear": 80]]])
        #expect(try b.clip(two).effects.map(\.type) == ["vhs"] && tape.warnings.contains { $0.contains("isn't a property") }, "\(tape.message) \(tape.warnings)")
        #expect(try b.clip(two).effects.first?.params["wear"]?.value.number == 80)
        // What is one stays one.
        b.ok(["op": "set", "clip": .string(one), "scale": 120, "effect": "glow", "strength": 70, "transition": "crossfade", "duration": 0.5])
        let k = try b.clip(one), to = try b.clip(two)
        #expect(k.prop("scale").value.point.x == 120 && k.effects.first?.type == "glow" && k.effects.first?.params["amount"]?.value.number == 70, "\(k.effects)")
        #expect((k.transitionOut ?? to.transitionIn)?.duration == 0.5 && k.duration == 6, "\(k.duration)")
        b.ok(["op": "set", "clip": .string(two), "effect": "none"])
        #expect(try b.clip(two).effects.isEmpty)
        b.ok(["op": "set", "clip": .string(one), "set": ["look": "Noir", "motion": "fade in"]])
        #expect(try b.clip(one).effects.contains { $0.type == "chimeraFX" } && b.clip(one).prop("opacity").isAnimated)
        // Beside other things "none" adds nothing and takes nothing away.
        let none = b.ok(["op": "set", "clip": .string(one), "set": ["scale": 90, "motion": "none", "effect": "none"]])
        #expect(try b.clip(one).prop("scale").value.point.x == 90 && b.clip(one).effects.count == 2, "\(none.message)")
        // The effect's own name instead of a preset.
        let own = b.ok(["op": "add_effect", "clip": .string(two), "effect": "vhs", "preset": "VHS"])
        #expect(own.warnings.contains { $0.contains("Home Recording") })
    }

    /// A start and an end are a movement, and so is a value with an ease.
    @Test func movementsAmongTheProperties() throws {
        let b = try Bench.trip()
        let k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        func scale() throws -> [(t: Double, v: Double)] { try b.clip(k).prop("scale").keys.map { ($0.t, $0.v.point.x) } }
        for set: JSON in [["ease": "easyEase", "scale": 120, "scaleEnd": 120, "scaleStart": 100], ["scale": ["from": 100, "to": 120]], ["from_scale": 100, "to_scale": 120, "easing": "easyEase"], ["ease": "easyEase", "scale": 120]] {
            b.ok(["op": "clear_animation", "clip": .string(k)]); b.ok(["op": "set", "clip": .string(k), "scale": 100])
            let r = b.ok(["op": "set", "clip": .string(k), "set": set]), l = try scale()
            #expect(l.count == 2 && l.first?.v == 100 && l.last?.v == 120 && l.last?.t ?? 0 > 5.9 && r.warnings.contains { $0.contains("animate") }, "\(set) \(l) \(r.message)")
        }
        // Alone it is for the keyframes there are, and beside something else it isn't in the way.
        b.ok(["op": "set", "clip": .string(k), "ease": "linear"])
        #expect(try b.clip(k).prop("scale").keys[0].out == .linear)
        b.ok(["op": "set", "clip": .string(k), "set": ["name": "Beach", "rotationStart": 0, "rotationEnd": 90, "duration": 2]])
        #expect(try b.clip(k).name == "Beach" && b.clip(k).prop("rotation").keys.last?.t == 2 && b.clip(k).duration == 6)
    }

    /// What is written beside a movement or inside it isn't lost: the other end, how long it takes, its ease.
    @Test func movementsKeepWhatTheyWereTold() throws {
        let b = try Bench.trip()
        let k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        func keys(_ n: String = "scale") throws -> [Double] { try b.clip(k).prop(n).keys.flatMap { [$0.t, n == "scale" ? $0.v.point.x : $0.v.number] } }
        for (call, scale, linear) in [(["set": ["scale": 120, "scaleStart": 80]], [0, 80, 6, 120], false), (["scale": 120, "scaleEnd": 80], [0, 120, 6, 80], false), (["set": ["startScale": 50]], [0, 50, 6, 100], false),
                                      (["set": ["scale": ["from": 80, "to": 120, "duration": 2, "ease": "linear"]]], [0, 80, 2, 120], true), (["set": ["scale": ["from": 80, "to": 120, "start": 1, "end": 3], "ease": "linear"]], [1, 80, 3, 120], true),
                                      (["property": "scale", "value": 120, "ease": "linear"], [0, 100, 6, 120], true), (["property": "scale", "from": 80, "to": 120], [0, 80, 6, 120], false),
                                      (["set": ["scale": ["keyframes": [["time": 1, "value": 80], ["time": 2, "value": 90]]]]], [1, 80, 2, 90], false)] as [([String: JSON], [Double], Bool)] {
            b.ok(["op": "clear_animation", "clip": .string(k)]); b.ok(["op": "set", "clip": .string(k), "scale": 100])
            let r = b.ok(.object(call.merging(["op": "set", "clip": .string(k)]) { a, _ in a }))
            #expect(try keys() == scale && (b.clip(k).prop("scale").keys.first?.out == .linear) == linear, "\(call) \(r.message)")
        }
        // Several with a time of their own, also in animate itself, and more than two values.
        for op in ["set", "animate"] {
            b.ok(["op": "clear_animation", "clip": .string(k)])
            b.ok(["op": .string(op), "clip": .string(k), "properties": ["scale": ["from": 80, "to": 120, "duration": 2], "opacity": ["from": 0, "to": 100, "duration": 1]]])
            #expect(try keys() == [0, 80, 2, 120] && keys("opacity") == [0, 0, 1, 100], "\(op)")
        }
        b.ok(["op": "clear_animation", "clip": .string(k)])
        let two = b.ok(["op": "animate", "clip": .string(k), "properties": ["scale": [100, 130, 90], "opacity": [0, 100]], "start": 1, "duration": 2])
        #expect(try keys() == [1, 100, 2, 130, 3, 90] && keys("opacity") == [1, 0, 3, 100] && !two.all.contains("no effect"), "\(two.all)")
        for (more, times) in [([:], [0, 3, 6]), (["duration": 2], [0, 1, 2]), (["start": 1, "end": 5], [1, 3, 5])] as [([String: JSON], [Double])] {
            b.ok(["op": "clear_animation", "clip": .string(k)])
            let r = b.ok(.object(more.merging(["op": "animate", "clip": .string(k), "property": "scale", "values": [100, 130, 90]]) { a, _ in a }))
            #expect(try keys() == [times[0], 100, times[1], 130, times[2], 90] && r.warnings.isEmpty, "\(r.all)")
        }
        // An effect named as the property that changes.
        b.ok(["op": "set", "clip": .string(k), "property": "effect", "value": "vhs"])
        #expect(try b.clip(k).effects.map(\.type) == ["vhs"])
    }

    /// A fade beside an opacity fades from that, and beside a new length it is at the new end.
    @Test func fadesComeLast() throws {
        let b = try Bench.trip()
        let k = b.ok(["op": "add_text", "text": "Hello", "duration": 4]).clip
        let r = b.ok(["op": "set", "clip": .string(k), "set": ["fadeOut": 0.5, "opacity": 80, "duration": 2, "scale": 100]]), l = try b.clip(k).prop("opacity").keys
        #expect(l.map { ($0.t * 10).rounded() / 10 } == [1.5, 2] && l.map(\.v.number) == [80, 0] && r.warnings.isEmpty, "\(l) \(r.warnings)")
    }

    /// The words of a title where its design is named.
    @Test func aTitleNamedLikeItsWords() throws {
        let b = try Bench.trip()
        for texts: JSON in [[["text": "Y2K DREAMS", "size": 120]], ["Y2K Dreams"], "Y2K DREAMS"] {
            let r = b.ok(["op": "add_title", "title": "Y2K DREAMS", "texts": texts, "at": 0, "duration": 5])
            #expect(r.message.contains("Clean Title") && r.message.uppercased().contains("Y2K DREAMS"), "\(texts) \(r.message)")
        }
        // Another name is a design that isn't there.
        #expect(b.no(["op": "add_title", "title": "Quarterly Synergy", "texts": ["Hello"]]).message.contains("no title"))
    }

    /// Two colors that blend, in all the ways they are written elsewhere, for letters, shapes and generated pictures.
    @Test func gradients() throws {
        let b = try Bench.trip()
        let text = b.ok(["op": "add_text", "text": "Hi", "gradient": ["#FF5FA2", "#7B5CFF"]]).clip, shape = b.ok(["op": "add_shape", "shape": "rectangle"]).clip, made = b.ok(["op": "add_generator", "generator": "gradient", "duration": 5]).clip
        #expect(try b.clip(text).prop("color").value.color.hex == "#FF5FA2" && b.clip(text).prop("fill2").value.color.hex == "#7B5CFF")
        for (v, turn) in [(["#FF0000", "#0000FF"], nil), ("#FF0000 to #0000FF", nil), (["from": "red", "to": "#0000FF", "angle": 30], 30), (["colors": ["red", "blue"], "direction": "vertical"], 90), ("linear-gradient(to right, red 0%, rgb(0, 0, 255) 100%)", 0), ("linear-gradient(135deg, red, blue)", 45),
                          (["start_color": "red", "end_color": "blue"], nil), (["red 0%", "blue 100%"], nil), (["stops": [["red", 0], ["blue", 1]], "angle": 20], 20), ("linear-gradient(0.25turn, red, blue)", 0)] as [(JSON, Double?)] {
            for (k, one, two, angle) in [(text, "color", "fill2", "fillAngle"), (shape, "fill", "fill2", "fillAngle"), (made, "color1", "color2", "angle")] {
                b.ok(["op": "set", "clip": .string(k), "set": k == made ? ["color1": "white", "color2": "white", "color3": "white", "count": 3] : ["gradient": "none", one: "white"]])
                let r = b.ok(["op": "set", "clip": .string(k), "set": v["start_color"] == nil ? ["gradient": v] : v])
                func now(_ n: String) throws -> Value? { let c = try b.clip(k); return k == made ? c.effects[0].params[n]?.value : c.prop(n).value }
                #expect(try now(one)?.color.hex == "#FF0000" && now(two)?.color.hex == "#0000FF" && (turn == nil || now(angle)?.number.rounded() == turn), "\(k) \(v) \(r.message)")
                #expect(try k != made || now("count")?.text == "2")
            }
        }
        // One with an angle is no movement, and a color too many is told.
        let turned = b.ok(["op": "set", "clip": .string(shape), "fill": ["from": "red", "to": "blue", "angle": 30]])
        #expect(try !b.clip(shape).prop("fill").isAnimated && b.clip(shape).prop("fillAngle").value.number == 30, "\(turned.message)")
        #expect(b.ok(["op": "set", "clip": .string(text), "gradient": ["color1": "red", "color2": "white", "color3": "blue"]]).warnings.contains { $0.contains("3") })
        #expect(b.ok(["op": "set", "clip": .string(made), "gradient": ["red", "white", "blue", "black", "teal"]]).warnings.contains { $0.contains("left out") })
        // A round one is round where that is possible, and its angle isn't that of the whole picture.
        b.ok(["op": "set", "clip": .string(made), "gradient": "radial-gradient(circle at center, red, blue)", "angle": 10])
        #expect(try b.clip(made).effects[0].params["shape"]?.value.text == "radial" && b.clip(made).effects[0].params["angle"]?.value.number == 10 && b.clip(made).prop("rotation").value.number == 0)
        #expect(b.ok(["op": "set", "clip": .string(text), "gradient": ["type": "radial", "colors": ["red", "blue"]]]).warnings.contains { $0.contains("straight") })
        // A color is still a color, and that of a generated picture is the one that shows.
        b.ok(["op": "set", "clip": .string(text), "color": "teal"])
        b.ok(["op": "set", "clip": .string(made), "color": "teal"])
        #expect(try b.clip(text).prop("color").value.color.hex == "#008080" && b.clip(made).effects[0].params["color1"]?.value.color.hex == "#008080" && b.clip(made).prop("color").value.color.a == 0)
        #expect(b.no(["op": "set", "clip": .string(text), "gradient": "sideways"]).message.contains("two colors"))
        #expect(b.no(["op": "set", "clip": .string(made), "gradient": "none"]).message.contains("gradient"))
    }

    /// "after": "end", "after": "end of c2", and a neighbour that isn't there because nothing is.
    @Test func afterAnything() throws {
        let b = try Bench.trip()
        let first = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "after": "end of m1"])
        #expect(first.warnings.contains { $0.contains("empty") })
        let two = b.ok(["op": "add_clip", "media": .string(Material.street.path), "after": "the end"]).clip
        let three = b.ok(["op": "add_clip", "media": "street", "after": .string("end of \(first.clip)"), "duration": 1]).clip
        #expect(try b.comp.clips.filter { $0.lane == 0 }.sorted { $0.start < $1.start }.map(\.id) == [first.clip, three, two])
        let text = b.ok(["op": "add_text", "text": "End", "after": "end of the video", "duration": 1]).clip
        #expect(try b.clip(text).start > b.clip(two).end - 0.05)
        let zero = b.ok(["op": "add_text", "text": "First", "before": "start", "duration": 1]).clip
        #expect(try b.clip(zero).start == 0)
        #expect(b.no(["op": "add_text", "text": "Lost", "after": "c99"]).message.contains("c99"))
    }

    /// Paths from examples belong to whoever is at this Mac, and an effect with a preset nobody knows is still that effect.
    @Test func madeUpNames() throws {
        #expect(Tools.own("/Users/yourname/Movies/a.mp4") == NSHomeDirectory() + "/Movies/a.mp4" && Tools.own("/home/user/a.mp4") == NSHomeDirectory() + "/a.mp4")
        #expect(Tools.own("~/Movies/a.mp4") == NSHomeDirectory() + "/Movies/a.mp4" && Tools.own("/Users/Shared/a.mp4") == "/Users/Shared/a.mp4" && Tools.own("/tmp/a.mp4") == "/tmp/a.mp4")
        let b = try Bench.trip()
        let k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        let r = b.ok(["op": "add_effect", "clip": .string(k), "effect": "filmGrain", "preset": "cinematic", "settings": ["amount": 30]])
        #expect(try b.clip(k).effects.count == 1 && b.clip(k).effects[0].params["amount"]?.value.number == 30 && r.warnings.contains { $0.contains("cinematic") && $0.contains("Silver") }, "\(r.warnings)")
        // One that is there already stays as it is.
        #expect(b.no(["op": "set_effect", "clip": .string(k), "effect": "filmGrain", "preset": "cinematic"]).message.contains("Silver"))
    }

    /// Who begins all over again hears what is there. (Small local models do that with every project they are to change.)
    @Test func beginningOverAgain() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        b.ok(["op": "add_clip", "media": .string(Material.street.path)])
        let one = try b.comp.clips[0].id, name = try b.project.name
        #expect(b.run(["op": "create_project", "name": .string(name)]).message.contains("don't add them again"))
        #expect(b.no(["op": "import_media", "files": ["/Users/…/holiday.mov"]]).message.contains("on the timeline as \(one)"))
        #expect(b.ok(["op": "import_media", "files": ["/Users/…/beach.mov"]]).message.contains("On the timeline: \(one)"))
        // At the same place it is the clip that is there, with all that was done to it.
        let same = b.ok(["op": "add_clip", "media": "beach", "at": 0, "lane": 0, "duration": 10, "motion": "none"])
        #expect(try same.message.hasPrefix("Nothing was added") && same.clip == one && b.comp.clips.count == 2, "\(same.message)")
        // Named by its file, too: one in a temporary folder is a copy in the project.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tower \(UUID().uuidString).png")
        try FileManager.default.copyItem(at: Material.tower, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let call: JSON = ["op": "add_clip", "media": .string(file.path), "at": 1, "lane": 2], first = b.ok(call), second = b.ok(call)
        #expect(second.clip == first.clip && second.data["media"] == first.data["media"] && second.message.hasPrefix("Nothing was added"), "\(second.message)")
        b.ok(["op": "delete_clips", "clip": .string(first.clip)])
        // At the end it may be meant.
        let again = b.ok(["op": "add_clip", "media": "beach"])
        #expect(try again.warnings.contains { $0.contains(one) && $0.contains("undo") } && b.comp.clips.count == 3, "\(again.warnings)")
        #expect(b.ok(["op": "add_clip", "media": "beach", "in": 1, "out": 2]).warnings.isEmpty)
    }

    @Test func oneSpeedIsNoRamp() throws {
        let b = try Bench.trip()
        let k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        b.ok(["op": "speed_ramp", "clip": .string(k), "points": [["time": 0, "speed": 0.5], ["time": 4, "speed": 0.5]]])
        #expect(try b.clip(k).speed == 0.5 && b.clip(k).props["timeRemap"] == nil && b.clip(k).duration == 12)
        #expect(b.no(["op": "freeze_frame", "clip": .string(k), "at": 1, "duration": "50%"]).message.contains("{\"speed\": 0.5}"))
    }

    /// A curve in numbers, however they are packed.
    @Test func curvesInNumbers() throws {
        let b = try Bench.colors()
        func keys(_ ease: JSON) throws -> [Keyframe]? {
            b.ok(["op": "animate", "clip": "c1", "property": "opacity", "from": 0, "to": 100, "ease": ease])
            return try b.clip("c1").props["opacity"]?.keys
        }
        let named = try keys("0.2, 0.9, 0.1, 1")
        for e: JSON in [[0.2, 0.9, 0.1, 1], [[0.2, 0.9], [0.1, 1]], ["type": "cubicBezier", "points": [0.2, 0.9, 0.1, 1]], ["x1": 0.2, "y1": 0.9, "x2": 0.1, "y2": 1]] { #expect(try keys(e) == named, "\(e)") }
        b.no(["op": "animate", "clip": "c1", "property": "opacity", "from": 0, "to": 100, "ease": [1, 2]], "four numbers")
    }

    /// Files that a model made up: what can be made here instead, and never what else lies in a folder.
    @Test func filesThatWereMadeUp() throws {
        let b = try Bench.trip(), folder = b.folder.appendingPathComponent("clips")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("private"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("taxes.pdf"))
        func message(_ name: String) -> String { b.no(["op": "import_media", "files": [.string(folder.appendingPathComponent(name).path)]]).message }
        #expect(message("chrome_title.png").contains("add_title {\"title\": \"Chrome Y2K\"") && message("film_grain_overlay.mov").contains("\"effect\": \"filmGrain\"") && message("synthwave_sunset.mp4").contains("\"generator\": \"synthHorizon\""))
        #expect(!message("holiday.mp4").contains("private") && !message("holiday.mp4").contains("taxes") && message("holiday.mp4").contains("no video, picture or sound"))
        try FileManager.default.copyItem(at: Material.tower, to: folder.appendingPathComponent("tower.png"))
        #expect(message("holiday.mp4").contains("there is tower.png") && b.no(["op": "import_media", "files": [.string(b.folder.path + "/clip/tower.png")]]).message.contains("/clips/tower.png”"))
    }

    /// Both clips get the movement, although its end is after that of the shorter one, just where that begins on the timeline.
    @Test func oneMovementForClipsOfDifferentLengths() throws {
        let b = try Bench.trip(), move: [String: JSON] = ["op": "animate", "clip": "c1, c2", "property": "scale", "from": 100, "to": 120]
        for d in [6, 4] { b.ok(["op": "add_solid", "color": "teal", "duration": .num(d)]) }
        for times: JSON in [["start": 0, "end": 6], ["end": "6"], ["keyframes": [["time": 0, "value": 100], ["time": 6, "value": 120]]]] {
            let r = b.ok(.object(move.merging(times.object ?? [:]) { _, b in b }))
            for id in ["c1", "c2"] { #expect(try b.clip(id).props["scale"]?.keys.map(\.t) == [0, 6], "\(times) \(r.all)") }
            #expect(r.warnings.contains { $0.contains("c2 is only 4 s long, so the movement (until 6 s) is cut off") }, "\(r.all)")
            b.ok(["op": "undo"])
        }
        // A time that can only be one of the timeline still is.
        b.ok(.object(move.merging(["clip": "c2", "start": 7, "end": 8]) { _, b in b }))
        #expect(try b.clip("c2").props["scale"]?.keys.map(\.t) == [1, 2])
    }

    @Test func timesInTheWrongUnit() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        // Seconds of the timeline for those of the file.
        b.no(["op": "trim", "clip": "street", "in": 60, "out": 62], "is a second of its file")
        // Longer than the file goes: no length is named that it doesn't get.
        let cut = b.ok(["op": "trim", "clip": "street", "in": 1, "out": 60])
        #expect(cut.warnings.contains { $0.contains("There is no more of its source, so") } && !cut.all.contains("could only become"), "\(cut.all)")
        let r = b.ok(["op": "add_transition", "clip": "all", "transition": "crossfade", "duration": "300"])
        #expect(r.message.contains("0.3 s") && r.warnings.contains { $0.contains("milliseconds") }, "\(r.all)")
    }

    @Test func forgottenFiles() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.sunset.path)]])
        b.ok(["op": "import_media", "files": .string(Material.tower.path)])
        #expect(b.ok(["op": "check"]).message.contains("“tower” isn't in the video: add_clip {"))
        // Words over black, and none of the pictures: that is told with the export, too.
        b.ok(["op": "delete_clips", "clip": "all"])
        b.ok(["op": "add_text", "text": "Trip", "duration": 1])
        #expect(b.ok(["op": "check"]).message.contains("1 problem") && b.ok(["op": "check"]).message.contains("shows none of the files that were brought in: m"))
        let out = b.ok(["op": "export_video", "file": .string(b.folder.path + "/words.mp4"), "size": "160x90"])
        #expect(out.warnings.filter { $0.contains("shows none of the files") && $0.contains("→ add_clip {") }.count == 1, "\(out.all)")
    }

    /// Descriptions say what comes without an argument, and small models send just these words.
    @Test func theWordsOfADescriptionAreNoValue() throws {
        let style = Arg("style", .text, "A caption design: Word Pop, Boxed Captions, Karaoke or Plain Subtitle; a plain box without it"), clip = Arg("clip", .clip, "The video; without it the one that lies there at that moment")
        #expect(style.isUsual("plain box") && style.isUsual("A plain box.") == false && style.isUsual("a plain box") && clip.isUsual("the one that lies there at that moment"))
        #expect(!style.isUsual("box") && !style.isUsual("neon box") && !style.isUsual("") && !clip.isUsual("c2") && !Arg("title", .text, "Which design; Clean Title without it").isUsual("Clean Title"))
        #expect(!Arg.need("text", .text, "What it says; a plain box without it").isUsual("plain box"))
        let b = try Bench.colors(), r = b.ok(["op": "add_captions", "style": "plain box", "captions": [["start": 3, "end": 4, "text": "One"]]])
        #expect(r.warnings.isEmpty, "\(r.all)")
        let m = b.ok(["op": "cut_to_beat", "media": [.string(Material.beach.path), .string(Material.sunset.path)], "music": .string(Material.song.path), "duration": 6, "replace": true, "motion": "slow zooms and small hits", "transition": "plain cuts on the beat"])
        #expect(!m.warnings.contains { $0.contains("zooms") }, "\(m.all)")
    }

    /// "duration": "end" is up to the end, "full" all there is.
    @Test func untilTheEnd() throws {
        let b = try Bench.colors()
        #expect(try b.clip(b.ok(["op": "add_text", "text": "Hi", "at": 4, "duration": "end"]).clip).end == 10)
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": "end"]).clip).end == 10)
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(Material.beach.path), "duration": "full"]).clip).duration == 6)
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "duration": "full"]).clip).duration == 5)
        // Before there is a picture a song is as long as it is.
        let c = try Bench.trip()
        #expect(try c.clip(c.ok(["op": "add_clip", "media": .string(Material.song.path), "duration": "end"]).clip).duration == 24)
    }

    /// What small models write into every call, or in the wrong one.
    @Test func inTheWrongPlace() throws {
        let b = try Bench.colors(), beach = JSON.string(Material.beach.path)
        // Everything runs at its own pace, a text as well.
        let t = b.ok(["op": "add_text", "text": "Hi", "at": 0, "duration": 2]).clip
        b.ok(["op": "set", "clip": .string(t), "set": ["speed": 1, "opacity": 40]])
        #expect(try b.clip(t).props["opacity"]?.value.number == 40)
        b.no(["op": "set", "clip": .string(t), "speed": 2], "duration")
        // Slow motion is no movement but a speed, and smooth.
        for (motion, speed, now) in [("slowMotion", 0.25, 0.25), ("slow", 0.5, 0.5), ("slow motion", nil, 0.5)] as [(JSON, JSON?, Double)] {
            var call: [String: JSON] = ["op": "add_clip", "media": beach, "motion": motion]
            call["speed"] = speed
            let k = try b.clip(b.ok(.object(call)).clip)
            #expect(k.speed == now && k.slowMotion == .opticalFlow && !k.props.values.contains(where: \.isAnimated), "\(motion)")
        }
        // A color is no file, and a mask no effect.
        let black = b.ok(["op": "add_clip", "media": "solid black", "fit": "fill", "duration": 2])
        #expect(try b.clip(black.clip).kind == .solid && b.clip(black.clip).duration == 2)
        b.no(["op": "add_effect", "clip": "c1", "effect": "solid"], "add_solid")
        #expect(try b.clip(b.ok(["op": "add_effect", "clip": "c1", "effect": "mask", "settings": ["shape": "ellipse"]]).clip).masks.count == 1)
    }

    /// A background by what it has to do with, when there is nothing yet that an effect of that name could be put on.
    @Test func aBackgroundByAWord() throws {
        let b = try Bench.trip()
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "y2k", "duration": 2]).clip).effects.map(\.type) == ["bubblesY2K"])
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "y2k"]).clip).kind == .adjustment)
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "bubbles", "duration": 2]).clip).effects.map(\.type) == ["bubblesY2K"])
        // Who only looks has changed nothing.
        #expect(b.ok(["op": "batch", "ops": [["op": "read_project"], ["op": "check", "quick": true]]]).message.hasPrefix("2 steps done:"))
        #expect(b.ok(["op": "batch", "ops": [["op": "read_project"], ["op": "add_text", "text": "Hi"]]]).message.hasPrefix("2 steps done, saved as one change:"))
    }
}
