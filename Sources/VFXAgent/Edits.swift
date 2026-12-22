import Foundation
import VFXCore
import VFXRender

/// Changes to a project that several commands share, on top of `Timeline`.
enum Edits {
    /// New ids for the effects and masks of a copied clip.
    static func fresh(_ c: Clip, id: ID, in p: inout Project) -> Clip {
        var k = c
        k.id = id
        for i in k.effects.indices { k.effects[i].id = p.newID("e") }
        for i in k.masks.indices {
            let old = k.masks[i].id, new = p.newID("k")
            k.masks[i].id = new
            for j in k.effects.indices where k.effects[j].mask == old { k.effects[j].mask = new }
        }
        return k
    }

    static func change(_ id: ID, _ comp: ID, in p: inout Project, _ f: (inout Clip) throws -> Void) rethrows {
        try p.edit(comp) { c in if let i = c.index(id) { try f(&c.clips[i]) } }
    }

    /// Puts a clip over what a lane shows, cutting what sticks out on either side.
    static func overwrite(_ clip: Clip, _ comp: ID, in p: inout Project) -> Clip {
        guard let c = p.comp(comp) else { return clip }
        var k = clip
        k.start = max(0, c.snapToFrame(k.start))
        k.duration = max(c.frame, c.snapToFrame(k.duration))
        clear(k.lane, k.start, k.end, comp, in: &p)
        p.edit(comp) { c in
            c.clips.append(k)
            Timeline.pack(&c)
        }
        return p.comp(comp)?.clip(k.id) ?? k
    }

    /// Time on the main lane in which nothing is shown: a clear clip, so everything after it stays where it is.
    static func gap(_ start: Double, _ duration: Double, in p: inout Project) -> Clip {
        var k = Clip(id: p.newID("c"), kind: .solid, name: "Gap", start: start, duration: duration)
        k.props["color"] = Prop(.color(.clear))
        return k
    }

    /// Clear solids carry generators; on their own they are gaps.
    static func isGap(_ k: Clip) -> Bool { k.kind == .solid && k.effects.isEmpty && k.prop("color").value.color.a <= 0.01 }

