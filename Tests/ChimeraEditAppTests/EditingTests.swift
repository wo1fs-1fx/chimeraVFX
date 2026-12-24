@testable import ChimeraEditApp
import EditCore
import Foundation
import Testing

/// What the inspector, the diamond and the menus do to an animation, in a model without a window.
@MainActor @Suite(.serialized) struct EditingTests {
    /// A model with one clip of four seconds, selected.
    private func model(_ kind: ClipKind = .solid, _ props: [String: Prop] = [:], _ more: (inout Clip) -> Void = { _ in }) throws -> AppModel {
        let m = try ModelBench.open { p in
            p.media = [MediaItem(id: "m", name: "Take", kind: .video, path: "/nowhere.mov", duration: 20, width: 1920, height: 1080, fps: 30)]
            var c = Clip.plain("c", 0, 4, kind, more)
            if kind == .video { c.media = "m" }
            c.props = props
            p.mainComp.clips = [c]
        }
        m.select("c")
        return m
    }
    private func ramp(_ ease: String, _ v: [Value] = [0, 100]) -> Prop {
        var p = Prop(v[0], keys: [Keyframe(0, v[0]), Keyframe(2, v[1])])
        p.setCurve(0, Easing.named(ease)!, path: false)
        return p
    }
    /// The largest difference between two animations of a property.
    private func gap(_ m: AppModel, _ r: PropRef, _ was: [Value]) -> Double {
        zip(was, shown(m, r)).map { a, b in zip(a.components ?? [], b.components ?? []).map { abs($0 - $1) }.max() ?? .infinity }.max() ?? .infinity
    }
    private func shown(_ m: AppModel, _ r: PropRef) -> [Value] { (0...60).map { m.value(r, at: Double($0) / 15) } }

