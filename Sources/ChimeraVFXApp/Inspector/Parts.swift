import AppKit
import SwiftUI
import VFXCore
import VFXRender

// Controls only the inspector needs.

/// Text that grows with its lines. It changes what it belongs to while you type; Escape or a click elsewhere ends typing.
/// In `code`, and in text of a single line, Return ends it too (⌥Return starts a new line).
struct TextBox: NSViewRepresentable {
    let text: String
    var prompt = ""
    var code = false
    var lines = true
    /// Lets the row put the cursor into it.
    var handle: Handle?
    /// Tab, and ⇧Tab.
    var tab: (_ back: Bool) -> Void = { _ in }
    var focus: (Bool) -> Void = { _ in }
    /// Called with every letter: false, and true at the end.
    let change: (String, Bool) -> Void

    @MainActor final class Handle {
        fileprivate(set) weak var view: NSTextView?
        func focus() { view.map { v in _ = v.window?.makeFirstResponder(v); v.selectAll(nil) } }
    }

    static let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    func makeCoordinator() -> Keeper { Keeper(self) }

    func makeNSView(context: Context) -> Writer {
        let v = Writer(frame: .zero)
        v.isRichText = false; v.drawsBackground = false; v.allowsUndo = true; v.importsGraphics = false
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false; v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false; v.isContinuousSpellCheckingEnabled = false; v.isGrammarCheckingEnabled = false; v.smartInsertDeleteEnabled = false
        v.font = code ? TextBox.mono : Theme.font(12, 500)
        v.textColor = Theme.text; v.insertionPointColor = Theme.accent
        v.selectedTextAttributes = [.backgroundColor: Theme.accentDeep.faded(0.7)]
        v.textContainerInset = NSSize(width: 0, height: 0)
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        v.isVerticallyResizable = true; v.isHorizontallyResizable = false
        v.string = text
        v.prompt = prompt
        v.delegate = context.coordinator
        v.leave = { [weak k = context.coordinator] in k?.end() }
        v.enter = { [weak k = context.coordinator] in k?.begin() }
        handle?.view = v
        return v
    }

    func updateNSView(_ v: Writer, context: Context) {
        context.coordinator.box = self
        v.prompt = prompt
        if v.string != text, !context.coordinator.typing { v.string = text; v.needsDisplay = true }
    }

    func sizeThatFits(_ p: ProposedViewSize, nsView v: Writer, context: Context) -> CGSize? {
        let w = max(20, p.width ?? 200)
        guard let l = v.layoutManager, let c = v.textContainer else { return nil }
        if abs(c.size.width - w) > 0.5 { c.size = NSSize(width: w, height: 1e7) }
        l.ensureLayout(for: c)
        let one = l.defaultLineHeight(for: v.font ?? TextBox.mono)
        return CGSize(width: w, height: max(one, l.usedRect(for: c).height).rounded(.up))
    }

    final class Writer: NSTextView {
        var prompt = ""
        var leave: () -> Void = {}, enter: () -> Void = {}
        private var outside: Any?

        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { enter(); listen(true) }
            return ok
        }
        override func resignFirstResponder() -> Bool {
            listen(false)
            leave()
            setSelectedRange(NSRange(location: 0, length: 0))
            return super.resignFirstResponder()
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { listen(false); leave() } }

        /// Ends typing when something else is clicked, before that click does what it does.
        private func listen(_ on: Bool) {
            if let outside { NSEvent.removeMonitor(outside) }
            outside = on ? NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
                if let self, e.window !== self.window || !self.bounds.insetBy(dx: -8, dy: -6).contains(self.convert(e.locationInWindow, from: nil)) { self.window?.makeFirstResponder(nil) }
                return e
            } : nil
        }

        override func draw(_ r: NSRect) {
            super.draw(r)
            if string.isEmpty, !prompt.isEmpty { (prompt as NSString).draw(at: .zero, withAttributes: [.font: font ?? TextBox.mono, .foregroundColor: Theme.text3]) }
        }
    }

    @MainActor final class Keeper: NSObject, NSTextViewDelegate {
        var box: TextBox
        private(set) var typing = false
        /// What the text belongs to when typing begins: something else may be selected by the time it ends.
        private var change: (String, Bool) -> Void = { _, _ in }
        private var last = ""
        init(_ b: TextBox) { box = b }

        func begin() { typing = true; change = box.change; last = box.text; box.focus(true) }
        func end() {
            guard typing else { return }
            typing = false
            change(last, true)
            box.focus(false)
        }
        func textDidChange(_ n: Notification) {
            guard let v = n.object as? NSTextView else { return }
            last = v.string
            v.invalidateIntrinsicContentSize()
            change(last, false)
        }
        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
            switch s {
            case #selector(NSResponder.cancelOperation(_:)): v.window?.makeFirstResponder(nil); return true
            case #selector(NSResponder.insertNewline(_:)):
                if box.lines, !box.code { return false }
                v.window?.makeFirstResponder(nil)
                return true
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
                v.window?.makeFirstResponder(nil)
                box.tab(s == #selector(NSResponder.insertBacktab(_:)))
                return true
            default: return false
            }
        }
    }
}

