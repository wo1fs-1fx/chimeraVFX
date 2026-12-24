import EditCore
import Foundation

/// Settings of effects by the names they have in other tools ("block_size", "similarity", "start_color"), with numbers as those tools count them.
/// What was read in another way than it was written is told, so the right name can be used the next time.
enum Settings {
    struct Found { let spec: ParamSpec; let value: JSON; var said: String? = nil }

    // MARK: Names

    /// "How much of it": the one setting an effect is about.
    private static let much: Set<String> = ["amount", "strength", "intensity", "level", "power", "force", "effect", "value", "amt", "percent", "percentage", "magnitude", "factor"]

    /// What people call settings, on the right, and what they are here, the likeliest first.
    private static let alike = Dictionary("""
        opacity mix blend: opacity, mix, alpha, blend, wet, wetness, dry wet, blend amount
        radius size blur soft softness length width reach: radius, sigma, spread, diameter
        blur soft softness smooth radius length: blur, blurriness, blurring
        size radius cell spacing pitch pixel width height length scale thickness weight: size, scale, block, cell
        zoom size scale: zoom, magnification
        width thickness weight line size border outline radius length: width, thickness, weight, stroke, border
        length size distance width: length
        distance shift move size length amount: distance, offset, shift, displacement
        height depth size: height, amplitude, depth
        length size: wavelength, wave width
        often rate frequency speed: frequency, probability, chance
        speed rate pace: speed, rate, velocity, tempo, fps, framerate
        softness soft feather smooth soften blur: softness, soft, feather, smoothness, smooth, smoothing
        tolerance threshold range: tolerance, threshold, similarity, sensitivity, range, fuzziness
        count copies segments amount density steps lines sides arms: count, number, quantity, density, copies, segments, sides, num, repeat, particles
        steps levels inks tones bits: steps, levels, bits
        angle turn rotation hue tilt: angle, rotation, rotate, degrees, turn
        hue angle: hue, hue shift, hue rotate, hue rotation
        exposure brightness bright light gain: brightness, lightness, luminance, gain, exposure, light
        temperature warmth warm: temperature, warmth, warm, temp
        saturation vibrance vivid color: saturation, vibrance, colorfulness, vividness, saturate
        middle: gamma, midtones
        length time delay decay every hold: duration, time, decay, delay, interval, seconds, persistence
        curve bend: curve, curvature, bend
        darkness amount: darkness, darken
        noise grain: noise, grain
        low: bass, lows
        mid: mids, middle
        high: treble, highs
        gain: volume
        frequency: cutoff, cutoff frequency
        semitones: pitch, transpose, shift
        size: room, room size
        flip reverse invert swap: flip, reverse, reversed, invert, inverted, swap
        caption title text label header: text, caption, title, label, words, content, message
        from picture: image, source, reference
        seconds: from, start, count from, start from
        """.split(separator: "\n").flatMap { line -> [(String, [String])] in
            let p = line.split(separator: ":"), ids = p[0].split(separator: " ").map(String.init)
            return p.count < 2 ? [] : p[1].split(separator: ",").map { (Easing.key(String($0)), ids) }
        }) { $0 + $1 }

    /// Effects whose first setting isn't the one they are about.
    private static let mains = ["digicam": "mix", "pitch": "semitones", "lowCut": "frequency", "noiseGate": "threshold", "greenScreen": "tolerance", "colorKey": "tolerance", "posterize": "steps", "spinBlur": "turn"]
    /// First settings that are no more or less of an effect.
    private static let others: Set<String> = ["speed", "rate", "zoom", "tilt"]

