import AppKit
import EditCore
import SwiftUI

/// The ease of a move in a square: from the first keyframe, bottom left, to the second, top right. Its two handles can be dragged, and a dot
/// runs along it to show how it feels.
@MainActor
final class EasePadView: NSView {
    /// The ease, and the ones of other selected moves that are different.
    private(set) var shape: EaseShape?
    private var others: [EaseShape] = []
    /// Reports the handles as they are dragged, and whether the drag has just begun. False once it was given up with Escape.
    var change: ((CubicEase, Bool) -> Bool)?
    /// The handle was let go of.
    var ended: (() -> Void)?
    /// A double-click on a handle.
    var reset: ((_ out: Bool) -> Void)?

    private let dot = CALayer(), rider = CALayer()
    private var held: (out: Bool, off: CGPoint, moved: Bool)?
    private var hot: Bool?
    private var lo = -0.25, hi = 1.25
    private var over = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for (l, size) in [(dot, 7.0), (rider, 8.0)] {
            l.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            l.cornerRadius = size / 2
            l.backgroundColor = Theme.accentBright.cgColor
            l.opacity = 0
            layer?.addSublayer(l)
        }
        dot.borderColor = Theme.well.cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Ease")
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override func accessibilityValue() -> Any? { shape.map { $0.named?.name ?? "Custom" } }

    func show(_ s: EaseShape?, _ o: [EaseShape]) {
        guard s != shape || o != others else { return }
        let changed = s != shape
        shape = s
        others = o
        if held == nil { aim() }
        needsDisplay = true
        guard changed else { return }
        rest()
        if s != nil, held == nil { soon() }
    }

    // MARK: Places

