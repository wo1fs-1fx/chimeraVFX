import AppKit
import EditCore
import SwiftUI

/// A color as hue (0…360), saturation and brightness (0…1): what the panel is worked with. It remembers the hue of a gray.
struct HSB: Equatable {
    var h = 0.0, s = 0.0, b = 1.0

    init(_ h: Double, _ s: Double, _ b: Double) { self.h = h; self.s = s; self.b = b }

    /// From a color; what can't be told from it (the hue of a gray, the saturation of black) is taken from `old`.
    init(_ c: RGBA, old: HSB = HSB(0, 0, 1)) {
        let hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b), d = hi - lo
        b = hi
        s = hi > 0 ? d / hi : old.s
        guard d > 1e-6 else { h = old.h; return }
        var x = 0.0
        if hi == c.r { x = (c.g - c.b) / d } else if hi == c.g { x = 2 + (c.b - c.r) / d } else { x = 4 + (c.r - c.g) / d }
        h = (x * 60 + 360).truncatingRemainder(dividingBy: 360)
    }

    func rgba(_ a: Double = 1) -> RGBA {
        let x = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60, i = Int(x), f = x - Double(i)
        let p = b * (1 - s), q = b * (1 - s * f), t = b * (1 - s * (1 - f))
        switch i {
        case 0: return RGBA(b, t, p, a)
        case 1: return RGBA(q, b, p, a)
        case 2: return RGBA(p, b, t, a)
        case 3: return RGBA(p, q, b, a)
        case 4: return RGBA(t, p, b, a)
        default: return RGBA(b, p, q, a)
        }
    }
}

/// A color in a row: a swatch that opens the panel, and the hex number to type.
struct ColorWell: View {
    let color: RGBA
    /// Names the panel this well opens.
    static let swatch: CGFloat = 34
    let id: String
    var mixed = false
    var lit = false
    var place: String?
    /// The color may be left out altogether.
    var clear = false
    /// False while it is still changing.
    let change: (RGBA, Bool) -> Void
    @Environment(\.hostWindow) private var window
    @Environment(\.colorSource) private var source
    @Environment(\.isEnabled) private var enabled
    @Environment(\.fieldRing) private var ring
    @Environment(\.controlName) private var name
    @State private var over = false
    @State private var typing = false
    @State private var text = ""
    /// The text when typing began. A color can have finer steps than its six digits: they stay when nothing was typed.
    @State private var first = ""
    @State private var live = Live()

    /// Hands the panel the newest color and what to do with a change, however often the row is drawn again.
    @MainActor @Observable final class Live { var color = RGBA.white; @ObservationIgnored var change: (RGBA, Bool) -> Void = { _, _ in } }

    var body: some View {
        HStack(spacing: Columns.gap) {
            GeometryReader { g in
                Button { open(g.frame(in: .global)) } label: { Swatch(color: color, over: over).contentShape(Rectangle()) }
                    .ownButton().onHover { over = $0 }.help("Choose a color").accessibilityLabel(name.isEmpty ? "Color" : name).accessibilityValue(said)
            }
            .frame(width: ColorWell.swatch, height: 19)
            Group {
                if typing {
                    TypeLine(text: $text, end: finish).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                } else {
                    Text(said).font(Theme.digits(10.5, .medium).ui)
                        .foregroundStyle((lit ? Theme.accentBright : (color.a <= 0 || mixed ? Theme.text2 : Theme.text)).ui)
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 6).frame(height: 21).contentShape(Rectangle())
                        .onTapGesture { begin() }.cursor(.iBeam)
                        .accessibilityElement().accessibilityLabel(name.isEmpty ? "Color" : name).accessibilityValue(said).accessibilityAction { begin() }
                }
            }
            .frame(width: Columns.value, height: 21)
            .background(RoundedRectangle(cornerRadius: 5).fill((typing ? Theme.well : Theme.well.faded(0.55)).ui))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder((typing ? Theme.accent : Theme.edgeSoft).ui, lineWidth: typing ? 1.2 : 1))
        }
        .opacity(enabled ? 1 : 0.55)
        .modifier(RingPlace(place: place) { begin() })
        .onChange(of: color, initial: true) { live.color = color }
    }

    private var said: String { mixed ? "–" : (color.a <= 0 ? "None" : String(color.hex.dropFirst().prefix(6))) }

    private func begin() {
        guard enabled, !typing else { return }
        text = mixed ? "" : String(color.hex.dropFirst())
        first = text
        live.change = change
        typing = true
    }

    private func finish(_ how: TypeLine.End) {
        typing = false
        if how != .escape, text != first, let c = RGBA(text), c != color || mixed { live.change(c, true) }
        if let place, how == .tab || how == .backtab { ring?.go(from: place, back: how == .backtab) }
    }

    private func open(_ r: CGRect) {
        let live = live
        live.color = color
        live.change = change
        let used = source.gather()
        source.open(id, at: r, of: window.window, size: ColorPanel.size(used.count)) { ColorPanel(live: live, source: source, clear: clear, used: used) }
    }
}