    /// The setting that “amount” or “strength” is for: the one the effect was named by ("contrast"), the one called like that, or the first one, which
    /// is what the effect is about. Where that is only a size or a color, it is how much of the effect shows.
    static func main(_ d: EffectDef, about: String? = nil) -> ParamSpec? {
        if let s = about.flatMap(d.param), s.kind == .number || s.kind == .angle { return s }
        // (Its amount is only the zoom that hides the edges.)
        if d.id == "steady" { return d.param("smoothness") }
        if let s = d.params.first(where: { much.contains(Easing.key($0.id)) || $0.id == "opacity" }) ?? mains[d.id].flatMap(d.param) { return s }
        if let s = d.params.first, !s.integer, d.category != .color, !others.contains(s.id) {
            let drawn = [.print, .paint].contains(d.category)
            if s.kind == .number, s.unit == .percent || [.px, .seconds, .times].contains(s.unit) && !drawn { return s }
            if s.kind == .angle, d.kind == .filter { return s }
        }
        return d.param("mix")
    }

    /// A setting with another value than it has, for a call that shows how to change an effect. (A reverb has no “mix”.)
    static func other(_ e: Effect?) -> JSON {
        guard let e, let d = EffectRegistry.shared[e.type], let s = d.param("mix") ?? main(d) ?? d.params.first(where: { $0.kind == .number }), let r = s.slider ?? s.range else { return ["enabled": false] }
        let now = (e.params[s.id]?.value ?? s.def).number, all = r.upperBound - r.lowerBound
        let ways = [0.6, 0.3].map { (part: Double) -> Double in let v = r.lowerBound + all * part; return all > 10 || s.integer ? v.rounded() : (v * 10).rounded() / 10 }
        return .object([s.id: .number(abs(ways[0] - now) > all * 0.05 ? ways[0] : ways[1])])
    }

    /// The setting that all of an effect goes with, so that less of it is less of everything: the amount of a shake, the wear of a tape, the radius of a blur.
    static func whole(_ d: EffectDef) -> ParamSpec? {
        d.id == "steady" ? d.param("smoothness") : d.id == "dropShadow" ? d.param("opacity") : d.params.first { s in s.kind == .number && (much.contains(Easing.key(s.id)) || s.id == d.params[0].id && ["wear", "radius", "blur", "height", "distance", "shift", "fade", "age"].contains(s.id)) }
    }

    /// What “soft” is about: a soft shadow has soft edges and is no near one. (A soft vignette and a soft tape are faint ones.)
    static func softness(_ d: EffectDef, edges: Bool = false) -> ParamSpec? {
        if !edges, ["vignette", "haze", "halation", "heartBokeh", "vhs", "homeMovie", "thermal"].contains(d.id) { return nil }
        return ["soft", "softness", "feather", "soften"].lazy.compactMap(d.param).first { $0.kind == .number }
    }

    /// The setting a name stands for. With a value it is one that can have it; `taken` are those that were given by their own names.
    static func named(_ name: String, _ value: JSON?, _ d: EffectDef, about: String? = nil, taken: Set<String> = []) -> ParamSpec? {
        let all = d.allParams, own = Finder.pick(name, all), words = parts(name)
        if let own, value.map({ fits(own, $0) }) ?? true { return own }
        // (A blur of “none” isn't a color.)
        let isNone = value?.text?.lowercased() == "none"
        if isNone, let s = own.map({ [.number, .angle].contains($0.kind) ? $0 : nil }) ?? named(Easing.key(name), nil, d, about: about, taken: taken), [.number, .angle].contains(s.kind) { return s }
        if value.map(isColor) ?? words.contains(where: { ["color", "colour"].contains($0) }) {
            // ("motion": "none" comes with everything from some. As a clear tint it took the glow away.)
            if isNone, !words.contains(where: { w in ["color", "colour", "colored", "fill", "tint"].contains(w) || grounds.contains(w) || places[w] != nil || uses.contains { $0.words.contains(w) } || d.params.contains { $0.kind == .color && Easing.key($0.id) == w } }) { return own }
            return color(words, d, taken) ?? own
        }
        func first(_ ids: [String]) -> ParamSpec? {
            ids.lazy.compactMap { id in all.first { s in Easing.key(s.id) == id && !taken.contains(s.id) && (value.map { fits(s, $0) } ?? [.number, .angle, .point].contains(s.kind)) } }.first
        }
        func find(_ w: String) -> ParamSpec? {
            if let s = first([w]) { return s }
            // For a green screen it is how softly the color goes.
            if w == "blend", d.category == .key, let s = first(["softness"]) { return s }
            if much.contains(w), let s = main(d, about: about), !taken.contains(s.id), value.map({ fits(s, $0) }) ?? true { return s }
            return alike[w].flatMap(first)
        }
        // "block_size", "shadow_blur": the last word says what it is, those before it of what.
        return find(Easing.key(name)) ?? words.reversed().lazy.compactMap(find).first ?? own
    }

