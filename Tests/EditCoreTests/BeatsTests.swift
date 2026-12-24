@testable import EditCore
import Testing

/// Beats stay with the song they are heard in.
@Suite struct BeatsTests {
    /// A video of 8 seconds over a song that begins at 1, from its half second on. It has a beat every half second, and every fourth begins a bar.
    func project() -> Project {
        var p = Project(id: "p", name: "Test")
        p.media = [MediaItem(id: "m1", name: "Take", kind: .video, path: "/x.mov", duration: 8, width: 1920, height: 1080, fps: 30), MediaItem(id: "m2", name: "Song", kind: .audio, path: "/s.wav", duration: 20)]
        p.media[1].beats = (0..<40).map { Double($0) / 2 }
        p.media[1].bars = (0..<10).map { Double($0) * 2 }
        for (id, kind, media, lane, start, long) in [("v", ClipKind.video, "m1", 0, 0.0, 8.0), ("s", .audio, "m2", -1, 1, 4)] {
            var k = Clip(id: id, kind: kind, name: id, lane: lane, start: start, duration: long)
            k.media = media
            p.comps[0].clips.append(k)
        }
        p.comps[0].clips[1].sourceIn = 0.5
        mark(&p)
        return p
    }
    func mark(_ p: inout Project) { for m in p.media { if let b = m.beats { Timeline.markBeats(b, bars: m.bars ?? [], of: m.id, in: &p) } } }
    func change(_ p: Project, _ f: (inout Project) -> Void) -> Project { var q = p; f(&q); Timeline.beatsFollow(from: p, to: &q); return q }
    func beats(_ p: Project, _ i: Int = 0) -> [Double] { p.comps[i].markers.filter { $0.kind == .beat }.map { ($0.t * 1000).rounded() / 1000 } }
    func bars(_ p: Project, _ i: Int = 0) -> [Double] { p.comps[i].markers.filter { $0.bar == true }.map { ($0.t * 1000).rounded() / 1000 } }
    func song(_ p: inout Project, _ f: (inout Clip) -> Void) { p.edit("main") { c in f(&c.clips[c.index("s")!]) } }

    @Test func theyGoAlong() {
        let p = project()
        #expect(beats(p) == [1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5] && bars(p) == [2.5, 4.5])
        // Moved, they keep their names.
        var q = change(p) { song(&$0) { $0.start = 3.2 } }
        #expect(beats(q) == [3.2, 3.7, 4.2, 4.7, 5.2, 5.7, 6.2, 6.7] && bars(q) == [4.7, 6.7] && q.comps[0].markers.map(\.id) == p.comps[0].markers.map(\.id))
        #expect(change(q) { song(&$0) { $0.start = 1 } } == p)
        // Trimmed, some go and come back.
        q = change(p) { song(&$0) { $0.duration = 1.4 } }
        #expect(beats(q) == [1, 1.5, 2])
        q = change(q) { song(&$0) { $0.duration = 5 } }
        #expect(beats(q) == [1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5, 5, 5.5])
        q = change(p) { song(&$0) { $0.duration = 6 } }
        #expect(beats(q).count == 12 && bars(q) == [2.5, 4.5, 6.5])
        // Half as fast, and backwards from 4.5 to 0.5.
        q = change(p) { song(&$0) { $0.speed = 0.5; $0.duration = 8 } }
        #expect(beats(q) == [1, 2, 3, 4, 5, 6, 7, 8] && bars(q) == [4, 8])
        q = change(p) { song(&$0) { $0.reversed = true } }
        #expect(beats(q) == [1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5] && bars(q) == [1.5, 3.5])
        // Copied they are under both, and what plays nowhere any more has none.
        q = change(p) { q in q.edit("main") { c in var k = c.clip("s")!; k.id = "s2"; k.start = 6; k.duration = 1; c.clips.append(k) } }
        #expect(beats(q) == beats(p) + [6, 6.5])
        q = change(q) { $0.edit("main") { $0.clips.removeAll { $0.id == "s" } } }
        #expect(beats(q) == [6, 6.5])
        // Taken out and put in again somewhere else, as Cut and Paste do.
        let k = q.comps[0].clip("s2")!
        q = change(q) { $0.edit("main") { $0.clips.removeAll { $0.id == "s2" } } }
        #expect(beats(q) == [])
        q = change(q) { $0.edit("main") { var n = k; n.id = "s3"; n.start = 3; n.duration = 2.4; $0.clips.append(n) } }
        #expect(beats(q) == [3, 3.5, 4, 4.5, 5] && bars(q) == [4.5])
    }

