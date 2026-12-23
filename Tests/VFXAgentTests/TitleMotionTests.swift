import Foundation
import Testing
@testable import VFXAgent
import VFXCore
import VFXEffects
import VFXRender
import simd

/// Movements, turns, fades and transitions of a title are those of all it is made of, whichever of its clips is named.
@Suite struct TitleMotionTests {
    /// A title with its clips c1, c2… from 1 to 6 s, and a solid of 12 s after them.
    private func bench(_ design: String = "clean line", width: Int = 1920, height: Int = 1080) throws -> Bench {
        let b = try Bench.trip(width: width, height: height)
        b.ok(["op": "add_title", "title": .string(design), "texts": ["Ada Lovelace", "Mathematician"], "at": 1, "duration": 5])
        b.ok(["op": "add_solid", "color": "navy", "duration": 12])
        return b
    }

    private func title(_ b: Bench) -> [Clip] { Titles.parts("c1", b.c) }
    private func carrier(_ b: Bench) -> Clip? { Carrier.of(title(b)) }
    /// The boxes of all that can be seen of a title at a time of the video.
    private func boxes(_ b: Bench, _ t: Double) -> [ID: Titles.Box] {
        let c = b.c
        return Dictionary(uniqueKeysWithValues: Titles.seen(Titles.parts("c1", c), c).filter { $0.contains(t) }.compactMap { k in Sizing.box(k, b.p, c, at: t).map { (k.id, $0) } })
    }
    /// Where the point of a clip is that its position tells.
    private func spot(_ id: ID, _ b: Bench, _ t: Double) -> Vec2 {
        let k = b.k(id), e = Evaluator(project: b.p, comp: b.c), a = e.value(k, "anchor", at: t - k.start).point, v = Geometry.world(k, e, time: t) * SIMD4(a.x, a.y, 0, 1)
        return Vec2(v.x, v.y)
    }
    private func value(_ id: ID, _ name: String, _ b: Bench, _ t: Double) -> Double { let k = b.k(id); return Evaluator(project: b.p, comp: b.c).value(k, name, at: t - k.start).number }
    private func near(_ a: Vec2, _ b: Vec2, _ by: Double = 0.05) -> Bool { (a - b).length <= by }
    private func near(_ a: Double, _ b: Double, _ by: Double = 0.05) -> Bool { abs(a - b) <= by }

    /// A path of a title is spread evenly in time, whichever of its clips is named.
    @Test func rovesAsOne() throws {
        let b = try bench(), path: [JSON] = [["time": 0, "value": [0, 0]], ["time": 0.5, "value": [100, 0]], ["time": 1, "value": [400, 0]], ["time": 4, "value": [800, 0]]]
        b.ok(["op": "animate", "clip": "title", "property": "position", "keyframes": .array(path), "ease": "linear"])
        b.ok(["op": "rove", "clip": "title"])
        let h = try #require(carrier(b)), t = h.prop("position").keys.map { ($0.t * 1000).rounded() / 1000 }
        #expect(t == [0, 0.5, 2, 4], "\(t)")
    }

    // MARK: All of it moves

    /// Before a movement every design looks as it did, and after it all of its clips are where they belong.
    @Test func everyDesignMovesAsOne() throws {
        _ = Bench()
        let all = PresetRegistry.shared.titles
        try #require(all.count > 30)
        for d in all {
            let b = try bench(d.id), times = [1.4, 2.2, 3.1, 5.3, 5.8]
            guard !title(b).isEmpty else { continue }
            let before = times.map { boxes(b, $0) }, old = b.c, whole = try #require(Titles.box(title(b), b.p, old), "\(d.id)"), m = (whole.min + whole.max) * 0.5
            let r = b.ok(["op": "animate", "clip": "title", "property": "scale", "from": 100, "to": 120, "start": 3.5, "end": 4])
            let h = try #require(carrier(b), "\(d.id): \(r)")
            #expect(near(h.start, 1, 0.001) && near(h.end, title(b).filter { !Carrier.isOne($0) }.map(\.end).max() ?? 0, 0.001), "\(d.id)")
            for (t, then) in zip(times, before) {
                let now = boxes(b, t), k = t < 4.5 ? 1 : 1.2
                #expect(Set(now.keys) == Set(then.keys))
                for (id, x) in then {
                    guard let y = now[id] else { continue }
                    // (What tilts in 3D by itself comes a little closer when it grows.)
                    let by = k > 1 && ["rotationX", "rotationY", "depth"].contains { b.k(id).prop($0).isAnimated } ? 2 : 0.1
                    #expect(near(y.min, m + (x.min - m) * k, by) && near(y.max, m + (x.max - m) * k, by), "\(d.id) \(id) at \(t): \(x) → \(y)")
                }
            }
            // Taken away it leaves nothing behind.
            b.ok(["op": "delete_clips", "clip": .string(h.id)])
            #expect(b.c.clips == old.clips, "\(d.id)")
        }
    }

    /// Numbers are meant as get_clip shows them, for the clip that is named; places by name are places of the title.
    @Test func numbersAreThoseOfTheNamedClip() throws {
        let b = try bench(), was = b.k("c3").prop("position").keys.map(\.v.point)[1], other = spot("c4", b, 4)
        let r = b.ok(["op": "animate", "clip": "c3", "property": "position", "from": .array([.number(was.x - 500), .number(was.y)]), "to": .array([.number(was.x), .number(was.y)]), "start": 2, "end": 3])
        #expect(r.message.hasPrefix("The title c1–c4 “Ada Lovelace”: position") && r.warnings.contains { $0.contains("c1–c4 are one title, so all of it moves") && $0.contains("link") }, "\(r)")
        #expect(near(spot("c3", b, 2.9), was - Vec2(500, 0)) && near(spot("c3", b, 4.2), was) && near(spot("c4", b, 4.2), other) && near(spot("c4", b, 2.9), other - Vec2(500, 0)))
        // The answer's data tells the same.
        #expect(r.data["clips"]?.strings?.first == "c3" && r.data["keyframes"] == nil || "\(r.data)".contains("keyframes"), "\(r.data)")

        // One that was made larger: its size is what the numbers mean, too.
        b.ok(["op": "clear_animation", "clip": "c3"])
        b.ok(["op": "set", "clip": "c3", "scale": 150])
        let wide = boxes(b, 4)["c3"].map { $0.max.x - $0.min.x } ?? 0
        b.ok(["op": "animate", "clip": "c3", "property": "scale", "from": 150, "to": 300, "start": 2, "end": 3])
        #expect(near(boxes(b, 2.5)["c3"].map { $0.max.x - $0.min.x } ?? 0, wide, 0.3) && near(boxes(b, 4.2)["c3"].map { $0.max.x - $0.min.x } ?? 0, wide * 2, 0.6))

        let c = try bench()
        c.ok(["op": "animate", "clip": "c4", "property": "position", "from": "left", "to": "center", "start": 1, "end": 2])
        let all = boxes(c, 4.5).values, a = Vec2(all.map(\.min.x).min() ?? 9, all.map(\.min.y).min() ?? 9), z = Vec2(all.map(\.max.x).max() ?? 9, all.map(\.max.y).max() ?? 9)
        #expect(near((a + z) * 0.5, .zero, 0.1), "\(a) \(z)")
    }

