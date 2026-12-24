import AppKit
import EditCore
import SwiftUI

// The small parts every panel is made of. Use these instead of system controls, so the app looks like one piece.

/// "TRANSFORM": a quiet label over a group.
struct Label10: View {
    let text: String
    var color: NSColor = Theme.text2
    init(_ text: String, color: NSColor = Theme.text2) { self.text = text; self.color = color }
    var body: some View { Text(text.uppercased()).font(Theme.font(10, 600).ui).tracking(0.9).foregroundStyle(color.ui).lineLimit(1) }
}

private struct TabStopsKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    /// Whether our buttons are stops for the Tab key, for people who have the system move it through everything. A panel that scrolls hundreds of
    /// them says no: SwiftUI works out the order of the whole window again for every one that comes into view.
    var tabStops: Bool { get { self[TabStopsKey.self] } set { self[TabStopsKey.self] = newValue } }
}

/// A button that is all label, as SwiftUI's plain ones.
struct OwnButton: PrimitiveButtonStyle {
    private struct Face: View {
        let button: Configuration
        @State private var down = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.tabStops) private var stops
        var body: some View {
            if stops || !enabled { Button(button).buttonStyle(.plain) } else {
                button.label.opacity(down ? 0.75 : 1)._onButtonGesture(pressing: { down = $0 }, perform: { button.trigger() })
            }
        }
    }
    func makeBody(configuration: Configuration) -> some View { Face(button: configuration) }
}

/// The same for what is there once in every line of a long panel: it takes half as long to appear.
struct LightButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var down = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.tabStops) private var stops
    var body: some View {
        if stops || !enabled { Button(action: action, label: label).buttonStyle(.plain) } else {
            label().opacity(down ? 0.75 : 1)._onButtonGesture(pressing: { down = $0 }, perform: action).accessibilityElement().accessibilityAddTraits(.isButton).accessibilityAction(.default, action)
        }
    }
}

/// A square button with a symbol: quiet until the pointer is over it, lit when `on`.
struct IconButton: View {
    let symbol: String
    var help = ""
    var on = false
    var size: CGFloat = 24
    var glyph: CGFloat = 12
    var tint: NSColor = Theme.text2
    let action: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled

    init(_ symbol: String, _ help: String = "", on: Bool = false, size: CGFloat = 24, glyph: CGFloat = 12, tint: NSColor = Theme.text2, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.on = on; self.size = size; self.glyph = glyph; self.tint = tint; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: glyph, weight: .medium))
                .foregroundStyle((on ? Theme.accent : (over ? Theme.text : tint)).ui)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: 6).fill((on ? Theme.wash : (over ? Theme.hover.faded(0.7) : .clear)).ui))
                .contentShape(Rectangle())
        }
        .ownButton()
        .opacity(enabled ? 1 : 0.35)
        .onHover { over = $0 }
        .help(help)
        .accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A button with words. `.accent` is for the one main action of a place.
struct TextButton: View {
    enum Style { case plain, accent, danger }
    let title: String
    var symbol: String?
    var style = Style.plain
    var height: CGFloat = 26
    let action: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, symbol: String? = nil, style: Style = .plain, height: CGFloat = 26, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.style = style; self.height = height; self.action = action
    }

    var body: some View {
        // As low as a field in a row, it looks like one: smaller letters, tighter corners.
        let low = height < 22, r: CGFloat = low ? 5 : 7
        Button(action: action) {
            HStack(spacing: low ? 5 : 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: low ? 10 : 11, weight: .semibold)) }
                Text(title).font(Theme.font(low ? 11 : 12, style == .accent ? 650 : 550).ui)
            }
            .foregroundStyle(ink.ui)
            .padding(.horizontal, low ? 9 : 12)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: r).fill(fill.ui))
            .overlay(RoundedRectangle(cornerRadius: r).strokeBorder((main ? NSColor.clear : (over ? Theme.edgeHover : Theme.edge)).ui, lineWidth: 1))
            .contentShape(Rectangle())
        }
        // (SwiftUI dims a button that can't be pressed by itself.)
        .ownButton()
        .opacity(enabled || style != .accent ? 1 : 0.7)
        .onHover { over = $0 }
    }

    /// The main button is only purple while it can be pressed: dark letters on a faded purple can't be read.
    private var main: Bool { style == .accent && enabled }
    private var ink: NSColor { main ? Theme.accentInk : (style == .danger ? Theme.bad : (style == .accent ? Theme.text3 : Theme.text)) }
    private var fill: NSColor { main ? (over ? Theme.accentBright : Theme.accent) : (over && enabled ? Theme.hover : Theme.raised) }
}

