@testable import EditCore
import Foundation
import Testing

private func near(_ a: Double, _ b: Double, _ e: Double = 1e-3) -> Bool { abs(a - b) <= e }

/// What keyframes do at the edges: whole frames, limits, equal values, cuts, other speeds, files with mistakes in them.
@Suite struct AnimationTests {
    private static let rates: [Double] = [23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60, 120]
    private func ramp(_ ease: String? = nil, _ a: Double = 0, _ b: Double = 100) -> Prop {
        var p = Prop(.number(a), keys: [Keyframe(0, .number(a)), Keyframe(2, .number(b))])
        if let ease, let c = Easing.named(ease) { p.setCurve(0, c, path: false) }
        return p
    }
    private func ask(_ p: Prop, _ s: ParamSpec, at t: Double) -> Value {
        let project = Project(id: "p", name: "P")
        return Evaluator(project: project, comp: project.mainComp).value(p, s, clip: Clip(id: "c", kind: .solid), at: t, key: "k")
    }
    private func again<T: Codable>(_ v: T) throws -> T { try JSON.parse(JSON.from(v).string()).decode(T.self) }

    // MARK: Whole frames

    /// A keyframe shows from its frame on, wherever the clip was moved to and after saving: with keyframes that jump, a hair too early
    /// means a whole frame too late.
    @Test func jumpsOnTheirFrame() throws {
        for fps in Self.rates {
            let r = FrameRate(fps)
            for start in stride(from: 0, to: 40, by: 3) {
                for k in 1..<25 {
                    let p = Prop("A", keys: [Keyframe(0, "A", out: .hold), Keyframe(r.time(ofFrame: k), "B")]), q = try again(p)
                    let s = r.time(ofFrame: start), saved = s.tidy
                    for (p, s) in [(p, s), (q, s), (q, saved)] {
                        #expect(p.keyed(at: r.time(ofFrame: start + k) - s, path: false) == "B", "\(fps) fps, keyframe \(k), clip at \(start)")
                        #expect(p.keyed(at: r.time(ofFrame: start + k - 1) - s, path: false) == "A", "\(fps) fps, keyframe \(k), clip at \(start): early")
                    }
                }
            }
        }
    }

    /// Every frame belongs to exactly the clip it was given to, also after saving and after more edits.
    @Test func cutsOnTheirFrame() throws {
        for fps in Self.rates {
            var p = Project(id: "p", name: "P", fps: fps)
            let r = p.mainComp.rate
            for i in 0..<60 { p.edit("main") { c in _ = Timeline.place(Clip(id: "c\(i)", kind: .solid, duration: r.time(ofFrame: 20)), .append, in: &c) } }
            func check(_ p: Project, _ what: String) {
                for i in 0..<60 {
                    for n in [i * 20, i * 20 + 19] {
                        let there = p.mainComp.clips.filter { $0.contains(r.time(ofFrame: n)) }.map(\.id)
                        #expect(there == ["c\(i)"], "\(fps) fps, frame \(n) \(what) shows \(there)")
                    }
                }
            }
            check(p, "fresh")
            for round in 1...4 {
                p = try again(p)
                check(p, "saved \(round) times")
                // Any edit packs the main lane again.
                p.edit("main") { c in Timeline.pack(&c) }
                Timeline.trim("c3", atStart: false, to: r.time(ofFrame: 90), comp: "main", in: &p)
                Timeline.trim("c3", atStart: false, to: r.time(ofFrame: 80), comp: "main", in: &p)
                check(p, "saved \(round) times and packed")
            }
        }
    }

