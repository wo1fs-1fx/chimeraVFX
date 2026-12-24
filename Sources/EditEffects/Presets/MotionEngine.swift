import EditCore
import Foundation
import simd

/// Puts movements on clips and takes them off again.
enum Motion {
    static let moves: [Move] = MotionIn.all + MotionOut.all + MotionAccents.all + MotionCamera.all + MotionLoops.all

    typealias Context = MotionPreset.Context

    static func apply(_ m: Move, to clip: inout Clip, _ ctx: Context) {
        let whole = clip.duration, rate = ctx.comp.rate
        guard whole > 1e-6, whole.isFinite else { return }
        /// Whole frames, at least one, at most the clip.
        func frames(_ t: Double) -> Double { min(whole, max(rate.time(ofFrame: 1), rate.time(ofFrame: rate.nearestFrame(t)))) }
        var want = ctx.duration.isFinite && ctx.duration > 0 ? ctx.duration : m.duration
        if let p = m.pace, abs(want - m.duration) < 1e-6 { want = min(p(clip), whole * 0.6) }
        var length = frames(want)

        switch m.group {
        case .enter, .leave:
            let arriving = m.group == .enter
            var text = Letters(clip, whole)
            for l in Layer.find(m.group, in: clip, ctx) { take(l, from: &clip, ctx); if l.move.letters != nil { text.drop(arriving) } }
            // When both don't fit, in and out share the clip in proportion.
            var other = Layer.find(arriving ? .leave : .enter, in: clip, ctx).first
            let crowded = other.map { arriving ? $0.start < length - 1e-6 : $0.end > whole - length + 1e-6 } ?? false
            if crowded, let o = other {
                let from = arriving ? 0 : min(0, o.start), to = arriving ? max(whole, o.end) : whole, k = (to - from) / (length + o.length)
                length = max((to - from) * 0.1, frames(length * k))
                other = take(o, from: &clip, ctx, keep: true).moved(to: arriving ? length : from, length: to - from - length, rate)
            }
            let start = arriving ? 0 : whole - length
            lay(m, at: start, length: length, on: &clip, ctx)
            if crowded, let o = other { lay(o, on: &clip) }
            if let s = m.letters { text.set(arriving, s(Stage(clip, ctx, duration: length, restsAt: start)), from: start, to: start + length) }
            text.write(&clip)
        case .emphasis:
            // Near the end it gets shorter; too short to be seen, it starts earlier instead.
            var at = ctx.at.isFinite ? ctx.at.clamped(0, whole) : 0
            length = frames(max(min(length, whole - at), min(length * 0.4, whole)))
            at = max(0, min(rate.time(ofFrame: rate.nearestFrame(at)), whole - length))
            for l in Layer.find(.emphasis, in: clip, ctx) where l.start < at + length - 1e-6 && l.end > at + 1e-6 { take(l, from: &clip, ctx) }
            lay(m, at: at, length: length, on: &clip, ctx)
        case .camera:
            // It goes under what the clip does by itself: that is taken off and put back on top.
            var over: [Layer] = []
            for g in [Move.Group.emphasis, .enter, .leave] { for l in Layer.find(g, in: clip, ctx) { over.append(take(l, from: &clip, ctx, keep: true)) } }
            stop(.camera, &clip, ctx)
            lay(m, at: 0, length: whole, on: &clip, ctx)
            let k = growth(m, clip, ctx)
            if k > 1 { enlarge(&clip, k) }
            // The size may be another one now, and with it the way out of the frame. What nobody changed is made anew for it.
            for l in over.reversed() { if l.off < 0.01 { lay(l.move, at: l.start, length: l.length, amount: l.amount, on: &clip, ctx) } else { lay(l, on: &clip) } }
        case .loop:
            stop(.loop, &clip, ctx)
        }
        if let code = m.code?(Stage(clip, ctx, duration: want, restsAt: 0)) { add(code, m.name, &clip) }
        if m.blur { clip.motionBlur = true }
    }

    /// Lets the letters of a title arrive or leave in a way of their own. Another movement put on it later takes its place.
    static func type(_ clip: inout Clip, arriving: Bool, seconds: Double, _ settings: [String: Value]) {
        let from = arriving ? 0 : clip.duration - seconds
        var text = Letters(clip, clip.duration)
        text.set(arriving, settings, from: from, to: from + seconds)
        clip.props[arriving ? "reveal" : "conceal"] = Prop([(from, 0, .even), (from + seconds, 100, .end)], path: false)
        text.write(&clip)
    }

