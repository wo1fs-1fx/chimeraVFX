import AppKit
@testable import ChimeraEditApp
import EditCore
import EditRender
import Foundation
import Testing

/// What can be wrong in the timeline without anyone seeing it at once: where lanes, marks and keyframes lie, and what things stick to.
@MainActor @Suite(.serialized) struct TimelineViewTests {
    /// Every lane is found again where it is drawn, those still to come above and below too, and nothing lies over anything else.
    @Test func lanesAreFoundWhereTheyLie() {
        let row = LaneLayout.Row(key: "opacity", refs: [PropRef("a", "opacity")])
        for size in TimelineState.Rows.allCases {
            for lanes in [[0], [0, -1], [3, 2, 1, 0, -1], [2, 1, 0, -1, -2, -3, -4, -5]] {
                for open in [[:], [0: [row]], [lanes[0]: [row, row, row], -1: [row, row]]] {
                    for room in [90, 311, 1400] as [CGFloat] {
                        let l = LaneLayout(lanes: lanes, rows: open, hints: [1], size: size, room: room), all = [lanes[0] + 1] + lanes + [lanes[lanes.count - 1] - 1]
                        func bottom(_ n: Int) -> CGFloat { l.top(n) + l.height(n) + (l.band(n)?.open ?? 0) }
                        for n in all { #expect(l.lane(at: l.top(n) + l.height(n) / 2) == n, "\(size) \(lanes) in \(room): lane \(n)") }
                        for (a, b) in zip(all, all.dropFirst()) { #expect(bottom(a) <= l.top(b), "\(size) \(lanes) in \(room): \(a) lies over \(b)") }
                        #expect(l.top(all[0]) >= 0 && bottom(all[all.count - 1]) <= l.height && l.height >= room)
                    }
                }
            }
        }
    }

    /// Labels never touch, and every longer mark is one of the shorter ones.
    @Test func rulerMarks() {
        for fps in [12, 23.976, 24, 25, 29.97, 30, 50, 59.94, 60, 120] {
            let r = FrameRate(fps)
            for n in 0..<120 {
                let per = 0.5 * pow(1.09, Double(n)), s = RulerScale(r, per: per), px = per / r.value
                #expect(Double(s.label) * px >= 74 || s.label == 14400 * s.base, "\(fps) at \(per): a label every \(s.label)")
                #expect(Double(s.short) * px >= 6 || s.short == s.label)
                #expect(s.label % s.long == 0 && s.long % s.short == 0)
            }
        }
    }

    /// What is in reach is found, whichever edge it is near. A cut or a marker loses to nothing that is further away, and to a beat or a keyframe
    /// only when that is much nearer.
    @Test func sticksToWhatIsMeant() {
        var g = Chance(3)
        for _ in 0..<300 {
            let all = (0..<g.roll(60)).map { SnapTarget(Double(g.roll(300)) / 30, g.one(of: [.clipEdge, .beat, .marker, .keyframe]) ?? .beat, "t\($0)") }
            let edges = (0...g.roll(4)).map { _ in g.roll(-1, 11) }, reach = g.roll(0.01, 0.9)
            func far(_ t: SnapTarget) -> Double { edges.map { abs(t.t - $0) }.min() ?? .infinity }
            var snapper = Snapper(all)
            let hit = snapper.snap(edges, reach), clear = all.filter { $0.kind < .beat && far($0) <= reach }.map(far).min()
            guard let hit else { #expect(clear == nil); continue }
            #expect(abs(far(hit.target) - abs(hit.shift)) < 1e-9 && abs(hit.shift) <= reach)
            if let clear { #expect(abs(hit.shift) + (hit.target.kind < .beat ? 0 : reach * 0.35) <= clear + 1e-6) }
        }
        // A cut 5 points away, and beats every 2 points: the cut. With beats every 20 points: the beat next to it.
        let cut = SnapTarget(10.05, .clipEdge, "cut"), dense = (0..<1000).map { SnapTarget(Double($0) * 0.02, .beat, "") }, few = (0..<100).map { SnapTarget(Double($0) * 0.2, .beat, "") }
        var a = Snapper(dense + [cut]), b = Snapper(few + [cut])
        #expect(a.snap([10.0], 0.08)?.target == cut)
        #expect(b.snap([10.01], 0.08)?.target.kind == .beat)
        // Where beats are too close together there are still the bars, as in the ruler.
        var bars = Snapper((0..<1000).map { SnapTarget(Double($0) * 0.02, $0 % 8 == 0 ? .bar : .beat, "") })
        let bar = bars.snap([10.03], 0.08)?.target
        #expect(bar?.kind == .bar && abs((bar?.t ?? 0) - 10.08) < 1e-9)
        // A beat right beside a cut: the cut, wherever one points.
        var c = Snapper([SnapTarget(10, .clipEdge, "cut"), SnapTarget(10.02, .beat, "beat")])
        #expect([9.95, 10.0, 10.02, 10.06].allSatisfy { c.snap([$0], 0.08)?.target.kind == .clipEdge })
    }

    /// It lets go later than it catches, and doesn't jump between two that are close.
    @Test func holdsOn() {
        var one = Snapper([SnapTarget(10, .clipEdge, "cut")])
        #expect([9.9, 9.93, 10.07, 10.1, 10.11, 10.09].map { one.snap([$0], 0.08) != nil } == [false, true, true, true, false, false])
        var two = Snapper([SnapTarget(10, .clipEdge, "a"), SnapTarget(10.06, .clipEdge, "b")])
        #expect([10.0, 10.034, 10.04, 10.034, 10.02].map { two.snap([$0], 0.08)?.target.label } == ["a", "a", "b", "b", "a"])
    }

    /// Three clips on lanes of their own, with keyframes on whole frames, and some of those picked.
    private func animated(_ g: inout Chance) throws -> (m: AppModel, picked: Set<KeyRef>) {
        var clips: [Clip] = [], picked: Set<KeyRef> = []
        for n in 0..<3 {
            var k = Clip.plain("c\(n)", Double(n), Double(n) + 8, lane: n + 1)
            for id in ["opacity", "rotation"] {
                let frames = Set((0...g.roll(14)).map { _ in g.roll(241) }).sorted()
                k.props[id] = Prop(0, keys: frames.map { Keyframe(Double($0) / 30, .number(Double($0))) })
                for f in frames where g.roll(3) == 0 { picked.insert(KeyRef(PropRef(k.id, id), Double(f) / 30)) }
            }
            clips.append(k)
        }
        let m = try ModelBench.open { $0.mainComp.clips = clips }
        m.keys = picked
        return (m, picked)
    }
    private func frame(_ t: Double) -> Int { Int((t * 30).rounded()) }
    /// Every keyframe there is, by property: at which frame, and which it was (its value tells).
    private func all(_ m: AppModel) -> [PropRef: [Int: Int]] {
        var out: [PropRef: [Int: Int]] = [:]
        for k in m.comp.clips {
            for (id, p) in k.props {
                let at = Dictionary(p.keys.map { (frame($0.t), Int($0.v.number)) }, uniquingKeysWith: { a, _ in a })
                #expect(at.count == p.keys.count, "two keyframes on one frame")
                out[PropRef(k.id, id)] = at
            }
        }
        return out
    }

    /// Dragged keyframes keep their distances. Those in their way are replaced, all others stay.
    @Test func draggedKeyframes() throws {
        for seed in 0..<30 {
            var g = Chance(seed)
            let (m, picked) = try animated(&g), was = all(m), by = g.roll(101) - 50
            guard !picked.isEmpty else { continue }
            var due = was
            for r in was.keys {
                let mine = Set(picked.filter { $0.prop == r }.map { frame($0.t) }), moved = was[r]!.filter { mine.contains($0.key) }
                due[r] = was[r]!.filter { !mine.contains($0.key) }.merging(moved.map { ($0.key + by, $0.value) }) { $1 }
            }
            // A drag goes over many places on its way; only where it ends counts.
            for step in [by / 3, by * 2, by] { m.moveKeys(by: Double(step) / 30, from: picked, gesture: "drag") }
            m.endGesture()
            #expect(all(m) == due, "seed \(seed), by \(by)")
            #expect(m.keys.count == picked.count)
            if by != 0 { m.undo() }
            #expect(all(m) == was)
        }
    }

    /// Stretched keyframes land on frames of their own, inside their clip and in their order.
    @Test func stretchedKeyframes() throws {
        for seed in 0..<30 {
            var g = Chance(100 + seed)
            let (m, picked) = try animated(&g), was = all(m), k = g.roll(0.05, 2.5)
            // The last one is dragged while the first stays, or the other way round.
            let times = picked.map { (m.comp.clip($0.prop.clip)?.start ?? 0) + $0.t }
            guard let anchor = seed % 2 == 0 ? times.min() : times.max() else { continue }
            m.stretchKeys(from: picked, around: anchor, by: k, gesture: "drag")
            for r in was.keys {
                let mine = Set(picked.filter { $0.prop == r }.map { frame($0.t) }), start = m.comp.clip(r.clip)?.start ?? 0
                let now = all(m)[r] ?? [:], moved = now.filter { mine.contains($0.value) }
                // (Its value is the frame a keyframe came from.)
                for (at, from) in moved {
                    let to = frame(anchor - start) + Int((Double(from - frame(anchor - start)) * k).rounded())
                    #expect(abs(at - min(max(to, 0), 240)) <= 1, "seed \(seed): \(from) went to \(at), not \(to)")
                }
                let order = moved.sorted { $0.key < $1.key }.map(\.value)
                #expect(order == order.sorted(), "seed \(seed): out of order")
                #expect(moved.isEmpty == mine.isEmpty)
                for (at, from) in was[r]! where !mine.contains(from) { #expect(now[at] == from || moved[at] != nil, "seed \(seed): \(from) is gone") }
            }
            m.stretchKeys(from: picked, around: anchor, by: 1, gesture: "drag")
            m.endGesture()
            #expect(all(m) == was, "seed \(seed): back at the start, but not as it was")
        }
    }

    /// Empty lanes go, and the others move in with their names and switches: nothing else changes, and nothing lies on lane 0 that didn't before.
    @Test func removedLanes() throws {
        for seed in 0..<60 {
            var g = Chance(200 + seed)
            let used = Set((0...g.roll(5)).map { _ in g.roll(15) - 6 })
            let m = try ModelBench.open { p in
                p.mainComp.magnetic = false
                p.mainComp.clips = used.map { Clip.plain("c\($0)", 1, 3, lane: $0) }
                for l in -8...10 where g.roll(2) == 0 { p.mainComp.lanes[l] = Lane(name: "\(l)", hidden: g.roll(2) == 0) }
            }
            let was = m.comp, empty = m.emptyLanes, out = g.roll(2) == 0 ? empty : empty.filter { _ in g.roll(2) == 0 }
            #expect(empty == Set(min(0, used.min() ?? 0)...max(0, used.max() ?? 0)).subtracting(used).subtracting([0]))
            // Not one with clips on it, whoever asks.
            m.removeLanes(out.union(used).union([0]))
            #expect(m.emptyLanes.count == empty.count - out.count, "seed \(seed)")
            let order = was.clips.sorted { $0.lane < $1.lane }.map(\.id)
            #expect(m.comp.clips.sorted { $0.lane < $1.lane }.map(\.id) == order && Set(m.comp.clips.map(\.lane)).count == used.count)
            for k in was.clips {
                let now = m.comp.clip(k.id)?.lane ?? 99
                #expect(now.signum() == k.lane.signum() && m.comp.lane(now) == was.lane(k.lane), "seed \(seed): \(k.lane) went to \(now)")
            }
            if !out.isEmpty { m.undo() }
            #expect(m.comp == was)
        }
    }

    /// A moment comes into view: a near one by scrolling just enough, a far one in the middle, and nothing empty shows that needn't.
    @Test func momentsComeIntoView() {
        let t = TimelineState()
        t.width = 1000; t.perSecond = 10; t.length = 600; t.left = 100
        for (time, left) in [(150.0, 100.0), (202, 106), (104, 100), (400, 350), (600, 504), (900, 804), (5, t.leftmost)] {
            t.reveal(time)
            #expect(abs(t.left - left) < 1e-9, "\(time) should show from \(left), not \(t.left)")
        }
        // Everything fits.
        t.length = 60; t.left = 500
        t.reveal(40)
        #expect(t.left == t.leftmost)
    }

    /// A text that is added at the playhead is written at once: its letters would be shortcuts otherwise.
    @Test func newTextsAreWritten() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 9), .plain("t", 0, 9, .text, lane: 1)] }
        m.select("t")
        m.use(.element("solid"))
        #expect(m.viewer.typing == nil)
        m.use(.element("text"))
        #expect(m.viewer.typing == m.clip?.id && m.clip?.kind == .text && m.clip?.id != "t")
        m.viewer.typing = nil
        m.use(.element("text"), at: .lane(1, 20, .free))
        #expect(m.viewer.typing == nil && m.clip?.start == 20)
    }

    /// What an agent changed glows, not what only made room for it or went along.
    @Test func onlyWhatWasChangedGlows() throws {
        func glows(magnetic: Bool = true, _ change: (inout Project) -> Void) throws -> Set<ID> {
            let m = try ModelBench.open { p in
                p.mainComp.magnetic = magnetic
                p.mainComp.clips = [.plain("a", 0, 3), .plain("b", 3, 5), .plain("c", 5, 9), .plain("d", 9, 10), .plain("t", 5.5, 7.5, .text, lane: 1), .plain("s", 0, 10, .solid, lane: 2)]
            }
            m.meanwhile(who: "Claude") { p in change(&p); return ((), "Something") }
            return Set(m.glowing.keys)
        }
        // Shorter, gone, somewhere else in the row, a new one before all others: the title over the third clip goes along each time.
        #expect(try glows { Timeline.trim("a", atStart: false, to: 2, ripple: true, comp: $0.main, in: &$0) } == ["a"])
        #expect(try glows { Timeline.remove(["a"], comp: $0.main, in: &$0) } == [])
        #expect(try glows { Timeline.move(["d"], nextTo: "a", after: false, comp: $0.main, in: &$0) } == ["d"])
        #expect(try glows { p in p.edit(p.main) { c in _ = Timeline.place(.plain("n", 0, 2), .insert, in: &c) } } == ["n"])
        // Moved on purpose, alone or with the row.
        #expect(try glows { Timeline.move(["t"], by: 1, lanes: 0, comp: $0.main, in: &$0) } == ["t"])
        #expect(try glows { Timeline.trim("a", atStart: false, to: 2, ripple: true, comp: $0.main, in: &$0); Timeline.move(["s"], by: 3, lanes: 0, comp: $0.main, in: &$0) } == ["a", "s"])
        // Nothing is pushed where nothing sticks together.
        #expect(try glows(magnetic: false) { Timeline.move(["c", "d"], by: 5, lanes: 0, comp: $0.main, in: &$0) } == ["c", "d"])
    }

    /// A clip lights up for exactly those things that change it when they are dropped there.
    @Test func whatGoesOnWhichClip() throws {
        let p = PresetRegistry.shared
        for kind in ClipKind.allCases {
            let m = try ModelBench.open { q in
                q.media = [MediaItem(id: "m", name: "Take", kind: kind == .image ? .image : (kind == .audio ? .audio : .video), path: "/nowhere", duration: 20, width: 640, height: 360, fps: 30, hasAudio: true)]
                q.comps.append(Comp(id: "inner", name: "Inner"))
                q.mainComp.clips = [Clip.plain("c", 0, 4, kind, lane: kind == .audio ? -1 : 1) { k in if kind == .comp { k.comp = "inner" } else if [.video, .image, .audio].contains(kind) { k.media = "m" } }]
            }
            var things: [ChimeraEditApp.LibraryItem] = [.effect("glow", preset: nil), .effect("reverb", preset: nil), .look("honey-hour")]
            things += p.stacks.prefix(2).map { .stack($0.id) } + p.motions.map { .motion($0.id) }
            for i in things {
                guard let k = m.comp.clip("c") else { continue }
                m.clearSelection()
                m.use(i, at: .clip("c"))
                let changed = m.comp.clip("c") != k
                #expect(changed == m.goes(i, on: k), "\(i) on \(kind)")
                if changed { m.undo() }
            }
        }
    }

    /// A clip whose file is gone has a sign for it, before its other ones, until the file is back.
    @Test func clipsOfMissingFilesHaveASign() async throws {
        let there = ModelBench.home.appendingPathComponent("Gone \(UUID().uuidString).png")
        let m = try ModelBench.open { p in
            p.media = [MediaItem(id: "m", name: "Gone", kind: .image, path: there.path, width: 40, height: 30)]
            p.mainComp.clips = [Clip.plain("a", 0, 4, .image) { $0.media = "m"; $0.locked = true }, .plain("b", 4, 8)]
        }
        let pane = TimelinePane(m)
        pane.sync()
        func signs(_ id: ID) -> [String] {
            guard let b = pane.scene.blocks[id] else { return [] }
            let r = CGRect(x: 0, y: 0, width: 400, height: 40)
            return ClipPainter.badges(b, r, in: pane.scene, view: r).signs.map(\.badge.help)
        }
        m.files.look(again: true)
        #expect(await ModelBench.until { signs("a") == ["Its file can’t be found", "Locked"] })
        #expect(signs("b") == [])
        try ModelBench.png().write(to: there)
        m.files.look(again: true)
        #expect(await ModelBench.until { signs("a") == ["Locked"] })
    }

    // MARK: A hand on it

    /// The timeline in a window that is never shown, worked with the mouse.
    @MainActor private final class Hand {
        let m: AppModel, pane: TimelinePane, window: NSWindow

        init(_ m: AppModel) {
            self.m = m
            pane = TimelinePane(m)
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 460), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = pane
            pane.layoutSubtreeIfNeeded()
            pane.sync()
        }
        func close() { window.contentView = nil; window.close() }

        func send(_ kind: NSEvent.EventType, _ p: CGPoint, _ f: NSEvent.ModifierFlags = [], on view: NSView? = nil) throws {
            let v = view ?? pane.lanes
            let e = try #require(NSEvent.mouseEvent(with: kind, location: v.convert(p, to: nil), modifierFlags: f, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            switch kind {
            case .leftMouseDown: v.mouseDown(with: e)
            case .leftMouseDragged: v.mouseDragged(with: e)
            default: v.mouseUp(with: e)
            }
        }
        func escape() { if let stop = m.giveUp { m.giveUp = nil; stop() } }

