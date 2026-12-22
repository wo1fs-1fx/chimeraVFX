import AppKit
import QuartzCore

/// A layer that changes at once, without fading by itself.
class QuietLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { nil }
}
private final class QuietText: CATextLayer {
    override func action(forKey event: String) -> CAAction? { nil }
}
private final class QuietShape: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { nil }
}

/// Symbols as pictures for layers.
@MainActor
enum Glyphs {
    private static var made: [String: CGImage] = [:]

    static func image(_ symbol: String, _ size: CGFloat, _ color: NSColor, weight: NSFont.Weight = .medium, scale: CGFloat = 2) -> CGImage? {
        let key = "\(symbol) \(size) \(weight.rawValue) \(scale) \(color)"
        if let i = made[key] { return i }
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        guard let n = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return nil }
        let w = Int((n.size.width * scale).rounded(.up)), h = Int((n.size.height * scale).rounded(.up))
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        n.draw(in: NSRect(origin: .zero, size: n.size))
        NSGraphicsContext.restoreGraphicsState()
        let i = c.makeImage()
        made[key] = i
        return i
    }
}

/// One card of the grid, made of layers so that hundreds scroll smoothly. Faces are used again for other cards.
@MainActor
final class CardFace {
    /// Below the picture: the gap, and the line with the name.
    static let caption: CGFloat = 20
    static let round: CGFloat = 6

    let root = QuietLayer()
    private let ground = QuietLayer(), still = QuietLayer(), moving = QuietLayer(), before = QuietLayer(), cut = QuietLayer(), line = QuietLayer(), edge = QuietLayer(), glyph = QuietLayer(), star = QuietLayer(), done = QuietLayer(), pill = QuietLayer()
    private let name = QuietText(), badge = QuietText(), value = QuietText(), valuePill = QuietLayer()
    private let used = QuietShape(), aside = QuietShape(), ends = QuietShape()

    private(set) var card: Card?
    private(set) var shape = CardShelf.Shape.cards
    private var scale: CGFloat = 2
    /// Where the picture is, in the face.
    private(set) var frame = CGRect.zero

    var over = false { didSet { if over != oldValue { dress() } } }
    var chosen = false { didSet { if chosen != oldValue { dress() } } }
    /// The grid has the focus: the selection is brighter.
    var focused = false { didSet { if focused != oldValue, chosen { dress() } } }
    var favorite = false { didSet { if favorite != oldValue { dress() } } }
    var missing = false { didSet { if missing != oldValue { dress() } } }

    init() {
        for l in [ground, still, moving, before, aside, ends, line, used, glyph, pill, valuePill, edge, star, done] { root.addSublayer(l) }
        root.addSublayer(name)
        pill.addSublayer(badge)
        valuePill.addSublayer(value)
        ground.backgroundColor = Theme.raised.cgColor
        for l in [ground, still, moving, before, edge, aside] { l.cornerRadius = CardFace.round; l.cornerCurve = .continuous }
        for l in [still, moving, before, aside] { l.masksToBounds = true; l.contentsGravity = .resizeAspectFill; l.isHidden = true }
        for l in [glyph, star, done] { l.contentsGravity = .center }
        before.mask = cut
        cut.backgroundColor = .black
        line.backgroundColor = NSColor.white.cgColor
        line.shadowOpacity = 0.6; line.shadowRadius = 1.5; line.shadowOffset = .zero
        for l in [line, valuePill, star, done, used, ends] { l.isHidden = true }
        for p in [pill, valuePill] { p.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor; p.cornerRadius = 4 }
        star.cornerRadius = 11
        done.backgroundColor = Theme.accent.cgColor; done.cornerRadius = 13
        used.fillColor = nil; used.lineWidth = 2; used.strokeColor = Theme.accent.cgColor; used.lineCap = .round
        aside.fillColor = Theme.void.faded(0.7).cgColor
        ends.fillColor = nil; ends.lineWidth = 2; ends.strokeColor = Theme.accentBright.cgColor; ends.lineJoin = .round; ends.lineCap = .round
    }

    // MARK: Content

