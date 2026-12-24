import EditCore
import Foundation

extension Clip {
    private static let bars = "fillBars"
    /// Whether what it leaves free in the frame is filled with a soft copy of it.
    public var blursBars: Bool { effects.contains { $0.type == Clip.bars } }
    /// What is done to its picture: without the effect that only fills the room beside it.
    var realEffects: [Effect] { effects.filter { $0.type != Clip.bars } }
    /// `new`: an id for the effect that does it. `blur`: how soft the copy is, if that is said.
    public mutating func blurBars(_ on: Bool, _ new: ID = "", blur: Double? = nil) {
        if !on { effects.removeAll { $0.type == Clip.bars } } else if !blursBars { effects.append(Effect(id: new, type: Clip.bars)) }
        if let blur, let i = effects.firstIndex(where: { $0.type == Clip.bars }) { effects[i].params["blur"] = Prop(.number(blur.clamped(0, 800))) }
    }
}

/// Another size or shape of frame. What is measured in pixels goes with it, titles are laid out anew, and what stood in a corner still does.
public enum Reframe {
    /// For the app: the same, with everything that has to be looked at together. The videos and pictures that filled the whole frame go on filling it,
    /// cut off at the sides; upright ones in a wide frame would lose their heads, so they keep bars. Gives back which are cut and which have bars.
    public static func fit(_ id: ID, _ width: Int, _ height: Int, in p: inout Project) -> (cut: [ID], barred: [ID]) {
        let before = p
        change(id, width, height, in: &p)
        Titles.settle(from: before, id, nil, in: &p)
        guard let old = before.comp(id), let new = p.comp(id) else { return ([], []) }
        let bars = new.clips.filter { k in
            guard Structure.showsBars(k, p, new), let was = old.clip(k.id), !Structure.hasBars(was, before, old), let b = Sizing.box(was, before, old, at: was.start + was.duration / 2) else { return false }
            let half = old.size * 0.485
            return b.min.x <= -half.x && b.min.y <= -half.y && b.max.x >= half.x && b.max.y >= half.y
        }
        let upright = bars.filter { let n = Sizing.natural($0, p, new); return n.y > n.x && new.width >= new.height }.map(\.id), cut = bars.map(\.id).filter { !upright.contains($0) }
        p.edit(id) { c in for i in c.clips.indices where cut.contains(c.clips[i].id) { c.clips[i].fit = .fill } }
        return (cut, upright)
    }

    /// For the app: new clips on the main lane sit in the frame as those of their shape do there, when these all fill it or all have blurred bars.
    public static func seat(_ new: Set<ID>, _ comp: ID, in p: inout Project) {
        guard let c = p.comp(comp), case let all = odd(c, p) else { return }
        for (k, shape) in all where new.contains(k.id) && k.fit == .fit {
            let like = all.filter { !new.contains($0.clip.id) && $0.shape == shape }.map(\.clip), fills = like.allSatisfy { $0.fit == .fill }
            guard !like.isEmpty, fills || like.allSatisfy(\.blursBars), case let e = p.newID("e") else { continue }
            p.edit(comp) { c in if let i = c.index(k.id) { if fills { c.clips[i].fit = .fill } else { c.clips[i].blurBars(true, e) } } }
        }
    }

    /// Which of them leave bars, and where those are, unless others of their shape do so already: then that is how it is meant.
    public static func barred(_ new: Set<ID>, _ c: Comp, _ p: Project) -> (clips: [Clip], place: String) {
        let all = odd(c, p).filter { $0.clip.fit != .fill && !$0.clip.blursBars }, known = Set(all.filter { !new.contains($0.clip.id) }.map(\.shape))
        let news = all.filter { new.contains($0.clip.id) && !known.contains($0.shape) }, flat = news.filter { $0.shape == .flat }.count
        return (news.map(\.clip), flat == 0 ? "at the sides" : flat == news.count ? "above and below" : "around them")
    }