    /// The words of a name, with a number at its end on its own: "color2".
    private static func parts(_ name: String) -> [String] {
        Op.words(name).flatMap { w -> [String] in
            let head = w.prefix { !$0.isNumber }
            return head.isEmpty || head.count == w.count ? [w] : [String(head), String(w.dropFirst(head.count))]
        }
    }

    /// Letters that would do as the number of a color are a word first: fade, face, cafe, dead. (“fff” and “aabbcc” are none.)
    static func isColor(_ v: JSON) -> Bool {
        guard Read.number(v) == nil, Read.color(v) != nil else { return false }
        guard let w = v.text?.lowercased(), w.allSatisfy({ ("a"..."f").contains($0) }), Set(w).count > 1 else { return true }
        let l = Array(w)
        return l.count == 6 && stride(from: 0, to: 6, by: 2).allSatisfy { l[$0] == l[$0 + 1] }
    }

    /// “+=20”: so much more than there is.
    static func step(_ v: JSON) -> (sign: String, by: String)? {
        guard let t = v.text, ["+=", "-="].contains(t.prefix(2)), case let by = String(t.dropFirst(2)), Read.number(.string(by)) != nil else { return nil }
        return (String(t.prefix(2)), by)
    }

    private static func fits(_ s: ParamSpec, _ v: JSON) -> Bool {
        switch s.kind {
        case .number, .angle: if case .bool = v { return false }; return Read.number(v) != nil || step(v) != nil || v.text.map { Read.isAmount($0, s) } ?? false
        case .color: return isColor(v)
        case .toggle: return v.bool != nil
        case .choice: return s.coerce(.text(v.text ?? "")) != nil || v.double.flatMap { s.coerce(.number($0)) } != nil
        case .point: return v.text != nil || v.array != nil || v.object != nil
        default: return true
        }
    }

    // MARK: Colors

    private static let places: [String: Int] = [
        "1": 0, "first": 0, "start": 0, "from": 0, "begin": 0, "primary": 0, "main": 0, "top": 0, "left": 0, "inner": 0, "one": 0, "a": 0,
        "2": 1, "second": 1, "end": 1, "to": 1, "stop": 1, "secondary": 1, "bottom": 1, "right": 1, "outer": 1, "accent": 1, "two": 1, "b": 1, "3": 2, "third": 2, "three": 2, "4": 3, "fourth": 3, "four": 3, "5": 4, "fifth": 4,
    ]
    /// What a color is for: words, and the names it can have here.
    private static let uses: [(words: Set<String>, ids: [String])] = [
        (["shadow", "shadows", "dark", "darks", "low", "blacks"], ["shadows", "dark", "low", "ink"]), (["highlight", "highlights", "light", "lights", "bright", "high", "whites"], ["highlights", "light", "bright", "high", "paper"]),
        (["text", "foreground", "fg", "letters", "font"], ["ink", "color"]), (["line", "lines", "stroke", "outline", "border", "edge"], ["line", "lines", "ink", "color", "edge"]), (["glow"], ["glow", "tint", "color"]),
    ]
    private static let grounds: Set<String> = ["background", "bg", "back", "behind", "backdrop", "paper", "ground", "floor"]

