import AppKit
import VFXCore

/// The time ruler: marks from single frames to hours, markers as flags, beats, the marked range.
@MainActor
final class RulerView: NSView {
    static let height: CGFloat = 28
    let model: AppModel
    unowned let pane: TimelinePane
    let spoken = HeardParts()
    /// What the pointer is over.
    var hover: Spot?

    init(_ model: AppModel, _ pane: TimelinePane) {
        self.model = model
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.ruler)
        setAccessibilityLabel("Time")
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    static func color(_ m: Marker) -> NSColor {
        if let c = Theme.color(named: m.color) { return c }
        switch m.kind {
        case .marker, .beat: return Theme.accent
        case .chapter: return Theme.ice
        case .todo: return Theme.warn
        }
    }

    private static let labelFont = Theme.digits(9.5), flagFont = Theme.font(9.5, 640)

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let comp = pane.scene.comp, t = pane.sight, h = bounds.height
        c.setFillColor(Theme.window.cgColor)
        c.fill(bounds)
        drawRange(c, comp)

        let s = RulerScale(comp.rate, per: t.perSecond)
        let first = max(0, comp.rate.frame(at: t.time(0)) / s.short * s.short), last = comp.rate.frame(at: t.time(bounds.width)) + 1
        let short = CGMutablePath(), long = CGMutablePath(), px = 1 / Ink.scale
        for n in stride(from: first, through: max(first, last), by: s.short) {
            let x = Ink.snap(t.x(comp.rate.time(ofFrame: n)))
            if n % s.label == 0 {
                long.addRect(CGRect(x: x, y: h - 13, width: px, height: 13))
                Ink.draw(Ink.line(s.text(n), RulerView.labelFont, n % s.base == 0 ? Theme.text2 : Theme.text3), at: CGPoint(x: x + 4, y: 11), in: c)
            } else if n % s.long == 0 { long.addRect(CGRect(x: x, y: h - 7, width: px, height: 7)) } else { short.addRect(CGRect(x: x, y: h - 4, width: px, height: 4)) }
        }
        c.setFillColor(Theme.faint.withAlphaComponent(0.55).cgColor)
        c.addPath(short); c.fillPath()
        c.setFillColor(Theme.faint.cgColor)
        c.addPath(long); c.fillPath()

        drawMarkers(c, comp)
        c.setFillColor(Theme.void.cgColor)
        c.fill(CGRect(x: 0, y: h - px, width: bounds.width, height: px))
    }

    private func drawRange(_ c: CGContext, _ comp: Comp) {
        guard comp.rangeIn != nil || comp.rangeOut != nil else { return }
        let a = CGFloat(pane.sight.x(comp.rangeIn ?? 0)), b = CGFloat(pane.sight.x(comp.rangeOut ?? comp.duration))
        guard b > a else { return }
        c.setFillColor(Theme.accentDeep.withAlphaComponent(0.32).cgColor)
        c.fill(CGRect(x: a, y: 0, width: b - a, height: bounds.height))
        c.setFillColor(Theme.accent.cgColor)
        c.fill(CGRect(x: a, y: 0, width: b - a, height: 2.5))
        for (x, w) in [(a, CGFloat(3)), (b, CGFloat(-3))] { c.fill(CGRect(x: min(x, x + w), y: 0, width: 3, height: 9)) }
    }

    /// Flags with their names, as far as the next one leaves room.
    private func drawMarkers(_ c: CGContext, _ comp: Comp) {
        let t = pane.sight, h = bounds.height
        // Beats are short lines, and longer where a bar begins.
        c.setFillColor(Theme.accent.withAlphaComponent(0.75).cgColor)
        let beats = pane.scene.beats(per: t.perSecond)
        for b in beats.all {
            let x = Ink.snap(t.x(b)), tall: CGFloat = beats.strong.isEmpty ? 9 : beats.strong.contains(b) ? 12 : 7
            if x > -2, x < bounds.width + 2 { c.fill(CGRect(x: x - 0.5, y: h - tall, width: 1, height: tall)) }
        }
        let flags = comp.markers.filter { $0.kind != .beat }.sorted { $0.t < $1.t }
        for (i, m) in flags.enumerated() {
            let x = Ink.snap(t.x(m.t))
            guard x < bounds.width + 4 else { break }
            let room = i + 1 < flags.count ? CGFloat(t.x(flags[i + 1].t)) - x - 3 : CGFloat.infinity
            let r = flag(m, x, room)
            guard r.maxX > -4 else { continue }
            let on = t.marker == m.id, color = RulerView.color(m)
            c.setFillColor(color.cgColor)
            c.fill(CGRect(x: x - 0.5, y: r.minY + 2, width: 1, height: h - r.minY - 2))
            c.addPath(CGPath(roundedRect: r, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
            c.fillPath()
            if !m.name.isEmpty, r.width > 12 {
                Ink.draw(Ink.line(m.name, RulerView.flagFont, Theme.accentInk), at: CGPoint(x: r.minX + 4, y: r.minY + 8.8), width: r.width - 7, ground: color, in: c)
            }
            if on {
                c.setStrokeColor(ClipPainter.brightest.cgColor)
                c.setLineWidth(1.5)
                c.addPath(CGPath(roundedRect: r.insetBy(dx: -0.75, dy: -0.75), cornerWidth: 3, cornerHeight: 3, transform: nil))
                c.strokePath()
            }
        }
    }

    /// With its name, or as much of that as there is room for. When that would hardly be more than a letter or two it goes without.
    func flag(_ m: Marker, _ x: CGFloat, _ room: CGFloat = .infinity) -> CGRect {
        let whole = m.name.isEmpty ? 7 : Ink.line(m.name, RulerView.flagFont, Theme.accentInk).width + 8, w = whole <= room || room >= 40 ? whole : 7
        return CGRect(x: x - 0.5, y: 14, width: max(5, min(w, room)), height: 12)
    }
}
