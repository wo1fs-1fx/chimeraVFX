import AppKit
import EditAgent
import EditCore
import EditRender
import Foundation

// Everything people do to clips. Panels, menus and shortcuts all call these.

// MARK: - Values and keyframes

extension AppModel {
    /// The clips a change to a property applies to: the one shown, and the other selected ones that have the same property and aren't locked.
    func targets(_ r: PropRef) -> [PropRef] {
        guard selection.count > 1, selection.contains(r.clip), let from = comp.clip(r.clip) else { return [r] }
        var out = [r]
        for k in clips where k.id != r.clip && !isLocked(k) {
            switch r.owner {
            case .clip: if k.spec(r.id) != nil { out.append(PropRef(k.id, r.id)) }
            case .effect(let e): if let type = from.effect(e)?.type, let twin = k.effects.first(where: { $0.type == type }) { out.append(PropRef(k.id, r.id, .effect(twin.id))) }
            default: break
            }
        }
        return out
    }

    /// Whether a property may be changed. When its clip is locked it says so.
    func isFree(_ r: PropRef) -> Bool { comp.clip(r.clip).map { !unlocked([$0]).isEmpty } ?? false }

    /// Half a frame: keyframes this close to the playhead are at the playhead.
    var tolerance: Double { comp.frame * 0.51 }

    /// Sets a property the way After Effects does: with keyframes on it, at the playhead; otherwise for the whole clip. The other selected
    /// clips get the same value; of a point only the number that is meant (`part`), so that each keeps its other one. What changes by
    /// something (`Held.change`) changes for each of them from where it is.
    func set(_ r: PropRef, _ v: Value, part: Int? = nil, gesture: String? = nil) {
        let list = targets(r), near = tolerance, by = Held.change
        editComp("Change \(comp.clip(r.clip)?.spec(r)?.name ?? "Setting")", gesture: gesture) { c in
            for o in list {
                guard let i = c.index(o.clip), let s = c.clips[i].spec(o) else { continue }
                var p = c.clips[i].prop(o)
                let t = localTime(c.clips[i]), path = p.followsPath(s), was = p.keyed(at: t, path: path), wish = o == r ? v : v.passed(on: was, part, by), new = s.coerce(wish) ?? wish
                if p.keys.isEmpty { p.value = new } else { p.setKey(t, new, path: path, tolerance: near) }
                c.clips[i].store(o, p)
                if o.id == "text", o.owner == .clip { c.clips[i].says(new.text, before: was.text) }
            }
        }
    }

    /// Changes what is stored for a property: keyframes, expression, split dimensions.
    func change(_ r: PropRef, _ name: String, gesture: String? = nil, _ f: (inout Prop) -> Void) {
        editClip(r.clip, name, gesture: gesture) { k in
            var p = k.prop(r)
            f(&p)
            k.store(r, p)
        }
    }

    /// The keyframe of a property at the playhead.
    func key(_ r: PropRef) -> KeyRef? {
        guard let k = comp.clip(r.clip), let p = k.stored(r), let i = p.keyIndex(at: localTime(k), tolerance: tolerance) else { return nil }
        return KeyRef(r, p.keys[i].t)
    }

    /// The diamond: adds a keyframe at the playhead, which changes nothing by itself, or removes the one that is there.
    func toggleKey(_ r: PropRef) {
        guard isFree(r) else { return }
        let near = tolerance, there = key(r) != nil
        for r in targets(r) {
            guard let k = comp.clip(r.clip) else { continue }
            let t = localTime(k), path = k.followsPath(r)
            change(r, there ? "Remove Keyframe" : "Add Keyframe", gesture: "key") { p in
                if there { if let i = p.keyIndex(at: t, tolerance: near) { p.removeKey(i) } } else { p.insertKey(t, path: path, tolerance: near) }
            }
        }
        endGesture()
        if !there, let k = comp.clip(r.clip), !timeline.opened.contains(k.id) { timeline.opened.insert(k.id) }
    }

    /// The stopwatch: starts animating with a first keyframe, or removes them all and keeps the value that shows now.
    func toggleAnimation(_ r: PropRef) {
        guard let k = comp.clip(r.clip), isFree(r) else { return }
        if k.stored(r)?.keys.isEmpty ?? true { toggleKey(r); return }
        for r in targets(r) {
            guard let k = comp.clip(r.clip), let s = k.spec(r) else { continue }
            // An expression stays, and goes on from there: the value is the one it starts from, not the one it makes of it.
            let t = localTime(k), path = k.followsPath(r)
            change(r, "Remove Keyframes", gesture: "clear") { $0.value = s.limited($0.keyed(at: t, path: path)); $0.keys = [] }
        }
        endGesture()
    }

    func setExpression(_ r: PropRef, _ code: String?) {
        guard isFree(r) else { return }
        let c = code?.trimmingCharacters(in: .whitespacesAndNewlines)
        change(r, c?.isEmpty ?? true ? "Remove Expression" : "Set Expression") { $0.expression = c?.isEmpty ?? true ? nil : c }
    }

    func reset(_ list: [PropRef], _ name: String = "Reset") {
        let all = list.flatMap { targets($0) }
        editComp(name) { c in for r in all { if let i = c.index(r.clip) { c.clips[i].store(r, nil) } } }
    }

    /// ⌥K: a keyframe at the playhead for the settings whose rows show under the selected clips, or for all that have some. A clip that doesn't
    /// move yet gets them for its place, size, turn and opacity.
    func addKeys() {
        let list = keyable(), near = tolerance, shown = timeline.shown
        guard !list.isEmpty else { return }
        editComp("Add Keyframes") { c in
            for k in list {
                guard let i = c.index(k.id) else { continue }
                var all = timeline.opened.contains(k.id) ? (shown ?? []).map { PropRef(k.id, $0) }.filter { k.spec($0) != nil } : []
                if all.isEmpty { all = k.animated.filter { !k.prop($0).keys.isEmpty } }
                if all.isEmpty { all = (k.kind.isVisual ? ["position", "scale", "rotation", "opacity"] : ["volume"]).map { PropRef(k.id, $0) }.filter { k.spec($0) != nil } }
                for r in all {
                    var p = c.clips[i].prop(r)
                    p.insertKey(localTime(k), path: k.followsPath(r), tolerance: near)
                    c.clips[i].store(r, p)
                }
            }
        }
        timeline.opened.formUnion(list.map(\.id))
    }

    /// The selected clips that can get a keyframe at the playhead. When there are none it says why.
    private func keyable() -> [Clip] {
        let list = changeable(clips, hint: "Select a clip first.").filter { $0.contains(player.time) }
        if list.isEmpty, clips.contains(where: { !isLocked($0) }) { say("Move the playhead onto the clip first.") }
        return list
    }

