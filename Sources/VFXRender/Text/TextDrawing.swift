import CoreGraphics
import CoreText
import Foundation
import Metal
import VFXCore

/// Draws text clips. All measures are composition pixels from the top left corner of the text block, y down.
public enum TextDrawing {
    /// The size of the text block. It depends on the resting text only, so it doesn't change while letters are animated.
    /// With a wrap width the block is exactly that wide, whatever the text says.
    public static func size(_ v: ParamValues) -> Vec2 { TextLayout.of(v).size }

    /// Every font family on this Mac with its weights, the one that comes with the app first. The first call takes
    /// about a quarter of a second, so make it away from the main thread; later ones return at once.
    public static func fonts() -> [FontFamily] { TextFonts.all() }

    /// What is wrong with a text's settings, in words; nil when all is well.
    public static func problem(_ v: ParamValues) -> String? {
        guard TextLayout.of(v).missingFont else { return nil }
        return "The font “\(v.text("font"))” is not on this Mac, so \(TextFonts.bundled) stands in. Install it or choose another font."
    }

    // MARK: Editing

    /// A letter and where it is: usually one character, more where they are drawn as one sign (emoji, ligatures).
    public struct Letter: Sendable, Hashable {
        /// Its place in the text as it was typed (UTF-16, as NSString counts).
        public let range: NSRange
        /// The space it takes. New lines have no width.
        public let rect: CGRect
        public let line: Int
        /// It is read from right to left: a cursor before it stands at its right edge.
        public let rightToLeft: Bool
    }

    /// Where the letters stand at rest, in reading order.
    public static func layout(_ v: ParamValues) -> [Letter] { letters(TextLayout.of(v)) }

    private static func letters(_ t: TextLayout) -> [Letter] {
        var out: [Letter] = []
        let text = t.style.text as NSString
        for (i, l) in t.lines.enumerated() {
            let top = l.baseline - t.cap - t.room, height = t.cap + 2 * t.room
            for c in t.clusters[l.clusters].sorted(by: { $0.range.location < $1.range.location }) {
                out.append(Letter(range: c.range, rect: CGRect(x: c.x, y: top, width: c.width, height: height), line: i, rightToLeft: c.rtl))
            }
            // What is between this line and the next is the new line itself.
            let end = NSMaxRange(l.range), next = i + 1 < t.lines.count ? t.lines[i + 1].range.location : text.length
            if next > end { out.append(Letter(range: NSRange(location: end, length: next - end), rect: CGRect(x: l.rtl ? l.x : l.x + l.width, y: top, width: 0, height: height), line: i, rightToLeft: l.rtl)) }
        }
        return out
    }

    /// Where a text cursor stands before the character at `index` (UTF-16): a line without width.
    public static func caret(_ v: ParamValues, at index: Int) -> CGRect {
        let t = TextLayout.of(v)
        return caret(t, at: index)
    }

    private static func caret(_ t: TextLayout, at index: Int) -> CGRect {
        let list = letters(t)
        func stand(_ l: Letter, _ part: Double) -> CGRect {
            CGRect(x: l.rect.minX + l.rect.width * CGFloat(l.rightToLeft ? 1 - part : part), y: l.rect.minY, width: 0, height: l.rect.height)
        }
        if let l = list.first(where: { NSMaxRange($0.range) > index }) { return stand(l, (Double(index - l.range.location) / Double(max(1, l.range.length))).clamped(0, 1)) }
        // At the very end: after the last letter, or on the empty line that a new line opened.
        guard let line = t.lines.last else { return .zero }
        if let l = list.last, l.line == t.lines.count - 1 {
            var r = stand(l, 1)
            r.origin.x -= l.rightToLeft ? 0 : t.style.tracking
            return r
        }
        return CGRect(x: line.x, y: line.baseline - t.cap - t.room, width: 0, height: t.cap + 2 * t.room)
    }

    /// The place in the text (UTF-16) that is closest to a point: where a click puts the cursor.
    public static func index(_ v: ParamValues, at p: CGPoint) -> Int {
        let t = TextLayout.of(v)
        guard let line = t.lines.indices.min(by: { abs(t.lines[$0].baseline - t.cap / 2 - p.y) < abs(t.lines[$1].baseline - t.cap / 2 - p.y) }) else { return 0 }
        let row = letters(t).filter { $0.line == line }
        guard let l = row.min(by: { max($0.rect.minX - p.x, p.x - $0.rect.maxX) < max($1.rect.minX - p.x, p.x - $1.rect.maxX) }) else { return t.lines[line].range.location }
        let after = (p.x > l.rect.midX) != l.rightToLeft
        return after && l.rect.width > 0 ? NSMaxRange(l.range) : l.range.location
    }

