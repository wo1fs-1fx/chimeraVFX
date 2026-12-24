@testable import EditCore
import Foundation
import Testing

@Suite struct TimelineTests {
    /// Three 4-second clips from a 20-second video on the main lane, and a title over the second one.
    func project(magnetic: Bool = true) -> Project {
        var p = Project(id: "p", name: "Test")
        p.media = [MediaItem(id: "m1", name: "Take", kind: .video, path: "/x.mov", duration: 20, width: 1920, height: 1080, fps: 30, hasAudio: true)]
        p.comps[0].magnetic = magnetic
        for i in 0..<3 {
            var c = Clip(id: "c\(i + 1)", kind: .video, name: "Take \(i + 1)", lane: 0, start: Double(i) * 4, duration: 4)
            c.media = "m1"
            c.sourceIn = 5
            p.comps[0].clips.append(c)
        }
        p.comps[0].clips.append(Clip(id: "t1", kind: .text, name: "Title", lane: 1, start: 5, duration: 2))
        return p
    }

    func starts(_ p: Project) -> [String: Double] { Dictionary(uniqueKeysWithValues: p.comps[0].clips.map { ($0.id, ($0.start * 1000).rounded() / 1000) }) }

    @Test func bladeKeepsContentAndKeyframes() {
        var p = project()
        p.comps[0].clips[0].props["opacity"] = Prop(0, keys: [Keyframe(0, 0), Keyframe(4, 100)])
        p.comps[0].clips[0].effects = [Effect(id: "e9", type: "blur")]
        let right = Timeline.blade("c1", at: 1.5, comp: "main", in: &p)!
        let a = p.comps[0].clip("c1")!, b = p.comps[0].clip(right)!
        #expect(a.duration == 1.5 && b.start == 1.5 && b.duration == 2.5)
        #expect(b.sourceIn == 6.5)
        // The fade carries on through the cut.
        #expect(abs(b.prop("opacity").keyed(at: 0, path: false).number - 37.5) < 0.01)
        #expect(b.effects[0].id != "e9")
        #expect(Timeline.blade("c1", at: 9, comp: "main", in: &p) == nil)
    }

    @Test func magneticTrimRipples() {
        var p = project()
        Timeline.trim("c1", atStart: false, to: 3, comp: "main", in: &p)
        #expect(starts(p) == ["c1": 0, "c2": 3, "c3": 7, "t1": 4])
        Timeline.trim("c1", atStart: true, to: 1, comp: "main", in: &p)
        #expect(p.comps[0].clip("c1")!.sourceIn == 6)
        #expect(starts(p) == ["c1": 0, "c2": 2, "c3": 6, "t1": 3])
    }

    /// When a clip can be seen as it is meant to be.
    @Test func knowsWhereClipsStand() {
        func clip(_ props: [String: [(Double, Double)]], long: Double = 4) -> Clip {
            var k = Clip(id: "a", kind: .text, start: 10, duration: long)
            for (id, keys) in props { k.props[id] = Prop(.number(keys[0].1), keys: keys.map { Keyframe($0.0, .number($0.1)) }) }
            return k
        }
        func stands(_ k: Clip) -> [Double] { let r = k.settled(frame: 1 / 30); return [r.lowerBound, r.upperBound].map { ($0 * 100).rounded() / 100 } }
        #expect(stands(clip([:])) == [0, 4])
        #expect(stands(clip(["opacity": [(0, 0), (0.5, 100)]])) == [0.5, 4] && stands(clip(["opacity": [(3.4, 100), (4, 0)]])) == [0, 3.4])
        #expect(stands(clip(["opacity": [(0, 0), (0.5, 100), (3.5, 100), (4, 0)], "rotation": [(0, -20), (0.8, 0), (3.2, 0), (4, 20)]])) == [0.8, 3.2])
        // It begins late, letters come one after the other on beats, and it drifts all the time.
        #expect(stands(clip(["opacity": [(1, 0), (1.5, 100)], "rotation": [(0, 0), (4, 5)]])) == [1.5, 4])
        var beats = clip(["reveal": [(0, 25), (0.5, 50), (1, 75), (1.5, 100)]])
        for i in 0..<4 { beats.props["reveal"]!.keys[i].out = .hold }
        #expect(stands(beats) == [1.5, 4])
        // Too short for both.
        #expect(stands(clip(["opacity": [(0, 0), (0.4, 100)], "rotation": [(0.1, 0), (0.5, 9)]], long: 0.5)) == [0.25, 0.25])
    }