    /// ⌥P, ⌥R, ⌥T, ⌥A: a keyframe of one setting at the playhead for all selected clips. Where each of them has one there already, it goes.
    func toggleKeys(_ id: String) {
        let all = keyable(), list = all.filter { $0.spec(id) != nil }, there = hasKeys(id), near = tolerance
        guard !list.isEmpty else { if !all.isEmpty { sayMissing(id, all) }; return }
        editComp(there ? "Remove Keyframe" : "Add Keyframe") { c in
            for k in list {
                guard let i = c.index(k.id) else { continue }
                let r = PropRef(k.id, id), t = localTime(k)
                var p = c.clips[i].prop(r)
                if !there { p.insertKey(t, path: k.followsPath(r), tolerance: near) } else if let n = p.keyIndex(at: t, tolerance: near) { p.removeKey(n) }
                c.clips[i].store(r, p)
            }
        }
        timeline.opened.formUnion(list.map(\.id))
        // (While only some rows show, its row comes to them.)
        timeline.shown?.insert(id)
    }

    /// These clips have no such setting: a null isn't seen, a sound lies nowhere.
    func sayMissing(_ id: String, _ all: [Clip]) {
        say("\(all.count == 1 ? "“\(all[0].title)” has" : "These clips have") no \(ClipProps.transform.first { $0.id == id }?.name.lowercased() ?? id).")
    }

    /// True when all selected clips under the playhead have a keyframe of a setting there.
    func hasKeys(_ id: String) -> Bool {
        let list = clips.filter { $0.spec(id) != nil && $0.contains(player.time) && !isLocked($0) }
        return !list.isEmpty && list.allSatisfy { key(PropRef($0.id, id)) != nil }
    }

    /// Goes to the next or previous keyframe: of one property, or of all that show of the selected clips. (With nothing selected, of the clips
    /// whose rows are open.)
    func jumpKey(_ r: PropRef?, _ direction: Int) {
        let near = tolerance, now = player.time, ids = r.map { [$0.clip] } ?? (selection.isEmpty ? timeline.opened : selection)
        let times = comp.clips.filter { ids.contains($0.id) }.flatMap { k -> [Double] in
            var all = r.map { [$0] } ?? k.animated
            if r == nil, let s = timeline.shown, timeline.opened.contains(k.id) { let some = all.filter { $0.owner == .clip && s.contains($0.id) }; if !some.isEmpty { all = some } }
            return all.flatMap { k.prop($0).keys.map(\.t).filter { $0 > -near && $0 < k.duration + near } }.map { k.start + $0 }
        }
        if let t = direction > 0 ? times.filter({ $0 > now + near }).min() : times.filter({ $0 < now - near }).max() { player.seek(t) }
    }

    // MARK: Selected keyframes

    /// The selected keyframes, sorted into their properties: which clip, which property, and which keyframes of it.
    var keyGroups: [(prop: PropRef, indexes: [Int])] {
        // Several views ask after every change, and with thousands of keyframes it takes a moment.
        let now = revision, id = compID, keys = keys
        if let g = grouped, g.revision == now, g.comp == id, g.keys == keys { return g.list }
        let c = comp, list = Dictionary(grouping: keys, by: \.prop).compactMap { r, list -> (prop: PropRef, indexes: [Int])? in
            guard let p = c.clip(r.clip)?.stored(r) else { return nil }
            let i = list.compactMap { p.keyIndex(at: $0.t) }.sorted()
            return i.isEmpty ? nil : (r, i)
        }
        grouped = (now, id, keys, list)
        return list
    }

    /// What F9 and its siblings change: the selected keyframes, or without any those of the selected clips that the inspector shows as
    /// being here, like the one just set.
    var easable: [(prop: PropRef, indexes: [Int])] {
        if !keys.isEmpty { return keyGroups }
        let near = tolerance
        return clips.filter { !isLocked($0) }.flatMap { k in k.animated.compactMap { r in k.prop(r).keyIndex(at: localTime(k), tolerance: near).map { (r, [$0]) } } }
    }

    /// Changes the eases of `easable`. Where their rows don't show, nothing would seem to happen: a line says what did.
    private func ease(_ name: String, _ f: (inout Prop, [Int], Bool) -> Void) {
        let list = easable, unseen = keys.isEmpty ? list.filter { !timeline.opened.contains($0.prop.clip) } : []
        editKeys(name, list, f)
        let names = unseen.reduce(into: [String]()) { n, g in if let s = comp.clip(g.prop.clip)?.title(g.prop), !n.contains(s) { n.append(s) } }
        if !names.isEmpty { say("\(name) for \(names.count > 3 ? "\(names.count) settings" : names.joined(separator: ", ")).") }
    }

    /// Changes the selected keyframes, or others, property by property.
    func editKeys(_ name: String, _ some: [(prop: PropRef, indexes: [Int])]? = nil, gesture: String? = nil, _ f: (inout Prop, [Int], Bool) -> Void) {
        let groups = some ?? keyGroups
        guard !groups.isEmpty else { return }
        editComp(name, gesture: gesture) { c in
            for g in groups {
                guard let i = c.index(g.prop.clip) else { continue }
                var p = c.clips[i].prop(g.prop)
                f(&p, g.indexes, p.followsPath(c.clips[i].spec(g.prop)))
                c.clips[i].store(g.prop, p)
            }
        }
    }

    /// F9.
    func easyEase(into: Bool = true, out: Bool = true) {
        ease(into && out ? "Easy Ease" : (into ? "Easy Ease In" : "Easy Ease Out")) { p, list, _ in for i in list { p.easyEase(i, into: into, out: out) } }
    }

    func setSides(_ side: Keyframe.Side) {
        ease(side == .hold ? "Hold Keyframes" : (side == .linear ? "Linear Keyframes" : "Smooth Keyframes")) { p, list, _ in
            for i in list { p.setSide(i, into: side == .hold ? nil : side, out: side) }
        }
    }

    /// Gives the moves between the selected keyframes a named curve; with a single keyframe, the move that leads to it (or away from the first).
    func setCurve(_ c: EaseCurve) {
        ease("\(c.name) Curve") { p, list, path in
            let set = Set(list)
            var segments = list.filter { set.contains($0 + 1) }
            if segments.isEmpty { segments = list.map { $0 == 0 ? 0 : $0 - 1 } }
            for i in segments { p.setCurve(i, c, path: path) }
        }
    }

    func deleteKeys(named name: String = "Delete Keyframes") {
        editKeys(name) { p, list, _ in for i in list.reversed() { p.removeKey(i) } }
        keys = []
    }

    /// Turns the selected keyframes of each property around, from the first to the last of them; with a single one, all of the property.
    func reverseKeys() {
        let groups = keyGroups
        func part(_ list: [Int]) -> ClosedRange<Int>? { list.count > 1 ? list[0]...list[list.count - 1] : nil }
        editKeys("Reverse Keyframes") { p, list, path in p.reverseKeys(path: path, part(list)) }
        keys = Set(groups.flatMap { g -> [KeyRef] in
            let all = comp.clip(g.prop.clip)?.prop(g.prop).keys ?? [], turned = part(g.indexes)
            return all.indices.filter { turned?.contains($0) ?? true }.map { KeyRef(g.prop, all[$0].t) }
        })
    }