    /// Gaps next to each other are one gap, and one at the very end is none.
    static func joinGaps(_ comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            var before: ID?
            for k in Timeline.lane(0, of: c) {
                guard isGap(k), k.name == "Gap" else { before = nil; continue }
                if let b = before, let i = c.index(b) { c.clips[i].duration += k.duration; c.clips.removeAll { $0.id == k.id } } else { before = k.id }
            }
            if let b = before { c.clips.removeAll { $0.id == b } }
        }
    }

    /// Empties a part of a lane without closing the gap. Clips in `keep` stay whole.
    static func clear(_ lane: Int, _ a: Double, _ b: Double, _ comp: ID, in p: inout Project, keep: Set<ID> = []) {
        guard let c = p.comp(comp) else { return }
        let e = c.frame * 0.51
        for k in Timeline.lane(lane, of: c) where k.start < b - e && k.end > a + e && !keep.contains(k.id) {
            let left = k.start < a - e, right = k.end > b + e
            var gone: ID? = k.id
            if left, right {
                gone = Timeline.blade(k.id, at: a, comp: comp, in: &p)
                if let g = gone { Timeline.blade(g, at: b, comp: comp, in: &p) }
            } else if left || right {
                // Only one part stays, so it is still that clip.
                var n = Timeline.trimmed(k, start: left ? k.start : b, end: left ? a : k.end)
                if left { n.transitionOut = nil; n.props["fadeOut"] = nil } else { n.transitionIn = nil; n.props["fadeIn"] = nil }
                change(k.id, comp, in: &p) { $0 = n }
                gone = nil
            }
            if let gone { p.edit(comp) { c in c.clips.removeAll { $0.id == gone } } }
        }
    }

    /// Takes a stretch of time out of everything and closes the gap. Clips in `keep` (music under it all) stay as they are.
    static func cutOut(_ from: Double, _ to: Double, keep: Set<ID> = [], _ comp: ID, in p: inout Project) {
        guard let c = p.comp(comp) else { return }
        let a = c.snapToFrame(max(0, from)), b = c.snapToFrame(to), d = b - a, e = c.frame * 0.51
        guard d > e else { return }
        for l in Set(c.clips.map(\.lane)) { clear(l, a, b, comp, in: &p, keep: keep) }
        p.edit(comp) { c in
            for i in c.clips.indices where !keep.contains(c.clips[i].id) && c.clips[i].start >= b - e { c.clips[i].start = max(0, c.clips[i].start - d) }
            c.markers.removeAll { $0.t > a + e && $0.t < b - e }
            for i in c.markers.indices where c.markers[i].t >= b - e { c.markers[i].t = max(0, c.markers[i].t - d) }
            Timeline.pack(&c)
        }
    }

    // MARK: The main lane as a row

    /// Puts the clips of the main lane in this order, end to end. Clips on other lanes stay with the main clip they lie over, by the same rule
    /// as in `Timeline.move`.
    static func arrange(_ row: [Clip], _ comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            let old = Set(Timeline.lane(0, of: c).map(\.id))
            var t = 0.0, starts: [ID: Double] = [:], moves: [(from: Double, to: Double, by: Double)] = [], moved: [ID] = []
            for k in row {
                if old.contains(k.id) { moves.append((k.start, k.end, t - k.start)) }
                starts[k.id] = t
                t += k.duration
            }
            for i in c.clips.indices {
                let k = c.clips[i]
                if let s = starts[k.id] { c.clips[i].lane = 0; c.clips[i].start = s; continue }
                let over = { (m: (from: Double, to: Double, by: Double)) in k.start >= m.from - 1e-6 && k.start < m.to - 1e-6 && min(k.end, m.to) - k.start >= k.duration * 0.5 - 1e-6 }
                guard k.lane != 0, let m = moves.first(where: over), abs(m.by) > 1e-9 else { continue }
                c.clips[i].start = max(0, k.start + m.by)
                moved.append(k.id)
            }
            // Where they now cover others they go to a free lane.
            for id in moved {
                guard let i = c.index(id), case let k = c.clips[i], !Timeline.isFree(k.lane, k.start, k.end, in: c, except: [id]) else { continue }
                c.clips[i].lane = Timeline.freeLane(from: k.lane, k.start, k.end, in: c, down: k.lane < 0, except: [id])
            }
            Timeline.pack(&c)
        }
    }

    /// Puts clips of the main lane right after (or before) another one.
    static func move(_ ids: Set<ID>, nextTo other: ID, after: Bool, _ comp: ID, in p: inout Project) {
        guard let c = p.comp(comp) else { return }
        let moving = c.clips.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }, others = Timeline.lane(0, of: c).filter { !ids.contains($0.id) }
        guard let i = others.firstIndex(where: { $0.id == other }) else { return }
        let at = after ? i + 1 : i
        arrange(Array(others[..<at]) + moving + Array(others[at...]), comp, in: &p)
    }

    /// Makes room on the main lane (and what is attached to it) from a time on, by putting in a clip there. The time has to be a cut.
    static func insert(_ k: Clip, at t: Double, _ comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            let e = c.frame * 0.51
            for i in c.clips.indices where c.clips[i].start >= t - e && (c.clips[i].lane == k.lane || (k.lane == 0 && c.magnetic)) { c.clips[i].start += k.duration }
            var n = k
            n.start = t
            c.clips.append(n)
            Timeline.pack(&c)
        }
    }

    /// Gives a clip another length without touching its source or keyframes; what follows it on the main lane makes room.
    static func stretch(_ id: ID, to d: Double, _ comp: ID, in p: inout Project) {
        p.edit(comp) { c in
            guard let i = c.index(id) else { return }
            let k = c.clips[i], by = d - k.duration, e = c.frame * 0.51
            c.clips[i].duration = d
            if c.magnetic, k.lane == 0 {
                for j in c.clips.indices where j != i && c.clips[j].start >= k.end - e { c.clips[j].start = max(0, c.clips[j].start + by) }
                Timeline.pack(&c)
            } else if !Timeline.isFree(k.lane, k.start, k.start + d, in: c, except: [id]) {
                c.clips[i].lane = Timeline.freeLane(from: k.lane, k.start, k.start + d, in: c, down: k.lane < 0, except: [id])
            }
        }
    }

    /// After an edge of a clip was moved: what moves at its start still does it at its start, and what moves at its end at its end. Else a title that
    /// fades out, made longer, would be gone for the rest of its time. A movement over the whole clip goes on to last all of it, and everything else
    /// stays at its moment. `from` is how long the clip was, `head` how much of its start is gone. True when that changed something.
    @discardableResult static func carry(_ id: ID, from old: Double, head: Double, _ comp: ID, in p: inout Project) -> Bool {
        guard let c = p.comp(comp), let k = c.clip(id) else { return false }
        var x = k
        carry(&x, from: old, head: head, frame: c.frame)
        if x == k { return false }
        change(id, comp, in: &p) { $0 = x }
        return true
    }

    /// The same for a clip that isn't on the timeline yet, and only for some of its properties.
    static func carry(_ k: inout Clip, from old: Double, head: Double, frame: Double, _ which: (String) -> Bool = { _ in true }) {
        // Many movements stop a moment before the end: that is at the end, too.
        let new = k.duration, near = max(frame * 1.5, min(0.35, old * 0.1)), place = "\(k.id).position"
        if abs(new - old) < 1e-6 { return }
        k.eachProp { key, q in if !key.hasSuffix(".timeRemap"), which(key) { q.carry(from: old, to: new, head: head, near: near, path: key == place && !q.split) } }
    }

    /// A media item of the project for a file: the one that is there, or a new one.
    static func media(_ m: MediaItem, in p: inout Project) -> MediaItem {
        if !m.id.isEmpty, let known = p.item(m.id) { return known }
        if let known = p.media.first(where: { $0.path == m.path }) { return known }
        var n = m
        n.id = p.newID("m")
        p.media.append(n)
        return n
    }

    /// A clip that shows a media item.
    static func clip(_ m: MediaItem, id: ID, _ c: Comp) -> Clip {
        var k = Clip(id: id, kind: m.kind == .video ? .video : (m.kind == .image ? .image : .audio), name: m.name, lane: m.kind == .audio ? -1 : 0, duration: m.kind == .image || m.duration <= 0 ? 5 : m.duration)
        k.media = m.id
        return k
    }

    /// Where the pictures on the main lane end.
    static func pictureEnd(_ c: Comp) -> Double { Timeline.lane(0, of: c).last?.end ?? 0 }

    /// A lane no clip uses, above everything.
    static func top(_ c: Comp) -> Int { max(0, c.clips.map(\.lane).max() ?? 0) + 1 }

    /// Scales everything measured in pixels, for another frame size. Positions follow the width and height, sizes the shorter side.
    static func rescale(_ c: inout Comp, from old: Vec2) {
        let kx = Double(c.width) / old.x, ky = Double(c.height) / old.y, k = min(Double(c.width), Double(c.height)) / min(old.x, old.y)
        guard abs(kx - 1) > 1e-6 || abs(ky - 1) > 1e-6 else { return }
        func scaled(_ v: Value, _ s: ParamSpec) -> Value {
            switch v {
            case .number(let d): return .number(s.id == "wrap" ? d * kx : d * k)
            case .point(let q): return .point(s.isPosition ? Vec2(q.x * kx, q.y * ky) : q * k)
            default: return v
            }
        }
        for i in c.clips.indices {
            for s in c.clips[i].specs where s.unit == .px {
                guard var q = c.clips[i].props[s.id] else { continue }
                q.value = scaled(q.value, s)
                for n in q.keys.indices {
                    q.keys[n].v = scaled(q.keys[n].v, s)
                    let f = s.isPosition ? max(kx, ky) : k
                    q.keys[n].intoEase = q.keys[n].intoEase.map { Ease(speed: $0.speed * f, influence: $0.influence) }
                    q.keys[n].outEase = q.keys[n].outEase.map { Ease(speed: $0.speed * f, influence: $0.influence) }
                    q.keys[n].pathIn = q.keys[n].pathIn.map { Vec2($0.x * kx, $0.y * ky) }
                    q.keys[n].pathOut = q.keys[n].pathOut.map { Vec2($0.x * kx, $0.y * ky) }
                }
                c.clips[i].props[s.id] = q
            }
            // Sizes that were never set follow the frame too.
            if c.clips[i].kind == .text, c.clips[i].props["size"] == nil { c.clips[i].props["size"] = Prop(.number(((c.clips[i].spec("size")?.def.number ?? 96) * k).rounded())) }
            if c.clips[i].kind == .shape, c.clips[i].props["shapeSize"] == nil, let d = c.clips[i].spec("shapeSize")?.def.point { c.clips[i].props["shapeSize"] = Prop(.point(d * k)) }
        }
    }

    // MARK: Motion

    /// Keyframes for a move from one value to another between two times of a clip.
    static func animate(_ prop: inout Prop, _ spec: ParamSpec, _ keys: [(t: Double, v: Value, ease: EaseCurve)]) {
        let path = prop.followsPath(spec)
        guard let a = keys.map(\.t).min(), let b = keys.map(\.t).max() else { return }
        // What was animated in this stretch gives way; the rest stays.
        prop.keys.removeAll { $0.t > a - 0.001 && $0.t < b + 0.001 }
        for k in keys.sorted(by: { $0.t < $1.t }) { prop.setKey(k.t, k.v, path: path) }
        for k in keys.sorted(by: { $0.t < $1.t }).dropLast() { if let i = prop.keyIndex(at: k.t) { prop.setCurve(i, k.ease, path: path) } }
        // The outer ends don't take on the style of older neighbors.
        if let i = prop.keyIndex(at: b), i == prop.keys.count - 1 { prop.setSide(i, out: .linear) }
        if let i = prop.keyIndex(at: a), i == 0 { prop.setSide(i, into: .linear) }
        prop.value = prop.keys.last?.v ?? prop.value
    }

    /// The parts of a clip's sound or picture put in place of others keep their look: everything but time, source and transitions.
    static func look(of a: Clip, on b: inout Clip) {
        for (k, v) in a.props where b.spec(k) != nil && k != "timeRemap" && k != "text" { b.props[k] = v }
        b.blend = a.blend
        b.fit = a.fit
        b.motionBlur = a.motionBlur
    }
}