    /// Which of its colors is meant: "start_color", "background", "shadow_color", or just "color".
    private static func color(_ words: [String], _ d: EffectDef, _ taken: Set<String>) -> ParamSpec? {
        let all = d.params.filter { $0.kind == .color }, words = words.filter { !["color", "colour", "colored"].contains($0) }
        for w in words { if let s = all.first(where: { Easing.key($0.id) == w || Easing.key($0.id) == w + "color" }) { return s } }
        if words.contains(where: grounds.contains) { return all.first { grounds.contains($0.id) } }
        if let u = uses.first(where: { !$0.words.isDisjoint(with: words) }), let s = u.ids.lazy.compactMap({ id in all.first { $0.id == id } }).first { return s }
        if let i = words.compactMap({ places[$0] }).first { return all.indices.contains(i) ? all[i] : nil }
        let free = all.filter { !taken.contains($0.id) }
        return free.first { !grounds.contains($0.id) } ?? free.first
    }

    /// The setting for how many of its colors are used.
    private static func many(_ d: EffectDef) -> ParamSpec? { d.params.first { $0.id == "count" && Easing.key($0.name).contains("color") } }

    /// Two colors are a blend of two, though a third one would come after them without being asked.
    static func counted(_ set: [String], _ d: EffectDef) -> (spec: ParamSpec, value: Value)? {
        let colors = d.params.filter { $0.kind == .color }.map(\.id)
        guard let s = many(d), !set.contains(s.id), let last = colors.lastIndex(where: set.contains), last > 0, let v = s.coerce(.text(String(last + 1))) else { return nil }
        return (s, v)
    }

    // MARK: Values

    /// What was asked for, in the effect's own terms: its real names first, then what other tools call them. Names that mean nothing here are told.
    static func read(_ given: [String: JSON], _ d: EffectDef, about: String? = nil, note: (String) -> Void) -> [Found] {
        var given = given.mapValues(Call.unpacked).filter { Missing.says($1, $0) }, out: [Found] = []
        spread(&given, d, note: note)
        let own = Set(given.keys.filter { Finder.pick($0, d.allParams) != nil })
        // ("size" next to "radius" must not overwrite it.)
        var taken = Set(own.compactMap { Finder.pick($0, d.allParams)?.id })
        for n in own.sorted() + given.keys.filter({ !own.contains($0) }).sorted() {
            guard let v = given[n], let f = Finder.setting(n, v, d, about: about, taken: own.contains(n) ? [] : taken, note: note) else { note(unknown(n, d)); continue }
            taken.insert(f.spec.id)
            out.append(f)
        }
        return out
    }

    /// None of these is a setting of it.
    static func unknown(_ names: [String], _ d: EffectDef) -> String {
        let all = d.allParams.map(\.id), like = names.count == 1 ? Words.meant(names[0], all) : ""
        return all.isEmpty ? "“\(d.name)” has no settings." : "“\(d.name)” has no setting \(Read.list(names.map { "“\($0)”" }, "or")).\(like) It has: \(all.joined(separator: ", "))."
    }

    private static func unknown(_ n: String, _ d: EffectDef) -> String {
        d.allParams.isEmpty ? "“\(d.name)” has no settings, so “\(n)” was ignored."
            : "“\(d.name)” has no setting “\(n)”, so it was ignored.\(Words.meant(n, d.allParams.map(\.id))) It has: \(d.allParams.map(\.id).joined(separator: ", "))."
    }