    /// The selected keyframes of a path that lie between two others: the movement can run through them.
    private var rovable: [(prop: PropRef, indexes: [Int])] {
        keyGroups.compactMap { g in
            guard let k = comp.clip(g.prop.clip), k.followsPath(g.prop) else { return nil }
            let last = k.prop(g.prop).keys.count - 1, some = g.indexes.filter { $0 > 0 && $0 < last }
            return some.isEmpty ? nil : (g.prop, some)
        }
    }
    var canRove: Bool { !rovable.isEmpty }

    /// Spreads them in time so that the movement passes them at an even speed. They stay selected, at their new times.
    func rove() {
        let all = keyGroups
        editKeys("Rove Across Time", rovable) { p, list, _ in p.rove(list) }
        keys = Set(all.flatMap { g -> [KeyRef] in
            let now = comp.clip(g.prop.clip)?.prop(g.prop).keys ?? []
            return g.indexes.filter(now.indices.contains).map { KeyRef(g.prop, now[$0].t) }
        })
    }

    /// Moves the selected keyframes in time by a number of seconds (from where they were when the drag began).
    func moveKeys(by dt: Double, from start: Set<KeyRef>, gesture: String) {
        let c0 = comp, rate = c0.rate, groups = Dictionary(grouping: start, by: \.prop)
        // The first one goes to a frame and the others keep their distance, also where it is less than a frame.
        let first = groups.compactMap { r, list in c0.clip(r.clip).flatMap { k in list.map { k.start + $0.t }.min() } }.min() ?? 0
        func snapped(_ t: Double) -> Double { rate.time(ofFrame: rate.nearestFrame(t)) }
        let by = snapped(first + dt) - first
        func landed(_ t: Double, _ start: Double) -> Double { let x = start + t + by, s = snapped(x); return (abs(s - x) < 0.0005 ? s : x) - start }
        let moved = drag("Move Keyframes", gesture) { p -> Set<KeyRef> in
            var moved: Set<KeyRef> = []
            p.edit(c0.id) { c in
                for (r, list) in groups {
                    guard let i = c.index(r.clip) else { continue }
                    let q = c.clips[i].prop(r), from = c.clips[i].start
                    let times = Dictionary(list.compactMap { k in q.keyIndex(at: k.t).map { ($0, landed(q.keys[$0].t, from)) } }, uniquingKeysWith: { a, _ in a })
                    c.clips[i].store(r, q.retimed(times, near: 0.51 / rate.value))
                    for t in times.values { moved.insert(KeyRef(r, t)) }
                }
            }
            return moved
        }
        // (None when another change came in between: then those that are selected stay it.)
        if let moved { keys = moved }
    }
}

private extension Value {
    /// What another clip gets of this value: only one number of a point, or what changes a number instead of the number.
    func passed(on own: Value, _ part: Int?, _ by: ((Double) -> Double)?) -> Value {
        switch (self, own) {
        case (.number, .number(let o)): return by.map { .number($0(o)) } ?? self
        case (.point(let v), .point(let o)): return .point(Vec2(part == 1 ? o.x : by?(o.x) ?? v.x, part == 0 ? o.y : by?(o.y) ?? v.y))
        default: return self
        }
    }
}

extension Prop {
    /// The same animation with some keyframes at other times, and without some. Those that move together keep their shape: eases follow the new
    /// distances. Others that are in the way of a moved one are replaced by it.
    func retimed(_ times: [Int: Double], near: Double, without: Set<Int> = []) -> Prop {
        var p = self, gone = without, n = 0
        let old = keys, landing = times.values.sorted()
        for i in old.indices where times[i] == nil {
            while n < landing.count, landing[n] <= old[i].t - near { n += 1 }
            if n < landing.count, landing[n] < old[i].t + near { gone.insert(i) }
        }
        let list = old.indices.filter { !gone.contains($0) }.map { i -> (Int, Keyframe) in var k = old[i]; if let t = times[i] { k.t = t }; return (i, k) }.sorted { $0.1.t < $1.1.t }
        p.keys = list.map(\.1)
        // Speeds follow the new length of each move that is still between the same two keyframes.
        for n in 0..<max(0, list.count - 1) {
            let (a, b) = (list[n].0, list[n + 1].0)
            guard b == a + 1 else { continue }
            let was = old[b].t - old[a].t, now = p.keys[n + 1].t - p.keys[n].t
            guard was > 1e-9, now > 1e-9, abs(was - now) > 1e-9 else { continue }
            p.keys[n].outEase = p.keys[n].outEase.map { Ease(speed: $0.speed * was / now, influence: $0.influence) }
            p.keys[n + 1].intoEase = p.keys[n + 1].intoEase.map { Ease(speed: $0.speed * was / now, influence: $0.influence) }
        }
        return p
    }
}

// MARK: - Clips

extension AppModel {
    /// Selected clips, or the one under the playhead when nothing is selected.
    var aimed: [Clip] { let s = clips; return s.isEmpty ? under(player.time) : s }

    /// The clip at a time: the main lane's, else the topmost. None that is locked.
    func under(_ t: Double) -> [Clip] {
        let here = comp.clips.filter { $0.contains(t) && !isLocked($0) }
        return here.first { $0.lane == 0 }.map { [$0] } ?? here.max { $0.lane < $1.lane }.map { [$0] } ?? []
    }

    /// It has something to hear, also when it is muted. (Not every video has.)
    func hasSound(_ k: Clip) -> Bool { k.kind == .audio || k.kind == .comp || (k.kind == .video && project?.item(k.media)?.hasAudio ?? false) }

    /// What is done to a clip should be seen: when the playhead is on none of these, it goes to the first. Also from where that one has hardly
    /// begun to arrive, or is almost gone: with a fade the viewer would be black, as if the clip had been lost.
    func visit(_ list: [Clip]) {
        let list = list.map { comp.clip($0.id) ?? $0 }, now = player.time
        guard let k = list.first, !player.playing else { return }
        if list.contains(where: { let s = stands($0); return $0.contains(now) && now >= ($0.start + s.lowerBound) / 2 && now <= ($0.end + s.upperBound) / 2 }) { return }
        let s = stands(k)
        player.seek((k.contains(now) ? now : k.showing).clamped(s.lowerBound, s.upperBound))
    }
    /// From when all of a clip is there until it begins to go, on the timeline.
    private func stands(_ k: Clip) -> ClosedRange<Double> {
        let s = k.settled(frame: comp.frame), list = Timeline.transitions(comp, near: k.start) + Timeline.transitions(comp, near: k.end)
        let from = max(k.start + s.lowerBound, list.first { $0.to == k.id }?.end ?? 0), to = min(k.start + s.upperBound, list.first { $0.from == k.id }?.start ?? .infinity)
        return min(from, to)...max(from, to)
    }