    /// What a clip does as it arrives and as it leaves goes along with its edges. What happens in between, or follows something in the picture, stays.
    @Test func movementsKeepToTheirEdges() {
        /// When its keyframes are after the edges were dragged by this much.
        func times(_ t: [Double], _ v: [Double], start: Double = 0, end: Double = 0) -> [Double] {
            var p = project()
            p.comps[0].clips[3] = Clip(id: "t1", kind: .text, name: "Title", lane: 1, start: 5, duration: t[t.count - 1])
            p.comps[0].clips[3].props["rotation"] = Prop(.number(v[0]), keys: zip(t, v).map { Keyframe($0, .number($1)) })
            let k = p.comps[0].clips[3]
            Timeline.trim("t1", atStart: start != 0, to: start != 0 ? k.start + start : k.end + end, comp: "main", in: &p)
            return p.comps[0].clip("t1")!.prop("rotation").keys.map { ($0.t * 100).rounded() / 100 }
        }
        #expect(times([0, 0.5, 3.5, 4], [0, 9, 9, 0], end: 6) == [0, 0.5, 9.5, 10] && times([0, 0.5, 3.5, 4], [0, 9, 9, 0], start: 1) == [0, 0.5, 2.5, 3])
        // Slowly on between the two, in a short clip. Then one way from end to end, and one that begins in the middle.
        #expect(times([0, 0.2, 0.4, 0.6, 1.5, 1.7, 2], [0, 11, 9, 10, 12, 13, 0], end: 3) == [0, 0.2, 0.4, 0.6, 4.5, 4.7, 5])
        #expect(times([0, 4], [0, 9], end: 2) == [0, 6] && times([2, 2.5, 4], [0, 9, 9], end: 2) == [2, 2.5, 6])
        // A jump in the middle, and music that makes way for a voice.
        #expect(times([0, 0.5, 2, 2.3, 2.6, 4.5, 5], [0, 9, 9, 12, 9, 9, 0], end: 3) == [0, 0.5, 2, 2.3, 2.6, 7.5, 8])
        #expect(times([6, 6.3, 12, 12.3, 20, 20.3, 24], [0, -12, -12, 0, 0, -12, -12], end: -2) == [6, 6.3, 12, 12.3, 20, 20.3, 22])
        let path = (0...8).map { Double($0) / 2 }, way = path.map { $0 * $0 }
        #expect(times(path, way, end: -1) == path && times(path, way, start: 1) == path.map { $0 - 1 })
        // Too short for both, they get quicker.
        #expect(times([0, 0.5, 3.5, 4], [0, 9, 9, 0], end: -3.5) == [0, 0.25, 0.25, 0.5])
    }

    /// One half of a clip that was cut in two, dragged out to where the other one was: it comes and goes as it did before the cut.
    @Test func whatWasCutOffComesBack() {
        for left in [true, false] {
            var p = project()
            p.comps[0].clips[3] = Clip(id: "t1", kind: .text, name: "Title", lane: 1, start: 5, duration: 5)
            let fade = zip([0, 0.5, 4.5, 5], [0, 100, 100, 0]).map { Keyframe($0, .number($1)) }
            p.comps[0].clips[3].props["opacity"] = Prop(100, keys: fade)
            guard let right = Timeline.blade("t1", at: 8, comp: "main", in: &p) else { Issue.record("not cut"); return }
            let id = left ? "t1" : right
            Timeline.lift([left ? right : "t1"], comp: "main", in: &p)
            Timeline.trim(id, atStart: !left, to: left ? 10 : 5, comp: "main", in: &p)
            let k = p.comps[0].clip(id)
            #expect(k?.start == 5 && k?.end == 10 && zip(k?.prop("opacity").keys ?? [], fade).allSatisfy { abs($0.t - $1.t) < 1e-9 && $0.v == $1.v }, "\(left)")
        }
    }

    @Test func trimStopsAtSourceAndNeighbours() {
        var p = project(magnetic: false)
        Timeline.trim("c1", atStart: false, to: 30, comp: "main", in: &p)
        #expect(p.comps[0].clip("c1")!.duration == 4)
        Timeline.trim("c3", atStart: false, to: 40, comp: "main", in: &p)
        #expect(p.comps[0].clip("c3")!.duration == 15)
        Timeline.trim("c3", atStart: true, to: 100, comp: "main", in: &p)
        #expect(p.comps[0].clip("c3")!.duration > 0.03)
    }

    @Test func deleteClosesTheGap() {
        var p = project()
        Timeline.remove(["c2"], comp: "main", in: &p)
        #expect(starts(p) == ["c1": 0, "c3": 4, "t1": 5])
        var q = project(magnetic: false)
        Timeline.remove(["c2"], comp: "main", in: &q)
        #expect(starts(q)["c3"] == 8)
        q = project(magnetic: false)
        Timeline.remove(["c2"], ripple: true, comp: "main", in: &q)
        #expect(starts(q)["c3"] == 4)
    }

    @Test func movingReordersTheMainLane() {
        var p = project()
        Timeline.move(["c1"], by: 5, lanes: 0, comp: "main", in: &p)
        #expect(starts(p)["c2"] == 0 && starts(p)["c1"] == 4 && starts(p)["c3"] == 8)
        // The title was over c2, and stays over it.
        #expect(starts(p)["t1"] == 1)
    }

