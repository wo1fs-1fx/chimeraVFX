@testable import EditAgent
import EditCore
import Foundation
import Testing

/// Agents name one clip, and what is linked to it goes along: a picture's sound stays in step, a title stays whole. Sound that was taken off
/// can still be edited on its own.
@Suite struct LinkTests {
    /// Three takes a, b and c. The sound of the second one, s, has a lane of its own, and a title of two parts, t and u, lies over it.
    private func film(fps: Double = 30, _ more: (inout Project) -> Void = { _ in }) throws -> Bench {
        let b = Bench()
        var p = Project(id: "trip", name: "Trip", width: 640, height: 360, fps: fps)
        p.media = [MediaItem(id: "m1", name: "take.mov", kind: .video, path: "/nowhere/take.mov", duration: 60, width: 1280, height: 720, fps: fps, hasAudio: true)]
        let at = p.comps[0].snapToFrame
        func clip(_ id: ID, _ kind: ClipKind, _ a: Double, _ z: Double, lane: Int = 0, from: Double = 0, link: ID? = nil) -> Clip {
            var k = Clip(id: id, kind: kind, name: "Clip \(id)", lane: lane, start: at(a), duration: at(z) - at(a))
            if kind.hasSourceTime { k.media = "m1"; k.sourceIn = from }
            k.link = link
            return k
        }
        p.comps[0].clips = [clip("a", .video, 0, 4, from: 10), clip("b", .video, 4, 8, from: 20, link: "l1"), clip("c", .video, 8, 12, from: 30), clip("s", .audio, 4, 8, lane: -1, from: 20, link: "l1"),
                            clip("t", .text, 5, 7, lane: 1, link: "l2"), clip("u", .shape, 5.5, 7, lane: 2, link: "l2")]
        p.comps[0].clips[1].muted = true
        p.counter = 100
        more(&p)
        try b.store.create(p)
        return b
    }

