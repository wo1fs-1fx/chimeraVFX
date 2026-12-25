import Foundation
import JavaScriptCore

/// Works out properties at a moment: keyframes first, then expressions. For one thread at a time.
public final class Evaluator: @unchecked Sendable {
    public let project: Project
    public let comp: Comp
    /// How loud the composition is around a time, 0…1, for expressions that follow the sound.
    public var loudness: (@Sendable (Double) -> Double)?
    /// The first expression that failed, for the inspector and agent replies: property → message.
    public var errors: [String: String] { work.errors }

    /// One property at one moment.
    private struct Ask: Hashable { let key: String, t: Double }
    /// What evaluators of several compositions share when expressions go from one to another and back.
    private final class Work {
        var errors: [String: String] = [:]
        /// The expressions at work: the first one asked for another clip, which asked for a third…
        var asked: [(ask: Ask, wrong: String?)] = []
        /// What other clips' expressions gave. Long rows of clips that follow each other would be worked out over and over.
        var known: [Ask: Value] = [:]
        /// Counts what has no value yet because it was stopped halfway.
        var stopped = 0
        /// Counts what was heard: sound that isn't decoded yet can be there when it is asked for again, so what came of it is known for one
        /// question only. It has to be known that long: clips that each look twice at the one before them double the work with every clip.
        var heard = 0, fleeting: Set<Ask> = []
        /// How many expressions this question took so far.
        var steps = 0

        /// A question is answered, with all that was asked in between.
        func answered() {
            for a in fleeting { known[a] = nil }
            fleeting = []; steps = 0
            if known.count > 20_000 { known.removeAll() }
        }
    }
    private let work: Work
    /// How loud any composition is, for the others.
    private let sound: (@Sendable (ID, Double) -> Double)?
    /// Those of other compositions, made when an expression asks for one, and the one that made this one.
    private var others: [ID: Evaluator] = [:]
    private weak var first: Evaluator?

    public init(project: Project, comp: Comp, loudness: (@Sendable (Double) -> Double)? = nil) {
        self.project = project; self.comp = comp; self.loudness = loudness
        work = Work(); sound = nil
    }

    /// With sound for expressions that look into other compositions, too.
    public convenience init(project: Project, comp: Comp, sound: @escaping @Sendable (ID, Double) -> Double) { self.init(project, comp, sound, Work()) }

    private init(_ project: Project, _ comp: Comp, _ sound: (@Sendable (ID, Double) -> Double)?, _ work: Work) {
        self.project = project; self.comp = comp; self.sound = sound; self.work = work
        let id = comp.id
        if let sound { loudness = { sound(id, $0) } }
    }

    /// The same for another composition of the project, by its place in the list.
    func beside(_ i: Int) -> Evaluator? {
        guard project.comps.indices.contains(i), case let c = project.comps[i] else { return nil }
        let first = self.first ?? self
        if c.id == comp.id { return self }
        if c.id == first.comp.id { return first }
        if let e = first.others[c.id] { return e }
        let e = Evaluator(project, c, sound, work)
        e.first = first
        first.others[c.id] = e
        return e
    }

    /// A clip property at `t` seconds into the clip.
    public func value(_ clip: Clip, _ id: String, at t: Double) -> Value {
        guard let spec = clip.spec(id) else { return .number(0) }
        return value(clip.props[id], spec, clip, t, "\(clip.id).\(id)")
    }

    /// Any property at a time in its clip.
    public func value(_ prop: Prop?, _ spec: ParamSpec, clip: Clip, at t: Double, key: String) -> Value { value(prop, spec, clip, t, key) }

    /// Only expressions need the key: most settings are read without putting one together.
    private func value(_ prop: Prop?, _ spec: ParamSpec, _ clip: Clip, _ t: Double, _ key: @autoclosure () -> String) -> Value {
        guard let prop else { return spec.def }
        let v = spec.limited(prop.keyed(at: t, path: prop.followsPath(spec)))
        guard let code = prop.expression, !code.isEmpty else { return v }
        return value(v, by: code, prop, spec, clip, t, key())
    }

    private func value(_ v: Value, by code: String, _ prop: Prop, _ spec: ParamSpec, _ clip: Clip, _ t: Double, _ key: String) -> Value {
        let ask = Ask(key: key, t: (t * 1e6).rounded())
        // Coming back to one that is still at work: each of them waits for the next. None has a value, whichever was asked first.
        if let i = work.asked.firstIndex(where: { $0.ask == ask }) { blame(i, "it goes round in a circle: what it follows follows it"); return v }
        if work.asked.count >= Evaluator.deepest { blame(0, "it goes on from clip to clip more than \(Evaluator.deepest) times"); return v }
        work.steps += 1
        if work.steps > Evaluator.most { blame(0, "what it follows looks at other clips in turn, all together more than \(Evaluator.most) times"); return v }
        work.asked.append((ask, nil))
        // Rows of clips that follow each other go deep.
        func run() -> Result<Value, Expressions.Failure> { Expressions.shared.run(code, value: v, prop: prop, spec: spec, clip: clip, at: t, in: self, key: key) }
        let r = work.asked.count > 8 ? Stack.roomy(run) : run()
        let wrong = work.asked.removeLast().wrong
        if work.asked.isEmpty { work.answered() }
        switch r {
        case .success(let x): if let wrong { note(key, wrong) } else { return x }
        case .failure(let e): if e.isStopped { work.stopped += 1 } else { note(key, wrong ?? e.message) }
        }
        return v
    }

    private static let deepest = 500, most = 200_000
    private func note(_ key: String, _ message: String) { if work.errors[key] == nil { work.errors[key] = message } }
    private func blame(_ from: Int, _ message: String) { for i in from..<work.asked.count where work.asked[i].wrong == nil { work.asked[i].wrong = message } }

    /// A setting of another clip, or of an effect ("e3.radius"), for an expression.
    func look(_ c: Clip, _ id: String, at t: Double) -> Value {
        guard let s = c.setting(id) else { return .number(0) }
        guard s.prop?.expression != nil else { return value(s.prop, s.spec, c, t, "") }
        let ask = Ask(key: "\(c.id).\(id)", t: (t * 1e6).rounded()), stopped = work.stopped, heard = work.heard
        if let v = work.known[ask] {
            if work.fleeting.contains(ask) { work.heard += 1 }
            return v
        }
        let v = value(s.prop, s.spec, c, t, ask.key)
        if work.stopped == stopped {
            work.known[ask] = v
            if work.heard != heard { work.fleeting.insert(ask) }
        }
        return v
    }
    fileprivate func listened() { work.heard += 1 }

