import AppKit
import EditCore
import EditRender
import SwiftUI

// Controls only the inspector needs.

/// Text that grows with its first dozen lines; more of them move in it, so that a page of credits leaves the settings below within reach. It changes what it belongs to while you type; a click elsewhere ends typing.
/// In `code`, and in text of a single line, Return ends it too (⌥Return starts a new line) and Escape gives up; text of several lines keeps what was typed.
/// Until someone types in it, it is only drawn: a real text view takes long to make, and most texts are just passed by.
struct TextBox: NSViewRepresentable {
    let text: String
    var prompt = ""
    var code = false
    var lines = true
    /// Room around the text that belongs to it: a click there starts typing too.
    var inset = NSSize.zero
    /// Lets the row put the cursor into it.
    var handle: Handle?
    /// Tab, and ⇧Tab.
    var tab: (_ back: Bool) -> Void = { _ in }
    var focus: (Bool) -> Void = { _ in }
    /// For Space before anything was typed: no text begins with one, and a title that was just added wants to be seen moving.
    var play: (() -> Void)?
    /// Takes back what was typed.
    var giveUp: () -> Void = {}
    /// Called with every letter: false, and true at the end.
    let change: (String, Bool) -> Void

    @MainActor final class Handle {
        fileprivate(set) weak var view: Sheet?
        /// Asked for before the field was in the window: it takes the cursor as soon as it is.
        private var waits = false
        func focus() {
            guard let v = view, v.window != nil else { waits = true; return }
            waits = false
            v.write()?.selectAll(nil)
            v.untouched()
        }
        fileprivate func arrived() { if waits { DispatchQueue.main.async { if self.waits { self.focus() } } } }
    }

    static let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    /// So many lines are shown at most.
    static let most = 12

    func makeCoordinator() -> Keeper { Keeper(self) }

    func makeNSView(context: Context) -> Sheet {
        let v = Sheet(code ? TextBox.mono : Theme.font(12, 500), inset, context.coordinator)
        v.text = text; v.prompt = prompt
        v.arrive = { [weak handle] in handle?.arrived() }
        handle?.view = v
        return v
    }

    func updateNSView(_ v: Sheet, context: Context) {
        context.coordinator.box = self
        v.prompt = prompt
        v.name = context.environment.controlName
        if !context.coordinator.typing { v.text = text }
    }

    func sizeThatFits(_ p: ProposedViewSize, nsView v: Sheet, context: Context) -> CGSize? {
        let w = max(20, p.width ?? 200)
        return CGSize(width: w, height: v.height(w))
    }