    @Test func turnsAreThoseOfTheWholeTitle() throws {
        let b = try bench("two boxes"), old = b.c.clips, before = boxes(b, 3)
        let r = b.ok(["op": "set", "clip": "c4", "rotation": 90])
        #expect(r.message.contains("rotation is 90° now, all the time (it was 0°)") && r.message.hasPrefix("The title c1–c4") && r.warnings.contains { $0.contains("all of it changed") }, "\(r)")
        // All of it turned around one point: what lay below lies left of it now.
        let now = boxes(b, 3)
        func middle(_ x: Titles.Box?) -> Vec2 { x.map { ($0.min + $0.max) * 0.5 } ?? Vec2(9999, 0) }
        let d = middle(before["c1"]) - middle(before["c3"]), e = middle(now["c1"]) - middle(now["c3"])
        #expect(near(e, Vec2(-d.y, d.x), 0.1), "\(d) \(e)")
        // A place by name holds for what can be seen then, and a scale out of the corner keeps it there.
        b.ok(["op": "set", "clip": "title", "rotation": 0])
        #expect(b.c.clips == old && carrier(b) == nil)
        b.ok(["op": "set", "clip": "c2", "tilt": 30])
        b.ok(["op": "set", "clip": "c2", "depth": 200])
        #expect(carrier(b)?.prop("rotationX").value.number == 30 && carrier(b)?.prop("depth").value.number == 200)
    }

    /// With a movement or without: a place, a size and a corner mean the same.
    @Test func settingsMeanTheSameWithAMovement() throws {
        let a = try bench("solid bar"), b = try bench("solid bar")
        b.ok(["op": "animate", "clip": "title", "property": "rotation", "from": 20, "to": 0, "start": 0, "end": 0.5])
        #expect(carrier(a) == nil && carrier(b) != nil)
        for set: JSON in [["scale": 150], ["position": "top right"], ["x": 100], ["position": [120, -80]], ["scale": 80], ["position": "center"], ["position": [100, 60]]] {
            for x in [a, b] { x.ok(["op": "set", "clip": "c2", "set": set]) }
            let p = boxes(a, 4), q = boxes(b, 4)
            #expect(!p.isEmpty && p.allSatisfy { id, x in q[id].map { near(x.min, $0.min, 0.2) && near(x.max, $0.max, 0.2) } ?? false }, "\(set): \(p) \(q)")
        }
        // Twice the same is no change.
        #expect(b.ok(["op": "set", "clip": "c2", "scale": 80]).message.hasPrefix("Nothing to change"))
    }

    // MARK: Fades