    func show(_ c: Card, _ s: CardShelf.Shape, in r: CGRect, scale k: CGFloat) {
        let same = card == c && shape == s && scale == k && root.frame.size == r.size
        root.frame = r
        guard !same else { return }
        if card?.id != c.id { picture = nil; moving.isHidden = true; before.isHidden = true; line.isHidden = true; valuePill.isHidden = true; done.isHidden = true; marks = []; part = nil; over = false }
        card = c; shape = s; scale = k
        for l in [name, badge, value] { l.contentsScale = k }
        for l in [glyph, star, done] { l.contentsScale = k }
        layout()
        dress()
    }

    private func layout() {
        let b = root.bounds
        switch shape {
        case .cards: frame = CGRect(x: 0, y: 0, width: b.width, height: b.height - CardFace.caption)
        case .tiles: frame = CGRect(x: 0, y: 0, width: b.width, height: b.height)
        case .rows: frame = CGRect(x: 4, y: 4, width: ((b.height - 8) * 16 / 9).rounded(), height: b.height - 8)
        }
        for l in [ground, still, moving, before, aside, ends] { l.frame = frame }
        edge.frame = shape == .rows ? b : frame
        cut.frame = CGRect(x: 0, y: 0, width: 0, height: frame.height)
        glyph.frame = shape == .tiles ? CGRect(x: 0, y: 5, width: frame.width, height: frame.height - 21) : frame
        star.frame = CGRect(x: frame.maxX - 26, y: frame.minY + 4, width: 22, height: 22)
        done.frame = CGRect(x: frame.midX - 13, y: frame.midY - 13, width: 26, height: 26)
        used.frame = frame
        drawPart()
        guard let card else { return }
        switch shape {
        case .cards:
            name.frame = CGRect(x: 1, y: frame.maxY + 4, width: b.width - 2, height: 15)
            name.alignmentMode = .left
        case .tiles:
            name.frame = CGRect(x: 1, y: b.height - 16, width: b.width - 2, height: 13)
            name.alignmentMode = .center
        case .rows:
            name.frame = CGRect(x: frame.maxX + 8, y: (b.height - 15) / 2, width: max(10, b.width - frame.maxX - (card.badge.isEmpty ? 16 : 62)), height: 16)
            name.alignmentMode = .left
        }
        writeBadge()
        drawMarks()
    }

    /// How long a file is, or the part of it that is marked.
    private func writeBadge() {
        guard let card else { return }
        let b = root.bounds, text = part?.length ?? card.badge
        write(badge, text, shape == .rows ? 11 : 10, 500, part != nil ? Theme.accentBright : (shape == .rows ? Theme.text3 : .white), digits: true)
        let w = text.isEmpty ? 0 : ceil(badge.preferredFrameSize().width)
        if shape == .rows {
            pill.backgroundColor = nil
            pill.frame = CGRect(x: b.width - w - 8, y: (b.height - 14) / 2, width: w, height: 14)
            badge.frame = pill.bounds
        } else {
            pill.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
            pill.frame = CGRect(x: frame.maxX - w - 12, y: frame.maxY - 20, width: w + 8, height: 16)
            badge.frame = CGRect(x: 4, y: 1.5, width: w, height: 14)
        }
        pill.isHidden = text.isEmpty
    }

