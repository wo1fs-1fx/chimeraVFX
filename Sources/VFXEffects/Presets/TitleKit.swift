import CoreText
import Foundation
import VFXCore

// Titles are drawn on a `Board`: it knows the frame, breaks and shrinks texts until they fit, and turns times in a design into
// clips that start one after another and end together. Measures are pixels of a 1080-line frame times `u`, so a title looks
// the same in every format and size.

/// The kind of type a text is set in: everything that decides how much room it takes, except its size.
struct Face: Sendable, Hashable {
    var font = "Archivo", weight = 700.0, width = 100.0, italic = false
    /// Space between letters in percent of the size, distance between lines in percent.
    var tracking = 0.0, leading = 108.0
    var upper = false

    init(_ font: String, _ weight: Double, width: Double = 100, italic: Bool = false, tracking: Double = 0, leading: Double = 108, upper: Bool = false) {
        self.font = font; self.weight = weight; self.width = width; self.italic = italic; self.tracking = tracking; self.leading = leading; self.upper = upper
    }
    /// The font that comes with the app: the same on every Mac, in every weight from 100 to 900 and every width from 62 to 125.
    init(_ weight: Double, width: Double = 100, italic: Bool = false, tracking: Double = 0, leading: Double = 108, upper: Bool = false) {
        self.init("Archivo", weight, width: width, italic: italic, tracking: tracking, leading: leading, upper: upper)
    }

    /// What a text clip is set in now.
    init(_ c: Clip) {
        func n(_ id: String) -> Double { c.prop(id).value.number }
        self.init(c.prop("font").value.text, n("weight"), width: n("width"), italic: c.prop("italic").value.bool, tracking: n("tracking"), leading: n("leading"), upper: c.prop("case").value.text == "upper")
    }

    var settings: [String: Value] {
        ["font": .text(font), "weight": .number(weight), "width": .number(width), "italic": .bool(italic), "tracking": .number(tracking), "leading": .number(leading), "case": .text(upper ? "upper" : "asTyped")]
    }
}

extension RGBA {
    func faded(_ alpha: Double) -> RGBA { RGBA(r, g, b, alpha) }
}

/// A text with the size and the width it was given.
struct Copy: Sendable {
    let text: String, face: Face
    let size: Double
    /// Lines break at this width. The clip's block is exactly this wide.
    var room: Double
    /// How wide each line is, and how high the capitals are.
    let lines: [Double], capital: Double
    var width: Double { lines.max() ?? 0 }
    var leading: Double { face.leading / 100 * size }
    /// From the top of the first line's capitals down to the last baseline: what the eye takes for the height of a text.
    var height: Double { capital + Double(max(1, lines.count) - 1) * leading }

    /// With a block that ends where the letters end, for texts that turn or grow around their own middle, and for long ones, which take
    /// less memory that way. A text that was broken to fit keeps its block, or it would break elsewhere.
    var tight: Copy {
        var c = self
        if lines.count <= text.components(separatedBy: "\n").count { c.room = min(max(room, width), (width * 1.02).rounded(.up) + 2) }
        return c
    }

    /// Cut into blocks below each other that are no higher than the largest picture the renderer makes; beyond that a text gets soft.
    /// Each with the place of its middle, from the top of the first.
    func blocks(atMost n: Int) -> [(copy: Copy, y: Double)] {
        let rows = text.components(separatedBy: "\n"), count = min(n, Int((height / 8100).rounded(.up))), each = (rows.count + max(1, count) - 1) / max(1, count)
        guard count > 1, lines.count == rows.count else { return [(self, height / 2)] }
        return stride(from: 0, to: rows.count, by: each).map { at in
            let to = min(rows.count, at + each)
            let c = Copy(text: rows[at..<to].joined(separator: "\n"), face: face, size: size, room: room, lines: Array(lines[at..<to]), capital: capital)
            return (c, Double(at) * leading + c.height / 2)
        }
    }
}

// MARK: - Measuring