    // MARK: Drawing

    static func picture(_ v: ParamValues, size: Vec2, density d: Double, _ ctx: FrameContext) throws -> Picture {
        let painter = try InkPainter.shared.get(), t = TextLayout.of(v), motion = TextMotion(v)
        let w = max(1, Int((size.x * d).rounded())), h = max(1, Int((size.y * d).rounded()))
        let density = Vec2(Double(w) / size.x, Double(h) / size.y)

        // Colors and the outline.
        var look = InkColors()
        let hollow = v.bool("strokeOnly"), color = v.color("color"), edge = v.color("strokeColor")
        if !hollow { look.fill(color, v.color("fill2"), angle: v["fillAngle"], across: t.extent, density: density) }
        look.ramp.w = Float(color.a.clamped(0, 1))
        look.line = InkColors.color(edge)
        look.box = InkColors.color(v.color("boxColor"))
        var outline = edge.a > 0.001 && v["strokeWidth"].isFinite ? v["strokeWidth"].clamped(0, 2000) : 0
        // Hollow letters without a thickness would be invisible.
        if hollow { outline = max(outline, 1, t.style.size * 0.012) }
        look.frame.w = outline > 0 ? 1 : 0

        // The letters, in one piece at rest.
        let by = v.text("animBy"), still = motion.isResting
        let pieces = still || motion.isGone ? [] : TextMotion.pieces(t, by: by), turns = motion.turns(pieces, t, by: by)
        let states = turns.list.map { motion.state(turn: $0, last: turns.last) }
        var groups: [InkPainter.Group] = []
        if !motion.isGone {
            let cut = Cut(by: still ? nil : by, loose: motion.tracking != 0)
            let set = try sprites(t, cut, pieces, motion, outline: outline, density: density, painter)
            var g = InkPainter.Group(sheet: set.sheet)
            func add(_ i: Int, _ change: (inout InkPlace) -> Void) {
                if var p = set.sheet.placed(i) { change(&p); if p.move.z > 0.0005, p.more.x > 0.0005 { g.letters.append(p) } }
                if var p = set.sheet.placed(i, sign: true) { change(&p); if p.move.z > 0.0005, p.more.x > 0.0005 { g.signs.append(p) } }
            }
            let slides = still ? [] : motion.slides(t, pieces, states)
            for (i, a) in set.atoms.enumerated() {
                if still { add(i) { _ in }; continue }
                add(i) { motion.move(&$0, states[a.piece], pivot: pieces[a.piece].pivot, slide: slides[a.first], density: density) }
            }
            if !t.cursor.isEmpty {
                let home = TextDrawing.cursor(t, nil, states, turns.list, motion.order), now = still ? home : TextDrawing.cursor(t, pieces, states, turns.list, motion.order)
                add(set.atoms.count) { $0.move.x = Float((now.x - home.x) * density.x); $0.move.y = Float((now.y - home.y) * density.y) }
            }
            groups.append(g)
        }
        let boxes = look.box.w > 0 ? try TextDrawing.boxes(v, t, by, pieces, states, motion, density, painter) : []
        let most = ctx.project.comps.map { Double(max($0.width, $0.height)) }.max() ?? 4096
        return painter.paint(boxes + groups, look, width: w, height: h, density: d, layered: outline > 0 || !boxes.isEmpty, most: most * density.x, ctx)
    }

    // MARK: Sprites

    /// How the text is taken apart.
    private struct Cut: Hashable {
        /// By which pieces; nil when it rests and is drawn in one go.
        let by: String?
        /// Every letter on its own, because the spacing changes.
        let loose: Bool
    }
    private struct Atom { let piece: Int; let first: Int }
    private final class Sprites { let sheet: InkSheet; let atoms: [Atom]; init(_ s: InkSheet, _ a: [Atom]) { sheet = s; atoms = a } }

    private struct Key: Hashable { let style: TextStyle; let cut: Cut?; let outline: Double; let density: Vec2; let detail: Double; let levels: Int; var lines: [Int] = []; var round = 0.0 }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [Key: (set: Sprites, used: Int)] = [:]
    nonisolated(unsafe) private static var clock = 0

