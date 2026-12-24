import AppKit
@testable import ChimeraEditApp
import EditCore
import Foundation
import Testing

/// What the menus and the mouse do with clips on the timeline: linked ones stay in step, and nothing lands between frames.
@MainActor @Suite(.serialized)
struct ClipEditTests {
    /// Three takes on the main lane. The second one has its sound on a lane of its own, and a title over it.
    private func film(magnetic: Bool = true, fps: Double = 30, _ more: (inout Project) -> Void = { _ in }) throws -> AppModel {
        try ModelBench.open(fps: fps) { p in
            p.media = [MediaItem(id: "m1", name: "Take", kind: .video, path: "/take.mov", duration: 60, width: 1280, height: 720, fps: fps, hasAudio: true)]
            func take(_ id: ID, _ a: Double, _ z: Double, _ from: Double, _ kind: ClipKind = .video, lane: Int = 0, link: ID? = nil) -> Clip {
                .plain(id, p.mainComp.snapToFrame(a), p.mainComp.snapToFrame(z), kind, lane: lane) { $0.media = "m1"; $0.sourceIn = from; $0.link = link }
            }
            p.mainComp.magnetic = magnetic
            p.mainComp.clips = [take("a", 0, 4, 10), take("b", 4, 8, 20, link: "l1"), take("c", 8, 12, 30), take("s", 4, 8, 20, .audio, lane: -1, link: "l1"), .plain("t", p.mainComp.snapToFrame(5), p.mainComp.snapToFrame(6), .text, lane: 1)]
            p.counter = 100
            more(&p)
        }
    }
    private func starts(_ m: AppModel) -> [ID: Double] { Dictionary(uniqueKeysWithValues: m.comp.clips.map { ($0.id, $0.start) }) }

    /// Clips that are linked play the same moment of their file, and all of them lie on whole frames.
    private func check(_ m: AppModel, pairs: Int, _ what: String = "", at place: SourceLocation = #_sourceLocation) {
        let c = m.comp
        var n = 0
        for k in c.clips {
            #expect(abs(c.snapToFrame(k.start) - k.start) < 1e-9 && abs(c.snapToFrame(k.duration) - k.duration) < 1e-9, "\(what) \(k.id) \(k.start), \(k.duration) long", sourceLocation: place)
            guard k.kind == .audio, let v = c.clips.first(where: { $0.kind == .video && $0.link == k.link && k.link != nil && $0.start < k.end && $0.end > k.start }) else { continue }
            n += 1
            #expect(abs(k.sourceTime(at: v.start - k.start) - v.sourceTime(at: 0)) < 1e-6 && k.speed == v.speed && abs(k.end - v.end) < 1e-6, "\(what) \(v.id) and \(k.id)", sourceLocation: place)
        }
        #expect(n == pairs, "\(what)", sourceLocation: place)
    }

    /// Which picture of its file a clip shows in each of its frames.
    private func pictures(_ m: AppModel, _ id: ID) -> [Int] {
        let k = m.comp.clip(id)!, r = m.comp.rate
        return (0..<r.nearestFrame(k.duration)).map { r.frame(at: m.evaluator.pictureTime(k, at: r.time(ofFrame: $0)) + 1e-6) }
    }

    // MARK: Menus and keys

    /// With nothing selected it is about what one sees at the playhead, and its sound.
    @Test func atThePlayhead() throws {
        var m = try film()
        m.player.seek(6)
        m.split()
        #expect(m.comp.clips.count == 7)
        check(m, pairs: 2, "split")
        for (start, t, left) in [(true, 5.0, 3.0), (false, 7.0, 3.0)] {
            m = try film()
            m.player.seek(t)
            m.trimToPlayhead(atStart: start)
            #expect(m.comp.clip("b")!.duration == left && m.comp.clip("b")!.start == 4 && m.comp.clip("c")!.start == 7 && m.done.count == 1)
            check(m, pairs: 1, "trim")
        }
        // Between two frames, and where it can't be cut, nothing is left behind.
        m = try film()
        m.player.seek(4)
        m.split()
        #expect(m.comp.clips.count == 5 && m.done.isEmpty && m.project?.counter == 100)
    }

