import AppKit
import Combine
import EditAgent
import EditCore
import EditRender
import Observation

/// What the library shows: the tab, the words being searched, the shelves, what is selected in it. Favorites and small choices last between launches.
@MainActor @Observable
final class LibraryState {
    typealias Tab = PanelState.Library
    enum Sort: String, CaseIterable {
        case added, name, length, kind
        var title: String { ["added": "Date Added", "name": "Name", "length": "Length", "kind": "Kind"][rawValue] ?? rawValue }
    }

    @ObservationIgnored let model: AppModel
    @ObservationIgnored let thumbs = Thumbs()
    @ObservationIgnored private var watchers: [Watcher] = []

    var query = ""
    /// Files are held over the library.
    var dropping: String?

    /// What the grid shows. The tab and its shelves change together, so nothing flashes in between.
    struct Page: Equatable { var tab: Tab; var searching = false; var shelves: [CardShelf] = [] }
    private(set) var page: Page
    var tab: Tab { page.tab }
    var searching: Bool { page.searching }
    var shelves: [CardShelf] { page.shelves }
    /// What the menus have for the words being searched: there is no effect for slow motion, but a command. Return does the first one unless
    /// a card is selected.
    private(set) var commands: [CommandList.Entry] = []
    /// What people look for and this app doesn't do.
    private(set) var note: String?
    @ObservationIgnored private var menus: CommandList.Menus?
    /// How sure the best card is (see `SearchFit`).
    @ObservationIgnored private var sure = 0
    /// The search in which the open tab was chosen: whoever goes there wants to see first what it has.
    @ObservationIgnored private var led: String?
    /// How many hits each tab has while searching.
    private(set) var hits: [Tab: Int] = [:]
    /// The shelf at the top of the grid: its chip is lit.
    var current: String?
    /// A click on a chip: the grid goes there.
    private(set) var jump: (shelf: String, count: Int)?
    func go(to shelf: String) { jump = (shelf, (jump?.count ?? 0) + 1); current = shelf }

    // MARK: Remembered

    private(set) var favorites = Saved.list("favorites") { didSet { Saved.set("favorites", favorites) } }
    private(set) var recents = Saved.list("recents") { didSet { Saved.set("recents", recents) } }
    /// Effects are shown on the selected clip instead of the built-in scene.
    var own = Saved.bool("ownPicture", true) { didSet { Saved.set("ownPicture", own) } }
    /// What the pointer rests on is tried on the selected clip in the viewer.
    var trying = Saved.bool("tryOut", true) { didSet { Saved.set("tryOut", trying) } }
    var allChips = Saved.bool("allChips", true) { didSet { Saved.set("allChips", allChips) } }
    /// All of them take up a lot of a low library: while people scroll through the cards they make do with one row, and are back at the top.
    var foldedChips = false
    /// How much higher the grid gets by that.
    @ObservationIgnored var chipRoom: CGFloat = 0
    var asList = Saved.bool("mediaList", false) { didSet { Saved.set("mediaList", asList) } }
    var sort = Sort(rawValue: Saved.text("mediaSort", "added")) ?? .added { didSet { Saved.set("mediaSort", sort.rawValue) } }
    var backwards = Saved.bool("mediaBackwards", false) { didSet { Saved.set("mediaBackwards", backwards) } }
    /// Only files of this kind.
    var kind = MediaKind(rawValue: Saved.text("mediaKind", "")) { didSet { Saved.set("mediaKind", kind?.rawValue) } }