    /// Cut in five pieces that are then put in another order, and one of them is taken out.
    @Test func cutToPieces() {
        var p = project()
        for (i, t) in [1.7, 2.5, 3.1, 4.2].enumerated() {
            let was = p
            Timeline.blade(i == 0 ? "s" : p.comps[0].clips.filter { $0.kind == .audio }.max { $0.start < $1.start }!.id, at: t, comp: "main", in: &p)
            Timeline.beatsFollow(from: was, to: &p)
            #expect(beats(p) == [1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5] && bars(p) == [2.5, 4.5])
        }
        let parts = p.comps[0].clips.filter { $0.kind == .audio }.sorted { $0.start < $1.start }.map(\.id)
        #expect(parts.count == 5 && Set(p.comps[0].markers.map(\.id)).count == 8)
        let q = change(p) { $0.edit("main") { c in c.clips[c.index(parts[1])!].start = 6; c.clips.removeAll { $0.id == parts[3] } } }
        #expect(beats(q) == [1, 1.5, 2.5, 3, 4.5, 6.3])
    }

    /// The same song on two lanes, a little apart, and another one over it: every mark stays with its own.
    @Test func severalAtOnce() {
        var p = project()
        p = change(p) { q in q.edit("main") { c in var k = c.clip("s")!; k.id = "s2"; k.lane = -2; k.start = 1.5; c.clips.append(k) } }
        // (Half a second later: most of its beats are on the same frames.)
        #expect(beats(p) == [1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5, 5])
        var q = change(p) { $0.edit("main") { c in c.clips[c.index("s2")!].start = 1.6 } }
        #expect(beats(q).count == 16 && Set(q.comps[0].markers.map(\.id)).count == 16)
        q = change(q) { $0.edit("main") { c in c.clips[c.index("s2")!].start = 1.5 } }
        #expect(beats(q) == beats(p) && Set(q.comps[0].markers.map(\.id)).count == 9)
        // Another song, with a beat every 0.4 seconds from 0.1 on. Its beats were found, but the ones that are marked are those of the first.
        p = project()
        p.media.append(MediaItem(id: "m3", name: "Other", kind: .audio, path: "/o.wav", duration: 60))
        p.media[2].beats = (0..<150).map { Double($0) * 0.4 + 0.1 }
        q = change(p) { q in q.edit("main") { c in var k = Clip(id: "o", kind: .audio, name: "o", lane: -2, start: 0, duration: 8); k.media = "m3"; c.clips.append(k) } }
        #expect(beats(q) == beats(p))
        q = change(q) { $0.edit("main") { c in c.clips[c.index("o")!].start = 0.9 } }
        #expect(beats(q) == beats(p))
        // Where nothing else plays, it brings its own.
        q = change(p) { q in q.edit("main") { c in var k = Clip(id: "o", kind: .audio, name: "o", lane: -1, start: 6, duration: 1); k.media = "m3"; c.clips.append(k) } }
        #expect(beats(q) == beats(p) + [6.1, 6.5, 6.9])
        // The sound of a video isn't the music, also when a beat was found in it.
        p.media[0].beats = [0.2, 1.2, 2.2, 3.2]
        q = change(p) { q in q.edit("main") { c in var k = c.clips[0]; k.id = "v2"; k.start = 8; c.clips.append(k) } }
        #expect(beats(q) == beats(p))
    }

    /// Silent for a while, or switched off, it keeps them. And taken out of the project with its file it leaves none.
    @Test func mutedAndRemoved() {
        let p = project()
        #expect(beats(change(p) { song(&$0) { $0.muted = true; $0.enabled = false } }) == beats(p))
        #expect(beats(change(p) { _ = $0.edit("main") { $0.clips.removeLast() }; $0.media.removeLast() }) == [])
        // (Another recording of the same song: the beats stay where they were heard.)
        #expect(beats(change(p) { $0.media[1] = MediaItem(id: "m2", name: "Song", kind: .audio, path: "/other.wav", duration: 21) }) == beats(p))
    }

    /// The first picture is cut out and all beats would move up with the rest, but the song stays where it is.
    @Test func timeThatIsCutOut() {
        var p = project()
        song(&p) { $0.start = 0 }
        p.comps[0].markers = []
        Timeline.markBeats(p.media[1].beats!, of: "m2", in: &p)
        let was = beats(p)
        let q = change(p) { q in q.edit("main") { c in c.clips[0].duration = 7; for i in c.markers.indices { c.markers[i].t = max(0, c.markers[i].t - 1) } } }
        #expect(beats(q) == was)
    }

