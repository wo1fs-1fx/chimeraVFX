import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// Putting things on the timeline and cutting them, with the arguments people and small models really send.
@Lane2 struct ClipTests {
    // MARK: Adding

    @Test func clipsGoWhereTheyAreSent() throws {
        let b = try Bench.trip(), file = Material.beach.path
        #expect(b.ok(["op": "add_clip", "media": .string(file), "in": 1, "out": 3]).clip == "c2")
        #expect(try b.row() == "c2 0-2")
        // The same file by its name, by id, with and without its ending; numbers as text; synonyms.
        b.ok(["op": "add_clip", "media": "beach", "start_from": "0:01", "duration": "1s"])
        b.ok(["op": "add_clip", "clip": "beach.mov", "length": "30f"])
        b.ok(["op": "addClip", "media": "m1", "speed": "200%", "duration": 1])
        #expect(try b.row() == "c2 0-2, c3 2-3, c4 3-4, c5 4-5")
        #expect(try b.clip("c3").sourceIn == 1)
        #expect(try b.clip("c5").speed == 2)
        #expect(try b.project.media.count == 1)
        // Between others, after one, over them, free on a lane.
        b.ok(["op": "add_clip", "media": "beach", "duration": 1, "after": "c2"])
        #expect(try b.row() == "c2 0-2, c6 2-3, c3 3-4, c4 4-5, c5 5-6")
        b.ok(["op": "add_clip", "media": "beach", "duration": 1, "at": 0, "how": "insert"])
        #expect(try b.row() == "c7 0-1, c2 1-3, c6 3-4, c3 4-5, c4 5-6, c5 6-7")
        let r = b.ok(["op": "add_clip", "media": "beach", "duration": 1, "at": 2.5])
        #expect(try b.row(1) == "c8 2.5-3.5")
        #expect(r.all.contains("hides the main lane"))
        let pip = b.ok(["op": "add_clip", "media": "beach", "duration": 1, "at": 2.5, "scale": 30, "position": "top right", "volume": "50%"])
        #expect(try b.row(2) == "c9 2.5-3.5")
        #expect(pip.warnings.isEmpty, "\(pip.warnings)")
        let k = try b.clip("c9")
        #expect(k.props["scale"]?.value == .point(Vec2(30, 30)) && k.props["volume"]?.value == .number(50))
        let at = try #require(k.props["position"]?.value.point)
        #expect(at.x > 150 && at.y < -80)
        b.ok(["op": "add_clip", "media": "beach", "duration": 1, "at": 1, "how": "overwrite"])
        #expect(try b.row() == "c7 0-1, c10 1-2, c2 2-3, c6 3-4, c3 4-5, c4 5-6, c5 6-7")
        #expect(try b.clip("c2").sourceIn == 2)
    }

    /// Who puts a clip over others is told what those lost. (One that only lost its beginning hasn't moved.)
    @Test func whatIsWrittenOverIsTold() throws {
        for (at, length, says) in [(2.5, 1, "1 s of c2 “Solid”, which goes on after it as c8."), (3, 2, "the last 1 s of c2 “Solid” and the first 1 s of c3 “Solid”."), (2, 3, "c2 “Solid” and the first 1 s of c3 “Solid”."),
                                   (1, 4, "c2 “Solid”, the last 1 s of c1 “Solid” and the first 1 s of c3 “Solid”.")] as [(Double, Double, String)] {
            let b = try Bench.colors(), r = b.ok(["op": "add_solid", "color": "navy", "at": .number(at), "duration": .number(length), "how": "overwrite"])
            #expect(r.clip == "c7" && r.warnings.contains("c7 replaced \(says)") && !r.all.contains("others moved"), "\(r.all)")
        }
    }

