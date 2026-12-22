import AppKit
import SwiftUI
import VFXCore

/// Every shortcut there is, from the menus and from `Shortcuts.list`, in columns that can be searched.
struct ShortcutSheet: View {
    let model: AppModel
    @State private var query = ""
    @State private var groups: [ShortcutGroup] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Keyboard Shortcuts").font(Theme.font(16, 680, width: 106).ui).foregroundStyle(Theme.text.ui)
                Spacer()
                SearchField("Search", text: $query).frame(width: 220)
                IconButton("xmark", "Close (Esc)", glyph: 11) { model.panels.over = nil }
            }
            .padding(.horizontal, 22).frame(height: 58)
            Line()
            let shown = found
            if shown.isEmpty { EmptyNote(symbol: "keyboard", title: "No shortcut for “\(query)”", text: "⌘K finds every command, also those without one.") } else {
                ScrollView {
                    HStack(alignment: .top, spacing: 34) { ForEach(columns(shown).enumerated().map { $0 }, id: \.offset) { _, c in VStack(alignment: .leading, spacing: 22) { ForEach(c) { GroupView(group: $0) } }.frame(maxWidth: .infinity, alignment: .leading) } }
                        .padding(22)
                }
            }
        }
        .frame(maxWidth: 940, maxHeight: 640)
        .panelShape(14).padding(30)
        .onAppear { groups = ShortcutGroup.all() }
        .transition(.scale(scale: 0.985).combined(with: .opacity))
    }

    private var found: [ShortcutGroup] {
        let words = Matcher.words(query)
        guard !words.isEmpty else { return groups }
        return groups.compactMap { g in
            // A group whose name fits shows all it has.
            if Matcher.score(words, Matcher.Text(g.name, "")) ?? 0 > 80 { return g }
            let l = g.lines.filter { Matcher.score(words, Matcher.Text($0.words, $0.keys.joined(separator: " "))) ?? 0 > 20 }
            return l.isEmpty ? nil : ShortcutGroup(name: g.name, lines: l)
        }
    }

    /// Three columns of about the same height, in reading order.
    private func columns(_ g: [ShortcutGroup]) -> [[ShortcutGroup]] {
        var out: [[ShortcutGroup]] = [[], [], []], heights = [0, 0, 0]
        for x in g { let i = heights.indices.min { heights[$0] < heights[$1] } ?? 0; out[i].append(x); heights[i] += x.lines.count + 2 }
        return out
    }

    private struct GroupView: View {
        let group: ShortcutGroup
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Label10(group.name, color: Theme.accent).padding(.bottom, 6)
                ForEach(group.lines) { l in
                    HStack(spacing: 8) {
                        Text(l.words).font(Theme.font(12, 480).ui).foregroundStyle(Theme.text.ui).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 6)
                        HStack(spacing: 7) { ForEach(l.ways.indices, id: \.self) { Keycaps(l.ways[$0]) } }
                    }
                    .frame(height: 26)
                }
            }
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
    let lines: [Line]
    var id: String { name }

    /// The keys that work outside of menus first, then menu by menu. What is in both is listed once.
    @MainActor static func all() -> [ShortcutGroup] {
        var menus: [ShortcutGroup] = [], known: Set<String> = []
        func walk(_ m: NSMenu, _ out: inout [Line]) {
            for i in m.items where !i.isSeparatorItem {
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
            if !l.isEmpty { menus.append(ShortcutGroup(name: s.title == "chimeraVFX" ? "App" : s.title, lines: l)) }
        }
        let single = Shortcuts.list.compactMap { g -> ShortcutGroup? in
            let l = g.items.compactMap { keys, words -> Line? in
                let ways = keys.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "or" }.map(split)
                return ways.allSatisfy({ known.contains($0.joined()) }) ? nil : Line(words: words, ways: ways)
            }
            return l.isEmpty ? nil : ShortcutGroup(name: g.group, lines: l)
        }
        return single + menus
    }

    /// "⇧←" → ⇧, ←
    private static func split(_ k: String) -> [String] {
        let mods = k.prefix { "⌃⌥⇧⌘".contains($0) }.map(String.init), rest = String(k.drop { "⌃⌥⇧⌘".contains($0) })
        return mods + (rest.isEmpty ? [] : [rest])
    }
}
