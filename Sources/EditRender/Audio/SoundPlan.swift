import EditCore
import Foundation

/// How a clip's sound comes in or goes away, in samples of the composition.
struct Fade: Hashable, Sendable {
    enum Shape: Sendable {
        /// Two different sounds add up to an even loudness in the middle.
        case power
        /// A sound fading into itself stays as it is.
        case even
    }
    var from: Int
    var to: Int
    var rises: Bool
    var shape = Shape.power
}

/// One clip that is heard.
struct Voice: Hashable, Sendable {
    /// With only what matters for the sound. Clips that were cut and still go on where they were cut are one again.
    var clip: Clip
    /// Its place in the composition, in samples.
    var start: Int
    var end: Int
    /// How it begins and ends: a transition, a fade, or a few milliseconds against clicks. It is heard between the two.
    var opening: Fade
    var closing: Fade
    /// Fades on top of transitions.
    var more: [Fade] = []
    /// Echoes may ring on after its end.
    var rings: Bool
    var first: Int { opening.from }
    var last: Int { closing.to }
}

/// What can be heard of a composition, worked out once for every version of a project.
final class SoundPlan: @unchecked Sendable {
    /// Samples a cut takes: 3 ms.
    static let edge = 144
    /// Where there is nothing to fade from, a sound that starts at its own beginning keeps its attack.
    static let short = 16
    static let deepest = 12

    let project: Project
    let comp: Comp
    let voices: [Voice]
    /// The compositions its clips play.
    let inner: [ID: SoundPlan]
    /// Expressions can look at anything in the project.
    let hasExpressions: Bool
    /// Without the expressions that make it louder, softer or different.
    let isPlain: Bool
    /// Its name among all plans there ever were.
    let key = UUID().uuidString
    /// Seconds after which nothing begins any more.
    var end: Double { Double(voices.map(\.last).max() ?? 0) / Mixer.rate + 12 }

    /// The plans of one project that are made together. A composition that many others play needs only one, however many ways lead to it.
    private final class Family { var plans: [String: SoundPlan] = [:] }

    /// `old` is the plan before an edit: compositions inside it that sound the same are taken over. A plain one leaves out all expressions but
    /// those that say which second of a file plays.
    convenience init(_ project: Project, _ comp: Comp, isPlain: Bool = false, old: SoundPlan? = nil) { self.init(project, comp, depth: 0, isPlain: isPlain, old: old, in: Family()) }

    private init(_ project: Project, _ comp: Comp, depth: Int, isPlain: Bool, old: SoundPlan?, in family: Family) {
        self.project = project
        self.comp = comp
        self.isPlain = isPlain
        let solo = comp.clips.contains { $0.solo && $0.enabled && $0.kind.hasAudio }
        var heard: [Clip] = []
        var inner: [ID: SoundPlan] = [:]
        for c in comp.clips where c.kind.hasAudio && c.enabled && !c.muted && (!solo || c.solo) && !comp.lane(c.lane).muted && c.duration > 0 {
            if c.kind == .comp {
                guard depth < SoundPlan.deepest, let id = c.comp, let other = project.comp(id), id != comp.id else { continue }
                if inner[id] == nil {
                    let key = "\(depth) \(id)"
                    inner[id] = family.plans[key] ?? {
                        let new = SoundPlan(project, other, depth: depth + 1, isPlain: isPlain, old: old?.inner[id], in: family), before = old?.inner[id]
                        return before.map { $0.sounds(like: new) ? $0 : new } ?? new
                    }()
                    family.plans[key] = inner[id]
                }
                if inner[id]?.voices.isEmpty ?? true { continue }
            } else {
                guard let m = project.item(c.media), m.kind != .image, c.kind == .audio || m.hasAudio else { continue }
            }
            heard.append(SoundPlan.reduced(c, isPlain: isPlain))
        }
        self.inner = inner
        heard = SoundPlan.joined(heard)
        voices = SoundPlan.voices(heard, comp, project)
        hasExpressions = inner.values.contains { $0.hasExpressions } || heard.contains { c in
            c.props.values.contains { $0.expression != nil } || c.effects.contains { $0.params.values.contains { $0.expression != nil } }
        }
    }