        /// What the timeline shows and the model doesn't say.
        var wrong: String? {
            let s = pane.sight, heads = pane.heads
            func said() -> [String] { heads.groups().flatMap { g in g.parts.map { "\(g.name) \($0): \(heads.words($0))" } } }
            if pane.ahead != nil { return "it is still ahead" }
            if s.selection != m.selection || s.lead != m.lead { return "shows \(s.selection.sorted()), \(s.lead ?? "none") leads, not \(m.selection.sorted()), \(m.lead ?? "none")" }
            if s.transition != m.transition || s.marker != m.marker || s.edge != m.edge { return "another transition, marker or edge" }
            if pane.lanes.picked != PickedKeys(m.keys) { return "other keyframes" }
            let before = said()
            heads.refresh()
            let old = zip(before, said()).filter { $0 != $1 }
            return old.isEmpty ? nil : "the rows are old: \(old.map { "\($0) -> \($1)" })"
        }
    }

    /// P shows one row. U shows all that move then, and only closes them when it is pressed again.
    @Test func rowsByKeys() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 3) { $0.props["opacity"] = Prop(100, keys: [Keyframe(0, 0), Keyframe(1, 100)]) }] }
        m.select("a")
        Shortcuts.show("position", m)
        #expect(m.timeline.opened == ["a"] && m.timeline.shown == ["position"])
        MainMenu.toggleRows(m)
        #expect(m.timeline.opened == ["a"] && m.timeline.shown == nil)
        MainMenu.toggleRows(m)
        #expect(m.timeline.opened.isEmpty)
    }

    /// The name of a setting stays whole beside long numbers, and small numbers are dragged in steps as small as in the inspector.
    @Test func rowsHaveRoomAndFineSteps() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 3) {
                $0.props["position"] = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(-1668, -1257)))])
                $0.effects = [Effect(id: "e", type: "compressor", params: ["attack": Prop(0.008, keys: [Keyframe(0, 0.008)])])]
            }]
        }
        let h = Hand(m), heads = h.pane.heads
        defer { h.close() }
        m.timeline.opened = ["a"]
        h.pane.sync()
        while h.pane.scene.advance() {}
        #expect(heads.place(of: .value(0, 0, 0)).minX > 12 + Ink.line("Position", Theme.font(10.5, 500), Theme.text).width)
        #expect("\(heads.words(.value(0, 1, 0)))".contains("0.008"))
        let q = heads.place(of: .value(0, 1, 0)), at = CGPoint(x: q.midX, y: q.midY)
        try h.send(.leftMouseDown, at, on: heads)
        try h.send(.leftMouseDragged, CGPoint(x: at.x + 4, y: at.y), on: heads)
        try h.send(.leftMouseUp, CGPoint(x: at.x + 4, y: at.y), on: heads)
        #expect(m.comp.clip("a")?.effects[0].params["attack"]?.keys.map(\.v.number) == [0.009])
    }

    /// An hour that fits has its time written at its end.
    @Test func theLastTimeFits() {
        let s = TimelineState()
        s.width = 1352
        s.fit(0, 3600)
        #expect(s.x(3600) + 4 + Double(Ink.line("1:00:00", Theme.digits(9.5), Theme.text).width) <= s.width)
    }

    /// Option on a row's diamond asks for the expression, as it does in the inspector, which opens it. Without Option it is a keyframe.
    @Test func diamondsOpenExpressions() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 3) { $0.props["opacity"] = Prop(100, keys: [Keyframe(0, 0), Keyframe(1, 100)]) }, .plain("b", 3, 6)]
        }
        let h = Hand(m), r = PropRef("a", "opacity")
        defer { h.close() }
        m.timeline.opened = ["a"]
        m.select("b")
        m.player.seek(2)
        h.pane.sync()
        while h.pane.scene.advance() {}
        let q = h.pane.heads.place(of: .diamond(0, 0)), at = CGPoint(x: q.midX, y: q.midY)
        for f in [NSEvent.ModifierFlags.option, []] { for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { try h.send(k, at, f, on: h.pane.heads) } }
        #expect(m.comp.clip("a")?.props["opacity"]?.keys.map(\.t) == [0, 1, 2] && m.done.count == 1)
        #expect(m.clip?.id == "a" && m.panels.expression == r)
        let desk = Desk(m)
        desk.open(expression: r)
        #expect(desk.expressions == [r] && m.panels.expression == nil)
    }

    /// The rows of a locked clip show what it does. A click or a drag there changes nothing and says why.
    @Test func rowsOfALockedClip() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 3) { $0.locked = true; $0.props["opacity"] = Prop(100, keys: [Keyframe(0, 0), Keyframe(1, 100)]) }] }
        let h = Hand(m), heads = h.pane.heads, was = m.comp, r = PropRef("a", "opacity")
        defer { h.close() }
        m.timeline.opened = ["a"]
        m.player.seek(2)
        h.pane.sync()
        while h.pane.scene.advance() {}
        func press(_ q: HeadsView.Part, _ f: NSEvent.ModifierFlags = [], drag: Bool = false) throws -> Bool {
            let b = heads.place(of: q), at = CGPoint(x: b.midX, y: b.midY)
            try h.send(.leftMouseDown, at, f, on: heads)
            if drag { for x in [6.0, 30] { try h.send(.leftMouseDragged, CGPoint(x: at.x + x, y: at.y), f, on: heads) } }
            try h.send(.leftMouseUp, at, f, on: heads)
            let said = m.toast?.text == "“A” is locked."
            m.endToast()
            return said
        }
        #expect(try press(.diamond(0, 0)) && press(.diamond(0, 0), .option) && press(.value(0, 0, 0)) && press(.value(0, 0, 0), drag: true))
        for q in [HeadsView.Part.name(0, 0), .value(0, 0, 0), .diamond(0, 0)] { #expect(heads.help(q)?.contains("It is locked") ?? false) }
        // Its name selects the clip, not its keyframes: Delete would take them away.
        #expect(try !press(.name(0, 0)) && m.selection == ["a"] && m.keys.isEmpty)
        m.toggleAnimation(r); m.setExpression(r, "value")
        #expect(m.comp == was && m.done.isEmpty && m.panels.expression == nil && m.giveUp == nil)
    }

    /// What looks selected is what is selected, whatever a hand does and whatever comes in between. (A click shows here first, and the model
    /// hears of it a moment later.) After Escape in the middle of a band it is what it was before.
    @Test(arguments: 0..<(3 * ModelFuzzTests.more)) func whatLooksSelectedIs(_ seed: Int) async throws {
        var g = Chance(seed), log: [String] = []
        let m = try ModelBench.open { p in
            func fade(_ a: Double, _ b: Double) -> Prop { Prop(100, keys: [Keyframe(0.5, .number(a)), Keyframe(1.5, .number(b)), Keyframe(2.5, .number(a))]) }
            p.mainComp.clips = [
                .plain("a", 0, 3) { $0.props["opacity"] = fade(10, 20) },
                .plain("b", 3, 6) { $0.link = "l"; $0.props["opacity"] = fade(30, 40); $0.effects = [Effect(id: "e", type: ModelBench.effect)]; $0.transitionIn = Transition(type: "dissolve", duration: 1) },
                .plain("c", 6, 9) { $0.masks = [Mask(id: "k")] },
                .plain("t", 2, 5, .text, lane: 1) { $0.link = "l"; $0.props["opacity"] = fade(50, 60) },
                .plain("x", 6, 9, .text, lane: 1) { $0.locked = true; $0.transitionIn = Transition(type: "dissolve", duration: 1) },
                .plain("y", 9, 12, .shape, lane: 1) { $0.props["opacity"] = fade(70, 80) },
            ]
            p.mainComp.markers = [Marker(id: "m", t: 4, name: "Here")]
        }
        let h = Hand(m)
        defer { h.close() }
        m.timeline.perSecond = 90
        m.timeline.left = 0
        m.showRows(["a", "b", "t", "y"], true)
        func rest(_ s: Double = 0.003) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        func anywhere() -> CGPoint { CGPoint(x: g.roll(5, 1200), y: g.roll(5, 340)) }
        func keys() -> NSEvent.ModifierFlags { g.one(of: [[], [], [], .shift, .command, .option])! }
        /// Something an agent does.
        func agent() { let id = g.one(of: m.comp.clips)?.id; m.edit("Change", who: "Agent") { p in p.edit(p.mainComp.id) { c in if g.chance(0.5) { c.clips.removeAll { $0.id == id } } else { c.name += "!"; c.clips.indices.forEach { c.clips[$0].name += "!" } } } } }
        try await rest(0.4)

        for _ in 0..<80 {
            let was = h.pane.selected, from = anywhere(), f = keys()
            switch g.roll(12) {
            case 0...4:
                log.append("click \(from) \(f.rawValue)")
                try h.send(.leftMouseDown, from, f)
                try h.send(.leftMouseUp, from, f)
            case 5...9:
                log.append("drag \(from) \(f.rawValue)")
                try h.send(.leftMouseDown, from, f)
                let band = h.pane.press is MarqueeHold
                var alone = true, p = from
                for _ in 0..<(1 + g.roll(6)) {
                    p = CGPoint(x: p.x + g.roll(-300, 300), y: p.y + g.roll(-120, 120))
                    try h.send(.leftMouseDragged, p, f)
                    if g.chance(0.15) { agent(); alone = false; log.append("agent") }
                    if g.chance(0.12) {
                        // The hand rests: by now the model has heard of it.
                        await ModelBench.until { h.pane.ahead == nil }
                        try await rest()
                        if band, let w = h.wrong { Issue.record("seed \(seed), while it rests: \(w), after \(log.suffix(8))"); return }
                    }
                }
                if g.chance(0.35) {
                    h.escape()
                    log.append("escape")
                    if band, alone { #expect(h.pane.selected == was, "seed \(seed): not as before, after \(log.suffix(8))") }
                }
                try h.send(.leftMouseUp, p, f)
            case 10:
                log.append("undo, effect or mask")
                switch g.roll(4) {
                case 0: m.undo()
                case 1: if m.clip?.id == "b" { m.effect = "e" } else if m.clip?.id == "c" { m.mask = "k" }
                case 2: agent()
                default: m.clearSelection()
                }
            default:
                log.append("marker")
                let at = CGPoint(x: h.pane.sight.x(4) + 4, y: 20)
                try h.send(.leftMouseDown, at, on: h.pane.ruler)
                try h.send(.leftMouseUp, at, on: h.pane.ruler)
            }
            try await rest()
            if let w = h.wrong { Issue.record("seed \(seed): \(w), after \(log.suffix(8))"); return }
            // The work goes on with the same clips.
            if m.comp.clips.count != 6 || g.chance(0.3) { while !m.done.isEmpty { m.undo() }; try await rest() }
        }
    }

    /// Every project numbers its files anew. A sound shows in the one that is opened next too, although one with the same number was only just asked for.
    @Test func soundsShowInEveryProject() async throws {
        let file = try ModelBench.sound("Song", 0.5) { sin($0 * 900) }, song = MediaItem(id: "m1", name: "Song", kind: .audio, path: file.path, duration: 0.5, hasAudio: true), strips = Strips()
        for project in ["one", "two"] { #expect(await ModelBench.until(3) { strips.wave(song, project)?.peaks.isEmpty == false }, "\(project)") }
    }

    /// Small words in capitals can be told apart, on the timeline and in the inspector.
    @Test func capitalsDontRunTogether() throws {
        Fonts.register(Places.resources)
        // (Not from the theme, and in a weight of its own: what was looked for before ours was there is remembered.)
        let f = Fonts.font("Archivo", size: 11, weight: 610) as NSFont
        try #require(f.fontName.hasPrefix("Archivo"))
        func wide(_ s: String) -> Double { Double(CTLineGetTypographicBounds(Ink.line(s, f, Theme.text).text, nil, nil, nil)) }
        for (a, b) in [("KEEP", "YOUR"), ("THANK", "YOU"), ("OF", "TAPE")] {
            let gap = wide(a + " " + b) - wide(a) - wide(b)
            #expect(gap > 0.17 * 11, "\(a) \(b): \(gap)")
            var kerned = 0
            for run in Theme.spaced(a + " " + b, f).runs where run.swiftUI.kern != nil { kerned += 1 }
            #expect(kerned == 1)
        }
        // The system's own letters are left alone.
        #expect(Theme.spaced("THANK YOU", TextBox.mono).runs.count == 1)
    }
}
