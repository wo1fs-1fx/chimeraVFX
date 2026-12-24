@testable import EditCore
import Foundation
import Testing

private func near(_ a: Double, _ b: Double, _ e: Double = 1e-3) -> Bool { abs(a - b) <= e }

/// Expressions: what they see, what they may do, and what happens when one of them is wrong.
@Suite struct ExpressionTests {
    /// Something to ask a composition with these clips.
    private func scene(_ clips: Clip...) -> Evaluator {
        var p = Project(id: "p", name: "P")
        p.comps[0].clips = clips
        return Evaluator(project: p, comp: p.mainComp)
    }
    private func solid(_ id: ID = "c1", _ props: [String: Prop] = [:], start: Double = 0, duration: Double = 4) -> Clip {
        var c = Clip(id: id, kind: .solid, name: id.uppercased(), start: start, duration: duration)
        c.props = props
        return c
    }
    /// What a rotation of 0 becomes by an expression.
    private func turn(_ code: String, at t: Double = 0, _ from: Prop = 0) -> (value: Double, error: String?) {
        var p = from
        p.expression = code
        let c = solid("c1", ["rotation": p]), e = scene(c)
        return (e.value(c, "rotation", at: t).number, e.errors["c1.rotation"])
    }

    // MARK: Cutting

    /// After a cut, or with a new start, an expression goes on where it was instead of beginning again.
    @Test func runsOnThroughACut() throws {
        let keys = [Keyframe(0, 0), Keyframe(1.5, 90), Keyframe(3, 20)]
        for code in ["time * 90", "value + time / 8 * 360", "wiggle(2, 30)", "random(100)", "noise(time * 3) * 50", "loopOut('cycle')", "loopOut('offset', 1)", "valueAtTime(time - 0.5)", "velocityAtTime(time)",
                     "key(2).time * 10 + key(2).value", "timeToFrames()", "nearestKey(time).time", "posterizeTime(5); value + time", "speedAtTime(time)", "thisComp.time * 10", "thisProperty.valueAtTime(time)", "thisLayer.startTime + time"] {
            let c = solid("c1", ["rotation": Prop(0, keys: code.contains("value +") ? [] : keys, expression: code)], start: 3)
            let (a, b) = try #require(Timeline.split(c, at: 5, id: "c2")), later = Timeline.trimmed(c, start: 4, end: 7), again = try #require(Timeline.split(b, at: 6, id: "c3")).1
            let e = scene(c), after = scene(a, b), third = scene(again)
            for t in [0.0, 0.3, 0.9] {
                let want = e.value(c, "rotation", at: 2 + t).number
                #expect(near(after.value(b, "rotation", at: t).number, want), "\(code): \(want) turned into \(after.value(b, "rotation", at: t).number)")
                #expect(near(e.value(later, "rotation", at: 1 + t).number, want), "\(code), trimmed")
                #expect(near(after.value(a, "rotation", at: t).number, e.value(c, "rotation", at: t).number), "\(code), left part")
                #expect(near(third.value(again, "rotation", at: t).number, e.value(c, "rotation", at: 3 + t).number), "\(code), cut twice")
            }
            #expect(e.errors.isEmpty && after.errors.isEmpty, "\(code): \(e.errors)")
        }
        // Each part still knows where it begins and ends itself, to fade in or out.
        let c = solid("c1", ["rotation": Prop(0, expression: "(time - inPoint) * 10 + outPoint - time"), "opacity": Prop(0, expression: "time - thisLayer.inPoint")], start: 3)
        let (a, b) = try #require(Timeline.split(c, at: 4, id: "c2")), e = scene(a, b)
        #expect(near(e.value(a, "rotation", at: 0.5).number, 5.5) && near(e.value(b, "rotation", at: 0.5).number, 7.5) && near(e.value(b, "opacity", at: 0.5).number, 0.5))
    }

    // MARK: Turned into keyframes