    @Test func aMainClipThatHasntMovedStays() {
        for id in ["c1", "c2", "c3"] {
            var p = project()
            let before = starts(p)
            Timeline.move([id], by: 0, lanes: 0, comp: "main", in: &p)
            #expect(starts(p) == before)
            Timeline.move([id], by: 0.4, lanes: 0, comp: "main", in: &p)
            #expect(starts(p) == before)
        }
        var p = project()
        let before = starts(p)
        Timeline.move(["c1", "c3"], by: 0.4, lanes: 0, comp: "main", in: &p)
        #expect(starts(p) == before)
    }

    @Test func aLongClipGoesBeforeAShortOne() {
        var p = project()
        p.comps[0].clips[0].duration = 1
        p.comps[0].clips[1].start = 1
        p.comps[0].clips[1].duration = 15
        p.comps[0].clips[2].start = 16
        // It can't go further left than the start: that has to be enough.
        Timeline.move(["c2"], by: -1, lanes: 0, comp: "main", in: &p)
        #expect(starts(p)["c2"] == 0 && starts(p)["c1"] == 15 && starts(p)["c3"] == 16)
    }

    @Test func whatLiesOverAMainClipGoesAlong() {
        var p = project()
        // Its sound is linked, a title lies over it, another title stands where that one will land.
        p.comps[0].clips[1].link = "l1"
        var a = Clip(id: "a1", kind: .audio, name: "Take 2", lane: -1, start: 4, duration: 4)
        a.link = "l1"
        p.comps[0].clips.append(a)
        p.comps[0].clips.append(Clip(id: "t2", kind: .text, name: "Over 3", lane: 1, start: 8.5, duration: 3))
        Timeline.move(["c2", "a1"], by: 4.2, lanes: 0, comp: "main", in: &p)
        let s = starts(p)
        #expect(s["c3"] == 4 && s["c2"] == 8 && s["a1"] == 8 && s["t1"] == 9 && s["t2"] == 4.5)
        #expect(p.comps[0].clip("a1")!.lane == -1)
        // Out of the main lane it goes where it is put, and the sound with it, on its own lane.
        Timeline.move(["c2", "a1"], by: 2, lanes: 3, comp: "main", in: &p)
        #expect(p.comps[0].clip("c2")!.lane == 3 && p.comps[0].clip("c2")!.start == 10)
        #expect(p.comps[0].clip("a1")!.lane == -1 && p.comps[0].clip("a1")!.start == 10)
    }

    @Test func musicFromTheStartStaysThere() {
        var p = project()
        p.comps[0].clips.append(Clip(id: "a1", kind: .audio, lane: -1, start: 0, duration: 12))
        p.comps[0].clips.append(Clip(id: "t0", kind: .text, lane: 1, start: 0, duration: 2))
        Timeline.move(["c3"], by: -20, lanes: 0, comp: "main", in: &p)
        #expect(starts(p)["c3"] == 0 && starts(p)["c1"] == 4 && starts(p)["a1"] == 0 && starts(p)["t0"] == 4)
        Timeline.move(["c3"], by: 20, lanes: 0, comp: "main", in: &p)
        #expect(starts(p)["c3"] == 8 && starts(p)["c1"] == 0 && starts(p)["a1"] == 0 && starts(p)["t0"] == 0)
    }

    @Test func soundStaysBelow() {
        var p = project()
        p.comps[0].clips.append(Clip(id: "a1", kind: .audio, lane: -2, start: 1, duration: 4))
        Timeline.move(["a1"], by: 0, lanes: 5, comp: "main", in: &p)
        #expect(p.comps[0].clip("a1")!.lane == -1)
    }

    @Test func trimmingAStartKeepsTitlesOnTheirMoment() {
        var p = project()
        Timeline.trim("c2", atStart: true, to: 4.5, comp: "main", in: &p)
        #expect(starts(p)["t1"] == 4.5 && starts(p)["c3"] == 7.5)
        Timeline.trim("c2", atStart: true, to: 3, comp: "main", in: &p)
        #expect(starts(p)["t1"] == 5.5)
        // Its moment is gone: it waits at the start.
        Timeline.trim("c2", atStart: true, to: 7, comp: "main", in: &p)
        #expect(starts(p)["t1"] == 4)
    }

    @Test func clipsNeverLieOverEachOther() {
        var p = project()
        p.comps[0].clips[3].start = 3.5
        p.comps[0].clips[3].duration = 1
        p.comps[0].clips.append(Clip(id: "t2", kind: .text, lane: 1, start: 4.6, duration: 2))
        Timeline.trim("c1", atStart: false, to: 3, comp: "main", in: &p)
        #expect(starts(p)["t1"] == 3.5 && starts(p)["t2"] == 3.6)
        #expect(p.comps[0].clip("t1")!.lane == 1 && p.comps[0].clip("t2")!.lane == 2)
    }

