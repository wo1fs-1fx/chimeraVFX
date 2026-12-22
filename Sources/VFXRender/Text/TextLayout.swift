import CoreGraphics
import CoreText
import Foundation
import VFXCore

/// What the place of the letters depends on. Colors, outlines and the animator don't move anything at rest.
struct TextStyle: Hashable {
    let text, font, align, casing, cursor: String
    let weight, width, size, tracking, leading, wrap: Double
    let italic: Bool
    /// Room between the letters and the box behind them; nil without a box.
    let pad: Double?

    init(_ v: ParamValues) {
        text = TextStyle.readable(v.text("text")); font = v.text("font"); align = v.text("align"); casing = v.text("case"); cursor = v.text("cursor")
        weight = v.within("weight", 1, 1000, 700); width = v.within("width", 10, 400, 100); size = v.within("size", 1, 4000, 96)
        tracking = v.within("tracking", -100, 1000, 0) / 100 * size
        leading = v.within("leading", 1, 1000, 110) / 100 * size
        wrap = v.within("wrap", 0, 100_000, 0)
        italic = v.bool("italic")
        pad = v.color("boxColor").a > 0.001 ? v.within("boxPadding", 0, 10_000, 24) : nil
    }

    /// Letters that are drawn. A whole book in one title is a mistake, and setting it would take minutes.
    static let most = 20_000
    /// The beginning of a text that is longer, and of a letter with thousands of accents.
    static func readable(_ s: String) -> String {
        guard s.utf8.count > 2000 else { return s }
        var out = "", n = 0
        for c in s {
            out.append(c.unicodeScalars.count > 40 ? Character(String(String.UnicodeScalarView(c.unicodeScalars.prefix(40)))) : c)
            n += 1
            if n == most { break }
        }
        return out
    }
}

/// Where every letter stands when nothing moves. Coordinates are composition pixels from the block's top left corner, y down.
final class TextLayout: @unchecked Sendable {
    /// A glyph and where its origin stands, on the baseline.
    struct Glyph { let id: CGGlyph; let face: Int; var x: Double; var y: Double }

    struct Face {
        let font: CTFont
        /// Its glyphs are little pictures (emoji), not outlines.
        let color: Bool
        /// How far letters lean when the family has no italics: sideways per pixel up.
        let slant: Double
    }

    /// Letters that can't be taken apart: usually one, more in ligatures, one with its marks, one emoji made of several signs.
    struct Cluster {
        /// Where it is in the text as it was typed (UTF-16).
        var range: NSRange
        let line: Int
        /// Its left edge and the space it takes.
        var x: Double
        var width: Double
        var glyphs: [Glyph]
        let space: Bool
        let rtl: Bool
        /// Its letters are joined to the next ones, as in Arabic: the word moves in one piece.
        let joined: Bool
        /// From a script without spaces between words.
        let unspaced: Bool
        /// Counts the words, in reading order.
        var word = 0
        /// The part of its width that is only tracking, at its right edge. Words that are written together stretch inside instead.
        var air = 0.0
        var right: Double { x + width - air }
    }

    struct Line {
        let range: NSRange
        let baseline: Double
        let x: Double
        let width: Double
        /// Its clusters from left to right.
        let clusters: Range<Int>
        let rtl: Bool
        /// Has something to see.
        let inked: Bool
    }

    let style: TextStyle
    let size: Vec2
    let faces: [Face]
    let clusters: [Cluster]
    let lines: [Line]
    /// Height of the capitals, and the room above and below them for accents and descenders.
    let cap: Double
    let room: Double
    /// From the capitals' top and from the baseline to the edges of the box.
    let above: Double
    let below: Double
    /// From the top of the first line's capitals to the last baseline, as wide as the widest line: what gradients span.
    let extent: CGRect
    /// The typing cursor's letters, drawn from the origin.
    let cursor: [Glyph]
    let cursorWidth: Double
    let missingFont: Bool

    // MARK: Cache

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [TextStyle: (layout: TextLayout, used: Int)] = [:]
    nonisolated(unsafe) private static var clock = 0
    nonisolated(unsafe) private static var edition = 0

    static func of(_ v: ParamValues) -> TextLayout {
        let s = TextStyle(v), e = TextFonts.version
        lock.lock()
        clock += 1
        if edition != e { cache = [:]; edition = e }
        if var hit = cache[s] { hit.used = clock; cache[s] = hit; lock.unlock(); return hit.layout }
        lock.unlock()
        let made = TextLayout(s)
        lock.lock(); defer { lock.unlock() }
        if cache.count >= 256 {
            let old = cache.values.map(\.used).sorted()[64]
            cache = cache.filter { $0.value.used > old }
        }
        cache[s] = (made, clock)
        return made
    }

