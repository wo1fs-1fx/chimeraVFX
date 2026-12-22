import CoreText
import Foundation
import VFXCore

/// Reads what people and small models write: numbers with units, words for places, values for properties.
/// What had to be understood in another way than it was written goes to `note`, so it is never a surprise.
enum Read {
    /// "120", "120%", "1.5x", "12 px", "-90°": the number, and its unit in small letters.
    static func number(_ j: JSON) -> (value: Double, unit: String)? {
        switch j {
        case .number(let d): return d.isFinite ? (d, "") : nil
        case .bool(let b): return (b ? 1 : 0, "")
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespaces).lowercased()
            let head = t.prefix { $0.isASCII && ($0.isNumber || ".-+".contains($0)) }
            if head.count == t.count || t.contains("e"), let d = Double(t), d.isFinite { return (d, "") }
            let unit = t.dropFirst(head.count).trimmingCharacters(in: .whitespaces)
            guard let d = Double(head), unit.allSatisfy({ $0.isLetter || "%°×".contains($0) }) else { return nil }
            return (d, ["×": "x", "times": "x", "percent": "%", "pct": "%", "deg": "°", "degrees": "°", "pixels": "px", "pt": "px"][unit] ?? unit)
        default: return nil
        }
    }

    /// All numbers of "120, -40", "[120, -40]", "1920x1080", [120, -40] or {"x": 120, "y": -40}, each with its unit.
    static func numbers(_ j: JSON) -> [(value: Double, unit: String)]? {
        switch j {
        case .array(let a):
            let n = a.compactMap(number)
            return n.count == a.count && !n.isEmpty ? n : nil
        case .object:
            guard let x = j.first("x", "width", "w").flatMap(number), let y = j.first("y", "height", "h").flatMap(number) else { return nil }
            return [x, y]
        case .string(let s):
            var t = s.lowercased()
            for w in ["x:", "y:", "x=", "y="] { t = t.replacingOccurrences(of: w, with: " ") }
            let sized = t.split(separator: "x").count == 2 && !t.contains(",") ? t.replacingOccurrences(of: "x", with: " ") : t
            let parts = sized.split(whereSeparator: { ",;×()[]{} ".contains($0) }).map(String.init)
            // "50 %, 20 %": a unit on its own belongs to the number before it.
            var list: [String] = []
            for p in parts { if number(.string(p)) == nil, !list.isEmpty { list[list.count - 1] += p } else { list.append(p) } }
            let n = list.compactMap { number(.string($0)) }
            return n.count == list.count && !n.isEmpty ? n : nil
        default: return number(j).map { [$0] }
        }
    }

    /// What was given, for messages: “beech”.
    static func quoted(_ j: JSON) -> String {
        let s = j.text ?? j.string()
        return "“\(s.count > 60 ? String(s.prefix(57)) + "…" : s)”"
    }

    /// "a, b or c"
    static func list(_ items: [String], _ last: String = "and") -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " \(last) " + items[items.count - 1]
    }

    /// Notes that say the same about several clips, as one: "c3 “beach” and c5 “walk” have another shape than the frame…".
    static func joined(_ notes: [String]) -> [String] {
        guard notes.count > 1, let one = try? NSRegularExpression(pattern: #"\b[ce]\d+\b( “[^”]*”)?( \(\d+×\d+\))?"#) else { return notes }
        var groups: [(form: String, names: [String])] = []
        for n in notes {
            let all = NSRange(n.startIndex..., in: n)
            guard let r = one.firstMatch(in: n, range: all).flatMap({ Range($0.range, in: n) }) else { groups.append((n, [])); continue }
            let name = String(n[r]), form = n.replacingOccurrences(of: name, with: "\u{1}")
            if let i = groups.firstIndex(where: { $0.form == form }) { groups[i].names.append(name) } else { groups.append((form, [name])) }
        }
        return groups.map { g in
            guard g.names.count > 1 else { return g.names.first.map { g.form.replacingOccurrences(of: "\u{1}", with: $0) } ?? g.form }
            let who = g.names.count > 9 ? g.names.prefix(8).joined(separator: ", ") + " and \(g.names.count - 8) more" : list(g.names)
            // "is a text clip" → "are text clips"
            var s = g.form.replacingOccurrences(of: "\u{1} is an? (\\w+) clip", with: "\u{1} are $1 clips", options: .regularExpression)
            if s != g.form { s = s.replacingOccurrences(of: " and has ", with: " and have ") }
            for (a, b) in [("has", "have"), ("is", "are"), ("was", "were"), ("lies", "lie"), ("runs", "run"), ("goes", "go"), ("shows", "show"), ("had", "had")] { s = s.replacingOccurrences(of: "\u{1} \(a) ", with: "\u{1} \(b) ") }
            // Named once; an example command further on takes the first of them.
            if let r = s.range(of: "\u{1}") { s = s.replacingCharacters(in: r, with: who) }
            return s.replacingOccurrences(of: "\u{1}", with: g.names[0].prefix { $0 != " " }.description)
        }
    }

    /// "1 clip", "3 clips"
    static func count(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : what.hasSuffix("s") || what.hasSuffix("h") ? "es" : "s")" }

    // MARK: Values of settings

    /// Where a value is going to be used, for the ones that depend on it.
    struct Scene {
        /// The frame, in composition pixels.
        var frame: Vec2
        /// The clip's picture as it is shown, for places like "top right".
        var size: Vec2 = .zero
        var rate = FrameRate(30)
        /// The clip's length.
        var length = 0.0
        /// The media item a word stands for.
        var media: ((String) throws -> ID)?
    }

    /// Settings where 1 can only mean all of it.
    private static let wholes: Set<String> = ["opacity", "volume", "mix", "reveal", "conceal", "trimEnd", "strength"]

    /// A value for a setting. `old` is what it was, for "+=10".
    static func value(_ j: JSON, _ s: ParamSpec, old: Value, name: String? = nil, _ scene: Scene, note: (String) -> Void) throws -> Value {
        let name = name ?? s.id
        if let r = try relative(j, s, old: old, name: name, scene, note: note) { return r }
        func fail(_ want: String) -> CommandError { CommandError("“\(name)” \(want), not \(quoted(j)).") }
        switch s.kind {
        case .number, .angle:
            if s.id == "weight", let w = weight(j) { return .number(w) }
            if s.unit == .seconds {
                guard let t = TimeText.read(j, rate: scene.rate, length: scene.length) else { throw fail("is a time in seconds, like 0.5 or \"0:02.5\"") }
                return limited(t, s, name, note: note)
            }
            guard let n = number(j) else { throw fail("is a number\(bounds(s).map { " \($0)" } ?? "")") }
            return limited(scaled(n, s, name, scene, note: note), s, name, note: note)
        case .point:
            return try point(j, s, name, scene, note: note)
        case .color:
            if let c = color(j) { return .color(c) }
            throw fail("is a color: a name like red, gold, teal or hot pink, or #RRGGBB")
        case .toggle:
            if let b = j.bool { return .bool(b) }
            throw fail("is on or off: use true or false")
        case .choice:
            if let v = j.text.flatMap({ s.coerce(.text($0)) }) ?? j.double.flatMap({ s.coerce(.number($0)) }) { return v }
            let near = Slug.nearest(j.text ?? "", in: s.options.map(\.id))
            throw CommandError("“\(name)” can be \(list(s.options.map(\.id), "or")), not \(quoted(j)).\(near.map { " Did you mean “\($0)”?" } ?? "")")
        case .text:
            guard let t = j.text ?? j.array?.compactMap(\.text).joined(separator: "\n") else { throw fail("is text") }
            // Shells and some models send the two characters \ and n for a new line.
            return .text(t.replacingOccurrences(of: "\\n", with: "\n"))
        case .font:
            guard let t = j.text else { throw fail("is the name of a font") }
            return .text(font(t, note: note))
        case .lut:
            guard let t = j.text else { throw fail("is the path of a .cube file") }
            let p = (t as NSString).expandingTildeInPath
            guard t.isEmpty || FileManager.default.fileExists(atPath: p) else { throw CommandError("There is no file at \(p). “\(name)” needs the full path of a .cube file.") }
            return .text(p)
        case .media:
            guard let t = j.text else { throw fail("is a media item: its id or name") }
            return .text(t.isEmpty ? "" : try scene.media?(t) ?? t)
        case .look:
            return .text(j.text ?? j.string())
        case .curve:
            if let v = try? Call.unpacked(j).decode(Value.self), let c = s.coerce(v), case .curve(let p) = c, p.count > 1 { return c }
            throw fail("is a list of points from [0, 0] to [1, 1], like [[0, 0], [0.5, 0.6], [1, 1]]")
        case .outline:
            let u = Call.unpacked(j)
            if let o = try? u.decode(Outline.self), !o.points.isEmpty { return .outline(o) }
            if let p = try? u.decode([PathPoint].self), !p.isEmpty { return .outline(Outline(p)) }
            throw fail("is a list of points in percent, like [[0, 0], [100, 0], [50, 100]]")
        }
    }

    /// "+=10", "-=5%", "*=1.5"
    private static func relative(_ j: JSON, _ s: ParamSpec, old: Value, name: String, _ scene: Scene, note: (String) -> Void) throws -> Value? {
        guard let t = j.text?.trimmingCharacters(in: .whitespaces), let sign = ["+=", "-=", "*=", "/="].first(where: { t.hasPrefix($0) }), let was = old.components, s.kind != .color else { return nil }
        guard let by = numbers(.string(String(t.dropFirst(2)))) else { throw CommandError("“\(name)”: after \(sign) comes a number, not \(quoted(j)).") }
        let now = was.enumerated().map { i, v -> Double in
            let d = by[min(i, by.count - 1)].value
            switch sign {
            case "+=": return v + d
            case "-=": return v - d
            case "*=": return v * d
            default: return d == 0 ? v : v / d
            }
        }
        let v = old.with(components: now)
        return s.coerce(v) ?? v
    }

    /// A number in the unit of its setting.
    private static func scaled(_ n: (value: Double, unit: String), _ s: ParamSpec, _ name: String, _ scene: Scene, note: (String) -> Void) -> Double {
        let v = n.value, a = abs(v)
        if n.unit == "x", s.unit == .percent { return v * 100 }
        if n.unit == "%", s.unit == .px { return v / 100 * min(scene.frame.x, scene.frame.y) }
        guard n.unit.isEmpty, s.unit == .percent, a > 0, (s.range?.upperBound ?? 100) >= 50 else { return v }
        // Percent sent as a fraction, as in CSS and most code.
        let isFraction = s.isLinked ? a <= 5 : a < 1 || (a == 1 && wholes.contains(s.id))
        guard isFraction else { return v }
        note("“\(name)” is in percent: \(v.short) was read as \((v * 100).short)%. For \(v.short)% write \"\(v.short)%\".")
        return v * 100
    }

    private static func limited(_ d: Double, _ s: ParamSpec, _ name: String, note: (String) -> Void) -> Value {
        guard case .number(let v)? = s.coerce(.number(d)) else { return .number(d) }
        if abs(v - d) > 1e-6 {
            if s.integer, abs(v - d) < 1 { note("“\(name)” is a whole number: \(d.short) became \(v.short).") }
            else if let b = bounds(s) { note("“\(name)” goes \(b), so \(d.short) became \(v.short).") }
        }
        return .number(v)
    }

    /// "from 0 to 100 %"
    static func bounds(_ s: ParamSpec) -> String? {
        s.range.map { "from \($0.lowerBound.short) to \($0.upperBound.short)\(s.unit == .none ? "" : (s.unit == .percent || s.unit == .degrees ? s.unit.rawValue : " " + s.unit.rawValue))" }
    }

    private static func point(_ j: JSON, _ s: ParamSpec, _ name: String, _ scene: Scene, note: (String) -> Void) throws -> Value {
        if let t = j.text, let spot = ParamSpec.namedSpot(t) {
            if s.isPosition { return .point(place(spot, scene)) }
            if s.unit == .percent, !s.isLinked { return .point(spot) }
        }
        guard let n = numbers(j), n.count <= 2 else {
            throw CommandError("“\(name)” is two numbers, like \"\(s.describe(s.def).filter { !"%px°".contains($0) }.trimmingCharacters(in: .whitespaces))\"\(s.isPosition ? " (pixels from the middle of the frame) or a place like \"top right\"" : ""), not \(quoted(j)).")
        }
        if s.isPosition {
            guard n.count == 2 else { throw CommandError("“\(name)” needs two numbers: x and y in pixels from the middle of the frame. For one of them use “x” or “y”.") }
            let frame = [scene.frame.x, scene.frame.y]
            // Percent count from the top left corner, as people measure a picture.
            let v = n.enumerated().map { i, e in e.unit == "%" ? (e.value / 100 - 0.5) * frame[i] : e.value }
            if n.allSatisfy({ $0.unit != "%" }), v[0] >= frame[0] / 2 - 1, v[1] >= frame[1] / 2 - 1, v[0] <= frame[0], v[1] <= frame[1] {
                note("“\(name)” counts from the middle of the frame, so \(v[0].short), \(v[1].short) is at its bottom right corner. The middle is 0, 0 (or \"center\").")
            }
            return .point(Vec2(v[0], v[1]))
        }
        let v = n.map { scaled($0, s, name, scene, note: note) }
        let p = v.count == 2 ? Vec2(v[0], v[1]) : Vec2(v[0], v[0])
        guard case .point(let q)? = s.coerce(.point(p)) else { return .point(p) }
        if (q - p).length > 1e-6, let b = bounds(s) { note("“\(name)” goes \(b), so \(p.x.short), \(p.y.short) became \(q.x.short), \(q.y.short).") }
        return .point(q)
    }

    /// Where the middle of a picture goes so that it sits at a side or corner, inside the margins that players and phone apps leave free.
    static func place(_ spot: Vec2, _ s: Scene) -> Vec2 {
        let tall = s.frame.y > s.frame.x * 1.3
        let side = s.frame.x * 0.06, top = s.frame.y * (tall ? 0.1 : 0.08), bottom = s.frame.y * (tall ? 0.17 : 0.09)
        func along(_ k: Double, _ frame: Double, _ size: Double, _ a: Double, _ b: Double) -> Double {
            let lo = -frame / 2 + a + size / 2, hi = frame / 2 - b - size / 2
            guard lo < hi else { return 0 }
            return k == 50 ? 0 : (k < 50 ? lo : hi)
        }
        return Vec2(along(spot.x, s.frame.x, s.size.x, side, side).rounded(), along(spot.y, s.frame.y, s.size.y, top, bottom).rounded())
    }

    /// A color from its name, "#F80", "rgb(…)", [255, 136, 0] or {"r": …, "g": …, "b": …}.
    static func color(_ j: JSON) -> RGBA? {
        if let s = j.text { return RGBA(s) ?? RGBA(s.replacingOccurrences(of: "-", with: "")) }
        guard let n = j.array?.compactMap(\.double) ?? (j.object != nil ? [j.first("r", "red"), j.first("g", "green"), j.first("b", "blue"), j.first("a", "alpha")].compactMap { $0?.double } : nil), n.count >= 3 else { return nil }
        let k = n.prefix(3).allSatisfy { $0 <= 1 } ? 1.0 : 255.0
        return RGBA((n[0] / k).clamped(0, 1), (n[1] / k).clamped(0, 1), (n[2] / k).clamped(0, 1), n.count > 3 ? (n[3] > 1 ? n[3] / 255 : n[3]) : 1)
    }

    private static func weight(_ j: JSON) -> Double? {
        if case .bool(let b) = j { return b ? 700 : 400 }
        return ["thin": 100, "hairline": 100, "extralight": 200, "ultralight": 200, "light": 300, "regular": 400, "normal": 400, "book": 400, "medium": 500, "semibold": 600, "demibold": 600, "bold": 700,
                "true": 700, "false": 400, "yes": 700, "no": 400, "on": 700, "off": 400, "extrabold": 800, "heavy": 800, "ultrabold": 800, "black": 900][Easing.key(j.text ?? "")]
    }

    private static let families: [String] = (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).filter { !$0.hasPrefix(".") }

    /// The font family as it is called on this computer.
    static func font(_ s: String, note: (String) -> Void) -> String {
        let k = Easing.key(s)
        if k == "archivo" || k.isEmpty { return "Archivo" }
        if let f = families.first(where: { Easing.key($0) == k }) { return f }
        // "Helvetica Bold", "Futura-Medium": a family with a style behind it.
        if let f = families.filter({ k.hasPrefix(Easing.key($0)) }).max(by: { $0.count < $1.count }) {
            note("The font “\(s)” was read as the family “\(f)”; use “weight” and “italic” for its style.")
            return f
        }
        let near = Slug.nearest(s, in: families)
        note("The font “\(s)” isn't on this Mac, so another one will be drawn.\(near.map { " There is “\($0)”." } ?? "") Archivo is always there.")
        return s
    }
}