    @Test func movingFloatsToAFreeLane() {
        var p = project()
        p.comps[0].clips.append(Clip(id: "s1", kind: .shape, name: "Box", lane: 1, start: 0, duration: 2))
        Timeline.move(["s1"], by: 4.5, lanes: 0, comp: "main", in: &p)
        let s = p.comps[0].clip("s1")!
        #expect(s.lane == 2 && s.start == 4.5)
    }

    @Test func placing() {
        var p = project()
        var c = p.comps[0]
        let k = Timeline.place(Clip(id: "n1", kind: .image, lane: 0, start: 4.4, duration: 2), .insert, in: &c)
        #expect(k.start == 4)
        #expect(c.clip("c2")!.start == 6)
        let title = Timeline.place(Clip(id: "n2", kind: .text, lane: 1, start: 6.5, duration: 2), .free, in: &c)
        #expect(title.lane == 2)
        Timeline.place(Clip(id: "n3", kind: .audio, lane: -1, start: 0, duration: 9), .free, in: &c)
        let more = Timeline.place(Clip(id: "n4", kind: .audio, lane: -1, start: 3, duration: 9), .free, in: &c)
        #expect(more.lane == -2)
        p.comps[0] = c
    }

    /// A lane between others takes the names and switches of those above it along.
    @Test func roomBetweenLanes() {
        var c = project().comps[0]
        c.clips.append(Clip(id: "s1", kind: .shape, name: "Box", lane: 2, start: 0, duration: 2))
        c.lanes = [0: Lane(locked: true), 1: Lane(name: "Words"), 2: Lane(name: "Boxes", hidden: true)]
        let before = c
        Timeline.openLane(2, in: &c)
        #expect(c.clip("s1")!.lane == 3 && c.lanes == [0: Lane(locked: true), 1: Lane(name: "Words"), 3: Lane(name: "Boxes", hidden: true)])
        #expect(c.clips.filter { $0.id != "s1" }.map(\.lane) == before.clips.filter { $0.id != "s1" }.map(\.lane))
        // The main lane is always there.
        c = before
        Timeline.openLane(0, in: &c)
        #expect(c == before)
    }

    @Test func overwriteCutsWhatIsUnderneath() {
        var p = project(magnetic: false)
        var c = p.comps[0]
        Timeline.place(Clip(id: "n1", kind: .solid, lane: 0, start: 5, duration: 1), .overwrite, in: &c)
        let main = Timeline.lane(0, of: c)
        #expect(main.map(\.start) == [0, 4, 5, 6, 8])
        #expect(main[3].sourceIn == 7)
        p.comps[0] = c
    }

    /// Beyond the end of the magnetic main lane a clip joins the last one, and what lies there by itself stays where it is, locked or not.
    @Test func overwritingBeyondTheEndJoins() {
        var c = project().comps[0]
        let end = Timeline.lane(0, of: c).last?.end ?? 0
        c.clips.append(Clip(id: "t", kind: .text, lane: 1, start: end + 3, duration: 1))
        let k = Timeline.place(Clip(id: "n1", kind: .solid, lane: 0, start: end + 2, duration: 5), .overwrite, in: &c)
        #expect(k.start == end && c.clip("t")?.start == end + 3, "\(k.start), \(c.clip("t")?.start ?? -1)")
    }

    @Test func speedChangesLength() {
        var p = project()
        p.comps[0].clips[1].props["opacity"] = Prop(0, keys: [Keyframe(0, 0), Keyframe(4, 100)])
        Timeline.setSpeed("c2", 2, comp: "main", in: &p)
        let k = p.comps[0].clip("c2")!
        #expect(k.duration == 2 && k.sourceTime(at: 1) == 7)
        #expect(k.props["opacity"]!.keys[1].t == 2)
        #expect(starts(p)["c3"] == 6)
    }

    /// A source can end between two frames of the timeline, a clip can't.
    @Test func edgesStopOnWholeFrames() {
        var p = project()
        p.media[0].duration = 9.345
        Timeline.trim("c1", atStart: false, to: 60, comp: "main", in: &p)
        #expect(abs(p.comps[0].clip("c1")!.duration - 130.0 / 30) < 1e-9)
        #expect(starts(p)["c2"] == 4.333)
        p.comps[0].clips[1].sourceIn = 0.345
        Timeline.trim("c2", atStart: true, to: -60, comp: "main", in: &p)
        #expect(abs(p.comps[0].clip("c2")!.duration - 130.0 / 30) < 1e-9)
        Timeline.trim("c1", atStart: false, to: 2, comp: "main", in: &p)
        Timeline.roll("c1", "c2", to: 60, comp: "main", in: &p)
        let cut = p.comps[0].clip("c1")!.end
        #expect(abs(p.comps[0].snapToFrame(cut) - cut) < 1e-9 && abs(p.comps[0].clip("c2")!.start - cut) < 1e-9)
    }

