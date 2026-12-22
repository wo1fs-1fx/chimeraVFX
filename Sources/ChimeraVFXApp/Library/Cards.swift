import Foundation
import VFXAgent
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
    /// Files, looks and one's own effects can change under the same id: this changes with them.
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
    /// Beside the title, when that alone doesn't say what lies here.
    var note: String { id == "stacks" ? "Several effects at once" : "" }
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
    /// An effect on sounds: there is nothing of it to see in the viewer.
    var isHeard: Bool { def?.kind == .audio }

    var presets: [EffectPreset] { def?.presets ?? [] }

    /// What using it is called.
    var verb: String {
        switch self {
        case .effect, .stack, .look, .motion: return "Apply"
        case .media: return "Append"
        default: return "Add"
        }
    }
}

/// Everything ready-made, filed the way the library shows it.
enum Catalog {
    typealias Tab = PanelState.Library

    /// An item as a card, or nil when this version doesn't have it.
    static func card(_ item: LibraryItem, on shelf: String) -> Card? {
        let id = shelf + "/" + item.key
        switch item {
        case .effect, .generator, .transition: return item.def.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: $0.category.symbol, stamp: $0.version) }
        case .title(let i): return PresetRegistry.shared.titles.first { $0.id == i }.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: "textformat") }
        case .motion(let i): return PresetRegistry.shared.motions.first { $0.id == i }.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: symbol($0.group)) }
        case .stack(let i): return PresetRegistry.shared.stacks.first { $0.id == i }.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: "square.stack.3d.up", stamp: $0.effects.map { [$0.type: $0.params] }.hashValue) }
        case .look(let i): return LookStore.shared.all.first { $0.id == i }.map { card($0, on: shelf) }
        case .element(let i): return elements.first { $0.id == i }.map { Card(id: id, item: item, name: $0.name, about: $0.about, symbol: $0.symbol) }
        case .media: return nil
        }
    }

    private static func card(_ l: Look, on shelf: String) -> Card {
        Card(id: "\(shelf)/look:\(l.id)", item: .look(l.id), name: l.name, about: l.about, symbol: "camera.filters", stamp: l.json.hashValue)
    }

    /// The shelves of a tab. The media tab puts the project's files in front of them.
    static func shelves(_ tab: Tab) -> [CardShelf] {
        func shelf(_ id: String, _ title: String, _ symbol: String, _ items: [LibraryItem], _ shape: CardShelf.Shape = .cards) -> CardShelf? {
            items.isEmpty ? nil : CardShelf(id: id, title: title, symbol: symbol, shape: shape, cards: items.compactMap { card($0, on: id) })
        }
        let known = EffectRegistry.shared.all, all = known.filter { !CustomEffects.isMine($0.id) }
        /// What the person or an agent wrote comes before what is built in.
        func mine(_ title: String, _ item: (EffectDef) -> LibraryItem?) -> CardShelf? { shelf("mine", title, "person.crop.circle", known.filter { CustomEffects.isMine($0.id) }.compactMap(item)) }
        switch tab {
        case .media:
            return [shelf("elements", "Elements", "square.on.circle", elements.map { .element($0.id) }, .tiles),
                    mine("My Overlays") { $0.kind == .generator ? .generator($0.id, preset: nil) : nil },
                    shelf("backgrounds", "Backgrounds", "photo.artframe", pictures(filling: true).map { .generator($0.id, preset: nil) }),
                    shelf("overlays", "Overlays", "sparkles.rectangle.stack", pictures(filling: false).map { .generator($0.id, preset: nil) })].compactMap { $0 }
        case .effects:
            let list = all.filter { ($0.kind == .filter || $0.kind == .audio) && $0.id != ChimeraFX.effect }
            return [mine("My Effects") { $0.kind == .filter ? .effect($0.id, preset: nil) : nil },
                    shelf("mystacks", "My Stacks", "person.crop.circle", CustomStacks.all.map { .stack($0.id) }),
                    shelf("stacks", "Stacks", "square.stack.3d.up", PresetRegistry.shared.stacks.filter { !CustomStacks.isMine($0.id) }.map { .stack($0.id) })].compactMap { $0 }
                + EffectCategory.allCases.compactMap { c in shelf(c.rawValue, c.name, c.symbol, list.filter { $0.category == c }.map { .effect($0.id, preset: nil) }) }
        case .transitions:
            let list = all.filter { $0.kind == .transition }
            var filed: Set<String> = [], out = [mine("My Transitions") { $0.kind == .transition ? .transition($0.id, preset: nil) : nil }]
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
                let id = Catalog.shelf(of: g.looks[0]), mine = g.looks[0].origin == .mine
                // “Beach 2” after “Beach”: the store goes by the names of the files.
                let looks = mine ? g.looks.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : g.looks
                return CardShelf(id: id, title: g.name, symbol: mine ? "person.crop.circle" : symbol(look: g.name), cards: looks.map { card($0, on: id) })
            }
        }
    }

    /// Pictures made from nothing: those that fill the frame, or those that lie over others. (What someone wrote has a shelf of its own.)
    static func pictures(filling: Bool) -> [EffectDef] {
        EffectRegistry.shared.all.filter { $0.kind == .generator && !CustomEffects.isMine($0.id) && Adding.filling.contains($0.id) == filling }
    }

    // MARK: How things are filed

    struct Element { let id, name, symbol, about: String; let tags: [String] }
    static let elements: [Element] = [
        Element(id: "text", name: "Text", symbol: "textformat", about: "A line of text to type into.", tags: ["title", "type", "word", "letters", "emoji", "sticker", "smiley"]),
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
    /// What nearly every film needs comes first, whatever it is made of.
    private static let transitions: [Group] = [
        Group(id: "basics", name: "Basics", symbol: "rectangle.on.rectangle", ids: ["crossfade", "dipToColor", "slide", "push", "whipPan", "zoomThrough", "blurDissolve", "flashCut", "lightLeakCut", "glitchCut"]),
        Group(id: "dissolves", name: "Dissolves", symbol: "circle.lefthalf.striped.horizontal", ids: ["additiveDissolve", "lumaDissolve", "ditherCut", "pixelMelt"]),
        Group(id: "wipes", name: "Wipes", symbol: "rectangle.lefthalf.inset.filled.arrow.left", ids: ["wipe", "barnDoors", "iris", "clockWipe", "blinds", "checkerWipe", "rgbSwipe", "colorLayers"]),
        Group(id: "moves", name: "Moves", symbol: "arrow.left.arrow.right", ids: ["beatPunch", "crossZoom", "spin", "split", "stretchPan", "stripSlide"]),
        Group(id: "space", name: "3D", symbol: "cube", ids: ["cube", "flip", "doors", "swing", "fold", "pageCurl", "boxes", "mosaicFlip", "glassShatter"]),
        Group(id: "light", name: "Light & Camera", symbol: "camera.aperture", ids: ["lensFlareCut", "filmBurnCut", "cameraShutter", "flickerCut", "filmRoll"]),
        Group(id: "paper", name: "Paper & Ink", symbol: "doc.plaintext", ids: ["inkBleed", "paintSwipe", "burnThrough", "tornReveal", "halftoneCut"]),
        Group(id: "warps", name: "Warps", symbol: "tornado", ids: ["morphFlow", "ripplePool", "swirl", "kaleidoCut", "heatWave", "warpSpeed"]),
        Group(id: "screens", name: "Old Screens", symbol: "tv", ids: ["tapeRoll", "tubeOff", "staticBurst"]),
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
