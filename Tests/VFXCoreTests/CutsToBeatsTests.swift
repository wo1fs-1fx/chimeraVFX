import Testing
@testable import VFXCore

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
        #expect(Timeline.fitCuts(comp: "main", in: &p) == 3)
        // 1.4 → 1.5; that one ends at 2.8 then → 3; and 5.2 → 5.
        #expect(cuts(p) == [1.5, 3, 5])
        #expect(Timeline.fitCuts(comp: "main", in: &p) == 0)
    }

    @Test func aClipThatIsOverEndsEarlier() {
        var p = project([5.9, 2])
        p.comps[0].clips[0].sourceIn = 0.1
        Timeline.fitCuts(comp: "main", in: &p)
        #expect(cuts(p) == [5.5, 7.5])
    }

    @Test func onlyTheChosenOnesAndNoneThatIsLocked() {
        var p = project([1.4, 1.3, 2.2])
        Timeline.fitCuts(["c2", "c3"], comp: "main", in: &p)
        #expect(cuts(p) == [1.4, 2.5, 4.5])
        p = project([1.4, 1.3])
        p.comps[0].clips[0].locked = true
        #expect(Timeline.fitCuts(comp: "main", in: &p) == 1)
        #expect(cuts(p) == [1.4, 2.5])
        p.comps[0].markers = []
        #expect(Timeline.fitCuts(comp: "main", in: &p) == 0)
    }
}
