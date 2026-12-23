import CoreGraphics
import Foundation
import JavaScriptCore

/// What an expression finds beyond the settings of its own clip: those of effects, the clip it follows and the ones beside it, clips of
/// other compositions, markers, and where a point of a clip is in the frame.
extension Expressions.Box {
    /// A clip is known by its place in its composition. In front of that stands which composition it is, from 1, when it is another one.
    static let apart = 1 << 20

    func comp(_ i: Int) -> Evaluator? { i < Self.apart ? evaluator : evaluator?.beside(i / Self.apart - 1) }
    /// The clip at a place, and the composition it is in. -1 is the one the expression belongs to.
    func who(_ i: Int) -> (e: Evaluator, clip: Clip)? {
        guard let e = comp(i) else { return nil }
        if i < 0 { return (e, clip) }
        let n = i % Self.apart
        return n < e.comp.clips.count ? (e, e.comp.clips[n]) : nil
    }

    /// Says that a name isn't there, and which one was probably meant.
    func missing(_ what: String, _ s: String, _ names: [String]) -> Any? { fail("there is no \(what) called “\(s)”" + (Slug.near(s, names).map { ". Did you mean “\($0)”?" } ?? "")) }

    /// Handed to the words in `Expressions.moreWords`, in this order.
    var finders: [Any] {
        let effect: @convention(block) (Int, JSValue) -> Any? = { [unowned self] i, n in who(i).flatMap { self.effect(of: $0.clip, n) } }
        let setting: @convention(block) (Int, String, JSValue) -> Any? = { [unowned self] i, id, n in who(i).flatMap { self.setting(of: $0.clip, id, n) } }
        let beside: @convention(block) (Int, Double) -> Any? = { [unowned self] i, by in
            guard let (e, c) = who(i) else { return nil }
            let at = e.place(c.id) ?? 0, n = at + by.whole, all = e.comp.clips.count
            if n >= 0, n < all { return n + max(0, i) / Self.apart * Self.apart }
            return fail("“\(c.shown)” is clip \(at + 1) of \(all), so there is none \(abs(by.whole) == 1 ? "" : "\(abs(by.whole)) places ")\(by < 0 ? "before" : "after") it")
        }
        let parent: @convention(block) (Int, Bool) -> Any? = { [unowned self] i, must in
            guard let (e, c) = who(i) else { return nil }
            if let n = c.parent.flatMap(e.place) { return n + max(0, i) / Self.apart * Self.apart }
            return must ? fail("“\(c.shown)” follows no other clip: choose one at Follows, or ask hasParent first") : -1
        }
        let mapped: @convention(block) (Int, JSValue, Double, Bool, Bool, String) -> Any? = { [unowned self] i, p, t, back, way, word in
            guard let (e, c) = who(i) else { return nil }
            guard let v = p.isArray ? (p.toArray() as? [NSNumber])?.map(\.doubleValue) : nil, v.count == 2 || v.count == 3 else { return fail("\(word) needs a place, like \(word)([0, 0]), the middle of the clip") }
            guard var m = flat(c, e, at: begin + t) else { return fail("\(word) is for clips that lie flat, and “\(c.shown)” or what it follows is turned or moved in depth") }
            if back {
                guard abs(m.a * m.d - m.b * m.c) > 1e-12 else { return fail("“\(c.shown)” has a size of 0 at that moment, so nothing is anywhere in it") }
                m = m.inverted()
            }
            if way { m.tx = 0; m.ty = 0 }
            return [m.a * v[0] + m.c * v[1] + m.tx, m.b * v[0] + m.d * v[1] + m.ty] + v.dropFirst(2)
        }
        let marked: @convention(block) (Int, Bool, String, JSValue) -> Any? = { [unowned self] i, all, what, n in marker(i, all, what, n) }
        let another: @convention(block) (JSValue) -> Any? = { [unowned self] n in
            guard let e = evaluator, let s = n.toString() else { return nil }
            let list = e.project.comps
            guard let j = list.firstIndex(where: { $0.id == s }) ?? list.firstIndex(where: { $0.name == s }) ?? list.firstIndex(where: { Easing.key($0.name) == Easing.key(s) }) else {
                return missing("composition", s, list.map(\.name))
            }
            return list[j].id == e.comp.id ? 0 : (j + 1) * Self.apart
        }
        return [effect, setting, beside, parent, mapped, marked, another]
    }