    private lazy var places = Dictionary(comp.clips.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
    private lazy var names = Dictionary(comp.clips.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
    private lazy var beats = comp.markers.filter { $0.kind == .beat }.map(\.t).sorted()
    fileprivate lazy var length = comp.duration
    func place(_ id: ID) -> Int? { places[id] }
    /// A clip of the composition, found at once among thousands.
    public func clip(_ id: ID?) -> Clip? { id.flatMap { places[$0] }.map { comp.clips[$0] } }
    fileprivate func place(named s: String) -> Int? { places[s] ?? names[s] }
    /// Seconds since the last beat marker.
    fileprivate func sinceBeat(_ t: Double) -> Double { beats.last { $0 <= t + .sameTime }.map { max(0, t - $0) } ?? 1e9 }
    /// How many beats have been since a moment, the last one counting in over `rise` seconds: 2.5 is halfway into the third. Where nothing
    /// has a beat, all of them are over: what waits for them would never come.
    fileprivate func beatCount(from a: Double, to t: Double, rise: Double) -> Double {
        if beats.isEmpty { return 1e9 }
        let been = beats.filter { $0 >= a - .sameTime && $0 <= t + .sameTime }
        return been.last.map { Double(been.count - 1) + (rise > 0 ? min(1, max(0, t - $0) / rise) : 1) } ?? 0
    }

    /// Which way a clip goes, in degrees: 0 to the right, 90 down. Where it stands still, the way it came, or the way it will go.
    fileprivate func heading(_ c: Clip, at t: Double) -> Double {
        guard let p = c.props["position"] else { return 0 }
        func degrees(_ v: Vec2) -> Double { atan2(v.y, v.x) * 180 / .pi }
        // Between keyframes the path itself says it, also where an ease goes past its end and comes back.
        if p.expression == nil, !p.split, p.keys.count > 1 {
            let i = p.segment(at: t) ?? (t < p.keys[0].t ? 0 : p.keys.count - 2)
            for s in [i] + (0..<i).reversed() + ((i + 1)..<max(i + 1, p.keys.count - 1)) {
                let path = MotionPath(p.keys[s], p.keys[s + 1])
                if path.length > 1e-6 { return degrees(path.direction(s < i ? 1 : (s > i ? 0 : path.place(at: p.curve(s, 0, path: true).value(at: t))))) }
            }
            return 0
        }
        let a = look(c, "position", at: t - comp.frame / 2).point, b = look(c, "position", at: t + comp.frame / 2).point
        return (b - a).length > 1e-6 ? degrees(b - a) : 0
    }

    /// The moment of the source `t` seconds into a clip. Not `Clip.sourceTime(at:)`: a time remap can have an expression.
    public func sourceTime(_ clip: Clip, at t: Double) -> Double {
        guard var r = clip.props["timeRemap"], r.expression != nil, let s = clip.spec("timeRemap") else { return clip.sourceTime(at: t) }
        // Without keyframes it starts from what would play anyway.
        if r.keys.isEmpty { r.value = .number(clip.sourceTime(at: t)) }
        return value(r, s, clip, t, "\(clip.id).timeRemap").number
    }

    /// The moment of the source whose picture shows for the frame that begins `t` seconds into a clip.
    public func pictureTime(_ clip: Clip, at t: Double) -> Double {
        let t = spread(clip, at: t) ?? t
        return clip.props["timeRemap"] == nil ? clip.pictureTime(at: t, frame: comp.frame) : Clip.picture(at: t, comp.frame) { sourceTime(clip, at: $0) }
    }

    /// A transition can show a clip for longer than its file goes on beyond the cut. Its picture then doesn't stop there: from the start of
    /// the transition on it slows down towards its last frame, or it gathers speed from its first one. This is the time in the clip that
    /// it has got to; nil when there is no need for it.
    public func spread(_ clip: Clip, at t: Double) -> Double? {
        guard clip.kind.hasSourceTime else { return nil }
        let has = Timeline.handles(clip, in: project), now = clip.start + t
        guard has.before.isFinite || has.after.isFinite else { return nil }
        for w in running(at: now) {
            let long = w.end - w.start, x = ((now - w.start) / long).clamped(0, 1)
            if w.from == clip.id, w.end - clip.end > has.after + comp.frame / 2 {
                let first = w.start - clip.start, way = clip.end + has.after - comp.frame - w.start
                return way > 1e-6 ? first + way * (1 - pow(1 - x, long / way)) : first + way
            }
            if w.to == clip.id, clip.start - w.start > has.before + comp.frame / 2 {
                let last = w.end - clip.start, way = last + has.before
                return way > 1e-6 ? last - way * (1 - pow(x, long / way)) : last - way
            }
        }
        return nil
    }

    /// The transitions at work at a time, kept for the other clips of the same frame.
    private var latest: (time: Double, list: [TransitionWindow]) = (.nan, [])
    private func running(at time: Double) -> [TransitionWindow] {
        if !(abs(latest.time - time) < 1e-9) { latest = (time, Timeline.transitions(comp, near: time).filter { $0.contains(time) }) }
        return latest.list
    }

    /// A clip as it looks at a moment, for a still of it: every setting keeps what it is then, and the picture stands still too.
    public func still(_ clip: Clip, at t: Double) -> Clip {
        var c = clip
        func hold(_ props: inout [String: Prop], _ key: String, _ spec: (String) -> ParamSpec?) {
            for (id, p) in props where p.isAnimated { if let s = spec(id) { props[id] = Prop(value(p, s, clip, t, "\(key).\(id)")) } }
        }
        hold(&c.props, clip.id, clip.spec)
        for (i, e) in clip.effects.enumerated() {
            hold(&c.effects[i].params, "\(clip.id).\(e.id)") { EffectRegistry.shared[e.type]?.param($0) }
            // What moves by itself goes on from here.
            c.effects[i].ahead = (e.ahead + t).tidyTime
            c.effects[i].seed = e.seed ?? e.id
        }
        for (i, m) in clip.masks.enumerated() { hold(&c.masks[i].props, "\(clip.id).\(m.id)") { id in ClipProps.mask.first { $0.id == id } } }
        guard clip.kind.hasSourceTime else { return c }
        // At its very end the last picture is meant.
        let s = Value.number(pictureTime(clip, at: min(t, max(0, clip.duration - comp.frame))))
        c.props["timeRemap"] = Prop(s, keys: [Keyframe(0, s)])
        c.sourceIn = s.number; c.speed = 1; c.reversed = false
        return c
    }

    /// All settings of an effect at a time in its clip.
    public func values(_ effect: Effect, _ def: EffectDef, clip: Clip, at t: Double) -> ParamValues {
        var out: [String: Value] = [:]
        for s in def.allParams { out[s.id] = value(effect.params[s.id], s, clip, t, "\(clip.id).\(effect.id).\(s.id)") }
        return ParamValues(out)
    }

    /// How many seconds before a time of the composition the effects of a clip ask for.
    /// - Parameter own: how many frames of the past one that builds on its own last result still needs, of those it would need without that.
    public func past(of clip: Clip, at time: Double, own: (Effect, EffectDef, Int) -> Int = { $2 }) -> Double { -moments(of: clip, at: time, own).lowerBound }

    /// The oldest and the newest moment that they ask for, in seconds from that time.
    private func moments(of clip: Clip, at time: Double, _ own: (Effect, EffectDef, Int) -> Int) -> ClosedRange<Double> {
        clip.effects.reduce(0...0) { all, fx in
            guard fx.enabled, let def = EffectRegistry.shared[fx.type] else { return all }
            if case .none = def.memory { return all }
            let t = time - clip.start, v = values(fx, def, clip: clip, at: t), fps = comp.rate.value
            return all.lowerBound - def.memory.past(v, fps: fps, time: t + fx.ahead) { own(fx, def, $0) }...all.upperBound + def.memory.future(v, fps: fps, time: t + fx.ahead)
        }
    }

    /// Whether a clip shows its source in one direction only, from one of its moments to another: what has been shown then doesn't come back. (With a time remap that is
    /// looked up at forty moments.)
    public func goesOneWay(_ clip: Clip, from a: Double, to b: Double) -> Bool {
        guard clip.props["timeRemap"] != nil else { return true }
        let s = (0...40).map { sourceTime(clip, at: a + (b - a) * Double($0) / 40) }, steps = zip(s, s.dropFirst()).map { $1 - $0 }
        return !steps.contains { $0 > 1e-6 } || !steps.contains { $0 < -1e-6 }
    }

    /// How far before and after a moment effects ask for others, in seconds.
    public struct Reach: Sendable, Equatable {
        /// At most while a clip shows (some do so only now and then), and in its first frame.
        public var most = 0.0...0.0, first = 0.0...0.0
        public init() {}
    }

    /// What effects need of its source besides what a clip shows, those of adjustments above it included, when it is drawn frame after frame. (Looked up at forty moments,
    /// as it only tells how much to keep.)
    /// - Parameters:
    ///   - step: how many of its frames it goes on by each time. One that builds on its own last result needs those it leaves out.
    ///   - start: the moment of the clip that shows first.
    ///   - shows: from when to when it shows at all; longer than it is itself where there are transitions.
    ///   - outside: what those need that work on the whole composition.
    public func reach(of clip: Clip, step: Int = 1, from start: Double = 0, shows: ClosedRange<Double>? = nil, outside: Reach = Reach()) -> Reach {
        func remembers(_ c: Clip) -> Bool {
            c.effects.contains { if $0.enabled, let def = EffectRegistry.shared[$0.type], case .none = def.memory { false } else { $0.enabled } }
        }
        let above = comp.clips.filter { $0.kind == .adjustment && $0.enabled && $0.lane > clip.lane && $0.start < clip.end && $0.end > clip.start && remembers($0) }, isOwn = remembers(clip)
        guard outside != Reach() || isOwn || !above.isEmpty else { return Reach() }
        let shows = shows ?? 0...clip.duration
        func moments(of c: Clip, at time: Double) -> ClosedRange<Double> { self.moments(of: c, at: time) { min($2, step) } }
        func now(_ t: Double, _ outside: ClosedRange<Double>) -> ClosedRange<Double> {
            let at = clip.start + t, others = above.filter { $0.contains(at) }.map { moments(of: $0, at: at) }, own = isOwn ? moments(of: clip, at: at) : 0...0
            // Who works on the whole composition sees nothing of the clip where that doesn't show. Its own effects see what comes before and after that in its source, too.
            let first = max(others.reduce(t + outside.lowerBound) { $0 + $1.lowerBound }, min(t, shows.lowerBound)) + own.lowerBound
            let last = min(others.reduce(t + outside.upperBound) { $0 + $1.upperBound }, max(t, shows.upperBound)) + own.upperBound
            guard first < t || last > t else { return 0...0 }
            // (Played backwards, what was before is later in the source.)
            let p = pictureTime(clip, at: t), a = pictureTime(clip, at: first) - p, b = pictureTime(clip, at: last) - p
            return min(0, a, b)...max(0, a, b)
        }
        var r = Reach()
        r.first = now(start, outside.first)
        r.most = (0..<40).reduce(r.first) { let n = now(clip.duration * (Double($1) + 0.5) / 40, outside.most); return min($0.lowerBound, n.lowerBound)...max($0.upperBound, n.upperBound) }
        return r
    }

    public func values(_ mask: Mask, clip: Clip, at t: Double) -> ParamValues {
        var out: [String: Value] = [:]
        for s in ClipProps.mask { out[s.id] = value(mask.props[s.id], s, clip, t, "\(clip.id).\(mask.id).\(s.id)") }
        return ParamValues(out)
    }

    /// Every property of a clip at once.
    public func values(_ clip: Clip, at t: Double) -> ParamValues {
        var out: [String: Value] = [:]
        for s in clip.specs { out[s.id] = value(clip.props[s.id], s, clip, t, "\(clip.id).\(s.id)") }
        return ParamValues(out)
    }
}

/// Runs property expressions: JavaScript with After Effects' everyday words (time, value, wiggle, loopOut, linear, ease, random,
/// clamp, thisComp, thisLayer, transform, valueAtTime, numKeys, audio…), and + - * / that work on lists. What reaches further (effect, parent,
/// toComp, marker, comp…) is in ExpressionWords.swift. One JavaScriptCore context for each thread that renders.
public final class Expressions: @unchecked Sendable {
    public static let shared = Expressions()

    public struct Failure: Error {
        public let message: String
        /// Only stopped because a clip it looks at never came to an end.
        var isStopped = false
    }

    /// Code that took too long. It isn't tried again, in no thread, until somebody changes it.
    private let lock = NSLock()
    private var endless: Set<String> = []
    private static let tooLong = "it takes too long, as if it never came to an end"
    /// What isn't even tried: whole books, names of our own (what one expression does to them would stay for all others), and brackets in
    /// thousands of brackets, which take minutes to read.
    private static func refusal(_ code: String) -> String? {
        if code.utf8.count > 50_000 { return "it is longer than 50,000 characters" }
        if code.contains("__") { return "names with __ in them are kept for the app; a clip or an effect that is called so is read by its id, like layer(\"c3\")" }
        var depth = 0
        for c in code.utf8 {
            if c == UInt8(ascii: "(") || c == UInt8(ascii: "[") || c == UInt8(ascii: "{") { depth += 1 } else if c == UInt8(ascii: ")") || c == UInt8(ascii: "]") || c == UInt8(ascii: "}") { depth -= 1 }
            if depth > 200 { return "it has hundreds of brackets inside each other" }
        }
        return nil
    }

    /// JavaScriptCore can stop a script after some time, but its headers don't mention it.
    private typealias Asks = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias Limit = @convention(c) (JSContextGroupRef?, Double, Asks?, UnsafeMutableRawPointer?) -> Void
    private static let limit: Limit? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit").map { unsafeBitCast($0, to: Limit.self) }
    /// Ends every call into a script that has kept the processor busy for so many seconds.
    public static func end(_ c: JSContext, after seconds: Double) { limit?(JSContextGetGroup(c.jsGlobalContextRef), seconds, nil, nil) }

    final class Box {
        let ctx = JSContext()!
        /// Code as it is run, and whether it can leave names behind.
        var codes: [String: (text: JSValue, assigns: Bool)] = [:]
        var error: String?
        // What the running expression can see.
        var prop = Prop(0), clip = Clip(id: "", kind: .null), key = "", followsPath = false
        weak var evaluator: Evaluator?
        /// How often its time was up.
        var strikes = 0
        /// How many of them are at work, each for the one before, and the one that was stopped because it never ended.
        var depth = 0, stopped: String?
        private(set) var run = JSValue()

        /// When the clip begins, on the clock of the expression.
        var begin: Double { clip.start - prop.ahead }

        // What the words below need. (Not functions in there: those would hold on to this box, and it would outlive its thread.)
        func fail(_ message: String) -> Any? { ctx.exception = JSValue(newErrorFromMessage: message, in: ctx); return nil }
        private static func setting(_ c: Clip, _ name: String) -> String { c.spec(name) != nil ? name : ClipProps.aliases[Easing.key(name)] ?? name }
        /// The keyframes of a setting: of this one (""), of another one of this clip (-1), or of the clip at a place. With them, when that clip
        /// begins on the clock of the expression.
        private func keys(_ i: Int, _ name: String) -> (list: [Keyframe], from: Double) {
            guard !name.isEmpty, let c = who(i)?.clip else { return (prop.keys, prop.ahead) }
            let id = Box.setting(c, name)
            return ("\(c.id).\(id)" == key ? prop.keys : c.setting(id)?.prop?.keys ?? [], c.start - begin)
        }
        private func tell(_ i: Int, of k: (list: [Keyframe], from: Double)) -> Any { ["time": k.list[i].t + k.from, "value": Expressions.js(k.list[i].v), "index": i + 1] }

        init() {
            ctx.exceptionHandler = { [weak self] _, e in self?.error = e?.toString() ?? "error" }
            let at: @convention(block) (Double) -> Any = { [unowned self] t in Expressions.js(prop.keyed(at: t - prop.ahead, path: followsPath)) }
            let speed: @convention(block) (Double) -> Any = { [unowned self] t in
                let s = prop.speed(at: t - prop.ahead, path: followsPath)
                guard followsPath else { return s.count == 1 ? s[0] : s }
                // One speed along the path: it goes the way the path goes there.
                let d = prop.direction(at: t - prop.ahead)
                return [d.x * s[0], d.y * s[0]]
            }
            let key: @convention(block) (Double, Int, String) -> Any? = { [unowned self] n, c, name in
                let k = keys(c, name), i = n.whole, count = k.list.count
                guard i >= 1, i <= count, n == Double(i) else { return fail(count == 0 ? "there are no keyframes" : "there is no keyframe \(n.short), only 1 to \(count)") }
                return tell(i - 1, of: k)
            }
            let near: @convention(block) (Double, Int, String) -> Any? = { [unowned self] t, c, name in
                let k = keys(c, name)
                guard let i = k.list.indices.min(by: { abs(k.list[$0].t + k.from - t) < abs(k.list[$1].t + k.from - t) }) else { return fail("there are no keyframes") }
                return tell(i, of: k)
            }
            let count: @convention(block) (Int, String) -> Int = { [unowned self] c, name in keys(c, name).list.count }
            let heading: @convention(block) (Double) -> Double = { [unowned self] t in evaluator?.heading(clip, at: begin + t - clip.start) ?? 0 }
            let find: @convention(block) (JSValue, Int) -> Any? = { [unowned self] n, from in
                guard let e = comp(from) else { return nil }
                if n.isNumber {
                    let i = n.toDouble().whole
                    return i >= 1 && i <= e.comp.clips.count ? from + i - 1 : fail("there is no clip \(n.toDouble().short), only 1 to \(e.comp.clips.count)")
                }
                let s = n.toString() ?? ""
                if let i = e.place(named: s) { return from + i }
                if Easing.key(s) == "audioamplitude" { return fail("there is no Audio Amplitude clip here: audio() is how loud it is, from 0 to 1, so write audio() * 100") }
                return missing("clip", s, e.comp.clips.map(\.name))
            }
            let other: @convention(block) (Int, String, Double) -> Any? = { [unowned self] i, name, t in
                guard let (e, c) = who(i) else { return nil }
                let id = Box.setting(c, name)
                // Its own property is what it was before the expression, as in After Effects.
                if "\(c.id).\(id)" == self.key { return Expressions.js(prop.keyed(at: t - prop.ahead, path: followsPath)) }
                if c.setting(id) != nil { return Expressions.js(e.look(c, id, at: begin + t - c.start)) }
                switch name {
                case "name": return c.name
                case "index": return (e.place(c.id) ?? 0) + 1
                // (On the clock of the expression: it begins at 0 with its clip, also when the clip was cut later on.)
                case "startTime": return c.id == clip.id ? 0 : c.start - begin
                case "inPoint": return c.start - begin
                case "outPoint": return c.end - begin
                case "duration": return c.duration
                case "enabled": return c.enabled
                case "active": return c.enabled && c.contains(begin + t)
                case "width", "height": return fail("how large a clip is can’t be asked here, and needn’t be: places are counted from the middle, so [0, 0] is the middle of a clip")
                default: return fail("“\(c.name.isEmpty ? c.id : c.name)” has no “\(name)”")
                }
            }
            let about: @convention(block) (String, Int) -> Any? = { [unowned self] s, i in
                guard let e = comp(i) else { return 0 }
                switch s {
                case "name": return e.comp.name
                case "width": return Double(e.comp.width)
                case "height": return Double(e.comp.height)
                case "duration": return e.length
                case "fps": return e.comp.rate.value
                case "layers": return Double(e.comp.clips.count)
                default: return begin
                }
            }
            let loud: @convention(block) (Double) -> Double = { [unowned self] t in
                guard let e = evaluator, let f = e.loudness else { return 0 }
                e.listened()
                let from = DispatchTime.now().uptimeNanoseconds, v = f(begin + t)
                // Listening through a file for the first time takes a while. That isn't the fault of the expression.
                if DispatchTime.now().uptimeNanoseconds - from > 20_000_000 { arm() }
                return v.isFinite ? v : 0
            }
            let beat: @convention(block) (Double) -> Double = { [unowned self] t in evaluator?.sinceBeat(begin + t) ?? 1e9 }
            let beats: @convention(block) (Double, Double) -> Double = { [unowned self] t, rise in evaluator?.beatCount(from: begin, to: begin + t, rise: rise) ?? 1e9 }
            let wrong: @convention(block) (String) -> Void = { [unowned self] m in error = m }
            let tools: [Any] = [at, speed, key, near, count, find, other, heading, about, loud, beat, beats, wrong] + finders
            run = ctx.evaluateScript(Expressions.prelude).call(withArguments: tools.map { JSValue(object: $0, in: ctx) as Any })
            arm()
        }

        func isValid(_ code: String) -> Bool {
            let s = JSStringCreateWithCFString(code as CFString)
            defer { JSStringRelease(s) }
            return JSCheckScriptSyntax(ctx.jsGlobalContextRef, s, nil, 0, nil)
        }

        /// A quarter of a second from now, at most: asked twice, an expression that is still at it is stopped.
        func arm() {
            strikes = 0
            wait()
        }
        private func wait() {
            Expressions.limit?(JSContextGetGroup(ctx.jsGlobalContextRef), 0.12, { _, me in
                guard let me else { return true }
                let b = Unmanaged<Box>.fromOpaque(me).takeUnretainedValue()
                b.strikes += 1
                if b.strikes > 1 { return true }
                b.wait()
                return false
            }, Unmanaged.passUnretained(self).toOpaque())
        }
    }

    private static let slot = "chimeraedit.expressions"

    /// What a thread works with. It takes milliseconds to make, and rows of clips that follow each other get new threads all the time: when one
    /// ends, the next gets it.
    private final class Loan {
        let box: Box
        init(_ b: Box) { box = b }
        deinit { Expressions.shared.lock.withLock { if Expressions.shared.spare.count < 4 { Expressions.shared.spare.append(box) } } }
    }
    private var spare: [Box] = []

    private func box() -> Box {
        if let l = Thread.current.threadDictionary[Expressions.slot] as? Loan { return l.box }
        let b = lock.withLock { spare.popLast() } ?? Box()
        Thread.current.threadDictionary[Expressions.slot] = Loan(b)
        return b
    }

    fileprivate static func js(_ v: Value) -> Any {
        switch v {
        case .number(let d): return d
        case .bool(let b): return b
        case .text(let s): return s
        case .curve(let c): return c.map { [$0.x, $0.y] }
        case .outline(let o): return o.points.map { [$0.p.x, $0.p.y, $0.into.x, $0.into.y, $0.out.x, $0.out.y] }
        default: return v.components ?? 0
        }
    }

    func run(_ code: String, value: Value, prop: Prop, spec: ParamSpec, clip: Clip, at t: Double, in e: Evaluator, key: String) -> Result<Value, Failure> {
        while true {
            let r = attempt(code, value: value, prop: prop, spec: spec, clip: clip, at: t, in: e, key: key), b = box()
            guard let s = b.stopped else { return r }
            // JavaScriptCore stops all that are at work then. The first one begins again: the endless one is known now, and answers at once.
            if b.depth > 0 { return .failure(Failure(message: "", isStopped: true)) }
            b.stopped = nil
            if s == code { return r }
        }
    }

    private func attempt(_ code: String, value: Value, prop: Prop, spec: ParamSpec, clip: Clip, at t: Double, in e: Evaluator, key: String) -> Result<Value, Failure> {
        if lock.withLock({ !endless.isEmpty && endless.contains(code) }) { return .failure(Failure(message: Expressions.tooLong)) }
        let b = box()
        if b.codes[code] == nil, let m = Expressions.refusal(code) { return .failure(Failure(message: m)) }
        let c = b.codes[code] ?? {
            if b.codes.count > 400 { b.codes.removeAll() }
            // Numbers alone don't need functions for lists.
            let lists = spec.kind == .point || spec.kind == .color || ["[", "this", "velocity", "osition", "scale", "anchor", "effect", "parent", "omp", "World", "ormal", "cross", "gb"].contains { code.contains($0) }
            // The lines of a text end with \r in After Effects, and with \n here.
            let lined = code.replacingOccurrences(of: #"(?<!\\)\\r"#, with: #"\\n"#, options: .regularExpression)
            let text = lists && b.isValid(lined) ? ListMath.rewrite(lined).flatMap { b.isValid($0) ? $0 : nil } : nil
            let c = (text: JSValue(object: text ?? lined, in: b.ctx)!, assigns: code.contains("=") || code.contains("for"))
            b.codes[code] = c
            return c
        }()
        let was = (b.prop, b.clip, b.key, b.followsPath, b.evaluator, b.strikes)
        b.prop = prop; b.clip = clip; b.key = key; b.followsPath = prop.followsPath(spec); b.evaluator = e; b.strikes = 0
        b.depth += 1
        defer { (b.prop, b.clip, b.key, b.followsPath, b.evaluator, b.strikes) = was; b.depth -= 1 }
        let seed = abs((prop.seed ?? key).unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 1_000_003 })
        b.error = nil
        // The value of the last statement is the result, as in After Effects.
        let r = b.run.call(withArguments: [c.text, c.assigns, t + prop.ahead, Expressions.js(value), prop.keys.count, (e.place(clip.id) ?? 0) + 1, prop.ahead, prop.ahead + clip.duration,
                                           (prop.keys.first?.t ?? 0) + prop.ahead, (prop.keys.last?.t ?? 0) + prop.ahead, seed, e.comp.rate.value])
        if let m = b.error {
            b.error = nil
            guard m.contains("execution terminated") else { return .failure(Failure(message: Expressions.plain(m))) }
            // What it had filled the memory with goes now.
            JSGarbageCollect(b.ctx.jsGlobalContextRef)
            b.arm()
            if b.stopped == nil { b.stopped = code; lock.withLock { _ = endless.insert(code) } }
            return .failure(Failure(message: Expressions.tooLong))
        }
        return Expressions.read(r, for: spec, like: value)
    }

    /// An error without what only we know.
    private static func plain(_ m: String) -> String {
        if m.contains("call stack") { return "a function in it calls itself without an end" }
        // What older tutorials leave out, and what comes with text from a web page.
        if m.contains("'else'") { return "before “else” there has to be a ; or a }, like this: if (time < 1) 0; else 100" }
        if m.range(of: "\\\\u20(18|19|1c|1d)", options: .regularExpression) != nil { return "it has curly quotes in it: write straight ones, like \"this\"" }
        var s = m.hasPrefix("Error: ") ? String(m.dropFirst(7)) : m
        for f in ["__plus(", "__minus(", "__times(", "__over(", "__rest("] { s = s.replacingOccurrences(of: f, with: "(") }
        return s
    }

    /// The result as a value for this setting. What doesn't fit is an error: a 0 or an old value would look like an answer.
    private static func read(_ r: JSValue?, for spec: ParamSpec, like was: Value) -> Result<Value, Failure> {
        func wrong(_ m: String) -> Result<Value, Failure> { .failure(Failure(message: m)) }
        guard let r, !r.isUndefined, !r.isNull else { return wrong("gave no value") }
        let needs: String
        switch spec.kind {
        case .number, .angle: needs = "one number"
        case .point: needs = "two numbers, like [10, 20]"
        case .color: needs = "a color, like [1, 0.5, 0] or \"#FF8000\""
        case .toggle: needs = "true or false"
        case .choice: needs = "one of " + spec.options.map { "\"\($0.id)\"" }.joined(separator: ", ")
        case .curve, .outline: needs = "a list of points, like value"
        case .text, .font, .lut, .media, .look: needs = "a text"
        }
        func misfit(_ what: String) -> Result<Value, Failure> { wrong("it gives \(what), but \(spec.name) needs \(needs)") }
        func fit(_ v: Value, _ what: String) -> Result<Value, Failure> { spec.coerce(v).map { .success($0) } ?? misfit(what) }
        if r.isBoolean { return [.number, .angle, .toggle, .text].contains(spec.kind) ? fit(.bool(r.toBool()), "true or false") : misfit(r.toBool() ? "true" : "false") }
        if r.isNumber {
            let d = r.toDouble()
            guard d.isFinite else { return wrong("gave a value that isn't a number") }
            return spec.isPosition || spec.kind == .color ? misfit("one number") : fit(.number(d), "the number \(d.short)")
        }
        if r.isString {
            let s = r.toString() ?? ""
            // time.toFixed(1) is meant as a number.
            if spec.kind == .number || spec.kind == .angle, let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite { return fit(.number(d), "") }
            return [.number, .angle, .point].contains(spec.kind) ? misfit("the text “\(s.prefix(40))”") : fit(.text(s), "the text “\(s.prefix(40))”")
        }
        guard r.isArray, let list = r.toArray() else { return misfit(r.toString().map { $0.hasPrefix("function") ? "a function without its brackets" : "something else" } ?? "something else") }
        if list.isEmpty { return wrong("gave an empty list") }
        if spec.kind == .curve || spec.kind == .outline {
            let rows = list.compactMap { ($0 as? [NSNumber])?.map(\.doubleValue) }
            guard rows.count == list.count, rows.allSatisfy({ $0.count >= 2 && $0.allSatisfy(\.isFinite) }) else { return misfit("a list of something else") }
            if spec.kind == .curve { return fit(.curve(rows.map { Vec2($0[0], $0[1]) }), "a list") }
            return .success(.outline(Outline(rows.map { p in PathPoint(Vec2(p[0], p[1]), into: p.count > 3 ? Vec2(p[2], p[3]) : .zero, out: p.count > 5 ? Vec2(p[4], p[5]) : .zero) }, closed: was.outline.closed)))
        }
        if spec.kind == .text { return .success(.text(list.map { ($0 as? NSNumber)?.doubleValue.short ?? "\($0)" }.joined(separator: ", "))) }
        guard let n = (list as? [NSNumber])?.map(\.doubleValue) else { return misfit("a list with something in it that isn't a number") }
        guard n.allSatisfy(\.isFinite) else { return wrong("gave a value that isn't a number") }
        // The third number of a place is its depth, as After Effects has it.
        if spec.kind == .point, n.count == 2 || n.count == 3 { return fit(.point(Vec2(n[0], n[1])), "a list") }
        if spec.kind == .color, n.count == 3 || n.count == 4 { return fit(.color(RGBA(n[0], n[1], n[2], n.count > 3 ? n[3] : 1)), "a list") }
        return misfit("a list of \(n.count) number\(n.count == 1 ? "" : "s")")
    }

    /// Everything an expression can use. What it runs in is one function with all words as its own names: whatever it does to them ends with
    /// it. Names out here begin with __, so that none is changed by accident.
    static let prelude = """
    (function (__at, __speed, __keyframe, __nearest, __count, __find, __other, __heading, __about, __loud, __beat, __beats, __wrong, __effectOf, __settingOf, __beside, __parentOf, __mapped, __marked, __compOf) {
      // The clock that ends an expression only looks in between its steps. What one step can fill the whole memory with, or stay in for
      // hours, isn't there, or has a limit.
      ['WebAssembly', 'SharedArrayBuffer', 'Atomics', 'ArrayBuffer', 'DataView', 'BigInt', 'Uint8Array', 'Uint8ClampedArray', 'Uint16Array', 'Uint32Array', 'Int8Array', 'Int16Array', 'Int32Array',
       'BigInt64Array', 'BigUint64Array', 'Float16Array', 'Float32Array', 'Float64Array'].forEach(function (n) { delete globalThis[n]; });
      function __cap(type, names, size) {
        names.forEach(function (n) {
          var own = type[n];
          if (own) Object.defineProperty(type, n, { value: function () { if (size(this, arguments) > 1e6) throw Error('a text or list in it gets too long'); return own.apply(this, arguments); } });
        });
      }
      __cap(String.prototype, ['repeat'], function (s, a) { return s.length * a[0]; });
      __cap(String.prototype, ['padStart', 'padEnd'], function (s, a) { return a[0]; });
      __cap(Array.prototype, ['fill', 'join', 'toString', 'toLocaleString', 'sort', 'toSorted', 'reverse', 'toReversed', 'with', 'toSpliced', 'includes', 'indexOf', 'lastIndexOf', 'concat', 'flat', 'copyWithin'], function (a) { return a.length; });
      __cap(Array, ['from'], function (_, a) { return a[0] && a[0].length; });
      // A pattern looks at every way its repeats can share the text. For (a+)+ these are more than there are atoms, for a*b*c* a few billions.
      // (In a function of its own, where no expression gets at it.)
      (function () {
        var exec = RegExp.prototype.exec, source = Object.getOwnPropertyDescriptor(RegExp.prototype, 'source').get, many = /[*+]|\\{\\d+,/g;
        // (Not {3}: what is always as long can't share the text in more than one way. It is in the pattern that puts commas into numbers.)
        var twice = /\\((?:[^()\\\\]|\\\\.)*(?:[*+|]|\\{\\d+,\\d*\\})(?:[^()\\\\]|\\\\.)*\\)[*+{]|\\)[*+?]*(?:[^()\\\\]|\\\\.)*\\)[*+{]/;
        Object.defineProperty(RegExp.prototype, 'exec', { value: function (s) {
          var p = source.call(this), n = 1;
          s = String(s);
          many.lastIndex = 0;
          if (p.length < 1000) while (exec.call(many, p)) n++;
          if (p.length >= 1000 || Math.pow(s.length, n) > 3e9 || exec.call(twice, p)) throw Error('the pattern /' + p.slice(0, 60) + '/ could take for ever');
          return exec.call(this, s);
        } });
      })();
      for (var __i of Object.getOwnPropertyNames(globalThis)) { try { Object.defineProperty(globalThis, __i, { writable: false, configurable: false }); } catch (e) {} }
      Object.defineProperty(Array.prototype, Symbol.toPrimitive, { value: function (hint) {
        if (hint === 'string') return this.join(',');
        throw Error('a list isn’t a number: take one with value[0], or use add(), sub(), mul() and div()'); } });
      Object.defineProperty(String.prototype, 'sourceText', { get: function () { return String(this); } });

      // What belongs to the expression that is running, and whether it may have made up names without "var".
      var __s = {}, __left = false;
      function __n(a) { return typeof a === 'number'; }
      function __list(a) { if (!Array.isArray(a)) throw Error('it calculates with something that is neither a number nor a list'); return a; }
      function add(a, b) {
        if (__n(a)) return __n(b) ? a + b : add(b, a);
        if (__n(b)) return __list(a).map(function (x) { return x + b; });
        return __list(a).length < __list(b).length ? add(b, a) : a.map(function (x, i) { return x + (b[i] || 0); });
      }
      function mul(a, k) { return __n(a) ? (__n(k) ? a * k : mul(k, a)) : __list(a).map(function (x) { return x * k; }); }
      function sub(a, b) { return add(a, mul(b, -1)); }
      function div(a, k) { return mul(a, 1 / k); }
      // The signs in the code itself: like JavaScript's own, only that they know lists.
      function __lists(a, b) { return Array.isArray(a) || Array.isArray(b); }
      function __plus(a, b) { return __n(a) && __n(b) ? a + b : typeof a === 'string' || typeof b === 'string' ? String(a) + String(b) : __lists(a, b) ? add(a, b) : a + b; }
      function __minus(a, b) { return __lists(a, b) ? sub(a, b) : a - b; }
      function __times(a, b) { return __lists(a, b) ? mul(a, b) : a * b; }
      function __over(a, b) { return Array.isArray(a) ? div(a, b) : a / b; }
      function __rest(a, b) { return a % b; }

      function length(a, b) { var d = b === undefined ? a : sub(a, b); return __n(d) ? Math.abs(d) : Math.sqrt(d.reduce(function (s, x) { return s + x * x; }, 0)); }
      function clamp(x, a, b) { return __n(x) ? Math.min(Math.max(x, Math.min(a, b)), Math.max(a, b)) : __list(x).map(function (v, i) { return clamp(v, __n(a) ? a : a[i], __n(b) ? b : b[i]); }); }
      function mix(a, b, k) { return __n(a) ? a + (b - a) * k : __list(a).map(function (x, i) { return x + (b[i] - x) * k; }); }
      function __map(f, t, a, b, c, d) { if (c === undefined) return mix(a, b, f(clamp(t, 0, 1))); if (d === undefined) { d = c; } return mix(c, d, f(clamp((t - a) / ((b - a) || 1e-9), 0, 1))); }
      function linear(t, a, b, c, d) { return __map(function (x) { return x; }, t, a, b, c, d); }
      function ease(t, a, b, c, d) { return __map(function (x) { return x * x * (3 - 2 * x); }, t, a, b, c, d); }
      function easeIn(t, a, b, c, d) { return __map(function (x) { return x * x; }, t, a, b, c, d); }
      function easeOut(t, a, b, c, d) { return __map(function (x) { return 1 - (1 - x) * (1 - x); }, t, a, b, c, d); }
      function degreesToRadians(d) { return d * Math.PI / 180; }
      function radiansToDegrees(r) { return r * 180 / Math.PI; }
      function timeToFrames(t, fps) { return Math.round((t === undefined ? __s.see(0) : t) * (fps || __s.fps)); }
      function framesToTime(f, fps) { return f / (fps || __s.fps); }

      function __hash(n) { var x = Math.sin(n * 127.1 + 311.7) * 43758.5453; return x - Math.floor(x); }
      function __noise(x) { var i = Math.floor(x), f = x - i, u = f * f * f * (f * (f * 6 - 15) + 10); return (__hash(i) * (1 - u) + __hash(i + 1) * u) * 2 - 1; }
      function noise(x) { return __n(x) ? __noise(x) : __noise(x[0] + (x[1] || 0) * 57.3); }
      function seedRandom(s, timeless) { __s.seed = s * 7919; __s.count = 0; __s.timeless = !!timeless; }
      function __random() { return __hash(__s.seed * 0.137 + (++__s.count) * 17.77 + (__s.timeless ? 0 : timeToFrames() * 0.731)); }
      function __any(draw, a, b) {
        if (a === undefined) return draw();
        if (b === undefined) { b = a; a = 0; }
        return __n(b) ? a + (b - a) * draw() : __list(b).map(function (x, i) { var y = __n(a) ? a : a[i]; return y + (x - y) * draw(); });
      }
      function random(a, b) { return __any(__random, a, b); }
      // Noise in layers, each twice as fast as the one before and weaker. Every number of a list (d) has its own.
      function __waves(freq, octaves, falloff, t, d) {
        octaves = octaves || 1; falloff = falloff === undefined ? 0.5 : falloff;
        for (var s = 0, a = 1, f = freq, o = 0; o < octaves; o++) { s += __noise(t * f + __s.seed * 0.731 + d * 91.7 + o * 13.1) * a; a *= falloff; f *= 2; }
        return s;
      }
      function wiggle(freq, amp, octaves, falloff, t) {
        t = t === undefined ? __s.see(0) : t;
        var value = __s.see(1);
        function one(d) { return __waves(freq, octaves, falloff, t, d) * (__n(amp) ? amp : amp[d] || 0); }
        return __n(value) ? value + one(0) : __list(value).map(function (v, d) { return v + one(d); });
      }

      function valueAtTime(t) { return __at(t); }
      function velocityAtTime(t) { return __speed(t); }
      function speedAtTime(t) { return length(__speed(t)); }
      function key(i) { return __keyframe(i, -1, ''); }
      function nearestKey(t) { return __nearest(t, -1, ''); }
      // From here on it is that many times a second another moment, not at every frame.
      function posterizeTime(n) { if (n > 0) __s.go(Math.floor(__s.see(0) * n + 1e-6) / n); return 0; }
      function pathAngle(t) { t = t === undefined ? __s.see(0) : t; return __aside(function () { return __heading(t); }); }
      function __loop(type, n, out, seconds) {
        var a = __s.first, b = __s.last, keys = __s.keys, time = __s.see(0), value = __s.see(1);
        if (keys < 2 || b <= a) return value;
        if (n && n > 0 && n < keys) { if (out) a = key(keys - n).time; else b = key(n + 1).time; }
        // A number of seconds instead, counted from the keyframe where the loop joins. 0 is all of the clip on that side.
        if (seconds !== undefined) { if (out) a = seconds > 0 ? b - seconds : __s.from; else b = seconds > 0 ? a + seconds : __s.to; }
        if (b <= a) return value;
        var len = b - a, hair = \(Double.sameTime);
        if (out ? time <= b + hair : time >= a - hair) return value;
        // What was done to the value before goes on while it loops.
        function also(v) { return value === __s.value ? v : add(v, sub(value, __s.value)); }
        if (type === 'continue') return also(add(__at(out ? b : a), mul(__speed(out ? b - 2 * hair : a + 2 * hair), time - (out ? b : a))));
        // Which round it is, 0 being the keyframes themselves, and how far into it. A hair before the next one is the next one: what jumps
        // there does it on its frame.
        var n = Math.floor((time - a + hair) / len), t = Math.max(0, time - a - n * len);
        var v = __at(type === 'pingpong' && n % 2 !== 0 ? b - t : a + t);
        return also(type === 'offset' ? add(v, mul(sub(__at(b), __at(a)), n)) : v);
      }
      function loopOut(type, n) { return __loop(type || 'cycle', n, true); }
      function loopIn(type, n) { return __loop(type || 'cycle', n, false); }
      function audio(t) { t = t === undefined ? __s.see(0) : t; return __aside(function () { return __loud(t); }); }
      function sinceBeat() { return __beat(__s.see(0)); }
      function beat(decay) { return Math.exp(-sinceBeat() / (decay || 0.15)); }
      function beats(rise) { return __beats(__s.see(0), rise || 0); }

      function __sweep(keep) { for (var n in globalThis) { if (keep) keep[n] = globalThis[n]; delete globalThis[n]; } return keep; }
      // For what other expressions may have to run in between: all that belongs to this one is put aside and comes back.
      function __aside(ask) {
        var s = __s, left = __left, mine = left ? __sweep({}) : null;
        try { return ask(s); }
        finally { if (__left) __sweep(); for (var n in mine) globalThis[n] = mine[n]; __s = s; __left = left; }
      }
      function __then(i, p, t) { return __aside(function () { return __other(i, p, t); }); }
      function __look(i, p) { var v = __then(i, p, __s.see(0)); (__s.looks = __s.looks || []).push([v, i, p]); return v; }
      function __rate(i, p, t) { var h = 1e-4; return mul(sub(__then(i, p, t + h), __then(i, p, t - h)), 0.5 / h); }
      // layer("A").rotation is a number, but it can be asked for what it was before: layer("A").rotation.valueAtTime(time - 0.2). Which setting
      // it is the value of, it can't say itself: it is the last one looked up that had this value.
      function __ask(name, f) {
        for (var T of [Number, Array, String, Boolean]) Object.defineProperty(T.prototype, name, { get: function () {
          'use strict';
          for (var l = __s.looks || [], n = l.length - 1; n >= 0; n--) if (l[n][0] === this) return f(l[n][1], l[n][2]);
        } });
      }
      __ask('value', function (i, p) { return __then(i, p, __s.see(0)); });
      __ask('valueAtTime', function (i, p) { return function (t) { return __then(i, p, t); }; });
      __ask('velocityAtTime', function (i, p) { return function (t) { return __rate(i, p, t); }; });
      __ask('speedAtTime', function (i, p) { return function (t) { return length(__rate(i, p, t)); }; });
      __ask('velocity', function (i, p) { return __rate(i, p, __s.see(0)); });
      __ask('speed', function (i, p) { return length(__rate(i, p, __s.see(0))); });
      __ask('numKeys', function (i, p) { return __count(i, p); });
      __ask('key', function (i, p) { return function (n) { return __keyframe(n, i, p); }; });
      __ask('nearestKey', function (i, p) { return function (t) { return __nearest(t, i, p); }; });
      // Words that are worked out when they are used. An expression can still take one of them for something of its own.
      function __word(name, f) {
        Object.defineProperty(globalThis, name, { get: function () { return __s.own && name in __s.own ? __s.own[name] : f(); }, set: function (v) { (__s.own = __s.own || {})[name] = v; } });
      }
      for (let p of ['position', 'anchorPoint', 'scale', 'rotation', 'opacity', 'text', 'timeRemap', 'name', 'startTime', 'active', 'enabled', 'width', 'height']) __word(p, function () { return __look(-1, p); });
      __word('velocity', function () { return __speed(__s.see(0)); });
      __word('speed', function () { return length(__speed(__s.see(0))); });
      var __places = new WeakMap();
      function __layer(i) {
        var l = new Proxy({}, { get: function (_, p) { return typeof p !== 'string' ? undefined : p === 'transform' ? l : __more[p] ? __more[p](i) : __look(i, p); } });
        __places.set(l, i);
        return l;
      }
      var __math = Object.freeze(Object.create(Math, { random: { value: function () { return __random(); } } }));
      // Something with words of its own. One it hasn't is an error: what comes of "undefined" would look like an answer.
      function __known(what, words) {
        return new Proxy(Object.freeze(words), { get: function (w, p) { if (typeof p === 'string' && !(p in w)) throw Error(what + ' has no “' + p + '”'); return w[p]; } });
      }
      // A composition: this one, or another one by where its clips are counted from.
      function __compAt(c) {
        function which(n) { var i = n !== null && typeof n === 'object' ? __places.get(n) : undefined; return i === undefined ? __find(n, c) : i; }
        return __known('a composition', { get name() { return __about('name', c); }, get width() { return __about('width', c); }, get height() { return __about('height', c); }, get duration() { return __about('duration', c); },
          get frameRate() { return __about('fps', c); }, get frameDuration() { return 1 / __about('fps', c); }, get numLayers() { return __about('layers', c); }, displayStartTime: 0, get time() { return __about('begin', 0) + __s.time; },
          get marker() { return __markers(c, true); }, get activeCamera() { throw Error('there is no camera to ask: it stands still in front of the frame'); },
          layer: function (n, by) { return __layer(by === undefined ? which(n) : __beside(which(n), by)); } });
      }
      var __comp = __compAt(0);
      var __self = __layer(-1);
      var __property = __known('a setting', { get value() { return __s.value; }, get numKeys() { return __s.keys; }, get velocity() { return velocityAtTime(__s.see(0)); }, get speed() { return speedAtTime(__s.see(0)); },
        valueAtTime: valueAtTime, velocityAtTime: velocityAtTime, speedAtTime: speedAtTime, key: key, nearestKey: nearestKey, wiggle: wiggle, loopOut: loopOut, loopIn: loopIn,
        get smooth() { return smooth; }, get temporalWiggle() { return temporalWiggle; }, get loopOutDuration() { return loopOutDuration; }, get loopInDuration() { return loopInDuration; } });

    \(moreWords)
      function __run(__code, time, value, numKeys, index, inPoint, outPoint, Math, thisComp, thisLayer, transform, thisProperty, add, sub, mul, div, length, clamp, mix, linear, ease, easeIn, easeOut,
                     degreesToRadians, radiansToDegrees, timeToFrames, framesToTime, noise, seedRandom, random, wiggle, valueAtTime, velocityAtTime, speedAtTime, key, nearestKey, loopOut, loopIn, posterizeTime, pathAngle, audio, sinceBeat, beat, beats) {
        __s.see = function (__i) { return __i ? value : time; };
        __s.go = function (__t) { time = __t; value = __s.value = __at(__t); };
        return eval(__code);
      }
      return function (code, assigns, time, value, numKeys, index, inPoint, outPoint, first, last, seed, fps) {
        if (__left) __sweep();
        __left = assigns;
        __s = { time: time, value: value, keys: numKeys, first: first, last: last, from: inPoint, to: outPoint, seed: seed, fps: fps, count: 0, timeless: false, see: null };
        // (An error that leaves the script makes JavaScriptCore look up the names of all functions on the way: that takes longer than drawing a frame.)
        try {
          return __run(code, time, value, numKeys, index, inPoint, outPoint, __math, __comp, __self, __self, __property, add, sub, mul, div, length, clamp, mix, linear, ease, easeIn, easeOut,
                       degreesToRadians, radiansToDegrees, timeToFrames, framesToTime, noise, seedRandom, random, wiggle, valueAtTime, velocityAtTime, speedAtTime, key, nearestKey, loopOut, loopIn, posterizeTime, pathAngle, audio, sinceBeat, beat, beats);
        } catch (e) { __wrong(String(e)); }
      };
    })
    """
}