    /// Room for handles and curves that go past the start or the end.
    private func aim() {
        var a = 0.0, b = 1.0
        for s in [shape].compactMap({ $0 }) + others {
            if case .handles(let c) = s { a = min(a, c.y1, c.y2); b = max(b, c.y1, c.y2) } else { let f = s.curve; for n in 0...60 { let v = f(Double(n) / 60); a = min(a, v); b = max(b, v) } }
        }
        let air = bounds.height < 120 ? 0.1 : 0.2
        lo = max(-1.5, min(-air, a - 0.1)); hi = min(2.5, max(1 + air, b + 0.1))
    }
    /// The square between the two keyframes; to its right the track of the rider.
    private var area: NSRect { NSRect(x: 11, y: 5, width: bounds.width - 32, height: bounds.height - 10) }
    private func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: area.minX + x * area.width, y: area.maxY - (y - lo) / (hi - lo) * area.height) }
    private func knob(_ out: Bool) -> CGPoint? { if case .handles(let c)? = shape { return out ? at(c.x1, c.y1) : at(c.x2, c.y2) }; return nil }

    override func layout() { super.layout(); if held == nil { aim() }; needsDisplay = true; if shape != nil, over { run(once: false) } }

    // MARK: Drawing

    private func path(_ s: EaseShape) -> CGPath {
        let p = CGMutablePath()
        p.move(to: at(0, 0))
        switch s {
        case .hold: p.addLine(to: at(1, 0)); p.addLine(to: at(1, 1))
        case .handles(let c): p.addCurve(to: at(1, 1), control1: at(c.x1, c.y1), control2: at(c.x2, c.y2))
        case .function: let f = s.curve, n = max(60, Int(area.width * 1.5)); for i in 1...n { let x = Double(i) / Double(n); p.addLine(to: at(x, f(x))) }
        }
        return p
    }

    override func draw(_ dirty: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        Theme.well.setFill(); frame.fill()
        Theme.edgeSoft.setStroke(); frame.lineWidth = 1; frame.stroke()
        let a = at(0, 1), b = at(1, 0), box = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        g.setStrokeColor(Theme.edge.faded(0.55).cgColor)
        g.setLineWidth(0.5)
        for k in [0.25, 0.5, 0.75] {
            g.move(to: CGPoint(x: box.minX + box.width * k, y: box.minY)); g.addLine(to: CGPoint(x: box.minX + box.width * k, y: box.maxY))
            g.move(to: CGPoint(x: box.minX, y: box.minY + box.height * k)); g.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * k))
        }
        g.strokePath()
        g.setStrokeColor(Theme.edgeHover.faded(0.8).cgColor)
        g.stroke(box)
        guard let s = shape else { return }
        // The rider's track: the same movement without the time.
        g.setStrokeColor(Theme.edge.cgColor); g.setLineWidth(1)
        g.move(to: CGPoint(x: bounds.width - 10, y: at(0, 0).y)); g.addLine(to: CGPoint(x: bounds.width - 10, y: at(0, 1).y)); g.strokePath()
        g.setLineWidth(1)
        for o in others { g.setStrokeColor(Theme.faint.faded(0.6).cgColor); g.addPath(path(o)); g.strokePath() }
        if case .handles(let c) = s {
            for (k, end, on) in [(at(c.x1, c.y1), at(0, 0), hot == true || held?.out == true), (at(c.x2, c.y2), at(1, 1), hot == false || held?.out == false)] {
                g.setStrokeColor(Theme.accentBright.faded(on ? 0.95 : 0.6).cgColor); g.setLineWidth(1)
                g.move(to: end); g.addLine(to: k); g.strokePath()
            }
        }
        g.setStrokeColor(Theme.accent.cgColor); g.setLineWidth(2); g.setLineJoin(.round)
        g.addPath(path(s)); g.strokePath()
        g.setFillColor(Theme.text2.cgColor)
        for p in [at(0, 0), at(1, 1)] { g.fill(CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)) }
        if case .handles(let c) = s {
            for (k, on) in [(at(c.x1, c.y1), hot == true || held?.out == true), (at(c.x2, c.y2), hot == false || held?.out == false)] {
                let r = on ? 5.5 : 4.5
                g.setFillColor(Theme.well.cgColor); g.fillEllipse(in: CGRect(x: k.x - r - 1, y: k.y - r - 1, width: 2 * r + 2, height: 2 * r + 2))
                g.setFillColor(Theme.accentBright.cgColor); g.fillEllipse(in: CGRect(x: k.x - r, y: k.y - r, width: 2 * r, height: 2 * r))
            }
        }
    }

    // MARK: The dot

    /// Runs the dot along the curve once, or again and again while the pointer is here.
    func run(once: Bool) {
        rest()
        guard let s = shape, bounds.width > 40 else { return }
        let f = s.curve, n = 90, go = 0.95, whole = 1.45
        var spots: [CGPoint] = [], rides: [CGPoint] = [], times: [NSNumber] = []
        for i in 0...n {
            let x = Double(i) / Double(n), y = f(x)
            spots.append(at(x, y)); rides.append(CGPoint(x: bounds.width - 10, y: at(0, y).y)); times.append(NSNumber(value: x * go / whole))
        }
        spots.append(spots[n]); rides.append(rides[n]); times.append(1)
        for (l, p) in [(dot, spots), (rider, rides)] {
            let move = CAKeyframeAnimation(keyPath: "position"), show = CAKeyframeAnimation(keyPath: "opacity")
            move.values = p; move.keyTimes = times; move.calculationMode = .linear
            show.values = [0, 1, 1, 0]; show.keyTimes = [0, 0.04, 0.88, 1]
            let both = CAAnimationGroup()
            both.animations = [move, show]
            both.duration = whole
            both.repeatCount = once ? 1 : .infinity
            l.add(both, forKey: "run")
        }
    }
    private func rest() { waiting?.cancel(); waiting = nil; dot.removeAllAnimations(); rider.removeAllAnimations() }

    private var waiting: DispatchWorkItem?
    /// Shows a new ease as soon as it stays as it is: while a handle is dragged in the graph, it is another one at every step.
    private func soon() {
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self, self.held == nil { self.run(once: !self.over) } } }
        waiting = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { over = true; if held == nil { run(once: false) } }
    override func mouseExited(with e: NSEvent) { over = false; if held == nil { hot = nil; rest(); needsDisplay = true; NSCursor.arrow.set() } }
    override func mouseMoved(with e: NSEvent) {
        if !over { mouseEntered(with: e) }
        let h = nearest(convert(e.locationInWindow, from: nil))
        (h == nil ? NSCursor.arrow : .pointingHand).set()
        if h != hot { hot = h; needsDisplay = true }
    }

    /// Which handle is close to a point: true for the one of the way out.
    private func nearest(_ p: NSPoint) -> Bool? {
        guard let a = knob(true), let b = knob(false) else { return nil }
        let da = hypot(a.x - p.x, a.y - p.y), db = hypot(b.x - p.x, b.y - p.y)
        return min(da, db) < 16 ? da <= db : nil
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard let out = nearest(p), let k = knob(out) else { return }
        if e.clickCount == 2 { reset?(out); return }
        held = (out, CGPoint(x: k.x - p.x, y: k.y - p.y), false)
        rest()
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) { if held != nil { drag(convert(e.locationInWindow, from: nil), e.modifierFlags) } }
    override func mouseUp(with e: NSEvent) {
        guard let h = held else { return }
        held = nil
        if h.moved { ended?() }
        aim()
        needsDisplay = true
        run(once: !over)
    }

    private func drag(_ p: NSPoint, _ f: NSEvent.ModifierFlags) {
        guard let h = held, case .handles(var c)? = shape else { return }
        let q = CGPoint(x: p.x + h.off.x, y: p.y + h.off.y)
        var x = ((q.x - area.minX) / area.width).clamped(0, 1), y = (lo + (area.maxY - q.y) / area.height * (hi - lo)).clamped(-1.4, 2.4)
        let still = h.out ? 0.0 : 1.0
        if f.contains(.shift) { y = still } else if !f.contains(.command) {
            // Close to the start or the end of the value, and to the thirds and halves of the time, it sticks.
            let near = 3.5 / (area.height / (hi - lo))
            for v in [0.0, 1] where abs(y - v) < near { y = v }
            for v in [0, 1.0 / 3, 0.5, 2.0 / 3, 1] where abs(x - v) < 2.5 / area.width { x = v }
        }
        x = (x * 1000).rounded() / 1000; y = (y * 1000).rounded() / 1000
        if h.out { c.x1 = x; c.y1 = y } else { c.x2 = x; c.y2 = y }
        // Option: the other handle mirrors it.
        if f.contains(.option) { if h.out { c.x2 = 1 - x; c.y2 = 1 - y } else { c.x1 = 1 - x; c.y1 = 1 - y } }
        guard .handles(c) != shape else { return }
        needsDisplay = true
        guard change?(c, !h.moved) ?? false else { held = nil; return }
        shape = .handles(c)
        held?.moved = true
    }
}

