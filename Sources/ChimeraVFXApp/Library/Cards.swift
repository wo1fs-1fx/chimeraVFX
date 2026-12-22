import Foundation
import VFXCore
import VFXRender

/// One thing in the library, as the grid shows it.
struct Card: Identifiable, Hashable {
    /// Unique in the grid: the same effect can lie in Favorites and in its category.
    let id: String
    let item: LibraryItem
    let name: String
    /// What it does and when to use it.
    let about: String
    /// A symbol for things without a picture, and for ones that aren't drawn yet.
    var symbol = ""
    /// Over the picture, at the lower right: a length.
    var badge = ""
    /// Files change under the same id: this changes with them.
    var stamp = 0
}

/// Cards that belong together, with a title over them.
struct CardShelf: Identifiable, Hashable {
    enum Shape { case cards, tiles, rows }
    let id: String
    let title: String
    let symbol: String
    var shape = Shape.cards
    var cards: [Card]
}

extension LibraryItem {
    /// "effect:glow": how favorites and recently used ones are remembered.
    var key: String { "\(word):\(name)" }

    private var word: String {
        switch self {
        case .media: return "media"
        case .effect: return "effect"
        case .generator: return "generator"
        case .transition: return "transition"
        case .title: return "title"
        case .motion: return "motion"
        case .stack: return "stack"
        case .look: return "look"
        case .element: return "element"
        }
    }

    /// The id of the effect, title, file… it stands for.
    var name: String {
        switch self {
        case .media(let i), .effect(let i, _), .generator(let i, _), .transition(let i, _), .title(let i), .motion(let i), .stack(let i), .look(let i), .element(let i): return i
        }
    }

    init?(key: String) {
        guard let c = key.firstIndex(of: ":") else { return nil }
        let id = String(key[key.index(after: c)...])
        switch key[..<c] {
        case "effect": self = .effect(id, preset: nil)
        case "generator": self = .generator(id, preset: nil)
        case "transition": self = .transition(id, preset: nil)
        case "title": self = .title(id)
        case "motion": self = .motion(id)
        case "stack": self = .stack(id)
        case "look": self = .look(id)
        case "element": self = .element(id)
        default: return nil
        }
    }

    var preset: String? {
        switch self {
        case .effect(_, let p), .generator(_, let p), .transition(_, let p): return p
        default: return nil
        }
    }

    /// The same thing with one of its presets.
    func with(preset p: String?) -> LibraryItem {
        switch self {
        case .effect(let i, _): return .effect(i, preset: p)
        case .generator(let i, _): return .generator(i, preset: p)
        case .transition(let i, _): return .transition(i, preset: p)
        default: return self
        }
    }

    /// The definition behind effects, transitions and generators.
    var def: EffectDef? {
        switch self {
        case .effect(let i, _), .generator(let i, _), .transition(let i, _): return EffectRegistry.shared[i]
        default: return nil
        }
    }

    var presets: [EffectPreset] { def?.presets ?? [] }
}

/// Everything ready-made, filed the way the library shows it.
enum Catalog {
    typealias Tab = PanelState.Library