    /// Takes apart what is one thing elsewhere: a list of colors, and how far to the side and down a shadow falls.
    private static func spread(_ given: inout [String: JSON], _ d: EffectDef, note: (String) -> Void) {
        let colors = d.params.filter { $0.kind == .color }
        if !colors.isEmpty, let k = given.keys.first(where: { ["colors", "colours", "palette", "gradient", "stops", "colorstops", "gradientcolors"].contains(Easing.key($0)) }), let (list, angle) = blend(given[k]) {
            if isRound(given.removeValue(forKey: k)), let s = d.param("shape"), given[s.id] == nil, let v = s.coerce(.text("radial")) { given[s.id] = v.json }
            for (s, c) in zip(colors, list) where given[s.id] == nil { given[s.id] = c }
            if let angle, let turn = d.param("angle"), turn.kind == .angle, given[turn.id] == nil { given[turn.id] = .number(angle) }
            if list.count > colors.count { note("“\(d.name)” has \(Read.count(colors.count, "color")): \(colors.map(\.id).joined(separator: ", ")). The others were left out.") }
        }
        func number(_ names: Set<String>) -> (key: String, value: Double)? { given.lazy.compactMap { k, v in names.contains(Easing.key(k)) ? Read.number(v).map { (k, $0.value) } : nil }.first }
        if let spot = Finder.place(d) {
            // "x" and "y" are the place it has.
            if given[spot.id] == nil, let x = given.keys.first(where: { Easing.key($0) == "x" }), let y = given.keys.first(where: { Easing.key($0) == "y" }), let a = given.removeValue(forKey: x), let b = given.removeValue(forKey: y) { given[spot.id] = .array([a, b]) }
        } else if let far = d.param("distance"), far.unit == .px, let turn = d.param("angle"), d.param("x") == nil {
            for k in given.keys where ["offset", "displacement", "position"].contains(Easing.key(k)) { if let n = given[k].flatMap(Read.numbers), n.count == 2 { given[k] = nil; given["x"] = .number(n[0].value); given["y"] = .number(n[1].value) } }
            let x = number(["x", "dx", "offsetx", "xoffset", "shadowx", "shadowoffsetx", "shadowxoffset"]), y = number(["y", "dy", "offsety", "yoffset", "shadowy", "shadowoffsety", "shadowyoffset"])
            guard x != nil || y != nil else { return }
            for k in [x?.key, y?.key].compactMap({ $0 }) { given[k] = nil }
            let v = Vec2(x?.value ?? 0, y?.value ?? 0), long = (v.x * v.x + v.y * v.y).squareRoot()
            if given[far.id] == nil { given[far.id] = .number(long.tidy) }
            if long > 0, given[turn.id] == nil, let a = Way.degrees(atan2(v.y, v.x) * 180 / .pi, turn) { given[turn.id] = .number(a) }
        }
    }