    /// What the design fades by itself goes on doing so.
    @Test func fadesOfAllOfIt() throws {
        let b = try bench("two boxes"), texts = title(b).filter { $0.kind == .text }.map(\.id), forms = title(b).filter { $0.kind == .shape }.map(\.id)
        let r = b.ok(["op": "animate", "clip": "c1", "property": "opacity", "from": 0, "to": 100, "start": 1, "end": 2])
        #expect(texts.count == 2 && forms.count == 2 && carrier(b) == nil && r.message.hasPrefix("The title c1–c4"), "\(r)")
        for id in texts + forms { #expect(value(id, "opacity", b, 1.95) == 0 && near(value(id, "opacity", b, 2.5), 50, 1) && near(value(id, "opacity", b, 3.2), 100), "\(id)") }
        for id in texts { #expect(value(id, "opacity", b, b.k(id).end) < 1, "\(id) \(b.k(id).prop("opacity"))") }
        // A window is no picture: what shows through it fades.
        let w = try bench()
        w.ok(["op": "apply_motion", "clip": "title", "motion": "fade out"])
        #expect(w.k("c2").name == "Window" && w.k("c2").props["opacity"] == nil && ["c1", "c3", "c4"].allSatisfy { value($0, "opacity", w, w.k($0).end) < 1 })
        // Both ends at once, one after the other.
        w.ok(["op": "apply_motion", "clip": "title", "motion": "fade in"])
        #expect(["c1", "c3", "c4"].allSatisfy { value($0, "opacity", w, 1) < 1 && near(value($0, "opacity", w, 4), 100) && value($0, "opacity", w, w.k($0).end) < 1 })
    }

    // MARK: Motions

    @Test func motionsMoveAllOfIt() throws {
        let b = try bench(), before = boxes(b, 4)
        let r = b.ok(["op": "apply_motion", "clip": "c4", "motion": "slow push in"])
        #expect(r.message == "The title c1–c4 “Ada Lovelace”: Slow Push In over the whole clip." && r.warnings.contains { $0.contains("all of it moves") }, "\(r)")
        let now = boxes(b, 4)
        #expect(before.allSatisfy { id, x in now[id].map { near(($0.max.x - $0.min.x) / (x.max.x - x.min.x), 1.09, 0.06) } ?? false }, "\(before) \(now)")
        // A motion for letters stays with the texts.
        let t = try bench()
        t.ok(["op": "apply_motion", "clip": "title", "motion": "typewriter"])
        #expect(carrier(t) == nil && t.k("c3").prop("reveal").isAnimated)
        // What comes and goes has a place and a fade: the place is the title's, the fade that of its clips.
        let u = try bench("two boxes")
        u.ok(["op": "apply_motion", "clip": "title", "motion": "rise"])
        #expect(carrier(u)?.prop("position").isAnimated ?? false && title(u).filter { !Carrier.isOne($0) }.allSatisfy { $0.prop("opacity").isAnimated })
        // Some blur or glow on the way: every clip has an effect of its own.
        let g = try bench("two boxes")
        g.ok(["op": "apply_motion", "clip": "title", "motion": "blur in"])
        let fx = title(g).flatMap(\.effects).map(\.id)
        #expect(fx.count == 4 && Set(fx).count == 4 && carrier(g)?.effects.isEmpty ?? true)
        // The two ends of it.
        g.ok(["op": "apply_motion", "clip": "title", "motion": "slide to left"])
        #expect(boxes(g, 5.97).values.allSatisfy { $0.max.x < -900 }, "\(boxes(g, 5.97))")
    }

    /// The same movement a second time adds nothing more, and another one takes the place of all that the one before had brought along.
    @Test func aMotionTwiceIsOne() throws {
        _ = Bench()
        for m in PresetRegistry.shared.motions where m.kinds.contains(.shape) && m.kinds.count > 1 {
            let b = try bench("two boxes")
            b.ok(["op": "apply_motion", "clip": "title", "motion": .string(m.id)])
            let once = b.c, again = b.ok(["op": "apply_motion", "clip": "c1", "motion": .string(m.id)])
            #expect(b.c == once && !again.message.contains("instead of"), "\(m.id): \(again)")
        }
        let b = try bench()
        for name in ["blur in", "blur out", "slow push in"] { b.ok(["op": "apply_motion", "clip": "title", "motion": .string(name)]) }
        #expect(title(b).map { $0.effects.map(\.type) }.filter { !$0.isEmpty } == [["gaussianBlur"], ["gaussianBlur"], ["gaussianBlur"]], "\(title(b))")
        b.ok(["op": "apply_motion", "clip": "title", "motion": "rise"])
        #expect(title(b).flatMap(\.effects).allSatisfy { $0.params["radius"]?.keys.map(\.v.number) == [0, 60] }, "\(title(b))")
        b.ok(["op": "clear_animation", "clip": "c3", "property": "exit"])
        #expect(title(b).flatMap(\.effects).isEmpty, "\(title(b))")
        // A fade that came with it goes with it, and what its clips still do by themselves is told with the call that stops that.
        let d = try bench()
        d.ok(["op": "apply_motion", "clip": "c3", "motion": "rise, blur out"])
        #expect(["c1", "c3", "c4"].allSatisfy { d.k($0).prop("opacity").keys.count == 4 })
        let still = d.ok(["op": "clear_animation", "clip": "c3"])
        #expect(["c1", "c3", "c4"].allSatisfy { !d.k($0).prop("opacity").isAnimated } && d.k("c3").prop("position").isAnimated && still.message.contains("c1, c3 and c4 don't fade in any more"), "\(still)")
        #expect(still.warnings == [#"What its clips do by themselves goes on. To stop that, too: clear_animation {"clip": "c1, c3, c4"}."#], "\(still)")
        d.ok(["op": "clear_animation", "clip": "c1, c3, c4"])
        #expect(d.c.clips.allSatisfy { Motion.moving($0).isEmpty })
        for end in ["arrival", "exit"] {
            d.ok(["op": "apply_motion", "clip": "c4", "motion": "blur in, fade out"])
            d.ok(["op": "clear_animation", "clip": "c4", "property": .string(end)])
            #expect(["c1", "c3", "c4"].allSatisfy { d.k($0).prop("opacity").keys.count == 2 }, "\(end)")
            d.ok(["op": "undo", "steps": 2])
        }
        // An outline that draws itself is the shape's own business: it isn't said of words. And a sign that flickers doesn't get brighter each time.
        d.no(["op": "apply_motion", "clip": "c3", "motion": "draw on"], "is for shape clips")
        let sign = try bench("neon sign")
        for _ in 0..<3 { sign.ok(["op": "apply_motion", "clip": "title", "motion": "pop"]) }
        sign.ok(["op": "clear_animation", "clip": "title", "property": "arrival"])
        #expect(title(sign).flatMap { $0.prop("opacity").keys }.allSatisfy { (0...100).contains($0.v.number) }, "\(title(sign).map { $0.prop("opacity").keys.map(\.v.number) })")
        // Of two ways to leave at once both give way: its own, and the fade of the title.
        let e = try bench()
        e.ok(["op": "apply_motion", "clip": "c3", "motion": "blur out"])
        let sink = e.ok(["op": "apply_motion", "clip": "c3", "motion": "letters sink"]), once = e.c
        e.ok(["op": "apply_motion", "clip": "c3", "motion": "letters sink"])
        #expect(sink.message.contains(" instead of Fade Out and Slide to Left") && e.c == once, "\(sink)")
        // So does the sun of a design that fades in and rises.
        let sun = try bench("retro sunset"), slide: JSON = ["op": "apply_motion", "clip": "title", "motion": "slide from left"]
        sun.ok(slide)
        let day = sun.c
        sun.ok(slide)
        #expect(sun.c == day)
        let c = try bench(), t = Talk(c), blur: JSON = ["project": "trip", "clip": "title", "motion": "blur in"], said = [t.call("apply_motion", blur).text, t.call("apply_motion", blur).text]
        #expect(said[0].hasPrefix("The title c1–c4") && said[1].hasPrefix("The same again changed nothing more. The title c1–c4"), "\(said)")
        // What somebody gave one of its clips stays there, and there alone.
        b.ok(["op": "add_effect", "clip": "c3", "effect": "glow"])
        b.ok(["op": "animate", "clip": "c3", "property": "glow.amount", "from": 0, "to": 80])
        for name in ["flash", "flash", "blur in", "drop"] { b.ok(["op": "apply_motion", "clip": "title", "motion": .string(name)]) }
        #expect(b.k("c3").effects.map(\.type) == ["glow", "glow"] && b.k("c4").effects.map(\.type) == ["glow"] && b.k("c3").effects[0].params["amount"]?.keys.map(\.v.number) == [0, 80], "\(title(b))")
    }

    /// Nobody knows the clip that moves a title. What is said is said of the title, and the calls name the clip that was asked for.
    @Test func theTitleIsWhatIsToldAbout() throws {
        let b = try bench()
        b.no(["op": "animate", "clip": "c4", "property": "scale", "from": 100, "to": 120, "start": 7], "The title c1–c4 is over by then: it is 5 s long", "\"clip\": \"c4\"")
        #expect(b.ok(["op": "apply_motion", "clip": "c3", "motion": "flash", "duration": 20]).warnings.contains { $0.hasSuffix("the title c1–c4 is only 5 s long.") })
        let r = b.ok(["op": "batch", "commands": [["op": "animate", "clip": "c3", "property": "scale", "from": 100, "to": 120, "end": 9], ["op": "animate", "clip": "c3", "property": "rotation", "keyframes": [["time": 1, "value": 20]]]]])
        #expect(r.warnings.contains { $0.contains("The title c1–c4 is only 5 s long") } && r.warnings.contains { $0.contains("rotation of the title c1–c4 is 20° all the time") }, "\(r)")
        b.ok(["op": "animate", "clip": "c3", "property": "position", "from": "left", "to": "right"])
        let h = try #require(carrier(b)).id
        for c: JSON in [["op": "ease", "clip": "c3", "property": "scale", "ease": "snappy", "keyframe": 9], ["op": "rove", "clip": "c3"], ["op": "expression", "clip": "c3", "property": "scale", "expression": "thisLayer.foo"], ["op": "clear_animation", "clip": "c3", "property": "exit"]] {
            let r = b.run(c)
            #expect(!r.ok && !r.all.contains("Whole title") && r.all.range(of: "\\b\(h)\\b", options: .regularExpression) == nil, "\(r)")
        }
        // Neither where one is asked to choose, nor where a title is cut or gone. It is one thing there, too.
        for r in [b.no(["op": "get_clip", "clip": "c99"], "Clips: c5"), b.no(["op": "set", "set": ["opacity": 50]], "Clips: c5")] { #expect(!r.all.contains("Whole title") && !r.all.contains(h), "\(r)") }
        let cut = b.ok(["op": "split", "clip": "all", "at": 2]).message
        #expect(cut.hasPrefix("Cut 2 times: c5 “Solid” 0:00.00–0:02.00, ") && cut.contains(", the title c1–c4 “Ada Lovelace” 0:01.00–0:02.00, the title c"), "\(cut)")
        b.ok(["op": "undo"])
        let part = b.ok(["op": "delete_range", "from": 2, "to": 3]).message
        #expect(part.contains("New, because it was cut in two: the title c") && !part.contains("Whole title"), "\(part)")
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "delete_range", "from": 0, "to": 6]).message.contains(" The title c1–c4 “Ada Lovelace” was all in there, so it is gone."))
        // Nor where nothing is new.
        b.ok(["op": "undo"])
        let all: JSON = ["op": "set", "clip": "all", "set": ["enabled": false]]
        b.ok(all)
        #expect(Set(b.ok(all).message.components(separatedBy: " and ").flatMap { $0.components(separatedBy: ": ") }) == ["Nothing to change", "c5 “Solid”", "the title c1–c4 “Ada Lovelace” are like that already."])
    }

