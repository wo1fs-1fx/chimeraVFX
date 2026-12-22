import VFXAgent
import VFXCore
import VFXRender

/// What can be found of something, in lower case.
struct SearchText {
    private let name: String, parts: [Substring], tags: [String], about: String, group: String, more: String

    init(_ name: String, tags: [String] = [], about: String = "", group: String = "", more: [String] = []) {
        let n = name.lowercased()
        self.name = n
        parts = n.split { !$0.isLetter && !$0.isNumber }
        self.tags = tags.map { $0.lowercased() }
        self.about = about.lowercased()
        self.group = group.lowercased()
        self.more = more.joined(separator: " ").lowercased()
    }

    /// The words of a search. In "make it look like vhs" only one of them says something.
    static func words(_ q: String) -> [String] {
        let all = q.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init), telling = all.filter { !filler.contains($0) }
        return telling.isEmpty ? all : telling
    }
    private static let filler: Set<String> = ["a", "add", "an", "and", "as", "effect", "effects", "for", "from", "i", "in", "it", "like", "look", "looks", "make", "me", "my", "of", "on", "some", "that", "the", "this", "to", "want", "with"]

    /// How many of the words are in it, and how well they fit: the name counts most, then tags, then the description.
    func fit(_ words: [String]) -> (found: Int, score: Int) {
        var found = 0, score = 0
        for w in words { let s = weight(w); if s > 0 { found += 1; score += s } }
        return (found, score)
    }

    private func weight(_ w: String) -> Int {
        if name == w { return 12 }
        if parts.contains(where: { $0.hasPrefix(w) }) { return 8 }
        if name.contains(w) { return 6 }
        if tags.contains(where: { $0.hasPrefix(w) }) { return 5 }
        if group.contains(w) { return 3 }
        if about.contains(w) { return 2 }
        return more.contains(w) ? 1 : 0
    }
}

/// Everything ready-made with its words, collected once: a search goes through all of it with every letter that is typed.
@MainActor
enum LibraryIndex {
    typealias Tab = PanelState.Library
    struct Hit { let item: LibraryItem; let found: Int; let score: Int }
    private static var made: [Tab: [(item: LibraryItem, text: SearchText)]] = [:]

    /// Effects or looks were added, changed or deleted.
    static func forget() { made = [:] }

    /// What fits in a tab, the best first. Files are added by the library itself.
    static func hits(_ words: [String], _ tab: Tab) -> [Hit] {
        let list = made[tab] ?? collect(tab)
        made[tab] = list
        return rank(list, words)
    }

    static func rank(_ list: [(item: LibraryItem, text: SearchText)], _ words: [String]) -> [Hit] {
        var out: [(hit: Hit, place: Int)] = []
        for (i, x) in list.enumerated() {
            let f = x.text.fit(words)
            if f.found > 0 { out.append((Hit(item: x.item, found: f.found, score: f.score), i)) }
        }
        return out.sorted { $0.hit.score == $1.hit.score ? $0.place < $1.place : $0.hit.score > $1.hit.score }.map(\.hit)
    }

    private static func collect(_ tab: Tab) -> [(item: LibraryItem, text: SearchText)] {
        let presets = PresetRegistry.shared
        func effects(_ kinds: Set<EffectDef.Kind>, _ item: (String) -> LibraryItem) -> [(item: LibraryItem, text: SearchText)] {
            EffectRegistry.shared.all.filter { kinds.contains($0.kind) && $0.id != ChimeraFX.effect }.map {
                (item($0.id), SearchText($0.name, tags: $0.tags + [$0.id], about: $0.about, group: "\($0.category.name) \($0.category.rawValue)" + (CustomEffects.isMine($0.id) ? " my own effects" : ""), more: $0.presets.map(\.name)))
            }
        }
        switch tab {
        case .media: return Catalog.elements.map { (.element($0.id), SearchText($0.name, tags: $0.tags, about: $0.about, group: "elements")) } + effects([.generator]) { .generator($0, preset: nil) }
        case .effects: return presets.stacks.map { (.stack($0.id), SearchText($0.name, tags: $0.tags, about: $0.about, group: "stack")) } + effects([.filter, .audio]) { .effect($0, preset: nil) }
        case .transitions: return effects([.transition]) { .transition($0, preset: nil) }
        case .titles: return presets.titles.map { (.title($0.id), SearchText($0.name, tags: $0.tags, about: $0.about, group: $0.group.name)) }
        case .motion: return presets.motions.map { (.motion($0.id), SearchText($0.name, tags: $0.tags, about: $0.about, group: $0.group.name)) }
        case .looks: return LookStore.shared.all.map { (.look($0.id), SearchText($0.name, group: $0.category)) }
        }
    }
}