    /// Locked by itself or by its lane: it can be selected and looked at, not moved, cut or deleted.
    func isLocked(_ k: Clip) -> Bool { comp.isLocked(k) }

    /// Those clips that aren't locked. When all of them are, says so, with the way out.
    func unlocked(_ list: [Clip]) -> [Clip] {
        let free = list.filter { !isLocked($0) }
        if free.isEmpty, let k = list.first {
            let still: @MainActor () -> Bool = { [weak self] in self.map { m in list.contains { m.comp.clip($0.id).map(m.isLocked) ?? false } } ?? false }
            say(k.locked ? "“\(k.name)” is locked." : "This lane is locked.", [.init(title: "Unlock", fits: still) { [weak self] in
                self?.editComp(k.locked ? "Unlock" : "Unlock Lane") { c in
                    if !k.locked { c.lanes[k.lane]?.locked = false }
                    for i in c.clips.indices where list.contains(where: { $0.id == c.clips[i].id }) { c.clips[i].locked = false }
                }
            }])
        }
        return free
    }

    /// Clips to put something on. When there are none it says why: `hint` when there was nothing to begin with.
    func changeable(_ list: [Clip], hint: String) -> [Clip] {
        if list.isEmpty { say(hint) }
        return unlocked(list)
    }

    /// Where commands act: under the pointer while it looks through the clips, else at the playhead.
    var now: Double { player.playing ? player.time : timeline.skim ?? player.time }

    /// The clips a cut at `now` is for: the selected ones that run on over it, or when none does the main one there (else the topmost), with
    /// those linked to it. A selection that was left somewhere else isn't meant. None that is locked.
    private func running() -> [Clip] {
        let t = now, through = comp.clips.filter { t > $0.start + tolerance && t < $0.end - tolerance }, some = through.filter { selection.contains($0.id) }
        if !some.isEmpty { return unlocked(some) }
        // Where a main one begins it is cut already. With the key pressed twice, a title or the music there isn't meant.
        if !through.isEmpty, comp.clips.contains(where: { $0.lane == 0 && abs(t - $0.start) <= tolerance && !isLocked($0) }) {
            say("There is a cut here already. To change another clip, select it first.")
            return []
        }
        let free = through.filter { !isLocked($0) }
        guard let k = free.first(where: { $0.lane == 0 }) ?? free.max(by: { $0.lane < $1.lane }) else { return unlocked(through) }
        let all = Timeline.linked([k.id], in: comp)
        return free.filter { all.contains($0.id) }
    }

    /// Cuts the clips at the playhead. `all` cuts every lane.
    func split(all: Bool = false) {
        let t = now, id = compID, over = comp.clips.contains { t > $0.start + tolerance && t < $0.end - tolerance }
        guard over else { say("The playhead isn’t inside a clip that can be cut."); return }
        let list = all ? unlocked(comp.clips.filter { t > $0.start && t < $0.end }) : running(), ids = Set(list.map(\.id))
        guard !list.isEmpty else { return }
        var new: [ID] = []
        edit(list.count == 1 ? "Split Clip" : "Split Clips") { p in new = Timeline.blade(ids, at: t, comp: id, in: &p) }
        // Of a clip that was selected the part after the cut is. A selection somewhere else would only be forgotten there.
        if !selection.isEmpty { select(selection.isDisjoint(with: ids) ? [] : Set(new)) }
    }

    func blade(_ clip: ID, at t: Double) {
        let id = compID
        edit("Split Clip") { p in _ = Timeline.blade(clip, at: t, comp: id, in: &p) }
    }

    /// The Delete key: whatever is selected goes. `ripple` closes the gap on lanes that don't do it by themselves.
    func deleteSelection(ripple: Bool = false, named name: String? = nil) {
        if !keys.isEmpty { deleteKeys(named: name ?? "Delete Keyframes"); return }
        if let t = transition { removeTransition(t); return }
        if let m = marker { editComp("Delete Marker") { $0.markers.removeAll { $0.id == m } }; marker = nil; return }
        if let e = effect, let k = lead { removeEffect(e, on: k); return }
        if let m = mask, let k = lead { removeMask(m, on: k); return }
        let ids = Set(unlocked(clips).map(\.id)), id = compID
        guard !ids.isEmpty else { return }
        edit(name ?? (ids.count == 1 ? "Delete Clip" : "Delete Clips")) { p in letGo(of: ids, in: &p); Timeline.remove(ids, ripple: ripple, comp: id, in: &p) }
    }

    /// Takes the selected clips out and leaves everything else where it is.
    func deleteLeavingGap() {
        let ids = Set(unlocked(clips).map(\.id)), id = compID
        guard !ids.isEmpty else { return }
        edit("Delete and Leave Gap") { p in letGo(of: ids, in: &p); Timeline.lift(ids, comp: id, in: &p) }
    }

    /// What follows clips that are about to go stays where it is on the picture.
    private func letGo(of ids: Set<ID>, in p: inout Project) { let e = evaluator, t = StageScene.shown(self); _ = p.edit(compID) { $0.part(from: ids, e, at: t) } }

    /// Cuts the marked range out of everything and closes up. Music that runs on over it stays whole: it would jump.
    func deleteRange() {
        let c = comp, a = c.rangeIn ?? 0, b = min(c.rangeOut ?? c.duration, c.duration), id = compID
        guard b - a > c.frame / 2 else { return }
        let keep = Set(c.clips.filter { $0.kind == .audio && $0.link == nil && $0.start < a && $0.end > b }.map(\.id)), hit = c.clips.filter { $0.start < b && $0.end > a && !keep.contains($0.id) }
        if let k = hit.first(where: isLocked) { _ = unlocked([k]); return }
        leading(to: { a }) {
            edit("Delete Range", edges: false, lines: false) { p in
                Timeline.deleteRange(a, b, keep: keep, comp: id, in: &p)
                p.edit(id) { $0.rangeIn = nil; $0.rangeOut = nil }
            }
        }
    }

    /// Time in which nothing is shown, between the main clips. One that runs there is cut in two.
    func addGap(_ seconds: Double = 1) {
        let t = comp.snapToFrame(now), id = compID
        guard comp.magnetic else { say("Without the magnet a gap is just empty space: move the clips apart."); return }
        guard !comp.lane(0).locked else { say("The main lane is locked."); return }
        var made: ID?
        edit("Insert Gap") { p in
            Timeline.part(0, at: t, comp: id, in: &p)
            let g = Timeline.gap(p.newID("c"), t, seconds)
            made = g.id
            p.edit(id) { _ = Timeline.place(g, .insert, in: &$0) }
        }
        select(made)
    }

    /// Moves the start or the end of the clips at the playhead there.
    func trimToPlayhead(atStart: Bool) {
        let t = now, id = compID, list = running()
        guard let first = list.first(where: { $0.lane == 0 }) ?? list.first else {
            if !comp.clips.contains(where: { t > $0.start + tolerance && t < $0.end - tolerance }) { say("Put the playhead inside the clip to trim.") }
            return
        }
        // The playhead stays on the picture that it was on. (Under the pointer it isn't what was meant.)
        leading(to: { atStart && timeline.skim == nil ? comp.clip(first.id)?.start : nil }) {
            edit(atStart ? "Trim Start" : "Trim End") { p in Timeline.trim(Set(list.map(\.id)), atStart: atStart, to: t, comp: id, in: &p) }
        }
    }

