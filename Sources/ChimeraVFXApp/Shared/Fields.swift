import AppKit
import SwiftUI
import VFXCore

// Fields for values. All of them report each change with `done`: false while dragging, true once at the end, so a drag is one undo step.

/// Arithmetic in number fields: "1920/2", "(3+4)*2", "+10" and "*2" (from the present value), "50%" (of the present value).
enum Calc {
    static func value(_ text: String, now: Double) -> Double? {
        var s = bare(text).filter { $0 != "×" && $0 != "°" }
        for unit in ["px", "db", "hz", "fps", "s"] where s.hasSuffix(unit) { s.removeLast(unit.count) }
        guard !s.isEmpty else { return nil }
        if s.hasSuffix("%"), let v = Double(s.dropLast()) { return now * v / 100 }
        // A sign in front of a number is ambiguous: "-5" is minus five, "+5", "*5" and "/5" change what is there, "-=5" and "+=5" are clear.
        if s.hasPrefix("-=") { s = "\(now)-(" + s.dropFirst(2) + ")" } else if s.hasPrefix("+=") { s = "\(now)+(" + s.dropFirst(2) + ")" } else if let f = s.first, "+*/".contains(f) { s = "\(now)\(f)(" + s.dropFirst() + ")" }
        var p = Parser(Array(s))
        guard let v = p.sum(), p.i == p.s.count, v.isFinite else { return nil }
        return v
    }

    private static func bare(_ text: String) -> String { text.lowercased().replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "\u{2212}", with: "-").filter { !$0.isWhitespace } }

    /// What is typed into a field of percents: "50%" is fifty there, not half of what is there. A volume can be given in decibels: "-6 dB" is
    /// about 50, and "+3 dB" makes it louder by as much.
    static func percents(_ text: String) -> String {
        let s = bare(text).replacingOccurrences(of: "%", with: "")
        guard s.hasSuffix("db"), let d = Double(s.dropLast(2).replacingOccurrences(of: "=", with: "")) else { return s }
        let v = pow(10, d / 20)
        return s.hasPrefix("+") || s.hasPrefix("-=") ? "*\(v)" : "\(v * 100)"
    }

    /// True for what changes a number instead of setting it: "+10", "*2", "-=5", "50%".
    static func isChange(_ text: String) -> Bool {
        let s = text.trimmingCharacters(in: .whitespaces)
        return s.hasPrefix("-=") || s.hasSuffix("%") || s.first.map { "+*/".contains($0) } ?? false
    }

    private struct Parser {
        let s: [Character]
        var i = 0
        init(_ s: [Character]) { self.s = s }
        mutating func sum() -> Double? {
            guard var v = product() else { return nil }
            while i < s.count, s[i] == "+" || s[i] == "-" { let op = s[i]; i += 1; guard let r = product() else { return nil }; v = op == "+" ? v + r : v - r }
            return v
        }
        mutating func product() -> Double? {
            guard var v = atom() else { return nil }
            while i < s.count, s[i] == "*" || s[i] == "/" { let op = s[i]; i += 1; guard let r = atom() else { return nil }; v = op == "*" ? v * r : v / r }
            return v
        }
        mutating func atom() -> Double? {
            guard i < s.count else { return nil }
            if s[i] == "-" { i += 1; return atom().map { -$0 } }
            if s[i] == "+" { i += 1; return atom() }
            if s[i] == "(" { i += 1; let v = sum(); guard i < s.count, s[i] == ")" else { return nil }; i += 1; return v }
            let a = i
            while i < s.count, s[i].isNumber || s[i] == "." || s[i] == "e" || (s[i] == "-" && i > a && s[i - 1] == "e") { i += 1 }
            return Double(String(s[a..<i]))
        }
    }

    /// 12, 12.5, 0.25: as many digits as say something, at most `digits`.
    static func text(_ v: Double, digits: Int = 2) -> String {
        guard v.isFinite else { return "–" }
        var s = String(format: "%.\(max(0, digits))f", v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s == "-0" ? "0" : s
    }
}

