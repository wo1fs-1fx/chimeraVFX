import AppKit
import EditCore
import SwiftUI

/// Every shortcut there is, from the menus and from `Shortcuts.list`, in columns that can be searched.
struct ShortcutSheet: View {
    let model: AppModel
    @State private var query = ""
    @State private var groups: [ShortcutGroup] = []
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Keyboard Shortcuts").font(Theme.font(16, 680, width: 106).ui).foregroundStyle(Theme.text.ui)
                Spacer()
                SearchField("Search", text: $query).frame(width: 220).focused($typing)
                IconButton("xmark", "Close (Esc)", glyph: 11) { model.panels.over = nil }
            }
            .padding(.horizontal, 22).frame(height: 58)
            Line()
            let shown = ShortcutGroup.find(query, in: groups)
            if shown.isEmpty { EmptyNote(symbol: "keyboard", title: "No shortcut for “\(query)”", text: "⌘K finds every command, also those without one.") } else {
                ScrollView { ShortcutBoard(groups: shown).padding(22) }
                    .overlay(alignment: .bottom) { LinearGradient(colors: [Theme.panel.faded(0).ui, Theme.panel.ui], startPoint: .top, endPoint: .bottom).frame(height: 22).allowsHitTesting(false) }
            }
        }
        .frame(maxWidth: 940, maxHeight: 640)
        .panelShape(14).padding(30)
        .onAppear { groups = ShortcutGroup.all(); DispatchQueue.main.async { typing = true } }
        .transition(.scale(scale: 0.985).combined(with: .opacity))
    }
}

/// The groups in three columns, drawn in one go: some hundred lines with their key caps are too many views to open in an instant.
private struct ShortcutBoard: NSViewRepresentable {
    let groups: [ShortcutGroup]
    func makeNSView(context: Context) -> Board { Board() }
    func updateNSView(_ v: Board, context: Context) { v.show(groups) }
    func sizeThatFits(_ p: ProposedViewSize, nsView v: Board, context: Context) -> CGSize? {
        guard let w = p.width, w.isFinite, w > 100 else { return nil }
        return CGSize(width: w, height: v.arrange(w))
    }

    final class Board: NSView {
        private struct Words { let text: NSAttributedString; let rect: CGRect }
        private var groups: [ShortcutGroup] = []
        private var arranged: CGFloat = 0
        private var tall: CGFloat = 0
        private var words: [Words] = []
        private var caps: [CGRect] = []
        /// Each line for VoiceOver, and the elements made from them once it asks. (It doesn't hold on to what it is given.)
        private var spoken: [(text: String, rect: CGRect)] = []
        private var elements: [NSAccessibilityElement] = []

        override var isFlipped: Bool { true }

        func show(_ g: [ShortcutGroup]) {
            guard g.map(\.id) != groups.map(\.id) || g.map({ $0.lines.map(\.id) }) != groups.map({ $0.lines.map(\.id) }) else { return }
            groups = g
            arranged = 0
            needsDisplay = true
        }

        private static let title: [NSAttributedString.Key: Any] = [.font: Theme.font(10, 600), .kern: 0.9, .foregroundColor: Theme.accent]
        private static let plain: [NSAttributedString.Key: Any] = [.font: Theme.font(12, 480), .foregroundColor: Theme.text]
        private static let key: [NSAttributedString.Key: Any] = [.font: Keycaps.font, .foregroundColor: Theme.text2]

        /// Finds everything its place and says how tall it all is.
        func arrange(_ width: CGFloat) -> CGFloat {
            guard width != arranged else { return tall }
            arranged = width
            words = []; caps = []; spoken = []
            let gap: CGFloat = 34, column = ((width - 2 * gap) / 3).rounded(.down)
            // The next group goes where there is most room, so the columns end at about the same height.
            var ends: [CGFloat] = [0, 0, 0]
            for g in groups {
                let i = ends.indices.min { ends[$0] < ends[$1] } ?? 0, x = CGFloat(i) * (column + gap)
                var y = ends[i] == 0 ? 0 : ends[i] + 22
                words.append(Words(text: NSAttributedString(string: g.name.uppercased(), attributes: Board.title), rect: CGRect(x: x, y: y, width: column, height: 13)))
                y += 19
                for l in g.lines { y = line(l, x, y, column) }
                ends[i] = y
            }
            tall = ends.max() ?? 0
            elements = []
            return tall
        }

        private func line(_ l: ShortcutGroup.Line, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> CGFloat {
            let keys = l.ways.map { $0.map { NSAttributedString(string: $0, attributes: Board.key) } }
            let sizes = keys.map { $0.map { $0.size() } }
            // Caps of one shortcut stand 3 points apart, another way to do the same 7.
            var taken: CGFloat = -7
            for way in sizes { taken += 4; for s in way { taken += Keycaps.width(s.width) + 3 } }
            let text = NSAttributedString(string: l.words, attributes: Board.plain), room = max(40, width - taken - 14), one = text.size()
            // What doesn't fit takes a second line.
            let high = one.width <= room ? one.height : min(one.height * 2, text.boundingRect(with: CGSize(width: room, height: 100), options: .usesLineFragmentOrigin).height)
            let row = max(26, high + 8), middle = y + row / 2
            words.append(Words(text: text, rect: CGRect(x: x, y: (middle - high / 2).rounded(), width: room, height: high + 1)))
            var kx = x + width - taken
            for (w, way) in keys.enumerated() {
                for (k, t) in way.enumerated() {
                    let s = sizes[w][k], r = CGRect(x: kx, y: (middle - 9.5).rounded(), width: Keycaps.width(s.width), height: 19)
                    caps.append(r)
                    words.append(Words(text: t, rect: CGRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width + 1, height: s.height)))
                    kx += r.width + 3
                }
                kx += 4
            }
            spoken.append(("\(l.words): \(l.ways.map { $0.map(Keycaps.spoken).joined(separator: " ") }.joined(separator: ", "))", CGRect(x: x, y: y, width: width, height: row)))
            return y + row
        }