    @Test func whatPeopleDidStays() {
        var p = project()
        // Taken off and put elsewhere.
        p.comps[0].markers.remove(at: 1)
        p.comps[0].markers[1].t = 2.2
        #expect(beats(p) == [1, 2.2, 2.5, 3, 3.5, 4, 4.5])
        var q = change(p) { song(&$0) { $0.start = 2 } }
        #expect(beats(q) == [2, 3.2, 3.5, 4, 4.5, 5, 5.5])
        // Cut in two, what is off stays off.
        q = change(p) { q in q.edit("main") { c in var k = c.clip("s")!; k.id = "s2"; k.start = 1.3; k.sourceIn = 0.8; k.duration = 3.7; c.clips[1].duration = 0.3; c.clips.append(k) } }
        #expect(beats(q) == beats(p))
        // Tapped by hand, over a song without beats: they go along, too, and don't get lost with it. Slowed and back they are where they were.
        p.media[1].beats = nil
        p.comps[0].markers = [1.1, 1.7, 2.3, 9.5].enumerated().map { Marker(id: "b\($0)", t: $1, kind: .beat) }
        q = change(p) { song(&$0) { $0.start = 2 } }
        #expect(beats(q) == [2.1, 2.7, 3.3, 9.5])
        q = p
        for i in 1...40 { q = change(q) { song(&$0) { $0.speed = 1 - Double(i) / 80; $0.duration = 4 / $0.speed } } }
        for i in 1...40 { q = change(q) { song(&$0) { $0.speed = 0.5 + Double(i) / 80; $0.duration = 4 / $0.speed } } }
        #expect(beats(q) == [1.1, 1.7, 2.3, 9.5])
        #expect(beats(change(p) { $0.edit("main") { $0.clips.removeAll { $0.id == "s" } } }) == [1.1, 1.7, 2.3, 9.5])
        // They have nothing to do with the video.
        #expect(beats(change(p) { $0.edit("main") { $0.clips[0].start = 1 } }) == [1.1, 1.7, 2.3, 9.5])
    }

    /// Along a speed curve they are where the source gets to them.
    @Test func alongATimeCurve() {
        let q = change(project()) { song(&$0) { k in k.props["timeRemap"] = Prop(.number(0.5), keys: [Keyframe(0, .number(0.5)), Keyframe(2, .number(1.5)), Keyframe(4, .number(4.5))]) } }
        #expect(beats(q) == [1, 2, 3, 3.333, 3.667, 4, 4.333, 4.667] && bars(q) == [3.333, 4.667])
    }

    /// Clips that are nested without their music still know its beats, and go on doing so.
    @Test func nestedClipsHaveThem() {
        func nested(_ p: Project, _ q: inout Project) {
            var inner = Comp(id: "n", name: "Nested", width: 1920, height: 1080, fps: 30)
            inner.clips = [p.comps[0].clips[0]]
            q.comps.append(inner)
            q.edit("main") { c in var k = Clip(id: "g", kind: .comp, name: "Nested", lane: 0, start: 0, duration: 8); k.comp = "n"; c.clips[0] = k }
        }
        let p = project(), q = change(p) { nested(p, &$0) }
        #expect(beats(q, 1) == beats(p) && bars(q, 1) == bars(p) && beats(q) == beats(p))
        // The song is moved, then the nested clip.
        var r = change(q) { song(&$0) { $0.start = 2 } }
        #expect(beats(r, 1) == beats(p).map { $0 + 1 })
        r = change(r) { $0.edit("main") { $0.clips[0].sourceIn = 0.5; $0.clips[0].duration = 7 } }
        #expect(beats(r, 1) == beats(p).map { $0 + 1.5 })
        // Nested first, then found.
        var bare = project()
        bare.comps[0].markers = []
        bare = change(bare) { nested(p, &$0) }
        #expect(beats(bare, 1) == [])
        bare = change(bare) { Timeline.markBeats($0.media[1].beats!, of: "m2", in: &$0) }
        #expect(beats(bare, 1) == beats(p))
        #expect(beats(change(bare) { $0.edit("main") { $0.markers = [] } }, 1) == [])
        // What somebody took off in there stays off, until the beats are found again.
        r = change(q) { _ = $0.edit("n") { $0.markers = [] } }
        r = change(r) { song(&$0) { $0.start = 2 } }
        #expect(beats(r, 1) == [])
        r = change(r) { mark(&$0) }
        #expect(beats(r, 1) == beats(p).map { $0 + 1 })
        // Nested together with its music it has them, too, and they go along with that in there.
        let own = change(p) { q in nested(p, &q); q.edit("n") { $0.clips.append(p.comps[0].clips[1]) }; q.edit("main") { $0.clips.removeAll { $0.id == "s" } } }
        #expect(beats(own) == beats(p) && beats(own, 1) == beats(p) && bars(own, 1) == bars(p))
        r = change(own) { $0.edit("n") { $0.clips[1].start = 2 } }
        #expect(beats(r) == beats(p).map { $0 + 1 } && beats(r, 1) == beats(r))
        // Half as fast, which is seen only from outside.
        r = change(own) { $0.edit("main") { $0.clips[0].speed = 0.5; $0.clips[0].duration = 16 } }
        #expect(beats(r) == [2, 3, 4, 5, 6, 7, 8, 9] && beats(r, 1) == beats(p))
        // Taken apart again.
        r = change(own) { _ = Timeline.unnest("g", in: "main", &$0) }
        #expect(r.comps.count == 1 && beats(r) == beats(p) && bars(r) == bars(p))
    }