    init(_ model: AppModel) {
        self.model = model
        page = Page(tab: model.panels.library)
        model.library = self
        watchers = [
            Watcher { [weak self] in if let self, model.onlySounds != ears { ears = model.onlySounds } },
            // (What is read for the menus isn't watched: that is nearly everything there is.)
            Watcher({ [weak self] in self?.build() }, then: { [weak self] in self?.mean() }),
        ]
        let c = NotificationCenter.default
        news = [
            // An agent wrote an effect, or a look was saved in the inspector.
            c.publisher(for: EffectRegistry.changed).merge(with: c.publisher(for: LookStore.changed)).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.storesChanged() },
            // Looks may have been made in the ChimeraFX app meanwhile.
            c.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in self?.storesChanged() },
        ]
        LibraryIndex.prepare()
    }
    @ObservationIgnored private var news: [AnyCancellable] = []

    // MARK: Shelves

    /// Goes up when effects or looks are new, changed or gone: their stores can't be observed.
    private var stores = 0
    /// Only sounds are selected: of what a search finds, sound effects come first then.
    private var ears = false
    func storesChanged() { LibraryIndex.forget(); stores += 1 }

    private func build() {
        _ = stores
        let tab = model.panels.library, words = SearchWords(query), searching = !words.isEmpty, found = searching ? search(words) : [:], now = wanted
        if searching, page.searching, tab != page.tab { led = query }
        let order = order(found, tab), made = Page(tab: tab, searching: searching, shelves: searching ? order.map { shelf($0, found[$0] ?? []) } : filed(tab))
        sure = order.first.flatMap { found[$0]?.first }.map { file($0.item) == nil ? $0.fit.sure : 3 } ?? 0
        if made != page {
            if searching, now != asked, gone == nil { gone = page }
            page = made
        }
        let counts = found.mapValues(\.count)
        if counts != hits { hits = counts }
        guard now != asked else { return }
        asked = now
        // Later: reading the selection here would build everything again with every click. And while someone types only the cards change; all
        // that takes room above and below them waits.
        following?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.follow() } }
        following = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (searching ? 0.25 : 0), execute: w)
    }
    /// Finds commands, and says whether one of them is what was meant.
    private func lookInMenus() -> Bool {
        menus = searching ? menus ?? model.palette.menus() : nil
        // (With one or two letters nearly every command begins.)
        let found = query.count < 3 ? nil : menus.map { CommandList.called(query, in: $0, sure: sure) }, all = found?.entries ?? []
        if all.map(\.id) != commands.map(\.id) { commands = all }
        let text = searching ? CommandWords.missing(query) : nil
        if text != note { note = text }
        return found?.meant ?? false
    }
    /// As it is now: what it needs may be there meanwhile.
    func run(_ c: CommandList.Entry) { (model.palette.menus().entries.first { $0.id == c.id } ?? c).run() }

    /// The search the grid shows, and the one that was typed.
    @ObservationIgnored private var asked = ""
    private var wanted: String { SearchWords(query).isEmpty ? "" : "\(model.panels.library) \(query)" }
    @ObservationIgnored private var following: DispatchWorkItem?

    /// The hit that was selected by itself, and what was selected before the search.
    @ObservationIgnored private var guess: String?
    @ObservationIgnored private var before: [Tab: [String]] = [:]

    /// The best hit is selected, so Return uses it. Back in the shelves, a hit that was picked or used is shown where it belongs; otherwise
    /// everything is as it was before the search.
    func follow() {
        // Return can come before what was typed last is looked for.
        if asked != wanted { build() }
        guard let w = following else { return }
        w.cancel()
        following = nil
        gone = nil
        let command = lookInMenus()
        if searching {
            if let old = chosen[tab], !(old.last?.hasPrefix("found/") ?? false) { before[tab] = old }
            let best = command ? nil : shelves.first?.cards.first?.id
            pick(best.map { [$0] } ?? [])
            guess = best
            return
        }
        for t in Tab.allCases {
            guard let last = chosen[t]?.last, last.hasPrefix("found/") else { continue }
            let key = last.dropFirst("found/".count), home = t == tab && last != guess ? shelves.lazy.flatMap(\.cards).first { $0.item.key == key }?.id : nil
            chosen[t] = home.map { [$0] } ?? before[t]
            if let home { DispatchQueue.main.async { [weak self] in self?.reveal(home) } }
        }
        guess = nil
        before = [:]
    }

    /// The tab's shelves, with favorites and recently used things first.
    private func filed(_ tab: Tab) -> [CardShelf] {
        var out = Catalog.shelves(tab)
        let here = Set(out.flatMap(\.cards).map(\.item.key))
        func shelf(_ id: String, _ title: String, _ symbol: String, _ keys: [String]) -> CardShelf? {
            let cards = keys.filter(here.contains).compactMap { LibraryItem(key: $0) }.compactMap { Catalog.card($0, on: id) }
            return cards.isEmpty ? nil : CardShelf(id: id, title: title, symbol: symbol, cards: cards)
        }
        if tab != .media, let s = shelf("recent", "Recent", "clock", recents) { out.insert(s, at: 0) }
        if let s = shelf("favorites", "Favorites", "star.fill", favorites) { out.insert(s, at: 0) }
        if tab == .media {
            let files = files
            if !files.isEmpty { out.insert(CardShelf(id: "files", title: "", symbol: "folder", shape: asList ? .rows : .cards, cards: files), at: 0) }
        }
        return out
    }

    /// What the words find in each tab: what has the most of them in it, and what has one of them in its name. "Soft glow" brings the glow,
    /// but not everything that is soft.
    private func search(_ words: SearchWords) -> [Tab: [LibraryIndex.Hit]] {
        var all = Dictionary(uniqueKeysWithValues: Tab.allCases.map { ($0, LibraryIndex.hits(words, $0)) })
        let files = model.gist.media.map { m -> (item: LibraryItem, text: SearchText) in
            let kinds = [MediaKind.image: ["pictures", "photos", "images"], .audio: ["sounds", "audio", "music", "songs"], .video: ["videos", "movies", "clips"]][m.kind] ?? []
            return (.media(m.id), SearchText(m.name, tags: m.labels ?? [], about: m.notes ?? "", groups: kinds))
        }
        all[.media] = LibraryIndex.rank(files, words) + (all[.media] ?? [])
        if ears, let l = all[.effects] { all[.effects] = l.filter { $0.item.def?.kind == .audio } + l.filter { $0.item.def?.kind != .audio } }
        let most = all.values.joined().map(\.fit.found).max() ?? 0
        return all.mapValues { $0.filter { $0.fit.found == most || $0.fit.score >= 8 } }
    }

    /// Nobody has to know where something lies: the tab with the surest hit comes first, and of several the one with the best three. The open tab
    /// comes before them when it has something of that name. (Files: the app begins there, so nobody chose that tab.)
    private func order(_ found: [Tab: [LibraryIndex.Hit]], _ open: Tab) -> [Tab] {
        func worth(_ t: Tab, _ l: [LibraryIndex.Hit]) -> (Int, Int, Int) {
            let here = t == open && (t != .media || file(l[0].item) != nil)
            // (With a sound selected something for the ears is meant: "karaoke" takes the voice away and is no caption.)
            let heard = ears && t == .effects && l[0].fit.sure > 0 && l[0].item.def?.kind == .audio
            return (t == open && led == query || here && l[0].fit.sure > 1 || heard ? 4 : l[0].fit.sure, here ? 1 : 0, l.prefix(3).reduce(0) { $0 + $1.fit.score })
        }
        let all = Tab.allCases.enumerated().compactMap { i, t in found[t].flatMap { l in l.isEmpty ? nil : (tab: t, worth: worth(t, l), best: l[0].fit, place: i) } }
        return all.sorted { a, b in a.worth != b.worth ? a.worth > b.worth : a.best < b.best || !(b.best < a.best) && a.place < b.place }.map(\.tab)
    }

    private func shelf(_ t: Tab, _ hits: [LibraryIndex.Hit]) -> CardShelf {
        CardShelf(id: "found in \(t)", title: t.name, symbol: t.symbol, cards: hits.compactMap { h in file(h.item).map { fileCard($0, on: "found") } ?? Catalog.card(h.item, on: "found") })
    }

    // MARK: Files

    /// Files that aren't where they were.
    var missing: Set<ID> { model.files.missing }

    private var files: [Card] {
        var list = model.gist.media.filter { kind == nil || $0.kind == kind }
        switch sort {
        case .added: break
        case .name: list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .length: list.sort { $0.duration < $1.duration }
        case .kind: list = MediaKind.allCases.flatMap { k in list.filter { $0.kind == k } }
        }
        if backwards { list.reverse() }
        return list.map { fileCard($0, on: "files") }
    }

    private func fileCard(_ m: MediaItem, on shelf: String) -> Card {
        var h = Hasher()
        h.combine(m)
        return Card(id: "\(shelf)/media:\(m.id)", item: .media(m.id), name: m.name, about: MediaWords.about(m), symbol: MediaWords.symbol(m.kind), badge: m.duration > 0 ? MediaWords.length(m.duration) : "", stamp: h.finalize())
    }

    func file(_ item: LibraryItem) -> MediaItem? { if case .media(let id) = item { return model.gist.media.first { $0.id == id } }; return nil }

    // MARK: Selecting

    /// The selected cards of each tab; the last one clicked is the one the strip below shows.
    private(set) var chosen: [Tab: [String]] = [:]
    var picked: [String] { chosen[tab] ?? [] }
    var lead: Card? { picked.last.flatMap { id in card(id) ?? gone?.shelves.lazy.flatMap(\.cards).first { $0.id == id } } }
    /// While someone types: what was there before. The strip below keeps its card until it is clear what is meant.
    @ObservationIgnored private var gone: Page?
    var pickedCards: [Card] {
        if picked.count < 2 { return picked.compactMap { card($0) } }
        let all = Dictionary(shelves.flatMap(\.cards).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return picked.compactMap { all[$0] }
    }
    // Set by the grid: puts the keys on it (so ⌘Z means the project and not the letters of a search), the same and selects something, scrolls to a card.
    @ObservationIgnored var takeKeys: () -> Void = {}
    /// The search field has the keys.
    @ObservationIgnored var typing = false
    @ObservationIgnored var focusGrid: () -> Void = {}
    @ObservationIgnored var reveal: (String) -> Void = { _ in }
    // Also set by the grid: the strip below it points at a moment of a file (nil when the pointer has gone), and a file plays (nil: none).
    @ObservationIgnored var look: (ID, Double?) -> Void = { _, _ in }
    @ObservationIgnored var play: (ID?) -> Void = { _ in }
    /// True while a file plays.
    var plays = false
    /// The moment of a file that is under the pointer or playing.
    struct Moment: Equatable { let file: ID; let time: Double }
    var moment: Moment?

    func card(_ id: String) -> Card? { shelves.lazy.flatMap(\.cards).first { $0.id == id } }

    /// The card a key used while it was only pointed at. The strip below doesn't open for it, so the cards stay where they are under the pointer.
    private(set) var passing: String?

    /// The selected files came in together; nobody has chosen them yet.
    @ObservationIgnored private var fresh = false
    /// How many files the keys mean that are pressed with the pointer on one of them: it alone, or all that were chosen with it.
    func together(_ id: ID) -> Int { let all = fresh ? [] : pickedFiles; return all.count > 1 && all.contains(id) ? all.count : 1 }

    func pick(_ ids: [String], passing: Bool = false, fresh: Bool = false) {
        guess = nil
        self.fresh = fresh
        let open = lead.map { $0.id != self.passing } ?? false
        self.passing = passing && !open ? ids.last : nil
        guard ids != picked else { return }
        chosen[tab] = ids
        added = nil
    }

    /// The preset a card shows, by item: clicking one in the strip below changes the picture too.
    private(set) var presets: [String: String] = [:]
    /// The same for what a search finds by the name of a preset: "bass boost" brings an equalizer that boosts the bass.
    private(set) var meant: [String: String] = [:]
    private func mean() {
        var m: [String: String] = [:]
        if searching {
            let preset = EffectDef.presets(meant: query)
            for c in shelves.flatMap(\.cards) { if let p = c.item.def.flatMap(preset) { m[c.item.key] = p.id } }
        }
        guard m != meant else { return }
        for (k, p) in m where meant[k] != p { presets[k] = nil }
        meant = m
    }
    /// (An empty one was clicked, too: the default.)
    func preset(_ c: Card) -> String? { let p = presets[c.item.key] ?? meant[c.item.key]; return p == "" ? nil : p }
    /// What a card stands for with the preset that was picked for it.
    func item(_ c: Card) -> LibraryItem { c.item.with(preset: preset(c)) }
    /// A preset under the pointer in the strip below: the card and the clip show it.
    struct Glance: Equatable { let card: String; let preset: String? }
    var glance: Glance?

    /// How long movements take and how strong they are, where someone changed it.
    var paces: [ID: Pace] = [:]
    struct Pace: Equatable { var duration: Double; var amount = 1.0 }
    func pace(_ m: MotionPreset) -> Pace { paces[m.id] ?? Pace(duration: m.duration) }

    /// The beats or the sound an effect or a movement waits for that the timeline doesn't have yet. (Most count on neither, and don't look at the project.)
    func lacks(_ item: LibraryItem) -> Set<EffectNeed> {
        if case .motion(let id) = item { return PresetRegistry.shared.motion(id).flatMap { m in m.needs.isEmpty ? nil : model.project?.missing(m.needs, in: model.comp) } ?? [] }
        guard let d = item.def else { return [] }
        let values = d.presets.first { $0.id == item.preset }?.values ?? [:]
        return d.needs(d.values(values)).isSubset(of: [.subject, .face]) ? [] : model.lacks(Effect(id: "", type: d.id, params: values.mapValues { Prop($0) }))
    }

    // MARK: Using

    /// The effect that was just added from here. Going through its presets changes it instead of adding one after the other.
    @ObservationIgnored private var added: (key: String, effects: [(clip: ID, effect: ID)])?

    /// Puts a card where it belongs: on the selected clips, at the playhead, at the nearest cut.
    func use(_ c: Card) {
        let before = model.revision
        if case .motion(let id) = c.item, let m = PresetRegistry.shared.motion(id) { let p = pace(m); model.apply(motion: m, duration: p.duration, amount: p.amount) } else { model.use(item(c)) }
        guard model.revision != before else { return }
        note(c.item)
        added = nil
        guess = nil
        if case .effect(let type, _) = c.item {
            let new = model.aimed.compactMap { k in k.effects.last.flatMap { $0.type == type ? (clip: k.id, effect: $0.id) : nil } }
            if !new.isEmpty { added = (c.item.key, new) }
        }
        used += 1
    }
    /// Goes up when something was used, so the card can say so.
    private(set) var used = 0

    /// The effects on the timeline that this card just added, while they are there.
    func fresh(_ key: String) -> [(clip: ID, effect: ID)]? {
        guard let a = added, a.key == key, a.effects.allSatisfy({ x in model.comp.clip(x.clip)?.effect(x.effect) != nil }) else { return nil }
        return a.effects
    }

    /// Shows a preset on the card and puts it on the clip: on the effect that was just added from here, or on a new one.
    func use(_ c: Card, preset p: EffectPreset?) {
        presets[c.item.key] = p?.id ?? ""
        if let list = fresh(c.item.key) {
            model.edit(p.map { "\($0.name) Preset" } ?? "Reset Effect") { project in
                _ = project.edit(model.compID) { comp in
                    for x in list { if let i = comp.index(x.clip), let j = comp.clips[i].effects.firstIndex(where: { $0.id == x.effect }) { comp.clips[i].effects[j].params = p?.values.mapValues { Prop($0) } ?? [:] } }
                }
            }
            used += 1
        } else { use(c) }
    }

    /// Plays the clip a sound effect would go on, or stops. (The space bar does it too, with the pointer on a card.)
    func listen() {
        let m = model, list = m.aimed.filter(m.hasSound)
        if m.player.playing { m.player.pause(); return }
        guard let k = list.first else { m.say("Select a clip with sound first."); return }
        if !list.contains(where: { $0.contains(m.player.time) }) { m.player.seek(k.start) }
        m.player.play()
    }

    /// The selected files.
    var pickedFiles: [ID] { pickedCards.compactMap { c in if case .media(let id) = c.item { return id }; return nil } }

    /// Puts the selected files on the timeline.
    func place(_ how: Timeline.Placement) {
        let before = model.revision
        model.place(media: pickedFiles, how)
        if model.revision != before { used += 1 }
    }

    /// Puts the selected file into the selected clip.
    func replace() {
        let before = model.revision
        if let id = pickedFiles.last { model.replace(with: id) }
        if model.revision != before { used += 1 }
    }

    /// How many clips use a file.
    func uses(_ id: ID) -> Int { model.project?.comps.reduce(0) { $0 + $1.clips.reduce(0) { $0 + ($1.media == id ? 1 : 0) } } ?? 0 }

    /// Remembers something as recently used.
    func note(_ item: LibraryItem) {
        if case .media = item { return }
        recents = Array(([item.key] + recents.filter { $0 != item.key }).prefix(40))
    }

    /// Something got another id: it stays a favorite, and selected.
    func replace(_ old: LibraryItem, by new: LibraryItem) {
        favorites = favorites.map { $0 == old.key ? new.key : $0 }
        recents = recents.map { $0 == old.key ? new.key : $0 }
        chosen[tab] = picked.map { $0.hasSuffix("/" + old.key) ? String($0.dropLast(old.key.count)) + new.key : $0 }
    }

    func isFavorite(_ item: LibraryItem) -> Bool { favorites.contains(item.key) }
    func favor(_ item: LibraryItem) {
        if let i = favorites.firstIndex(of: item.key) { favorites.remove(at: i) } else { favorites.append(item.key) }
    }

    /// Puts a description on the clipboard that an agent can work with: the id, the settings and their ranges.
    func copyForAgents(_ item: LibraryItem) {
        let b = AppModel.clipboard
        b.clearContents()
        b.setString(AgentWords.describe(item, file: file(item)), forType: .string)
        model.say("Copied for agents")
    }

    /// The same with a request to write what the search didn't find.
    func askForIt() {
        let b = AppModel.clipboard
        b.clearContents()
        b.setString(AgentWords.request(query.trimmingCharacters(in: .whitespaces), transition: tab == .transitions), forType: .string)
        model.say("Copied. Paste it to your agent: what it writes shows up here.")
    }
}