    // MARK: Setting the text

    init(_ s: TextStyle) {
        style = s
        let choice = TextFonts.choose(s.font, weight: s.weight, width: s.width, italic: s.italic)
        missingFont = choice.missing
        let main = CTFontCreateWithFontDescriptor(choice.descriptor, s.size, nil)
        let ascent = Double(CTFontGetAscent(main)), descent = Double(CTFontGetDescent(main)), high = Double(CTFontGetCapHeight(main))
        let cap = high > 0.2 * s.size && high < 1.5 * s.size ? high : 0.7 * s.size
        let room = max(descent, ascent - cap, 0.1 * s.size)
        self.cap = cap; self.room = room

        let ours = choice.missing || s.font.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == TextFonts.bundled.lowercased()
        var setter = Setter(main: main, slanted: choice.italic, style: s, gap: ClipProps.wordSpace(ours: ours, weight: s.weight, width: s.width, tracking: s.tracking / s.size * 100) / 100 * s.size)
        let shown = ShownText(s.text, s.casing)
        var rows = setter.rows(shown)
        /// The box is as high as the font says, so it doesn't change with every word. Scripts that reach farther (Arabic tails, Thai marks) get their room too.
        func edge(_ reach: Double) -> Double {
            guard let pad = s.pad else { return room }
            return max(pad + 0.4 * room, room, reach > 1.1 * room ? reach + 0.4 * pad : 0)
        }
        above = edge(setter.high - cap)
        below = edge(setter.deep)
        let widest = rows.map(\.width).max() ?? 0, content = s.wrap > 0 ? s.wrap : widest
        if s.align == "justify" {
            for i in rows.indices where s.wrap > 0 ? rows[i].soft : i < rows.count - 1 { rows[i] = setter.justified(rows[i], to: content, shown) }
        }

        // Sizes that are whole and divide by four keep a centered block on the pixel grid, at half size too.
        let side = s.pad ?? 0
        let raw = Vec2(content + 2 * side, Double(rows.count - 1) * s.leading + above + cap + below)
        size = Vec2(max(4, (raw.x / 4 - 1e-6).rounded(.up) * 4), max(4, (raw.y / 4 - 1e-6).rounded(.up) * 4))
        let left = (size.x - raw.x) / 2 + side, first = (size.y - raw.y) / 2 + above + cap

        var all: [Cluster] = [], lines: [Line] = []
        for (i, r) in rows.enumerated() {
            let spare = content - r.width
            let x: Double
            switch s.align {
            case "left": x = left
            case "right": x = left + spare
            case "justify": x = r.rtl ? left + spare : left
            default: x = left + spare / 2
            }
            let start = all.count, baseline = first + Double(i) * s.leading
            for var c in r.clusters {
                c.x += x - r.left
                for g in c.glyphs.indices { c.glyphs[g].x += x - r.left; c.glyphs[g].y = baseline - c.glyphs[g].y }
                all.append(c)
            }
            lines.append(Line(range: r.range, baseline: baseline, x: x, width: r.width, clusters: start..<all.count, rtl: r.rtl, inked: r.clusters.contains { !$0.space }))
        }
        TextLayout.countWords(&all, s.text)
        clusters = all
        self.lines = lines

        let inked = lines.filter(\.inked), x0 = inked.map(\.x).min() ?? left, x1 = inked.map { $0.x + $0.width }.max() ?? left
        let top = (inked.first?.baseline ?? first) - cap, bottom = inked.last?.baseline ?? first
        extent = CGRect(x: x0, y: top, width: max(x1 - x0, 1e-3), height: max(bottom - top, 1e-3))

        if s.cursor.isEmpty { cursor = []; cursorWidth = 0 } else {
            let c = setter.rows(ShownText(s.cursor.replacingOccurrences(of: "\n", with: ""), "")).first
            cursor = c?.clusters.flatMap(\.glyphs).map { Glyph(id: $0.id, face: $0.face, x: $0.x, y: -$0.y) } ?? []
            cursorWidth = c?.width ?? 0
        }
        faces = setter.faces
    }

