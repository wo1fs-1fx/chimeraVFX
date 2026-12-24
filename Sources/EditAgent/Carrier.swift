import EditCore
import EditRender
import Foundation
import simd

public extension Comp {
    /// Some clips are deleted, or go into another composition: what follows them stays where it is on the picture. (A title without what moved it
    /// is as it was before.)
    ///   - now: the moment at which it does. Without one it is the middle of its time.
    mutating func part(from ids: Set<ID>, _ e: Evaluator, at now: Double? = nil) { letGo(of: ids.filter { i in e.comp.clip(i).map { !Carrier.isOne($0) } ?? false }, e, at: now) }
}

/// Moves a title as one thing. All it is made of follows an invisible clip, so what its design does by itself goes on as it was. While a command is
/// at work that clip is a rectangle as large as the title: whatever can move a clip can move it.
public enum Carrier {
    private static let note = "Moves the whole title: all of it follows this clip."
    private static let places = ["position", "scale", "rotation", "rotationX", "rotationY", "depth"]

    public static func isOne(_ k: Clip) -> Bool { k.kind == .null && k.notes == note }
    static func of(_ title: [Clip]) -> Clip? { title.first(where: isOne) }

    /// Whether a movement of this property is one of the whole title. Colors, letters and settings of effects belong to the clip that is named.
    static func moves(_ name: String, _ title: [Clip], _ named: Clip) -> Bool {
        let k = isOne(named) ? Titles.main(title) ?? named : named
        return Finder.slot(name, k, note: { _ in }).map { $0.owner == .clip && (places + ["opacity"]).contains($0.spec.id) } ?? false
    }

    static func fades(_ name: String, _ title: [Clip]) -> Bool { Titles.main(title).flatMap { Finder.slot(name, $0, note: { _ in }) }.map { $0.owner == .clip && $0.spec.id == "opacity" } ?? false }