    /// Moves the selected clips so that they start at the playhead, or end there. Several on one lane stay one behind the other.
    func moveToPlayhead(atStart: Bool) {
        let t = now, id = compID, list = AppModel.turns(clips, in: comp)
        guard !list.isEmpty else {
            if !unlocked(clips).isEmpty { say("Clips on the magnetic lane follow each other. Turn it off with ⌥N to put them anywhere.") }
            return
        }
        edit("Move to Playhead") { p in
            for (_, row) in Dictionary(grouping: list, by: { $0.items[0].lane }).sorted(by: { $0.key < $1.key }) {
                // (What is linked to a clip comes along.)
                let own = row.map { $0.items[0] }, at = atStart ? own.map(\.start).min() : own.map(\.end).max()
                Timeline.move(Set(row.flatMap(\.items).map(\.id)), by: t - (at ?? t), lanes: 0, comp: id, in: &p)
            }
        }
    }

    /// Moves what was chosen last by frames: keyframes, an edge, the cut under a transition, or clips.
    func nudge(_ frames: Int) {
        let d = Double(frames) * comp.frame, id = compID
        if !keys.isEmpty { moveKeys(by: d, from: keys, gesture: "nudge keys"); endGesture(); return }
        if let e = chosenEdge {
            // The picture at the edge is what one looks at.
            if let k = move(e, by: d) { player.seek(e.atStart ? k.start : k.end - comp.frame) }
            return
        }
        let free = unlocked(clips), before = comp
        guard !free.isEmpty else { return }
        if timeline.tool == .slip {
            let ids = Timeline.linked(Set(free.map(\.id)), in: comp).filter { i in comp.clip(i).map { !isLocked($0) } ?? false }
            edit("Slip Clip") { p in Timeline.slip(ids, by: -d, comp: id, in: &p) }
            if comp == before { say("There are no more frames in it on that side.") }
            return
        }
        // On the magnetic lane they sit end to end: there a clip moves between its neighbors, and those give way.
        let main = Set(free.filter { $0.lane == 0 && comp.magnetic }.map(\.id)), rest = Set(free.map(\.id)).subtracting(main)
        if let k = Timeline.beside(main, in: comp).first(where: isLocked) { _ = unlocked([k]); return }
        edit("Nudge") { p in
            if !main.isEmpty { Timeline.slide(main, by: d, comp: id, in: &p) }
            if main.isEmpty { Timeline.move(rest, by: d, lanes: 0, comp: id, in: &p) }
        }
        if comp == before { say("The clip beside it has no spare frames to give way.") }
    }

    /// The edge that was clicked last, or the cut under the transition that was.
    var chosenEdge: ClipEdge? { (edge ?? transition.map { ClipEdge($0.clip, atStart: $0.atStart, rolls: true) }).flatMap { comp.clip($0.clip) == nil ? nil : $0 } }

    /// Plays around the cut that was just worked on, or else around where commands act. Again while it does: from the start.
    func playAround() {
        let cut = cutIsNew && timeline.skim == nil ? chosenEdge.flatMap { e in comp.clip(e.clip).map { e.atStart ? $0.start : $0.end } } : nil
        player.play(around: player.around ?? cut ?? now)
    }

    /// It goes to where commands act: the clip gets longer or shorter there.
    func trimEdgeToPlayhead() {
        guard let e = chosenEdge, let k = comp.clip(e.clip) else { return }
        let t = comp.snapToFrame(now), d = t - (e.atStart ? k.start : k.end)
        guard e.atStart ? t < k.end - tolerance : t > k.start + tolerance else { say("The playhead is \(e.atStart ? "after the end" : "before the start") of this clip."); return }
        guard abs(d) > tolerance, let n = move(e, by: d) else { return }
        if abs(n.duration - k.duration) < abs(d) - tolerance { say("There are no more frames on that side.") }
        // On the magnetic lane the start stays where it is, and the playhead on its picture. (Under the pointer it isn't what was meant.)
        if e.atStart, timeline.skim == nil { player.seek(n.start) }
    }

    /// Moves an edge, or both at a cut, and gives back the clip as it is then. Nil when it is locked.
    private func move(_ e: ClipEdge, by d: Double) -> Clip? {
        guard let k = comp.clip(e.clip), !unlocked([k]).isEmpty else { return nil }
        let id = compID, before = comp, at = (e.atStart ? k.start : k.end) + d
        if e.rolls, let n = Timeline.neighbor(k, after: !e.atStart, in: comp) {
            guard !unlocked([n]).isEmpty else { return nil }
            edit("Roll Edit") { p in Timeline.roll(e.atStart ? n.id : k.id, e.atStart ? k.id : n.id, to: at, comp: id, in: &p) }
        } else {
            let ids = Set([k.id] + partners(k, atStart: e.atStart).map(\.id))
            edit(e.atStart ? "Trim Start" : "Trim End") { p in Timeline.trim(ids, atStart: e.atStart, to: at, comp: id, in: &p) }
        }
        if comp == before { say("There are no more frames on that side.") }
        return comp.clip(k.id)
    }

    /// Clips that are trimmed with one: selected ones, or what is linked to it, with the same edge at the same time. The sound that was taken off a
    /// picture goes with that, but can be trimmed by itself: then it is heard before the picture is seen, or after.
    func partners(_ k: Clip, atStart: Bool) -> [Clip] {
        let edge = atStart ? k.start : k.end
        return comp.clips.filter { x in
            guard x.id != k.id, abs((atStart ? x.start : x.end) - edge) < tolerance, !isLocked(x) else { return false }
            if x.link != nil, x.link == k.link { return k.kind != .audio || x.kind == .audio }
            return selection.contains(x.id) && selection.contains(k.id)
        }
    }

    func moveLanes(_ by: Int) {
        let ids = Set(unlocked(clips).map(\.id)), id = compID
        guard !ids.isEmpty else { return }
        edit(by > 0 ? "Move Up" : "Move Down") { p in Timeline.move(ids, by: 0, lanes: by, trading: true, comp: id, in: &p) }
    }