    /// An effect by the name it shows, a word that leads to it in the library ("Slider Control"), its id, or which one it is, from 1. "Blur 2"
    /// is the second of that name.
    private func effect(of c: Clip, _ n: JSValue) -> Any? {
        let list = c.effects.map { (id: $0.id, type: $0.type, def: EffectRegistry.shared[$0.type]) }
        if n.isNumber {
            let i = n.toDouble().whole
            return i >= 1 && i <= list.count ? list[i - 1].id : fail(list.isEmpty ? "“\(c.shown)” has no effects" : "“\(c.shown)” has no effect \(n.toDouble().short), only 1 to \(list.count)")
        }
        let s = n.toString() ?? ""
        if list.contains(where: { $0.id == s }) { return s }
        func called(_ s: String) -> [ID] {
            let k = Easing.key(s), own = list.filter { Easing.key($0.def?.name ?? "") == k || Easing.key($0.type) == k }
            return (own.isEmpty ? list.filter { $0.def?.tags.contains { Easing.key($0) == k } ?? false } : own).map(\.id)
        }
        if let id = called(s).first { return id }
        if let gap = s.lastIndex(of: " "), let n = Int(s[s.index(after: gap)...]), case let same = called(String(s[..<gap])), n >= 1, n <= same.count { return same[n - 1] }
        return fail("“\(c.shown)” has no effect “\(s)”" + (list.isEmpty ? ": add Controls to it for values of your own" : ", only \(Box.row(list.map { $0.def?.name ?? $0.type }))"))
    }

    private func setting(of c: Clip, _ id: String, _ n: JSValue) -> Any? {
        guard let x = c.effects.first(where: { $0.id == id }), let d = EffectRegistry.shared[x.type] else { return fail("this effect isn’t in the library any more") }
        if n.isNumber {
            let i = n.toDouble().whole
            return i >= 1 && i <= d.params.count ? "\(id).\(d.params[i - 1].id)" : fail("“\(d.name)” has no setting \(n.toDouble().short), only 1 to \(d.params.count)")
        }
        let s = n.toString() ?? "", k = Easing.key(s)
        if let p = d.param(s) ?? d.allParams.first(where: { Easing.key($0.id) == k || Easing.key($0.name) == k }) { return "\(id).\(p.id)" }
        return fail("“\(d.name)” has no setting “\(s)”, only \(Box.row(d.allParams.map(\.name)))")
    }

    private typealias Box = Expressions.Box
    /// "A, B and C", each once and not a whole page of them.
    private static func row(_ names: [String]) -> String {
        var list: [String] = []
        for n in names where !list.contains(n) { list.append(n) }
        if list.count > 12 { list = list.prefix(11) + ["\(list.count - 11) more"] }
        return list.count < 2 ? list.joined() : list.dropLast().joined(separator: ", ") + " and " + (list.last ?? "")
    }

    /// From places in a clip to places in the frame, both counted from the middle, at a time in the composition: what `Geometry` does in
    /// the picture, for clips that lie flat. nil when this one or one it follows doesn't.
    private func flat(_ c: Clip, _ e: Evaluator, at time: Double) -> CGAffineTransform? {
        var m = CGAffineTransform.identity, up: Clip? = c, seen: Set<ID> = []
        while let c = up, seen.insert(c.id).inserted {
            defer { up = e.clip(c.parent) }
            guard c.spec("scale") != nil else { continue }
            let t = time - c.start
            // What is just being worked out is what it was before.
            func get(_ id: String) -> Value { "\(c.id).\(id)" == key ? prop.keyed(at: t, path: followsPath) : e.look(c, id, at: t) }
            if ["rotationX", "rotationY", "depth"].contains(where: { c.props[$0] != nil && abs(get($0).number) > 1e-6 }) { return nil }
            let p = get("position").point, a = get("anchor").point, s = get("scale").point
            m = m.concatenating(CGAffineTransform(a: 1, b: 0, c: -tan(get("skew").number * .pi / 180), d: 1, tx: 0, ty: 0)
                .concatenating(CGAffineTransform(translationX: p.x, y: p.y).rotated(by: get("rotation").number * .pi / 180)).scaledBy(x: s.x / 100, y: s.y / 100).translatedBy(x: -a.x, y: -a.y))
        }
        return m
    }

