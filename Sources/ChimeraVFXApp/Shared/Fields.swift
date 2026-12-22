import AppKit
import SwiftUI
import VFXCore

// Fields for values. All of them report each change with `done`: false while dragging, true once at the end, so a drag is one undo step.

/// Arithmetic in number fields: "1920/2", "(3+4)*2", "+10" and "*2" (from the present value), "50%" (of the present value).
enum Calc {
    static func value(_ text: String, now: Double) -> Double? {
        var s = text.lowercased().replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace && $0 != "×" && $0 != "°" }
        for unit in ["px", "db", "hz", "fps", "s"] where s.hasSuffix(unit) { s.removeLast(unit.count) }
        guard !s.isEmpty else { return nil }
        if s.hasSuffix("%"), let v = Double(s.dropLast()) { return now * v / 100 }
        // A sign in front of a number is ambiguous: "-5" is minus five, "+5", "*5" and "/5" change what is there, "-=5" and "+=5" are clear.
        if s.hasPrefix("-=") { s = "\(now)-(" + s.dropFirst(2) + ")" } else if s.hasPrefix("+=") { s = "\(now)+(" + s.dropFirst(2) + ")" } else if let f = s.first, "+*/".contains(f) { s = "\(now)\(f)(" + s.dropFirst() + ")" }
        var p = Parser(Array(s))
        guard let v = p.sum(), p.i == p.s.count, v.isFinite else { return nil }
        return v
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

/// A number: drag it sideways to change it (Shift for bigger steps, Option for finer ones), click it to type. Takes arithmetic.
struct NumberField: View {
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
    let change: (Double, Bool) -> Void

    @State private var typing = false
    @State private var text = ""
    @State private var from: Double?
    @State private var travelled: CGFloat = 0
    @State private var sum = 0.0
    @State private var over = false
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled

    init(_ value: Double, range: ClosedRange<Double>? = nil, step: Double? = nil, unit: String = "", digits: Int = 1, integer: Bool = false, width: CGFloat? = 58, lit: Bool = false, change: @escaping (Double, Bool) -> Void) {
        self.value = value; self.range = range; self.step = step; self.unit = unit; self.digits = digits; self.integer = integer; self.width = width; self.lit = lit; self.change = change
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

    var body: some View {
        ZStack {
            if typing {
                TextField("", text: $text)
                    .textFieldStyle(.plain).font(Theme.digits(11, .medium).ui).foregroundStyle(Theme.text.ui).multilineTextAlignment(.trailing).tint(Theme.accent.ui)
                    .focused($focused)
                    .onSubmit { commit(); typing = false }
                    .onExitCommand { typing = false }
                    .onChange(of: focused) { if !focused, typing { commit(); typing = false } }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { k in
                        let big = k.modifiers.contains(.shift) ? 10.0 : (k.modifiers.contains(.option) ? 0.1 : 1)
                        let v = fit((Calc.value(text, now: value) ?? value) + (k.key == .upArrow ? 1 : -1) * big)
                        text = Calc.text(v, digits: 3)
                        change(v, true)
                        return .handled
                    }
                    .padding(.horizontal, 6)
            } else {
                HStack(spacing: 1.5) {
                    Spacer(minLength: 0)
                    Text(Calc.text(value, digits: integer ? 0 : digits)).font(Theme.digits(11, .medium).ui).foregroundStyle((lit ? Theme.accentBright : Theme.text).ui)
                    if !unit.isEmpty { Text(unit).font(Theme.font(9.5, 500).ui).foregroundStyle(Theme.text3.ui) }
                }
                .lineLimit(1).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
            }
        }
        .frame(width: width, height: 21)
        .background(RoundedRectangle(cornerRadius: 5).fill((typing || over || from != nil ? Theme.well : Theme.well.faded(0.55)).ui))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder((typing ? Theme.accent : (over || from != nil ? Theme.edgeHover : Theme.edgeSoft)).ui, lineWidth: typing ? 1.2 : 1))
        .contentShape(Rectangle())
        .onHover { h in over = h; if enabled { if h, !typing { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } } }
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { g in
            guard !typing, enabled else { return }
            if from == nil { from = value; travelled = 0; sum = value }
            let f = NSEvent.modifierFlags, k = f.contains(.shift) ? 10.0 : (f.contains(.option) ? 0.1 : 1)
            sum += Double(g.translation.width - travelled) * perPoint * k
            travelled = g.translation.width
            let v = fit(sum)
            if v != value { change(v, false) }
        }.onEnded { _ in if from != nil { from = nil; change(fit(sum), true) } })
        .simultaneousGesture(TapGesture().onEnded { if !typing, enabled { text = Calc.text(value, digits: 4); typing = true; DispatchQueue.main.async { focused = true; DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSText)?.selectAll(nil) } } } })
        .opacity(enabled ? 1 : 0.4)
        .accessibilityElement().accessibilityValue(Calc.text(value, digits: digits) + unit)
    }

    private func commit() { if let v = Calc.value(text, now: value).map(fit), v != value { change(v, true) } }
}