    /// `f` gets a clip that stands for the title; what it does to that is done to all of it. With `seen` numbers for its place and size are meant as
    /// those of that clip of the title, the way get_clip shows them. Else its place is the title's middle.
    static func change<R>(_ title: [Clip], seen named: Clip? = nil, _ comp: ID, _ call: Call, in p: inout Project, _ f: (Clip, inout Project) throws -> R) throws -> R {
        guard let c = p.comp(comp), case let parts = title.compactMap({ c.clip($0.id) }), case let old = of(parts), case let rest = parts.filter({ !isOne($0) }),
              let from = rest.map(\.start).min(), let to = rest.map(\.end).max(), let top = rest.map(\.lane).max() else { throw CommandError("That title isn't there any more.") }
        // The title as it is without being moved.
        var bare = c
        if let old {
            bare.clips.removeAll { $0.id == old.id }
            for i in bare.clips.indices where bare.clips[i].parent == old.id { bare.clips[i].parent = nil }
        }
        let still = rest.compactMap { bare.clip($0.id) }, box = Titles.box(still, p, bare) ?? (c.size * -0.5, c.size * 0.5), sum = box.min + box.max
        let middle = Vec2((sum.x * 50).rounded() / 100, (sum.y * 50).rounded() / 100), before = p
        var h = old ?? {
            var n = Clip(id: p.newID("c"), kind: .null, name: "Whole title", lane: Timeline.freeLane(from: top + 1, from, to, in: c), start: from, duration: to - from)
            n.link = rest[0].link; n.notes = note
            n.props = ["anchor": Prop(.point(middle)), "position": Prop(.point(middle))]
            return n
        }()
        // Somebody may have cut something off the title.
        let cut = from - h.start
        if cut != 0 { h.eachProp { $1.shiftKeys(by: -cut) } }
        h.start = from; h.duration = to - from

        let e = Evaluator(project: p, comp: bare), one = named.flatMap { n in still.first { $0.id == n.id } }
        /// Something this far from the point that the title moves by, as the title is turned and scaled by now.
        func turned(_ q: Vec2) -> Vec2 { let v = Geometry.world(h, e, time: h.start + h.duration / 2) * SIMD4(q.x, q.y, 0, 0); return Vec2(v.x, v.y) }
        // With other words the title may have got another middle. It turns and grows around that from now on.
        let moved = middle - h.prop("anchor").value.point
        if moved.length > 0.005, !["anchor", "scale", "rotation", "rotationX", "rotationY", "depth"].contains(where: { h.prop($0).isAnimated }) {
            h.props["position"] = h.prop("position").grown(1, turned(moved))
            h.props["anchor"] = Prop(.point(middle))
        }
        let was = h, by = turned((one.map { spot($0, e) } ?? middle) - h.prop("anchor").value.point)
        // (An ease can leave 100.0000001 behind.)
        let own = one.map { (e.value($0, "scale", at: $0.duration / 2).point.x * 1e4).rounded() / 1e6 } ?? 1, size = own > 0.0001 ? own : 1
        var s = h
        s.kind = .shape; s.notes = nil
        s.props["shapeSize"] = Prop(.point(box.max - box.min))
        s.props["anchor"] = h.prop("anchor").grown(1, middle * -1)
        s.props["position"] = h.prop("position").grown(1, by)
        s.props["scale"] = h.props["scale"]?.grown(size) ?? (size == 1 ? nil : Prop(.point(Vec2(100, 100) * size)))
        // What an earlier movement gave all of them, like a blur, is there to be found: else the same one would put a second one on top.
        let lit = Titles.seen(still, c).filter { !$0.locked && !c.lane($0.lane).locked }, had = common(lit, from, s.id)
        s.effects = had.map(\.effect)
        p.edit(comp) { c in if let i = c.index(s.id) { c.clips[i] = s } else { c.clips.append(s) } }

        let known = named?.id ?? rest.first { $0.id == call["clip"]?.text }?.id ?? (Titles.main(rest) ?? rest[0]).id, told = call.warnings.count, lone = call.draft?.lone.count ?? 0
        let r: R
        do { r = try f(s, &p) } catch { p = before; throw (error as? CommandError).map { CommandError(said($0.message, h, rest, known)) } ?? error }
        call.hush(to: call.warnings.enumerated().map { $0 < told ? $1 : said($1, h, rest, known) })
        if let d = call.draft { for i in d.lone.indices where i >= lone { d.lone[i].note = said(d.lone[i].note, h, rest, known) } }
        guard let n = p.comp(comp)?.clip(h.id) else { p = before; return r }
        for id in places { h.props[id] = n.props[id] }
        h.props["position"] = n.prop("position").grown(1, by * -1)
        h.props["scale"] = n.props["scale"]?.grown(1 / size)
        h.props["anchor"] = n.prop("anchor").grown(1, middle)
        let locked = rest.filter(c.isLocked), idle = isIdle(h)
        // What is locked and hangs on it since before, or on another clip of the title, would go along.
        let tied = locked.filter { k in k.parent.map { u in u == old?.id || rest.contains { $0.id == u && !c.isLocked($0) } } ?? false }
        // (With it goes what was said of the change.)
        if !tied.isEmpty, places.contains(where: { JSON.from(h.prop($0)) != JSON.from(was.prop($0)) }) { p = before; call.unsay(after: told); throw Titles.held(rest, tied, "get another place or movement", Finder(project: p, comp: c, open: call.open, call: call)) }
        if locked.count > tied.count, !idle { let still = locked.filter { k in !tied.contains { $0.id == k.id } }; call.warn("\(Finder.some(still)) \(still.count == 1 ? "is" : "are") locked and \(still.count == 1 ? "doesn't" : "don't") move with the title.") }

        // What only a picture can have goes to all that can be seen of it.
        let more = n.effects.filter { e in !had.contains { $0.effect.id == e.id } }, effects = Dictionary(uniqueKeysWithValues: lit.map { k in (k.id, more.map { $0.copy(p.newID("e")) }) })
        p.edit(comp) { c in
            if idle { c.clips.removeAll { $0.id == h.id } } else if let i = c.index(h.id) { c.clips[i] = h }
            for i in c.clips.indices where rest.contains(where: { $0.id == c.clips[i].id }) && !locked.contains(where: { $0.id == c.clips[i].id }) {
                var x = c.clips[i]
                if idle { if x.parent == h.id { x.parent = nil } } else if x.parent == nil { x.parent = h.id }
                if let new = effects[x.id] {
                    let late = x.start - from
                    if let q = n.props["opacity"] { x.props["opacity"] = faded(x.prop("opacity"), by: q, late: late, long: x.duration, seed: h.id) }
                    for e in had {
                        guard let i = x.effects.firstIndex(where: { $0.id == e.on[x.id] }) else { continue }
                        guard let now = n.effects.first(where: { $0.id == e.effect.id }) else { x.effects.remove(at: i); continue }
                        if now != e.effect { x.effects[i].params = shifted(now, -late).params }
                    }
                    x.effects += new.map { shifted($0, -late) }
                    if n.motionBlur { x.motionBlur = true }
                }
                c.clips[i] = x
            }
        }
        return r
    }