    /// The diamond adds a keyframe with what shows, and nothing moves.
    @Test func diamondChangesNothing() throws {
        let bent = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero), pathOut: Vec2(0, -300)), Keyframe(2, .point(Vec2(400, 0)), pathIn: Vec2(-100, 200))])
        for (id, p) in [("opacity", ramp("bounce")), ("opacity", ramp("easyEase")), ("opacity", ramp("snappy")), ("position", bent), ("rotation", ramp("elastic", [0, 90])),
                        ("opacity", Prop(50, expression: "value + 20")), ("rotation", Prop(0, expression: "value + Math.sin(time) * 18")), ("position", Prop(.point(.zero), expression: "wiggle(2, 30)"))] {
            let m = try model(.solid, [id: p]), r = PropRef("c", id), was = shown(m, r)
            m.player.seek(1)
            m.toggleKey(r)
            #expect(m.key(r) != nil, "\(id): no keyframe")
            // (Even speed along a bent path is only nearly even; bounces are made of pieces.)
            #expect(gap(m, r, was) < (id == "position" ? 0.3 : p.keys.first?.curve == nil ? 0.05 : 3), "\(id) \(p.expression ?? p.keys.first?.curve ?? ""): off by \(gap(m, r, was))")
            // Once more takes it away again, and undo brings everything back.
            m.toggleKey(r)
            #expect(m.key(r) == nil)
            m.undo(); m.undo()
            #expect(m.clip?.props[id] == p)
        }
    }

    /// The stopwatch keeps what shows now, also while an expression runs on top.
    @Test func stopwatchKeepsWhatShows() throws {
        var p = ramp("easyEase")
        for code in [nil, "value + 20"] {
            p.expression = code
            let m = try model(.solid, ["opacity": p]), r = PropRef("c", "opacity")
            m.player.seek(1)
            let was = m.value(r).number
            m.toggleAnimation(r)
            #expect(m.clip?.prop("opacity").keys.isEmpty == true && abs(m.value(r).number - was) < 1e-6, "\(m.value(r).number), was \(was)")
        }
    }

    /// Going through the neighbor's value and back with a slider leaves the ease as it was.
    @Test func sliderThroughEqualValues() throws {
        for ease in ["snappy", "overshoot", "bounce"] {
            let m = try model(.solid, ["rotation": ramp(ease)]), r = PropRef("c", "rotation"), was = shown(m, r)
            m.player.seek(2)
            for v in [80.0, 20, 0, 1, -30, 0, 100] { m.set(r, .number(v), gesture: "slide") }
            m.endGesture()
            #expect(gap(m, r, was) < 0.01, "\(ease): off by \(gap(m, r, was))")
            #expect(m.done.count <= 1)
        }
    }

    /// Speed and Reverse in the menu work on a clip with a time remap too.
    @Test func speedAndReverseWithTimeRemap() throws {
        let m = try model(.video, ["timeRemap": Prop(0, keys: [Keyframe(0, 0), Keyframe(3, 1), Keyframe(4, 4)])])
        let a = try #require(m.clip)
        m.setSpeed(2)
        let b = try #require(m.clip)
        #expect(b.duration == 2)
        for x in [0.0, 0.3, 0.75, 1] { #expect(abs(b.sourceTime(at: 2 * x) - a.sourceTime(at: 4 * x)) < 0.01, "2× at \(x): \(b.sourceTime(at: 2 * x))") }
        m.reverse()
        let c = try #require(m.clip)
        for x in [0.0, 0.3, 0.75, 1] { #expect(abs(c.sourceTime(at: 2 * x) - b.sourceTime(at: 2 - 2 * x)) < 0.01, "backwards at \(x): \(c.sourceTime(at: 2 * x))") }
        m.reverse()
        #expect(m.clip?.sourceTime(at: 1.5) == b.sourceTime(at: 1.5))
        // Together with one that has no time curve, both turn round, and back again.
        m.editComp("Add") { $0.clips.append(.plain("d", 2, 4, .video) { $0.media = "m"; $0.sourceIn = 3 }) }
        m.select(["c", "d"], lead: "c")
        for turned in [true, false] {
            m.reverse()
            #expect(m.comp.clip("d")?.reversed == turned && abs(m.comp.clip("c")!.sourceTime(at: 0) - (turned ? 4 : 0)) < 0.01)
        }
    }

    /// A still looks like the clip at that moment, whatever moves it.
    @Test func stillsStandWhereTheClipWas() throws {
        var bent = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero), pathOut: Vec2(0, -300)), Keyframe(2, .point(Vec2(400, 0)), pathIn: Vec2(0, -300))])
        bent.setCurve(0, Easing.named("easeIn")!, path: true)
        let m = try model(.video, ["position": bent, "rotation": Prop(0, expression: "wiggle(3, 40)"), "opacity": 80]) { k in
            k.effects = [Effect(id: "e", type: ModelBench.effect)]
            k.masks = [Mask(id: "k", props: ["feather": ramp("easyEase")])]
            k.effects[0].mask = "k"
        }
        m.player.seek(1)
        let was = try #require(m.clip), look = m.evaluator.values(was, at: 1), feather = m.evaluator.values(was.masks[0], clip: was, at: 1)
        m.freeze(2)
        let still = try #require(m.comp.clips.first { $0.name.hasSuffix("(still)") })
        #expect(still.start == 1 && still.duration == 2 && still.sourceTime(at: 0) == 1 && still.sourceTime(at: 1.9) == 1)
        for t in [0, 0.7, 1.99] {
            let now = m.evaluator.values(still, at: t), soft = m.evaluator.values(still.masks[0], clip: still, at: t)
            #expect((now.point("position") - look.point("position")).length < 1e-6 && now["rotation"] == look["rotation"] && now["opacity"] == 80 && soft["feather"] == feather["feather"], "\(t)")
        }
        // Effects and masks of its own, still made for each other.
        #expect(still.masks[0].id != "k" && still.effects[0].id != "e" && still.effects[0].mask == still.masks[0].id)
    }

    /// Movements by chance: copies move in ways of their own, but where a clip was cut they go on, in the copies too.
    @Test func copiesOfCutClipsGoOn() throws {
        let m = try model(.solid, ["position": Prop(.point(.zero), expression: "wiggle(2, 200)")])
        m.player.seek(2)
        m.split()
        func jump(_ a: Clip, _ b: Clip) -> Double { (m.evaluator.value(b, "position", at: 0).point - m.evaluator.value(a, "position", at: a.duration).point).length }
        let old = m.comp.clips.sorted { $0.start < $1.start }
        #expect(old.count == 2 && jump(old[0], old[1]) < 1e-6)
        m.select(Set(old.map(\.id)))
        m.duplicate()
        let new = m.clips.sorted { $0.start < $1.start }
        #expect(new.count == 2 && Set(new.map(\.id)).isDisjoint(with: old.map(\.id)))
        #expect(jump(new[0], new[1]) < 1e-6 && (m.evaluator.value(new[0], "position", at: 1).point - m.evaluator.value(old[0], "position", at: 1).point).length > 1)
    }

    /// Keyframes that are pasted move the other clip the same way, whether x and y have eases of their own there or not.
    @Test func pastedKeyframesMoveTheSameWay() throws {
        for split in [false, true] {
            var way = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(2, .point(Vec2(400, -90)))])
            way.setCurve(0, Easing.named("snappy")!, path: true)
            way.setSplit(split)
            let m = try model(.solid, ["position": way]) { _ in }, r = PropRef("c", "position"), was = shown(m, r)
            // One without keyframes, and one that moves later on, the other way.
            m.editComp("Add") { c in
                c.clips.append(.plain("empty", 0, 4, .solid) { $0.lane = 1 })
                c.clips.append(.plain("busy", 0, 4, .solid) { $0.lane = 2; $0.props["position"] = Prop(.point(.zero), keys: [Keyframe(3, .point(Vec2(400, -90))), Keyframe(4, .point(.zero))], split: !split) })
            }
            m.keys = [KeyRef(r, 0), KeyRef(r, 2)]
            m.copy()
            m.player.seek(0)
            for id in ["empty", "busy"] {
                m.select(id)
                m.paste()
                let q = PropRef(id, "position")
                #expect(m.comp.clip(id)?.prop("position").keys.count == (id == "empty" ? 2 : 4))
                #expect(gap(m, q, Array(was.prefix(31))) < 2, "\(id), \(split ? "x and y" : "path"): off by \(gap(m, q, Array(was.prefix(31))))")
            }
        }
    }

    /// Keyframes that are moved or stretched together keep the shape of their animation, however many steps the mouse makes of it. What
    /// lies before and after them stays where it is.
    @Test func movedTogetherTheyKeepTheirShape() throws {
        var d = Chance(11)
        let rate = FrameRate(30), curves = Easing.all.map(\.id), r = PropRef("c", "rotation")
        for n in 0..<80 {
            var frame = 40 + d.roll(9), keys: [Keyframe] = []
            for _ in 0..<(2 + d.roll(5)) {
                var k = Keyframe(rate.time(ofFrame: frame), .number(d.roll(-300, 300)))
                func side() -> (Keyframe.Side, [Ease]) { d.chance(0.5) ? (.linear, []) : (.bezier, [Ease(speed: d.roll(-900, 900), influence: d.roll(1, 100))]) }
                (k.into, k.intoEase) = side(); (k.out, k.outEase) = side()
                keys.append(k)
                frame += 3 + d.roll(20)
            }
            var p = Prop(0, keys: keys)
            for i in 0..<(keys.count - 1) where d.chance(0.4) { p.setCurve(i, Easing.named(d.one(of: curves)!)!, path: false) }
            // (Stretching ends with the clip.)
            let m = try model(.solid, ["rotation": p]) { $0.duration = 30 }, first = d.roll(keys.count - 1), last = first + 1 + d.roll(keys.count - 1 - first), t0 = keys[first].t, t1 = keys[last].t
            let picked = Set(keys[first...last].map { KeyRef(r, $0.t) })
            func same(_ q: Prop, from a: Double, to b: Double, _ what: String, _ then: (Double) -> Double) {
                for i in 0...40 {
                    let t = a + (b - a) * Double(i) / 40, x = p.keyed(at: t, path: false).number, y = q.keyed(at: then(t), path: false).number
                    // (Not right on a jump.)
                    guard abs(x - y) > 0.01, !p.keys.contains(where: { abs($0.t - t) < 0.001 }) else { continue }
                    Issue.record("\(n), \(what), at \(t): \(y), was \(x)"); return
                }
            }
            func check(_ what: String, _ then: @escaping (Double) -> Double) {
                let q = m.clip!.prop(r)
                same(q, from: t0, to: t1, what, then)
                if first > 1 { same(q, from: keys[0].t, to: keys[first - 1].t, what + ", before it") { $0 } }
                if last + 1 < keys.count - 1, then(t1) < keys[last + 1].t - 0.02 { same(q, from: keys[last + 1].t, to: keys[keys.count - 1].t, what + ", after it") { $0 } }
            }
            // As far as the neighbors at most, over places in between.
            let left = first > 0 ? keys[first - 1].t - t0 : -1, right = last + 1 < keys.count ? keys[last + 1].t - t1 : 1
            let by = rate.time(ofFrame: rate.nearestFrame(d.roll(left * 0.9, right * 0.9)))
            m.keys = picked
            for step in [by * 0.3, -by, by] { m.moveKeys(by: step, from: picked, gesture: "move") }
            m.endGesture()
            check("moved by \(by)") { $0 + by }
            m.undo()
            #expect(m.clip!.prop(r) == p)
            // (Stretched past others, those would lie between them.)
            guard last == keys.count - 1 else { continue }
            m.keys = picked
            for k in [1.7, 0.4, 2] { m.stretchKeys(from: picked, around: t0, by: k, gesture: "stretch") }
            m.endGesture()
            check("stretched") { t0 + ($0 - t0) * 2 }
            m.undo()
            #expect(m.clip!.prop(r) == p)
        }
    }

    /// Another change in the middle of a drag of keyframes ends it. What is left of the drag then does nothing, and they stay selected.
    @Test func aDragOfKeysThatWasBrokenOff() throws {
        let r = PropRef("c", "rotation"), picked: Set = [KeyRef(r, 1), KeyRef(r, 2)]
        for stretched in [false, true] {
            let m = try model(.solid, ["rotation": Prop(0, keys: [0, 1, 2].map { Keyframe(Double($0), .number(Double($0))) })])
            func drag(_ by: Double) { if stretched { m.stretchKeys(from: picked, around: 1, by: 1 + by, gesture: "keys") } else { m.moveKeys(by: by, from: picked, gesture: "keys") } }
            m.keys = picked
            drag(0.5)
            let there = m.keys, after = m.clip!.prop(r)
            #expect(there == (stretched ? [KeyRef(r, 1), KeyRef(r, 2.5)] : [KeyRef(r, 1.5), KeyRef(r, 2.5)]))
            m.editClip("c", "Rename") { $0.name = "Other" }
            drag(1)
            #expect(m.keys == there && m.clip!.prop(r) == after, "stretched: \(stretched)")
        }
    }

    /// What is wrong with an expression is said in plain words.
    @Test func mistakesInPlainWords() throws {
        let m = try model(.solid, ["position": Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(1, .point(Vec2(9, 9)))])]), desk = Desk(m)
        for (id, code, word) in [("rotation", "tim * 2", "Did you mean “time”?"), ("rotation", "sin(time)", "Math.sin"), ("rotation", "value +", "finished"), ("rotation", "value ) 2", "can’t be read"), ("rotation", "value()", "can’t be used with brackets"),
                                 ("rotation", "var x = 2;", "no value"), ("rotation", "0 / 0", "isn’t a number"), ("rotation", "[]", "empty list"), ("rotation", "while (true) {}", "too long"), ("rotation", "thisComp.layer(\"Nobody\").rotation", "no clip called “Nobody”"),
                                 ("rotation", "thisComp.layer(9).rotation", "no clip 9"), ("rotation", "[1, 2]", "needs"), ("position", "5", "needs"), ("position", "value[2].x", "“value[2].x”"), ("position", "key(1).value.x.y", "doesn’t exist"), ("rotation", "thisLayer.cornerPin", "no “cornerPin”"), ("rotation", "new Array(-1)", "Array"),
                                 ("rotation", "function f(x) { return f(x + 1) } f(0)", "calls itself")] {
            let r = PropRef("c", id)
            guard case .failure(let e) = desk.outcome(of: code, r, m.clip!.spec(r)!) else { Issue.record("\(code): no complaint"); continue }
            #expect(e.text.contains(word) && (e.text.hasPrefix("“") || e.text.prefix(1) == e.text.prefix(1).uppercased()), "\(code): \(e.text)")
            for odd in ["Error", "undefined", "__", "evaluating", "object"] { #expect(!e.text.contains(odd), "\(code): \(e.text)") }
        }
        // A circle shows while it is being typed, not only once it is used.
        m.editComp("Add") { c in
            var k = Clip(id: "d", kind: .solid, name: "Follower", start: 0, duration: 2), p = Prop(0)
            p.expression = "thisComp.layer(\"c\").rotation + 1"
            k.props["rotation"] = p
            c.clips.append(k)
        }
        let r = PropRef("c", "rotation")
        guard case .failure(let e) = desk.outcome(of: "thisComp.layer(\"Follower\").rotation + 1", r, m.clip!.spec(r)!) else { Issue.record("no circle"); return }
        #expect(e.text.contains("circle") && m.problems.isEmpty)
    }
}