    /// Nothing that was changed between the two can be heard.
    func sounds(like o: SoundPlan) -> Bool {
        if self === o { return true }
        guard !hasExpressions, !o.hasExpressions, comp.id == o.comp.id, comp.fixedDuration == o.comp.fixedDuration, project.id == o.project.id, voices == o.voices, inner.count == o.inner.count else { return false }
        for v in voices {
            let a = project.item(v.clip.media), b = o.project.item(v.clip.media)
            if a?.path != b?.path || a?.bytes != b?.bytes { return false }
        }
        for (id, p) in inner { guard let q = o.inner[id], p.sounds(like: q) else { return false } }
        return true
    }

    private static func reduced(_ clip: Clip, isPlain: Bool) -> Clip {
        var c = Clip(id: clip.id, kind: clip.kind, name: clip.name, lane: clip.lane, start: clip.start, duration: clip.duration)
        c.media = clip.media; c.comp = clip.comp
        c.sourceIn = clip.sourceIn; c.speed = max(0.001, clip.speed); c.reversed = clip.reversed
        c.keepPitch = clip.keepPitch || clip.speed == 1
        c.transitionIn = clip.transitionIn; c.transitionOut = clip.transitionOut
        for id in ["volume", "pan", "fadeIn", "fadeOut", "timeRemap"] { c.props[id] = clip.props[id] }
        c.effects = clip.effects.filter { $0.enabled && EffectRegistry.shared[$0.type]?.kind == .audio }
        guard isPlain else { return c }
        func still(_ p: Prop) -> Prop { var p = p; p.expression = nil; return p }
        for id in c.props.keys where id != "timeRemap" { c.props[id]?.expression = nil }
        for i in c.effects.indices { c.effects[i].params = c.effects[i].params.mapValues(still) }
        return c
    }

    // MARK: Cuts that change nothing

    private static func joined(_ clips: [Clip]) -> [Clip] {
        var out: [Clip] = []
        for lane in Dictionary(grouping: clips, by: \.lane).values {
            var row: [Clip] = []
            for c in lane.sorted(by: { $0.start < $1.start }) {
                if let a = row.last, let whole = join(a, c) { row[row.count - 1] = whole } else { row.append(c) }
            }
            out += row
        }
        return out.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
    }

    /// The clip that gives these two when it is cut, if there is one.
    private static func join(_ a: Clip, _ b: Clip) -> Clip? {
        guard abs(a.end - b.start) < 1e-5, a.kind == b.kind, a.media == b.media, a.comp == b.comp, a.speed == b.speed, a.reversed == b.reversed, a.keepPitch == b.keepPitch,
              a.transitionOut == nil, b.transitionIn == nil, a.props["fadeOut"] == nil, b.props["fadeIn"] == nil, a.effects.count == b.effects.count else { return nil }
        var whole = a
        whole.duration = b.end - a.start
        if a.reversed { whole.sourceIn = b.sourceIn }
        whole.transitionOut = b.transitionOut
        whole.props["fadeOut"] = b.props["fadeOut"]
        let left = Timeline.trimmed(whole, start: a.start, end: a.end), right = Timeline.trimmed(whole, start: b.start, end: b.end)
        // Half a sample is the most they can be apart.
        guard abs(left.sourceIn - a.sourceIn) < 1e-5, abs(right.sourceIn - b.sourceIn) < 1e-5 || a.props["timeRemap"] != nil else { return nil }
        func same(_ x: [String: Prop], _ y: [String: Prop]) -> Bool {
            x.count == y.count && x.allSatisfy { id, p in
                guard var q = y[id], p.expression == nil, q.expression == nil, p.keys.count == q.keys.count else { return false }
                for i in q.keys.indices where abs(q.keys[i].t - p.keys[i].t) < 1e-5 { q.keys[i].t = p.keys[i].t }
                return p == q
            }
        }
        func settings(_ c: Clip) -> [String: Prop] { c.props.filter { $0.key != "fadeIn" && $0.key != "fadeOut" } }
        guard same(settings(right), settings(b)), zip(right.effects, b.effects).allSatisfy({ $0.type == $1.type && same($0.params, $1.params) }) else { return nil }
        return whole
    }

    // MARK: Beginnings and ends