/// An angle that is turned by hand, as often around as you like. Shift turns it in steps of fifteen degrees.
struct Dial: View {
    let value: Double
    var lit = false
    let change: (Double, Bool) -> Void
    @State private var turn: (last: Double, sum: Double)?
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    private let size: CGFloat = 19

    private func angle(_ p: CGPoint) -> Double {
        let y = Double(p.y - size / 2), x = Double(p.x - size / 2)
        return atan2(y, x) * 180 / Double.pi
    }
    private func round(_ v: Double) -> Double {
        let f = NSEvent.modifierFlags
        if f.contains(.shift) { return (v / 15).rounded() * 15 }
        return f.contains(.option) ? (v * 10).rounded() / 10 : v.rounded()
    }

    var body: some View {
        let ink = turn != nil || over ? Theme.accentBright : (lit ? Theme.accent : Theme.text2)
        ZStack {
            Circle().fill(Theme.well.ui)
            Circle().strokeBorder((turn != nil || over ? Theme.edgeHover : Theme.edge).ui, lineWidth: 1)
            // The hand points right at zero, the way an angle is drawn.
            Capsule().fill(ink.ui).frame(width: 6.5, height: 1.6).offset(x: 4.2).rotationEffect(.degrees(value.truncatingRemainder(dividingBy: 360)))
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle().inset(by: -2))
        .onHover { over = $0 }
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            let a = angle(g.location)
            guard let t = turn else { turn = (angle(g.startLocation), value); return }
            var d = a - t.last
            if d > 180 { d -= 360 } else if d < -180 { d += 360 }
            turn = (a, t.sum + d)
            let v = round(t.sum + d)
            if v != value { change(v, false) }
        }.onEnded { _ in
            if let t = turn, abs(t.sum - value) > 1e-9 { change(round(t.sum), true) }
            turn = nil
        })
        .opacity(enabled ? 1 : 0.4)
        .help("Turn it. Shift turns in steps of 15°")
    }
}

/// The checkers behind colors that let something through.
struct Checkers: View {
    var size: CGFloat = 4
    var body: some View {
        Canvas { c, s in
            c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Color(white: 0.42)))
            var p = Path()
            for y in 0..<Int((s.height / size).rounded(.up)) { for x in 0..<Int((s.width / size).rounded(.up)) where (x + y) % 2 == 0 { p.addRect(CGRect(x: CGFloat(x) * size, y: CGFloat(y) * size, width: size, height: size)) } }
            c.fill(p, with: .color(Color(white: 0.62)))
        }
    }
}

/// A color as a small rounded field; half of it shows it solid when it is see-through.
struct Swatch: View {
    let color: RGBA
    var radius: CGFloat = 5
    var over = false
    var body: some View {
        ZStack {
            if color.a < 0.999 {
                Checkers()
                Rectangle().fill(color.ns.ui)
                if color.a > 0 { Triangle().fill(color.opacity(1 / max(color.a, 1e-6)).ns.ui) }
            } else { Rectangle().fill(color.ns.ui) }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        // A light line inside a dark one keeps the edge visible on any color.
        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder((over ? Theme.text2 : NSColor(white: 1, alpha: 0.16)).ui, lineWidth: 1))
    }

    private struct Triangle: Shape {
        func path(in r: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath() } }
    }
}

/// A tone curve: brightness in along the bottom, out up the side. Click to add a point, drag it, pull it out of the square to remove it.
struct ToneField: View {
    let points: [Vec2]
    var lit = false
    let change: ([Vec2], Bool) -> Void
    @State private var held: Int?
    @State private var start: [Vec2] = []
    @State private var over: Int?
    @State private var inside = false