    /// The movement of a group that is on a clip now, if it is one of ours.
    static func current(_ group: Move.Group, on clip: Clip, _ ctx: Context) -> Layer? {
        if let l = Layer.find(group, in: clip, ctx).last { return l }
        let names = Set(clip.props.values.compactMap(\.expression).flatMap { $0.components(separatedBy: "\n") })
        return moves.first { $0.group == group && $0.code != nil && names.contains("// \($0.name)") }.map { Layer(move: $0, start: 0, length: clip.duration) }
    }

    /// Takes the movements of a group off a clip; it stays where it rests.
    static func remove(_ group: Move.Group, from clip: inout Clip, _ ctx: Context) {
        var text = Letters(clip, clip.duration)
        for l in Layer.find(group, in: clip, ctx) where group != .camera { take(l, from: &clip, ctx); if l.move.letters != nil { text.drop(group == .enter) } }
        text.write(&clip)
        stop(group, &clip, ctx)
    }

    // MARK: Keyframes

    static func prop(_ t: Track.Target, _ clip: Clip) -> Prop? {
        switch t {
        case .clip(let id): return clip.props[id]
        case .effect(let type, let param): return clip.effects.first { $0.type == type && $0.params[param]?.keys.isEmpty == false }?.params[param]
        }
    }

    private static func lay(_ m: Move, at start: Double, length: Double, amount: Double? = nil, on clip: inout Clip, _ ctx: Context) {
        let stage = Stage(clip, ctx, duration: length, restsAt: m.group == .enter ? start + length : start)
        let list = m.all(stage).map { $0.scaled(amount ?? stage.amount).placed(at: start, length: length, ctx.comp.rate) }
        lay(Layer(move: m, start: start, length: length, tracks: m.group == .emphasis || m.grows || !m.hide.isEmpty ? stage.filling(list, m.group) : list), on: &clip)
    }

    private static func lay(_ l: Layer, on clip: inout Clip) {
        func ground(_ p: Prop, _ spec: ParamSpec?, _ first: Double, _ last: Double) -> Prop {
            var p = p
            if l.move.group == .enter { p.leadIn(from: first, to: last, path: p.followsPath(spec)) }
            if l.move.group == .leave { p.leadOut(from: first, to: last, path: p.followsPath(spec)) }
            return p
        }
        var tracks = l.tracks
        // Turning around an edge needs a position that stands still: it changes together with the anchor. Else it turns around the middle.
        if tracks.contains(where: { $0.target == .clip("anchor") }), let spec = clip.spec("position"), let p = clip.props["position"] {
            let q = ground(p, spec, l.start, l.end), path = q.followsPath(spec)
            if q.keys.indices.dropLast().contains(where: { q.keys[$0].t < l.end - 1e-6 && q.keys[$0 + 1].t > l.start + 1e-6 && q.moves($0, path: path) }) {
                tracks.removeAll { [.clip("anchor"), .clip("position"), .clip("depth")].contains($0.target) }
            }
        }
        for t in tracks {
            guard let first = t.keys.keys.first?.t, let last = t.keys.keys.last?.t else { continue }
            func change(_ p: inout Prop, _ spec: ParamSpec?) {
                var over = t.keys
                if spec?.isPosition == true, !p.followsPath(spec) { over.splitDimensions() }
                if p.followsPath(spec), over.split { p.splitDimensions() }
                p = ground(p, spec, first, last)
                p = p.with(over, times: t.times, path: p.followsPath(spec), leaves: l.move.group == .leave)
            }
            switch t.target {
            case .clip(let id):
                guard let spec = clip.spec(id) else { continue }
                var p = clip.props[id] ?? Prop(spec.def)
                change(&p, spec)
                clip.props[id] = p
            case .effect(let type, let param):
                // One that does nothing where this movement rests can be used again: the blur of "in" also blurs "out".
                let rest = l.move.group == .leave ? first : last
                func idle(_ e: Effect) -> Bool { e.type == type && e.enabled && e.params[param].map { $0.expression == nil && $0.keyed(at: rest, path: false).number == 0 } ?? false }
                let i = clip.effects.firstIndex(where: idle) ?? {
                    var id = "\(clip.id)-\(type)", n = 2
                    while clip.effects.contains(where: { $0.id == id }) { id = "\(clip.id)-\(type)-\(n)"; n += 1 }
                    var e = Effect(id: id, type: type, params: t.with.mapValues { Prop($0) })
                    e.params[param] = Prop(0)
                    clip.effects.append(e)
                    return clip.effects.count - 1
                }()
                var p = clip.effects[i].params[param] ?? Prop(0)
                change(&p, nil)
                clip.effects[i].params[param] = p
            }
        }
    }