    /// “connect” moves nothing, every file of an “overwrite” takes the place of what is there, and what goes “before” a clip on another lane ends where that begins.
    @Test func howAndBeforeAreFollowed() throws {
        let b = try Bench.colors(), row = try b.row(), beach = JSON.string(Material.beach.path), song = JSON.string(Material.song.path)
        /// The answer, and the lane that the first new clip, x, is on.
        func play(_ call: [String: JSON], _ now: String, _ at: SourceLocation = #_sourceLocation) throws -> String {
            let r = b.ok(.object(["op": "add_clip", "media": beach, "duration": 1].merging(call) { $1 }), at), lane = try b.clip(r.clip).lane
            #expect(try "\(lane): \(b.row(lane).replacingOccurrences(of: r.clip, with: "x"))" == now, "\(call): \(r.all)", sourceLocation: at)
            if lane != 0 { #expect(try b.row() == row, "\(call): \(r.all)", sourceLocation: at) }
            b.ok(["op": "undo"])
            return r.all
        }
        // Sound isn't put among the pictures, whatever “how” is filled in with.
        for how in ["connect", "insert", "append", "overwrite"] as [JSON] {
            #expect(try play(["media": song, "at": 3, "lane": 0, "how": how], "-1: x 3-4").contains("Sound goes below the pictures, so it is on lane -1."))
            _ = try play(["media": song, "after": "c2", "how": how], "-1: x 4-5")
        }
        _ = try play(["after": "c2", "how": "connect"], "1: c6 0-2, x 4-5")
        #expect(try play(["at": 3, "lane": 0, "how": "connect"], "1: c6 0-2, x 3-4").contains("Lane 0 is taken there, so it went to lane 1."))
        _ = try play(["after": "c5", "how": "connect"], "0: \(row), x 10-11")
        _ = try play(["before": "c3", "lane": 1], "1: c6 0-2, x 3-4")
        _ = try play(["media": song, "before": "c3"], "-1: x 3-4")
        #expect(try play(["media": song, "before": "c1"], "-1: x 0-1").contains("Nothing can start before 0, so it starts at 0."))
        _ = try play(["before": "c3", "how": "overwrite"], "0: c1 0-2, c2 2-3, x 3-4, c3 4-6, c4 6-8, c5 8-10")
        // Several end there together, one after the other.
        let films = JSON.array([beach, .string(Material.sunset.path)]), sounds = JSON.array([song, .string(Material.voice.path)])
        for (call, lane, at) in [(["media": films, "lane": 1], 1, 3), (["media": films, "how": "connect"], 1, 3), (["media": films, "how": "overwrite"], 0, 3), (["media": sounds], -1, 3), (["media": .array([beach, song, .string(Material.sunset.path)]), "lane": 1], 1, 3), (["media": films], 0, 4)] as [([String: JSON], Int, Double)] {
            let r = b.ok(.object(["op": "add_clip", "duration": 0.5, "before": "c3"].merging(call) { $1 })), new = try r.clips.prefix(2).map(b.clip), c3 = try b.clip("c3")
            #expect(new.map(\.start) == [at, at + 0.5] && new.allSatisfy { $0.lane == lane } && c3.start == (at == 4 ? 5 : 4) && c3.duration == 2, "\(call): \(r.all)")
            b.ok(["op": "undo"])
        }
        // One of their own lane makes room for all of them.
        for what: JSON in [["op": "add_solid", "color": "red", "at": 7, "duration": 1, "lane": 1], ["op": "add_text", "text": "Low", "at": 7, "duration": 1, "lane": 1], ["op": "add_clip", "media": .string(Material.voice.path), "at": 7, "duration": 1]] {
            let there = b.ok(what).clip, r = b.ok(["op": "add_clip", "media": what["media"] == nil ? films : sounds, "duration": 0.5, "before": .string(there)]), new = try r.clips.map(b.clip), old = try b.clip(there)
            #expect(new.map(\.start) == [7, 7.5] && new.allSatisfy { $0.lane == old.lane } && old.start == 8, "\(r.all)")
            b.ok(["op": "undo", "steps": 2])
        }
        _ = try play(["op": "add_generator", "media": .null, "generator": "aurora", "at": 4, "how": "insert"], "0: c1 0-2, c2 2-4, x 4-5, c3 5-7, c4 7-9, c5 9-11")
        // Why it is somewhere else is what it says, and the call puts it there.
        #expect(try play(["at": 3, "how": "append"], "0: \(row), x 10-11").contains("“append” puts it at the end, so it starts at 0:10.00. To have it over the others at 0:03.00: move {"))
        let r = b.ok(["op": "add_clip", "media": beach, "duration": 1, "after": "c2", "how": "append"])
        #expect(r.warnings.contains("“append” puts it at the end, so it starts at 0:10.00. To have it right after c2: move {\"clip\": \"\(r.clip)\", \"after\": \"c2\"}."), "\(r.all)")
        b.ok(["op": "undo"])
        let two = b.ok(["op": "add_clip", "media": [beach, .string(Material.sunset.path)], "duration": 1, "at": 3, "how": "overwrite"])
        #expect(try b.row() == "c1 0-2, c2 2-3, \(two.clips[0]) 3-4, \(two.clips[1]) 4-5, c3 5-6, c4 6-8, c5 8-10" && two.warnings.contains("\(two.clips.joined(separator: " and ")) replaced the last 1 s of c2 “Solid” and the first 1 s of c3 “Solid”."), "\(two.all)")
        b.ok(["op": "undo"])
        // What is locked isn't cut, by none of several files.
        b.ok(["op": "set", "clip": "c3", "set": ["locked": true]])
        for (media, at) in [(beach, 4.5), ([beach, beach], 3)] as [(JSON, Double)] {
            b.no(["op": "add_clip", "media": media, "duration": 1, "at": .number(at), "how": "overwrite"], "c3 “Solid” is locked", "set {\"clip\": \"c3\", \"set\": {\"locked\": false}}", "\"how\": \"connect\"")
            #expect(try b.row() == row)
        }
        // A row that has gaps takes a clip at any time.
        b.ok(["op": "update_project", "magnetic": false])
        #expect(try b.row() + ", \(b.ok(["op": "add_solid", "at": 15, "duration": 1]).clip) 15-16" == b.row())
    }

    /// New clips go where they are seen and heard, unless another lane is named: then the answer tells.
    @Test func newClipsAreSeenAndHeard() throws {
        let b = try Bench.colors(), song = JSON.string(Material.song.path)
        b.ok(["op": "add_clip", "media": song, "at": 0, "duration": 2])
        b.ok(["op": "set_lane", "lane": 1, "hidden": true]); b.ok(["op": "set_lane", "lane": -1, "muted": true])
        for call in [["op": "add_text", "text": "Hi", "at": 3], ["op": "add_solid", "at": 3, "how": "connect"], ["op": "add_clip", "media": song, "at": 3, "duration": 2], ["op": "add_clip", "media": [.string(Material.sunset.path), song], "how": "connect"]] as [JSON] {
            let r = b.ok(call), c = try b.comp, new = r.clips.isEmpty ? [r.clip] : r.clips
            #expect(new.allSatisfy { c.clip($0).map { Timeline.isOpen($0.lane, in: c) } ?? false } && !r.all.contains("set_lane"), "\(r.all)")
            b.ok(["op": "undo"])
        }
        let seen = b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "at": 3, "lane": 1]), heard = b.ok(["op": "add_clip", "media": song, "at": 3, "duration": 2, "lane": -1])
        #expect(seen.warnings.contains("Lane 1 is hidden, so nobody sees it. To show it: set_lane {\"lane\": 1, \"hidden\": false}.") && !seen.all.contains("hides the main lane"), "\(seen.all)")
        #expect(heard.warnings.contains("Lane -1 is muted, so nobody hears it. To hear it: set_lane {\"lane\": -1, \"muted\": false}."), "\(heard.all)")
        // What comes to such a lane from another one tells it, too, and what only stays on it doesn't.
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        let free = b.ok(["op": "add_text", "text": "Hi", "at": 7, "duration": 1]).clip, bell = b.ok(["op": "add_clip", "media": song, "at": 3, "duration": 2]).clip
        for (call, lane) in [(["op": "move", "clip": .string(free), "lane": 1], 1), (["op": "set", "clip": .string(free), "set": ["lane": 1]], 1), (["op": "set", "clip": "c4, c5", "set": ["lane": 1]], 1), (["op": "move", "clip": .string(free), "swap": "c6"], 1), (["op": "duplicate", "clip": "c3", "lane": 1], 1),
                             (["op": "add_adjustment", "effect": "vhs", "lane": 1, "at": 4], 1), (["op": "move", "clip": .string(bell), "lane": -1], -1), (["op": "duplicate", "clip": .string(bell), "lane": -1, "to": 6], -1), (["op": "move", "clip": "c6", "by": 1], 0)] as [(JSON, Int)] {
            let r = b.ok(call), told = r.warnings.filter { $0.contains("set_lane") }
            #expect(told == (lane == 0 ? [] : [lane > 0 ? "Lane 1 is hidden, so nobody sees it. To show it: set_lane {\"lane\": 1, \"hidden\": false}." : "Lane -1 is muted, so nobody hears it. To hear it: set_lane {\"lane\": -1, \"muted\": false}."]), "\(call.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        // In a group it is a lane of that group.
        let g = b.ok(["op": "group", "clip": "c1, c6", "name": "One"])
        let inner = g.data["comp"]?.text ?? "?"
        b.ok(["op": "set_lane", "comp": .string(inner), "lane": 1, "hidden": true])
        for call in [["op": "duplicate", "clip": "c6", "lane": 1, "to": 2], ["op": "add_text", "comp": .string(inner), "text": "Hello", "at": 0, "duration": 2, "lane": 1]] as [JSON] { #expect(b.ok(call).all.contains("Lane 1 is hidden, so nobody sees it. To show it: set_lane {\"lane\": 1, \"hidden\": false, \"comp\": \"\(inner)\"}."), "\(call.string())") }
    }

    /// Where in its file a clip starts is worth a word when it isn't the beginning.
    @Test func anOutlineSaysWhereInTheFile() throws {
        let b = try Bench.trip(), file = Material.beach.path
        b.ok(["op": "add_clip", "media": .string(file), "in": 1, "out": 3])
        b.ok(["op": "add_clip", "media": .string(file), "duration": 1])
        let lines = b.ok(["op": "read_project"]).message.split(separator: "\n")
        #expect(lines.contains { $0.contains("c2") && $0.contains("from 0:01.00 of its file") } && !lines.contains { $0.contains("c3 ") && $0.contains("of its file") }, "\(lines)")
    }

    /// “end” is on the timeline, as its description says. Where that can't be it is a second of the file, as "to" is beside "from".
    @Test func anEndBesideAFirstSecond() throws {
        let b = try Bench.trip(), beach = JSON.string(Material.beach.path)
        b.ok(["op": "add_clip", "media": beach]); b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"])
        for (more, media, start, end, second, note) in [
            (["in": 8, "end": 5], "song", 0, 5, 8, "“end” is a time on the timeline"), (["in": 14, "end": 3], "song", 0, 3, 14, "“end” is a time on the timeline"), (["in": 14, "end": 20], "song", 0, 6, 14, "read as “out”"),
            (["from": 8, "to": 11], "song", 0, 3, 8, nil), (["in": 1, "end": 3], "beach", 6, 8, 1, "read as “out”"), (["from": 1, "to": 3], "beach", 6, 8, 1, nil), (["range": [1, 3]], "beach", 6, 8, 1, nil),
            (["in": 1, "end": 8], "beach", 6, 8, 1, "“end” is a time on the timeline"), (["in": 1, "end": 3, "lane": 1], "beach", 0, 2.99, 1, "“end” is a time on the timeline"),
        ] as [([String: JSON], JSON, Double, Double, Double, String?)] {
            let r = b.ok(.object(more.merging(["op": "add_clip", "media": media]) { a, _ in a })), k = try b.clip(r.clip), said = r.warnings.filter { $0.contains("“end”") }
            #expect(k.start == start && abs(k.end - end) < 0.02 && k.sourceIn == second, "\(more): \(k.start)–\(k.end) from \(k.sourceIn)")
            #expect(note.map { n in said.count == 1 && said[0].contains(n) } ?? said.isEmpty, "\(more): \(r.warnings)")
            b.ok(["op": "undo"])
        }
        // The call for the other reading keeps the rest.
        let r = b.ok(["op": "add_clip", "media": "song", "in": 8, "end": 11, "volume": 30, "fadeOut": 1])
        #expect(r.all.contains(#"undo, then add_clip {"project": "trip", "media": "song", "in": 8, "out": 11, "volume": 30, "fadeOut": 1}."#), "\(r.all)")
    }

    /// “in”, “out” and a length that don't fit together: the length counts, and that is said. “out” and a length alone are the seconds before it.
    @Test func aLengthBesideTheLastSecond() throws {
        let b = try Bench.trip(), file = JSON.string(Material.beach.path)
        for (more, from, to, note) in [
            (["in": 1, "out": 3, "duration": 4], 1, 5, "“duration” and “out” say different things, so “out” was left out"), (["out": 3, "duration": 4], 0, 4, "so “out” was left out"),
            (["in": 1, "out": 3, "at": 0, "lane": 1, "end": 4], 1, 5, "“end” and “out” say different things"), (["out": 5, "duration": 2], 3, 5, "were read as the 2 s before 0:05.00 of the file"),
            (["in": 1, "out": 3, "duration": 2], 1, 3, nil), (["in": 1, "out": 5, "speed": 2, "duration": 2], 1, 5, nil), (["in": 0, "out": 6, "duration": "end"], 0, 6, nil),
        ] as [([String: JSON], Double, Double, String?)] {
            let r = b.ok(.object(more.merging(["op": "add_clip", "media": file]) { a, _ in a })), k = try b.clip(r.clip), said = r.warnings.filter { $0.contains("“out”") }
            #expect(abs(k.sourceIn - from) < 0.01 && abs(k.sourceIn + k.sourceDuration - to) < 0.01, "\(more): \(k.sourceIn), \(k.sourceDuration) long")
            #expect(note.map { n in said.count == 1 && said[0].contains(n) } ?? said.isEmpty, "\(more): \(r.warnings)")
            b.ok(["op": "undo"])
        }
        let r = b.ok(["op": "add_clip", "media": file, "in": 1, "out": 3, "duration": 4])
        #expect(r.all.contains("\(r.clip) plays 0:01.00–0:05.00 of the file. For 0:01.00–0:03.00 of it: undo, then add_clip {") && r.all.contains(#", "in": 1, "out": 3}."#), "\(r.all)")
        // An “end” that had no effect either would only be in the way of it.
        let s = b.ok(["op": "add_clip", "media": file, "at": 7, "lane": 1, "end": 4, "out": 3, "duration": 1])
        #expect(s.all.contains(#""at": 7, "lane": 1, "out": 3}."#), "\(s.all)")
    }

    /// A time between two frames is the frame next to it, also when the same call comes again.
    @Test func timesBetweenFrames() throws {
        let b = try Bench.trip(), beach = JSON.string(Material.beach.path)
        b.ok(["op": "add_clip", "media": beach])
        let k = JSON.string(b.ok(["op": "add_clip", "media": beach, "lane": 1, "at": 1]).clip)
        for j in [["op": "trim", "clip": k, "start": 2.25, "end": 4.25], ["op": "trim", "clip": k, "start": 2.25], ["op": "trim", "clip": k, "end": 4.25], ["op": "trim", "clip": k, "start": 3.25, "duration": 0.75], ["op": "trim", "clip": k, "in": 2.51, "out": 2.99]] as [JSON] {
            b.ok(j)
            let once = try b.comp, r = b.ok(j)
            #expect(try b.comp == once && r.message.hasPrefix("Nothing to trim"), "\(j.string()): \(r.all)")
        }
        // In the row of the main lane an earlier part of the file begins earlier there. It is no frame longer than what was asked for.
        for (a, z) in [(1.65, 2.0), (0.5, 1.99), (2.51, 2.99), (0.01, 0.35)] {
            b.ok(["op": "trim", "clip": "c2", "in": 4, "out": 4.5])
            let j: JSON = ["op": "trim", "clip": "c2", "in": .number(a), "out": .number(z)], r = b.ok(j), n = try b.clip("c2"), once = try b.comp
            #expect(abs(n.sourceIn - a) < 0.018 && abs(n.sourceIn + n.sourceDuration - z) < 0.018, "\(a)–\(z): \(r.all)")
            b.ok(j)
            #expect(try b.comp == once, "\(a)–\(z) twice")
            b.ok(["op": "set", "clip": "c2", "set": ["in": 0, "duration": 6]])
        }
        // The first second lies in the middle between two frames when the clip began half a frame off.
        let half = b.ok(["op": "add_clip", "media": beach, "lane": 2, "at": 1, "in": .number(1 + 0.5 / 30)]).clip
        for second in [2, 2.5] as [JSON] {
            b.ok(["op": "trim", "clip": .string(half), "in": second])
            #expect(b.ok(["op": "trim", "clip": .string(half), "in": second]).message.hasPrefix("Nothing to trim"), "\(second.string())")
        }
    }

    /// A still, and a clip with a speed ramp, show what their keyframes for time say: that is what “in” moves, once, and what the answers tell.
    @Test func whatACurveShows() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        let still = b.ok(["op": "freeze_frame", "clip": "c2", "at": 4, "duration": 2]).clip, third: JSON = ["op": "set", "clip": .string(still), "set": ["in": 3]]
        #expect(b.ok(third).message.contains("shows 0:03.00 of its file instead of 0:04.00") && b.ok(third).message.hasPrefix("Nothing to change"))
        #expect(try b.clip(still).sourceTime(at: 1) == 3)
        b.no(["op": "trim", "clip": .string(still), "in": 1, "out": 2], "shows one picture of its file, the one at 0:03.00", #"set {"clip": "\#(still)", "set": {"in": 1}}"#)
        // The one it shows already is no other one.
        #expect(!b.no(["op": "set", "clip": .string(still), "set": ["out": 3]], "shows one picture of its file").message.contains("To show another one"))
        #expect(!b.ok(["op": "trim", "clip": .string(still), "duration": 1]).message.contains("plays"))
        func shown() throws -> [Double] { let k = try b.clip("c2"); return [k.sourceTime(at: 0), k.sourceTime(at: k.duration)] }
        func near(_ a: [Double], _ b: [Double]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 0.05 } }
        b.ok(["op": "speed_ramp", "clip": "c2", "points": [["at": "0%", "speed": 1], ["at": "100%", "speed": 2]]])
        let r = b.ok(["op": "trim", "clip": "c2", "in": 1, "out": 3]), part = try shown()
        #expect(near(part, [1, 3]) && r.message.contains("plays 0:0"), "\(part) \(r.all)")
        b.ok(["op": "slip", "clip": "c2", "by": 1])
        for _ in 0..<2 { b.ok(["op": "set", "clip": "c2", "set": ["in": 0.5]]) }
        let moved = try shown()
        #expect(near(moved, [0.5, 2.5]), "\(moved)")
        b.no(["op": "trim", "clip": "c2", "in": 4], "has a speed ramp and shows only 0:00.50–0:02.4", #"set {"clip": "c2", "set": {"in": 4}}"#)
        // (Where the file is too short for that the other call isn't named in turn.)
        let far = b.ok(["op": "set", "clip": "c2", "set": ["in": 5]])
        #expect(far.all.contains("c2 can only start at 0:04.0") && !far.all.contains("trim {"), "\(far.all)")
        b.ok(["op": "undo"])
        // Backwards one picture is the same, and the same ramp once more is the same ramp.
        let still2 = b.ok(["op": "set", "clip": .string(still), "set": ["reversed": true]])
        #expect(still2.message.hasPrefix("Nothing to change") && still2.all.contains("shows one frame all the time, so “reversed” does nothing there"), "\(still2.all)")
        let third2 = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "lane": 1, "at": 8]).clip, ramp: JSON = ["op": "speed_ramp", "clip": .string(third2), "style": "slow_to_fast"]
        b.ok(["op": "trim", "clip": .string(third2), "start": 9.266666667])
        b.ok(ramp)
        let once = try b.comp
        b.ok(ramp)
        #expect(try b.comp == once)
    }

    /// Where there is no more of the file nothing is told as done, and the length that is offered is one that makes the clip shorter.
    @Test func aFileHasItsEnds() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        func slip(_ s: Double) -> CommandResult { b.ok(["op": "slip", "clip": .string(k), "by": .number(s)]) }
        #expect(slip(1).message == "Nothing was changed: \(k) “beach” shows 0:00.00–0:06.00 of its file, and there is nothing after that.")
        #expect(b.ok(["op": "slip", "clip": .string(k), "in": 0]).message == "Nothing to change: \(k) “beach” shows 0:00.00–0:06.00 of its file already.")
        b.ok(["op": "trim", "clip": .string(k), "in": 2, "out": 4])
        let far = slip(5)
        #expect(far.message.contains("shows 0:04.00–0:06.00 of its file now") && far.warnings.contains { $0.contains("so it moved by 2 s instead of 5 s") }, "\(far.all)")
        #expect(slip(-9).message.contains("shows 0:00.00–0:02.00") && slip(-1).message.hasSuffix("there is nothing before that."))
        let text = b.ok(["op": "add_text", "text": "Hi", "at": 5, "duration": 0.1]).clip
        b.no(["op": "trim", "clip": .string(text), "end": 2], "would be empty", #"trim {"clip": "\#(text)", "duration": 0.0"#)
    }

    /// “in” and a length are one part of the file. A clip that had all of it began with its first second all the same.
    @Test func aPartOfTheFileIsSetAtOnce() throws {
        let b = try Bench.trip(), k = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        for back in [false, true] {
            b.ok(["op": "set", "clip": .string(k), "set": ["reversed": .bool(back)]])
            for (part, from, to) in [(["in": 1, "duration": 2], 1, 3), (["in": 2, "out": 5], 2, 5), (["in": 0, "duration": 6], 0, 6), (["in": "50%", "out": "end"], 3, 6), (["in": 1, "end": 4], 1, 5)] as [([String: JSON], Double, Double)] {
                let j: JSON = ["op": "set", "clip": .string(k), "set": .object(part)], r = b.ok(j), n = try b.clip(k), once = try b.comp
                #expect(abs(n.sourceIn - from) < 0.01 && abs(n.sourceIn + n.sourceDuration - to) < 0.01 && !r.all.contains("can only"), "\(part), backwards \(back): \(n.sourceIn), \(n.sourceDuration) long: \(r.all)")
                b.ok(j)
                #expect(try b.comp == once, "\(part) twice")
            }
        }
        b.no(["op": "set", "clip": .string(k), "set": ["in": 3, "out": 2]], "“out” (0:02.00) has to be after “in” (0:03.00)")
        // A place on the timeline says how long it is, too. Alone it can't begin later, and the call that makes it shorter is said.
        let up = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "lane": 1, "at": 1]).clip, alone = b.ok(["op": "set", "clip": .string(up), "set": ["in": 1]])
        #expect(alone.message.hasPrefix("Nothing was changed") && alone.all.contains(#"To let it start at 0:01.00 and get shorter: trim {"clip": "\#(up)", "in": 1}."#), "\(alone.all)")
        for _ in 0..<2 {
            let r = b.ok(["op": "set", "clip": .string(up), "set": ["in": 1, "start": 2, "end": 5]]), n = try b.clip(up)
            #expect(n.start == 2 && n.duration == 3 && n.sourceIn == 1, "\(r.all)")
        }
        let r = b.ok(["op": "trim", "clip": .string(up), "in": 2, "start": 6])
        #expect(try b.clip(up).start == 3 && r.warnings.contains { $0.hasPrefix("“in” and “start” say different things, so “start” was left out. To play it from 0:02.00 of its file at 0:06.00–0:08.00: set {") }, "\(r.all)")
        // On the main lane the start is no choice, but both times say how long it is to be.
        b.ok(["op": "set", "clip": .string(k), "set": ["in": 0, "duration": 6, "reversed": false]])
        let row = b.ok(["op": "trim", "clip": .string(k), "in": 1, "start": 0, "end": 3])
        #expect(row.all.contains(#"“in” and “start” say different things, so “start” was left out. To play 3 s of it from 0:01.00 on: set {"clip": "\#(k)", "set": {"duration": 3, "in": 1}}."#), "\(row.all)")
        #expect(b.ok(["op": "trim", "clip": .string(k), "in": 0, "out": 2, "end": 5]).all.contains("“out” and “end” say different things, so “end” was left out."))
        #expect(!b.ok(["op": "trim", "clip": .string(k), "in": 1, "out": 2, "start": 0, "end": 1]).all.contains("left out"))
        // The file ends before the length that is asked for: it is as long as it can be already, so there is nothing to offer.
        let most = b.ok(["op": "trim", "clip": .string(k), "in": 0.5, "start": 3, "duration": 20])
        #expect(try b.clip(k).duration == 5.5 && most.all.contains("so “start” was left out.") && !most.all.contains("To play"), "\(most.all)")
    }

    /// An end and a length say when a clip starts. In the row of the main lane the length counts, and the answer has one length before and one after.
    @Test func anEndAndALength() throws {
        let b = try Bench.colors(), beach = b.ok(["op": "add_clip", "media": .string(Material.beach.path)]).clip
        b.ok(["op": "set", "clip": "c6", "set": ["start": 1, "duration": 3]])
        let odd = "“duration” and “end” say different things, so “end” was left out: "
        for (clip, set, from, to, said, note) in [
            ("c6", ["end": 6, "duration": 2], 4, 6, "3 s → 2 s long (0:04.00–0:06.00), moved to 0:04.00–0:06.00 on lane 1.", nil), ("c6", ["end": 9, "duration": 2, "lane": 3], 7, 9, "3 s → 2 s long (0:07.00–0:09.00), moved to 0:07.00–0:09.00 on lane 3.", nil),
            ("c6", ["start": 2, "end": 6, "duration": 2], 2, 4, "3 s → 2 s long (0:02.00–0:04.00), moved to 0:02.00–0:04.00 on lane 1.", odd + "the length is 2 s."), ("c6", ["end": 1, "duration": 2], 1, 3, "3 s → 2 s long (0:01.00–0:03.00).", odd + "the start stays, and the length is 2 s."),
            ("c2", ["end": 5, "duration": 1], 2, 3, "2 s → 1 s long (0:02.00–0:03.00)", odd + "the start stays, and the length is 1 s."), ("c2", ["end": 3, "duration": 1], 2, 3, "2 s → 1 s long (0:02.00–0:03.00)", nil),
            (beach, ["start": 11, "end": 13], 10, 12, "6 s → 2 s long (0:10.00–0:12.00), plays 0:01.00–0:03.00 of the file.", nil),
        ] as [(ID, JSON, Double, Double, String, String?)] {
            let r = b.ok(["op": "set", "clip": .string(clip), "set": set]), k = b.k(clip)
            #expect(k.start == from && k.end == to && r.message.contains(said) && r.warnings.filter { $0.contains("say different things") } == [note].compactMap { $0 }, "\(set.string()): \(r)")
            b.ok(["op": "undo"])
        }
    }

    @Test func addingSaysWhatIsWrong() throws {
        let b = try Bench.trip(), file = Material.beach.path
        b.no(["op": "add_clip"], "media")
        b.no(["op": "add_clip", "media": "beach"], "no media")
        b.no(["op": "add_clip", "media": "/nowhere/beach.mov"], "no file")
        b.no(["op": "add_clip", "media": .string(Material.beach.deletingLastPathComponent().appendingPathComponent("beech.mov").path)], "/beach.mov”?")
        b.no(["op": "add_clip", "media": .string(file), "in": 9], "only")
        b.no(["op": "add_clip", "media": .string(file), "in": 3, "out": 1], "after")
        b.no(["op": "add_clip", "media": .string(file), "after": "c9"], "no clip “c9”")
        b.no(["op": "add_clip", "media": .string(file), "duration": "soon"], "“duration” is a time")
        #expect(try b.comp.clips.isEmpty && b.project.media.isEmpty)
        // Longer than the file: as long as there is footage.
        let long = b.ok(["op": "add_clip", "media": .string(file), "in": 4, "duration": 9])
        #expect(try b.clip(long.clip).duration == 2)
        #expect(long.warnings.contains { $0.contains("has only 2 s from there") })
        let odd = b.ok(["op": "add_clip", "media": "beach", "colour": "red", "sparkle": 3])
        #expect(odd.warnings.contains { $0.contains("sparkle") })
    }

    /// The song takes all the time the picture has. What the answer offers for the other sound works as it stands.
    @Test func aSoundThatIsLeftOut() throws {
        let b = try Bench.trip(), r = b.ok(["op": "add_clip", "media": .list([Material.sunset.path, Material.song.path, Material.voice.path])])
        let m = try #require(try b.project.media.last)
        #expect(r.clips.count == 2 && r.warnings.contains { $0.contains("was left out") && $0.hasSuffix(#"To hear both together: add_clip {"media": "\#(m.id)", "at": 0}."#) }, "\(r.warnings)")
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(m.id), "at": 0]).clip).name == "voice")
    }

    @Test func picturesAndSound() throws {
        let b = try Bench.trip()
        let two = b.ok(["op": "add_clip", "media": .list([Material.sunset.path, Material.tower.path]), "duration": 2])
        #expect(two.clips.count == 2)
        let (a, z) = (two.clips[0], two.clips[1]), row = "\(a) 0-2, \(z) 2-4"
        #expect(try b.row() == row)
        #expect(two.warnings.contains { $0.contains("\(z) “tower”") && $0.contains("at the sides") } && !two.all.contains("\(a) “sunset” (640"))
        // Sound lies under the picture from the start; it doesn't push anything.
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path)])
        let k = try b.clip(song.clip)
        #expect(k.lane == -1 && k.start == 0 && k.duration == 24)
        #expect(song.warnings.contains { $0.contains("after the last picture") })
        #expect(try b.row() == row)
        #expect(try b.clip(b.ok(["op": "add_clip", "media": .string(Material.voice.path), "at": 1]).clip).lane == -2)
    }

    @Test func textAndShapes() throws {
        let b = try Bench.colors()
        #expect(try b.row(1) == "c6 0-2")
        let t = b.ok(["op": "add_text", "content": "Rome,\\n1962", "start": "3", "duration": 2, "fontSize": 72, "colour": "gold", "position": "bottom left", "bold": true, "motion": "rise", "shadow": true])
        let k = try b.clip(t.clip)
        #expect(k.kind == .text && k.start == 3 && k.duration == 2 && k.lane == 1 && k.name == "Rome, 1962")
        #expect(k.props["text"]?.value == .text("Rome,\n1962"))
        #expect(k.props["size"]?.value == .number(72))
        #expect(k.props["color"]?.value.color == RGBA("gold"))
        #expect(k.props["position"]?.isAnimated == true || k.props["opacity"]?.isAnimated == true)
        #expect(k.props["shadow"]?.value == .number(50) && k.effects.isEmpty)
        #expect(t.warnings.isEmpty, "\(t.warnings)")
        b.no(["op": "add_text", "text": "  "], "what should it say")
        b.no(["op": "add_text", "text": "Hi", "motion": "teleport"], "no motion “teleport”")
        // A typing mistake in a property is no reason to make nothing.
        let odd = b.ok(["op": "add_text", "text": "Hi", "sise": 40])
        #expect(odd.warnings.contains { $0.contains("“sise” isn't a property") && $0.contains("“size”") })

        let s = b.ok(["op": "add_shape", "type": "circle", "size": 120, "color": "red", "at": 1])
        let shape = try b.clip(s.clip)
        #expect(shape.kind == .shape && shape.props["shapeSize"]?.value == .point(Vec2(120, 120)) && shape.props["fill"]?.value.color == RGBA("red"))
        b.no(["op": "add_shape", "shape": "blob"], "blob")
        #expect(try b.clip(b.ok(["op": "add_adjustment", "effect": "vhs"]).clip).effects.first?.type == "vhs")
        // One grade over everything is one call, also when a look is asked for like an effect.
        for call: JSON in [["op": "add_adjustment", "look": "Teal Punch", "strength": 70], ["op": "add_adjustment", "effect": "teal punch", "strength": 70], ["op": "add_adjustment", "effect": ["type": "Teal Punch", "settings": ["strength": 70]]]] {
            let k = try b.clip(b.ok(call).clip), look = try #require(k.effects.first)
            #expect(k.name == "Teal Punch" && look.type == "chimeraFX" && look.params["strength"]?.value.number == 70 && look.params["look"]?.value.text.contains("Teal Punch") == true, "\(k)")
        }
        // What the clip doesn't have itself is for the effect beside it.
        for call: JSON in [["op": "add_text", "text": "Hi", "at": 6, "size": 40], ["op": "add_shape", "shape": "heart", "opacity": 60], ["op": "add_adjustment"]] {
            let r = b.ok(.object(call.object?.merging(["effect": "glow", "settings": ["amount": 60]]) { a, _ in a } ?? [:])), k = try b.clip(r.clip)
            #expect(k.effects.map(\.type) == ["glow"] && k.effects[0].params["amount"]?.value.number == 60 && !r.all.contains("ignored") && r.message.contains("It has Glow (\(k.effects[0].id)) with amount 60%"), "\(r.all)")
        }
        // What is called an effect and is a movement is one, and the other way round.
        for (call, type, said) in [(["op": "add_text", "text": "Yo", "at": 8, "effect": "typewriter"], nil, "“Typewriter” is a motion, so “effect” was read as “motion”."), (["op": "add_text", "text": "Yo", "at": 8, "motion": "glow"], "glow", "“Glow” is an effect, so “motion” was read as “effect”."),
                                   (["op": "add_shape", "shape": "star", "effect": "vhs"], "vhs", nil), (["op": "add_shape", "shape": "star", "effect": "teal punch"], "chimeraFX", nil), (["op": "add_shape", "shape": "star", "effect": "bounce"], nil, "“effect” was taken as “motion”.")] as [(JSON, String?, String?)] {
            let r = b.ok(call), k = try b.clip(r.clip)
            #expect(k.effects.first { $0.type != "typewriter" }?.type == type && r.warnings.filter { $0.contains("“effect”") } == [said].compactMap { $0 } && (type != nil || r.message.contains("It arrives with ")), "\(r.all) \(k.effects)")
            b.ok(["op": "undo"])
        }
        // (With how much of it, too.)
        for call: JSON in [["op": "add_shape", "shape": "star", "effect": "strong glow"], ["op": "add_text", "text": "Yo", "at": 8, "motion": "strong glow, fade in"]] {
            #expect(try b.clip(b.ok(call).clip).effects.map { $0.params["amount"]?.value.number } == [150])
        }
        // A new clip takes one as well, and a song goes without it.
        let file = JSON.string(Material.beach.path)
        for call: JSON in [["op": "add_clip", "media": file, "look": "Teal Punch"], ["op": "add_clip", "media": file, "effect": "Teal Punch"], ["op": "add_clip", "media": [file, .string(Material.song.path)], "look": "Teal Punch"]] {
            let r = b.ok(call)
            #expect(try b.clip(r.clip).effects.compactMap(Show.look) == ["Teal Punch"] && !r.all.contains("ignored") && !r.message.contains("Each has"), "\(r.all)")
        }
        for call: [String: JSON] in [["look": "teal punch at 50 percent"], ["look": "Teal Punch", "strength": 50], ["look": "Teal Punch", "effect": "glow", "strength": 50, "threshold": 30]] {
            let r = b.ok(.object(call.merging(["op": "add_clip", "media": file]) { a, _ in a })), k = try b.clip(r.clip)
            #expect(k.effects.first?.params["strength"]?.value.number == 50 && k.effects.dropFirst().allSatisfy { $0.params.mapValues(\.value.number) == ["threshold": 30] } && !r.all.contains("ignored"), "\(r.all)")
        }
        // How much of a look stands behind its name, but the name of a file stays as it is.
        let table = b.folder.appendingPathComponent("Mine at 50%.cube")
        try ("LUT_3D_SIZE 2\n" + (0..<8).map { "\(1 - $0 & 1) \(1 - $0 >> 1 & 1) \(1 - $0 >> 2)" }.joined(separator: "\n")).write(to: table, atomically: true, encoding: .utf8)
        #expect(b.ok(["op": "add_clip", "media": file, "look": .string(table.path)]).message.contains("“Mine at 50%”") && b.ok(["op": "apply_look", "clip": "c1", "look": .string(table.path)]).message.contains("has the look “Mine at 50%”"))
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "add_clip", "media": .string(Material.voice.path), "look": "Teal Punch"]).warnings.contains { $0.contains("“look” isn't a property of an audio clip, so it was ignored") })
        let g = b.ok(["op": "add_generator", "generator": "audio visualizer", "duration": 3])
        #expect(try b.clip(g.clip).effects.first?.type == "audioBars")
        // An effect needs a picture, so it lies over all of them.
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "vhs"]).clip).kind == .adjustment)
        // With a clip it goes on that, however the clip is named.
        for (n, e) in [("clip", "vhs"), ("over", "crt")] { b.ok(.object(["op": "add_generator", "generator": .string(e), n: "c1"])) }
        #expect(try b.clip("c1").effects.map(\.type) == ["vhs", "crt"])
    }

    /// What would hide the video follows it; what the video shows through lies over it.
    @Test func generatorsFollowEachOtherOrLieOver() throws {
        let b = try Bench.colors()
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "aurora", "duration": 3]).clip).start == 10)
        let r = b.ok(["op": "add_generator", "generator": "poolWater"])
        #expect(try b.clip(r.clip).start == 13 && b.clip(r.clip).lane == 0 && r.warnings.isEmpty, "\(r.warnings)")
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "rain"]).clip).lane > 0)
        let over = b.ok(["op": "add_generator", "generator": "aurora", "at": 1, "duration": 2])
        #expect(try b.clip(over.clip).lane > 0 && over.warnings.contains { $0.contains("hides the main lane") })
        #expect(try b.clip(b.ok(["op": "add_generator", "generator": "starfield", "opacity": 40]).clip).lane > 0)
    }

    // MARK: Cutting and moving

    @Test func splitsAtOneOrManyTimes() throws {
        let b = try Bench.colors()
        #expect(b.ok(["op": "split", "at": 1]).clips == ["c1", "c7"])
        #expect(try b.row() == "c1 0-1, c7 1-2, c2 2-4, c3 4-6, c4 6-8, c5 8-10")
        // The text above stays whole unless it is named.
        #expect(try b.row(1) == "c6 0-2")
        b.ok(["op": "split", "at": "3, 5, 0:07"])
        #expect(try b.row() == "c1 0-1, c7 1-2, c2 2-3, c8 3-4, c3 4-5, c9 5-6, c4 6-7, c10 7-8, c5 8-10")
        // A share is one of the clip; seconds from the clip's start are understood.
        b.ok(["op": "split", "clip": "c5", "at": "50%"])
        #expect(try b.row().hasSuffix("c5 8-9, c11 9-10"))
        let r = b.ok(["op": "split", "clip": "c11", "at": 0.5])
        #expect(r.warnings.contains { $0.contains("counted from its start") })
        #expect(try b.row().hasSuffix("c11 9-9.5, c12 9.5-10"))
        b.no(["op": "split", "at": 40], "nothing to cut")
        b.no(["op": "split", "clip": "c1", "at": 5], "isn't running")
        b.no(["op": "split"], "at")
    }

    @Test func aCutThatIsThereAlready() throws {
        let b = try Bench.colors(), two: JSON = ["op": "split", "clip": "c6", "at": "0.5, 1.5"], all: JSON = ["op": "split", "clip": "all", "at": 5], marks: JSON = ["op": "split", "clip": "c4", "at": "markers"]
        #expect(b.ok(["op": "split", "clip": "c2", "at": 4]).message == "Nothing was cut: c2 “Solid” and c3 “Solid” meet at 0:04.00 already.")
        // Where it begins, so many seconds of it can be meant as well.
        let long = try Bench.trip()
        for n in [2, 5] { long.ok(["op": "add_solid", "color": "red", "duration": .num(n)]) }
        #expect(long.ok(["op": "split", "clip": "c2", "at": 2]).message == #"Nothing was cut: c1 “Solid” and c2 “Solid” meet at 0:02.00 already. For 2 s after the start of c2: split {"project": "trip", "at": 4, "clip": "c2"}."#)
        b.ok(two)
        #expect(b.ok(two).message == "Nothing was cut: clips begin or end at 0:00.50 and 0:01.50 already.")
        // Not counted from the start of the long one either.
        b.ok(["op": "add_text", "text": "Long", "at": 3, "duration": 17]); b.ok(all)
        #expect(b.ok(all).message == "Nothing was cut: c3 “Solid” and c11 “Solid” meet at 0:05.00 already.")
        b.ok(["op": "add_markers", "at": "7, 9"]); b.ok(marks)
        let before = try b.row()
        #expect(b.ok(marks).message.hasPrefix("Nothing was cut: c4 “Solid” and "))
        #expect(try b.row() == before && b.row(1) == "c6 0-0.5, c7 0.5-1.5, c8 1.5-2, c9 3-5, c10 5-20")
        // One of these times is none where it is cut.
        b.no(["op": "split", "clip": "c6", "at": "0.5, 1"], "isn't running at 0:00.50, 0:01.00")
    }

    /// What is between the two goes, or it is all that stays: one of the two destroys most of the clip.
    @Test func aCutWithAStartAndAnEnd() throws {
        let b = try Bench.colors(), before = try b.row()
        for name in ["cut", "split_clip", "cut_video", "slice_clip", "cut_segment", "extract", "extract_clip"] {
            b.no(["op": .string(name), "clip": "c2", "start": 2.5, "end": 3], #"take that part out: delete_range {"from": 2.5, "to": 3, "clip": "c2"}"#, #"keep only that part: trim {"clip": "c2", "start": 2.5, "end": 3}"#)
        }
        b.no(["op": "cut", "clip": "all", "from": 2.5, "duration": 0.5], #"take that part out: delete_range {"from": 2.5, "to": 3}"#, #"delete_range {"from": 3, "to": "end"}, then delete_range {"from": 0, "to": 2.5}"#)
        b.no(["op": "cut", "clip": "c2", "start": 3], #""at": 3, "clip": "c2"}"#, #"trim {"clip": "c2", "start": 3}"#)
        #expect(try b.row() == before)
        b.ok(["op": "delete_range", "from": 2.5, "to": 3, "clip": "c2"])
        #expect(try b.comp.duration == 9.5 && b.clip("c2").duration == 0.5)
        b.ok(["op": "undo"])
        b.ok(["op": "trim", "clip": "c2", "start": 2.5, "end": 3])
        #expect(try b.comp.duration == 8.5 && b.clip("c2").duration == 0.5)
        // “Cut out” and “remove” say what is meant, and a 0 is only filled in.
        for name in ["cut_out", "remove_segment"] { b.ok(["op": .string(name), "from": 1, "to": 1.5]) }
        b.ok(["op": "split", "clip": "c1", "at": 0.5, "end": 0])
        #expect(try b.comp.duration == 7.5 && b.clip("c1").duration == 0.5)
        // What lies over the video has no part that delete_range could take out of it alone, and a part that isn't in the clip can't be kept.
        let c = try Bench.colors(), was = try c.project
        #expect(!c.no(["op": "cut", "clip": "c6", "start": 0.5, "end": 1], #"trim {"clip": "c6", "start": 0.5, "end": 1}"#).message.contains("undo"))
        #expect(!c.no(["op": "cut", "clip": "c2", "start": 7, "end": 8], "c2").message.contains("trim {"))
        c.no(["op": "batch", "ops": [["op": "cut", "clip": "c2", "start": 2.5, "end": 3]]], "can mean two things")
        c.no(["op": "cut", "clip": "c99", "start": 2, "end": 3], "no clip “c99”")
        #expect(try c.project == was)
    }

    @Test func trims() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path), "in": 1, "out": 5])
        b.ok(["op": "add_solid", "duration": 2])
        b.ok(["op": "trim", "clip": "c2", "end": 3])
        #expect(try b.row() == "c2 0-3, c3 3-5")
        b.ok(["op": "trim", "clip": "c2", "start": 1])
        #expect(try b.row() == "c2 0-2, c3 2-4")
        #expect(try b.clip("c2").sourceIn == 2)
        b.ok(["op": "trim", "clip": "c2", "in": 0.5, "out": 4.5])
        #expect(try b.row() == "c2 0-4, c3 4-6")
        #expect(try b.clip("c2").sourceIn == 0.5)
        b.ok(["op": "trim", "clip": "c2", "end": "-1"])
        #expect(try b.clip("c2").duration == 3)
        b.ok(["op": "trim", "clip": "c2", "end": "+0.5"])
        #expect(try b.clip("c2").duration == 3.5)
        // So do “in” and “out”: a second less of the file.
        b.ok(["op": "trim", "clip": "c2", "out": -1])
        #expect(try b.clip("c2").duration == 2.5)
        b.ok(["op": "trim", "clip": "c2", "in": 0, "out": "+1"])
        #expect(try b.clip("c2").sourceIn == 0 && b.clip("c2").duration == 4)
        b.ok(["op": "trim", "clip": "c2", "in": "+0.5"])
        #expect(try b.clip("c2").sourceIn == 0.5 && b.clip("c2").duration == 3.5)
        let most = b.ok(["op": "trim", "clip": "c2", "duration": 20])
        #expect(try b.clip("c2").duration == 5.5)
        #expect(most.warnings.contains { $0.contains("no more of its source") })
        // Nothing begins before the video does.
        b.ok(["op": "add_title", "texts": ["Rome"], "at": 0.5, "duration": 2])
        let title = try #require(try b.comp.clips.first { $0.kind == .text }?.id), whole = try b.comp.duration
        b.no(["op": "trim", "clip": .string(title), "start": "-493"], "can't begin 493 s earlier")
        b.ok(["op": "trim", "clip": .string(title), "start": "-0.5"])
        #expect(try b.clip(title).start == 0 && b.comp.duration == whole)
        b.no(["op": "trim", "clip": "c2"], "Say what to trim")
        b.no(["op": "trim", "clip": "c2", "start": 5, "end": 4], "empty")
        b.no(["op": "trim", "clip": "c3", "in": 1], "no file")
        #expect(b.ok(["op": "trim", "clip": "c3", "duration": 2]).message.contains("Nothing to trim"))
    }

    @Test func movesClips() throws {
        let b = try Bench.colors()
        b.ok(["op": "move", "clip": "c5", "to": 0])
        #expect(try b.row() == "c5 0-2, c1 2-4, c2 4-6, c3 6-8, c4 8-10")
        b.ok(["op": "move", "clip": "c1", "after": "c3"])
        #expect(try b.row() == "c5 0-2, c2 2-4, c3 4-6, c1 6-8, c4 8-10")
        // A list says in which order.
        b.ok(["op": "move", "clips": ["c4", "c5"], "before": "c2"])
        #expect(try b.row() == "c4 0-2, c5 2-4, c2 4-6, c3 6-8, c1 8-10")
        // Off the main lane the others close up; on other lanes it can stand anywhere.
        b.ok(["op": "move", "clip": "c2", "lane": 2, "to": "0:07.5"])
        #expect(try b.row() == "c4 0-2, c5 2-4, c3 4-6, c1 6-8" && b.row(2) == "c2 7.5-9.5")
        b.ok(["op": "move", "clip": "c2", "by": -1])
        #expect(try b.row(2) == "c2 6.5-8.5")
        b.no(["op": "move", "clip": "c2"], "Say where")
        b.no(["op": "move", "clip": "c9", "to": 1], "no clip “c9”")
        b.no(["op": "move", "clip": "c2", "to": "c77"], "“to” is a time")
        // Both at once in `set`.
        b.ok(["op": "set", "clip": "c2", "set": ["lane": 1, "start": 3]])
        // The text went along with the clip it lies over.
        #expect(try b.row(1) == "c2 3-5, c6 6-8")
    }

    @Test func deletesAndCopies() throws {
        let b = try Bench.colors()
        b.ok(["op": "delete_clips", "clip": "c2, c4"])
        #expect(try b.row() == "c1 0-2, c3 2-4, c5 4-6")
        let r = b.ok(["op": "duplicate", "clip": "c3"])
        #expect(try b.row() == "c1 0-2, c3 2-4, \(r.clip) 4-6, c5 6-8")
        b.ok(["op": "duplicate", "clip": "c6", "count": 2, "to": 3])
        #expect(try b.row(1).hasPrefix("c6 0-2, c8 3-5, c9 5-7"))
        b.ok(["op": "delete_range", "from": 1, "to": 3])
        #expect(try b.comp.duration == 6)
        #expect(try b.row() == "c1 0-1, c3 1-2, \(r.clip) 2-4, c5 4-6")
        b.no(["op": "delete_range", "from": 3, "to": 1])
        // How long it is says where it ends, or where it begins.
        for (more, row) in [(["from": 1, "duration": 0.5], "c1 0-1, c3 1-1.5"), (["at": "0:01", "length": "0.5s"], "c1 0-1, c3 1-1.5"), (["to": 1, "seconds": 0.5], "c1 0-0.5, c3 0.5-1.5"), (["start": "end-0.5", "duration": 0.5], "c5 4-5.5")] as [([String: JSON], String)] {
            b.ok(.object(more.merging(["op": "delete_range"]) { a, _ in a }))
            let now = try b.row()
            #expect(now.contains(row), "\(more): \(now)")
            b.ok(["op": "undo"])
        }
        b.no(["op": "delete_range", "duration": 1], "“from”", "“to”")
        b.ok(["op": "delete_clips", "clip": "texts"])
        #expect(try b.comp.clips.allSatisfy { $0.kind != .text })
        b.ok(["op": "delete", "clip": "all"])
        #expect(try b.comp.clips.isEmpty)
        #expect(b.ok(["op": "delete_clips", "clip": "all"]).message.contains("Nothing to delete"))
    }

    /// A picture that gets longer, begins elsewhere or is copied goes under the words on its lane, like one that is put there.
    @Test func wordsStayInFrontOfTheirPicture() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": [.string(Material.beach.path), .string(Material.street.path)]])
        let k = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "at": 0, "duration": 2, "lane": 1]).clip, word = b.ok(["op": "add_text", "text": "Rome", "at": 3, "duration": 3, "lane": 1]).clip
        for j in [["op": "set", "speed": 0.4], ["op": "set", "start": 2.5], ["op": "trim", "start": 2.5, "end": 5], ["op": "speed_ramp", "points": [["at": 0, "speed": 1], ["at": 1, "speed": 0.2]]], ["op": "move", "to": 2.5],
                  ["op": "duplicate"], ["op": "duplicate", "count": 3], ["op": "duplicate", "to": 4], ["op": "batch", "commands": [["op": "set", "clip": .string(k), "speed": 0.4]]]] as [JSON] {
            let r = b.ok(j["op"] == "batch" ? j : .object((j.object ?? [:]).merging(["clip": .string(k)]) { a, _ in a })), c = try b.comp, front = c.clip(word)?.lane ?? 0
            #expect(c.clips.allSatisfy { $0.id == word || $0.lane < front || $0.end <= 3 || $0.start >= 6 } && c.clip(word)?.start == 3 && c.clips.count { $0.lane == 0 } == 2 && r.all.contains("\(word) “Rome” stays in front of ") && !r.all.contains("can't be seen"), "\(j.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        // So does one of the main lane that is put on theirs.
        for j in [["op": "move", "clip": "c2", "to": 3, "lane": 1], ["op": "set", "clip": "c2", "start": 3, "lane": 1], ["op": "duplicate", "clip": "c2", "to": 3, "lane": 1]] as [JSON] {
            let r = b.ok(j), n = try b.clip(r.clip)
            #expect(try n.lane == 1 && n.start == 3 && b.clip(word).lane == 2 && r.warnings.contains("\(word) “Rome” stays in front of it."), "\(j.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        // A copy for a lane of its own, above them, is meant to cover them. A small one is in nobody's way: it goes where there is room, and that is told.
        #expect(b.ok(["op": "duplicate", "clip": .string(k), "to": 3.5, "lane": 2]).warnings.contains { $0.contains("\(word) “Rome” can't be seen from 0:03.50 to 0:05.50") })
        b.ok(["op": "undo"])
        b.ok(["op": "set", "clip": .string(k), "scale": 30])
        #expect(b.ok(["op": "set", "clip": .string(k), "speed": 0.4]).warnings == ["Another clip is in the way on lane 1, so \(k) went to lane 2."])
        // A clip of a main lane that keeps its gaps goes under them as well.
        b.ok(["op": "undo"]); b.ok(["op": "update_project", "magnetic": false])
        let r = b.ok(["op": "move", "clip": "c2", "to": 3])
        #expect(try b.clip("c2").lane == 1 && b.clip(word).lane == 2 && r.warnings.contains("Another clip is in the way on the main lane, so c2 went to lane 1."), "\(r.all)")
    }

    /// What lies higher than the lane asked for stays there. Words that share that lane with a picture come to the front as well, a title as a whole.
    @Test func whatLiesHigherStaysThere() throws {
        let b = try Bench.trip(), file = JSON.string(Material.beach.path)
        b.ok(["op": "add_clip", "media": [file, .string(Material.street.path)]])
        let k = b.ok(["op": "add_clip", "media": file, "at": 0, "duration": 2, "lane": 1]).clip, title = b.ok(["op": "add_title", "title": "lower third", "texts": ["Ada", "Poet"], "at": 3, "duration": 2]).clips
        let logo = b.ok(["op": "add_clip", "media": .string(Material.street.path), "at": 0, "duration": 6, "lane": 8, "set": ["scale": 20]]).clip
        #expect(try title.map { try b.clip($0).lane }.min() == 1)
        for j in [["op": "set", "clip": .string(k), "speed": 0.4], ["op": "duplicate", "clip": .string(k), "to": 1.5], ["op": "duplicate", "clip": .string(k), "to": 3.5], ["op": "add_clip", "media": file, "at": 1, "duration": 3, "lane": 1], ["op": "add_clip", "media": file, "at": 1, "duration": 3], ["op": "add_clip", "media": file, "at": 1, "duration": 3, "lane": 3],
                  ["op": "move", "clip": "c2", "lane": 1], ["op": "set", "clip": "c4, c2", "set": ["lane": 1]]] as [JSON] {
            let r = b.ok(j), c = try b.comp, front = c.clips.filter { title.contains($0.id) || $0.id == logo }, pictures = c.clips.filter { $0.kind == .video && $0.id != logo }
            #expect(front.count == title.count + 1 && front.allSatisfy { f in pictures.allSatisfy { $0.lane < f.lane || $0.end <= f.start || $0.start >= f.end } } && !r.all.contains("Ada” can't be seen"), "\(j.string()): \(r.all)")
            #expect(Dictionary(grouping: c.clips, by: \.lane).values.allSatisfy { row in row.allSatisfy { a in row.allSatisfy { a.id == $0.id || a.end <= $0.start + 0.001 || a.start >= $0.end - 0.001 } } }, "\(j.string()): \(r.all)")
            #expect(title.map { c.clip($0)?.lane ?? 0 } == title.map { c.clip($0)?.lane ?? 0 }.sorted(), "\(j.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "set", "clip": .string(k), "speed": 0.4]).warnings.contains { $0.hasPrefix("The title \(title[0])–\(title[3]) “Ada” ") && $0.hasSuffix(" in front of it.") })
        b.ok(["op": "undo"])
        // On the lane of a title it is where it was sent, and all of the title in front of it.
        for op in ["move", "set", "duplicate"] as [JSON] {
            let r = b.ok(["op": op, "clip": .string(k), op == "set" ? "start" : "to": 3.5, "lane": 2]), low = try title.map { try b.clip($0).lane }.min() ?? 0
            #expect(try b.clip(r.clip).lane == 2 && low > 2 && b.clip(logo).lane > low + 3 && !r.all.contains("Ada” can't be seen"), "\(r.all)")
            b.ok(["op": "undo"])
        }
        // Of two only one has the title over it, and both are on that lane.
        let far = b.ok(["op": "add_clip", "media": file, "at": 7, "duration": 1, "lane": 0]).clip
        for op in ["move", "set"] as [JSON] {
            let r = b.ok(["op": op, "clip": .string("c2, \(far)"), "lane": 2])
            #expect(try b.clip("c2").lane == 2 && b.clip(far).lane == 2 && title.allSatisfy { try b.clip($0).lane > 2 }, "\(r.all)")
            b.ok(["op": "undo"])
        }
        b.ok(["op": "undo"])
        // “Up” is meant to cover what is on the next lane, a title as a whole, but nothing above that. (Out of the main lane it goes to a lane, as with its number.)
        let next = b.ok(["op": "add_text", "text": "Next", "at": 3, "duration": 2, "lane": 3]).clip
        b.ok(["op": "move", "clip": .string(k), "to": 3.5, "lane": 1])
        let r = b.ok(["op": "move", "clip": .string(k), "lane": "up"]), top = try title.map { try b.clip($0).lane }.max() ?? 0
        #expect(try b.clip(k).lane == top + 1 && b.clip(next).lane > top + 1 && b.clip(logo).lane > top + 1 && r.warnings.contains { $0.hasPrefix("The title ") && $0.contains("can't be seen") }, "\(r.all)")
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        b.ok(["op": "move", "clip": "c2", "lane": "up"])
        #expect(try b.clip("c2").lane < title.map { try b.clip($0).lane }.min() ?? 0)
        b.ok(["op": "undo"])
        // Words that another picture covers already don't come out from under it.
        b.ok(["op": "undo"])
        let word = b.ok(["op": "add_text", "text": "Under", "at": 0.5, "duration": 1, "lane": 1]).clip, was = try b.clip(word).lane
        b.ok(["op": "move", "clip": .string(k), "lane": 5])
        b.ok(["op": "add_clip", "media": file, "at": 0, "duration": 2.5])
        #expect(try was < 5 && b.clip(word).lane < b.clip(k).lane)
        // The second file of one call goes under the words as well.
        let late = b.ok(["op": "add_text", "text": "Late", "at": 8, "duration": 1, "lane": 1]).clip, two = b.ok(["op": "add_clip", "media": [file, file], "at": 5, "duration": 2.5])
        #expect(try two.clips.allSatisfy { try b.clip($0).lane == b.clip(two.clip).lane } && b.clip(late).lane > b.clip(two.clip).lane && !two.all.contains("“Late” can't be seen"), "\(two.all)")
    }

    /// “Blur the video while the title is on”: the title stays sharp, and so does a small picture.
    @Test func anAdjustmentClipStaysUnderTheWords() throws {
        let b = try Bench.trip(), file = JSON.string(Material.beach.path)
        let main = b.ok(["op": "add_clip", "media": file]).clip, title = b.ok(["op": "add_title", "title": "lower third", "texts": ["Ada", "Poet"], "at": 1, "duration": 2]).clips
        let logo = b.ok(["op": "add_clip", "media": .string(Material.street.path), "at": 0, "duration": 4, "lane": 8, "set": ["scale": 20]]).clip, row = try b.clip(main)
        func isBelow(_ k: Clip) throws -> Bool { try (title + [logo]).allSatisfy { try b.clip($0).lane > k.lane } && b.clip(main) == row }
        for j in [["op": "add_effect", "clip": .string(main), "effect": "blur"], ["op": "apply_look", "clip": .string(main), "look": "Silver"], ["op": "add_adjustment", "effect": "blur", "lane": 1], ["op": "add_adjustment", "effect": "blur", "lane": 0]] as [[String: JSON]] {
            let call = JSON.object(j.merging(["at": 1, "duration": 2]) { a, _ in a }), r = b.ok(call), k = try b.clip(r.clip)
            #expect(try k.kind == .adjustment && k.lane == 1 && isBelow(k) && r.all.contains("“Ada” stays in front of it.") && r.all.contains("On the main lane the picture would be black") == (j["lane"] == 0), "\(r.all)")
            #expect(b.ok(call).message.hasPrefix("Nothing was added: \(k.id)"))
            // One more of them comes after it, and still under the words.
            let m = b.ok(["op": "add_effect", "clip": .string(main), "effect": "vhs", "at": 1.5, "duration": 1]), more = try b.clip(m.clip)
            #expect(try more.lane == 2 && isBelow(more) && !m.all.contains("no room"), "\(m.all)")
            b.ok(["op": "undo", "steps": 2])
        }
        // The same when it starts elsewhere, is copied, or comes back from the front.
        let over = b.ok(["op": "add_adjustment", "effect": "blur", "at": 0, "duration": 0.8, "lane": 1]).clip
        for (j, lane) in [(["op": "set", "set": ["start": 1.5]], 1), (["op": "duplicate", "to": 2], 2), (["op": "move", "lane": "front"], nil), (["op": "move", "lane": 1], 1), (["op": "move", "lane": "front"], nil), (["op": "set", "set": ["lane": 0]], 1), (["op": "duplicate", "to": 0.5, "lane": 0], 1), (["op": "move", "lane": "front"], nil), (["op": "move", "lane": "back"], 1)] as [([String: JSON], Int?)] {
            let r = b.ok(.object(j.merging(["clip": .string(over)]) { a, _ in a })), k = try b.clip(r.clip)
            #expect(try lane == nil ? !isBelow(k) : k.lane == lane && isBelow(k), "\(r.all)")
        }
        b.no(["op": "move", "clip": .string(over), "lane": "down"], "An adjustment clip changes only what is below it.")
        // Over words it changes the picture around them, too, and that is told.
        for (id, isPart) in [(title[2], true), (main, false)] {
            let r = b.ok(["op": "add_effect", "clip": .string(id), "effect": "glow", "at": 0.5, "duration": 0.5])
            #expect(r.all.contains("not only \(id).") == isPart, "\(r.all)")
            b.ok(["op": "undo"])
        }
        // A picture beside another one of them stays as it is, too.
        let near = b.ok(["op": "add_clip", "media": file, "at": 4.5, "duration": 1, "lane": 1]).clip
        b.ok(["op": "add_adjustment", "effect": "vhs", "at": 5.5, "duration": 0.5, "lane": 1])
        #expect(try b.clip(b.ok(["op": "add_adjustment", "effect": "grain", "at": 5, "duration": 1, "lane": 1]).clip).lane == 1 && b.clip(near).lane == 2)
        b.ok(["op": "set_lane", "lane": 1, "locked": true])
        b.no(["op": "add_adjustment", "effect": "blur", "lane": 1], "Lane 1 is locked")
    }

    /// Answers say what lies in front of what, so a lane is asked for like that, too. “In front of c7” isn't lane 7.
    @Test func aLaneCanBeSaidByAClip() throws {
        let b = try Bench.colors(), word = b.ok(["op": "add_text", "text": "Low", "at": 2, "duration": 2, "lane": 1]).clip
        let title = b.ok(["op": "add_title", "title": "lower third", "texts": ["Ada", "Poet"], "at": 4, "duration": 2]).clips
        for (said, lane) in [("above \(word)", 2), ("same as \(word)", 1), ("in front of \(title[0])", 5), ("lane of \(word)", 1), ("4 (above \(word))", 4)] {
            for op in [["op": "move", "clip": "c6", "lane": .string(said)], ["op": "set", "clip": "c6", "set": ["lane": .string(said)]], ["op": "add_text", "text": "New", "at": 8, "lane": .string(said)]] as [JSON] {
                let r = b.ok(op)
                #expect(try b.clip(r.clip).lane == lane, "\(said): \(r.all)")
            }
            b.ok(["op": "undo"])
        }
        let song = b.ok(["op": "add_clip", "media": .string(Material.song.path)]).clip
        for said in ["below \(word)", "behind \(word)", word, "above \(song)", "above c99"] { b.no(["op": "move", "clip": "c6", "lane": .string(said)], "“lane” is a number") }
    }

    /// Where a copy can't be at the time or on the lane that was asked for, it says so, as a move does.
    @Test func aCopyWhereThereIsNoRoom() throws {
        let b = try Bench.colors(), r = b.ok(["op": "duplicate", "clip": "c1", "to": 5])
        #expect(try b.row() == "c1 0-2, c2 2-4, c3 4-6, \(r.clip) 6-8, c4 8-10, c5 10-12" && r.warnings.contains("The main lane has no gaps: \(r.clip) took its place in the row and starts at 0:06.00, not 0:05.00. Clips on other lanes can be anywhere."), "\(r.all)")
        b.ok(["op": "undo"])
        #expect(!b.ok(["op": "duplicate", "clip": "c1", "to": 6, "count": 2]).all.contains("no gaps") && !b.ok(["op": "duplicate", "clip": "c1"]).all.contains("no gaps"))
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        b.ok(["op": "add_text", "text": "There", "at": 5, "duration": 2, "lane": 2])
        let full = b.ok(["op": "duplicate", "clip": "c6", "to": 5, "lane": 2])
        #expect(try b.clip(full.clip).lane == 3 && full.warnings.contains("Lane 2 has no room there, so \(full.clip) went to lane 3."), "\(full.all)")
        #expect(!b.ok(["op": "duplicate", "clip": "c6", "to": 8, "lane": 2]).all.contains("no room"))
        // Two of them can come to play at the same time, under the same words.
        let two = try Bench.colors(), word = two.ok(["op": "add_text", "text": "There", "at": 2.2, "duration": 1, "lane": 1]).clip, k = two.ok(["op": "add_solid", "color": "navy", "at": 3.4, "duration": 1, "lane": 1]).clip
        let all = two.ok(["op": "duplicate", "clip": .string("c1, \(k)"), "to": 0, "count": 2]), twins = try all.clips.map(two.clip).filter { $0.lane > 0 }
        #expect(try twins.count == 2 && twins[0].start == twins[1].start && Set(twins.map(\.lane)) == [1, 2] && two.clip(word).lane == 3, "\(all.all)")
    }

    /// What gets longer somewhere else needs the room there, not where it was. A title does so as a whole.
    @Test func roomIsNeededWhereAClipGoes() throws {
        let b = try Bench.full(), next = b.ok(["op": "add_text", "text": "Next", "at": 1, "duration": 1, "lane": 3]).clip, first = b.ok(["op": "add_text", "text": "First", "at": 0, "duration": 1, "lane": 3]).clip
        let title = b.ok(["op": "add_title", "title": "lower third", "texts": ["Ada", "Poet"], "at": 0, "duration": 1]).clips, old = try b.comp
        let both: JSON = ["op": "set", "set": ["start": 2, "duration": 3]]
        let calls: [(String, JSON)] = [(first, both), (first, ["op": "set", "start": 2, "end": 5]), (first, ["op": "trim", "start": 2, "end": 5]), (first, ["op": "trim", "start": 2, "duration": 3]), (title[0], both), (title[0], ["op": "trim", "start": 2, "end": 5])]
        for (id, more) in calls {
            let r = b.ok(.object((more.object ?? [:]).merging(["clip": .string(id)]) { a, _ in a })), all = id == first ? [id] : title
            #expect(try all.allSatisfy { try b.clip($0).lane == old.clip($0)?.lane } && all.map { try b.clip($0).start }.min() == 2 && all.map { try b.clip($0).end }.max() == 5, "\(more.string()): \(r.all)")
            #expect(!r.all.contains("in the way") && !r.all.contains("no room"), "\(more.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        // On another lane as well.
        for more in [["lane": 9, "duration": 5], ["lane": 9, "end": 5]] as [JSON] {
            let r = b.ok(["op": "set", "clip": .string(first), "set": more])
            #expect(try b.clip(first).lane == 9 && b.clip(first).duration == 5 && !r.all.contains("in the way"), "\(more.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        // Where there is none it says so.
        #expect(b.ok(["op": "trim", "clip": .string(first), "start": 1, "end": 4]).warnings.contains("Another clip is in the way on lane 3, so \(first) went to lane \(try b.clip(first).lane)."))
        #expect(try b.clip(next) == old.clip(next))
    }

    /// Pictures of the main lane that get another lane together go under the words there side by side, at the times they had, whatever takes them there.
    @Test func severalGoUnderTheWords() throws {
        let b = try Bench.colors(), word = b.ok(["op": "add_text", "text": "There", "at": 4, "duration": 2, "lane": 1]).clip
        for j in [["op": "set", "clip": "c3, c2", "set": ["lane": 1]], ["op": "move", "clip": "c3, c2", "lane": 1], ["op": "duplicate", "clip": "c3, c2", "lane": 1]] as [JSON] {
            let r = b.ok(j), isCopy = j["op"] == "duplicate", (x, y) = isCopy ? (r.clips[0], r.clips[1]) : ("c2", "c3")
            #expect(try b.row(1) == "\(x) 2-4, \(y) 4-6" && b.clip(word).lane == 2 && b.clip(word).start == 4 && b.row() == (isCopy ? "c1 0-2, c2 2-4, c3 4-6, c4 6-8, c5 8-10" : "c1 0-2, c4 2-4, c5 4-6"), "\(j.string()): \(r.all)")
            #expect(r.warnings.contains("\(word) “There” stays in front of \(y).") && !r.all.contains("no room") && r.message.components(separatedBy: "on lane 1").count == 3 && r.message.contains("0:02.00–0:04.00 on lane 1"), "\(j.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        // The picture that comes after the words goes under them, so they are a lane higher than they went.
        let top = b.ok(["op": "add_solid", "color": "navy", "at": 8, "duration": 1, "lane": 1]).clip
        let r = b.ok(["op": "set", "clip": .string("c6, \(top)"), "set": ["start": 4]])
        #expect(try b.row(1) == "\(top) 4-5" && b.row(3) == "c6 4-6" && r.message.contains("c6 “Hello”: moved to 0:04.00–0:06.00 on lane 3") && r.warnings.contains("Another clip is in the way on lane 1, so c6 went to lane 3."), "\(r.all)")
        b.ok(["op": "undo"])
        // Two side by side that begin later or earlier by as much stay side by side, whichever is named first.
        let next = b.ok(["op": "add_text", "text": "Next", "at": 6, "duration": 1, "lane": 1]).clip
        for (by, a) in [("+1", 5), ("-1", 3)] { for list in ["\(word), \(next)", "\(next), \(word)"] {
            let r = b.ok(["op": "set", "clip": .string(list), "set": ["start": .string(by)]])
            #expect(try b.clip(word).start == Double(a) && b.clip(next).start == Double(a + 2) && b.clip(word).lane == 1 && b.clip(next).lane == 1 && !r.all.contains("in the way"), "\(r.all)")
            b.ok(["op": "undo"])
        } }
        b.ok(["op": "undo"])
        // What goes in front of all others lies over words that come there because of it, too.
        b.ok(["op": "move", "clip": .string(word), "to": 2])
        for op in ["set", "move"] as [JSON] {
            let r = b.ok(["op": op, "clip": "c1", "lane": "front"])
            #expect(try b.clip(word).start == 0 && b.clip(word).lane == 2 && b.clip("c1").lane == 3 && r.all.contains("c1 “Solid” lies in front of them and fills the frame"), "\(r.all)")
            b.ok(["op": "undo"])
        }
    }

    @Test func aCopyOverTheOriginal() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "duplicate", "clip": "c1", "lane": 2])
        let k = try b.clip(r.clip)
        #expect(k.lane == 2 && k.start == 0 && k.duration == 5 && k.muted && r.warnings.contains { $0.contains("play twice") }, "\(r.all)")
        // Pictures have no sound that could double, and with a time it goes there.
        #expect(b.ok(["op": "duplicate", "clip": "c3", "lane": 2]).warnings.isEmpty)
        let later = b.ok(["op": "duplicate", "clip": "c1", "lane": 3, "to": 10])
        #expect(try b.clip(later.clip).start == 10 && !b.clip(later.clip).muted)
    }

    /// Several clips go to a lane side by side, and what is said of each is so at the end, when the others have moved it once more.
    @Test func severalAtOnce() throws {
        let b = try Bench.colors()
        b.ok(["op": "delete_clips", "clip": "c6"])
        for way in ["front", 1] as [JSON] {
            let up = b.ok(["op": "set", "clip": "c3, c2", "set": ["lane": way]])
            #expect(up.message.hasPrefix("c3 “Solid”: moved to 0:04.00–0:06.00 on lane 1\nc2 “Solid”: moved to 0:02.00–0:04.00 on lane 1."), "\(up.message)")
            #expect(try b.row(1) == "c2 2-4, c3 4-6" && b.row() == "c1 0-2, c4 2-4, c5 4-6")
            // In front they are already.
            #expect(b.ok(["op": "set", "clip": "c2, c3", "set": ["lane": way]]).message == "Nothing to change: c2 “Solid” and c3 “Solid” are like that already.")
            b.ok(["op": "undo"])
        }
        // Words keep their order, and stay in front.
        let a = b.ok(["op": "add_text", "text": "Low", "at": 2, "duration": 2]).clip, z = b.ok(["op": "add_shape", "shape": "star", "at": 2, "duration": 2, "lane": 2]).clip
        b.ok(["op": "set", "clip": "c1, c2", "set": ["lane": 1]])
        #expect(try b.row(1) == "c1 0-2, c2 2-4" && b.clip(a).lane == 2 && b.clip(z).lane == 3)
        b.ok(["op": "set", "clip": .string("\(z), \(a)"), "set": ["lane": "back"]])
        #expect(try b.clip(a).lane == -2 && b.clip(z).lane == -1)
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        for op in ["set", "trim"] as [JSON] {
            let r = b.ok(["op": op, "clip": "c3, c2", "duration": 1])
            #expect(r.message.hasPrefix("c3 “Solid”: 2 s → 1 s long (0:03.00–0:04.00)\nc2 “Solid”: 2 s → 1 s long (0:02.00–0:03.00)."), "\(r.message)")
            b.ok(["op": "undo"])
        }
        let late = b.ok(["op": "set", "clip": "c1, c4", "set": ["start": 6]])
        #expect(try late.message.hasPrefix("c1 “Solid”: moved to 0:04.00–0:06.00 on the main lane") && b.row() == "c2 0-2, c3 2-4, c1 4-6, c4 6-8, c5 8-10", "\(late.message)")
        #expect(late.warnings.contains { $0.hasPrefix("The main lane has no gaps: c1 took its place in the row and starts at 0:04.00, not 0:06.00.") }, "\(late.all)")
    }

    @Test func locksAreRespected() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c2", "set": ["locked": true]])
        b.no(["op": "set", "clip": "c2", "set": ["opacity": 20]], "locked")
        b.no(["op": "delete_clips", "clip": "c2"], "locked")
        let all = b.ok(["op": "set", "clip": "all", "set": ["opacity": 20]])
        // (It is told what it is: a locked clip on the main lane can move all the same when the one before it goes.)
        #expect(all.warnings.contains { $0.contains("c2") && $0.contains("is locked, so it was left out.") })
        #expect(try b.clip("c2").props["opacity"] == nil && b.clip("c3").props["opacity"]?.value == .number(20))
        b.ok(["op": "set", "clip": "c2", "locked": false])
        b.ok(["op": "set_lane", "lane": "main", "locked": true, "name": "Story"])
        b.no(["op": "split", "at": 1], "locked lane")
        #expect(try b.comp.lane(0).name == "Story")
        b.ok(["op": "set_lane", "lane": 0, "locked": "no"])
        b.ok(["op": "split", "at": 1])
    }

    // MARK: Groups, time

    @Test func groupsAndBack() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c2", "set": ["opacity": 50]])
        let g = b.ok(["op": "group", "clip": "c2, c3", "name": "Middle"])
        #expect(try b.row() == "c1 0-2, \(g.clip) 2-6, c4 6-8, c5 8-10")
        // Clips inside are found by id all the same.
        b.ok(["op": "set", "clip": "c3", "set": ["opacity": 30]])
        #expect(try b.project.comps.count == 2)
        // They are cut there too, by the time of the group.
        #expect(b.ok(["op": "split", "clip": "c3", "at": 3]).message.hasPrefix("Cut once: c3 “Solid” 0:02.00–0:03.00, "))
        b.ok(["op": "undo"])
        b.no(["op": "group", "clip": "c1, c5"], "between them")
        // (A start and a length can add up to a hair more than the start of the next one.)
        let row = try Bench.trip()
        for i in 1...30 { row.ok(["op": "add_solid", "color": "red", "duration": .number(0.3 + Double(i) * 0.137)]) }
        for k in try row.comp.clips.map(\.id) where row.ok(["op": "group", "clip": .string(k)]).ok { row.ok(["op": "undo"]) }
        b.ok(["op": "ungroup", "clip": "Middle"])
        #expect(try b.row() == "c1 0-2, c2 2-4, c3 4-6, c4 6-8, c5 8-10")
        #expect(try b.clip("c3").props["opacity"]?.value == .number(30))
        b.no(["op": "ungroup", "clip": "c1"])
        // A main lane that keeps its gaps makes no room for one that is longer than what was there.
        b.ok(["op": "update_project", "magnetic": false]); b.ok(["op": "move", "clip": "c6", "to": 4])
        let long = b.ok(["op": "group", "clip": "c2, c6"])
        #expect(try b.row() == "c1 0-2, c3 4-6, c4 6-8, c5 8-10" && b.row(1) == "\(long.clip) 2-6" && long.warnings.contains("Another clip is in the way on the main lane, so \(long.clip) went to lane 1."), "\(long.all)")
    }

    /// A transition goes on beyond the cut, where a group has nothing. What its clips showed and played there is gone, and that is told.
    @Test func groupsBesideATransitionAreTold() throws {
        let b = try Bench.trip(), v = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "duration": 3]).clip, w = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "in": 1, "duration": 3]).clip
        for (align, first, second) in [("start", "stands still", nil), ("center", "runs slower", "runs slower"), ("end", nil, "stands still")] as [(String, String?, String?)] {
            b.ok(["op": "add_transition", "clip": .string(w), "transition": "crossfade", "align": .string(align)])
            for (k, o, says, cut) in [(v, w, first, ("after the cut to", "stops")), (w, v, second, ("before the cut from", "starts"))] {
                let g = b.ok(["op": "group", "clip": .string(k)])
                let all = says.map { ["\(g.clip) “Group” has nothing \(cut.0) \(o), so its picture \($0) during Cross Dissolve and its sound \(cut.1) at the cut. To keep it as it was, group \(o) with it: undo, then group {\"project\": \"trip\", \"clip\": \"\(v), \(w)\"}."] } ?? []
                #expect(g.warnings == all, "\(align): \(g.all)")
                b.ok(["op": "undo"])
            }
        }
        #expect(b.ok(["op": "group", "clip": .string("\(v), \(w)")]).warnings.isEmpty)
        b.ok(["op": "undo"])
        // A still stood still before.
        let still = b.ok(["op": "freeze_frame", "clip": .string(v), "at": 3, "duration": 2]).clip
        b.ok(["op": "add_transition", "clip": .string(w), "transition": "crossfade", "align": "center"])
        #expect(b.ok(["op": "group", "clip": .string(still)]).warnings.isEmpty)
    }

    /// Expressions read the same of each other when some of the clips are in a group, and when it is taken apart.
    @Test func groupsKeepWhatExpressionsRead() throws {
        let b = try Bench.colors()
        b.ok(["op": "move", "clip": "c6", "to": 2])
        b.ok(["op": "animate", "clip": "c2", "property": "rotation", "from": 0, "to": 90, "start": 0, "end": 2, "ease": "linear"])
        b.ok(["op": "set_expression", "clip": "c6", "property": "rotation", "expression": "thisComp.layer(\"c2\").rotation + 1"])
        func turned() throws -> [Double] {
            let p = try b.project, c = try #require(p.comps.first { $0.clip("c6") != nil }), k = try #require(c.clip("c6")), e = Evaluator(project: p, comp: c)
            return [0.5, 1, 1.5].map { (e.value(k, "rotation", at: $0).number * 100).rounded() / 100 }
        }
        let was = try b.comp.clips
        #expect(try turned() == [23.5, 46, 68.5])
        for clips in ["c2", "c2, c3", "c6", "c2, c6"] {
            let g = b.ok(["op": "group", "clip": .string(clips), "name": "Middle"]), now = try turned(), from = try b.clip(g.clip).sourceIn
            // Those that only read each other begin at 0 in there.
            let alone = clips == "c2, c6"
            #expect(now == [23.5, 46, 68.5] && from == (alone ? 0 : 2) && g.message.contains("their times") != alone, "\(clips): \(now) \(from) \(g.message)")
            b.ok(["op": "ungroup", "clip": "Middle"])
            let back = try turned()
            #expect(try back == [23.5, 46, 68.5] && b.comp.clips.map { "\($0.id) \($0.start) \($0.lane)" }.sorted() == was.map { "\($0.id) \($0.start) \($0.lane)" }.sorted(), "\(clips): \(back)")
        }
    }

    /// The number of an effect and of a clip, which every answer names, are those of the copy in a copy: of a clip that is cut or duplicated, and of a
    /// group that is there twice when one of the two is taken apart.
    @Test func copiesReadThemselves() throws {
        let b = try Bench.colors()
        let e = b.ok(["op": "add_effect", "clip": "c1", "effect": "controls", "settings": ["slider": 30]]).data["effect"]?.text ?? ""
        b.ok(["op": "set_expression", "clip": "c1", "property": "rotation", "expression": .string("effect(\"\(e)\")(\"Slider\")")])
        b.ok(["op": "set_expression", "clip": "c6", "property": "rotation", "expression": .string("thisComp.layer(\"c1\").effect(\"\(e)\")(\"Slider\") + thisComp.layer(\"c1\").rotation")])
        /// What the clips are turned by that have an expression.
        func turned() throws -> [String: [Double]] {
            let p = try b.project
            return Dictionary(grouping: p.comps.flatMap { c in c.clips.filter { $0.props["rotation"] != nil }.map { k in (k.name, Evaluator(project: p, comp: c).value(k, "rotation", at: 0).number) } }, by: \.0).mapValues { $0.map(\.1) }
        }
        let own = try b.clip("c1").name, over = try b.clip("c6").name
        #expect(try turned() == [own: [30], over: [60]])
        b.ok(["op": "split", "clip": "c1", "at": 1])
        b.ok(["op": "duplicate", "clip": "c1, c6", "to": 20])
        #expect(try turned() == [own: [30, 30, 30], over: [60, 60]] && !b.ok(["op": "check"]).message.contains("expression"), "\(b.ok(["op": "check"]).message)")
        b.ok(["op": "group", "clip": "c1, c6", "name": "Pair"])
        let twin = try #require(b.ok(["op": "duplicate", "clip": "Pair", "to": 40]).clips.first)
        b.ok(["op": "ungroup", "clip": .string(twin)])
        let now = try turned()
        #expect(now == [own: [30, 30, 30, 30], over: [60, 60, 60]] && !b.ok(["op": "check"]).message.contains("expression"), "\(now) \(b.ok(["op": "check"]).message)")
    }

    /// Commands work on a clip in a group as on any other, without being told which group it is in.
    @Test func clipsInGroupsAreInReach() throws {
        let b = try Bench.colors()
        b.ok(["op": "group", "clip": "c2, c3, c4", "name": "Middle"])
        func inside() throws -> String { try #require(b.project.comps.last).clips.sorted { ($0.start, $0.id) < ($1.start, $1.id) }.map { "\($0.id) \($0.start.short)-\($0.end.short)" }.joined(separator: ", ") }
        #expect(try inside() == "c2 0-2, c3 2-4, c4 4-6")
        let copy = b.ok(["op": "duplicate", "clip": "c2"]).clip
        #expect(try inside().contains(copy))
        b.ok(["op": "delete_clips", "clip": .string(copy)])
        #expect(try inside() == "c2 0-2, c3 2-4, c4 4-6")
        b.ok(["op": "move", "clip": "c4", "to": 0])
        #expect(try inside() == "c2 0-2, c4 0-2, c3 2-4")
        b.ok(["op": "add_transition", "clip": "c3", "transition": "dissolve"])
        #expect(try b.project.comps.last?.clip("c3")?.transitionIn != nil)
        b.ok(["op": "group", "clip": "c2, c3", "name": "Inner"])
        #expect(try b.project.comps.count == 3 && b.project.comps.last?.clips.map(\.id).sorted() == ["c2", "c3"])
        b.no(["op": "delete_clips", "clip": "c1, c2"], "different compositions")
    }

    /// What is made for a clip in a group, or at a moment of one, goes into the group and is there at that time, whichever command makes it.
    @Test func whatIsMadeForAClipInAGroupIsInThere() throws {
        let b = try Bench.full(), g = b.ok(["op": "group", "clip": "c3, c5", "name": "Middle"]).clip, main = try b.comp.clips, inner = try #require(b.project.comps.last).id
        let calls: [JSON] = [["op": "add_effect", "clip": "c5", "effect": "snow"], ["op": "add_generator", "clip": "c5", "generator": "snow"], ["op": "add_generator", "at": "start of c5", "duration": 4, "generator": "gradient"],
                             ["op": "add_adjustment", "clip": "c5", "effect": "vhs"], ["op": "add_captions", "captions": [["start": "start of c5", "end": "end of c5", "text": "One"]]], ["op": "add_solid", "color": "red", "clip": "c5"],
                             ["op": "add_clip", "media": "m2", "at": "start of c5", "duration": 4], ["op": "add_effect", "clip": "c5", "effect": "vhs", "start": 0.5, "end": 1.5], ["op": "style", "clip": "c5", "style": "snow"],
                             ["op": "batch", "ops": [["op": "style", "clip": "c5", "style": "warm, snow"]]]]
        for j in calls {
            let r = b.ok(j), c = try #require(b.project.comp(inner)), k = try #require(c.clips.first { !["c3", "c5"].contains($0.id) }, "\(j.string()): \(r.all)"), isPart = j["start"] != nil
            #expect(try b.comp.clips == main && c.clips.count == 3 && k.start == (isPart ? 4.5 : 4) && k.end == (isPart ? 5.5 : 8) && r.message.contains(k.id), "\(j.string()): \(r.all)")
            #expect([.text, .audio].contains(k.kind) || j["color"] != nil || k.effects.count == 1, "\(j.string()): \(k)")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(calls[0]).warnings.contains { $0.contains("lies over c5 “tower” in the group “Middle”.") })
        // Behind the others the clip of the group is too short for it.
        let r = b.ok(["op": "add_clip", "media": "m1", "after": "c5", "duration": 3])
        #expect(try b.comp.clips == main && r.message.hasSuffix("“Middle” is 0:11.00 long.") && r.all.contains("\(g) “Middle” runs 8 s, but the group it plays is 11 s long now, so what comes after 0:08.00 in it is never seen. → trim {\"clip\": \"\(g)\", \"duration\": 11}"), "\(r.all)")
        b.ok(["op": "set", "clip": .string(g), "set": ["duration": 11]])
        #expect(try b.clip(g).duration == 11)
        // Who shows only a part of a group does so on purpose, but what is new there may be meant to be seen.
        b.ok(["op": "set", "clip": .string(g), "set": ["duration": 3]])
        let more = b.ok(["op": "add_solid", "color": "red", "after": .string(r.clip), "duration": 1])
        #expect(more.warnings.contains("\(g) “Middle” is still 3 s long, so \(more.clip) isn't seen yet. To make it longer: set {\"clip\": \"\(g)\", \"set\": {\"duration\": 12}}."), "\(more.all)")
    }

    /// Several clips say for which time something new is there as well: from the start of the first of them to the end of the last.
    @Test func whatIsMadeForSeveralClipsLastsAsLongAsThey() throws {
        let b = try Bench.colors(), vhs: [String: JSON] = ["op": "add_adjustment", "effect": "vhs"]
        /// Where the new clips are, in the composition `c`.
        func new(_ j: [String: JSON], _ over: JSON, as key: String = "clip", in c: ID = "main") throws -> (at: [[Double]], said: String) {
            let old = Set(try b.project.comps.flatMap(\.clips).map(\.id)), r = b.ok(.object(j.merging([key: over]) { $1 })), at = try #require(b.project.comp(c)).clips.filter { !old.contains($0.id) && $0.link == nil }.map { [$0.start, $0.end] }.sorted { $0[0] < $1[0] }
            b.ok(["op": "undo"])
            return (at, r.all)
        }
        for j in [vhs, ["op": "add_generator", "generator": "snow"], ["op": "add_title", "texts": ["Hello world"]], ["op": "add_text", "text": "Hello world"], ["op": "add_shape", "shape": "star"], ["op": "add_solid", "color": "navy"]] as [[String: JSON]] {
            let r = try new(j, "c2, c3"), over = try new(j, "c1, c4"), isLight = ["add_title", "add_text", "add_shape"].contains(j["op"]?.text)
            #expect(r.at == [[2, 6]] && r.said.contains("“clip” was read as the time: from the start of c2 to the end of c3."), "\(r)")
            // What nobody named between them gets no effect, and words can well be over it.
            #expect(over.at == (isLight ? [[0, 8]] : [[0, 2], [6, 8]]) && over.said.contains(isLight ? "That is over c2 “Solid” and c3 “Solid” between them, too." : "so nothing lies over them: there are 2 new clips instead of one."), "\(over)")
        }
        for those in [["c2", "c3"], "c3 and c2", "c2-c3"] as [JSON] { #expect(try new(vhs, those).at == [[2, 6]], "\(those)") }
        #expect(try new(vhs, "lane 0").at == [[0, 10]] && new(vhs, "solids", as: "over").at == [[0, 10]] && new(vhs, "c2").at == [[2, 4]])
        // (A length of its own stays, and so does the one of a file.)
        let short = try new(vhs.merging(["duration": 1]) { $1 }, "c2, c4"), film = try new(["op": "add_clip", "media": .string(Material.beach.path), "duration": 3], "c2, c3", as: "over")
        #expect(short.at == [[2, 3]] && film.at == [[2, 5]] && film.said.contains("“over” was read as the start: it begins with c2, the first of them."), "\(short) \(film)")
        #expect(try new(["op": "batch", "ops": [.object(vhs.merging(["clip": "c1, c4"]) { $1 }), ["op": "add_text", "text": "Hi", "clip": "c2, c3"]]], .null).at == [[0, 2], [2, 6], [6, 8]])
        b.ok(["op": "group", "clip": "c2, c3", "name": "Middle"])
        let inner = try #require(b.project.comps.last).id
        #expect(try new(vhs, "c2, c3", in: inner).at == [[0, 4]])
        b.no(.object(vhs.merging(["clip": "c1, c99"]) { $1 }), "There is no clip “c99”")
    }

    @Test func theVideoIsAllThatPlays() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        b.ok(["op": "add_solid", "color": "blue", "duration": 4])
        let all = try b.comp.duration, clip = try #require(try b.comp.clips.first { $0.kind == .video })
        #expect(clip.duration < all)
        // It was read as the only clip that is a video, and ended with that.
        for (said, t) in [("end of the video", all), ("the end of my film", all), ("middle of the whole video", all / 2), ("start of the timeline", 0), ("end of \(clip.name)", clip.end)] {
            let m = b.ok(["op": "add_markers", "at": .string(said)])
            let there = try b.comp.markers.contains { abs($0.t - t) < 0.02 }
            #expect(there, "\(said): \(m.message)")
            b.ok(["op": "undo"])
        }
        // A clip that is called so is meant.
        b.ok(["op": "set", "clip": .string(clip.id), "set": ["name": "Film"]])
        b.ok(["op": "split", "at": "middle of the film"])
        let cut = try b.comp.clips.contains { abs($0.start - clip.duration / 2) < 0.02 }
        #expect(cut)
    }

    /// A clip follows one beside it. The name of one in a group led to a reference to nothing.
    @Test func whatIsFollowedLiesBeside() throws {
        let b = try Bench.colors()
        let g = b.ok(["op": "group", "clip": "c4", "name": "Far"]).clip
        let r = b.no(["op": "set", "clip": "c2", "set": ["parent": "c4"]], "in another composition", g)
        let way = "set {\"clip\": \"c2\", \"set\": {\"parent\": \"\(g)\"}}"
        #expect(r.all.contains(way), "\(r.all)")
        b.ok(.string(way))
        #expect(try b.clip("c2").parent == g)
        // Why a range can't be read is said, and not only how one looks.
        b.no(["op": "update_project", "range": "start of c99, end of c2"], "There is no clip “c99”")
        #expect(b.ok(["op": "undo", "steps": 2]).message.contains("Group “"))
    }

    /// A moment of a clip in a group is the one at which the group shows it, for all that is about the video or about a clip outside of the group.
    @Test func momentsInGroupsAreThoseOfTheVideo() throws {
        let b = try Bench.colors(), g = b.ok(["op": "group", "clip": "c3, c4", "name": "Middle"]).clip
        func at(_ w: String) -> Double? { let r = b.ok(["op": "render_frame", "at": .string(w)]); #expect(!r.all.contains("count from its own start"), "\(r.all)"); return r.data["time"]?.double }
        #expect(at("start of c3") == 4 && at("middle of c4") == 7 && at("start of c4") == 6 && b.ok(["op": "render_frame", "clip": "c3"]).data["time"] == 5)
        let cut = b.ok(["op": "split", "at": "middle of c4"])
        #expect(try b.row() == "c1 0-2, c2 2-4, \(g) 4-7, \(cut.clip) 7-8, c5 8-10" && cut.all.contains("c4 “Solid” is in \(g) “Middle”, so that was cut and c4 stayed whole. If c4 was meant: undo, then split {") && cut.all.contains("\"clip\": \"c4\"}."), "\(cut.all)")
        // Its next part goes on with it.
        #expect(at("start of c4") == 6 && at("middle of c4") == 7 && at("end of c3") == 6)
        b.ok(["op": "undo"])
        for (j, row) in [(["op": "set", "clip": "c2", "set": ["end": "middle of c4"]], "c1 0-2, c2 2-7, \(g) 7-11, c5 11-13"), (["op": "trim", "clip": "c2", "end": "end of c3"], "c1 0-2, c2 2-6, \(g) 6-10, c5 10-12"),
                         (["op": "batch", "ops": [["op": "set", "clip": "c1", "set": ["end": "start of c4"]]]], "c1 0-6, c2 6-8, \(g) 8-12, c5 12-14"), (["op": "trim", "end": "middle of c4"], "c1 0-2, c2 2-4, \(g) 4-7"),
                         (["op": "delete_range", "from": 1, "to": 5, "keep": "c4"], "c1 0-1, \(g) 1-5, c5 5-7"), (["op": "delete_range", "from": "start of c4", "to": "end of c4"], "c1 0-2, c2 2-4, \(g) 4-6, c5 6-8")] as [(JSON, String)] {
            let r = b.ok(j)
            #expect(try b.row() == row && b.project.comps.last?.clips.count == 2, "\(j.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        b.ok(["op": "update_project", "range": "start of c4, end of c4"]); b.ok(["op": "add_markers", "at": "start of c4", "name": "Four"]); b.ok(["op": "add_transition", "at": "start of c3"])
        #expect(try b.comp.rangeIn == 6 && b.comp.rangeOut == 8 && b.comp.markers.first?.t == 6 && b.clip(g).transitionIn != nil)
        #expect(b.ok(["op": "contact_sheet", "from": "start of c4", "to": "end of c4"]).data["times"]?.array?.compactMap(\.double).allSatisfy { $0 > 6 && $0 < 8 } == true)
        // Twice as fast, backwards, in another group, and there twice.
        b.ok(["op": "set", "clip": .string(g), "set": ["speed": 2]])
        #expect(at("start of c4") == 5 && at("end of c3") == 5)
        b.ok(["op": "reverse", "clip": .string(g)])
        #expect(at("start of c4") == 4 && at("start of c3") == 5)
        let outer = b.ok(["op": "group", "clip": .string("c2, \(g)"), "name": "Outer"]).clip
        #expect(at("start of c4") == 4 && at("start of c2") == 2)
        b.ok(["op": "duplicate", "clip": .string(outer)])
        b.no(["op": "split", "at": "start of c4"], "c4 “Solid” is seen 2 times, so “start of c4” can be 0:04.00 or 0:08.00.")
        b.no(["op": "trim", "clip": "c4", "end": "end of c1"], "c1 “Solid” isn't in “Middle”, so “end of c1” is no time there. Give it in seconds, counted from the start of “Middle”.")
    }

    /// The clip that plays a group stays as long as it was when the group gets shorter or longer: a picture stands still for seconds, or a new clip is never seen.
    @Test func aGroupThatNoLongerFitsItsClip() throws {
        let b = try Bench.colors(), g = b.ok(["op": "group", "clip": "c2, c3, c4", "name": "Middle"]).clip, inside = JSON.string(try #require(b.project.comps.last).id)
        func still(_ s: Int) -> String { "so its last picture stands still for \(s) s." }
        for (j, long, what) in [
            (["op": "delete_clips", "clip": "c4"], 4, still(2)), (["op": "delete_range", "comp": inside, "from": 1, "to": 2], 5, still(1)), (["op": "trim", "clip": "c4", "duration": 1], 5, still(1)),
            (["op": "batch", "ops": [["op": "delete_clips", "clip": "c4"], ["op": "set", "clip": "c1", "opacity": 50]]], 4, still(2)),
            (["op": "add_solid", "color": "red", "comp": inside, "duration": 3], 9, "so what comes after 0:06.00 in it is never seen."), (["op": "duplicate", "clip": "c4"], 8, "so what comes after 0:06.00 in it is never seen."),
        ] as [(JSON, Int, String)] {
            let r = b.ok(j).all, way = #"trim {"clip": "\#(g)", "duration": \#(long)}"#
            #expect(r.contains("\(g) “Middle” runs 6 s, but the group it plays is ") && r.contains("\(what) → \(way)") && r.contains("“Middle” is 0:0\(long).00 long") && !r.contains("The timeline is"), "\(r)")
            let check = b.ok(["op": "check"]).message
            #expect(check.contains(way) == (long < 6) && check.contains(" in \(g) “Middle” (\(g) plays only 0:00.00–0:06.00 of that group)") == (long > 6), "\(check)")
            #expect(b.run(.string(way)).ok && !b.ok(["op": "check"]).message.contains("plays only"))
            #expect(try Editing.outgrown(b.project).isEmpty && b.clip(g).duration == Double(long) && b.comp.duration == Double(4 + long), "\(j.string())")
            b.ok(["op": "undo", "steps": 2])
        }
        #expect(b.ok(["op": "delete_clips", "clip": "c2, c3, c4"]).all.contains("“Middle” is empty now; undo brings it all back.\n\(g) “Middle” runs 6 s, but the group it plays is empty. → delete_clips {\"clip\": \"\(g)\"}"))
        b.ok(["op": "undo"])
        // Twice as fast it needs half as long. Who shows only a part of it wants no more.
        b.ok(["op": "set", "clip": .string(g), "speed": 2])
        #expect(b.ok(["op": "delete_clips", "clip": "c4"]).all.contains(#"runs 3 s at 2× speed, but the group it plays is only 4 s long, so its last picture stands still for 1 s. → trim {"clip": "\#(g)", "duration": 2}"#))
        b.ok(["op": "undo", "steps": 2])
        b.ok(["op": "trim", "clip": .string(g), "duration": 3])
        #expect(!b.ok(["op": "delete_clips", "clip": "c4"]).all.contains("the group it plays"))
        b.ok(["op": "undo", "steps": 2])
        // Backwards it is the beginning that stands still. A part that has nothing of the group any more can go, and what is locked stays.
        for (first, says) in [(["op": "reverse", "clip": .string(g)], #"so its first picture stands still for 2 s. → trim {"clip": "\#(g)", "out": 4}"#), (["op": "split", "clip": .string(g), "at": 6.5], #"runs 1.5 s from 0:04.50 of its group on, but the group it plays is only 4 s long, so its last picture stands still for 1.5 s. → delete_clips {"clip": "c"#), (["op": "set", "clip": .string(g), "locked": true], "so its last picture stands still for 2 s.")] as [(JSON, String)] {
            b.ok(first)
            let r = b.ok(["op": "delete_clips", "clip": "c4"])
            #expect(r.all.contains(says) && r.all.contains("→") == says.contains("→"), "\(r.all)")
            for w in r.warnings.compactMap({ $0.components(separatedBy: " → ").dropFirst().first }).reversed() { #expect(b.run(.string(w)).ok, "\(w)") }
            #expect(try says.hasSuffix("s.") || Editing.outgrown(b.project).isEmpty)
            while try b.comp.duration != 10 || b.clip(g).duration != 6 || b.clip(g).reversed || b.clip(g).locked || b.project.comps.last?.clips.count != 3 { b.ok(["op": "undo"]) }
        }
        #expect(b.ok(["op": "add_markers", "comp": inside, "at": 20]).all.contains("“Middle” ends at 0:06.00, so 0:20.00 is after its end."))
        // A batch that makes the group tells it, too, also in a project that it makes. Not where its clip is given another length there.
        let red: JSON = ["op": "add_solid", "color": "red", "duration": 3], more = JSON.object((red.object ?? [:]).merging(["comp": "Two"]) { $1 }), two: JSON = ["op": "group", "clip": "all", "name": "Two"], says = #"“Two” runs 3 s, but the group it plays is 6 s long now, so what comes after 0:03.00 in it is never seen. → trim {"clip": "c"#
        for (steps, told) in [([["op": "create_project", "name": "New"], red, two, more], true), ([["op": "create_project", "name": "Next"], red, two, more, ["op": "trim", "clip": "Two", "duration": 6]], false), ([["op": "create_project", "name": "Last"], red, two, ["op": "trim", "clip": "Two", "duration": 1]], false)] as [([JSON], Bool)] {
            let r = b.engine.run(["op": "batch", "ops": .array(steps)], who: "tester")
            #expect(r.ok && r.all.contains(says) == told && r.all.contains("the group it plays") == told, "\(r.all)")
        }
        let own = try Bench.trip()
        own.ok(red)
        #expect(own.ok(["op": "batch", "ops": .array([two, more])]).all.contains(says))
        let f = try Bench.full(), s = f.ok(["op": "group", "clip": .string(f.ok(["op": "split", "clip": "c6", "at": 10]).data["clips"]?.strings?.joined(separator: ", ") ?? ""), "name": "Sounds"]).clip
        let half = try #require(f.project.comps.first { $0.name == "Sounds" }?.clips.last?.id)
        #expect(f.ok(["op": "delete_clips", "clip": .string(half)]).all.contains(#"“Sounds” runs 19 s, but the group it plays is only 10 s long, so nothing is heard in its last 9 s. → trim {"clip": "\#(s)", "duration": 10}"#))
    }

    /// What follows a clip that stays outside can't do so in the group, and the other way round. It stays where it was, and follows what that one
    /// followed if it can. The file has no loose ends then.
    @Test func groupsLetGoOfTheRest() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c5", "position": [120, 40]])
        b.ok(["op": "set", "clip": "c6", "parent": "c5"])
        b.ok(["op": "set", "clip": "c4", "parent": "c6"])
        let g = b.ok(["op": "group", "clip": "c6", "name": "Title"])
        #expect(g.warnings.count == 2 && g.warnings.contains { $0.contains("c6") } && g.warnings.contains { $0.contains("c4") })
        let inside = try #require(b.project.comps.compactMap { $0.clip("c6") }.first), outside = try b.clip("c4")
        #expect(inside.parent == nil && inside.prop("position").value.point == Vec2(120, 40))
        #expect(outside.parent == "c5" && outside.prop("position").value.point == .zero)
        #expect(b.store.remarks(b.id) == [])
    }

    /// Nothing follows, or shows through, a clip that was written over or taken apart.
    @Test func nothingFollowsWhatIsGone() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c6", "parent": "c2"])
        b.ok(["op": "add_solid", "color": "black", "at": 2, "duration": 2, "how": "overwrite"])
        // (Whoever reads the file takes out what isn't there, and says so.)
        #expect(try b.comp.clip("c2") == nil && b.clip("c6").parent == nil && b.store.remarks(b.id) == [])
        let g = try #require(b.ok(["op": "group", "clip": "c3"]).clips.first)
        b.ok(["op": "set", "clip": "c6", "parent": .string(g)])
        b.ok(["op": "ungroup", "clip": .string(g)])
        #expect(try b.clip("c6").parent == nil && b.store.remarks(b.id) == [])
        b.ok(["op": "add_captions", "captions": [["start": 1, "end": 2, "text": "Hi"]]])
        let said = try #require(b.comp.clips.first { $0.kind == .text && $0.id != "c6" }).id
        b.ok(["op": "set", "clip": "c6", "parent": .string(said)])
        b.ok(["op": "add_captions", "captions": [["start": 1, "end": 2, "text": "Ho"]], "replace": true])
        #expect(try b.comp.clip(said) == nil && b.clip("c6").parent == nil && b.store.remarks(b.id) == [])
    }

    /// What is hidden with its lane still is inside the group, and the rest still shows.
    @Test func groupsKeepHiddenLanes() throws {
        let b = try Bench.colors()
        for (text, lane) in [("Seen", 1), ("Draft", 2)] { b.ok(["op": "add_text", "text": .string(text), "lane": .num(lane), "at": 3, "duration": 1]) }
        b.ok(["op": "set_lane", "lane": 2, "hidden": true])
        let ids = try b.comp.clips.filter { $0.start == 3 && $0.lane > 0 }.map(\.id)
        b.ok(["op": "group", "clips": .list(ids)])
        let p = try b.project, inner = try #require(p.comps.last), outer = try #require(p.mainComp.clips.first { $0.comp == inner.id })
        #expect(ids.count == 2 && !p.mainComp.lane(outer.lane).hidden)
        #expect(inner.clips.map { inner.lane($0.lane).hidden } == [false, true])
    }

    /// A number over 16 is meant as a percentage. A time-lapse is asked for in so many words, and goes as far as the model lets it.
    @Test func howSpeedsAreWritten() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        for (said, meant, note) in [("2x", 2, nil), ("50%", 0.5, nil), (0.25, 0.25, nil), (200, 2, "write \"200x\""), ("60x", 60, nil), ("half", 0.5, nil), ("500x", 100, "0.01 to 100"), ("0.1%", 0.01, "0.01 to 100")] as [(JSON, Double, String?)] {
            let r = b.ok(["op": "set", "clip": "c2", "speed": said])
            #expect(try b.clip("c2").speed == meant && (note.map { n in r.warnings.contains { $0.contains(n) } } ?? r.warnings.isEmpty), "\(said): \(r)")
        }
        for said in [0, -2, "quick"] as [JSON] { b.no(["op": "set", "clip": "c2", "speed": said], "speed") }
    }

    /// What shows between the frames of a slow video, by all its names. Ramps and "slow motion" are smooth by themselves, a speed says how to get there.
    @Test func smoothSlowMotion() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        func way() throws -> SlowMotion { try b.clip("c2").slowMotion }
        let slow = b.ok(["op": "set", "clip": "c2", "speed": 0.4])
        #expect(try way() == .repeatFrames && slow.message.contains("“slowMotion”: “opticalFlow”"), "\(slow)")
        for (name, value, meant) in [("slowMotion", "opticalFlow", .opticalFlow), ("frame_blending", true, .blendFrames), ("optical_flow", true, .opticalFlow), ("frameBlending", "off", .repeatFrames), ("frame blending", "pixel motion", .opticalFlow),
                                     ("frame_interpolation", "nearest", .repeatFrames), ("slow_motion", "smooth", .opticalFlow), ("frame_blending", "Frame Mix", .blendFrames), ("interpolate", true, .opticalFlow), ("slowMotion", false, .repeatFrames)] as [(String, JSON, SlowMotion)] {
            let r = b.ok(["op": "set", "clip": "c2", "set": .object([name: value])])
            #expect(try way() == meant && r.warnings.isEmpty && r.message.contains(meant.rawValue), "\(name), \(value): \(r)")
        }
        b.no(["op": "set", "clip": "c2", "slowMotion": "magic"], "opticalFlow")
        b.ok(["op": "add_text", "text": "Rome", "at": 1, "as": "word"])
        b.no(["op": "set", "clip": "texts", "slowMotion": "opticalFlow"], "for videos")
        #expect(b.ok(["op": "set", "clip": "all", "slowMotion": "opticalFlow"]).warnings.isEmpty)
        #expect(b.ok(["op": "read_project"]).message.contains("slowMotion opticalFlow") && b.ok(["op": "get_clip", "clip": "c2"]).message.contains("slowMotion opticalFlow"))
        // One step back takes it all back; a speed under this name is meant to look smooth.
        b.ok(["op": "set", "clip": "c2", "set": ["speed": 1, "slowMotion": "repeatFrames"]])
        #expect(b.ok(["op": "set", "clip": "c2", "slow_motion": "50%"]).message.contains("opticalFlow"))
        #expect(try b.clip("c2").speed == 0.5 && way() == .opticalFlow)
        b.ok(["op": "undo"])
        #expect(try b.clip("c2").speed == 1 && way() == .repeatFrames)
        // Where every frame shows once there is nothing to do, and that is said.
        #expect(b.ok(["op": "set", "clip": "c2", "slowMotion": "opticalFlow"]).warnings.contains { $0.contains("nothing to put in between") })
        let drag = b.ok(["op": "add_effect", "clip": "c2", "effect": "velocity"])
        #expect(drag.warnings.isEmpty)
        // An effect that slows it down needs them just as much.
        b.ok(["op": "remove_effect", "clip": "c2", "effect": "velocity"])
        b.ok(["op": "set", "clip": "c2", "slowMotion": "repeatFrames"])
        #expect(b.ok(["op": "add_effect", "clip": "c2", "effect": "velocity"]).warnings.contains { $0.contains("\"slowMotion\": \"opticalFlow\"") })
        #expect(b.ok(["op": "set", "clip": "c2", "set": ["slowMotion": "blendFrames"]]).warnings.isEmpty, "\(drag)")
        b.ok(["op": "remove_effect", "clip": "c2", "effect": "velocity"])
        #expect(b.ok(["op": "set", "clip": "c2", "set": ["speed": 0.5, "slowMotion": "blendFrames"]]).warnings == ["Because of that others moved as well: c3 “Rome” to 0:00.80."])
        // A ramp keeps what was chosen, and otherwise makes new frames.
        b.ok(["op": "speed_ramp", "clip": "c2", "style": "slow_down"])
        #expect(try way() == .blendFrames)
        b.ok(["op": "speed_ramp", "clip": "c2", "style": "hero", "slowMotion": "repeatFrames"])
        #expect(try way() == .repeatFrames)
        #expect(b.ok(["op": "speed_ramp", "clip": "c2", "style": "hero"]).message.contains("opticalFlow"))
        #expect(try way() == .opticalFlow)
        b.ok(["op": "speed_ramp", "clip": "c2", "style": "hero", "frame_blending": true])
        #expect(try way() == .blendFrames)
        b.no(["op": "speed_ramp", "clip": "c2", "style": "hero", "slowMotion": "magic"], "opticalFlow")
        // As it is put on the timeline.
        let new = b.ok(["op": "add_clip", "media": .string(Material.beach.path), "speed": 0.5, "slowMotion": "opticalFlow"])
        #expect(try b.clip(#require(new.data["clip"]?.text)).slowMotion == .opticalFlow && !new.message.contains("“slowMotion”"), "\(new)")
        #expect(b.ok(["op": "add_clip", "media": .string(Material.beach.path), "speed": 0.5]).message.contains("“slowMotion”"))
        // A nested composition has it for the videos in it, and says so when it gets slow.
        b.ok(["op": "set", "clip": "c2", "set": ["speed": 1, "slowMotion": "repeatFrames"]])
        let nest = try #require(b.ok(["op": "group_clips", "clip": "c2", "name": "Day"]).data["clip"]?.text), inner = try #require(b.clip(nest).comp)
        #expect(b.ok(["op": "set", "clip": .string(nest), "speed": 0.5]).message.contains("videos in it"))
        let set = b.ok(["op": "set", "clip": .string(nest), "slowMotion": "opticalFlow"])
        #expect(try set.warnings.isEmpty && b.clip(nest).slowMotion == .opticalFlow && #require(b.project.comp(inner)).clips.allSatisfy { $0.slowMotion == .repeatFrames }, "\(set)")
        #expect(b.ok(["op": "set", "clip": .string(nest), "set": ["speed": 1, "slowMotion": "blendFrames"]]).warnings.contains { $0.contains("nothing to put in between") })
        b.ok(["op": "speed_ramp", "clip": .string(nest), "style": "hero", "slowMotion": "opticalFlow"])
        #expect(try b.clip(nest).slowMotion == .opticalFlow)
        // One with words only is smooth without it.
        let words = try #require(b.ok(["op": "group_clips", "clip": "texts", "name": "Words"]).data["clip"]?.text)
        b.no(["op": "set", "clip": .string(words), "slowMotion": "opticalFlow"], "smooth however slow")
        b.ok(["op": "speed_ramp", "clip": .string(words), "style": "hero"])
        #expect(try b.clip(words).slowMotion == .repeatFrames)
    }

    @Test func speedAndFreeze() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        b.ok(["op": "set", "clip": "c2", "speed": "2x"])
        #expect(try b.clip("c2").duration == 3)
        b.ok(["op": "set", "clip": "c2", "speed": 1])
        b.ok(["op": "freeze_frame", "clip": "c2", "at": 2, "duration": 1])
        #expect(try b.comp.duration == 7)
        #expect(try b.comp.clips.count == 3)
        let still = try #require(try b.comp.clips.first { $0.props["timeRemap"] != nil })
        b.no(["op": "set", "clip": .string(still.id), "speed": 2], "shows one frame all the time, so it has no speed", #"clear_animation {"clip": "\#(still.id)", "property": "timeRemap"}"#)
        b.ok(["op": "undo"])
        // The answer to a ramp names the call for one slow speed. It takes the place of the ramp and shows the same part of the file.
        #expect(b.ok(["op": "speed_ramp", "clip": "c2", "style": "slow_down"]).message.contains(#"set {"clip": "c2", "set": {"speed": 0.5}}"#))
        #expect(b.ok(["op": "set", "clip": "c2", "set": ["speed": 0.5]]).message.contains("instead of its ramp"))
        #expect(try b.clip("c2").props["timeRemap"] == nil && b.clip("c2").speed == 0.5 && b.clip("c2").sourceIn == 0 && b.clip("c2").duration == 12)
        b.ok(["op": "undo", "steps": 2])
        b.ok(["op": "speed_ramp", "clip": "c2", "points": [["time": 0, "speed": 1], ["time": 2, "speed": "50%"], ["time": 4, "speed": 2]]])
        #expect(try b.clip("c2").props["timeRemap"]?.keys.isEmpty == false)
        b.ok(["op": "clear_animation", "clip": "c2", "property": "timeRemap"])
        b.ok(["op": "reverse", "clip": "c2"])
        #expect(try b.clip("c2").reversed)
        b.ok(["op": "reverse", "clip": "c2", "on": false])
        #expect(try !b.clip("c2").reversed)
        let d = b.ok(["op": "detach_audio", "clip": "c2"])
        let sound = try #require(try b.comp.clips.first { $0.kind == .audio })
        #expect(d.message.contains(sound.id) && sound.lane == -1)
        #expect(try b.clip("c2").muted)
        // A held frame cuts it as well, and its second part has a new id.
        let held = b.ok(["op": "freeze_frame", "clip": "c2", "at": 2, "duration": 1]), end = try #require(try b.comp.clips.last { $0.kind == .audio })
        #expect(end.start == 3 && end.id != sound.id && held.message.hasSuffix("What belongs to it was cut there too: \(end.label) is new."), "\(held.all)")
        b.ok(["op": "undo"])
        b.no(["op": "speed_ramp", "clip": "c2", "style": "wavy"], "wavy")
        // The style by the words of its description, and under the name of the points.
        b.ok(["op": "speed_ramp", "clip": "c2", "style": "hero"])
        for j in [["style": "slow in the middle"], ["ramp": "hero"], ["ramp": "slow middle"]] as [JSON] { #expect(b.ok(.object((j.object ?? [:]).merging(["op": "speed_ramp", "clip": "c2"]) { a, _ in a })).message.hasPrefix("Nothing to change"), "\(j)") }
    }

    /// Another speed, another ramp or none leave a clip the part of its file that it plays now, and the way round. What was cut off doesn't come back.
    @Test func aRampKeepsThePartAndTheWayRound() throws {
        let b = try Bench.trip(), beach = JSON.string(Material.beach.path), k = JSON.string(b.ok(["op": "add_clip", "media": beach]).clip)
        func ends() throws -> [Double] { let k = try b.clip("c2"); return [k.sourceTime(at: 0), k.sourceTime(at: k.duration)] }
        func near(_ a: [Double], _ b: [Double]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 0.1 } }
        for back in [false, true] {
            b.ok(["op": "set", "clip": k, "set": ["in": 0, "duration": 6, "reversed": .bool(back)]])
            b.ok(["op": "speed_ramp", "clip": k, "style": "fast_to_slow"])
            b.ok(["op": "trim", "clip": k, "duration": 1])
            let part = try ends()
            #expect(near(part, back ? [6, 3.5] : [0, 2.5]), "backwards \(back): \(part)")
            for change in [["op": "speed_ramp", "clip": k, "style": "slow_to_fast"], ["op": "set", "clip": k, "set": ["speed": 1]], ["op": "set", "clip": k, "set": ["speed": 0.5]]] as [JSON] {
                let r = b.ok(change), now = try ends(), once = try b.comp
                #expect(near(now, part), "\(change.string()), backwards \(back): \(now), \(r.message)")
                b.ok(change)
                #expect(try b.comp == once, "\(change.string()) twice, backwards \(back)")
                b.ok(["op": "undo"])
            }
            let r = b.ok(["op": "clear_animation", "clip": k]), now = try ends()
            #expect(near(now, back ? [6, 5] : [0, 1]) && r.message.contains(back ? "plays backwards at normal speed again" : "plays at normal speed again"), "\(now), \(r.message)")
        }
        // The hold of a still is no movement.
        let still = JSON.string(b.ok(["op": "freeze_frame", "clip": k, "at": 0.5]).clip)
        #expect(b.ok(["op": "clear_animation", "clip": still]).message.hasPrefix("Nothing moves there"))
    }

    /// A frame that is held looks like the clip at that moment, whatever moves it. A speed ramp turned round shows the same part.
    @Test func stillsAndTurnedRamps() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        b.ok(["op": "animate", "clip": "c2", "property": "x", "from": 0, "to": 300, "ease": "easeIn"])
        b.ok(["op": "set_expression", "clip": "c2", "property": "rotation", "expression": "wiggle(3, 40)"])
        b.ok(["op": "add_mask", "clip": "c2", "shape": "circle"])
        b.ok(["op": "animate", "clip": "c2", "property": "mask.feather", "from": 0, "to": 80])
        let was = try b.clip("c2"), e = Evaluator(project: try b.project, comp: try b.comp), look = e.values(was, at: 2), soft = e.values(was.masks[0], clip: was, at: 2)
        let k = try b.clip(b.ok(["op": "freeze_frame", "clip": "c2", "at": 2, "duration": 1]).clip), now = Evaluator(project: try b.project, comp: try b.comp)
        for t in [0, 0.5, 0.99] {
            let v = now.values(k, at: t)
            // (Files keep a few decimals.)
            #expect((v.point("position") - look.point("position")).length < 1e-4 && abs(v["rotation"] - look["rotation"]) < 1e-4 && abs(now.values(k.masks[0], clip: k, at: t)["feather"] - soft["feather"]) < 1e-4, "\(t)")
            #expect(abs(k.sourceTime(at: t) - 2) < 1e-6)
        }
        #expect(k.masks[0].id != was.masks[0].id)

        b.ok(["op": "undo"])
        b.ok(["op": "speed_ramp", "clip": "c2", "points": [["time": 0, "speed": 1], ["time": 2, "speed": 2]]])
        b.ok(["op": "split", "clip": "c2", "at": 1])
        let part = try #require(try b.comp.clips.first { $0.start == 1 })
        b.ok(["op": "reverse", "clip": .string(part.id)])
        let turned = try b.clip(part.id)
        for t in stride(from: 0.05, to: part.duration, by: 0.2) { #expect(abs(turned.sourceTime(at: t) - part.sourceTime(at: part.duration - t)) < 0.01, "\(t)") }
    }

    /// Copies of both parts of a clip that was cut go on from one to the other, like the parts themselves.
    @Test func copiesOfPartsGoOn() throws {
        let b = try Bench.colors()
        b.ok(["op": "set_expression", "clip": "c6", "property": "position", "expression": "wiggle(2, 200)"])
        b.ok(["op": "split", "clip": "c6", "at": 1])
        let parts = try b.comp.clips.filter { $0.lane == 1 }.sorted { $0.start < $1.start }
        #expect(parts.count == 2)
        let new = b.ok(["op": "duplicate", "clip": .string(parts.map(\.id).joined(separator: ", ")), "to": 4]).clips, e = Evaluator(project: try b.project, comp: try b.comp)
        let copies = try new.map { try b.clip($0) }.sorted { $0.start < $1.start }
        #expect(copies.count == 2)
        for (x, y) in [(parts[0], parts[1]), (copies[0], copies[1])] { #expect((e.value(x, "position", at: 1).point - e.value(y, "position", at: 0).point).length < 1e-6) }
        #expect((e.value(parts[0], "position", at: 0.5).point - e.value(copies[0], "position", at: 0.5).point).length > 1)
    }

    /// Times that are no times are refused in words.
    @Test func endlessTimes() throws {
        let b = try Bench.colors(), was = try b.row() + b.row(1)
        for t: JSON in ["infinity", "-inf", "nan", 1e300, "1e300", "1e19 s"] {
            b.no(["op": "add_text", "text": "Hi", "duration": t], "“duration” is a time")
            b.no(["op": "add_text", "text": "Hi", "at": t], "“at” is a time")
            b.no(["op": "animate", "clip": "c1", "property": "opacity", "from": 0, "to": 100, "end": t])
        }
        #expect(try b.row() + b.row(1) == was)
    }

    /// What looks like a color or a number is still what the title says.
    @Test func titlesThatLookLikeColors() throws {
        let b = try Bench.colors()
        for s in ["#ff00aa", "#FF00AA", "#12345678", "12", "true"] {
            b.ok(["op": "set", "clip": "c6", "text": .string(s)])
            #expect(try b.clip("c6").prop("text").value == .text(s))
            let k = b.ok(["op": "add_text", "text": .string(s), "at": 3, "duration": 1]).clip
            #expect(try b.clip(k).prop("text").value == .text(s))
        }
    }

    // MARK: Properties

    /// Both were answered with “Did you mean “scale”?”
    @Test func aStyleAndATitleForSet() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c6", "title": "Good evening"])
        #expect(try b.clip("c6").says == "Good evening")
        let r = b.ok(["op": "set", "clip": "c6", "style": "chrome", "size": 90])
        #expect(try b.clip("c6").effects.map(\.type) == ["liquidChrome"] && b.clip("c6").prop("size").value.number == 90 && r.warnings.contains { $0.contains("so the command style was used") }, "\(r.all)")
        b.ok(["op": "set", "clip": "c6", "style": "italic"])
        #expect(try b.clip("c6").prop("italic").value == .bool(true) && b.clip("c6").effects.count == 1)
        #expect(!b.no(["op": "set", "clip": "c6", "style": "zzgrmpf"], "has no “style”").message.contains("Did you mean"))
        // A new text is made in any case, and the call for the rest is there.
        let new = b.ok(["op": "add_text", "text": "Y2K", "at": 4, "duration": 1, "style": "chrome"])
        #expect(new.warnings.contains { $0.contains(#"style {"style": "chrome", "clip": "\#(new.clip)"}"#) }, "\(new.warnings)")
        // The line of a title has no words; they are beside it.
        b.ok(["op": "add_title", "title": "Lower Third", "texts": ["Ann", "Editor"], "at": 5])
        let line = try #require(try b.comp.clips.first { $0.link != nil && $0.kind == .shape }).id, ann = try #require(try b.comp.clips.first { $0.says == "Ann" }).id
        for word in ["text", "title"] { b.no(["op": "set", "clip": .string(line), .init(word): "Anna"], #"set {"clip": "\#(ann)", "text": "Anna"}"#) }
    }

    @Test func setUnderstandsManyWays() throws {
        let b = try Bench.colors()
        let r = b.ok(["op": "set", "clip": "c6", "set": ["font_size": "40 px", "xPosition": 20, "y": "-10", "opacity": "50%", "color": "#ff8800", "letterSpacing": 5, "blend": "screen", "name": "Hi"]])
        let k = try b.clip("c6")
        #expect(k.props["size"]?.value == .number(40) && k.props["position"]?.value == .point(Vec2(20, -10)) && k.props["opacity"]?.value == .number(50))
        #expect(k.blend == .screen && k.name == "Hi")
        #expect(r.message.contains("opacity is 50% now, all the time (it was 100%)"))
        // Without the box, in JSON text, relative, as a fraction, turned around.
        b.ok(["op": "set", "clip": "c6", "opacity": "+=20"])
        #expect(try b.clip("c6").props["opacity"]?.value == .number(70))
        b.ok(["op": "set", "clip": "c6", "set": "{\"opacity\": 0.4}"])
        #expect(try b.clip("c6").props["opacity"]?.value == .number(40))
        // (1 is all of it, as with “opacity”, and “true” doesn't say how much.)
        for (said, left) in [(30, 70), (1, 0), ("1%", 99), (0.3, 70)] as [(JSON, Double)] {
            let r = b.ok(["op": "set", "clip": "c6", "transparency": said])
            #expect(try b.clip("c6").props["opacity"]?.value == .number(left) && r.all.contains("“transparency” is in percent") == (said == 1 || said == 0.3), "\(r.all)")
        }
        b.no(["op": "set", "clip": "c6", "transparent": true], #"half transparent: set {"clip": "c6", "set": {"transparency": 50}}. To hide it: set {"clip": "c6", "set": {"enabled": false}}."#)
        b.ok(["op": "set", "clip": "c1", "set": ["flip": true, "crop": ["left": 10], "round": 8]])
        #expect(try b.clip("c1").props["scale"]?.value == .point(Vec2(-100, 100)) && b.clip("c1").props["cropLeft"]?.value == .number(10))
        #expect(b.ok(["op": "set", "clip": "c6", "opacity": 70]).message.contains("like that already"))
        b.no(["op": "set", "clip": "c6", "opasity": 70], "Did you mean “opacity”")
        b.no(["op": "set", "clip": "c6"])
        b.no(["op": "set", "clip": "c6", "opacity": "very"], "not “very”")
        b.no(["op": "set", "clip": "c6", "blend": "scream"], "Did you mean “screen”")
        let high = b.ok(["op": "set", "clip": "c6", "opacity": 700])
        #expect(high.warnings.contains { $0.contains("goes from 0 to 100%") })
        // Names, "last", "first", kinds and lanes.
        for w in ["Hi", "last", "text", "lane 1", "titles", "6", "clip 6", "C6"] { b.ok(["op": "set", "clip": .string(w), "opacity": .number(Double.random(in: 1...99))]) }
        b.no(["op": "set", "clip": "selected", "opacity": 3], "isn't open")
    }

    @Test func setWarnsAboutKeyframes() throws {
        let b = try Bench.full()
        let r = b.ok(["op": "set", "clip": "c3", "set": ["scale": 130]])
        #expect(r.warnings.contains { $0.contains("2 keyframes") })
        #expect(try b.clip("c3").props["scale"]?.keys.isEmpty == true)
        // With a time it is a keyframe.
        b.ok(["op": "set", "clip": "c3", "set": ["opacity": 0], "at": 2])
        #expect(try b.clip("c3").props["opacity"]?.keys.count == 2)
        let g = b.ok(["op": "get_clip", "clip": "c3"])
        #expect(g.message.contains("opacity: 0:00.00 100%") && g.message.contains("0:02.00 0%"))
    }

    /// “Center” alone is the middle, with a side only that side of it, and with a place it says where the middle of the clip goes: “top left” did nothing.
    @Test func centerWithAPlace() throws {
        let b = try Bench.colors()
        func at(_ v: JSON) throws -> [Double] { b.ok(["op": "set", "clip": "c6", "set": ["center": v]]); return try b.clip("c6").prop("position").value.components ?? [] }
        b.ok(["op": "set", "clip": "c6", "set": ["position": [100, 60]]])
        #expect(try at("horizontal") == [0, 60])
        b.ok(["op": "set", "clip": "c6", "set": ["position": [100, 60]]])
        #expect(try at("y") == [100, 0])
        #expect(try at(true) == [0, 0])
        #expect(try at("75%, 25%") == [160, -90])
        let corner = try at("top left")
        #expect(corner[0] < -100 && corner[1] < -50, "\(corner)")
        // The corner is where it is with the new size, whichever comes first.
        b.ok(["op": "set", "clip": "c1", "set": ["center": "top left", "scale": 50]])
        b.ok(["op": "set", "clip": "c2", "set": ["position": "top left", "scale": 50]])
        #expect(try b.clip("c1").prop("position") == b.clip("c2").prop("position") && b.clip("c1").prop("position").value.point.x < -50)
    }

    /// “It is like that already” was read as done.
    @Test func aPictureAsLargeAsTheFrameHasNoOtherPlace() throws {
        let b = try Bench.colors(), way = #"set {"clip": "c1", "set": {"position": "bottom right", "scale": 40}}"#
        for call: JSON in [["op": "set", "clip": "c1", "set": ["position": "bottom right"]], ["op": "move", "clip": "c1", "to": "bottom right"]] {
            let r = b.ok(call)
            #expect(r.changed == false && r.message.hasPrefix("Nothing was changed: c1 “Solid” stays as it is.") && r.warnings.contains { $0.contains("as large as the frame, so it can't go to the “bottom right”") && $0.contains(way) }, "\(r.all)")
        }
        #expect(b.ok(["op": "set", "clip": "c1", "set": ["position": "top", "opacity": 90]]).warnings.contains { $0.contains("as tall as the frame") })
        b.ok(.string(way))
        #expect(try b.clip("c1").prop("position").value.point.x > 50)
        // The middle is where it is, and a small one goes where it is told to.
        for (clip, set) in [("c2", ["position": "center"]), ("c2", ["scale": 50, "position": "left"]), ("c1", ["position": "top"]), ("c6", ["position": "bottom"])] as [(String, JSON)] {
            #expect(!b.ok(["op": "set", "clip": .string(clip), "set": set]).warnings.contains { $0.contains("as the frame") }, "\(clip) \(set)")
        }
    }

    /// “Put my logo into the corner” came without a size, and the logo filled the frame.
    @Test func aPictureForACornerIsSmall() throws {
        let b = try Bench.trip(), logo = b.folder.appendingPathComponent("logo.png")
        try Material.picture(logo, 60, 40, hue: 0.7)
        b.ok(["op": "add_clip", "media": .string(Material.beach.path)])
        func box(_ id: ID) throws -> (min: Vec2, max: Vec2) { let c = try b.comp, k = try b.clip(id); return try #require(Sizing.box(k, b.project, c, at: k.start + k.duration / 2)) }
        for (i, corner) in ["bottom right", "top left"].enumerated() {
            let r = b.ok(["op": "add_clip", "media": .string(logo.path), "position": .string(corner), "lane": 1, "at": .number(Double(i) * 6)]), at = try box(r.clip), size = try b.comp.size
            #expect(at.max.x - at.min.x < size.x * 0.4 && (at.min.x > 0) == (i == 0) && (at.min.y > 0) == (i == 0) && r.warnings.contains { $0.hasPrefix("No size was given, so \(r.clip) “logo” is 32% large") }, "\(at) \(r.all)")
            // The call for another size works as it stands.
            let way = "set {\"clip\": \"\(r.clip)\", \"set\": {\"position\": \"\(corner)\", \"scale\": 20}}"
            #expect(r.all.contains(way), "\(r.all)")
            b.ok(.string(way))
            #expect(try b.clip(r.clip).prop("scale").value.point.x == 20)
        }
        // A size that is larger than the frame in percent is one in pixels. In the row it comes after the video, as with any other size.
        for (size, says) in [(200, "“size” 200 was read as 200 px wide: "), ("200px", "It comes after the other pictures")] as [(JSON, String)] {
            let r = b.ok(["op": "add_clip", "media": .string(logo.path), "position": "top right", "size": size]), at = try box(r.clip)
            #expect(try abs(at.max.x - at.min.x - 200) < 1 && at.max.x < b.comp.size.x / 2 && at.min.y > -b.comp.size.y / 2 && r.warnings.contains { $0.hasPrefix(says) } && r.warnings.contains { $0.hasPrefix("It comes after the other pictures") }, "\(at) \(r.all)")
            b.ok(["op": "undo"])
        }
        // With a size, or at a side, it is as it was told to be.
        for more in [["position": "bottom right", "scale": 90], ["position": "bottom"], ["position": "top left", "fit": "fill"], ["position": "center"]] as [[String: JSON]] {
            let r = b.ok(.object(["op": "add_clip", "media": .string(logo.path), "lane": 2, "at": 12].merging(more) { $1 }))
            #expect(!r.all.contains("No size was given"), "\(more): \(r.all)")
            b.ok(["op": "undo"])
        }
        // One that is there is only told how.
        let r = b.ok(["op": "set", "clip": "c2", "set": ["position": "top right"]])
        #expect(try b.clip("c2").prop("scale").value.point.x == 100 && r.warnings.contains { $0.contains("as large as the frame") }, "\(r.all)")
    }

    /// Mirrored, a clip with a zoom lost it, and was wider than high.
    @Test func aMirroredClipKeepsItsZoom() throws {
        let b = try Bench.colors()
        func scale() throws -> [[Double]] { try b.clip("c1").prop("scale").keys.map { $0.v.components ?? [] } }
        b.ok(["op": "animate", "clip": "c1", "property": "scale", "keyframes": [["time": 0, "value": 100], ["time": 1, "value": 130], ["time": 2, "value": 120]], "ease": "smooth"])
        let old = try b.clip("c1").prop("scale")
        let r = b.ok(["op": "flip", "clip": "c1"])
        #expect(try scale() == [[-100, 100], [-130, 130], [-120, 120]] && r.message.contains("mirrored left to right, and the 3 keyframes of its scale stay"), "\(r.all)")
        // On the way it is as large as it was, too.
        let new = try b.clip("c1").prop("scale")
        for t in [0.3, 0.8, 1.2, 1.7] { #expect(abs(new.keyed(at: t, path: false).point.x + old.keyed(at: t, path: false).point.x) < 1e-6) }
        b.ok(["op": "set", "clip": "c1", "set": ["flip": "vertical"]])
        #expect(try scale()[1] == [-130, -130])
        #expect(b.ok(["op": "set", "clip": "c1", "set": ["flip": false]]).message.contains("no longer mirrored left to right and top to bottom"))
        #expect(try b.clip("c1").prop("scale") == old && b.ok(["op": "set", "clip": "c1", "set": ["flip": false]]).message.contains("like that already"))
        // One side alone takes the movement of both, and that is said.
        #expect(b.ok(["op": "set", "clip": "c1", "set": ["scale.x": 50]]).warnings.contains { $0.contains("scale of c1 had 3 keyframes; they were removed so that 50, 100% holds") })
    }

    /// Numbers say how large it gets, one for both sides or one for each, and what is mirrored stays that. A zoom went through nothing to the other side.
    @Test func aMirroredClipGetsLarger() throws {
        let b = try Bench.colors(), note = #"c1 “Solid” stays mirrored left to right. To turn it back: set {"clip": "c1", "set": {"flip": false}}."#
        b.ok(["op": "set", "clip": "c1", "set": ["flip": true]])
        func scale() -> [[Double]] { let s = b.k("c1").prop("scale"); return (s.keys.isEmpty ? [s.value] : s.keys.map(\.v)).map { [$0.point.x, $0.point.y] } }
        for (call, now) in [(["op": "set", "clip": "c1", "scale": 120], [[-120, 120]]), (["op": "set", "clip": "c1", "scale": [120, 120]], [[-120, 120]]), (["op": "set", "clip": "c1", "scale": ["x": 50, "y": 60]], [[-50, 60]]), (["op": "set", "clip": "c1", "set": ["width": "50%"]], [[-50, 50]]), (["op": "set", "clip": "c1", "set": ["width": 320, "height": 180]], [[-50, 50]]),
                            (["op": "set", "clip": "c1", "at": 1, "set": ["scale": 150]], [[-100, 100], [-150, 150]]), (["op": "animate", "clip": "c1", "property": "scale", "to": 120], [[-100, 100], [-120, 120]]),
                            (["op": "animate", "clip": "c1", "property": "scale", "from": [100, 100], "to": "130, 130"], [[-100, 100], [-130, 130]]), (["op": "set", "clip": "c1", "at": 1, "set": ["scale": [150, 150]]], [[-100, 100], [-150, 150]]),
                            (["op": "animate", "clip": "c1", "property": "scale", "from": 80, "to": 120], [[-80, 80], [-120, 120]]), (["op": "animate", "clip": "c1", "property": "scale", "keyframes": [["time": 0, "value": 100], ["time": 1, "value": 130]]], [[-100, 100], [-130, 130]])] as [(JSON, [[Double]])] {
            let r = b.ok(call)
            #expect(scale() == now && r.warnings.contains(note), "\(call.string()): \(r)")
            b.ok(["op": "undo"])
        }
        // One below 0 and a flip beside it say themselves how it is turned.
        for (call, now) in [(["op": "animate", "clip": "c1", "property": "scale", "from": [-100, 100], "to": [100, 100]], [[-100, 100], [100, 100]]), (["op": "animate", "clip": "c1", "property": "scale", "from": -100, "to": 100], [[-100, -100], [100, 100]]),
                            (["op": "set", "clip": "c1", "set": ["flip": true, "scale": 120]], [[-120, 120]]), (["op": "set", "clip": "c1", "set": ["flip": false, "scale": 120]], [[120, 120]])] as [(JSON, [[Double]])] {
            let r = b.ok(call)
            #expect(scale() == now && !r.warnings.contains(note), "\(call.string()): \(r)")
            b.ok(["op": "undo"])
        }
    }

    /// To flip turns a clip round. “Mirrored” is how it should be, so said again it stays so.
    @Test func mirroredIsHowItShouldBe() throws {
        let b = try Bench.full()
        func wide() throws -> [Bool] { try ["c1", "c3"].map { let s = try b.clip($0).prop("scale"); return (s.keys.first?.v ?? s.value).point.x < 0 } }
        for (set, mirrored) in [(["mirrored": true], true), (["mirrored": true], true), (["isFlipped": true], true), (["flip": true], false), (["flip": "horizontal"], true), (["mirrored": false], false), (["mirrored": false], false)] as [(JSON, Bool)] {
            b.ok(["op": "set", "clip": "c1, c3", "set": set])
            #expect(try wide() == [mirrored, mirrored], "\(set.string())")
        }
        // One of them is so already.
        b.ok(["op": "set", "clip": "c1", "set": ["flip": true]])
        b.ok(["op": "set", "clip": "c1, c3", "set": ["mirrored": true]])
        #expect(try wide() == [true, true] && b.ok(["op": "set", "clip": "c1, c3", "set": ["mirrored": true]]).message.hasPrefix("Nothing to change"))
        // Each side has its own word, a size beside it stays as it is meant, and what is no side is refused.
        func scale() throws -> Vec2 { try b.clip("c5").prop("scale").value.point }
        for (call, x, y) in [(["direction": "horizontal"], -100, 100), (["direction": "horizontal", "vertical": false], 100, 100), (["vertical": true, "horizontal": false], 100, -100), (["direction": "none"], 100, 100), (["direction": "both"], -100, -100), ([:], 100, -100)] as [(JSON, Double, Double)] {
            let r = b.ok(.object((call.object ?? [:]).merging(["op": "flip_clip", "clip": "c5"]) { a, _ in a }))
            #expect(try scale() == Vec2(x, y), "\(call.string()): \(r.all)")
        }
        b.ok(["op": "set", "clip": "c5", "set": ["flip": ["horizontal": true, "vertical": false], "scale": 150]])
        #expect(try scale() == Vec2(-150, 150))
        b.no(["op": "flip", "clip": "c5", "direction": "diagonal"], "horizontal, vertical, both or none, not “diagonal”")
    }

    @Test func fadesAreForPicturesToo() throws {
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c1", "set": ["fadeIn": 0.5, "fade_out": 0.5]])
        let o = try #require(try b.clip("c1").props["opacity"])
        #expect(o.keys.map(\.t) == [0, 0.5, 1.5, 2] && o.keys.map(\.v.number) == [0, 100, 100, 0])
    }

    @Test func replacesAFileAndKeepsTheRest() throws {
        let b = try Bench.full()
        b.ok(["op": "replace_media", "clip": "c1", "media": "street.mov"])
        let k = try b.clip("c1")
        #expect(k.media == "m3" && k.effects.count == 2)
        b.no(["op": "replace_media", "clip": "c4", "media": "street.mov"])
        b.no(["op": "replace_media", "clip": "c1", "media": "song.mp3"])
        // It plays backwards, slower and faster, or stands still as before. A ramp that the file is too short for is told.
        let talk = JSON.string(Material.talk.path)
        func times(_ id: ID) throws -> [Double] { try b.clip(id).props["timeRemap"]?.keys.map(\.v.number) ?? [] }
        b.ok(["op": "undo"]); b.ok(["op": "set", "clip": "c1", "set": ["reversed": true]]); b.ok(["op": "replace_media", "clip": "c1", "media": talk, "in": 2])
        #expect(try b.clip("c1").reversed && b.clip("c1").sourceIn == 2)
        b.ok(["op": "undo"]); b.ok(["op": "undo"]); b.ok(["op": "speed_ramp", "clip": "c1", "style": "hero"])
        let long = try b.clip("c1").duration, ramp = try times("c1"), r = b.ok(["op": "replace_media", "clip": "c1", "media": talk, "in": 2])
        #expect(try b.clip("c1").duration == long && zip(times("c1"), ramp).allSatisfy { abs($0 - $1 - 2) < 1e-6 } && times("c1").count == ramp.count && r.message.hasSuffix("with the movement and effects it had."), "\(r.all)")
        b.ok(["op": "undo"])
        let short = b.ok(["op": "replace_media", "clip": "c1", "media": "street.mov"])
        #expect(try times("c1").isEmpty && short.message.contains("but without its speed ramp: that needs 5 s of the file. A new one: speed_ramp {\"clip\": \"c1\", \"style\": \"hero\"}."), "\(short.all)")
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        let still = b.ok(["op": "freeze_frame", "clip": "c1", "at": 2, "duration": 4]).clip
        b.ok(["op": "replace_media", "clip": .string(still), "media": "street.mov", "in": 1])
        #expect(try Edits.shown(b.clip(still)) == (1, 1, true) && b.clip(still).duration == 4)
    }

    /// A photo filled the frame, and the wordmark in its place was cut off at both ends.
    @Test func aPictureOfAnotherShapeIsCutOff() throws {
        for (how, says, way) in [(["fit": "fill"], "fills the frame", "\"fit\": \"fit\""), (["scale": 120], "is 120% large", "\"scale\": 100"), (["fit": "fill", "position": [0, 20], "scale": 120], "fills the frame", "\"fit\": \"fit\", \"position\": \"center\", \"scale\": 100")] as [(JSON, String, String)] {
            let b = try Bench.trip(), id = b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "duration": 3]).clip, word = b.folder.appendingPathComponent("wordmark.png")
            try Material.picture(word, 600, 120, hue: 0.7)
            b.ok(["op": "set", "clip": .string(id), "set": how])
            let swap: JSON = ["op": "replace_media", "clip": .string(id), "media": .string(word.path)], call = "set {\"clip\": \"\(id)\", \"set\": {\(way)}}"
            let r = b.ok(swap), note = r.warnings.first { $0.contains("cut off") } ?? "nothing"
            #expect(note.hasPrefix("\(id) “wordmark” \(says) like the picture before it, so ") && note.hasSuffix("To show all of it: \(call)."), "\(r.all)")
            // In a batch, too, if no later step takes care of it. Of a picture with the same shape as the one before nothing more is lost.
            b.ok(["op": "undo"])
            #expect(b.ok(["op": "batch", "ops": [swap]]).warnings.contains(note)); b.ok(["op": "undo"])
            #expect(!b.ok(["op": "batch", "ops": [swap, .string(call)]]).all.contains("cut off")); b.ok(["op": "undo"])
            #expect(!b.ok(["op": "replace_media", "clip": .string(id), "media": .string(Material.beach.path)]).all.contains("cut off"))
        }
    }

    /// A logo in a corner is meant to lie over the video. In the row it comes after it, and the call puts it where it belongs.
    @Test func aLogoComesAfterTheVideo() throws {
        let b = try Bench.trip(), logo = JSON.string(Material.tower.path)
        b.ok(["op": "add_clip", "media": .string(Material.sunset.path), "duration": 4])
        let r = b.ok(["op": "add_clip", "media": logo, "position": "bottom right", "scale": 20]), over = "set {\"clip\": \"\(r.clip)\", \"set\": {\"duration\": 4, \"lane\": 1, \"start\": 0}}"
        #expect(r.warnings.contains("It comes after the other pictures and doesn't lie over them. To lay it over all of the video: \(over).") && !r.all.contains("bars"), "\(r.all)")
        b.ok(["op": "set", "clip": .string(r.clip), "set": ["duration": 4, "lane": 1, "start": 0]])
        #expect(try b.row(1) == "\(r.clip) 0-4")
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        let some = b.ok(["op": "add_clip", "media": logo, "position": "bottom right", "scale": 20, "duration": 2])
        #expect(some.all.contains("To lay it over the video from its start on: move {\"clip\": \"\(some.clip)\", \"to\": 0, \"lane\": 1}."), "\(some.all)")
        b.ok(["op": "undo"])
        // (Where it was sent, or large, it is meant to be there.)
        for more in [["at": 0, "scale": 20], ["at": "end", "scale": 20], ["scale": 400]] as [[String: JSON]] {
            #expect(!b.ok(.object(more.merging(["op": "add_clip", "media": logo]) { $1 })).all.contains("lie over"), "\(more)")
            b.ok(["op": "undo"])
        }
    }

    /// A picture with clear parts, and one that would lose most of itself, isn't made to fill the frame because the others do.
    @Test func aLogoIsShownWhole() throws {
        // (40 × 20, with nothing around an orange box. The other PNG could have clear parts, too, and has none, like a screenshot.)
        let logo = FileManager.default.temporaryDirectory.appendingPathComponent("logo-\(UUID().uuidString).png")
        try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAACgAAAAUCAYAAAD/Rn+7AAAAKElEQVR42u3OwQkAAAjEsBvb7XUKQSSB/psAz3WlNzNo0KDB64PAcQN8uNiQBI3hUwAAAABJRU5ErkJggg==")).write(to: logo)
        defer { try? FileManager.default.removeItem(at: logo) }
        for (w, h, first, second, isWhole) in [(640, 360, Material.sunset, Material.tower, true), (640, 360, Material.sunset, Material.street, true), (640, 360, Material.sunset, logo, true), (360, 640, Material.sunset, Material.tower, false), (360, 640, Material.sunset, Material.beach, false), (640, 480, Material.sunset, Material.beach, false)] as [(Int, Int, URL, URL, Bool)] {
            let b = try Bench.trip(width: w, height: h)
            b.ok(["op": "add_clip", "media": .string(first.path), "fit": "fill"])
            let r = b.ok(["op": "add_clip", "media": .string(second.path)]), said = "is shown whole: filled like c2, the \(second == logo ? "sides" : "top and bottom") would be cut off. To fill the frame all the same: set {\"clip\": \"\(r.clip)\", \"set\": {\"fit\": \"fill\"}}."
            #expect(try (b.clip(r.clip).fit == .fit) == isWhole && r.all.contains(said) == isWhole && r.all.contains("It fills the frame like c2") == !isWhole && !r.all.contains("bars"), "\(w)×\(h) \(second.lastPathComponent): \(r.all)")
        }
        // 100 % in the middle says nothing: many fill in every argument. And several are all compared with what was there.
        let b = try Bench.trip(width: 360, height: 640)
        b.ok(["op": "add_clip", "media": .string(Material.beach.path), "fit": "fill"])
        let r = b.ok(["op": "add_clip", "media": [.string(Material.tower.path), .string(Material.sunset.path)], "scale": 100, "position": "center"])
        #expect(try r.clips.allSatisfy { try b.clip($0).fit == .fill } && r.warnings == ["They fill the frame like c2 (“fit”: “fill”)."], "\(r.all)")
    }

    /// What is deleted in a group makes that empty or shorter, not the timeline.
    @Test func aGroupIsNamed() throws {
        let b = try Bench.full()
        #expect(b.ok(["op": "delete_clips", "clip": "c20, c21"]).message.hasSuffix("“Intro” is empty now; undo brings it all back."))
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_clips", "clip": "c20"]).message.hasSuffix("The main lane in “Intro” is empty now."))
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_range", "comp": "comp1", "from": 0.5, "to": 1]).message.contains("“Intro” is 0:01.50 long now."))
    }
}