    /// An item as a card, or nil when this version doesn't have it.
    static func card(_ item: LibraryItem, on shelf: String) -> Card? {
        let id = shelf + "/" + item.key
        switch item {
        case .effect, .generator, .transition: return item.def.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: $0.category.symbol) }
        case .title(let i): return PresetRegistry.shared.titles.first { $0.id == i }.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: "textformat") }
        case .motion(let i): return PresetRegistry.shared.motions.first { $0.id == i }.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: symbol($0.group)) }
        case .stack(let i): return PresetRegistry.shared.stacks.first { $0.id == i }.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: "square.stack.3d.up") }
        case .look(let i): return LookStore.shared.all.first { $0.id == i }.map { card($0, on: shelf) }
        case .element(let i): return elements.first { $0.id == i }.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: $0.symbol) }
        case .media: return nil
        }
    }

    private static func card(_ l: Look, on shelf: String) -> Card {
        Card(id: "\(shelf)/look:\(l.id)", item: .look(l.id), name: l.name, about: "", symbol: "camera.filters")
    }

    /// The shelves of a tab. The media tab puts the project's files in front of them.
    static func shelves(_ tab: Tab) -> [CardShelf] {
        func shelf(_ id: String, _ title: String, _ symbol: String, _ items: [LibraryItem], _ shape: CardShelf.Shape = .cards) -> CardShelf? {
            items.isEmpty ? nil : CardShelf(id: id, title: title, symbol: symbol, shape: shape, cards: items.compactMap { card($0, on: id) })
        }
        let all = EffectRegistry.shared.all
        switch tab {
        case .media:
            return [shelf("elements", "Elements", "square.on.circle", elements.map { .element($0.id) }, .tiles),
                    shelf("generators", "Generators", EffectCategory.generate.symbol, all.filter { $0.kind == .generator }.map { .generator($0.id, preset: nil) })].compactMap { $0 }
        case .effects:
            let list = all.filter { ($0.kind == .filter || $0.kind == .audio) && $0.id != ChimeraFX.effect }
            return [shelf("stacks", "Looks & Stacks", "square.stack.3d.up", PresetRegistry.shared.stacks.map { .stack($0.id) })].compactMap { $0 }
                + EffectCategory.allCases.compactMap { c in shelf(c.rawValue, c.name, c.symbol, list.filter { $0.category == c }.map { .effect($0.id, preset: nil) }) }
        case .transitions:
            let list = all.filter { $0.kind == .transition }
            var filed: Set<String> = [], out: [CardShelf?] = []
            for g in transitions {
                let ids = g.ids.filter { id in list.contains { $0.id == id } }
                filed.formUnion(ids)
                out.append(shelf(g.id, g.name, g.symbol, ids.map { .transition($0, preset: nil) }))
            }
            out.append(shelf("more", "More", "ellipsis", list.filter { !filed.contains($0.id) }.map { .transition($0.id, preset: nil) }))
            return out.compactMap { $0 }
        case .titles:
            return TitlePreset.Group.allCases.compactMap { g in shelf(g.rawValue, g.name, symbol(g), PresetRegistry.shared.titles.filter { $0.group == g }.map { .title($0.id) }) }
        case .motion:
            return MotionPreset.Group.allCases.compactMap { g in shelf(g.rawValue, g.name, symbol(g), PresetRegistry.shared.motions.filter { $0.group == g }.map { .motion($0.id) }) }
        case .looks:
            let all = LookStore.shared.categories, own = all.filter { $0.looks.contains { $0.origin == .mine } }
            return (own + all.filter { g in !own.contains { $0.name == g.name } }).map { g in
                let id = Catalog.shelf(of: g.looks[0])
                return CardShelf(id: id, title: g.name, symbol: g.looks[0].origin == .mine ? "person.crop.circle" : symbol(look: g.name), cards: g.looks.map { card($0, on: id) })
            }
        }
    }

    // MARK: Searching

    /// The best hits first. Files are searched by the media tab itself.
    static func search(_ query: String, _ tab: Tab) -> [LibraryItem] {
        let words = WordSearch.words(query)
        guard !words.isEmpty else { return [] }
        let effects = EffectRegistry.shared, presets = PresetRegistry.shared
        switch tab {
        case .media:
            return WordSearch.rank(elements, words) { ($0.name, $0.tags, $0.about, "elements") }.map { .element($0.id) } + effects.search(query, kinds: [.generator]).map { .generator($0.id, preset: nil) }
        case .effects:
            return WordSearch.rank(presets.stacks, words) { ($0.name, $0.tags, $0.about, "stack") }.map { .stack($0.id) }
                + effects.search(query, kinds: [.filter, .audio]).filter { $0.id != ChimeraFX.effect }.map { .effect($0.id, preset: nil) }
        case .transitions: return effects.search(query, kinds: [.transition]).map { .transition($0.id, preset: nil) }
        case .titles: return WordSearch.rank(presets.titles, words) { ($0.name, $0.tags, $0.about, $0.group.name) }.map { .title($0.id) }
        case .motion: return WordSearch.rank(presets.motions, words) { ($0.name, $0.tags, $0.about, $0.group.name) }.map { .motion($0.id) }
        case .looks: return WordSearch.rank(LookStore.shared.all, words) { ($0.name, [], "", $0.category) }.map { .look($0.id) }
        }
    }

    // MARK: How things are filed

    struct Element { let id, name, symbol, about: String; let tags: [String] }
    static let elements: [Element] = [
        Element(id: "text", name: "Text", symbol: "textformat", about: "A line of text to type into.", tags: ["title", "type", "word", "letters"]),
        Element(id: "rectangle", name: "Rectangle", symbol: "rectangle", about: "A box, with rounded corners if you like.", tags: ["shape", "square", "box"]),
        Element(id: "ellipse", name: "Ellipse", symbol: "circle", about: "A circle or an oval.", tags: ["shape", "circle", "oval", "dot"]),
        Element(id: "polygon", name: "Polygon", symbol: "hexagon", about: "A shape with as many corners as you want.", tags: ["shape", "triangle", "hexagon"]),
        Element(id: "star", name: "Star", symbol: "star", about: "A star with as many points as you want.", tags: ["shape", "badge"]),
        Element(id: "heart", name: "Heart", symbol: "heart", about: "A heart.", tags: ["shape", "love", "like"]),
        Element(id: "line", name: "Line", symbol: "line.diagonal", about: "A straight line that can draw itself.", tags: ["shape", "stroke", "underline"]),
        Element(id: "arrow", name: "Arrow", symbol: "arrow.up.right", about: "Points at something.", tags: ["shape", "pointer", "callout"]),
        Element(id: "ring", name: "Ring", symbol: "circle.circle", about: "A circle with a hole.", tags: ["shape", "donut", "circle"]),
        Element(id: "arc", name: "Arc", symbol: "circle.lefthalf.filled", about: "Part of a circle: a slice, a gauge, a progress ring.", tags: ["shape", "pie", "progress", "gauge"]),
        Element(id: "burst", name: "Burst", symbol: "seal", about: "A price tag, a badge, a comic bang.", tags: ["shape", "badge", "sticker", "seal"]),
        Element(id: "bubble", name: "Bubble", symbol: "bubble.left", about: "A speech bubble.", tags: ["shape", "speech", "chat", "comic"]),
        Element(id: "solid", name: "Solid", symbol: "square.fill", about: "A plain color over the whole frame.", tags: ["color", "background", "matte"]),
        Element(id: "adjustment", name: "Adjustment", symbol: "slider.horizontal.below.rectangle", about: "Its effects change every clip below it.", tags: ["layer", "grade", "effects"]),
        Element(id: "null", name: "Null", symbol: "scope", about: "Shows nothing: other clips can follow it as their parent.", tags: ["parent", "controller", "helper"]),
    ]

    private struct Group { let id, name, symbol: String; let ids: [String] }
    private static let transitions: [Group] = [
        Group(id: "dissolves", name: "Dissolves", symbol: "circle.lefthalf.striped.horizontal", ids: ["crossfade", "dipToColor", "additiveDissolve", "lumaDissolve", "blurDissolve"]),
        Group(id: "wipes", name: "Wipes", symbol: "rectangle.lefthalf.inset.filled.arrow.left", ids: ["wipe", "clockWipe", "iris", "barnDoors", "blinds", "checkerWipe"]),
        Group(id: "moves", name: "Moves", symbol: "arrow.left.arrow.right", ids: ["slide", "push", "split", "zoomThrough", "crossZoom", "whipPan", "spin", "stretchPan"]),
        Group(id: "space", name: "3D", symbol: "cube", ids: ["cube", "flip", "doors", "pageCurl", "fold", "swing", "glassShatter", "boxes", "mosaicFlip"]),
        Group(id: "light", name: "Light", symbol: "sun.max", ids: ["flashCut", "filmBurnCut", "lightLeakCut", "lensFlareCut"]),
        Group(id: "paper", name: "Paper & Ink", symbol: "doc.plaintext", ids: ["inkBleed", "paintSwipe", "burnThrough", "tornReveal", "halftoneCut", "ditherCut"]),
        Group(id: "warps", name: "Warps", symbol: "tornado", ids: ["morphFlow", "ripplePool", "swirl", "kaleidoCut", "warpSpeed", "heatWave", "beatPunch"]),
        Group(id: "screens", name: "Screens & Glitch", symbol: "tv", ids: ["pixelMelt", "glitchCut", "rgbSwipe", "tapeRoll", "tubeOff", "staticBurst", "filmRoll"]),
        Group(id: "y2k", name: EffectCategory.y2k.name, symbol: EffectCategory.y2k.symbol, ids: ["starWipe", "heartWipe", "chromeSweep", "bubblePop", "slideshowSpin", "windowOpen", "matrixDissolve"]),
    ]

    /// The shelf a look stands on.
    static func shelf(of l: Look) -> String { "look." + l.category }
    static func symbol(look category: String) -> String {
        ["Clean": "sun.max", "Warm": "flame", "Cool": "snowflake", "Film": "film", "Night": "moon", "Vintage": "camera", "Black & White": "circle.lefthalf.filled", "Bold": "bolt", "Dreamy": "cloud", "2000s": "opticaldisc"][category] ?? "camera.filters"
    }
    static func symbol(_ g: MotionPreset.Group) -> String {
        switch g {
        case .enter: return "arrow.right.to.line"
        case .leave: return "arrow.right.square"
        case .emphasis: return "sparkle"
        case .camera: return "video"
        case .loop: return "repeat"
        }
    }

    static func symbol(_ g: TitlePreset.Group) -> String {
        switch g {
        case .title: return "textformat.size"
        case .lowerThird: return "person.text.rectangle"
        case .caption: return "captions.bubble"
        case .kinetic: return "bolt"
        case .credits: return "list.bullet"
        case .social: return "at"
        }
    }
}