    /// Markers belong to the composition here. A clip has those from where it begins on; beats have words of their own.
    private func marker(_ i: Int, _ all: Bool, _ what: String, _ n: JSValue) -> Any? {
        guard let e = comp(i) else { return nil }
        // (Not where the clip was cut: then the same marker would get another number.)
        let from = all ? -Double.infinity : i < 0 ? begin : who(i)?.clip.start ?? 0
        let list = e.comp.markers.filter { $0.kind != .beat && $0.t > from - .sameTime }.sorted { $0.t < $1.t }
        if what == "count" { return list.count }
        guard !list.isEmpty else {
            return fail(e.comp.markers.contains { $0.kind == .beat } ? "there are no markers, only beats: sinceBeat() is the time since the last one, beats() counts them" : "there are no markers\(e.comp.markers.isEmpty ? ": M sets one" : " after this clip begins")")
        }
        let at: Int?
        if what == "near" { at = list.indices.min { abs(list[$0].t - begin - n.toDouble()) < abs(list[$1].t - begin - n.toDouble()) } } else if n.isNumber {
            at = n.toDouble().whole - 1
            guard list.indices.contains(at ?? -1) else { return fail("there is no marker \(n.toDouble().short), only 1 to \(list.count)") }
        } else {
            let s = n.toString() ?? "", k = Easing.key(s)
            at = list.firstIndex { $0.name == s } ?? list.firstIndex { !k.isEmpty && Easing.key($0.name) == k }
            if at == nil { return missing("marker", s, list.map(\.name)) }
        }
        return at.map { ["time": list[$0].t - begin, "index": $0 + 1, "comment": list[$0].name, "name": list[$0].name, "duration": 0] as [String: Any] }
    }
}

extension Clip {
    /// Its name, or its id when it has none.
    fileprivate var shown: String { name.isEmpty ? id : name }
    /// A setting by its id. "e3.radius" is one of an effect.
    func setting(_ path: String) -> (spec: ParamSpec, prop: Prop?)? {
        guard let dot = path.firstIndex(of: ".") else { return spec(path).map { ($0, props[path]) } }
        guard let x = effects.first(where: { $0.id == path[..<dot] }), let s = EffectRegistry.shared[x.type]?.param(String(path[path.index(after: dot)...])) else { return nil }
        return (s, x.params[s.id])
    }
}

