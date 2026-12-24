@testable import EditCore
import Foundation
import Testing

/// What belongs together stays together, whatever is done to the timeline: titles and their pictures, pictures and their sound, mattes,
/// copies, what lies in front of what. (`InvariantTests` tries the same with random edits.)
@Suite struct TogetherTests {
    /// Three 4-second clips from a 20-second video on the main lane, and a title over the second one.
    func project(magnetic: Bool = true) -> Project { TimelineTests().project(magnetic: magnetic) }
    func starts(_ p: Project) -> [String: Double] { TimelineTests().starts(p) }
    func lanes(_ p: Project) -> [String: Int] { Dictionary(uniqueKeysWithValues: p.comps[0].clips.map { ($0.id, $0.lane) }) }

    /// The same with the sound of the second clip on a lane of its own, linked to it.
    func detached(magnetic: Bool = true) -> Project {
        var p = project(magnetic: magnetic)
        p.comps[0].clips[1].link = "l1"
        var a = Clip(id: "a2", kind: .audio, lane: -1, start: 4, duration: 4)
        a.media = "m1"; a.sourceIn = 5; a.link = "l1"
        p.comps[0].clips.append(a)
        return p
    }
    /// How far apart the second clip and its sound are in the source.
    func off(_ p: Project) -> Double {
        guard let v = p.comps[0].clip("c2"), let s = p.comps[0].clip("a2") else { return .infinity }
        let t = max(v.start, s.start)
        return abs(v.sourceTime(at: t - v.start) - s.sourceTime(at: t - s.start))
    }

    // MARK: Over the main lane

    @Test func titlesFollowTheirPicture() {
        // Moved by less than it takes to get anywhere, everything stays. Moved past two others, only what lay over it goes along.
        var p = project()
        Timeline.move(["c2"], by: 0.5, lanes: 0, comp: "main", in: &p)
        #expect(starts(p) == ["c1": 0, "c2": 4, "c3": 8, "t1": 5])
        p.comps[0].clips.append(Clip(id: "tA", kind: .text, lane: 1, start: 1, duration: 1))
        Timeline.move(["c1"], by: 5, lanes: 0, comp: "main", in: &p)
        #expect(starts(p) == ["c1": 4, "c2": 0, "c3": 8, "t1": 1, "tA": 5])
        // When the start of its picture is trimmed, or its speed changes, a title stays with its moment.
        p = project(); p.comps[0].clips[3].start = 6.5
        Timeline.trim("c2", atStart: true, to: 6, comp: "main", in: &p)
        #expect(starts(p)["t1"] == 4.5)
        p = project(); p.comps[0].clips[3].start = 7
        Timeline.setSpeed("c2", 2, comp: "main", in: &p)
        #expect(starts(p)["t1"] == 5.5)
    }

    /// Words that begin a moment before a picture belong to it, when they lie over it for the most part.
    @Test func wordsBelongToWhatTheyMostlyLieOver() throws {
        /// Three pictures of four seconds, and words from `a` to `z`.
        func film(_ a: Double, _ z: Double) -> Project { var p = project(); p.comps[0].clips[3].start = a; p.comps[0].clips[3].duration = z - a; return p }
        var p = film(7.5, 10.5)
        Timeline.remove(["c2"], comp: "main", in: &p)
        #expect(starts(p) == ["c1": 0, "c3": 4, "t1": 3.5])
        p = film(7.5, 10.5)
        Timeline.move(["c3"], by: -8, lanes: 0, comp: "main", in: &p)
        #expect(starts(p) == ["c3": 0, "c1": 4, "c2": 8, "t1": 0])
        p = film(7.5, 10.5)
        Timeline.place(Clip(id: "n", kind: .solid, start: 8, duration: 2), .insert, in: &p.comps[0])
        #expect(starts(p) == ["c1": 0, "c2": 4, "n": 8, "c3": 10, "t1": 9.5])
        // Those that lie over both for as long, begin long before, or open the video stay with what they begin over. So do pictures.
        for (a, z) in [(7.0, 9), (5.5, 11.5)] {
            p = film(a, z)
            Timeline.remove(["c2"], comp: "main", in: &p)
            #expect(starts(p)["t1"] == a)
        }
        p = film(0, 3); p.comps[0].clips[0].duration = 1; Timeline.pack(&p.comps[0])
        Timeline.move(["c2"], by: 5, lanes: 0, comp: "main", in: &p)
        #expect(starts(p) == ["c1": 0, "c3": 1, "c2": 5, "t1": 0])
        p = film(7.5, 10.5); p.comps[0].clips[3].kind = .solid
        Timeline.remove(["c2"], comp: "main", in: &p)
        #expect(starts(p)["t1"] == 7.5)
        // Where a picture is held, words that began before that moment stay with it, and those of the next one go along with that.
        p = film(5, 7.9)
        _ = try #require(Timeline.freeze("c2", at: 5.3, for: 1, comp: "main", in: &p))
        #expect(starts(p)["t1"] == 5 && starts(p)["c3"] == 9)
        p = film(7.5, 10.5)
        _ = try #require(Timeline.freeze("c2", at: 7.7, for: 1, comp: "main", in: &p))
        #expect(starts(p)["t1"] == 8.5 && starts(p)["c3"] == 9)
    }

    /// A title of several clips makes room as a whole, whichever of its lanes something is put on, by as much as the one that has to go furthest.
    @Test func aTitleIsPushedAsAWhole() {
        func film(_ list: [(ID, Int, Double, Double)]) -> Project {
            var p = project()
            p.comps[0].clips[3] = Clip(id: "t1", kind: .solid, lane: 1, start: 0, duration: 1)
            p.comps[0].clips += list.map { var k = Clip(id: $0.0, kind: .text, lane: $0.1, start: $0.2, duration: $0.3); k.link = "l1"; return k }
            return p
        }
        let title: [(ID, Int, Double, Double)] = [("a", 1, 5, 3), ("b", 2, 5.2, 2.6), ("d", 3, 5.4, 1)]
        for lane in 1...3 {
            var p = film(title)
            Timeline.place(Clip(id: "n", kind: .solid, lane: lane, start: 4.5, duration: 2), .insert, in: &p.comps[0])
            #expect(starts(p).filter { !$0.key.hasPrefix("c") } == ["t1": 0, "n": 4.5, "a": 7, "b": 7.2, "d": 7.4], "lane \(lane)")
            // And closes up as one, but not to before the start.
            Timeline.remove(["n"], ripple: true, comp: "main", in: &p)
            #expect(starts(p).filter { !$0.key.hasPrefix("c") } == ["t1": 0, "a": 5, "b": 5.2, "d": 5.4], "lane \(lane)")
        }
        // Words one after the other are one title, too: what goes in between them doesn't tear it apart.
        var p = film([("a", 1, 5, 1), ("b", 1, 6, 1), ("d", 2, 6, 1)])
        Timeline.place(Clip(id: "n", kind: .solid, lane: 1, start: 6, duration: 2), .insert, in: &p.comps[0])
        #expect(starts(p).filter { !$0.key.hasPrefix("c") } == ["t1": 0, "n": 6, "a": 5, "b": 6, "d": 6] && Invariants.faults(p) == [])
    }

