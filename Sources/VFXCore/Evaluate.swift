import Foundation
import JavaScriptCore

/// Works out properties at a moment: keyframes first, then expressions.
public final class Evaluator: @unchecked Sendable {
    public let project: Project
    public let comp: Comp
    /// How loud the composition is around a time, 0…1, for expressions that follow the sound.
    public var loudness: (@Sendable (Double) -> Double)?
    /// The first expression that failed, for the inspector and agent replies: property → message.
    public private(set) var errors: [String: String] = [:]
    private var depth = 0

    public init(project: Project, comp: Comp, loudness: (@Sendable (Double) -> Double)? = nil) {
        self.project = project
        self.comp = comp
        self.loudness = loudness
    }

    /// A clip property at `t` seconds into the clip.
    public func value(_ clip: Clip, _ id: String, at t: Double) -> Value {
        guard let spec = clip.spec(id) else { return .number(0) }
        return value(clip.props[id], spec, clip: clip, at: t, key: "\(clip.id).\(id)")
    }

    /// Any property at a time in its clip.
    public func value(_ prop: Prop?, _ spec: ParamSpec, clip: Clip, at t: Double, key: String) -> Value {
        guard let prop else { return spec.def }
        let v = spec.limited(prop.keyed(at: t, path: prop.followsPath(spec)))
        guard let code = prop.expression, !code.isEmpty, depth < 6 else { return v }
        depth += 1
        defer { depth -= 1 }
        switch Expressions.shared.run(code, value: v, prop: prop, spec: spec, clip: clip, at: t, in: self, key: key) {
        case .success(let r): return spec.coerce(r) ?? v
        case .failure(let e):
            if errors[key] == nil { errors[key] = e.message }
            return v
        }
    }

    /// The moment of the source that shows `t` seconds into a clip. Not `Clip.sourceTime(at:)`: a time remap can have an expression.
    public func sourceTime(_ clip: Clip, at t: Double) -> Double {
        guard var r = clip.props["timeRemap"], r.expression != nil, let s = clip.spec("timeRemap") else { return clip.sourceTime(at: t) }
        // Without keyframes it starts from what would play anyway.
        if r.keys.isEmpty { r.value = .number(clip.sourceTime(at: t)) }
        return value(r, s, clip: clip, at: t, key: "\(clip.id).timeRemap").number
    }

    /// All settings of an effect at a time in its clip.
    public func values(_ effect: Effect, _ def: EffectDef, clip: Clip, at t: Double) -> ParamValues {
        var out: [String: Value] = [:]
        for s in def.allParams { out[s.id] = value(effect.params[s.id], s, clip: clip, at: t, key: "\(clip.id).\(effect.id).\(s.id)") }
        return ParamValues(out)
    }

    public func values(_ mask: Mask, clip: Clip, at t: Double) -> ParamValues {
        var out: [String: Value] = [:]
        for s in ClipProps.mask { out[s.id] = value(mask.props[s.id], s, clip: clip, at: t, key: "\(clip.id).\(mask.id).\(s.id)") }
        return ParamValues(out)
    }

    /// Every property of a clip at once.
    public func values(_ clip: Clip, at t: Double) -> ParamValues {
        var out: [String: Value] = [:]
        for s in clip.specs { out[s.id] = value(clip, s.id, at: t) }
        return ParamValues(out)
    }
}

/// Runs property expressions: JavaScript with After Effects' everyday words (time, value, wiggle, loopOut, linear, ease, random,
/// clamp, thisComp, thisLayer, valueAtTime, numKeys, audio…). One JavaScriptCore context for each thread that renders.
public final class Expressions: @unchecked Sendable {
    public static let shared = Expressions()

    public struct Failure: Error { public let message: String }

    private final class Box {
        let ctx: JSContext
        var functions: [String: JSValue] = [:]
        var error: String?
        // What the running expression can see.
        var prop = Prop(0), spec = ClipProps.opacity, clip = Clip(id: "", kind: .null), time = 0.0
        weak var evaluator: Evaluator?

        init() {
            ctx = JSContext()!
            ctx.exceptionHandler = { [weak self] _, e in self?.error = e?.toString() ?? "error" }
            let at: @convention(block) (Double) -> Any = { [weak self] t in
                guard let b = self else { return 0 }
                return Expressions.js(b.prop.keyed(at: t, path: b.prop.followsPath(b.spec)))
            }
            let speed: @convention(block) (Double) -> Any = { [weak self] t in
                guard let b = self else { return 0 }
                let s = b.prop.speed(at: t, path: b.prop.followsPath(b.spec))
                return s.count == 1 ? s[0] : s
            }
            let key: @convention(block) (Int) -> Any = { [weak self] i in
                guard let b = self, i >= 1, i <= b.prop.keys.count else { return 0 }
                let k = b.prop.keys[i - 1]
                return ["time": k.t, "value": Expressions.js(k.v), "index": i]
            }
            let other: @convention(block) (String, String, Double) -> Any = { [weak self] name, prop, t in
                guard let b = self, let e = b.evaluator, let c = e.comp.clips.first(where: { $0.id == name || $0.name == name }) else { return 0 }
                return Expressions.js(e.value(c, ClipProps.aliases[Easing.key(prop)] ?? prop, at: b.clip.start + t - c.start))
            }
            let loud: @convention(block) (Double) -> Double = { [weak self] t in self?.evaluator?.loudness?((self?.clip.start ?? 0) + t) ?? 0 }
            let beat: @convention(block) (Double) -> Double = { [weak self] t in
                guard let b = self, let e = b.evaluator else { return 1e9 }
                let now = b.clip.start + t
                return e.comp.markers.filter { $0.kind == .beat && $0.t <= now + 1e-6 }.map { now - $0.t }.min() ?? 1e9
            }
            for (n, f) in [("__at", at), ("__speed", speed), ("__key", key), ("__other", other), ("__loud", loud), ("__beat", beat)] as [(String, Any)] {
                ctx.setObject(f, forKeyedSubscript: n as NSString)
            }
            ctx.evaluateScript(Expressions.prelude)
        }
    }