/// What goes with a change that is happening now.
@MainActor
enum Held {
    /// The modifier keys: every click and every step of a drag brings them along.
    static var keys: NSEvent.ModifierFlags { NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags }
    /// Set while a number changes by something, not to something: dragged, stepped with the arrow keys, typed as "+10" or "*2". Where a field
    /// stands for several things, each of them goes on from its own number.
    private(set) static var change: ((Double) -> Double)?
    static func by(_ f: @escaping (Double) -> Double, _ run: () -> Void) { change = f; run(); change = nil }
}

/// The fields of a panel in their order, so Tab goes on from one to the next. A panel puts it into the environment as `fieldRing`.
@MainActor @Observable
final class FieldRing {
    /// The field that is to start typing.
    var wanted: String?
    @ObservationIgnored var order: () -> [String] = { [] }

    func go(from place: String, back: Bool = false) {
        let all = order()
        // (From the only field there is nowhere to go: typing just ends.)
        guard let i = all.firstIndex(of: place), all.count > 1 else { return }
        wanted = all[(i + (back ? all.count - 1 : 1)) % all.count]
    }
}

private struct RingKey: EnvironmentKey { static let defaultValue: FieldRing? = nil }
extension EnvironmentValues { var fieldRing: FieldRing? { get { self[RingKey.self] } set { self[RingKey.self] = newValue } } }

private struct NameKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    /// What the label beside a control says. A row tells it, so VoiceOver can say what the control is for.
    var controlName: String { get { self[NameKey.self] } set { self[NameKey.self] = newValue } }
}

/// Starts typing in a field when the ring comes to it.
struct RingPlace: ViewModifier {
    let place: String?
    let begin: () -> Void
    @Environment(\.fieldRing) private var ring
    func body(content: Content) -> some View {
        content.onChange(of: ring?.wanted, initial: true) { if let place, ring?.wanted == place { ring?.wanted = nil; begin() } }
    }
}

extension NSTextView {
    /// The cursor and what is selected, in the app's purple.
    func inOurColors() {
        insertionPointColor = Theme.accent
        selectedTextAttributes = [.backgroundColor: Theme.accentDeep.faded(0.7)]
    }
}

/// The text field behind a value while it is typed: it takes the focus and selects everything as it appears, and says how typing ended.
struct TypeLine: NSViewRepresentable {
    enum End { case enter, escape, tab, backtab, away }
    @Binding var text: String
    var font = Theme.digits(11, .medium)
    var align = NSTextAlignment.right
    /// The up and down keys: 1 or -1, ten times that with Shift, a tenth with Option.
    var step: ((Double) -> Void)?
    let end: (End) -> Void

    func makeCoordinator() -> Keeper { Keeper(self) }

    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.font = font; f.textColor = Theme.text; f.alignment = align; f.stringValue = text
        f.usesSingleLineMode = true; f.lineBreakMode = .byClipping; f.cell?.isScrollable = true
        f.setContentHuggingPriority(.init(1), for: .horizontal); f.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        f.delegate = context.coordinator
        f.leave = { [weak k = context.coordinator] in k?.finish(.away) }
        return f
    }

    func updateNSView(_ f: Field, context: Context) {
        context.coordinator.line = self
        if f.stringValue != text {
            f.stringValue = text
            if let e = f.currentEditor() { e.string = text; e.selectAll(nil) }
        }
        // Typing ended and began again before this field was gone: it starts over.
        if context.coordinator.startOver() { f.focus() }
    }

    final class Field: NSTextField {
        var leave: () -> Void = {}
        private var outside: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
            guard window != nil else { return }
            // A click anywhere else ends typing before it does what it does, so the value goes where it belongs.
            outside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
                if let self, e.window !== self.window || !self.bounds.insetBy(dx: -7, dy: -5).contains(self.convert(e.locationInWindow, from: nil)) { self.leave() }
                return e
            }
            focus()
        }

        func focus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let w = self.window else { return }
                w.makeFirstResponder(self)
                (self.currentEditor() as? NSTextView)?.inOurColors()
            }
        }
    }

    @MainActor final class Keeper: NSObject, NSTextFieldDelegate {
        var line: TypeLine
        private var over = false
        init(_ l: TypeLine) { line = l }

        func finish(_ how: End) { if !over { over = true; line.end(how) } }
        func startOver() -> Bool { defer { over = false }; return over }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSTextField { line.text = f.stringValue } }
        func controlTextDidEndEditing(_ n: Notification) { finish(.away) }

        func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
            let e = NSApp.currentEvent.flatMap { $0.type == .keyDown ? $0 : nil }
            if let step = line.step, s == #selector(NSResponder.moveUp(_:)) || s == #selector(NSResponder.moveDown(_:)) || e?.keyCode == 125 || e?.keyCode == 126 {
                let up = s == #selector(NSResponder.moveUp(_:)) || e?.keyCode == 126, f = e?.modifierFlags ?? []
                step((up ? 1 : -1) * (f.contains(.shift) ? 10 : (f.contains(.option) ? 0.1 : 1)))
                return true
            }
            switch s {
            case #selector(NSResponder.insertNewline(_:)): finish(.enter)
            case #selector(NSResponder.cancelOperation(_:)): finish(.escape)
            case #selector(NSResponder.insertTab(_:)): finish(.tab)
            case #selector(NSResponder.insertBacktab(_:)): finish(.backtab)
            default: return false
            }
            return true
        }
    }
}

