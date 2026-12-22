import AppKit
import VFXCore

/// Words, symbols and patterns for the canvases, worked out once and kept, so that drawing is mostly copying.
/// All canvases of the timeline are flipped (y runs down); pictures made here are already turned to match.
@MainActor
enum Ink {
    /// Pixels per point. Set when the window comes to another display.
    static var scale: CGFloat = 2 { didSet { if scale != oldValue { symbols = [:]; tiles = [:] } } }

    // MARK: Words

    /// `up` and `down` from the baseline.
    struct Line { let text: CTLine; let width: CGFloat; let up: CGFloat; let down: CGFloat }
    private struct LineKey: Hashable { let text: String; let font: NSFont; let color: NSColor }
    private static var lines: [LineKey: Line] = [:]

    static func line(_ s: String, _ font: NSFont, _ color: NSColor) -> Line {
        let key = LineKey(text: s, font: font, color: color)
        if let l = lines[key] { return l }
        let t = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]))
        var up: CGFloat = 0, down: CGFloat = 0
        let l = Line(text: t, width: CGFloat(CTLineGetTypographicBounds(t, &up, &down, nil)).rounded(.up), up: up, down: down)
        // Zooming and playing make many short-lived ones.
        if lines.count > 4000 { lines = [:] }
        lines[key] = l
        return l
    }

    /// Draws a line with its left end and baseline at a point. Longer ones than `width` fade out: into `ground`, which is quickest, or
    /// without one into whatever lies behind them.
    static func draw(_ l: Line, at p: CGPoint, width: CGFloat = .infinity, ground: NSColor? = nil, in c: CGContext) {
        guard width > 0 else { return }
        c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        guard l.width > width else {
            c.textPosition = p
            CTLineDraw(l.text, c)
            return
        }
        let box = CGRect(x: p.x, y: p.y - l.up - 2, width: width, height: l.up + l.down + 4), end = min(max(16, l.up), width)
        guard let ground else {
            let parts = box.divided(atDistance: end, from: .maxXEdge)
            for (part, mask) in [(parts.remainder, nil), (parts.slice, veil)] {
                c.saveGState()
                if let mask { c.clip(to: part, mask: mask) } else { c.clip(to: part) }
                c.textPosition = p
                CTLineDraw(l.text, c)
                c.restoreGState()
            }
            return
        }
        c.saveGState()
        c.clip(to: box)
        c.textPosition = p
        CTLineDraw(l.text, c)
        if let i = fade(ground) { c.draw(i, in: CGRect(x: box.maxX - end, y: p.y - l.up, width: end, height: l.up + l.down)) }
        c.restoreGState()
    }

    // MARK: Symbols

    struct Symbol { let image: CGImage; let size: CGSize }
    private struct SymbolKey: Hashable { let name: String; let size: CGFloat; let weight: CGFloat; let color: NSColor }
    private static var symbols: [SymbolKey: Symbol] = [:]

    static func symbol(_ name: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .semibold) -> Symbol? {
        let key = SymbolKey(name: name, size: size, weight: weight.rawValue, color: color)
        if let s = symbols[key] { return s }
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return nil }
        let w = i.size.width.rounded(.up), h = i.size.height.rounded(.up)
        guard let image = picture(w, h, { _ in i.draw(in: CGRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }) else { return nil }
        let s = Symbol(image: image, size: CGSize(width: w, height: h))
        symbols[key] = s
        return s
    }

    /// Draws a symbol around a point, on whole pixels.
    static func draw(_ s: Symbol?, around p: CGPoint, alpha: CGFloat = 1, in c: CGContext) {
        guard let s else { return }
        let r = CGRect(x: snap(p.x - s.size.width / 2), y: snap(p.y - s.size.height / 2), width: s.size.width, height: s.size.height)
        if alpha < 1 { c.setAlpha(alpha) }
        c.draw(s.image, in: r)
        if alpha < 1 { c.setAlpha(1) }
    }

    /// The nearest whole pixel.
    static func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }

    // MARK: Pictures

    /// A picture `w` by `h` points large, drawn once. It comes out right side up in a flipped canvas, or with `layer` as the contents of a layer.
    static func picture(_ w: CGFloat, _ h: CGFloat, layer: Bool = false, _ draw: (CGContext) -> Void) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let c = CGContext(data: nil, width: max(1, Int((w * scale).rounded(.up))), height: max(1, Int((h * scale).rounded(.up))), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        c.scaleBy(x: scale, y: scale)
        // Drawn unflipped, then shown in a flipped canvas, it would stand on its head: draw it on its head first.
        if !layer { c.translateBy(x: 0, y: h); c.scaleBy(x: 1, y: -1) }
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        draw(c)
        NSGraphicsContext.current = before
        return c.makeImage()
    }

    private enum TileKey: Hashable { case fade(NSColor), stripes(NSColor, CGFloat, CGFloat) }
    private static var tiles: [TileKey: CGImage] = [:]
    private static func tile(_ key: TileKey, _ w: CGFloat, _ h: CGFloat, _ draw: (CGContext) -> Void) -> CGImage? {
        if let t = tiles[key] { return t }
        let t = picture(w, h, draw)
        tiles[key] = t
        return t
    }

    /// From clear to a color, left to right: laid over the end of words that don't fit.
    private static func fade(_ color: NSColor) -> CGImage? {
        tile(.fade(color), 16, 1) { c in
            let space = CGColorSpace(name: CGColorSpace.sRGB)
            if let g = CGGradient(colorsSpace: space, colors: [color.withAlphaComponent(0).cgColor, color.cgColor] as CFArray, locations: [0, 0.85]) {
                c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 16, y: 0), options: [])
            }
        }
    }

    /// From everything to nothing, left to right: what words are drawn through at their end.
    private static let veil: CGImage? = {
        let space = CGColorSpaceCreateDeviceGray()
        guard let c = CGContext(data: nil, width: 64, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let g = CGGradient(colorSpace: space, colorComponents: [1, 1, 0, 1], locations: [0, 0.85], count: 2) else { return nil }
        c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 64, y: 0), options: .drawsAfterEndLocation)
        return c.makeImage()
    }()

    /// Diagonal lines, repeating: adjustment clips, clips that are switched off. `dirty` is the part that is drawn now.
    static func stripes(_ color: NSColor, step: CGFloat, line: CGFloat, in r: CGRect, dirty: CGRect, _ c: CGContext) {
        guard let t = tile(.stripes(color, step, line), step, step, { c in
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(line)
            for k in -1...1 {
                let x = CGFloat(k) * step
                c.move(to: CGPoint(x: x - step, y: step * 2))
                c.addLine(to: CGPoint(x: x + step * 2, y: -step))
            }
            c.strokePath()
        }) else { return }
        let part = r.intersection(dirty)
        guard !part.isEmpty else { return }
        c.saveGState()
        c.clip(to: part)
        // The pattern belongs to the clip's corner, whichever part of it is drawn: it moves along, and has no seams.
        let n = ((part.minX - r.minX) / step).rounded(.down)
        c.draw(t, in: CGRect(x: r.minX + n * step, y: r.minY, width: step, height: step), byTiling: true)
        c.restoreGState()
    }
}
