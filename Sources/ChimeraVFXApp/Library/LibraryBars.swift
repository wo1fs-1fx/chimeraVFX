import AppKit
import SwiftUI
import VFXCore
import VFXRender

/// The tabs: symbols, with names where there is room.
struct LibraryTabs: View {
    let state: LibraryState
    let named: Bool

    var body: some View {
        HStack(spacing: 1) {
            ForEach(PanelState.Library.allCases, id: \.self) { t in
                // While searching, tabs without a hit step back.
                LibraryTab(tab: t, on: state.tab == t, named: named, quiet: state.searching && state.hits[t] ?? 0 == 0) { state.model.panels.library = t }
            }
        }
        .padding(.horizontal, 7).padding(.top, 6).padding(.bottom, 7)
    }
}

private struct LibraryTab: View {
    let tab: PanelState.Library
    let on: Bool
    let named: Bool
    let quiet: Bool
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol).font(.system(size: 12.5, weight: .medium)).frame(height: 15)
                if named { Text(tab.name).font(Theme.font(9.5, on ? 650 : 540).ui).fixedSize() }
            }
            .foregroundStyle((on ? Theme.accentBright : (over ? Theme.text : Theme.text2)).ui)
            .opacity(quiet && !on ? 0.4 : 1)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity).frame(height: named ? 38 : 28)
            .background(RoundedRectangle(cornerRadius: 7).fill((on ? Theme.accentDeep.faded(0.34) : (over ? Theme.hover.faded(0.6) : .clear)).ui))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help("\(tab.name) (⌘\(tab.key))")
        .accessibilityLabel(tab.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Searching

/// The search field. ⌘F comes here; the arrow down goes on into the grid, Return uses what is selected there, Escape clears the field and then leaves it.
struct QueryField: View {
    let state: LibraryState
    @State private var focused = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true).font(.system(size: 10.5, weight: .semibold)).foregroundStyle((focused ? Theme.text2 : Theme.text3).ui)
            QueryInput(state: state, focused: $focused).frame(height: 17).offset(y: -1)
            if !state.query.isEmpty {
                Button { state.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.text3.ui) }.buttonStyle(.plain).help("Clear (Esc)").accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 8).frame(height: 26)
        .well(focused)
    }
}

private struct QueryInput: NSViewRepresentable {
    let state: LibraryState
    @Binding var focused: Bool

    final class Field: NSTextField {
        var noticed: () -> Void = {}
        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            (currentEditor() as? NSTextView)?.inOurColors()
            noticed()
            return true
        }
    }

    @MainActor
    final class Boss: NSObject, NSTextFieldDelegate {
        let state: LibraryState
        var focused: (Bool) -> Void = { _ in }
        var finds: Int, tab: PanelState.Library
        init(_ s: LibraryState) { state = s; finds = s.model.panels.finds; tab = s.tab }

        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSTextField { state.query = f.stringValue } }
        func controlTextDidEndEditing(_ n: Notification) { focused(false) }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
            // Return right after the last letter means the best hit too.
            state.follow()
            switch s {
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): state.focusGrid()
            case #selector(NSResponder.insertNewline(_:)):
                if let l = state.lead { state.use(l) } else if let best = state.hits.max(by: { $0.value < $1.value }), best.value > 0 { state.model.panels.library = best.key } else if let c = state.commands.first { state.run(c) }
            case #selector(NSResponder.cancelOperation(_:)): if state.query.isEmpty { c.window?.makeFirstResponder(nil) } else { state.query = "" }
            default: return false
            }
            return true
        }
    }

    func makeCoordinator() -> Boss { Boss(state) }

    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = Theme.font(12, 480)
        f.textColor = Theme.text
        f.cell?.isScrollable = true
        f.cell?.usesSingleLineMode = true
        f.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        f.delegate = context.coordinator
        let focused = $focused, state = state
        let now = { (on: Bool) in focused.wrappedValue = on; state.typing = on }
        f.noticed = { now(true) }
        context.coordinator.focused = now
        return f
    }

    func updateNSView(_ f: Field, context: Context) {
        if f.stringValue != state.query { f.stringValue = state.query }
        f.placeholderAttributedString = NSAttributedString(string: "Search \(state.tab.name)", attributes: [.font: Theme.font(12, 480), .foregroundColor: Theme.text3])
        f.toolTip = "Search (⌘F)"
        let boss = context.coordinator, finds = state.model.panels.finds
        if finds != boss.finds {
            DispatchQueue.main.async { f.window?.makeFirstResponder(f); f.currentEditor()?.selectAll(nil) }
        } else if boss.tab != state.tab, let at = f.currentEditor()?.selectedRange {
            // While someone types, the field keeps showing the name of the tab it began in: it has to begin again.
            DispatchQueue.main.async { f.window?.makeFirstResponder(f); f.currentEditor()?.selectedRange = at }
        }
        boss.finds = finds
        boss.tab = state.tab
    }
}