    /// Sprites are kept, so an animated text is drawn by the CPU only once.
    private static func keep(_ k: Key, _ make: () throws -> Sprites) rethrows -> Sprites {
        lock.lock()
        clock += 1
        if var hit = kept[k] { hit.used = clock; kept[k] = hit; lock.unlock(); return hit.set }
        lock.unlock()
        let made = try make()
        lock.lock(); defer { lock.unlock() }
        kept[k] = (made, clock)
        var total = kept.values.reduce(0) { $0 + $1.set.sheet.bytes }
        if kept.count > 96 || total > 320 << 20 {
            for (old, e) in kept.sorted(by: { $0.value.used < $1.value.used }) where old != k && (kept.count > 64 || total > 200 << 20) { total -= e.set.sheet.bytes; kept[old] = nil }
        }
        return made
    }

    /// The letters as sprites, and the typing cursor as the last one.
    private static func sprites(_ t: TextLayout, _ cut: Cut, _ pieces: [TextMotion.Piece], _ m: TextMotion, outline: Double, density: Vec2, _ painter: InkPainter) throws -> Sprites {
        var detail = 1.0, levels = 0
        if cut.by != nil {
            // Fine enough to move by fractions of a pixel and to grow; small versions for shrinking and blurring.
            let small = m.scale.clamped(0.2, 1), blur = m.blur * density.x
            detail = m.scale > 2 ? 8 : 4
            levels = Int(log2(max(1, detail / small / 4, blur * detail / max(small, 0.4) * 0.5)).rounded(.up)).clamped(0, 7)
        }
        return try keep(Key(style: t.style, cut: cut, outline: outline, density: density, detail: detail, levels: levels)) {
            var list: [InkSprite] = [], atoms: [Atom] = [], shapes: [Int: CGPath] = [:]
            if cut.by == nil {
                list.append(sprite(t, t.clusters.flatMap(\.glyphs), &shapes))
                atoms.append(Atom(piece: 0, first: 0))
            } else {
                for (i, p) in pieces.enumerated() {
                    // A piece is one sprite, so letters that overlap don't show through each other while it fades. With changing
                    // spacing every letter is one, except where they are written together.
                    var runs: [[Int]] = []
                    for c in p.clusters {
                        let a = t.clusters[c]
                        if let last = runs.last?.last.map({ t.clusters[$0] }), !cut.loose || (last.joined && a.joined && last.word == a.word) { runs[runs.count - 1].append(c) } else { runs.append([c]) }
                    }
                    for r in runs {
                        list.append(sprite(t, r.flatMap { t.clusters[$0].glyphs }, &shapes))
                        atoms.append(Atom(piece: i, first: r.min() ?? 0))
                    }
                }
            }
            if !t.cursor.isEmpty {
                let home = cursor(t, nil, [], [], "")
                list.append(sprite(t, t.cursor.map { TextLayout.Glyph(id: $0.id, face: $0.face, x: $0.x + home.x, y: $0.y + home.y) }, &shapes))
            }
            return Sprites(try InkSheet(list, density: density, outline: outline, detail: detail, levels: levels, painter: painter), atoms)
        }
    }

    private static func sprite(_ t: TextLayout, _ glyphs: [TextLayout.Glyph], _ shapes: inout [Int: CGPath]) -> InkSprite {
        var s = InkSprite(), paths: [Int: CGMutablePath] = [:]
        for g in glyphs {
            let f = t.faces[g.face]
            if f.color {
                var id = g.id, box = CGRect.zero
                CTFontGetBoundingRectsForGlyphs(f.font, .default, &id, &box, 1)
                guard !box.isEmpty else { continue }
                s.signs.append(InkSprite.Sign(font: f.font, glyph: g.id, at: CGPoint(x: g.x, y: g.y)))
                s.bounds = s.bounds.union(CGRect(x: g.x + box.minX, y: g.y - box.maxY, width: box.width, height: box.height))
                continue
            }
            let k = g.face << 16 | Int(g.id)
            guard let p = shapes[k] ?? CTFontCreatePathForGlyph(f.font, g.id, nil) else { continue }
            shapes[k] = p
            // Leaning around the middle of the capitals keeps slanted text where the upright one is.
            let place = CGAffineTransform(a: 1, b: 0, c: f.slant, d: -1, tx: g.x - f.slant * t.cap / 2, ty: g.y)
            let all = paths[g.face] ?? CGMutablePath()
            paths[g.face] = all
            all.addPath(p, transform: place)
        }
        for (_, p) in paths.sorted(by: { $0.key < $1.key }) where !p.isEmpty {
            s.paths.append(p)
            s.bounds = s.bounds.union(p.boundingBox)
        }
        return s
    }