    private static func voices(_ clips: [Clip], _ comp: Comp, _ project: Project) -> [Voice] {
        // (A fade in a file can be 1e30 seconds long.)
        func sample(_ t: Double) -> Int { (t * Mixer.rate).whole }
        // The windows are made from the clips as they are on the timeline: a transition can lead from or to a silent one.
        let windows = Timeline.transitions(comp)
        let tail = Dictionary(windows.compactMap { w in w.from.map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
        let head = Dictionary(windows.compactMap { w in w.to.map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
        // What was joined ends like its last part.
        let ends = Dictionary(comp.clips.map { ("\($0.lane) \(sample($0.end))", $0.id) }, uniquingKeysWith: { a, _ in a })

        /// Samples of the source before and after what the clip shows.
        func room(_ c: Clip) -> (before: Int, after: Int) {
            if let p = c.props["timeRemap"], p.isAnimated {
                // An expression goes on as long as it is asked to. Where it stands still nothing is heard anyway.
                guard p.expression == nil, let a = p.keys.first, let b = p.keys.last else { return (sample(3600), sample(3600)) }
                return (max(0, sample(-a.t)), max(0, sample(b.t - c.duration)))
            }
            let h = Timeline.handles(c, in: project)
            return (h.before.isFinite ? sample(h.before) : 0, h.after.isFinite ? sample(h.after) : 0)
        }
        /// The second one plays on where the first one ends: a clip that was only cut in two.
        func goesOn(_ a: Clip, _ b: Clip) -> Bool {
            guard a.media == b.media, a.comp == b.comp, a.reversed == b.reversed, a.keepPitch == b.keepPitch else { return false }
            return [-0.02, 0, 0.02].allSatisfy { abs(a.sourceTime(at: a.duration + $0) - b.sourceTime(at: $0)) < 1e-4 }
        }
        /// Two clips cross only as long as both have something to play. It never gets softer in between then; with nothing to spare on
        /// either side it is a plain cut.
        func crossing(_ w: TransitionWindow, _ a: Clip, _ b: Clip) -> (from: Int, to: Int, shape: Fade.Shape)? {
            let from = max(sample(w.start), sample(b.start) - room(b).before, 0), to = min(sample(w.end), sample(a.end) + room(a).after)
            return to - from < edge ? nil : (from, to, goesOn(a, b) ? .even : .power)
        }
        var out: [Voice] = []
        for row in Dictionary(grouping: clips, by: \.lane).values { for i in row.indices {
            let c = row[i], start = sample(c.start), end = sample(c.end), space = room(c)
            let before = i > 0 && abs(sample(row[i - 1].end) - start) < 48 ? row[i - 1] : nil
            let after = i + 1 < row.count && abs(sample(row[i + 1].start) - end) < 48 ? row[i + 1] : nil
            let fadeIn = sample(c.prop("fadeIn").value.number), fadeOut = sample(c.prop("fadeOut").value.number)
            var more: [Fade] = []

            var opening = Fade(from: start, to: start + short, rises: true)
            if let w = head[c.id], let x = before.map({ crossing(w, $0, c) }) ?? (max(sample(w.start), start - space.before, 0), max(sample(w.end), start + short), .power) {
                opening = Fade(from: x.from, to: x.to, rises: true, shape: x.shape)
                if fadeIn > edge { more.append(Fade(from: start, to: start + fadeIn, rises: true)) }
            } else if fadeIn > edge {
                opening.to = start + fadeIn
            } else if start <= 0 {
                opening.to = start + edge
            } else if space.before >= edge {
                // Comes in just before the cut, so that a beat right on it keeps its punch.
                opening = Fade(from: start - edge, to: start, rises: true, shape: before.map { goesOn($0, c) } ?? false ? .even : .power)
            }

            var closing = Fade(from: end - edge, to: end, rises: false)
            let leaving = tail[ends["\(c.lane) \(end)"] ?? c.id]
            if let w = leaving, let x = after.map({ crossing(w, c, $0) }) ?? (sample(w.start), min(sample(w.end), end + space.after), .power) {
                closing = Fade(from: min(x.from, x.to - edge), to: x.to, rises: false, shape: x.shape)
                if fadeOut > edge { more.append(Fade(from: end - fadeOut, to: end, rises: false)) }
            } else if fadeOut > edge {
                closing.from = end - fadeOut
            } else if let n = after {
                if goesOn(c, n) { closing.shape = .even }
                // The next one can't come in early: go on a little under its beginning.
                if room(n).before < edge, sample(n.prop("fadeIn").value.number) <= edge {
                    closing = space.after >= edge ? Fade(from: end, to: end + edge, rises: false) : Fade(from: end - short, to: end, rises: false)
                }
            }
            out.append(Voice(clip: c, start: start, end: end, opening: opening, closing: closing, more: more, rings: leaving == nil && fadeOut <= edge && after == nil))
        } }
        return out.sorted { ($0.first, $0.clip.lane) < ($1.first, $1.clip.lane) }
    }
}