    /// A fade to nothing with only a length is how a title leaves, like any other clip. At its beginning it would be gone for the rest of its time.
    @Test func aTitleFadesAtItsEnd() throws {
        let b = try bench(), r = b.ok(["op": "animate", "clip": "c3", "property": "opacity", "to": 0, "duration": 1])
        let seen = [2.5, 4.9, 5.9].map { value("c3", "opacity", b, $0) }
        #expect(near(seen[0], 100) && near(seen[1], 100) && seen[2] < 5, "\(seen)")
        #expect(r.warnings.contains { $0.hasPrefix("Without a “start” the title c1–c4 fades at its end, from 4 s to 5 s.") }, "\(r)")
    }

    /// The opacity of a title is set moment by moment, like that of a text: each joins those that are there. They multiplied each other, and a title that
    /// began at 0 was never seen again.
    @Test func opacityMomentByMoment() throws {
        for (design, isSet) in ["clean line", "cinematic", "chapter", "glitch title", "word slam"].flatMap({ [($0, true), ($0, false)] }) {
            let b = try bench(design), main = JSON.string(try #require(Titles.main(title(b))).id)
            for (t, v) in [(0, 0), (1, 100), (3, 60)] as [(JSON, JSON)] {
                b.ok(isSet ? ["op": "set", "clip": main, "at": t, "set": ["opacity": v]] : ["op": "animate", "clip": main, "property": "opacity", "keyframes": [["time": t, "value": v]]])
            }
            for (t, v) in [(1, 0), (2, 100), (4, 60)] as [(Double, Double)] {
                for k in Titles.seen(title(b), b.c) where k.contains(t) { let now = value(k.id, "opacity", b, t); #expect(near(now, v), "\(design), \(k.label) at \(t): \(now)") }
            }
        }
        // What was 0 all the time comes back as well.
        let b = try bench()
        b.ok(["op": "set", "clip": "title", "set": ["opacity": 0]])
        b.ok(["op": "animate", "clip": "c3", "property": "opacity", "from": 0, "to": 100, "duration": 1])
        let now = value("c3", "opacity", b, 3)
        #expect(near(now, 100), "\(now)")
        // In a batch one alone is told when no other came.
        let c = try bench(), one: JSON = ["op": "animate", "clip": "c3", "property": "opacity", "keyframes": [["time": 1, "value": 50]]], two: JSON = ["op": "animate", "clip": "c3", "property": "opacity", "keyframes": [["time": 2, "value": 80]]]
        func alone(_ steps: [JSON]) -> Bool { defer { c.ok(["op": "undo"]) }; return c.ok(["op": "batch", "commands": .array(steps)]).warnings.contains { $0.hasPrefix("One keyframe alone moves nothing: opacity of the title c1–c4 is 50% all the time.") } }
        let told = (alone([one]), alone([one, two]))
        #expect(told == (true, false))
        // What comes after its end is told, for the title as well as for one clip.
        for (id, name, last) in [("c3", "The title c1–c4", 5.0), ("c5", "c5", 12)] {
            let r = c.ok(["op": "set", "clip": .string(id), "at": 20, "set": ["opacity": 0]]), now = value(id, "opacity", c, (id == "c3" ? 1 : 0) + last - 0.3)
            #expect(r.warnings.contains { $0.hasPrefix("\(name) is only \(Int(last)) s long, so the movement (until 20 s) is cut off by its end: opacity gets to ") } && now > 20, "\(r.all) \(now)")
        }
    }

    @Test func keyframesOneByOne() throws {
        let b = try bench()
        let r = b.ok(["op": "set", "clip": "c3", "scale": 100, "at": 1])
        #expect(r.message.hasPrefix("The title c1–c4"), "\(r)")
        b.ok(["op": "set", "clip": "c4", "scale": 160, "rotation": 5, "at": 2])
        let h = try #require(carrier(b))
        #expect(h.prop("scale").keys.map(\.t) == [0, 1, 2] && h.prop("scale").keys.map(\.v.point.x) == [100, 100, 160] && h.prop("rotation").isAnimated)
        // Colors belong to the clip that is named, also in the same call.
        b.ok(["op": "set", "clip": "c3", "color": "gold", "x": 0, "at": 2])
        #expect(b.k("c3").prop("color").isAnimated && !b.k("c4").prop("color").isAnimated && carrier(b)?.prop("position").isAnimated ?? false)
        b.ok(["op": "ease", "clip": "c3", "property": "scale", "ease": "linear"])
        #expect(carrier(b)?.prop("scale").keys.first?.out == .linear)
        // Without a name all of the title's movement is meant, not what its design does.
        let own = b.k("c1").props
        b.ok(["op": "clear_animation", "clip": "title"])
        #expect(b.k("c1").props == own && carrier(b).map { !$0.prop("scale").isAnimated && !$0.prop("rotation").isAnimated } ?? true)
        // By name what the design does can be stopped, too.
        b.ok(["op": "clear_animation", "clip": "c3", "property": "position"])
        #expect(!b.k("c3").prop("position").isAnimated && b.k("c4").prop("position").isAnimated)
        // Where nothing moves it as one thing it stands still with all of its clips, as it is for most of its time.
        let c = try bench()
        c.ok(["op": "apply_motion", "clip": "c3", "motion": "flash"])
        let clear = c.ok(["op": "clear_animation", "clip": "c3"]), was = boxes(try bench(), 4), now = boxes(c, 5.5)
        #expect(title(c).allSatisfy { Motion.moving($0).isEmpty && $0.effects.allSatisfy { $0.params["amount"]?.value.number == 0 } } && ["c1", "c3", "c4"].allSatisfy { near(was[$0]?.min ?? Vec2(9, 9), now[$0]?.min ?? .zero) }, "\(was) \(now) \(clear.all)")
        #expect(clear.warnings.contains { $0.hasPrefix("c1–c4 are one title, so all of it stands still. To change c3 alone, ") }, "\(clear.all)")
        #expect(c.ok(["op": "clear_animation", "clip": "c3"]).all.hasPrefix("Nothing moves there"))
    }

    @Test func expressionsMoveAllOfIt() throws {
        let b = try bench(), before = boxes(b, 4)
        let r = b.ok(["op": "set_expression", "clip": "c3", "property": "position", "expression": "[value[0] + 30, value[1] - 10]"])
        #expect(r.message.hasPrefix("The title c1–c4"), "\(r)")
        let now = boxes(b, 4)
        #expect(before.allSatisfy { id, x in now[id].map { near($0.min - x.min, Vec2(30, -10), 0.1) } ?? false }, "\(before) \(now)")
        #expect(b.no(["op": "set_expression", "clip": "c3", "property": "position", "expression": "nonsense("]).message.contains("doesn't work"))
        #expect(b.c.clips.filter(Carrier.isOne).count == 1)
        b.ok(["op": "set_expression", "clip": "c3", "property": "position", "expression": ""])
        #expect(carrier(b) == nil && b.k("c1").parent == nil)
    }

    // MARK: Afterwards

    @Test func aMovedTitleIsStillATitle() throws {
        let b = try bench(), plain = try bench()
        b.ok(["op": "apply_motion", "clip": "title", "motion": "slide from left"])
        b.ok(["op": "animate", "clip": "title", "property": "rotation", "from": 0, "to": 10, "start": 4.4, "end": 5])
        let h = try #require(carrier(b)?.id), out = b.ok(["op": "read_project"]).message
        #expect(out.contains("title c1–c4 0:01.00–0:06.00 on lanes 1 to 4: ") && out.contains("\(h) moves all of it {position animated, rotation animated}") && !out.contains("Whole title"), "\(out)")
        #expect(b.ok(["op": "get_clip", "clip": "c4"]).message.contains("all of its title moves with \(h): position "))
        // Longer: it comes in as before and turns at its new end, and the design has its own times.
        b.ok(["op": "set", "clip": "c4", "duration": 8]); plain.ok(["op": "set", "clip": "c4", "duration": 8])
        #expect(b.k(h).duration == 8 && near(b.k(h).prop("rotation").keys.last?.t ?? 0, 8, 0.04) && near(b.k(h).prop("position").keys.first?.t ?? 9, 0, 0.04), "\(b.k(h).prop("rotation").keys.map(\.t))")
        for id in ["c1", "c2", "c3", "c4"] { var k = b.k(id); k.parent = plain.k(id).parent; #expect(k.props == plain.k(id).props && k.duration == plain.k(id).duration, "\(id)") }
        // Elsewhere, later, higher, twice.
        b.ok(["op": "move", "clip": "c1", "to": 3]); plain.ok(["op": "move", "clip": "c1", "to": 3])
        #expect(b.k(h).start == 3 && near(boxes(b, 7)["c3"]?.min ?? .zero, boxes(plain, 7)["c3"]?.min ?? Vec2(99, 99), 0.1))
        let copy = b.ok(["op": "duplicate", "clip": "c3", "to": 14]).data["clips"]?.strings ?? [], two = copy.compactMap { b.c.clip($0) }
        #expect(two.count == 5 && two.filter(Carrier.isOne).count == 1 && two.filter { $0.parent == two.first(where: Carrier.isOne)?.id }.count == 4, "\(two.map { $0.name })")
        b.ok(["op": "delete_clips", "clip": .string(copy.first { b.k($0).kind == .text } ?? "")])
        #expect(b.c.clips.filter(Carrier.isOne).count == 1)
        // Cut in two: the movement goes on where it was.
        let at = boxes(b, 10.6)
        b.ok(["op": "split", "clip": "c3", "at": 10.5])
        let right = b.c.clips.filter { Titles.parts($0.id, b.c).contains(where: Carrier.isOne) && $0.start > 10 && $0.name == "Name" }
        #expect(right.count == 1 && b.c.clips.filter(Carrier.isOne).count == 2 && right.allSatisfy { k in near(Sizing.box(k, b.p, b.c, at: 10.6)?.min ?? .zero, at["c3"]?.min ?? Vec2(99, 99), 0.1) })
        #expect(b.ok(["op": "check"]).data["problems"]?.array?.contains { "\($0)".contains("Whole title") } != true)
        // All gone at once.
        b.ok(["op": "delete_clips", "clip": "titles"])
        #expect(b.c.clips.map(\.kind) == [.solid])
    }

    /// What moves a title can go alone, and a clip of it can leave.
    @Test func partsOfAMovedTitle() throws {
        let b = try bench(), old = b.c.clips
        b.ok(["op": "animate", "clip": "title", "property": "x", "from": -2000, "to": 0, "start": 0, "end": 1])
        let h = try #require(carrier(b)?.id), r = b.ok(["op": "delete_clips", "clip": .string(h)])
        #expect(b.c.clips == old && r.warnings.contains { $0.contains("c1–c4 is still there and no longer moves") }, "\(r)")
        b.ok(["op": "undo"])
        b.ok(["op": "set", "clip": "c4", "link": "none"])
        #expect(b.k("c4").parent == nil && b.k("c3").parent == h && b.k("c4").props == old.first { $0.id == "c4" }?.props)
        // A second line that gets words again moves with the rest.
        let e = try Bench.trip(width: 1920, height: 1080), ids = e.ok(["op": "add_title", "title": "clean line", "texts": ["Ada Lovelace"], "at": 1, "duration": 5]).data["clips"]?.strings ?? []
        e.ok(["op": "apply_motion", "clip": "title", "motion": "slide from right"])
        let all = Titles.parts(ids[0], e.c)
        #expect(all.count == ids.count + 1 && all.filter { !Carrier.isOne($0) && $0.parent == nil }.isEmpty)
        // Locked clips stay where they are, with a word about it.
        let l = try bench()
        l.ok(["op": "set", "clip": "c1", "locked": true])
        #expect(l.ok(["op": "apply_motion", "clip": "c3", "motion": "slide from left"]).warnings.contains { $0.contains("c1") && $0.contains("locked") } && l.k("c1").parent == nil && l.k("c3").parent != nil)
        // All clips of the video at once: what moves the title has no volume or color, and that is nobody's problem.
        #expect(b.ok(["op": "set", "clip": "all", "blend": "screen", "opacity": 90]).warnings.allSatisfy { !$0.contains(h) })
    }

    /// Nothing is said of a change to a title that was taken back, because something in it is locked.
    @Test func whatWasTakenBackIsNotTold() throws {
        let b = try bench()
        b.ok(["op": "add_text", "text": "Hi", "at": 8, "duration": 3])
        b.ok(["op": "animate", "clip": "c1", "property": "scale", "from": 100, "to": 110]); b.ok(["op": "set", "clip": "c3", "locked": true])
        let was = title(b)
        for (call, new) in [(["op": "set", "clip": "all", "set": ["scale": 120]], "scale is 120% now"), (["op": "apply_motion", "clip": "all", "motion": "slow push in", "duration": 2], "Slow Push In")] as [(JSON, String)] {
            let r = b.ok(call)
            #expect(title(b) == was && r.message.contains(new) && !r.message.contains("title") && r.warnings.contains { $0.contains("The title c1–c4 can't get another place or movement while c3 “Ada Lovelace” in it is locked.") } && !r.all.contains("removed") && !r.all.contains("c1–c4 has"), "\(r)")
            b.ok(["op": "undo"])
        }
    }

    /// What is locked in a title stays as it is, whichever setting the title gets. Where it would go along or be hidden nothing of the title goes.
    @Test func whatIsLockedInATitleStays() throws {
        let b = try bench(), unlock = #"Unlock with set {"clip": "c3", "set": {"locked": false}}"#
        b.ok(["op": "set", "clip": "c3", "locked": true])
        let was = b.k("c3")
        // The words are seen through the window, so they can't be without it, and not at another time.
        for (name, v) in [("position", "center"), ("x", 100), ("scale", 120), ("rotation", 10), ("start", 3), ("duration", 4), ("end", 5)] as [(String, JSON)] { b.no(["op": "set", "clip": "c1", "set": [name: v]], "The title c1–c4 can't get another “\(name)” while c3 “Ada Lovelace” in it is locked. \(unlock)") }
        for call in [["op": "set", "clip": "c1", "set": ["lane": 6]], ["op": "move", "clip": "c1", "lane": 6]] as [JSON] {
            let r = b.ok(call)
            #expect(b.k("c3") == was && b.k("c1").lane == 6 && r.warnings.contains("c3 “Ada Lovelace” is locked, so it was left out."), "\(r)")
            b.ok(["op": "undo"])
        }
        for (call, what) in [(["op": "trim", "duration": 4], "trimmed"), (["op": "move", "to": 3], "moved"), (["op": "move", "by": 1, "lane": 6], "moved")] as [([String: JSON], String)] { b.no(.object(call.merging(["clip": "c1"]) { $1 }), "The title c1–c4 can't be \(what) while c3 “Ada Lovelace” in it is locked. \(unlock)") }
        let lane = b.ok(["op": "set", "clip": "c1", "set": ["lane": 6]])
        #expect(b.k("c3") == was && lane.warnings.contains("c3 “Ada Lovelace” is locked, so it was left out.") && lane.message.hasPrefix("c1 “Line”, c2 “Window”, c4 “Mathematician”: ") && lane.warnings.contains { $0.contains("changed except what is locked") }, "\(lane)")
        b.ok(["op": "undo"])
        for (name, v) in [("enabled", false), ("opacity", 50)] as [(String, JSON)] {
            let r = b.ok(["op": "set", "clip": "title", "set": [name: v]])
            #expect(b.k("c3") == was && r.message.hasPrefix("c4 “Mathematician”, c1 “Line”: ") && r.warnings == ["c3 “Ada Lovelace” is locked, so it was left out."], "\(name): \(r)")
            b.ok(["op": "undo"])
        }
        // A cut would tear it apart, and what is named beside it is cut nevertheless.
        for who in ["title", "c1"] { b.no(["op": "split", "clip": .string(who), "at": 3], "The title c1–c4 can't be cut while c3 “Ada Lovelace” in it is locked. " + unlock) }
        // So would a group that has only the rest of it.
        for who in ["title", "c4", "c5, title", "all"] {
            let r = b.no(["op": "group", "clip": .string(who)], "The title c1–c4 can't be grouped while c3 “Ada Lovelace” in it is locked. " + unlock)
            #expect(title(b).count == 4 && !r.all.contains("left out"), "\(r.all)")
        }
        let cut = b.ok(["op": "split", "clip": "all", "at": 3])
        #expect(b.k("c3") == was && b.k("c1").duration == 5 && cut.message.hasPrefix("Cut once: c5 “Solid” ") && cut.warnings.contains { $0.contains("The title c1–c4 can't be cut") }, "\(cut)")
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "add_transition", "clip": "c1", "transition": "crossfade"]).warnings.contains("c3 “Ada Lovelace” is locked, so it was left out.") && b.k("c3") == was)
        b.ok(["op": "undo"])
        // So it is with the window, and other clips go without this title.
        b.ok(["op": "set", "clip": "c3", "locked": false]); b.ok(["op": "set", "clip": "c2", "locked": true])
        b.no(["op": "move", "clip": "title", "to": 3], "The title c1–c4 can't be moved while c2 “Window” in it is locked.")
        let hi = b.ok(["op": "add_text", "text": "Hi", "at": 7, "duration": 1]).clip, some = b.ok(["op": "move", "clip": "texts", "by": 1])
        #expect(b.k(hi).start == 8 && b.k("c3").start == was.start && some.warnings.contains { $0.contains("The title c1–c4 can't be moved while c2 “Window” in it is locked.") }, "\(some)")
        b.ok(["op": "undo"]); b.ok(["op": "undo"]); b.ok(["op": "set", "clip": "c2", "locked": false]); b.ok(["op": "set", "clip": "c3", "locked": true])
        // What the same call unlocks goes along, and a line that nothing hangs on stays alone.
        b.ok(["op": "set", "clip": "title", "set": ["locked": false, "position": "center"]])
        #expect(!b.k("c3").locked && b.k("c3").props != was.props)
        b.ok(["op": "undo"]); b.ok(["op": "set", "clip": "c3", "locked": false]); b.ok(["op": "set", "clip": "c1", "locked": true])
        let line = b.k("c1"), r = b.ok(["op": "set", "clip": "title", "position": "center"])
        #expect(b.k("c1") == line && r.message.hasPrefix("c2 “Window”, c3 “Ada Lovelace”, c4 “Mathematician”: position") && r.warnings == ["c1 “Line” is locked, so it was left out."], "\(r)")
        for (name, v) in [("start", 3), ("duration", 4), ("end", 5)] as [(String, JSON)] {
            b.ok(["op": "undo"])
            let r = b.ok(["op": "set", "clip": "c3", "set": [name: v]])
            #expect(b.k("c1") == line && r.warnings.contains("c1 “Line” is locked, so it was left out.") && r.message.hasPrefix("c2 “Window”, c3 “Ada Lovelace”, c4 “Mathematician”: ") && r.warnings.contains { $0.contains("changed except what is locked") }, "\(name): \(r)")
        }
        b.ok(["op": "undo"])
        #expect(b.ok(["op": "trim", "clip": "c3", "duration": 3]).message.contains(" s long (") && b.k("c1") == line)
        b.ok(["op": "undo"])
        // Another length is the same with each command.
        let long = [["op": "set", "clip": "title", "duration": 4], ["op": "trim", "clip": "title", "duration": 4]].map { (j: JSON) -> (String, [Clip]) in let r = b.ok(j), all = title(b); b.ok(["op": "undo"]); return (r.message, all) }
        #expect(long[0].0.hasPrefix("c2 “Window”, c3 “Ada Lovelace”, c4 “Mathematician”: 4.6 s → 4 s long (0:01.20–0:05.20)") && long[0] == long[1] && long[0].1.first == line, "\(long)")
        // Locked after the title was moved as a whole: it hangs on what moves the title.
        b.ok(["op": "set", "clip": "c1", "locked": false]); b.ok(["op": "apply_motion", "clip": "title", "motion": "slow push in"]); b.ok(["op": "set", "clip": "c3", "locked": true])
        let all = b.c.clips
        for call in [["op": "set", "clip": "title", "position": "top"], ["op": "set", "clip": "title", "start": 3], ["op": "apply_motion", "clip": "title", "motion": "pulse"], ["op": "animate", "clip": "c4", "property": "x", "from": 0, "to": 90],
                     ["op": "ease", "clip": "c4", "property": "scale", "ease": "snappy"], ["op": "clear_animation", "clip": "c4"]] as [JSON] { b.no(call, "The title c1–c4 can't get another", unlock) }
        let pulse = b.ok(["op": "apply_motion", "clip": "all", "motion": "pulse"])
        #expect(b.c.clips.filter { $0.kind != .solid } == all.filter { $0.kind != .solid } && pulse.message.contains("Pulse") && pulse.warnings.contains { $0.contains(unlock) }, "\(pulse)")
    }