/// Measures a text the way the renderer sets it. Fonts scale evenly, so everything is measured once at 100 pixels.
struct Ruler {
    /// Height of the capitals.
    let capital: Double
    private let parts: [(text: String, setter: CTTypesetter, length: Int)], type: [NSAttributedString.Key: Any], kern: Double

    init(_ text: String, _ f: Face) {
        let font = Ruler.font(f), high = Double(CTFontGetCapHeight(font)) / 100
        capital = high > 0.2 && high < 1.5 ? high : 0.7
        kern = f.tracking
        var type: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font]
        // (A kern of 0 would switch off the font's own.)
        if f.tracking != 0 { type[.init(kCTKernAttributeName as String)] = f.tracking }
        self.type = type
        let gap = ClipProps.wordSpace(ours: f.font == "Archivo", weight: f.weight, width: f.width, tracking: f.tracking)
        parts = (f.upper ? text.uppercased() : text).components(separatedBy: "\n").map { row in
            let line = NSMutableAttributedString(string: row, attributes: type)
            for (i, unit) in row.utf16.enumerated() where unit == 0x20 || unit == 0xA0 { line.addAttribute(.init(kCTKernAttributeName as String), value: gap, range: NSRange(location: i, length: 1)) }
            return (row, CTTypesetterCreateWithAttributedString(line), line.length)
        }
    }

    private func width(_ l: CTLine) -> Double { max(0, CTLineGetTypographicBounds(l, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(l) - kern) }

    /// The width of each line when lines break at `room`.
    func lines(_ room: Double = 1e6) -> [Double] {
        var out: [Double] = []
        for p in parts {
            var at = 0
            repeat {
                let count = p.length > at ? min(p.length - at, max(1, CTTypesetterSuggestLineBreak(p.setter, at, room + max(0, kern)))) : 0
                out.append(count > 0 ? width(CTTypesetterCreateLine(p.setter, CFRange(location: at, length: count))) : 0)
                at += count
            } while at < p.length
        }
        return out
    }

    /// The width of the widest word: less room would cut it in two. Scripts without spaces break anywhere.
    var word: Double {
        parts.flatMap { $0.text.split(whereSeparator: \.isWhitespace) }.filter { !$0.unicodeScalars.contains(where: Letter.unspaced) }
            .map { width(CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: type))) }.max() ?? 0
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var fonts: [Face: CTFont] = [:]
    /// The font that comes with the app, read from its file: it doesn't have to be installed.
    private static let own = (CTFontManagerCreateFontDescriptorsFromURL(Places.resources.appendingPathComponent("Archivo.ttf") as CFURL) as? [CTFontDescriptor])?.first

    private static func font(_ f: Face) -> CTFont {
        lock.lock()
        if let c = fonts[f] { lock.unlock(); return c }
        lock.unlock()
        let made = make(f)
        lock.lock(); defer { lock.unlock() }
        if fonts.count > 500 { fonts = [:] }
        fonts[f] = made
        return made
    }

    private static func make(_ f: Face) -> CTFont {
        let named = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: f.font] as CFDictionary)
        if f.font == "Archivo", let own {
            return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(own, [kCTFontVariationAttribute: [0x7767_6874: f.weight, 0x7764_7468: f.width] as [NSNumber: Double]] as CFDictionary), 100, nil)
        }
        // -1…1, as fonts describe their weights: 400 is 0, 700 is 0.4.
        let scale: [(Double, Double)] = [(100, -0.8), (200, -0.6), (300, -0.4), (400, 0), (500, 0.23), (600, 0.3), (700, 0.4), (800, 0.56), (900, 0.62)]
        let want = scale.min { abs($0.0 - f.weight) < abs($1.0 - f.weight) }?.1 ?? 0
        func trait(_ d: CTFontDescriptor, _ k: CFString) -> Double { ((CTFontDescriptorCopyAttribute(d, kCTFontTraitsAttribute) as? [CFString: Any])?[k] as? NSNumber)?.doubleValue ?? 0 }
        let faces = CTFontDescriptorCreateMatchingFontDescriptors(named, [kCTFontFamilyNameAttribute] as NSSet as CFSet) as? [CTFontDescriptor] ?? []
        let best = faces.min { a, b in
            func far(_ d: CTFontDescriptor) -> Double { abs(trait(d, kCTFontWeightTrait) - want) + ((trait(d, kCTFontSlantTrait) > 0.001) == f.italic ? 0 : 2) }
            return far(a) < far(b)
        }
        return CTFontCreateWithFontDescriptor(best ?? named, 100, nil)
    }
}