// MARK: - Tools

/// The small switches next to the search field.
struct LibraryTools: View {
    let state: LibraryState

    var body: some View {
        switch state.tab {
        case .media:
            IconButton("arrow.up.arrow.down", "Sort files", on: state.sort != .added || state.backwards) { Anchor.open(orders, under: "library.sort") }.background(Anchor("library.sort"))
            IconButton(state.asList ? "square.grid.2x2" : "list.bullet", state.asList ? "Show as pictures" : "Show as a list") { state.asList.toggle() }
            IconButton("plus", "Import files or folders (⌘I)", tint: Theme.accent) { state.model.chooseFiles() }
        case .effects, .transitions, .motion, .looks:
            if state.tab != .transitions { IconButton("film", state.own ? "Showing them on your clip" : "Show them on your clip", on: state.own) { state.own.toggle() } }
            tryButton
        case .titles: tryButton
        }
    }

    private var orders: [Menus.Item] {
        [.title("Sort By")] + LibraryState.Sort.allCases.map { s in .act(s.title, on: state.sort == s) { state.sort = s } } + [.line, .act("Other Way Around", on: state.backwards) { state.backwards.toggle() }]
    }

    private var tryButton: some View { IconButton("eye", state.trying ? "Trying in the viewer what you point at" : "Try in the viewer what you point at", on: state.trying) { state.trying.toggle() } }
}

// MARK: - Chips

/// The shelves as chips: a click goes there, and the one on screen is lit. While searching, what the other tabs have.
struct LibraryChips: View {
    let state: LibraryState
    /// How high they may get when all of them are shown. In a narrow library they'd leave no room for the cards.
    let most: CGFloat
    /// There is hardly room for the cards below: one row, and the rest in a menu.
    let low: Bool
    @State private var tall: CGFloat = 0

    var body: some View {
        if state.searching { hits } else if state.allChips, !state.foldedChips, !low, folds { all } else { row }
    }

    private var titled: [CardShelf] { state.shelves.filter { !$0.title.isEmpty } }
    /// Whether there are more of them than one row holds.
    private var folds: Bool { state.tab == .media ? !filters.isEmpty : titled.count > 3 }
    /// The kinds of files there are, when that is more than one.
    private var filters: [MediaKind] {
        let found = Set(state.model.gist.media.map(\.kind))
        return found.count > 1 || state.kind != nil ? MediaKind.allCases.filter { found.contains($0) || $0 == state.kind } : []
    }

    /// When all of them are shown, only their names: they take a row less, and the symbols stand in front of the shelves. A clock and a star say it all.
    @ViewBuilder private var shelves: some View {
        ForEach(titled) { s in
            let own = ["recent", "favorites"].contains(s.id)
            Chip(own ? "" : s.title, on: state.current == s.id, symbol: own || !state.allChips ? s.symbol : nil) { state.go(to: s.id) }.help(own ? s.title : "").accessibilityLabel(s.title).id(s.id)
        }
    }