/// A row of choices, one of which is on.
struct Segments<T: Hashable>: View {
    struct Item { let id: T; let title: String?; let symbol: String?; let help: String }
    let items: [Item]
    @Binding var value: T
    var height: CGFloat = 24
    var fills = false
    @Environment(\.controlName) private var name

    init(_ value: Binding<T>, _ items: [(T, String)], height: CGFloat = 24, fills: Bool = false) {
        _value = value; self.items = items.map { Item(id: $0.0, title: $0.1, symbol: nil, help: "") }; self.height = height; self.fills = fills
    }
    /// Short words that need an explanation.
    init(words value: Binding<T>, _ items: [(T, String, String)], height: CGFloat = 24, fills: Bool = false) {
        _value = value; self.items = items.map { Item(id: $0.0, title: $0.1, symbol: nil, help: $0.2) }; self.height = height; self.fills = fills
    }
    init(symbols value: Binding<T>, _ items: [(T, String, String)], height: CGFloat = 24, fills: Bool = false) {
        _value = value; self.items = items.map { Item(id: $0.0, title: nil, symbol: $0.1, help: $0.2) }; self.height = height; self.fills = fills
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { i in
                let it = items[i], on = it.id == value
                Button { value = it.id } label: {
                    Group {
                        if let s = it.symbol { Image(systemName: s).font(.system(size: 11.5, weight: .medium)) } else { Text(it.title ?? "").font(Theme.font(11, on ? 650 : 520).ui).fixedSize(horizontal: fills, vertical: false) }
                    }
                    .foregroundStyle((on ? Theme.accentBright : Theme.text2).ui)
                    .padding(.horizontal, fills ? 3 : (it.symbol == nil ? 9 : 7))
                    .frame(maxWidth: fills ? .infinity : nil)
                    .frame(height: height - 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill((on ? Theme.accentDeep.faded(0.45) : .clear).ui))
                    .contentShape(Rectangle())
                }
                .ownButton()
                .help(it.help)
                .accessibilityLabel([name, it.help.isEmpty ? (it.title ?? "") : it.help].filter { !$0.isEmpty }.joined(separator: ": ")).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.well.ui))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.edgeSoft.ui, lineWidth: 1))
    }
}

/// The dark, rounded surface fields sit in; it lights up while they have the focus.
struct Well: ViewModifier {
    var focused = false
    var radius: CGFloat = 7
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(Theme.well.ui))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder((focused ? Theme.accent : Theme.edgeSoft).ui, lineWidth: 1))
    }
}

extension View {
    func well(_ focused: Bool = false, radius: CGFloat = 7) -> some View { modifier(Well(focused: focused, radius: radius)) }
    /// A menu's label drawn by us, without the system's button around it.
    func plainMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden) }
    func ownButton() -> some View { buttonStyle(OwnButton()) }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    init(_ prompt: String, text: Binding<String>) { self.prompt = prompt; _text = text }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.text3.ui)
            TextField("", text: $text)
                .textFieldStyle(.plain).font(Theme.font(12, 480).ui).foregroundStyle(Theme.text.ui).tint(Theme.accent.ui).focused($focused)
                .onExitCommand { if text.isEmpty { focused = false } else { text = "" } }
                .prompt(prompt, Theme.font(12, 480), shows: text.isEmpty)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.text3.ui) }.ownButton().accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 8).frame(height: 26)
        .well(focused)
    }
}

extension View {
    /// What an empty field asks for. (A field's own prompt comes out too dark to read.)
    func prompt(_ words: String, _ font: NSFont, shows: Bool) -> some View {
        accessibilityLabel(words).background(alignment: .leading) { if shows { Text(words).font(font.ui).foregroundStyle(Theme.text3.ui).lineLimit(1).accessibilityHidden(true) } }
    }
}

