@testable import EditCore
import Foundation
import Testing

private func near(_ a: Double, _ b: Double, _ e: Double = 1e-6) -> Bool { abs(a - b) <= e }

/// The words that reach further than a clip's own settings: effects, parents, neighbors, other compositions, markers, places in the frame.
@Suite struct ExpressionWordTests {
    init() {
        EffectRegistry.shared.register([
            EffectDef("wordHolder", "Word Holder", .frame, about: "Holds values for a test.", tags: ["Knob Control"], params: [.number("knob", "Knob", 5, 0...1000), .toggle("on", "Switched On", true), .color("tint", "Tint", "#FF8000"),
                      ParamSpec(id: "spot", name: "Spot", kind: .point, def: .point(Vec2(30, 40)), unit: .px)], passes: []),
            EffectDef("wordOther", "Word Other", .frame, about: "Draws something.", params: [.number("amount", "Amount", 7, 0...100)], passes: [.run("wordOther")]),
        ])
    }

    private func clip(_ id: ID, _ name: String, _ props: [String: Prop] = [:], start: Double = 0, duration: Double = 4, parent: ID? = nil, effects: [Effect] = []) -> Clip {
        var c = Clip(id: id, kind: .solid, name: name, start: start, duration: duration)
        c.props = props; c.parent = parent; c.effects = effects
        return c
    }
    private func effect(_ id: ID, _ type: String, _ params: [String: Prop] = [:]) -> Effect { var e = Effect(id: id, type: type); e.params = params; return e }

    /// What the rotation (or another setting) of the first clip becomes by an expression, among other clips.
    private func ask(_ code: String, _ id: String = "rotation", at t: Double = 0, own: Clip? = nil, among others: [Clip] = [], markers: [Marker] = [], comps: [Comp] = [], keys: [Keyframe] = [], from: Value? = nil) -> (value: Value, error: String?) {
        var c = own ?? clip("c1", "Own"), p = Project(id: "p", name: "P")
        var q = c.prop(id)
        if let from { q.value = from }
        if !keys.isEmpty { q.keys = keys }
        q.expression = code
        c.props[id] = q
        p.comps[0].clips = [c] + others
        p.comps[0].markers = markers
        p.comps += comps
        let e = Evaluator(project: p, comp: p.mainComp), v = e.value(c, id, at: t)
        return (v, e.errors["\(c.id).\(id)"])
    }

    // MARK: Effects

    @Test func settingsOfEffects() throws {
        let card = clip("c2", "Card", start: 1, effects: [effect("e1", "wordOther"), effect("e2", "wordHolder", ["knob": Prop(12, keys: [Keyframe(0, 0), Keyframe(2, 100)]), "spot": Prop(.point(Vec2(-5, 9)))]), effect("e3", "wordHolder", ["knob": 33])])
        // By name, by a word that leads to it, by id and by number; the second of a name; its time is that of its own clip.
        for (code, want) in [("effect('Word Holder')('Knob')", 50), ("effect('Knob Control')('Knob')", 50), ("effect('word holder').param('knob')", 50), ("effect('e3')('Knob')", 33), ("effect('Word Holder 2')('Knob')", 33), ("effect(1)(1)", 7), ("effect(2)(1)", 50),
                             ("effect('Word Holder')('Knob').value", 50), ("effect('Word Holder')('Knob').valueAtTime(1.5)", 25), ("effect('Word Holder')('Knob').numKeys", 2), ("effect('Word Holder')('Knob').key(2).time", 3), ("effect('Word Holder')('Knob').key(2).value", 100),
                             ("effect('Word Holder')('Knob').velocity", 50), ("effect('Word Holder')('Switched On') * 8", 8), ("effect('Word Holder')('Switched On') == 1 ? 3 : 4", 3), ("effect('Word Holder')('Spot')[1]", 9), ("effect('Word Other')('mix')", 100)] as [(String, Double)] {
            let r = ask("thisComp.layer('Card').\(code)", at: 2, among: [card])
            #expect(r.error == nil && near(r.value.number, want, 1e-3), "\(code) gave \(r.value.number) \(r.error ?? "")")
        }
        // Its own effects without naming the clip, and lists in signs.
        let own = clip("c1", "Own", effects: [effect("e5", "wordHolder", ["knob": 20])])
        #expect(ask("effect('Word Holder')('Knob') * time", at: 2, own: own).value.number == 40)
        #expect(ask("value + effect('Word Holder')('Spot') * 2", "position", own: own, from: .point(Vec2(1, 1))).value.point == Vec2(61, 81))
        #expect(ask("effect('Word Holder')('Tint')", "color", own: own).value.color == RGBA("#FF8000"))
        // What isn't there says what is.
        for (code, part) in [("effect('Glow')('Knob')", "“Own” has no effect “Glow”, only Word Holder"), ("effect(3)('Knob')", "“Own” has no effect 3, only 1 to 1"), ("effect('Word Holder')('Size')", "“Word Holder” has no setting “Size”, only Knob, Switched On, Tint and Spot")] {
            #expect(ask(code, own: own).error == part, "\(ask(code, own: own).error ?? "no error")")
        }
        #expect(ask("effect('Glow')('Knob')").error?.contains("add Controls") == true)
    }