    /// Takes a movement off a clip and returns its keyframes, to put them back somewhere else. `keep` leaves an effect it brought along where it is.
    @discardableResult
    private static func take(_ l: Layer, from clip: inout Clip, _ ctx: Context, keep: Bool = false) -> Layer {
        var out = l, steps: [(want: Double, has: Double)] = []
        out.tracks = []
        for (n, t) in l.move.all(Stage(clip, ctx, duration: l.length, restsAt: l.move.group == .enter ? l.end : l.start), looking: true).enumerated() where l.parts.contains(n) {
            guard var p = prop(t.target, clip), let from = t.keys.keys.first?.t else { continue }
            let begin = l.start + from * l.length, count = t.keys.keys.count
            guard let i = p.keys.indices.min(by: { abs(p.keys[$0].t - begin) < abs(p.keys[$1].t - begin) }), i + count <= p.keys.count else { continue }
            let j = i + count - 1, a = p.keys[i].t, b = p.keys[j].t
            var spec: ParamSpec?
            if case .clip(let id) = t.target { spec = clip.spec(id) }

            func below(_ p: Prop) -> Prop {
                var base = p
                let path = p.followsPath(spec)
                switch l.move.group {
                case .enter: base.leadIn(from: a, to: b, path: path)
                case .leave: base.leadOut(from: a, to: b, path: path)
                case .camera: base.keys = []; base.value = rest(p, t)
                default:
                    base.keys.removeSubrange((i + 1)..<j)
                    base.bridge(i, path: path)
                }
                return base
            }
            func slope(_ base: Prop) -> [Double] {
                let path = p.followsPath(spec)
                guard let x = base.keyed(at: a, path: path).components, let y = base.keyed(at: b, path: path).components else { return [] }
                return zip(x, y).map { ($1 - $0) / (b - a) }
            }
            var base = below(p)
            if p.followsPath(spec), slope(base).contains(where: { abs($0) > 1e-4 }) { p.splitDimensions(); base = below(p) }
            let path = p.followsPath(spec)
            var part = Prop(p.value, keys: Array(p.keys[i...j]), split: p.split)
            part.keys[0].into = .linear; part.keys[0].intoEase = []; part.keys[0].pathIn = nil
            part.keys[count - 1].out = .linear; part.keys[count - 1].outEase = []; part.keys[count - 1].pathOut = nil
            let own = part.without(base, slope: slope(base), times: t.times, path: path)
            out.tracks.append(Track(target: t.target, times: t.times, fixed: true, keys: own, with: t.with))
            if !t.fixed { steps += t.steps(own.keys) }
            if l.move.group != .camera { base.dropIdle(at: b, path: path); base.dropIdle(at: a, path: path) }
            // (On from a flicker the steady way there would begin at 120 %.)
            if let spec, let i = l.move.group == .enter ? base.keys.indices.first : l.move.group == .leave ? base.keys.indices.last : nil { base.keys[i].v = spec.limited(base.keys[i].v) }
            base.collapse()
            if spec?.isPosition == true { base.joinDimensions() }

            switch t.target {
            case .clip(let id): clip.props[id] = base.expression == nil && base.keys.isEmpty && base.value == spec?.def ? nil : base
            case .effect(let type, let param):
                guard let k = clip.effects.firstIndex(where: { $0.type == type && $0.params[param]?.keys.isEmpty == false }) else { continue }
                if !keep, base.keys.isEmpty, base.value.number == 0 { clip.effects.remove(at: k) } else { clip.effects[k].params[param] = base }
            }
        }
        // Now that it is apart from what lies below, it shows whether somebody changed it.
        if !steps.isEmpty { out.measure(steps) }
        return out
    }

    /// Where a camera move started from: the keyframe that changes nothing, or the middle of two that mirror each other.
    private static func rest(_ p: Prop, _ t: Track) -> Value {
        let neutral: Double = t.times ? 1 : 0
        if let i = t.keys.keys.firstIndex(where: { ($0.v.components ?? []).allSatisfy { abs($0 - neutral) < 1e-9 } }), i < p.keys.count { return p.keys[i].v }
        guard let a = p.keys.first?.v, let b = p.keys.last?.v else { return p.value }
        return Value.mix(a, b, 0.5)
    }

    // MARK: Camera