    /// A nested clip that was cut in two has the beats over each of its parts. Of two that show the same, the first counts.
    @Test func nestedClipsInSeveralPlaces() {
        func parts(_ p: inout Project, _ list: [(start: Double, from: Double, long: Double)]) {
            p.edit("main") { c in
                c.clips.removeAll { $0.kind == .comp }
                for (i, x) in list.enumerated() { var k = Clip(id: "g\(i)", kind: .comp, name: "Nested", lane: 0, start: x.start, duration: x.long); k.comp = "n"; k.sourceIn = x.from; c.clips.append(k) }
            }
        }
        var p = project()
        p.comps.append(Comp(id: "n", name: "Nested", width: 1920, height: 1080, fps: 30))
        p.comps[1].clips = [p.comps[0].clips[0]]
        p.comps[0].clips.removeFirst()
        var q = change(p) { parts(&$0, [(0, 0, 8)]) }
        #expect(beats(q, 1) == beats(p))
        q = change(q) { parts(&$0, [(0, 0, 3.2), (3.2, 3.2, 4.8)]) }
        #expect(beats(q, 1) == beats(p))
        // The second part is moved two seconds on.
        q = change(q) { parts(&$0, [(0, 0, 3.2), (5.2, 3.2, 4.8)]) }
        #expect(beats(q, 1) == [1, 1.5, 2, 2.5, 3])
        q = change(q) { parts(&$0, [(0, 0, 8), (8, 0, 8)]) }
        #expect(beats(q, 1) == beats(p))
        #expect(beats(change(q) { song(&$0) { $0.start = 6 } }, 1) == [6, 6.5, 7, 7.5])
        #expect(Timeline.outside("n", at: 3, in: q)?.t == 3 && Timeline.outside("n", at: 9, in: q) == nil && Timeline.outside("main", at: 3, in: q) == nil)
    }

    /// Whatever is done to a film, its beats are where they would be marked anew, and doing nothing changes nothing.
    @Test func afterAnyEdit() {
        for seed in 0..<60 {
            var d = Dice(seed), p = InvariantTests.film(&d)
            let i = p.media.firstIndex { $0.kind == .audio }!
            p.media[i].beats = (0..<120).map { Double($0) * 0.53 + 0.2 }
            p.media[i].bars = stride(from: 1, to: 120, by: 4).map { p.media[i].beats![$0] }
            mark(&p)
            for _ in 0..<10 where !p.comps[0].clips.isEmpty {
                let was = p, e = InvariantTests.edit(&p, &d)
                Timeline.beatsFollow(from: was, to: &p)
                var anew = p, again = p
                for c in anew.comps.indices { anew.comps[c].markers = [] }
                mark(&anew)
                let faults = Invariants.faults(p, rounded: true)
                guard p.comps.indices.allSatisfy({ beats(p, $0) == beats(anew, $0) && bars(p, $0) == bars(anew, $0) }), faults.isEmpty else {
                    func apart(_ i: Int) -> String { "\(p.comps[i].id) has \(beats(p, i).filter { !beats(anew, i).contains($0) }), lacks \(beats(anew, i).filter { !beats(p, i).contains($0) })" }
                    Issue.record("\(seed), \(e.what): \(p.comps.indices.map(apart)) \(faults)")
                    return
                }
                Timeline.beatsFollow(from: was, to: &again)
                #expect(again == p, "\(seed), \(e.what)")
            }
        }
    }