    private func spot(_ p: Vec2, _ s: CGSize) -> CGPoint { CGPoint(x: p.x * s.width, y: (1 - p.y) * s.height) }
    private func value(_ p: CGPoint, _ s: CGSize) -> Vec2 { Vec2(Double(p.x / s.width).clamped(0, 1), Double(1 - p.y / s.height).clamped(0, 1)) }
    private func near(_ p: CGPoint, _ s: CGSize) -> Int? {
        points.indices.map { i -> (Int, CGFloat) in let q = spot(points[i], s); return (i, hypot(q.x - p.x, q.y - p.y)) }.filter { $0.1 < 11 }.min { $0.1 < $1.1 }?.0
    }

    var body: some View {
        GeometryReader { g in
            let s = g.size
            Canvas { c, size in draw(&c, size) }
                .contentShape(Rectangle())
                .onContinuousHover { h in
                    if case .active(let p) = h { inside = true; if held == nil { over = near(p, s) } } else { inside = false; over = nil }
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in drag(d, s) }.onEnded { _ in
                    if held != nil { change(points, true) }
                    held = nil
                })
        }
    }

    private func drag(_ d: DragGesture.Value, _ s: CGSize) {
        var list: [Vec2]
        if held == nil {
            start = points
            if let i = near(d.startLocation, s) { held = i } else {
                let v = value(d.startLocation, s)
                let i = start.firstIndex { $0.x > v.x } ?? start.count
                start.insert(v, at: i)
                held = i
            }
        }
        guard let i = held, start.indices.contains(i) else { return }
        list = start
        let ends = i == 0 || i == start.count - 1
        let out = d.location.x < -26 || d.location.x > s.width + 26 || d.location.y < -26 || d.location.y > s.height + 26
        if out, !ends { list.remove(at: i) } else {
            var v = value(d.location, s)
            let lo = i > 0 ? start[i - 1].x + 0.01 : 0, hi = i < start.count - 1 ? start[i + 1].x - 0.01 : 1
            v.x = min(max(v.x, lo), max(lo, hi))
            if NSEvent.modifierFlags.contains(.shift) { v = straight(v, from: start[i]) }
            list[i] = Vec2((v.x * 1000).rounded() / 1000, (v.y * 1000).rounded() / 1000)
        }
        if list != points { change(list, false) }
    }
    /// Shift: only sideways, or only up and down.
    private func straight(_ v: Vec2, from o: Vec2) -> Vec2 { abs(v.x - o.x) > abs(v.y - o.y) ? Vec2(v.x, o.y) : Vec2(o.x, v.y) }

    private func draw(_ c: inout GraphicsContext, _ s: CGSize) {
        var grid = Path()
        for i in 1..<4 {
            let x = (s.width * CGFloat(i) / 4).rounded() + 0.5, y = (s.height * CGFloat(i) / 4).rounded() + 0.5
            grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: s.height))
            grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: s.width, y: y))
        }
        c.stroke(grid, with: .color(Theme.edgeSoft.ui), lineWidth: 1)
        c.stroke(Path { $0.move(to: CGPoint(x: 0, y: s.height)); $0.addLine(to: CGPoint(x: s.width, y: 0)) }, with: .color(Theme.edge.ui), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        var line = Path()
        for i in 0...Int(s.width / 2) {
            let x = Double(i) * 2 / Double(s.width), y = ToneCurve.value(points, x).clamped(0, 1)
            let p = CGPoint(x: CGFloat(i) * 2, y: (1 - y) * s.height)
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        let ink = lit || held != nil ? Theme.accentBright : Theme.text2
        var under = line
        under.addLine(to: CGPoint(x: s.width, y: s.height)); under.addLine(to: CGPoint(x: 0, y: s.height)); under.closeSubpath()
        c.fill(under, with: .color(ink.faded(0.07).ui))
        c.stroke(line, with: .color(ink.ui), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        for i in points.indices {
            let p = spot(points[i], s), r: CGFloat = i == held || i == over ? 4.5 : 3.5
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            c.fill(dot, with: .color((i == held ? Theme.accentBright : Theme.well).ui))
            c.stroke(dot, with: .color((i == held || i == over ? Theme.accentBright : ink).ui), lineWidth: 1.4)
        }
    }
}