    /// A counter in a text rounds down what a slider says: a hair too little shows every number a frame late.
    @Test func countsOnTheFrame() {
        for fps in Self.rates {
            let r = FrameRate(fps), end = r.time(ofFrame: 10 * 12), p = Prop(0, keys: [Keyframe(0, 0), Keyframe(end, 12)]), q = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(end, .point(Vec2(12, -24)))])
            for n in 0...12 {
                let t = r.time(ofFrame: 10 * n), v = p.keyed(at: t, path: false).number, w = q.keyed(at: t, path: true).point
                #expect(abs(v - Double(n)) < 1e-12 && (w - Vec2(Double(n), Double(-2 * n))).length < 1e-12, "\(fps) fps: \(v), \(w) in place of \(n)")
                if n > 0 { #expect(p.keyed(at: r.time(ofFrame: 10 * n - 1), path: false).number < Double(n) - 0.05) }
            }
        }
    }

    // MARK: Limits

    /// Curves that go past their end stay inside what the setting allows, and in whole numbers where it wants them.
    @Test func keyframesStayInRange() {
        for e in Easing.all.map(\.id) {
            var n = Prop(6, keys: [Keyframe(0, 6), Keyframe(1, 1)]), o = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 100)])
            var c = Prop("#000000", keys: [Keyframe(0, "#000000"), Keyframe(1, "#FFFFFF")]), s = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(1, .point(Vec2(1000, 500)))])
            let curve = Easing.named(e)!
            n.setCurve(0, curve, path: false); o.setCurve(0, curve, path: false); c.setCurve(0, curve, path: false); s.setCurve(0, curve, path: false)
            for f in 0...31 {
                let t = Double(f) / 30, x = ask(n, .integer("n", "N", 6, 1...8), at: t).number, y = ask(o, ClipProps.opacity, at: t).number, k = ask(c, .color("c", "C", "#000000"), at: t).color
                #expect((1...8).contains(x) && x == x.rounded(), "\(e), frame \(f): \(x)")
                #expect((0...100).contains(y), "\(e), frame \(f): \(y)")
                #expect([k.r, k.g, k.b, k.a].allSatisfy { (0...1).contains($0) }, "\(e), frame \(f): \(k)")
                let z = ask(s, ClipProps.mask[1], at: t).point
                #expect((0...1000).contains(z.x) && (0...1000).contains(z.y), "\(e), frame \(f): \(z)")
            }
        }
        // What was stored outside the range by an older version or by hand is limited too.
        #expect(ask(Prop(400), ClipProps.opacity, at: 0) == 100 && ask(Prop(.number(.nan)), ClipProps.opacity, at: 0).number.isFinite)
        // A setting that hasn't any keyframes keeps the very value it has.
        #expect(ask(Prop(.point(Vec2(1.25, -3))), ClipProps.position, at: 0) == .point(Vec2(1.25, -3)))
    }

    /// Text, choices and switches can't be half way: they change at the next keyframe, whatever the curve does.
    @Test func whatCannotBlendWaits() {
        let square = Value.outline(Outline([PathPoint(Vec2(0, 0)), PathPoint(Vec2(9, 0)), PathPoint(Vec2(9, 9))])), four = Value.outline(Outline([PathPoint(Vec2(0, 0)), PathPoint(Vec2(9, 0)), PathPoint(Vec2(9, 9)), PathPoint(Vec2(0, 9))]))
        for e in Easing.all.map(\.id) {
            for (a, b) in [("A", "B"), (.bool(false), .bool(true)), (square, four), (.curve([Vec2(0, 0), Vec2(1, 1)]), .curve([Vec2(0, 0), Vec2(0.5, 0.6), Vec2(1, 1)]))] as [(Value, Value)] {
                var p = Prop(a, keys: [Keyframe(0, a), Keyframe(1, b)])
                p.setCurve(0, Easing.named(e)!, path: false)
                for t in stride(from: 0.0, to: 0.999, by: 0.02) { #expect(p.keyed(at: t, path: false) == a, "\(e) at \(t)") }
                #expect(p.keyed(at: 1, path: false) == b)
            }
        }
    }

    // MARK: Values that become equal for a moment

    /// Dragging a value over its neighbor's and on leaves the ease as it was.
    @Test func throughEqualValues() {
        for e in ["snappy", "overshoot", "easyEase", "anticipate", "bounce", "linear"] {
            var p = ramp(e)
            let q = p
            for v in [20.0, 0, 1, -40, 0, 0, 100] { p.setValue(1, .number(v), path: false) }
            for t in stride(from: 0.0, through: 2, by: 0.1) { #expect(near(p.keyed(at: t, path: false).number, q.keyed(at: t, path: false).number, 0.01), "\(e) at \(t): \(p.keyed(at: t, path: false).number), was \(q.keyed(at: t, path: false).number)") }
        }
        // The other way round the curve turns with the value.
        var p = ramp("snappy")
        p.setValue(1, 0, path: false); p.setValue(1, -100, path: false)
        for t in stride(from: 0.0, through: 2, by: 0.1) { #expect(near(p.keyed(at: t, path: false).number, -ramp("snappy").keyed(at: t, path: false).number, 0.01)) }
        // Moving a keyframe in time while nothing changes between the two.
        p = ramp("snappy")
        p.setValue(1, 0, path: false); p.moveKey(1, to: 4, path: false); p.setValue(1, 100, path: false)
        for t in stride(from: 0.0, through: 2, by: 0.1) { #expect(near(p.keyed(at: 2 * t, path: false).number, ramp("snappy").keyed(at: t, path: false).number, 0.01)) }
        // Points: one of the two dimensions stands still.
        var s = Prop(.point(Vec2(100, 100)), keys: [Keyframe(0, .point(Vec2(100, 100))), Keyframe(2, .point(Vec2(100, 200)))])
        s.setCurve(0, Easing.named("snappy")!, path: false)
        s.setValue(1, .point(Vec2(200, 200)), path: false)
        for t in stride(from: 0.0, through: 2, by: 0.1) { let v = s.keyed(at: t, path: false).point; #expect(near(v.x, v.y, 0.01), "\(v) at \(t)") }
    }

    /// A curve chosen while two keyframes have the same value is there once they differ.
    @Test func curveBeforeTheValue() throws {
        for e in Easing.all.map(\.id) {
            var p = Prop(50, keys: [Keyframe(0, 50), Keyframe(2, 50)])
            p.setCurve(0, Easing.named(e)!, path: false)
            for t in [0.0, 0.3, 1, 1.7, 2] { #expect(near(p.keyed(at: t, path: false).number, 50), "\(e): it moves on the spot") }
            for q in [p, try again(p)] {
                var q = q
                q.setValue(1, 150, path: false)
                for t in stride(from: 0.0, through: 2, by: 0.1) { #expect(near(q.keyed(at: t, path: false).number, ramp(e, 50, 150).keyed(at: t, path: false).number, 0.05), "\(e) at \(t)") }
            }
        }
        // It also waits for a keyframe that comes between the two, or for the one in the way to go.
        var a = Prop(50, keys: [Keyframe(0, 50), Keyframe(2, 50)]), b = Prop(50, keys: [Keyframe(0, 50), Keyframe(1, 50), Keyframe(2, 150)])
        a.setCurve(0, Easing.named("snappy")!, path: false); b.setCurve(0, Easing.named("snappy")!, path: false)
        a.setKey(1, 150, path: false); b.removeKey(1)
        #expect(near(a.keys[0].outEase[0].speed, 625, 0.1) && near(b.keys[0].outEase[0].speed, 312.5, 0.1) && a.keys[0].curve == nil && b.keys[0].curve == nil)
        // The same for a position on its path.
        var m = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(2, .point(.zero))]), want = m
        m.setCurve(0, Easing.named("overshoot")!, path: true)
        m.setValue(1, .point(Vec2(300, 400)), path: true)
        want.keys[1].v = .point(Vec2(300, 400)); want.setCurve(0, Easing.named("overshoot")!, path: true)
        for t in stride(from: 0.0, through: 2, by: 0.1) { #expect((m.keyed(at: t, path: true).point - want.keyed(at: t, path: true).point).length < 0.1) }
    }

    // MARK: Backwards

    /// Backwards means the same way back, also for curves handles can't draw. (A hold turns into one: the later value now stays until the
    /// earlier one comes, as in After Effects.)
    @Test func backwardsIsTheSameWayBack() {
        for e in Easing.all.map(\.id) where e != "hold" {
            var p = Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 100), Keyframe(3, 40)])
            p.setCurve(0, Easing.named(e)!, path: false)
            let q = p
            p.reverseKeys(path: false)
            for t in stride(from: 0.05, to: 3, by: 0.1) { #expect(near(p.keyed(at: t, path: false).number, q.keyed(at: 3 - t, path: false).number, 0.5), "\(e) at \(t): \(p.keyed(at: t, path: false).number), not \(q.keyed(at: 3 - t, path: false).number)") }
            p.reverseKeys(path: false)
            for t in stride(from: 0.05, to: 3, by: 0.1) { #expect(near(p.keyed(at: t, path: false).number, q.keyed(at: t, path: false).number, 0.5), "\(e) turned twice, at \(t)") }
        }
    }

    /// Only a part of it: what comes before and after stays as it was, and moves the way it did.
    @Test func backwardsInPart() {
        var p = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 10), Keyframe(1.5, 90), Keyframe(3, 40), Keyframe(4, 0)])
        for i in 0..<4 { p.setCurve(i, Easing.named(["easyEase", "bounce", "snappy", "smooth"][i])!, path: false) }
        let q = p
        p.reverseKeys(path: false, 1...3)
        #expect(p.keys.map(\.t) == [0, 1, 2.5, 3, 4] && p.keys.map(\.v.number) == [0, 40, 90, 10, 0])
        for t in stride(from: 1.05, to: 3, by: 0.1) { #expect(near(p.keyed(at: t, path: false).number, q.keyed(at: 4 - t, path: false).number, 0.5), "at \(t)") }
        #expect(p.keys[0] == q.keys[0] && p.keys[4] == q.keys[4] && p.keys[1].into == q.keys[1].into && p.keys[3].out == q.keys[3].out)
    }

    // MARK: Playing at another speed

    private func video(_ keys: [Keyframe] = [], expression: String? = nil) -> Project {
        var p = Project(id: "p", name: "P")
        p.media = [MediaItem(id: "m", name: "Take", kind: .video, path: "/x.mov", duration: 20)]
        var c = Clip(id: "c", kind: .video, duration: 8)
        c.media = "m"
        if !keys.isEmpty { c.props["timeRemap"] = Prop(0, keys: keys, expression: expression) }
        p.comps[0].clips = [c]
        return p
    }

    /// A clip with a time remap shows the same footage at another speed.
    @Test func speedWithTimeRemap() throws {
        for (speed, eased) in [(2.0, false), (0.5, false), (4, true)] {
            var p = video([Keyframe(0, 0), Keyframe(5, 2), Keyframe(8, 8)])
            if eased { p.comps[0].clips[0].props["timeRemap"]?.easyEase(1) }
            let a = try #require(p.mainComp.clip("c"))
            Timeline.setSpeed("c", speed, comp: "main", in: &p)
            let b = try #require(p.mainComp.clip("c"))
            #expect(near(b.duration, 8 / speed))
            for x in stride(from: 0.0, through: 1, by: 0.05) { #expect(near(b.sourceTime(at: b.duration * x), a.sourceTime(at: 8 * x), 0.01), "\(speed)× at \(x): \(b.sourceTime(at: b.duration * x)), not \(a.sourceTime(at: 8 * x))") }
        }
    }

    /// What shows and what is heard follow the expression of a time remap, like its value in the inspector.
    @Test func timeRemapByExpression() throws {
        let p = video([Keyframe(0, 0), Keyframe(2, 2)], expression: "loopOut('cycle')"), c = try #require(p.mainComp.clip("c")), e = Evaluator(project: p, comp: p.mainComp)
        for t in [0.5, 1.9, 3, 5, 7.25] {
            #expect(near(e.value(c, "timeRemap", at: t).number, t.truncatingRemainder(dividingBy: 2)))
            #expect(near(e.sourceTime(c, at: t), t.truncatingRemainder(dividingBy: 2)), "at \(t)")
        }
        // Without one it is what the clip says.
        let q = video(), d = try #require(q.mainComp.clip("c"))
        #expect(Evaluator(project: q, comp: q.mainComp).sourceTime(d, at: 3) == d.sourceTime(at: 3))
        // One without keyframes changes what would play anyway, and leaves that alone when it doesn't work.
        var x = d
        x.sourceIn = 4
        for (code, want) in [("value + 0.5", 7.5), ("oops(", 7)] {
            x.props["timeRemap"] = Prop(0, expression: code)
            #expect(near(Evaluator(project: q, comp: q.mainComp).sourceTime(x, at: 3), want), "\(code)")
        }
    }

    /// Reverse shows the same part of the source the other way round, also when a cut has left keyframes beyond the ends of the clip.
    @Test func backwardsWithATimeRemap() throws {
        for (start, end) in [(0.0, 8.0), (1, 6), (3, 4.5)] {
            let p = video([Keyframe(0, 0), Keyframe(2, 5, out: .hold), Keyframe(4, 5), Keyframe(8, 1)]), was = Timeline.trimmed(try #require(p.mainComp.clip("c")), start: start, end: end)
            var c = was
            c.reverse()
            // (Not right on the hold's end, where it jumps.)
            for t in stride(from: 0.03, to: c.duration, by: 0.1) { #expect(near(c.sourceTime(at: t), was.sourceTime(at: c.duration - t), 0.01), "\(start)–\(end) at \(t): \(c.sourceTime(at: t)), not \(was.sourceTime(at: c.duration - t))") }
            c.reverse()
            #expect(!c.reversed && near(c.sourceTime(at: 0.7), was.sourceTime(at: 0.7)))
        }
        // Without one it is a switch, and a loop still runs through its keyframes.
        var d = try #require(video().mainComp.clip("c"))
        d.reverse()
        #expect(d.reversed && d.sourceTime(at: 0) == 8)
        let q = video([Keyframe(0, 0), Keyframe(2, 2)], expression: "loopOut('cycle')")
        var l = try #require(q.mainComp.clip("c"))
        l.reverse()
        for t in [0.5, 2.5, 6.5] { #expect(near(Evaluator(project: q, comp: q.mainComp).sourceTime(l, at: t), 1.5), "at \(t)") }
    }

    /// Backwards, a clip shows the same pictures the other way round: the last one it showed comes first, its first one last, and never one
    /// from beyond.
    @Test func picturesBackwards() throws {
        for fps in [24.0, 29.97, 30, 60] {
            for (speed, first, count) in [(1.0, 30, 12), (1, 0, 7), (2, 10, 5)] {
                var p = video()
                p.comps[0].fps = fps
                let r = p.comps[0].rate, e = Evaluator(project: p, comp: p.mainComp)
                var c = p.comps[0].clips[0]
                c.start = r.time(ofFrame: 11); c.sourceIn = r.time(ofFrame: first); c.duration = r.time(ofFrame: count); c.speed = speed
                func shown() -> [Int] { (0..<count).map { Int((e.pictureTime(c, at: r.time(ofFrame: 11 + $0) - c.start) * r.value + 0.01).rounded(.down)) } }
                let there = shown()
                #expect(there == (0..<count).map { first + Int(Double($0) * speed) }, "\(fps) fps, \(speed)×")
                c.reverse()
                #expect(shown() == there.reversed(), "\(fps) fps, \(speed)×, backwards: \(shown())")
                // The same with a time remap that runs down.
                c.reversed = false
                c.props["timeRemap"] = Prop(0, keys: [Keyframe(0, .number(r.time(ofFrame: first + count))), Keyframe(c.duration, .number(r.time(ofFrame: first)))])
                #expect(shown() == (0..<count).map { first + count - 1 - $0 }, "\(fps) fps, time remap: \(shown())")
            }
        }
        // A curve that jumps shows each picture up to the jump and goes on with the first one after it: a loop, forwards and backwards.
        for (keys, want) in [([1, 1.1], [30, 31, 32]), ([1.1, 1], [32, 31, 30])] {
            var p = video([Keyframe(0, .number(keys[0])), Keyframe(0.1, .number(keys[1]))], expression: "loopOut('cycle')")
            p.comps[0].fps = 30
            let e = Evaluator(project: p, comp: p.comps[0]), r = FrameRate(30)
            #expect((0..<12).map { r.frame(at: e.pictureTime(p.comps[0].clips[0], at: r.time(ofFrame: $0))) } == (0..<4).flatMap { _ in want })
        }
        for (first, second) in [(2.0, 5.0), (5, 2)] {
            let p = video([Keyframe(0, .number(first), out: .hold), Keyframe(1, .number(second), out: .hold)]), e = Evaluator(project: p, comp: p.mainComp), r = p.mainComp.rate, n = r.nearestFrame(1)
            #expect([n - 2, n - 1, n, n + 1].map { e.pictureTime(p.mainComp.clips[0], at: r.time(ofFrame: $0)) } == [first, first, second, second])
        }
        // What stands still is no way back.
        let p = video([Keyframe(0, 3), Keyframe(8, 3)]), e = Evaluator(project: p, comp: p.mainComp)
        #expect(e.pictureTime(p.mainComp.clips[0], at: 2) == 3)
    }

    /// A still is the clip as it was at that moment, whatever moved it, for as long as it lasts.
    @Test func stills() throws {
        var p = video([Keyframe(0, 0), Keyframe(8, 4)]), c = p.comps[0].clips[0]
        var way = Prop(.point(.zero), keys: [Keyframe(0, .point(.zero), pathOut: Vec2(0, -300)), Keyframe(4, .point(Vec2(400, 0)), pathIn: Vec2(-50, 200))])
        way.setCurve(0, Easing.named("snappy")!, path: true)
        c.props["position"] = way
        c.props["rotation"] = Prop(0, expression: "wiggle(3, 40) + time")
        c.props["opacity"] = 70
        c.masks = [Mask(id: "k", props: ["feather": Prop(0, keys: [Keyframe(0, 0), Keyframe(4, 100)]), "expansion": Prop(3, expression: "value + time")])]
        p.comps[0].clips = [c]
        let e = Evaluator(project: p, comp: p.mainComp), t = 1.7, s = e.still(c, at: t), look = e.values(c, at: t), soft = e.values(c.masks[0], clip: c, at: t)
        #expect(s.props.values.allSatisfy { $0.expression == nil } && s.masks[0].props.values.allSatisfy { $0.keys.isEmpty && $0.expression == nil } && s.props["opacity"] == 70)
        for x in [0, 0.5, 7.9] {
            let now = e.values(s, at: x), n = e.values(s.masks[0], clip: s, at: x)
            #expect(now.point("position") == look.point("position") && now["rotation"] == look["rotation"] && n["feather"] == soft["feather"] && n["expansion"] == soft["expansion"], "\(x)")
            #expect(near(e.sourceTime(s, at: x), 0.85))
        }
        // At the very end of the clip its last picture is meant.
        #expect(near(e.still(c, at: 8).sourceTime(at: 0), 4, 0.02) && e.still(c, at: 8).sourceTime(at: 0) < 4)
    }

    // MARK: Copies

    /// The parts of a cut clip move by the same random numbers. So do their copies, by others than the originals.
    @Test func copiesOfPartsGoOn() throws {
        var c = Clip(id: "c1", kind: .solid, duration: 6)
        c.props["rotation"] = Prop(0, expression: "wiggle(2, 90)")
        c.masks = [Mask(id: "k1", props: ["feather": Prop(100, expression: "wiggle(1, 50)")])]
        let (a, rest) = try #require(Timeline.split(c, at: 2, id: "c2")), (b, d) = try #require(Timeline.split(rest, at: 4, id: "c3"))
        let e = Evaluator(project: Project(id: "p", name: "P"), comp: Project(id: "p", name: "P").mainComp)
        func jump(_ x: Clip, _ y: Clip) -> Double {
            max(abs(e.value(x, "rotation", at: x.duration).number - e.value(y, "rotation", at: 0).number), abs(e.values(x.masks[0], clip: x, at: x.duration)["feather"] - e.values(y.masks[0], clip: y, at: 0)["feather"]))
        }
        #expect(jump(a, b) < 1e-6 && jump(b, d) < 1e-6)
        // All of them, the last two, in any order; masks have new ids as well.
        for list in [[a, b, d], [d, b, a], [b, d], [d, b]] {
            var seeds: [ID: ID] = [:]
            for k in list { seeds[k.id] = "n\(k.id)" }
            let new = list.enumerated().map { i, k in var n = k; n.id = seeds[k.id]!; n.masks[0].id = "m\(i)"; n.reseed(&seeds); return n }.sorted { $0.start < $1.start }
            for (x, y) in zip(new, new.dropFirst()) { #expect(jump(x, y) < 1e-6, "\(list.map(\.id))") }
            for (k, n) in zip(list.sorted { $0.start < $1.start }, new) { #expect(abs(e.value(k, "rotation", at: 0.3).number - e.value(n, "rotation", at: 0.3).number) > 0.5) }
        }
    }

    // MARK: Numbers out of this world

    @Test func hugeAndMissingNumbers() {
        let r = FrameRate(30)
        for s in ["infinity", "-infinity", "inf", "nan", "NaN", "1e300", "1e300s", "inf%", "nan:10", "1:inf", "1e9:00", "infinitys", "-1e12", "nanms"] { #expect(TimeText.read(.string(s), rate: r, length: 10) == nil, "\(s) is no time") }
        for d in [Double.infinity, -.infinity, .nan, 1e300, -1e300, 1e12] { #expect(TimeText.read(.number(d), rate: r, length: 10) == nil) }
        #expect(TimeText.read("50%", rate: r, length: .infinity) == nil && TimeText.read("end", rate: r, length: .nan) == nil)
        #expect(TimeText.read("23:59:59", rate: r, length: 10) == 86399 && TimeText.read("-3", rate: r, length: 10) == -3)
        for d in [Double.infinity, -.infinity, .nan, 1e300, -1e300, 1e19] {
            _ = r.nearestFrame(d); _ = r.frame(at: d); _ = TimeText.clock(d); _ = TimeText.timecode(d, r); _ = d.short; _ = d.tidy
            _ = FrameRate(d); _ = RGBA(d, d, d, d).hex; _ = Value.number(d).text
            let mode = ParamSpec.choice("m", "Mode", "soft", [("soft", "Soft"), ("hard", "Hard")])
            _ = mode.coerce(.number(d))
            let v = ParamSpec.number("n", "N", 1, 0...10).coerce(.number(d))
            #expect((0...10).contains(v?.number ?? -1))
            // A keyframe there doesn't bring anything down either.
            let p = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, .number(d))])
            #expect((0...10).contains(ask(p, .number("n", "N", 1, 0...10), at: 0.5).number))
            _ = p.keyed(at: d, path: false); _ = p.speed(at: d, path: false)
        }
        #expect(ParamSpec.choice("m", "Mode", "soft", [("soft", "Soft"), ("hard", "Hard")]).coerce(1) == "hard")
        var c = Comp(id: "main", name: "Main")
        let k = Timeline.place(Clip(id: "c", kind: .solid, start: .infinity, duration: .infinity), .append, in: &c)
        #expect(k.start.isFinite && k.duration.isFinite)
    }

    // MARK: Files

    /// One keyframe that can't be read costs that keyframe, not everything the clip has.
    @Test func oneBadKeyframe() throws {
        func clip(_ props: String) throws -> Clip { try JSON.parse(#"{"id": "c", "kind": "text", "start": 0, "duration": 4, "props": \#(props)}"#).decode(Clip.self) }
        let c = try clip(#"{"text": "Hi", "opacity": {"value": 100, "keys": [{"t": 0, "v": 0, "out": "bezier", "outEase": [0, 33]}, {"t": 1, "v": 100}, {"t": "x"}, {"t": 2, "v": 50, "in": "bezier", "inEase": "soft"}]}, "size": {"nonsense": true}, "rotation": 12}"#)
        #expect(c.prop("text").value == "Hi" && c.prop("rotation").value == 12)
        #expect(c.props["opacity"]?.keys.map(\.t) == [0, 1, 2])
        // [0, 33] is what someone writes who has one ease in mind.
        #expect(c.props["opacity"]?.keys.first?.outEase == [Ease(speed: 0, influence: 33)])
        #expect(c.props["size"] == nil)
        // Effects and masks keep the rest too.
        let e = try JSON.parse(#"{"id": "e", "type": "blur", "params": {"radius": 20, "angle": {"keys": 7}}}"#).decode(Effect.self), m = try JSON.parse(#"{"id": "m", "props": {"feather": 30, "center": {"keys": "x"}}}"#).decode(Mask.self)
        #expect(e.params["radius"]?.value == 20 && m.props["feather"]?.value == 30)
    }

    /// Text stays text, also when it looks like a color.
    @Test func textThatLooksLikeAColor() throws {
        for s in ["#ff00aa", "#FF00AA", "#12345678", "#FFFFFF", "#hello", "true", "12", "", "#1"] {
            var c = Clip(id: "c", kind: .text)
            c.props["text"] = Prop(.text(s))
            let v = try again(c).prop("text").value
            #expect(v == .text(s), "“\(s)” became \(v)")
            c.props["text"] = Prop(.text(s), keys: [Keyframe(0, .text(s), out: .hold), Keyframe(1, "x")])
            #expect(try again(c).prop("text").keys[0].v == .text(s))
        }
        // Colors stay what they are, and short.
        #expect(JSON.from(Value.color(RGBA(hex: 0xFF00AA))).string() == "\"#FF00AA\"")
        #expect(try again(Value.color(RGBA(hex: 0xFF00AA))) == .color(RGBA(hex: 0xFF00AA)))
    }
}