/// Where the color panel gets its swatches and pickers from, and where it opens.
@MainActor
final class ColorSource {
    weak var model: AppModel?
    /// The panel the wells are in, in the window's coordinates: the color panel opens beside it.
    var side: () -> CGRect = { .zero }

    nonisolated init() {}

    func open<V: View>(_ id: String, at r: CGRect, of w: NSWindow?, size: CGSize, @ViewBuilder _ panel: () -> V) {
        let s = side(), m = model
        Flyout.shared.show("color " + id, beside: s == .zero ? r : s, at: r, of: w, size: size, keys: { e in m.map { Shortcuts.handle(e, $0) } ?? false }, stays: { m?.viewer.picking ?? false },
                           closed: { Recent.colors.keep() }, panel)
    }

    /// The colors of the project's clips, the most used first.
    func gather() -> [RGBA] {
        // By their hex numbers: what looks the same is the same.
        var count: [String: Int] = [:]
        func see(_ props: [String: Prop]) {
            for p in props.values {
                if case .color(let c) = p.value, c.a > 0 { count[c.hex, default: 0] += 1 }
                for k in p.keys.prefix(8) { if case .color(let c) = k.v, c.a > 0 { count[c.hex, default: 0] += 1 } }
            }
        }
        for c in model?.project?.comps ?? [] {
            if c.background != .black { count[c.background.hex, default: 0] += 1 }
            for k in c.clips { see(k.props); for e in k.effects { see(e.params) } }
        }
        return count.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(18).compactMap { RGBA($0.key) }
    }
}

private struct SourceKey: EnvironmentKey { static let defaultValue = ColorSource() }
extension EnvironmentValues { var colorSource: ColorSource { get { self[SourceKey.self] } set { self[SourceKey.self] = newValue } } }

/// The last things that were chosen, newest first. What is being tried only counts once the panel closes.
@MainActor
final class Recent {
    static let colors = Recent("recentColors", 9), fonts = Recent("recentFonts", 6), effects = Recent("recentEffects", 5)
    private let key: String, most: Int
    private var waiting: String?
    init(_ key: String, _ most: Int) { self.key = key; self.most = most }
    var list: [String] { Saved.list(key) }
    func try_(_ s: String) { waiting = s }
    func keep() { if let w = waiting { add(w) }; waiting = nil }
    func add(_ s: String) { Saved.set(key, Array(([s] + list.filter { $0 != s }).prefix(most))) }
}

/// The color panel: a square of saturation and brightness, strips for hue and see-through, fields, pickers and swatches.
struct ColorPanel: View {
    let live: ColorWell.Live
    let source: ColorSource
    var clear = false
    /// The colors the project uses.
    let used: [RGBA]
    @State private var hsb = HSB(0, 0, 1)
    @State private var alpha = 1.0
    /// What this panel set last: another color comes from elsewhere (undo, an agent, a picker).
    @State private var mine: RGBA?
    @State private var first: RGBA?
    @State private var typing = false
    @State private var text = ""