        override func draw(_ dirty: NSRect) {
            for r in caps where r.intersects(dirty) { Keycaps.cap(r) }
            for w in words where w.rect.intersects(dirty) { w.text.draw(with: w.rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]) }
        }

        override func accessibilityChildren() -> [Any]? {
            if elements.isEmpty {
                elements = spoken.map { s in
                    let e = NSAccessibilityElement()
                    e.setAccessibilityRole(.staticText)
                    e.setAccessibilityValue(s.text)
                    e.setAccessibilityEnabled(true)
                    e.setAccessibilityParent(self)
                    // (Counted from the bottom, whatever the view does.)
                    e.setAccessibilityFrameInParentSpace(CGRect(x: s.rect.minX, y: bounds.height - s.rect.maxY, width: s.rect.width, height: s.rect.height))
                    return e
                }
            }
            return elements
        }
    }
}

struct ShortcutGroup: Identifiable {
    struct Line: Identifiable {
        let words: String
        /// One or more shortcuts, each key by key.
        let ways: [[String]]
        var id: String { words + keys.joined() }
        var keys: [String] { ways.flatMap { $0 } }
    }
    let name: String
    var lines: [Line]
    var id: String { name }

    /// The keys that work outside of menus first, then menu by menu.
    @MainActor static func all() -> [ShortcutGroup] {
        var menus: [ShortcutGroup] = [], known: Set<String> = []
        func walk(_ m: NSMenu, _ out: inout [Line]) {
            for i in m.items where !i.isSeparatorItem && !i.isAlternate {
                if let s = i.submenu { walk(s, &out); continue }
                let k = Keycaps.of(i)
                guard !k.isEmpty else { continue }
                known.insert(k.joined())
                out.append(Line(words: (i as? ActionItem)?.plain ?? i.title, ways: [k]))
            }
        }
        for top in NSApp.mainMenu?.items ?? [] {
            guard let s = top.submenu else { continue }
            var l: [Line] = []
            walk(s, &l)
            if !l.isEmpty { menus.append(ShortcutGroup(name: s.title == "chimeraEDIT" ? "App" : s.title, lines: l)) }
        }
        // The app's own menu has the least to do with editing.
        if menus.first?.name == "App" { menus.append(menus.removeFirst()) }
        var single: [ShortcutGroup] = []
        for g in Shortcuts.list {
            var l = g.items.map { keys, words in Line(words: words, ways: keys.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "or" }.map(split)) }
            // What a menu has as well is left to the menu. (Over a file in the library the same keys do something else.)
            if g.group != Shortcuts.overFiles { l.removeAll { $0.ways.allSatisfy { known.contains($0.joined()) } } }
            if let i = menus.firstIndex(where: { $0.name == g.group }) { menus[i].lines += l } else if !l.isEmpty { single.append(ShortcutGroup(name: g.group, lines: l)) }
        }
        return single + menus
    }

    /// What fits a search, in the same order. Whoever types keys, “x” or “cmd shift z”, wants to know what they do.
    @MainActor static func find(_ query: String, in groups: [ShortcutGroup]) -> [ShortcutGroup] {
        func with(_ fits: (ShortcutGroup) -> (Line) -> Bool) -> [ShortcutGroup] {
            groups.compactMap { g in
                let l = g.lines.filter(fits(g))
                return l.isEmpty ? nil : ShortcutGroup(name: g.name, lines: l)
            }
        }
        if let k = keys(query), let last = k.last {
            let some = with { _ in { $0.ways.contains { $0.last?.lowercased() == last && (k.count == 1 || Set($0.dropLast()) == Set(k.dropLast())) } } }
            if !some.isEmpty { return some }
        }
        let words = Matcher.words(query)
        guard !words.isEmpty else { return groups }
        // What stands in two groups is found once.
        var seen: Set<String> = []
        return with { g in
            // A group whose name fits shows all it has.
            let all = Matcher.score(words, Matcher.Text(g.name, "")) ?? 0 > 80
            return { l in
                let keys = l.keys.map { Keycaps.called[$0] ?? $0 }.joined(separator: " "), names = CommandWords.of([l.words, l.words + " Tool"])
                return (all || Matcher.score(words, Matcher.Text(l.words, keys, names: names)) ?? 0 > 20) && seen.insert(l.id).inserted
            }
        }
    }

    /// One letter, or any key after ⌘, ⇧, ⌥ and ⌃ written as words. nil when it is something else.
    @MainActor private static func keys(_ query: String) -> [String]? {
        let typed = query.lowercased().split(separator: " ").flatMap { (w: Substring) -> [Substring] in w.count > 1 ? w.split(separator: "+") : [w] }.map(String.init)
        let k = typed.map { w in Keycaps.called.first { $0.value.components(separatedBy: " ").contains(w) }?.key ?? w }
        guard let last = k.last, !mods.contains(last), k.dropLast().allSatisfy(mods.contains), k.count > 1 || typed[0].count == 1 else { return nil }
        return k
    }

    private static let mods: Set<String> = ["⌃", "⌥", "⇧", "⌘"]

    /// "⇧←" → ⇧, ←
    private static func split(_ k: String) -> [String] {
        let m = k.prefix { mods.contains(String($0)) }.map(String.init), rest = k.dropFirst(m.count).trimmingCharacters(in: .whitespaces)
        return m + (rest.isEmpty ? [] : [rest])
    }
}