    /// AppKit's own way of setting text, once for all boxes: what is drawn looks just like what is typed in.
    @MainActor private enum Paper {
        private static let storage = NSTextStorage(), layout = NSLayoutManager(), page: NSTextContainer = {
            let c = NSTextContainer(size: NSSize(width: 100, height: 1e7))
            c.lineFragmentPadding = 0
            c.maximumNumberOfLines = most
            c.lineBreakMode = .byTruncatingTail
            layout.addTextContainer(c)
            storage.addLayoutManager(layout)
            return c
        }()
        private static func lay(_ s: String, _ f: NSFont, _ c: NSColor, _ width: CGFloat) {
            page.size.width = width
            // (Not all of a text as long as a book: this is done for every picture.)
            let words = NSMutableAttributedString(string: String(s.prefix(6000)), attributes: [.font: f, .foregroundColor: c])
            Theme.spaced(words, f)
            storage.setAttributedString(words)
            layout.ensureLayout(for: page)
        }
        static func height(_ s: String, _ f: NSFont, _ width: CGFloat) -> CGFloat {
            lay(s, f, Theme.text, width)
            return max(layout.defaultLineHeight(for: f), layout.usedRect(for: page).height).rounded(.up)
        }
        static func draw(_ s: String, _ f: NSFont, _ c: NSColor, in r: NSRect) {
            lay(s, f, c, r.width)
            let all = layout.glyphRange(for: page), end = layout.boundingRect(forGlyphRange: NSRange(location: max(0, all.upperBound - 1), length: 1), in: page)
            guard all.upperBound < layout.numberOfGlyphs, let g = NSGraphicsContext.current?.cgContext, let fade = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0.1)] as CFArray, locations: nil) else {
                return layout.drawGlyphs(forGlyphRange: all, at: r.origin)
            }
            // It goes on: the last lines fade away.
            g.beginTransparencyLayer(auxiliaryInfo: nil)
            layout.drawGlyphs(forGlyphRange: all, at: r.origin)
            g.setBlendMode(.destinationIn)
            g.drawLinearGradient(fade, start: CGPoint(x: 0, y: r.minY + end.minY - end.height), end: CGPoint(x: 0, y: r.minY + end.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            g.endTransparencyLayer()
        }
    }

    final class Sheet: NSView {
        private let font: NSFont, inset: NSSize, keeper: Keeper
        private var writer: Writer?, pane: Pane?
        var arrive: () -> Void = {}
        /// What the text is for.
        var name = ""
        var text = "" { didSet { if text != oldValue { writer?.string = text; needsDisplay = true } } }
        var prompt = "" { didSet { if prompt != oldValue { writer?.prompt = prompt; needsDisplay = true } } }

        init(_ f: NSFont, _ i: NSSize, _ k: Keeper) { font = f; inset = i; keeper = k; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); pane?.fit(page); needsDisplay = true; follow() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { arrive() } }
        private var page: NSRect { bounds.insetBy(dx: inset.width, dy: inset.height) }

        func height(_ width: CGFloat) -> CGFloat { Paper.height(writer?.string ?? text, font, max(1, width - 2 * inset.width)) + 2 * inset.height }
        override func draw(_ r: NSRect) {
            if writer == nil { Paper.draw(text.isEmpty ? prompt : text, font, text.isEmpty ? Theme.text3 : Theme.text, in: page) }
        }

        /// Puts the cursor into it.
        @discardableResult func write() -> NSTextView? {
            let v = writer ?? Writer(frame: page)
            if writer == nil {
                let p = Pane(v)
                v.setUp(font, text, prompt, keeper)
                v.left = { [weak self] in self?.put() }
                v.grown = { [weak self] in self?.invalidateIntrinsicContentSize() }
                v.moved = { [weak self] in self?.follow() }
                writer = v; pane = p
                p.fit(page)
                addSubview(p)
                needsDisplay = true
            }
            window?.makeFirstResponder(v)
            return v
        }
        fileprivate func untouched() { keeper.whole = true }
        /// The field someone types in stays in sight as a whole, also when it goes on below the inspector.
        private func follow() {
            guard writer != nil else { return }
            DispatchQueue.main.async { [weak self] in if let self, writer != nil { scrollToVisible(bounds) } }
        }
        /// Typing has ended: the text is only drawn again.
        private func put() {
            DispatchQueue.main.async { [self] in
                guard let v = writer, window?.firstResponder !== v else { return }
                pane?.removeFromSuperview()
                writer = nil; pane = nil
                needsDisplay = true
            }
        }
        override func mouseDown(with e: NSEvent) { write()?.mouseDown(with: e) }

        override func isAccessibilityElement() -> Bool { writer == nil }
        override func accessibilityRole() -> NSAccessibility.Role? { .textField }
        override func accessibilityLabel() -> String? { name }
        override func accessibilityValue() -> Any? { text }
        override func accessibilityPlaceholderValue() -> String? { prompt }
        override func accessibilityPerformPress() -> Bool { write() != nil }
    }

    /// What a long text moves in while someone types.
    private final class Pane: NSScrollView {
        private let writer: Writer
        init(_ v: Writer) {
            writer = v
            super.init(frame: v.frame)
            drawsBackground = false
            hasVerticalScroller = true; autohidesScrollers = true; scrollerStyle = .overlay
            verticalScrollElasticity = .none; horizontalScrollElasticity = .none
            documentView = v
        }
        required init?(coder: NSCoder) { nil }

        func fit(_ r: NSRect) {
            frame = r
            writer.minSize = NSSize(width: 0, height: r.height)
            writer.frame = NSRect(x: 0, y: 0, width: r.width, height: max(r.height, writer.frame.height))
            if !isLong { contentView.scroll(to: .zero) }
        }
        private var isLong: Bool { writer.frame.height > contentSize.height + 1 }
        /// Over a short text the wheel moves the inspector.
        override func scrollWheel(with e: NSEvent) { if isLong { super.scrollWheel(with: e) } else { nextResponder?.scrollWheel(with: e) } }
    }

    final class Writer: NSTextView {
        var prompt = "" { didSet { if prompt != oldValue { needsDisplay = true } } }
        fileprivate var left: () -> Void = {}, grown: () -> Void = {}, moved: () -> Void = {}
        private weak var keeper: Keeper?
        private var outside: Any?
        /// Undo takes back letters while someone types; afterwards all of it is one step of the project. (In the window's own list they would outlive this view, and Undo would crash.)
        private let steps = UndoManager()
        override var undoManager: UndoManager? { steps }

        fileprivate func setUp(_ f: NSFont, _ text: String, _ hint: String, _ k: Keeper) {
            isRichText = false; drawsBackground = false; allowsUndo = true; importsGraphics = false
            isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false; isAutomaticTextReplacementEnabled = false
            isAutomaticSpellingCorrectionEnabled = false; isContinuousSpellCheckingEnabled = false; isGrammarCheckingEnabled = false; smartInsertDeleteEnabled = false
            font = f; textColor = Theme.text; inOurColors()
            textContainerInset = .zero
            textContainer?.lineFragmentPadding = 0
            textContainer?.widthTracksTextView = true
            isVerticallyResizable = true; isHorizontallyResizable = false
            maxSize = NSSize(width: 1e7, height: 1e7)
            string = text; prompt = hint
            keeper = k; delegate = k
        }

        /// The words are as far apart as in what is only drawn. (Not while an input method puts a letter together.)
        private func space() {
            guard let s = textStorage, let f = font, s.length < 6000, !hasMarkedText() else { return }
            s.beginEditing()
            s.removeAttribute(.kern, range: NSRange(location: 0, length: s.length))
            Theme.spaced(s, f)
            s.endEditing()
            typingAttributes[.kern] = nil
        }
        override func didChangeText() { super.didChangeText(); space() }
        override var string: String { didSet { space() } }

        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { steps.removeAllActions(); keeper?.begin(); listen(true) }
            return ok
        }
        override func resignFirstResponder() -> Bool {
            listen(false)
            keeper?.end()
            left()
            return super.resignFirstResponder()
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { listen(false); keeper?.end() }
        }

        /// Ends typing when something else is clicked, before that click does what it does.
        private func listen(_ on: Bool) {
            if let outside { NSEvent.removeMonitor(outside) }
            outside = on ? NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
                if let self, e.window !== self.window || !self.visibleRect.insetBy(dx: -8, dy: -6).contains(self.convert(e.locationInWindow, from: nil)) { self.window?.makeFirstResponder(nil) }
                return e
            } : nil
        }

        override func scrollRangeToVisible(_ r: NSRange) { super.scrollRangeToVisible(r); moved() }

        override func draw(_ r: NSRect) {
            super.draw(r)
            if string.isEmpty, !prompt.isEmpty { (prompt as NSString).draw(at: .zero, withAttributes: [.font: font ?? TextBox.mono, .foregroundColor: Theme.text3]) }
        }
    }

    @MainActor final class Keeper: NSObject, NSTextViewDelegate {
        var box: TextBox
        private(set) var typing = false
        /// All of it is selected because the cursor was put here, and nothing has happened since.
        fileprivate var whole = false
        /// What the text belongs to when typing begins: something else may be selected by the time it ends.
        private var change: (String, Bool) -> Void = { _, _ in }
        private var last = "", first = ""
        init(_ b: TextBox) { box = b }

        func begin() { typing = true; change = box.change; first = box.text; last = first; box.focus(true) }
        func end() {
            guard typing else { return }
            typing = false; whole = false
            change(last == first ? last : told, true)
            box.focus(false)
        }
        func textDidChange(_ n: Notification) {
            guard let v = n.object as? NSTextView else { return }
            last = v.string
            (v as? Writer)?.grown()
            change(told, false)
        }
        private var told: String { box.lines && !box.code ? last.withoutEmptyEnd : last }
        func textViewDidChangeSelection(_ n: Notification) { whole = false }
        func textView(_ v: NSTextView, shouldChangeTextIn r: NSRange, replacementString s: String?) -> Bool {
            guard whole, s == " ", let play = box.play else { return true }
            DispatchQueue.main.async { v.window?.makeFirstResponder(nil); play() }
            return false
        }
        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
            switch s {
            case #selector(NSResponder.cancelOperation(_:)):
                if !box.lines || box.code { last = first; v.string = first; box.giveUp() }
                v.window?.makeFirstResponder(nil)
                return true
            case #selector(NSResponder.insertNewline(_:)):
                if box.lines, !box.code, !whole { return false }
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
        .spokenSlider(name, Calc.text(value, digits: 1) + "°") { change(value + $0 * 15, true) }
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
