import Foundation
import VFXAgent
import VFXCore
import VFXRender

/// Everything ready-made with its words, collected once: a search goes through all of it with every letter that is typed.
@MainActor
enum LibraryIndex {
    typealias Tab = PanelState.Library
    struct Hit { let item: LibraryItem; let found: Int; let score: Int }
    private static var made: [Tab: [(item: LibraryItem, text: SearchText)]] = [:]
    private static var turn = 0

    /// Effects or looks were added, changed or deleted.
    static func forget() { made = [:]; prepare() }

    /// Collects everything on the side, so that the first letter of a search doesn't wait for it.
    static func prepare() {
        turn += 1
        let now = turn
        // Of many changes in a row only the last one counts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated {
            guard turn == now else { return }
            DispatchQueue.global(qos: .utility).async {
                let all = Tab.allCases.map { ($0, collect($0)) }
                DispatchQueue.main.async { MainActor.assumeIsolated { if turn == now { made.merge(all) { mine, _ in mine } } } }
            }
        } }
    }

    /// What fits in a tab, the best first. Files are added by the library itself.
    static func hits(_ words: SearchWords, _ tab: Tab) -> [Hit] {
        let list = made[tab] ?? collect(tab)
        made[tab] = list
        return rank(list, words)
    }

    static func rank(_ list: [(item: LibraryItem, text: SearchText)], _ words: SearchWords) -> [Hit] {
        var out: [(hit: Hit, place: Int)] = []
        for (i, x) in list.enumerated() {
            let f = x.text.fit(words)
            if f.found > 0 { out.append((Hit(item: x.item, found: f.found, score: f.score), i)) }
        }
        return out.sorted { $0.hit.score == $1.hit.score ? $0.place < $1.place : $0.hit.score > $1.hit.score }.map(\.hit)
    }

    nonisolated private static func collect(_ tab: Tab) -> [(item: LibraryItem, text: SearchText)] {
        let presets = PresetRegistry.shared
        func effects(_ kinds: Set<EffectDef.Kind>, _ item: (String) -> LibraryItem) -> [(item: LibraryItem, text: SearchText)] {
            EffectRegistry.shared.all.filter { kinds.contains($0.kind) && $0.id != ChimeraFX.effect }.map {
                (item($0.id), SearchText($0.name, tags: $0.tags + [$0.id], about: $0.about, groups: [$0.category.name, $0.category.rawValue] + (CustomEffects.isMine($0.id) ? ["my own effects"] : []), more: $0.presets.map(\.name)))
            }
        }
        switch tab {
        case .media: return Catalog.elements.map { (.element($0.id), SearchText($0.name, tags: $0.tags, about: $0.about, groups: ["elements"])) } + effects([.generator]) { .generator($0, preset: nil) }
        case .effects: return presets.stacks.map { (.stack($0.id), SearchText($0.name, tags: $0.tags, about: $0.about, groups: ["stacks"])) } + effects([.filter, .audio]) { .effect($0, preset: nil) }
        case .transitions: return effects([.transition]) { .transition($0, preset: nil) }
        case .titles: return presets.titles.map { (.title($0.id), SearchText($0.name, tags: $0.tags, about: $0.about, groups: [$0.group.name])) }
        case .motion: return presets.motions.map { (.motion($0.id), SearchText($0.name, tags: $0.tags, about: $0.about, groups: [$0.group.name])) }
        case .looks: return LookStore.shared.all.map { (.look($0.id), SearchText($0.name, groups: [$0.category])) }
        }
    }
}
