@testable import EditCore
import Testing

@Suite struct CutsToBeatsTests {
    /// Clips of these lengths in a row, all from the start of a video of 6 seconds, and a beat every half second.
    func project(_ lengths: [Double], magnetic: Bool = true) -> Project {
        var p = Project(id: "p", name: "Test"), at = 0.0
        p.media = [MediaItem(id: "m1", name: "Take", kind: .video, path: "/x.mov", duration: 6, width: 1920, height: 1080, fps: 30)]
        p.comps[0].magnetic = magnetic
        for (i, d) in lengths.enumerated() {
            var c = Clip(id: "c\(i + 1)", kind: .video, name: "Take", lane: 0, start: at, duration: d)
            c.media = "m1"
            p.comps[0].clips.append(c)
            at += d
        }
        p.comps[0].markers = (0..<40).map { Marker(id: "b\($0)", t: Double($0) / 2, kind: .beat) }
        return p
    }

    func cuts(_ p: Project) -> [Double] { Timeline.lane(0, of: p.comps[0]).map { ($0.end * 1000).rounded() / 1000 } }

    @Test(arguments: [true, false]) func everyCutLandsOnABeat(_ magnetic: Bool) {
        var p = project([1.4, 1.3, 2.2], magnetic: magnetic)
        #expect(Timeline.fitCuts(comp: "main", in: &p) == (3, 0))
        // Each to the one nearest to where it was, 2.7 too: it doesn't matter that the first one got longer.
        #expect(cuts(p) == [1.5, 2.5, 5])
        #expect(Timeline.fitCuts(comp: "main", in: &p) == (0, 0))
    }

    /// Beats that begin a bar are marked as such wherever the song plays; of those that somebody tapped every fourth does.
    @Test func barsAreKnown() {
        var p = project([4])
        p.media.append(MediaItem(id: "m2", name: "Song", kind: .audio, path: "/s.wav", duration: 8))
        var c = Clip(id: "s", kind: .audio, name: "Song", lane: -1, start: 1, duration: 3)
        c.media = "m2"; c.sourceIn = 0.5; c.speed = 2
        p.comps[0].clips.append(c)
        #expect(Timeline.bars(p.comps[0].markers) == stride(from: 0.0, to: 20, by: 2).map { $0 })
        // A song in three: 1 · 2 · 3 · 4 … with bars at 1, 4 and 7, twice as fast on the timeline.
        #expect(Timeline.markBeats((1..<9).map(Double.init), bars: [1, 4, 7], of: "m2", in: &p) == 6)
        let there = p.comps[0].markers.filter { $0.t > 0.99 && $0.t < 4 }
        #expect(there.map(\.t) == [1.25, 1.75, 2.25, 2.75, 3.25, 3.75].map(p.comps[0].snapToFrame) && there.map { $0.bar == true } == [true, false, false, true, false, false])
        #expect(Timeline.bars(p.comps[0].markers) == [1.25, 2.75].map(p.comps[0].snapToFrame))
        #expect(Timeline.snapTargets(p.comps[0]).filter { $0.kind == .bar }.map(\.label) == ["bar 1", "bar 2"])
    }

    @Test func aClipThatIsOverEndsEarlier() {
        var p = project([5.9, 2])
        p.comps[0].clips[0].sourceIn = 0.1
        Timeline.fitCuts(comp: "main", in: &p)
        #expect(cuts(p) == [5.5, 8])
    }

    @Test func onlyTheChosenOnesAndNoneThatIsLocked() {
        var p = project([1.4, 1.3, 2.2])
        Timeline.fitCuts(["c2", "c3"], comp: "main", in: &p)
        #expect(cuts(p) == [1.4, 2.5, 5])
        p = project([1.4, 1.3])
        p.comps[0].clips[0].locked = true
        #expect(Timeline.fitCuts(comp: "main", in: &p) == (1, 0))
        #expect(cuts(p) == [1.4, 2.5])
        p.comps[0].markers = []
        #expect(Timeline.fitCuts(comp: "main", in: &p) == (0, 0))
    }