    /// Keyframes that replace an expression show the same on every frame, with far fewer of them than frames.
    @Test func bakesIntoFewKeyframes() throws {
        let ramp = [Keyframe(0, 0, out: .bezier, outEase: [.easy]), Keyframe(0.8, 90, into: .bezier, intoEase: [.easy])]
        for (code, keys, most) in [("wiggle(2, 30)", [], 60), ("Math.sin(time * 4) * 20", [], 16), ("time * 50", [], 2), ("loopOut('pingpong')", ramp, 12), ("loopOut('cycle')", ramp, 14), ("Math.floor(time * 2) * 30", [], 8), ("time < 1 ? 0 : 40", [], 2), ("Math.max(0, time - 1) * 30", [], 2),
                                   ("value + (time > 0.8 ? velocityAtTime(0.79) * Math.sin((time - 0.8) * 18) * Math.exp(-(time - 0.8) * 5) / 18 : 0)", ramp, 30)] as [(String, [Keyframe], Int)] {
            let c = solid("c1", ["rotation": Prop(0, keys: keys, expression: code)]), e = scene(c), spec = try #require(c.spec("rotation"))
            let p = try #require(e.baked(c.prop("rotation"), spec, clip: c, key: "c1.rotation"))
            #expect(p.expression == nil && p.keys.count <= most && p.keys.count > 1, "\(code) took \(p.keys.count) keyframes")
            for i in 0..<120 { let t = Double(i) / 30, a = e.value(c, "rotation", at: t).number, b = p.keyed(at: t, path: false).number; #expect(near(a, b, 0.25), "\(code) at \(t): \(a), not \(b)") }
        }
        // A gentle movement is as close to what it was as a wide one, and takes as many keyframes.
        for code in ["wiggle(2, 30)", "wiggle(2, 0.5)", "Math.sin(time * 4) * 20", "Math.sin(time * 4)"] {
            let c = solid("c1", ["rotation": Prop(0, expression: code)]), e = scene(c), p = try #require(e.baked(c.prop("rotation"), ClipProps.rotation, clip: c, key: "c1.rotation"))
            let all = (0...120).map { e.value(c, "rotation", at: Double($0) / 30).number }, size = all.max()! - all.min()!
            let worst = (0...120).map { abs(all[$0] - p.keyed(at: Double($0) / 30, path: false).number) }.max()!
            #expect(p.keys.count <= 16 && worst < size / 190, "\(code): \(p.keys.count) keyframes, \(worst) of \(size) away from it")
        }
        // Where the movement turns is a keyframe, not a frame later. (Eased it is so slow there that a curve could go on past it unseen.)
        for (side, ease) in [(.bezier, [.easy]), (.linear, [])] as [(Keyframe.Side, [Ease])] {
            for far in [0.5, 2, 40, 600] {
                let there = [Keyframe(0, 0, out: side, outEase: ease), Keyframe(1, .number(far), into: side, intoEase: ease)]
                let c = solid("c1", ["rotation": Prop(0, keys: there, expression: "loopOut('pingpong')")]), e = scene(c)
                let p = try #require(e.baked(c.prop("rotation"), ClipProps.rotation, clip: c, key: "k"))
                #expect(p.keys.map { ($0.t * 1000).rounded() / 1000 } == [0, 1, 2, 3, 4], "\(side) to \(far)")
            }
        }
        // Each number of a place for itself, a text whenever it changes, and nothing at all for what stays.
        var c = solid("c1", ["position": Prop(.point(Vec2(100, 200)), expression: "[value[0] + Math.sin(time * 3) * 80, value[1] + time * 20]"), "opacity": Prop(80, expression: "value / 2")]), e = scene(c)
        let place = try #require(e.baked(c.prop("position"), ClipProps.position, clip: c, key: "k"))
        #expect(place.split && place.keys.count < 16)
        for i in 0...120 { let t = Double(i) / 30; #expect((e.value(c, "position", at: t).point - place.keyed(at: t, path: false).point).length < 0.6) }
        #expect(e.baked(c.prop("opacity"), ClipProps.opacity, clip: c, key: "k") == Prop(40))
        #expect(e.baked(c.prop("scale"), ClipProps.scale, clip: c, key: "k") == nil)
        c = Clip(id: "t", kind: .text, name: "T", start: 0, duration: 2)
        c.props["text"] = Prop(.text(""), expression: "Math.floor(time * 5)")
        e = scene(c)
        let text = try #require(c.spec("text")), words = try #require(e.baked(c.prop("text"), text, clip: c, key: "k"))
        #expect(words.keys.map(\.v.text) == (0...9).map { "\($0)" } && words.keyed(at: 1.39, path: false).text == "6")
    }

    // MARK: Lists

    /// Lists are added like numbers or refused with a word about it, never glued together as text.
    @Test func listsAreNotText() {
        for (code, want) in [("value + [5, 5]", Vec2(15, 25)), ("value - [5, 5]", Vec2(5, 15)), ("value * 2", Vec2(20, 40)), ("value / 2", Vec2(5, 10)), ("add(value, [5, 5])", Vec2(15, 25)), ("mul(value, 2)", Vec2(20, 40)),
                             ("thisComp.layer('C1').anchor + [50, 0]", Vec2(50, 0)), ("var a = value; a += [1, 1]; a", Vec2(11, 21))] {
            let c = solid("c1", ["position": Prop(.point(Vec2(10, 20)), expression: code)]), e = scene(c)
            let v = e.value(c, "position", at: 0).point
            #expect(v == want || e.errors["c1.position"] != nil, "\(code) gave \(v)")
        }
        // Text is no number, even when digits are in it.
        for code in ["'12, 13'", "'a' + 3", "'5%'", "''"] { #expect(turn(code).error != nil, "\(code) gave \(turn(code).value)") }
        #expect(turn("(time * 2).toFixed(1)", at: 0.77).value == 1.5)
        // Lists can still become text on purpose.
        var t = Clip(id: "t", kind: .text, duration: 2)
        t.props["text"] = Prop("", expression: "'at ' + [1, 2].join(':') + ' ' + String([3, 4])")
        #expect(scene(t).value(t, "text", at: 0) == .text("at 1:2 3,4"))
    }

    // MARK: Never ending

    /// An expression that never ends is stopped, says so, and isn't tried again for every frame.
    @Test func neverEnding() {
        for code in ["while (true) {}", "var i = 0; while (i < 10) {} i", "while (time > 2) {} 5", "function f() { return f() } f()", "for (;;) { try { while (true) {} } catch (x) {} }"] {
            let c = solid("c1", ["rotation": Prop(7, expression: code)]), e = scene(c), done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var got: [Double] = [], took = 0.0
            let thread = Thread {
                let from = Date()
                for n in 0..<20 { got.append(e.value(c, "rotation", at: 3 + Double(n) / 30).number) }
                took = Date().timeIntervalSince(from)
                done.signal()
            }
            thread.start()
            guard done.wait(timeout: .now() + 10) == .success else { Issue.record("\(code) hangs"); return }
            #expect(got.allSatisfy { $0 == 7 } && e.errors["c1.rotation"] != nil, "\(code): \(got.first ?? 0) \(e.errors)")
            #expect(took < 3, "\(code) took \(took) s for 20 frames")
        }
        // Others still work afterwards, in the same thread.
        #expect(turn("time + 1", at: 1).value == 2)
    }

    /// Whoever only looks at a clip that never ends isn't to blame.
    @Test func neverEndingElsewhere() {
        func pair(_ code: String) -> (Clip, Evaluator) {
            let a = solid("a", ["rotation": Prop(0, expression: "var x = 1; var y = thisComp.layer('B').rotation; freq = 2; y + x + time + freq")]), b = solid("b", ["rotation": Prop(7, expression: code)])
            return (a, scene(a, b))
        }
        let (a, e) = pair("while (true) { /* on and on */ }")
        #expect(e.value(a, "rotation", at: 1).number == 11 && e.errors["a.rotation"] == nil && e.errors["b.rotation"] != nil, "\(e.value(a, "rotation", at: 1).number) \(e.errors)")
        // The one in the middle of three isn't, either.
        let last = solid("z", ["rotation": Prop(1, expression: "thisComp.layer('A').rotation * 2")]), g = scene(last, a, solid("b", ["rotation": Prop(7, expression: "for (;;) { }")]))
        #expect(g.value(last, "rotation", at: 1).number == 22 && g.errors.count == 1 && g.errors["b.rotation"] != nil, "\(g.value(last, "rotation", at: 1).number) \(g.errors)")
        let (c, f) = pair("value * 2")
        #expect(f.value(c, "rotation", at: 1).number == 18 && f.errors.isEmpty, "\(f.errors)")
    }

    // MARK: One doesn't change another

    /// Looking at another clip's expression leaves the own time, value and random numbers alone.
    @Test func othersKeepTheirOwnWords() {
        let b = solid("b", ["rotation": Prop(0, expression: "time * 90"), "opacity": Prop(40, expression: "value / 2 + random(1)")], start: 5)
        var a = solid("a", ["rotation": Prop(0, expression: "thisComp.layer('B').rotation + time * 10")], start: 0, duration: 9)
        let e = scene(a, b)
        #expect(near(e.value(a, "rotation", at: 6).number, 150))
        a.props["rotation"] = Prop(3, keys: [Keyframe(0, 3), Keyframe(1, 4)], expression: "var x = thisComp.layer('B').opacity; value * 1000 + numKeys * 100 + index * 10")
        #expect(near(scene(a, b).value(a, "rotation", at: 6).number, 4210))
        // The own random numbers are the same with and without a look at B.
        a.props["rotation"] = Prop(0, expression: "random(100)")
        let alone = scene(a, b).value(a, "rotation", at: 6).number
        a.props["rotation"]?.expression = "thisComp.layer('B').opacity; random(100)"
        #expect(near(scene(a, b).value(a, "rotation", at: 6).number, alone))
        // Names without "var" too, whether B's expression makes some itself or not.
        for other in ["freq = 7; k = 1; time", "time", "for (freq in [1, 2]) {} time"] {
            var b = b
            b.props["rotation"]?.expression = other
            a.props["rotation"]?.expression = "freq = 2; var x = thisComp.layer('B').rotation; freq * 100 + (typeof k === 'undefined' ? 0 : 1000) + x"
            #expect(near(scene(a, b).value(a, "rotation", at: 6).number, 201), "\(other): \(scene(a, b).value(a, "rotation", at: 6).number)")
        }
        // Listening can make others run as well: the mixer works out their volume.
        a.props["rotation"]?.expression = "freq = 2; var was = random(); var x = audio(time); freq * 100 + x * 10 + time + (random() === was ? 1000 : 0)"
        let f = scene(a, b), deep = scene(b)
        f.loudness = { _ in deep.value(b, "rotation", at: 0.01).number }
        #expect(near(f.value(a, "rotation", at: 6).number, 215), "\(f.value(a, "rotation", at: 6).number) \(f.errors)")
    }

    /// Names an expression makes up are gone after it, whatever they are called and however it makes them.
    @Test func namesDontStay() {
        let c = solid("c1"), e = scene(c), s = ClipProps.rotation
        func ask(_ code: String, _ t: Double) -> Double { e.value(Prop(0, expression: code), s, clip: c, at: t, key: "k") .number }
        for code in ["var beat = beat(0.2); 100 + beat * 20", "beat = beat(0.2); 100 + beat * 20", "var time = time || 1; var value = 5; value * 20", "Math = 3; 100", "function clamp() { return 9 } 100", "random = 1; noise = 2; 100", "var add = 1, wiggle = 2, key = 3; 100"] {
            for t in [0, 0.1, 0.2] { #expect(near(ask(code, t), 100, 0.01), "\(code) at \(t): \(e.errors)") }
            #expect(near(ask("beat(0.2) + clamp(500, 0, 50) + Math.max(1, 2) + add(1, 2)", 0.1), 55, 0.01), "after \(code): \(e.errors)")
            #expect(near(ask("time", 0.5), 0.5) && near(ask("value", 0.5), 0) && e.errors.isEmpty, "after \(code): \(e.errors)")
        }
        for made in ["var boost = 50", "boost = 50"] {
            let code = "if (time > 2) { \(made) } value + (typeof boost === 'undefined' ? 0 : boost)"
            #expect(ask(code, 1) == 0 && ask(code, 3) == 50 && ask(code, 1) == 0, "\(made)")
        }
        // Names given without "var", as in old After Effects expressions, work.
        #expect(ask("freq = 2; amp = 30; amp * freq", 0) == 60)
        #expect(ask("typeof amp === 'undefined' ? 1 : 2", 0) == 1)
        #expect(ask("for (i = 0; i < 4; i++) {} i", 0) == 4 && ask("typeof i === 'undefined' ? 1 : 2", 0) == 1)
    }

    // MARK: Mistakes

    /// What isn't there, or isn't the right kind of value, is an error, never a 0 that looks like an answer.
    @Test func mistakesAreErrors() {
        var title = Clip(id: "t9", kind: .text, name: "Title", duration: 4)
        title.props = ["size": 96, "text": "Hello"]
        for (id, code) in [("position", "thisComp.layer('Nobody').position"), ("position", "thisComp.layer(9).position"), ("position", "thisComp.layer(0).position"), ("rotation", "thisComp.layer('Title').cornerPin"),
                           ("rotation", "thisComp.layer('Title').transform.nothing"), ("rotation", "'fast'"), ("rotation", "({a: 1})"), ("rotation", "[]"), ("rotation", "key(3).value"), ("position", "'here'"), ("position", "[1, 'b']"),
                           ("rotation", "undefined"), ("rotation", "1 / 0"), ("position", "[0 / 0, 1]"), ("color", "5"), ("color", "'blurple'"), ("position", "value[0]"), ("rotation", "[1, 2]"), ("rotation", "thisComp.layer('Title').text * 2")] {
            let c = solid("c1", [id: Prop(id == "position" ? .point(Vec2(300, 0)) : (id == "color" ? "#112233" : 33), expression: code)]), e = scene(c, title)
            let v = e.value(c, id, at: 0)
            #expect(e.errors["c1.\(id)"] != nil, "\(id) = \(code) gave \(v) without a word")
            #expect(v == c.props[id]?.value, "\(id) = \(code): \(v)")
        }
    }

    /// Other clips by name, id or number, and their properties by their own names first.
    @Test func otherClips() {
        var title = Clip(id: "t9", kind: .text, name: "Title", duration: 4)
        title.props = ["size": 80, "text": "Hello", "scale": Prop(.point(Vec2(50, 60))), "position": Prop(.point(Vec2(7, 8)))]
        func ask(_ id: String, _ code: String) -> (Value, [String: String]) {
            var c = Clip(id: "c1", kind: .text, name: "C1", duration: 4)
            c.props[id] = Prop(c.prop(id).value, expression: code)
            let e = scene(title, c)
            return (e.value(c, id, at: 0), e.errors)
        }
        for (id, code, want) in [("size", "thisComp.layer('Title').size", Value.number(80)), ("size", "thisComp.layer('t9').fontSize", 80), ("size", "thisComp.layer(index - 1).size", 80), ("size", "thisComp.layer(1).size", 80),
                                 ("text", "thisComp.layer('Title').text", "Hello"), ("text", "thisComp.layer('Title').text.sourceText", "Hello"), ("text", "thisComp.layer('Title').text.sourceText + '!'", "Hello!"),
                                 ("text", "thisComp.layer('Title').text.length", "5"), ("scale", "thisComp.layer('Title').transform.scale", .point(Vec2(50, 60))), ("position", "thisComp.layer('Title').transform.position", .point(Vec2(7, 8))),
                                 ("position", "[thisComp.layer('Title').position[0], 0]", .point(Vec2(7, 0))), ("opacity", "thisComp.layer('Title').transform.opacity", 100)] {
            let (v, errors) = ask(id, code)
            #expect(v == want && errors.isEmpty, "\(code) gave \(v) \(errors)")
        }
        // A list of three is a place with a depth, as After Effects writes it: x and y count.
        let c = solid("c1", ["position": Prop(.point(.zero), expression: "[100, 200, 0]"), "color": Prop("#000000", expression: "[1, 0, 0.5]")]), e = scene(c)
        #expect(e.value(c, "position", at: 0) == .point(Vec2(100, 200)))
        #expect(e.value(c, "color", at: 0) == .color(RGBA(1, 0, 0.5)))
        #expect(e.errors.isEmpty)
    }

    // MARK: Words from After Effects

    /// What people know by heart or paste from the web.
    @Test func knownByHeart() throws {
        let ramp = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 100)])
        // The overshoot that everybody uses, as it is usually written.
        let bounce = """
        n = 0;
        if (numKeys > 0){ n = nearestKey(time).index; if (key(n).time > time) { n--; } }
        if (n == 0) { t = 0; } else { t = time - key(n).time; }
        if (n > 0 && t < 1) {
          v = velocityAtTime(key(n).time - thisComp.frameDuration/10);
          amp = .05; freq = 4.0; decay = 2.0;
          value + v*amp*Math.sin(freq*t*2*Math.PI)/Math.exp(decay*t);
        } else { value; }
        """
        for t in [0.5, 1, 1.06, 1.2, 1.9, 2.5] {
            let (v, error) = turn(bounce, at: t, ramp), u = t - 1
            #expect(error == nil && near(v, t < 1 ? t * 100 : (u < 1 ? 100 + 5 * sin(8 * .pi * u) / exp(2 * u) : 100), 0.01), "at \(t): \(v) \(error ?? "")")
        }
        #expect(near(turn("posterizeTime(4); value", at: 0.7, ramp).value, 50) && near(turn("posterizeTime(4); time * 100", at: 0.7).value, 50))
        #expect(turn("posterizeTime(2); wiggle(5, 50)", at: 0.1).value == turn("posterizeTime(2); wiggle(5, 50)", at: 0.4).value)
        #expect(near(turn("speed + velocity", at: 0.5, ramp).value, 200) && near(turn("thisProperty.nearestKey(0.9).value", at: 0, ramp).value, 100))
        #expect(turn("nearestKey(0)").error == "there are no keyframes")

        // Other settings and other clips, also at other times. The leader starts a second later: its times count from there.
        var leader = solid("a", ["rotation": ramp, "position": Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(2, .point(Vec2(200, 100)))])], start: 1)
        leader.name = "Leader"
        for (code, t, want) in [("thisComp.layer('Leader').rotation.valueAtTime(time - 0.5)", 2, 50.0), ("thisComp.layer(1).transform.position.valueAtTime(time)[0]", 2, 100), ("thisComp.layer(1).position.velocity[1]", 2, 50),
                                ("thisComp.layer(1).rotation.speed", 1.5, 100), ("thisComp.layer(1).rotation.key(2).time", 0, 2), ("thisComp.layer(1).position.numKeys", 0, 2), ("thisComp.layer(1).rotation.nearestKey(1.9).index", 0, 2),
                                // Which of two it was, when both are lists or have different values.
                                ("var p = thisComp.layer(1).position, q = transform.position; q.valueAtTime(0)[0] + p.valueAtTime(3)[0]", 0, 207), ("position[0] + opacity", 0, 57), ("length(position - scale)", 0, hypot(93, 92)),
                                // The words can be used for something else, once.
                                ("speed = 4; position = 5; speed * position", 0, 20), ("speed", 0, 0), ("position[1]", 0, 8)] {
            let c = solid("b", ["position": Prop(.point(Vec2(7, 8))), "opacity": 50, "rotation": Prop(0, expression: code)]), e = scene(leader, c), v = e.value(c, "rotation", at: t).number
            #expect(near(v, want, 0.01) && e.errors.isEmpty, "\(code) gave \(v) \(e.errors)")
        }
    }

    /// A clip can turn the way it goes: along the path between keyframes, also where it rests, and by what an expression makes of it.
    @Test func theWayItGoes() {
        func way(_ p: Prop, _ t: Double) -> Double {
            let c = solid("c1", ["position": p, "rotation": Prop(10, expression: "value + pathAngle()")]), e = scene(c), v = e.value(c, "rotation", at: t).number
            #expect(e.errors.isEmpty, "\(e.errors)")
            return v - 10
        }
        func at(_ t: Double, _ x: Double, _ y: Double, into: Vec2? = nil, out: Vec2? = nil, hold: Bool = false) -> Keyframe {
            var k = Keyframe(t, .point(Vec2(x, y)), pathIn: into, pathOut: out)
            if hold { k.out = .hold }
            return k
        }
        // To the right, down, a rest, and back.
        let p = Prop(.point(.zero), keys: [at(1, 0, 0), at(2, 100, 0), at(3, 100, 100), at(4, 100, 100), at(5, 0, 100, hold: true), at(6, -50, 50)])
        for (t, want) in [(0.0, 0.0), (1, 0), (1.5, 0), (2, 90), (2.9, 90), (3.5, 90), (4, 180), (4.5, 180), (5.5, -135), (9, -135)] { #expect(near(way(p, t), want), "at \(t): \(way(p, t))") }
        // A bend: it leaves upwards and arrives from above. An ease that goes too far and comes back doesn't turn it around.
        var bend = Prop(.point(.zero), keys: [at(0, 0, 0, out: Vec2(0, -100)), at(1, 200, 0, into: Vec2(0, -100))])
        #expect(near(way(bend, 0), -90, 1) && near(way(bend, 0.5), 0, 1) && near(way(bend, 1), 90, 1))
        bend.keys[0].curve = "backOut"
        for t in stride(from: 0.8, to: 1, by: 0.02) { #expect(way(bend, t) > 30, "at \(t): \(way(bend, t))") }
        // Going round in a circle by an expression; and standing still.
        let round = Prop(.point(.zero), expression: "[Math.cos(time) * 100, Math.sin(time) * 100]")
        for t in [0.3, 1, 2.5] { #expect(near((way(round, t) - t * 180 / .pi - 90).remainder(dividingBy: 360), 0, 0.1)) }
        #expect(way(Prop(.point(Vec2(3, 4))), 1) == 0 && way(Prop(.point(.zero), keys: [at(1, 5, 5)]), 1) == 0)
    }

    // MARK: Speeds of positions

    /// The speed of a position is a direction, so carrying on goes straight ahead.
    @Test func speedsAlongAPath() {
        func at(_ code: String, _ t: Double, to: Vec2 = Vec2(200, 0), split: Bool = false, in k: Vec2? = nil) -> Vec2 {
            let c = solid("c1", ["position": Prop(.point(.zero), keys: [Keyframe(0, .point(.zero), pathOut: k), Keyframe(1, .point(to))], expression: code, split: split)]), e = scene(c), v = e.value(c, "position", at: t).point
            #expect(e.errors.isEmpty, "\(code): \(e.errors)")
            return v
        }
        for (to, want) in [(Vec2(200, 0), Vec2(400, 0)), (Vec2(-200, 0), Vec2(-400, 0)), (Vec2(30, -90), Vec2(60, -180))] {
            for split in [false, true] {
                #expect((at("loopOut('continue')", 2, to: to, split: split) - want).length < 0.1, "to \(to): \(at("loopOut('continue')", 2, to: to, split: split))")
                #expect((at("velocityAtTime(0.5)", 0, to: to, split: split) - to).length < 0.1)
                #expect((at("loopIn('continue')", -1, to: to, split: split) + to).length < 0.1)
            }
        }
        // A bent path is left the way it is going there.
        let v = at("velocityAtTime(0.001)", 0, in: Vec2(0, -300))
        #expect(v.y < -200 && abs(v.x) < 60, "\(v)")
    }

    // MARK: Random numbers

    @Test func timelessRandom() {
        #expect(turn("seedRandom(1, true); random(-20, 20)", at: 1).value == turn("seedRandom(1, true); random(-20, 20)", at: 2).value)
        #expect(turn("seedRandom(1, false); random(-20, 20)", at: 1).value != turn("seedRandom(1, false); random(-20, 20)", at: 2).value)
        #expect(turn("seedRandom(1); random(-20, 20)", at: 1).value != turn("seedRandom(1); random(-20, 20)", at: 2).value)
        #expect(turn("seedRandom(1, true); random(-20, 20)", at: 1).value != turn("seedRandom(2, true); random(-20, 20)", at: 1).value)
        // Two in a row are different ones.
        #expect(turn("seedRandom(1, true); random() - random()").value != 0)
        // The same moment gives the same picture every time, Math.random included.
        #expect(turn("Math.random() * 1000", at: 1).value == turn("Math.random() * 1000", at: 1).value)
    }

    // MARK: Chains and circles

    /// Each clip follows the one before it, however long the row is.
    @Test func longChains() {
        for (n, code) in [(10, "thisComp.layer('X').rotation + 10"), (450, "function f(x) { return x + 10 } f(thisComp.layer('X').rotation)"), (30, "(thisComp.layer('X').rotation + thisComp.layer('X').rotation) / 2 + 10")] {
            var clips = [solid("k0")]
            for i in 1..<n { clips.append(solid("k\(i)", ["rotation": Prop(0, expression: code.replacingOccurrences(of: "X", with: "k\(i - 1)"))])) }
            var p = Project(id: "p", name: "P")
            p.comps[0].clips = clips
            let e = Evaluator(project: p, comp: p.mainComp), from = Date()
            #expect(near(e.value(clips[n - 1], "rotation", at: 0).number, Double(n - 1) * 10), "\(n) clips: \(e.value(clips[n - 1], "rotation", at: 0).number)")
            #expect(e.errors.isEmpty, "\(e.errors.values.first ?? "")")
            #expect(Date().timeIntervalSince(from) < 5, "\(n) clips took \(Date().timeIntervalSince(from)) s")
        }
    }

    /// Each does what the one before it did a moment ago, so each looks at it twice: now and then. That doubled the work with every clip,
    /// for more than fifty of them, and for twenty when the first one listens to the sound.
    @Test func rowsThatTrail() {
        for (n, first) in [(20, "audio() * 100"), (80, "time * 100")] {
            var clips = [solid("k0", ["rotation": Prop(0, expression: first)])]
            for i in 1..<n { clips.append(solid("k\(i)", ["rotation": Prop(0, expression: "thisComp.layer('k\(i - 1)').rotation.valueAtTime(time - 0.01)")])) }
            var p = Project(id: "p", name: "P")
            p.comps[0].clips = clips
            let e = Evaluator(project: p, comp: p.mainComp), from = Date()
            e.loudness = { $0 }
            #expect(near(e.value(clips[n - 1], "rotation", at: 2).number, 200 - Double(n - 1)), "\(n) clips: \(e.value(clips[n - 1], "rotation", at: 2).number)")
            #expect(e.errors.isEmpty && Date().timeIntervalSince(from) < 10, "\(n) clips took \(Date().timeIntervalSince(from)) s, \(e.errors)")
            // The sound can be there only now.
            e.loudness = { $0 * 2 }
            if n == 20 { #expect(near(e.value(clips[n - 1], "rotation", at: 2).number, 400 - 2 * Double(n - 1))) }
        }
    }

    /// Ways that branch without an end: it says so instead of never coming back.
    @Test(.timeLimit(.minutes(1))) func tooManyLooks() {
        var clips = [solid("k0", ["rotation": Prop(0, expression: "time")])]
        for i in 1..<40 { clips.append(solid("k\(i)", ["rotation": Prop(0, expression: "var a = thisComp.layer('k\(i - 1)').rotation; a.valueAtTime(time - random()) + a.valueAtTime(time + random())")])) }
        var p = Project(id: "p", name: "P")
        p.comps[0].clips = clips
        let e = Evaluator(project: p, comp: p.mainComp)
        #expect(e.value(clips[39], "rotation", at: 2).number == 0 && e.errors["k39.rotation"]?.contains("looks at other clips") == true, "\(e.errors.count)")
    }

    @Test func circlesAreErrors() {
        let a = solid("a", ["rotation": Prop(1, expression: "thisComp.layer('B').rotation + 1")]), b = solid("b", ["rotation": Prop(2, expression: "thisComp.layer('A').rotation + 1")]), e = scene(a, b)
        #expect(e.value(a, "rotation", at: 0).number == 1 && e.errors["a.rotation"] != nil, "\(e.errors)")
        #expect(e.value(b, "rotation", at: 0).number == 2 && e.errors["b.rotation"] != nil)
        // Its own property is what it was before the expression, as in After Effects: no circle.
        for code in ["thisComp.layer('A').rotation + 1", "thisLayer.rotation + 1", "transform.rotation + 1", "thisComp.layer(index).transform.rotation + 1"] {
            let own = solid("a", ["rotation": Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 20)], expression: code)]), f = scene(own)
            #expect(f.value(own, "rotation", at: 1).number == 11 && f.errors.isEmpty, "\(code): \(f.errors)")
        }
        // Looking at another property of the same clip is no circle.
        let two = solid("a", ["rotation": Prop(1, expression: "thisComp.layer('A').opacity / 2"), "opacity": Prop(100, expression: "value - 20")]), g = scene(two)
        #expect(g.value(two, "rotation", at: 0).number == 40 && g.errors.isEmpty)
    }

    /// A loop goes on with what was done to the value before it: ready-made movements stand in front of a person's own code.
    @Test func loopsKeepWhatWasAdded() {
        let keys = Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 20)])
        for (code, want) in [("value = add(value, 5); loopOut('cycle')", [5.0, 15, 10]), ("value = value + time; loopOut('offset')", [0, 11, 27.5]), ("value = value * 2; loopOut('continue')", [0, 20, 45])] {
            for (t, v) in zip([0.0, 1, 2.5], want) { #expect(near(turn(code, at: t, keys).value, v, 0.05), "\(code) at \(t): \(turn(code, at: t, keys))") }
        }
    }

    // MARK: Strangers

    /// What a project of somebody else could stop the app or fill the memory with. Each of them ends at once and says why.
    @Test(.timeLimit(.minutes(1)), arguments: [
        "while (true) {}", "var s = 'x'; while (true) s += s; 1", "'x'.repeat(1 << 29).length", "'a'.padEnd(1 << 29).length", "new Array(1e9).fill(0).length", "new Array(1 << 28).join('abc').length",
        "Array.from({ length: 1e9 }).length", "new Uint8Array(4e9).fill(1).length", "Atomics.wait(new Int32Array(new SharedArrayBuffer(8)), 0, 0, 60000)", "new WebAssembly.Memory({ initial: 65536 })",
        "/(a+)+$/.test('a'.repeat(40) + 'b') ? 1 : 0", "/(a|a)*$/.test('a'.repeat(40) + 'b') ? 1 : 0", "/((a)b*)+$/.test('ab'.repeat(40)) ? 1 : 0", "'a'.repeat(100000).replace(/a*?b/g, '').length",
        "var r = /(a+)+$/; Object.defineProperty(r, 'source', { value: 'a' }); r.test('a'.repeat(40) + 'b') ? 1 : 0", "Function('while (1) {}')()", "var f = function (n) { return f(n + 1); }; f(0)",
        "__s = null; 1", "/* \(String(repeating: "long ", count: 20_000)) */ 1",
    ]) func hostile(_ code: String) {
        let from = Date(), r = turn(code)
        #expect(r.error != nil && Date().timeIntervalSince(from) < 4, "\(code.prefix(60)): \(r)")
        #expect(turn("1 + 2").value == 3)
    }

    /// Brackets without end don't end the program either, on a thread with little room.
    @Test func deepBrackets() {
        for n in [50, 200, 1000, 5000, 100_000] {
            for (open, close) in [("(", ")"), ("[", "][0]"), ("-(", ")"), ("- ", "")] {
                let code = "value + " + String(repeating: open, count: n) + "1" + String(repeating: close, count: n), done = DispatchSemaphore(value: 0)
                DispatchQueue.global().async { _ = turn(code); done.signal() }
                done.wait()
            }
        }
        #expect(turn("((((((1 + [2, 3][1]))))))").value == 4)
    }

    /// What people do with texts and lists still works.
    @Test func everydayPatterns() {
        for (code, want) in [("'a-b-c'.split('-').length", 3.0), ("'one  two three'.split(/\\s+/).length", 3), ("'12:34'.match(/(\\d+):(\\d+)/)[2] * 1", 34), ("'a1b22'.replace(/[^0-9]/g, '') * 1", 122), ("/^(ab)+$/.test('abab') ? 1 : 0", 1),
                             ("'x'.repeat(20).length", 20), ("[3, 1, 2].sort().join('') * 1", 123), ("Array.from({ length: 4 }, function (_, i) { return i; }).reduce(function (a, b) { return a + b; })", 6), ("'5'.padStart(3, '0').length", 3)] {
            let r = turn(code)
            #expect(r.error == nil && near(r.value, want), "\(code): \(r)")
        }
    }

    // MARK: Threads

    /// Many threads ask for the same frames in different orders and get the same answers.
    @Test func sameOnEveryThread() {
        let b = solid("b", ["rotation": Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 90)], expression: "k = 3; loopOut('pingpong') + wiggle(3, 10, 2) - value + k")], duration: 9)
        let a = solid("a", ["rotation": Prop(5, expression: "var k = thisComp.layer('B').rotation; k + random(10) + value"), "position": Prop(.point(.zero), expression: "wiggle(1, 50)")], start: 1, duration: 7)
        let e = scene(a, b), times = (0..<60).map { Double($0) / 10 }
        let want = times.map { [e.value(a, "rotation", at: $0).number] + (e.value(a, "position", at: $0).components ?? []) }
        #expect(e.errors.isEmpty && Set(want.map { $0[0] }).count > 50)
        let lock = NSLock()
        nonisolated(unsafe) var wrong = 0
        DispatchQueue.concurrentPerform(iterations: 8) { n in
            let own = scene(a, b)
            for i in times.indices.map({ ($0 * 7 + n * 13) % times.count }) {
                let v = [own.value(a, "rotation", at: times[i]).number] + (own.value(a, "position", at: times[i]).components ?? [])
                if v != want[i] { lock.lock(); wrong += 1; lock.unlock() }
            }
        }
        #expect(wrong == 0)
    }

    @Test func beatsAreCounted() {
        var p = Project(id: "p", name: "Beats"), k = Clip(id: "c1", kind: .text, lane: 1, start: 1, duration: 6)
        k.props["text"] = "one two  three four"
        k.props["reveal"] = Prop(100, expression: "beats(0.2) / thisLayer.text.trim().split(/\\s+/).length * 100")
        func reveal(_ t: Double, _ beats: [Double]) -> Double {
            p.comps[0].clips = [k]
            p.comps[0].markers = beats.enumerated().map { Marker(id: "m\($0)", t: $1, name: "", kind: .beat) }
            return Evaluator(project: p, comp: p.comps[0]).value(k, "reveal", at: t).number
        }
        // The clip starts at 1 s, on the third beat: this is where counting starts.
        let beats = [0, 0.5, 1, 1.5, 2, 2.5, 3]
        #expect(near(reveal(0, beats), 0, 1e-6))
        #expect(near(reveal(0.1, beats), 12.5, 1e-6))
        #expect(near(reveal(0.4, beats), 25, 1e-6))
        #expect(near(reveal(1.6, beats), 87.5, 1e-6) && reveal(1.9, beats) == 100)
        // Without a beat the words are there: they would wait for ever.
        #expect(reveal(0, []) == 100)
    }
}