    /// Nobody knows the clip that stands for a title. What is said of it is said of the title, and a call for it names a clip that is there.
    private static func said(_ s: String, _ h: Clip, _ title: [Clip], _ known: ID) -> String {
        let bare = s.replacingOccurrences(of: "\"\(h.id)\"", with: "\"\(known)\"").replacingOccurrences(of: h.label, with: h.id).replacingOccurrences(of: "“\(h.name)”", with: h.id)
        return bare.replacingOccurrences(of: "(?<!\")\\b\(h.id)\\b", with: "the title \(Titles.ids(title))", options: .regularExpression).replacingOccurrences(of: "(^|[.!?] )the title", with: "$1The title", options: .regularExpression)
    }

    /// The opacity of a title at one moment. Each of its clips has its own: all that can be seen are as strong then, and before and after that each goes on
    /// as it did. `f` sets it on the one that says most, which has the time of the title for that.
    static func moment<R>(_ title: [Clip], _ comp: ID, _ call: Call, in p: inout Project, at time: (Clip) throws -> Double, _ f: (Clip, inout Project) throws -> R) throws -> R {
        guard let c = p.comp(comp), case let rest = title.filter({ !isOne($0) }), let main = Titles.main(rest) ?? rest.first,
              let from = rest.map(\.start).min(), let to = rest.map(\.end).max() else { throw CommandError("That title isn't there any more.") }
        let shut = Titles.seen(rest, c).filter { $0.locked || c.lane($0.lane).locked }, strong = full(main.prop("opacity"))
        if !shut.isEmpty { call.warn("\(Finder.some(shut)) \(shut.count == 1 ? "is" : "are") locked and stayed as \(shut.count == 1 ? "it was" : "they were").") }
        var s = main, tried = p
        // (Where it begins and ends the title does.)
        if var q = s.props["opacity"] {
            for i in q.keys.indices { let t = q.keys[i].t; q.keys[i].t = t < 0.001 ? 0 : t > main.duration - 0.001 ? to - from : t + main.start - from }
            s.props["opacity"] = q
        }
        s.start = from; s.duration = to - from
        Edits.change(main.id, comp, in: &tried) { $0 = s }
        let t = try time(s), ease = try Motion.curve("easyEase"), told = call.warnings.count, lone = call.draft?.lone.count ?? 0, r = try f(s, &tried)
        call.hush(to: call.warnings.enumerated().map { $0 < told ? $1 : said($1, main, rest, main.id) })
        if let d = call.draft { for i in d.lone.indices where i >= lone { d.lone[i].note = said(d.lone[i].note, main, rest, main.id) } }
        guard let new = tried.comp(comp)?.clip(main.id)?.prop("opacity") else { return r }
        for k in Titles.seen(rest, c) where !shut.contains(where: { $0.id == k.id }) {
            var q = k.prop("opacity")
            let own = full(q), late = from + t - k.start, at = t > s.duration + 0.001 ? late : late.clamped(0, k.duration), v = new.keyed(at: t, path: false).number * own / strong
            // One that comes later than the main words, or goes sooner, does that in its own way.
            if q.keys.count > 1, from + t < k.start && k.start > main.start + 0.05 && q.keys[0].t < 0.05 || from + t > k.end && k.end < main.end - 0.05 && q.keys[q.keys.count - 1].t > k.duration - 0.05 { continue }
            q.value = .number(own)
            if q.keys.isEmpty, at > 0.001, new.keys.count > 1 { q.setKey(0, q.value, path: false) }
            let had = q.keyIndex(at: at) != nil, i = q.setKey(at, .number(min(100, v)), path: false)
            if !had, i > 0 { q.setCurve(i - 1, ease, path: false) }
            Edits.change(k.id, comp, in: &p) { $0.props["opacity"] = q }
        }
        return r
    }