// MARK: - Arriving and leaving

/// How the letters of a text arrive, or leave: distances in letter heights, times in seconds.
struct Reveal: Sendable {
    var by = "letter", offset = Vec2.zero, scale = 100.0, turn = 0.0, opacity = 0.0, blur = 0.0, spread = 0.0, ease = "snappy", order = "forward", cursor = ""
    /// What one piece takes, how much later the next one follows, and how long the last one may wait: letters of a long text
    /// follow each other more quickly.
    var own = 0.6, gap = 0.05, most = 1.4

    static func letters(_ x: Double = 0, _ y: Double = 0, own: Double = 0.6, gap: Double = 0.03, _ change: (inout Reveal) -> Void = { _ in }) -> Reveal { make("letter", x, y, own, gap, change) }
    static func words(_ x: Double = 0, _ y: Double = 0, own: Double = 0.7, gap: Double = 0.08, _ change: (inout Reveal) -> Void = { _ in }) -> Reveal { make("word", x, y, own, gap, change) }
    static func rows(_ x: Double = 0, _ y: Double = 0, own: Double = 0.8, gap: Double = 0.12, _ change: (inout Reveal) -> Void = { _ in }) -> Reveal { make("line", x, y, own, gap, change) }
    static func all(_ x: Double = 0, _ y: Double = 0, own: Double = 0.8, _ change: (inout Reveal) -> Void = { _ in }) -> Reveal { make("all", x, y, own, 0, change) }
    private static func make(_ by: String, _ x: Double, _ y: Double, _ own: Double, _ gap: Double, _ change: (inout Reveal) -> Void) -> Reveal {
        var r = Reveal()
        r.by = by; r.offset = Vec2(x, y); r.own = own; r.gap = gap
        change(&r)
        return r
    }

    func settings(_ size: Double, pieces: Int, seconds: Double) -> [String: Value] {
        ["animBy": .text(by), "animOffset": .point(offset * size), "animScale": .number(scale), "animRotation": .number(turn), "animOpacity": .number(opacity), "animBlur": .number((blur * size).clamped(0, 200)),
         "animTracking": .number(spread), "revealEase": .text(ease), "revealOrder": .text(order), "cursor": .text(cursor), "revealSoft": by == "all" ? 100 : (gap >= own ? 0 : Letter.overlap(pieces, own, of: seconds))]
    }
}

/// How a clip of a title comes in or goes out: a ready-made movement, or its letters one after another.
enum Cue: ExpressibleByStringLiteral, Sendable {
    case move(String, Double? = nil, amount: Double = 1)
    case type(Reveal)
    init(stringLiteral id: String) { self = .move(id) }
}

// MARK: - The board

struct Board {
    let comp: Comp, start: Double, duration: Double
    /// The one color in a title: ours unless somebody wants another.
    let accent: RGBA, wanted: RGBA?
    static let purple = RGBA(hex: 0xB48EF7)
    private let said: [String?]
    /// Times in a design are for titles of a comfortable length. A short one goes through them faster.
    private let pace: Double
    /// Seconds of the design to leave out at the start and at the end, when nothing happens there because a line is missing.
    fileprivate var lead = 0.0, tail = 0.0
    /// When the first clip starts, and how long before the end the last one stops.
    fileprivate var early = Double.infinity, late = Double.infinity
    var clips: [Clip] = []