extension Prop {
    /// Other times for all keyframes; the curves between them keep their shape.
    mutating func retime(_ to: [Double], path: Bool) {
        guard to.count == keys.count else { return }
        // In an order in which none has to pass another one.
        for i in keys.indices.reversed() where to[i] > keys[i].t + 1e-9 { moveKey(i, to: to[i], path: path) }
        for i in keys.indices where to[i] < keys[i].t - 1e-9 { moveKey(i, to: to[i], path: path) }
    }

    fileprivate mutating func carry(from old: Double, to new: Double, head: Double, near: Double, path: Bool) {
        guard keys.count > 1 else { return }
        let t = keys.map { $0.t + head }, n = keys.count
        func still(_ i: Int) -> Bool {
            if keys[i].v == keys[i + 1].v { return true }
            guard let a = keys[i].v.components, let b = keys[i + 1].v.components, a.count == b.count else { return false }
            return zip(a, b).allSatisfy { abs($0 - $1) < 1e-6 }
        }
        // What lies between the two: the longest rest, or the one movement that takes most of the clip.
        let gaps = (0..<n - 1).map { (i: $0, long: t[$0 + 1] - t[$0]) }
        guard let m = gaps.filter({ still($0.i) }).max(by: { $0.long < $1.long })?.i ?? gaps.first(where: { $0.long > old * 0.6 })?.i else { return }
        let atStart = t[0] < near, atEnd = t[n - 1] > old - near
        guard atStart || atEnd else { return }
        // When both don't fit any more they get quicker.
        let long = (atStart ? t[m] : 0) + (atEnd ? old - t[m + 1] : 0), k = long > new ? new / long : 1
        let to = t.indices.map { i -> Double in
            if i <= m { return atStart ? t[i] * k : t[i] - head }
            return atEnd ? new - (old - t[i]) * k : t[i] - head
        }
        if zip(to, to.dropFirst()).allSatisfy({ $0 < $1 + 1e-9 }) { retime(to, path: path) }
    }
}