    /// Gives every cluster the number of its word.
    private static func countWords(_ all: inout [Cluster], _ text: String) {
        let order = all.indices.sorted { all[$0].range.location < all[$1].range.location }
        var word = -1, i = 0
        while i < order.count {
            if all[order[i]].space { all[order[i]].word = max(0, word); i += 1; continue }
            var j = i + 1
            while j < order.count, !all[order[j]].space, all[order[j]].line == all[order[i]].line { j += 1 }
            var starts: Set<Int> = []
            if order[i..<j].contains(where: { all[$0].unspaced }) {
                let a = all[order[i]].range.location, b = NSMaxRange(all[order[j - 1]].range)
                starts = WritingSystem.wordStarts((text as NSString).substring(with: NSRange(location: a, length: max(0, b - a))), offset: a)
            }
            for k in i..<j {
                if k == i || starts.contains(all[order[k]].range.location) { word += 1 }
                all[order[k]].word = word
            }
            i = j
        }
    }
}

/// The text as it is shown (upper case, composed accents), and where each of its letters came from.
struct ShownText {
    struct Letter {
        /// Its place in the text as it was typed (UTF-16).
        let range: NSRange
        /// `space`: nothing to see, like the invisible signs that only tell where a line may break.
        var newline = false, space = false, joined = false, unspaced = false
    }
    private(set) var letters: [Letter] = []
    private(set) var units: [UInt16] = []
    /// For each unit of what is shown, the letter it belongs to.
    private(set) var owner: [Int] = []

    init(_ typed: String, _ casing: String) {
        let list = Array(typed)
        // Changing the whole text at once gets context right (the two small Greek sigmas); it is used when no letter becomes two.
        let whole = casing == "upper" ? Array(typed.uppercased()) : (casing == "lower" ? Array(typed.lowercased()) : list)
        var at = 0, i = 0
        while i < list.count {
            var ch = list[i], length = ch.utf16.count, shown: String
            // Typed in a one-line field: \n means a new line.
            if ch == "\\", i + 1 < list.count, list[i + 1] == "n" { ch = "\n"; length = 2; i += 1 }
            var l = Letter(range: NSRange(location: at, length: length))
            if ch.isNewline { l.newline = true; shown = "\n" }
            else if ch == "\t" { l.space = true; shown = "    " }
            else {
                l.space = ch.unicodeScalars.allSatisfy { $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint }
                l.joined = ch.unicodeScalars.contains(where: WritingSystem.joined)
                l.unspaced = ch.unicodeScalars.contains(where: WritingSystem.unspaced)
                shown = whole.count == list.count ? String(whole[i]) : (casing == "upper" ? ch.uppercased() : (casing == "lower" ? ch.lowercased() : String(ch)))
            }
            for u in shown.precomposedStringWithCanonicalMapping.utf16 { units.append(u); owner.append(letters.count) }
            letters.append(l)
            at += length
            i += 1
        }
    }
}

/// Breaks text into lines and lines into clusters.
private struct Setter {
    struct Row {
        var line: CTLine?
        var clusters: [TextLayout.Cluster] = []
        var range = NSRange()
        /// Its letters in what is shown; -1 when it has none.
        var first = 0, last = -1
        /// Where the visible part begins, and how wide it is: without the spaces at the end, and without the tracking behind the last letter.
        var left = 0.0, width = 0.0, air = 0.0
        var soft = false, rtl = false
        /// Where the paragraph starts in what is shown.
        var base = 0, index = 0
    }

    let main: CTFont
    let slanted: Bool
    let style: TextStyle
    /// What a space gets on top of its own width.
    let gap: Double
    private(set) var faces: [TextLayout.Face] = []
    /// How far the letters reach above and below their baseline; measured only when there is a box to fit them in.
    private(set) var high = 0.0, deep = 0.0

    init(main: CTFont, slanted: Bool, style: TextStyle, gap: Double) { self.main = main; self.slanted = slanted; self.style = style; self.gap = gap }