    private static func shifted(_ e: Effect, _ by: Double) -> Effect { var e = e; for id in e.params.keys { e.params[id]?.shiftKeys(by: by) }; return e }

    /// The animated effects that all of these clips have alike, in the time of the title, with the id that each has on every clip. They are called as a
    /// movement calls what it brings along.
    private static func common(_ seen: [Clip], _ from: Double, _ id: ID) -> [(effect: Effect, on: [ID: ID])] {
        guard let first = seen.first else { return [] }
        func alike(_ a: Prop?, _ b: Prop?) -> Bool {
            guard var a, let b, a.keys.count == b.keys.count, zip(a.keys, b.keys).allSatisfy({ abs($0.t - $1.t) < 1e-6 }) else { return false }
            for i in a.keys.indices { a.keys[i].t = b.keys[i].t }
            return a == b
        }
        var out: [(effect: Effect, on: [ID: ID])] = []
        for var e in first.effects.map({ shifted($0, first.start - from) }) where e.mask == nil && e.params.values.contains(where: \.isAnimated) {
            var on: [ID: ID] = [:]
            for k in seen {
                on[k.id] = k.effects.first { x in
                    let y = shifted(x, k.start - from)
                    return !out.contains { $0.on[k.id] == x.id } && y.type == e.type && y.enabled == e.enabled && y.mask == nil && Set(y.params.keys) == Set(e.params.keys) && e.params.allSatisfy { alike(y.params[$0.key], $0.value) }
                }?.id
            }
            guard on.count == seen.count else { continue }
            let n = out.filter { $0.effect.type == e.type }.count
            e.id = "\(id)-\(e.type)\(n == 0 ? "" : "-\(n + 1)")"
            out.append((e, on))
        }
        return out
    }

    /// New clips of a title, like a line that somebody gave words again, move with the rest of it.
    static func attach(_ ids: [ID], in p: inout Project) {
        for c in p.comps {
            for k in ids.compactMap(c.clip) where k.parent == nil && !isOne(k) { if let h = of(Titles.parts(k.id, c)) { Edits.change(k.id, c.id, in: &p) { $0.parent = h.id } } }
        }
    }

    /// In a frame of another shape the title has another middle. What moves it goes as far from there as before, as a part of the frame. `c` has the title as
    /// it is laid out now, `h` still what it was in `old`, but scaled.
    static func reframe(_ h: inout Clip, _ title: [Clip], _ p: Project, _ old: Comp, _ to: Vec2, in c: Comp) {
        guard let was = of(title) else { return }
        func middle(_ c: Comp) -> Vec2? {
            var bare = c
            for i in bare.clips.indices where bare.clips[i].parent == h.id { bare.clips[i].parent = nil }
            return Titles.box(title.compactMap { bare.clip($0.id) }, p, bare).map { ($0.min + $0.max) * 0.5 }
        }
        guard let a = middle(old), let b = middle(c) else { return }
        func stretched(_ q: Vec2) -> Vec2 { Vec2(q.x * to.x, q.y * to.y) }
        // (Where it turns around counts from the title's middle, like a point of a picture.)
        h.props["anchor"] = was.prop("anchor").grown(1, b - a)
        h.props["position"] = h.prop("position").grown(1, b - stretched(a))
    }

