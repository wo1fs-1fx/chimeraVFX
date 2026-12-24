@testable import ChimeraEditApp
import EditCore
import Foundation
import Testing

/// What an animator does all day with several clips and keyframes at once, in a model without a window.
@MainActor @Suite(.serialized) struct AnimatingTests {
    private func model(_ clips: [Clip], beats: [Double] = []) throws -> AppModel {
        let m = try ModelBench.open { p in
            p.mainComp.clips = clips
            p.mainComp.markers = beats.enumerated().map { i, t in Marker(id: "b\(i)", t: t, kind: .beat) }
        }
        m.select(Set(clips.map(\.id)), lead: clips.first?.id)
        return m
    }
    private func at(_ v: Value, _ times: Double...) -> Prop { Prop(v, keys: times.enumerated().map { i, t in Keyframe(t, .number(Double(i) * 100)) }) }
    private func starts(_ m: AppModel) -> [Double] { m.comp.clips.sorted { $0.id < $1.id }.map { ($0.start * 1000).rounded() / 1000 } }
    private func times(_ m: AppModel, _ id: ID, _ p: ID) -> [Double] { m.comp.clip(id)?.prop(p).keys.map { ($0.t * 1000).rounded() / 1000 } ?? [] }

    /// A number typed for several clips changes that number only; what is dragged goes on from where each clip is.
    @Test func severalClipsKeepWhatIsNotMeant() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["position"] = Prop(.point(Vec2(10, 20))) }, .plain("b", 0, 4, lane: 1) { $0.props["position"] = Prop(.point(Vec2(100, 200))) }])
        let r = PropRef("a", "position")
        func point(_ id: ID) -> Vec2 { m.comp.clip(id)!.prop("position").value.point }
        m.set(r, .point(Vec2(50, 20)), part: 0)
        #expect(point("a") == Vec2(50, 20) && point("b") == Vec2(50, 200))
        Held.by({ $0 + 5 }) { m.set(r, .point(Vec2(50, 25)), part: 1) }
        #expect(point("a") == Vec2(50, 25) && point("b") == Vec2(50, 205))
        m.set(r, .point(Vec2(1, 2)))
        #expect(point("a") == Vec2(1, 2) && point("b") == Vec2(1, 2))
    }

    /// With a clip selected, drawing makes a new shape over it. The mask tools of the inspector cut into it, once; a shape without points is drawn itself.
    @Test func drawingMakesAShapeOrAMask() throws {
        let m = try model([.plain("a", 0, 4), .plain("s", 0, 4, .shape, lane: 1) { $0.props["shape"] = Prop(.text("path")) }])
        m.player.seek(1)
        func target() -> ID? { StageSheet(StageScene(m, StageMap())).rig?.id }
        m.select(["a"])
        m.viewer.tool = .rectangle
        #expect(target() == nil)
        m.viewer.arm(.ellipse, cutting: true)
        #expect(target() == "a")
        m.viewer.tool = .select
        m.viewer.tool = .pen
        #expect(target() == nil)
        m.select(["s"])
        #expect(target() == "s")
    }

    /// F9 without selected keyframes is for those at the playhead: a value was just set there.
    @Test func easesWhatWasJustSet() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["scale"] = at(.point(Vec2(100, 100)), 0, 1, 2); $0.props["rotation"] = at(0, 0, 1.5) }, .plain("b", 0, 4, lane: 1) { $0.props["rotation"] = at(0, 1, 3) }])
        func eased(_ id: ID, _ p: ID) -> [Bool] { m.comp.clip(id)!.prop(p).keys.map { $0.out == .bezier } }
        m.player.seek(1)
        m.easyEase()
        #expect(eased("a", "scale") == [false, true, false] && eased("a", "rotation") == [false, false] && eased("b", "rotation") == [true, false])
        m.player.seek(0.5)
        #expect(m.easable.isEmpty)
        m.keys = [KeyRef(PropRef("a", "rotation"), 0)]
        m.easyEase()
        #expect(eased("a", "rotation") == [true, false])
    }

    /// Another shape gets another name: lists and expressions know clips by it.
    @Test func newShapesAreNumbered() throws {
        let m = try model([.plain("a", 0, 4)])
        for _ in 0..<3 { m.insert([m.element("rectangle")], at: .playhead, name: "Add Shape") }
        #expect(m.comp.clips.filter { $0.kind == .shape }.map(\.name).sorted() == ["Rectangle", "Rectangle 2", "Rectangle 3"])
    }

    /// K goes through the keyframes of all selected clips.
    @Test func fromKeyframeToKeyframe() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["opacity"] = at(0, 0.5, 2) }, .plain("b", 1, 5, lane: 1) { $0.props["rotation"] = at(0, 0.2, 1) }])
        m.player.seek(0)
        var seen: [Double] = []
        for _ in 0..<4 { m.jumpKey(nil, 1); seen.append((m.player.time * 100).rounded() / 100) }
        #expect(seen == [0.5, 1.2, 2, 2])
        m.jumpKey(nil, -1)
        #expect(abs(m.player.time - 1.2) < 0.001)
    }

    /// ⌥K sets a keyframe for what is animated, and starts with the transform where nothing is.
    @Test func keyframeForWhatMoves() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["opacity"] = at(0, 0, 2) }, .plain("b", 0, 4, lane: 1)])
        m.player.seek(1)
        m.addKeys()
        #expect(times(m, "a", "opacity") == [0, 1, 2] && times(m, "a", "scale").isEmpty)
        #expect(["position", "scale", "rotation", "opacity"].allSatisfy { times(m, "b", $0) == [1] })
        m.undo()
        #expect(times(m, "a", "opacity") == [0, 2])
    }

    /// ⌥P, ⌥R, ⌥T and ⌥A: one setting of all selected clips gets a keyframe at the playhead, or loses it again. Each is one step.
    @Test func keyframeForOneSetting() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["rotation"] = at(0, 1, 2) }, .plain("b", 0, 4, lane: 1), .plain("c", 2, 2, lane: 2)])
        m.player.seek(1)
        m.timeline.shown = ["scale"]
        #expect(!m.hasKeys("rotation"))
        m.toggleKeys("rotation")
        // Where one is it stays, the clip that isn't there yet gets none, and the row comes into view.
        #expect(times(m, "a", "rotation") == [1, 2] && times(m, "b", "rotation") == [1] && times(m, "c", "rotation").isEmpty && m.hasKeys("rotation"))
        #expect(m.timeline.shown == ["scale", "rotation"] && m.timeline.opened == ["a", "b"])
        m.toggleKeys("rotation")
        #expect(times(m, "a", "rotation") == [2] && times(m, "b", "rotation").isEmpty && !m.hasKeys("rotation"))
        m.undo()
        #expect(times(m, "a", "rotation") == [1, 2] && times(m, "b", "rotation") == [1])
        m.undo()
        #expect(times(m, "a", "rotation") == [1, 2] && times(m, "b", "rotation").isEmpty && m.done.isEmpty)
        m.player.seek(4.5)
        m.toggleKeys("position")
        #expect(m.done.isEmpty)
    }

    /// What has no such setting says so by its name: a null isn't seen, and an adjustment layer lies nowhere.
    @Test func keyframeForAMissingSetting() throws {
        let m = try model([.plain("n", 0, 4, .null), .plain("a", 0, 4, .adjustment, lane: 1)])
        m.select("n")
        m.toggleKeys("opacity")
        #expect(m.done.isEmpty && m.toast?.text == "“N” has no opacity.")
        m.select("a")
        m.toggleKeys("position")
        #expect(m.done.isEmpty && m.toast?.text == "“A” has no position.")
        // The letters that show the rows (P, S, R, T) say the same.
        Shortcuts.show("scale", m)
        #expect(m.toast?.text == "“A” has no scale." && m.timeline.opened.isEmpty)
        m.select([])
        Shortcuts.show("scale", m)
        #expect(m.toast?.text == "Select a clip first.")
    }

    /// Selected keyframes in the middle of a path are spread so that the movement runs evenly through them, as one step, and stay selected.
    @Test func roves() throws {
        let way = [(0.0, 0.0), (1, 100), (1.5, 400), (4, 800)].map { Keyframe($0.0, .point(Vec2($0.1, 0))) }
        let m = try model([.plain("a", 0, 5) { $0.props["position"] = Prop(.point(.zero), keys: way); $0.props["opacity"] = at(0, 0, 1, 2) }]), r = PropRef("a", "position"), o = PropRef("a", "opacity")
        for some in [[], [KeyRef(o, 1)], [KeyRef(r, 0), KeyRef(r, 4)]] as [Set<KeyRef>] { m.keys = some; #expect(!m.canRove) }
        m.keys = [KeyRef(r, 0), KeyRef(r, 1), KeyRef(r, 1.5), KeyRef(o, 1)]
        #expect(m.canRove)
        m.rove()
        #expect(times(m, "a", "position") == [0, 0.5, 2, 4] && times(m, "a", "opacity") == [0, 1, 2] && m.done.count == 1)
        #expect(m.keys == [KeyRef(r, 0), KeyRef(r, 0.5), KeyRef(r, 2), KeyRef(o, 1)])
        m.undo()
        #expect(times(m, "a", "position") == [0, 1, 1.5, 4])
    }

    /// Several keyframes have no one time: the inspector shows a dash, as the strip over the curves does.
    @Test func timeOfSeveralKeyframes() throws {
        let m = try model([.plain("a", 1, 5) { $0.props["opacity"] = at(0, 0, 1, 2) }]), r = PropRef("a", "opacity")
        m.keys = [KeyRef(r, 1)]
        #expect(!KeySummary(m).mixedTime && KeySummary(m).time == 2)
        m.keys = [KeyRef(r, 1), KeyRef(r, 2)]
        #expect(KeySummary(m).mixedTime && KeySummary(m).time == 2)
    }

    /// E goes from one effect of the clip to the next.
    @Test func throughTheEffects() throws {
        let m = try model([.plain("a", 0, 4) { $0.effects = [Effect(id: "x", type: "glow"), Effect(id: "y", type: "vignette")] }])
        m.panels.showInspector = true
        var seen: [String?] = []
        for _ in 0..<3 { m.showEffects(); seen.append(m.effect) }
        #expect(seen == ["x", "y", "x"])
        m.panels.showInspector = false
        m.showEffects()
        #expect(m.panels.showInspector)
    }

    /// Only the selected keyframes are turned around, each property for itself.
    @Test func turnsOnlySelectedKeyframesAround() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["opacity"] = at(0, 0, 1, 3); $0.props["rotation"] = at(0, 0, 1, 3) }]), r = PropRef("a", "opacity")
        m.keys = [KeyRef(r, 1), KeyRef(r, 3)]
        m.reverseKeys()
        #expect(m.comp.clip("a")?.prop("opacity").keys.map(\.v.number) == [0, 200, 100] && m.comp.clip("a")?.prop("rotation").keys.map(\.v.number) == [0, 100, 200])
    }

    /// Copied keyframes go to another property of the same kind, from several clips to as many others, and into a mask.
    @Test func keyframesGoAnywhereTheyFit() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["rotation"] = at(0, 0, 1) }, .plain("b", 0, 4, lane: 1) { $0.props["rotation"] = at(0, 0.5, 2) },
                           .plain("c", 0, 4, lane: 2) { $0.masks = [Mask(id: "k", props: ["feather": at(0, 3)])] }, .plain("d", 0, 4, lane: 3)])
        let a = PropRef("a", "rotation"), b = PropRef("b", "rotation"), soft = PropRef("c", "feather", .mask("k"))
        m.keys = [KeyRef(a, 0), KeyRef(a, 1)]
        m.copy()
        // Onto the property whose keyframe is selected.
        m.player.seek(1)
        m.keys = [KeyRef(soft, 3)]
        m.paste()
        #expect(m.comp.clip("c")?.prop(soft).keys.map { ($0.t * 100).rounded() / 100 } == [1, 2, 3])
        // Two clips to two others.
        m.select(["a", "b"], lead: "a")
        m.keys = [KeyRef(a, 0), KeyRef(a, 1), KeyRef(b, 0.5), KeyRef(b, 2)]
        m.copy()
        m.select(["c", "d"], lead: "c")
        m.player.seek(0)
        m.paste()
        #expect(times(m, "c", "rotation") == [0, 1] && times(m, "d", "rotation") == [0.5, 2])
        // What has no such property says so and stays as it is.
        let was = m.project
        #expect(!m.canPasteKeys(on: PropRef("c", "position")))
        #expect(m.project == was)
    }

    /// Clips start one after another, and the drag that does it is one step.
    @Test func clipsOneAfterAnother() throws {
        let m = try model([.plain("a", 1, 4, lane: 1), .plain("b", 1, 4, lane: 2), .plain("c", 1, 4, lane: 3)])
        for v in [0.1, 0.4, 0.5] { m.stagger(by: v, gesture: "stagger") }
        m.endGesture()
        #expect(starts(m) == [1, 1.5, 2] && m.done.count == 1)
        #expect(AppModel.gap(AppModel.turns(m.clips, in: m.comp).map(\.at), m.comp.frame) == 0.5)
        // The other way round, and back together.
        m.stagger(by: -0.5)
        #expect(starts(m) == [2, 1.5, 1])
        m.stagger(by: 0)
        #expect(starts(m) == [1, 1, 1])
        // Those on the main lane stay in their row, and locked ones where they are.
        m.editComp("Lock") { c in c.clips[1].locked = true; c.clips.append(.plain("z", 0, 1)) }
        m.select(["a", "b", "c", "z"], lead: "a")
        m.stagger(by: 1)
        #expect(starts(m) == [1, 1, 2, 0])
    }

    /// The same for the keyframes of several clips, and for the settings of a single one.
    @Test func keyframesOneAfterAnother() throws {
        let m = try model([.plain("a", 0, 4, lane: 1) { $0.props["opacity"] = at(0, 0, 1); $0.props["rotation"] = at(0, 0, 1) }, .plain("b", 0, 4, lane: 2) { $0.props["opacity"] = at(0, 0, 1) }])
        func all(_ id: ID) -> Set<KeyRef> { Set(["opacity", "rotation"].flatMap { p in times(m, id, p).map { KeyRef(PropRef(id, p), $0) } }) }
        m.keys = all("a").union(all("b"))
        let from = m.keys
        for v in [2, 0.5] { m.stagger(by: v, from: from, gesture: "stagger") }
        m.endGesture()
        #expect(times(m, "a", "opacity") == [0, 1] && times(m, "a", "rotation") == [0, 1] && times(m, "b", "opacity") == [0.5, 1.5])
        #expect(m.keys.count == 6 && m.keyGroups.reduce(0) { $0 + $1.indexes.count } == 6)
        m.keys = all("a")
        m.stagger(by: 0.2)
        #expect(Set([times(m, "a", "opacity"), times(m, "a", "rotation")]) == [[0, 1], [0.2, 1.2]])
    }

    /// Each on a beat of its own. Without beats nothing happens but a word about it.
    @Test func onTheBeats() throws {
        let list = (0..<3).map { Clip.plain("\($0)", 0.9, 3, lane: $0 + 1) }
        let m = try model(list, beats: [0, 0.5, 1, 1.5, 2.1])
        m.staggerOnBeats()
        #expect(starts(m) == [1, 1.5, 2.1])
        let quiet = try model(list)
        quiet.staggerOnBeats()
        #expect(starts(quiet) == [0.9, 0.9, 0.9] && quiet.toast != nil && quiet.done.isEmpty)
    }

    /// The words of a single text arrive on the beats, and stay one text. Without beats it says so and nothing changes.
    @Test func wordsArriveOnBeats() throws {
        let m = try model([.plain("t", 0, 4, .text, lane: 1) { $0.props["text"] = "one two three four" }])
        m.staggerOnBeats()
        #expect(m.comp.clip("t")?.props["reveal"] == nil && m.toast != nil)
        m.editComp("Beats") { c in c.markers = (0..<8).map { Marker(id: "b\($0)", t: Double($0) * 0.5, kind: .beat) } }
        m.staggerOnBeats()
        let k = try #require(m.comp.clip("t"))
        #expect(k.prop("animBy").value.text == "word" && k.prop("revealSoft").value.number == 0)
        let shown = [0.4, 0.9, 1.4, 1.9].map { m.evaluator.value(k, "reveal", at: $0).number }
        #expect(zip(shown, [25.0, 50, 75, 100]).allSatisfy { abs($0 - $1) < 1e-6 }, "\(shown)")
        m.undo()
        #expect(m.comp.clip("t")?.props["reveal"] == nil)
    }

    /// With all clips selected, the one that was copied doesn't get its own effects twice. One without effects says so.
    @Test func effectsAndMotionForOtherClips() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["scale"] = at(.point(Vec2(100, 100)), 0); $0.effects = [Effect(id: "e1", type: "glow")] }, .plain("b", 4, 8), .plain("c", 8, 12)])
        m.select(["a"]); m.copy()
        m.select(["a", "b", "c"])
        m.pasteAttributes(motion: true)
        #expect(["a", "b", "c"].map { m.comp.clip($0)?.effects.count } == [1, 1, 1] && m.comp.clip("c")?.props["scale"] != nil)
        m.select(["b"]); m.editClip("b", "Off") { $0.effects = [] }; m.copy(); m.select(["c"])
        let was = m.done.count
        m.pasteAttributes()
        #expect(m.done.count == was && m.toast?.buttons.first?.title == "Paste Its Motion")
    }

    /// An expression becomes keyframes that move the same way, and one undo brings it back.
    @Test func expressionsBecomeKeyframes() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["rotation"] = Prop(0, expression: "Math.sin(time * 3) * 40") }]), r = PropRef("a", "rotation")
        let was = (0...100).map { m.value(r, at: Double($0) / 30).number }
        m.bake(r)
        let p = try #require(m.comp.clip("a")?.prop("rotation"))
        #expect(p.expression == nil && p.keys.count > 3 && p.keys.count < 30)
        #expect(zip(was, (0...100).map { m.value(r, at: Double($0) / 30).number }).allSatisfy { abs($0 - $1) < 0.5 })
        m.undo()
        #expect(m.comp.clip("a")?.prop("rotation").expression != nil)
        // One with a mistake stays, so it can be mended.
        m.setExpression(r, "nonsense(")
        m.bake(r)
        #expect(m.comp.clip("a")?.prop("rotation").expression == "nonsense(")
    }

    /// Turning along its path is an expression on Rotation that comes and goes; one that is there already is not written over.
    @Test func turningAlongItsPath() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(2, .point(Vec2(300, 300)))]) }, .plain("b", 0, 4, lane: 1)])
        let r = PropRef("a", "rotation")
        #expect(m.canTurnAlongPath && !m.turnsAlongPath)
        m.turnAlongPath()
        #expect(m.turnsAlongPath && abs(m.value(r, at: 1).number - 45) < 0.1)
        #expect(m.comp.clip("b")?.prop("rotation").expression == nil)
        m.turnAlongPath()
        #expect(!m.turnsAlongPath && m.comp.clip("a")?.prop("rotation").expression == nil)
        m.setExpression(r, "wiggle(2, 9)")
        m.turnAlongPath()
        #expect(m.comp.clip("a")?.prop("rotation").expression == "wiggle(2, 9)")
        m.select(["b"])
        #expect(!m.canTurnAlongPath)
    }

    /// Tab goes through the numbers of the selected keyframes: only those that are there.
    @Test func tabbingThroughKeyframes() throws {
        let m = try model([.plain("a", 0, 4) { $0.props["rotation"] = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 90), Keyframe(2, 0)]) }]), r = PropRef("a", "rotation")
        #expect(KeySummary(m).places.isEmpty)
        m.keys = [KeyRef(r, 1)]
        #expect(KeySummary(m).places == ["key in", "key in speed", "key out", "key out speed", "key time", "key value"])
        m.keys = [KeyRef(r, 0)]
        #expect(KeySummary(m).places == ["key out", "key out speed", "key time", "key value"])
        // While it holds there is no speed to set, neither where that begins nor where it ends.
        m.keys = [KeyRef(r, 1)]
        m.setSides(.hold)
        #expect(KeySummary(m).places == ["key in", "key in speed", "key time", "key value"])
        m.keys = [KeyRef(r, 2)]
        #expect(KeySummary(m).places == ["key time", "key value"])
    }

    /// "Count Up" starts from the number that stands in the text and leaves the words around it.
    @Test func numbersThatRun() throws {
        for (text, half, end) in [("$1,250", "$625", "$1,250"), ("Score: 7.5 points", "Score: 3.8 points", "Score: 7.5 points"), ("Hello", "50", "100")] {
            let m = try model([.plain("a", 0, 4, .text) { $0.props["text"] = Prop(.text(text)) }]), d = Desk(m), r = PropRef("a", "text")
            let s = try #require(m.comp.clip("a")?.spec(r)), up = try #require(d.recipes(r, s).first { $0.title.hasPrefix("Count Up") })
            up.run?()
            #expect(m.value(r, at: 1).text == half && m.value(r, at: 3).text == end, "\(text): \(m.value(r, at: 1).text), \(m.value(r, at: 3).text)")
        }
    }
}