    /// How much larger the clip has to be so its edges don't come into the frame while the camera moves.
    private static func growth(_ m: Move, _ clip: Clip, _ ctx: Context) -> Double {
        guard m.cover != .no, clip.spec("scale") != nil else { return 1 }
        let stage = Stage(clip, ctx, duration: clip.duration, restsAt: 0), size = stage.size
        var still = Pose(clip, at: 0)
        for t in m.tracks(stage) { if case .clip(let id) = t.target, let p = clip.props[id] { still.set(id, rest(p, t)) } }
        let w = abs(still.scale.x) / 100 * size.x, h = abs(still.scale.y) / 100 * size.y
        let spans = [.video, .image, .comp, .solid].contains(clip.kind) && (w > ctx.comp.size.x * 0.98 || h > ctx.comp.size.y * 0.98)
        guard still.covers(ctx.comp, size) || (m.cover == .fill && spans) else { return 1 }
        let poses = m.reach?(stage) ?? (0...16).map { Pose(clip, at: clip.duration * Double($0) / 16) }
        let k = Pose.cover(poses, size, ctx.comp)
        return k > 1 ? ((k * 1000 - 1e-6).rounded(.up) + 1) / 1000 : 1
    }

    private static func enlarge(_ clip: inout Clip, _ k: Double) {
        var p = clip.prop("scale")
        let f = Value.point(Vec2(k, k))
        p.value = p.value.joined(f, times: true)
        for i in p.keys.indices {
            p.keys[i].v = p.keys[i].v.joined(f, times: true)
            p.keys[i].intoEase = p.keys[i].intoEase.map { Ease(speed: $0.speed * k, influence: $0.influence) }
            p.keys[i].outEase = p.keys[i].outEase.map { Ease(speed: $0.speed * k, influence: $0.influence) }
        }
        clip.props["scale"] = p
    }

    /// Ends camera moves and loops.
    private static func stop(_ group: Move.Group, _ clip: inout Clip, _ ctx: Context) {
        guard group == .camera || group == .loop else { return }
        var grown: Move?
        if group == .camera {
            for l in Layer.find(.camera, in: clip, ctx) {
                // A picture that was only made larger for the move goes back to its size.
                let k = growth(l.move, normal(clip, l.move, ctx), ctx)
                take(l, from: &clip, ctx)
                restore(&clip, k)
            }
        }
        for m in moves where m.group == group && m.code != nil && drop(m.name, &clip) { grown = m }
        if let m = grown, m.cover != .no { restore(&clip, growth(m, normal(clip, m, ctx), ctx)) }
    }

    /// The clip as it would be if it had been at 100 % before the camera move.
    private static func normal(_ clip: Clip, _ m: Move, _ ctx: Context) -> Clip {
        var c = clip
        var p = c.prop("scale")
        let r = m.tracks(Stage(clip, ctx, duration: clip.duration, restsAt: 0)).first { $0.target == .clip("scale") }.map { rest(p, $0).point } ?? p.value.point
        guard r.x > 0, r.y > 0 else { return c }
        for i in p.keys.indices { p.keys[i].v = .point(Vec2(p.keys[i].v.point.x * 100 / r.x, p.keys[i].v.point.y * 100 / r.y)) }
        p.value = .point(Vec2(100, 100))
        c.props["scale"] = p
        return c
    }

    private static func restore(_ clip: inout Clip, _ k: Double) {
        var s = clip.prop("scale")
        guard k > 1, s.keys.isEmpty, abs(s.value.point.x - 100 * k) < 0.02, abs(s.value.point.y - 100 * k) < 0.02 else { return }
        s.value = .point(Vec2(100, 100))
        clip.props["scale"] = s.expression == nil ? nil : s
    }

    // MARK: Expressions

    /// Each movement is a block of its own: a comment with its name, then lines that end by changing `value`. Ours come first, so an
    /// expression somebody wrote works on top of them.
    private static func add(_ code: [(String, String)], _ name: String, _ clip: inout Clip) {
        for (id, lines) in code where clip.spec(id) != nil {
            var p = clip.prop(id)
            p.expression = "// \(name)\n\(lines)" + (p.expression.map { $0.isEmpty ? "" : "\n" + $0 } ?? "")
            clip.props[id] = p
        }
    }

    private static func drop(_ name: String, _ clip: inout Clip) -> Bool {
        var found = false
        for (id, prop) in clip.props {
            guard var lines = prop.expression?.components(separatedBy: "\n"), let a = lines.firstIndex(of: "// \(name)"), let b = lines[a...].firstIndex(where: { $0.hasPrefix("value = ") }) else { continue }
            lines.removeSubrange(a...b)
            var p = prop
            p.expression = lines.isEmpty ? nil : lines.joined(separator: "\n")
            clip.props[id] = !p.isAnimated && p.value == clip.spec(id)?.def ? nil : p
            found = true
        }
        return found
    }
}