    /// As a frame sees a picture of another shape: flatter, narrower, or upright in a wide one. (That one would lose its head if it were cut.)
    private enum Shape { case flat, narrow, upright }
    /// The pictures of the main lane that don't have the shape of the frame, however they sit in it.
    private static func odd(_ c: Comp, _ p: Project) -> [(clip: Clip, shape: Shape)] {
        Timeline.lane(0, of: c).compactMap { k in
            var whole = k
            whole.fit = .fit
            guard Structure.hasBars(whole, p, c), case let n = Sizing.natural(whole, p, c) else { return nil }
            return (k, n.y < c.size.y * 0.97 ? .flat : n.y > n.x && c.width >= c.height ? .upright : .narrow)
        }
    }

    /// Takes a nested clip apart. What was laid out in there for a frame of another size is laid out for this one first, as if it had been here when
    /// the format was changed: its titles would stand beside the frame.
    public static func unnest(_ id: ID, in comp: ID, _ p: inout Project) -> Timeline.Apart? {
        guard let c = p.comp(comp), let k = c.clip(id), Timeline.isPlain(k), let inner = p.comp(k.comp), isOther(inner, c) else { return Timeline.unnest(id, in: comp, &p) }
        let cut = fit(inner.id, c.width, c.height, in: &p).cut
        // Where it had bars itself, the pictures in it have them.
        if k.fit != .fill { p.edit(inner.id) { n in for i in n.clips.indices where cut.contains(n.clips[i].id) { n.clips[i].fit = inner.clip(n.clips[i].id)?.fit ?? .fit } } }
        // (Where else it plays it stays as it was.)
        defer { p.edit(inner.id) { $0 = inner } }
        return Timeline.unnest(id, in: comp, &p)
    }
    static func isOther(_ a: Comp, _ b: Comp) -> Bool { a.width != b.width || a.height != b.height }

    static func change(_ id: ID, _ width: Int, _ height: Int, in p: inout Project) {
        guard let old = p.comp(id), old.width != width || old.height != height, case let before = p else { return }
        var c = old, done: Set<ID> = []
        c.width = width; c.height = height
        let to = Vec2(c.size.x / old.size.x, c.size.y / old.size.y), k = min(c.size.x, c.size.y) / min(old.size.x, old.size.y)
        for i in c.clips.indices { scale(&c.clips[i], to, k) }
        // Designs are drawn for each shape of frame: they know best where their lines go.
        for x in old.clips where [.text, .shape].contains(x.kind) && !done.contains(x.id) {
            let t = Titles.parts(x.id, old), parts = t.isEmpty ? [x] : t, new = Titles.designed(parts, old, in: c)
            if new == nil, parts.count < 2 { continue }
            done.formUnion(parts.map(\.id))
            let carrier = Carrier.of(parts)
            /// Changes those that don't hang on another one of it.
            func move(_ f: (Prop, Clip) -> Prop) { for x in parts where x.parent == nil || x.parent == carrier?.id { if x.id != carrier?.id, let i = c.index(x.id) { c.clips[i].props["position"] = f(c.clips[i].prop("position"), x) } } }
            if let new { for (id, x) in new.clips { if let i = c.index(id) { c.clips[i].props = x.props; c.clips[i].effects = x.effects } } } else {
                // Whatever it is made of stays together.
                move { _, was in was.prop("position").grown(k) }
            }
            if let carrier, let i = c.index(carrier.id) { Carrier.reframe(&c.clips[i], parts, before, old, to, in: c) }
            if let new, !new.moved { continue }
            // One that was put into a corner by hand goes to that corner.
            guard let a = Titles.box(parts, before, old), isInside(a, old.size), let b = Titles.box(parts.compactMap { c.clip($0.id) }, before, c), case let by = way(a, b, old.size, c.size) else { continue }
            move { q, _ in q.grown(1, by) }
        }
        for i in c.clips.indices where !done.contains(c.clips[i].id) { keepInside(i, &c, old, before) }
        p.edit(id) { $0 = c }
    }

