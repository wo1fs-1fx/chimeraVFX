import AppKit
import EditCore

/// A small label in a rounded box: what a drag does in numbers, what it stuck to.
@MainActor
final class TagLayer: CALayer {
    struct Part: Equatable { let text: String; var color = Theme.text; var small = false }
    private var parts: [Part] = []
    private var filled = false

    func show(_ p: [Part], filled f: Bool = false) {
        guard p != parts || f != filled else { return }
        parts = p
        filled = f
        let lines = p.map { Ink.line($0.text, $0.small ? Theme.font(10, 540) : Theme.digits(10.5, .medium), f ? Theme.accentInk : $0.color) }
        let w = lines.reduce(0) { $0 + $1.width + 8 } - 8 + 14, h: CGFloat = 19
        // Room for the shadow around it.
        let pad: CGFloat = 8
        contents = Ink.picture(w + 2 * pad, h + 2 * pad, layer: true) { c in
            let r = CGRect(x: pad, y: pad, width: w, height: h), shape = CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil)
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -1), blur: 5, color: CGColor(gray: 0, alpha: 0.5))
            c.setFillColor((f ? Theme.accent : Theme.raised).cgColor)
            c.addPath(shape)
            c.fillPath()
            c.restoreGState()
            if !f {
                c.setStrokeColor(Theme.edgeHover.cgColor)
                c.setLineWidth(1)
                c.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 4.5, cornerHeight: 4.5, transform: nil))
                c.strokePath()
            }
            var x = r.minX + 7
            for l in lines {
                c.textMatrix = .identity
                c.textPosition = CGPoint(x: x, y: r.minY + 6)
                CTLineDraw(l.text, c)
                x += l.width + 8
            }
        }
        bounds = CGRect(x: 0, y: 0, width: w + 2 * pad, height: h + 2 * pad)
        contentsScale = Ink.scale
    }
    /// The box without its shadow.
    var box: CGSize { CGSize(width: bounds.width - 16, height: bounds.height - 16) }
}

