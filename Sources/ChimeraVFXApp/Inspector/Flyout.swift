import AppKit
import SwiftUI

/// A small window beside a control: colors, fonts, effects to add. It stays with the main window and closes with Escape or a click elsewhere.
@MainActor
final class Flyout {
    static let shared = Flyout()

    private final class Panel: NSPanel {
        var keys: (NSEvent) -> Bool = { _ in false }
        override var canBecomeKey: Bool { true }
        // Runs of the test driver never have the focus.
        override var isKeyWindow: Bool { Saved.testing || super.isKeyWindow }
        override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
        override func keyDown(with e: NSEvent) { if !keys(e) { super.keyDown(with: e) } }
        override func cancelOperation(_ sender: Any?) { Flyout.shared.close() }
    }
    private final class Host: NSHostingView<AnyView> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

    private var panel: Panel?
    private var watch: Any?
    private var closing: () -> Void = {}
    /// Which control opened it.
    private(set) var owner: String?
    /// The one a click just closed: the same click must not open it again.
    private var just: (owner: String, at: TimeInterval)?

    /// Opens beside `side` (a rectangle in the window's coordinates, from its top left), at the height of `spot`.
    /// `typing`: takes the keyboard at once, for a search field. `stays`: true while a click elsewhere is part of what it is doing.
    func show<V: View>(_ id: String, beside side: CGRect, at spot: CGRect, of window: NSWindow?, size: CGSize, typing: Bool = false, keys: @escaping (NSEvent) -> Bool = { _ in false },
                       stays: @escaping () -> Bool = { false }, closed: @escaping () -> Void = {}, @ViewBuilder _ content: () -> V) {
        let again = just?.owner == id && ProcessInfo.processInfo.systemUptime - (just?.at ?? 0) < 0.35
        just = nil
        if again { return }
        close()
        guard let window, let area = window.contentView?.bounds else { return }
        let p = panel ?? make()
        panel = p
        p.keys = keys
        p.appearance = window.appearance
        let view = content().frame(width: size.width, height: size.height, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel.ui))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.edge.ui, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10)).tint(Theme.accent.ui)
        let h = Host(rootView: AnyView(view))
        h.sizingOptions = []
        p.contentView = h
        // Left of the panel, so the setting it belongs to stays in sight; its top a little above the control, but inside the window.
        let x = max(8, side.minX - size.width - 6), y = min(max(8, spot.midY - 40), max(8, area.height - size.height - 8))
        let corner = window.convertPoint(toScreen: NSPoint(x: x, y: area.height - y - size.height))
        p.setFrame(NSRect(origin: corner, size: size), display: true)
        window.addChildWindow(p, ordered: .above)
        if typing { p.makeKey() }
        owner = id
        closing = closed
        watch = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self, let p = self.panel, e.window !== p, !(p.childWindows ?? []).contains(where: { $0 === e.window }), !stays() else { return e }
            let was = self.owner
            self.close()
            if let was { self.just = (was, ProcessInfo.processInfo.systemUptime) }
            return e
        }
    }

    func close() {
        guard owner != nil, let p = panel else { return }
        owner = nil
        if let watch { NSEvent.removeMonitor(watch) }
        watch = nil
        let end = closing
        closing = {}
        let parent = p.parent
        parent?.removeChildWindow(p)
        p.orderOut(nil)
        // Lets go of the views, so a field that is being typed in hands over its value.
        p.contentView = nil
        if !Saved.testing { parent?.makeKey() }
        end()
    }

    private func make() -> Panel {
        let p = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.acceptsMouseMovedEvents = true
        return p
    }
}

/// Builds menus from short descriptions. They open at once under what was clicked, and only then are they made.
@MainActor
enum Menus {
    struct Item {
        var title = ""
        var on = false
        var enabled = true
        var image: NSImage?
        var key = ""
        var inside: [Item]?
        var line = false
        var label = false
        /// Runs while the pointer is on it, before it is chosen.
        var over: (@MainActor () -> Void)?
        var run: (@MainActor () -> Void)?

        static func act(_ t: String, on: Bool = false, enabled: Bool = true, image: NSImage? = nil, _ run: @escaping @MainActor () -> Void) -> Item { Item(title: t, on: on, enabled: enabled, image: image, run: run) }
        static func more(_ t: String, on: Bool = false, enabled: Bool = true, image: NSImage? = nil, _ inside: [Item]) -> Item { Item(title: t, on: on, enabled: enabled && !inside.isEmpty, image: image, inside: inside) }
        /// A quiet title over the items that follow.
        static func title(_ t: String) -> Item { Item(title: t, label: true) }
        static let line = Item(line: true)
    }

    /// Tells items that the pointer is on them.
    private final class Listener: NSObject, NSMenuDelegate {
        let items: [Item], left: () -> Void
        private var on = false
        init(_ i: [Item], _ l: @escaping () -> Void) { items = i; left = l }
        func menu(_ m: NSMenu, willHighlight i: NSMenuItem?) {
            let n = i.map { m.index(of: $0) } ?? -1
            if items.indices.contains(n), let f = items[n].over { on = true; f() } else if on { on = false; left() }
        }
    }
    private static let key = malloc(1)!