extension Expressions {
    /// Words that find their way to other things, and the rest of what people know by heart. They come after the everyday ones in the prelude.
    /// Those that belong to a clip can be asked of any: `toComp(p)` and `layer("Card").toComp(p)`.
    static let moreWords = """
      function __markers(i, all) { return Object.freeze({ get numKeys() { return __marked(i, all, 'count', 0); }, key: function (n) { return __marked(i, all, 'key', n); }, nearestKey: function (t) { return __marked(i, all, 'near', t); } }); }
      var __more = Object.create(null);
      // In a function of its own: an expression can write over whatever has a name out here, and it would stay like that for all others.
      (function () {
        function __effect(i, n) { var e = __effectOf(i, n), f = function (p) { return __look(i, __settingOf(i, e, p)); }; f.param = f; return Object.freeze(f); }
        function __space(name, back, way) { return function (i) { return function (p, t) { t = t === undefined ? __s.see(0) : t; return __aside(function () { return __mapped(i, p, t, back, way, name); }); }; }; }
        function __no(m) { return function () { throw Error(m); }; }
        Object.assign(__more, {
          effect: function (i) { return function (n) { return __effect(i, n); }; },
          parent: function (i) { return __layer(__parentOf(i, true)); },
          hasParent: function (i) { return __parentOf(i, false) >= 0; },
          marker: function (i) { return __markers(i, false); },
          toComp: __space('toComp', false, false), fromComp: __space('fromComp', true, false), toCompVec: __space('toCompVec', false, true), fromCompVec: __space('fromCompVec', true, true),
          toWorld: __space('toWorld', false, false), fromWorld: __space('fromWorld', true, false), toWorldVec: __space('toWorldVec', false, true), fromWorldVec: __space('fromWorldVec', true, true),
          sourceRectAtTime: __no('how large a text or picture is can’t be asked here: Box Color puts a box behind a text that fits it by itself'),
          audioLevels: function (i) { return __look(i, 'volume'); },
        });
        for (let p in __more) __word(p, function () { return __more[p](-1); });

        // The value where it is so many seconds around now, evened out.
        function smooth(width, samples, t) {
          width = width === undefined ? 0.2 : width; samples = Math.min(Math.max(Math.round(samples || 5), 1), 500); t = t === undefined ? __s.see(0) : t;
          if (samples < 2) return __at(t);
          for (var i = 0, all; i < samples; i++) { var v = __at(t - width / 2 + width * i / (samples - 1)); all = i ? add(all, v) : v; }
          return div(all, samples);
        }
        function temporalWiggle(freq, amp, octaves, falloff, t) { t = t === undefined ? __s.see(0) : t; return __at(t + __waves(freq, octaves, falloff, t, 0) * amp); }
        function gaussRandom(a, b) { return __any(function () { return 0.5 + 0.304 * Math.sqrt(-2 * Math.log(__random() || 1e-9)) * Math.cos(2 * Math.PI * __random()); }, a, b); }
        function loopOutDuration(type, seconds) { return __loop(type || 'cycle', 0, true, seconds || 0); }
        function loopInDuration(type, seconds) { return __loop(type || 'cycle', 0, false, seconds || 0); }

        function dot(a, b) { return __list(a).reduce(function (s, x, i) { return s + x * (b[i] || 0); }, 0); }
        function cross(a, b) { return [(a[1] || 0) * (b[2] || 0) - (a[2] || 0) * (b[1] || 0), (a[2] || 0) * (b[0] || 0) - (a[0] || 0) * (b[2] || 0), (a[0] || 0) * (b[1] || 0) - (a[1] || 0) * (b[0] || 0)]; }
        function normalize(a) { var l = length(a); return l > 0 ? div(a, l) : a; }
        // Tilt and Swing that turn the far side of a clip towards a place. Depth counts towards the viewer.
        function lookAt(from, at) {
          if (!(__list(from).length > 2 && __list(at).length > 2)) throw Error('lookAt turns clips in depth and needs places like [x, y, depth]. In the flat frame write var d = there - position; radiansToDegrees(Math.atan2(d[1], d[0]))');
          var d = sub(at, from), l = length(d);
          return l > 0 ? [radiansToDegrees(Math.asin(d[1] / l)), radiansToDegrees(Math.atan2(-d[0] || 0, -d[2])), 0] : [0, 0, 0];
        }

        function hexToRgb(hex) { var h = String(hex).replace('#', ''); if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2]; return [0, 2, 4].map(function (i) { return parseInt(h.slice(i, i + 2), 16) / 255; }).concat(1); }
        function rgbToHsl(c) {
          var r = c[0], g = c[1], b = c[2], hi = Math.max(r, g, b), lo = Math.min(r, g, b), d = hi - lo, l = (hi + lo) / 2;
          var h = d === 0 ? 0 : hi === r ? ((g - b) / d + 6) % 6 : hi === g ? (b - r) / d + 2 : (r - g) / d + 4;
          return [h / 6, d === 0 ? 0 : d / (1 - Math.abs(2 * l - 1)), l, c[3] === undefined ? 1 : c[3]];
        }
        function hslToRgb(c) {
          var h = c[0] * 12, l = c[2], a = c[1] * Math.min(l, 1 - l);
          function one(n) { var k = ((n + h) % 12 + 12) % 12; return l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1)); }
          return [one(0), one(8), one(4), c[3] === undefined ? 1 : c[3]];
        }
        function __clock(t, fps, two) {
          var n = Math.round(fps || __s.fps), f = Math.round((t === undefined ? __s.see(0) : t) * (fps || __s.fps)), s = Math.floor(Math.abs(f) / n);
          return (f < 0 ? '-' : '') + [Math.floor(s / 3600), Math.floor(s / 60) % 60, s % 60, Math.abs(f) % n].map(function (x, i) { return i || two ? String(x).padStart(2, '0') : String(x); }).join(':');
        }
        function timeToTimecode(t, fps) { return __clock(t, fps, true); }
        function timeToCurrentFormat(t, fps) { return __clock(t, fps, false); }
        function comp(name) { return __compAt(__compOf(name)); }

        for (let f of [smooth, temporalWiggle, gaussRandom, loopOutDuration, loopInDuration, dot, cross, normalize, lookAt, hexToRgb, rgbToHsl, hslToRgb, timeToTimecode, timeToCurrentFormat, comp]) __word(f.name, function () { return f; });
        __word('audioLevel', function () { return audio(); });
        __word('content', __no('a shape has its settings on the clip itself: write thisLayer.shapeSize, thisLayer.round or thisLayer.trimEnd'));
        __word('startTime', __no('time begins at 0 with its clip here: leave startTime out'));
        for (let n of ['textIndex', 'textTotal', 'selectorValue']) __word(n, __no('letters have no expressions of their own: Reveal and Order bring them in one after another'));
      })();
    """
}