    /// Changes flags of the selected clips together: when some have it and some don't, all get it. `off` is what the way back is called.
    func toggle(_ flag: WritableKeyPath<Clip, Bool>, _ name: String, _ off: String? = nil) {
        let ids = selection, on = !clips.allSatisfy { $0[keyPath: flag] }
        editComp(on ? name : off ?? name) { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i][keyPath: flag] = on } }
    }

    /// Plays the selected clips backwards, or forwards again. When some do and some don't, all do then.
    func reverse(_ on: Bool? = nil) {
        let list = unlocked(clips).filter { $0.kind.hasSourceTime }, ids = Set(list.map(\.id)), on = on ?? !list.allSatisfy(\.playsBackwards)
        guard !list.isEmpty else { return }
        editComp("Reverse") { c in for i in ids where c.clip(i)?.playsBackwards == !on { Timeline.reverse(i, in: &c) } }
    }

    func setSpeed(_ s: Double, gesture: String? = nil) {
        let ids = Set(unlocked(clips.filter { $0.kind.hasSourceTime }).map(\.id)), id = compID
        edit("Change Speed", gesture: gesture) { p in Timeline.setSpeed(ids, s, comp: id, in: &p) }
        // Slow motion shows frames several times at first, and nothing else says that it can be smooth.
        let rough = { [weak self] () -> [Clip] in
            guard let p = self?.project, let c = p.comp(id) else { return [] }
            return c.clips.filter { ids.contains($0.id) && SlowMotionWords.stutters($0, p, c) }
        }
        let list = rough()
        guard let k = list.first else { return }
        say("\(list.count == 1 ? "“\(k.title)”" : "These clips") can stutter at this speed.", [.init(title: "Make It Smooth", fits: { !rough().isEmpty }) { [weak self] in
            let ids = Set(rough().map(\.id))
            self?.edit("Slow Motion") { p in p.edit(id) { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i].slowMotion = .opticalFlow } } }
        }])
    }

    /// Makes the speed keyframable: the clip keeps playing as it did until its time curve is changed.
    func remapTime(_ id: ID) {
        guard let k = comp.clip(id), k.kind.hasSourceTime, !unlocked([k]).isEmpty else { return }
        if k.hasTimeCurve {
            // (Without it there may be less of the source than the clip is long.)
            let comp = compID
            edit("Remove Time Remap") { p in
                p.edit(comp) { c in if let i = c.index(id) { c.clips[i].props["timeRemap"] = nil } }
                Timeline.setSpeed(id, k.speed, comp: comp, in: &p)
            }
            return
        }
        let a = Value.number(k.sourceTime(at: 0)), b = Value.number(k.sourceTime(at: k.duration)), moving = playsVideo(k)
        editClip(id, "Time Remap") { k in
            // (An expression stays on top.)
            var q = k.prop("timeRemap")
            q.value = a; q.keys = [Keyframe(0, a), Keyframe(k.duration, b)]
            k.props["timeRemap"] = q
            // Most ramps get slow somewhere, and are to look smooth there. (What somebody chose stays.)
            if moving, k.slowMotion == .repeatFrames { k.slowMotion = .opticalFlow }
        }
        timeline.opened.insert(id)
        timeline.curves = [PropRef(id, "timeRemap")]
        // So far nothing looks different, so this says how to go on.
        guard !panels.showCurves else { return }
        say("“\(k.title)” plays as before until you change its speed curve.", [.init(title: "Speed Curve", fits: { [weak self] in self?.comp.clip(id)?.hasTimeCurve ?? false }) { [weak self] in
            self?.timeline.curves = [PropRef(id, "timeRemap")]
            self?.panels.showCurves = true
        }])
    }

    /// Holds the frame at the playhead for a while. The still is selected then: its edge says how long.
    func freeze(_ seconds: Double = 2) {
        let t = comp.snapToFrame(now), id = compID, here = comp.clips.filter { ($0.kind == .video || $0.kind == .comp) && $0.contains(t) }
        guard let k = here.first(where: { selection.contains($0.id) }) ?? here.first(where: { $0.lane == 0 }) ?? here.max(by: { $0.lane < $1.lane }) else { say("Put the playhead over the video to freeze."); return }
        guard !unlocked([k]).isEmpty else { return }
        var still: ID?
        edit("Freeze Frame") { p in still = Timeline.freeze(k.id, at: t, for: seconds, comp: id, in: &p)?.still }
        if let still { select(still) }
    }

    /// Puts the sound of the selected videos on a lane of its own; the two stay linked.
    func detachAudio() {
        let some = clips.filter { $0.kind == .video && project?.item($0.media)?.hasAudio ?? false }, id = compID
        guard !some.isEmpty else { say("Select a video that has sound."); return }
        let list = unlocked(some.filter { !Timeline.isDetached($0, in: comp) })
        guard !list.isEmpty else { if some.allSatisfy({ Timeline.isDetached($0, in: comp) }) { say("Its sound is on a lane of its own already.") }; return }
        select(Set(edit("Detach Audio") { p in Timeline.detachAudio(list, comp: id, in: &p) } ?? []))
    }

    /// Turns the selected clips into one clip that plays a composition of its own.
    func nest(_ name: String = "Nested Clip") {
        let list = unlocked(clips), id = compID, e = evaluator, t = StageScene.shown(self)
        guard !list.isEmpty, let a = list.map(\.start).min(), let b = list.map(\.end).max() else { return }
        var made: ID?, alone: [Clip] = []
        edit("Nest Clips") { p in
            let c = p.comp(id)!, ids = Set(list.map(\.id)), base = list.map(\.lane).min()!, onMain = list.contains { $0.lane == 0 }
            // Several of the same name couldn't be told apart in the title bar.
            let used = Set(p.comps.map(\.name)), name = used.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !used.contains($0) } ?? name : name
            var inner = Comp(id: p.newID("comp"), name: name, width: c.width, height: c.height, fps: c.fps)
            inner.background = .clear
            inner.shutter = c.shutter
            let down = list.contains { $0.lane >= 0 } ? max(0, base) : base, open = list.map(\.lane).filter { !c.lane($0).hidden && !c.lane($0).muted }
            // (On the magnetic lane the others make room.)
            let from = onMain ? 0 : open.max() ?? list.map(\.lane).max()!, lane = onMain && c.magnetic ? 0 : Timeline.freeLane(from: from, a, b, in: c, down: from < 0, except: ids)
            // They begin at 0 in there, unless something goes by when they are.
            let zero = Timeline.needClock(ids, in: id, p) ? 0 : a
            // Nobody can follow, or show through, a clip in another composition. What did stays where it is on the picture.
            let rest = Set(c.clips.map(\.id)).subtracting(ids)
            var own = c
            own.part(from: rest, e, at: t)
            inner.clips = list.map { var k = own.clip($0.id) ?? $0; k.start -= zero; k.lane -= down; return k }
            inner.lanes = Timeline.lanes(for: list, down: down, on: lane, in: c)
            var k = Clip(id: p.newID("c"), kind: .comp, name: name, lane: lane, start: a, duration: b - a)
            k.sourceIn = a - zero
            // The main lane stays magnetic when that moves nothing, and transitions to clips that aren't in it stay outside.
            let row = Timeline.lane(0, of: inner), starts = [0] + row.map(\.end)
            inner.magnetic = c.magnetic && onMain && zip(row, starts).allSatisfy { abs($0.start - $1) < c.frame / 2 }
            if onMain, let f = row.first, f.start < a - zero + c.frame / 2, let i = inner.index(f.id) { k.transitionIn = f.transitionIn; inner.clips[i].transitionIn = nil }
            if onMain, let l = row.last, l.end > b - zero - c.frame / 2, let i = inner.index(l.id) { k.transitionOut = l.transitionOut; inner.clips[i].transitionOut = nil }
            alone = c.clips.filter { k in let gone = ids.contains(k.id) ? rest : ids; return k.parent.map(gone.contains) ?? false || k.matte.map { gone.contains($0.clip) } ?? false }
            Timeline.forget(rest, in: &inner)
            p.comps.append(inner)
            k.comp = inner.id
            made = k.id
            _ = p.edit(id) { c in
                c.part(from: ids, e, at: t)
                c.clips.removeAll { ids.contains($0.id) }
                Timeline.forget(ids, in: &c)
                c.clips.append(k)
                Timeline.pack(&c)
            }
        }
        if let made { select(made) }
        if let k = alone.first { say("\(alone.count == 1 ? "“\(k.name)” doesn't" : "\(alone.count) clips don't") follow or show through another clip any more: one of the two is inside now.") }
    }

    /// Nested clips it is possible for, and the way back: their clips go where they were.
    var unnestable: [Clip] { clips.filter { $0.kind == .comp && Timeline.isPlain($0) } }
    func unnest() {
        let list = changeable(unnestable, hint: "Select a nested clip first."), id = compID
        guard !list.isEmpty else { return }
        var made: [ID] = [], alone: [Clip] = [], unseen: [Clip] = [], own = false
        edit(list.count == 1 ? "Unnest “\(list[0].name)”" : "Unnest Clips") { p in
            for k in list {
                guard let a = Reframe.unnest(k.id, in: id, &p) else { continue }
                made += a.clips; alone += a.loose; unseen += a.unseen
                own = own || !k.effects.isEmpty || !k.masks.isEmpty || k.blend != .normal || k.specs.contains { s in k.props[s.id].map { $0.isAnimated || $0.value != s.def } ?? false }
            }
        }
        select(Set(made).intersection(comp.clips.map(\.id)))
        alone.removeAll { k in list.contains { $0.id == k.id } }
        let ties = alone.isEmpty ? "" : " \(alone.count == 1 ? "“\(alone[0].name)” doesn't" : "\(alone.count) clips don't") follow or show through \(list.count == 1 ? "it" : "them") any more."
        let cut = unseen.isEmpty ? "" : " \(unseen.count == 1 ? "“\(unseen[0].name)” lay outside of the part that was shown, and is" : "\(unseen.count) clips lay outside of the part that was shown, and are") gone."
        let words = ((own ? "Effects and settings of the nested clip itself are gone." : "") + ties + cut).trimmingCharacters(in: .whitespaces)
        if !words.isEmpty { say(words) }
    }

    // MARK: Transitions

    func addTransition(_ type: String, preset: String? = nil, at places: [TransitionRef], duration: Double? = nil) {
        guard let def = EffectRegistry.shared[type] else { return }
        let ids = Set(changeable(places.compactMap { comp.clip($0.clip) }, hint: "Select a clip first.").map(\.id)), places = places.filter { ids.contains($0.clip) }
        guard !places.isEmpty else { return }
        let params = def.presets.first { $0.id == preset || $0.name == preset }?.values.mapValues { Prop($0) } ?? [:]
        editComp("Add \(def.name)") { c in
            for r in places {
                guard let i = c.index(r.clip) else { continue }
                let t = Timeline.newTransition(def.id, on: c.clips[i], atStart: r.atStart, duration: duration, params: params, in: c)
                if r.atStart { c.clips[i].transitionIn = t } else { c.clips[i].transitionOut = t }
            }
        }
        if places.count == 1 { select(transition: places[0]) }
        // It should be seen: the playhead goes to the middle of the nearest one. (Nothing of it shows at its very ends.)
        let now = player.time, made = Timeline.transitions(comp).filter { w in places.contains { $0.clip == w.owner && $0.atStart == w.atStart } }.map { ($0, ($0.start + $0.end) / 2) }
        if !player.playing, !made.contains(where: { w, _ in now > w.start + (w.end - w.start) * 0.15 && now < w.end - (w.end - w.start) * 0.15 }), let near = made.map(\.1).min(by: { abs($0 - now) < abs($1 - now) }) { player.seek(near) }
    }

    /// Where a transition goes when no place was given: the selected one, the edge clicked last, the cuts between the selected clips and their
    /// neighbours, or the cut nearest to the playhead. The open ends of clips only count where there is no cut: hardly anybody wants the first
    /// picture to come out of the dark. A title that was just added is still selected, but it comes and goes by itself: a cut is meant.
    var transitionPlaces: [TransitionRef] {
        if let t = transition { return [t] }
        let c = comp
        // (At a cut it belongs to the clip after it.)
        if let e = edge, let k = c.clip(e.clip) { return [(e.atStart ? nil : Timeline.neighbor(k, after: true, in: c)).map { TransitionRef($0.id, atStart: true) } ?? TransitionRef(k.id, atStart: e.atStart)] }
        func cuts(_ k: Clip) -> Bool { [false, true].contains { Timeline.neighbor(k, after: $0, in: c) != nil } }
        var some = clips.filter { $0.kind.isVisual || $0.kind == .audio }
        if some.contains(where: { $0.props.values.contains(where: \.isAnimated) }), some.allSatisfy({ [.text, .shape].contains($0.kind) && !cuts($0) }), c.clips.contains(where: { $0.kind.isVisual && cuts($0) }) { some = [] }
        let list = some.isEmpty ? c.clips.filter { $0.kind.isVisual } : some
        // Of two neighbours only the cut between them.
        if some.count == 2, let a = some.min(by: { $0.start < $1.start }), let b = Timeline.neighbor(a, after: true, in: c), some.contains(b) { return [TransitionRef(b.id, atStart: true)] }
        var places: [(t: Double, lane: Int, at: TransitionRef)] = []
        for k in list {
            if Timeline.neighbor(k, after: false, in: c) != nil { places.append((k.start, k.lane, TransitionRef(k.id, atStart: true))) }
            if !some.isEmpty, let n = Timeline.neighbor(k, after: true, in: c), !some.contains(n) { places.append((k.end, k.lane, TransitionRef(n.id, atStart: true))) }
        }
        if places.isEmpty { places = list.flatMap { k in [(k.start, k.lane, TransitionRef(k.id, atStart: true)), (k.end, k.lane, TransitionRef(k.id, atStart: false))] } }
        guard some.isEmpty else { return places.map(\.at) }
        return places.min { (abs($0.t - now), abs($0.lane)) < (abs($1.t - now), abs($1.lane)) }.map { [$0.at] } ?? []
    }

    func removeTransition(_ r: TransitionRef) {
        guard let k = comp.clip(r.clip), !unlocked([k]).isEmpty else { return }
        editClip(r.clip, "Remove Transition") { k in if r.atStart { k.transitionIn = nil } else { k.transitionOut = nil } }
        transition = nil
    }

    /// Between two sounds there is only one way: the one goes while the other comes.
    func isCrossfade(_ r: TransitionRef) -> Bool {
        guard let k = comp.clip(r.clip), k.kind == .audio else { return false }
        return Timeline.neighbor(k, after: !r.atStart, in: comp)?.kind ?? .audio == .audio
    }

    /// The other cuts of its lane, where the same one could be, too. None for a fade at an open end.
    func cutsBeside(_ r: TransitionRef) -> [TransitionRef] {
        let c = comp
        guard let k = c.clip(r.clip), let other = Timeline.neighbor(k, after: !r.atStart, in: c) else { return [] }
        let own = r.atStart ? k.id : other.id
        return c.clips.filter { $0.lane == k.lane && $0.id != own && Timeline.neighbor($0, after: false, in: c) != nil }.map { TransitionRef($0.id, atStart: true) }
    }

    /// Every cut of the lane gets it as it is, in place of what is there. Each clip keeps half of its time for the next one.
    func useOnAllCuts(_ r: TransitionRef) {
        guard let k = comp.clip(r.clip), let t = r.atStart ? k.transitionIn : k.transitionOut else { return }
        let ids = unlocked(cutsBeside(r).compactMap { comp.clip($0.clip) }).map(\.id)
        guard !ids.isEmpty else { return }
        editComp("Use \(EffectRegistry.shared[t.type]?.name ?? "Transition") on All Cuts") { c in
            for id in ids {
                guard let i = c.index(id), let before = Timeline.neighbor(c.clips[i], after: false, in: c) else { continue }
                var t = t
                t.duration = min(t.duration, min(c.clips[i].duration, before.duration) / 2)
                c.clips[i].transitionIn = t
            }
        }
    }

    func editTransition(_ r: TransitionRef, _ name: String, gesture: String? = nil, _ f: (inout Transition) -> Void) {
        guard let k = comp.clip(r.clip), !unlocked([k]).isEmpty else { return }
        editClip(r.clip, name, gesture: gesture) { k in
            if r.atStart { if k.transitionIn != nil { f(&k.transitionIn!) } } else if k.transitionOut != nil { f(&k.transitionOut!) }
        }
    }

    // MARK: Effects and masks

    /// Adds an effect to clips (the selected ones when none are given) and returns the new effects' ids.
    @discardableResult
    func addEffect(_ type: String, preset: String? = nil, params: [String: Value] = [:], to ids: [ID]? = nil) -> [ID] {
        guard let def = EffectRegistry.shared[type] else { say("There is no effect “\(type)”.", bad: true); return [] }
        let list = changeable((ids?.compactMap { comp.clip($0) } ?? aimed).filter { def.kind == .audio ? hasSound($0) : ($0.kind.isVisual) }, hint: def.kind == .audio ? "Select a clip with sound first." : onlySounds ? "“\(def.name)” changes pictures. Select a clip that has one." : "Select a clip first.")
        guard !list.isEmpty else { return [] }
        var values = def.presets.first { $0.id == preset || $0.name == preset }?.values ?? [:]
        values.merge(params) { $1 }
        var made: [ID] = []
        edit("Add \(def.name)") { p in
            for k in list {
                let e = Effect(id: p.newID("e"), type: def.id, params: values.mapValues { Prop($0) })
                made.append(e.id)
                _ = p.edit(compID) { c in if let i = c.index(k.id) { c.clips[i].effects.append(e) } }
            }
        }
        if selection.isEmpty, let k = list.first { select(k.id) }
        // (They can be on others than the one in the inspector.)
        effect = clip?.effects.first { made.contains($0.id) }?.id
        if def.kind != .audio { visit(list) }
        return made
    }

    func removeEffect(_ e: ID, on clip: ID) {
        editClip(clip, "Remove Effect") { $0.effects.removeAll { $0.id == e } }
        if effect == e { effect = nil }
    }

    func editEffect(_ e: ID, on clip: ID, _ name: String, _ f: (inout Effect) -> Void) {
        editClip(clip, name) { k in if let i = k.effects.firstIndex(where: { $0.id == e }) { f(&k.effects[i]) } }
    }

    func moveEffect(_ e: ID, on clip: ID, to index: Int) {
        editClip(clip, "Reorder Effects") { k in
            guard let i = k.effects.firstIndex(where: { $0.id == e }) else { return }
            let x = k.effects.remove(at: i)
            k.effects.insert(x, at: min(max(0, index > i ? index - 1 : index), k.effects.count))
        }
    }

    func duplicateEffect(_ e: ID, on clip: ID) {
        edit("Duplicate Effect") { p in
            let n = p.newID("e")
            _ = p.edit(compID) { c in
                guard let i = c.index(clip), let j = c.clips[i].effects.firstIndex(where: { $0.id == e }) else { return }
                var x = c.clips[i].effects[j]
                x.id = n
                x.seed = nil
                c.clips[i].effects.insert(x, at: j + 1)
            }
        }
    }

    @discardableResult
    func addMask(_ shape: Mask.Shape, on clip: ID, props: [String: Prop] = [:]) -> ID? {
        var made: ID?
        edit("Add Mask") { p in
            let id = p.newID("k")
            made = id
            _ = p.edit(compID) { c in
                guard let i = c.index(clip) else { return }
                c.clips[i].masks.append(Mask(id: id, name: "Mask \(c.clips[i].masks.count + 1)", shape: shape, props: props))
            }
        }
        if clip == lead { mask = made }
        return made
    }

    func removeMask(_ m: ID, on clip: ID) {
        editClip(clip, "Remove Mask") { k in
            k.masks.removeAll { $0.id == m }
            for i in k.effects.indices where k.effects[i].mask == m { k.effects[i].mask = nil }
        }
        if mask == m { mask = nil }
    }

    // MARK: Markers and range

    func addMarker(_ kind: Marker.Kind = .marker, name: String = "") {
        let t = comp.snapToFrame(now)
        if let m = comp.markers.first(where: { abs($0.t - t) < tolerance && $0.kind == kind }) { marker = m.id; return }
        var id: ID?
        edit(kind == .beat ? "Add Beat" : "Add Marker") { p in
            let m = Marker(id: p.newID("m"), t: t, name: name, kind: kind)
            id = m.id
            _ = p.edit(compID) { $0.markers.append(m); $0.markers.sort { $0.t < $1.t } }
        }
        marker = id
    }

    /// I and O. nil for both clears the range.
    func setRange(start: Double?? = .none, end: Double?? = .none) {
        editComp("Set Range") { c in
            if case .some(let a) = start { c.rangeIn = a.map { c.snapToFrame($0) } }
            if case .some(let b) = end { c.rangeOut = b.map { c.snapToFrame($0) } }
            if let a = c.rangeIn, let b = c.rangeOut, b - a < c.frame { if case .some = start { c.rangeOut = nil } else { c.rangeIn = nil } }
        }
    }
}