    /// An effect's setting can have an expression too, which reads the clip that reads it.
    @Test func circlesThroughEffects() {
        let own = clip("c1", "Own", effects: [effect("e1", "wordHolder", ["knob": Prop(0, expression: "thisLayer.rotation + 1")])])
        #expect(ask("effect('Word Holder')('Knob')", own: own).error?.contains("circle") == true)
        let other = clip("c2", "Card", ["opacity": Prop(10)], effects: [effect("e1", "wordHolder", ["knob": Prop(1, expression: "value + thisLayer.opacity + effect('Word Other')('Amount')")]), effect("e2", "wordOther", ["amount": Prop(0, expression: "time * 10")])])
        let r = ask("thisComp.layer('Card').effect('Word Holder')('Knob')", at: 2, among: [other])
        #expect(r.error == nil && r.value.number == 31, "\(r)")
    }

    // MARK: Other clips

    @Test func parentsAndNeighbors() {
        let others = [clip("c2", "Card", ["rotation": 40], parent: "c3"), clip("c3", "Base", ["rotation": 5])], own = clip("c1", "Own", parent: "c2")
        for (code, want) in [("parent.rotation", 40), ("thisLayer.parent.parent.rotation", 5), ("hasParent ? 1 : 0", 1), ("thisComp.layer('Base').hasParent ? 1 : 0", 0), ("parent.index", 2), ("thisComp.layer(thisLayer, 1).rotation", 40), ("thisComp.layer(thisLayer, 2).rotation", 5),
                             ("thisComp.layer(thisComp.layer('Base'), -1).rotation", 40), ("thisComp.layer(index + 1).rotation", 40), ("thisComp.layer('Base', -1).index", 2), ("thisComp.layer(thisLayer).index", 1)] as [(String, Double)] {
            let r = ask(code, own: own, among: others)
            #expect(r.error == nil && r.value.number == want, "\(code) gave \(r.value.number) \(r.error ?? "")")
        }
        #expect(ask("parent.rotation", among: others).error == "“Own” follows no other clip: choose one at Follows, or ask hasParent first")
        #expect(ask("thisComp.layer(thisLayer, -1).position[0]", among: others).error == "“Own” is clip 1 of 3, so there is none before it")
        #expect(ask("thisComp.layer('Base', 1).position[0]", among: others).error == "“Base” is clip 3 of 3, so there is none after it")
        #expect(ask("thisComp.layer('Crad').rotation", among: others).error == "there is no clip called “Crad”. Did you mean “Card”?")
        #expect(ask("thisComp.layer('Audio Amplitude').effect('Both Channels')('Slider')", among: others).error?.contains("audio()") == true)
        // Names of one's own are still one's own, and only for as long as the expression runs.
        #expect(ask("var parent = 3, comp = 4; marker = 5; smooth = 6; effect = 7; dot = 8; __more", among: others).error?.contains("__") == true)
        #expect(ask("var parent = 3, comp = 4; marker = 5; smooth = 6; effect = 7; dot = 8; parent + comp + marker + smooth + effect + dot", among: others).value.number == 33)
        #expect(ask("smooth() + dot([1, 2], [3, 4]) + marker.numKeys", from: 5).value.number == 16)
    }