    @Test func rollAndSlip() {
        var p = project()
        Timeline.roll("c1", "c2", to: 5, comp: "main", in: &p)
        #expect(p.comps[0].clip("c1")!.duration == 5 && p.comps[0].clip("c2")!.sourceIn == 6 && p.comps[0].clip("c2")!.end == 8)
        Timeline.slip("c3", by: -20, comp: "main", in: &p)
        #expect(p.comps[0].clip("c3")!.sourceIn == 0)
    }

    @Test func transitionWindows() {
        var p = project()
        p.comps[0].clips[1].transitionIn = Transition(type: "dissolve", duration: 1)
        p.comps[0].clips[0].transitionIn = Transition(type: "fade", duration: 0.5)
        p.comps[0].clips[2].transitionOut = Transition(type: "fade", duration: 0.5)
        let w = Timeline.transitions(p.comps[0])
        #expect(w.count == 3)
        let cut = w.first { $0.from == "c1" && $0.to == "c2" }!
        #expect(cut.start == 3.5 && cut.end == 4.5 && abs(cut.progress(at: 4) - 0.5) < 1e-6)
        #expect(w.contains { $0.from == nil && $0.to == "c1" && $0.start == 0 })
        #expect(w.contains { $0.from == "c3" && $0.to == nil && $0.end == 12 })
    }