/// A small rounded tag: a filter, a kind, a count.
struct Chip: View {
    let text: String
    var on = false
    var symbol: String?
    var action: (() -> Void)?
    @State private var over = false

    init(_ text: String, on: Bool = false, symbol: String? = nil, action: (() -> Void)? = nil) { self.text = text; self.on = on; self.symbol = symbol; self.action = action }

    var body: some View {
        let label = HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)) }
            // Its color says that it is on. In bolder letters it would be wider, and those after it would move to other rows.
            if !text.isEmpty { Text(text).font(Theme.font(11, 500).ui).lineLimit(1) }
        }
        .foregroundStyle((on ? Theme.accentBright : (over && action != nil ? Theme.text : Theme.text2)).ui)
        .padding(.horizontal, 8).frame(height: 21)
        .background(Capsule().fill((on ? Theme.accentDeep.faded(0.45) : Theme.raised).ui))
        .overlay(Capsule().strokeBorder((on ? Theme.accent.faded(0.5) : Theme.edge).ui, lineWidth: 0.8))
        .contentShape(Capsule())
        if let action { Button(action: action) { label }.ownButton().onHover { over = $0 }.accessibilityAddTraits(on ? .isSelected : []) } else { label }
    }
}

/// A light that glows: the agent link, a recording.
struct Lamp: View {
    var on = true
    var color: NSColor = Theme.accent
    var size: CGFloat = 6
    var body: some View {
        Circle().fill((on ? color : Theme.faint).ui).frame(width: size, height: size).shadow(color: on ? color.ui.opacity(0.9) : .clear, radius: 3)
    }
}

/// A hairline between areas.
struct Line: View {
    var vertical = false
    var body: some View { Rectangle().fill(Theme.edgeSoft.ui).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1) }
}

/// What a panel says when there is nothing in it: a symbol, a sentence, and what to do.
struct EmptyNote: View {
    let symbol: String
    let title: String
    let text: String
    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).accessibilityHidden(true).font(.system(size: 22, weight: .light)).foregroundStyle(Theme.text3.ui)
            Text(title).font(Theme.font(12.5, 600).ui).foregroundStyle(Theme.text2.ui)
            Text(text).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui).lineSpacing(2)
        }
        .multilineTextAlignment(.center)
        .padding(20).frame(maxWidth: 260).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Something to know about what was looked for, over what was found.
struct SearchNote: View {
    let text: String
    /// Between symbol and text, so that they stand over those of the rows below.
    var gap: CGFloat = 8
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: gap) {
            Image(systemName: "info.circle").accessibilityHidden(true).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.accent.ui).frame(width: 14)
            Text(text.typeset).font(Theme.font(11.5, 480).ui).foregroundStyle(Theme.text2.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }
}

/// Watches observable state from AppKit: runs `apply` now, and again after anything it read has changed.
@MainActor final class Watcher {
    private let apply: @MainActor () -> Void, act: @MainActor () -> Void
    private var alive = true
    /// `act` runs after `apply` every time, but what it reads isn't watched.
    init(_ apply: @escaping @MainActor () -> Void, then act: @escaping @MainActor () -> Void = {}) {
        self.apply = apply
        self.act = act
        run()
    }
    private func run() {
        guard alive else { return }
        // (What is watched keeps this until it changes. So there is nothing in it that would be kept, too.)
        withObservationTracking { apply() } onChange: { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.run() } } }
        act()
    }
    func stop() { alive = false }
}

/// What shows through something see-through: a picture, or (in lighter squares, which tell more there) a color.
struct Checkers: View {
    var size: CGFloat = 8
    var light = false
    var body: some View {
        Canvas { g, s in
            g.fill(Path(CGRect(origin: .zero, size: s)), with: .color(light ? Color(white: 0.42) : Theme.hex(0x3A3843).ui))
            var p = Path()
            for y in 0..<Int((s.height / size).rounded(.up)) { for x in 0..<Int((s.width / size).rounded(.up)) where (x + y) % 2 == 0 { p.addRect(CGRect(x: CGFloat(x) * size, y: CGFloat(y) * size, width: size, height: size)) } }
            g.fill(p, with: .color(light ? Color(white: 0.62) : Theme.hex(0x2C2A34).ui))
        }
    }
}