    @Test func otherCompositions() throws {
        var other = Comp(id: "x", name: "Second Scene", width: 640, height: 360, fps: 25)
        other.clips = [clip("c8", "Card", ["rotation": Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 100)])], start: 1), clip("c9", "Asks Back", ["rotation": Prop(0, expression: "comp('Main').layer('Own').opacity + 2"), "scale": Prop(.point(Vec2(1, 1)), expression: "comp('Main').layer('Own').rotation")])]
        other.markers = [Marker(id: "m1", t: 2, name: "drop")]
        for (code, want) in [("comp('Second Scene').layer('Card').rotation", 50), ("comp('second scene').layer(1).rotation.valueAtTime(1.5)", 25), ("comp('Second Scene').width", 640), ("comp('Second Scene').frameDuration", 0.04), ("comp('Second Scene').numLayers", 2), ("comp('Second Scene').layer('Asks Back').rotation", 102),
                             ("comp('Second Scene').layer('Card').key ? 1 : 0", 0), ("comp('Main').layer('Own').index", 1), ("comp('Second Scene').layer(comp('Second Scene').layer('Card'), 1).index", 2), ("comp('Second Scene').marker.key('drop').time", 2), ("thisComp.name.length", 4)] as [(String, Double)] {
            let r = ask(code, at: 2, comps: [other])
            if code.contains(".key ?") { #expect(r.error != nil); continue }
            #expect(r.error == nil && near(r.value.number, want, 1e-3), "\(code) gave \(r.value.number) \(r.error ?? "")")
        }
        #expect(ask("comp('Second Scene').layer('Asks Back').scale[0]", comps: [other]).error?.contains("circle") == true)
        #expect(ask("comp('Secnd Scene').layer('Card').rotation", comps: [other]).error == "there is no composition called “Secnd Scene”. Did you mean “Second Scene”?")
    }

    /// What is heard in the other composition is asked for there.
    @Test func soundOfOtherCompositions() {
        var other = Comp(id: "x", name: "Second", width: 640, height: 360, fps: 25), p = Project(id: "p", name: "P")
        other.clips = [clip("c8", "Card", ["rotation": Prop(0, expression: "audio() * 100")])]
        let own = clip("c1", "Own", ["rotation": Prop(0, expression: "comp('Second').layer('Card').rotation + audioLevel")])
        p.comps[0].clips = [own]
        p.comps.append(other)
        let e = Evaluator(project: p, comp: p.mainComp, sound: { id, _ in id == "x" ? 0.5 : 0.25 })
        #expect(near(e.value(own, "rotation", at: 1).number, 50.25) && e.errors.isEmpty)
    }

    // MARK: Markers

    @Test func markers() throws {
        let list = [Marker(id: "m3", t: 6, name: "Out"), Marker(id: "m1", t: 2, name: "drop"), Marker(id: "m2", t: 4), Marker(id: "b1", t: 2.5, kind: .beat)], own = clip("c1", "Own", start: 3, duration: 5)
        for (code, want) in [("thisComp.marker.numKeys", 3), ("thisComp.marker.key(1).time", -1), ("thisComp.marker.key('Out').time", 3), ("thisComp.marker.key('out').index", 3), ("thisComp.marker.nearestKey(time).index", 2), ("marker.numKeys", 2), ("marker.key(1).time", 1), ("marker.key('Out').time", 3),
                             ("thisLayer.marker.nearestKey(2.5).time", 3), ("marker.key(2).comment.length", 3), ("marker.key(1).duration", 0)] as [(String, Double)] {
            let r = ask(code, at: 0.5, own: own, markers: list)
            #expect(r.error == nil && r.value.number == want, "\(code) gave \(r.value.number) \(r.error ?? "")")
        }
        #expect(ask("marker.key(4).time", own: own, markers: list).error == "there is no marker 4, only 1 to 2")
        #expect(ask("marker.key('owt').time", own: own, markers: list).error == "there is no marker called “owt”. Did you mean “Out”?")
        #expect(ask("marker.key(1).time", own: own, markers: [list[3]]).error?.contains("sinceBeat()") == true)
        #expect(ask("marker.key(1).time", own: own).error == "there are no markers: M sets one" && ask("marker.numKeys", own: own).value.number == 0)
        // A cut changes neither the numbers nor the times.
        var c = own
        c.props["rotation"] = Prop(0, expression: "marker.key(2).time * 10 + marker.nearestKey(time).index")
        let (a, b) = try #require(Timeline.split(c, at: 5, id: "c2"))
        var p = Project(id: "p", name: "P")
        p.comps[0].clips = [a, b]; p.comps[0].markers = list
        let e = Evaluator(project: p, comp: p.mainComp)
        #expect(e.value(a, "rotation", at: 1).number == 31 && e.value(b, "rotation", at: 1).number == 32 && e.errors.isEmpty)
    }

    // MARK: Time

    /// Loops that are told in seconds.
    @Test func loopsBySeconds() {
        let keys = [Keyframe(1, 0), Keyframe(2, 100), Keyframe(2.5, 0)]
        func at(_ code: String, _ t: Double) -> Double { let r = ask(code, at: t, keys: keys); #expect(r.error == nil); return r.value.number }
        // The last half second again and again, and there and back.
        #expect(near(at("loopOutDuration('cycle', 0.5)", 2.6), 80, 1e-3) && near(at("loopOutDuration('cycle', 0.5)", 3.35), 30, 1e-3) && near(at("loopOutDuration('pingpong', 0.5)", 2.6), 20, 1e-3) && near(at("loopOutDuration('cycle', 0.5)", 2.25), 50, 1e-3))
        // 0 is all of it from where the clip begins.
        #expect(near(at("loopOutDuration('cycle')", 4), 50, 1e-3) && near(at("loopOutDuration()", 3), 0, 1e-3) && near(at("loopOutDuration('offset', 1)", 3.25), at("value", 2.25) + (0 - 50), 1e-3))
        #expect(near(at("loopInDuration('cycle', 0.5)", 0.75), 25, 1e-3) && near(at("loopInDuration('pingpong', 0.5)", 0.75), 25, 1e-3) && near(at("loopInDuration('cycle', 0.5)", 0.9), 40, 1e-3) && near(at("loopInDuration('cycle', 0.5)", 1.5), 50, 1e-3))
    }

    @Test func smoothing() {
        let step = [Keyframe(0, 0, out: .hold), Keyframe(1, 100)]
        // Five looks around a jump: at 0.96 the ones at 1.01 and 1.06 are past it.
        #expect(near(ask("smooth(0.2, 5)", at: 0.96, keys: step).value.number, 40) && near(ask("smooth()", at: 1.2, keys: step).value.number, 100) && near(ask("smooth(0.4, 3, 1.01)", at: 0, keys: step).value.number, 200.0 / 3))
        let r = ask("smooth(0.2, 5)", "position", at: 0.5, keys: [Keyframe(0, .point(.zero)), Keyframe(1, .point(Vec2(100, 50)))])
        #expect(r.error == nil && (r.value.point - Vec2(50, 25)).length < 1e-6, "\(r)")
        // A wiggled time stays among the values there are, and near its own moment.
        let ramp = [Keyframe(0, 0), Keyframe(4, 400)]
        var most = 0.0
        for i in 0..<60 { let t = 1 + Double(i) / 30, v = ask("temporalWiggle(3, 0.2)", at: t, keys: ramp).value.number; #expect(abs(v - t * 100) <= 20.001); most = max(most, abs(v - t * 100)) }
        #expect(most > 5)
        #expect(ask("timeToFrames(2, 25)").value.number == 50 && near(ask("framesToTime(12, 24)").value.number, 0.5) && ask("timeToFrames()", at: 1).value.number == 30)
        var text = clip("c1", "Own"); text.kind = .text
        #expect(ask("timeToCurrentFormat(3725.5)", "text", own: text).value.text == "1:02:05:15" && ask("timeToTimecode(time + 1, 25)", "text", at: 0.52, own: text).value.text == "00:00:01:13")
    }

    /// Nine of ten are inside, the rest is not far away.
    @Test func gauss() {
        let list = (0..<1500).map { ask("gaussRandom(10, 20)", at: Double($0) / 30).value.number }, inside = list.filter { $0 >= 10 && $0 <= 20 }.count, mean = list.reduce(0, +) / Double(list.count)
        #expect((0.87...0.93).contains(Double(inside) / 1500) && abs(mean - 15) < 0.4 && list.allSatisfy { $0 > -5 && $0 < 35 })
        #expect(ask("gaussRandom([0, 0], [10, 10])", "position").error == nil)
    }

    // MARK: Places and lists

    @Test func vectors() {
        for (code, want) in [("dot([1, 2, 3], [4, 5, 6])", 32), ("cross([1, 0, 0], [0, 1, 0])[2]", 1), ("normalize([3, 4])[1]", 0.8), ("length(normalize([0, 0]))", 0), ("linear(0.5, 0, 1, [0, 10], [10, 20])[1]", 15), ("ease(0.5, [0, 10], [10, 20])[0]", 5), ("hexToRgb('#FF8000')[1]", 128.0 / 255),
                             ("rgbToHsl([1, 0.5, 0])[0] * 360", 30), ("hslToRgb([1 / 3, 1, 0.5])[1]", 1), ("hslToRgb(rgbToHsl([0.2, 0.7, 0.4]))[2]", 0.4), ("degreesToRadians(180)", Double.pi), ("radiansToDegrees(Math.PI)", 180)] as [(String, Double)] {
            let r = ask(code)
            #expect(r.error == nil && near(r.value.number, want), "\(code) gave \(r.value.number) \(r.error ?? "")")
        }
    }

    /// (Against the renderer's own geometry in EngineTests.)
    @Test func placesInTheFrame() {
        let base = clip("c3", "Base", ["position": Prop(.point(Vec2(100, 50))), "rotation": 90, "scale": Prop(.point(Vec2(200, 200)))])
        let card = clip("c2", "Card", ["position": Prop(.point(Vec2(10, 0))), "anchor": Prop(.point(Vec2(5, 5)))], parent: "c3")
        func place(_ code: String, _ own: Clip? = nil) -> Vec2 { let r = ask(code, "position", own: own, among: [card, base]); #expect(r.error == nil, "\(code): \(r.error ?? "")"); return r.value.point }
        #expect((place("thisComp.layer('Base').toComp([10, 0])") - Vec2(100, 70)).length < 1e-9 && (place("thisComp.layer('Card').toComp(thisComp.layer('Card').anchorPoint)") - Vec2(100, 70)).length < 1e-9)
        #expect((place("thisComp.layer('Card').fromComp([100, 70])") - Vec2(5, 5)).length < 1e-9 && (place("thisComp.layer('Base').toWorldVec([1, 0]).map(function (x) { return x * 10; })") - Vec2(0, 20)).length < 1e-9)
        // Its own position is the one before the expression, not a circle.
        #expect((place("toComp([1, 2])", clip("c1", "Own", ["position": Prop(.point(Vec2(7, 7)))])) - Vec2(8, 9)).length < 1e-9)
        #expect(ask("thisComp.layer('Base').toComp([10, 0, 7])[2]", among: [card, base]).value.number == 7)
        var tilted = base
        tilted.props["rotationY"] = 20
        #expect(ask("thisComp.layer('Card').toComp([0, 0])", "position", among: [card, tilted]).error?.contains("lie flat") == true)
        #expect(ask("toComp(5)", "position").error?.contains("toComp([0, 0])") == true && ask("lookAt(position, [1, 2])[0]").error?.contains("Math.atan2") == true)
        #expect(ask("thisLayer.sourceRectAtTime().width").error?.contains("Box Color") == true && ask("textIndex").error?.contains("Reveal") == true)
        #expect(ask("[width / 2, height / 2]", "anchor").error?.contains("[0, 0] is the middle") == true && ask("thisComp.layer('Base').content('Path 1')", among: [base]).error?.contains("shapeSize") == true)
    }

    /// As they stand in well-known tutorials.
    @Test func fromTutorials() {
        var title = clip("c1", "Own", start: 3); title.kind = .text
        let card = clip("c2", "Card", start: 4, duration: 2)
        for (code, t, want) in [("sp = 5;\nf = Math.floor((time - inPoint)*sp);\ntext.sourceText.substr(0, f)", 1.7, "Typed on"), ("text.sourceText.slice(0, 5) + name", 0, "TypedOwn"), ("timeToCurrentFormat(time + thisComp.displayStartTime)", 1.5, "0:00:01:15"),
                                ("Math.round(time*1000000).toString().replace(/\\B(?=(\\d{3})+(?!\\d))/g, \",\")", 1.5, "1,500,000"), ("timeToTimecode(t = time + thisComp.displayStartTime, timecodeBase = 25, isDuration = false)", 1.2, "00:00:01:05"),
                                ("time - startTime + thisLayer.startTime", 1.5, "1.5"), ("time - thisComp.layer(\"Card\").startTime", 1.5, "0.5"), ("thisComp.layer(\"Card\").active ? \"on\" : \"off\"", 0.9, "off"), ("thisComp.layer(\"Card\").active ? \"on\" : \"off\"", 1, "on"), ("active && enabled ? \"on\" : \"off\"", 0, "on")] as [(String, Double, String)] {
            let r = ask(code, "text", at: t, own: title, among: [card], from: .text("Typed on"))
            #expect(r.error == nil && r.value.text == want, "\(code) gave \(r.value.text) \(r.error ?? "")")
        }
        let lines = ask(#"text.sourceText.split("\r")[1] + "\r" + "C:\\red""#, "text", own: title, from: .text("one\ntwo"))
        #expect(lines.error == nil && lines.value.text == "two\nC:\\red", "\(lines)")
        #expect(ask("clamp(value, [-100, -50], [100, 50])", "position", from: .point(Vec2(500, -900))).value.point == Vec2(100, -50) && ask("thisProperty.smooth(0.2, 5)", from: 7).value.number == 7)
        // What isn't there isn't just nothing, which would make a NaN of a time and a wrong number of an angle.
        #expect(ask("thisComp.shutterAngle * 2").error == "a composition has no “shutterAngle”" && ask("thisProperty.propertyIndex").error == "a setting has no “propertyIndex”")
        // What older tutorials and web pages bring along.
        #expect(ask("if ((time % 1) < .5) 100 else 0").error?.contains("a ; or a }") == true && ask("loopOut(“cycle”)").error?.contains("curly quotes") == true)
        // A pattern whose repeats can share the text is still refused.
        #expect(ask("/(\\d{1,3})+x/.test('1') ? 1 : 0").error?.contains("for ever") == true && ask("/(\\d+)+x/.test('1') ? 1 : 0").error?.contains("for ever") == true)
    }

    /// What is read stays the clip it was, whatever it is called now.
    @Test func namesFollow() {
        func reads(_ id: ID, _ code: String) -> Clip { var q = Prop(0); q.expression = code; return clip(id, id, ["rotation": q]) }
        var p = Project(id: "p", name: "P"), other = Comp(id: "k2", name: "Other", width: 1920, height: 1080, fps: 30)
        p.comps[0].name = "Main"
        p.comps[0].clips = [reads("a", #"thisComp.layer("Card").rotation + thisComp.layer( 'Card' ).rotation + thisComp.layer("Card 2").rotation + comp("Other").layer("Card").rotation"#),
                            clip("c1", "Card", ["rotation": Prop(1)]), clip("c2", "Card 2", ["rotation": Prop(10)]), clip("c3", "Card", ["rotation": Prop(500)])]
        other.clips = [reads("b", #"comp("Main").layer("Card").rotation + thisComp.layer("Card").rotation"#), clip("d1", "Card", ["rotation": Prop(100)])]
        p.comps.append(other)
        /// What both read, after a clip got another name.
        func after(_ name: String, _ id: ID = "c1") -> (values: [Double], code: String) {
            let old = p
            p.edit(old.comps[0].id) { c in if let i = c.index(id) { c.clips[i].name = name } }
            Timeline.namesFollow(from: old, to: &p)
            return (p.comps.map { c in Evaluator(project: p, comp: c).value(c.clips[0], "rotation", at: 0).number }, p.comps[0].clips[0].props["rotation"]?.expression ?? "")
        }
        #expect(after("Rig") == ([112, 101], #"thisComp.layer("Rig").rotation + thisComp.layer( 'Rig' ).rotation + thisComp.layer("Card 2").rotation + comp("Other").layer("Card").rotation"#))
        // With all kinds of quotes, and by its id where another one has that name already.
        // And where it is a name that expressions can't have: with two _, or two lines.
        for n in [#"The "big" one's \ here"#, "Card 2", "", "shot__01", "Two\nlines", "Card"] { let r = after(n); #expect(r.values == [112, 101], "\(n): \(r)") }
        #expect(Timeline.quoted(#"a`${b}"\"#, "`") == #"`a\`\${b}"\\`"#)
        // One that nobody means can be called what it likes.
        let was = p.comps[0].clips[0]
        #expect(after("Something", "c3").values == [112, 101] && p.comps[0].clips[0] == was)
    }

    /// What effects are called stays theirs: the second of two is “Glow 2” also when the first is gone, and what reads one reads it by its new name.
    @Test func effectNamesFollow() {
        func knobs(_ id: ID, _ n: Double) -> Effect { Effect(id: id, type: "wordHolder", params: ["knob": Prop(.number(n))]) }
        func reads(_ id: ID, _ code: String) -> Clip { var q = Prop(0); q.expression = code; return clip(id, id, ["rotation": q]) }
        var p = Project(id: "p", name: "P"), card = clip("c", "Card", [:])
        card.effects = [knobs("e1", 30), Effect(id: "e9", type: "wordOther"), knobs("e2", 200)]
        var own = reads("o", #"effect("Knob Control")("Knob") + thisLayer.effect('word holder 2')(1)"#)
        own.effects = [knobs("e3", 1), knobs("e4", 2)]
        p.comps[0].clips = [card, reads("a", #"thisComp.layer("Card").effect("Word Holder")("Knob")"#), reads("b", #"thisComp.layer("Card").effect("Word Holder 2")("Knob")"#), own]
        func change(_ f: (inout Comp) -> Void) { let old = p; p.edit(old.comps[0].id, f); Timeline.namesFollow(from: old, to: &p) }
        func value(_ i: Int) -> (value: Double, error: String?) { let e = Evaluator(project: p, comp: p.comps[0]), v = e.value(p.comps[0].clips[i], "rotation", at: 0).number; return (v, e.errors.values.first) }
        func names() -> [String] { let k = p.comps[0].clips[0]; return k.effects.map(k.called) }
        #expect(names() == ["Word Holder", "Word Other", "Word Holder 2"] && value(1).value == 30 && value(2).value == 200 && value(3).value == 3)
        let first = p
        // Nothing is written down as long as it is so by itself.
        change { $0.clips[0].effects[1].enabled = false }
        #expect(p.comps[0].clips[0].effects.allSatisfy { $0.name == nil })
        change { $0.clips[0].effects.swapAt(0, 2) }
        #expect(names() == ["Word Holder 2", "Word Other", "Word Holder"] && value(1).value == 30 && value(2).value == 200)
        // The first is gone: who read it hears so, and the second is what it was.
        change { $0.clips[0].effects.removeAll { $0.id == "e1" } }
        #expect(names() == ["Word Holder 2", "Word Other"] && value(2).value == 200 && value(1).error == "“Card” has no effect “Word Holder”, only Word Holder 2 and Word Other")
        // A new one takes the name that is free.
        change { $0.clips[0].effects.append(knobs("e5", 7)) }
        #expect(names() == ["Word Holder 2", "Word Other", "Word Holder"] && value(1).value == 7 && value(2).value == 200)
        // Called something else, by names with all kinds of quotes, like another one, and by nothing.
        for n in ["Bounce", #"The "big" one's \ knob"#, "Word Holder", "Größe 2", "🎛", "left__knob", "Two\nlines", "e5", String(repeating: "Long ", count: 60), nil] {
            change { $0.clips[0].effects[0].name = n }
            #expect(value(1).value == 7 && value(2).value == 200, "\(n ?? "none"): \(value(1)) \(value(2)) \(p.comps[0].clips[2].props["rotation"]?.expression ?? "")")
        }
        p = first
        change { $0.clips[3].effects[1].name = "Depth" }
        #expect(p.comps[0].clips[3].props["rotation"]?.expression == #"effect("Knob Control")("Knob") + thisLayer.effect('Depth')(1)"# && value(3).value == 3)
        // Clip and effect at once. A copy has the same names.
        change { $0.clips[0].name = "Rig"; $0.clips[0].effects[0].name = "Speed" }
        #expect(p.comps[0].clips[1].props["rotation"]?.expression == #"thisComp.layer("Rig").effect("Speed")("Knob")"# && value(1).value == 30)
        change { c in var k = c.clips[0]; k.id = "new"; for i in k.effects.indices { k.effects[i] = k.effects[i].copy("n\(i)") }; k.effects.append(k.effects[0].copy("n9")); c.clips.append(k) }
        #expect(p.comps[0].clips[4].effects.map(p.comps[0].clips[4].called) == ["Speed", "Word Other", "Word Holder 2", "Speed 2"])
        // It is in the file.
        #expect((try? JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)))?.comps[0].clips[0].effects.map(\.name) == ["Speed", nil, "Word Holder 2"])
    }

    /// As tutorials write it: a word stands for the clip, or it is the one that this one follows.
    @Test func effectsOfWordsFollow() {
        let ways = [#"var c = thisComp.layer("Card"); c.effect("Speed")("Knob") + c . effect('Speed')(1)"#, "ctrl = thisComp.layer('Card')\nctrl.effect(\"Speed\")(\"Knob\") * 2", #"const a = 1, $b = comp("Main").layer("Card"), d = 2; $b.effect(`Speed`)("Knob") * d"#, #"parent.effect("Speed")("Knob") * 2"#,
                    // It could be either: these stay as they are, and so does what isn't an effect's name.
                    #"var c = thisComp.layer("Card"); c = thisComp.layer("Other"); c.effect("Speed")("Knob") * 6"#, #"var c = thisComp.layer("Other"); c.effect("Speed")("Knob") * 6"#, #"thisComp.layer(index - 1).effect("Speed")("Knob") * 6"#]
        var card = clip("c", "Card", effects: [effect("e1", "wordHolder", ["knob": 30])]), other = clip("o", "Other", effects: [effect("e2", "wordHolder", ["knob": 10])]), p = Project(id: "p", name: "P")
        card.effects[0].name = "Speed"; other.effects[0].name = "Speed"
        p.comps[0].name = "Main"
        p.comps[0].clips = [card] + ways.enumerated().flatMap { i, code in [Clip(id: "g\(i)", kind: .null), clip("r\(i)", "R\(i)", ["rotation": Prop(0, expression: code)], parent: "c")] }
        p.comps[0].clips[13] = other
        func values() -> [Double] { p.comps[0].clips.filter { $0.id.hasPrefix("r") }.map { Evaluator(project: p, comp: p.comps[0]).value($0, "rotation", at: 0).number } }
        #expect(values() == [60, 60, 60, 60, 60, 60, 60])
        for n in ["Pace", "a__b", #"The "big" `one`"#, "Speed"] {
            let old = p
            p.comps[0].clips[0].effects[0].name = n; p.comps[0].clips[0].name = "Rig \(n)"
            Timeline.namesFollow(from: old, to: &p)
            #expect(values() == [60, 60, 60, 60, 60, 60, 60], "\(n): \(values()) \(p.comps[0].clips.compactMap { $0.props["rotation"]?.expression })")
        }
    }

    /// Clips that go into another composition, and come out of it.
    @Test func placesFollow() {
        func reads(_ id: ID, _ code: String) -> Clip { var q = Prop(0); q.expression = code; return clip(id, id, ["rotation": q]) }
        var p = Project(id: "p", name: "P")
        p.comps[0].name = "Main"
        p.comps[0].clips = [clip("c1", "Card", ["rotation": Prop(5)]), reads("a", #"thisComp.layer("Card").rotation"#), reads("b", #"thisComp.layer("Card").rotation + thisComp.layer("a").rotation"#), clip("x", "Other", ["rotation": Prop(1)]),
                              reads("m", #"thisComp.marker.key("Drop").time * 100 + thisComp . duration"#)]
        p.comps[0].markers = [Marker(id: "m1", t: 2, name: "Drop")]
        p.comps.append(Comp(id: "k2", name: "Main", width: 1920, height: 1080, fps: 30))
        let main = p.comps[0].id
        func values() -> [ID: Double] { Dictionary(p.comps.flatMap { c in c.clips.map { ($0.id, Evaluator(project: p, comp: c).value($0, "rotation", at: 0).number) } }) { a, _ in a } }
        func code(_ id: ID) -> String { p.comps.flatMap(\.clips).first { $0.id == id }?.props["rotation"]?.expression ?? "" }
        func move(_ ids: Set<ID>, _ from: Int, _ to: Int) {
            let old = p, gone = p.comps[from].clips.filter { ids.contains($0.id) }
            p.edit(p.comps[from].id) { $0.clips.removeAll { ids.contains($0.id) } }
            p.edit(p.comps[to].id) { $0.clips += gone }
            Timeline.namesFollow(from: old, to: &p)
        }
        let was = values()
        #expect(was == ["c1": 5, "a": 5, "b": 10, "x": 1, "m": 204])
        for (ids, need) in [(["a"], true), (["c1"], true), (["x"], false), (["c1", "a", "b"], false), (["m"], true)] as [(Set<ID>, Bool)] { #expect(Timeline.needClock(ids, in: main, p) == need, "\(ids)") }
        // The reader goes. (Two compositions have the same name, so the one that isn't meant by it is called by its id.)
        move(["a"], 0, 1)
        #expect(values() == was && code("a") == #"comp("Main").layer("Card").rotation"# && code("b") == #"thisComp.layer("Card").rotation + comp("k2").layer("a").rotation"#)
        move(["a"], 1, 0)
        #expect(values() == was && code("b") == #"thisComp.layer("Card").rotation + thisComp.layer("a").rotation"#)
        // Its markers and its length are still those of the first one.
        move(["m"], 0, 1)
        #expect(values() == was && code("m") == #"comp("Main").marker.key("Drop").time * 100 + comp("Main").duration"#)
        move(["m"], 1, 0)
        #expect(values() == was)
        // What is read goes.
        move(["c1"], 0, 1)
        #expect(values() == was && code("a") == #"comp("k2").layer("Card").rotation"#)
        // The composition is called something else.
        for n in ["Two\nlines", "deck__2", #"The "Deck""#] {
            let old = p
            p.edit("k2") { $0.name = n }
            Timeline.namesFollow(from: old, to: &p)
            #expect(values() == was, "\(n): \(code("a"))")
        }
        move(["c1"], 1, 0)
        #expect(values() == was && code("b") == #"thisComp.layer("Card").rotation + thisComp.layer("a").rotation"#)
    }

    /// The markers of a clip are those of the timeline it is on, from where it begins on. In a composition of its own it goes on reading them.
    @Test func markersFollow() {
        let ways = [#"marker.key("Drop").time * 100"#, #"thisLayer.marker.key('Drop').time * 100"#, "marker . nearestKey(time).time * 100", "marker.numKeys", "time > marker.key(2).time ? 1 : marker.key(1).index"]
        for (first, same) in [(4.0, [0, 1, 2, 3, 4]), (1, [0, 1])] {
            var p = Project(id: "p", name: "P")
            p.comps[0].name = "Main"
            p.comps[0].clips = ways.enumerated().map { i, code in clip("r\(i)", "R\(i)", ["rotation": Prop(0, expression: code)], start: 2) }
            p.comps[0].markers = [Marker(id: "m1", t: first, name: "Intro"), Marker(id: "m2", t: 5, name: "Drop"), Marker(id: "m3", t: 3, kind: .beat)]
            p.comps.append(Comp(id: "k2", name: "Nest", width: 1920, height: 1080, fps: 30))
            let main = p.comps[0].id, ids = Set(p.comps[0].clips.map(\.id)), start = p
            func values() -> [Double] { p.comps.flatMap { c in c.clips.map { ($0.id, Evaluator(project: p, comp: c).value($0, "rotation", at: 0).number) } }.sorted { $0.0 < $1.0 }.map(\.1) }
            let was = values()
            for id in ids { #expect(Timeline.needClock([id], in: main, p)) }
            p.comps[1].clips = p.comps[0].clips; p.comps[0].clips = []
            Timeline.namesFollow(from: start, to: &p)
            let codes = p.comps[1].clips.map { $0.props["rotation"]?.expression ?? "" }, now = values()
            for i in same { #expect(now[i] == was[i] && codes[i].contains(#"comp("Main").marker."#), "\(codes[i]): \(now[i]), before \(was[i])") }
            // (Where the numbers would be other ones, it says what it said.)
            for i in ways.indices where !same.contains(i) { #expect(codes[i] == ways[i]) }
            let nested = p
            p.comps[0].clips = p.comps[1].clips; p.comps[1].clips = []
            Timeline.namesFollow(from: nested, to: &p)
            #expect(values() == was)
        }
    }

    /// Clips that are cut, and clips that are copied together, have effects with other ids. What is read by its id is read of the copy then.
    @Test func copiesReadThemselves() throws {
        func reads(_ id: ID, _ code: String) -> Clip { var q = Prop(0); q.expression = code; return clip(id, "Card", ["rotation": q], effects: [effect("e\(id)", "wordHolder", ["knob": 30])]) }
        var p = Project(id: "p", name: "P")
        func values() -> [String] { p.comps[0].clips.map { k in let e = Evaluator(project: p, comp: p.comps[0]), v = e.value(k, "rotation", at: 0).number; return e.errors.values.first ?? v.short }.sorted() }
        p.comps[0].magnetic = false
        p.comps[0].clips = [reads("a", #"effect("ea")("Knob") + 1"#), reads("b", #"thisLayer . effect( 'eb' )(1) + thisComp.layer("a").effect("ea")("Knob") + thisComp.layer("b").effect("eb")("Knob")"#), clip("x", "ea", ["rotation": 7]), reads("y", #"thisComp.layer("ea").rotation"#)]
        let main = p.comps[0].id, first = p
        // Cut in two, by hand and by what is laid over its middle.
        #expect(Timeline.blade(["a", "b", "y"], at: 2, comp: main, in: &p).count == 3)
        #expect(values() == ["31", "31", "7", "7", "7", "90", "90"], "\(values())")
        p = first
        p.edit(main) { Timeline.clear(0, 1, 2, in: &$0) }
        #expect(values() == ["31", "31", "7", "7", "7", "7", "90", "90"], "\(values())")
        // Copied together they belong together: with the first ones gone they read each other. Of one that wasn't copied, they read that one.
        for both in [true, false] {
            p = first
            let all = p.comps[0].clips, old = both ? all : Array(all[1...])
            var new = old.map { k in var n = Timeline.renewed(k) { p.newID($0) }; n.id = p.newID("c"); return n }
            Timeline.readCopies(&new, of: old)
            p.comps[0].clips = both ? new : [all[0]] + new
            #expect(values() == ["31", "7", "7", "90"], "\(values())")
        }
    }

    /// A nested clip that plays in two places is taken apart in one: what its clips read of each other they go on reading, also where another one
    /// has the same name out there.
    @Test func apartWithOthersOfTheName() {
        func reads(_ id: ID, _ code: String) -> Clip { var q = Prop(0); q.expression = code; return clip(id, id, ["rotation": q]) }
        var p = Project(id: "p", name: "P"), pair = Comp(id: "k2", name: "Pair", width: 1920, height: 1080, fps: 30)
        pair.clips = [clip("c1", "Card", ["rotation": 5], effects: [effect("e1", "wordHolder", ["knob": 30])]),
                      reads("n", #"thisComp.layer("Card").rotation + thisComp.layer("Card").effect("Word Holder")("Knob")"#), reads("i", #"thisComp.layer("c1").rotation + thisComp.layer("c1").effect("e1")("Knob")"#),
                      clip("late", "Late", ["rotation": 100], start: 20), reads("l", #"thisComp.layer("Late").rotation"#)]
        for i in pair.clips.indices { pair.clips[i].lane = i }
        let uses = [("x", 0.0), ("y", 4.0)].map { id, t in var k = clip(id, "Pair", start: t); k.kind = .comp; k.comp = "k2"; return k }
        p.comps[0].clips = [clip("o", "Card", ["rotation": 900], start: 9)] + uses
        p.comps.append(pair)
        func values(_ c: Comp) -> [String: Double] { Dictionary(c.clips.map { ($0.name, Evaluator(project: p, comp: c).value($0, "rotation", at: 0).number) }) { _, b in b } }
        let was = values(pair), old = p
        #expect(was["n"] == 35 && was["i"] == 35 && was["l"] == 100)
        #expect(Timeline.unnest("y", in: p.comps[0].id, &p)?.clips.count == 4)
        Timeline.namesFollow(from: old, to: &p)
        let now = values(p.comps[0])
        #expect(now["n"] == 35 && now["i"] == 35 && now["l"] == 100, "\(p.comps[0].clips.map { ($0.id, $0.props["rotation"]?.expression ?? "") })")
        // In there nothing has changed.
        #expect(p.comp("k2") == pair)
    }

    /// A trail: each clip is where the one before was a moment ago. On the small stacks of the renderer it goes on from thread to thread.
    @Test func trails() {
        let rows = (1...30).map { i in var q = Prop(0); q.expression = "thisComp.layer(index - 1).rotation.valueAtTime(time - 0.05)"; return clip("k\(i)", "N\(i)", ["rotation": q], duration: 10) }
        var p = Project(id: "p", name: "P")
        p.comps[0].clips = [clip("k0", "First", ["rotation": Prop(0, keys: [Keyframe(0, 0), Keyframe(10, 360)])], duration: 10)] + rows
        let project = p, done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var wrong: [String] = []
        let t = Thread {
            for frame in 0..<6 {
                let e = Evaluator(project: project, comp: project.mainComp), at = 5 + Double(frame) / 30
                for (i, c) in project.mainComp.clips.enumerated() { let v = e.value(c, "rotation", at: at).number; if !near(v, 36 * (at - 0.05 * Double(i)), 1e-4) { wrong.append("\(i) at \(at): \(v)") } }
                if let m = e.errors.first { wrong.append("\(m)") }
            }
            done.signal()
        }
        t.stackSize = 512 << 10
        t.start(); done.wait()
        #expect(wrong.isEmpty, "\(wrong.prefix(3))")
    }

    /// Hundreds of clips that all read one slider stay quick.
    @Test func oneSliderForMany() {
        var clips = [clip("c0", "Rig", effects: [effect("e1", "wordHolder", ["knob": Prop(5, expression: "value + Math.sin(time) * 3")])])]
        for i in 1...400 { clips.append(clip("c\(i)", "Clip \(i)", ["rotation": Prop(0, expression: "thisComp.layer('Rig').effect('Word Holder')('Knob') * index + thisComp.layer(thisLayer, -1).opacity")])) }
        var p = Project(id: "p", name: "P")
        p.comps[0].clips = clips
        let e = Evaluator(project: p, comp: p.mainComp), start = Date()
        for c in clips { _ = e.value(c, "rotation", at: 1) }
        let took = Date().timeIntervalSince(start)
        #expect(e.errors.isEmpty && near(e.value(clips[3], "rotation", at: 1).number, (5 + sin(1) * 3) * 4 + 100, 1e-6))
        #expect(took < 1, "400 clips took \(took) s")
    }
}