/// Ranks things by words the way `EffectRegistry.search` does: the name counts most, then tags, then the description.
enum WordSearch {
    static func words(_ q: String) -> [String] { q.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }

    static func rank<T>(_ list: [T], _ words: [String], _ about: (T) -> (name: String, tags: [String], about: String, group: String)) -> [T] {
        var hits: [(item: T, score: Int, place: Int)] = []
        for (i, x) in list.enumerated() {
            let a = about(x), s = score(a.name.lowercased(), a.tags.map { $0.lowercased() }, a.about.lowercased(), a.group.lowercased(), words)
            if s > 0 { hits.append((x, s, i)) }
        }
        return hits.sorted { $0.score == $1.score ? $0.place < $1.place : $0.score > $1.score }.map(\.item)
    }

    private static func score(_ name: String, _ tags: [String], _ about: String, _ group: String, _ words: [String]) -> Int {
        let parts = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.reduce(0) { sum, w in
            if name == w { return sum + 12 }
            if parts.contains(where: { $0.hasPrefix(w) }) { return sum + 8 }
            if name.contains(w) { return sum + 6 }
            if tags.contains(where: { $0.hasPrefix(w) }) { return sum + 5 }
            if group.contains(w) { return sum + 3 }
            return about.contains(w) ? sum + 2 : sum
        }
    }
}
