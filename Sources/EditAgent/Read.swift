import CoreText
import EditCore
import EditRender
import Foundation

extension JSON {
    /// The first of several fields that is there, however it is written: "start", "startTime", "start_ms".
    func field(_ names: String...) -> JSON? {
        guard let o = object else { return nil }
        for n in names { if let v = o.first(where: { Easing.key($0.key) == Easing.key(n) && $0.value != .null })?.value { return v } }
        for (k, v) in o.sorted(by: { $0.key < $1.key }) { if let u = Call.unit(k, v), names.contains(where: { Easing.key($0) == Easing.key(u.name) }) { return u.value } }
        return nil
    }
}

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

    /// A list, also one that is written as text: "2, 4.5, end of c3".
    static func several(_ j: JSON) -> [JSON] {
        let u = Call.unpacked(j)
        return u.array ?? u.text?.split(whereSeparator: { ",;".contains($0) }).map { .string($0.trimmingCharacters(in: .whitespaces)) } ?? [u]
    }

    /// "a, b or c"
    static func list(_ items: [String], _ last: String = "and") -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " \(last) " + items[items.count - 1]
    }

    /// Notes that say the same about several clips, as one: "c3 “beach” and c5 “walk” have another shape than the frame…".
    static func joined(_ notes: [String]) -> [String] {
        guard notes.count > 1, let one = try? NSRegularExpression(pattern: #"\b[ce]\d+\b( “[^”]*”)?( \(\d+×\d+\))?"#) else { return notes }
        var groups: [(form: String, names: [String], first: String)] = []
        for n in notes {
            let all = NSRange(n.startIndex..., in: n)
            guard let r = one.firstMatch(in: n, range: all).flatMap({ Range($0.range, in: n) }) else { groups.append((n, [], n)); continue }
            // Also in the commands further on, where it is only the id.
            let name = String(n[r]), form = n.replacingOccurrences(of: name, with: "\u{1}").replacingOccurrences(of: "\\b\(name.prefix { $0 != " " })\\b", with: "\u{1}", options: .regularExpression)
            if let i = groups.firstIndex(where: { $0.form == form }) { groups[i].names.append(name) } else { groups.append((form, [name], n)) }
        }
        return groups.map { g in
            guard g.names.count > 1 else { return g.first }
            let who = g.names.count > 9 ? g.names.prefix(8).joined(separator: ", ") + " and \(g.names.count - 8) more" : list(g.names)
            // "is a text clip" → "are text clips"
            var s = g.form.replacingOccurrences(of: "\u{1} is an? (\\w+) clip", with: "\u{1} are $1 clips", options: .regularExpression)
            if s != g.form { s = s.replacingOccurrences(of: " and has ", with: " and have ") }
            for (a, b) in [("has", "have"), ("is", "are"), ("was", "were"), ("lies", "lie"), ("runs", "run"), ("goes", "go"), ("shows", "show"), ("appears", "appear"), ("had", "had"), ("also arrives", "also arrive"), ("fades", "fade"), ("fills", "fill"), ("stands", "stand"), ("stays", "stay")] { s = s.replacingOccurrences(of: "\u{1} \(a) ", with: "\u{1} \(b) ") }
            s = s.replacingOccurrences(of: ". Give it another", with: ". Give them another").replacingOccurrences(of: ". Change its ", with: ". Change their ").replacingOccurrences(of: "\u{1} arrives, in its first", with: "\u{1} arrive, in their first").replacingOccurrences(of: ", in its first ", with: g.form.hasPrefix("\u{1} also arrives") ? ", in their first " : ", in its first ")
            // Named once; a command further on takes all of them, or the first where it works on one clip.
            if let r = s.range(of: "\u{1}") { s = s.replacingCharacters(in: r, with: who) }
            let ids = g.names.map { String($0.prefix { $0 != " " }) }
            for op in ["set", "fit_media", "clear_animation"] { s = s.replacingOccurrences(of: "\(op) {\"clip\": \"\u{1}\"", with: "\(op) {\"clip\": \"\(ids.joined(separator: ", "))\"") }
            return s.replacingOccurrences(of: "\u{1}", with: ids[0])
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
        /// Where the middle of what can be seen of it is, from the clip's own middle.
        var off = Vec2.zero
        /// Its picture at 100 %.
        var own = Vec2.zero
        var rate = FrameRate(30)
        /// The clip's length.
        var length = 0.0
        /// The media item a word stands for.
        var media: ((String) throws -> ID)?
    }

    /// Settings where 1 can only mean all of it.
    private static let wholes: Set<String> = ["opacity", "volume", "mix", "reveal", "conceal", "trimEnd", "strength"]

    /// A value for a setting. `old` is what it was, for "+=10".
    /// What the words themselves are called when a line comes as an object.
    static let wording: Set<String> = ["text", "content", "value", "string", "words", "line", "label", "caption"]

    /// Words that came as a list or as JSON written into a text: ["Milk", "Eggs"], "[\"Half time\"]", "[{\"text\": \"Glow\"}]".
    /// nil: they are plain text already, like "[applause]" and "[1]", which somebody may want to read just so.
    static func lines(_ j: JSON) -> [String]? {
        let written = j.array == nil
        func line(_ x: JSON) -> String? {
            if let o = x.object { return o.count == 1 && wording.contains(Easing.key(o.first?.key ?? "")) ? o.first?.value.text : nil }
            if written, x.double != nil, case .number = x { return nil }
            return x.text
        }
        let u = Call.unpacked(j)
        guard let a = u.array ?? (u.object != nil ? [u] : nil), !a.isEmpty else { return nil }
        let l = a.compactMap(line)
        return l.count == a.count ? l : nil
    }

    /// Words as they are meant: the two characters \ and n are a new line, and <br> as well. Shells send that, and models that write everything twice.
    static func plain(_ text: String) -> String {
        guard text.contains("\\") || text.contains("<") else { return text }
        var t = untagged(text).replacingOccurrences(of: "\\r\\n", with: "\n").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: #"[ \t]*<br\s*/?>[ \t]*"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        for q in ["\"", "'"] { t = t.replacingOccurrences(of: "\\" + q, with: q) }
        return letters(t)
    }

    /// A text has one look all through, so <b>bold</b> says only what is in it. (Only what comes in pairs is a tag: "a < b" and "<3" are words.)
    static func untagged(_ text: String) -> String {
        var t = text
        for _ in 0..<8 where t.contains("</") {
            let n = t.replacingOccurrences(of: #"(?is)<(b|i|u|s|em|strong|small|big|center|font|span|p|h[1-6]|mark)(\s[^<>]*)?>(.*?)</\1\s*>"#, with: "$3", options: .regularExpression)
            if n == t { break }
            t = n
        }
        return t
    }

    /// M\u00fcnchen is München, in names and paths as well.
    static func letters(_ text: String) -> String {
        var t = text
        while t.contains("\\u"), let r = t.range(of: #"(\\u[0-9a-fA-F]{4})+"#, options: .regularExpression) {
            t.replaceSubrange(r, with: String(decoding: t[r].components(separatedBy: "\\u").compactMap { UInt16($0, radix: 16) }, as: UTF16.self))
        }
        return t
    }
    /// (A text that is JSON itself has its codes read with it.)
    static func letters(_ j: JSON) -> JSON {
        switch j {
        case .string(let s): return s.contains("\\u") && !s.hasPrefix("{") && !s.hasPrefix("[") ? .string(letters(s)) : j
        case .array(let a): return .array(a.map(letters))
        case .object(let o): return .object(o.mapValues(letters))
        default: return j
        }
    }

    /// - Parameter more: "+10" is so much more than now, also where it could be a value. (Not in keyframes, and not for one that is new.)
    static func value(_ j: JSON, _ s: ParamSpec, old: Value, name: String? = nil, _ scene: Scene, more: Bool = false, note: (String) -> Void) throws -> Value {
        let name = name ?? s.id
        if let r = try relative(j, s, old: old, name: name, scene, more: more, note: note) { return r }
        func fail(_ want: String) -> CommandError { CommandError("“\(name)” \(want), not \(quoted(j)).") }
        switch s.kind {
        case .number, .angle:
            if s.id == "weight", let w = weight(j) { return .number(w) }
            func rated(_ v: Double) -> Value {
                note("“\(name)”: \(quoted(j)) was read as \(v.short)\(s.unit == .none ? "" : [.percent, .degrees, .times].contains(s.unit) ? s.unit.rawValue : " " + s.unit.rawValue).")
                return .number(v)
            }
            if s.unit == .seconds {
                guard let t = TimeText.read(j, rate: scene.rate, length: scene.length) else {
                    // (Strong trails are long ones.)
                    if let v = much(j, s, scene) { return rated(v) }
                    throw fail("is a time in seconds, like 0.5 or \"0:02.5\"")
                }
                return limited(t, s, name, note: note)
            }
            // "x": "center", "y": "bottom"
            if s.id == "position", let spot = j.text.flatMap(ParamSpec.namedSpot) { let at = place(spot, scene); return .number(name.hasSuffix(".y") ? at.y : at.x) }
            // "angle": "left", for angles that are a direction.
            let way = Way(side: Vec2(-1, 0)).value(s) != nil
            if way, let d = j.text.flatMap(Way.read)?.value(s)?.double { return .number(d) }
            if !way, let v = much(j, s, scene) { return rated(v) }
            // "noise": true is as much of it as is usual, and not 1 %.
            let isNone = !["scale", "opacity", "speed"].contains(s.id) && ["none", "nothing"].contains(j.text.map(Easing.key) ?? "")
            let on = isNone ? false : j.text.flatMap { Easing.key($0).isEmpty || Double($0) != nil ? nil : j.bool }
            if !way, let on, !on || s.def.number != 0 {
                note("“\(name)” is a number: \(quoted(j)) was read as \(s.describe(on ? s.def : .number(0)))\(on ? ", which is usual" : "").")
                return on ? s.def : limited(0, s, name, note: note)
            }
            if ["temperature", "warmth"].contains(s.id), s.range?.upperBound ?? 0 <= 100, let e = kelvin(name, j, { "\"\(s.id)\": \($0.short)" }) { throw e }
            guard let n = number(j), on == nil else { throw fail(way ? "is a direction: left, right, up, down, or degrees" : "is a number\(bounds(s).map { " \($0)" } ?? "")") }
            // "size": "2x"
            if n.unit == "x", s.unit == .px, case let was = old.number, was != 0 {
                note("“\(name)” is in px: \(quoted(j)) was read as \(n.value.short) times what it was, \((was * n.value).short) px.")
                return limited(was * n.value, s, name, note: note)
            }
            // "noise": "0.5x" is half of what it is now. (Where 100 % is the thing itself, it is a share of that.)
            if n.unit == "x", s.unit == .percent, !["opacity", "scale", "volume", "mix"].contains(s.id), case let was = old.number == 0 ? s.def.number : old.number, was != 0 {
                note("“\(name)”: \(quoted(j)) was read as \(n.value.short) times what it was, \((was * n.value).tidy.short)%.")
                return limited(was * n.value, s, name, note: note)
            }
            // Letters of 120 % are larger than they were. Of a small share only the frame can be meant.
            if n.unit == "%", s.id == "size", s.group == "Text", n.value > 0 {
                let was = old.number == 0 ? s.def.number : old.number, times = n.value >= 40, whole = times ? was : min(scene.frame.x, scene.frame.y), v = (whole * n.value / 10).rounded() / 10
                note("“\(name)” is in px: \(quoted(j)) was read as \(n.value.short)% of \(times ? "" : "the frame's ")\(whole.tidy.short) px, which is \(v.short) px.")
                return limited(v, s, name, note: note)
            }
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
            if let v = option(j, s) ?? j.text.flatMap({ s.coerce(.text($0)) }) ?? j.double.flatMap({ s.coerce(.number($0)) }) ?? j.text.flatMap(Way.read)?.value(s)?.text.map({ .text($0) }) { return v }
            throw CommandError("“\(name)” can be \(list(s.options.map(\.id), "or")), not \(quoted(j)).\(Words.meant(j.text ?? "", s.options.map(\.id)))")
        case .text:
            guard let t = lines(j)?.joined(separator: "\n") ?? j.text else { throw fail("is text") }
            return .text(plain(t))
        case .font:
            guard let t = j.text, t.utf8.count < 400 else { throw fail("is the name of a font") }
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
            return .text(try Effects.look(named: j, note: note).json)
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

    /// "+=10", "-=5%", "*=1.5", and "+20%" or "-10" of what is never below zero, where a sign can only mean more or less than now.
    private static func relative(_ j: JSON, _ s: ParamSpec, old: Value, name: String, _ scene: Scene, more: Bool, note: (String) -> Void) throws -> Value? {
        if let was = old.components, was.count == 2, let two = signed(j) {
            if two[0] == two[1] { return try relative(.string(two[0]), s, old: old, name: name, scene, more: more, note: note) }
            let one = ParamSpec(id: s.id, name: s.name, kind: .number, def: .number(s.def.point.x), range: s.range, unit: s.unit)
            var notes: [String] = [], new: [Double] = []
            for (i, t) in two.enumerated() { if let v = try relative(.string(t), one, old: .number(was[i]), name: name + (i == 0 ? ".x" : ".y"), scene, more: more, note: { notes.append($0) }) { new.append(v.number) } }
            guard new.count == 2 else { return nil }
            notes.forEach(note)
            return old.with(components: new)
        }
        guard let t = j.text?.trimmingCharacters(in: .whitespaces), let was = old.components, s.kind != .color else { return nil }
        if s.id != "position", s.id == "scale" || s.range?.lowerBound ?? -1 >= 0, was.contains(where: { $0 != 0 }), let k = change(isSoft(s) ? t.lowercased().replacingOccurrences(of: "softer", with: "more") : t) {
            let new = old.with(components: was.map { let v = $0 * k; return abs(v) >= 10 ? v.rounded() : (v * 100).rounded() / 100 }), v = s.coerce(new) ?? new
            note(v == old ? "“\(name)” stays at \(Show.value(old, s)): that is the \(k > 1 ? "most" : "least")." : "“\(name)”: \(quoted(j)) was read as \(((k * 100).rounded() / 100).short) times what it was, \(Show.value(old, s)) → \(Show.value(v, s)).")
            return v
        }
        if was.count == 1, let d = step(t, s) {
            let new = old.with(components: [was[0] + d]), v = s.coerce(new) ?? new, unit = s.unit == .none ? "" : (s.unit == .percent ? "" : " ") + s.unit.rawValue
            note("“\(name)”: \(quoted(j)) was read as a change, \(Show.value(old, s)) \(d < 0 ? "-" : "+") \(abs(d).short)\(unit) = \(Show.value(v, s)).")
            return v
        }
        // (From 0 it comes to the same. Stops and decibels are often written with a plus.)
        let up = more && t.hasPrefix("+") && [.percent, .degrees].contains(s.unit) && was.contains { $0 != 0 }
        let own = ["+=", "-=", "*=", "/="].first { t.hasPrefix($0) }, bare = own == nil && s.id != "position" && (s.id == "scale" || up || s.range?.lowerBound ?? -1 >= 0)
        guard let sign = own ?? (bare ? ["+": "+=", "-": "-="][String(t.prefix(1))] : nil) else {
            if more, t.hasPrefix("+"), was.contains(where: { $0 != 0 }), let n = number(j) { note("“\(name)”: \(quoted(j)) was read as the value \(n.value.short)\(n.unit). For so much more than there was write “+=\(n.value.short)\(n.unit)”.") }
            return nil
        }
        guard let by = numbers(.string(String(t.dropFirst(own == nil ? 1 : 2)))) else {
            if own == nil { return nil }
            throw CommandError("“\(name)”: after \(sign) comes a number, not \(quoted(j)).")
        }
        // (“-6 dB” is a volume, and so is “-6”. "-100%" of a scale is a mirrored picture.)
        if own == nil, by.count > 1 || !["", "%", s.unit.rawValue].contains(by[0].unit) || sign == "-=" && (s.id == "volume" && by[0].unit.isEmpty || s.id == "scale" && by[0].value >= 100) { return nil }
        let now = was.enumerated().map { i, v -> Double in
            let n = by[min(i, by.count - 1)]
            var d = n.value
            if ["*=", "/="].contains(sign) { d = n.unit == "%" ? d / 100 : d; return sign == "*=" ? v * d : d == 0 ? v : v / d }
            // Percent of what isn't counted in percent are a share of it, or of the frame for a place.
            if n.unit == "%", s.unit != .percent { d *= (s.id == "position" ? (i == 1 || name.hasSuffix(".y") ? scene.frame.y : scene.frame.x) : v) / 100 }
            else if n.unit.isEmpty, s.unit == .percent, abs(d) < 1 { d *= 100 }
            // A mirrored picture gets larger by going further below zero.
            return v + (sign == "+=" ? d : -d) * (s.id == "scale" && v < 0 ? -1 : 1)
        }
        if own == nil, s.id == "scale", zip(was, now).contains(where: { $0 * $1 <= 0 }) { return nil }
        let new = old.with(components: now), v = s.coerce(new) ?? new
        if own == nil {
            let much = by[0].value.short + (by[0].unit.isEmpty && s.unit != .none ? ([.percent, .degrees].contains(s.unit) ? "" : " ") + s.unit.rawValue : by[0].unit)
            note("“\(name)”: \(quoted(j)) was read as a change, \(Show.value(old, s)) \(sign.prefix(1)) \(much) = \(Show.value(new, s)).\(by[0].unit == "%" && s.unit != .percent ? "" : " To set it to \(much) write \(quoted(.string(much.replacingOccurrences(of: " ", with: "")))).")")
        }
        if v != new, let b = bounds(s) { note("“\(name)” goes \(b), so it is \(Show.value(v, s)).") }
        return v
    }

    /// "+20%, +20%", ["+20%", "-10%"]: both sides, when each has a sign. (Plain numbers below zero in a list are a mirrored picture, as it is stored.)
    private static func signed(_ j: JSON) -> [String]? {
        let u = Call.unpacked(j), list = u.array ?? u["x"].flatMap { x in u["y"].map { [x, $0] } }
        let t = list?.compactMap { v -> String? in if case .string(let t) = v { return t } else { return nil } }
            ?? j.text?.replacingOccurrences(of: #"\s*[,;]\s*|\s+(?=[+*/-])"#, with: "\n", options: .regularExpression).components(separatedBy: "\n") ?? []
        let two = t.map { $0.trimmingCharacters(in: .whitespaces) }
        return two.count == 2 && two.allSatisfy { $0.first.map { "+-*/".contains($0) } ?? false } ? two : nil
    }

    /// "large" and "subtle": so many times what is usual, or so much of the most where nothing is usual.
    static let degrees: [String: (times: Double, part: Double)] = Dictionary([
        (["tiny", "verylow", "verysmall", "veryweak", "minimal", "verysubtle", "verylight", "verysoft", "veryslight"], (0.3, 0.1)), (["low", "small", "subtle", "light", "soft", "weak", "slight", "slightly", "alittle", "abit", "mild", "gentle"], (0.6, 0.2)),
        (["medium", "normal", "moderate", "default", "regular", "standard", "average"], (1, 0.4)), (["high", "large", "strong", "big", "intense"], (1.5, 0.7)), (["heavy", "veryhigh", "verystrong", "verylarge"], (1.8, 0.8)),
        (["extreme", "huge", "max", "maximum", "extralarge", "giant", "massive"], (2.2, 1)),
    ].flatMap { words, v in words.map { ($0, v) } }) { a, _ in a }

    /// The same with small words around it: "just a little", "a lot", "quite strong".
    static func degree(_ text: String) -> (times: Double, part: Double)? {
        if let d = degrees[Easing.key(text)] { return d }
        let w = Op.words(text).filter { !["a", "an", "of", "it", "just", "only", "quite", "rather", "pretty", "really", "super", "be", "should"].contains($0) }.joined()
        let also = ["little": "low", "verylittle": "verylow", "bit": "low", "littlebit": "low", "touch": "low", "hint": "verylow", "slightly": "low", "faint": "verylow", "subtly": "low", "gently": "low", "lot": "strong", "lots": "strong", "strongly": "strong", "heavily": "heavy", "veryheavy": "extreme", "veryintense": "heavy"]
        return degrees[also[w] ?? w]
    }

    /// "stronger", "a bit less", "much more": so many times what it is now.
    static func change(_ text: String) -> Double? {
        let up: Set = ["more", "stronger", "larger", "bigger", "higher", "heavier", "louder", "increase", "increased"], down: Set = ["less", "weaker", "smaller", "lower", "lighter", "softer", "quieter", "subtler", "gentler", "reduce", "reduced", "decrease", "decreased"]
        let bit: Set = ["bit", "little", "slightly", "touch", "somewhat"], much: Set = ["much", "lot", "far", "way"], strong: Set = ["strong", "intense", "heavy", "visible"], soft: Set = ["subtle", "gentle", "soft", "weak"]
        let w = Set(Op.words(text)).subtracting(["a", "an", "of", "it", "just", "only", "make", "should", "be", "the"]), way = w.intersection(up.union(down))
        guard way.count == 1, w.subtracting(way).isSubset(of: bit.union(much).union(strong).union(soft)) else { return nil }
        let k = !w.isDisjoint(with: bit) ? 1.25 : w.isDisjoint(with: much) ? 1.5 : 2
        // (“More subtle” is less of it.)
        return way.isSubset(of: up) == w.isDisjoint(with: soft) ? k : 1 / k
    }

    /// “Soft” and “softer” are more of a softness, and less of everything else.
    private static func isSoft(_ s: ParamSpec) -> Bool { ["soft", "softness", "soften", "feather", "cropFeather"].contains(s.id) }
    private static func degree(_ text: String, _ s: ParamSpec) -> (times: Double, part: Double)? { (isSoft(s) ? ["soft": (1.5, 0.4), "verysoft": (2, 0.6)][Easing.key(text)] : nil) ?? degree(text) }

    /// Kelvin tell which light a picture was taken in, and not which way it is to go.
    static func kelvin(_ name: String, _ j: JSON, _ way: (Double) -> String) -> CommandError? {
        guard let n = number(j), n.unit == "k" || abs(n.value) >= 1000 else { return nil }
        return CommandError("“\(name)” isn't in Kelvin: it goes from -100 (colder) to 100 (warmer), and 0 changes nothing. Warmer: \(way(30)). Colder: \(way(-30)).")
    }

    /// Where 0 is as much as there was, and below it there is less. (A low twist or a low speed is a little of it.)
    private static func isShare(_ s: ParamSpec) -> Bool {
        s.def.number == 0 && (s.id == "exposure" || s.unit == .decibels || s.unit == .percent && s.range?.lowerBound == -100 && !["tint", "balance", "corners", "height"].contains(s.id))
    }

    /// The most that is usual. (Twice as much color as there was is a lot.)
    private static func most(_ s: ParamSpec) -> Double? { (s.slider ?? s.range).map { isShare(s) && s.unit == .percent ? min(100, $0.upperBound) : $0.upperBound } }

    /// What its two sides are called, as parts of the most it can be.
    private static let sides: [String: [String: Double]] = [
        "temperature": ["warm": 0.3, "hot": 0.6, "verywarm": 0.6, "cool": -0.3, "cold": -0.3, "icy": -0.6, "verycold": -0.6, "verycool": -0.6],
        "exposure": ["bright": 0.2, "verybright": 0.4, "dark": -0.2, "dim": -0.2, "verydark": -0.4], "semitones": ["high": 1.0 / 3, "veryhigh": 2.0 / 3, "low": -1.0 / 3, "verylow": -2.0 / 3]]

    /// "more", "a bit less" and "warmer" where 0 is as much as there was: so far from what it is now.
    static func step(_ text: String, _ s: ParamSpec) -> Double? {
        guard isShare(s), let top = most(s) else { return nil }
        let own = ["temperature": ["warmer": "more", "hotter": "more", "colder": "less", "cooler": "less"], "exposure": ["brighter": "more", "lighter": "more", "darker": "less", "dimmer": "less"]][s.id] ?? [:]
        guard let k = change(Op.words(text).map { own[$0] ?? $0 }.joined(separator: " ")) else { return nil }
        let one = s.id == "exposure" ? (s.unit == .percent ? 30 : 0.6) : top * 0.35, far = max(k, 1 / k)
        return (k < 1 ? -one : one) * (far < 1.3 ? 0.5 : far < 1.6 ? 1 : 2)
    }

    /// Whether a word says how much of it.
    static func isAmount(_ text: String, _ s: ParamSpec) -> Bool { degree(text) != nil || change(text) != nil || step(text, s) != nil || sides[s.id]?[Easing.key(text)] != nil }

    private static func much(_ j: JSON, _ s: ParamSpec, _ scene: Scene) -> Double? {
        if isShare(s) || s.id == "semitones", let t = j.text, let part = sides[s.id]?[Easing.key(t)], let r = s.slider ?? s.range { return ((part < 0 ? -r.lowerBound : r.upperBound) * part * 100).rounded() / 100 }
        guard let t = j.text, let d = degree(t, s), let top = most(s) else { return nil }
        // (Soft contrast is less, and soft warmth is some.)
        let share = isShare(s), mild = ["contrast", "saturation"].contains(s.id) ? 0.3 : 0, less: Double = ["low": 0.3, "weak": 0.3, "little": 0.3, "soft": mild, "verylow": 0.6, "veryweak": 0.6, "verylittle": 0.6, "verysoft": mild * 2, "minimal": 0.6][Easing.key(t)] ?? 0
        if share || s.unit == .degrees && s.def.number == 0, ["normal", "default", "regular", "standard", "average"].contains(Easing.key(t)) { return 0 }
        if share, less > 0, let v = (s.slider ?? s.range).map({ $0.lowerBound * less }) { return abs(v) >= 10 ? v.rounded() : (v * 100).rounded() / 100 }
        // Low is quiet, not a little less than full.
        if s.id == "volume" { return min(100, 125 * d.part).rounded() }
        // The letters of a text count in the frame's own pixels. (An effect is as large in every frame.)
        // (Half as much again of a quarter isn't strong yet: a share of the whole is one at 70 %.)
        if s.unit == .percent, top == 100, s.range?.lowerBound == 0, d.times > 1 { return max(min(top, s.def.number * d.times), top * d.part).rounded() }
        // (A high threshold is near 0 dB, and that is a strong gate.)
        let usual = s.def.number, times = s.id == "threshold" && usual < 0 ? 1 / d.times : d.times, v = usual == 0 ? top * d.part : max(s.range?.lowerBound ?? -.infinity, min(s.kind == .angle ? .infinity : max(top, usual), usual * times)) * (s.id == "size" && s.group == "Text" && scene.frame != .zero ? min(scene.frame.x, scene.frame.y) / 1080 : 1)
        return s.integer || abs(v) >= 10 ? v.rounded() : (v * 100).rounded() / 100
    }

    /// A number in the unit of its setting.
    private static func scaled(_ n: (value: Double, unit: String), _ s: ParamSpec, _ name: String, _ scene: Scene, note: (String) -> Void) -> Double {
        let v = n.value, a = abs(v)
        if n.unit == "x" || n.unit == "db", s.unit == .percent { return percent(n, name, fractions: 0, note: note) }
        if n.unit == "%", s.unit == .px {
            // One side of a place, measured from the left or the top as people do.
            if s.id == "position" { return (v / 100 - 0.5) * (name.hasSuffix(".y") ? scene.frame.y : scene.frame.x) }
            if s.id == "anchor" { return ((v / 100 - 0.5) * (name.hasSuffix(".y") ? scene.own.y : scene.own.x) * 100).rounded() / 100 }
            return v / 100 * (s.id == "wrap" ? scene.frame.x : min(scene.frame.x, scene.frame.y))
        }
        if s.unit == .degrees, let k = ["rad": 180 / Double.pi, "turn": 360, "turns": 360][n.unit] { return v * k }
        // "40px" for something in percent: the number is right more often than not, but it has to be said.
        if !n.unit.isEmpty, n.unit != s.unit.rawValue, !(n.unit == "x" && s.unit == .times) {
            note("“\(name)” is \(s.unit == .none ? "a plain number" : "in \(s.unit.rawValue)"), so \(v.short)\(n.unit) was read as \(v.short)\(s.unit == .none ? "" : s.unit.rawValue).")
            return v
        }
        guard n.unit.isEmpty, s.unit == .percent, a > 0, (s.range?.upperBound ?? 100) >= 50 else { return v }
        // One side of a place in percent, sent in pixels.
        if a > 200, name.hasSuffix(".x") || name.hasSuffix(".y"), s.id != "scale" { return shares(name.hasSuffix(".x") ? [n] : [(0, "%"), n], name, scene, note: note).last ?? v }
        // Where 1.2 % isn't possible it is a factor.
        if let r = s.range, v < r.lowerBound, r.contains(v * 100) { return percent(n, name, fractions: .infinity, note: note) }
        // Percent sent as a fraction, as in CSS and most code. Louder than recorded, too: nobody wants 2 % of a sound.
        if s.isLinked || ["volume", "scale"].contains(s.id) { return percent(n, name, fractions: s.id == "volume" ? 4 : 5, note: note) }
        return a < 1 || wholes.contains(s.id) ? percent(n, name, fractions: 1, note: note) : v
    }

    /// Percent from 50, "50%", "0.5x", "-6 dB" or 0.5. Without a unit, numbers up to `most` are fractions.
    static func percent(_ n: (value: Double, unit: String), _ name: String, fractions most: Double, note: (String) -> Void) -> Double {
        if n.unit == "x" { return n.value * 100 }
        // Nothing is less than silent: a volume below 0 is meant in decibels.
        let quiet = n.unit.isEmpty && n.value < 0 && Easing.key(name) == "volume"
        if n.unit == "db" || quiet {
            let v = (pow(10, n.value / 20) * 1000).rounded() / 10
            if quiet { note("“\(name)” is in percent: \(n.value.short) was read as \(n.value.short) dB, which is \(v.short)%.") }
            return v
        }
        guard n.unit.isEmpty, n.value != 0, abs(n.value) <= most else { return n.value }
        note("“\(name)” is in percent: \(n.value.short) was read as \((n.value * 100).short)%. For \(n.value.short)% write \"\(n.value.short)%\".")
        return n.value * 100
    }

    /// A choice that is a number or a shape, by the one that is nearly it: "2.35:1" is 2.39 : 1, and 1.78 is 16 : 9.
    private static func option(_ j: JSON, _ s: ParamSpec) -> Value? {
        func size(_ t: String) -> Double? {
            let n = t.split(separator: ",")[0].split(whereSeparator: { ":/x×".contains($0) }).map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard let a = n.first ?? nil, n.count < 3 else { return nil }
            if n.count < 2 { return a }
            return n[1].flatMap { $0 > 0 ? a / $0 : nil }
        }
        guard let t = j.text, !t.isEmpty, t.first != ",", !s.options.contains(where: { Easing.key($0.id) == Easing.key(t) }), let n = size(t) else { return nil }
        let all = s.options.compactMap { o in size(o.name).map { (id: o.id, off: abs($0 - n)) } }
        return all.min { $0.off < $1.off }.flatMap { $0.off <= abs(n) * 0.04 ? .text($0.id) : nil }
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
        // "top right" and ["right", "top"]
        if let t = j.text ?? j.array?.compactMap(\.text).joined(separator: " "), let spot = ParamSpec.namedSpot(t) {
            if s.isPosition { return .point(place(spot, scene)) }
            if s.unit == .percent, !s.isLinked { return .point(spot) }
            if let a = anchor([(spot.x, "%"), (spot.y, "%")], s, scene) { return .point(a) }
        }
        // {"x": "center", "y": 200}: a word for one side or both.
        let sides = j.array ?? [j.first("x"), j.first("y")].compactMap { $0 }
        if sides.count == 2, sides.contains(where: { $0.text.flatMap(ParamSpec.namedSpot) != nil }) {
            func side(_ i: Int) -> JSON {
                guard let spot = sides[i].text.flatMap(ParamSpec.namedSpot) else { return sides[i] }
                let v = s.isPosition ? place(spot, scene) : spot
                return .string((i == 0 ? v.x : v.y).tidy.short + (s.isPosition ? "px" : "%"))
            }
            return try point(.array([side(0), side(1)]), s, name, scene, note: note)
        }
        guard let n = numbers(j), n.count <= 2 else {
            if s.isPosition, number(j) != nil { throw CommandError("“\(name)” needs two numbers: x and y in pixels from the middle of the frame, or a place like \"top right\". For one of them use “x” or “y”, for a time “at”.") }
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
        if let a = anchor(n, s, scene) { return .point(a) }
        let v = s.unit == .percent && !s.isLinked ? shares(n, name, scene, note: note) : n.map { scaled($0, s, name, scene, note: note) }
        let p = v.count == 2 ? Vec2(v[0], v[1]) : Vec2(v[0], v[0])
        guard case .point(let q)? = s.coerce(.point(p)) else { return .point(p) }
        if (q - p).length > 1e-6, let b = bounds(s) { note("“\(name)” goes \(b), so \(p.x.short), \(p.y.short) became \(q.x.short), \(q.y.short).") }
        return .point(q)
    }

    /// An anchor counts from the middle of its clip, in the clip's own pixels. Percent of it count from the top left corner, as in all other places.
    private static func anchor(_ n: [(value: Double, unit: String)], _ s: ParamSpec, _ scene: Scene) -> Vec2? {
        guard s.id == "anchor", s.unit == .px, n.count == 2, n.contains(where: { $0.unit == "%" }) else { return nil }
        let own = [scene.own.x, scene.own.y], v = n.enumerated().map { i, e in e.unit == "%" ? ((e.value / 100 - 0.5) * own[i] * 100).rounded() / 100 : e.value }
        return Vec2(v[0], v[1])
    }

    /// Places and sizes in percent of a picture. Many send pixels or parts of 1 instead, which can't be mistaken: nothing lies at 960 % or is 0.5 % large.
    private static func shares(_ n: [(value: Double, unit: String)], _ name: String, _ scene: Scene, note: (String) -> Void) -> [Double] {
        let plain = n.filter(\.unit.isEmpty).map { abs($0.value) }, size = scene.size.x > 0 && scene.size.y > 0 ? scene.size : scene.frame
        let px = plain.contains { $0 > 200 }, part = plain.contains { $0 > 0 } && plain.allSatisfy { $0 <= 1 }
        let v = n.enumerated().map { i, e -> Double in
            if e.unit == "px" || (px && e.unit.isEmpty) { return (e.value / (i == 0 ? size.x : size.y) * 1000).rounded() / 10 }
            return part && e.unit.isEmpty ? e.value * 100 : e.value
        }
        if px || part {
            let changed = zip(n, v).filter { $0.unit.isEmpty && $0.value != $1 }
            note("“\(name)” is in percent of the picture, so \(changed.map(\.0.value.short).joined(separator: ", ")) was read as \(changed.map(\.1.short).joined(separator: ", "))%.")
        }
        return v
    }

    /// A place on the frame in parts of 1, as many tools count it, in percent: 0.5, 0.85 is in the middle, near the bottom. Half a pixel is never meant. (0 and 1
    /// alone can be pixels.) `all` are the places that belong together, as those of one movement. Where both sides are said, by two numbers or by an x and a y
    /// (`both`), one of them can lie outside of the frame: 0.5, 1.2 is below it. Of -0.2 alone nobody can tell.
    static func parts(_ j: JSON, of all: [JSON], both: Bool = false, _ name: String, note: (String) -> Void) -> JSON {
        func sides(_ j: JSON) -> [JSON] {
            if j.text != nil, j.double == nil { return numbers(j)?.map { $0.unit.isEmpty ? .number($0.value) : .string("\($0.value.short)\($0.unit)") } ?? [j] }
            return j.array ?? (j.object == nil ? [j] : [j.first("x"), j.first("y")].compactMap { $0 })
        }
        // (“+0.5” is so much more than now.)
        func plain(_ j: JSON) -> Double? { number(j).flatMap { $0.unit.isEmpty ? j.text?.contains("+") ?? false ? .infinity : $0.value : nil } }
        let flat = all.map(sides), n = flat.joined().compactMap(plain), own = sides(j)
        // (A shake made by hand goes a pixel or two to all sides, in many steps.)
        let few = all.count < (both ? 5 : 3), range: ClosedRange<Double> = own.count == 2 || both && few ? -1...2 : 0...1
        guard n.contains(where: { $0 != $0.rounded() }), n.allSatisfy(range.contains), few || flat.allSatisfy({ p in p.count < 2 || p.contains { plain($0).map((0...1).contains) ?? true } }), !flat.joined().contains(where: { number($0)?.unit == "px" }), own.count == 2 || own.count == 1 && j.object == nil && !Setter.isPoint(name) else { return j }
        if let one = flat.first(where: { $0.contains { plain($0).map { $0 != $0.rounded() } ?? false } }), case let v = one.compactMap(plain) {
            let k = Easing.key(name), from = one.count > 1 ? "top left corner" : k.contains("y") || k == "top" ? "top edge" : "left edge"
            note("“\(name)” counts in pixels from the middle of the frame. Parts of 1 were read as parts of the frame, from its \(from): \(v.map(\.short).joined(separator: ", ")) is \(v.map { ($0 * 100).tidy.short }.joined(separator: ", "))%.")
        }
        let new = own.map { x in plain(x).map { .string("\(($0 * 100).tidy.short)%") } ?? x }
        return new.count == 1 ? new[0] : .array(new)
    }

    /// What players and phone apps leave free of their own buttons begins this far from the edges.
    static func margins(_ frame: Vec2) -> (side: Double, top: Double, bottom: Double) {
        let tall = frame.y > frame.x * 1.3
        return (frame.x * 0.06, frame.y * (tall ? 0.1 : 0.08), frame.y * (tall ? 0.17 : 0.09))
    }

    /// Where the middle of a picture goes so that it sits at a side or corner, inside the margins.
    static func place(_ spot: Vec2, _ s: Scene) -> Vec2 {
        let (side, top, bottom) = margins(s.frame)
        func along(_ k: Double, _ frame: Double, _ size: Double, _ a: Double, _ b: Double) -> Double {
            let lo = -frame / 2 + a + size / 2, hi = frame / 2 - b - size / 2
            guard lo < hi else { return 0 }
            return ((k / 100 - 0.5) * frame).clamped(lo, hi)
        }
        return Vec2((along(spot.x, s.frame.x, s.size.x, side, side) - s.off.x).rounded(), (along(spot.y, s.frame.y, s.size.y, top, bottom) - s.off.y).rounded())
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

    /// (Ours is always there, registered or not.)
    private static let families = ["Archivo"] + (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).filter { !$0.hasPrefix(".") && $0 != "Archivo" }

    private static let familyKeys = Set(families.map(Easing.key)).union(["archivo"])
    static func hasFont(_ s: String) -> Bool { familyKeys.contains(Easing.key(s)) }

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
        let near = Words.near(s, families)
        note("The font “\(s)” isn't on this Mac, so another one will be drawn.\(near.map { " There is “\($0)”." } ?? "") Archivo is always there.")
        return s
    }
}