private extension Pose {
    mutating func set(_ id: String, _ v: Value) {
        switch id {
        case "position": position = v.point
        case "scale": scale = v.point
        case "anchor": anchor = v.point
        case "rotation": rotation = v.number
        case "rotationX": rotationX = v.number
        case "rotationY": rotationY = v.number
        case "depth": depth = v.number
        case "skew": skew = v.number
        default: break
        }
    }
}

extension Layer {
    /// The same movement at another place, slower or faster.
    func moved(to start: Double, length: Double, _ rate: FrameRate) -> Layer {
        var l = self
        l.start = start; l.length = length
        l.tracks = tracks.map { t in
            // Back to 0…1, then to its new place.
            var unit = t
            unit.keys.retime(t.keys.keys.map { ($0.t - self.start) / self.length })
            return unit.placed(at: start, length: length, rate)
        }
        return l
    }
}

/// The text animator's settings. A text has one set of them for arriving and leaving; when the two differ, they switch in between.
private struct Letters {
    static let ids = ["animBy", "revealSoft", "revealOrder", "revealEase", "animOffset", "animScale", "animRotation", "animOpacity", "animBlur", "animTracking", "cursor"]
    var enter: [String: Value]?, leave: [String: Value]?
    /// When all letters are there, and when they start to go.
    private var here = 0.0, turn: Double, touched = false

    init(_ clip: Clip, _ end: Double) {
        turn = end
        guard clip.kind == .text else { return }
        func all(_ t: Double) -> [String: Value] { Dictionary(uniqueKeysWithValues: Letters.ids.map { ($0, clip.prop($0).keyed(at: t, path: false)) }) }
        let shown = clip.props["reveal"]?.keys.map { (t: $0.t, x: $0.v.number) } ?? [], most = shown.map(\.x).max() ?? 0
        if let a = shown.first, a.x < most { enter = all(-1e6); here = shown.first { $0.x >= most }?.t ?? 0 }
        if let b = shown.last, b.x < most { leave = all(1e6); turn = shown.last { $0.x >= most }?.t ?? end }
        if let c = clip.props["conceal"]?.keys.first { leave = all(1e6); turn = min(turn, c.t) }
    }

    mutating func drop(_ arriving: Bool) { if arriving { enter = nil } else { leave = nil }; touched = true }

    mutating func set(_ arriving: Bool, _ s: [String: Value], from start: Double, to end: Double) {
        // Without a word about it, nothing moves, turns or grows.
        var all: [String: Value] = [:]
        for id in Letters.ids { all[id] = s[id] ?? (id == "animOffset" ? .point(.zero) : ClipProps.spec(id, .text)?.def) }
        if arriving { enter = all; here = end } else { leave = all; turn = start }
        touched = true
    }

    func write(_ clip: inout Clip) {
        guard touched else { return }
        for id in Letters.ids {
            var keys: [(t: Double, v: Value)] = []
            if let a = enter?[id] { keys.append((0, a)) }
            // The cursor waits a moment behind the last letter, then it is gone.
            if id == "cursor", let a = enter?[id], a.text != "", here + 0.5 < turn { keys.append((here + 0.5, .text(""))) }
            if let b = leave?[id], b != keys.last?.v {
                let t = id == "cursor" || enter != nil ? turn : 0
                // In a clip of one frame both would sit on the same spot: arriving comes first.
                if t > keys.last?.t ?? -1 { keys.append((t, b)) }
            }
            guard let first = keys.first, let last = keys.last else { clip.props[id] = nil; continue }
            if id == "cursor", enter == nil, last.v.text != "", last.t > 0 { keys.insert((0, .text("")), at: 0) }
            clip.props[id] = keys.count == 1 ? (first.v == clip.spec(id)?.def ? nil : Prop(first.v)) : Prop(last.v, keys: keys.map { Keyframe($0.t, $0.v, out: .hold) })
        }
    }
}

// MARK: - For the app and the commands

public extension MotionPreset {
    /// The preset of a group that moves a clip now, and when, as long as its keyframes still are where the preset put them.
    static func applied(_ group: Group, to clip: Clip, comp: Comp, size: Vec2) -> (preset: MotionPreset, start: Double, duration: Double)? {
        Motion.current(group, on: clip, Context(comp: comp, size: size, duration: 1)).map { ($0.move.preset, $0.start, $0.length) }
    }

    /// Takes the movement of a group off a clip. Keyframes made by hand stay.
    static func remove(_ group: Group, from clip: inout Clip, comp: Comp, size: Vec2) {
        Motion.remove(group, from: &clip, Context(comp: comp, size: size, duration: 1))
    }
}