    /// Faster than the music, every clip gets one beat. After the music, and where only some accents are marked, a cut without one stays.
    @Test func cutsOnlyGoToBeatsNearby() {
        var p = project([0.4, 0.4, 0.4, 0.4])
        Timeline.fitCuts(comp: "main", in: &p)
        #expect(cuts(p) == [0.5, 1, 1.5, 2])
        p = project([1.4, 5, 3])
        p.comps[0].markers.removeAll { $0.t > 2 }
        #expect(Timeline.fitCuts(comp: "main", in: &p) == (1, 1))
        #expect(cuts(p) == [1.5, 6.5, 9.5])
        p = project([1, 1, 1, 1, 1])
        p.comps[0].markers = [Marker(id: "b1", t: 3.2, kind: .beat), Marker(id: "b2", t: 5.1, kind: .beat)]
        #expect(Timeline.fitCuts(comp: "main", in: &p) == (2, 3))
        #expect(cuts(p) == [1, 2, 3.2, 4.2, 5.1])
    }

    /// A title goes along with its picture, and so does a sound on the cut. The song that carries the beats stays, also one that begins later.
    @Test func theMusicStays() {
        var p = project([1.4, 1.3, 2.2])
        p.media.append(MediaItem(id: "m2", name: "Song", kind: .audio, path: "/x.m4a", duration: 30))
        for (id, at, long, lane) in [("song", 1.6, 20.0, -1), ("hit", 2.7, 0.5, -2)] {
            var k = Clip(id: id, kind: .audio, name: id, lane: lane, start: at, duration: long)
            k.media = "m2"
            p.comps[0].clips.append(k)
        }
        p.comps[0].clips.append(Clip(id: "title", kind: .text, name: "Title", lane: 1, start: 1.6, duration: 1))
        Timeline.fitCuts(comp: "main", in: &p)
        let c = p.comps[0]
        #expect(cuts(p) == [1.5, 2.5, 5] && c.clip("song")?.start == 1.6 && c.clip("song")?.lane == -1)
        #expect(abs((c.clip("hit")?.start ?? 0) - 2.5) < 0.01 && abs((c.clip("title")?.start ?? 0) - 1.7) < 0.01)
    }

    /// Sound between the pictures, on the main lane, closes up like them. (It went back to where it had been, and there were gaps.)
    @Test func soundOnTheMainLaneClosesUp() {
        var p = project([1.4, 4, 1.3])
        p.media.append(MediaItem(id: "m2", name: "Talk", kind: .audio, path: "/x.m4a", duration: 30))
        var k = Clip(id: "c2", kind: .audio, name: "Talk", lane: 0, start: 1.4, duration: 4)
        k.media = "m2"
        p.comps[0].clips[1] = k
        Timeline.fitCuts(comp: "main", in: &p)
        let row = Timeline.lane(0, of: p.comps[0])
        #expect(row.map(\.id) == ["c1", "c2", "c3"] && zip(row, row.dropFirst()).allSatisfy { abs($0.end - $1.start) < 1e-6 } && cuts(p) == [1.5, 5.5, 6.5], "\(cuts(p))")
    }

    /// The sound of a picture ends with it, unless it is locked: then nothing changes about it.
    @Test(arguments: [false, true]) func aLockedSoundStaysAsItIs(_ onItsLane: Bool) {
        for locked in [false, true] {
            var p = project([1.4, 1.3])
            p.media.append(MediaItem(id: "m2", name: "Talk", kind: .audio, path: "/x.m4a", duration: 30))
            var s = Clip(id: "s", kind: .audio, name: "Talk", lane: -1, start: 0, duration: 1.4)
            s.media = "m2"; s.link = "l1"; s.locked = locked && !onItsLane
            p.comps[0].clips.append(s)
            p.comps[0].clips[0].link = "l1"
            if locked, onItsLane { p.comps[0].lanes[-1] = Lane(locked: true) }
            Timeline.fitCuts(comp: "main", in: &p)
            #expect(cuts(p) == [1.5, 2.5] && abs((p.comps[0].clip("s")?.duration ?? 0) - (locked ? 1.4 : 1.5)) < 1e-6, "locked \(locked): \(p.comps[0].clip("s")?.duration ?? 0)")
        }
    }
}