/// A number: drag it sideways to change it (Shift for bigger steps, Option for finer ones), click it to type. Takes arithmetic.
struct NumberField: View {
    /// How a value is written and read when it isn't a plain number: a time, for example.
    struct Words {
        let show: (Double) -> String
        let read: (String, Double) -> Double?
    }

    let value: Double
    var range: ClosedRange<Double>?
    /// How much a point of dragging changes. nil works it out from the range.
    var step: Double?
    var unit = ""
    var digits = 1
    var integer = false
    var width: CGFloat? = 58
    /// Lit, for values that have keyframes.
    var lit = false
    /// A quiet letter at its left edge: x, y.
    var mark = ""
    /// Several things are selected and they differ: a dash instead of a number.
    var mixed = false
    var words: Words?
    /// Its name in the panel's `FieldRing`.
    var place: String?
    let change: (Double, Bool) -> Void

    @State private var typing = false
    @State private var text = ""
    @State private var from: Double?
    @State private var travelled: CGFloat = 0
    @State private var sum = 0.0
    /// What the last step of the drag gave.
    @State private var sent = 0.0
    @State private var over = false
    /// What was shown, and what is changed, when typing began: something else may be selected by the time it ends.
    @State private var began: (value: Double, text: String, change: (Double, Bool) -> Void)?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.fieldRing) private var ring
    @Environment(\.controlName) private var name

    init(_ value: Double, range: ClosedRange<Double>? = nil, step: Double? = nil, unit: String = "", digits: Int = 1, integer: Bool = false, width: CGFloat? = 58, lit: Bool = false,
         mark: String = "", mixed: Bool = false, words: Words? = nil, place: String? = nil, change: @escaping (Double, Bool) -> Void) {
        self.value = value; self.range = range; self.step = step; self.unit = unit; self.digits = digits; self.integer = integer; self.width = width; self.lit = lit
        self.mark = mark; self.mixed = mixed; self.words = words; self.place = place; self.change = change
    }

    private var perPoint: Double {
        if let step { return step }
        guard let r = range, r.upperBound - r.lowerBound < 2000 else { return 1 }
        return integer ? max(0.05, (r.upperBound - r.lowerBound) / 300) : (r.upperBound - r.lowerBound) / 400
    }
    private func fit(_ v: Double) -> Double {
        var x = integer ? v.rounded() : v
        if let r = range { x = min(max(x, r.lowerBound), r.upperBound) }
        return x
    }
    /// Dragging gives numbers as round as the ones shown.
    private func round(_ v: Double, fine: Bool) -> Double {
        guard words == nil else { return v }
        let k = pow(10, Double(digits + (fine ? 1 : 0)))
        return (v * k).rounded() / k
    }
    private var shown: String {
        guard mixed else { return words?.show(value) ?? Calc.text(value, digits: integer ? 0 : digits) }
        // Several numbers are dragged together: by how much.
        guard let from, words == nil else { return "–" }
        return (sent > from ? "+" : "") + Calc.text(sent - from, digits: integer ? 0 : digits)
    }

    var body: some View {
        let shown = shown, held = over || from != nil
        Canvas { c, size in
            let edge = typing ? 1.2 : 1, box = CGRect(origin: .zero, size: size)
            c.fill(Path(roundedRect: box, cornerRadius: 5), with: .color((typing || held ? Theme.well : Theme.well.faded(0.55)).ui))
            c.stroke(Path(roundedRect: box.insetBy(dx: edge / 2, dy: edge / 2), cornerRadius: 5 - edge / 2), with: .color((typing ? Theme.accent : (held ? Theme.edgeHover : Theme.edgeSoft)).ui), lineWidth: edge)
            if !typing { write(shown, &c, size) }
        }
        .overlay { if typing { TypeLine(text: $text, step: { nudge($0) }) { finish($0) }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4) } }
        .frame(width: width, height: 21)
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .cursor(enabled && !typing ? .resizeLeftRight : nil)
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { g in
            guard !typing, enabled else { return }
            if from == nil { from = value; travelled = 0; sum = value; sent = value }
            let f = Held.keys, k = f.contains(.shift) ? 10.0 : (f.contains(.option) ? 0.1 : 1)
            sum += Double(g.translation.width - travelled) * perPoint * k
            travelled = g.translation.width
            let v = fit(round(sum, fine: f.contains(.option)))
            if v != sent || v != value { send(v, false) }
        }.onEnded { _ in if from != nil { from = nil; send(fit(round(sum, fine: Held.keys.contains(.option))), true) } })
        .simultaneousGesture(TapGesture().onEnded { begin() })
        .modifier(RingPlace(place: place) { begin() })
        .opacity(enabled ? 1 : 0.55)
        .spokenSlider(mark.isEmpty ? name : "\(name) \(mark)", shown + (unit.first?.isLetter ?? false ? " " : "") + unit, press: { begin() }) { way in
            let wide = range.map { $0.upperBound - $0.lowerBound } ?? 100, by = words != nil ? step ?? 1 : (wide < 10 && !integer ? wide / 20 : 1)
            change(fit(value + way * by), true)
        }
    }

    /// The letter, the number and its unit. (Panels have many of these fields. Drawn as one picture they take half as long to appear as made of texts and shapes.)
    private func write(_ shown: String, _ c: inout GraphicsContext, _ size: CGSize) {
        let letter = mark.isEmpty ? nil : c.resolve(Text(mark).font(Theme.font(10, 550).ui).foregroundStyle(Theme.text3.ui))
        let number = c.resolve(Text(shown).font(Theme.digits(11, .medium).ui).foregroundStyle((mixed ? Theme.text2 : (lit ? Theme.accentBright : Theme.text)).ui))
        let unit = unit.isEmpty || mixed ? nil : c.resolve(Text(unit).font(Theme.font(9.5, 500).ui).foregroundStyle(Theme.text3.ui))
        var all = [letter, number, unit].compactMap { $0 }.map { ($0, $0.measure(in: CGSize(width: 1000, height: 100))) }
        func fits() -> CGFloat { (size.width - 12) / max(1, all.reduce(0) { $0 + $1.1.width } + 1.5 * CGFloat(all.count - 1)) }
        // A number is never cut off: too long for the field, it goes without its unit, and then all of it is a little smaller.
        if unit != nil, fits() < 0.94 { all.removeLast() }
        let k = min(1, max(0.7, fits())), dot = 1 / c.environment.displayScale
        var x = size.width - 6
        for (i, (t, s)) in all.enumerated().reversed() {
            let w = s.width * k, left = letter != nil && i == 0 ? 6 : x - w
            var c = c
            c.translateBy(x: (left / dot).rounded() * dot, y: ((size.height - s.height * k) / 2 / dot).rounded() * dot)
            if k < 1 { c.scaleBy(x: k, y: k) }
            c.draw(t, at: .zero, anchor: .topLeading)
            x -= w + 1.5
        }
    }

    private func send(_ v: Double, _ done: Bool) {
        let d = v - sent
        sent = v
        Held.by({ $0 + d }) { change(v, done) }
    }

    private func begin() {
        guard !typing, enabled else { return }
        text = mixed ? "" : (words?.show(value) ?? Calc.text(value, digits: 4))
        began = (value, text, change)
        typing = true
    }

    /// What was typed. nil when it isn't a number, or nothing was changed: the text has fewer digits than the value, reading it back would round it.
    private func read(_ b: (value: Double, text: String, change: (Double, Bool) -> Void)) -> Double? {
        let now = b.value
        if text == b.text { return nil }
        return (words.map { $0.read(text, now) } ?? Calc.value(typed, now: now)).map(fit)
    }
    private var typed: String { unit == "%" ? Calc.percents(text) : text }

    private func nudge(_ by: Double) {
        guard let b = began else { return }
        let v = fit((read(b) ?? b.value) + by * (words == nil ? 1 : (step ?? 1))), d = v - b.value
        text = words?.show(v) ?? Calc.text(v, digits: 3)
        began = (v, text, b.change)
        Held.by({ $0 + d }) { b.change(v, true) }
    }

    private func finish(_ how: TypeLine.End) {
        guard typing else { return }
        typing = false
        if how != .escape, let b = began, let v = read(b), v != b.value || mixed {
            let typed = typed
            if words == nil, Calc.isChange(typed) { Held.by({ Calc.value(typed, now: $0) ?? $0 }) { b.change(v, true) } } else { b.change(v, true) }
        }
        began = nil
        if let place, how == .tab || how == .backtab { ring?.go(from: place, back: how == .backtab) }
    }
}