    mutating func rows(_ s: ShownText) -> [Row] {
        var attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): main]
        if style.tracking != 0 {
            attributes[NSAttributedString.Key(kCTKernAttributeName as String)] = style.tracking
            // Spread letters don't grow together.
            attributes[NSAttributedString.Key(kCTLigatureAttributeName as String)] = 0
        }
        if let language = WritingSystem.language(String(decoding: s.units, as: UTF16.self)) { attributes[NSAttributedString.Key(kCTLanguageAttributeName as String)] = language }
        var out: [Row] = [], start = 0
        while true {
            var end = start
            while end < s.units.count, !s.letters[s.owner[end]].newline { end += 1 }
            let n = end - start
            let line = NSMutableAttributedString(string: String(decoding: s.units[start..<end], as: UTF16.self), attributes: attributes)
            if gap != style.tracking {
                for i in start..<end where s.units[i] == 0x20 || s.units[i] == 0xA0 { line.addAttribute(NSAttributedString.Key(kCTKernAttributeName as String), value: gap, range: NSRange(location: i - start, length: 1)) }
            }
            let typesetter = CTTypesetterCreateWithAttributedString(line)
            var at = 0
            repeat {
                var count = n - at
                if style.wrap > 0, count > 0 {
                    count = min(count, max(1, CTTypesetterSuggestLineBreak(typesetter, at, style.wrap + max(0, style.tracking))))
                    // Never through the middle of a letter.
                    while at + count < n, s.owner[start + at + count] == s.owner[start + at + count - 1] { count += 1 }
                }
                var r = Row()
                r.base = start
                r.index = out.count
                r.soft = at + count < n
                let a = start + at < s.owner.count ? s.letters[s.owner[start + at]].range.location : s.letters.last.map { NSMaxRange($0.range) } ?? 0
                r.range = NSRange(location: a, length: 0)
                if count > 0 {
                    r.first = s.owner[start + at]
                    r.last = s.owner[start + at + count - 1]
                    r.range.length = NSMaxRange(s.letters[r.last].range) - a
                    r.line = CTTypesetterCreateLine(typesetter, CFRange(location: at, length: count))
                }
                fill(&r, s)
                out.append(r)
                at += count
            } while at < n
            if end >= s.units.count { return out }
            start = end + 1
        }
    }

    /// The same line with its gaps opened until it is as wide as the block. A single word stays as it is.
    mutating func justified(_ r: Row, to width: Double, _ s: ShownText) -> Row {
        guard let line = r.line, width > r.width else { return r }
        let inside = r.clusters.sorted { $0.range.location < $1.range.location }.drop { $0.space }.reversed().drop { $0.space }
        guard inside.contains(where: { $0.space || $0.unspaced }), let wide = CTLineCreateJustifiedLine(line, 1, width + r.air) else { return r }
        var out = r
        out.line = wide
        out.clusters = []
        fill(&out, s)
        return out
    }

    private mutating func face(_ f: CTFont) -> Int {
        if let i = faces.firstIndex(where: { CFEqual($0.font, f) }) { return i }
        let traits = CTFontGetSymbolicTraits(f), color = traits.contains(.traitColorGlyphs)
        let leans = CFEqual(f, main) ? slanted : traits.contains(.traitItalic) || CTFontGetSlantAngle(f) != 0
        faces.append(TextLayout.Face(font: f, color: color, slant: style.italic && !leans && !color ? tan(12 * Double.pi / 180) : 0))
        return faces.count - 1
    }

    private mutating func fill(_ r: inout Row, _ s: ShownText) {
        guard let line = r.line else { return }
        var pen = 0.0, made: [Int: Int] = [:], owners: [Int] = [], extra: [Double] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let n = CTRunGetGlyphCount(run)
            guard n > 0, let any = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { continue }
            let f = face(any as! CTFont), rtl = CTRunGetStatus(run).contains(.rightToLeft)
            var ids = [CGGlyph](repeating: 0, count: n), places = [CGPoint](repeating: .zero, count: n), steps = [CGSize](repeating: .zero, count: n), from = [CFIndex](repeating: 0, count: n)
            CTRunGetGlyphs(run, CFRange(), &ids)
            CTRunGetPositions(run, CFRange(), &places)
            CTRunGetAdvances(run, CFRange(), &steps)
            CTRunGetStringIndices(run, CFRange(), &from)
            var own = steps
            if style.tracking != 0 || gap != 0 { CTFontGetAdvancesForGlyphs(faces[f].font, .horizontal, ids, &own, n) }
            if style.pad != nil, !faces[f].color {
                var boxes = [CGRect](repeating: .zero, count: n)
                CTFontGetBoundingRectsForGlyphs(faces[f].font, .horizontal, ids, &boxes, n)
                for (b, p) in zip(boxes, places) where !b.isEmpty { high = max(high, b.maxY + p.y); deep = max(deep, -b.minY - p.y) }
            }
            for i in 0..<n {
                let glyph = TextLayout.Glyph(id: ids[i], face: f, x: places[i].x, y: places[i].y), step = Double(steps[i].width), o = s.owner[min(r.base + from[i], s.owner.count - 1)]
                if let k = made[o] {
                    r.clusters[k].glyphs.append(glyph)
                    r.clusters[k].width += step
                    extra[k] += step - Double(own[i].width)
                } else {
                    let l = s.letters[o]
                    made[o] = r.clusters.count
                    owners.append(o)
                    extra.append(step - Double(own[i].width))
                    r.clusters.append(TextLayout.Cluster(range: l.range, line: r.index, x: pen, width: step, glyphs: [glyph], space: l.space, rtl: rtl, joined: l.joined, unspaced: l.unspaced))
                }
                pen += step
            }
        }
        for (k, e) in extra.enumerated() where abs(e - style.tracking) < abs(e) { r.clusters[k].air = style.tracking }
        if owners.isEmpty {
            owners = [r.first]
            r.clusters = [TextLayout.Cluster(range: r.range, line: r.index, x: 0, width: 0, glyphs: [], space: true, rtl: false, joined: false, unspaced: false)]
        }
        // A letter without a sign of its own belongs to the one before it: the second half of a ligature, or something invisible.
        let order = owners.indices.sorted { owners[$0] < owners[$1] }
        for (j, k) in order.enumerated() {
            let from = s.letters[j == 0 ? r.first : owners[k]].range.location, to = s.letters[j + 1 < order.count ? owners[order[j + 1]] - 1 : r.last].range
            r.clusters[k].range = NSRange(location: from, length: max(0, NSMaxRange(to) - from))
        }
        var seen = r.clusters.sorted { $0.range.location < $1.range.location }
        // The first letter with a direction decides where the line begins.
        r.rtl = seen.first { !$0.space }?.rtl ?? false
        // Spaces at the end don't count, or centered lines would lean to one side.
        while seen.last?.space == true { seen.removeLast() }
        guard let x0 = seen.map(\.x).min(), let last = seen.max(by: { $0.right < $1.right }) else { return }
        r.left = x0
        r.width = max(0, last.right - x0)
        r.air = last.air
    }
}