    /// Below the main lane what lies in front stays in front as well, when something is in the way of only a part of it.
    @Test func theOrderStaysBelowTheMainLane() {
        for way in ["remove", "move"] {
            var p = project()
            p.comps[0].clips[3] = Clip(id: "x1", kind: .solid, lane: -1, start: 1, duration: 0.5)
            p.comps[0].clips += [("x2", -2, 1, 0.5), ("d", -1, 5, 3), ("b", -2, 6, 1), ("a", -3, 6, 1)].map { (id: ID, lane: Int, start: Double, long: Double) in
                var k = Clip(id: id, kind: id == "x2" ? .solid : .text, lane: lane, start: start, duration: long)
                if id != "x2" { k.link = "l1" }
                return k
            }
            if way == "remove" { Timeline.remove(["c1"], comp: "main", in: &p) } else { Timeline.move(["d", "b", "a"], by: -4, lanes: 0, comp: "main", in: &p) }
            let lanes = ["x1", "d", "b", "a"].map { p.comps[0].clip($0)?.lane ?? 0 }
            #expect(lanes == lanes.sorted(by: >) && Set(lanes).count == 4 && lanes[0] == -1 && starts(p)["d"] == 1 && Invariants.faults(p) == [], "\(way): \(lanes)")
        }
    }

    @Test func clipsGoToTheVeryFront() {
        var p = project()
        Timeline.move(["c2"], by: -4, lanes: 0, comp: "main", in: &p)
        #expect(starts(p)["c2"] == 0 && starts(p)["c1"] == 4)
        p = project()
        Timeline.move(["c3"], by: -8, lanes: 0, comp: "main", in: &p)
        #expect(starts(p)["c3"] == 0 && starts(p)["c1"] == 4 && starts(p)["c2"] == 8)
    }

    /// End titles over nothing keep their distance to the end of the film.
    @Test func whatComesAfterTheEndStaysThere() {
        var p = project()
        p.comps[0].clips.append(Clip(id: "end", kind: .text, lane: 1, start: 13, duration: 2))
        for _ in 0..<3 { Timeline.move(["c1"], by: 20, lanes: 0, comp: "main", in: &p); Timeline.move(["c1"], by: -20, lanes: 0, comp: "main", in: &p) }
        #expect(starts(p)["end"] == 13)
        Timeline.remove(["c1"], comp: "main", in: &p)
        #expect(starts(p)["end"] == 9)
        Timeline.trim("c3", atStart: false, to: 6, comp: "main", in: &p)
        #expect(starts(p)["end"] == 7)
    }

    @Test func twoInARowStayInOrder() {
        var p = project(), more: [Clip] = []
        for i in 0..<2 { more.append(Clip(id: "n\(i)", kind: .solid, lane: 1, start: 12 + Double(i), duration: 1)) }
        p.comps[0].clips += more
        Timeline.move(["n0", "n1"], by: -5, lanes: -1, comp: "main", in: &p)
        let row = Timeline.lane(0, of: p.comps[0]).map(\.id)
        #expect(row == ["c1", "c2", "n0", "n1", "c3"])
    }

    /// Closing up brings clips together that weren't, also when the magnet is switched on.
    @Test func closingUpLaysNothingOverEachOther() {
        func apart(_ p: Project, _ x: ID, _ y: ID) -> Bool {
            guard let a = p.comps[0].clip(x), let b = p.comps[0].clip(y) else { return false }
            return a.lane != b.lane || a.end <= b.start + 1e-6 || b.end <= a.start + 1e-6
        }
        var p = project()
        p.comps[0].clips.append(Clip(id: "t2", kind: .text, lane: 1, start: 9, duration: 1))
        Timeline.remove(["c2"], comp: "main", in: &p)
        #expect(apart(p, "t1", "t2"))
        p = project()
        p.comps[0].clips.append(Clip(id: "tA", kind: .text, lane: 1, start: 3, duration: 0.8))
        Timeline.trim("c1", atStart: false, to: 2, comp: "main", in: &p)
        #expect(apart(p, "t1", "tA"))
        p = project(magnetic: false)
        p.comps[0].clips = [Clip(id: "c1", kind: .solid, start: 0, duration: 4), Clip(id: "c2", kind: .solid, start: 6, duration: 4),
                            Clip(id: "t1", kind: .text, lane: 1, start: 4.5, duration: 1), Clip(id: "t2", kind: .text, lane: 1, start: 6.5, duration: 1)]
        p.comps[0].magnetic = true
        Timeline.pack(&p.comps[0])
        #expect(apart(p, "t1", "t2") && starts(p)["c2"] == 4)
    }

    // MARK: In front and behind