    /// Everything measured in pixels: positions follow the width and height, sizes the shorter side.
    private static func scale(_ x: inout Clip, _ to: Vec2, _ k: Double) {
        func scaled(_ v: Value, _ s: ParamSpec) -> Value {
            switch v {
            case .number(let d): return .number(s.id == "wrap" ? d * to.x : d * k)
            case .point(let q): return .point(s.isPosition ? Vec2(q.x * to.x, q.y * to.y) : q * k)
            default: return v
            }
        }
        for s in x.specs where s.unit == .px {
            guard var q = x.props[s.id] else { continue }
            let f = s.isPosition ? max(to.x, to.y) : k
            func faster(_ e: [Ease]) -> [Ease] { e.map { Ease(speed: $0.speed * f, influence: $0.influence) } }
            q.value = scaled(q.value, s)
            for n in q.keys.indices {
                q.keys[n].v = scaled(q.keys[n].v, s)
                q.keys[n].intoEase = faster(q.keys[n].intoEase)
                q.keys[n].outEase = faster(q.keys[n].outEase)
                q.keys[n].pathIn = q.keys[n].pathIn.map { Vec2($0.x * to.x, $0.y * to.y) }
                q.keys[n].pathOut = q.keys[n].pathOut.map { Vec2($0.x * to.x, $0.y * to.y) }
            }
            x.props[s.id] = q
        }
        // Sizes that were never set follow the frame too.
        if x.kind == .text, x.props["size"] == nil { x.props["size"] = Prop(.number(((x.spec("size")?.def.number ?? 96) * k).rounded())) }
        if x.kind == .shape, x.props["shapeSize"] == nil, let d = x.spec("shapeSize")?.def.point { x.props["shapeSize"] = Prop(.point(d * k)) }
    }

    /// What stood inside the frame stays inside, in the corner where it was, and texts are no wider than the frame.
    private static func keepInside(_ i: Int, _ c: inout Comp, _ old: Comp, _ p: Project) {
        let k = c.clips[i], was = old.clips[i], t = k.start + k.duration / 2, size = c.size
        guard k.kind.isVisual, k.kind != .adjustment, k.kind != .null, k.parent == nil, let a = Sizing.box(was, p, old, at: t), isInside(a, old.size) else { return }
        if k.kind == .text, k.props["wrap"] == nil, k.props["size"]?.keys.isEmpty ?? true, case let share = size.x * 0.88 / max(1, Sizing.shown(k, p, c, at: k.duration / 2).x), share < 1 {
            // A few words get smaller; sentences break, as they do in upright videos.
            if share > 0.85 || k.says.split(separator: " ").count < 4 { c.clips[i].props["size"] = Prop(.number((k.prop("size").value.number * share).rounded(.down))) } else { c.clips[i].props["wrap"] = Prop(.number((size.x * 0.88).rounded())) }
        }
        if k.notes == Structure.note, (was.prop("position").value.point - Structure.place(old.size)).length < 2 { c.clips[i].props["position"] = Prop(.point(Structure.place(size))); return }
        guard let b = Sizing.box(c.clips[i], p, c, at: t), case let by = way(a, b, old.size, size, single: true), by.length > 0.5 else { return }
        c.clips[i].props["position"] = c.clips[i].prop("position").grown(1, by)
    }

    private static func isInside(_ b: Titles.Box, _ size: Vec2) -> Bool { b.min.x > -size.x / 2 - 1 && b.max.x < size.x / 2 + 1 && b.min.y > -size.y / 2 - 1 && b.max.y < size.y / 2 + 1 }

    /// How far a box has to go in the new frame: to the same distance from the edges that it was close to. Where it wasn't close to any, its middle
    /// keeps its share of the way; a single clip has that by its position.
    private static func way(_ a: Titles.Box, _ b: Titles.Box, _ old: Vec2, _ new: Vec2, single: Bool = false) -> Vec2 {
        func along(_ a: (Double, Double), _ b: (Double, Double), _ old: Double, _ new: Double) -> Double {
            let k = new / old, before = a.0 + old / 2, after = old / 2 - a.1
            if before < after * 0.5 { return -new / 2 + before * k - b.0 }
            if after < before * 0.5 { return new / 2 - after * k - b.1 }
            return single ? 0 : ((a.0 + a.1) * k - b.0 - b.1) / 2
        }
        return Vec2(along((a.min.x, a.max.x), (b.min.x, b.max.x), old.x, new.x), along((a.min.y, a.max.y), (b.min.y, b.max.y), old.y, new.y))
    }
}