    /// `least`: seconds a design needs to come in, be read and leave.
    init(_ texts: [String], _ fields: [TitlePreset.Field], _ ctx: TitlePreset.Context, least: Double) {
        comp = ctx.comp; start = ctx.start.isFinite ? ctx.start : 0
        duration = ctx.duration.isFinite ? max(ctx.comp.frame, ctx.duration) : 4
        wanted = ctx.color; accent = wanted ?? Board.purple
        pace = min(1, duration / least)
        // Nothing typed at all: the examples show what goes where. Otherwise a line that is empty, or only a space, is left out.
        let typed = texts.map { $0.replacingOccurrences(of: "\\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        said = texts.allSatisfy(\.isEmpty) ? fields.map(\.example) : fields.indices.map { $0 < typed.count && !typed[$0].isEmpty ? typed[$0] : nil }
    }

    // MARK: The frame

    var u: Double { comp.unit }
    var w: Double { comp.size.x }
    var h: Double { comp.size.y }
    var tall: Bool { h > w * 1.15 }
    /// Titles keep away from the edges: what is outside is cut off on some screens.
    var side: Double { max(w, h) * (tall ? 0.045 : 0.075) }
    var inner: Double { w - 2 * side }
    var left: Double { side - w / 2 }
    var right: Double { w / 2 - side }
    /// The lowest place for type. In upright videos the apps put their buttons and captions below it.
    var ground: Double { h * (tall ? 0.28 : 0.4) }
    /// Dark or white, whichever is readable on this color.
    static func ink(on c: RGBA) -> RGBA { 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.55 ? RGBA(hex: 0x15131A) : .white }

    // MARK: Text

    func says(_ i: Int) -> String? { i < said.count ? said[i] : nil }

    /// Nothing but capitals. In a flowing hand nobody can read that: there they are made to begin words.
    func shouts(_ i: Int) -> Bool {
        let t = says(i) ?? ""
        return t.filter(\.isUppercase).count > 2 && !t.contains(where: \.isLowercase)
    }

    /// Sets a text as large as designed if it fits, in up to `lines` lines, or as many as somebody typed. Longer ones get smaller, and
    /// then more lines. Lines come out about equally long, and no word is cut in two.
    func fit(_ text: String?, _ face: Face, _ size: Double, room: Double? = nil, lines most: Int = 1, height: Double? = nil, least: Double = 0.45) -> Copy? {
        guard let text else { return nil }
        // Line breaks people typed stay.
        let room = max(8, (room ?? inner).rounded(.down)), high = height ?? h * 0.7, most = max(most, text.components(separatedBy: "\n").count)
        let ruler = Ruler(text, face), cap = ruler.capital, word = ruler.word / 100
        var s = min(size * u, word > 0 ? room * 0.985 / word : .infinity), rows: [Double] = []
        for _ in 0..<80 {
            rows = ruler.lines(room / s * 100)
            let tall = s * (cap + Double(rows.count - 1) * face.leading / 100)
            if tall <= high, rows.count <= most || s <= size * u * least { break }
            // (Half the size takes a quarter of the room: for a whole page of text that is much quicker.)
            s *= tall > high * 4 ? 0.5 : 0.95
        }
        s = max(1, s)
        var wrap = room
        if rows.count > 1 {
            var lo = max(word * s * 1.01, (rows.max() ?? 0) * s / 100 * 0.4), hi = room
            for _ in 0..<10 { let m = (lo + hi) / 2; if ruler.lines(m / s * 100).count > rows.count { lo = m } else { hi = m } }
            // A little more than needed: another version of a font may be a hair wider.
            wrap = min(room, (hi * 1.012 + 1).rounded(.up))
        }
        return Copy(text: text, face: face, size: s, room: wrap, lines: ruler.lines(wrap / s * 100).map { $0 * s / 100 }, capital: cap * s)
    }
    func fit(_ i: Int, _ face: Face, _ size: Double, room: Double? = nil, lines: Int = 1, height: Double? = nil, least: Double = 0.45) -> Copy? {
        fit(says(i), face, size, room: room, lines: lines, height: height, least: least)
    }

    /// Where texts below each other have their middles, with these gaps between one's baseline and the next one's capitals, the whole centered on `y`.
    func stack(_ list: [Copy?], gaps: [Double], y: Double = 0) -> [Double] {
        var tops: [Double] = [], at = 0.0, first = true
        for (i, c) in list.enumerated() {
            guard let c else { tops.append(0); continue }
            if !first { at += gaps[min(i - 1, gaps.count - 1)] * u }
            tops.append(at + c.height / 2)
            at += c.height
            first = false
        }
        return tops.map { y + $0 - at / 2 }
    }

    /// One line that is exactly this wide, as large as that makes it.
    func fill(_ text: String, _ face: Face, width: Double) -> Copy {
        let ruler = Ruler(text, face), long = ruler.lines()[0], s = min(4000, width / max(long, 30) * 100)
        return Copy(text: text, face: face, size: s, room: (width * 1.02 + 2).rounded(.up), lines: [long * s / 100], capital: ruler.capital * s)
    }

    /// Splits a text into at most this many parts of about the same length, without cutting words. Typed line breaks count when they fit.
    static func parts(_ text: String, _ most: Int) -> [String] {
        let typed = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if typed.count > 1, typed.count <= most { return typed }
        let words = Letter.words(in: text)
        // The shortest longest part: the smallest limit that needs no more than `most` parts.
        func pack(_ limit: Int) -> [String] {
            var out: [String] = []
            for w in words { if let l = out.last, l.count + 1 + w.word.count <= limit { out[out.count - 1] = l + (w.spaced ? " " : "") + w.word } else { out.append(w.word) } }
            return out
        }
        guard words.count > most else { return words.map(\.word) }
        var limit = words.map(\.word.count).max() ?? 1
        while pack(limit).count > most { limit += 1 }
        return pack(limit)
    }

    enum Edge { case left, middle, right }

    /// Puts a text on the board. `x` is where its left edge, middle or right edge goes, `y` the middle of its capitals. `free`: it stands
    /// right on the picture and gets a soft shadow, too soft to be seen as one, that keeps it readable over snow, sky and faces.
    @discardableResult
    mutating func type(_ name: String, _ c: Copy?, x: Double = 0, y: Double, edge: Edge = .middle, _ color: RGBA = .white, _ more: [String: Value] = [:], free: Bool = false,
                       from: Double = 0, until: Double = 0, in enter: Cue? = nil, out leave: Cue? = nil) -> Int? {
        guard let c else { return nil }
        var p = c.face.settings
        p["text"] = .text(c.text); p["size"] = .number((c.size * 100).rounded() / 100); p["wrap"] = .number(c.room.rounded(.up)); p["color"] = .color(color)
        p["align"] = .text(edge == .left ? "left" : (edge == .right ? "right" : "center"))
        if free { p["shadow"] = 50 }
        p.merge(more) { $1 }
        let pad = (p["boxColor"]?.color.a ?? 0) > 0 ? p["boxPadding"]?.number ?? 24 : 0
        let shift = edge == .middle ? 0 : (edge == .left ? c.room / 2 : -c.room / 2)
        return add(.text, name, at: Vec2(x + shift, y), size: Vec2(c.room + 2 * pad, c.height + c.size * 0.5 + 2 * pad), p, from: from, until: until, in: enter, out: leave)
    }

    // MARK: Clips

    /// Adds a clip on top of the others. It starts `from` seconds after the title and ends `until` seconds before it does.
    @discardableResult
    mutating func add(_ kind: ClipKind, _ name: String, at: Vec2 = .zero, size: Vec2, _ props: [String: Value] = [:], from: Double = 0, until: Double = 0, in enter: Cue? = nil, out leave: Cue? = nil) -> Int {
        early = min(early, from); late = min(late, until)
        let begin = max(0, min(whole(from - lead), duration - comp.frame)), end = until - tail <= 1e-9 ? duration : max(begin + comp.frame, min(duration, whole(design(duration) - until + tail)))
        var c = Clip(id: "\(clips.count + 1)", kind: kind, name: name, lane: (clips.map(\.lane).max() ?? 0) + 1, start: start + begin, duration: end - begin)
        var all = props
        if kind == .shape { all["shapeSize"] = .point(size) }
        if at != .zero { all["position"] = .point(Vec2((at.x * 100).rounded() / 100, (at.y * 100).rounded() / 100)) }
        for (id, v) in all where v != c.spec(id)?.def { c.props[id] = Prop(v) }
        move(&c, size, enter, leave)
        clips.append(c)
        return clips.count - 1
    }

    /// Seconds in a design, faster in a short title, on a whole frame.
    func whole(_ t: Double) -> Double { comp.rate.time(ofFrame: comp.rate.nearestFrame(t * pace)) }
    /// The other way: when in the design this second of the title is.
    func design(_ seconds: Double) -> Double { seconds / pace }

    /// A rectangle: lines, bars, cards.
    @discardableResult
    mutating func bar(_ name: String, at: Vec2, size: Vec2, _ fill: RGBA, round: Double = 0, _ more: [String: Value] = [:], from: Double = 0, until: Double = 0, in enter: Cue? = nil, out leave: Cue? = nil) -> Int {
        var p = more
        p["fill"] = .color(fill); p["round"] = .number(round)
        return add(.shape, name, at: at, size: Vec2(max(1, size.x), max(1, size.y)), p, from: from, until: until, in: enter, out: leave)
    }

    private func move(_ c: inout Clip, _ size: Vec2, _ enter: Cue?, _ leave: Cue?) {
        for (cue, group) in [(enter, MotionPreset.Group.enter), (leave, .leave)] {
            switch cue {
            case .move(let id, let time, let amount):
                guard let m = Motion.moves.first(where: { $0.id == id }) else { continue }
                let long = (time ?? min(m.pace?(c) ?? m.duration, m.duration * 1.6)) * pace
                // A hair off its own duration, or it would choose one by the length of the text.
                Motion.apply(m, to: &c, .init(comp: comp, size: size, duration: long == m.duration ? long + 1e-5 : long, amount: amount))
            case .type(let r):
                let arriving = group == .enter
                // One frame is too short to arrive and leave.
                if !arriving, enter != nil, c.duration < 1.5 * comp.frame { continue }
                let n = r.by == "word" ? Letter.words(c) : (r.by == "line" ? Letter.lines(c) : (r.by == "all" ? 1 : Letter.count(c)))
                let gap = min(r.gap, r.most / Double(max(1, n - 1))), long = min((r.own + gap * Double(n - 1)) * pace, c.duration * (arriving ? max(0.62, min(0.95, r.most / c.duration)) : 0.38))
                let rate = comp.rate, seconds = max(comp.frame, rate.time(ofFrame: rate.nearestFrame(long)))
                Motion.type(&c, arriving: arriving, seconds: min(seconds, c.duration), r.settings(c.prop("size").value.number, pieces: n, seconds: long / max(pace, 1e-6)))
            case nil: continue
            }
        }
    }

    /// Keyframes of a property. Times are seconds after the clip's start; negative ones count back from its end, and `end` is the end itself.
    static let end = Double.infinity
    mutating func key(_ i: Int?, _ id: String, _ list: [(Double, Double, Curve)]) { track(i, id, list.map { ($0.0, id == "scale" ? .point(Vec2($0.1, $0.1)) : .number($0.1), $0.2) }) }
    mutating func track(_ i: Int?, _ id: String, _ list: [(Double, Value, Curve)]) {
        guard let i, let spec = clips[i].spec(id) else { return }
        let whole = clips[i].duration, rate = comp.rate
        var keys: [(t: Double, v: Value, curve: Curve)] = []
        for k in list.reversed() {
            let raw = k.0 == Board.end ? whole : (k.0 < 0 ? whole + k.0 * pace : k.0 * pace)
            let t = k.0 == Board.end ? whole : rate.time(ofFrame: rate.nearestFrame(raw.clamped(0, whole)))
            // In a very short title some have no frame of their own: the later ones matter more.
            if t <= whole + 1e-9, t < (keys.last?.t ?? .infinity) - 1e-6 { keys.append((min(t, whole), k.1, k.2)) }
        }
        keys.reverse()
        if keys.count > 1 { clips[i].props[id] = Prop(keys, path: Prop(.point(.zero)).followsPath(spec)) } else if let k = keys.first { clips[i].props[id] = Prop(k.v) }
    }

    enum From { case left, right, top, bottom, middle }

    /// A bar that grows out of one of its sides, or sideways out of its middle, and closes again at the end.
    mutating func grow(_ i: Int?, from side: From, _ time: Double = 0.7, _ arrive: Curve = .settle, wait: Double = 0, out: Double? = 0.45, early: Double = 0) {
        guard let i else { return }
        let across = side == .left || side == .right || side == .middle, none = Vec2(across ? 0 : 100, across ? 100 : 0), full = Vec2(100, 100)
        if side != .middle {
            let half = clips[i].prop("shapeSize").value.point * 0.5
            let a: Vec2
            switch side {
            case .left: a = Vec2(-half.x, 0)
            case .right: a = Vec2(half.x, 0)
            case .top: a = Vec2(0, -half.y)
            default: a = Vec2(0, half.y)
            }
            clips[i].props["anchor"] = Prop(.point(a))
            clips[i].props["position"] = Prop(.point(clips[i].prop("position").value.point + a))
        }
        var keys: [(Double, Value, Curve)] = [(wait, .point(none), arrive), (wait + time, .point(full), .end)]
        if let out { keys += [(-out - early, .point(full), .turn), (early > 0 ? -early : Board.end, .point(none), .end)] }
        track(i, "scale", keys)
    }

    /// Moves a clip to its place from somewhere else, usually from where a window doesn't show it, and back there at the end.
    mutating func slide(_ i: Int?, from: Vec2, _ time: Double = 0.95, wait: Double = 0, out: Double? = 0.5, early: Double = 0) {
        guard let i else { return }
        let rest = clips[i].prop("position").value.point, away = rest + from
        var keys: [(Double, Value, Curve)] = [(wait, .point(away), .settle), (wait + time, .point(rest), .end)]
        if let out { keys += [(-out - early, .point(rest), .depart), (early > 0 ? -early : Board.end, .point(away), .end)] }
        track(i, "position", keys)
    }

    /// Puts a clip on the lane of another one, for clips that take turns.
    mutating func share(_ i: Int?, laneOf other: Int?) { if let i, let other { clips[i].lane = clips[other].lane } }

    /// Lets a clip move, turn and grow with another one. Its position counts from the middle of that one.
    mutating func attach(_ i: Int?, to other: Int?) { if let i, let other { clips[i].parent = clips[other].id } }

    /// Shows one clip only where another one is. That one isn't seen itself.
    mutating func cut(_ i: Int?, by other: Int?, inverted: Bool = false) {
        guard let i, let other else { return }
        clips[i].matte = Matte(clip: clips[other].id, inverted: inverted)
    }

    /// Adds an effect if the library has it; a title has to look right without it too.
    mutating func effect(_ i: Int?, _ type: String, _ settings: [String: Value] = [:]) {
        guard let i, let def = EffectRegistry.shared[type] else { return }
        let known = Set(def.allParams.map(\.id))
        let n = clips[i].effects.count + 1
        clips[i].effects.append(Effect(id: "\(clips[i].id).e\(n)", type: type, params: settings.filter { known.contains($0.key) }.mapValues { Prop($0) }))
    }
}

extension TitlePreset {
    /// A title that is drawn on a board.
    static func make(_ id: String, _ name: String, _ group: Group, _ about: String, tags: [String], _ fields: [(String, String)], duration: Double = 4, least: Double = 2.4,
                     _ draw: @escaping @Sendable (inout Board) -> Void) -> TitlePreset {
        let list = fields.map { Field($0.0, $0.1) }
        return TitlePreset(id, name, group, about: about, tags: tags, fields: list, duration: duration) { texts, ctx in
            var b = Board(texts, list, ctx, least: least)
            draw(&b)
            var said = texts
            if b.clips.isEmpty { said = []; b = Board(said, list, ctx, least: least); draw(&b) }
            if b.early > 0 || b.late > 0 {
                let (early, late) = (b.early, b.late)
                b = Board(said, list, ctx, least: least)
                b.lead = early; b.tail = late
                draw(&b)
            }
            return b.clips
        }
    }
}