    /// A plate has to go to another lane: the title in front of it goes along.
    @Test func whatLiesInFrontStaysInFront() {
        var p = project()
        p.comps[0].clips += [Clip(id: "plate", kind: .solid, lane: 1, start: 9, duration: 2), Clip(id: "words", kind: .text, lane: 2, start: 9, duration: 2)]
        for by in [-4.0, -3.5] {
            var q = p
            Timeline.move(["plate", "words"], by: by, lanes: 0, comp: "main", in: &q)
            #expect(lanes(q)["plate"] == 2 && lanes(q)["words"] == 3)
        }
        // The same when the main lane closes up under them, and for copies of the two.
        p.comps[0].clips[3].start = 7
        var q = p
        Timeline.trim("c2", atStart: false, to: 7.2, comp: "main", in: &q)
        #expect(lanes(q)["t1"] == 1 && lanes(q)["plate"] == 2 && lanes(q)["words"] == 3)
        q = p
        let new = ["plate", "words"].map { id in var k = p.comps[0].clip(id)!; k.id += "2"; k.start = 8; return k }
        for list in [new, new.reversed()] { var c = p.comps[0]; let put = Timeline.place(list, in: &c); #expect(put.map(\.id) == list.map(\.id) && c.clip("plate2")!.lane < c.clip("words2")!.lane) }
    }

    /// Clips don't vanish into a lane that is hidden or muted, and don't appear out of one.
    @Test func hiddenLanesKeepWhatTheyHave() {
        var p = project()
        p.comps[0].lanes = [2: Lane(name: "Old", hidden: true)]
        p.comps[0].clips.append(Clip(id: "s", kind: .shape, lane: 1, start: 0, duration: 1))
        Timeline.move(["s"], by: 5, lanes: 0, comp: "main", in: &p)
        #expect(lanes(p)["s"] == 3)
        p = project()
        p.comps[0].lanes = [1: Lane(hidden: true)]
        p.comps[0].clips.append(Clip(id: "t2", kind: .text, lane: 1, start: 8.5, duration: 1))
        Timeline.trim("c2", atStart: false, to: 6, comp: "main", in: &p)
        #expect(lanes(p)["t2"] == 2 && p.comps[0].lane(2).hidden)
    }

    // MARK: Linked clips

    @Test func pictureAndSoundStayInStep() {
        for ids in [["c2"], ["c2", "a2"]] as [Set<ID>] {
            var p = detached()
            Timeline.trim(ids, atStart: true, to: 5, comp: "main", in: &p)
            #expect(off(p) < 1e-6 && starts(p)["c2"] == 4)
            Timeline.trim(ids, atStart: true, to: 2.5, comp: "main", in: &p)
            #expect(off(p) < 1e-6 && starts(p)["c2"] == 4)
        }
        for magnetic in [true, false] {
            var p = detached(magnetic: magnetic)
            // The sound starts a little earlier.
            Timeline.trim("a2", atStart: true, to: 3.5, comp: "main", in: &p)
            let both = Timeline.linked(["c2"], in: p.comps[0])
            #expect(both == ["c2", "a2"])
            Timeline.setSpeed(both, 2, comp: "main", in: &p)
            // (On the main lane the picture keeps its place, elsewhere the one that starts first does.)
            #expect(off(p) < 1e-6 && p.comps[0].clip("a2")!.speed == 2 && abs(p.comps[0].clip("a2")!.start - (magnetic ? 3.75 : 3.5)) < 0.02)
            Timeline.setSpeed(both, 0.5, keepLength: true, comp: "main", in: &p)
            #expect(off(p) < 1e-6)
            Timeline.move(both, by: 9, lanes: 0, comp: "main", in: &p)
            #expect(off(p) < 1e-6)
        }
        // Where the two end together they still do, whatever the speed: the sound starts in the middle of the picture here.
        for (magnetic, fps) in [(true, 30), (false, 29.97), (true, 23.976)] {
            var p = detached(magnetic: magnetic)
            p.comps[0].setRate(fps)
            Timeline.trim("a2", atStart: true, to: 4.5, comp: "main", in: &p)
            for s in [2, 0.75, 1.37, 3, 1] {
                Timeline.setSpeed(["c2", "a2"], s, comp: "main", in: &p)
                #expect(abs(p.comps[0].clip("c2")!.end - p.comps[0].clip("a2")!.end) < 1e-6 && off(p) < 1e-6 && Invariants.faults(p) == [], "\(s)× at \(fps)")
            }
        }
        // Closing a gap on one lane takes the other half of the pair along.
        var p = detached(magnetic: false)
        Timeline.remove(["c1"], ripple: true, comp: "main", in: &p)
        #expect(starts(p)["c2"] == 0 && starts(p)["a2"] == 0)
    }

    /// Moved from another lane into the main one, a picture goes to a cut. Its sound goes there with it, not just as far as it was dragged.
    @Test func soundGoesIntoTheMainLaneWithItsPicture() {
        var p = project()
        var v = Clip(id: "v", kind: .video, lane: 2, start: 9.1, duration: 2), a = Clip(id: "a", kind: .audio, lane: -1, start: 9.1, duration: 2)
        v.media = "m1"; a.media = "m1"; v.link = "l1"; a.link = "l1"
        p.comps[0].clips += [v, a]
        for ids in [["v"], ["v", "a"]] as [Set<ID>] {
            var q = p
            Timeline.move(ids, by: -1, lanes: -2, comp: "main", in: &q)
            #expect(starts(q)["v"] == 8 && starts(q)["a"] == 8 && starts(q)["c3"] == 10)
        }
    }

    /// The right halves belong together, and no longer to the left ones.
    @Test func cuttingAPairMakesTwo() {
        var p = detached()
        let new = ["c2", "a2"].compactMap { Timeline.blade($0, at: 6, comp: "main", in: &p) }, c = p.comps[0]
        #expect(new.count == 2 && c.clip("c2")!.link == "l1" && c.clip("a2")!.link == "l1")
        #expect(c.clip(new[0])!.link != nil && c.clip(new[0])!.link != "l1" && c.clip(new[0])!.link == c.clip(new[1])!.link)
        Timeline.move(["c2"], by: 9, lanes: 0, comp: "main", in: &p)
        #expect(starts(p)["a2"] == starts(p)["c2"] && starts(p)[new[1]] == starts(p)[new[0]])
        // A piece of the sound that begins after the cut belongs to the right half, whether something of the sound runs there or not.
        for gap in [false, true] {
            var q = detached()
            guard let late = Timeline.blade("a2", at: 6, comp: "main", in: &q) else { Issue.record("not cut"); continue }
            if gap { Timeline.remove(["a2"], comp: "main", in: &q) }
            let new = Timeline.blade(["c2", "a2"], at: 5, comp: "main", in: &q), c = q.comps[0]
            #expect(new.count == (gap ? 1 : 2) && Set((new + [late]).map { c.clip($0)?.link }).count == 1 && c.clip(late)?.link != "l1" && c.clip("c2")?.link == "l1")
        }
    }

    // MARK: Copies

    @Test func copiesLieAsTheirOriginalsDid() {
        let x = Clip(id: "x", kind: .solid, lane: 0, start: 5, duration: 2), y = Clip(id: "y", kind: .text, lane: 1, start: 5.5, duration: 1)
        for list in [[x, y], [y, x]] {
            var c = project().comps[0]
            let put = Timeline.place(list, in: &c)
            #expect(put.map(\.id) == list.map(\.id) && c.clip("x")!.start == 4 && c.clip("y")!.start == 4.5 && c.clip("c2")!.start == 6)
        }
        // Two pictures with one piece of music go in at one cut, one behind the other.
        var m = Clip(id: "m", kind: .audio, lane: -1, start: 7, duration: 8), c = project().comps[0]
        m.media = "m2"
        let two = [m] + (0..<2).map { Clip(id: "n\($0)", kind: .solid, lane: 0, start: 7 + Double($0) * 4, duration: 4) }
        Timeline.place(two, in: &c)
        #expect(c.clip("n0")!.start == 8 && c.clip("n1")!.start == 12 && c.clip("m")!.start == 8 && c.clip("c3")!.start == 16)
    }

    // MARK: Mattes, edges, time

    /// Each half shows through the half that lies over it, in whatever order they are cut.
    @Test func cuttingAMatte() {
        for order in [["v", "t"], ["t", "v"], ["t"]] {
            var p = Project(id: "p", name: "T"), v = Clip(id: "v", kind: .solid, lane: 1, start: 0, duration: 10)
            v.matte = Matte(clip: "t")
            p.comps[0].clips = [v, Clip(id: "t", kind: .text, lane: 2, start: 0, duration: 10)]
            for id in order { Timeline.blade(id, at: 5, comp: "main", in: &p) }
            for k in p.comps[0].clips where k.kind == .solid {
                guard let t = p.comps[0].clip(k.matte?.clip) else { Issue.record("\(order): \(k.id) lost its matte"); continue }
                #expect(t.start <= k.start && t.end >= k.end, "\(order): \(k.id) shows through \(t.id)")
            }
        }
    }

    /// A clip that is there to give another one its shape belongs to it: it goes along, is cut along and held along. One that several clips
    /// show through belongs to none of them.
    @Test func aMatteStaysWithItsPicture() throws {
        /// A picture over the second main clip, through a title that begins a bit before that.
        func layers(_ also: [Clip] = []) -> Project {
            var p = project(), v = Clip(id: "v", kind: .video, lane: 2, start: 5, duration: 3)
            v.media = "m1"; v.matte = Matte(clip: "m")
            p.comps[0].clips += [v, Clip(id: "m", kind: .text, lane: 3, start: 3, duration: 5)] + also
            return p
        }
        /// Where a clip can be seen: the frames in which its matte is there.
        func seen(_ p: Project, _ id: ID) -> ClosedRange<Double>? {
            guard let k = p.comps[0].clip(id), let m = p.comps[0].clip(k.matte?.clip), max(k.start, m.start) < min(k.end, m.end) else { return nil }
            return max(k.start, m.start)...min(k.end, m.end)
        }
        var p = layers()
        Timeline.move(["c2"], by: 5, lanes: 0, comp: "main", in: &p)
        #expect(starts(p)["c2"] == 8 && seen(p, "v") == 9...12 && starts(p)["m"] == 7)
        // Cut in two, each part has a part of the matte, and they go where their main clip goes.
        p = layers()
        Timeline.blade("c2", at: 6, comp: "main", in: &p)
        let half = try #require(Timeline.blade("v", at: 6, comp: "main", in: &p))
        #expect(seen(p, "v") == 5...6 && seen(p, half) == 6...8)
        Timeline.move(["c3"], nextTo: "c2", comp: "main", in: &p)
        #expect(seen(p, "v") == 5...6 && seen(p, half) == 10...12)
        // Held, both are.
        p = layers()
        let still = try #require(Timeline.freeze("v", at: 6, for: 2, comp: "main", in: &p)).still
        #expect(seen(p, still) == 6...8 && p.comps[0].clip(p.comps[0].clip(still)?.matte?.clip)?.kind == .text && Invariants.faults(p) == [])
        // The main clip itself can have one, and one that is on the main lane takes its picture along.
        p = project(); p.comps[0].clips[1].matte = Matte(clip: "t1")
        Timeline.move(["c2"], by: 5, lanes: 0, comp: "main", in: &p)
        #expect(seen(p, "c2") == 9...11)
        p = project(); p.comps[0].clips[3].matte = Matte(clip: "c2"); p.comps[0].clips[3].start = 7.5
        Timeline.move(["c2"], by: 5, lanes: 0, comp: "main", in: &p)
        #expect(seen(p, "t1") == 11.5...12)
        // Two through one: it belongs to neither of them, so it stays whole, and goes with the main clip that it lies over for the most part.
        var w = Clip(id: "w", kind: .solid, lane: 1, start: 5, duration: 3)
        w.matte = Matte(clip: "m")
        p = layers([w])
        Timeline.blade("v", at: 6, comp: "main", in: &p)
        #expect(p.comps[0].clip("m").map { [$0.start, $0.end] } == [3, 8])
        Timeline.move(["c2"], by: 5, lanes: 0, comp: "main", in: &p)
        #expect(p.comps[0].clip("m").map { [$0.start, $0.end] } == [7, 12] && seen(p, "w") == 9...12)
    }

    /// What comes after an edge that is trimmed goes along with it, but nothing leaves what it belongs to for that.
    @Test func trimsLeaveNothingBehind() {
        // A title that shows through the main clip under it stays there, or it would pull that out of its lane.
        var p = project()
        p.comps[0].clips += [Clip(id: "t2", kind: .text, lane: 1, start: 9, duration: 1), Clip(id: "t3", kind: .text, lane: 1, start: 10, duration: 1)]
        p.comps[0].clips[4].matte = Matte(clip: "c3")
        Timeline.trim("t1", atStart: false, to: 8, ripple: true, comp: "main", in: &p)
        #expect(starts(p) == ["c1": 0, "c2": 4, "c3": 8, "t1": 5, "t2": 9, "t3": 11] && Invariants.faults(p) == [])
        // Where the main lane isn't magnetic a matte goes with its picture, and its sound with it. So do a matte's matte and the sound of that.
        for between in [false, true] {
            p = detached(magnetic: false)
            p.comps[0].clips[3].matte = Matte(clip: between ? "m" : "c2")
            if between { p.comps[0].clips.append(Clip(id: "m", kind: .shape, lane: 3, start: 4, duration: 4)); p.comps[0].clips[5].matte = Matte(clip: "c2") }
            Timeline.trim("t1", atStart: true, to: 6, ripple: true, comp: "main", in: &p)
            #expect(starts(p)["t1"] == 5 && starts(p)["c2"] == 3 && starts(p)["a2"] == 3 && starts(p)["m"] ?? 3 == 3 && off(p) == 0 && Invariants.faults(p) == [], "\(starts(p))")
        }
        // A plate that begins before its text, or before the main clip it is linked to, stays: its start isn't cut off.
        p = project()
        p.comps[0].clips += [Clip(id: "plate", kind: .shape, lane: 2, start: 4, duration: 4)]
        p.comps[0].clips[3].link = "l1"; p.comps[0].clips[4].link = "l1"
        Timeline.trim("t1", atStart: true, to: 6, ripple: true, comp: "main", in: &p)
        #expect(starts(p)["t1"] == 5 && starts(p)["plate"] == 4)
        p = project()
        p.comps[0].clips[1].link = "l1"; p.comps[0].clips[3].link = "l1"; p.comps[0].clips[3].start = 3
        Timeline.trim("c2", atStart: true, to: 5, comp: "main", in: &p)
        #expect(starts(p) == ["c1": 0, "c2": 4, "c3": 7, "t1": 3])
    }

    /// Another file in a clip: its sound stays sound and in step with it, and neither goes on longer than there is something of the file.
    @Test func anotherFile() {
        func swapped(_ from: Double, sound: (inout Clip) -> Void = { _ in }) -> (Clip, Clip, Project) {
            var p = detached()
            p.media.append(MediaItem(id: "m2", name: "Other", kind: .video, path: "/b.mov", duration: 6, width: 1920, height: 1080, fps: 30, hasAudio: true))
            sound(&p.comps[0].clips[4])
            let c = p.comps[0].clips[1], a = p.comps[0].clips[4]
            for x in [c, a] { Timeline.swap(x.id, to: p.media[p.media.count - 1], from: from + x.start - c.start, comp: "main", in: &p) }
            return (p.comps[0].clip("c2")!, p.comps[0].clip("a2")!, p)
        }
        var (c, a, p) = swapped(1)
        #expect(c.kind == .video && a.kind == .audio && c.media == "m2" && a.media == "m2" && c.sourceIn == 1 && a.sourceIn == 1 && a.duration == 4 && Invariants.faults(p) == [])
        // There are only two seconds of it from there.
        (c, a, p) = swapped(4)
        #expect(c.duration == 2 && a.duration == 2 && starts(p)["c3"] == 6 && Invariants.faults(p) == [])
        // Its sound was heard before the picture. There is nothing before the start of the new file, so it begins with that.
        (c, a, p) = swapped(0.5) { $0.start = 3; $0.sourceIn -= 1; $0.duration = 5 }
        #expect(a.start == 3.5 && a.end == 8 && a.sourceIn == 0 && c.start == 4 && c.sourceIn == 0.5 && Invariants.faults(p) == [], "\(a.start) \(a.end) \(a.sourceIn)")
        // Nothing of the file is there at all: a frame is left to be seen and heard.
        (c, a, p) = swapped(9)
        #expect(c.duration == p.comps[0].frame && c.sourceIn < 6 && Invariants.faults(p) == [])
        // And that one also of a clip of only two frames, at every rate and speed.
        for fps in InvariantTests.rates {
            for speed in [0.5, 1, 1.37, 2, 3.3] {
                var p = project(magnetic: false)
                p.comps[0].setRate(fps)
                let f = p.comps[0].frame
                for i in p.comps[0].clips.indices { p.comps[0].clips[i].speed = speed; p.comps[0].clips[i].duration = p.comps[0].rate.time(ofFrame: 2) }
                p.media.append(MediaItem(id: "m2", name: "Other", kind: .video, path: "/b.mov", duration: 7.31, width: 1920, height: 1080, fps: 25))
                for (id, from) in [("c1", 9), ("c2", 7.31 - f * speed), ("c3", 7.31 - f * speed * 2)] { Timeline.swap(id, to: p.media[p.media.count - 1], from: from, comp: "main", in: &p) }
                #expect(Invariants.faults(p) == [] && abs(p.comps[0].clip("c3")!.duration - 2 * f) < 1e-6, "\(fps) \(speed)")
            }
        }
    }

    /// What is slid on the lane of the sound never tears the magnetic lane: sound that is linked to a picture there goes with that, and of the
    /// ones it is slid between only the sound gets longer or shorter.
    @Test func slidingSound() {
        var p = detached()
        #expect(Timeline.slide(["a2"], by: 1, comp: "main", in: &p) == 1)
        #expect(starts(p) == ["c1": 0, "c2": 5, "c3": 9, "t1": 6, "a2": 5] && off(p) == 0 && Invariants.faults(p) == [])
        p = detached()
        p.comps[0].clips.append(Clip(id: "z", kind: .audio, lane: -1, start: 8, duration: 2))
        #expect(Timeline.slide(["z"], by: -1, comp: "main", in: &p) == -1)
        #expect(starts(p)["z"] == 7 && starts(p)["c3"] == 8 && p.comps[0].clip("a2")!.duration == 3 && p.comps[0].clip("c2")!.duration == 4 && Invariants.faults(p) == [])
    }

    /// Three clips are linked, and one of them isn't in step with the others: a new speed for all leaves the other two in step.
    @Test func speedOfThree() {
        for magnetic in [false, true] {
            // A picture before them that had another speed; or another part of the sound that plays something else.
            var p = detached(magnetic: magnetic), other = Clip(id: "o", kind: magnetic ? .audio : .image, lane: magnetic ? -2 : 1, start: 1, duration: 2)
            other.link = "l1"
            if magnetic { other.media = "m1"; other.sourceIn = 12; other.start = 2.5; other.duration = 1.2 }
            p.comps[0].clips.removeAll { $0.id == "t1" }
            p.comps[0].clips.append(other)
            for i in p.comps[0].clips.indices where p.comps[0].clips[i].link != nil && p.comps[0].clips[i].kind != .image { p.comps[0].clips[i].speed = magnetic ? 1 : 2 }
            // (The sound begins a little earlier than its picture.)
            let i = p.comps[0].index("a2")!
            p.comps[0].clips[i].start = 3.5; p.comps[0].clips[i].duration = 4.5; p.comps[0].clips[i].sourceIn = magnetic ? 4.5 : 4
            Timeline.setSpeed(["c2", "a2", "o"], 0.5, comp: "main", in: &p)
            #expect(off(p) < 1e-3 && p.comps[0].clip("c2")!.speed == 0.5 && p.comps[0].clip("a2")!.speed == 0.5 && Invariants.faults(p) == [], "\(magnetic): \(starts(p))")
        }
    }

    /// On a free timeline nothing that goes along can go to before the start, so what is slid stops there.
    @Test func slidingStopsAtTheStart() {
        var p = detached(magnetic: false)
        p.comps[0].clips.removeAll { $0.id == "c1" }
        let i = p.comps[0].index("a2")!
        p.comps[0].clips[i].start = 1; p.comps[0].clips[i].duration = 7; p.comps[0].clips[i].sourceIn = 2
        #expect(Timeline.slide(["c2"], by: -3, comp: "main", in: &p) == -1)
        #expect(starts(p)["c2"] == 3 && starts(p)["a2"] == 0 && off(p) == 0 && Invariants.faults(p) == [])
        // The next one is linked to it, like the second part of a take: they are slid as one, and the one after that starts later.
        p = detached(magnetic: false)
        p.comps[0].clips[2].link = "l1"
        p.comps[0].clips.append(Clip(id: "c4", kind: .solid, lane: 0, start: 12, duration: 4))
        #expect(Timeline.slide(["c2"], by: 1, comp: "main", in: &p) == 1)
        #expect(starts(p) == ["c1": 0, "c2": 5, "c3": 9, "c4": 13, "t1": 5, "a2": 5] && p.comps[0].clip("c3")!.duration == 4 && p.comps[0].clip("c3")!.sourceIn == 5 && off(p) == 0 && Invariants.faults(p) == [])
    }

    /// A clip that gives others their shape is never seen by itself, also not when a part of it is cut off that nothing shows through.
    @Test func partsOfAMatteDontShow() {
        func filled(_ long: Double) -> Project {
            var p = project(magnetic: false)
            p.comps[0].clips[3].start = 4; p.comps[0].clips[3].duration = long
            p.comps[0].clips[1].matte = Matte(clip: "t1")
            return p
        }
        // The picture is there from 4 to 8, the text it is seen in until 12.
        var p = filled(8)
        let new = Timeline.blade("t1", at: 10, comp: "main", in: &p)
        #expect(new != nil && p.comps[0].clip(new)?.enabled == false && p.comps[0].clip("t1")!.enabled && p.comps[0].clip("c2")!.duration == 4)
        // Something is laid over the middle of the text: what shows through it goes on in its second part.
        p = filled(4)
        Timeline.place(Clip(id: "n", kind: .solid, lane: 1, start: 5, duration: 1), .overwrite, in: &p.comps[0])
        let c = p.comps[0], row = Timeline.lane(0, of: c), text = Timeline.lane(1, of: c)
        #expect(row.map(\.start) == [0, 4, 6, 8] && text.map(\.start) == [4, 5, 6] && row[2].matte?.clip == text[2].id && row[2].sourceIn == 7 && text.allSatisfy(\.enabled) && Invariants.faults(p) == [])
        // A video that can be heard still can.
        p = filled(8)
        p.comps[0].clips[3].kind = .video; p.comps[0].clips[3].media = "m1"
        let part = Timeline.blade("t1", at: 10, comp: "main", in: &p), sound = p.comps[0].clip(part)
        #expect(sound?.enabled == true && sound?.prop("opacity").value.number == 0)
    }

    /// Where all of a matte is cut out with a range, the rest of its picture stays as unseen as it was, and the other way round.
    @Test func rangesLeaveNothingBehindThatShows() {
        func film(text: ClosedRange<Double>, picture: ClosedRange<Double>) -> Project {
            var p = project(magnetic: false)
            p.comps[0].clips[3].start = text.lowerBound; p.comps[0].clips[3].duration = text.upperBound - text.lowerBound
            p.comps[0].clips.append(Clip(id: "fill", kind: .solid, lane: 2, start: picture.lowerBound, duration: picture.upperBound - picture.lowerBound))
            p.comps[0].clips[4].matte = Matte(clip: "t1")
            return p
        }
        func seen(_ p: Project) -> [Clip] { let mattes = p.comps[0].clips.compactMap { $0.matte?.clip }; return p.comps[0].clips.filter { $0.lane > 0 && $0.enabled && !mattes.contains($0.id) } }
        var p = film(text: 4...6, picture: 1...11)
        Timeline.cutOut(3, 7, comp: "main", in: &p)
        #expect(seen(p) == [] && Timeline.lane(2, of: p.comps[0]).map(\.duration) == [2, 4] && Invariants.faults(p) == [])
        p = film(text: 1...11, picture: 4...6)
        Timeline.cutOut(3, 7, comp: "main", in: &p)
        #expect(seen(p) == [] && Timeline.lane(1, of: p.comps[0]).map(\.duration) == [2, 4] && Invariants.faults(p) == [])
        // The text ends within the range: what comes after it wasn't seen, and isn't now.
        p = film(text: 1...6, picture: 1...11)
        Timeline.cutOut(3, 7, comp: "main", in: &p)
        #expect(seen(p).map(\.matte?.clip) == ["t1", "t1"] && p.comps[0].clip("t1")?.end == 3 && Invariants.faults(p) == [])
    }

    /// The part that is marked for the export stays the same pictures when something before it is cut out.
    @Test func theMarkedRangeGoesAlong() {
        func range(_ a: Double?, _ b: Double?, cut: ClosedRange<Double>) -> [Double?] {
            var p = project()
            (p.comps[0].rangeIn, p.comps[0].rangeOut) = (a, b)
            Timeline.cutOut(cut.lowerBound, cut.upperBound, comp: "main", in: &p)
            return [p.comps[0].rangeIn, p.comps[0].rangeOut]
        }
        #expect(range(6, 10, cut: 1...3) == [4, 8] && range(6, 10, cut: 5...7) == [5, 8] && range(6, nil, cut: 1...3) == [4, nil])
        #expect(range(2, 4, cut: 6...8) == [2, 4] && range(6, 7, cut: 5...8) == [nil, nil])
    }

    /// Music that stays where a range is cut out isn't laid over by what comes after it.
    @Test func whatStaysKeepsItsPlace() {
        var p = project(magnetic: false)
        p.comps[0].clips += [Clip(id: "music", kind: .audio, lane: -1, start: 0, duration: 10), Clip(id: "next", kind: .audio, lane: -1, start: 10, duration: 2)]
        Timeline.cutOut(2, 4, keep: ["music"], comp: "main", in: &p)
        #expect(starts(p)["music"] == 0 && starts(p)["next"] == 8 && lanes(p)["music"] == -1 && lanes(p)["next"] == -2 && Invariants.faults(p) == [])
    }

    /// A picture and its sound get equally far when an edge of both is dragged, whatever is in the way of one of them.
    @Test func bothGetEquallyFar() {
        let film = detached(magnetic: false)
        for start in [true, false] {
            var p = film
            Timeline.trim(["c2", "a2"], atStart: start, to: start ? 2 : 10, comp: "main", in: &p)
            #expect(p.comps[0].clips == film.comps[0].clips)
        }
        var p = film
        p.comps[0].clips.removeAll { $0.id == "c3" }
        p.comps[0].clips.append(Clip(id: "next", kind: .audio, lane: -1, start: 9, duration: 2))
        Timeline.trim(["c2", "a2"], atStart: false, to: 11, comp: "main", in: &p)
        #expect(p.comps[0].clip("c2")?.end == 9 && p.comps[0].clip("a2")?.end == 9 && off(p) == 0 && Invariants.faults(p) == [])
    }

    /// What is kept stays whole, with the clips it is linked to and what gives it its shape. What only begins after the range goes along with the
    /// pictures there.
    @Test func whatIsKeptStaysWhole() {
        func film() -> Project {
            var p = detached()
            p.comps[0].clips[3].start = 5; p.comps[0].clips[3].duration = 3; p.comps[0].clips[3].link = "t"; p.comps[0].clips[3].matte = Matte(clip: "window")
            var plate = Clip(id: "plate", kind: .shape, lane: 2, start: 5, duration: 3)
            plate.link = "t"
            p.comps[0].clips += [plate, Clip(id: "window", kind: .shape, lane: 3, start: 5, duration: 3)]
            return p
        }
        func title(_ p: Project) -> [ClosedRange<Double>] { ["t1", "plate", "window"].compactMap { p.comps[0].clip($0) }.map { $0.start...$0.end } }
        var p = film()
        Timeline.cutOut(1, 3, keep: ["t1", "a2"], comp: "main", in: &p)
        #expect(title(p) == [3...6, 3...6, 3...6] && starts(p)["a2"] == 2 && off(p) == 0 && p.comps[0].clips.count == film().comps[0].clips.count + 1 && Invariants.faults(p) == [])
        p = film()
        Timeline.cutOut(6, 7, keep: ["t1"], comp: "main", in: &p)
        #expect(title(p) == [5...8, 5...8, 5...8] && Timeline.lane(0, of: p.comps[0]).map(\.duration) == [4, 2, 1, 4] && Timeline.lane(-1, of: p.comps[0]).map(\.duration) == [2, 1] && Invariants.faults(p) == [])
        // On the main lane its time stays, too: what lies over it and its sound keep their moment, what is beside it closes up.
        p = film()
        Timeline.deleteRange(3, 9, keep: ["c2"], comp: "main", in: &p)
        #expect(starts(p)["c2"] == 3 && starts(p)["c3"] == 7 && Timeline.lane(0, of: p.comps[0]).map(\.duration) == [3, 4, 3] && title(p) == [4...7, 4...7, 4...7] && starts(p)["a2"] == 3 && off(p) == 0 && Invariants.faults(p) == [])
        // (Its sound begins before it, in what goes.)
        p = film()
        Timeline.trim("a2", atStart: true, to: 3.5, comp: "main", in: &p)
        Timeline.deleteRange(3, 4, keep: ["a2"], comp: "main", in: &p)
        #expect(starts(p)["c2"] == 3 && starts(p)["a2"] == 2.5 && title(p) == [4...7, 4...7, 4...7] && off(p) == 0 && Invariants.faults(p) == [])
    }

    /// What was put over somebody who talks stays in one piece when a pause is cut out. Its sound stays in step with it, also when that is heard
    /// before it or ends after it, and so does what gives it its shape.
    @Test(arguments: [(1.0, 1.5), (2.0, 3.0), (3.5, 5.0), (5.0, 6.0), (0.0, 0.5), (9.0, 11.0), (6.5, 7.5)]) func picturesStayInOnePiece(_ from: Double, _ to: Double) throws {
        func near(_ x: Double, _ y: Double) -> Bool { abs(x - y) < 1e-6 }
        for (start, end) in [(1.0, 10.0), (0.5, 9), (5, 11), (7, 8)] {
            var p = project()
            p.comps[0].clips.removeLast()
            var v = Clip(id: "v", kind: .video, lane: 1, start: 4, duration: 6), a = Clip(id: "a", kind: .audio, lane: -1, start: start, duration: end - start)
            v.media = "m1"; v.sourceIn = 5; v.link = "l1"; v.matte = Matte(clip: "t"); a.media = "m1"; a.sourceIn = 1 + start; a.link = "l1"
            p.comps[0].clips += [v, a, Clip(id: "t", kind: .text, lane: 2, start: 3, duration: 8)]
            // (Only what lies in the range is named.)
            let whole = Set([v, a, p.comps[0].clips.last!].filter { $0.start < to && $0.end > from }.map(\.id))
            Timeline.cutOut(from, to, whole: whole, comp: "main", in: &p)
            let c = p.comps[0], w = try #require(c.clip("v")), b = try #require(c.clip("a")), t = try #require(c.clip("t"))
            #expect(c.clips.filter { $0.lane != 0 }.count == 3 && w.sourceIn == 5 && near(w.start, from < 4 ? max(from, 4 - to + from) : 4) && near(w.end, 10 - max(0, min(10, to) - from)) && Invariants.faults(p) == [], "\(from) \(start)")
            // Only at the start of the timeline, and where the picture ends earlier, some of it is lost.
            #expect(near(Invariants.step(b, w), 0) && near(b.start, max(0, start + w.start - 4)) && near(b.end, end < 10 ? min(end + w.start - 4, w.end) : w.end + end - 10 - (to == 11 && end == 11 ? 1 : 0)), "\(from) \(start): \(b.start)–\(b.end) from \(b.sourceIn)")
            #expect(near(t.start, w.start - 1), "\(from) \(start): \(t.start)")
        }
    }

    /// Sound is taken off a video once. After that it is off.
    @Test func soundComesOffOnce() {
        var p = detached()
        #expect(Timeline.detachAudio([p.comps[0].clips[1]], comp: "main", in: &p) == [])
        p.comps[0].clips.remove(at: 4)
        let new = Timeline.detachAudio([p.comps[0].clips[1]], comp: "main", in: &p)
        #expect(new.count == 1 && Timeline.detachAudio([p.comps[0].clips[1]], comp: "main", in: &p) == [] && Invariants.faults(p) == [])
    }

    /// A main clip that gives another one its shape stays where it is when things are pushed on that one's lane, and what it shapes stays with
    /// it: the magnetic lane has no holes.
    @Test func aMatteOnTheMainLaneStaysThere() {
        func layers() -> Project {
            var p = project()
            p.comps[0].clips[3].matte = Matte(clip: "c2")
            p.comps[0].clips.append(Clip(id: "z", kind: .solid, lane: 1, start: 9, duration: 1))
            return p
        }
        var p = layers()
        Timeline.place(Clip(id: "n", kind: .solid, lane: 1, start: 4, duration: 3), .insert, in: &p.comps[0])
        #expect(starts(p) == ["c1": 0, "c2": 4, "c3": 8, "t1": 5, "n": 4, "z": 12] && Invariants.faults(p) == [])
        p = layers()
        Timeline.close(2...5, lane: 1, in: &p.comps[0])
        #expect(starts(p) == ["c1": 0, "c2": 4, "c3": 8, "t1": 5, "z": 6] && Invariants.faults(p) == [])
    }

    /// A held picture goes in between, and on both sides of it picture and sound go on as they were.
    @Test func aStillGoesInBetween() throws {
        for (fps, reversed) in [(30, false), (29.97, false), (29.97, true)] {
            var p = detached()
            p.comps[0].setRate(fps)
            for i in [1, 4] { p.comps[0].clips[i].reversed = reversed }
            p.comps[0].clips[1].props["scale"] = Prop(100, keys: [Keyframe(0, 100), Keyframe(4, 200)])
            let c = p.comps[0], rate = c.rate, k = c.clips[1], n = rate.nearestFrame(k.start) + 60, old = p
            /// What the main lane shows in a frame: which picture, and how large.
            func shown(_ p: Project, _ n: Int) -> (Double, Double) {
                let t = rate.time(ofFrame: n), k = p.comps[0].clips.first { $0.lane == 0 && $0.contains(t) }!
                return (k.pictureTime(at: t - k.start, frame: c.frame), k.prop("scale").keyed(at: t - k.start, path: false).point.x)
            }
            let (still, rest) = try #require(Timeline.freeze("c2", at: rate.time(ofFrame: n), for: 2, comp: "main", in: &p))
            let long = rate.nearestFrame(p.comps[0].clip(still)!.duration)
            #expect(Invariants.faults(p) == [] && long == Int((2 * rate.value).rounded()) && rest != nil && p.comps[0].clips.count == c.clips.count + 3)
            for f in 0..<rate.nearestFrame(c.duration) {
                let (a, x) = shown(old, f), (b, y) = shown(p, f < n ? f : f + long)
                #expect(abs(a - b) < 1e-6 && abs(x - y) < 1e-6, "frame \(f)")
            }
            for f in [n, n + long - 1] { #expect(abs(shown(p, f).0 - shown(old, n).0) < 1e-6 && abs(shown(p, f).1 - shown(old, n).1) < 1e-6) }
            #expect(off(p) < 1e-6 && Invariants.pairs(p.comps[0]).count == 2)
        }
        // At the start it goes before the clip, at the end after it, with the last picture. Outside nothing happens.
        for (t, at, picture) in [(4.0, 4.0, 5.0), (8, 8, 9 - 1.0 / 30)] {
            var p = project()
            let (still, rest) = try #require(Timeline.freeze("c2", at: t, for: 1, comp: "main", in: &p)), k = p.comps[0].clip(still)!
            #expect(rest == nil && k.start == at && abs(k.sourceTime(at: 0.5) - picture) < 1e-6 && p.comps[0].clips.count == 5 && starts(p)["c3"] == 9)
        }
        var p = project()
        let before = p
        #expect(Timeline.freeze("c2", at: 9, for: 1, comp: "main", in: &p) == nil && Timeline.freeze("t1", at: 5.5, for: 1, comp: "main", in: &p) == nil && p == before)
    }

    /// Something laid over the middle of a clip leaves two that end hard there: fades and transitions belong to the old ends.
    @Test func overwritingLeavesCleanEdges() {
        var p = project(magnetic: false)
        p.comps[0].clips[1].props = ["fadeIn": 0.5, "fadeOut": 0.4]
        p.comps[0].clips[1].transitionIn = Transition(type: "dissolve", duration: 1); p.comps[0].clips[1].transitionOut = Transition(type: "fade", duration: 1)
        p.comps[0].clips[1].effects = [Effect(id: "e1", type: "blur", mask: "k1")]; p.comps[0].clips[1].masks = [Mask(id: "k1", name: "M", shape: .ellipse)]
        Timeline.place(Clip(id: "n", kind: .solid, start: 5, duration: 1), .overwrite, in: &p.comps[0])
        let row = Timeline.lane(0, of: p.comps[0]), a = row[1], b = row[3]
        #expect(row.count == 5 && a.id == "c2" && b.start == 6)
        #expect(a.props == ["fadeIn": 0.5] && b.props == ["fadeOut": 0.4])
        #expect(a.transitionIn != nil && a.transitionOut == nil && b.transitionIn == nil && b.transitionOut != nil)
        #expect(Invariants.faults(p) == [] && b.effects[0].mask == b.masks[0].id)
    }

    /// Played backwards, the first frame is the last one of what it uses, not the one after that.
    @Test func reversedClipsShowTheSameFrames() {
        var k = Clip(id: "c", kind: .video, duration: 4)
        k.sourceIn = 5; k.reversed = true
        let r = FrameRate(30), f = 1.0 / 30
        #expect(r.frame(at: k.pictureTime(at: 0, frame: f)) == 269)
        #expect(r.frame(at: k.pictureTime(at: r.time(ofFrame: 119), frame: f)) == 150)
        k.reversed = false
        #expect(k.pictureTime(at: 1, frame: f) == k.sourceTime(at: 1))
    }

    /// The other way round every frame shows what the one as far from the other end showed, with a time curve too, and twice is as before.
    @Test func turnedRound() {
        let r = FrameRate(29.97), f = 1 / r.value, long = 100
        var k = Clip(id: "c", kind: .video, duration: r.time(ofFrame: long))
        k.sourceIn = 5
        var curve = k
        curve.props["timeRemap"] = Prop(5, keys: [Keyframe(0, 5), Keyframe(1, 7), Keyframe(k.duration, .number(7.5))])
        for old in [k, curve] {
            func shown(_ k: Clip) -> [Double] { (0..<long).map { k.pictureTime(at: r.time(ofFrame: $0), frame: f) } }
            func same(_ a: [Double], _ b: [Double]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 1e-6 } }
            var n = old
            n.reverse()
            #expect(same(shown(n), shown(old).reversed()) && n.playsBackwards)
            n.reverse()
            #expect(same(shown(n), shown(old)) && !n.playsBackwards)
        }
    }

    @Test func edgesStopAtWholeFrames() {
        var p = project()
        p.media[0].duration = 10.01
        p.comps[0].clips[0].sourceIn = 0.015
        Timeline.trim("c1", atStart: false, to: 30, comp: "main", in: &p)
        #expect(p.comps[0].clip("c1")!.end == p.comps[0].rate.time(ofFrame: 299))
        Timeline.trim("c2", atStart: true, to: -30, comp: "main", in: &p)
        #expect(Invariants.faults(p) == [])
        p = project(magnetic: false)
        p.comps[0].clips[1].sourceIn = 0.51
        Timeline.roll("c1", "c2", to: 1, comp: "main", in: &p)
        #expect(starts(p)["c2"] == 3.5 && Invariants.faults(p) == [])
    }

    /// Another frame rate moves clips to its frames, and those that touched still do.
    @Test func otherFrameRates() {
        for magnetic in [true, false] {
            var p = detached(magnetic: magnetic)
            // Two that are shorter than a frame will be.
            p.comps[0].clips += (0..<2).map { Clip(id: "s\($0)", kind: .solid, lane: 1, start: 9 + Double($0) / 30, duration: 1.0 / 30) }
            (p.comps[0].rangeIn, p.comps[0].rangeOut, p.comps[0].fixedDuration) = (31.0 / 30, 121.0 / 30, 271.0 / 30)
            for fps in [29.97, 25, 12, 23.976] {
                p.comps[0].setRate(fps)
                let c = p.comps[0], row = Timeline.lane(0, of: c)
                #expect([c.rangeIn, c.rangeOut, c.fixedDuration].allSatisfy { $0.map { $0 == c.snapToFrame($0) } ?? false })
                #expect(Invariants.faults(p) == [] && c.fps == fps && c.magnetic == magnetic && c.clips.count == 7)
                #expect(zip(row, row.dropFirst()).allSatisfy { abs($0.end - $1.start) < 1e-9 } && c.clip("a2")!.start == c.clip("c2")!.start && off(p) < 1e-6)
            }
        }
    }

    /// An empty stretch of one lane closes, and the sound of what moves up goes along.
    @Test func gapsCloseWithWhatIsLinked() {
        var p = detached(magnetic: false)
        Timeline.remove(["c1"], comp: "main", in: &p)
        p.edit("main") { Timeline.close(0...4, lane: 0, in: &$0) }
        #expect(starts(p) == ["c2": 0, "a2": 0, "c3": 4, "t1": 5] && off(p) < 1e-6)
    }

    /// With a time curve a clip plays what its keyframes say, so they are what has to change.
    @Test func timeCurvesTakePart() {
        var p = project()
        p.comps[0].clips[1].props["timeRemap"] = Prop(5, keys: [Keyframe(0, 5), Keyframe(4, 9)])
        var q = p
        Timeline.setSpeed("c2", 2, comp: "main", in: &q)
        #expect(q.comps[0].clip("c2")!.duration == 2 && abs(q.comps[0].clip("c2")!.sourceTime(at: 1) - 7) < 1e-6)
        q = p
        Timeline.slip("c2", by: 2, comp: "main", in: &q)
        #expect(abs(q.comps[0].clip("c2")!.sourceTime(at: 1) - 8) < 1e-6)
        Timeline.slip("c2", by: 100, comp: "main", in: &q)
        #expect(abs(q.comps[0].clip("c2")!.sourceTime(at: 4) - 20) < 1e-6)
    }

    /// A link made for two clips doesn't tie them to others that have one of that name already.
    @Test func newLinksAreNew() {
        var p = detached()
        p.comps[0].clips[0].link = "l2"
        p.counter = 1
        let new = Timeline.blade("c2", at: 6, comp: "main", in: &p).flatMap { p.comps[0].clip($0) }
        Timeline.blade("a2", at: 6, comp: "main", in: &p)
        #expect(new != nil && Set(p.comps[0].clips.compactMap(\.link)).count == 3)
        #expect(p.newID("l") != "l2" && Timeline.linked(["c1"], in: p.comps[0]) == ["c1"])
    }

    @Test func impossibleCutsChangeNothing() {
        var p = project()
        let before = p
        for t in [4, 8, 20, -1] { #expect(Timeline.blade("c2", at: Double(t), comp: "main", in: &p) == nil) }
        #expect(p == before)
    }

    // MARK: In front and behind

    private func layers(_ list: [(ID, Int, Double, Double)], _ more: (inout Comp) -> Void = { _ in }) -> Project {
        var p = project()
        p.comps[0].clips.removeAll { $0.lane != 0 }
        p.comps[0].clips += list.map { Clip(id: $0.0, kind: .text, lane: $0.1, start: $0.2, duration: $0.3 - $0.2) }
        more(&p.comps[0])
        return p
    }
    private func trade(_ ids: Set<ID>, _ by: Int, _ p: Project, at: Double = 0) -> [String: Int] {
        var q = p
        Timeline.move(ids, by: at, lanes: by, trading: true, comp: "main", in: &q)
        return lanes(q).filter { !$0.key.hasPrefix("c") }
    }

    /// A layer that goes behind another one, or in front of it, changes places with it. Everything else keeps its order.
    @Test func layersChangePlaces() {
        let two = layers([("a", 1, 0, 4), ("b", 2, 0, 4)])
        #expect(trade(["b"], -1, two) == ["a": 2, "b": 1])
        #expect(trade(["a"], 1, two) == ["a": 2, "b": 1])
        // What is in the way of that one goes up too. Without room behind, the clip goes in front by itself.
        let three = layers([("a", 1, 0, 10), ("b", 2, 0, 4), ("c2nd", 2, 5, 10)].map { ($0.0 == "c2nd" ? "x" : $0.0, $0.1, $0.2, $0.3) })
        #expect(trade(["b"], -1, three) == ["b": 1, "a": 2, "x": 3])
        #expect(trade(["b"], 1, three) == ["a": 1, "b": 3, "x": 2])
        // Several together: the one in the way passes all of them.
        let group = layers([("a", 1, 0, 4), ("b", 2, 0, 4), ("d", 3, 1, 3)])
        #expect(trade(["b", "d"], -1, group) == ["b": 1, "d": 2, "a": 3])
        #expect(trade(["a", "b"], 1, group) == ["d": 1, "a": 2, "b": 3])
        // Moved in time as well; and where nothing is in the way, nothing else moves.
        #expect(trade(["b"], -1, layers([("a", 1, 4, 8), ("b", 2, 0, 4)]), at: 4) == ["a": 2, "b": 1])
        #expect(trade(["b"], -1, layers([("a", 1, 4, 8), ("b", 2, 0, 4)])) == ["a": 1, "b": 1])
        // Locked ones stay where they are.
        #expect(trade(["b"], -1, layers([("a", 1, 0, 4), ("b", 2, 0, 4)]) { $0.clips[$0.index("a")!].locked = true }) == ["a": 1, "b": 2])
        #expect(trade(["b"], -1, layers([("a", 1, 0, 4), ("b", 2, 0, 4)]) { $0.lanes[1] = Lane(locked: true) }) == ["a": 1, "b": 2])
        // A transition stays between its two clips.
        #expect(trade(["b"], -1, layers([("a", 1, 0, 4), ("x", 1, 4, 8), ("b", 2, 0, 3)]) { $0.clips[$0.index("a")!].transitionOut = Transition(type: "crossfade") }) == ["a": 2, "x": 2, "b": 1])
    }

    /// Whatever is moved: nothing covers anything on its lane, and two others that show at the same time keep their order.
    @Test func otherLayersKeepTheirOrder() {
        var seed: UInt64 = 7
        func dice(_ n: Int) -> Int { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Int(seed % UInt64(n)) }
        for _ in 0..<300 {
            var p = layers([])
            for i in 0..<9 {
                let l = 1 + dice(4), t = Double(dice(9)), d = Double(1 + dice(4))
                if Timeline.isFree(l, t, t + d, in: p.comps[0]) { p.comps[0].clips.append(Clip(id: "k\(i)", kind: .text, lane: l, start: t, duration: d)) }
            }
            let old = p.comps[0], all = old.clips.filter { $0.lane > 0 }, ids = Set((0..<(1 + dice(2))).map { _ in all[dice(all.count)].id }), by = dice(2) == 0 ? 1 : -1
            guard !all.contains(where: { ids.contains($0.id) && $0.lane + by < 1 }) else { continue }
            Timeline.move(ids, by: 0, lanes: by, trading: true, comp: "main", in: &p)
            let new = p.comps[0]
            for a in new.clips { for b in new.clips where a.id < b.id && a.start < b.end && a.end > b.start {
                #expect(a.lane != b.lane)
                if !ids.contains(a.id), !ids.contains(b.id) { #expect((a.lane < b.lane) == (old.clip(a.id)!.lane < old.clip(b.id)!.lane)) }
            } }
            if by < 0 { for k in all where ids.contains(k.id) { #expect(new.clip(k.id)!.lane == k.lane - 1) } }
        }
    }
}