    /// Layers start or end where the playhead is, each lane with its order and what is linked with its sound. The magnetic lane has its own.
    @Test func toThePlayhead() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 10), .plain("b", 1, 3, .shape, lane: 1), .plain("c", 4, 6, .shape, lane: 1), .plain("d", 2, 6, .video, lane: 2) { $0.link = "l" }, .plain("e", 1.5, 6, .audio, lane: -1) { $0.link = "l" }]
        }
        func starts() -> [Double] { ["b", "c", "d", "e"].map { m.comp.clip($0)?.start ?? -1 } }
        m.player.seek(5)
        m.select(["a", "b", "c", "d", "e"])
        m.moveToPlayhead(atStart: true)
        #expect(starts() == [5, 8, 5, 4.5] && m.comp.clip("a")?.start == 0 && m.done.count == 1)
        m.undo()
        m.moveToPlayhead(atStart: false)
        #expect(starts() == [0, 3, 1, 0.5] && m.comp.clips.map(\.lane) == [0, 1, 1, 2, -1])
        m.select("a")
        m.moveToPlayhead(atStart: true)
        #expect(m.done.count == 1)
    }

    @Test func stills() throws {
        let m = try film(fps: 29.97)
        m.player.seek(6)
        m.freeze()
        let still = try #require(m.comp.clips.first { $0.name.hasSuffix("(still)") })
        #expect(m.comp.clips.count == 8 && abs(still.duration - 2) < m.comp.frame && still.lane == 0)
        check(m, pairs: 2)
        // At its very start its first picture is held before it.
        m.undo()
        let start = m.comp.clip("b")!.start
        m.player.seek(start)
        m.freeze()
        let first = try #require(m.comp.clips.first { $0.name.hasSuffix("(still)") })
        #expect(m.comp.clips.count == 6 && abs(first.start - start) < 1e-6 && abs(m.comp.clip("b")!.start - first.end) < 1e-6 && m.selection == [first.id])
        check(m, pairs: 1)
    }

    /// What is selected somewhere else isn't meant by a cut at the playhead, and neither is a clip that only begins or ends there.
    @Test func whichClipsAreMeant() throws {
        let m = try film()
        m.select("a")
        m.player.seek(5)
        m.split()
        #expect(m.comp.clip("b")!.duration == 1 && m.comp.clip("a")!.duration == 4 && m.selection.isEmpty)
        m.undo()
        m.select("b")
        m.player.seek(5)
        m.split()
        // The part after the cut is selected then.
        #expect(!m.selection.isEmpty && m.clips.allSatisfy { $0.start == 5 })
        m.undo()
        m.player.seek(4)
        for start in [true, false] { m.trimToPlayhead(atStart: start) }
        #expect(m.done.isEmpty && m.comp.clip("b")!.duration == 4)
        // While the pointer looks through the clips, that is where commands act.
        m.timeline.skim = 6
        m.split()
        #expect(m.comp.clip("b")!.duration == 2 && m.player.time == 4)
    }

    /// The key for a cut pressed twice cuts once: what lies over and under the cut stays whole, unless it is selected or nothing else is there.
    @Test func aCutIsMadeOnce() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 6), .plain("t", 1, 8, .text, lane: 1), .plain("s", 0, 9, .audio, lane: -1)]
        }
        m.player.seek(3)
        for _ in 1...3 { m.split() }
        for start in [true, false] { m.trimToPlayhead(atStart: start) }
        #expect(m.done.count == 1 && m.comp.clips.count == 4 && m.comp.clip("t")?.duration == 7 && m.comp.clip("s")?.duration == 9)
        #expect(m.toast?.text.contains("select it first") ?? false)
        m.select("t")
        m.split()
        #expect(m.comp.clip("t")?.duration == 2 && m.comp.clip("s")?.duration == 9)
        // Where the picture ends the rest can still be cut off.
        m.select([])
        m.player.seek(6)
        m.trimToPlayhead(atStart: false)
        #expect(m.comp.clips.filter { $0.lane == 1 }.map(\.end).max() == 6)
    }

    /// What shows between the frames of a video: a row of its own in the inspector, one step to undo, and a time remap turns it on.
    @Test func slowMotion() throws {
        let m = try ModelBench.open { p in
            p.media = [MediaItem(id: "m1", name: "Sea", kind: .video, path: "/nowhere/sea.mov", duration: 9)]
            p.mainComp.clips = [.plain("v", 0, 2, .video) { $0.media = "m1" }, .plain("s", 2, 4), .plain("w", 4, 6, .video) { $0.media = "m1" }]
        }
        let desk = Desk(m), row = PanelLine.extra(.slowMotion)
        func ways() -> [SlowMotion] { m.comp.clips.map(\.slowMotion) }
        func lines() throws -> [PanelLine] { desk.fold("time", true); return desk.lines(try #require(m.clip)) }
        m.select("s")
        #expect(try !lines().contains(row))
        m.select(["v", "s"], lead: "v")
        #expect(try lines().contains(row))
        m.setSlowMotion(.blendFrames)
        #expect(ways() == [.blendFrames, .repeatFrames, .repeatFrames] && m.done.count == 1)
        // Copied with the way it moves, not with its effects alone.
        m.select("v"); m.copy()
        m.select("w"); m.pasteAttributes(motion: true)
        #expect(ways() == [.blendFrames, .repeatFrames, .blendFrames])
        // What somebody chose stays when it gets a ramp.
        m.remapTime("w")
        #expect(ways()[2] == .blendFrames && m.comp.clips[2].hasTimeCurve && m.done.count == 3)
        #expect(try lines().filter { [row, .extra(.remap), .setting(.clip, "timeRemap")].contains($0) } == [.extra(.remap), .setting(.clip, "timeRemap"), row])
        // Its slider goes over the nine seconds there are, not over a hundred hours.
        #expect(desk.spec("timeRemap", .clip)?.slider == 0...9 && desk.spec("volume", .clip)?.slider == m.clip?.spec("volume")?.slider)
        m.undo()
        #expect(ways()[2] == .blendFrames && !m.comp.clips[2].hasTimeCurve)
        desk.reset(.time, try #require(m.clip))
        #expect(ways() == [.blendFrames, .repeatFrames, .repeatFrames])
        // Otherwise ramps look smooth right away.
        m.remapTime("w")
        #expect(ways()[2] == .opticalFlow)
        // It plays as it did, and a message leads on to its curve.
        #expect(m.toast?.buttons.map(\.title) == ["Speed Curve"])
        m.toast?.buttons.first?.run()
        #expect(m.panels.showCurves)
        m.undo()
        #expect(ways()[2] == .repeatFrames)
        // An effect that slows it down offers it on its card, as long as frames would show several times.
        m.editComp("Velocity") { c in c.clips[2].effects = [Effect(id: "e1", type: "velocity")] }
        #expect(try lines().contains(.effectNote("e1")))
        m.setSlowMotion(.opticalFlow)
        #expect(try !lines().contains(.effectNote("e1")))
        m.undo(); m.undo()
        // Slowed down it says that it can be smooth, for as long as it stutters.
        func offers() -> [String] { m.toast?.buttons.map(\.title) ?? [] }
        m.setSpeed(0.5)
        #expect(offers() == ["Make It Smooth"] && ways()[2] == .repeatFrames)
        m.undo()
        #expect(offers().isEmpty)
        m.setSpeed(0.5)
        m.select("s")
        m.toast?.buttons.first?.run()
        #expect(ways() == [.blendFrames, .repeatFrames, .opticalFlow] && offers().isEmpty)
        m.undo(); m.undo()
        // What is faster, or was filmed with frames enough, says nothing.
        m.select("w"); m.setSpeed(2)
        #expect(offers().isEmpty)
        m.undo()
        m.edit("Film") { $0.media[0].fps = m.comp.fps * 2 }
        m.setSpeed(0.5)
        #expect(offers().isEmpty && m.clip?.speed == 0.5)
        m.undo(); m.undo()
        // Nested it is set on the whole, and what is in there stays as it is. One without videos has nothing to set.
        m.select("w"); m.nest()
        let nest = try #require(m.clip), inner = try #require(nest.comp)
        #expect(try lines().contains(row))
        m.remapTime(nest.id)
        #expect(m.clip?.slowMotion == .opticalFlow && m.project?.comp(inner)?.clips.map(\.slowMotion) == [.repeatFrames])
        m.select("s"); m.nest()
        #expect(try m.clip?.kind == .comp && !lines().contains(row))
        m.remapTime(try #require(m.clip).id)
        #expect(m.clip?.slowMotion == .repeatFrames)
    }

    @Test func framesByKeys() throws {
        let m = try film(), f = m.comp.frame
        // A clip between two others moves, and those give way.
        m.select("b")
        m.nudge(3)
        #expect(abs(m.comp.clip("b")!.start - 4 - 3 * f) < 1e-6 && m.comp.clip("b")!.duration == 4 && abs(m.comp.clip("a")!.duration - 4 - 3 * f) < 1e-6)
        m.undo()
        // The edge that was clicked last moves alone.
        m.select("b")
        m.edge = ClipEdge("b", atStart: false)
        m.nudge(-2)
        #expect(m.comp.clip("b")!.start == 4 && abs(m.comp.clip("b")!.duration - 4 + 2 * f) < 1e-6 && abs(m.comp.clip("c")!.start - 8 + 2 * f) < 1e-6)
        m.undo()
        m.edge = ClipEdge("c", atStart: true, rolls: true)
        m.nudge(1)
        #expect(abs(m.comp.clip("b")!.duration - 4 - f) < 1e-6 && abs(m.comp.clip("c")!.start - 8 - f) < 1e-6)
        m.select("a")
        #expect(m.edge == nil)
        // What is locked doesn't give way, and that is said.
        m.undo()
        m.editClip("c", "Lock") { $0.locked = true }
        let was = m.comp
        m.select("b")
        m.nudge(3)
        #expect(m.comp == was && m.toast?.text.contains("is locked") ?? false)
        m.edge = ClipEdge("b", atStart: false, rolls: true)
        m.nudge(1)
        #expect(m.comp == was && m.done.last?.name == "Lock")
    }

    /// The edge that was clicked last goes to the playhead, in both directions, and never past the other one.
    @Test func edgeToThePlayhead() throws {
        let m = try film(), was = m.comp
        #expect(m.chosenEdge == nil)
        m.select("b")
        m.edge = ClipEdge("b", atStart: false)
        m.player.seek(7)
        m.trimEdgeToPlayhead()
        #expect(m.comp.clip("b")!.duration == 3 && m.comp.clip("c")!.start == 7 && m.player.time == 7)
        // Again: it is there already.
        m.trimEdgeToPlayhead()
        #expect(m.done.count == 1)
        m.player.seek(8.5)
        m.trimEdgeToPlayhead()
        #expect(m.comp.clip("b")!.duration == 4.5 && m.comp.clip("c")!.start == 8.5)
        m.undo(); m.undo()
        #expect(m.comp == was)
        // Its start: what is before the playhead goes, and that stays on its picture.
        m.edge = ClipEdge("b", atStart: true)
        m.player.seek(5)
        m.trimEdgeToPlayhead()
        #expect(m.comp.clip("b")!.start == 4 && m.comp.clip("b")!.duration == 3 && m.player.time == 4)
        m.undo()
        // A cut is rolled, to the skimmer while there is one.
        m.edge = ClipEdge("c", atStart: true, rolls: true)
        m.timeline.skim = 7
        m.trimEdgeToPlayhead()
        #expect(m.comp.clip("b")!.end == 7 && m.comp.clip("c")!.start == 7 && m.comp.duration == was.duration)
        m.undo()
        m.timeline.skim = nil
        // Only as far as its file goes, and that is said.
        m.edit("Shorter File") { $0.media[0].duration = 25 }
        m.edge = ClipEdge("b", atStart: false)
        m.player.seek(10)
        m.trimEdgeToPlayhead()
        #expect(m.comp.clip("b")!.end == 9 && m.toast?.text == "There are no more frames on that side.")
        m.undo(); m.undo()
        // From somewhere else on the timeline it would leave a single frame of the clip.
        m.edge = ClipEdge("b", atStart: false)
        m.player.seek(1)
        m.trimEdgeToPlayhead()
        #expect(m.comp == was && m.toast?.text == "The playhead is before the start of this clip.")
    }

    /// Slipped by keys, a picture goes without its sound when that is locked.
    @Test func lockedSoundIsNotSlipped() throws {
        let m = try film { p in for i in p.mainComp.clips.indices where p.mainComp.clips[i].id == "s" { p.mainComp.clips[i].locked = true } }
        let sound = m.comp.clip("s")
        m.select("b")
        m.timeline.tool = .slip
        m.nudge(5)
        #expect(m.comp.clip("b")!.sourceIn != 20 && m.comp.clip("s") == sound)
    }

    @Test func gapsAndRanges() throws {
        let m = try film(), whole = m.comp.duration
        m.player.seek(5)
        m.addGap()
        let g = try #require(m.comp.clips.first(where: Timeline.isGap))
        #expect(g.start == 5 && m.selection == [g.id] && m.comp.duration == whole + 1)
        m.undo()
        m.select("b")
        m.deleteLeavingGap()
        #expect(m.comp.clips.contains { Timeline.isGap($0) && $0.start == 4 && $0.duration == 4 } && m.comp.clip("c")!.start == 8)
        m.undo()
        m.setRange(start: .some(3), end: .some(6))
        m.deleteRange()
        #expect(m.comp.clip("a")!.duration == 3 && abs(m.comp.duration - whole + 3) < 1e-6 && m.comp.rangeIn == nil && m.player.time == 3)
        m.undo()
        #expect(m.comp.duration == whole && m.comp.rangeIn == 3)
    }

    /// A range that takes the end of a title along doesn't lay the title out anew: nothing comes back into the time that was cut out.
    @Test func aRangeOverATitle() throws {
        for id in ["wordSlam", "cleanLine"] {
            let m = try film()
            m.player.seek(1)
            m.addTitle(try #require(PresetRegistry.shared.title(id)))
            let old = m.comp, texts = old.clips.filter { $0.kind == .text }, end = try #require(texts.map(\.end).max())
            m.setRange(start: .some(1.5), end: .some(end + 1))
            m.deleteRange()
            let left = m.comp.clips.filter { $0.kind == .text }
            #expect(!left.isEmpty && left.allSatisfy { k in old.clip(k.id).map { $0.props == k.props && $0.start == k.start } ?? false && k.end <= 1.5 + 1e-6 }, "\(id): \(left)")
            m.undo()
            #expect(m.comp.clips == old.clips)
        }
    }

    /// Two clips that still meet after a range between them was taken out keep their transition; one that went with a whole clip is gone.
    @Test func aRangeOverACut() throws {
        let m = try film { p in
            p.mainComp.clips[1].transitionIn = Transition(type: "dissolve", duration: 1)
            p.mainComp.clips[2].transitionIn = Transition(type: "wipe", duration: 0.5)
        }
        m.setRange(start: .some(3), end: .some(5))
        m.deleteRange()
        let a = try #require(m.comp.clip("a")), b = try #require(m.comp.clip("b")), c = try #require(m.comp.clip("c"))
        #expect(a.end == 3 && b.start == 3)
        #expect(b.transitionIn?.type == "dissolve" && c.transitionIn?.type == "wipe")
        m.undo()
        m.setRange(start: .some(3), end: .some(9))
        m.deleteRange()
        let left = m.comp.clips.filter { $0.lane == 0 }
        #expect(left.map(\.id) == ["a", "c"] && left.map(\.start) == [0, 3])
        #expect(left.allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil })
    }

    /// Where a change took the playhead along, Undo brings it back, unless it was moved since.
    @Test func undoBringsThePlayheadBack() throws {
        let m = try film()
        m.player.seek(5)
        m.trimToPlayhead(atStart: true)
        #expect(m.player.time == 4 && m.comp.clip("b")!.sourceIn == 21)
        m.undo()
        #expect(m.player.time == 5 && m.comp.clip("b")!.sourceIn == 20)
        m.redo()
        #expect(m.player.time == 4 && m.comp.clip("b")!.sourceIn == 21)
        m.undo()
        #expect(m.player.time == 5)
        m.redo()
        m.player.seek(9)
        m.undo()
        #expect(m.player.time == 9 && m.comp.clip("b")!.sourceIn == 20)
        m.setRange(start: .some(2), end: .some(6))
        m.player.seek(7)
        m.deleteRange()
        #expect(m.player.time == 2)
        m.undo()
        #expect(m.player.time == 7)
    }

    /// Its time as a curve plays the same pictures at first, backwards too; without the curve it goes on inside its file.
    @Test func timeCurves() throws {
        for back in [false, true] {
            let m = try film(fps: 29.97) { p in p.mainComp.clips[1].reversed = back; p.mainComp.clips[1].sourceIn = 57 - 1 }
            let before = pictures(m, "b")
            m.remapTime("b")
            #expect(m.comp.clip("b")!.hasTimeCurve && m.comp.clip("b")!.playsBackwards == back && pictures(m, "b") == before)
            m.editClip("b", "Longer") { $0.props["timeRemap"] = Prop(56, keys: [Keyframe(0, 56), Keyframe(4, 58)]) }
            m.edit("Longer") { Timeline.trim("b", atStart: false, to: 11, comp: "main", in: &$0) }
            m.remapTime("b")
            // (Backwards there is enough before the picture it starts with.)
            #expect(m.comp.clip("b")!.props["timeRemap"] == nil && abs(m.comp.clip("b")!.duration - (back ? 7 : 4)) < m.comp.frame)
        }
    }

    @Test func theOtherWayRound() throws {
        let m = try film(fps: 25)
        m.edit("Curve") { p in p.mainComp.clips[2].props["timeRemap"] = Prop(30, keys: [Keyframe(0, 30), Keyframe(1, 31), Keyframe(4, 39)]) }
        let before = ["b", "s", "c"].map { pictures(m, $0) }
        m.select(["b", "s", "c", "t"])
        m.reverse()
        // (Where it runs almost three times as fast, one of the pictures that pass in a frame.)
        #expect(zip(before, ["b", "s", "c"].map { pictures(m, $0) }).allSatisfy { zip($0.reversed(), $1).allSatisfy { abs($0 - $1) < 3 } } && !m.comp.clip("t")!.reversed)
        #expect(pictures(m, "b") == before[0].reversed() && pictures(m, "s") == before[1].reversed())
        #expect(["b", "s", "c"].allSatisfy { m.comp.clip($0)!.playsBackwards })
        m.reverse()
        #expect(["b", "s", "c"].map { pictures(m, $0) } == before && ["b", "s", "c"].allSatisfy { !m.comp.clip($0)!.playsBackwards })
    }

    @Test func speeds() throws {
        let m = try film { p in p.mainComp.clips[3].start = 4.5; p.mainComp.clips[3].duration = 3.5; p.mainComp.clips[3].sourceIn = 20.5 }
        m.select(["b", "s"], lead: "b")
        for (what, f) in [("twice", { m.setSpeed(2) }), ("half", { m.setSpeed(0.5, during: "speed"); m.endGesture() }), ("three seconds", { m.stretch(to: 3, gesture: "stretch"); m.endGesture() }), ("as recorded", { m.resetTime() })] as [(String, () -> Void)] {
            f()
            check(m, pairs: 1, what)
        }
        #expect(m.comp.clip("b")!.duration == 4 && m.comp.clip("b")!.speed == 1 && m.done.count == 4)
    }

    /// The length typed for a picture is where its sound ends too, whether they begin together or not. Sound that goes on longer stays.
    @Test func lengths() throws {
        for lead in [0, -1.0] {
            let m = try film { p in p.mainComp.clips[3] = .plain("s", 4 + lead, 8, .audio, lane: -1) { $0.media = "m1"; $0.sourceIn = 20 + lead; $0.link = "l1" } }
            m.select(["b", "s"], lead: "b")
            m.setLength(2.5, gesture: "length")
            #expect(m.comp.clip("b")!.duration == 2.5 && starts(m)["s"] == 4 + lead && starts(m)["c"] == 6.5)
            check(m, pairs: 1, "\(lead)")
        }
        let m = try film { p in p.mainComp.clips[3].duration = 5 }
        m.select(["b", "s"], lead: "b")
        m.setLength(2.5, gesture: "length")
        #expect(m.comp.clip("b")!.duration == 2.5 && m.comp.clip("s")!.duration == 5)
    }

    /// Sound that is taken off can still be heard, and goes along with its picture.
    @Test func takingTheSoundOff() throws {
        let m = try film { p in p.mainComp.lanes[-1] = Lane(muted: true); p.mainComp.clips.removeAll { $0.id == "s" } }
        m.select(["b"], lead: "b")
        m.detachAudio()
        let s = try #require(m.comp.clips.first { $0.kind == .audio })
        #expect(s.lane == -2 && !s.muted && m.comp.clip("b")!.muted && s.link == m.comp.clip("b")!.link && m.done.count == 1)
        check(m, pairs: 1)
    }

    /// A second time there is nothing to take off, and with another file for the picture its sound is that file's sound, in step with it, also
    /// when it was heard earlier than the picture.
    @Test func anotherFile() throws {
        for lead in [0, -1.0] {
            let m = try film { p in
                p.mainComp.clips[3] = .plain("s", 4 + lead, 8, .audio, lane: -1) { $0.media = "m1"; $0.sourceIn = 20 + lead; $0.link = "l1" }
                p.media.append(MediaItem(id: "m2", name: "Other", kind: .video, path: "/nowhere/other.mov", duration: 30, width: 1280, height: 720, fps: 30, hasAudio: true))
            }
            m.select(["b"], lead: "b")
            m.detachAudio()
            #expect(m.done.isEmpty && m.comp.clips.filter { $0.kind == .audio }.count == 1)
            m.replace(with: "m2")
            let s = try #require(m.comp.clip("s"))
            #expect(s.kind == .audio && s.media == "m2" && m.comp.clip("b")!.media == "m2" && s.start == 4 && s.sourceIn == 0, "\(s.start), from \(s.sourceIn)")
            check(m, pairs: 1, "\(lead)")
        }
    }

    @Test func otherFrameRates() throws {
        let m = try film(fps: 29.97)
        for fps in [25, 23.976, 60] {
            m.resize(1280, 720, fps: fps)
            check(m, pairs: 1, "\(fps)")
            #expect(m.comp.fps == fps)
        }
    }

    @Test func gaps() throws {
        let m = try film(magnetic: false)
        m.edit("Remove") { Timeline.remove(["a"], comp: "main", in: &$0) }
        m.closeGap(0, at: 1)
        #expect(starts(m) == ["b": 0, "s": 0, "c": 4, "t": 5])
        check(m, pairs: 1)
        m.edit("Remove") { Timeline.remove(["b", "s"], comp: "main", in: &$0) }
        // Not while the lane is locked.
        m.editComp("Lock Lane") { $0.lanes[0] = Lane(locked: true) }
        m.closeGap(0, at: 1); m.closeGaps([0])
        #expect(starts(m)["c"] == 4)
        m.undo()
        m.closeGaps([0])
        #expect(starts(m)["c"] == 0 && !m.hasGaps(0))
    }

    /// The transition of a locked clip stays as it is, whatever way it is chosen, and that is said.
    @Test func lockedTransitions() throws {
        let r = TransitionRef("c", atStart: true)
        let ways: [(AppModel) -> Void] = [{ $0.removeTransition(r) }, { $0.editTransition(r, "Transition Length") { $0.duration = 1 } }, { $0.select(transition: r); $0.deleteSelection() }]
        for change in ways {
            let m = try film { $0.mainComp.clips[2].transitionIn = Transition(type: "dissolve", duration: 0.5); $0.mainComp.clips[2].locked = true }, was = m.comp
            change(m)
            #expect(m.comp == was && m.toast?.text.contains("is locked") ?? false)
            m.editClip("c", "Unlock") { $0.locked = false }
            change(m)
            #expect(m.comp.clip("c")?.transitionIn?.duration != 0.5)
        }
    }

    /// Locked clips keep the links they have.
    @Test func linkingLeavesLockedClips() throws {
        let m = try film(magnetic: false) { $0.mainComp.clips[0].locked = true }
        m.select(["a", "c", "t"])
        m.setLinked(true)
        #expect(m.comp.clip("a")?.link == nil && m.comp.clip("c")?.link != nil && m.comp.clip("c")?.link == m.comp.clip("t")?.link)
        m.select("a")
        m.setLinked(true)
        #expect(m.done.count == 1 && m.toast != nil)
    }

    /// What follows a clip that is nested, or shows through it, can't do so any longer; neither can those in there. It stays where it is.
    @Test func nesting() throws {
        let m = try film(magnetic: false) { p in
            p.mainComp.clips[1].props["position"] = Prop(.point(Vec2(200, -50)))
            p.mainComp.clips[4].parent = "b"
            p.mainComp.clips[2].matte = Matte(clip: "t")
            p.mainComp.clips[1].matte = Matte(clip: "t")
        }
        m.select(["b", "s"])
        m.nest()
        let inner = try #require(m.project?.comps.last)
        #expect(m.comp.clip("t")!.parent == nil && m.comp.clip("c")!.matte != nil && inner.clip("b")!.matte == nil && inner.clips.count == 2)
        func place(_ k: Clip?) -> Vec2? { k?.prop("position").value.point }
        #expect(place(m.comp.clip("t")) == Vec2(200, -50) && place(inner.clip("b")) == Vec2(200, -50))
        m.undo(); m.select("t"); m.nest()
        let alone = try #require(m.project?.comps.last?.clip("t"))
        #expect(alone.parent == nil && place(alone) == Vec2(200, -50))
    }

    /// Pasted into the main lane again and again they come one after the other, as with files from the library. A title stays where the playhead is.
    @Test func pastedOneAfterAnother() throws {
        let m = try film()
        m.select("c")
        m.copy()
        m.player.seek(4)
        m.paste()
        let first = try #require(m.clip?.id)
        m.paste()
        #expect(m.comp.clips.filter { $0.lane == 0 }.sorted { $0.start < $1.start }.map(\.id) == ["a", first, m.clip?.id, "b", "c"] && m.player.time == 12)
        m.select("t")
        m.copy()
        m.paste()
        #expect(m.clip?.start == 12 && m.player.time == 12)
    }

    /// A transition goes to the edge that was clicked and to no other. The keys for frames then move the cut under it.
    @Test func transitionsAtTheClickedEdge() throws {
        let m = try film(), f = m.comp.frame
        func places(_ id: ID, _ start: Bool) -> [TransitionRef] { m.select(id); m.edge = ClipEdge(id, atStart: start); return m.transitionPlaces }
        #expect(places("a", true) == [TransitionRef("a", atStart: true)] && places("b", true) == [TransitionRef("b", atStart: true)])
        #expect(places("b", false) == [TransitionRef("c", atStart: true)] && places("c", false) == [TransitionRef("c", atStart: false)])
        m.addTransition("crossfade", at: places("a", false))
        m.nudge(-3)
        #expect(abs(m.comp.clip("a")!.end - (4 - 3 * f)) < 1e-6 && abs(m.comp.clip("b")!.start - (4 - 3 * f)) < 1e-6 && m.comp.clip("b")!.end == 8 && m.comp.clip("c")!.start == 8)
        #expect(m.transition == TransitionRef("b", atStart: true) && m.comp.clip("b")!.transitionIn != nil)
        check(m, pairs: 1)
    }

    /// A file put in at the playhead cuts what is there, with its sound.
    @Test func filesGoInBetween() throws {
        let m = try film { $0.media.append(MediaItem(id: "m2", name: "Photo", kind: .image, path: "/photo.png", width: 100, height: 100)) }
        m.player.seek(6)
        m.place(media: ["m2"], .insert)
        #expect(m.comp.clips.count == 8 && m.clip?.start == 6)
        check(m, pairs: 2)
    }

    // MARK: Drags

    /// Drags from one moment and lane to another.
    private func drag(_ m: AppModel, from a: (t: Double, lane: Int), to b: (t: Double, lane: Int), _ flags: NSEvent.ModifierFlags = [], sticks: Bool = false, _ hold: (TimelinePane, Pointer) -> Hold) {
        let pane = TimelinePane(m)
        pane.frame = NSRect(x: 0, y: 0, width: 1400, height: 600)
        pane.layoutSubtreeIfNeeded()
        pane.sync()
        m.timeline.snapping = sticks
        defer { m.timeline.snapping = true }
        func at(_ p: (t: Double, lane: Int)) -> Pointer { Pointer(CGPoint(x: pane.sight.x(p.t), y: Double(pane.scene.layout.top(p.lane)) + 6 - pane.sight.top), flags, pane.sight) }
        let h = hold(pane, at(a))
        h.begin()
        for n in 1...4 { h.move(at((a.t + (b.t - a.t) * Double(n) / 4, n == 4 ? b.lane : a.lane))) }
        h.end(at(b))
    }

    @Test func edgesTakeTheSoundAlong() throws {
        for (start, to) in [(true, 5.5), (true, 2.0), (false, 6.5), (false, 9.0)] {
            let m = try film()
            m.select(["b", "s"], lead: "b")
            drag(m, from: (start ? 4 : 8, 0), to: (to, 0)) { TrimHold($0, $1, "b", atStart: start) }
            #expect(abs(m.comp.clip("b")!.duration - (start ? 8 - to : to - 4)) < 1e-6 && m.comp.clip("b")!.start == 4 && m.done.count == 1)
            check(m, pairs: 1, "\(start ? "start" : "end") to \(to)")
        }
        for magnetic in [true, false] {
            let m = try film(magnetic: magnetic)
            drag(m, from: (8, 0), to: (6, 0)) { StretchHold($0, $1, "b", atStart: false) }
            #expect(m.comp.clip("b")!.speed == 2)
            check(m, pairs: 1, "faster")
            drag(m, from: (4, 0), to: (3, 0)) { StretchHold($0, $1, "b", atStart: true) }
            #expect(abs(m.comp.clip("b")!.duration - 3) < 1e-6 && m.comp.clip("b")!.end == (magnetic ? 7 : 6))
            check(m, pairs: 1, "from the start")
        }
    }

    /// Picture and sound show another part of their file together, as far as both of them can. What is locked stays.
    @Test func slipping() throws {
        for (to, moved) in [(5.0, -1.0), (16, -12), (-50, 36)] {
            let m = try film { p in p.media[0].duration = 60; p.mainComp.clips[1].sourceIn = 12; p.mainComp.clips[3].sourceIn = 12; p.mainComp.clips[3].duration = 12 }
            drag(m, from: (4, 0), to: (to, 0)) { SlipHold($0, $1, "b") }
            #expect(abs(m.comp.clip("b")!.sourceIn - 12 - moved) < 1e-6 && abs(m.comp.clip("s")!.sourceIn - 12 - moved) < 1e-6 && starts(m) == ["a": 0, "b": 4, "c": 8, "s": 4, "t": 5], "to \(to)")
        }
        let m = try film { p in p.mainComp.clips[3].locked = true }
        drag(m, from: (5, 0), to: (4, 0)) { SlipHold($0, $1, "b") }
        #expect(abs(m.comp.clip("b")!.sourceIn - 21) < 1e-6 && m.comp.clip("s")!.sourceIn == 20)
    }

    /// A clip that is taken straight up keeps its time, also when the end of something else is nearer. Further to the side it goes where it is put.
    @Test func liftedClipsKeepTheirTime() throws {
        for (to, start) in [(5.05, 4.0), (6.5, 5.5)] {
            let m = try film { $0.mainComp.clips.append(.plain("n", 0, 4 + 1 / 30, .audio, lane: -3)) }
            m.timeline.perSecond = 100
            m.select("b")
            drag(m, from: (5, 0), to: (to, 2), sticks: true) { MoveHold($0, $1, ["b"], lead: "b") {} }
            #expect(m.comp.clip("b")!.lane == 2 && abs(m.comp.clip("b")!.start - start) < 1e-6, "to \(to): \(m.comp.clip("b")!.start)")
        }
    }

    /// Copies are linked to each other, not to the originals, and leave those and the titles over them alone.
    @Test func copiesByDragging() throws {
        let m = try film(), before = m.comp
        m.select(["b", "s"], lead: "b")
        drag(m, from: (5, 0), to: (12, 0), .option) { MoveHold($0, $1, ["b", "s"], lead: "b") {} }
        let new = m.comp.clips.filter { before.clip($0.id) == nil }
        #expect(new.count == 2 && Set(new.map(\.link)).count == 1 && new[0].link != nil && new[0].link != "l1" && new.allSatisfy { $0.start == 12 })
        #expect(before.clips.allSatisfy { m.comp.clip($0.id) == $0 } && m.done.count == 1)
        check(m, pairs: 2)
        // Put in before the original everything else makes room.
        drag(m, from: (5, 0), to: (1, 0), .option) { MoveHold($0, $1, ["b", "s"], lead: "b") {} }
        #expect(starts(m)["b"] == 8 && starts(m)["t"] == 9 && starts(m)["s"] == 8)
        check(m, pairs: 3)
    }
}
