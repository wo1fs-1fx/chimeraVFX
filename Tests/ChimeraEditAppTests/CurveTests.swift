import AppKit
@testable import ChimeraEditApp
import EditCore
import Testing

/// The curve editor's graph, worked with a mouse, in a window that nobody sees.
@MainActor @Suite(.serialized) struct CurveTests {
    /// One clip of six seconds with keyframes for one property, and its graph: 100 points for each second.
    @MainActor private final class Desk {
        let m: AppModel, state: CurveState, graph: CurveGraph, window: NSWindow, ref: PropRef

        init(_ keys: [Keyframe], for id: String = "opacity", eases: [String] = [], split: Bool = false, locked: Bool = false) throws {
            var p = Prop(keys[0].v, keys: keys)
            for (i, e) in eases.enumerated() { p.setCurve(i, try #require(Easing.named(e)), path: id == "position" && !split) }
            p.split = split
            m = try ModelBench.open { x in x.mainComp.clips = [.plain("c", 1, 7) { $0.props[id] = p; $0.locked = locked }] }
            ref = PropRef("c", id)
            m.select("c")
            m.panels.showCurves = true
            m.panels.curvesSpeed = false
            m.timeline.perSecond = 100
            m.timeline.left = 0
            state = CurveState(m)
            state.normalized = true
            graph = CurveGraph(m, state)
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 260), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = graph
            graph.layoutSubtreeIfNeeded()
            graph.refresh()
        }
        func close() { window.contentView = nil; window.close() }

        var prop: Prop { m.clip?.props[ref.id] ?? Prop(0) }
        var line: CurveGraph.Line { graph.lines.last! }
        /// Where a keyframe is, one of its handles, and the middle of the way to the next one.
        func spot(_ i: Int, _ n: Int = 0) -> CGPoint { graph.spots(line, i)[n].at }
        func knob(_ i: Int, into: Bool) throws -> CGPoint { try #require(graph.knobs.first { $0.key == i && $0.into == into }).at }
        func middle(_ i: Int) -> CGPoint { let k = line.track.prop.keys, t = (k[i].t + k[i + 1].t) / 2; return graph.point(line, t, line.track.height(t, line.dim, speed: graph.speed)) }
        /// What shows over the whole clip.
        var shown: [Double] { (0...120).map { m.value(ref, at: Double($0) / 20).components?.reduce(0) { $0 * 3 + $1 } ?? 0 } }

        func send(_ kind: NSEvent.EventType, _ p: CGPoint, _ f: NSEvent.ModifierFlags = [], _ clicks: Int = 1) throws {
            let e = try #require(NSEvent.mouseEvent(with: kind, location: graph.convert(p, to: nil), modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            switch kind {
            case .leftMouseDown: graph.mouseDown(with: e)
            case .leftMouseDragged: graph.mouseDragged(with: e)
            default: graph.mouseUp(with: e)
            }
            graph.refresh()
        }
        func click(_ p: CGPoint, _ f: NSEvent.ModifierFlags = [], times: Int = 1) throws {
            for n in 1...times { try send(.leftMouseDown, p, f, n); try send(.leftMouseUp, p, f, n) }
        }
        func drag(_ a: CGPoint, by x: Double, _ y: Double, _ f: NSEvent.ModifierFlags = [], letGo: Bool = true) throws {
            try send(.leftMouseDown, a, f, 1)
            for n in 1...8 { try send(.leftMouseDragged, CGPoint(x: a.x + x * Double(n) / 8, y: a.y + y * Double(n) / 8), f, 1) }
            if letGo { try send(.leftMouseUp, CGPoint(x: a.x + x, y: a.y + y), f, 1) }
        }
    }
    private static let hill = [Keyframe(0, 0), Keyframe(2, 100), Keyframe(5, 20)]