/// A slider: a thin line that fills from where "nothing" is. Double-click it to go back to the default.
struct SlideBar: View {
    let value: Double
    let range: ClosedRange<Double>
    /// Where the fill starts, and what a double-click brings back.
    var origin: Double?
    var integer = false
    let change: (Double, Bool) -> Void
    @State private var over = false
    @State private var dragging = false
    @Environment(\.isEnabled) private var enabled

    init(_ value: Double, in range: ClosedRange<Double>, origin: Double? = nil, integer: Bool = false, change: @escaping (Double, Bool) -> Void) {
        self.value = value; self.range = range; self.origin = origin; self.integer = integer; self.change = change
    }

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width - 10), len = max(1e-9, range.upperBound - range.lowerBound)
            let at = { (v: Double) -> CGFloat in 5 + w * CGFloat(min(max((v - range.lowerBound) / len, 0), 1)) }
            let x = at(value), o = at(range.contains(origin ?? 0) && (range.lowerBound < 0) ? (origin ?? 0) : range.lowerBound)
            ZStack(alignment: .topLeading) {
                Capsule().fill(Theme.edge.ui).frame(width: w, height: 3).offset(x: 5, y: g.size.height / 2 - 1.5)
                Capsule().fill((dragging || over ? Theme.accentBright : Theme.accent).ui).frame(width: max(0, abs(x - o)), height: 3).offset(x: min(x, o), y: g.size.height / 2 - 1.5)
                if let d = origin, range.contains(d), abs(at(d) - x) > 7 { Capsule().fill(Theme.text3.ui).frame(width: 1.5, height: 7).offset(x: at(d) - 0.75, y: g.size.height / 2 - 3.5) }
                Circle().fill((dragging ? Theme.accentBright : Theme.text).ui).frame(width: dragging || over ? 11 : 9, height: dragging || over ? 11 : 9)
                    .shadow(color: .black.opacity(0.4), radius: 1.5, y: 0.5)
                    .position(x: x, y: g.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                dragging = true
                var v = range.lowerBound + Double((d.location.x - 5) / w).clamped(0, 1) * len
                if integer { v = v.rounded() } else if let o = origin, abs(at(o) - d.location.x) < 3, !NSEvent.modifierFlags.contains(.command) { v = o }
                if v != value { change(v, false) }
            }.onEnded { _ in dragging = false; change(value, true) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { if let o = origin { change(o, true) } })
        }
        .frame(height: 20).onHover { over = $0 }.opacity(enabled ? 1 : 0.4)
        .accessibilityElement().accessibilityValue(Calc.text(value))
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
    }
}

/// An on/off switch.
struct Switch: View {
    let on: Bool
    let change: (Bool) -> Void
    @Environment(\.isEnabled) private var enabled
    init(_ on: Bool, change: @escaping (Bool) -> Void) { self.on = on; self.change = change }
    var body: some View {
        Button { change(!on) } label: {
            Capsule().fill((on ? Theme.accentDeep : Theme.well).ui).overlay(Capsule().strokeBorder((on ? Theme.accent.faded(0.6) : Theme.edge).ui))
                .frame(width: 28, height: 16)
                .overlay(Circle().fill((on ? Theme.accentBright : Theme.text2).ui).frame(width: 10, height: 10).offset(x: on ? 6 : -6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).animation(.easeOut(duration: 0.12), value: on).opacity(enabled ? 1 : 0.4)
        .accessibilityAddTraits(.isToggle).accessibilityValue(on ? "On" : "Off")
    }
}