    /// Clips that are linked play the same moment of their file, and everything lies on whole frames.
    private func check(_ b: Bench, pairs: Int, _ what: String, at place: SourceLocation = #_sourceLocation) throws {
        let c = try b.comp
        var n = 0
        for k in c.clips {
            // (Files keep six decimals.)
            #expect(abs(c.snapToFrame(k.start) - k.start) < 1e-5 && abs(c.snapToFrame(k.duration) - k.duration) < 1e-5, "\(what): \(k.id) \(k.start), \(k.duration) long", sourceLocation: place)
            guard k.kind == .audio, let v = c.clips.first(where: { $0.kind == .video && $0.link == k.link && k.link != nil && $0.start < k.end - 0.01 && $0.end > k.start + 0.01 }) else { continue }
            n += 1
            for t in [0, 0.5, 0.99] { #expect(abs(k.sourceTime(at: v.start - k.start + t) - v.sourceTime(at: t)) < 1e-4, "\(what): \(v.id) and \(k.id) after \(t) s", sourceLocation: place) }
            #expect(abs(k.end - v.end) < 1e-4, "\(what): \(v.id) ends at \(v.end), \(k.id) at \(k.end)", sourceLocation: place)
        }
        #expect(n == pairs, "\(what)", sourceLocation: place)
    }

    @Test func pictureAndSoundStayInStep() throws {
        for fps in [30, 29.97] {
            let b = try film(fps: fps)
            for (json, pairs) in [
                (["op": "split", "at": 6], 2), (["op": "split", "clip": "b", "at": "5, 7"], 3),
                (["op": "trim", "clip": "b", "duration": 3], 1), (["op": "trim", "clip": "b", "start": 5], 1), (["op": "trim", "clip": "b", "in": 21, "out": 23.5], 1), (["op": "trim", "clip": "b", "end": "+2"], 1),
                (["op": "move", "clip": "b", "after": "c"], 1), (["op": "move", "clip": "b", "to": 0], 1), (["op": "move", "clip": "b", "lane": 3, "to": 20], 1), (["op": "move", "clip": "b, a", "after": "c"], 1),
                (["op": "set", "clip": "b", "set": ["speed": 2]], 1), (["op": "set", "clip": "b", "set": ["speed": 0.7, "in": 25]], 1), (["op": "set", "clip": "b", "set": ["duration": 2.5]], 1), (["op": "set", "clip": "b", "set": ["start": 30, "lane": 2]], 1),
                (["op": "set", "clip": "b", "set": ["reversed": true]], 1), (["op": "reverse", "clip": "b"], 1),
                (["op": "slip", "clip": "b", "by": -1.5], 1), (["op": "slip", "clip": "b", "by": 100], 1),
                (["op": "speed_ramp", "clip": "b", "style": "hero"], 1),
                (["op": "freeze_frame", "clip": "b", "at": 6, "duration": 1], 2),
                (["op": "duplicate", "clip": "b"], 2), (["op": "duplicate", "clip": "b", "count": 3, "to": 1], 4), (["op": "duplicate", "clip": "b", "lane": 3], 1),
                (["op": "delete_range", "from": 5, "to": 6.5], 2), (["op": "delete_range", "from": 3, "to": 5], 1),
                (["op": "delete_clips", "clip": "a"], 1),
                (["op": "set_project", "fps": 24], 1),
            ] as [(JSON, Int)] {
                b.ok(json)
                try check(b, pairs: pairs, "\(json) at \(fps)")
                b.ok(["op": "undo"])
            }
            // One after the other.
            for json in [["op": "speed_ramp", "clip": "b", "style": "pulse"], ["op": "reverse", "clip": "b"], ["op": "clear_animation", "clip": "b", "property": "timeRemap"], ["op": "set", "clip": "b", "set": ["speed": 1.5]], ["op": "trim", "clip": "b", "start": "+0.4"]] as [JSON] {
                b.ok(json)
                try check(b, pairs: 1, "then \(json) at \(fps)")
            }
        }
    }

    /// Cut at the same time they are linked on each side, not across the cut, and the answer says what else was cut.
    @Test func bothSidesOfACut() throws {
        for json in [["op": "split", "clip": "b", "at": "5, 7"], ["op": "split", "clip": "b, s", "at": "5, 7"], ["op": "delete_range", "from": 5, "to": 6]] as [JSON] {
            let b = try film(), r = b.ok(json), c = try b.comp
            let groups = Dictionary(grouping: c.clips.filter { $0.media != nil && $0.link != nil }) { $0.link! }
            #expect(groups.count == (r.message.contains("Took out") ? 2 : 3) && groups.values.allSatisfy { $0.count == 2 && abs($0[0].start - $0[1].start) < 1e-6 }, "\(json): \(groups.mapValues { $0.map(\.id) })")
        }
        let b = try film(), r = b.ok(["op": "split", "at": 6])
        #expect(r.clips.count == 2 && r.message.contains("belongs to it was cut there too"))
        // The same command gives the same ids.
        let cuts = try (0..<4).map { _ in let b = try film(); b.ok(["op": "delete_range", "from": 5, "to": 6]); return try b.comp.clips.map(\.id) }
        #expect(Set(cuts).count == 1)
    }

    /// Named together, each is changed once.
    @Test func bothNamed() throws {
        let b = try film()
        b.ok(["op": "trim", "clip": "b, s", "end": "-0.5"])
        #expect(try b.clip("b").duration == 3.5 && b.clip("s").duration == 3.5)
        b.ok(["op": "set", "clip": "b, s", "set": ["speed": 2]])
        b.ok(["op": "reverse", "clip": "b, s"])
        #expect(try b.clip("b").reversed && b.clip("s").reversed && b.clip("b").duration == b.clip("s").duration)
        try check(b, pairs: 1, "both")
    }

    /// Sound was taken off to be cut and moved apart from its picture.
    @Test func soundOnItsOwn() throws {
        let b = try film()
        b.ok(["op": "trim", "clip": "s", "start": 3])
        b.ok(["op": "trim", "clip": "s", "end": 9])
        #expect(try b.clip("s").start == 3 && b.clip("s").end == 9 && b.clip("b").start == 4 && b.clip("b").duration == 4)
        // (Times that aren't in the clip are still seconds of its file.)
        #expect(b.ok(["op": "trim", "clip": "c", "start": 31, "end": 33]).warnings.contains { $0.contains("seconds of its file") })
        #expect(try b.clip("c").sourceIn == 31 && b.clip("c").duration == 2)
        // It keeps its lead when the picture is trimmed or moved.
        b.ok(["op": "trim", "clip": "b", "end": 7])
        #expect(try b.clip("s").start == 3 && b.clip("s").end == 9)
        b.ok(["op": "move", "clip": "s", "by": 0.5])
        #expect(try b.clip("s").start == 3.5 && b.clip("b").start == 4)
        let gone = b.ok(["op": "delete_clips", "clip": "b"])
        let left = try b.comp.clips.map(\.id)
        #expect(gone.warnings.contains { $0.contains("s “Clip s” is the sound of what was deleted") } && left.contains("s"))
        #expect(!b.ok(["op": "delete_clips", "clip": "a"]).warnings.contains { $0.contains("what was deleted") })
    }

    /// The video is muted then, and what is set on it isn't heard.
    @Test func soundIsSetWhereItIs() throws {
        let b = try film()
        func notes(_ clip: String, _ set: JSON) -> [String] { let r = b.ok(["op": "set", "clip": .string(clip), "set": set]); b.ok(["op": "undo"]); return r.warnings.filter { $0.contains("heard") || $0.contains("is muted") } }
        #expect(notes("b", ["volume": 50]) == [#"b “Clip b” is muted, and its sound is s “Clip s”. To set that: set {"clip": "s", "set": {"volume": 50}}."#])
        #expect(notes("b", ["muted": false]) == [#"s “Clip s” is the sound of b, too, so it is heard twice now. To hear it once: set {"clip": "b", "set": {"muted": true}}."#])
        for (clip, set) in [("b, s", ["volume": 50]), ("all", ["volume": 50]), ("s", ["volume": 50]), ("a", ["volume": 50]), ("a", ["muted": true]), ("b", ["opacity": 50])] as [(String, JSON)] { #expect(notes(clip, set).isEmpty, "\(clip) \(set.string())") }
        #expect(b.ok(["op": "set", "clip": "b", "set": ["muted": true]]).all.contains(#"set {"clip": "s", "set": {"muted": true}}"#))
        b.ok(["op": "set", "clip": "a", "set": ["muted": true]])
        #expect(notes("a", ["volume": 50]) == [#"a “Clip a” is muted, so nothing of that is heard. To switch the sound on: set {"clip": "a", "set": {"muted": false}}."#])
    }

    @Test func titlesStayWhole() throws {
        let b = try film()
        // Times are those of the whole title, whichever part is named: an outline shows only those.
        b.ok(["op": "move", "clip": "u", "to": 1.5])
        #expect(try b.clip("t").start == 1.5 && b.clip("u").start == 2)
        b.ok(["op": "set", "clip": "t", "set": ["duration": 3]])
        #expect(try b.clip("t").end == 4.5 && b.clip("u").end == 4.5)
        let r = b.ok(["op": "duplicate", "clip": "t", "to": 8]), c = try b.comp, copy = try #require(c.clip(r.clip)), other = try #require(c.clips.first { $0.link == copy.link && $0.id != copy.id })
        #expect(r.clips.count == 2 && copy.start == 8 && other.start == 8.5 && copy.link != "l2" && other.kind == .shape && other.lane > copy.lane)
        // A part that is locked stays, whatever happens to the rest.
        b.ok(["op": "set", "clip": "u", "set": ["locked": true]])
        #expect(b.ok(["op": "move", "clip": "t", "to": 0]).warnings.contains { $0.contains("u “Clip u” is locked") })
        #expect(try b.clip("t").start == 0 && b.clip("u").start == 2)
    }

    /// What only gives its shape to a clip is cut with it. Left behind it can be seen, so that is said.
    @Test func mattesBelongToTheirPicture() throws {
        let shape: (inout Project) -> Void = { p in
            p.comps[0].clips[0].matte = Matte(clip: "m")
            p.comps[0].clips.append(Clip(id: "m", kind: .text, name: "Clip m", lane: 3, start: 0, duration: 7))
        }
        var b = try film(shape)
        let r = b.ok(["op": "split", "clip": "a", "at": 2]), m = try #require(try b.clip(r.clips[1]).matte?.clip)
        #expect(try m != "m" && b.clip(m).start == 2 && b.clip(m).end == 7 && b.clip("m").end == 2 && r.message.contains(m))
        // Both named: each cut is made once, also where only one of the two runs.
        b = try film(shape)
        let s = b.ok(["op": "split", "clip": "a, m", "at": [1, 3, 6]])
        #expect(try s.clips.count == 7 && b.row(3) == "m 0-1, \(s.clips[4]) 1-3, \(s.clips[5]) 3-6, \(s.clips[6]) 6-7" && b.comp.clips.count == 12)
        #expect(b.ok(["op": "delete_clips", "clip": "\(s.clips[4])"]).warnings.contains { $0.contains("showed through") })
        #expect(b.ok(["op": "delete_clips", "clip": "a"]).warnings.contains { $0.contains("m “Clip m” only gave its shape") })
    }

    /// A picture and its sound get equally far, whatever is in the way of one of them, and also when both are named.
    @Test func aNeighbourStopsBoth() throws {
        for lane in [3.0, -1] {
            let b = try film()
            b.ok(["op": "move", "clip": "b", "lane": 3, "to": 4])
            b.ok(["op": "trim", "clip": "b, s", "duration": 2])
            b.ok(["op": "add_clip", "media": .string(lane > 0 ? Material.wall.path : Material.song.path), "at": 7, "duration": 1, "lane": .number(lane)])
            let r = b.ok(["op": "set", "clip": "b", "set": ["duration": 4]])
            try check(b, pairs: 1, "lane \(lane)")
            #expect(try b.row(3).hasPrefix("b 4-7") && r.warnings.contains { $0.contains("b could only become 3 s long instead of 4 s: the next clip on lane \(Int(lane)) is in the way") }, "\(r.all)")
            let before = try b.comp
            #expect(b.ok(["op": "set", "clip": "b", "set": ["duration": 4]]).message.hasPrefix("Nothing was changed: b") && b.ok(["op": "trim", "clip": "b, s", "duration": 4]).message.hasPrefix("Nothing was changed: they stay"))
            #expect(try b.comp == before)
        }
    }

    /// “keep” holds all of a title. What only begins after the stretch goes along with its picture, and a picture that is to be cut can't leave
    /// its sound whole.
    @Test func whatIsKeptStaysWhole() throws {
        let b = try film { $0.comps[0].clips[4].matte = Matte(clip: "u") }
        b.ok(["op": "delete_range", "from": 1, "to": 3, "keep": "t, s"])
        try check(b, pairs: 1, "cut before them")
        #expect(try b.row(1) == "t 3-5" && b.row(2) == "u 3.5-5" && b.row(-1) == "s 2-6")
        b.ok(["op": "undo"])
        let r = b.ok(["op": "delete_range", "from": 6, "to": 6.5, "keep": "t"])
        try check(b, pairs: 2, "cut under the title")
        #expect(try b.row(1) == "t 5-7" && b.row(2) == "u 5.5-7" && r.warnings.isEmpty, "\(r.all)")
        b.ok(["op": "undo"])
        let before = try b.comp
        b.no(["op": "delete_range", "from": 6, "to": 7, "keep": "s, t"], "s “Clip s” belongs to b “Clip b” on the main lane, which would be cut there", #"To cut both: delete_range {"from": 6, "to": 7, "keep": "t"}."#, #"set {"clip": "s", "set": {"link": "none"}}"#)
        #expect(try b.comp == before)
        b.ok(["op": "set", "clip": "s", "set": ["link": "none"]])
        b.ok(["op": "delete_range", "from": 6, "to": 7, "keep": "s, t"])
        #expect(try b.row(-1) == "s 4-8" && b.row().hasPrefix("a 0-4, b 4-6, ") && b.comp.duration == 11)
        // Two sounds that belong to two pictures are named together, and both calls lead somewhere.
        let w = try film(), own = w.ok(["op": "detach_audio", "clip": "a"]).clip, all: JSON = ["op": "delete_range", "from": 3.5, "to": 4.5, "keep": "audio"]
        w.no(all, "\(own) “Clip a”", "s “Clip s”", "belong to a “Clip a” and b “Clip b” on the main lane, which would be cut there, so they can't stay whole.", #"To cut all of them: delete_range {"from": 3.5, "to": 4.5}."#)
        for id in ["s", own] { w.ok(["op": "set", "clip": .string(id), "set": ["link": "none"]]) }
        w.ok(all)
        // Over the main lane the picture can stay with its sound, and that is said.
        let v = try film()
        v.ok(["op": "move", "clip": "b", "lane": 3, "to": 4])
        let both = v.ok(["op": "delete_range", "from": 6, "to": 6.5, "keep": "audio"])
        try check(v, pairs: 1, "kept with its sound")
        #expect(try v.row(3) == "b 4-8" && both.warnings.contains("b “Clip b” belongs to what “keep” names and stayed whole, too."), "\(both.all)")
    }

    /// Sound that goes on after its picture stays whole with that, or it is told that it couldn't. Where its file has no more it holds its picture up.
    @Test func soundThatGoesOnAfterItsPicture() throws {
        let b = try Bench.trip(), v = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip, s = b.ok(["op": "detach_audio", "clip": .string(v)]).clip, w = b.ok(["op": "add_solid", "color": "red", "duration": 5]).clip
        b.ok(["op": "trim", "clip": .string(v), "end": 4]); b.ok(["op": "trim", "clip": .string(s), "end": 6])
        for (j, says) in [(["op": "delete_range", "from": 4.5, "to": 5.5, "keep": .string(s)], "The timeline is 8 s long now."), (["op": "delete_range", "from": 1, "to": 7, "keep": .string(v)], "\(s) “beach” belongs to what “keep” names and stayed whole, too.")] as [(JSON, String)] {
            let r = b.ok(j)
            #expect(try b.row(-1) == "\(s) 0-6" && b.row().hasPrefix("\(v) 0-4, ") && r.all.contains(says), "\(r.all)")
            b.ok(["op": "undo"])
        }
        for (j, more) in [(["op": "slip", "clip": .string(v), "by": 1], #"slip {"clip": "\#(v)", "by": 1}"#), (["op": "set", "clip": .string(v), "set": ["in": 1]], #"set {"clip": "\#(v)", "set": {"in": 1}}"#)] as [(JSON, String)] {
            let r = b.ok(j)
            #expect(r.all.contains("\(s) “beach” is linked to \(v) and plays up to the end of its file. To make room: trim {\"clip\": \"\(s)\", \"end\": 5}, then \(more). To let \(v) go without it: set {\"clip\": \"\(s)\", \"set\": {\"link\": \"none\"}}, then \(more)."), "\(r.all)")
            b.ok(["op": "trim", "clip": .string(s), "end": 5])
            let all = b.ok(j).all
            #expect(try (all.contains("1–5 s of its file") || all.contains("→ 1 s")) && b.clip(v).sourceIn == 1 && b.clip(s).sourceIn == 1)
            for _ in 0..<2 { b.ok(["op": "undo"]) }
        }
        // Where its picture moves up it would begin before the start of the video.
        b.ok(["op": "move", "clip": .string(w), "to": 0]); b.ok(["op": "move", "clip": .string(s), "to": 0.5])
        let r = b.ok(["op": "delete_range", "from": 1, "to": 3, "keep": .string(v)])
        #expect(try b.row(-1) == "\(s) 0-4.5" && r.warnings.contains("\(s) “beach” couldn't stay whole: it is 4.5 s long now instead of 6 s.") && !r.all.contains("stayed whole"), "\(r.all)")
    }

    /// A sound that is locked stays when its picture is changed, and that is said, also at the end of a batch. Where it would have to be cut it is
    /// unlocked first.
    @Test func aLockedSoundStays() throws {
        let b = try film(), said = "s “Clip s” belongs to b “Clip b” and is locked, so it stayed as it was."
        b.ok(["op": "set", "clip": "s", "set": ["locked": true]])
        let s = try b.clip("s")
        for json in [["op": "trim", "clip": "b", "duration": 2], ["op": "set", "clip": "b", "set": ["speed": 2]], ["op": "set", "clip": "b", "set": ["in": 1, "duration": 2]], ["op": "batch", "ops": [["op": "trim", "clip": "b", "duration": 2]]]] as [JSON] {
            let r = b.ok(json)
            #expect(try b.clip("s") == s && r.warnings.contains(said), "\(json.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        #expect(!b.ok(["op": "set", "clip": "b", "set": ["opacity": 50]]).warnings.contains(said))
        b.no(["op": "delete_range", "from": 6, "to": 7, "keep": "s"], #"To cut both: set {"clip": "s", "set": {"locked": false}}, then delete_range {"from": 6, "to": 7}."#)
        #expect(!b.ok(["op": "delete_range", "from": 1, "to": 2]).warnings.contains(said))
        try check(b, pairs: 1, "cut before them")
    }

    /// Sound that was cut is several clips. Those that lie wholly in what the picture loses go with it, and the one at the new edge ends there.
    @Test func aCutInTheSound() throws {
        var note = Clip(id: "n", kind: .text, name: "Note", lane: 3, start: 6.5, duration: 1.5)
        note.link = "l1"
        let b = try film { [note] p in p.comps[0].clips.append(note) }
        b.ok(["op": "split", "clip": "s", "at": 6])
        let late = try #require(try b.comp.clips.first { $0.kind == .audio && $0.start == 6 }).id
        for (json, sound, gone) in [(["op": "trim", "clip": "b", "end": 5], "s 4-5", late), (["op": "set", "clip": "b", "set": ["duration": 1]], "s 4-5", late), (["op": "trim", "clip": "b", "start": 7], "\(late) 4-5", "s"),
                                    (["op": "batch", "ops": [["op": "trim", "clip": "b", "end": 6]]], "s 4-6", late)] as [(JSON, String, ID)] {
            let r = b.ok(json)
            #expect(try b.row(-1) == sound && r.all.contains("\(gone) “Clip s” belongs to b and lay wholly in what was cut off, so it was deleted with it.") && !r.all.contains("could only become"), "\(json.string()): \(r.all)")
            // (Other things that are linked to it keep their length.)
            #expect(try b.clip("n").duration == 1.5)
            try check(b, pairs: 1, json.string())
            b.ok(["op": "undo"])
        }
        // Each half of the picture has its own pieces, and takes them along.
        b.ok(["op": "delete_clips", "clip": "n"]); b.ok(["op": "split", "clip": "b", "at": 5])
        let half = try #require(try b.comp.clips.first { $0.kind == .video && $0.start == 5 }).id
        b.ok(["op": "move", "clip": .string(half), "after": "c"])
        let c = try b.comp, own = c.clips.filter { $0.kind == .audio && $0.link == c.clip(half)?.link }.map { "\($0.start)-\($0.end)" }.sorted()
        #expect(own == ["10.0-12.0", "9.0-10.0"] && c.clip("s")?.end == 5 && c.clip("s")?.link == c.clip("b")?.link, "\(own)")
    }

    /// Two pictures that change places take their sound along, on other lanes as in the row.
    @Test func soundGoesAlongWithASwap() throws {
        func clip(_ id: ID, _ kind: ClipKind, _ a: Double, _ z: Double, lane: Int, _ link: ID) -> Clip { var k = Clip(id: id, kind: kind, name: "Clip \(id)", lane: lane, start: a, duration: z - a); (k.media, k.link) = ("m1", link); return k }
        let more = [clip("x", .video, 20, 23, lane: 3, "lx"), clip("xs", .audio, 20, 23, lane: -2, "lx"), clip("y", .video, 30, 34, lane: 3, "ly"), clip("ys", .audio, 29.5, 34, lane: -2, "ly")]
        let b = try film { [more] p in p.comps[0].clips += more }, r = b.ok(["op": "move", "clip": "x", "swap": "y"])
        #expect(try b.row(3) == "y 20-24, x 30-33" && b.row(-2) == "ys 19.5-24, xs 30-33" && r.message == "Changed places: y “Clip y” 20–24 s, x “Clip x” 30–33 s, their sound with them (xs and ys)." && r.warnings.isEmpty, "\(r.all)")
    }

    /// Sound is taken off once: a second time it would be twice as loud.
    @Test func soundComesOffOnce() throws {
        let b = try film(), before = try b.comp
        let r = b.run(["op": "detach_audio", "clip": "b"])
        #expect(!r.ok && r.message.contains("already") && r.message.contains("s"), "\(r.message)")
        #expect(try b.comp == before)
        // Of several the others still lose theirs.
        let q = b.run(["op": "detach_audio", "clip": "a, b"])
        #expect(q.ok && q.warnings.contains { $0.contains("already") }, "\(q.message) \(q.warnings)")
        #expect(try b.comp.clips.filter { $0.kind == .audio }.count == 2)
    }

    /// A group that plays twice can be taken apart twice. Everything has an id of its own then, and each picture its own sound.
    @Test func groupsThatPlayTwice() throws {
        let b = try film { p in
            p.comps[0].clips[1].masks = [Mask(id: "k1", name: "M", shape: .ellipse)]
            p.comps[0].clips[1].effects = [Effect(id: "e1", type: "gaussianBlur", mask: "k1")]
        }
        let g = b.ok(["op": "group", "clip": "b, s, t, u"]).clip, copy = b.ok(["op": "duplicate", "clip": .string(g)]).clip
        for i in [g, copy] {
            b.ok(["op": "ungroup", "clip": .string(i)])
            // (While the other one still plays, too: all compositions share their ids.)
            let all = try b.project.comps.flatMap(\.clips).map(\.id)
            #expect(Set(all).count == all.count && b.store.remarks(b.id) == [], "\(all)")
        }
        let c = try b.comp, ids = c.clips.flatMap { [$0.id] + $0.effects.map(\.id) + $0.masks.map(\.id) }, families = Dictionary(grouping: c.clips.filter { $0.link != nil }) { $0.link! }
        #expect(c.clips.count == 10 && Set(ids).count == ids.count && families.count == 4 && families.values.allSatisfy { $0.count == 2 }, "\(ids), \(families.mapValues { $0.map(\.id) })")
        #expect(c.clips.allSatisfy { k in k.effects.allSatisfy { e in k.masks.contains { $0.id == e.mask } } } && b.store.remarks(b.id) == [])
        try check(b, pairs: 2, "both")
    }

    /// A transition from a clip in a group to one outside is the group's, and goes back to the clip at that end when it is taken apart.
    @Test func groupsKeepTheirCuts() throws {
        let b = try film { p in
            p.comps[0].clips[1].transitionIn = Transition(type: "crossfade", duration: 0.6)
            p.comps[0].clips[1].transitionOut = Transition(type: "slide", duration: 0.5)
        }
        let before = try b.clip("b"), g = b.ok(["op": "group", "clip": "b, s, t, u"]).clip, k = try b.clip(g), inside = try #require(b.project.comps.last?.clip("b"))
        #expect(k.transitionIn == before.transitionIn && k.transitionOut == before.transitionOut && inside.transitionIn == nil && inside.transitionOut == nil)
        let r = b.ok(["op": "ungroup", "clip": .string(g)])
        #expect(try b.clip("b") == before && r.warnings.isEmpty, "\(r.warnings)")
        // At an end of the timeline a fade is the clip's own.
        let all = b.ok(["op": "group", "clip": "all"]).clip
        #expect(try b.clip(all).transitionIn == nil && b.project.comps.last?.clip("b") == before)
    }

    /// What is off, silent, follows another clip or shows through one as a group still does as single clips. What can't be kept is said.
    @Test func nothingIsLostWithoutAWord() throws {
        func grouped() throws -> (Bench, JSON) {
            let b = try film { p in
                p.comps[0].clips[4].props["fadeOut"] = Prop(.number(0.5))
                p.comps[0].clips.append(Clip(id: "m", kind: .shape, name: "Clip m", lane: 4, start: 4, duration: 4))
            }
            return (b, .string(b.ok(["op": "group", "clip": "b, s, t, u"]).clip))
        }
        var (b, g) = try grouped()
        b.ok(["op": "set", "clip": g, "set": ["enabled": false, "muted": true, "parent": "a", "blend": "screen"]])
        b.ok(["op": "set_matte", "clip": g, "matte": "m"])
        b.ok(["op": "set", "clip": "c", "parent": g])
        var r = b.ok(["op": "ungroup", "clip": g])
        for i in ["b", "s", "t", "u"] { #expect(try !b.clip(i).enabled && b.clip(i).parent == (i == "s" ? nil : "a") && b.clip(i).matte?.clip == (i == "s" ? nil : "m"), "\(i)") }
        #expect(try b.clip("s").muted && r.warnings.contains { $0.contains("screen") && !$0.contains("off") } && r.warnings.contains { $0.contains("c “Clip c”") && $0.contains("alone") }, "\(r.warnings)")
        // Trimmed, a group shows less of what is in it.
        (b, g) = try grouped()
        b.ok(["op": "trim", "clip": g, "end": 5.3])
        r = b.ok(["op": "ungroup", "clip": g])
        #expect(try abs(b.clip("t").end - 5.3) < 1e-4 && b.clip("t").props["fadeOut"] == nil && b.comp.clip("u") == nil && r.warnings.contains { $0.contains("u “Clip u”") }, "\(r.warnings)")
    }

    /// A file that is in use only goes with its clips, wherever they play, and nothing hangs on to those that are gone.
    @Test func filesInUse() throws {
        let b = try film { p in p.comps[0].clips[4].parent = "a"; p.comps[0].clips[5].matte = Matte(clip: "c") }
        b.ok(["op": "group", "clip": "b, s", "name": "Inside"])
        #expect(try b.no(["op": "remove_media", "media": "m1"]).message.contains("clips") && b.project.media.count == 1)
        // What is locked stays, wherever it is, and its file with it.
        b.ok(["op": "set", "clip": "b", "locked": true])
        #expect(try b.no(["op": "remove_media", "media": "m1", "clips": true], "b “Clip b” is locked", "\"locked\": false").changed == false && b.project.media.count == 1 && b.project.comps.contains { $0.clip("b")?.locked ?? false })
        b.ok(["op": "set", "clip": "b", "locked": false])
        let r = b.ok(["op": "remove_media", "media": "m1", "clips": true])
        #expect(r.message.contains("b “Clip b”") && r.warnings.contains { $0.contains("others moved as well") }, "\(r.all)")
        let p = try b.project
        #expect(p.media.isEmpty && p.comps.allSatisfy { c in c.clips.allSatisfy { $0.media == nil } } && b.store.remarks(b.id) == [])
        // (The group closes up to the start, and its title with it.)
        let t = try b.clip("t"), u = try b.clip("u")
        #expect(t.parent == nil && t.start == 1 && u.matte == nil && u.start == 1.5)
    }

    /// Taken apart in a timeline with another frame rate, the clips lie on its frames, and what was hidden or silent inside still is.
    @Test func groupsFromElsewhere() throws {
        let b = try film { $0.comps[0].clips.removeAll { $0.id == "a" || $0.id == "c" } }
        let g = b.ok(["op": "group", "clip": "b, s, t, u"]), inner = try #require(b.project.comps.last).id
        b.ok(["op": "set_project", "fps": 24])
        b.ok(["op": "trim", "clip": .string(g.clip), "start": 0.5])
        b.ok(["op": "set_lane", "comp": .string(inner), "lane": 1, "hidden": true])
        b.ok(["op": "set_lane", "comp": .string(inner), "lane": -1, "muted": true])
        b.ok(["op": "ungroup", "clip": .string(g.clip)])
        try check(b, pairs: 1, "ungrouped")
        #expect(try !b.clip("t").enabled && b.clip("u").enabled && b.clip("s").muted && b.clip("s").enabled && b.store.remarks(b.id) == [])
    }

    /// In the row of the main lane clips go where they are sent, and what lies over them stays on its lane.
    @Test func nextToAnother() throws {
        let b = try film { $0.comps[0].clips[4].start = 4; $0.comps[0].clips[5].start = 4 }
        b.ok(["op": "move", "clip": "b, t", "after": "c"])
        #expect(try b.row() == "a 0-4, c 4-8, b 8-12" && b.row(1) == "t 8-10")
        b.ok(["op": "move", "clip": "b", "before": "a"])
        #expect(try b.row() == "b 0-4, a 4-8, c 8-12" && b.row(1) == "t 0-2")
        b.no(["op": "move", "clip": "b", "after": "s"], "linked")
        // Several copies in a row, wherever the first one could go in.
        let r = b.ok(["op": "duplicate", "clip": "b", "count": 3, "to": 5])
        #expect(try b.row() == "b 0-4, \(r.clips[0]) 4-8, \(r.clips[1]) 8-12, \(r.clips[2]) 12-16, a 16-20, c 20-24")
    }

    /// Nothing new goes to a lane where it can't be seen or heard.
    @Test func lanesThatAreOff() throws {
        let b = try film { p in p.comps[0].lanes = [1: Lane(), -1: Lane(), 2: Lane()]; p.comps[0].lanes[-1]?.muted = true; p.comps[0].lanes[1]?.hidden = true; p.comps[0].clips.removeAll { $0.lane != 0 }; p.comps[0].clips[1].link = nil }
        let d = b.ok(["op": "detach_audio", "clip": "a"])
        #expect(try b.clip(d.clip).lane == -2)
        let s = b.ok(["op": "add_captions", "captions": [["start": 1, "end": 2, "text": "Hello"], ["start": 2, "end": 3, "text": "there"]]])
        #expect(try s.clips.allSatisfy { try b.clip($0).lane == 2 })
    }
}