    /// Another setting goes far up by an expression: that doesn't press this curve flat. With "Normalize" each of them fills the height.
    @Test func expressionsHaveTheirOwnHeight() async throws {
        let d = try Desk(Self.hill), r = PropRef("c", "rotation")
        defer { d.close() }
        // (Out of sight the scale doesn't glide.)
        d.graph.isHidden = true
        func high(_ p: PropRef) throws -> Double { let l = try #require(d.graph.lines.first { $0.ref == p }); return abs(l.up(100) - l.up(0)) / (d.graph.space.hi - d.graph.space.lo) }
        let before = try high(d.ref)
        d.m.setExpression(r, "time * 1000")
        d.graph.refresh()
        // It is worked out on the side.
        for _ in 0..<300 where try high(r) > 0.03 { try await Task.sleep(for: .milliseconds(10)) }
        let turning = try high(r), beside = try high(d.ref)
        #expect(turning < 0.03 && beside > before * 0.9)
        d.m.setExpression(r, "")
        d.graph.refresh()
        #expect(abs(try high(d.ref) - before) < 0.01)
    }

    /// A move that takes ten minutes, seen from close by: only what shows is drawn, and that is the curve. (With all of it, each picture took ten
    /// seconds while its value lay behind its speed.)
    @Test func onlyWhatShowsIsDrawn() throws {
        for e in ["linear", "easyEase", "whip", "overshoot", "bounce", "steps", "hold"] {
            let d = try Desk([Keyframe(0, 0), Keyframe(600, 100), Keyframe(1200, 20)], eases: [e, e]), g = d.graph
            defer { d.close() }
            g.setScale(-0.5, 1.5)
            for middle in [0.01, 170, 299, 599.99, 900] {
                d.m.timeline.perSecond = d.m.zooms.upperBound
                d.m.timeline.left = d.line.start + middle - 0.2
                g.refresh()
                for speed in [false, true] {
                    let p = g.paths(d.line, speed: speed), all = p.moving.boundingBox
                    #expect(all.minX >= -31 && all.maxX <= g.bounds.width + 31 && all.width > 400, "\(e) at \(middle): \(all)")
                    #expect(p.rest.isEmpty || p.rest.boundingBox.width < g.bounds.width + 62)
                    guard !speed, e != "hold", e != "steps" else { continue }
                    let end = p.moving.currentPoint, t = g.space.time(end.x) - d.line.start
                    #expect(abs(end.y - g.point(d.line, t, d.line.track.height(t, 0, speed: false)).y) < 0.01, "\(e) at \(middle): \(end)")
                }
            }
        }
    }

    /// Somebody works on an effect of their own while its curve shows, and takes the setting out or makes a number of a place.
    @Test func anEffectThatIsBeingMade() throws {
        func make(_ params: [ParamSpec]) { EffectRegistry.shared.register([EffectDef("test.made", "Made", .blur, about: "", params: params)]) }
        defer { EffectRegistry.shared.retire("test.made") }
        let r = PropRef("c", "middle", .effect("e")), keys = [Keyframe(0, .point(.zero)), Keyframe(2, .point(Vec2(50, 90)))]
        for new in [[], [ParamSpec.number("middle", "Middle", 0, 0...100)], [.color("middle", "Middle", "#FF0000")]] {
            make([.spot("middle", "Middle")])
            let m = try ModelBench.open { x in x.mainComp.clips = [.plain("c", 0, 4) { $0.effects = [Effect(id: "e", type: "test.made", params: ["middle": Prop(.point(.zero), keys: keys)])] }] }, state = CurveState(m)
            m.select("c")
            m.timeline.curves = [r]
            #expect(state.readRows().flatMap(\.rows).map(\.marks) == [["X", "Y"]])
            make(new)
            for q in state.readRows().flatMap(\.rows) { #expect(q.marks.count <= q.values.count, "\(new.map(\.kind))") }
        }
    }

    /// The graph shows what is rendered: values and speeds, whatever the curve.
    @Test func graphsTellTheTruth() throws {
        for e in ["linear", "easyEase", "whip", "overshoot", "bounce", "elastic", "spring", "steps", "hold"] {
            for (id, keys) in [("opacity", CurveTests.hill), ("position", [Keyframe(0, .point(Vec2(0, 0))), Keyframe(2, .point(Vec2(300, 400))), Keyframe(5, .point(Vec2(0, 0)))])] {
                let d = try Desk(keys, for: id, eases: [e, e])
                defer { d.close() }
                let path = id == "position", h = 1e-4
                func way(_ a: Double, _ b: Double) -> Double {
                    let x = d.m.value(d.ref, at: a), y = d.m.value(d.ref, at: b)
                    return (path ? (y.point - x.point).length : y.number - x.number) / (b - a)
                }
                for t in stride(from: 0.113, to: 4.9, by: 0.137) {
                    let v = d.m.value(d.ref, at: t)
                    for l in d.graph.lines {
                        // (The graph shows how far a curve overshoots. Opacity itself ends at 0 and 100 %.)
                        let at = l.track.height(t, l.dim, speed: false)
                        #expect(abs((path ? at : at.clamped(0, 100)) - (v.components?[l.dim] ?? 0)) < 1e-4, "\(id) \(e) at \(t)")
                    }
                    // Where it jumps, bounces off or has come to its limit there is no speed to compare. Nor does a distance tell the way back.
                    let before = way(t - h, t), after = way(t, t + h), fast = d.line.track.height(t, 0, speed: true)
                    if abs(before - after) < 1, path || (0.1...99.9).contains(v.number) { #expect(abs((path ? abs(fast) : fast) - after) < 2, "speed of \(id) \(e) at \(t)") }
                }
            }
        }
    }

    @Test func draggingKeyframes() throws {
        let d = try Desk(CurveTests.hill, eases: ["snappy", "easyEase"])
        defer { d.close() }
        let was = d.prop, shown = d.shown
        // Half a second later, straight sideways: the ways before and after keep their shapes.
        try d.drag(d.spot(1), by: 50, 6, .shift)
        #expect(d.prop.keys.map(\.t) == [0, 2.5, 5] && d.prop.keys[1].v == .number(100))
        #expect(abs(d.prop.keyed(at: 1.25, path: false).number - was.keyed(at: 1, path: false).number) < 0.01)
        #expect(d.m.keys == [KeyRef(d.ref, 2.5)])
        d.m.undo()
        #expect(d.prop == was && d.shown == shown)
        d.graph.refresh()
        // Down: a round number comes out, of halves here.
        try d.drag(d.spot(1), by: 1, 60)
        let v = d.prop.keys[1].v.number
        #expect(d.prop.keys[1].t == 2 && v < 90 && v * 2 == (v * 2).rounded())
        d.m.undo()
        d.graph.refresh()
        // Escape puts everything back, and there is nothing to undo.
        try d.drag(d.spot(1), by: 40, 30, letGo: false)
        #expect(d.prop != was)
        d.graph.giveUp()
        #expect(d.prop == was && d.m.done.isEmpty)
        // Onto the next one, that one is replaced. With Option it is a copy that lands.
        try d.drag(d.spot(1), by: 300, 0, .shift)
        #expect(d.prop.keys.map(\.t) == [0, 5] && d.prop.keys[1].v == .number(100))
        d.m.undo()
        d.graph.refresh()
        try d.drag(d.spot(1), by: 100, 0, [.option, .shift])
        #expect(d.prop.keys.map(\.t) == [0, 2, 3, 5])
    }

    /// Keyframes stick to what they stick to in the lanes, also to the cuts of other clips. Going down they keep their time, and with Command
    /// they go where the hand goes.
    @Test func sticksLikeTheLanes() throws {
        let d = try Desk(CurveTests.hill)
        defer { d.close() }
        d.m.editComp("Add") { $0.clips.append(.plain("o", 4, 6, lane: -1)) }
        d.graph.refresh()
        try d.drag(d.spot(1), by: 95, 0)
        #expect(d.prop.keys.map(\.t) == [0, 3, 5])
        d.m.undo()
        d.graph.refresh()
        try d.drag(d.spot(1), by: 95, 0, .command)
        #expect(d.prop.keys[1].t != 3 && abs(d.prop.keys[1].t - 2.95) < 0.02)
        d.m.undo()
        d.graph.refresh()
        try d.drag(d.spot(1), by: 6, 60)
        #expect(d.prop.keys[1].t == 2 && d.prop.keys[1].v.number < 90)
    }

    @Test func handles() throws {
        let d = try Desk(CurveTests.hill, eases: ["easyEase", "easyEase"])
        defer { d.close() }
        try d.click(d.spot(1))
        #expect(d.graph.knobs.filter { !$0.quiet }.count == 2)
        // Farther out: more influence. The other side keeps its own.
        try d.drag(try d.knob(1, into: false), by: 60, 0)
        #expect(abs(d.prop.keys[1].outEase[0].influence - 53.3) < 1 && d.prop.keys[1].outEase[0].speed == 0 && abs(d.prop.keys[1].intoEase[0].influence - 33.3) < 0.1)
        // Down: speed, and both sides have the same.
        try d.drag(try d.knob(1, into: false), by: 0, 40)
        let k = d.prop.keys[1]
        #expect(k.outEase[0].speed < -5 && abs(k.outEase[0].speed - k.intoEase[0].speed) < 1e-6)
        // With Option only the one that is held.
        try d.drag(try d.knob(1, into: true), by: 0, 40, .option)
        #expect(d.prop.keys[1].outEase == k.outEase && d.prop.keys[1].intoEase[0].speed > 5)
        // Shift lets only the influence change. A double-click makes it an easy ease again.
        let s = d.prop.keys[1].intoEase[0]
        try d.drag(try d.knob(1, into: true), by: -30, 25, .shift)
        #expect(abs(d.prop.keys[1].intoEase[0].speed) < 1e-6 || abs(d.prop.keys[1].intoEase[0].speed - s.speed) < 1e-6)
        try d.click(try d.knob(1, into: true), times: 2)
        #expect(d.prop.keys[1].intoEase == [Ease.easy])
        for _ in 0..<5 { d.m.undo() }
        #expect(d.m.done.isEmpty)
    }

    /// X slides and Y stays: at the end their handles lie in the same place. It is the one of what moves that is held, in both graphs.
    @Test(arguments: [false, true]) func handlesInOnePlace(_ speed: Bool) throws {
        let d = try Desk([Keyframe(0, .point(Vec2(-1300, 0))), Keyframe(2, .point(.zero))], for: "position", eases: ["easyEase"], split: true)
        defer { d.close() }
        d.m.panels.curvesSpeed = speed
        d.graph.refresh()
        // The keyframe itself, and then the handle while both are selected.
        try d.click(d.spot(1))
        #expect(d.graph.knobs.map(\.line.dim) == [0])
        d.m.keys = [KeyRef(d.ref, 2)]
        d.state.parts = [:]
        d.graph.refresh()
        let all = d.graph.knobs
        #expect(all.map(\.line.dim) == [1, 0] && all[0].at == all[1].at)
        try d.drag(all[0].at, by: -20, -30)
        #expect(d.prop.keys[1].intoEase[0].speed != 0 && d.prop.keys[1].intoEase[1] == Ease.easy)
    }

    @Test func selectingAndAdding() throws {
        let d = try Desk(CurveTests.hill, eases: ["easyEase", "smooth"])
        defer { d.close() }
        let shown = d.shown
        // A click on a curve takes the keyframes at both its ends, a click beside it lets go of them.
        try d.click(d.middle(0))
        #expect(d.m.keys == [KeyRef(d.ref, 0), KeyRef(d.ref, 2)] && d.state.moves == [CurveState.Move(prop: d.ref, index: 0)])
        try d.click(CGPoint(x: 780, y: 60))
        #expect(d.m.keys.isEmpty)
        // A frame drawn around some.
        let a = d.spot(1), b = d.spot(2)
        try d.drag(CGPoint(x: a.x - 20, y: a.y - 6), by: b.x - a.x + 40, b.y - a.y + 12)
        #expect(d.m.keys == [KeyRef(d.ref, 2), KeyRef(d.ref, 5)])
        // ⌘A takes all, and a new keyframe on the curve doesn't change it.
        d.graph.chooseAll()
        #expect(d.m.keys.count == 3 && d.m.done.isEmpty)
        try d.click(d.middle(1), .command)
        #expect(d.prop.keys.count == 4 && zip(d.shown, shown).allSatisfy { abs($0 - $1) < 0.05 })
        d.m.undo()
        #expect(d.prop.keys.count == 3 && d.m.done.isEmpty)
    }

    /// Several selected clips show their curves together. What was chosen by hand is all that shows, and of a crowd it is only the one worked on.
    @Test func severalClipsShowTogether() throws {
        let d = try Desk(CurveTests.hill)
        defer { d.close() }
        d.m.editComp("Add") { c in
            for i in 0..<9 { c.clips.append(.plain("k\(i)", 0, 6, lane: i + 1) { $0.props["scale"] = Prop(.point(Vec2(1, 1)), keys: [Keyframe(1, .point(Vec2(1, 1))), Keyframe(2, .point(Vec2(2, 2)))]) }) }
        }
        #expect(d.state.shown == [d.ref])
        d.m.select(["k0", "c", "k1"], lead: "k1")
        #expect(d.state.shown == [PropRef("k1", "scale"), PropRef("k0", "scale"), d.ref])
        d.graph.refresh()
        d.graph.chooseAll()
        #expect(d.m.keys.count == 7)
        d.m.timeline.curves = [d.ref]
        #expect(d.state.shown == [d.ref])
        d.m.timeline.curves = []
        d.m.select(Set((0..<9).map { "k\($0)" }), lead: "k3")
        #expect(d.state.shown == [PropRef("k3", "scale")])
    }

    @Test func stretching() throws {
        let d = try Desk(CurveTests.hill)
        defer { d.close() }
        d.graph.chooseAll()
        d.graph.refresh()
        let b = try #require(d.graph.box), right = try #require(d.graph.boxHandles(b).first { $0.x == 1 && $0.y == 0 }).at
        try d.drag(right, by: -250, 0)
        #expect(d.prop.keys.map(\.t) == [0, 1, 2.5] && d.prop.keys.map(\.v) == [0, 100, 20])
        d.m.undo()
        #expect(d.prop.keys.map(\.t) == [0, 2, 5] && d.m.keys.count == 3)
    }

    /// Everything is dragged by one keyframe. That one goes until its own limit, other properties come along as far as they can, and all keep their shapes.
    @Test func limits() throws {
        let d = try Desk(CurveTests.hill, for: "rotation")
        defer { d.close() }
        d.m.editClip("c", "Fade") { $0.props["opacity"] = Prop(.number(0), keys: [Keyframe(0, 100), Keyframe(3, 40)]) }
        d.graph.refresh()
        d.graph.chooseAll()
        func values(_ id: String) -> [Double] { d.m.clip?.props[id]?.keys.map(\.v.number) ?? [] }
        func are(_ id: String, _ list: [Double]) -> Bool { values(id).count == list.count && zip(values(id), list).allSatisfy { abs($0 - $1) < 1e-6 } }
        func pull(_ id: String, _ i: Int, up y: Double) throws {
            d.graph.refresh()
            let l = try #require(d.graph.lines.last { $0.ref.id == id })
            try d.drag(d.graph.spots(l, i)[0].at, by: 0, -y)
        }
        try pull("rotation", 1, up: 40)
        let by = values("rotation")[1] - 100
        #expect(by > 5 && are("rotation", [by, 100 + by, 20 + by]) && are("opacity", [100, 40]))
        d.m.undo()
        try pull("rotation", 1, up: -30)
        let down = values("opacity")[0] - 100
        #expect(values("rotation")[1] < 95 && down < -5 && are("opacity", [100 + down, 40 + down]))
        d.m.undo()
        // Held by the one that can't go any further, nothing moves, and there is nothing to undo.
        let steps = d.m.done.count
        try pull("opacity", 0, up: 40)
        #expect(d.m.done.count == steps && are("rotation", [0, 100, 20]) && are("opacity", [100, 40]))
        // The arrow keys do the same.
        #expect(d.graph.nudge(1, big: true) && are("rotation", [10, 110, 30]) && are("opacity", [100, 40]))
        #expect(d.graph.nudge(-1, big: true) && are("rotation", [0, 100, 20]) && are("opacity", [90, 30]))
    }

    /// An agent at work while something is dragged: what it does elsewhere slips in, and what it does to the same curve ends the drag. Both stay.
    @Test func agentsDuringADrag() throws {
        let d = try Desk(CurveTests.hill, eases: ["easyEase", "easyEase"])
        defer { d.close() }
        func add(_ id: String, _ t: Double, _ v: Double) { d.m.meanwhile(who: "Robot") { p in p.edit("main") { c in _ = c.clips[0].props[id, default: Prop(0)].setKey(t, .number(v), path: false) }; return ((), "Add Keyframe") } }
        for handle in [false, true] {
            let was = d.prop
            if handle { try d.click(d.spot(1)) }
            let a = handle ? try d.knob(1, into: false) : d.spot(1)
            try d.drag(a, by: 20, 30, letGo: false)
            add("rotation", 1, handle ? 20 : 10)
            try d.send(.leftMouseDragged, CGPoint(x: a.x + 40, y: a.y + 40))
            #expect(d.m.comp.clips[0].props["rotation"]?.keys.count == 1 && d.graph.gesture != nil)
            let before = d.prop
            #expect(before != was)
            add("opacity", handle ? 4.5 : 4, 60)
            try d.send(.leftMouseDragged, CGPoint(x: a.x + 60, y: a.y + 60))
            try d.send(.leftMouseDragged, CGPoint(x: a.x + 80, y: a.y + 60))
            #expect(d.prop.keys.count == before.keys.count + 1 && d.prop.keys[1] == before.keys[1] && d.graph.gesture == nil)
            #expect(d.m.keys.allSatisfy { k in d.prop.keys.contains { $0.t == k.t } })
            try d.send(.leftMouseUp, CGPoint(x: a.x + 80, y: a.y + 60))
            // The next drag is a new one.
            let now = d.spot(0)
            try d.drag(now, by: 0, -20)
            #expect(d.prop.keys[0].v != before.keys[0].v)
            d.m.undo()
            #expect(d.prop.keys[0].v == before.keys[0].v && d.prop.keys.count == before.keys.count + 1)
        }
    }

    /// Nobody changes what is locked, and it says why.
    @Test func locked() throws {
        let d = try Desk(CurveTests.hill, locked: true)
        defer { d.close() }
        try d.drag(d.spot(1), by: 40, 40)
        #expect(d.prop.keys == CurveTests.hill && d.m.keys.isEmpty && d.m.done.isEmpty && d.m.toast?.text.contains("locked") == true)
        #expect(d.state.moves.isEmpty)
    }

    /// Without a selection the eases are for the move under the playhead. Of a position with separate x and y, one can have an ease of its own.
    @Test func easesFindTheirMoves() throws {
        let d = try Desk(CurveTests.hill)
        defer { d.close() }
        for (t, i) in [(0.5, nil), (2.0, 0), (4.0, 1), (6.5, nil)] as [(Double, Int?)] {
            d.m.player.seek(t)
            #expect(d.state.moves.map(\.index) == (i.map { [$0] } ?? []), "at \(t)")
        }
        d.m.player.seek(2)
        d.state.ease(into: true, out: true)
        #expect(d.prop.keys[0].out == .bezier && d.prop.keys[1].into == .bezier && d.prop.keys[1].out == .linear)

        let q = try Desk([Keyframe(0, .point(Vec2(0, 0))), Keyframe(2, .point(Vec2(100, 50)))], for: "position", split: true)
        defer { q.close() }
        q.state.pick([KeyRef(q.ref, 0): [1], KeyRef(q.ref, 2): [1]])
        #expect(q.state.moves.map(\.dims) == [[1]])
        q.m.setEase(try #require(Easing.named("whip")), q.state.moves)
        let at = q.prop.keyed(at: 0.5, path: false).point
        #expect(abs(at.x - 25) < 0.01 && at.y < 5)
    }

    /// An ease is tried out in the viewer from the start of its move, over and over. The project doesn't hear of it.
    @Test func tryingOut() throws {
        let d = try Desk(CurveTests.hill)
        defer { d.close() }
        d.m.player.seek(0.5)
        d.state.pick([KeyRef(d.ref, 2): [0], KeyRef(d.ref, 5): [0]])
        let was = d.m.revision, p = d.m.player
        for e in ["whip", "bounce"] {
            d.state.tryOut(try #require(Easing.named(e)))
            #expect(p.trying && p.peeking == 3 && d.state.trying?.id == e)
        }
        #expect(p.time == 0.5 && d.m.revision == was && d.m.done.isEmpty)
        d.state.tryOut(nil)
        #expect(!p.trying && p.peeking == nil && d.state.trying == nil)
        // Nothing is selected, and the playhead stands before the first move: there is nothing to try it on.
        d.m.keys = []
        d.state.tryOut(try #require(Easing.named("whip")))
        #expect(!p.trying && p.peeking == nil)
    }

    /// VoiceOver finds the curves with their keyframes, and can work with them.
    @Test func canBeHeard() throws {
        let d = try Desk(CurveTests.hill)
        defer { d.close() }
        func parts() throws -> [HeardPart] { try #require(d.graph.accessibilityChildren() as? [HeardPart]) }
        let curve = try #require(try parts().first), keys = curve.inside
        #expect(curve.accessibilityLabel() == "Opacity" && curve.accessibilityValue() as? String == "3 keyframes")
        #expect(keys.map { $0.accessibilityLabel() } == ["0%", "100%", "20%"] && keys.map { $0.accessibilityValue() as? String } == ["at 0:01:00", "at 0:03:00", "at 0:06:00"])
        #expect(keys[2].accessibilityPerformPress() && keys[2].isAccessibilitySelected() && !keys[1].isAccessibilitySelected() && d.m.keys == [KeyRef(d.ref, 5)])
        #expect(keys[2].accessibilityPerformIncrement() && d.prop.keys[2].v == .number(21))
        // It is still the same thing, and lies where it shows.
        #expect(try parts().first?.inside[2] === keys[2])
        let r = keys[2].accessibilityFrame()
        #expect(d.graph.accessibilityHitTest(NSPoint(x: r.midX, y: r.midY)) as? HeardPart === keys[2])
        #expect(keys[1].accessibilityCustomActions()?.first?.handler?() == true && d.prop.keys[1].intoEase == [Ease.easy])
    }
}