    /// A blend of colors as other tools write it: ["blue", "#FF8800"], "blue to orange", [{"color": "blue", "position": 0}, …],
    /// {"from": "blue", "to": "orange", "angle": 90}, or as web pages do it, "linear-gradient(to right, blue, orange)". The angle counts as it does
    /// here: 0 runs left to right, 90 top to bottom.
    static func blend(_ j: JSON?) -> (colors: [JSON], angle: Double?)? {
        guard let j = j.map(Call.unpacked) else { return nil }
        /// "to right", "vertical", "from the top"
        func turn(_ s: String) -> Double? {
            guard let w = Way.read(s) else { return nil }
            guard let v = w.side else { return w.level.map { $0 ? 0 : 90 } }
            return atan2(w.lead == .from ? -v.y : v.y, w.lead == .from ? -v.x : v.x) * 180 / .pi
        }
        if let o = j.object {
            func field(_ names: Set<String>) -> JSON? { o.first { names.contains(Easing.key($0.key)) }?.value }
            let angle = field(["angle", "direction", "rotation", "orientation"]).flatMap { Read.number($0)?.value ?? turn($0.text ?? "") }
            if let l = blend(field(["colors", "colours", "stops", "colorstops", "palette"])) { return (l.colors, angle ?? l.angle) }
            // {"color1": …, "color2": …, "color3": …}
            if case let l = (1...6).compactMap({ field(["color\($0)", "colour\($0)"]) }), l.count > 2, l.allSatisfy(isColor) { return (l, angle) }
            guard let a = field(["from", "start", "first", "color1", "startcolor", "fromcolor"]), let b = field(["to", "end", "second", "color2", "endcolor", "tocolor"]), isColor(a), isColor(b) else { return nil }
            return ([a, b], angle)
        }
        /// "blue 40%" is blue.
        func bare(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"(\s+[\d.]+(%|px)?)+$"#, with: "", options: .regularExpression) }
        var list: [JSON] = [], angle: Double?
        if let a = j.array {
            // {"color": "blue", "position": 0}, ["blue", 0], "blue 0%"
            list = a.map { x in x.object?["color"] ?? x.array.flatMap { $0.count == 2 && isColor($0[0]) ? $0[0] : nil } ?? (isColor(x) ? x : x.text.map { .string(bare($0)) } ?? x) }
        } else if var s = j.text?.trimmingCharacters(in: .whitespaces) {
            let web = s.range(of: #"^[a-z-]*gradient\("#, options: [.regularExpression, .caseInsensitive])
            if let web, s.hasSuffix(")") { s = String(s[web.upperBound...].dropLast()) } else if s.lowercased().hasPrefix("from ") { s = String(s.dropFirst(5)) }
            var parts = [""], deep = 0
            for c in s {
                deep += c == "(" ? 1 : c == ")" ? -1 : 0
                if deep == 0, ",;>→".contains(c) { parts.append("") } else { parts[parts.count - 1].append(c) }
            }
            if parts.count == 1, web == nil { parts = s.components(separatedBy: " to ") }
            parts = parts.map(bare)
            if web != nil, let first = parts.first?.lowercased(), !isColor(.string(first)) {
                let unit = [("deg", 1), ("grad", 0.9), ("rad", 180 / .pi), ("turn", 360)].first { first.hasSuffix($0.0) }
                angle = unit.map { u in Double(first.dropLast(u.0.count)).map { $0 * u.1 - 90 } } ?? turn(first)
                parts.removeFirst()
            } else if web != nil { angle = 90 }
            list = parts.map { .string($0) }
        }
        return list.count > 1 && list.allSatisfy(isColor) ? (list, angle) : nil
    }

    /// "radial-gradient(…)", {"type": "radial", …}: from the middle outwards.
    static func isRound(_ j: JSON?) -> Bool { j.map(Call.unpacked).map { $0.text ?? $0.field("type", "shape", "style")?.text ?? "" }?.lowercased().contains("radial") ?? false }

    private static let bright: Set<String> = ["brightness", "lightness", "luminance", "gain", "light"]

    /// Numbers as other tools count them: half an effect, 1.2 times the contrast, brightness from -100 to 100.
    static func value(_ v: JSON, _ s: ParamSpec, as name: String, note: (String) -> Void) -> JSON {
        guard s.kind == .number || s.kind == .angle else { return v }
        let words = Set(parts(name) + [Easing.key(name)])
        // A low amount of the effect “contrast” is a little more contrast. Low contrast itself is less.
        if s.def.number == 0, s.range?.lowerBound ?? -1 < 0, let w = v.text, let part = Read.degrees[Easing.key(w)]?.part, part < 0.4, !words.isDisjoint(with: ["amount", "strength", "intensity", "power", "effect"]), let top = (s.slider ?? s.range)?.upperBound {
            note("“\(name)” counts from 0, where nothing changes: “\(w)” was read as \((top * part).short)\(s.unit.rawValue).")
            return .number(top * part)
        }
        // (More of it is counted in the same measure.)
        if s.id == "exposure", let more = step(v), let n = Read.number(value(.string(more.by), s, as: name, note: note)) { return .string("\(more.sign)\(n.value.short)") }
        guard let n = Read.number(v), n.value != 0 else { return v }
        if case .bool = v { return v }
        let a = abs(n.value), percent = n.unit == "%", isMore = v.text?.hasPrefix("+") ?? false
        func told(_ x: Double, _ why: String, _ more: String = "") -> JSON {
            let r = (x * 100).rounded() / 100
            note("“\(name)” \(why): \(v.text ?? "") was read as \(r.short)\(s.unit.rawValue)\(more).")
            return .number(r)
        }
        if s.id == "exposure" {
            // Nobody means 20 stops. 1.2 is 1.2 times as bright, and 0.2 a part of what is possible.
            let stops: Double
            if percent ? a <= 100 : a > 3 { stops = n.value / 50 } else if percent { stops = log2(max(0.01, n.value / 100)) } else if words.isDisjoint(with: bright) { return v } else { stops = n.value >= 1 ? log2(n.value) : n.value * 2 }
            // (“+20%” is so much more than there is.)
            let up = isMore && a > 3, x = told(s.range.map { stops.clamped($0.lowerBound, $0.upperBound) } ?? stops, "is in stops", "\(up ? " more" : ""), where 1 is twice as bright")
            return up ? .string("+=\((x.double ?? 0).short)") : x
        }
        // Contrast and the like are 0 as long as nothing changes, and 1 in most code. ("+2" is two more.)
        if s.unit == .percent, s.def.number == 0, !isMore, let r = s.range, r.lowerBound < 0, n.unit == "x" || n.unit.isEmpty && n.value > 1 && n.value <= 3 { return told((n.value - 1) * 100, "counts from 0, where nothing changes") }
        // 1.5 of something in percent is half as much again, where that much is possible: 1.5% of it can't be seen.
        if s.unit == .percent, n.unit.isEmpty, n.value > 1, n.value < 3, n.value != n.value.rounded(), let top = s.range?.upperBound, top >= n.value * 100 { return told(n.value * 100, "is in percent") }
        // A part of a setting in pixels or degrees is a part of what is usual there. So is a strength of 40 where 3 seconds are the most.
        let some = !words.isDisjoint(with: much), over = [.times, .seconds].contains(s.unit) && a <= 100 && a > s.range?.upperBound ?? .infinity
        let share = percent || some && n.unit.isEmpty && over ? n.value / 100 : n.unit.isEmpty && a <= 1 && some ? n.value : nil
        guard let share, [.px, .degrees, .times, .seconds].contains(s.unit), some || !["size", "width", "reach", "x", "y"].contains(s.id), let top = (s.slider ?? s.range)?.upperBound, top < 10_000 else { return v }
        return told(share * top, "goes to about \(top.short) \(s.unit.rawValue) here")
    }

    // MARK: What a setting counts on

    /// The color of an outline that isn't there shows nothing: what a setting needs to be seen is turned on with it, unless something else was said.
    /// Gives the settings that were changed for that.
    static func wake(_ params: inout [String: Prop], for set: [String], _ d: EffectDef, note: (String) -> Void) -> [(spec: ParamSpec, value: Value)] {
        var out: [(spec: ParamSpec, value: Value)] = []
        for id in set {
            var next = d.param(id)?.condition
            for _ in 0..<4 {
                guard let c = next, let s = d.param(c.param) else { break }
                next = s.condition
                let now = params[s.id]
                if now?.isAnimated ?? false || c.holds(now?.value ?? s.def) { continue }
                guard !set.contains(s.id), let v = least(s, c) else { note("“\(id)” only shows with \(c.words), so nothing can be seen of it yet."); break }
                params[s.id] = Prop(v)
                out.append((s, v))
            }
        }
        return out
    }

    /// What makes a condition true: the first choice, or enough of a number to be seen.
    private static func least(_ s: ParamSpec, _ c: ParamSpec.Condition) -> Value? {
        guard let over = c.over else { return c.values.first.flatMap { s.coerce(.text($0)) } }
        if s.integer { return s.coerce(.number(over.rounded(.down) + 1)) }
        guard let top = (s.slider ?? s.range)?.upperBound, top > over else { return nil }
        let some = over + (top - over) * 0.3
        return s.coerce(.number(top > 10 ? some.rounded() : (some * 10).rounded() / 10))
    }
}