    /// “The title” is locked and unlocked with its line and its window, so nothing takes them from it.
    @Test func aTitleIsLockedAsAWhole() throws {
        let b = try bench()
        #expect(b.ok(["op": "set", "clip": "title", "set": ["locked": true]]).message.hasPrefix("The title c1–c4 “Ada Lovelace”: locked off → on."))
        let was = b.c.clips.filter { $0.kind != .solid }
        b.ok(["op": "delete_clips", "clip": "all"])
        #expect(b.c.clips == was && was.count == 4)
        for call in [["op": "set", "clip": "title", "position": "top"], ["op": "move", "clip": "title", "to": 3], ["op": "delete_clips", "clip": "title"]] as [JSON] { b.no(call, #"Unlock with set {"clip": "c1, c2, c3, c4", "set": {"locked": false}}"#) }
        #expect(b.ok(["op": "set", "clip": "title", "set": ["locked": false, "opacity": 50]]).warnings.allSatisfy { !$0.contains("left out") } && b.k("c1").prop("opacity").value.number == 50)
    }

    /// A size for “the title” is one for all of it: with the same size its lines would lie over each other, and stick out of their box.
    @Test(arguments: ["clean line", "solid bar", "clean title"]) func theSizeOfATitle(_ design: String) throws {
        let b = try bench(design), first = boxes(b, 3), name = try #require(Titles.main(Titles.parts("c1", b.c))), was = name.prop("size").value.number
        func large(_ by: Double) -> Bool { let now = boxes(b, 3); return !first.isEmpty && first.allSatisfy { id, x in now[id].map { near($0.max - $0.min, (x.max - x.min) * by, 2) } ?? false } }
        let r = b.ok(["op": "set", "clip": "title", "set": ["size": .number(was * 1.5)]])
        #expect(large(1.5) && r.message.contains("scale 100% → 150%") && r.warnings.contains("\(name.label) is \((was * 1.5).short) px large now. All of the title was scaled, so the rest keeps its proportions."), "\(r)")
        // Sent twice it changes nothing, and other words for it do the same.
        #expect(b.ok(["op": "set", "clip": "title", "set": ["size": .number(was * 1.5)]]).message.hasPrefix("Nothing to change: the title c1"))
        b.ok(["op": "undo"])
        for call in [["clip": "title", "font_size": "bigger"], ["clip": "texts", "text_size": .number(was * 1.5)], ["clip": .list(Titles.parts("c1", b.c).map(\.id)), "size": "150%"]] as [[String: JSON]] {
            b.ok(.object(call.merging(["op": "set"]) { $1 }))
            #expect(large(1.5), "\(call)")
            b.ok(["op": "undo"])
        }
        // One line by its id gets its size alone.
        b.ok(["op": "set", "clip": .string(name.id), "size": 30])
        #expect(b.k(name.id).prop("size").value.number == 30 && b.k(name.id).prop("scale") == name.prop("scale"))
        // Shapes without words have a width and a height.
        let bar = try bench("progress bar")
        bar.ok(["op": "set", "clip": "shapes", "set": ["size": [80, 30]]])
        #expect(bar.c.clips.filter { $0.kind == .shape }.allSatisfy { $0.prop("shapeSize").value.point == Vec2(80, 30) })
    }

    /// All of its lines together, what was made last or by a step of a batch, and “title” for one in a group are the whole title for a size, standing or moving.
    @Test func aSizeForAllOfItsLines() throws {
        let b = try bench("solid bar"), name = try #require(Titles.main(title(b))), lines = JSON.list(title(b).filter { $0.kind == .text }.map(\.id)), first = boxes(b, 3)
        func large() -> Bool { let now = boxes(b, 3); return first.count == 4 && first.allSatisfy { id, x in now[id].map { near($0.max - $0.min, (x.max - x.min) * 1.5, 2) } ?? false } }
        let r = b.ok(["op": "set", "clip": lines, "size": 90])
        #expect(large() && r.message.contains("scale 100% → 150%") && r.warnings == ["\(name.label) is 90 px large now. All of the title was scaled, so the rest keeps its proportions."], "\(r)")
        b.ok(["op": "undo"])
        for more in [["clip": "title", "from": 60, "to": 90], ["clip": lines, "from": ["size": 60], "to": ["size": "90px"]], ["clip": "title", "keyframes": [["time": 0, "value": 60], ["time": 1, "value": "150%"]]]] as [[String: JSON]] {
            let r = b.ok(.object(["op": "animate", "property": "size", "duration": 1].merging(more) { $1 }))
            #expect(large() && r.message.contains("150%") && r.warnings.contains { $0.hasSuffix("at 100% \(name.label) is 60 px large.") }, "\(more): \(r)")
            b.ok(["op": "undo"])
        }
        #expect(b.ok(["op": "animate", "clip": .string(name.id), "property": "size", "from": 60, "to": 70]).message.contains("size 60 px → 70 px") && carrier(b) == nil)
        // By the step that made it, and as what was made last.
        let n = try Bench.trip(width: 1920, height: 1080)
        for who in ["$t", "$1", "$1.clip", "$last", "last"] {
            n.ok(["op": "batch", "steps": [["op": "add_title", "title": "solid bar", "texts": ["Ada Lovelace", "Mathematician"], "at": 1, "as": "t"], ["op": "set", "clip": .string(who), "size": 90]]])
            let all = try #require(Titles.all(n.c).first)
            #expect(all.filter { $0.kind == .text }.allSatisfy { $0.prop("scale").value.point == Vec2(150, 150) } && Titles.main(all)?.prop("size").value.number == 60, "\(who)")
            n.ok(["op": "undo"])
        }
        let g = try bench("solid bar"), group = g.ok(["op": "group", "clip": "title", "name": "Words"]).clip
        g.ok(["op": "set", "clip": "title", "size": 90])
        #expect(g.p.comp(g.k(group).comp)?.clips.filter { $0.kind == .text }.map { $0.prop("scale").value.point.x } == [150, 150])
    }

    /// In a frame of another shape it stands where it would stand without its movement, and moves as far as before, as a part of the frame.
    @Test(arguments: ["clean line", "two boxes", "clean title", "rolling credits"]) func anotherFrame(_ design: String) throws {
        let b = try bench(design), plain = try bench(design)
        for x in [b, plain] { x.ok(["op": "set", "clip": "title", "position": "bottom right"]) }
        b.ok(["op": "animate", "clip": "title", "property": "x", "from": -400, "to": "+400", "start": 0, "end": 1])
        b.ok(["op": "undo"])
        let was = boxes(b, 1.1)
        b.ok(["op": "animate", "clip": "title", "property": "rotation", "from": 90, "to": 0, "start": 0, "end": 1])
        #expect(!was.isEmpty)
        for x in [b, plain] { x.ok(["op": "update_project", "format": "vertical"]) }
        let p = boxes(plain, 4), q = boxes(b, 4)
        #expect(!p.isEmpty && p.allSatisfy { id, x in q[id].map { near(x.min, $0.min, 1) && near(x.max, $0.max, 1) } ?? false }, "\(design): \(p) \(q)")
    }

    /// A slide from beyond the left edge comes from beyond the left edge in every frame.
    @Test func distancesGoWithTheFrame() throws {
        let b = try bench("two boxes")
        b.ok(["op": "animate", "clip": "title", "property": "position", "from": [-1400, 300], "to": [-600, 300], "start": 0, "end": 1])
        let far = title(b).filter { !Carrier.isOne($0) }.map(\.id)
        b.ok(["op": "update_project", "format": "vertical"])
        let h = try #require(carrier(b)), q = h.prop("position").keys
        #expect(far.count == 4 && near((q.last?.v.point.x ?? 0) - (q.first?.v.point.x ?? 0), 800 * 1080 / 1920, 1), "\(q.map(\.v))")
        #expect(boxes(b, 1.03).values.allSatisfy { $0.max.x < -400 }, "\(boxes(b, 1.03))")
    }

    // MARK: Transitions and names

    @Test func aTransitionIsOneOfAllOfIt() throws {
        let b = try bench(), r = b.ok(["op": "add_transition", "clip": "c3", "transition": "crossfade", "side": "both", "duration": 0.5])
        #expect(r.message.contains("start of the title c1–c4") && r.message.contains("end of the title c1–c4") && r.message.components(separatedBy: "start of").count == 2, "\(r)")
        #expect(["c1", "c3", "c4"].allSatisfy { b.k($0).transitionIn != nil && b.k($0).transitionOut != nil } && b.k("c2").transitionIn == nil)
        #expect(b.ok(["op": "read_project"]).message.contains("<starts with Cross Dissolve 0.5 s> <ends with Cross Dissolve 0.5 s>"))
        b.ok(["op": "remove_transition", "clip": "c4", "side": "end"])
        #expect(["c1", "c3", "c4"].allSatisfy { b.k($0).transitionIn != nil && b.k($0).transitionOut == nil })
        // Words that follow each other keep their cuts.
        let w = try bench("word slam")
        w.ok(["op": "add_transition", "clip": "title", "transition": "crossfade"])
        #expect(w.c.clips.contains { $0.transitionIn != nil } && Timeline.transitions(w.c).allSatisfy { $0.from == nil }, "\(Timeline.transitions(w.c))")
    }

    @Test func theTitleIsNotACaption() throws {
        let b = try bench()
        b.ok(["op": "add_captions", "captions": [["start": 7, "end": 8, "text": "First"], ["start": 8, "end": 9, "text": "Second"]]])
        let r = b.ok(["op": "set", "clip": "title", "color": "gold"]), gold = b.c.clips.filter { $0.kind == .text && $0.prop("color").value.color == b.k("c3").prop("color").value.color }.map(\.id)
        #expect(r.warnings.isEmpty && Set(gold) == ["c3", "c4"], "\(r) \(gold)")
        // New words for the title are those of its main line.
        let t = b.ok(["op": "set", "clip": "title", "text": "Grace Hopper"])
        #expect(b.k("c3").says == "Grace Hopper" && b.k("c4").says == "Mathematician" && t.warnings.contains { $0.contains("c4") && $0.contains("stays") }, "\(t)")
        #expect(b.ok(["op": "get_clip", "clip": "title"]).ok && b.ok(["op": "add_mask", "clip": "title", "shape": "ellipse"]).ok && b.k("c3").masks.count == 1)
        // Several of them: all are meant, with a word about it.
        b.ok(["op": "add_title", "title": "solid bar", "texts": ["Ada", "Poet"], "at": 10])
        #expect(b.ok(["op": "set", "clip": "title", "color": "red"]).warnings.contains { $0.contains("fits") })
        #expect(b.ok(["op": "set", "clip": "titles", "color": "white"]).warnings.isEmpty)
    }

    // MARK: What a design brings with it

    /// Which ready-made way a clip comes or goes in.
    private func way(_ g: MotionPreset.Group, _ k: Clip, _ b: Bench) -> String? { MotionPreset.applied(g, to: k, comp: b.c, size: Sizing.natural(k, b.p, b.c))?.preset.name }
    private func words(_ b: Bench) -> Clip? { b.c.clips.first { $0.kind == .text } }

    /// “A title that bounces in”: it did, and nobody saw it, because the design had it come out of the depth at the same time.
    @Test func whatIsAskedForReplacesTheDesignsOwnWay() throws {
        let b = try Bench.trip(width: 1920, height: 1080)
        b.ok(["op": "add_title", "title": "Chrome Y2K", "texts": ["Y2K DREAMS"], "at": 0, "duration": 4])
        let plain = try #require(words(b))
        try #require(way(.enter, plain, b) == "Zoom In" && way(.leave, plain, b) == "Zoom Past")
        b.ok(["op": "delete_clips", "clip": "all"])
        let r = b.ok(["op": "add_title", "title": "Chrome Y2K", "texts": ["Y2K DREAMS"], "motion": "bounce in", "at": 0, "duration": 4])
        #expect(r.message.contains("It arrives with Pop") && r.message.contains("instead of Zoom In") && r.warnings.isEmpty, "\(r.all)")
        let now = try #require(words(b)), all = try #require(Carrier.of(Titles.parts(now.id, b.c)))
        /// Whether the words come in at once, as Pop has it, and from no distance.
        func popped() -> Bool { let k = b.k(now.id), o = k.props["opacity"]?.keys ?? []; return (k.props["depth"]?.keys ?? []).allSatisfy { $0.t > 3 } && o.count > 1 && o[1].t < 0.1 }
        #expect(popped() && way(.leave, now, b) == "Zoom Past" && !(all.props["scale"]?.keys.isEmpty ?? true))
        // Other words leave it like that, and the end can be another one as well.
        b.ok(["op": "set", "clip": .string(now.id), "text": "Y2K FOREVER"])
        #expect(popped())
        let out = b.ok(["op": "apply_motion", "clip": .string(now.id), "motion": "fade out"])
        #expect(out.message.contains("leaves with Fade Out") && out.message.contains("instead of Zoom Past") && way(.leave, b.k(now.id), b) == "Fade Out" && b.k(now.id).props["depth"] == nil, "\(out.all)")
    }

    /// Words that come from behind an edge do that later than the title begins, and letters that are typed are what the design is: both stay, and the first is told.
    @Test func whatIsTheDesignStays() throws {
        let b = try Bench.trip(width: 1920, height: 1080), r = b.ok(["op": "add_title", "title": "Line Reveal", "texts": ["Rome"], "motion": "bounce in", "at": 0, "duration": 4])
        #expect(r.warnings.contains { $0.contains("come 0.4 s later, in a way of their own") && $0.contains("not much of Pop") }, "\(r.all)")
        let there = try #require(words(b))
        #expect(way(.enter, there, b) == "Slide from Bottom")
        for d in PresetRegistry.shared.titles {
            b.ok(["op": "delete_clips", "clip": "all"])
            b.ok(["op": "add_title", "title": .string(d.id), "texts": ["Rome", "in May"], "at": 0, "duration": 5])
            let typed = b.c.clips.filter { way(.enter, $0, b) == "Typewriter" }.map(\.id)
            // (A title of one clip is moved like any other text: the new way in takes the place of the old one, and that is told.)
            guard let one = typed.first, Titles.parts(one, b.c).count > 1 else { continue }
            let letters = typed.map { b.k($0).props["reveal"] }
            b.ok(["op": "apply_motion", "clip": .string(one), "motion": "pop"])
            #expect(typed.map { b.k($0).props["reveal"] } == letters, "\(d.name)")
        }
    }
}
