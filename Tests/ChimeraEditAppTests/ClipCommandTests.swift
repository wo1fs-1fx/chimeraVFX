@testable import ChimeraEditApp
@testable import EditAgent
import EditCore
import EditRender
import Foundation
import Testing

/// Commands on clips. Most of these were found by `ModelFuzzTests`.
@MainActor @Suite(.serialized)
struct ClipCommandTests {
    /// What the next one who opens the file is told about mistakes in it.
    private func remarks(_ m: AppModel) throws -> [String] {
        #expect(m.saveNow())
        let store = ProjectStore()
        _ = try store.load(m.project!.id)
        return store.remarks(m.project!.id)
    }

    /// A clip can't follow or show through one in another composition. It follows what that one followed then.
    @Test func nestingLetsGoOfTheRest() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 0, 4, .text, lane: 1) { $0.parent = "a" }, .plain("c", 0, 4, .shape, lane: 2) { $0.parent = "b"; $0.matte = Matte(clip: "a") }]
        }
        m.select("b")
        m.nest()
        #expect(m.project?.comps.last?.clips.map(\.parent) == [nil])
        #expect(m.comp.clip("c")?.parent == "a" && m.comp.clip("c")?.matte?.clip == "a")
        #expect(try remarks(m) == [])
        #expect(m.toast?.text.contains("2 clips") ?? false)
    }

    @Test func nestingCoversNothing() throws {
        // Without the magnet nobody makes room.
        let m = try ModelBench.open { p in
            p.mainComp.magnetic = false
            p.mainComp.clips = [.plain("a", 0, 2), .plain("b", 2, 4), .plain("c", 4, 6)]
        }
        m.select(["a", "c"])
        m.nest()
        #expect(m.comp.clips.map(\.lane) == [0, 1])
        // With it, what goes along when a gap closes goes to a free lane where it would lie over something.
        let n = try ModelBench.open { p in
            p.mainComp.magnetic = false
            p.mainComp.clips = [.plain("a", 0, 2), .plain("b", 6, 9), .plain("t", 1, 4, .text, lane: 1), .plain("u", 7, 9, .text, lane: 1)]
        }
        n.editComp("Magnetic Lane") { $0.magnetic = true; Timeline.pack(&$0) }
        #expect(n.comp.clip("u")?.start == 3 && n.comp.clip("u")?.lane == 2 && n.comp.clip("t")?.lane == 1)
    }

    /// What is hidden or muted with its lane is still so inside, and the rest still shows.
    @Test func nestingHiddenLanes() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 0, 4, .text, lane: 1), .plain("c", 0, 4, .shape, lane: 2), .plain("s", 0, 4, .audio, lane: -1)]
            p.mainComp.lanes = [2: Lane(name: "Draft", hidden: true), -1: Lane(muted: true)]
        }
        func inside() -> Comp { m.project!.comps.last! }
        m.select(["b", "c"]); m.nest()
        #expect(m.clip?.lane == 1 && inside().lanes == [1: Lane(name: "Draft", hidden: true)])
        m.undo()
        m.select(["a", "c", "s"]); m.nest()
        #expect(m.clip?.lane == 0 && inside().lanes == [2: Lane(name: "Draft", hidden: true), -1: Lane(muted: true)])
        m.undo()
        // All of it is hidden by the lane it lies on.
        m.select("c"); m.nest()
        #expect(m.clip?.lane == 2 && inside().lanes == [0: Lane(name: "Draft")])
    }

    /// The title bar and the command palette tell them apart by their names.
    @Test func nestedClipsHaveNamesOfTheirOwn() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8)] }
        m.select("a"); m.nest()
        m.select("b"); m.nest()
        #expect(m.comp.clips.map(\.name).sorted() == ["Nested Clip", "Nested Clip 2"] && Set(m.project!.comps.map(\.name)).count == 3)
    }

    /// Taken apart, the clips lie where they were, also under and over what the nested clip lay between. What is in the way of more of them rises.
    @Test func unnestingPutsClipsBack() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 6), .plain("t", 1, 4, .text, lane: 1), .plain("s", 2, 6, .shape, lane: 2), .plain("over", 0, 6, .adjustment, lane: 3), .plain("n", 0, 6, .audio, lane: -1)] }
        let was = m.comp.clips
        m.select(["t", "s"]); m.nest()
        #expect(m.unnestable.count == 1)
        m.unnest()
        #expect(m.comp.clips.sorted { $0.id < $1.id } == was.sorted { $0.id < $1.id } && m.selection == ["t", "s"] && m.project!.comps.count == 1)
        m.select(["a", "t", "n"]); m.nest(); m.unnest()
        #expect(m.comp.clips.sorted { $0.id < $1.id } == was.sorted { $0.id < $1.id })
        // With something below it that is in the way.
        m.select(["t", "s"]); m.nest()
        let id = try #require(m.clip?.id)
        m.editComp("Test") { c in c.clips.append(.plain("x", 1, 2, .shape, lane: 1)) }
        m.select(id); m.unnest()
        func lane(_ i: ID) -> Int? { m.comp.clip(i)?.lane }
        #expect(lane("x") == 1 && lane("t") == 2 && lane("s") == 3 && lane("over") == 4)
        // At another speed it can't be.
        m.select(["t"]); m.nest()
        m.editClip(m.clip!.id, "Test") { $0.speed = 2 }
        #expect(m.unnestable.isEmpty)
    }

    /// What expressions read of other clips, of markers and of the length stays what it is when one of them goes into a nested clip, and when it comes out.
    @Test func nestingKeepsWhatExpressionsRead() throws {
        func by(_ code: String) -> Prop { var q = Prop(0); q.expression = code; return q }
        let m = try ModelBench.open { p in
            p.mainComp.markers = [Marker(id: "m1", t: 5, name: "Hit")]
            p.mainComp.clips = [.plain("a", 0, 8), .plain("lead", 3, 8, .shape, lane: 1) { $0.props["rotation"] = Prop(0, keys: [Keyframe(0, 0), Keyframe(4, 90)]) },
                                .plain("tail", 4, 8, .text, lane: 2) { $0.props["rotation"] = by(#"thisComp.layer("LEAD").rotation.valueAtTime(time - 0.5)"#) },
                                .plain("mark", 2, 6, .shape, lane: 3) { $0.props["rotation"] = by(#"thisComp.marker.key("Hit").time * 100 + thisComp.duration + time"#) }]
        }
        func values() -> [[Double]] {
            let p = m.project!
            return ["tail", "mark"].map { id in
                let c = p.comps.first { $0.clip(id) != nil }!, k = c.clip(id)!, e = Evaluator(project: p, comp: c)
                return [0.2, 1.5, 3].map { (e.value(k, "rotation", at: $0).number * 1000).rounded() / 1000 }
            }
        }
        let was = values(), clips = m.comp.clips
        #expect(was[1] == [308.2, 309.5, 311] && was[0][0] > 1 && was[0] == was[0].sorted() && was[0][2] < 90, "\(was)")
        for ids in [["lead"], ["tail"], ["mark"], ["lead", "tail"], ["tail", "mark"], ["a", "lead", "tail", "mark"]] as [Set<ID>] {
            m.select(ids); m.nest()
            let k = try #require(m.clip), inner = try #require(m.project?.comp(k.comp))
            // Those that only read each other begin at 0 in there.
            #expect(k.sourceIn == (ids == ["lead", "tail"] ? 0 : k.start) && k.start == clips.filter { ids.contains($0.id) }.map(\.start).min(), "\(ids)")
            #expect(inner.clips.map(\.start).min() == k.sourceIn && values() == was, "\(ids): \(values())")
            m.unnest()
            #expect(values() == was && m.comp.clips.map(\.start).sorted() == clips.map(\.start).sorted() && m.project!.comps.count == 1, "\(ids)")
            m.undo(); m.undo()
            #expect(m.comp.clips == clips)
        }
    }

    /// An effect gets a name of its own from its card. Rows, menus and expressions go by it.
    @Test func effectsCanBeRenamed() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 4) { $0.effects = [Effect(id: "e1", type: "controls", params: ["slider": Prop(30)]), Effect(id: "e2", type: "controls", params: ["slider": Prop(40)])] },
                                .plain("b", 0, 4, .text, lane: 1) { var q = Prop(0); q.expression = #"thisComp.layer("A").effect("Controls 2")("Slider")"#; $0.props["rotation"] = q }]
        }
        let desk = Desk(m), r = PropRef("a", "slider", .effect("e2"))
        func choose(_ t: String) throws { try #require(desk.menu(effect: "e2").first { $0.title == t }?.run)() }
        func title() -> String { m.comp.clip("a")!.title(r) }
        func turned() -> Double { m.evaluator.value(m.comp.clip("b")!, "rotation", at: 0).number }
        func effect() -> Effect { m.comp.clip("a")!.effects[1] }
        m.select("a")
        #expect(title() == "Controls 2 · Slider" && turned() == 40 && !desk.menu(effect: "e2").contains { $0.title == "Usual Name" })
        try choose("Rename")
        #expect(desk.naming == "e2")
        desk.name(effect(), "  Bounce ")
        #expect(desk.naming == nil && title() == "Bounce · Slider" && turned() == 40)
        #expect(m.comp.clip("b")?.props["rotation"]?.expression == #"thisComp.layer("A").effect("Bounce")("Slider")"#)
        // Given up, and typed as it was: that is no step.
        let steps = m.done.count
        for s in [nil, "Bounce"] as [String?] { try choose("Rename"); desk.name(effect(), s) }
        #expect(m.done.count == steps && title() == "Bounce · Slider")
        try choose("Usual Name")
        #expect(effect().name == nil && title() == "Controls 2 · Slider" && turned() == 40)
        m.undo(); m.undo()
        #expect(effect().name == nil && m.comp.clip("b")?.props["rotation"]?.expression == #"thisComp.layer("A").effect("Controls 2")("Slider")"#)
        // What is typed when another project is opened is given up.
        try choose("Rename")
        #expect(desk.naming == "e2")
    }

    /// Copies read their own effects and each other, also where these are meant by their ids. The menu writes a name only where expressions can have it.
    @Test func copiesReadThemselves() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 4) { $0.name = "rig__01"; $0.effects = [Effect(id: "e1", type: "controls", params: ["slider": Prop(30)])]; $0.props["rotation"] = Prop(0, expression: #"effect("e1")("Slider")"#) }, .plain("b", 0, 4, .text, lane: 1)]
        }
        func turned() -> [Double] { m.comp.clips.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }.map { m.evaluator.value($0, "rotation", at: 0).number } }
        let desk = Desk(m), r = PropRef("b", "rotation")
        m.select("b")
        let spec = try #require(m.clip?.spec("rotation")), list = desk.recipes(r, spec)
        try #require(list.first { $0.title == "rig__01: Controls, Slider" }?.run)()
        #expect(turned() == [30, 30], "\(m.comp.clips.map { $0.props["rotation"]?.expression ?? "" })")
        try #require(list.first { $0.title == "Follow the Rotation of" }?.inside?.first?.run)()
        #expect(turned() == [30, 30], "\(m.comp.clips.map { $0.props["rotation"]?.expression ?? "" })")
        m.select(["a", "b"]); m.duplicate()
        #expect(turned() == [30, 30, 30, 30], "\(m.comp.clips.map { $0.props["rotation"]?.expression ?? "" })")
        // They belong together: the first ones can go.
        m.select(["a", "b"]); m.deleteSelection()
        #expect(turned() == [30, 30] && m.evaluator.errors.isEmpty, "\(m.comp.clips.map { $0.props["rotation"]?.expression ?? "" })")
        // Its effect and its motion go on another clip, and it goes away.
        let rig = try #require(m.comp.clips.first { $0.name == "rig__01" }), other = try #require(m.comp.clips.first { $0.name != "rig__01" })
        m.select(rig.id); m.copy(); m.select(other.id); m.pasteAttributes(motion: true)
        m.select(rig.id); m.deleteSelection()
        #expect(turned() == [30] && m.evaluator.errors.isEmpty, "\(m.comp.clips.map { $0.props["rotation"]?.expression ?? "" })")
    }

    /// What lay outside of the part that was shown is gone. Nothing follows it any more, and what wasn't to be seen because of it still isn't.
    @Test func unnestingAPart() throws {
        let m = try ModelBench.open { p in
            var inner = Comp(id: "inner", name: "Inner", width: 1280, height: 720, fps: 30)
            inner.clips = [.plain("a", 0, 4), .plain("late", 2, 4, .shape, lane: 1), .plain("follows", 0, 4, .text, lane: 2) { $0.parent = "late" },
                           .plain("through", 0, 4, .text, lane: 3) { $0.matte = Matte(clip: "late") }, .plain("around", 0, 4, .text, lane: 4) { $0.matte = Matte(clip: "late", inverted: true) },
                           .plain("shape", 0, 4, .shape, lane: 5), .plain("later", 3, 4, .text, lane: 6) { $0.matte = Matte(clip: "shape") }]
            p.comps.append(inner)
            p.mainComp.clips = [.plain("n", 0, 2, .comp) { $0.comp = "inner" }]
        }
        m.select("n")
        m.unnest()
        #expect(Set(m.comp.clips.map(\.id)) == ["a", "follows", "through", "around", "shape"] && m.comp.clips.allSatisfy { $0.end == 2 && $0.parent == nil && $0.matte == nil })
        #expect(Set(m.comp.clips.filter { !$0.enabled }.map(\.id)) == ["through", "shape"])
        m.undo()
        #expect(m.comp.clips.map(\.id) == ["n"] && m.project?.comp("inner")?.clips.count == 7)
    }

    /// What a clip follows can lie outside of the part that was shown. The clip still goes where that takes it, by a null in its place.
    @Test func unnestingKeepsWhatLeads() throws {
        func nested(_ p: inout Project) {
            var inner = Comp(id: "inner", name: "Inner", width: 1280, height: 720, fps: 30)
            inner.clips = [.plain("title", 0, 8, .text) { $0.parent = "still" },
                           // (Nothing moves with this one, but it follows the next.)
                           .plain("still", 0, 1, .shape, lane: 1) { $0.parent = "mover" },
                           .plain("mover", 1, 2, .solid, lane: 2) { $0.parent = "base"; $0.props = ["position": Prop(.point(.zero), keys: [Keyframe(0, .point(.zero)), Keyframe(4, .point(Vec2(300, 40)))]), "opacity": 0] },
                           .plain("base", 7, 8, .null, lane: 1) { $0.props = ["scale": Prop(.point(Vec2(50, 50))), "rotation": Prop(0, expression: "wiggle(2, 30) + time * 5")] }]
            inner.markers = [Marker(id: "early", t: 1), Marker(id: "chapter", t: 4, name: "Two", kind: .chapter)]
            p.comps.append(inner)
            p.mainComp.clips = [.plain("a", 0, 1), .plain("n", 1, 4, .comp) { $0.comp = "inner"; $0.sourceIn = 3 }]
        }
        func place(_ id: ID, _ comp: ID, _ p: Project, _ t: Double) throws -> [Double] {
            let c = try #require(p.comp(comp)), m = Geometry.world(try #require(c.clip(id)), Evaluator(project: p, comp: c), time: t)
            return (0..<4).flatMap { i in (0..<4).map { m[i][$0] } }
        }
        func same(_ m: AppModel, _ id: ID, _ was: Project) throws {
            for t in [1, 1.7, 2.5, 3.9] {
                let a = try place("title", "inner", was, t + 2), b = try place(id, "main", m.project!, t)
                #expect(zip(a, b).allSatisfy { abs($0 - $1) < 1e-6 }, "at \(t): \(a) and \(b)")
            }
        }
        let m = try ModelBench.open { nested(&$0) }, was = try #require(m.project)
        m.select("n"); m.unnest()
        try same(m, "title", was)
        #expect(Set(m.comp.clips.map(\.id)) == ["a", "title", "mover", "base"] && m.comp.clip("title")?.parent == "mover" && m.comp.clip("mover")?.parent == "base")
        #expect(m.comp.clips.filter { $0.kind == .null }.allSatisfy { $0.start == 1 && $0.end == 4 && $0.lane > 0 && $0.props["opacity"] == nil } && m.selection == ["title", "mover", "base"])
        #expect(m.comp.markers.map(\.t) == [2] && m.comp.markers.first?.name == "Two")
        #expect(try remarks(m) == [])
        // It is said that something is gone.
        #expect(m.toast?.text.contains("“STILL”") ?? false)
        // While it still plays somewhere else, its clips get ids of their own. A movement by chance stays the same.
        let o = try ModelBench.open { nested(&$0); $0.mainComp.clips.append(.plain("n2", 4, 6, .comp) { $0.comp = "inner" }) }, before = try #require(o.project)
        o.select("n"); o.unnest()
        try same(o, try #require(o.comp.clips.first { $0.kind == .text }?.id), before)
        #expect(o.comp.markers.isEmpty && o.project!.comp("inner") == before.comp("inner"))
        // One whose time is a formula can't be taken apart: it plays something else than is in it.
        o.editClip("n2", "Test") { $0.props["timeRemap"] = Prop(0, expression: "time * 2") }
        o.select("n2")
        #expect(o.unnestable.isEmpty)
    }

    /// The format was changed while they were nested. Taken out they are laid out for the new one: a title would stand beside the frame.
    @Test func unnestingInAnotherFormat() throws {
        func make(_ w: Int, _ h: Int, twice: Bool = false, _ fit: FitMode = .fit) throws -> AppModel {
            try ModelBench.open { p in
                var inner = Comp(id: "inner", name: "Inner", width: 1920, height: 1080, fps: 30)
                p.media.append(MediaItem(id: "film", name: "Film", kind: .video, path: "/nowhere/film.mp4", duration: 10, width: 1920, height: 1080, fps: 30))
                inner.clips = [.plain("back", 0, 4, .video) { $0.media = "film" }, .plain("title", 0, 4, .text, lane: 1) { $0.props = ["text": Prop(.text("Hello there")), "size": 120, "position": Prop(.point(Vec2(-500, -300)))] },
                               .plain("star", 0, 4, .shape, lane: 2) { $0.props = ["size": Prop(.point(Vec2(300, 300))), "position": Prop(.point(Vec2(500, 250)))] }]
                p.comps.append(inner)
                p.edit(p.main) { $0.width = w; $0.height = h; $0.clips = [.plain("n", 0, 4, .comp) { $0.comp = "inner"; $0.fit = fit }] + (twice ? [.plain("n2", 4, 8, .comp) { $0.comp = "inner" }] : []) }
            }
        }
        func box(_ id: ID, _ c: ID, _ p: Project) throws -> [Double] {
            let c = try #require(p.comp(c)), k = try #require(c.clip(id)), b = try #require(Sizing.box(k, p, c, at: 2))
            return [b.min.x / c.size.x, b.min.y / c.size.y, b.max.x / c.size.x, b.max.y / c.size.y]
        }
        // In the same shape of another size it is the same picture.
        for (w, h) in [(1920, 1080), (1280, 720), (3840, 2160)] {
            let m = try make(w, h), was = try #require(m.project)
            m.select("n"); m.unnest()
            for id in ["back", "title", "star"] { let a = try box(id, "inner", was), b = try box(id, "main", m.project!); #expect(zip(a, b).allSatisfy { abs($0 - $1) < 0.004 }, "\(id) in \(w)×\(h): \(a) and \(b)") }
        }
        // In another shape everything is in the frame. Where it still plays it is as it was.
        for twice in [false, true] {
            let m = try make(1080, 1920, twice: twice), was = try #require(m.project)
            m.select("n"); m.unnest()
            for k in m.comp.clips where [.text, .shape].contains(k.kind) { let b = try box(k.id, "main", m.project!); #expect(b[0] > -0.5 && b[1] > -0.5 && b[2] < 0.5 && b[3] < 0.5, "\(k.id): \(b)") }
            #expect(m.comp.clips.count == (twice ? 4 : 3) && m.project!.comp("inner") == (twice ? was.comp("inner") : nil))
            #expect(try remarks(m) == [])
        }
        // What it plays has bars where it had them itself, and fills the frame where it did.
        for fit in [FitMode.fit, .fill] {
            let m = try make(1080, 1920, fit)
            m.select("n"); m.unnest()
            #expect(m.comp.clip("back")?.fit == fit)
        }
    }

    /// At 23.976 frames a second two seconds aren't a number of frames.
    @Test func aStillIsAWholeNumberOfFrames() throws {
        let m = try ModelBench.open(fps: 23.976) { p in
            p.comps.append(Comp(id: "in", name: "In"))
            let at = p.mainComp.snapToFrame
            p.mainComp.clips = [.plain("a", 0, at(4), .comp) { $0.comp = "in"; $0.masks = [Mask(id: "k1")]; $0.effects = [Effect(id: "e1", type: ModelBench.effect, mask: "k1")] }, .plain("b", at(4), at(8))]
        }
        m.player.seek(1.5)
        m.freeze(2)
        #expect(m.comp.clips.count == 4)
        #expect(m.comp.clips.allSatisfy { abs(m.comp.snapToFrame($0.start) - $0.start) < 1e-9 && abs(m.comp.snapToFrame($0.duration) - $0.duration) < 1e-9 })
        #expect(Set(m.comp.clips.flatMap(\.masks).map(\.id)).count == 3)
        #expect(m.comp.clips.allSatisfy { k in k.effects.allSatisfy { e in k.masks.contains { $0.id == e.mask } } })
        #expect(try remarks(m) == [])
    }

    /// Videos hardly ever end on a frame of the timeline.
    @Test func trimmedToTheEndOfItsSource() throws {
        let m = try ModelBench.open { p in
            p.media = [MediaItem(id: "m1", name: "Walk", kind: .video, path: "/nowhere/walk.mov", duration: 10.345, hasAudio: true)]
            p.mainComp.clips = [.plain("a", 0, 5, .video) { $0.media = "m1"; $0.sourceIn = 1.01 }]
        }
        m.edit("Trim") { Timeline.trim("a", atStart: false, to: 60, comp: "main", in: &$0) }
        #expect(abs(m.comp.clip("a")!.duration - 280.0 / 30) < 1e-9)
        m.edit("Trim") { Timeline.trim("a", atStart: true, to: -60, comp: "main", in: &$0) }
        #expect(abs(m.comp.clip("a")!.duration - 310.0 / 30) < 1e-9)
        #expect(try remarks(m) == [])
    }

    /// What was picked inside a clip isn't any more once it is locked; and commands leave it alone.
    @Test func lockedClipsStayAsTheyAre() throws {
        let m = try ModelBench.open { p in
            p.comps.append(Comp(id: "in", name: "In"))
            p.mainComp.clips = [.plain("a", 0, 4, .comp) { k in
                k.comp = "in"
                k.props["opacity"] = Prop(.number(0), keys: [Keyframe(0, .number(0)), Keyframe(1, .number(100))])
                k.effects = [Effect(id: "e1", type: ModelBench.effect)]
            }]
        }
        let r = PropRef("a", "opacity")
        m.select("a")
        m.copy()
        m.keys = [KeyRef(r, 1)]; m.effect = "e1"
        m.toggle(\.locked, "Lock")
        #expect(m.keys.isEmpty && m.effect == nil)
        let steps = m.done.count, was = m.project!
        m.player.seek(2)
        m.deleteSelection(); m.easyEase(); m.nest(); m.freeze(); m.setSpeed(2); m.remapTime("a"); m.pasteAttributes(motion: true); m.trimToPlayhead(atStart: true); m.split()
        #expect(m.project!.same(as: was) && m.done.count == steps)
        #expect(m.toast?.text.contains("locked") ?? false)
    }

    /// Neither is a locked clip cut because it is linked to one that is. One that shows through it is: otherwise half of it would be gone.
    @Test func lockedPartnersStayAsTheyAre() throws {
        let m = try ModelBench.open { p in
            p.media = [MediaItem(id: "m1", name: "Walk", kind: .video, path: "/nowhere/walk.mov", duration: 20, hasAudio: true)]
            p.mainComp.clips = [.plain("a", 0, 6, .video) { $0.media = "m1"; $0.link = "l1" }, .plain("s", 0, 6, .audio, lane: -1) { $0.media = "m1"; $0.link = "l1"; $0.locked = true },
                                .plain("t", 0, 6, .text, lane: 1) { $0.matte = Matte(clip: "a"); $0.locked = true }]
        }
        let was = m.project!
        m.player.seek(2)
        for (what, room, act) in [("split", 0.0, { m.split() }), ("freeze", 2, { m.freeze() }), ("insert", 20, { m.place(media: ["m1"], .insert) })] as [(String, Double, () -> Void)] {
            act()
            // (It goes along with the longer half.)
            var sound = m.comp.clip("s")
            sound?.start = 0
            #expect(sound == was.mainComp.clip("s") && m.comp.clip("a")?.end == 2, "\(what)")
            let rest = m.comp.clips.first { $0.lane == 1 && $0.id != "t" }
            #expect(rest?.start == 2 + room && rest?.end == 6 + room && rest?.locked == true && m.comp.clip(rest?.matte?.clip)?.start == 2 + room, "\(what)")
            m.undo()
            #expect(m.project!.same(as: was), "\(what)")
        }
    }

    /// The keys E and D of the library: a locked clip isn't cut and not written over; one that is cut stays whole on both sides.
    @Test func overwritingAndInserting() throws {
        let m = try ModelBench.open { p in
            p.media = [MediaItem(id: "m1", name: "Walk", kind: .video, path: "/nowhere/walk.mov", duration: 2)]
            p.mainComp.clips = [.plain("a", 0, 8) { $0.effects = [Effect(id: "e1", type: ModelBench.effect)]; $0.locked = true }, .plain("b", 8, 9) { $0.parent = "c" }, .plain("c", 9, 10),
                                .plain("t", 0, 8, .text, lane: 1) { $0.matte = Matte(clip: "a") }]
        }
        let was = m.project!
        m.player.seek(3)
        m.place(media: ["m1"], .overwrite)
        m.place(media: ["m1"], .insert)
        #expect(m.project!.same(as: was) && m.toast?.text == "“A” is locked.")
        m.editClip("a", "Unlock") { $0.locked = false }
        m.place(media: ["m1"], .overwrite)
        let row = Timeline.lane(0, of: m.comp), right = m.comp.clips.first { $0.lane == 1 && $0.id != "t" }
        #expect(row.map(\.start) == [0, 3, 5, 8, 9] && row[2].effects.count == 1 && row[2].effects[0].id != "e1")
        #expect(right?.start == 5 && right?.matte?.clip == row[2].id)
        // The last two go together, and one hung on the other.
        m.player.seek(8)
        m.edit("Longer") { $0.media[0].duration = 1 }
        m.place(media: ["m1", "m1"], .overwrite)
        #expect(m.comp.clip("b") == nil && m.comp.clip("c") == nil)
        #expect(try remarks(m) == [])
    }

    /// A picture and its song put in where the playhead stands beyond the end: both begin where the picture joins the others. Nothing else moves, or all by as much. (The
    /// song began at the playhead, and a locked one that had moved along lost what lay under it.)
    @Test(arguments: [Timeline.Placement.overwrite, .insert]) func picturesWithASongBeyondTheEnd(_ how: Timeline.Placement) throws {
        let m = try ModelBench.open { p in
            p.media = [MediaItem(id: "m1", name: "Walk", kind: .video, path: "/nowhere/walk.mov", duration: 2), MediaItem(id: "m2", name: "Song", kind: .audio, path: "/nowhere/song.wav", duration: 3)]
            p.mainComp.clips = [.plain("a", 0, 4), .plain("t", 9, 11, .text, lane: 1), .plain("s", 12, 15, .audio, lane: -1) { $0.media = "m2"; $0.locked = true }]
        }
        // (Inserting makes room: what comes later begins later then, but is as long as it was.)
        func others() -> [String] { m.comp.clips.filter { !m.selection.contains($0.id) }.map { "\($0.id) \(how == .insert ? 0 : $0.start) \($0.duration)" } }
        m.select([])
        let was = others()
        m.player.seek(8)
        m.place(media: ["m2", "m1"], how)
        let new = m.comp.clips.filter { m.selection.contains($0.id) }
        #expect(new.count == 2 && new.allSatisfy { $0.start == 4 }, "\(new.map { "\($0.kind) \($0.start)" })")
        #expect(others() == was)
        #expect(try remarks(m) == [])
    }

    /// Keyframes less than a frame apart come along as they are, and all of them are selected.
    @Test func keyframesThatAreCloseTogether() throws {
        let m = try ModelBench.open { p in
            p.mainComp.clips = [.plain("a", 0, 4) { $0.props["opacity"] = Prop(.number(0), keys: [Keyframe(0, .number(0)), Keyframe(0.01, .number(50)), Keyframe(1, .number(100))]) }, .plain("b", 4, 8)]
        }
        m.select("a")
        m.keys = Set([0, 0.01, 1].map { KeyRef(PropRef("a", "opacity"), $0) })
        m.copy()
        m.select("b")
        m.player.seek(5)
        m.paste()
        #expect(m.comp.clip("b")?.props["opacity"]?.keys.map(\.t) == [1, 1.01, 2])
        #expect(m.keys.count == 3)
    }

    /// Pasted inside the composition that one of the clips plays: that one stays out, and nothing hangs on it.
    @Test func pastedIntoItself() throws {
        let m = try ModelBench.open { p in
            p.comps.append(Comp(id: "in", name: "In"))
            p.mainComp.clips = [.plain("a", 0, 4, .comp) { $0.comp = "in" }, .plain("b", 0, 4, .text, lane: 1) { $0.parent = "a" }]
        }
        m.select(["a", "b"])
        m.copy()
        m.enter("in")
        m.paste()
        #expect(m.comp.clips.map(\.kind) == [.text] && m.comp.clips[0].parent == nil)
        #expect(try remarks(m) == [])
    }

    /// The inspector shows one clip; an effect on another can't be the one that is worked on there.
    @Test func aNewEffectOnSeveralClips() throws {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 2), .plain("b", 2, 4)] }
        m.select("a")
        m.select("b", extending: true)
        m.addEffect(ModelBench.effect)
        #expect(m.effect != nil && m.effect == m.comp.clip("b")?.effects.first?.id)
        m.deleteSelection()
        #expect(m.comp.clip("b")?.effects.isEmpty ?? false)
    }
}