extension View {
    /// The pointer's look over a view; nil leaves it as it is.
    @ViewBuilder func cursor(_ c: NSCursor?) -> some View {
        if #available(macOS 15, *) { pointerStyle(c.map { $0 == .resizeLeftRight ? .columnResize : ($0 == .iBeam ? .horizontalText : .link) }) } else { onHover { ($0 ? c ?? .arrow : .arrow).set() } }
    }
}

/// A slider: a thin line that fills from where "nothing" is. Double-click it to go back to the default.
struct SlideBar: View {
    let value: Double
    let range: ClosedRange<Double>
    /// Where the fill starts, and what a double-click brings back.
    var origin: Double?
    var integer = false
    /// Filled in purple. A panel full of sliders lights only the ones that were changed.
    var lit = true
    let change: (Double, Bool) -> Void
    @State private var over = false
    @State private var dragging = false
    /// The second click of a double-click brought the default back: the rest of it changes nothing.
    @State private var done = false
    /// Where the pointer was, and how far the knob has stayed behind it: with Option it goes a tenth of the way.
    @State private var last: CGFloat?
    @State private var behind: CGFloat = 0
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlName) private var name

    init(_ value: Double, in range: ClosedRange<Double>, origin: Double? = nil, integer: Bool = false, lit: Bool = true, change: @escaping (Double, Bool) -> Void) {
        self.value = value; self.range = range; self.origin = origin; self.integer = integer; self.lit = lit; self.change = change
    }

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width - 10), len = max(1e-9, range.upperBound - range.lowerBound)
            let at = { (v: Double) -> CGFloat in 5 + w * CGFloat(min(max((v - range.lowerBound) / len, 0), 1)) }
            let x = at(value), o = at(range.contains(origin ?? 0) && (range.lowerBound < 0) ? (origin ?? 0) : range.lowerBound)
            let fill = dragging || over ? (lit || dragging ? Theme.accentBright : Theme.text2) : (lit ? Theme.accent : Theme.faint)
            let spot = { (x: CGFloat) -> Double in
                let v = range.lowerBound + Double((x - 5) / w).clamped(0, 1) * len
                if integer { return v.rounded() }
                if let o = origin, abs(at(o) - x) < 3, Held.keys.isDisjoint(with: [.command, .option]) { return o }
                return v
            }
            // One picture, as a number field is. The knob's shadow reaches a little over the edge.
            Canvas { c, size in
                c.translateBy(x: 4, y: size.height / 2)
                func bar(_ x: CGFloat, _ w: CGFloat, _ h: CGFloat, _ ink: NSColor) { c.fill(Path(roundedRect: CGRect(x: x, y: -h / 2, width: w, height: h), cornerRadius: min(w, h) / 2), with: .color(ink.ui)) }
                bar(5, w, 3, Theme.edge)
                bar(min(x, o), abs(x - o), 3, fill)
                if let d = origin, range.contains(d), abs(at(d) - x) > 7 { bar(at(d) - 0.75, 1.5, 7, Theme.faint) }
                let r: CGFloat = dragging || over ? 5.5 : 4.5, dot = 1 / c.environment.displayScale
                c.addFilter(.shadow(color: .black.opacity(0.4), radius: 1.5, y: 0.5))
                c.fill(Path(ellipseIn: CGRect(x: ((x - r) / dot).rounded() * dot, y: -r, width: 2 * r, height: 2 * r)), with: .color((dragging ? Theme.accentBright : Theme.text).ui))
            }
            .padding(.horizontal, -4)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                if !dragging, let o = origin, let e = NSApp.currentEvent, e.type == .leftMouseDown, e.clickCount == 2 { done = true; change(o, true) }
                dragging = true
                guard !done else { return }
                if let last, Held.keys.contains(.option) { behind += (d.location.x - last) * 0.9 }
                last = d.location.x
                let v = spot(d.location.x - behind)
                if v != value { change(v, false) }
            }.onEnded { d in
                dragging = false
                if done { done = false } else { change(spot(d.location.x - behind), true) }
                last = nil; behind = 0
            })
        }
        .frame(height: 20).onHover { over = $0 }.opacity(enabled ? 1 : 0.55)
        .spokenSlider(name, Calc.text(value)) { change((value + $0 * max(integer ? 1 : 0, (range.upperBound - range.lowerBound) / 20)).clamped(range.lowerBound, range.upperBound), true) }
    }
}