    private var row: some View {
        HStack(spacing: 0) {
            following {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        if state.tab == .media, folds {
                            kinds
                            Line(vertical: true).frame(height: 13).padding(.horizontal, 3)
                        }
                        shelves
                    }
                    .padding(.horizontal, 10)
                }
                .mask(HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
                })
            }
            if folds { more }
        }
        .padding(.bottom, 8)
    }

    private var all: some View {
        ZStack(alignment: .topTrailing) {
            following {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        if state.tab == .media { HStack(spacing: 4) { kinds } }
                        // Only the first row makes room for the button.
                        ChipFlow(gap: 4, corner: state.tab == .media ? 0 : 22) { shelves }
                    }
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { tall = g.size.height; state.chipRoom = min(tall, most) - 21 } })
                }
                .scrollBounceBehavior(.basedOnSize).frame(height: min(tall, most))
            }
            more
        }
        .padding(.bottom, 8)
    }

    /// Keeps the chip of the shelf at the top of the grid in view.
    private func following(@ViewBuilder _ chips: @escaping () -> some View) -> some View {
        ScrollViewReader { r in
            chips().onChange(of: state.current) { if let c = state.current { withAnimation(.easeOut(duration: 0.2)) { r.scrollTo(c, anchor: .center) } } }
                .onAppear { if let c = state.current { DispatchQueue.main.async { r.scrollTo(c, anchor: .center) } } }
        }
    }

    private var more: some View {
        let open = state.allChips && !state.foldedChips && !low
        return IconButton(open ? "chevron.up" : "chevron.down", open ? "One row" : "Show all categories", size: 21, glyph: 9) {
            if low { Anchor.open(titled.map { s in .act(s.title, on: state.current == s.id, image: Menus.symbol(s.symbol)) { state.go(to: s.id) } }, under: "library.chips") } else if state.foldedChips { state.foldedChips = false } else { state.allChips.toggle() }
        }
        .background(Anchor("library.chips")).padding(.trailing, 7)
    }

    /// Only files of one kind.
    private var kinds: some View {
        ForEach(filters, id: \.self) { k in
            Chip(MediaWords.plural(k), on: state.kind == k) { state.kind = state.kind == k ? nil : k }.help(state.kind == k ? "Show all files" : "Show only \(MediaWords.plural(k).lowercased())")
        }
    }

    private var hits: some View {
        let here = state.hits[state.tab] ?? 0, others = PanelState.Library.allCases.filter { $0 != state.tab && state.hits[$0] ?? 0 > 0 }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                if here > 0 { Text("\(here) found").font(Theme.font(11, 520).ui).foregroundStyle(Theme.text2.ui).padding(.trailing, 3) }
                ForEach(others, id: \.self) { t in Chip("\(state.hits[t] ?? 0)\(here > 0 ? " more" : "") in \(t.name)", symbol: t.symbol) { state.model.panels.library = t } }
            }
            .frame(height: 21).padding(.horizontal, 10)
        }
        .padding(.bottom, 8)
    }
}

/// Puts views next to each other, and goes on in the next row where the width ends.
struct ChipFlow: Layout {
    var gap: CGFloat = 5
    /// Kept free at the end of the first row.
    var corner: CGFloat = 0

    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = place(subviews, p.width ?? .infinity)
        return CGSize(width: p.width ?? r.map(\.maxX).max() ?? 0, height: r.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, place(subviews, b.width)) { v.place(at: CGPoint(x: b.minX + r.minX, y: b.minY + r.minY), proposal: .init(r.size)) }
    }
    private func place(_ list: Subviews, _ width: CGFloat) -> [CGRect] {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0
        for v in list {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > (y == 0 ? width - corner : width) { x = 0; y += high + gap; high = 0 }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: s))
            x += s.width + gap
            high = max(high, s.height)
        }
        return out
    }
}
