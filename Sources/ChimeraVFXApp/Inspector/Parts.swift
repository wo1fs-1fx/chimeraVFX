import AppKit
import SwiftUI
import VFXCore
import VFXRender

// Controls only the inspector needs.

/// Text that grows with its lines. It changes what it belongs to while you type; a click elsewhere ends typing.
/// In `code`, and in text of a single line, Return ends it too (⌥Return starts a new line) and Escape gives up; text of several lines keeps what was typed.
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
    /// Takes back what was typed.
    var giveUp: () -> Void = {}
    /// Called with every letter: false, and true at the end.
    let change: (String, Bool) -> Void

    @MainActor final class Handle {
        fileprivate(set) weak var view: NSTextView?
        /// Asked for before the field was in the window: it takes the cursor as soon as it is.
        private var waits = false
        func focus() {
            guard let v = view, let w = v.window else { waits = true; return }
            waits = false
            w.makeFirstResponder(v)
            v.selectAll(nil)
        }
        fileprivate func arrived() { if waits { DispatchQueue.main.async { if self.waits { self.focus() } } } }
    }

    static let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    func makeCoordinator() -> Keeper { Keeper(self) }

    func makeNSView(context: Context) -> Writer {
        let v = Writer(frame: .zero)
        v.isRichText = false; v.drawsBackground = false; v.allowsUndo = true; v.importsGraphics = false
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false; v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false; v.isContinuousSpellCheckingEnabled = false; v.isGrammarCheckingEnabled = false; v.smartInsertDeleteEnabled = false
        v.font = code ? TextBox.mono : Theme.font(12, 500)
        v.textColor = Theme.text; v.inOurColors()
        v.textContainerInset = NSSize(width: 0, height: 0)
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        v.isVerticallyResizable = true; v.isHorizontallyResizable = false
        v.string = text
        v.prompt = prompt
        v.delegate = context.coordinator
        v.leave = { [weak k = context.coordinator] in k?.end() }
        v.enter = { [weak k = context.coordinator] in k?.begin() }
        v.arrive = { [weak handle] in handle?.arrived() }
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
        var leave: () -> Void = {}, enter: () -> Void = {}, arrive: () -> Void = {}
        private var outside: Any?

        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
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
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { listen(false); leave() } else { arrive() }
        }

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
        private var last = "", first = ""
        init(_ b: TextBox) { box = b }

        func begin() { typing = true; change = box.change; first = box.text; last = first; box.focus(true) }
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
            case #selector(NSResponder.cancelOperation(_:)):
                if !box.lines || box.code { last = first; v.string = first; box.giveUp() }
                v.window?.makeFirstResponder(nil)
                return true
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
    /// For turned things zero is upright. For directions zero points right, the way an angle is drawn.
    var up = false
    var lit = false
    let change: (Double, Bool) -> Void
    @State private var turn: (last: Double, sum: Double)?
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlName) private var name
    private let size: CGFloat = 19

    private func angle(_ p: CGPoint) -> Double {
        let y = Double(p.y - size / 2), x = Double(p.x - size / 2)
        return atan2(y, x) * 180 / Double.pi
    }
    private func round(_ v: Double) -> Double {
        let f = Held.keys
        if f.contains(.shift) { return (v / 15).rounded() * 15 }
        return f.contains(.option) ? (v * 10).rounded() / 10 : v.rounded()
    }

    var body: some View {
        let ink = turn != nil || over ? Theme.accentBright : (lit ? Theme.accent : Theme.text2)
        ZStack {
            Circle().fill(Theme.well.ui)
            Circle().strokeBorder((turn != nil || over ? Theme.edgeHover : Theme.edge).ui, lineWidth: 1)
            Capsule().fill(ink.ui).frame(width: 6.5, height: 1.6).offset(x: 4.2).rotationEffect(.degrees(value.truncatingRemainder(dividingBy: 360) - (up ? 90 : 0)))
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
        .opacity(enabled ? 1 : 0.55)
        .help("Turn it. Shift turns in steps of 15°")
        .accessibilityElement().accessibilityLabel(name).accessibilityValue(Calc.text(value, digits: 1) + "°")
        .accessibilityAdjustableAction { change(value + ($0 == .increment ? 15 : -15), true) }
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
                Checkers(size: 4, light: true)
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