    /// Also when beats are tapped and taken off in between, and found in other files: no mark is there twice, all are in order, and following once more changes nothing.
    @Test func afterAnyEditByHand() {
        for seed in 0..<100 {
            var d = Dice(seed), p = InvariantTests.film(&d)
            let i = p.media.firstIndex { $0.kind == .audio }!
            p.media[i].beats = (0..<120).map { Double($0) * 0.53 + 0.2 }
            mark(&p)
            for n in 0..<10 where !p.comps[0].clips.isEmpty {
                var was = p, what = "a beat by hand"
                if d.chance(0.3) {
                    let c = d.pick(p.comps), t = c.snapToFrame(d.number(0...max(1, c.duration)))
                    if d.chance(0.5), let m = c.markers.randomElement(using: &d) { p.edit(c.id) { $0.markers.removeAll { $0.id == m.id } } }
                    if !c.markers.contains(where: { abs($0.t - t) < c.frame / 2 }) { let id = p.newID("b"); p.edit(c.id) { $0.markers = ($0.markers + [Marker(id: id, t: t, name: "tap\(n)", kind: .beat)]).sorted { $0.t < $1.t } } }
                    Timeline.beatsFollow(from: was, to: &p)
                    was = p
                }
                what = InvariantTests.edit(&p, &d, more: true).what
                // (It puts its own beats at the end, which no command does.)
                for c in p.comps { p.edit(c.id) { $0.markers.sort { $0.t < $1.t } } }
                Timeline.beatsFollow(from: was, to: &p)
                let faults = Invariants.faults(p, rounded: true)
                #expect(faults.isEmpty && p.comps.allSatisfy { c in zip(c.markers, c.markers.dropFirst()).allSatisfy { $0.t <= $1.t } }, "\(seed), \(what): \(faults)")
                var again = p
                Timeline.beatsFollow(from: was, to: &again)
                #expect(again == p, "\(seed), \(what)")
            }
        }
    }

    /// One frame has one mark: a beat tapped right next to a found one is on its frame once the song is four times as fast.
    @Test func twoOnOneFrameAreOne() {
        let p = change(project()) { $0.edit("main") { $0.markers = ($0.markers + [Marker(id: "tap", t: 2 + 1 / 30, kind: .beat)]).sorted { $0.t < $1.t } } }
        #expect(beats(p).count == 9)
        let q = change(p) { song(&$0) { $0.speed = 4; $0.duration = 1 } }
        #expect(beats(q).count == 8 && Set(beats(q)).count == 8, "\(beats(q))")
    }

    @Test func aSongDoesNotStickToItsOwnBeats() {
        let p = project()
        #expect(Timeline.beats(with: ["s"], comp: "main", in: p) == Set(p.comps[0].markers.map(\.id)) && Timeline.beats(with: ["v"], comp: "main", in: p).isEmpty)
    }

    /// Eight copies of a composition, with eight of another one in each, twelve deep: looking for the sound in there looks through each of them once.
    @Test func manyNestedOnesAreLookedThroughOnce() {
        var p = project()
        let last = 12
        for n in 0...last {
            var c = Comp(id: "n\(n)", name: "N\(n)", width: 640, height: 360, fps: 30)
            for i in 0..<8 {
                var k = Clip(id: "n\(n)-\(i)", kind: n == last ? .video : .comp, name: "", lane: 0, start: Double(i), duration: 1)
                if n == last { k.media = "m1" } else { k.comp = "n\(n + 1)" }
                c.clips.append(k)
            }
            p.comps.append(c)
        }
        let top = p.comp("n0")!, bottom = p.comp("n\(last)")!
        #expect(!p.isHeard(top) && !p.hears(bottom) && p.heardFiles(top.clips, in: top).isEmpty && p.music(for: bottom).isEmpty)
        #expect(Timeline.markBeats([0.5], of: "m2", in: &p) == 1)
        p.media[0].hasAudio = true
        #expect(p.isHeard(top) && p.hears(bottom) && p.heardFiles(top.clips, in: top) == ["m1"] && p.music(for: top).map(\.id) == ["m1"])
    }
}