/// What moves over the ruler and the lanes without them being drawn again: playhead, skimmer, guides, the blade, labels at the pointer.
@MainActor
final class TimelineOverlay: NSView {
    private let playhead = CALayer(), knob = CAShapeLayer(), skimmer = CALayer()
    private let guide = CALayer(), guideTag = TagLayer()
    private let note = TagLayer(), edge = CALayer(), band = CALayer(), insertion = CAShapeLayer(), blade = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        func color(_ l: CALayer, _ c: NSColor) { l.backgroundColor = c.cgColor }
        color(skimmer, Theme.text2.withAlphaComponent(0.55))
        color(guide, Theme.accentBright)
        color(playhead, ClipPainter.brightest)
        playhead.shadowColor = CGColor(gray: 0, alpha: 1)
        playhead.shadowOpacity = 0.55
        playhead.shadowRadius = 0.8
        playhead.shadowOffset = .zero
        knob.fillColor = ClipPainter.brightest.cgColor
        knob.strokeColor = Theme.void.withAlphaComponent(0.6).cgColor
        knob.lineWidth = 1
        color(edge, Theme.accentBright)
        edge.cornerRadius = 1.5
        color(band, Theme.accent.withAlphaComponent(0.1))
        band.borderColor = Theme.accent.withAlphaComponent(0.8).cgColor
        band.borderWidth = 1
        insertion.fillColor = Theme.accentBright.cgColor
        color(blade, Theme.accentBright)
        for l in [band, edge, skimmer, guide, blade, insertion, playhead, knob, guideTag, note] as [CALayer] {
            l.isHidden = true
            // Nothing here moves by itself: it is where the pointer or the sound is.
            l.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "contents": NSNull(), "backgroundColor": NSNull(), "path": NSNull(), "frame": NSNull()]
            l.anchorPoint = .zero
            layer?.addSublayer(l)
        }
        playhead.isHidden = false
        knob.isHidden = false
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    private var top: CGFloat { RulerView.height }

    func movePlayhead(to x: CGFloat) {
        let x = Ink.snap(x), h = bounds.height
        playhead.frame = CGRect(x: x - 0.75, y: top - 6, width: 1.5, height: max(0, h - top + 6))
        if knob.path == nil {
            // A drop that points at the line.
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -5.5, y: 2.5))
            p.addArc(tangent1End: CGPoint(x: -5.5, y: 0), tangent2End: CGPoint(x: 0, y: 0), radius: 2.5)
            p.addArc(tangent1End: CGPoint(x: 5.5, y: 0), tangent2End: CGPoint(x: 5.5, y: 5), radius: 2.5)
            p.addLine(to: CGPoint(x: 5.5, y: 7))
            p.addLine(to: CGPoint(x: 0, y: 12.5))
            p.addLine(to: CGPoint(x: -5.5, y: 7))
            p.closeSubpath()
            knob.path = p
        }
        knob.position = CGPoint(x: x, y: top - 14)
    }

    func skim(at x: CGFloat?) {
        skimmer.isHidden = x == nil
        if let x { skimmer.frame = CGRect(x: Ink.snap(x) - 0.5, y: 0, width: 1, height: bounds.height) }
    }

    var isClear: Bool { guide.isHidden }
    /// The line a drag has stuck to, and what it is: to its right, or to its left when there is no room or the clip in the hand is there.
    func show(guide g: TimelineState.Guide?, at x: CGFloat, beside hand: CGRect? = nil) {
        guide.isHidden = g == nil
        guideTag.isHidden = g == nil
        guard let g else { return }
        guide.frame = CGRect(x: Ink.snap(x) - 0.5, y: 0, width: 1, height: bounds.height)
        guideTag.show([.init(text: g.label, small: true)], filled: true)
        let size = guideTag.box, right = CGRect(origin: CGPoint(x: x + 5, y: top + 5), size: size), left = right.offsetBy(dx: -10 - size.width, dy: 0)
        let covers = hand.map { $0.intersects(right) && !$0.intersects(left) && left.minX > 4 } ?? false
        let p = right.maxX > bounds.width || covers ? left.origin : right.origin
        guideTag.position = CGPoint(x: (p.x - 8).rounded(), y: p.y - 8)
        placeNote()
    }

    /// Numbers next to the pointer.
    func show(tag parts: [TagLayer.Part]?, at p: CGPoint = .zero) {
        note.isHidden = parts == nil
        guard let parts else { return }
        note.show(parts)
        pointer = p
        placeNote()
    }

    private var pointer = CGPoint.zero
    /// Over the pointer, or under the guide's label when that is there.
    private func placeNote() {
        guard !note.isHidden else { return }
        let b = note.box, g = guideTag.frame.insetBy(dx: 5, dy: 5)
        let x = (pointer.x + 14).clamped(6, max(6, bounds.width - b.width - 6))
        var y = (pointer.y - b.height - 12).clamped(top + 3, max(top + 3, bounds.height - b.height - 4))
        if !guideTag.isHidden, g.intersects(CGRect(x: x, y: y, width: b.width, height: b.height)) { y = g.maxY + 1 }
        note.position = CGPoint(x: (x - 8).rounded(), y: (y - 8).rounded())
    }

    /// The edge of a clip that would be, or is being, dragged. Red where the source ends.
    func light(_ r: CGRect?, atStart: Bool = false, color: NSColor = Theme.accentBright) {
        edge.isHidden = r == nil
        guard let r else { return }
        edge.backgroundColor = color.cgColor
        edge.frame = CGRect(x: atStart ? r.minX : r.maxX - 3, y: r.minY + top, width: 3, height: r.height)
    }

    /// A rectangle that is drawn to select or to zoom.
    func show(band r: CGRect?) {
        band.isHidden = r == nil
        if let r { band.frame = r.offsetBy(dx: 0, dy: top) }
    }

    /// Where clips will be put between others.
    func show(insertionAt x: CGFloat?, _ lane: CGRect = .zero) {
        insertion.isHidden = x == nil
        guard let x else { return }
        let p = CGMutablePath(), y0 = lane.minY + top - 3, y1 = lane.maxY + top + 3
        p.addRect(CGRect(x: -1, y: y0, width: 2, height: y1 - y0))
        for (y, d) in [(y0, CGFloat(5)), (y1, CGFloat(-5))] {
            p.move(to: CGPoint(x: -5, y: y))
            p.addLine(to: CGPoint(x: 5, y: y))
            p.addLine(to: CGPoint(x: 0, y: y + d))
            p.closeSubpath()
        }
        insertion.path = p
        insertion.position = CGPoint(x: Ink.snap(x), y: 0)
    }

    func show(bladeAt x: CGFloat?, _ r: CGRect = .zero) {
        blade.isHidden = x == nil
        if let x { blade.frame = CGRect(x: Ink.snap(x) - 0.75, y: r.minY + top - 2, width: 1.5, height: r.height + 4) }
    }

    func clear() {
        show(guide: nil, at: 0)
        show(tag: nil)
        light(nil)
        show(band: nil)
        show(insertionAt: nil)
    }
}