    private static let slot = "chimeravfx.expressions"

    private func box() -> Box {
        if let b = Thread.current.threadDictionary[Expressions.slot] as? Box { return b }
        let b = Box()
        Thread.current.threadDictionary[Expressions.slot] = b
        return b
    }

    fileprivate static func js(_ v: Value) -> Any {
        switch v {
        case .number(let d): return d
        case .bool(let b): return b
        case .text(let s): return s
        default: return v.components ?? 0
        }
    }

    func run(_ code: String, value: Value, prop: Prop, spec: ParamSpec, clip: Clip, at t: Double, in e: Evaluator, key: String) -> Result<Value, Failure> {
        let b = box()
        let fn: JSValue
        if let f = b.functions[code] { fn = f } else {
            b.error = nil
            // The value of the last statement is the result, as in After Effects.
            guard let f = b.ctx.evaluateScript("(function(__code){ return function(){ return (0, eval)(__code); } })")?.call(withArguments: [code]), b.error == nil else {
                return .failure(Failure(message: b.error ?? "could not be read"))
            }
            if b.functions.count > 400 { b.functions.removeAll() }
            b.functions[code] = f
            fn = f
        }
        let saved = (b.prop, b.spec, b.clip, b.time, b.evaluator)
        b.prop = prop; b.spec = spec; b.clip = clip; b.time = t; b.evaluator = e
        defer { (b.prop, b.spec, b.clip, b.time, b.evaluator) = saved }
        let seed = abs(key.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 1_000_003 })
        b.ctx.objectForKeyedSubscript("__enter")?.call(withArguments: [[
            "time": t, "value": Expressions.js(value), "seed": seed, "numKeys": prop.keys.count,
            "first": prop.keys.first?.t ?? 0, "last": prop.keys.last?.t ?? 0,
            "start": clip.start, "duration": clip.duration, "index": (e.comp.index(clip.id) ?? 0) + 1, "name": clip.name,
            "width": e.comp.width, "height": e.comp.height, "fps": e.comp.rate.value, "compDuration": e.comp.duration,
        ] as [String: Any]])
        b.error = nil
        let r = fn.call(withArguments: [])
        if let err = b.error { b.error = nil; return .failure(Failure(message: err)) }
        guard let r, !r.isUndefined, !r.isNull else { return .failure(Failure(message: "gave no value")) }
        if r.isArray, let a = r.toArray() as? [NSNumber] {
            let d = a.map(\.doubleValue)
            guard d.allSatisfy(\.isFinite) else { return .failure(Failure(message: "gave a value that isn't a number")) }
            if d.count == 2 { return .success(.point(Vec2(d[0], d[1]))) }
            if d.count == 3 { return .success(.color(RGBA(d[0], d[1], d[2]))) }
            if d.count == 4 { return .success(.color(RGBA(d[0], d[1], d[2], d[3]))) }
            return d.isEmpty ? .failure(Failure(message: "gave an empty list")) : .success(.number(d[0]))
        }
        if r.isBoolean { return .success(.bool(r.toBool())) }
        if r.isNumber {
            let d = r.toDouble()
            return d.isFinite ? .success(.number(d)) : .failure(Failure(message: "gave a value that isn't a number"))
        }
        return .success(.text(r.toString() ?? ""))
    }

    static let prelude = """
    var time = 0, value = 0, numKeys = 0, index = 1, inPoint = 0, outPoint = 0, __s = {}, __rnd = 0, thisComp = {}, thisLayer = {}, thisProperty = {};
    function __enter(s) {
      __s = s; time = s.time; value = s.value; numKeys = s.numKeys; index = s.index; inPoint = 0; outPoint = s.duration; __rnd = 0;
      thisComp = { width: s.width, height: s.height, duration: s.compDuration, frameDuration: 1 / s.fps, frameRate: s.fps, time: s.start + s.time,
        layer: function (n) { return new Proxy({}, { get: function (_, p) {
          if (typeof p !== 'string') return undefined;
          if (p === 'transform' || p === 'text') return thisComp.layer(n);
          return __other(String(n), p, time); } }); } };
      thisLayer = { name: s.name, index: s.index, startTime: s.start, inPoint: 0, outPoint: s.duration, duration: s.duration };
      thisProperty = { value: s.value, numKeys: s.numKeys, valueAtTime: valueAtTime, velocityAtTime: velocityAtTime, key: key };
    }
    function __n(a) { return typeof a === 'number'; }
    function add(a, b) { return __n(a) && __n(b) ? a + b : (__n(a) ? b.map(function (x) { return x + a; }) : a.map(function (x, i) { return x + (__n(b) ? b : (b[i] || 0)); })); }
    function sub(a, b) { return add(a, mul(b, -1)); }
    function mul(a, k) { return __n(a) ? a * k : a.map(function (x) { return x * k; }); }
    function div(a, k) { return mul(a, 1 / k); }
    function length(a, b) { var d = b === undefined ? a : sub(a, b); return __n(d) ? Math.abs(d) : Math.sqrt(d.reduce(function (s, x) { return s + x * x; }, 0)); }
    function clamp(x, a, b) { return __n(x) ? Math.min(Math.max(x, Math.min(a, b)), Math.max(a, b)) : x.map(function (v) { return clamp(v, a, b); }); }
    function mix(a, b, k) { return __n(a) ? a + (b - a) * k : a.map(function (x, i) { return x + (b[i] - x) * k; }); }
    function __map(f, t, a, b, c, d) { if (c === undefined) return mix(a, b, f(clamp(t, 0, 1))); if (d === undefined) { d = c; } return mix(c, d, f(clamp((t - a) / ((b - a) || 1e-9), 0, 1))); }
    function linear(t, a, b, c, d) { return __map(function (x) { return x; }, t, a, b, c, d); }
    function ease(t, a, b, c, d) { return __map(function (x) { return x * x * (3 - 2 * x); }, t, a, b, c, d); }
    function easeIn(t, a, b, c, d) { return __map(function (x) { return x * x; }, t, a, b, c, d); }
    function easeOut(t, a, b, c, d) { return __map(function (x) { return 1 - (1 - x) * (1 - x); }, t, a, b, c, d); }
    function degreesToRadians(d) { return d * Math.PI / 180; }
    function radiansToDegrees(r) { return r * 180 / Math.PI; }
    function timeToFrames(t) { return Math.round((t === undefined ? time : t) * __s.fps); }
    function framesToTime(f) { return f / __s.fps; }
    function __hash(n) { var x = Math.sin(n * 127.1 + 311.7) * 43758.5453; return x - Math.floor(x); }
    function __noise(x) { var i = Math.floor(x), f = x - i, u = f * f * f * (f * (f * 6 - 15) + 10); return (__hash(i) * (1 - u) + __hash(i + 1) * u) * 2 - 1; }
    function noise(x) { return __n(x) ? __noise(x) : __noise(x[0] + (x[1] || 0) * 57.3); }
    function seedRandom(s) { __s.seed = s * 7919; __rnd = 0; }
    function random(a, b) { var r = __hash(__s.seed * 0.137 + (++__rnd) * 17.77 + timeToFrames() * 0.731); if (a === undefined) return r; if (b === undefined) { b = a; a = 0; } return a + (b - a) * r; }
    function wiggle(freq, amp, octaves, falloff, t) {
      octaves = octaves || 1; falloff = falloff === undefined ? 0.5 : falloff; t = t === undefined ? time : t;
      function one(d) { var s = 0, a = 1, f = freq; for (var o = 0; o < octaves; o++) { s += __noise(t * f + __s.seed * 0.731 + d * 91.7 + o * 13.1) * a; a *= falloff; f *= 2; } return s * (__n(amp) ? amp : amp[d] || 0); }
      return __n(value) ? value + one(0) : value.map(function (v, d) { return v + one(d); });
    }
    function valueAtTime(t) { return __at(t); }
    function velocityAtTime(t) { return __speed(t); }
    function key(i) { return __key(i); }
    function __loop(type, n, out) {
      var a = __s.first, b = __s.last;
      if (numKeys < 2 || b <= a) return value;
      if (n && n > 0 && n < numKeys) { if (out) a = key(numKeys - n).time; else b = key(n + 1).time; }
      var len = b - a, over = out ? time - b : a - time;
      if (over <= 0) return value;
      if (type === 'continue') return add(__at(out ? b : a), mul(__speed(out ? b - 1e-4 : a + 1e-4), out ? over : -over));
      var c = Math.floor(over / len), r = over - c * len;
      if (type === 'pingpong') { var back = c % 2 === 0; return __at(out ? (back ? b - r : a + r) : (back ? a + r : b - r)); }
      var v = __at(out ? a + r : b - r);
      return type === 'offset' ? add(v, mul(sub(__at(b), __at(a)), (c + 1) * (out ? 1 : -1))) : v;
    }
    function loopOut(type, n) { return __loop(type || 'cycle', n, true); }
    function loopIn(type, n) { return __loop(type || 'cycle', n, false); }
    function audio(t) { return __loud(t === undefined ? time : t); }
    function sinceBeat() { return __beat(time); }
    function beat(decay) { return Math.exp(-sinceBeat() / (decay || 0.15)); }
    """
}