    private func write(_ l: CATextLayer, _ s: String, _ size: CGFloat, _ weight: Double, _ color: NSColor, digits: Bool = false) {
        let f = digits ? Theme.digits(size, .medium) : Theme.font(size, weight)
        l.string = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color])
    }

    /// The name, shortened to its room: file names in the middle, because what tells them apart is often at the end.
    private func writeName() {
        guard let card else { return }
        let size: CGFloat = [.tiles: 9.5, .rows: 12][shape] ?? 11, weight: Double = shape == .rows ? 500 : 520, room = name.frame.width
        if fitted.name != card.name || fitted.room != room || fitted.size != size {
            let f = Theme.font(size, weight)
            func wide(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
            var s = card.name
            if wide(s) > room {
                let all = Array(s)
                func short(_ n: Int) -> String { card.isFile ? String(all.prefix((n + 1) / 2)) + "…" + String(all.suffix(n / 2)) : String(all.prefix(n)) + "…" }
                var lo = 0, hi = all.count
                while lo < hi { let m = (lo + hi + 1) / 2; if wide(short(m)) <= room { lo = m } else { hi = m - 1 } }
                s = short(lo)
            }
            fitted = (card.name, room, size, s)
        }
        write(name, fitted.text, size, weight, missing ? Theme.warn : (chosen || over ? Theme.text : Theme.text2))
    }
    private var fitted: (name: String, room: CGFloat, size: CGFloat, text: String) = ("", 0, 0, "")

    /// How it looks in its state: under the pointer, selected, a favorite, missing.
    private func dress() {
        guard let card else { return }
        let tile = shape == .tiles, row = shape == .rows
        writeName()
        ground.backgroundColor = (tile && over ? Theme.hover : Theme.raised).cgColor
        root.backgroundColor = row ? (chosen ? Theme.wash : (over ? Theme.hover.faded(0.5) : .clear)).cgColor : nil
        root.cornerRadius = row ? 5 : 0
        edge.borderWidth = row ? 0 : (chosen ? 2 : (over ? 1 : 0))
        edge.borderColor = (chosen ? (focused ? Theme.accent : Theme.accent.faded(0.75)) : Theme.edgeHover).cgColor
        // The picture of a file that is gone may still be there.
        still.opacity = missing ? 0.3 : 1
        glyph.contents = picture != nil && !missing ? nil : (missing ? Glyphs.image("questionmark.folder", row ? 13 : 20, Theme.warn, scale: scale)
            : Glyphs.image(card.symbol, tile ? 17 : (row ? 11 : 18), tile ? (over || chosen ? Theme.accentBright : Theme.text) : Theme.text3.faded(0.5), weight: tile ? .regular : .light, scale: scale))
        star.isHidden = tile || !(favorite || over) || card.isFile
        star.backgroundColor = (over ? NSColor.black.withAlphaComponent(0.55) : .clear).cgColor
        star.contents = Glyphs.image(favorite ? "star.fill" : "star", 10.5, favorite ? Theme.warn : .white, weight: .semibold, scale: scale)
        star.shadowOpacity = favorite && !over ? 0.7 : 0; star.shadowRadius = 2; star.shadowOffset = .zero
    }

    /// Where clicks favor the card, while the star shows.
    var starFrame: CGRect? { star.isHidden ? nil : star.frame.insetBy(dx: -3, dy: -3) }
    var nameFrame: CGRect { name.frame }

    /// The still picture. A new one fades in.
    private(set) var picture: CGImage?
    func show(_ i: CGImage?, fading: Bool = false) {
        guard i !== picture else { return }
        let first = picture == nil
        picture = i
        still.contents = i
        still.isHidden = i == nil
        if fading, i != nil {
            let a = CABasicAnimation(keyPath: first ? "opacity" : "contents")
            a.fromValue = first ? 0 : still.presentation()?.contents
            a.duration = 0.18
            still.add(a, forKey: "arrive")
        }
        if first != (i == nil) { dress() }
    }

    // MARK: Coming to life

    /// A frame of the moving picture, or nil to go back to the still one.
    func move(_ i: CGImage?) {
        moving.contents = i
        moving.isHidden = i == nil
    }

    /// The picture without the effect, from the left edge to `x` (0…1). nil takes it away.
    func compare(_ i: CGImage?, _ x: CGFloat) {
        before.isHidden = i == nil
        if before.contents == nil || i == nil || (before.contents as AnyObject) !== (i as AnyObject) { before.contents = i }
        let at = (frame.width * x).rounded()
        cut.frame = CGRect(x: 0, y: 0, width: at, height: frame.height)
        mark(i == nil ? nil : x)
    }

    /// The line under the pointer.
    func mark(_ x: CGFloat?) {
        line.isHidden = x == nil
        if let x { line.frame = CGRect(x: frame.minX + min(frame.width - 1, max(0, (frame.width * x).rounded())), y: frame.minY, width: 1, height: frame.height) }
    }

    /// Words over the picture, at the lower left: a setting and its value, a time.
    func note(_ s: String?) {
        valuePill.isHidden = s == nil
        guard let s else { return }
        write(value, s, 10, 550, .white)
        let w = min(ceil(value.preferredFrameSize().width), frame.width - 16)
        valuePill.frame = CGRect(x: frame.minX + 4, y: frame.maxY - 20, width: w + 8, height: 16)
        value.frame = CGRect(x: 4, y: 1.5, width: w, height: 14)
    }

    /// The parts of a file that the timeline uses, 0…1: a line along the lower edge.
    var marks: [ClosedRange<Double>] = [] { didSet { if marks != oldValue { drawMarks() } } }
    private func drawMarks() {
        used.isHidden = marks.isEmpty
        let p = CGMutablePath(), air: CGFloat = shape == .rows ? 3 : 5, w = frame.width - air * 2, y = frame.height - 2
        for m in marks {
            let a = air + CGFloat(m.lowerBound) * w, b = max(a + 2, air + CGFloat(m.upperBound) * w)
            p.move(to: CGPoint(x: a, y: y)); p.addLine(to: CGPoint(x: b, y: y))
        }
        used.path = p
    }

    /// The part of a file that is marked for use: the rest steps back.
    struct Part: Equatable { let range: ClosedRange<Double>; let length: String }
    var part: Part? { didSet { if part != oldValue { drawPart(); writeBadge() } } }
    private func drawPart() {
        aside.isHidden = part == nil
        ends.isHidden = part == nil
        guard let r = part?.range else { return }
        let w = frame.width, h = frame.height, a = min(w - 4, (w * r.lowerBound).rounded()), b = max(a + 4, (w * r.upperBound).rounded()), dark = CGMutablePath(), p = CGMutablePath()
        dark.addRect(CGRect(x: 0, y: 0, width: a, height: h))
        dark.addRect(CGRect(x: b, y: 0, width: w - b, height: h))
        aside.path = dark
        for (x, foot) in [(a + 1, min(5, b - a - 2)), (b - 1, -min(5, b - a - 2))] {
            p.move(to: CGPoint(x: x + foot, y: 1)); p.addLine(to: CGPoint(x: x, y: 1)); p.addLine(to: CGPoint(x: x, y: h - 1)); p.addLine(to: CGPoint(x: x + foot, y: h - 1))
        }
        ends.path = p
    }

    /// Says that it was used: a check mark comes and goes.
    func flash() {
        done.contents = Glyphs.image("checkmark", 12, Theme.accentInk, weight: .bold, scale: scale)
        done.isHidden = false
        done.opacity = 0
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, 1, 1, 0]; a.keyTimes = [0, 0.14, 0.7, 1]
        let s = CAKeyframeAnimation(keyPath: "transform.scale")
        s.values = [0.6, 1.08, 1, 1]; s.keyTimes = [0, 0.14, 0.24, 1]
        let g = CAAnimationGroup()
        g.animations = [a, s]
        g.duration = 0.85
        done.add(g, forKey: "flash")
    }

    /// Back to standing still.
    func rest() {
        move(nil)
        compare(nil, 0)
        note(nil)
    }

    /// The picture for a drag, as large as it is on screen.
    func dragImage() -> NSImage? {
        guard let i = picture ?? (glyph.contents.map { $0 as! CGImage }) else { return nil }
        let w: CGFloat = picture == nil ? CGFloat(i.width) / scale : min(120, frame.width), h = picture == nil ? CGFloat(i.height) / scale : w * 9 / 16
        return NSImage(size: NSSize(width: w, height: h), flipped: false) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.clip()
            let k = max(r.width / CGFloat(i.width), r.height / CGFloat(i.height)), size = CGSize(width: CGFloat(i.width) * k, height: CGFloat(i.height) * k)
            c.draw(i, in: CGRect(x: r.midX - size.width / 2, y: r.midY - size.height / 2, width: size.width, height: size.height))
            return true
        }
    }
}

extension Card {
    var isFile: Bool { if case .media = item { return true }; return false }
}