    /// What it does with the title: "position animated, rotation 10°".
    static func about(_ h: Clip) -> String {
        h.specs.compactMap { s -> String? in
            guard s.id != "anchor", let q = h.props[s.id] else { return nil }
            if q.isAnimated { return "\(s.id) \(q.expression == nil ? "animated" : "by expression")" }
            return s.id == "position" ? (q.value.point - h.prop("anchor").value.point).length < 0.006 ? nil : "moved" : q.value == s.def ? nil : "\(s.id) \(s.describe(q.value))"
        }.joined(separator: ", ")
    }

    /// Where the point of a clip that its position tells is in the frame, when it is at rest.
    private static func spot(_ k: Clip, _ e: Evaluator) -> Vec2 {
        let t = k.duration / 2
        if k.parent == nil { return e.value(k, "position", at: t).point }
        let a = e.value(k, "anchor", at: t).point, v = Geometry.world(k, e, time: k.start + t) * SIMD4(a.x, a.y, 0, 1)
        return Vec2(v.x, v.y)
    }

    /// It neither moves nor is anywhere else than the title by itself.
    private static func isIdle(_ h: Clip) -> Bool {
        let p = h.prop("position"), a = h.prop("anchor")
        guard !p.isAnimated, !a.isAnimated, (p.value.point - a.value.point).length < 0.006 else { return false }
        return h.specs.allSatisfy { s in
            guard s.id != "position", s.id != "anchor", let q = h.props[s.id] else { return true }
            return !q.isAnimated && zip(q.value.components ?? [], s.def.components ?? []).allSatisfy { abs($0 - $1) < 1e-4 }
        }
    }

    /// How strong a clip is where it doesn't fade.
    private static func full(_ q: Prop) -> Double { let n = q.keys.map(\.v.number).max() ?? 0; return n > 0 ? n : q.value.number > 0 ? q.value.number : 100 }

    /// The title fades. What a clip of it does in that time gives way; before and after, it goes on as far as the title can be seen then. A clip that
    /// comes later or goes sooner fades in the time it has.
    private static func faded(_ own: Prop, by q: Prop, late: Double, long: Double, seed: ID) -> Prop {
        func scaled(_ k: Keyframe, _ f: Double) -> Keyframe {
            var k = k
            k.v = .number(k.v.number * f)
            k.intoEase = k.intoEase.map { Ease(speed: $0.speed * f, influence: $0.influence) }
            k.outEase = k.outEase.map { Ease(speed: $0.speed * f, influence: $0.influence) }
            return k
        }
        var out = own
        if let first = q.keys.first, let last = q.keys.last {
            let a = max(0, first.t - late), b = min(long, last.t - late), start = first.v.number / 100, end = last.v.number / 100
            if b - a < 0.02 {
                let f = last.t - late < long / 2 ? end : start
                out.keys = own.keys.map { scaled($0, f) }
                out.value = .number(own.value.number * f)
            } else {
                var new = q.keys.map { k in var k = scaled(k, full(own) / 100); k.t -= late; return k }
                new[0].t = a; new[new.count - 1].t = b
                new = new.enumerated().filter { $0.offset == 0 || $0.offset == new.count - 1 || $0.element.t > a + 0.001 && $0.element.t < b - 0.001 }.map(\.element)
                out.keys = own.keys.filter { $0.t < a - 0.001 }.map { scaled($0, start) } + new + own.keys.filter { $0.t > b + 0.001 }.map { scaled($0, end) }
                out.value = out.keys.last?.v ?? out.value
            }
        } else if q.expression == nil {
            out.keys = own.keys.map { scaled($0, q.value.number / 100) }
            out.value = .number(own.value.number * q.value.number / 100)
        }
        // (All of it flickers in the same way.)
        if let code = q.expression, own.expression == nil { out.expression = code; out.ahead = q.ahead + late; out.seed = q.seed ?? "\(seed).opacity" }
        return out
    }
}
