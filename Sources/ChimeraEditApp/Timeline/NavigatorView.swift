import AppKit
import EditCore

/// The whole composition in one strip, as in After Effects: drag the frame to scroll, its ends to zoom, double-click for everything.
/// The lengths at its left tell how long the composition is, or what is selected.
@MainActor
final class NavigatorView: NSView {
    private let model: AppModel
    private unowned let pane: TimelinePane
    private let frameLayer = CALayer(), leftEnd = CALayer(), rightEnd = CALayer(), playhead = CALayer()
    private enum Part { case left, middle, right, outside }
    private var over: Part? { didSet { if over != oldValue { colors() } } }
    private var grab: (part: Part, x: CGFloat, left: Double, right: Double)?

    init(_ model: AppModel, _ pane: TimelinePane) {
        self.model = model
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for l in [frameLayer, leftEnd, rightEnd, playhead] {
            l.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "backgroundColor": NSNull(), "borderColor": NSNull()]
            layer?.addSublayer(l)
        }
        frameLayer.cornerRadius = 4
        frameLayer.borderWidth = 1
        // The frame's ends are solid: something to take hold of.
        leftEnd.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        rightEnd.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        for l in [leftEnd, rightEnd] { l.cornerRadius = 4 }
        playhead.backgroundColor = ClipPainter.brightest.cgColor
        colors()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect], owner: self))
        toolTip = "Drag to scroll, drag an end to zoom, double-click to see everything"
        setAccessibilityElement(true)
        setAccessibilityRole(.scrollBar)
        setAccessibilityOrientation(.horizontal)
        setAccessibilityLabel("Part of the Time in View")
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }

    private var track: CGRect { CGRect(x: CGFloat(TimelineState.header) + 6, y: 3, width: max(20, bounds.width - CGFloat(TimelineState.header) - 12), height: bounds.height - 6) }
    /// How much time the strip stands for. It keeps still while the frame is dragged.
    private var span = 1.0
    private func x(_ t: Double) -> CGFloat { track.minX + track.width * CGFloat((t / span).clamped(0, 1)) }

    private func colors() {
        let lit = grab != nil || over != nil && over != .outside
        frameLayer.backgroundColor = Theme.accent.withAlphaComponent(lit ? 0.2 : 0.1).cgColor
        frameLayer.borderColor = Theme.accent.withAlphaComponent(lit ? 0.85 : 0.42).cgColor
        let l = grab?.part ?? over
        for (end, part) in [(leftEnd, Part.left), (rightEnd, .right)] { end.backgroundColor = (l == part ? ClipPainter.brightest : Theme.accent.withAlphaComponent(lit ? 1 : 0.75)).cgColor }
    }

    func changed() { needsDisplay = true; read(); moved() }

    func moved() {
        let t = pane.sight, end = t.left + t.width / t.perSecond
        if grab == nil {
            let new = max(1, pane.scene.comp.duration, end)
            if abs(new - span) > 1e-6 { span = new; needsDisplay = true }
        }
        let a = x(t.left), b = max(a + 14, x(end)), r = CGRect(x: min(a, track.maxX - 14), y: track.minY, width: min(b, track.maxX) - min(a, track.maxX - 14), height: track.height)
        frameLayer.frame = r
        leftEnd.frame = CGRect(x: r.minX, y: r.minY, width: 4, height: r.height)
        rightEnd.frame = CGRect(x: r.maxX - 4, y: r.minY, width: 4, height: r.height)
        movePlayhead(to: pane.shownTime)
    }

    func movePlayhead(to t: Double) {
        playhead.isHidden = t > span
        playhead.frame = CGRect(x: Ink.snap(x(t)) - 0.5, y: 1, width: 1, height: bounds.height - 2)
    }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.setFillColor(Theme.window.cgColor)
        c.fill(bounds)
        c.setFillColor(Theme.void.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 1 / Ink.scale))
        let comp = pane.scene.comp, tr = track
        c.setFillColor(Theme.well.cgColor)
        c.addPath(CGPath(roundedRect: tr, cornerWidth: 4, cornerHeight: 4, transform: nil))
        c.fillPath()
        if comp.rangeIn != nil || comp.rangeOut != nil {
            let a = x(comp.rangeIn ?? 0), b = x(comp.rangeOut ?? comp.duration)
            c.setFillColor(Theme.accentDeep.withAlphaComponent(0.55).cgColor)
            c.fill(CGRect(x: a, y: tr.minY, width: max(1, b - a), height: tr.height))
        }
        // Every lane is a line in the colors of its clips.
        let lanes = Timeline.lanes(comp), step = min(3, (tr.height - 4) / CGFloat(max(1, lanes.count))), high = max(1 / Ink.scale, Ink.snap(step - 0.5))
        var y = tr.midY - step * CGFloat(lanes.count) / 2 + 0.25
        // (Neighbors mostly have the same color: making one for every clip costs more than drawing them.)
        var last: (edge: NSColor, enabled: Bool)?
        for l in lanes {
            for b in pane.scene.lanes[l] ?? [] {
                let a = x(b.clip.start), e = x(b.clip.end)
                if last?.edge !== b.tint.edge || last?.enabled != b.clip.enabled {
                    c.setFillColor(b.tint.edge.withAlphaComponent(b.clip.enabled ? 0.75 : 0.3).cgColor)
                    last = (b.tint.edge, b.clip.enabled)
                }
                c.fill(CGRect(x: a, y: Ink.snap(y), width: max(0.5, e - a - 0.5), height: high))
            }
            y += step
        }
        if let length {
            let base = Ink.snap(bounds.midY + 3.4), t = Ink.line(length.time, Theme.digits(10), Theme.text2)
            Ink.draw(Ink.line(length.of, Theme.font(10, 480), Theme.text3), at: CGPoint(x: 12, y: base), in: c)
            Ink.draw(t, at: CGPoint(x: CGFloat(TimelineState.header) - 12 - t.width, y: base), in: c)
        }
    }

    /// "Length 15:00" for all of it, "2 clips 5:18" for what is selected.
    private struct Length: Equatable { let of: String, time: String }
    private var length: Length?
    func read() {
        let c = pane.scene.comp, chosen = pane.sight.selection, list = chosen.isEmpty ? [] : c.clips.filter { chosen.contains($0.id) }
        let new: Length?
        if let a = list.map(\.start).min(), let b = list.map(\.end).max() { new = Length(of: list.count == 1 ? "Selected" : "\(list.count) clips", time: c.clock(b - a)) } else { new = c.clips.isEmpty ? nil : Length(of: "Length", time: c.clock(c.duration)) }
        guard new != length else { return }
        length = new
        setNeedsDisplay(CGRect(x: 0, y: 0, width: CGFloat(TimelineState.header), height: bounds.height))
    }

    // MARK: The pointer

    private func part(_ p: CGPoint) -> Part {
        let r = frameLayer.frame, end: CGFloat = r.width > 30 ? 8 : 5
        if p.x < r.minX - 3 || p.x > r.maxX + 3 { return .outside }
        if p.x < r.minX + end { return .left }
        return p.x > r.maxX - end ? .right : .middle
    }
    private func cursor() { switch grab?.part ?? over { case .left, .right: NSCursor.resizeLeftRight.set(); case .middle: (grab == nil ? NSCursor.openHand : .closedHand).set(); default: NSCursor.arrow.set() } }

    override func mouseMoved(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); over = p.x < track.minX ? nil : part(p); cursor() }
    override func cursorUpdate(with e: NSEvent) { cursor() }
    override func mouseExited(with e: NSEvent) { over = nil }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), t = model.timeline
        guard p.x > track.minX - 6 else { return }
        if e.clickCount == 2 { grab = nil; t.fit(0, max(1, pane.scene.comp.duration)); return }
        var q = part(p)
        if q == .outside {
            // Jumps there and holds on to the frame.
            t.left = pane.clampLeft(Double((p.x - track.minX) / track.width) * span - t.width / t.perSecond / 2)
            pane.moved()
            q = .middle
        }
        grab = (q, p.x, t.left, t.left + t.width / t.perSecond)
        colors()
        cursor()
    }

    override func mouseDragged(with e: NSEvent) {
        guard let g = grab else { return }
        let t = model.timeline, d = Double((convert(e.locationInWindow, from: nil).x - g.x) / track.width) * span, z = model.zooms
        switch g.part {
        case .left:
            let right = g.right, per = (t.width / max(1e-3, right - (g.left + d))).clamped(z.lowerBound, z.upperBound)
            t.perSecond = per
            t.left = max(t.leftmost, right - t.width / per)
        case .right:
            t.perSecond = (t.width / max(1e-3, g.right + d - g.left)).clamped(z.lowerBound, z.upperBound)
        default: t.left = pane.clampLeft(g.left + d)
        }
        pane.moved()
    }

    override func mouseUp(with e: NSEvent) { grab = nil; moved(); colors(); mouseMoved(with: e) }
    override func scrollWheel(with e: NSEvent) { pane.scrollWheel(with: e) }
    override func magnify(with e: NSEvent) { pane.magnify(with: e) }

    // MARK: Told to VoiceOver

    override func accessibilityValue() -> Any? { let t = pane.sight; return (t.left / max(1e-3, span - t.width / t.perSecond)).clamped(0, 1) }
    override func accessibilityValueDescription() -> String? { let t = pane.sight, c = pane.scene.comp; return "\(c.clock(max(0, t.left))) to \(c.clock(t.time(t.width)))" }
    override func accessibilityPerformIncrement() -> Bool { turn(1) }
    override func accessibilityPerformDecrement() -> Bool { turn(-1) }
    /// Most of a page further or back.
    private func turn(_ d: Double) -> Bool {
        let t = model.timeline
        t.left = pane.clampLeft(t.left + d * 0.8 * t.width / t.perSecond)
        pane.moved()
        return true
    }
}
