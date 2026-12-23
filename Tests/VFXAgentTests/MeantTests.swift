import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// Calls that can be read in two ways, and answers that made a model do something else than it wanted: the costly reading isn't taken without asking,
/// and every call that an answer offers does what the answer says.
@Lane3 struct MeantTests {
    /// A film of 6 s and one of 3 s, words over the first, and a song under both.
    private func film(words: Bool = true, song: Bool = true) throws -> Bench {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path), "name": "beach"])
        b.ok(["op": "add_clip", "media": .string(Material.street.path), "name": "street"])
        if words { b.ok(["op": "add_text", "text": "Hello", "at": 1, "duration": 3]); b.ok(["op": "add_text", "text": "World", "at": 6, "duration": 3]) }
        if song { b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"]) }
        return b
    }
    private func id(_ name: String, _ b: Bench) throws -> ID { try #require(try b.comp.clips.first { $0.name == name || $0.says == name }).id }
    private func left(_ b: Bench) throws -> [String] { try b.comp.clips.sorted { ($0.lane, $0.start) < ($1.lane, $1.start) }.map { $0.says.isEmpty ? $0.name : $0.says } }

    // MARK: What goes, and what stays

    /// “everything except c2” deleted everything: the word wasn't known, and a note said so when it was too late.
    @Test func whatIsLeftOutStays() throws {
        let b = try film(), beach = try id("beach", b), all = try b.project
        for call: JSON in [["clip": "all", "except": .string(beach)], ["clip": "all", "keep": [.string(beach)]], ["clip": "all but the beach"], ["clip": .string("everything except \(beach)")], ["clip": "all clips other than beach"]] {
            b.ok(.object((call.object ?? [:]).merging(["op": "delete_clips"]) { a, _ in a }))
            #expect(try b.comp.clips.map(\.id) == [beach], "\(call.string())")
            b.ok(["op": "undo"])
        }
        #expect(try b.project.same(as: all))
        // (That it is still there is told of what wasn't to stay.)
        #expect(b.ok(["op": "delete_clips", "clip": .string(beach)]).all.contains("“Hello” lay over what was deleted and is still there"))
        b.ok(["op": "undo"])
        #expect(!b.ok(["op": "delete_clips", "clip": "everything except texts"]).all.contains("still there"))
        b.ok(["op": "undo"])
        b.ok(["op": "delete_clips", "clip": "all except the music and beach"])
        #expect(try left(b).count == 2 && left(b).contains("beach"))
        b.ok(["op": "undo"])
        b.no(["op": "delete_clips", "clip": "all", "except": "all"], "Nothing was changed")
        b.no(["op": "delete_clips", "clip": "all", "except": "c99"], "no clip “c99”")
        // For whatever takes several clips.
        b.ok(["op": "set", "clip": "all", "opacity": 40, "except": .string(beach)])
        #expect(try b.clip(beach).prop("opacity").value.number == 100 && b.clip(id("street", b)).prop("opacity").value.number == 40)
        b.ok(["op": "add_effect", "clip": "videos", "effect": "vhs"])
        b.ok(["op": "remove_effect", "clip": "all", "effect": "all", "except": .string(beach)])
        #expect(try b.clip(beach).effects.count == 1 && b.clip(id("street", b)).effects.isEmpty)
    }

    /// "all" with "type": "text", "texts" with "text": "World".
    @Test func whatExactlyGoes() throws {
        let b = try film()
        func after(_ call: JSON) throws -> [String] { b.ok(.object((call.object ?? [:]).merging(["op": "delete_clips"]) { a, _ in a })); let l = try left(b); b.ok(["op": "undo"]); return l }
        let all = try left(b)
        #expect(try after(["clip": "all", "type": "text"]) == all.filter { !["Hello", "World"].contains($0) })
        #expect(try after(["clip": "texts", "text": "World"]) == all.filter { $0 != "World" })
        #expect(try after(["type": "text"]) == all.filter { !["Hello", "World"].contains($0) })
        #expect(try after(["lane": -1]) == all.filter { !$0.contains("song") })
        #expect(try after(["clip": "beach", "name": "beach", "confirm": true, "reason": "too long"]).sorted() == all.filter { $0 != "beach" }.sorted())
        b.no(["op": "delete_clips", "clip": "beach", "type": "text"], "doesn't fit", "“Hello”")
        // An effect beside it is what goes, and what nobody knows could be what matters.
        b.ok(["op": "add_effect", "clip": "beach", "effect": "vhs"])
        b.ok(["op": "delete_clips", "clip": "beach", "effect": "vhs"])
        #expect(try left(b) == all && b.clip(id("beach", b)).effects.isEmpty)
        b.no(["op": "delete_clips", "clip": "beach", "property": "opacity"], "Nothing was changed", "“property”", #"delete_clips {"project": "trip", "clip": "beach"}"#)
        b.no(["op": "remove_media", "media": "all", "clips": true, "keep": "m1"], "Nothing was changed")
        // The transition that is named, and no other.
        b.ok(["op": "add_transition", "clip": "street", "transition": "crossfade"])
        b.no(["op": "remove_transition", "clip": "street", "transition": "wipe"], "has Cross Dissolve and no Wipe")
        b.ok(["op": "remove_transition", "clip": "street", "transition": "none"])
        b.ok(["op": "undo"])
        b.ok(["op": "remove_transition", "clip": "street", "transition": "crossfade"])
        #expect(try b.comp.clips.allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil } && left(b) == all)
    }

    /// "to": 4 was read as clip c4, and with "all" beside it the whole timeline went.
    /// What is said to be gone is gone, and what plays on isn't said to be.
    @Test func transitionsBesideACut() throws {
        func three() throws -> Bench {
            let b = try Bench.colors()
            for (t, at) in [("crossfade", "2"), ("wipe", "4"), ("fade to black", "end")] { b.ok(["op": "add_transition", "transition": .string(t), "at": .string(at)]) }
            return b
        }
        // All of c2: the crossfade has nobody to come from, the wipe goes from c1 to c3 now.
        var b = try three(), r = b.ok(["op": "delete_range", "from": 2, "to": 4])
        #expect(r.all.contains("The transition between c1 and c2 went with it.") && !r.all.contains("c2 and c3") && b.k("c3").transitionIn?.type == "wipe", "\(r.all)")
        // The start: c2 comes in from nothing.
        b = try three(); r = b.ok(["op": "delete_range", "from": 0, "to": 2])
        #expect(!r.all.contains("went with it") && r.all.contains(#"c2 keeps its Cross Dissolve, so it comes in from nothing with that now. For a plain start: remove_transition {"clip": "c2"}."#), "\(r.all)")
        // The end, and with it how the video ends.
        b = try three(); r = b.ok(["op": "delete_range", "from": 8, "to": "end"])
        #expect(r.all.contains("The fade to black at the end of c5 went with it.") && r.all.contains(#"To let what is last now end like that: add_transition {"transition": "fade to black", "at": "end", "duration": "#), "\(r.all)")
        // A piece of it: the rest goes as it did.
        b = try three(); r = b.ok(["op": "delete_range", "from": 9, "to": "end"])
        #expect(!r.all.contains("went with it") && b.c.clips.contains { $0.lane == 0 && $0.transitionOut != nil }, "\(r.all)")
    }

    @Test func aStretchOfTime() throws {
        let b = try film(song: false), all = try left(b)
        for call: JSON in [["from": 2, "to": 4], ["clip": "all", "start": 2, "end": 4], ["range": [2, 4]], ["at": 2, "duration": 2], ["from": 2, "seconds": 2], ["to": 4, "length": 2]] {
            let r = b.ok(.object((call.object ?? [:]).merging(["op": "delete_clips"]) { a, _ in a }))
            #expect(try b.comp.duration == 7 && r.warnings.contains { $0.contains("delete_range") }, "\(call.string()) → \(r.all)")
            b.ok(["op": "undo"])
        }
        b.no(["op": "delete_clips", "clip": "beach", "from": 2, "to": 4], "takes whole clips", #"delete_range {"from": 2, "to": 4}"#)
        // One end and a length are a stretch, too. Without the length all from there to the end of the clip was offered.
        for (call, way) in [(["from": 1, "duration": 2], #"{"from": 1, "to": 3}"#), (["start": "0:01", "length": "2s"], #"{"from": 1, "to": 3}"#), (["at": 1, "for": 2], #"{"from": 1, "to": 3}"#), (["to": 5, "seconds": 2], #"{"from": 3, "to": 5}"#), (["from": "end-5", "dur": 2], #"{"from": 4, "to": 6}"#)] as [([String: JSON], String)] {
            for name in ["delete_clips", "remove_video"] { b.no(.object(call.merging(["op": .string(name), "clip": "beach"]) { $1 }), "delete_range \(way)") }
        }
        b.no(["op": "remove_text", "clip": "Hello", "from": 1, "duration": 1], #"split {"at": "2", "clip": "#)
        // Seconds beside a clip are the clip's.
        b.ok(["op": "delete_range", "clip": "street", "from": 1, "to": 2])
        #expect(try b.clip(id("beach", b)).duration == 6 && b.comp.clips.filter { $0.lane == 0 }.map(\.duration).reduce(0, +) == 8)
        b.ok(["op": "undo"])
        #expect(try left(b) == all)
        // "on" and a number is a clip elsewhere, but nothing is deleted for that.
        let hello = String(try id("Hello", b).dropFirst())
        b.ok(["op": "add_effect", "on": .number(Double(hello) ?? 0), "effect": "blur"])
        #expect(try b.clip("c" + hello).effects.count == 1)
        b.ok(["op": "undo"])
        b.no(["op": "delete_clips", "on": .number(Double(hello) ?? 0)])
        b.no(["op": "trim", "end": 0], "nothing would be left")
        b.no(["op": "trim", "clip": "all", "end": 0])
        b.no(["op": "delete_range", "from": 0, "to": "end"], "all there is", "delete_clips")
        #expect(try left(b) == all)
    }

    /// A call of delete_clips and what is there after it; undone again.
    private func after(_ call: JSON, _ b: Bench) throws -> Set<String> {
        b.ok(.object((call.object ?? [:]).merging(["op": "delete_clips"]) { a, _ in a }))
        let l = Set(try left(b))
        b.ok(["op": "undo"])
        return l
    }

    /// Titles are called “Not Without You” and “Keep Out”, and those are names and no exceptions.
    @Test func namesWithSmallWordsInThem() throws {
        let b = try film(words: false, song: false), names = ["Not Without You", "Keep Out", "Salt and Pepper", "Salt", "Tom & Jerry", "Tomorrow", "Notes", "Weekend"]
        for (i, n) in names.enumerated() { b.ok(["op": "add_text", "text": .string(n), "at": .number(Double(i)), "duration": 1]) }
        let all = Set(try left(b)), some: [(JSON, Set<String>)] = [
            ("Not Without You, Keep Out", ["Not Without You", "Keep Out"]), ("Not Without You and Keep Out", ["Not Without You", "Keep Out"]), ("Salt & Pepper", ["Salt and Pepper"]), ("Tom and Jerry", ["Tom & Jerry"]),
            ("Salt and Notes", ["Salt", "Notes"]), ("the week", ["Weekend"]), (["all", "except beach"], all.subtracting(["beach"])), ("texts but not Salt", Set(names).subtracting(["Salt"])), ("all without the texts", ["beach", "street"]),
        ]
        for (clip, gone) in some { #expect(try after(["clip": clip], b) == all.subtracting(gone), "\(clip.string())") }
        // “end” is a piece of “Weekend”, and “Tom” one of “Tomorrow”: nothing is deleted for that.
        for clip: JSON in ["the end", "end", "Not without Notes", "Mor and Weekend", "all but one", ["all", "-beach"], "clips"] { b.no(["op": "delete_clips", "clip": clip], "There is no clip") }
        #expect(try Set(left(b)) == all)
    }

    /// Beside clips that are named “last” is the last one of those, whatever was made after it.
    @Test func allButTheLast() throws {
        let b = try film(), beach = try id("beach", b), street = try id("street", b), world = try id("World", b)
        for (call, one, note) in [(["clip": "all", "except": "last"], street, true), (["clip": "main lane except the last"], street, true), (["clip": "all but the first clip"], beach, false), (["clip": "texts", "except": "the last one"], world, true)] as [(JSON, ID, Bool)] {
            let r = b.ok(.object((call.object ?? [:]).merging(["op": "set", "opacity": 40]) { a, _ in a }))
            #expect(b.k(one).prop("opacity").value.number == 100 && r.warnings.contains { $0.contains("was read as \(b.k(one).label), the last one of these clips.") } == note, "\(call.string()): \(r)")
            #expect(b.c.clips.filter { $0.kind.isVisual && $0.prop("opacity").value.number == 100 }.count == (call["clip"]?.text?.hasPrefix("all") ?? false ? 1 : b.c.clips.filter(\.kind.isVisual).count - 1), "\(call.string())")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "set", "clip": "main lane", "except": .string(world), "opacity": 40]).warnings.contains("\(b.k(world).label) isn't among the clips that were named, so nothing was left out."))
        // What moves a title as a whole can't be seen, so it is no clip that somebody made last.
        b.ok(["op": "add_title", "title": "clean line", "texts": ["Ada", "Math"], "at": 0]); b.ok(["op": "apply_motion", "clip": "title", "motion": "slow push in"])
        #expect(b.ok(["op": "set", "clip": "last", "opacity": 50]).message.contains("“Math”"))
    }

    /// “First, last” are the two ends of the video, or of the sounds, and not the song that was made after them.
    @Test func theFirstAndTheLast() throws {
        let b = try film(song: false), c = { (n: String) in (try? self.id(n, b)) ?? "" }
        b.ok(["op": "add_solid", "color": "navy", "duration": 2, "name": "wall"]); b.ok(["op": "add_clip", "media": .string(Material.song.path), "name": "song", "end": "end"])
        let ends: Set = [c("beach"), c("wall")], main = ends.union([c("street")])
        func dim(_ j: JSON) -> (dimmed: Set<ID>, r: CommandResult) {
            let r = b.ok(.object((j.object ?? [:]).merging(["op": "set", "opacity": 40]) { a, _ in a })), l = Set(b.c.clips.filter { $0.prop("opacity").value.number == 40 }.map(\.id))
            b.ok(["op": "undo"])
            return (l, r)
        }
        for but: JSON in ["first, last", ["first", "last"], .string("\(c("beach")), last"), "the first one and the last one"] { let x = dim(["clip": "main lane", "except": but]); #expect(x.dimmed == main.subtracting(ends), "\(x.r)") }
        #expect(dim(["clip": "main lane except the first and the last"]).dimmed == main.subtracting(ends))
        let one = dim(["clip": "all", "except": ["last"]])
        #expect(!one.dimmed.contains(c("wall")) && one.dimmed.count == 4 && one.r.warnings == ["“last” was read as \(b.k(c("wall")).label), the last one of these clips."], "\(one.r)")
        for clip: JSON in ["first and last", ["first", "last"], .string("\(c("beach")), last")] { let x = dim(["clip": clip]); #expect(x.dimmed == ends && x.r.warnings == ["“last” was read as \(b.k(c("wall")).label), the last one on the main lane. \(b.k(c("song")).label) was made last."], "\(x.r)") }
        b.no(["op": "delete_clips", "clip": "first, last"], "“last” can be")
        b.ok(["op": "add_text", "text": "First and Last", "at": 0, "duration": 1])
        #expect(dim(["clip": "First and Last"]).dimmed == [c("First and Last")])
        b.ok(["op": "add_text", "text": "The Last One", "at": 1, "duration": 1])
        #expect(dim(["clip": .string("\(c("beach")), The Last One")]).dimmed == [c("beach"), c("The Last One")])
        // Alone it is the one that was made last.
        b.ok(["op": "add_clip", "media": .string(Material.song.path), "name": "end", "at": 5, "duration": 2]); b.ok(["op": "add_text", "text": "Bye", "at": 0, "duration": 1])
        #expect(dim(["clip": "last"]).dimmed == [c("Bye")] && b.ok(["op": "set", "clip": .string("\(c("song")), last"), "volume": 50]).data["clips"]?.strings == [c("song"), c("end")])
    }

    /// A name that several clips have, and “last”, can mean one clip or another.
    @Test func whichOneGoes() throws {
        let b = try film(), song = try #require(try b.comp.clips.first { $0.kind == .audio }).id, street = try id("street", b), all = Set(try left(b))
        for w in ["last", "the last clip"] { b.no(["op": "delete_clips", "clip": .string(w)], #"delete_clips {"project": "trip", "clip": "\#(song)"}"#, #"delete_clips {"project": "trip", "clip": "\#(street)"}"#) }
        b.no(["op": "delete_clips", "clip": "all but the last"], "“last” can be")
        b.no(["op": "delete_clips", "clip": "text"], "fits 2 clips", "For all of them: delete_clips")
        #expect(try after(["clip": "all texts"], b) == all.subtracting(["Hello", "World"]))
        // The sound of a video on a lane of its own is no music.
        b.ok(["op": "detach_audio", "clip": "beach"])
        b.ok(["op": "delete_clips", "clip": "music"])
        #expect(try b.comp.clips.filter { $0.kind == .audio }.map(\.name) == ["beach"])
    }

    /// Beside a stretch of time everything else was lost, and all lanes were cut.
    @Test func whatStandsBesideAStretch() throws {
        let b = try film(), all = Set(try left(b)), song = try #require(all.first { $0.contains("song") })
        for call: JSON in [["from": 2, "to": 4, "keep": "music"], ["clip": "all", "from": 2, "to": 4, "except": .string(song)]] {
            b.ok(.object((call.object ?? [:]).merging(["op": "delete_clips"]) { a, _ in a }))
            #expect(try b.comp.clips.filter { $0.kind == .audio }.map(\.duration) == [9] && b.row().hasPrefix("\(id("beach", b)) 0-2"), "\(call.string())")
            b.ok(["op": "undo"])
        }
        b.ok(["op": "trim", "clip": "all", "end": 8, "except": .string(song)])
        #expect(try b.comp.clips.filter { $0.kind == .audio }.map(\.duration) == [9])
        b.ok(["op": "undo"])
        // With a kind or a name they are whole clips, and those that lie in it.
        #expect(try after(["from": 1, "to": 4, "text": "Hello"], b) == all.subtracting(["Hello"]))
        let r = b.no(["op": "delete_clips", "clip": "all", "type": "text", "from": 0, "to": 5], "Only", "lies in that time")
        #expect(!r.all.contains("was deleted"), "\(r.all)")
        b.no(["op": "delete_clips", "clip": "beach", "at": "0:02", "duration": 2], #"delete_range {"from": 2, "to": 4}"#)
        b.no(["op": "delete_clips", "clip": "Hello", "from": 5, "to": 6], "Nothing of it is in")
        // Names say it without “clip”, and a moment says which of several.
        #expect(try after(["name": "Hello", "type": "clip"], b) == all.subtracting(["Hello"]))
        #expect(try after(["clip": "texts", "at": 7], b) == all.subtracting(["World"]))
        // What can only be a remark is none of it; "effects": true can mean that only those are to go.
        #expect(try after(["clip": "beach", "confirm": 1, "reasoning": "too long", "except": []], b) == all.subtracting(["beach"]))
        b.no(["op": "delete_clips", "clip": "beach", "effects": true], "Nothing was changed")
        b.no(["op": "delete_clips", "clip": "all", "keep": true], "the clips that are to stay")
        #expect(try Set(left(b)) == all)
    }

    /// A picture and its sound on a lane of its own are one thing, and so are the clips of a title.
    @Test func whatBelongsToIt() throws {
        let b = try film(words: false), all = Set(try left(b)), beach = try id("beach", b)
        b.ok(["op": "add_title", "title": "lower third", "texts": ["Ada", "Pilot"], "at": 6, "duration": 3])
        b.ok(["op": "detach_audio", "clip": .string(beach)])
        func sounds() throws -> [Double] { try b.comp.clips.filter { $0.kind == .audio && $0.name == "beach" }.map(\.duration) }
        for except: JSON in [.string(beach), "the beach"] {
            b.ok(["op": "delete_clips", "clip": "all", "except": except])
            #expect(try Set(left(b)) == ["beach"] && sounds() == [6], "\(except)")
            b.ok(["op": "undo"])
        }
        // Without its sound the picture is still wanted, and without the picture its sound mostly isn't.
        let mute = b.ok(["op": "delete_clips", "clip": "sounds", "except": "music"])
        #expect(try mute.all.contains("has no sound now") && !mute.all.contains("delete_clips") && sounds().isEmpty, "\(mute.all)")
        b.ok(["op": "undo"])
        let over = b.ok(["op": "delete_clips", "clip": .string(beach)])
        #expect(over.warnings.contains { $0.contains("is the sound of what was deleted") && $0.contains("delete_clips") }, "\(over.warnings)")
        b.ok(["op": "undo"])
        // What stays when a stretch goes stays whole.
        b.ok(["op": "delete_range", "from": 1, "to": 3, "keep": .string(beach)])
        #expect(try sounds() == [6])
        b.ok(["op": "undo"])
        let title = try b.comp.clips.filter { $0.link != nil && $0.name != "beach" }.map(\.duration)
        b.ok(["op": "delete_range", "from": 7, "to": 8, "keep": "title"])
        #expect(try title.count > 2 && b.comp.clips.filter { $0.link != nil && $0.name != "beach" }.map(\.duration) == title)
        b.ok(["op": "undo"])
        // A word nobody knows beside a clip can be what is to stay, and both calls are there.
        b.no(["op": "delete_clips", "clip": "all", "sauf": "beach"], "to stay: ", #""except": "beach""#, "If all of it is to go")
        b.ok(["op": "delete_clips", "clip": "all"])
        #expect(b.ok(["op": "delete_clips", "clip": "all"]).message == "Nothing to delete: the timeline is empty.")
        #expect(all.contains("beach"))
    }

    /// The name says what goes, and beside it stands what is to stay: the call that was offered took that away, too.
    @Test func namesThatDeleteLeaveSomeOut() throws {
        let b = try film(), hello = try id("Hello", b), all = Set(try left(b))
        func rest(_ call: JSON) throws -> Set<String> { b.ok(call); let l = Set(try left(b)); b.ok(["op": "undo"]); return l }
        for call: JSON in [["op": "delete_texts", "except": .string(hello)], ["op": "delete_layer", "layer": 1, "except": "Hello"], ["op": "delete_text", "clip": "texts", "keep": .string(hello)]] { #expect(try rest(call) == all.subtracting(["World"]), "\(call.string())") }
        for call: JSON in [["op": "delete_everything", "except": .string(hello)], ["op": "delete_all_except", "clips": [.string(hello)]], ["op": "keep_only", "name": "Hello"]] { #expect(try rest(call) == ["Hello"], "\(call.string())") }
        #expect(try rest(["op": "delete_all_except", "lane": 0]) == ["beach", "street"])
        // What is asked about leaves it out as well.
        let r = b.no(["op": "delete_text", "clip": "all", "except": .string(hello)], "To take out")
        #expect(!r.all.contains("“Hello”"), "\(r.all)")
        b.no(["op": "delete_audio", "except": "music"], "there are no sounds but", #""muted": true"#)
        #expect(try Set(left(b)) == all)
    }

    /// What is locked was meant to stay, and the call that unlocks it works: on a locked lane that is the lane, not its clips.
    @Test func locksHold() throws {
        let b = try film(), hello = try id("Hello", b), all = Set(try left(b))
        b.ok(["op": "set_lane", "lane": 1, "locked": true])
        b.no(["op": "delete_clips", "clip": .string(hello)], #"set_lane {"lane": 1, "locked": false}"#)
        #expect(b.ok(["op": "set", "clip": .string(hello), "set": ["locked": false]]).warnings.contains { $0.contains("still can't be changed") })
        b.no(["op": "delete_range", "from": 1, "to": 2], #""keep": "\#(hello)"}"#, "set_lane")
        b.no(["op": "delete_clips", "clip": "all", "type": "text"], "set_lane")
        b.ok(["op": "set_lane", "lane": 1, "locked": false])
        b.ok(["op": "add_transition", "clip": "street", "transition": "crossfade"])
        b.ok(["op": "set_lane", "lane": 0, "locked": true])
        let was = try b.comp.clips
        for call: JSON in [["op": "add_transition", "transition": "wipe"], ["op": "add_transition", "transition": "wipe", "at": 6], ["op": "add_transition", "clip": "all", "transition": "wipe"], ["op": "remove_transition", "clip": "all"], ["op": "remove_transition", "at": 6],
                           ["op": "add_clip", "media": "beach"], ["op": "add_solid", "color": "black"], ["op": "duplicate", "clip": "beach"], ["op": "set", "clip": .string(hello), "set": ["lane": 0]], ["op": "move", "clip": .string(hello), "lane": 0],
                           ["op": "cut_to_beat", "music": .string(Material.song.path), "duration": 4, "replace": true]] { b.no(call, "locked", "set_lane") }
        #expect(try b.comp.clips == was)
        b.ok(["op": "delete_clips", "clip": "all"])
        #expect(try Set(left(b)) == ["beach", "street"])
        b.ok(["op": "undo"])
        #expect(try Set(left(b)) == all)
    }

    // MARK: Undo in a batch

    /// A batch is one step: “undo, then …” would have thrown away all of it.
    @Test func noUndoInABatch() throws {
        let b = try film(words: false, song: false)
        let steps: [JSON] = [["op": "add_text", "text": "Bye", "at": 0, "duration": 2], ["op": "add_text", "text": "Bye", "at": 1.9, "duration": 3], ["op": "add_transition", "transition": "fade to black"],
                             ["op": "add_solid", "color": "black", "duration": 2, "end": "end"], ["op": "add_title", "texts": ["One", "Two", "Three", "Four"], "at": 6, "duration": 2]]
        for s in steps {
            let alone = b.run(s), both = b.run(["op": "batch", "commands": [["op": "set", "clip": "beach", "opacity": 90], s]])
            #expect(!both.all.contains("undo, then"), "\(both.all)")
            _ = alone
        }
        // Of a call that failed there is nothing to take back, and what was read before another command took over is told all the same.
        let full = try Bench.full(), song = full.no(["op": "move", "clip": "c6", "to": "top"], "has no “position”")
        #expect(song.warnings.contains { $0.contains(#"If over the other clips was meant: move {"clip": "c6", "lane": "front"}"#) }, "\(song.all)")
        #expect(full.ok(["op": "move", "clip": "c4", "to": "top", "at": 2]).warnings.contains { $0.contains("“at” means the same as “to”") })
    }

    // MARK: Times and lengths

    @Test func startAndEndTogether() throws {
        let b = try film(song: false), hello = try id("Hello", b)
        b.ok(["op": "set", "clip": .string(hello), "set": ["start": 4, "end": 6]])
        #expect(try b.clip(hello).start == 4 && b.clip(hello).duration == 2)
        // It lies where another one is: it goes to a lane where there is room, at the time that was asked for.
        b.ok(["op": "trim", "clip": .string(hello), "start": 6, "end": 8])
        #expect(try b.clip(hello).start == 6 && b.clip(hello).duration == 2 && b.clip(hello).lane != b.clip(id("World", b)).lane)
    }

    @Test func onlyWhatRunsThenIsCut() throws {
        let b = try Bench.colors()
        b.ok(["op": "split", "clip": "all", "at": 1])
        #expect(try b.row().hasPrefix("c1 0-1") && b.comp.clips.filter { $0.lane == 0 }.count == 6)
        // Again: nothing, and not the text or the song instead.
        #expect(b.ok(["op": "split", "at": 1]).message.contains("Nothing was cut"))
        #expect(try b.comp.clips.filter { $0.lane == 0 }.count == 6)
        let c = try Bench.colors()
        c.ok(["op": "split", "clip": "c1, c3", "parts": 2])
        #expect(try c.comp.clips.filter { $0.lane == 0 }.map(\.start).sorted() == [0, 1, 2, 4, 5, 6, 8])
    }

    @Test func lengthsThatCanNotBe() throws {
        let b = try film(words: false, song: false), beach = try id("beach", b)
        let r = b.ok(["op": "trim", "clip": .string(beach), "duration": 9])
        #expect(!r.all.contains("that long already") && r.all.contains("6 s"), "\(r.all)")
        b.no(["op": "trim", "end": "-20"], "9 s long", "20 s before its end")
        let t = b.ok(["op": "add_text", "text": "Bye", "end": "end", "duration": 30])
        #expect(try b.clip(t.clip).start == 0 && b.comp.duration == 9 && t.warnings.contains { $0.contains("only 9 s long") }, "\(t.all)")
        // No fade is 0, however it is said, and a crossfade at the end is one, too.
        for none: JSON in ["none", false, 0] {
            b.ok(["op": "set", "clip": .string(t.clip), "set": ["fadeOut": 1]])
            b.ok(["op": "set", "clip": .string(t.clip), "set": ["fadeOut": none]])
            #expect(try b.clip(t.clip).prop("fadeOut").value.number == 0)
        }
        b.ok(["op": "add_transition", "clip": .string(t.clip), "transition": "crossfade", "side": "end"])
        b.ok(["op": "set", "clip": .string(t.clip), "set": ["fadeOut": 0]])
        #expect(try b.clip(t.clip).transitionOut == nil)
    }

    /// “None” for a fade is 0 with each kind of clip. Of a video it is the sound, and its picture can still fade.
    @Test func noFadeIsNoneForSoundToo() throws {
        let b = try film(), beach = try id("beach", b), song = try id("song", b)
        b.ok(["op": "set", "clip": .string(song), "set": ["fadeOut": 2]])
        b.ok(["op": "apply_motion", "clip": .string(beach), "motion": "fade out"])
        let r = b.ok(["op": "set", "clip": "all", "set": ["fadeOut": "none"]])
        #expect(try b.clip(song).prop("fadeOut").value.number == 0 && r.warnings == [#"“fadeOut” is about the sound of \#(beach), and its picture still fades out. To take that off: clear_animation {"clip": "\#(beach)", "property": "opacity"}."#], "\(r.all)")
    }

    /// “Each clip 3 seconds” with "all" made 3 seconds of the song as well.
    @Test func theSongLastsAsLongAsThePictures() throws {
        let b = try film(words: false)
        b.ok(["op": "trim", "clip": "all", "duration": 2])
        let c = try b.comp, song = try #require(c.clips.first { $0.kind == .audio })
        #expect(song.duration == 4 && c.duration == 4, "\(song.duration) of \(c.duration)")
        // Twice as fast, and the song goes on over black: it says so, with what mends it.
        let r = b.ok(["op": "set", "clip": "main", "set": ["speed": 2]])
        #expect(r.warnings.contains { $0.contains("goes on 2 s after the last picture") && $0.contains(#""set": {"duration": 2"#) }, "\(r.all)")
        // So does what changes the picture below it: there is none after the last one.
        let over = b.ok(["op": "add_adjustment", "effect": "vignette", "at": 0, "duration": 30])
        #expect(over.warnings.contains { $0.contains("goes on 28 s after the last picture") && $0.contains(#"trim {"clip": "\#(over.clip)", "end": 2}"#) }, "\(over.all)")
    }

    /// A copy of the song after it: under the pictures it would have been heard twice. And one that went along with the first picture belongs at the start.
    @Test func aSongAfterThePictures() throws {
        let b = try film(words: false), song = try #require(try b.comp.clips.first { $0.kind == .audio }).id
        let r = b.ok(["op": "duplicate", "clip": .string(song)])
        #expect(r.warnings.contains { $0.contains("plays the same under the pictures already") && $0.contains(#"delete_clips {"clip": "\#(r.clip)"}"#) }, "\(r.all)")
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "move", "clip": "street", "before": "beach"]).warnings.contains { $0.contains(#"from the start: move {"clip": "\#(song)", "to": 0}"#) })
        b.no(["op": "add_text", "text": "Bye", "at": "-2"], #"write "end-2""#)
    }

    /// Without a clip the example names one that has what is to be set.
    @Test func theExampleFitsWhatIsSet() throws {
        let b = try film(song: false), hello = try id("Hello", b)
        b.no(["op": "set_text", "text": "Bye"], #""clip": "\#(hello)", "text": "Bye"}"#)
        b.no(["op": "set", "text": "Bye"], #""clip": "\#(hello)""#, #""text":"Bye""#)
        b.no(["op": "set", "set": ["volume": 40]], #""clip": "\#(try id("beach", b))""#)
    }

    // MARK: Where things are

    @Test func inTheOrderOfAList() throws {
        let b = try Bench.colors()
        b.ok(["op": "move", "clip": ["c4", "c2"], "after": "c5"])
        #expect(try b.row() == "c1 0-2, c3 2-4, c5 4-6, c4 6-8, c2 8-10")
        let r = b.ok(["op": "reorder_clips", "order": ["c5", "c4", "c3", "c2", "c1"]])
        #expect(try b.row() == "c5 0-2, c4 2-4, c3 4-6, c2 6-8, c1 8-10" && r.warnings == ["Because of that others moved as well: c6 “Hello” to 0:08.00."], "\(r.all)")
        #expect(b.ok(["op": "move", "clips": ["c5", "c4", "c3", "c2", "c1"], "to": 0]).message.contains("Nothing moved"))
        // What is locked keeps its place, and a place in a list that nobody knows is asked for.
        b.ok(["op": "set", "clip": "c4", "set": ["locked": true]])
        b.no(["op": "reorder_clips", "order": ["c1", "c2", "c3", "c4", "c5"]], "c4", "is locked")
        #expect(b.ok(["op": "reorder_clips", "order": ["c5", "c4", "c2", "c3", "c1"]]).warnings.isEmpty)
        b.no(["op": "move", "clip": ["c1", "c5"], "index": 0], "Say where")
        #expect(try b.row() == "c5 0-2, c4 2-4, c2 4-6, c3 6-8, c1 8-10")
        // The main lane has no gaps, so all of it can't start later. The song alone went, out of step.
        let f = try film(), before = try f.project
        f.no(["op": "move", "clip": "all", "to": 2], "Nothing moved", "add_solid")
        #expect(try f.project == before)
    }

    /// Words that come to lie over others, and what goes on over black: whatever command did it.
    @Test func whatAChangeLeavesBehind() throws {
        let b = try film(song: false), world = try id("World", b)
        let r = b.ok(["op": "move", "clip": .string(world), "to": 2])
        #expect(r.warnings.contains { $0.contains("lie over each other now, from 0:02.00 to 0:04.00") }, "\(r.all)")
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_clips", "clip": "beach"]).warnings.contains { $0.contains("lie over each other now") })
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "move", "clip": .string(world), "to": "end"]).warnings.contains { $0.contains("after the last picture on the main lane") && $0.contains(#""to": 6"#) })
        b.ok(["op": "undo"])
        // All texts at one time: that is what was said, and what was meant is offered.
        let s = b.ok(["op": "set", "clip": "texts", "set": ["start": 2]])
        #expect(s.warnings.contains { $0.contains(#"undo, then move {"clip": "texts", "to": 2}"#) }, "\(s.all)")
        b.ok(["op": "undo"])
        // Two titles are told about once, and a picture on another lane is a picture as well.
        for (i, n) in ["Ada", "Grace"].enumerated() { b.ok(["op": "add_title", "title": "lower third", "texts": [.string(n), "Pilot"], "at": .number(Double(i) * 3), "duration": 3]) }
        let t = b.ok(["op": "move", "clip": "Grace", "to": 1]).warnings.filter { $0.contains("lie over each other now") }
        #expect(t.count == 1 && t[0].contains(#""to": 3"#), "\(t)")
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "move", "clip": "street", "lane": 9]).warnings.allSatisfy { !$0.contains("after the last picture") })
    }

    /// What is turned or round leaves the corners of its box free.
    @Test func whatIsCovered() throws {
        let b = try film(words: false, song: false)
        b.ok(["op": "add_text", "text": "Hello there", "at": 0, "duration": 4])
        func covers() -> [String] { b.ok(["op": "check"]).message.split(separator: "\n").map(String.init).filter { $0.contains("covers") } }
        let bar = b.ok(["op": "add_shape", "shape": "rectangle", "size": "600, 20", "rotation": 45, "at": 0, "duration": 4]).clip
        #expect(covers().allSatisfy { $0.contains("a part of it") }, "\(covers())")
        b.ok(["op": "set", "clip": .string(bar), "rotation": 0, "size": "600, 200"])
        #expect(covers().contains { $0.contains("all of it") }, "\(covers())")
        // A file of which one clip was deleted is still seen in another one.
        b.ok(["op": "duplicate", "clip": "street"])
        b.ok(["op": "delete_clips", "clip": .string(try #require(try b.comp.clips.last { $0.name == "street" }).id)])
        b.ok(["op": "delete_clips", "clip": "beach"])
        b.ok(["op": "import_media", "files": [.string(Material.wall.path)]])
        #expect(!b.ok(["op": "check"]).message.contains("shows none of the files"))
    }

    // MARK: A second one

    @Test func theSameOnceMore() throws {
        let b = try film(words: false, song: false)
        let a = b.ok(["op": "add_text", "text": "SALE"]).clip, again = b.ok(["op": "add_text", "text": "SALE"])
        #expect(again.message.contains("Nothing was added") && again.message.contains("“position” or “at”"), "\(again.all)")
        // Given what it asked for it is one more, at another place or later.
        b.ok(["op": "add_text", "text": "SALE", "position": "top"])
        b.ok(["op": "add_text", "text": "SALE", "at": 3.9, "duration": 4])
        #expect(try b.comp.clips.filter { $0.says == "SALE" }.count == 3)
        // One that can't be seen is no reason to add none.
        b.ok(["op": "delete_clips", "clip": "texts"])
        let c = b.ok(["op": "add_shape", "shape": "circle", "color": "red", "at": 1, "duration": 2]).clip
        b.ok(["op": "set", "clip": .string(c), "set": ["enabled": false]])
        #expect(b.ok(["op": "add_shape", "shape": "circle", "color": "red", "at": 1, "duration": 2]).message.contains("switched off, so nobody sees it"))
        // What is there already is told, and nothing about a clip that isn't.
        b.ok(["op": "add_generator", "generator": "starfield", "at": 0])
        #expect(b.ok(["op": "add_generator", "generator": "starfield", "at": 0]).warnings.isEmpty)
        // In a batch it is there already as well, but two of them in one are meant.
        let sky: JSON = ["op": "add_generator", "generator": "starfield", "at": 0], count = try b.comp.clips.count
        #expect(try b.ok(["op": "batch", "ops": [sky]]).message.contains("Nothing was added") && b.comp.clips.count == count)
        b.ok(["op": "batch", "ops": [["op": "add_generator", "generator": "rain", "at": 0, "duration": 2], ["op": "add_generator", "generator": "rain", "at": 0, "duration": 2]]])
        #expect(try b.comp.clips.count == count + 2)
        #expect(a != c)
    }

    /// `<the new words>` in an answer stands for words. It was sent as it stood, and was in the video.
    @Test func placeholdersAreNoWords() throws {
        let b = try film(words: false, song: false), t = b.ok(["op": "add_text", "text": "SALE"]).clip
        b.no(["op": "set", "clip": .string(t), "set": ["text": "<the new words>"]], "only stands for")
        b.no(["op": "add_text", "text": "<your words>", "at": 4], "only stands for")
        #expect(try b.clip(t).says == "SALE")
        // (What somebody really wants to say between these signs is no placeholder.)
        b.ok(["op": "set", "clip": .string(t), "set": ["text": "<3"]])
        #expect(try b.clip(t).says == "<3")
    }

    // MARK: Covered, and backgrounds

    @Test func wordsBehindSomething() throws {
        let b = try film(words: false, song: false)
        let t = b.ok(["op": "add_text", "text": "Hello World", "at": 0, "duration": 5]).clip, s = b.ok(["op": "add_shape", "shape": "rectangle", "at": 0, "duration": 5, "size": "400, 200", "color": "black"])
        let front = "move {\"clip\": \"\(t)\", \"lane\": \"front\"}"
        #expect(s.warnings.contains { $0.contains(front) }, "\(s.all)")
        #expect(b.ok(["op": "check"]).message.contains("covers all of it. → \(front)"))
        b.ok(["op": "move", "clip": .string(t), "lane": "front"])
        #expect(!b.ok(["op": "check"]).message.contains("covers"))
        // Once is enough: it doesn't go one lane higher each time. The same for both together, for the back, and for a title of several clips.
        let high = try b.clip(t).lane, both = JSON.string("\(t), \(s.clip)")
        #expect(b.ok(["op": "move", "clip": .string(t), "lane": "front"]).message.hasSuffix("on lane \(high) as before, in front of everything else."))
        for call: JSON in [["op": "set", "clip": .string(t), "set": ["lane": "top"]], ["op": "move", "clip": both, "lane": "front"]] { #expect(b.ok(call).message.hasPrefix("Nothing")) }
        #expect(try b.clip(t).lane == high)
        let title = b.ok(["op": "add_title", "title": "lowerThird", "texts": ["Ada", "Guide"], "at": 1, "duration": 3]).clip
        for (id, end) in [(t, "back"), (title, "back"), (title, "front"), (t, "front")] {
            #expect(!b.ok(["op": "move", "clip": .string(id), "lane": .string(end)]).message.hasPrefix("Nothing"))
            #expect(b.ok(["op": "move", "clip": .string(id), "lane": .string(end)]).message.hasPrefix("Nothing moved"))
        }
        #expect(b.ok(["op": "add_solid", "color": "black", "duration": 3, "end": "end"]).warnings.contains { $0.contains("hides the main lane") })
        // Signs are words, too: "!!!" isn't "???".
        let c = try film(words: false, song: false)
        c.ok(["op": "add_text", "text": "!!!", "position": "center"])
        c.ok(["op": "add_text", "text": "???", "position": "center"])
        #expect(!c.ok(["op": "check"]).message.contains("say the same"))
    }

    /// “red to blue” asked for a background, and the answer changed the colors of all clips.
    @Test func backgroundsInColors() throws {
        let b = try film(words: false, song: false)
        let k = try b.clip(b.ok(["op": "add_generator", "generator": "red to blue"]).clip), e = try #require(k.effects.first)
        #expect(e.type == "gradient" && e.params["color1"]?.value.color == RGBA(hex: 0xFF0000) && e.params["color2"]?.value.color == RGBA(hex: 0x0000FF))
        let g = try #require(b.clip(b.ok(["op": "add_generator", "generator": "red to blue", "settings": ["color2": "white"]]).clip).effects.first)
        #expect(g.params["color1"]?.value.color == RGBA(hex: 0xFF0000) && g.params["color2"]?.value.color == RGBA("white"))
        for w in ["sunset colors", "sunset"] { #expect(!b.run(["op": "add_generator", "generator": .string(w)]).all.contains("apply_look")) }
    }

    // MARK: Transitions and beats

    @Test func theOtherTransitionsStay() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_transition", "clip": "c2", "transition": "glitch"])
        let r = b.ok(["op": "add_transition", "clip": "c3", "transition": "dip to white", "duration": 0.4])
        // The call for the plain ones leaves the others alone, and has the color and the length of this one.
        #expect(r.message.contains(##""clip": "c4, c5", "side": "start", "duration": 0.4, "settings": {"color": "#FFFFFF"}"##), "\(r.message)")
        b.ok(["op": "add_transition", "clip": "c4, c5", "side": "start", "transition": "dipToColor"])
        #expect(try ["c2", "c3", "c4", "c5"].map { try b.clip($0).transitionIn?.type } == ["glitchCut", "dipToColor", "dipToColor", "dipToColor"])
        b.ok(["op": "undo"])
        let all = b.ok(["op": "add_transition", "clip": "all", "transition": "crossfade"])
        #expect(all.warnings.contains { $0.contains("took the place of Glitch Cut and Dip to Color at c2 and c3") && $0.contains(#""clip": "c4, c5""#) }, "\(all.all)")
        #expect(!b.ok(["op": "add_transition", "clip": "all", "transition": "wipe", "every": 2]).message.contains("Still plain"))
        // Every second one, and what somebody put on a single cut stays there.
        b.ok(["op": "remove_transition", "clip": "all"])
        b.ok(["op": "add_transition", "clip": "c2", "transition": "wipe"])
        b.ok(["op": "add_transition", "clip": "all", "transition": "wipe", "every": 2])
        #expect(try ["c2", "c3", "c4", "c5"].map { try b.clip($0).transitionIn != nil } == [true, true, false, true])
    }

    /// Taken off is the cut that is named, and the answer says which it was.
    @Test func whichTransitionGoes() throws {
        let b = try Bench.colors()
        b.ok(["op": "add_transition", "clip": "all", "transition": "crossfade"])
        func left(_ call: JSON) throws -> String {
            b.ok(.object((call.object ?? [:]).merging(["op": "remove_transition"]) { a, _ in a }))
            let l = try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted().joined(separator: " ")
            b.ok(["op": "undo"])
            return l
        }
        let at = try b.clip("c3").start, all = "c2 c3 c4 c5"
        for call: JSON in [["at": .number(at)], ["time": .number(at)], ["between": ["c2", "c3"]], ["clip": "c2, c3"], ["from_clip": "c2", "to_clip": "c3"], ["clip": "c3", "side": "start"]] { #expect(try left(call) == "c2 c4 c5", "\(call.string())") }
        #expect(try left(["clip": "c3"]) == "c2 c5" && left(["clip": "all", "except": "c3"]) == "c3 c4" && left(["transition": "all"]) == "")
        b.no(["op": "remove_transition", "at": 60], "There is no transition near", "c1 → c2 at")
        let r = b.ok(["op": "remove_transition", "clip": "c3"])
        #expect(r.message.contains("Removed 2 transitions: c2 → c3 at") && r.message.contains(#"undo, then remove_transition {"project": "trip", "clip": "c3", "side": "start"}"#), "\(r.message)")
        b.ok(["op": "undo"])
        // As a kind of transition “none” is for the cut that add_transition is about.
        b.ok(["op": "add_transition", "clip": "c3", "transition": "none"])
        #expect(try b.clip("c3").transitionIn == nil && b.clip("c4").transitionIn != nil)
        b.ok(["op": "undo"])
        b.no(["op": "add_transition", "clip": "all", "transition": "none", "every": 2], #""clip": "c3, c5", "side": "start""#)
        #expect(try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted().joined(separator: " ") == all)
        // The first clip has nothing before it, and what is offered for the start of the video is no crossfade.
        b.ok(["op": "remove_transition", "clip": "all"])
        #expect(b.ok(["op": "add_transition", "clip": "c1", "transition": "crossfade"]).warnings.contains { $0.contains("fade from black") })
    }

    /// "2.0" were twenty beats.
    @Test func beatsAreNumbers() throws {
        let b = try Bench.trip(), files: JSON = .list([Material.beach.path, Material.street.path])
        func shots(_ beats: JSON) throws -> Double {
            b.ok(["op": "cut_to_beat", "music": .string(Material.song.path), "media": files, "duration": 8, "beats": beats, "replace": true])
            return try #require(try b.comp.clips.filter { $0.lane == 0 }.map(\.duration).max())
        }
        let two = try shots(2)
        #expect(b.run(["op": "cut_to_beat", "music": .string(Material.song.path), "media": files, "duration": 8, "beats": "2-4", "replace": true]).warnings.contains { $0.contains("“2-4” was read as 2") })
        #expect(try abs(shots("2.0") - two) < 0.05 && abs(shots("1 bar") - two * 2) < 0.1 && shots(0.5) < two)
    }

    /// Some models say it with other words, twice, or name nothing but what is to stay.
    @Test func otherWordsForWhatStays() throws {
        let b = try film(), beach = try id("beach", b), hello = try id("Hello", b), song = try id("song", b)
        for word in ["exclude_clips", "all_except", "skip", "omit", "ignore", "preserve", "without"] {
            b.ok(.object(["op": "delete_clips", "clip": "all", word: .string(beach)]))
            #expect(try b.comp.clips.map(\.id) == [beach], "\(word)")
            b.ok(["op": "undo"])
        }
        b.ok(["op": "delete_clips", "clip": "all", "except": .string(beach), "skip": .string(hello)])
        #expect(try left(b) == ["beach", "Hello"])
        b.ok(["op": "undo"])
        b.ok(["op": "delete_range", "from": 1, "to": 4, "skip": "music", "exclude": .string(hello)])
        #expect(try b.clip(song).duration == 9 && b.clip(hello).duration == 3)
        b.ok(["op": "undo"])
        b.ok(["op": "set", "clip": "texts", "without": .string(hello), "set": ["size": 40]])
        #expect(try b.clip(hello).prop("size").value.number != 40 && b.clip(id("World", b)).prop("size").value.number == 40)
        let r = b.ok(["op": "set", "except": .string(beach), "set": ["opacity": 50]])
        #expect(try b.clip(beach).prop("opacity").value.number == 100 && b.clip(hello).prop("opacity").value.number == 50)
        #expect(r.warnings.contains { $0.contains("No “clip” was named, so this was read as all clips but") }, "\(r.warnings)")
    }

    /// The cuts beside a clip that is left out stay as they are, and the answer names them.
    @Test func cutsBesideWhatStays() throws {
        let b = try Bench.colors()
        func with() throws -> [ID] { try b.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted() }
        let r = b.ok(["op": "add_transition", "clip": "all", "except": "c3", "transition": "crossfade"])
        #expect(try with() == ["c2", "c5"])
        #expect(r.message.contains("2 of the 4 cuts on the main lane have one now. Left as they were: c2 → c3 at") && r.message.contains(#"To have it where c4 begins as well: add_transition {"#), "\(r.message)")
        b.ok(["op": "undo"])
        b.ok(["op": "add_transition", "clip": "all", "except": "c3", "transition": "crossfade", "side": "start"])
        #expect(try with() == ["c2", "c4", "c5"])
        b.ok(["op": "undo"])
        let none = b.no(["op": "add_transition", "clip": "all", "except": "c2, c4", "transition": "crossfade"], "belong to what is left out", #""clip": "c3, c5", "side": "start""#)
        #expect(try with().isEmpty && !none.message.contains("except"))
        #expect(!b.run(["op": "remove_transition", "clip": "all", "except": "c3"]).message.contains("left out"))
        // The song isn't faded either.
        let f = try film(), song = try id("song", f), street = try id("street", f)
        f.ok(["op": "add_transition", "clip": "all", "except": "music", "transition": "fade to black", "at": "end"])
        #expect(try f.clip(song).prop("fadeOut").value.number == 0 && f.clip(street).transitionOut != nil)
        // "every" is about the clips that were named.
        f.ok(["op": "add_transition", "clip": .string(street), "transition": "crossfade"])
        f.ok(["op": "add_transition", "clip": "lane 1", "transition": "crossfade", "every": 2])
        #expect(try f.clip(street).transitionIn != nil)
        // Three texts are like two.
        f.ok(["op": "add_text", "text": "Third", "at": 4.2, "duration": 1])
        #expect(f.ok(["op": "add_transition", "clip": "texts", "transition": "wipe"]).message.contains("on 3 places: the start of"))
    }

    /// Below the pictures nothing gets into their row, and what is on lanes keeps its times.
    @Test func lanesAboveAndBelow() throws {
        let b = try film(), hello = try id("Hello", b), song = try id("song", b)
        func row() throws -> [Double] { try b.comp.clips.filter { $0.name == "beach" || $0.name == "street" }.map(\.start) }
        b.no(["op": "move", "clip": .string(hello), "lane": "down"], "is on lane 1, right above the main lane", #""lane": 0}"#, #""lane": "back"}"#)
        b.ok(["op": "set", "clip": "videos", "set": ["lane": 4]])
        #expect(try row() == [0, 6])
        b.ok(["op": "undo"])
        for call: JSON in [["op": "set", "clip": .string(song), "set": ["lane": 4]], ["op": "move", "clip": .string(song), "lane": 4]] {
            let r = b.ok(call)
            #expect(r.message.hasPrefix("Nothing ") && r.warnings.contains { $0.contains("Sounds stay on the lanes below the pictures") }, "\(r.all)")
        }
        // Beside a picture it goes there all the same.
        let bell = b.ok(["op": "add_clip", "media": .string(Material.voice.path), "at": 0, "duration": 2]).clip, street = try id("street", b)
        for (side, lane, start) in [("after", 0, 9), ("before", "main", 4)] as [(String, JSON, Double)] {
            let r = b.ok(["op": "move", "clip": .string(bell), .init(side): .string(street), "lane": lane])
            #expect(try b.clip(bell).start == start && row() == [0, 6] && r.warnings.contains { $0.contains("Sounds stay on the lanes below the pictures, so \(bell) is on lane ") }, "\(r.all)")
        }
        b.ok(["op": "delete_clips", "clip": .string(bell)])
        b.ok(["op": "add_title", "title": "Lower Third", "texts": ["Ada", "Host"], "at": 2, "duration": 3])
        let ada = try id("Ada", b), title = try Titles.parts(ada, b.comp).map(\.id)
        for call: JSON in [["op": "move", "clip": "Ada", "lane": "back"], ["op": "set", "clip": "Ada", "set": ["lane": -1]]] {
            let r = b.ok(call)
            #expect(try row() == [0, 6] && title.allSatisfy { try b.clip($0).lane < 0 }, "\(call.string())")
            #expect(r.warnings.contains { $0.hasPrefix("The title \(title[0])–\(title[title.count - 1]) “Ada” can't be seen: ") && $0.contains(#"move {"clip": "\#(ada)", "lane": "front"}"#) }, "\(r.all)")
            let back = b.ok(["op": "move", "clip": .string(ada), "lane": "front"])
            #expect(try title.allSatisfy { try b.clip($0).lane > 0 } && !back.all.contains("can't be seen"), "\(back.all)")
        }
        // Into the row of the main lane: who had to make room is told by both.
        for call: JSON in [["op": "move", "clip": .string(hello), "lane": 0], ["op": "set", "clip": .string(hello), "set": ["lane": 0]]] {
            #expect(b.ok(call).warnings.contains { $0.contains("others moved as well: ") }, "\(call.string())")
            b.ok(["op": "undo"])
        }
    }

    /// The calls in an answer leave out the same, and what is said of it is true.
    @Test func offersLeaveOutTheSame() throws {
        let b = try film(), street = try id("street", b)
        b.no(["op": "trim", "clip": "videos", "end": 5, "except": "music"], #"delete_range {"from": 5, "to": "end", "keep": "music"}"#)
        b.no(["op": "delete_clips", "clip": "videos", "from": 1, "to": 4, "except": .string(street)], #"delete_range {"from": 1, "to": 4, "keep": "\#(street)"}"#)
        #expect(b.ok(["op": "trim", "clip": "videos", "start": 1, "end": 4, "except": .string(street)]).all.contains(#"undo, then delete_range {"from": 1, "to": 4, "keep": "\#(street)"}"#))
        b.ok(["op": "undo"])
        #expect(!b.no(["op": "delete_clips", "clip": "all", "at": 2, "except": "music"], "To do it all the same").message.contains("whole timeline"))
        b.no(["op": "delete_clips", "clip": "texts", "from": 4.5, "to": 5.5], "none of these is in 0:04.50–0:05.50")
        #expect(!b.ok(["op": "add_effect", "clip": "all", "except": .string(street), "effect": "cinema bars"]).all.contains("has no setting"))
        b.no(["op": "move", "clip": "all", "except": .string(street)], #"set {"clip": "all", "except": "\#(street)", "position": "top right"}"#)
        b.ok(["op": "split", "clip": .string(street), "at": 8])
        #expect(b.ok(["op": "add_transition", "clip": "all", "except": "music", "transition": "fade to black"]).all.contains(#"undo, then add_transition {"project": "trip", "transition": "fade to black", "at": "end", "except": "music"}"#))
        #expect(b.ok(["op": "add_transition", "at": "end", "transition": "fade to black", "except": ["music", .string(street)]]).all.contains("so this was read as all clips but “music” and “\(street)”."))
        // Clips of the main lane can't be moved together to a time: nothing of the kind is offered.
        #expect(!b.ok(["op": "set", "clip": "all", "set": ["start": 3]]).all.contains("To move them together"))
    }

    /// Short sentences about several clips at once.
    @Test func whatHoldsForAllOfThem() throws {
        let b = try film(), hello = try id("Hello", b), world = try id("World", b), song = try id("song", b)
        b.ok(["op": "trim", "clip": .string(world), "duration": 2])
        #expect(b.ok(["op": "delete_clips", "clip": "street"]).warnings.contains { $0.contains(" go on up to 3 s after the last picture") })
        #expect(b.ok(["op": "delete_clips", "clip": "beach"]).message.hasSuffix("The main lane is empty now."))
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        b.ok(["op": "animate", "clip": .string(hello), "property": "opacity", "from": 0, "to": 100, "duration": 1])
        #expect(b.ok(["op": "set", "clip": .string(hello), "set": ["opacity": 40]]).message == "\(hello) “Hello”: opacity is 40% now, all the time.")
        let r = b.ok(["op": "reverse", "clip": "all"])
        #expect(try b.clip(song).playsBackwards && r.warnings.contains { $0.contains("are text clips") }, "\(r.all)")
        #expect(b.ok(["op": "set", "clip": "all", "set": ["speed": 2]]).warnings.contains { $0.contains("Change their “duration” instead") })
        #expect(b.ok(["op": "set", "clip": "beach", "set": ["color": "blue"]]).warnings.contains { $0.contains("the picture looks as before") })
    }

    /// What wasn't running at the time of a cut isn't among its parts.
    @Test func onlyWhatWasCut() throws {
        // (The time can stand behind the clip.)
        let c = try Bench.colors()
        c.ok(["op": "split", "clip": "c2 at 3"])
        #expect(try c.clip("c2").end == 3 && c.comp.clips.contains { $0.start == 3 && $0.end == 4 })
        c.ok(["op": "move", "clip": "c6 to 3", "lane": 2])
        #expect(try c.clip("c6").start == 3 && c.clip("c6").lane == 2)
        c.ok(["op": "move", "clip": "c5 before c1"])
        #expect(try c.clip("c5").start == 0 && c.clip("c1").start == 2)
        let b = try film(), beach = try id("beach", b), street = try id("street", b)
        let all = b.ok(["op": "split", "clip": "all", "at": 3])
        #expect(all.message.hasPrefix("Cut 3 times: ") && !all.message.contains("street") && !all.message.contains("World") && all.warnings.isEmpty, "\(all.all)")
        b.ok(["op": "undo"])
        let two = b.ok(["op": "split", "clip": .string("\(beach), \(street)"), "at": 3])
        #expect(two.message.hasPrefix("Cut once: \(beach) ") && !two.message.contains("street") && two.warnings == ["\(street) “street” isn't running there and stayed as it is."], "\(two.all)")
    }

    /// Answers write clips with their names and cuts with an arrow, and models send that back. All of them are meant, and the cut is that one.
    @Test func namesAsAnswersWriteThem() throws {
        let b = try film(), beach = try id("beach", b), street = try id("street", b), hello = try id("Hello", b), world = try id("World", b), song = try id("song", b)
        b.ok(["op": "add_title", "title": "Lower Third", "texts": ["Salt & Pepper", "Host"], "at": 2, "duration": 3])
        let title = try Titles.grouped(Titles.parts(id("Salt & Pepper", b), b.comp), b.comp)[0].name, all = try Set(b.comp.clips.map(\.id))
        func gone(_ clip: String) throws -> Set<ID> {
            b.ok(["op": "delete_clips", "clip": .string(clip)])
            let l = try all.subtracting(b.comp.clips.map(\.id))
            b.ok(["op": "undo"])
            return l
        }
        for s in ["\(hello) “Hello” and \(world) “World”", "\(hello) \"Hello\", \(world) \"World\"", "\(hello): Hello, \(world): World", "\(hello) / \(world)", "\(hello)|\(world)", "\(hello) und \(world)", "Hello (\(hello)), “World” (\(world))", "clip ids \(hello), \(world)", "both \(hello) and \(world)", "\(hello) and World",
                  "\(hello) text “Hello” 0:01.00–0:04.00\n\(world) text “World” 0:06.00–0:09.00"] { #expect(try gone(s) == [hello, world], "\(s)") }
        #expect(try gone("\(hello), \(world) and the song") == [hello, world, song])
        let whole = try Set(Titles.parts(id("Salt & Pepper", b), b.comp).map(\.id))
        for s in [title, title.prefix(1).uppercased() + title.dropFirst()] { #expect(try gone(s) == whole, "\(s)") }
        for s in ["\(hello) “Hello” and \(title)", "\(title) and \(hello) “Hello”"] { #expect(try gone(s) == whole.union([hello]), "\(s)") }
        for s in ["\(hello)", "\(hello) “Hello”", "\(hello) text “Hello” 0:01.00–0:04.00 [effects: glow (e8)]", "\(hello), not \(world)", "clip \(hello)", "\(hello) at 0:01.00", "\(hello) | text | Hello", "Hello (\(hello))", "clip_id: \(hello)", "\(hello) over \(beach)", "\(hello) “Hello” (it lies on \(beach))"] { #expect(try gone(s) == [hello], "\(s)") }
        // The cut that is written is the one behind the first clip.
        let c = try Bench.colors()
        func with() throws -> [ID] { try c.comp.clips.filter { $0.transitionIn != nil }.map(\.id).sorted() }
        for call: JSON in [["clip": "c2 → c3"], ["clip": "c2 “Solid” → c3 “Solid”"], ["clip": "c2 → c3 at 0:04.00"], ["clip": "c2 -> c3"], ["clip": "between c2 and c3"], ["at": "c2 → c3 at 0:04.00"]] {
            c.ok(.object((call.object ?? [:]).merging(["op": "add_transition", "transition": "wipe"]) { a, _ in a }))
            #expect(try with() == ["c3"], "\(call.string())")
            c.ok(["op": "undo"])
            c.ok(["op": "add_transition", "clip": "all", "transition": "wipe"])
            c.ok(.object((call.object ?? [:]).merging(["op": "remove_transition"]) { a, _ in a }))
            #expect(try with() == ["c2", "c4", "c5"], "\(call.string())")
            c.ok(["op": "undo"]); c.ok(["op": "undo"])
        }
        c.no(["op": "delete_clips", "clip": "c2 → c3"], "is the cut between two clips", #"remove_transition {"clip": "c2, c3"}"#, #"delete_clips {"project": "trip", "clip": "c2, c3"}"#)
        #expect(try b.clip(beach).id == beach && b.clip(street).id == street)
    }

    /// Behind an id can stand that only a part is meant, or another clip.
    @Test func whatStandsBehindAnID() throws {
        let b = try film(), beach = try id("beach", b), street = try id("street", b), hello = try id("Hello", b), world = try id("World", b)
        for (said, way) in [("audio", #"set {"clip": "\#(beach)", "set": {"muted": true}}"#), ("effects", #"remove_effect {"clip": "\#(beach)", "effect": "all"}"#), ("transition", #"remove_transition {"clip": "\#(beach)"}"#), ("from 1 to 3", #"delete_range {"from": 1, "to": 3}"#),
                            ("0:01.00–0:03.00", #"delete_range {"from": 1, "to": 3}"#), ("after 4", #"delete_range {"from": 4, "to": 6}"#), ("last 2 seconds", #"delete_range {"from": 4, "to": 6}"#), ("first half", #"delete_range {"from": 0, "to": 3}"#),
                            ("beginning", "delete_range {"), ("from 1 to 2 and 4 to 5", "delete_range {")] { b.no(["op": "delete_clips", "clip": .string("\(beach) \(said)")], way, #""clip": "\#(beach)"}"#) }
        for (k, v) in [("audio", true), ("only", "audio"), ("part", "sound")] as [(String, JSON)] { b.no(.object(["op": "delete_clips", "clip": .string(beach), k: v]), "To take only its sound away: set {") }
        for said in ["or \(world)", "World", "“Hello” or \(world)", "“Hello” \(world) “World”"] { b.no(["op": "delete_clips", "clip": .string("\(hello) \(said)")], "names \(hello) “Hello” and \(world) “World”", #""clip": "\#(hello), \#(world)"}"#) }
        for more in [["clip": .string("\(hello) after 5")], ["clip": .string(hello), "from": 5]] as [[String: JSON]] { b.no(.object(["op": "delete_clips"].merging(more) { $1 }), "nothing of it is after 0:05.00. To delete all of it: delete_clips {") }
        // One end alone can be counted from the start of the clip.
        b.no(["op": "delete_clips", "clip": .string("\(street) before 2")], #"delete_range {"from": 6, "to": 8}"#)
        b.no(["op": "delete_clips", "clip": .string(street), "from": 2], #"delete_range {"from": 8, "to": 9}"#)
        b.no(["op": "delete_clips", "clip": .string("the last second of \(hello)")], #"split {"at": "3", "clip": "\#(hello)"}, then delete_clips with that part"#)
        for list in [["\(hello)", "\(beach) audio"], .string("\(hello), \(beach) audio")] as [JSON] { b.no(["op": "delete_clips", "clip": list], "“\(beach) audio” is only a part of", #""clip": "\#(hello), \#(beach)"}"#) }
        #expect(try left(b) == ["song", "beach", "street", "Hello", "World"])
        b.ok(["op": "add_effect", "clip": .string(hello), "effect": "glow"])
        let glow = try #require(try b.clip(hello).effects.first).id
        for said in ["\(hello) \(glow)", "the glow on \(hello)", "\(hello) (Glow)"] { b.no(["op": "delete_clips", "clip": .string(said)], #"To take only that effect off: remove_effect {"clip": "\#(hello)", "effect": "\#(glow)"}"#) }
        b.ok(["op": "undo"])
        for said in ["(first clip)", "video “beach” 0:00.00–0:06.00 (from 0:00.00 of its file) {volume 50%} <from \(hello) with Wipe 0.7 s>"] {
            #expect(b.ok(["op": "delete_clips", "clip": .string("\(beach) \(said)")]).message.hasPrefix("Deleted \(beach) “beach”."), "\(said)")
            b.ok(["op": "undo"])
        }
        // What changes nothing for good is done, and told.
        let r = b.ok(["op": "set", "clip": .string("\(beach) from 1 to 3"), "set": ["opacity": 50]])
        #expect(r.warnings == ["“\(beach) from 1 to 3” was read as \(beach) “beach”."])
        #expect(b.ok(["op": "set", "clip": .string("\(beach) video “beach” 0:00.00–0:06.00"), "set": ["opacity": 60]]).warnings.isEmpty)
        // The sound of a video is a part of it, too, until it is on a lane of its own.
        b.no(["op": "delete_clips", "clip": .string(beach), "keep": "audio"], "is in the video itself", "detach_audio {", "delete_clips {")
        let song = try id("song", b)
        b.no(["op": "delete_clips", "clip": "all", "keep_audio": true], #"detach_audio {"clip": "\#(beach)"}, then delete_clips {"clip": "\#(beach), \#(hello), \#(street), \#(world)"}"#)
        b.ok(["op": "delete_clips", "clip": .string(song)])
        b.no(["op": "delete_clips", "clip": "all", "keep": "audio"], #"detach_audio {"clip": "\#(beach)"}"#)
        b.ok(["op": "undo"])
        b.ok(["op": "detach_audio", "clip": .string(beach)])
        let own = try #require(try b.comp.clips.first { $0.kind == .audio && $0.link != nil }).id
        for said in ["\(beach) audio", "\(beach)'s audio", "the sound of \(beach)"] { b.no(["op": "delete_clips", "clip": .string(said)], "“\(said)” is only a part of", #"To take only its sound away: delete_clips {"clip": "\#(own)"}"#) }
        b.no(["op": "delete_clips", "clip": .string("\(beach) and the audio")], #"For its own: delete_clips {"project": "trip", "clip": "\#(beach), \#(own)"}"#, #"For every sound: delete_clips {"project": "trip", "clip": "\#(beach), \#(song), \#(own)"}"#)
        for said in ["and its audio", "with sound"] {
            b.ok(["op": "delete_clips", "clip": .string("\(beach) \(said)")])
            #expect(try Set(left(b)) == ["song", "street", "Hello", "World"] && b.comp.clip(own) == nil, "\(said)")
            b.ok(["op": "undo"])
        }
        // (What was named beside a kind stays in the call for all of that kind.)
        let sounds = try b.comp.clips.filter { $0.kind == .audio }.map(\.id)
        #expect(sounds.contains { b.no(["op": "delete_clips", "clip": .string("\(hello), audio")]).message.contains(#""clip": "\#(hello), \#($0), "#) })
        // For what doesn't delete that sound is the clip.
        b.ok(["op": "set", "clip": .string("the sound of \(beach)"), "set": ["volume": 50]])
        b.ok(["op": "set", "clip": .string("\(beach) audio"), "set": ["pan": 20]])
        #expect(try b.clip(own).prop("volume").value.number == 50 && b.clip(own).prop("pan").value.number == 20 && b.clip(beach).prop("volume").value.number == 100)
        b.ok(["op": "delete_clips", "clip": .string(beach), "keep": "audio"])
        #expect(try b.clip(own).kind == .audio)
    }

    /// The names of transitions lie in the names of effects: "transition": "rgb" put the effect RGB Split on every clip.
    @Test func aTransitionIsLookedForAmongTransitions() throws {
        let b = try Bench.colors()
        for (said, name) in ["rgb": "RGB Swipe", "chromatic aberration": "Glitch Cut", "halftone": "Halftone Dots", "dither": "Dither", "kaleidoscope": "Kaleidoscope", "heat": "Heat", "chrome": "Chrome", "film": "Film", "checker": "Checker", "sliding": "Slide", "color": "Dip"] {
            let r = b.ok(["op": "add_transition", "clip": "c2", "transition": .string(said)])
            #expect(r.message.hasPrefix(name) && r.message.contains(" on c1 → c2"), "\(said): \(r.all)")
            #expect(try b.comp.clips.allSatisfy(\.effects.isEmpty), "\(said)")
            b.ok(["op": "undo"])
        }
    }

    /// What an effect is called goes before a look that only has one of the words in it: “old VHS tape” was “Old Postcard”.
    @Test func anEffectInsteadOfALook() throws {
        let b = try Bench.colors(), r = b.ok(["op": "apply_look", "clip": "c1", "look": "old VHS tape"])
        #expect(try b.clip("c1").effects.map(\.type) == ["vhs"] && r.warnings.contains { $0.contains("has “VHS Tape” in it, which is an effect") }, "\(r.all)")
        // A look by its name, and words that only look like one, are looks.
        #expect(b.ok(["op": "apply_look", "clip": "c2", "look": "Golden Reel"]).message.contains("Golden Reel"))
        #expect(b.ok(["op": "describe_effect", "effect": "all"]).message.contains("vhs, crt"))
    }
}