extension View {
    /// VoiceOver finds a slider here, whatever it looks like: its name, its value in words, and one step up or down (1 or -1).
    func spokenSlider(_ name: String, _ value: String, press: (() -> Void)? = nil, step: @escaping (Double) -> Void) -> some View {
        accessibilityRepresentation {
            Slider(value: .constant(0.5)) { Text(name) }.accessibilityValue(value)
                .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
                .accessibilityAction { press?() }
        }
    }
}

/// A field that opens a menu of choices.
struct PickMenu<Content: View>: View {
    let title: String
    var symbol: String?
    var width: CGFloat?
    var lit = false
    @ViewBuilder let content: () -> Content
    @State private var over = false
    @Environment(\.controlName) private var name

    init(_ title: String, symbol: String? = nil, width: CGFloat? = nil, lit: Bool = false, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.symbol = symbol; self.width = width; self.lit = lit; self.content = content }

    var body: some View {
        Menu(content: content) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text2.ui) }
                Text(title).font(Theme.font(11, 520).ui).foregroundStyle((lit ? Theme.accentBright : Theme.text).ui).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7.5, weight: .bold)).foregroundStyle((over ? Theme.text2 : Theme.text3).ui)
            }
            .padding(.horizontal, 7).frame(height: 21)
            .background(RoundedRectangle(cornerRadius: 5).fill((over ? Theme.well : Theme.well.faded(0.55)).ui))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder((over ? Theme.edgeHover : Theme.edgeSoft).ui, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .plainMenu().frame(width: width).onHover { over = $0 }
        .accessibilityLabel(name.isEmpty ? title : name).accessibilityValue(name.isEmpty ? "" : title)
    }
}

/// An on/off switch.
struct Switch: View {
    static let width: CGFloat = 28
    let on: Bool
    let change: (Bool) -> Void
    init(_ on: Bool, change: @escaping (Bool) -> Void) { self.on = on; self.change = change }
    @Environment(\.controlName) private var name
    var body: some View {
        Button { change(!on) } label: {
            Capsule().fill((on ? Theme.accentDeep : Theme.well).ui).overlay(Capsule().strokeBorder((on ? Theme.accent.faded(0.6) : Theme.edge).ui))
                .frame(width: Switch.width, height: 16)
                .overlay(Circle().fill((on ? Theme.accentBright : Theme.text2).ui).frame(width: 10, height: 10).offset(x: on ? 6 : -6))
                .contentShape(Rectangle())
        }
        .ownButton().animation(.easeOut(duration: 0.12), value: on)
        .accessibilityAddTraits(.isToggle).accessibilityLabel(name).accessibilityValue(on ? "On" : "Off")
    }
}