    /// Where the typing cursor stands: behind the newest letter, or before it when the text is written backward. Without pieces, at the end of the text.
    private static func cursor(_ t: TextLayout, _ pieces: [TextMotion.Piece]?, _ states: [TextMotion.State], _ turns: [Int], _ order: String) -> Vec2 {
        guard let pieces else {
            let c = caret(t, at: (t.style.text as NSString).length)
            return Vec2(Double(c.minX) - (t.lines.last?.rtl == true ? t.cursorWidth : 0), t.lines.last?.baseline ?? 0)
        }
        let shown = pieces.indices.filter { states[$0].show >= 0.5 }, back = order == "backward"
        guard let k = back ? shown.first : shown.last else {
            // Nothing yet: where the first letter to come will stand.
            guard let p = back ? pieces.last : pieces.first, let i = back ? p.clusters.last : p.clusters.first else { return cursor(t, nil, [], [], "") }
            let c = t.clusters[i], start = c.rtl != back
            return Vec2(start ? c.x + c.width - (c.rtl ? t.cursorWidth : 0) : c.x - (back ? t.cursorWidth : 0), t.lines[c.line].baseline)
        }
        guard let i = back ? pieces[k].clusters.first : pieces[k].clusters.last else { return .zero }
        let c = t.clusters[i], right = c.rtl == back
        return Vec2(right ? c.x + c.width - t.style.tracking : c.x - t.cursorWidth, t.lines[c.line].baseline)
    }

    // MARK: Boxes

    private static func boxes(_ v: ParamValues, _ t: TextLayout, _ by: String, _ pieces: [TextMotion.Piece], _ states: [TextMotion.State], _ m: TextMotion, _ density: Vec2, _ painter: InkPainter) throws -> [InkPainter.Group] {
        let perLine = v.bool("boxPerLine"), round = v["boxRound"].isFinite ? max(0, v["boxRound"]) : 0, inked = t.lines.indices.filter { t.lines[$0].inked }
        guard !inked.isEmpty, !m.isGone else { return [] }
        var out: [InkPainter.Group] = []
        func add(_ lines: [Int], _ show: Double, _ change: (inout InkPlace) -> Void = { _ in }) throws {
            guard show > 0.0005 else { return }
            let moving = m.isResting || by != "all" && by != "line" ? 1.0 : 2
            let set = try keep(Key(style: t.style, cut: nil, outline: 0, density: density, detail: moving, levels: moving > 1 ? 5 : 0, lines: lines + [perLine ? 1 : 0], round: round)) {
                var s = InkSprite()
                let p = TextBox.path(t, lines: Set(lines), perLine: perLine, round: round)
                s.paths = [p]
                s.bounds = p.boundingBox
                return Sprites(try InkSheet([s], density: density, detail: moving, levels: moving > 1 ? 5 : 0, painter: painter), [])
            }
            guard var p = set.sheet.placed(0) else { return }
            change(&p)
            p.move.z = Float(show)
            p.sheet.w = 1
            out.append(InkPainter.Group(sheet: set.sheet, letters: [p]))
        }
        if m.isResting { try add(inked, 1); return out }
        func fade(_ s: TextMotion.State) -> Double { m.opacity + (1 - m.opacity) * s.show }

        // Everything moves together, box and all.
        if by == "all", let p = pieces.first, let s = states.first {
            try add(inked, fade(s)) { m.move(&$0, s, pivot: p.pivot, slide: 0, density: density) }
            return out
        }
        // Otherwise a box is there as soon as something in it is.
        if !perLine { try add(inked, states.map(fade).max() ?? 0); return out }
        var show = [Int: Double]()
        for (p, s) in zip(pieces, states) {
            // Lines that move bring their own box; it grows together with the others when it has arrived.
            if by == "line" { try add([p.line], fade(s)) { m.move(&$0, s, pivot: p.pivot, slide: 0, density: density) } }
            let near = by == "line" ? max(0, 1 - abs(1 - s.place) * 8) : 1
            show[p.line] = max(show[p.line] ?? 0, fade(s) * near)
        }
        // Lines that show equally much share one shape. Drawn over each other, faintest first, every line gets what it should have.
        var below = 0.0
        for k in Set(show.values).sorted() where k > 0 && below < 1 {
            try add(show.filter { $0.value >= k }.keys.sorted(), 1 - (1 - k) / (1 - below))
            below = k
        }
        return out
    }
}

private extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), hi) }
}