    /// Two whole files side by side: a transition between them shows more of both than there is. Their pictures slow down for it. They
    /// never stop where there is a way left, jump or go back, and are where they always were before and after it.
    @Test func transitionsWithoutFootageBeyondTheCut() {
        let f = 1.0 / 30
        for align in Transition.Align.allCases { for reversed in [false, true] { for nested in [false, true] {
            var p = project()
            p.comps[0].fps = 30
            p.media[0].duration = 4
            var inner = Comp(id: "in", name: "In")
            inner.clips = [Clip(id: "s", kind: .solid, name: "", lane: 0, start: 0, duration: 4)]
            p.comps.append(inner)
            for i in 0..<3 { p.comps[0].clips[i].sourceIn = 0; p.comps[0].clips[i].reversed = reversed; if nested { p.comps[0].clips[i].kind = .comp; p.comps[0].clips[i].comp = "in" } }
            let was = Evaluator(project: p, comp: p.comps[0])
            p.comps[0].clips[1].transitionIn = Transition(type: "dissolve", duration: 1, align: align)
            let c = p.comps[0], e = Evaluator(project: p, comp: c), w = Timeline.transitions(c)[0]
            for k in c.clips.prefix(2) {
                let times = (80..<160).map { Double($0) * f }.filter { k.contains($0) || w.contains($0) }
                let shown = times.map { e.pictureTime(k, at: $0 - k.start) }, steps = zip(shown, shown.dropFirst()).map { reversed ? $0 - $1 : $1 - $0 }
                #expect(steps.allSatisfy { $0 > -1e-9 && $0 < f + 1e-9 } && shown.allSatisfy { $0 > -1e-9 && $0 < 4 - f + 1e-9 }, "\(align) \(reversed) \(k.id): \(steps)")
                if align == .center { #expect(zip(times, steps).allSatisfy { !w.contains($0) || $0 > w.end - f * 1.5 || $1 > 0 }, "\(k.id) stops: \(steps)") }
                for (t, s) in zip(times, shown) where !w.contains(t) { #expect(s == was.pictureTime(k, at: t - k.start), "\(k.id) at \(t)") }
            }
        } } }
        // With footage to spare they go on as they are.
        var p = project()
        p.comps[0].clips[1].transitionIn = Transition(type: "dissolve", duration: 1)
        let e = Evaluator(project: p, comp: p.comps[0])
        #expect(e.spread(p.comps[0].clips[0], at: 3.8) == nil && e.spread(p.comps[0].clips[1], at: -0.3) == nil && e.pictureTime(p.comps[0].clips[1], at: -0.3) == 4.7)
    }

    /// What passes in half a frame, whatever the curve; nothing where it stands still or jumps.
    @Test func shutters() {
        func window(_ ease: String) -> TransitionWindow { TransitionWindow(from: "a", to: "b", start: 2, end: 3, transition: Transition(type: "x", duration: 1, ease: ease), owner: "b", atStart: true) }
        let f = 1.0 / 30
        #expect(abs(window("linear").shutter(at: 2.5, frame: f) - f / 2) < 1e-6 && abs(window("easyEase").shutter(at: 2.5, frame: f) - f * 0.75) < 1e-4)
        #expect(window("smooth").shutter(at: 2.5, frame: f) > f && window("snappy").shutter(at: 2, frame: f) == 0 && window("easyEase").shutter(at: 3, frame: f) == 0)
        #expect(stride(from: 2.0, to: 3, by: f).allSatisfy { window("steps").shutter(at: $0, frame: f) == 0 })
    }

    @Test func snapping() {
        var p = project()
        p.comps[0].markers = [Marker(id: "k1", t: 6.03, kind: .beat)]
        let t = Timeline.snapTargets(p.comps[0], playhead: 6.1, moving: ["t1"])
        let s = Timeline.snap([6.0, 8.2], to: t, tolerance: 0.15)!
        #expect(s.target.kind == .beat && abs(s.shift - 0.03) < 1e-9)
        #expect(Timeline.snap([2.0], to: t, tolerance: 0.1) == nil)
        #expect(Timeline.snap([7.95], to: t, tolerance: 0.1)?.target.kind == .clipEdge)
        // The ends of a transition count, unless one of its clips is moving.
        p.comps[0].clips[1].transitionIn = Transition(type: "crossfade", duration: 1)
        func ends(_ moving: Set<ID>) -> [Double] { Timeline.snapTargets(p.comps[0], moving: moving).filter { $0.kind == .transition }.map(\.t) }
        #expect(ends(["t1"]) == [3.5, 4.5] && ends(["c1"]).isEmpty)
    }

    @Test func slideBetweenNeighbors() {
        var p = project()
        p.comps[0].clips.append(Clip(id: "t2", kind: .text, name: "Later", lane: 1, start: 9, duration: 1))
        for (n, l) in [("c1", "l1"), ("c2", "l2")] {
            let k = p.comps[0].clip(n)!, i = p.comps[0].index(n)!
            var s = Clip(id: "s" + n, kind: .audio, lane: -1, start: k.start, duration: k.duration)
            s.media = "m1"; s.sourceIn = k.sourceIn; s.link = l
            p.comps[0].clips[i].link = l
            p.comps[0].clips.append(s)
        }
        let was = p
        #expect(Timeline.slide(["c2"], by: 1, comp: "main", in: &p) == 1)
        // The one before gets longer with its sound, the one after starts later in its source. Its own title and sound go along, that of the next stays.
        #expect(starts(p) == ["c1": 0, "c2": 5, "c3": 9, "t1": 6, "t2": 9, "sc1": 0, "sc2": 5])
        let c = p.comps[0]
        #expect(c.clip("c1")!.duration == 5 && c.clip("sc1")!.duration == 5 && c.clip("c2")!.sourceIn == 5 && c.clip("c3")!.sourceIn == 6 && c.duration == 12)
        // As far as there is source, and a frame of each stays. The first one has nothing before it.
        p = was
        #expect(abs(Timeline.slide(["c2"], by: -10, comp: "main", in: &p) + 4 - 1.0 / 30) < 1e-6)
        p = was
        #expect(Timeline.slide(["c3"], by: 20, comp: "main", in: &p) == 11 && Timeline.slide(["c1"], by: 1, comp: "main", in: &p) == 0)
        p = was
        #expect(Timeline.slide(["c2", "c3"], by: 1, comp: "main", in: &p) == 1 && p.comps[0].clip("c3")!.start == 9 && p.comps[0].clip("c3")!.duration == 4)
        // A locked neighbor doesn't give way, and its cut stays where it is.
        p = was
        p.comps[0].clips[p.comps[0].index("c3")!].locked = true
        let locked = p
        #expect(Timeline.slide(["c2"], by: 1, comp: "main", in: &p) == 0 && Timeline.slide(["c1", "c2"], by: 1, comp: "main", in: &p) == 0)
        Timeline.roll("c2", "c3", to: 7, comp: "main", in: &p)
        #expect(p == locked && Timeline.beside(["c2"], in: p.comps[0]).map(\.id) == ["c1", "c3"])
        // When only the sound of one is locked, that stays.
        p = was
        p.comps[0].clips[p.comps[0].index("sc1")!].locked = true
        let sound = p.comps[0].clip("sc1")
        #expect(Timeline.slide(["c2"], by: 1, comp: "main", in: &p) == 1 && p.comps[0].clip("sc1") == sound && p.comps[0].clip("c1")!.duration == 5)
    }

    /// Thousands of clips that show through each other are more than calls inside of calls can follow.
    @Test func aLongChainOfMattes() async {
        await Task.detached {
            let n = 3000
            var c = Comp(id: "main", name: "Main", width: 64, height: 36, fps: 30)
            c.clips = (0..<n).map { i in
                var k = Clip(id: "c\(i)", kind: .shape, lane: i, start: 0, duration: 4)
                if i + 1 < n { k.matte = Matte(clip: "c\(i + 1)") }
                return k
            }
            let row = Timeline.Row(c.clips)
            #expect(row.owner(c.clips[n - 1])?.id == "c0" && row.owner(c.clips[1])?.id == "c0" && row.owner(c.clips[0]) == nil)
        }.value
    }

    /// A title follows an invisible clip whose keyframes go along with something in the video under it. Whatever is done to that video, they fit
    /// the same pictures afterwards.
    @Test func whatGoesAlongWithAVideoStaysInStep() {
        /// c2 shows its file from 5 to 9 s between 4 and 8 s. What moves in it is at 100 times the time of the file, and swings up and down.
        func height(_ t: Double) -> Double { 60 * sin(2 * t) }
        func film() -> Project {
            var p = project()
            p.edit("main") { c in
                var n = Clip(id: "n1", kind: .null, name: "Spot", lane: 2, start: 4.5, duration: 3.5)
                n.props["position"] = Prop(.point(.zero), keys: stride(from: 5.5, through: 9, by: 0.5).map { t in
                    let e = [Ease(speed: 100, influence: 100 / 3), Ease(speed: 120 * cos(2 * t), influence: 100 / 3)]
                    return Keyframe(t - 5.5, .point(Vec2(100 * t, height(t))), into: .bezier, out: .bezier, intoEase: e, outEase: e)
                })
                n.props["position"]?.split = true
                n.notes = Clip.track(in: c.clip("c2")!)
                c.clips.append(n)
                c.clips[c.index("t1")!].parent = "n1"
            }
            return p
        }
        /// How far titles are from it at most, in frames, and for how long they go along with it.
        func off(_ p: Project) -> (far: Double, long: Double) {
            let c = p.comps[0]
            var far = 0.0, long = 0.0
            for t in c.clips where t.name == "Title" {
                for i in 0..<Int((t.duration * 30).rounded()) {
                    let at = t.start + Double(i) / 30
                    guard let v = c.clips.first(where: { $0.lane == 0 && $0.contains(at) }), v.name == "Take 2", let n = c.clip(t.parent), n.contains(at) else { continue }
                    let s = v.pictureTime(at: at - v.start, frame: 1 / 30)
                    far = max(far, (n.prop("position").keyed(at: at - n.start, path: false).point - Vec2(100 * s, height(s))).length / (Vec2(100, 120).length * v.speed / 30)); long += 1 / 30
                }
            }
            return (far, long)
        }
        func check(_ what: String, _ long: Double, _ change: (inout Project) -> Void) {
            var p = film()
            change(&p)
            let r = off(p)
            // (The clips begin with whole frames.)
            #expect(r.far < 0.55 && abs(r.long - long) < 0.05, "\(what): \(r)")
        }
        check("nothing", 2) { _ in }
        for t in [3, 4.3, 5, 6.5] { check("its start goes to \(t)", t == 6.5 ? 1.5 : 2) { p in Timeline.trim("c2", atStart: true, to: t, comp: "main", in: &p) } }
        check("another place", 2) { p in Timeline.move(["c2"], nextTo: "c1", after: false, comp: "main", in: &p) }
        // (What begins with the part that is gone, and what runs on over it.)
        check("a part of it is taken out", 1.3) { p in _ = Timeline.deleteRange(5.5, 6.2, comp: "main", in: &p) }
        check("a part of it is taken out", 1.5) { p in _ = Timeline.deleteRange(4.8, 5.5, comp: "main", in: &p) }
        for order in [["c2", "t1", "n1"], ["n1", "c2", "t1"]] {
            check("cut twice, the middle deleted", 1.4) { p in
                for t in [5.6, 6.2] {
                    let here = p.comps[0].clips.filter { t > $0.start && t < $0.end }
                    for id in order { if let k = here.first(where: { $0.name == p.comps[0].clip(id)?.name }) { Timeline.blade(k.id, at: t, comp: "main", in: &p) } }
                }
                Timeline.remove(Set(p.comps[0].clips.filter { $0.start > 5.5 && $0.end < 6.3 }.map(\.id)), comp: "main", in: &p)
            }
        }
        func back(_ p: inout Project) { p.edit("main") { Timeline.reverse("c2", in: &$0) } }
        check("backwards", 2) { p in back(&p) }
        check("backwards and forwards again", 2) { p in back(&p); back(&p) }
        check("slipped", 2) { p in Timeline.slip("c2", by: 0.6, comp: "main", in: &p) }
        check("slipped backwards", 2) { p in back(&p); Timeline.slip("c2", by: 0.4, comp: "main", in: &p) }
        for s in [0.5, 1.6, 2] { for keeps in [false, true] { check("\(s) times as fast\(keeps ? ", as long" : "")", min(2, keeps ? 4 / s - 1 : 3 / s)) { p in Timeline.setSpeed("c2", s, keepLength: keeps, comp: "main", in: &p) } } }

        // One with a movement of its own, or that of another video, isn't cut: it waits with all of it.
        for other in [nil, "Goes along with something in the video m9."] {
            var p = film()
            p.edit("main") { $0.clips[$0.index("n1")!].notes = other }
            let was = p.comps[0].clip("n1")?.props
            p.edit("main") { Timeline.reverse("c2", in: &$0) }
            Timeline.trim("c2", atStart: true, to: 6.5, comp: "main", in: &p)
            Timeline.setSpeed("c2", 2, comp: "main", in: &p)
            #expect(p.comps[0].clip("n1")?.props == was && p.comps[0].clip("n1")?.duration == 3.5)
        }
    }

    @Test func liftLeavesAGap() {
        var p = project()
        Timeline.lift(["c2"], comp: "main", in: &p)
        let g = p.comps[0].clips.filter(Timeline.isGap)
        #expect(g.map(\.start) == [4] && g.map(\.duration) == [4])
        #expect(p.comps[0].clip("c3")?.start == 8 && p.comps[0].clip("t1")?.start == 5)
        // At the end there is nothing to keep apart, and nothing follows the gap that was there.
        p.edit("main") { $0.clips[$0.index("t1")!].parent = g[0].id }
        Timeline.lift(["c3"], comp: "main", in: &p)
        #expect(starts(p) == ["c1": 0, "t1": 5] && p.comps[0].clip("t1")?.parent == nil)
        // One that is locked isn't joined with another one.
        p = project()
        Timeline.lift(["c1"], comp: "main", in: &p)
        p.edit("main") { $0.clips[0].locked = true }
        let locked = p.comps[0].clips[0]
        Timeline.lift(["c2"], comp: "main", in: &p)
        #expect(p.comps[0].clips.filter(Timeline.isGap).map(\.start) == [0, 4] && p.comps[0].clip(locked.id) == locked)
    }

    @Test func anotherFileInTheSamePlace() {
        var p = project()
        p.media.append(MediaItem(id: "m2", name: "Short", kind: .video, path: "/s.mov", duration: 6, width: 1920, height: 1080, fps: 30))
        p.comps[0].clips[1].effects = [Effect(id: "e9", type: "blur")]
        Timeline.swap("c2", to: p.media[1], from: 3, comp: "main", in: &p)
        let k = p.comps[0].clip("c2")!
        // From second 3 on it has only 3 seconds left: what comes after moves up.
        #expect(k.media == "m2" && k.sourceIn == 3 && k.duration == 3 && k.effects.count == 1 && p.comps[0].clip("c3")!.start == 7)
    }

    @Test func projectFilesRoundTrip() throws {
        var p = project()
        p.comps[0].lanes[1] = Lane(name: "Titles", muted: true)
        p.comps[0].clips[0].masks = [Mask(id: "k3", props: ["feather": 20])]
        p.comps[0].clips[0].effects = [Effect(id: "e4", type: "vhs", params: ["wear": Prop(20, keys: [Keyframe(0, 0), Keyframe(1, 60)])])]
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let q = try dec.decode(Project.self, from: enc.encode(p))
        #expect(q.comps == p.comps && q.media == p.media)
        // Old or hand-written files with fields missing still open.
        let thin = try dec.decode(Project.self, from: Data(#"{"name":"Hand made","comps":[{"id":"main","clips":[{"id":"a","kind":"text","start":0,"duration":2,"props":{"text":"Hi"}}]}]}"#.utf8))
        #expect(thin.mainComp.clips[0].prop("text").value.text == "Hi")
        #expect(p.newID("c") != "c1")
    }

    /// Looked up quickly for many clips, and only for a moment, they are the same as when all clips are gone through each time.
    @Test func transitionsAreFoundQuickly() {
        var seed: UInt64 = 7
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        for round in 0..<30 {
            var c = Comp(id: "main", name: "Main", fps: [30, 29.97, 24][round % 3])
            for lane in 0..<3 {
                var at = 0
                for i in 0..<(round % 2 == 0 ? 4 : 25) {
                    at += random(3) == 0 ? random(20) : 0
                    let long = 5 + random(40)
                    var k = Clip(id: "c\(lane)-\(i)", kind: .solid, lane: lane, start: c.rate.time(ofFrame: at), duration: c.rate.time(ofFrame: long))
                    if random(2) == 0 { k.transitionIn = Transition(type: "crossfade", duration: Double(1 + random(30)) / 20, align: [.start, .center, .end][random(3)]) }
                    if random(3) == 0 { k.transitionOut = Transition(type: "crossfade", duration: Double(1 + random(30)) / 20, align: [.start, .center, .end][random(3)]) }
                    c.clips.append(k)
                    at += long
                }
            }
            c.clips.sort { ($0.start, $0.id) < ($1.start, $1.id) }
            let all = Timeline.transitions(c)
            for w in all {
                let k = c.clip(w.owner)!, n = Timeline.neighbor(k, after: !w.atStart, in: c)
                #expect((w.atStart ? w.from : w.to) == n?.id)
            }
            func text(_ w: [TransitionWindow]) -> [String] { w.map { "\($0.owner) \($0.atStart) \($0.start) \($0.end) \($0.from ?? "-") \($0.to ?? "-")" } }
            for _ in 0..<40 {
                let t = Double(random(3000)) / 100
                #expect(text(Timeline.transitions(c, near: t).filter { $0.contains(t) }) == text(all.filter { $0.contains(t) }))
            }
        }
    }
}