/// The pad for the moves the editor works on.
struct EasePad: NSViewRepresentable {
    let state: CurveState
    let shape: EaseShape?
    let others: [EaseShape]

    func makeNSView(context: Context) -> EasePadView {
        let v = EasePadView(frame: .zero)
        v.toolTip = "Drag the handles. Shift keeps one level, Option moves both, a double-click makes it easy again"
        return v
    }
    func updateNSView(_ v: EasePadView, context: Context) {
        v.change = { c, first in state.shape(all: c, first) }
        v.ended = { state.model.endGesture() }
        v.reset = { out in state.level(out) }
        v.show(shape, others)
    }
}

extension CurveState {
    /// Gives every move the same two handles; each keeps its own values and times. False when the drag was given up.
    func shape(all c: CubicEase, _ first: Bool) -> Bool {
        if first { shaping = model.givenUp }
        guard shaping == model.givenUp else { return false }
        model.editMoves(moves, "Shape Ease", gesture: "ease pad") { p, m, path in
            p.setHandle(m.index, out: true, x: c.x1, y: c.y1, path: path, dims: m.dims)
            p.setHandle(m.index, out: false, x: c.x2, y: c.y2, path: path, dims: m.dims)
        }
        return true
    }

    /// One handle back to easy ease.
    func level(_ out: Bool) {
        model.editMoves(moves, "Easy Ease") { p, m, path in p.setHandle(m.index, out: out, x: out ? 1.0 / 3 : 2.0 / 3, y: out ? 0 : 1, path: path, dims: m.dims) }
    }
}