/// What the layout has to know about writing systems.
enum WritingSystem {
    /// Arabic and its relatives, where letters are written together.
    static func joined(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x0600...0x07FF, 0x0840...0x08FF, 0x1800...0x18AF, 0xFB50...0xFDFF, 0xFE70...0xFEFC, 0x1E900...0x1E95F: return true
        default: return false
        }
    }

    /// Written without spaces between words: Chinese, Japanese, Thai, Lao, Khmer, Burmese.
    static func unspaced(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3000...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x323AF: return true
        default: return false
        }
    }

    /// The language of a text with Chinese characters. They look different in Chinese, Japanese and Korean, so it decides which font stands in for them.
    static func language(_ text: String) -> String? {
        var east = String.UnicodeScalarView(), han = false
        for u in text.unicodeScalars {
            switch u.value {
            case 0x3400...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: han = true; east.append(u)
            case 0x1100...0x11FF, 0x3000...0x31FF, 0xAC00...0xD7AF: east.append(u)
            default: break
            }
        }
        guard han, let best = CFStringTokenizerCopyBestStringLanguage(String(east) as CFString, CFRange(location: 0, length: east.reduce(0) { $0 + UTF16.width($1) })) as String? else { return nil }
        return ["ja", "ko", "zh-Hans", "zh-Hant"].contains(best) ? best : nil
    }

    /// Where the system's dictionary finds new words in text without spaces. Punctuation stays with the word before it.
    static func wordStarts(_ text: String, offset: Int) -> Set<Int> {
        let ns = text as NSString
        guard let t = CFStringTokenizerCreate(nil, text as CFString, CFRange(location: 0, length: ns.length), kCFStringTokenizerUnitWord, nil) else { return [] }
        var out: Set<Int> = []
        while CFStringTokenizerAdvanceToNextToken(t) != [] {
            let r = CFStringTokenizerGetCurrentTokenRange(t)
            guard r.location != kCFNotFound, r.location < ns.length else { break }
            let first = ns.substring(with: ns.rangeOfComposedCharacterSequence(at: r.location)).unicodeScalars.first
            if let f = first, !CharacterSet.punctuationCharacters.contains(f), !CharacterSet.symbols.contains(f) { out.insert(offset + r.location) }
        }
        return out
    }
}