    /// `left` runs when the pointer leaves an item that has something for `over`, and when the menu closes.
    static func make(_ items: [Item], left: @escaping () -> Void = {}) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        if items.contains(where: { $0.over != nil }) {
            let l = Listener(items, left)
            m.delegate = l
            objc_setAssociatedObject(m, key, l, .OBJC_ASSOCIATION_RETAIN)
        }
        for i in items {
            if i.line { m.addItem(.separator()); continue }
            if i.label { m.addItem(.sectionHeader(title: i.title)); continue }
            let n: NSMenuItem = i.run.map { ActionItem(i.title, "", if: { i.enabled }, $0) } ?? NSMenuItem(title: i.title, action: nil, keyEquivalent: "")
            n.state = i.on ? .on : .off
            n.isEnabled = i.enabled
            n.image = i.image
            if let inside = i.inside { n.submenu = make(inside, left: left) }
            m.addItem(n)
        }
        return m
    }

    /// Opens a menu under a rectangle of the window (from its top left).
    static func open(_ items: [Item], under r: CGRect, of window: NSWindow?, left: @escaping () -> Void = {}) {
        guard let v = window?.contentView else { return }
        let m = make(items, left: left)
        m.appearance = window?.effectiveAppearance
        m.minimumWidth = r.width
        m.popUp(positioning: nil, at: NSPoint(x: r.minX, y: v.isFlipped ? r.maxY + 3 : v.bounds.height - r.maxY - 3), in: v)
        left()
    }

    /// A dot of a color, for a menu item.
    static func dot(_ c: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in c.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true }
    }

    /// A small symbol for a menu item.
    static func symbol(_ name: String) -> NSImage? { NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) }
}

private struct WindowKey: EnvironmentKey { static let defaultValue = WindowBox() }
/// The window a panel is in, for menus and popovers, which open at a place in it.
final class WindowBox: @unchecked Sendable {
    weak var window: NSWindow?
}
extension EnvironmentValues { var hostWindow: WindowBox { get { self[WindowKey.self] } set { self[WindowKey.self] = newValue } } }

/// Tells a panel which window it is in.
struct WindowReader: NSViewRepresentable {
    let box: WindowBox
    final class Probe: NSView {
        var box: WindowBox?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); box?.window = window }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Probe { let v = Probe(); v.box = box; return v }
    func updateNSView(_ v: Probe, context: Context) {}
}

/// A button that opens a menu: the look of `PickMenu`, but the menu is only made when it opens, so panels can have dozens.
struct MenuField<Label: View>: View {
    var width: CGFloat?
    /// Ends what an item did while the pointer was on it.
    var left: () -> Void = {}
    let items: () -> [Menus.Item]
    @ViewBuilder let label: () -> Label
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.hostWindow) private var window

    init(width: CGFloat? = nil, left: @escaping () -> Void = {}, items: @escaping () -> [Menus.Item], @ViewBuilder label: @escaping () -> Label) { self.width = width; self.left = left; self.items = items; self.label = label }

    var body: some View {
        GeometryReader { g in
            Button { Menus.open(items(), under: g.frame(in: .global), of: window.window, left: left) } label: {
                HStack(spacing: 5) {
                    label()
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 7.5, weight: .bold)).foregroundStyle((over ? Theme.text2 : Theme.text3).ui)
                }
                .padding(.horizontal, 7).frame(width: g.size.width, height: 21)
                .background(RoundedRectangle(cornerRadius: 5).fill((over ? Theme.well : Theme.well.faded(0.55)).ui))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder((over ? Theme.edgeHover : Theme.edgeSoft).ui, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: width, height: 21).onHover { over = $0 }.opacity(enabled ? 1 : 0.4)
    }
}

extension MenuField where Label == MenuTitle {
    init(_ title: String, symbol: String? = nil, width: CGFloat? = nil, lit: Bool = false, left: @escaping () -> Void = {}, items: @escaping () -> [Menus.Item]) {
        self.init(width: width, left: left, items: items) { MenuTitle(title: title, symbol: symbol, lit: lit) }
    }
}

struct MenuTitle: View {
    let title: String
    var symbol: String?
    var lit = false
    var body: some View {
        if let symbol { Image(systemName: symbol).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text2.ui) }
        Text(title).font(Theme.font(11, 520).ui).foregroundStyle((lit ? Theme.accentBright : Theme.text).ui).lineLimit(1).truncationMode(.middle)
    }
}

/// A symbol that opens a menu.
struct MenuButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 20
    var glyph: CGFloat = 11
    var tint = Theme.text2
    var left: () -> Void = {}
    let items: () -> [Menus.Item]
    @Environment(\.hostWindow) private var window
    init(_ symbol: String, _ help: String, size: CGFloat = 20, glyph: CGFloat = 11, tint: NSColor = Theme.text2, left: @escaping () -> Void = {}, items: @escaping () -> [Menus.Item]) {
        self.symbol = symbol; self.help = help; self.size = size; self.glyph = glyph; self.tint = tint; self.left = left; self.items = items
    }
    var body: some View {
        GeometryReader { g in IconButton(symbol, help, size: size, glyph: glyph, tint: tint) { Menus.open(items(), under: g.frame(in: .global), of: window.window, left: left) } }.frame(width: size, height: size)
    }
}
