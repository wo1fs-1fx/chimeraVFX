@testable import ChimeraEditApp
import EditAgent
import EditCore
import Foundation
import Testing

/// A person, an agent and drags that are given up halfway work on a project in any order: every change is one step, undo brings back exactly
/// what was, after each one and all the way to the beginning, redo leads to the end, nothing that is selected or opened is gone, and the
/// project stays sound.
@MainActor @Suite(.serialized)
struct ModelFuzzTests {
    /// RV_FUZZ=100 looks a hundred times as long, from RV_FIRST=2000 on; RV_SEED=678 only at that one, and prints the clips after each step.
    nonisolated static let more = env("RV_FUZZ") ?? 1, first = env("RV_FIRST") ?? 0, seeds = env("RV_SEED").map { [$0] } ?? Array(first..<(first + 30 * more))
    private nonisolated static func env(_ n: String) -> Int? { ProcessInfo.processInfo.environment[n].flatMap { Int($0) } }

    @Test(arguments: seeds) func anythingInAnyOrder(_ seed: Int) throws {
        var d = Chance(seed)
        // (Not what the one before copied, so that each can be repeated alone.)
        AppModel.clipboard.clearContents()
        let m = try ModelBench.open("Fuzz", fps: d.one(of: [30.0, 25, 23.976, 29.97, 60, 12])!) { Self.fill(&$0, &d) }
        let first = m.project!
        var log: [String] = []
        try #require(Self.flaws(first) == [])
        for _ in 0..<70 {
            let before = m.project!, steps = m.done.count, ahead = m.undone.count, what = Self.act(m, &d)
            log.append(what.name)
            var wrong = Self.flaws(m.project!) + Self.flaws(m)
            let changed = !m.project!.same(as: before)
            if let n = what.steps ?? (changed ? 1 : 0) as Int?, m.done.count - steps != n { wrong.append("\(m.done.count - steps) steps instead of \(n)") }
            if what.steps == nil, m.undone.count != (changed ? 0 : ahead) { wrong.append("\(m.undone.count) steps to redo, there were \(ahead)") }
            if !["lock", "hide", "undo", "redo", "agent"].contains(where: what.name.contains) { wrong += Self.unlocked(before, m.project!) }
            if what.steps == nil, changed, d.chance(0.5) {
                let after = m.project!, picked = m.selection
                m.undo()
                if !m.project!.same(as: before) { wrong.append("undo doesn't bring back what was") }
                m.redo()
                if !m.project!.same(as: after) { wrong.append("redo doesn't bring it back") }
                if m.selection != picked { wrong.append("selected was \(picked.sorted()), after undo and redo \(m.selection.sorted())") }
            }
            if Self.seeds.count == 1 { print("\(what.name): " + m.comp.clips.map { "\($0.id) \($0.kind) \($0.lane): \($0.start)…\($0.end)\($0.locked ? " locked" : "")\($0.link.map { " " + $0 } ?? "")" }.joined(separator: " | "), "selected", m.selection.sorted()) }
            if !wrong.isEmpty { Issue.record("\(wrong.joined(separator: "; ")) — after \(log.suffix(12).joined(separator: ", "))"); return }
        }
        while !m.undone.isEmpty { m.redo() }
        let end = m.project!, n = m.done.count
        while !m.done.isEmpty { m.undo(); try #require(Self.flaws(m.project!) + Self.flaws(m) == [], "undo \(m.undone.last?.name ?? "")") }
        #expect(m.project!.same(as: first), "undone: \(log)")
        #expect(m.undone.count == n)
        while !m.undone.isEmpty { m.redo(); try #require(Self.flaws(m.project!) + Self.flaws(m) == [], "redo \(m.done.last?.name ?? "")") }
        #expect(m.project!.same(as: end), "redone: \(log)")
        // The file has all of it, and whoever reads it has nothing to put right.
        #expect(m.saveNow())
        let store = ProjectStore(), file = try store.load(first.id)
        #expect(store.remarks(first.id) + Self.flaws(file) == [])
        #expect(file.comps.map { $0.clips.map(\.id) } == end.comps.map { $0.clips.map(\.id) })
    }

    // MARK: A project with something of everything

    private static func fill(_ p: inout Project, _ d: inout Chance) {
        let e = ModelBench.effect
        p.media = [MediaItem(id: "m1", name: "Walk", kind: .video, path: "/nowhere/walk.mov", duration: 30, width: 1920, height: 1080, fps: 25, hasAudio: true),
                   MediaItem(id: "m2", name: "Song", kind: .audio, path: "/nowhere/song.wav", duration: 200),
                   MediaItem(id: "m3", name: "Sea", kind: .image, path: "/nowhere/sea.png", width: 800, height: 600)]
        var inner = Comp(id: "inner", name: "Inner", width: 1280, height: 720, fps: p.mainComp.fps)
        let at = inner.snapToFrame
        inner.clips = [.plain("i1", 0, at(2)), .plain("i2", at(2), at(5), .text), .plain("i3", at(1), at(3), .shape, lane: 1) { $0.parent = "i2" }]
        var c = p.mainComp, t = 0.0
        for i in 0..<(2 + d.roll(4)) {
            let kind = d.one(of: [ClipKind.video, .image, .solid, .comp, .text])!, long = c.snapToFrame(d.roll(0.4, 6))
            c.clips.append(.plain("a\(i)", t, t + long, kind) { k in
                k.media = kind == .video ? "m1" : (kind == .image ? "m3" : nil)
                k.comp = kind == .comp ? "inner" : nil
                if kind == .video { k.sourceIn = c.snapToFrame(d.roll(0, 10)) }
                k.masks = d.chance(0.5) ? [Mask(id: "k\(i)")] : []
                k.effects = [Effect(id: "e\(i)", type: e, mask: k.masks.first?.id)]
                k.props["opacity"] = Prop(.number(100), keys: [Keyframe(0, .number(0)), Keyframe(c.snapToFrame(long / 2), .number(100))])
                if i > 0, d.chance(0.4) { k.transitionIn = Transition(type: "dissolve", duration: 0.3) }
            })
            t += long
        }
        t = c.snapToFrame(t)
        for i in 0..<(1 + d.roll(4)) {
            let a = c.snapToFrame(d.roll(0, max(0.1, t - 1))), lane = 1 + i
            c.clips.append(.plain("b\(i)", a, a + c.snapToFrame(d.roll(0.3, 4)), d.one(of: [.text, .shape, .null, .adjustment])!, lane: lane) { k in
                if d.chance(0.4) { k.parent = i > 0 ? "b\(i - 1)" : "a0" }
                if d.chance(0.3) { k.matte = Matte(clip: "a0") }
                k.duration = max(c.frame, c.snapToFrame(k.duration))
            })
        }
        c.clips.append(.plain("s1", 0, c.snapToFrame(max(1, t)), .audio, lane: -1) { $0.media = "m2" })
        c.markers = [Marker(id: "m4", t: c.snapToFrame(1))] + (1...9).map { Marker(id: "q\($0)", t: c.snapToFrame(Double($0) * 0.7), kind: .beat) }
        p.mainComp = c
        p.comps.append(inner)
        p.counter = 100
    }

    // MARK: What can happen

    /// What is done how often.
    private static let work = "select 8, select several 2, seek 9, split 5, split all, delete 2, delete ripple, trim 3, nudge 2, nudge an edge 2, slip, lanes 2, hide, lock, lock lane, speed 2, freeze 4, nest 2, enter 3, leave 2, duplicate, copy 2, paste 3, cut, effect, double effect, work on 2, mask, marker, media 3, library 6, type 3, reverse, transition 2, keys 4, key 2, stopwatch, set, ease 2, curve, reverse keys, move keys 2, detach, parent, matte, range, delete range, delete leaving a gap 2, gap, close gaps, edge to the playhead 2, move to the playhead, paste effects, unnest, link, fit cuts, undo 3, redo 4, agent, drag 9"
        .components(separatedBy: ", ").flatMap { w -> [String] in
            let n = w.split(separator: " ").last.flatMap { Int($0) }
            return Array(repeating: n == nil ? w : w.components(separatedBy: " ").dropLast().joined(separator: " "), count: n ?? 1)
        }

    /// Something by chance. `steps` when it isn't one step for a change and none otherwise.
    private static func act(_ m: AppModel, _ d: inout Chance) -> (name: String, steps: Int?) {
        // (What a click in the inspector does isn't possible on a locked clip.)
        let c = m.comp, any = d.one(of: c.clips), k = m.clip.flatMap { m.isLocked($0) ? nil : $0 }, what = d.one(of: work)!, yes = d.chance(0.5)
        let opacity = k.map { PropRef($0.id, "opacity") }
        if ["keys", "ease", "curve", "reverse keys", "move keys"].contains(what), let k, let r = opacity {
            m.keys = Set((k.stored(r)?.keys ?? []).filter { _ in d.chance(0.7) }.map { KeyRef(r, $0.t) })
        }
        switch what {
        case "select": if let any { m.select(any.id, extending: yes); return ("select \(yes ? "+" : "")\(any.id)", nil) }
        case "select several": m.select(Set(c.clips.filter { _ in d.chance(0.5) }.map(\.id))); return ("select \(m.selection.sorted())", nil)
        case "seek":
            // Mostly over something, often exactly at its start.
            let x = (yes ? m.clip : nil) ?? any
            m.player.seek(d.chance(0.2) ? d.roll(0, c.duration + 0.5) : (x.map { d.chance(0.2) ? $0.start : d.roll($0.start, $0.end) } ?? 0))
            return ("seek \(m.player.time)", nil)
        case "split": m.split()
        case "split all": m.split(all: true)
        case "delete": m.deleteSelection()
        case "delete ripple": m.deleteSelection(ripple: true)
        case "trim": m.trimToPlayhead(atStart: yes); return ("trim the \(yes ? "start" : "end")", nil)
        case "nudge": let n = d.roll(21) - 10; m.nudge(n); return ("nudge \(n)", nil)
        case "nudge an edge": if let k { m.edge = ClipEdge(k.id, atStart: yes, rolls: d.chance(0.5)); let n = d.roll(41) - 20; m.nudge(n); return ("nudge the \(yes ? "start" : "end") of \(k.id) \(n)\(m.edge?.rolls ?? false ? ", with the cut" : "")", nil) }
        case "slip": m.timeline.tool = .slip; defer { m.timeline.tool = .select }; let n = d.roll(41) - 20; m.nudge(n); return ("slip \(n)", nil)
        case "lanes": m.moveLanes(yes ? 1 : -1); return ("lanes \(yes ? 1 : -1)", nil)
        case "hide": m.toggle(\.enabled, "Hide")
        case "lock": m.toggle(\.locked, "Lock")
        case "lock lane": if let l = d.one(of: Timeline.lanes(c)) { m.editComp("Lane") { $0.lanes[l, default: Lane()].locked.toggle() }; return ("lock lane \(l)", nil) }
        case "speed": let s = d.one(of: [0.5, 2, 0.77, 1, 3.3])!; m.setSpeed(s); return ("speed \(s)", nil)
        case "freeze": m.freeze(yes ? 2 : 0.5)
        case "nest": m.nest()
        case "enter": if let x = c.clips.first(where: { $0.kind == .comp && ($0.id == m.lead || yes) })?.comp { m.enter(x); return ("enter \(x)", nil) }
        case "leave": let n = d.roll(m.trail.count + 1); m.leave(to: n); return ("leave \(n)", nil)
        case "duplicate": m.duplicate()
        case "copy": m.copy()
        case "paste": m.paste()
        case "cut": m.cut()
        case "effect": m.addEffect(ModelBench.effect)
        case "double effect": if let k, let e = d.one(of: k.effects)?.id { m.duplicateEffect(e, on: k.id); return ("double \(e)", nil) }
        case "work on": if let k { m.effect = d.one(of: k.effects)?.id; m.mask = d.one(of: k.masks)?.id; return ("work on \(m.effect ?? "no effect") \(m.mask ?? "no mask")", nil) }
        case "mask": if let k { m.addMask(.ellipse, on: k.id) }
        case "marker": m.addMarker()
        case "media":
            let how = d.one(of: [Timeline.Placement.free, .insert, .overwrite, .append])!, ids = ["m1", "m2", "m3"].filter { _ in d.chance(0.5) }
            m.place(media: ids, how)
            return ("\(how) \(ids)", nil)
        case "library":
            let r = PresetRegistry.shared, on = d.chance(0.5) ? any.map { Place.clip($0.id) } : nil
            let item = d.one(of: [LibraryItem.title(d.one(of: r.titles)!.id), .motion(d.one(of: r.motions)!.id), .stack(d.one(of: r.stacks)!.id), .element(d.one(of: ["text", "star", "solid", "adjustment", "null"])!), .media("m\(1 + d.roll(3))")])!
            let at = d.one(of: [Place.playhead, .picture(Vec2(d.roll(-300, 300), 50)), .lane(d.roll(5) - 1, c.snapToFrame(d.roll(0, c.duration)), yes ? .insert : .free)])!, onClips = m.clips(for: item) == nil
            m.use(item, at: onClips ? on ?? .playhead : at)
            return ("\(item) \(onClips ? on ?? .playhead : at)", nil)
        case "type":
            let words = d.one(of: ["", " ", "A", "Two\nlines", "Many more words than there were before", "5"])!
            if let t = k?.kind == .text ? k : d.one(of: c.clips.filter { $0.kind == .text && !m.isLocked($0) }) { m.select(t.id); m.set(PropRef(t.id, "text"), .text(words)); return ("type “\(words)” in \(t.id)", nil) }
        case "reverse": m.reverse()
        case "transition": m.addTransition(EffectRegistry.shared.all.first { $0.kind == .transition }!.id, at: m.transitionPlaces)
        case "keys": return ("\(m.keys.count) keys", nil)
        case "key": if let r = opacity { m.toggleKey(r) }
        case "stopwatch": if let r = opacity { m.toggleAnimation(yes ? r : PropRef(r.clip, "scale")) }
        case "set": if let r = opacity { m.set(r, .number(d.roll(0, 100).rounded())) }
        case "ease": m.easyEase()
        case "curve": m.setCurve(d.one(of: Easing.all)!)
        case "reverse keys": m.reverseKeys()
        case "move keys": if !m.keys.isEmpty { let by = d.roll(-1, 1); m.moveKeys(by: by, from: m.keys, gesture: "move keys"); m.endGesture(); return ("move keys by \(by)", nil) }
        case "detach": m.detachAudio()
        case "parent": if let k, let any, !loop(k.id, any.id, c, \.parent) { m.editClip(k.id, "Parent") { $0.parent = any.id }; return ("parent \(k.id) \(any.id)", nil) }
        case "matte": if let k, let any, !loop(k.id, any.id, c, \.matte?.clip) { m.editClip(k.id, "Matte") { $0.matte = Matte(clip: any.id) }; return ("matte \(k.id) \(any.id)", nil) }
        case "range": m.setRange(start: .some(yes ? m.player.time : nil), end: d.chance(0.5) ? .some(m.player.time + d.roll(0.1, 3)) : .none)
        case "delete range": m.deleteRange()
        case "delete leaving a gap": m.deleteLeavingGap()
        case "gap": m.addGap(d.roll(0.05, 2))
        case "close gaps": m.closeGaps(Timeline.lanes(c))
        case "edge to the playhead": if let k { m.edge = ClipEdge(k.id, atStart: yes, rolls: d.chance(0.5)); m.trimEdgeToPlayhead(); return ("the \(yes ? "start" : "end") of \(k.id) to the playhead\(m.edge?.rolls ?? false ? ", with the cut" : "")", nil) }
        case "move to the playhead": m.moveToPlayhead(atStart: yes)
        case "paste effects": m.pasteAttributes(motion: yes)
        case "unnest": m.unnest()
        case "link": m.setLinked(yes)
        case "fit cuts": m.fitCuts()
        case "undo": let n = m.done.isEmpty ? 0 : -1; m.undo(); return ("undo", n)
        case "redo": let n = m.undone.isEmpty ? 0 : 1; m.redo(); return ("redo", n)
        case "agent": m.meanwhile(who: "Agent") { agent(&$0, c.id, any?.id) }
        default: return drag(m, &d)
        }
        return (what, nil)
    }

    /// (The inspector doesn't offer what would make a circle.)
    private static func loop(_ a: ID, _ b: ID, _ c: Comp, _ next: (Clip) -> ID?) -> Bool {
        var x: ID? = b, n = 0
        while let i = x, n < 100 { if i == a { return true }; x = c.clip(i).flatMap(next); n += 1 }
        return false
    }

    private static func agent(_ p: inout Project, _ comp: ID, _ id: ID?) -> (Bool, String) {
        let new = p.newID("c")
        _ = p.edit(comp) { c in Timeline.place(.plain(new, 0, 1, .text, lane: 1), .free, in: &c); if let i = c.index(id) { c.clips[i].name += "!" } }
        return (true, "Title")
    }

    /// Clips are dragged or trimmed; sometimes an agent comes in between, sometimes it is given up.
    private static func drag(_ m: AppModel, _ d: inout Chance) -> (name: String, steps: Int?) {
        guard let k = m.clip, !m.isLocked(k) else { return ("-", nil) }
        let ids = Set(m.clips.filter { !m.isLocked($0) }.map(\.id)), comp = m.compID, g = "drag \(m.revision)", move = d.chance(0.6), before = m.project!, steps = m.done.count, ahead = m.undone.count
        var name = move ? "drag" : "drag an edge", agents = 0
        for _ in 0...d.roll(4) {
            let by = d.roll(-3, 3), lanes = d.roll(3) - 1, start = d.chance(0.5)
            m.drag("Drag", g) { p in
                if move { Timeline.move(ids, by: by, lanes: lanes, comp: comp, in: &p) } else { Timeline.trim(k.id, atStart: start, to: (start ? k.start : k.end) + by, comp: comp, in: &p) }
            }
            if m.gesture != nil, d.chance(0.1) { m.meanwhile(who: "Agent") { agent(&$0, comp, k.id) }; agents += 1; name += " + agent" }
        }
        let mid = m.project!
        if d.chance(0.3) {
            m.cancelGesture()
            name += ", given up"
            if agents == 0, !m.project!.same(as: before) || m.undone.count != ahead { name += " BUT CHANGED"; return (name, 99) }
            return (name, agents)
        }
        m.endGesture()
        if !m.project!.same(as: mid) { return (name + " CHANGED AT THE END", 99) }
        // The agent's changes and the drag, if that left something.
        return (name, agents == 0 ? nil : agents + (m.done.count - steps == agents ? 0 : 1))
    }

    // MARK: What must hold

    /// What is wrong with a project.
    private static func flaws(_ p: Project) -> [String] {
        var out: [String] = []
        func twice(_ what: String, _ ids: [ID]) { for (id, n) in Dictionary(ids.map { ($0, 1) }, uniquingKeysWith: +) where n > 1 { out.append("\(what) \(id) is there \(n) times") } }
        let clips = p.comps.flatMap(\.clips)
        twice("composition", p.comps.map(\.id)); twice("file", p.media.map(\.id)); twice("clip", clips.map(\.id))
        twice("effect", clips.flatMap(\.effects).map(\.id)); twice("mask", clips.flatMap(\.masks).map(\.id)); twice("marker", p.comps.flatMap(\.markers).map(\.id))
        for c in p.comps {
            for k in c.clips {
                if let x = k.parent, c.clip(x) == nil { out.append("\(k.id) follows \(x), which is gone") }
                if let x = k.matte?.clip, c.clip(x) == nil { out.append("\(k.id) has \(x) as its matte, which is gone") }
                if let x = k.comp, p.comp(x) == nil || p.comp(x, contains: c.id) { out.append("\(k.id) can't play \(x)") }
                if let x = k.media, p.item(x) == nil { out.append("\(k.id) plays \(x), which is gone") }
                for e in k.effects { if let x = e.mask, k.mask(x) == nil { out.append("\(e.id) keeps to \(x), which is gone") } }
                if k.parent.map({ loop(k.id, $0, c, \.parent) }) ?? false { out.append("\(k.id) follows itself") }
                if k.matte.map({ loop(k.id, $0.clip, c, \.matte?.clip) }) ?? false { out.append("\(k.id) shows through itself") }
                if k.duration < c.frame * 0.99 || k.start < -1e-9 { out.append("\(k.id) goes from \(k.start) to \(k.end)") }
                if abs(c.snapToFrame(k.start) - k.start) > 1e-6 { out.append("\(k.id) starts between two frames, at \(k.start)") }
                if abs(c.snapToFrame(k.duration) - k.duration) > 1e-6 { out.append("\(k.id) is \(k.duration) long") }
                for q in k.props.values where zip(q.keys, q.keys.dropFirst()).contains(where: { $0.t >= $1.t }) { out.append("keyframes of \(k.id) are out of order") }
            }
            for l in Timeline.lanes(c) {
                let row = Timeline.lane(l, of: c)
                for (a, b) in zip(row, row.dropFirst()) where b.start < a.end - c.frame / 2 { out.append("\(a.id) and \(b.id) lie over each other on lane \(l)") }
            }
            var t = 0.0
            if c.magnetic { for k in Timeline.lane(0, of: c) { if abs(k.start - t) > c.frame / 2 { out.append("a gap before \(k.id)") }; t = k.end } }
        }
        return out
    }

    /// Locked clips that aren't what they were. (They can go along when others close up, what they followed can go, they are linked to the half
    /// that is above them when that is cut, and they are cut along with what they show through: that can't be seen. Whose parent goes stays where it is
    /// seen, and what gave its shape to a clip that goes stays unseen.)
    private static func unlocked(_ a: Project, _ b: Project) -> [String] {
        let now = Dictionary(b.comps.flatMap(\.clips).map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x }), file = JSONEncoder()
        file.outputFormatting = .sortedKeys
        // (Of a nested clip that was taken apart only what was seen of it is left.)
        return a.comps.filter { b.comp($0.id) != nil }.flatMap { c in c.clips.filter { $0.locked || c.lane($0.lane).locked } }.compactMap { k in
            guard var n = now[k.id] else { return "\(k.id) was locked and is gone" }
            // (A sound stays in step with the picture it is linked to, and a matte with what it shapes. When that moves up so far that the other
            // one would begin before the timeline does, it loses that part, also when it is locked: see Timeline.moved. But nothing else.)
            var k = k
            if n.start < 1e-6, n.duration < k.duration {
                let at = k.start
                k = Timeline.trimmed(k, start: k.end - n.duration, end: k.end)
                k.start = at; k.duration = n.duration
                if abs(k.sourceIn - n.sourceIn) < 1e-6 { k.sourceIn = n.sourceIn }
            }
            if n.parent != k.parent { for s in ["position", "scale", "rotation", "rotationX", "rotationY", "skew"] { n.props[s] = k.props[s] } }
            if let shaped = a.comps.lazy.flatMap(\.clips).first(where: { $0.matte?.clip == k.id }), now[shaped.id] == nil { n.enabled = k.enabled; n.props["opacity"] = k.props["opacity"] }
            n.start = k.start; n.lane = k.lane; n.parent = k.parent; n.matte = k.matte; n.link = k.link
            if let m = k.matte?.clip, let old = a.comps.lazy.compactMap({ $0.clip(m) }).first, now[m]?.duration != old.duration { return nil }
            // (As the file says it: what goes along in two steps can have times that are others in their last digits.)
            return n == k || (try? file.encode(n) == file.encode(k)) ?? false ? nil : "\(k.id) was locked and has changed: \(difference(k, n))"
        }
    }

    /// What two clips differ in, as the file says it.
    private static func difference(_ a: Clip, _ b: Clip) -> String {
        let x = JSON.from(a).object ?? [:], y = JSON.from(b).object ?? [:]
        return Set(x.keys).union(y.keys).sorted().filter { x[$0] != y[$0] }.map { "\($0): \(x[$0]?.string() ?? "nothing") → \(y[$0]?.string() ?? "nothing")" }.joined(separator: ", ")
    }

    /// What the model remembers and isn't there.
    private static func flaws(_ m: AppModel) -> [String] {
        var out: [String] = []
        let c = m.comp, ids = Set(c.clips.map(\.id)), k = m.clip
        if !m.selection.isSubset(of: ids) { out.append("gone but selected: \(m.selection.subtracting(ids))") }
        if m.lead.map({ !m.selection.contains($0) }) ?? !m.selection.isEmpty { out.append("the inspector shows \(m.lead ?? "nothing"), selected is \(m.selection)") }
        if let e = m.effect, k?.effect(e) == nil { out.append("works on the effect \(e)") }
        if let x = m.mask, k?.mask(x) == nil { out.append("works on the mask \(x)") }
        if let x = m.marker, !c.markers.contains(where: { $0.id == x }) { out.append("marker \(x)") }
        if let t = m.transition, (t.atStart ? c.clip(t.clip)?.transitionIn : c.clip(t.clip)?.transitionOut) == nil { out.append("transition of \(t.clip)") }
        for r in m.keys where c.clip(r.prop.clip)?.stored(r.prop)?.keyIndex(at: r.t) == nil { out.append("keyframe at \(r.t) of \(r.prop.clip)") }
        for x in m.trail where m.project?.comp(x) == nil { out.append("inside \(x)") }
        let all = Set(m.project!.comps.flatMap(\.clips).map(\.id))
        if !m.timeline.opened.isSubset(of: all) { out.append("opened: \(m.timeline.opened.subtracting(all))") }
        if m.gesture != nil || m.base != nil { out.append("still dragging") }
        return out
    }
}