    private let wide: CGFloat = 208
    /// As high as its swatches need.
    static func size(_ used: Int) -> CGSize {
        var h: CGFloat = 294
        for n in [max(1, used), Recent.colors.list.count, theme.count] where n > 0 { h += 23 + CGFloat((n + 8) / 9) * 23 }
        return CGSize(width: 232, height: h)
    }
    static let theme: [RGBA] = [0xFFFFFF, 0xE3E0EA, 0x9F9AAC, 0x5A526D, 0x211F28, 0x000000, 0xB48EF7, 0x6A49B0, 0x93D4EE, 0x8EE6AB, 0xE2B062, 0xE8776A, 0xEE9CC2, 0xFFD9A0, 0x2F6BFF, 0xFF3B30, 0xFFD60A, 0x00C2A8].map { RGBA(hex: $0) }

    var body: some View {
        let now = hsb.rgba(alpha)
        VStack(alignment: .leading, spacing: 0) {
            square.frame(width: wide, height: 142)
            strip(hsb.h / 360, Gradient(colors: stride(from: 0.0, through: 360, by: 60).map { HSB($0, 1, 1).rgba().ns.ui }), knob: HSB(hsb.h, 1, 1).rgba()) { u, done in var c = hsb; c.h = min(359.99, u * 360); paint(c, done) }.padding(.top, 10)
            strip(alpha, Gradient(colors: [now.opacity(0).ns.ui, hsb.rgba().ns.ui]), checkers: true, knob: now) { u, done in fade((u * 100).rounded() / 100, done) }.padding(.top, 8)
            HStack(spacing: 6) {
                // Before and after, side by side; the old one can be clicked back.
                HStack(spacing: 0) {
                    Rectangle().fill((first ?? now).ns.ui).onTapGesture { if let f = first { take(f) } }.help("How it was. Click to go back")
                    Rectangle().fill(now.ns.ui)
                }
                .background(Checkers(size: 4, light: true)).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.16))).frame(width: 40, height: 21)
                hex
                IconButton("eyedropper", "Pick from the picture", on: source.model?.viewer.picking ?? false, size: 21, glyph: 11) { pick() }
                IconButton("display", "Pick from anywhere on the screen", size: 21, glyph: 11) { if !Saved.testing { NSColorSampler().show { c in MainActor.assumeIsolated { if let c { take(RGBA(c)) } } } } }
            }
            .padding(.top, 11)
            HStack(spacing: 5) {
                part("R", now.r * 255, 255) { v, d in paint(HSB(RGBA(v / 255, now.g, now.b), old: hsb), d) }
                part("G", now.g * 255, 255) { v, d in paint(HSB(RGBA(now.r, v / 255, now.b), old: hsb), d) }
                part("B", now.b * 255, 255) { v, d in paint(HSB(RGBA(now.r, now.g, v / 255), old: hsb), d) }
                part("A", alpha * 100, 100) { v, d in fade(v / 100, d) }
            }
            .padding(.top, 7)
            HStack(spacing: 5) {
                part("H", hsb.h, 360) { v, d in var c = hsb; c.h = v; paint(c, d) }
                part("S", hsb.s * 100, 100) { v, d in var c = hsb; c.s = v / 100; paint(c, d) }
                part("B", hsb.b * 100, 100) { v, d in var c = hsb; c.b = v / 100; paint(c, d) }
                if clear { TextButton("None", height: 21) { fade(0, true) }.frame(maxWidth: .infinity) } else { Color.clear.frame(height: 21) }
            }
            .padding(.top, 5)
            group("In This Project", used, empty: "Colors you use show here")
            group("Recent", Recent.colors.list.compactMap { RGBA($0) }, empty: "")
            group("Basics", ColorPanel.theme, empty: "")
        }
        .padding(12)
        .onAppear { sync(); first = live.color }
        .onChange(of: live.color) { if live.color != mine { sync() } }
    }

    // MARK: Parts

    private var square: some View {
        GeometryReader { g in
            let s = g.size
            ZStack(alignment: .topLeading) {
                Rectangle().fill(HSB(hsb.h, 1, 1).rgba().ns.ui)
                Rectangle().fill(LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
                Rectangle().fill(LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom))
            }
            .compositingGroup().clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.08)))
            .overlay(Knob(color: hsb.rgba()).position(x: CGFloat(hsb.s) * s.width, y: CGFloat(1 - hsb.b) * s.height))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in at(d.location, s, false) }.onEnded { d in at(d.location, s, true) })
        }
    }
    private func at(_ p: CGPoint, _ s: CGSize, _ done: Bool) {
        var c = hsb
        c.s = Double(p.x / s.width).clamped(0, 1)
        c.b = 1 - Double(p.y / s.height).clamped(0, 1)
        paint(c, done)
    }

    private func strip(_ u: Double, _ g: Gradient, checkers: Bool = false, knob: RGBA, _ move: @escaping (Double, Bool) -> Void) -> some View {
        GeometryReader { r in
            let w = r.size.width - 12
            ZStack {
                if checkers { Checkers(size: 4, light: true).clipShape(Capsule()) }
                Capsule().fill(LinearGradient(gradient: g, startPoint: .leading, endPoint: .trailing))
            }
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08)))
            .overlay(Knob(color: knob).position(x: 6 + CGFloat(u.clamped(0, 1)) * w, y: r.size.height / 2))
            .contentShape(Rectangle().inset(by: -3))
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in move(Double((d.location.x - 6) / w).clamped(0, 1), false) }.onEnded { d in move(Double((d.location.x - 6) / w).clamped(0, 1), true) })
        }
        .frame(width: wide, height: 12)
    }

    private struct Knob: View {
        let color: RGBA
        var body: some View {
            Circle().fill(color.opacity(color.a > 0 ? 1 / color.a : 1).ns.ui).frame(width: 13, height: 13)
                .overlay(Circle().strokeBorder(.white, lineWidth: 2)).overlay(Circle().inset(by: -0.5).stroke(.black.opacity(0.45), lineWidth: 0.8))
        }
    }

    private func part(_ mark: String, _ v: Double, _ most: Double, _ change: @escaping (Double, Bool) -> Void) -> some View {
        NumberField(v.rounded(), range: 0...most, step: most > 200 ? 1 : 0.5, digits: 0, integer: true, width: nil, mark: mark, change: change)
    }

    private var hex: some View {
        Group {
            if typing {
                TypeLine(text: $text, align: .left) { how in typing = false; if how != .escape, text != hsb.rgba(alpha).hex, let c = RGBA(text) { take(c) } }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
            } else {
                Text(hsb.rgba().hex).font(Theme.digits(11, .medium).ui).foregroundStyle(Theme.text.ui).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 7).frame(height: 21).contentShape(Rectangle())
                    .onTapGesture { text = hsb.rgba(alpha).hex; typing = true }.cursor(.iBeam)
            }
        }
        .frame(height: 21).well(typing, radius: 5).help("A hex number, or a name like “coral”")
    }

    @ViewBuilder private func group(_ title: String, _ list: [RGBA], empty: String) -> some View {
        if !list.isEmpty || !empty.isEmpty {
            Label10(title, color: Theme.text3).frame(height: 12).padding(.top, 10).padding(.bottom, 5)
            if list.isEmpty { Text(empty).font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui).frame(height: 19) } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(0..<((list.count + 8) / 9), id: \.self) { y in
                        HStack(spacing: 4.6) { ForEach(list[(y * 9)..<min(list.count, y * 9 + 9)], id: \.self) { c in SwatchButton(color: c) { take(c) } } }
                    }
                }
            }
        }
    }

    private struct SwatchButton: View {
        let color: RGBA
        let action: () -> Void
        @State private var over = false
        var body: some View { Button(action: action) { Swatch(color: color, radius: 4, over: over).frame(width: 19, height: 19) }.ownButton().onHover { over = $0 }.help(color.hex) }
    }

    // MARK: Changing

    private func sync() { hsb = HSB(live.color, old: hsb); alpha = live.color.a; mine = live.color }
    /// Another color. One chosen while there was none is meant to be seen.
    private func paint(_ c: HSB, _ done: Bool) { hsb = c; if alpha <= 0 { alpha = 1 }; send(done) }
    private func fade(_ a: Double, _ done: Bool) { alpha = a; send(done) }
    private func send(_ done: Bool) {
        let c = hsb.rgba(alpha)
        mine = c
        Recent.colors.try_(c.hex)
        live.change(c, done)
    }
    private func take(_ c: RGBA) { hsb = HSB(c, old: hsb); alpha = c.a; send(true) }
    private func pick() {
        guard let v = source.model?.viewer else { return }
        if v.picking { v.endPick(nil) } else { v.pick { c in if let c { take(c) } } }
    }
}
