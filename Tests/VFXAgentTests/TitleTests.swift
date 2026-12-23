import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXEffects

/// A title is made of several clips and is one thing all the same, movements stay at the edges they belong to, and texts keep off each other.
@Suite struct TitleTests {
    /// A lower third c1 to c4 (line, window, name, role) from 1 to 4 s over a video of 12 s, c5.
    private func bench() throws -> Bench {
        let b = try Bench.trip(width: 1920, height: 1080)
        b.ok(["op": "add_title", "title": "clean line", "texts": ["Ada Lovelace", "Mathematician"], "at": 1, "duration": 3])
        b.ok(["op": "add_solid", "color": "navy", "duration": 12])
        return b
    }

    private func box(_ ids: [ID], _ b: Bench) throws -> Titles.Box { try #require(Titles.box(ids.compactMap { b.c.clip($0) }, b.p, b.c)) }
    /// All designs. (They are there once an engine is.)
    private func designs() throws -> [TitlePreset] {
        _ = Bench()
        let list = PresetRegistry.shared.titles
        try #require(list.count > 30)
        return list
    }
    private func near(_ a: Double, _ b: Double, _ by: Double = 1.5) -> Bool { abs(a - b) <= by }

    // MARK: One thing

    @Test func anyClipMovesAllOfIt() throws {
        let b = try bench(), all = ["c1", "c2", "c3", "c4"], old = b.c
        #expect(Titles.parts("c3", old).map(\.id) == all && Titles.parts("c5", old).isEmpty)
        b.ok(["op": "move", "clip": "c4", "to": 5])
        for id in all { #expect(near(b.k(id).start, (old.clip(id)?.start ?? 0) + 4, 0.001), "\(id)") }
        // To the front: the lanes keep their order.
        b.ok(["op": "add_text", "text": "Over it", "at": 5, "position": "top"])
        b.ok(["op": "move", "clip": "c1", "to": "front"])
        #expect(all.map { b.k($0).lane } == [6, 7, 8, 9])
        b.ok(["op": "set", "clip": "c2", "start": 2, "lane": 1])
        #expect(all.map { b.k($0).lane } == [1, 2, 3, 4] && b.k("c1").start == 2 && near(b.k("c3").start, 2.2, 0.04))
    }

    @Test func placesAreThoseOfTheWholeTitle() throws {
        let b = try bench(), all = ["c1", "c2", "c3", "c4"]
        let from = try box(all, b), old = b.c
        let r = b.ok(["op": "set", "clip": "c3", "position": "top right"])
        let up = try box(all, b)
        #expect(near(up.max.x, 960 - 1920 * 0.06, 3) && near(up.min.y, -540 + 1080 * 0.08, 3), "\(up)")
        #expect(near(up.max.x - up.min.x, from.max.x - from.min.x) && near(up.max.y - up.min.y, from.max.y - from.min.y))
        #expect(r.warnings.contains { $0.contains("c1–c4") && $0.contains("link") }, "\(r.warnings)")
        // Every clip went the same way, with all its keyframes.
        let by = b.k("c1").prop("position").value.point - (old.clip("c1")?.prop("position").value.point ?? .zero)
        for (a, z) in zip(old.clip("c3")?.prop("position").keys ?? [], b.k("c3").prop("position").keys) { #expect((z.v.point - a.v.point - by).length < 0.01 && a.t == z.t) }
        // Numbers for one of them are where that one goes; numbers for all of them are the middle of the title.
        b.ok(["op": "set", "clip": "c1", "position": [-500, 100]])
        #expect((b.k("c1").prop("position").value.point - Vec2(-500, 100)).length < 0.01)
        b.ok(["op": "set", "clip": "c1–c4", "position": [0, 0]])
        let mid = try box(all, b)
        #expect(near(mid.min.x, -mid.max.x) && near(mid.min.y, -mid.max.y), "\(mid)")
        b.ok(["op": "set", "clip": "c4", "y": 200])
        let low = try box(all, b)
        #expect(near(b.k("c4").prop("position").keys.first?.v.point.y ?? 0, 200, 0.01) && near(low.min.x, mid.min.x))
    }

    /// One that is nearly as wide as the frame is close to both sides: a hair more at one of them must not push it out at the other.
    @Test func aWideTitleStaysInTheMiddle() throws {
        let b = try Bench.trip(width: 1080, height: 1920)
        b.ok(["op": "add_title", "title": "clean title", "texts": ["MORNING AT THE COAST"], "at": 0, "duration": 3])
        let all = b.c.clips.map(\.id), old = try box(all, b)
        try #require(old.max.x - old.min.x > 800, "\(old)")
        for s: JSON in [140, 100] { b.ok(["op": "set", "clip": .string(all[0]), "scale": s]) }
        let now = try box(all, b)
        #expect(near(now.min.x, old.min.x, 3) && near(now.max.x, old.max.x, 3), "\(old) \(now)")
    }

    @Test func aTitleGrowsFromItsCorner() throws {
        let b = try bench(), all = ["c1", "c2", "c3", "c4"], old = try box(all, b)
        b.ok(["op": "set", "clip": "c4", "scale": 150])
        let big = try box(all, b)
        #expect(near(big.min.x, old.min.x) && near(big.max.y, old.max.y) && near(big.max.x - big.min.x, (old.max.x - old.min.x) * 1.5, 3), "\(old) \(big)")
        // The scale is the one it has then, not one on top of it.
        b.ok(["op": "set", "clip": "c1", "scale": 100])
        let again = try box(all, b)
        #expect(near(again.max.x, old.max.x))
        #expect(b.no(["op": "set", "clip": "c1", "scale": 0]).message.contains("delete_clips"))
        // Colors and words belong to the clip that is named.
        b.ok(["op": "set", "clip": "c3", "color": "gold"])
        #expect(b.k("c3").prop("color").value.color != b.k("c4").prop("color").value.color)
    }

    @Test func partsOnTheirOwn() throws {
        let b = try bench(), old = b.k("c1").prop("position").value.point
        #expect(b.ok(["op": "set", "clip": "c4", "link": "none"]).message.contains("none"))
        #expect(b.k("c4").link == nil && Titles.parts("c1", b.c).count == 3)
        b.ok(["op": "set", "clip": "c4", "position": "center"])
        #expect(b.k("c1").prop("position").value.point == old)
        #expect(b.no(["op": "set", "clip": "c4", "link": "c1"]).message.contains("group"))
        b.ok(["op": "group", "clip": "c3", "name": "Lower third"])
        #expect(b.c.clip("c1") == nil && b.c.clip("c2") == nil && b.c.clip("c3") == nil && b.c.clip("c4") != nil)
    }

    @Test func whatGoesWithADeletedClip() throws {
        let b = try bench()
        // The second line can go alone.
        let r = b.ok(["op": "delete_clips", "clip": "c4"])
        #expect(b.c.clip("c4") == nil && b.c.clip("c3") != nil && b.c.clip("c2") != nil && r.warnings.contains { $0.contains("stays") }, "\(r)")
        b.ok(["op": "undo"])
        // Without its first line, its window or its line there is no title.
        for id in ["c1", "c2", "c3"] {
            let r = b.ok(["op": "delete_clips", "clip": .string(id)])
            #expect(b.c.clips.map(\.id) == ["c5"] && r.message.hasPrefix("Deleted the title c1–c4 “Ada Lovelace”."), "\(id): \(r)")
            #expect(r.warnings.contains { $0.contains("If only \(id) was meant: undo") } == (id != "c3"), "\(id): \(r)")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "delete_clips", "clip": "c1-c4"]).warnings.isEmpty && b.c.clips.map(\.id) == ["c5"])
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_clips", "clip": "titles"]).ok && b.c.clips.map(\.id) == ["c5"])
    }

    /// What is cut out of the video, or a line that goes, takes nothing but itself: the lines that stay keep their words, their time and their clips.
    @Test func cutsLeaveTheOtherLinesAsTheyAre() throws {
        func says(_ k: Clip) -> String { k.prop("text").value.text }
        for design in ["Word Slam", "Scale Rush", "Stacked Lines"] {
            let b = try Bench.trip(), ids = b.ok(["op": "add_title", "title": .string(design), "texts": ["Rome, 1962", "Summer again"], "at": 0, "duration": 6]).data["clips"]?.strings ?? []
            b.ok(["op": "add_solid", "color": "navy", "duration": 9])
            let old = b.c, second = try #require(old.clips.first { says($0) == "Summer again" }), first = try #require(old.clips.first { says($0) == "Rome, 1962" })
            for call: JSON in [["op": "trim", "end": 2], ["op": "delete_range", "from": 2, "to": 6], ["op": "delete_range", "from": 0, "to": 2], ["op": "delete_clips", "clip": .string(second.id)]] {
                let r = b.ok(call), left = b.c.clips.filter { $0.kind == .text }
                #expect(!left.isEmpty && left.allSatisfy { k in ids.contains(k.id) && old.clip(k.id).map(says) == says(k) }, "\(design) \(call): \(left.map(says))")
                #expect(near(r.data["duration"]?.double ?? 0, b.c.duration, 0.01), "\(design) \(call): \(r)")
                b.ok(["op": "undo"])
            }
            // The line that is left is one line also when it says something else.
            b.ok(["op": "delete_clips", "clip": .string(second.id)])
            b.ok(["op": "set", "clip": .string(first.id), "text": "Rome, 1963 again"])
            #expect(b.c.clips.filter { $0.kind == .text }.map(says) == ["Rome, 1963 again"], "\(design)")
        }
        // A title of one design closes up around the line that is left, but not one that was cut: only some of its clips would move.
        let b = try bench(), place = b.k("c3").prop("position").value.point, r = b.ok(["op": "delete_clips", "clip": "c4"])
        #expect(b.k("c3").prop("position").value.point != place && r.warnings.contains { $0.contains("stays, laid out anew: ") }, "\(r)")
        b.ok(["op": "undo"])
        b.ok(["op": "trim", "end": 3])
        let old = b.c, cut = b.ok(["op": "delete_clips", "clip": "c4"])
        #expect(b.c.clips == old.clips.filter { $0.id != "c4" } && cut.warnings.contains { $0.contains("stays: ") }, "\(cut)")
    }

    /// A countdown is one number that all the others come from. They share the time that it has, whatever was changed first, and the answer says from where it counts.
    @Test func aCountdownCountsInTheTimeItHas() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_solid", "color": "navy", "duration": 9])
        func count() throws -> (id: ID, numbers: [String], times: [Double]) {
            let k = try #require(b.c.clips.first { $0.kind == .text && !$0.prop("text").keys.isEmpty }), q = k.prop("text").keys
            return (k.id, q.map(\.v.text), q.map(\.t))
        }
        /// From that number down to one, evenly.
        func isRight(_ n: Int, _ long: Double) throws -> Bool { let c = try count(); return c.numbers == (1...n).reversed().map(String.init) && zip(c.times, 0...).allSatisfy { abs($0 - Double($1) * long / Double(n)) < 0.035 } }
        func last() -> String? { b.c.clips.first { $0.kind == .text && $0.prop("text").keys.isEmpty }?.prop("text").value.text }
        let ways: [(texts: JSON, from: Int, last: String?, note: String)] = [
            (["3", "2", "1"], 3, nil, "“3, 2, 1” was read as a count from 3"), (["3", "2", "1", "Go!"], 3, "Go!", "a count from 3"), ("5 4 3 2 1 Lift off, now!", 5, "Lift off, now!", "“5 4 3 2 1” was read"), ("3...2...1...GO!", 3, "GO!", "a count from 3"),
            ([["text": "3"], ["text": "2"], ["text": "1"]], 3, nil, "a count from 3"), (["Get ready"], 3, "Get ready", "It counts from 3, because no number was named, and shows “Get ready” at the end."), (["Get ready", "4"], 4, "Get ready", "It counts from 4 and shows “Get ready” at the end."),
            (["Starts in 10"], 10, nil, "“Starts in 10” was read as a count from 10"), (["10-1"], 10, nil, "“10-1” was read as a count from 10."), (["0:10", "Go!"], 10, "Go!", "“0:10” was read as a count from 10."), ("8 seconds", 8, nil, "a count from 8"), (["5"], 5, nil, ""), (["5", "Go!"], 5, "Go!", ""), ("5\nGo!", 5, "Go!", ""), ([], 3, "Go!", ""),
        ]
        for w in ways {
            let r = b.ok(["op": "add_title", "title": "countdown", "texts": w.texts, "at": 0, "duration": 6]), c = try count()
            #expect(c.numbers.first == String(w.from) && c.numbers.count == w.from && last() == w.last && (w.note.isEmpty ? !r.all.contains("count") : r.all.contains(w.note)), "\(w.texts): \(c) \(last() ?? "-") \(r.all)")
            b.ok(["op": "undo"])
        }
        // Too short for all of its numbers it begins with a lower one, and that is said.
        let few = b.ok(["op": "add_title", "title": "countdown", "texts": ["60"], "at": 0, "duration": 5]), k = JSON.string(try count().id)
        #expect(try isRight(41, 5) && few.all.contains("It counts from 41, not from 60: a number shows for at least 0.12 s, so for 60 it has to last 7.2 s."), "\(few.all)")
        let less = b.ok(["op": "trim", "clip": k, "duration": 2])
        #expect(try isRight(16, 2) && less.all.contains("It counts from 16, not from 41"), "\(less.all)")
        // (The time that is named is enough.)
        b.ok(["op": "trim", "clip": k, "duration": 5])
        b.ok(["op": "set", "clip": k, "text": "41"])
        #expect(try isRight(41, 5))
        b.ok(["op": "undo"]); b.ok(["op": "undo"])
        #expect(less.all.contains("so for 41 it has to last 5 s"), "\(less.all)")
        let more = b.ok(["op": "trim", "clip": k, "duration": 4])
        #expect(try isRight(16, 4) && !more.all.contains("It counts"), "\(more.all)")
        // Another number, alone and with another length, in either order.
        for j in [["text": "5"], ["text": "4", "duration": 2], ["duration": 3, "text": "6"], ["text": "7 seconds", "start": 1, "duration": 3.5], ["text": "3", "duration": 1]] as [JSON] {
            let n = try #require(Int((j["text"]?.text ?? "").filter(\.isNumber))), long = j["duration"]?.double ?? 4, r = b.ok(["op": "set", "clip": k, "set": j])
            #expect(try isRight(n, long) && r.message.contains("counts from \(n) now") && !r.all.contains("holds for the whole clip"), "\(j): \(r.all)")
            b.ok(["op": "undo"])
        }
        for same in ["16", "60"] {
            let r = b.ok(["op": "set", "clip": k, "set": ["text": .string(same)]])
            #expect(try same == "60" ? isRight(33, 4) && r.all.contains("It counts from 33, not from 60") : isRight(16, 4) && r.message.hasPrefix("Nothing to change"), "\(r.all)")
        }
        b.ok(["op": "undo"])
        b.no(["op": "set", "clip": k, "set": ["text": "Go"]], "counts down, so it takes a number", #"then add_title {"title": "Countdown", "texts": ["16", "Go"], "at": 0, "duration": 4}"#)
        // Its number and its last word by the names of the lines, and as a list.
        b.ok(["op": "delete_clips", "clip": k])
        b.ok(["op": "add_title", "title": "countdown", "texts": ["3", "Go!"], "at": 0, "duration": 4])
        let n = JSON.string(try count().id)
        b.ok(["op": "set", "clip": n, "number": 6])
        #expect(try count().numbers.count == 6 && last() == "Go!")
        b.ok(["op": "set", "clip": n, "texts": ["4", "Now"]])
        #expect(try count().numbers.count == 4 && last() == "Now")
        b.no(["op": "set", "clip": n, "text": "Los"], "To show “Los” after it: set {", #""text": "Los"}"#)
    }

    /// Below the main lane it lies with all its clips. None of them gets into the row of pictures, where it would push those on.
    @Test func aTitleGoesToTheBackAsAWhole() throws {
        let b = try bench(), all = ["c1", "c2", "c3", "c4"], old = b.c
        func lanes() -> [Int] { all.map { b.k($0).lane } }
        let up = [1, 2, 3, 4], below = [-4, -3, -2, -1]
        let ways: [(op: String, lane: JSON, to: [Int])] = [("move", "back", below), ("move", 1, up), ("move", "down", below), ("move", "up", up), ("set", -1, below), ("set", 0, up), ("move", -2, [-5, -4, -3, -2]), ("move", "main", up)]
        for x in ways {
            let r = b.ok(["op": .string(x.op), "clip": x.op == "set" ? "c4" : "c2", "lane": x.lane])
            #expect(lanes() == x.to && b.c.clips.allSatisfy { $0.start == old.clip($0.id)?.start }, "\(x): \(r.all)")
        }
        // With a picture beside it, too.
        let both = b.ok(["op": "move", "clip": "c2, c5", "lane": "down"])
        #expect(lanes() == below && b.k("c5").lane == -5, "\(both.all)")
        b.ok(["op": "undo"])
        b.ok(["op": "move", "clip": "c1", "lane": 2])
        #expect(b.ok(["op": "set", "clip": "c3", "lane": 0]).warnings.contains { $0.contains("so it lies above the main lane") } && lanes() == up)
        let copy = b.ok(["op": "duplicate", "clip": "c2", "lane": -1]).clips.map { b.k($0) }
        #expect(copy.map(\.lane) == below && copy.map(\.start) == all.map { b.k($0).start } && b.k("c5").start == 0)
        // Where its lanes are taken down there it goes further down, not up through the main lane.
        b.ok(["op": "duplicate", "clip": .string(copy[0].id), "to": .number(copy.map(\.end).max() ?? 0)])
        let down = b.ok(["op": "set", "clip": .string(copy[0].id), "start": .number(copy[0].start + 1)])
        #expect(copy.map { b.k($0.id).lane } == [-8, -7, -6, -5] && down.warnings.contains("There was no room on its lanes, so the title went down by 4 lanes."), "\(down.all)")
        // One that is put there from the first is where it can be, and says so.
        let low = b.ok(["op": "add_title", "title": "clean line", "texts": ["Ada", "Poet"], "at": 6, "duration": 3, "lane": -1])
        #expect(low.clips.map { b.k($0).lane } == up && low.warnings.contains("A title goes above the main lane, so it is on lanes 1 to 4."), "\(low.all)")
    }

    /// What is put before or behind a part of a title goes before or behind all of it, and the next title makes room as a whole. It is named once.
    @Test func titlesMakeRoomAsAWhole() throws {
        let b = try bench(), next = b.ok(["op": "add_title", "title": "clean line", "texts": ["Ben", "Cook"], "at": 5, "duration": 3]).clips, old = b.c
        for j in [["op": "add_text", "text": "Then"], ["op": "add_shape", "shape": "star"], ["op": "add_title", "title": "clean title", "texts": ["Then"]]] as [JSON] {
            let r = b.ok(.object((j.object ?? [:]).merging(["after": "c3", "duration": 1]) { a, _ in a }))
            #expect(near(b.k(r.clip).start, 4, 0.001), "\(r.all)")
            b.ok(["op": "undo"])
        }
        // Among themselves the clips of a title have their own times.
        let part = b.k("c3")
        b.ok(["op": "add_effect", "clip": "c3", "effect": "blur"])
        let own = b.ok(["op": "animate", "clip": "c3", "property": "blur.radius", "from": 0, "to": 20, "start": "start of c3", "end": "end of c3"])
        #expect(part.start > 1.05 && own.message.contains("over its whole length (0:00.00–\(Show.time(part.duration)) of the clip"), "\(own.all)")
        for _ in 0..<2 { b.ok(["op": "undo"]) }
        for (side, id) in [("after", "c1"), ("after", "c4"), ("before", next[0]), ("before", next[3])] {
            let r = b.ok(["op": "add_solid", "color": "black", side: .string(id), "duration": 2]), n = b.k(r.clip), by = b.k(next[0]).start - 5
            #expect(near(n.start, side == "after" ? 4 : 5, 0.001) && near(by, 2, 0.001) && next.allSatisfy { near(b.k($0).start - (old.clip($0)?.start ?? 0), by, 0.001) }, "\(side) \(id): \(r.all)")
            #expect(b.c.clips.allSatisfy { k in next.contains(k.id) || k.id == n.id || k.start == old.clip(k.id)?.start } && r.warnings.contains("Because of that others moved as well: the title \(next[0])–\(next[3]) “Ben” to 0:07.00."), "\(side) \(id): \(r.all)")
            b.ok(["op": "undo"])
        }
    }

    /// Words that follow each other are told in their order, whichever is the largest.
    @Test func wordsInARowKeepTheirOrder() throws {
        let b = try Bench.trip(), said = b.ok(["op": "add_title", "title": "Word Slam", "texts": ["LOOK A LITTLE CLOSER"]]).message
        let at = ["“LOOK”", "“A”", "“LITTLE”", "“CLOSER”"].compactMap { said.range(of: $0)?.lowerBound }
        #expect(at.count == 4 && at == at.sorted(), "\(said)")
    }

    /// Answers name a title once, with the time and the lanes of all of it.
    @Test func answersNameATitleOnce() throws {
        let b = try bench()
        #expect(b.ok(["op": "move", "clip": "c2", "to": 3]).message.hasPrefix("Moved the title c1–c4 “Ada Lovelace” to 0:03.00–0:06.00 on lanes 1 to 4."))
        #expect(b.ok(["op": "duplicate", "clip": "c4", "to": 7]).message == "Made 1 copy: the title c6–c9 “Ada Lovelace” 0:07.00–0:10.00 on lanes 1 to 4.")
        let r = b.ok(["op": "split", "clip": "c3", "at": 5])
        #expect(r.message.hasPrefix("Cut once: the title c1–c4 “Ada Lovelace” 0:03.00–0:05.00, the title c1") && r.message.hasSuffix(" “Ada Lovelace” 0:05.00–0:06.00."), "\(r.message)")
        #expect(Titles.parts(r.data["clip"]?.text ?? "", b.c).count == 4)
        #expect(b.ok(["op": "set", "clip": "c1", "y": 0]).message.hasPrefix("The title c1–c4 “Ada Lovelace”: position"))
    }

    @Test func copiesAreTitlesOfTheirOwn() throws {
        let b = try bench()
        b.ok(["op": "add_text", "text": "In the way", "at": 4, "duration": 1])
        let ids = b.ok(["op": "duplicate", "clip": "c3"]).data["clips"]?.strings ?? [], copy = ids.compactMap { b.c.clip($0) }
        #expect(ids.count == 4 && Titles.parts(ids[0], b.c).count == 4 && Titles.parts("c1", b.c).count == 4, "\(ids)")
        // It shows through its own window, and its clips lie on each other as before.
        let window = copy.first { $0.name == "Window" }?.id
        #expect(copy.filter { $0.kind == .text }.allSatisfy { $0.matte?.clip == window && window != nil })
        #expect(copy.map(\.name) == ["Line", "Window", "Name", "Role"] && zip(copy, copy.dropFirst()).allSatisfy { $1.lane == $0.lane + 1 }, "\(copy.map { "\($0.name) \($0.lane)" })")
        b.ok(["op": "delete_clips", "clip": .string(ids[2])])
        #expect(Titles.parts("c1", b.c).count == 4 && !ids.contains { b.c.clip($0) != nil })
    }

    /// Its bar is as wide as its words.
    @Test func otherWordsMakeRoom() throws {
        let b = try Bench.trip(width: 1920, height: 1080), ids = b.ok(["op": "add_title", "title": "solid bar", "texts": "Ada | Poet"]).data["clips"]?.strings ?? []
        func bar() -> Double { ids.compactMap { b.c.clip($0) }.first { $0.name == "Bar" }?.prop("shapeSize").value.point.x ?? 0 }
        let small = bar(), name = try #require(ids.first { b.k($0).prop("text").value.text == "Ada" })
        b.ok(["op": "set", "clip": .string(name), "text": "Augusta Ada King, Countess of Lovelace"])
        #expect(small > 0 && bar() > small * 2, "\(small) \(bar())")
    }

    /// Some show a word twice, like the tube and the core of Neon Sign, one over the other. That one bends capitals from other letters.
    @Test func everyDesignFollowsItsWords() throws {
        for t in try designs() where t.id != "countdownNumber" {
            let b = try Bench.trip(), words = t.fields.indices.map { ["ALPHA", "BRAVO", "CHARLIE"][$0 % 3] }
            b.ok(["op": "add_title", "title": .string(t.id), "texts": .array(words.map(JSON.string)), "at": 0, "duration": 4])
            let k = try #require(b.c.clips.first { $0.kind == .text && $0.says == words[0] }, "\(t.id)")
            #expect(TitleUse.find(k.id, in: b.c)?.preset.id == t.id, "\(t.id)")
            b.ok(["op": "set", "clip": .string(k.id), "text": "GOLF"])
            #expect(!b.c.clips.contains { $0.kind == .text && $0.says == words[0] }, "\(t.id)")
        }
        // All that shows the word is told as changed, and only what stays as staying.
        let b = try Bench.trip()
        b.ok(["op": "add_title", "title": "glitch title", "texts": ["ERROR", "Try again"], "at": 0])
        let r = b.ok(["op": "set", "clip": "title", "text": "FIXED"])
        #expect(r.warnings.filter { $0.contains("as before") } == ["The new words are those of the main line. c4 “Try again” stays as before; name c4 to change it."] && r.message.contains("c1") && r.message.contains("c3"), "\(r.all)")
    }

    /// add_title takes its words in “texts”, so set does for a title that is there.
    @Test func newWordsForEachLine() throws {
        for (design, more) in [("clean line", [:]), ("two boxes", ["lane": 3])] as [(String, JSON)] {
            let b = try Bench.trip()
            b.ok(both(["op": "add_title", "title": .string(design), "texts": ["Ada", "Poet"], "at": 0], more))
            let name = try #require(b.c.clips.first { $0.says == "Ada" }).id, role = try #require(b.c.clips.first { $0.says == "Poet" }).id, box = try #require(b.c.clips.first { $0.kind == .shape }).id
            b.ok(["op": "set", "clip": .string(box), "texts": ["Ben", "Chef"]])
            #expect(b.k(name).says == "Ben" && b.k(role).says == "Chef", "\(design)")
            b.ok(["op": "set", "clip": "title", "texts": ["Cy", "Cook"], "enabled": false])
            #expect(b.k(name).says == "Cy" && b.k(role).says == "Cook" && !b.k(role).enabled, "\(design)")
            // One of them is for the clip that is named, and three have no place.
            b.ok(["op": "set", "clip": .string(role), "texts": ["Baker"]])
            #expect(b.k(name).says == "Cy" && b.k(role).says == "Baker", "\(design)")
            b.no(["op": "set", "clip": .string(box), "texts": ["Di", "Judge", "Rome"]], "like set {\"clip\": \"\(name)\", \"text\": \"Di\"}.")
        }
        // By the names that the design has for them. (A clip has a name as well, but nobody sees that one.)
        let l = try Bench.trip()
        l.ok(["op": "add_title", "title": "Lower Third", "texts": ["Ada", "Poet"], "at": 0])
        let line = try #require(l.c.clips.first { $0.kind == .shape }).id, name = try #require(l.c.clips.first { $0.says == "Ada" }).id, role = try #require(l.c.clips.first { $0.says == "Poet" }).id
        #expect(l.ok(["op": "set", "clip": .string(name), "name": "Ben"]).warnings.contains("“name” was read as the words of \(name), the line “Name” of this title.") && l.k(name).says == "Ben" && l.k(name).name == "Name")
        for (said, now) in [(["name": "Cy", "role": "Cook"], ["Cy", "Cook"]), (["title": "Di", "subtitle": "Judge"], ["Di", "Judge"]), (["name": "Eve", "tagline": "Pilot"], ["Eve", "Pilot"])] as [(JSON, [String])] {
            for k in [line, role, "title"] {
                l.ok(["op": "set", "clip": .string(k), "set": said])
                #expect([l.k(name).says, l.k(role).says] == now, "\(k) \(said.string())")
                l.ok(["op": "undo"])
            }
        }
        // A text that stands alone has them as its lines.
        let b = try Bench.colors()
        b.ok(["op": "set", "clip": "c6", "texts": ["Milk", "Eggs"]])
        #expect(b.k("c6").prop("text").value.text == "Milk\nEggs")
    }

    // MARK: Adding

    @Test func titlesGetAPlaceAtOnce() throws {
        let b = try Bench.trip(width: 1080, height: 1920)
        func made(_ more: JSON) throws -> (ids: [ID], box: Titles.Box, r: CommandResult) {
            let r = b.ok(both(["op": "add_title", "title": "solid bar", "texts": ["Ada", "Poet"], "at": .number(b.c.duration)], more)), ids = r.data["clips"]?.strings ?? []
            return (ids, try box(ids, b), r)
        }
        let usual = try made([:]), top = try made(["position": "top"]), free = try made(["x": 0, "y": -300]), big = try made(["scale": 150])
        #expect(near(top.box.min.y, -960 + 192, 3) && near(top.box.min.x, -top.box.max.x, 3) && top.r.warnings.allSatisfy { $0.contains("says the same") }, "\(top)")
        #expect(near((free.box.min.y + free.box.max.y) / 2, -300, 3) && near(free.box.min.x, -free.box.max.x, 3))
        #expect(near(big.box.min.x, usual.box.min.x) && near(big.box.max.x - big.box.min.x, (usual.box.max.x - usual.box.min.x) * 1.5, 3))
        // It is spoken of by what it says.
        #expect(usual.r.data["clip"]?.text == usual.ids.first { b.k($0).prop("text").value.text == "Ada" } && usual.r.message.contains("all of it"))
        // “Place” is a line of this one.
        let l = b.ok(["op": "add_title", "title": "location", "place": "Paris", "region": "France", "at": 20]).data["clips"]?.strings ?? []
        #expect(Set(l.map { b.k($0) }.filter { $0.kind == .text }.map { $0.prop("text").value.text }) == ["Paris", "France"])
    }

    @Test func linesInOneText() throws {
        let b = try Bench.trip()
        func says(_ t: String, _ design: String) -> [String] {
            (b.ok(["op": "add_title", "title": .string(design), "texts": .string(t), "at": .number(b.c.duration)]).data["clips"]?.strings ?? []).map { b.k($0) }.filter { $0.kind == .text }.map { $0.prop("text").value.text }.sorted()
        }
        #expect(says("Ada Lovelace | Mathematician", "clean line") == ["Ada Lovelace", "Mathematician"])
        #expect(says("Ada Lovelace, Mathematician", "clean line") == ["Ada Lovelace", "Mathematician"])
        #expect(says("Ada Lovelace\\nMathematician", "clean line") == ["Ada Lovelace", "Mathematician"])
        // A comma in a sentence is a comma.
        #expect(says("Well, hello", "clean title") == ["Well, hello"])
        // Some write a new line for a web page, and letters as codes.
        #expect(says("Ada<br>Mathematician", "clean line") == ["Ada", "Mathematician"] && says(#"J\u00fcrgen | K\u00f6ln"#, "clean line") == ["Jürgen", "Köln"])
        let t = b.ok(["op": "add_text", "text": .string(#"Gr\u00fc\u00dfe<br />\"Wir\"\n\ud83d\ude00"#), "at": 0, "name": .string(#"Stra\u00dfe"#)]).clip
        #expect(b.k(t).prop("text").value.text == "Grüße\n\"Wir\"\n😀" && b.k(t).name == "Straße")
        b.ok(["op": "set", "clip": .string(t), "set": ["text": "1 < 2<BR/>a \\ b"]])
        #expect(b.k(t).prop("text").value.text == "1 < 2\na \\ b")
    }

    /// The words of a title are changed in all the ways in which add_title takes them.
    @Test func setTakesTheLinesAsAddTitleDoes() throws {
        let b = try Bench.trip()
        let made = b.ok(["op": "add_title", "title": "Lower Third", "texts": ["Ada", "Editor"]]).data["clips"]?.strings ?? []
        func says() -> [String] { made.map { b.k($0) }.filter { $0.kind == .text }.map(\.says) }
        for (n, more) in ([["texts": ["name": "Ben 0", "role": "Cook"]], ["texts": "Ben 1 | Cook"], ["texts": "Ben 2\nCook"], ["texts": ["Ben 3", "Cook"]], ["texts": [["name": "Ben 4"], ["role": "Cook"]]], ["texts": [["text": "Ben 5"], ["text": "Cook"]]], ["name": "Ben 6", "title": "Cook"], ["name": "Ben 7", "role": "Cook"]] as [JSON]).enumerated() {
            let r = b.ok(.object((more.object ?? [:]).merging(["op": "set", "clip": "title"]) { a, _ in a }))
            #expect(says() == ["Ben \(n)", "Cook"], "\(more.string()): \(r.all)")
            b.ok(["op": "undo"])
        }
        b.ok(["op": "set", "clip": "title", "texts": "Grace"])
        #expect(says() == ["Grace", "Editor"])
    }

    @Test func textsKeepOffEachOther() throws {
        let b = try Bench.trip(width: 1920, height: 1080)
        func text(_ t: String, _ more: JSON = [:]) -> (id: ID, r: CommandResult) { let r = b.ok(both(["op": "add_text", "text": .string(t), "at": 0], more)); return (r.data["clip"]?.text ?? "", r) }
        let a = text("A headline"), s = text("What it is about", ["size": 40]), third = text("And more", ["size": 40])
        let boxes = try [a, s, third].map { try box([$0.id], b) }
        #expect(a.r.warnings.isEmpty && s.r.warnings.contains { $0.contains("below") && $0.contains("“position”") }, "\(s.r)")
        #expect(boxes[1].min.y > boxes[0].max.y && boxes[2].min.y > boxes[1].max.y && boxes[1].min.y - boxes[0].max.y < 60, "\(boxes)")
        // Whoever says where gets it there, with a word about it. And at another time nothing is in the way.
        let here = text("Right here", ["position": "center"]), later = text("Later", ["at": 10])
        #expect(b.k(here.id).prop("position").value.point == .zero && here.r.warnings.contains { $0.contains("lies over") }, "\(here.r)")
        #expect(b.k(later.id).prop("position").value.point == .zero && later.r.warnings.isEmpty)
        // At the bottom there is no room below.
        let low = text("Down", ["at": 20, "position": "bottom"]), r = b.ok(["op": "add_captions", "captions": [["start": 20, "end": 21, "text": "First"], ["start": 21, "end": 22, "text": "Second"], ["start": 40, "end": 41, "text": "Third"]]])
        let caps = (r.data["clips"]?.strings ?? []).map { b.k($0).prop("position").value.point.y }, floor = try box([low.id], b)
        #expect(caps.count == 3 && caps[0] == caps[1] && caps[0] < caps[2] && caps[0] < floor.min.y && r.warnings.contains { $0.contains("2 captions") && $0.contains("above") }, "\(caps) \(r)")
        let style = b.ok(["op": "add_title", "title": "karaoke", "texts": ["Sing with me"], "at": 40]), ids = style.data["clips"]?.strings ?? []
        let button = try box(ids, b), under = try box([r.data["clips"]?.strings?.last ?? ""], b)
        #expect(button.max.y < under.min.y + 1 && style.warnings.contains { $0.contains("above") }, "\(style)")
        #expect(b.ok(["op": "check"]).data["problems"]?.array?.contains { "\($0)".contains("lies over") && !"\($0)".contains("Right here") } != true)
    }

    /// A picture that fills the frame hides what is under it.
    @Test func hiddenTextIsNotInTheWay() throws {
        let b = try Bench.trip()
        b.ok(["op": "add_text", "text": "Under it", "duration": 4])
        b.ok(["op": "add_solid", "color": "black", "at": 0, "duration": 4, "lane": 2])
        let r = b.ok(["op": "add_text", "text": "Over it", "at": 0, "duration": 4])
        #expect(b.k(r.data["clip"]?.text ?? "").prop("position").value.point == .zero && r.warnings.isEmpty, "\(r)")
        b.ok(["op": "set", "clip": "c2", "opacity": 40])
        #expect(b.ok(["op": "add_text", "text": "Third", "at": 0, "duration": 4]).warnings.contains { $0.contains("below") })
    }

    // MARK: Time

    /// Longer or shorter afterwards is the same as made so long at once, for all designs, also when they were moved and made smaller before.
    @Test(arguments: [1.7, 9.0]) func everyDesignKeepsItsTiming(_ long: Double) throws {
        for t in try designs() {
            var p = Project(id: "p", name: "P", width: 1920, height: 1080, fps: 30)
            let texts = t.fields.map(\.example), call = try Call(try #require(Op.find("trim")), ["project": "trip", "clip": "c1"], engine: Bench().engine, who: "x")
            let ids = try Adding.build(t, texts, start: 1, duration: t.duration, color: nil, lane: nil, p.main, in: &p), n = try Adding.build(t, texts, start: 20, duration: long, color: nil, lane: nil, p.main, in: &p)
            for list in [ids, n] {
                Titles.grow(list.compactMap(p.mainComp.clip), 0.6, from: (Vec2(-500, -100), Vec2(500, 100)), p.mainComp, in: &p)
                Titles.shift(list.compactMap(p.mainComp.clip), Vec2(30, -200), p.main, in: &p)
            }
            try Setter(call: call, comp: p.main).apply([("duration", .number(long))], to: ids, in: &p)
            let c = p.mainComp
            for (a, z) in zip(ids, n) {
                guard let a = c.clip(a), let z = c.clip(z) else { Issue.record("\(t.name): a clip is gone"); continue }
                #expect(near(a.start - 1, z.start - 20, 0.04) && near(a.duration, z.duration, 0.04), "\(t.name), \(a.name): \(a.start - 1)+\(a.duration), not \(z.start - 20)+\(z.duration)")
                for id in Set(a.props.keys).union(z.props.keys) {
                    let q = a.prop(id), w = z.prop(id)
                    #expect(q.keys.count == w.keys.count, "\(t.name), \(a.name).\(id)")
                    for (x, y) in zip(q.keys, w.keys) { #expect(near(x.t, y.t, 0.02) && zip(x.v.components ?? [], y.v.components ?? []).allSatisfy { near($0, $1, 0.05) }, "\(t.name), \(a.name).\(id): \(x.t) \(x.v), not \(y.t) \(y.v)") }
                }
            }
        }
    }

    /// In a frame of another shape a title is as if it had been made there, for all designs, and a corner stays a corner.
    @Test(arguments: [Vec2(1080, 1920), Vec2(1080, 1080), Vec2(3840, 2160)]) func everyDesignFitsAnotherFrame(_ size: Vec2) throws {
        for t in try designs() {
            var p = Project(id: "p", name: "P", width: 1920, height: 1080, fps: 30), fresh = Project(id: "p", name: "P", width: Int(size.x), height: Int(size.y), fps: 30)
            let texts = t.fields.map(\.example), call = try Call(try #require(Op.find("trim")), ["project": "trip", "clip": "c1"], engine: Bench().engine, who: "x")
            let ids = try Adding.build(t, texts, start: 1, duration: t.duration, color: nil, lane: nil, p.main, in: &p), moved = try Adding.build(t, texts, start: 20, duration: t.duration, color: nil, lane: nil, p.main, in: &p)
            // (The lines that a text was broken into are kept, as if somebody had typed them.)
            let lines = try #require(TitleUse.find(ids[0], in: p.mainComp), "\(t.name)").texts.map { $0 ?? "" }
            let n = try Adding.build(t, lines, start: 1, duration: t.duration, color: nil, lane: nil, fresh.main, in: &fresh)
            try Setter(call: call, comp: p.main).apply([("scale", 50), ("position", "top left")], to: moved, in: &p)
            Reframe.change(p.main, Int(size.x), Int(size.y), in: &p)
            let c = p.mainComp, here = ids.compactMap(c.clip), there = n.compactMap(fresh.mainComp.clip)
            #expect(here.count == ids.count && here.map { "\($0.name) \($0.says)" } == there.map { "\($0.name) \($0.says)" }, "\(t.name), \(ids), \(n)")
            for (a, z) in zip(here, there) {
                for id in Set(a.props.keys).union(z.props.keys) where id != "text" {
                    let q = a.prop(id), w = z.prop(id), x = q.keys.isEmpty ? [q.value] : q.keys.map(\.v), y = w.keys.isEmpty ? [w.value] : w.keys.map(\.v)
                    #expect(x.count == y.count && zip(x, y).allSatisfy { a, b in a == b || zip(a.components ?? [.nan], b.components ?? [.nan]).allSatisfy { near($0, $1, 0.02 + abs($1) * 0.002) } }, "\(t.name), \(a.name).\(id): \(x), not \(y)")
                }
            }
            guard let b = Titles.box(moved.compactMap(c.clip), p, c), let was = Titles.box(here, p, c), was.max.x - was.min.x < size.x * 0.9 else { continue }
            #expect(near(b.min.x, size.x * -0.44, size.x * 0.012) && near(b.min.y, size.y * -0.42, size.y * 0.012), "\(t.name): \(b)")
        }
    }

    @Test func anotherFormatKeepsCornersAndLines() throws {
        let b = try Bench.trip(width: 1920, height: 1080)
        b.ok(["op": "add_text", "text": "In the corner", "at": 0, "position": "top right"])
        b.ok(["op": "add_text", "text": "This is a very long line of text that has to break", "at": 5, "duration": 3, "size": 66])
        b.ok(["op": "add_text", "text": "Really wide", "at": 10, "duration": 3, "size": 230])
        b.ok(["op": "add_captions", "captions": [["start": 1, "end": 2, "text": "What is said"]]])
        b.ok(["op": "add_title", "title": "clean line", "texts": ["Ada Lovelace", "Mathematician"], "at": 5, "duration": 3])
        b.ok(["op": "set", "clip": "titles, c1", "opacity": 90])
        let old = b.c
        b.ok(["op": "update_project", "format": "vertical"])
        let corner = try box(["c1"], b), long = try box(["c2"], b), wide = try box(["c3"], b)
        #expect(near(corner.max.x, 540 - 65, 3) && near(corner.min.y, -960 + 154, 3), "\(corner)")
        #expect(long.max.x - long.min.x <= 1080 * 0.88 && wide.max.x - wide.min.x <= 1080 * 0.88 && long.max.y - long.min.y > 110 && wide.max.y - wide.min.y < 230, "\(long) \(wide)")
        #expect(b.k("c4").prop("position").value.point == Structure.place(Vec2(1080, 1920)))
        // What is in the middle stays exactly there.
        #expect(b.k("c2").prop("position").value.point == .zero && b.k("c3").prop("position").value.point == .zero)
        // There and back again everything is where it was. (A text that had to break keeps its lines.)
        b.ok(["op": "update_project", "format": "landscape"])
        for k in old.clips where k.kind == .text && !["c2", "c3"].contains(k.id) || k.kind == .shape {
            let a = k.prop("position"), z = b.k(k.id).prop("position"), x = a.keys.first?.v.point ?? a.value.point, y = z.keys.first?.v.point ?? z.value.point
            #expect((x - y).length < 2, "\(k.label): \(x) \(y)")
        }
    }

    @Test func movementsStayAtTheirEdges() throws {
        let b = try Bench.trip()
        func times(_ id: ID, _ prop: String = "opacity") -> [Double] { b.k(id).prop(prop).keys.map { ($0.t * 100).rounded() / 100 } }
        b.ok(["op": "add_text", "text": "Hello", "duration": 4, "motion": "fade in, fade out"])
        let usual = times("c1")
        #expect(usual.count == 4 && usual[0] == 0 && usual[3] == 4, "\(usual)")
        let r = b.ok(["op": "trim", "clip": "c1", "duration": 10])
        #expect(times("c1") == [usual[0], usual[1], usual[2] + 6, usual[3] + 6] && r.message.contains("goes along"), "\(times("c1")) \(r)")
        // In the middle it can be read.
        #expect(Evaluator(project: b.p, comp: b.c).value(b.k("c1"), "opacity", at: 6).number == 100)
        b.ok(["op": "set", "clip": "c1", "duration": 4])
        #expect(times("c1") == usual)
        // Too short for both: they get quicker, and none passes another one.
        b.ok(["op": "trim", "clip": "c1", "duration": 0.5])
        #expect(times("c1").first == 0 && times("c1").last == 0.5 && times("c1") == times("c1").sorted(), "\(times("c1"))")
        b.ok(["op": "undo"])
        // From the start: it still fades in at its start.
        b.ok(["op": "trim", "clip": "c1", "start": 2])
        #expect(times("c1") == [0, usual[1], usual[2] - 2, 2], "\(times("c1"))")
        // What happens in the middle stays at its moment, and what lasts all the time goes on to do so.
        b.ok(["op": "add_text", "text": "Jump", "at": 10, "duration": 4])
        b.ok(["op": "animate", "clip": "c2", "property": "rotation", "from": 0, "to": 20, "start": 1, "end": 1.5])
        b.ok(["op": "animate", "clip": "c2", "property": "scale", "from": 100, "to": 120])
        b.ok(["op": "set", "clip": "c2", "duration": 8])
        #expect(times("c2", "rotation") == [1, 1.5] && times("c2", "scale") == [0, 8], "\(times("c2", "rotation")) \(times("c2", "scale"))")
    }

    /// A single fade belongs to the end it is at. What follows something in the picture stays with the picture.
    @Test func oneMovementAtOneEnd() throws {
        let b = try Bench.trip()
        func times(_ id: ID, _ prop: String) -> [Double] { b.k(id).prop(prop).keys.map { ($0.t * 100).rounded() / 100 } }
        b.ok(["op": "add_solid", "color": "navy", "duration": 10])
        b.ok(["op": "animate", "clip": "c1", "property": "opacity", "from": 100, "to": 0, "start": 9, "end": 10])
        b.ok(["op": "animate", "clip": "c1", "property": "scale", "from": 0, "to": 100, "start": 0, "end": 1])
        b.ok(["op": "animate", "clip": "c1", "property": "rotation", "from": 0, "to": 20, "start": 4, "end": 5])
        b.ok(["op": "animate", "clip": "c1", "property": "position", "keyframes": .array((0...8).map { ["time": .number(Double($0) / 2), "value": .array([.number(Double($0) * 9), 0])] })])
        let path = times("c1", "position")
        #expect(b.ok(["op": "trim", "clip": "c1", "duration": 6]).message.contains("goes along"))
        #expect(times("c1", "opacity") == [5, 6] && times("c1", "scale") == [0, 1] && times("c1", "rotation") == [4, 5] && times("c1", "position") == path)
        b.ok(["op": "trim", "clip": "c1", "start": 2])
        #expect(times("c1", "opacity") == [3, 4] && times("c1", "scale") == [0, 1] && times("c1", "rotation") == [2, 3] && times("c1", "position") == path.map { $0 - 2 })
        b.ok(["op": "trim", "clip": "c1", "duration": 0.5])
        #expect(times("c1", "opacity") == [0, 0.5] && times("c1", "scale") == [0, 0.5])
    }

    @Test func titlesThatAreTooShort() throws {
        let b = try bench()
        #expect(b.no(["op": "trim", "clip": "c1", "duration": 0]).message.contains("0"))
        b.ok(["op": "trim", "clip": "c3", "duration": 0.4])
        #expect(b.c.clips.allSatisfy { $0.duration > 0 && $0.start >= 1 || $0.id == "c5" })
        // Longer than there is room on its lanes: all of it goes up.
        b.ok(["op": "undo"])
        b.ok(["op": "add_text", "text": "Next", "at": 6, "lane": 2, "position": "top"])
        let r = b.ok(["op": "trim", "clip": "c1", "end": 8])
        #expect(["c1", "c2", "c3", "c4"].map { b.k($0).lane } == [3, 4, 5, 6] && r.warnings.contains { $0.contains("went up") }, "\(r)")
        // A start moves all of it, a start and an end give it both.
        b.ok(["op": "trim", "clip": "c1", "start": 2, "end": 5])
        #expect(b.k("c1").start == 2 && near(b.k("c1").end, 5, 0.001) && b.k("c3").start > 2)
    }

    // MARK: Reading

    @Test func anOutlineShowsTitlesAsOneLine() throws {
        let b = try bench(), text = b.ok(["op": "read_project"]).message, lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let line = try #require(lines.first { $0.hasPrefix("title c1–c4 ") }, "\(text)")
        #expect(line.contains("c3 text “Ada Lovelace”, c4 text “Mathematician”") && line.contains("c2 shape “Window”") && line.contains("lanes 1 to 4"), "\(line)")
        #expect(!lines.contains("lane 2:") && !lines.contains("lane 4:"), "\(text)")
        #expect(b.ok(["op": "read_project", "detail": "full"]).message.contains("lane 4:"))
        // And that line, or the first word of it, is a way to say which clips.
        for w in [line, "title c1–c4", "c1–c4", "c1-c4", "c4 to c1"] {
            b.ok(["op": "set", "clip": .string(w), "opacity": .number(Double.random(in: 1...99))])
            #expect(b.k("c1").prop("opacity") == b.k("c4").prop("opacity") && b.k("c5").props["opacity"] == nil, "\(w)")
        }
    }

    /// Where the words are counts, not how wide the block is that they may fill.
    @Test func wideBlocksOfText() throws {
        let b = try Bench.trip(width: 1920, height: 1080)
        b.ok(["op": "add_text", "text": "Short", "wrap": 1400, "align": "left"])
        for (spot, x) in [("top left", -960 + 1920 * 0.06), ("left", -960 + 1920 * 0.06)] {
            b.ok(["op": "set", "clip": "c1", "position": .string(spot)])
            let r = try box(["c1"], b)
            #expect(near(r.min.x, x, 3), "\(spot): \(r)")
        }
        b.ok(["op": "set", "clip": "c1", "position": "bottom right"])
        let r = try box(["c1"], b)
        #expect(near(r.max.x, 960 - 1920 * 0.06, 3), "\(r)")
    }

    /// Every design takes a color, also those that have none of their own: then the words get it.
    @Test func anyTitleInAnyColor() throws {
        for t in PresetRegistry.shared.titles {
            let b = try Bench.trip(width: 1920, height: 1080), r = b.ok(["op": "add_title", "title": .string(t.name), "texts": .array(t.fields.map { _ in "Words" }), "at": 0, "duration": 4, "color": "#D01020"])
            let red = RGBA("#D01020"), clips = try r.clips.map(b.clip)
            #expect(clips.contains { k in k.props.values.contains { $0.value == red.map(Value.color) } || k.effects.contains { $0.params.values.contains { $0.value == red.map(Value.color) } } }, "\(t.name)")
        }
    }

    /// One that would stick out of the frame is only as large as fits.
    @Test func titlesDontGrowOutOfTheFrame() throws {
        let b = try Bench.trip(width: 1920, height: 1080)
        let r = b.ok(["op": "add_title", "title": "Clean Title", "texts": ["A long line of words that is wide"], "at": 0, "scale": 900]), size = try box(r.clips, b)
        #expect(r.warnings.contains { $0.contains("as large as fits") } && size.max.x - size.min.x <= 1921 && size.max.x - size.min.x > 1700, "\(size)")
        #expect(b.ok(["op": "add_title", "title": "Clean Title", "texts": ["Hi"], "at": 5, "scale": 130]).warnings.isEmpty)
        // And then nothing says that it sticks out.
        let v = try Bench.trip(width: 1080, height: 1920)
        v.ok(["op": "add_title", "title": "Clean Title", "texts": ["MORNING AT THE COAST"], "at": 0, "scale": 118])
        #expect(!v.ok(["op": "read_project"]).all.contains("sticks out"))
    }
}

extension Bench {
    /// What isn't there shows by having nothing of what is asked for.
    func k(_ id: ID) -> Clip { c.clip(id) ?? Clip(id: "?", kind: .null, name: "no \(id)") }
    var p: Project { (try? project) ?? Project(id: "?", name: "?") }
    var c: Comp { p.mainComp }
}

private func both(_ a: JSON, _ more: JSON) -> JSON { .object((a.object ?? [:]).merging(more.object ?? [:]) { _, b in b }) }
