import AppKit
import Combine
import EditAgent
import EditCore
import EditRender
import Observation
import SwiftUI

/// Finds and does anything: menu commands, everything in the library, clips, markers, moments and projects.
@MainActor @Observable
final class CommandList {
    struct Entry: Identifiable {
        let id: String
        let title: String
        /// Where it lies, or a few more words on it.
        var detail = ""
        /// "Effect", "Clip": what kind of thing it is.
        let kind: String
        let symbol: String
        /// Its shortcut, key by key.
        var keys: [String] = []
        /// A switch that is on.
        var on = false
        /// What it takes to use it, when that isn't possible right now.
        var needs: String?
        /// The system's own, like Hide Others, or one of the values of a setting, like the blend mode Color: hardly what somebody means who types just that.
        var aside = false
        /// How far down it stands among its kind. In menus and in the library the usual things come first, so a shorter name says nothing there.
        var place: Double?
        /// The menu inside a menu that it is in.
        var menu = ""
        /// What else it is called, and more words to find it by.
        var names = "", tags = ""
        /// What means it and nothing else.
        var just: Set<String> = []
        /// What it is in the library.
        var item: LibraryItem?
        var run: @MainActor () -> Void
        fileprivate var text: Matcher.Text { Matcher.Text(title, "\(tags) \(detail)", names: names, menu: menu) }
    }
    struct Hit: Identifiable { let entry: Entry; let marks: [Int]; var id: String { entry.id } }

    @ObservationIgnored weak var model: AppModel?
    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var hits: [Hit] = [] { didSet { round += 1 } }
    /// Goes up with every search, so that the list knows when it has to be drawn anew.
    private(set) var round = 0
    var picked = 0

    @ObservationIgnored private var entries: [Entry] = []
    @ObservationIgnored private var texts: [Matcher.Text] = []
    /// The library changes only now and then: when somebody saves a look, or an agent writes an effect.
    @ObservationIgnored private var library: (count: Int, entries: [Entry], texts: [Matcher.Text]) = (-1, [], [])
    /// How often it was read.
    @ObservationIgnored private(set) var readings = 0
    @ObservationIgnored private var ear: AnyCancellable?
    @ObservationIgnored private var recent = Saved.list("paletteRecent")

    init() {
        let c = NotificationCenter.default
        ear = c.publisher(for: EffectRegistry.changed).merge(with: c.publisher(for: LookStore.changed)).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.library.count = -1 }
    }

    /// Reads what there is to find. Called when the palette opens.
    func open() {
        let own = commands() + clips() + projects()
        let lib = model?.project == nil ? (entries: [], texts: []) : things()
        entries = own + lib.entries
        texts = own.map(\.text) + lib.texts
        query = ""
        search()
    }

    /// Reads the library and loads the symbols a little at a time while nothing else goes on, so that the first opening is as quick as the next ones.
    func prepare() async {
        await Task.detached(priority: .userInitiated) { _ = LookStore.shared.all; _ = CommandWords.all }.value
        let made = read()
        library = (made.count, made.entries, await Task.detached(priority: .userInitiated) { made.words.map { Matcher.Text($0, $1, group: $2, menu: $3, presets: $4) } }.value)
        for s in Set(made.entries.map(\.symbol) + CommandList.symbols.values + CommandList.elements.values.map(\.symbol) + ClipKind.allCases.map(Theme.symbol) + ["film.stack"]) {
            try? await Task.sleep(for: .milliseconds(30))
            for c in [Theme.text2, Theme.accent] { _ = Ink.symbol(s, 12, c, .medium) }
        }
    }

    // MARK: What there is

    /// Every menu command. (Effects, titles and the like come from the library, with their kind.)
    private func commands() -> [Entry] {
        var out: [Entry] = []
        let none = model?.selection.isEmpty ?? true, closed = model?.project == nil
        // By the item, or else by its menu.
        let missing = ["Clip": none ? "Select a clip first" : "Not possible with this clip", "Animate": none ? "Select a clip or keyframes first" : "Select keyframes first, or put the playhead on one", "Reverse Keyframes": "Select keyframes first",
                       "Edit": none ? "Select a clip first" : "Not possible with this clip", "Undo": "Nothing to undo", "Redo": "Nothing to redo", "Paste Effects": "Copy a clip first", "Save Effects as Stack…": none ? "Select a clip first" : "The clip needs two effects or more", "Paste Effects and Motion": "Copy a clip first",
                       "Unnest Clips": (model?.clips.contains { $0.kind == .comp } ?? false) ? "It plays at another speed" : "Select a nested clip first", "Open Nested Clip": "Select a nested clip first", "Leave Nested Clip": "This isn’t a nested clip", "Recent Exports": "Nothing was exported yet",
                       "Transform": none ? "Select a clip first" : "Put the playhead on the clip first", "Line Up": "Select several clips that show now", "Equal Gaps Across": "Select three clips or more that show now", "Equal Gaps Down": "Select three clips or more that show now", "Link Clips": "Select several clips first", "Unlink Clips": none ? "Select a clip first" : "This clip isn’t linked",
                       "Sound": "No sound on the timeline yet", "End with the Picture": "No sound goes on after the last picture", "Detach Audio": "Select a video first",
                       "Find Beats": "No sound on the timeline yet", "Fit Cuts to Beats": "Put some clips on the main lane and music below them first", "Find Scene Cuts": "Select a video first", "Close Gaps": "There are no gaps here", "Trim Edge to Playhead": "Click the edge of a clip first",
                       "Remove All Markers": "There are no markers", "Next Marker": "There are no markers", "Previous Marker": "There are no markers", "Remove All Beats": "There are no beats",
                       "Clear Range": "There is no range", "Delete Range": "There is no range", "Stagger": "Select several clips first", "Rove Across Time": "Select keyframes of Position between the first and the last one", "Turn Along Its Path": none ? "Select a clip first" : "This clip doesn’t move yet", "Select Everything After Playhead": "Nothing comes after the playhead",
                       "Save Picture…": "Nothing on the timeline yet", "Copy Picture": "Nothing on the timeline yet", "Export…": "Nothing on the timeline yet", "Save Captions…": "There are no captions yet"]
        let values: Set<String> = ["Blend Mode", "Label Color", "Playback Quality", "Curve"]
        let skip: Set<String> = ["Effects", "Title", "Background", "Overlay", "Transition", "Services", "Bring In", "Send Out"]
        let groups = Set(MotionPreset.Group.allCases.map(\.name))
        func walk(_ m: NSMenu, _ path: [String], but said: Set<String> = []) {
            for i in m.items where !i.isSeparatorItem && !i.isHidden && !i.isAlternate {
                // (Among all the curves are some that have a command of their own right above: Linear.)
                if let s = i.submenu { if !skip.contains(s.title), !(path == ["Animate"] && groups.contains(s.title)) { walk(s, path + [s.title], but: s.title == "Curve" ? Set(m.items.map(\.title)) : []) }; continue }
                // (The system lists the windows in the Window menu: there is one.)
                guard let a = i.action, a != #selector(NSWindow.makeKeyAndOrderFront(_:)) else { continue }
                // (The title in the menu changes: "Undo Split".)
                let mine = i as? ActionItem, name = mine?.plain ?? i.title, element = path[0] == "Insert" ? CommandList.elements[name] : nil
                var needs: String?
                if let mine { if !mine.ready { needs = closed ? "Open a project first" : missing[name] ?? missing[path[path.count - 1]] ?? missing[path[0]] ?? "Not possible right now" } } else if NSApp.target(forAction: a, to: i.target, from: i) == nil { continue }
                // (The transition is in the library too, and that one is found by more words.)
                guard name != "Command Palette…", name != "Cross Dissolve", !said.contains(name) else { continue }
                // ("50 %" says little without its menu.)
                let item = i, title = mine?.words ?? name
                out.append(Entry(id: "menu:" + (path + [name]).joined(separator: "/"), title: name.first?.isNumber == true ? "\(path[path.count - 1]) \(title)" : title, detail: path.joined(separator: " ▸ "), kind: "", symbol: element?.symbol ?? CommandList.symbols[path[0]] ?? "command",
                                 keys: Keycaps.of(i), on: mine?.isOn ?? false, needs: needs, aside: mine == nil || values.contains(path[path.count - 1]), place: 0, menu: path.count > 1 ? path[path.count - 1] : "", names: CommandWords.of([name] + path), tags: (element.map { $0.tags + ["element"] } ?? []).joined(separator: " "), just: CommandWords.just(name)) { [weak self] in
                    if let needs { self?.model?.say(needs + ".") } else if let mine { mine.fire() } else { NSApp.sendAction(a, to: item.target, from: item) }
                })
            }
        }
        for top in NSApp.mainMenu?.items ?? [] { if let s = top.submenu, !skip.contains(s.title) { walk(s, [s.title]) } }
        return out + tools()
    }

    /// The tools of the timeline and of the viewer, and the properties that show under a clip, have keys and buttons but no menu.
    private func tools() -> [Entry] {
        guard let m = model, m.project != nil else { return [] }
        func tool(_ name: String, _ place: String, _ key: String, _ symbol: String, _ on: Bool, _ run: @escaping (AppModel) -> Void) -> Entry {
            Entry(id: "tool:\(name)", title: "\(name) Tool", detail: place, kind: "", symbol: symbol, keys: key.isEmpty ? [] : [key], on: on, place: 0, names: CommandWords.of(["\(name) Tool"]), just: CommandWords.just("\(name) Tool")) { [weak m] in if let m { run(m) } }
        }
        let rows = [("position", "Position", "P"), ("scale", "Scale", "S"), ("rotation", "Rotation", "R"), ("opacity", "Opacity", "T"), ("anchor", "Anchor Point", ""), ("volume", "Volume", "")].map { id, name, key in
            Entry(id: "property:\(id)", title: name, detail: "Keyframes", kind: "", symbol: "diamond", keys: key.isEmpty ? [] : [key], needs: m.clips.contains { $0.spec(id) != nil } ? nil : (id == "volume" ? "Select a clip with sound first" : "Select a clip first"), place: 0, names: CommandWords.of([name]), just: CommandWords.just(name)) { [weak m] in if let m { Shortcuts.show(id, m) } }
        }
        let line: [(TimelineState.Tool, String, String)] = [(.select, "Select", "V"), (.blade, "Blade", "B"), (.slip, "Slip", "Y"), (.hand, "Pan", "H"), (.zoom, "Zoom", "Z")]
        let picture: [(ViewerState.Tool, String, String, String)] = [(.rectangle, "Rectangle", "Q", "rectangle"), (.ellipse, "Ellipse", "", "circle"), (.pen, "Pen", "W", "scribble.variable"), (.text, "Text", "", "character.cursor.ibeam"), (.crop, "Crop", "C", "crop")]
        return line.map { t, name, key in tool(name, "Timeline", key, t.symbol, m.timeline.tool == t && (t != .select || m.viewer.tool == .select)) { $0.timeline.tool = t; if t == .select { $0.viewer.tool = .select } } }
            + picture.map { t, name, key, symbol in tool(name, "On the Picture", key, symbol, m.viewer.tool == t) { $0.viewer.tool = t; $0.timeline.tool = .select } }
            + rows
    }
    /// By their names in the Insert menu: the library knows their symbols and what else they are called.
    private static let elements = Dictionary(Catalog.elements.map { e in (ClipProps.shapes.first { $0.id == e.id }?.name ?? (e.id == "adjustment" ? "Adjustment Clip" : e.name), e) }, uniquingKeysWith: { a, _ in a })
    private static let symbols = ["chimeraEDIT": "gearshape", "File": "doc", "Edit": "pencil", "Clip": "film", "Animate": "diamond", "Insert": "plus", "Mark": "bookmark", "View": "eye", "Window": "macwindow", "Help": "questionmark.circle"]

    /// Everything in the library, read anew when something in it has changed. (Looks made in other programs only show in how many there are.)
    private func things() -> (entries: [Entry], texts: [Matcher.Text]) {
        if library.count != CommandList.count {
            let made = read()
            library = (made.count, made.entries, made.words.map { Matcher.Text($0, $1, group: $2, menu: $3, presets: $4) })
        }
        return (library.entries, library.texts)
    }
    private static var count: Int {
        let r = PresetRegistry.shared
        return EffectRegistry.shared.all.count + r.motions.count + r.titles.count + r.stacks.count + LookStore.shared.all.count
    }

    private func read() -> (count: Int, entries: [Entry], words: [(title: String, more: String, group: String, kind: String, presets: String)]) {
        // (Of now, and not how many come out: some of what is there isn't offered.)
        let count = CommandList.count
        readings += 1
        var out: [Entry] = [], words: [(String, String, String, String, String)] = [], places: [String: Double] = [:]
        func add(_ item: LibraryItem, _ id: String, _ title: String, _ detail: String, _ kind: String, _ symbol: String, _ tags: [String] = [], in group: String? = nil, presets: [EffectPreset] = [], keys: [String] = []) {
            let group = group ?? detail, place = places[kind + group, default: 0]
            places[kind + group] = place + 0.25
            out.append(Entry(id: "\(kind):\(id)", title: title, detail: detail, kind: kind, symbol: symbol, keys: keys, place: min(3, place), item: item) { [weak model] in model?.use(item) })
            words.append((title, ([detail] + tags).joined(separator: " "), group, kind, presets.map(\.name).joined(separator: " ")))
        }
        let r = PresetRegistry.shared
        // (The effect behind the looks does nothing without one.)
        for d in EffectRegistry.shared.all where d.id != ChimeraFX.effect {
            switch d.kind {
            case .filter, .audio: add(.effect(d.id, preset: nil), d.id, d.name, d.category.name, "Effect", d.category.symbol, d.tags, presets: d.presets)
            case .transition:
                let keys = d.id == "crossfade" ? Keycaps.of(MainMenu.item("Insert/Cross Dissolve")) : []
                add(.transition(d.id, preset: nil), d.id, d.name, keys.isEmpty ? "" : "Transition", "Transition", d.category.symbol, d.tags, in: d.category.name, presets: d.presets, keys: keys)
            case .generator: add(.generator(d.id, preset: nil), d.id, d.name, "", Adding.filling.contains(d.id) ? "Background" : "Overlay", d.category.symbol, d.tags + ["generator"], in: d.category.name, presets: d.presets)
            }
        }
        for x in r.titles { add(.title(x.id), x.id, x.name, x.group.name, "Title", "textformat", x.tags) }
        // ("Blur In" needn't say that it is one of the ways in.)
        for x in r.motions { add(.motion(x.id), x.id, x.name, x.name.hasSuffix(" " + x.group.name) ? "" : x.group.name, "Motion", PanelState.Library.motion.symbol, x.tags, in: x.group.name) }
        for x in r.stacks { add(.stack(x.id), x.id, x.name, "Several effects at once", "Stack", "square.stack.3d.down.right", x.tags) }
        for x in LookStore.shared.all { add(.look(x.id), x.id, x.name, x.category, "Look", "camera.filters") }
        return (count, out, words)
    }

    private func clips() -> [Entry] {
        guard let m = model, let p = m.project else { return [] }
        var out: [Entry] = []
        for c in p.comps {
            // (With the project: what was used is remembered, and every project has a clip c1.)
            let here = c.id == m.compID, at = "\(p.id)/\(c.id)"
            for k in c.clips {
                out.append(Entry(id: "clip:\(at)/\(k.id)", title: k.name, detail: here ? c.clock(k.start) : "\(c.clock(k.start)) in “\(c.name)”", kind: "Clip", symbol: Theme.symbol(k.kind)) { [weak m] in
                    guard let m else { return }
                    m.go(to: c.id)
                    m.select(k.id)
                    m.player.seek(m.comp.clip(k.id)?.start ?? k.start)
                    m.timeline.reveal(m.player.time)
                })
            }
            for x in c.markers where !x.name.isEmpty {
                out.append(Entry(id: "marker:\(at)/\(x.id)", title: x.name, detail: c.clock(x.t), kind: "Marker", symbol: "bookmark.fill") { [weak m] in m?.go(to: c.id); m?.player.seek(x.t); m?.timeline.reveal(x.t) })
            }
            if !here, c.id != p.main || !m.trail.isEmpty { out.append(Entry(id: "comp:\(at)", title: c.name, detail: "\(c.clips.count) clips", kind: c.id == p.main ? "Main Timeline" : "Nested Clip", symbol: Theme.symbol(.comp)) { [weak m] in m?.go(to: c.id) }) }
        }
        // Files that aren't on the timeline. The others are found as clips.
        let used = Set(p.comps.flatMap { $0.clips.compactMap(\.media) })
        return out + p.media.filter { !used.contains($0.id) }.map { f in
            Entry(id: "file:\(p.id)/\(f.id)", title: f.name, detail: "Not on the timeline", kind: "File", symbol: Theme.symbol(ClipKind(rawValue: f.kind.rawValue) ?? .video)) { [weak m] in m?.use(.media(f.id)) }
        }
    }

    private func projects() -> [Entry] {
        guard let m = model else { return [] }
        return (m.start.all ?? []).filter { $0.id != m.project?.id }.prefix(200).map { p in Entry(id: "project:\(p.id)", title: p.name, detail: Ago.text(p.modified), kind: "Project", symbol: "film.stack") { [weak m] in m?.open(p.id) } }
    }

    // MARK: Finding

    private func search() {
        picked = 0
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { hits = suggestions(); return }
        var words = Matcher.words(q), found = ranked(words, Matcher.bytes(q))
        // "add glow", "change the speed": what only says that something is to be done counts where it fits as well.
        let thing = words.filter { !Matcher.filler.contains($0.typed) }
        if !thing.isEmpty, thing.count < words.count {
            // (One that fits all of it and only can't be done now is still what was meant: "extract audio" is Detach Audio.)
            let fewer = ranked(thing, Array(thing.map(\.all.bytes).joined(separator: [32]))), best = found.map { $0.score + (entries[$0.i].needs == nil ? 0 : Self.notNow) }.max() ?? 0
            if let a = fewer.first, a.score > best + 12 { words = thing; found = fewer }
        }
        let preset = EffectDef.presets(meant: q)
        hits = moments(q).map { Hit(entry: $0, marks: []) } + found.prefix(60).map { Hit(entry: meant(entries[$0.i], preset), marks: Matcher.marks(words, entries[$0.i].title)) }
    }

    /// "bass boost" finds the equalizer: with the preset of that name, or it wouldn't do anything yet.
    private func meant(_ e: Entry, _ preset: (EffectDef) -> EffectPreset?) -> Entry {
        guard let item = e.item, let p = item.def.flatMap(preset) else { return e }
        var e = e
        e.detail = p.name
        e.run = { [weak model] in model?.use(item.with(preset: p.id)) }
        return e
    }

    /// What the menus can do to a video right now, for the search in the library. (What the Insert menu has, the library has, too.) And where
    /// help is, or the settings: people type that into the first field they see.
    struct Menus { let entries: [Entry], texts: [Matcher.Text] }
    func menus() -> Menus {
        // (Who wants to cut a video doesn't look for ⌘X.)
        let all = commands().filter { e in !e.aside && e.title != "Cut" && ["File", "Edit", "Clip", "Animate", "Mark", "On the Picture", "Keyframes"].contains { e.detail.hasPrefix($0) } || ["Blade Tool", "Settings…", "Keyboard Shortcuts", "Show Me Around", "Connect an Agent…"].contains(e.title) }
        return Menus(entries: all, texts: all.map(\.text))
    }

    /// What in the menus is called that, the best first: there is no effect for slow motion, and who looks for one should find it all the same.
    /// When the library has something with these words in its name (`sure`, see `SearchFit`), only what begins with them. And whether the first
    /// one is what somebody means, rather than what the library has.
    static func called(_ q: String, in menus: Menus, sure: Int = 0) -> (entries: [Entry], meant: Bool) {
        let all = Matcher.words(q), thing = all.filter { !Matcher.filler.contains($0.typed) }, words = thing.isEmpty ? all : thing
        let typed = [all, words].map { $0.map(\.typed).joined(separator: " ") }
        let found = menus.texts.indices.compactMap { i -> (score: Double, i: Int, begins: Bool)? in
            let e = menus.entries[i], t = menus.texts[i]
            // (While it is typed, too: with "slow mot" it is clear.)
            if typed.contains(where: { q in e.just.contains { $0 == q || q.count > 5 && $0.hasPrefix(q) } || t.isAll(Array(q.utf8)) }) { return (just, i, true) }
            let begins = typed.contains { t.title.bytes.starts(with: $0.utf8) }
            guard begins || sure < 2, let s = Matcher.score(words, t) else { return nil }
            return (s + Double(t.title.bytes.count) * Matcher.length - (e.place ?? 0), i, begins)
        }
        let best = found.filter { $0.score > 92 }.sorted { ($1.score, $0.i) < ($0.score, $1.i) }
        return (best.prefix(3).map { menus.entries[$0.i] }, best.first.map { $0.score == just ? sure < 3 : $0.begins && sure < 2 } ?? false)
    }
    /// More than anything else is worth.
    private static let just = 200.0

    /// How far back stands what can't be done now.
    private static let notNow = 40.0

    private func ranked(_ words: [Matcher.Word], _ whole: [UInt8]) -> [(score: Double, i: Int)] {
        var found: [(score: Double, i: Int)] = []
        let chosen = !(model?.selection.isEmpty ?? true), ears = model?.onlySounds ?? false, used = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let typed = String(decoding: whole, as: UTF8.self)
        for i in texts.indices {
            guard var s = Matcher.score(words, texts[i]) else { continue }
            // It means that, as if it were its name.
            if entries[i].just.contains(typed) { s = max(s, 109) }
            // Used before: a little ahead of its neighbors.
            if let n = used[entries[i].id] { s += 14 - Double(n) * 0.5 }
            let e = entries[i]
            if let place = e.place { s += Double(texts[i].title.bytes.count) * Matcher.length - place }
            if e.aside { s -= 5 } else if e.kind.isEmpty { s += 6 }
            // What can't be done now comes after what can, unless that only fits by a word on the side. But whoever types just its name should
            // read what it needs, and not get another command with Return.
            if texts[i].isAll(whole) { s += e.aside ? 4 : (e.kind.isEmpty ? 10 : 8) } else if e.needs != nil { s -= Self.notNow }
            // With a sound selected "underwater" is something to hear.
            if ears, ["Effect", "Stack", "Motion", "Look"].contains(e.kind), e.detail != EffectCategory.audio.name { s -= Self.notNow }
            // With something selected, what changes it is likelier than what adds something new. (Not by the name of a look: "After the Rain" isn't rain.)
            if (chosen ? ["Effect", "Stack", "Motion"] : ["Title", "Background", "Overlay"]).contains(e.kind) { s += 4 }
            found.append((s, i))
        }
        return found.sorted { $0.score > $1.score || ($0.score == $1.score && $0.i < $1.i) }
    }

    /// "1:20", "90f", "12.5 s": go there. In a short composition "3:15" means 3 seconds and 15 frames, as editors write it.
    private func moments(_ q: String) -> [Entry] {
        guard let m = model, m.project != nil, q.contains(where: \.isNumber) else { return [] }
        let c = m.comp, parts = q.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        var times = [TimeText.read(.string(q), rate: c.rate, length: c.duration)].compactMap { $0 }
        if parts.count == 2, let s = parts[0], let f = parts[1], Double(f) < c.fps, f >= 0 { times.append(Double(s) + Double(f) / c.fps) }
        times = times.map(c.snapToFrame).filter { $0 >= 0 && $0 < 86400 }
        let inside = times.filter { $0 <= c.duration }
        return (inside.isEmpty ? Array(times.prefix(1)) : inside).enumerated().map { i, t in
            Entry(id: "time:\(i)", title: "Go to \(TimeText.clock(t))", detail: TimeText.timecode(t, c.rate), kind: "Time", symbol: "clock") { [weak m] in m?.player.seek(t); m?.timeline.reveal(t) }
        }
    }

    /// Before anything is typed: what was used last, then what is often wanted.
    private func suggestions() -> [Hit] {
        let byID = Dictionary(entries.filter { $0.needs == nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let usual = ["Edit/Undo", "Clip/Split at Playhead", "File/Import Media…", "Insert/Text", "Animate/Easy Ease", "Animate/Curve Editor", "Mark/Add Marker", "File/Export…", "File/New Project", "File/New Project from Files…", "chimeraEDIT/Settings…", "Help/Keyboard Shortcuts"].map { "menu:" + $0 }
        var seen: Set<String> = []
        return (recent.prefix(5) + usual).compactMap { id in seen.insert(id).inserted ? byID[id].map { Hit(entry: $0, marks: []) } : nil }
    }

    // MARK: Using

    /// What Return does.
    var now: Entry? { hits.indices.contains(picked) ? hits[picked].entry : nil }

    func run(_ i: Int? = nil) {
        let n = i ?? picked
        guard hits.indices.contains(n) else { return }
        let e = hits[n].entry
        model?.panels.over = nil
        if e.kind != "Time" {
            recent = Array(([e.id] + recent.filter { $0 != e.id }).prefix(24))
            Saved.set("paletteRecent", recent)
        }
        // After the palette has gone, so that what it does finds the window as it was.
        DispatchQueue.main.async { e.run() }
    }

    /// True when the key was used.
    func handle(_ e: NSEvent) -> Bool {
        // Input methods need the same keys while they compose.
        if (e.window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false { return false }
        switch Int(e.keyCode) {
        case 53: if query.isEmpty { model?.panels.over = nil } else { query = "" }
        case 36, 76: run()
        case 125: if !hits.isEmpty { picked = (picked + 1) % hits.count }
        case 126: if !hits.isEmpty { picked = (picked + hits.count - 1) % hits.count }
        case 121: picked = min(max(0, hits.count - 1), picked + 8)
        case 116: picked = max(0, picked - 8)
        case 48: return true
        default: return false
        }
        return true
    }
}

/// Fuzzy matching on plain bytes, quick enough to look at thousands of names for every letter typed.
enum Matcher {
    /// What is written somewhere, and which letters occur in it at all: that rules most of it out at once.
    struct Part {
        let bytes: [UInt8], letters: UInt64
        init(_ b: [UInt8]) { bytes = b; letters = Matcher.mask(b) }
        init(_ s: String) { self.init(s.isEmpty ? [] : Matcher.bytes(s)) }
    }
    struct Text {
        let title: Part
        /// Other names for it.
        let names: Part
        let more: Part
        /// The name of what it belongs to, and that of its menu, or of all things of its kind.
        let group: Part, menu: Part
        /// What its presets are called.
        let presets: Part
        /// Those of all but the group.
        let letters: UInt64
        init(_ t: String, _ m: String, names n: String = "", group g: String = "", menu u: String = "", presets p: String = "") {
            title = Part(t); names = Part(n); more = Part(m); group = Part(g); menu = Part(u); presets = Part(p)
            letters = title.letters | names.letters | more.letters | menu.letters | presets.letters
        }
        /// It is called just that, but for the “…” of a command.
        func isAll(_ q: [UInt8]) -> Bool { let t = title.bytes; return t.starts(with: q) && (t.count == q.count || t.count == q.count + 3 && t[q.count] == Matcher.sign) }
    }

    static func bytes(_ s: String) -> [UInt8] { Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8) }
    /// A word that was typed, and how else it may stand in a name: "transitions" finds a transition, "remapping" what is called "remap", "colour" a color.
    struct Word {
        let typed: String, all: Part, other: Part?
        // (The news are nothing new.)
        init(_ s: String) { typed = s; all = Part(Array(s.utf8)); other = SearchWords.other(s).flatMap { $0.count < 4 && Matcher.filler.contains($0) ? nil : Part(Array($0.utf8)) } }
    }
    static func words(_ q: String) -> [Word] {
        let all = bytes(q).split(separator: 32).map { String(decoding: $0, as: UTF8.self) }, some = all.filter { $0 != "and" }
        // ("Black & White" is meant by "black and white".)
        return (some.isEmpty ? all : some).map(Word.init)
    }
    static let filler: Set<String> = ["a", "an", "the", "my", "this", "it", "to", "of", "in", "on", "for", "with", "add", "apply", "put", "insert", "use", "make", "do", "set", "change", "adjust", "create", "new", "get", "go", "show", "open", "turn", "off", "toggle", "enable", "disable", "clip", "video", "audio", "sound"]

    private static func mask(_ b: [UInt8]) -> UInt64 { b.reduce(0) { $0 | bit($1) } }
    private static func bit(_ b: UInt8) -> UInt64 { b >= 97 && b <= 122 ? 1 << UInt64(b - 97) : (b >= 48 && b <= 57 ? 1 << UInt64(b - 48 + 26) : 0) }
    private static func isWord(_ b: UInt8) -> Bool { b >= 97 && b <= 122 || b >= 48 && b <= 57 || b > 127 && b != sign }
    /// What “…”, “–” and quotation marks begin with, and no letter does.
    private static let sign: UInt8 = 0xE2

    /// How well every word fits; nil when one doesn't.
    static func score(_ q: [Word], _ t: Text) -> Double? {
        var sum = 0.0
        for w in q {
            let typed = fit(w.all, t), other = w.other.flatMap { fit($0, t, loose: false) }.map { $0 - 6 }
            guard let s = typed.map({ max($0, other ?? 0) }) ?? other else { return nil }
            sum += s
        }
        return sum / Double(max(1, q.count)) - Double(t.title.bytes.count) * length
    }
    /// Of two that fit alike, the shorter name is the better guess: what each letter costs.
    static let length = 0.12

    /// The name counts most, and another name as much once it is typed in full: until then nobody would know why it is found.
    /// What is known besides counts less, but a whole word there says more than a few letters somewhere in a name.
    private static func fit(_ q: Part, _ t: Text, loose: Bool = true) -> Double? {
        guard q.letters & t.letters == q.letters else { return nil }
        var best = fit(q, t.title, loose: loose, isName: true)?.score
        // (What also belongs to a group called like that is the most typical: Film Grain is one of Retro & Film.)
        if let best, best > 60 { return best + (fit(q, t.group, loose: false) == nil ? 0 : 3) }
        // (The first of them is worth 109, like a name that begins with the word, and each further one 6 less. "Stagger" is as good a name for
        // all that is in the menu Stagger, in its order.)
        func called(_ f: (score: Double, whole: Bool)?) { if let f { best = max(best ?? 0, f.whole ? 2 * f.score - 109 : f.score * 0.45) } }
        called(fit(q, t.menu, loose: false))
        called(fit(q, t.names, loose: false))
        if let f = fit(q, t.more, loose: false) { best = max(best ?? 0, (f.score + (f.whole ? 18 : 0)) * 0.45) }
        return best ?? fit(q, t.presets, loose: false).map { $0.score * 0.3 }
    }

    /// The start of a word is best, then the first letters of several words, then a part of a word, then letters in the right order.
    /// Words further back count a little less, but the last one of a name is as good as the first: a Gaussian Blur is a blur.
    private static func fit(_ q: Part, _ t: Part, loose: Bool, isName: Bool = false) -> (score: Double, whole: Bool)? {
        guard q.letters & t.letters == q.letters else { return nil }
        let q = q.bytes, t = t.bytes
        guard !q.isEmpty, q.count <= t.count else { return nil }
        var best: Double?, word = 0
        for i in 0...(t.count - q.count) {
            let start = i == 0 || !isWord(t[i - 1])
            if start, isWord(t[i]) { word += 1 }
            guard t[i] == q[0], start || best == nil else { continue }
            var k = 1
            while k < q.count, t[i + k] == q[k] { k += 1 }
            guard k == q.count else { continue }
            if start {
                let end = t[(i + k)...].firstIndex { !isWord($0) } ?? t.count
                // (Several of them are the same thing.)
                let whole = end == i + k || end == i + k + 1 && t[i + k] == 115
                if isName, !t[end...].contains(where: isWord) { word = 1 }
                return (100 - Double(word) * 3 + (whole ? 12 : 0), whole)
            }
            best = 52
        }
        // (Of what is known besides the name only the starts of words count: "ease" isn't about creased paper.)
        guard loose else { return nil }
        return (best ?? letters(q, t)?.score).map { ($0, false) }
    }

    /// Letters in the right order, preferably at the starts of words: "gbl" finds Gaussian Blur.
    private static func letters(_ q: [UInt8], _ t: [UInt8]) -> (score: Double, at: [Int])? {
        var at: [Int] = [], i = 0, starts = 0, runs = 0
        for (n, c) in q.enumerated() {
            // The next word that begins with it, when the rest still fits behind; else the next place at all.
            var found: Int?
            if n > 0, i < t.count, t[i] == c { found = i; runs += 1 } else {
                var j = i, any: Int?
                while j < t.count { if t[j] == c { if any == nil { any = j }; if j == 0 || !isWord(t[j - 1]) { if fits(q, n + 1, t, j + 1) { found = j; starts += 1 }; break } }; j += 1 }
                found = found ?? any
            }
            guard let f = found else { return nil }
            at.append(f)
            i = f + 1
        }
        let good = Double(starts + runs) / Double(q.count)
        guard good > 0.6 || q.count < 3 && starts == q.count else { return nil }
        return (starts == q.count ? 78 : 22 * good, at)
    }
    private static func fits(_ q: [UInt8], _ from: Int, _ t: [UInt8], _ start: Int) -> Bool {
        var j = start
        for n in from..<max(from, q.count) { while j < t.count, t[j] != q[n] { j += 1 }; if j >= t.count { return false }; j += 1 }
        return true
    }

    /// The letters of a name that were matched, for lighting them up.
    static func marks(_ q: [Word], _ title: String) -> [Int] {
        var t = bytes(title), letter = Array(t.indices)
        if t.count != title.count {
            // Letters of several bytes, like “…”: the letter each byte belongs to.
            let parts = title.map { bytes(String($0)) }
            t = parts.flatMap { $0 }
            letter = parts.indices.flatMap { i in parts[i].map { _ in i } }
        }
        func place(_ p: Part) -> Range<Int>? {
            let w = p.bytes
            guard !w.isEmpty, w.count <= t.count else { return nil }
            let all = (0...(t.count - w.count)).filter { i in t[i..<(i + w.count)].elementsEqual(w) }
            return (all.first { $0 == 0 || !isWord(t[$0 - 1]) } ?? all.first).map { $0..<($0 + w.count) }
        }
        var out: Set<Int> = []
        for w in q { if let r = place(w.all) { out.formUnion(r) } else if let l = letters(w.all.bytes, t) { out.formUnion(l.at) } else if let r = w.other.flatMap(place) { out.formUnion(r) } }
        return Set(out.map { letter[$0] }).sorted()
    }
}

extension AppModel {
    /// Shows a composition: the main one, or one nested in it.
    func go(to comp: ID) {
        guard comp != compID else { return }
        if comp == project?.main { leave(to: 0) } else { leave(to: 0); enter(comp) }
    }
}

struct CommandPalette: View {
    @Bindable var palette: CommandList
    @FocusState private var typing: Bool
    init(model: AppModel) { palette = model.palette }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text3.ui)
                TextField("", text: $palette.query)
                    .textFieldStyle(.plain).font(Theme.font(16, 480).ui).foregroundStyle(Theme.text.ui).tint(Theme.accent.ui).focused($typing)
                    .prompt("Search commands, effects, clips and projects", Theme.font(16, 480), shows: palette.query.isEmpty)
            }
            .padding(.horizontal, 17).frame(height: 52)
            Line()
            if let note = CommandWords.missing(palette.query) {
                SearchNote(text: note, gap: 13).padding(.horizontal, 18).onAppear { if palette.hits.isEmpty { Aloud.say(note.typeset) } }
                if !palette.hits.isEmpty { Line() }
            } else if palette.hits.isEmpty {
                Text("Nothing is called “\(palette.query)”.").font(Theme.font(12.5, 460).ui).foregroundStyle(Theme.text2.ui).lineLimit(1).truncationMode(.middle).padding(.horizontal, 20)
                    .frame(maxWidth: .infinity).frame(height: 84)
                    .onAppear { Aloud.say("Nothing is called “\(palette.query)”.") }
            }
            if !palette.hits.isEmpty { PaletteList(palette: palette) }
        }
        .frame(width: 620)
        .panelShape(14)
        .onAppear { DispatchQueue.main.async { typing = true } }
        .transition(.scale(scale: 0.985, anchor: .top).combined(with: .opacity))
    }
}

/// What was found, drawn in one go: as views, ten rows with words in several weights took longer than a frame for every letter typed.
private struct PaletteList: View {
    let palette: CommandList
    var body: some View {
        Rows(palette: palette, round: palette.round, picked: palette.picked)
            // Half a row at the end says that there is more.
            .frame(height: min(CGFloat(palette.hits.count), 9.5) * Board.row + 2 * Board.edge)
            .onChange(of: palette.now?.id) { if let e = palette.now { Aloud.say(Board.spoken(e)) } }
    }

    private struct Rows: NSViewRepresentable {
        let palette: CommandList
        let round: Int, picked: Int
        func makeNSView(context: Context) -> Board { Board(palette) }
        func updateNSView(_ v: Board, context: Context) { v.show() }
    }

    final class Board: NSView {
        static let row: CGFloat = 36, edge: CGFloat = 6
        private static let fade: CGFloat = 26
        private let palette: CommandList
        /// What it shows, kept apart from the palette: a view that reads a model while it draws is drawn twice for every change on newer systems.
        private var hits: [CommandList.Hit] = [], round = -1, picked = -1
        /// How far it is scrolled down.
        private var offset: CGFloat = 0
        private var pressed: Int?
        private var titles: [Int: CTLine] = [:]
        /// The rows for VoiceOver, made when it asks. (It doesn't hold on to what it is given.)
        private var parts: [Part] = []

        init(_ p: CommandList) { palette = p; super.init(frame: .zero); clipsToBounds = true }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

        override var isFlipped: Bool { true }

        func show() {
            if palette.round != round { round = palette.round; hits = palette.hits; offset = 0; titles = [:]; pressed = nil }
            // What is picked shows with a bit of its neighbor, clear of where the list fades out.
            if palette.picked != picked {
                picked = palette.picked
                let y = Board.edge + CGFloat(picked) * Board.row
                if y - Board.fade < offset { offset = y - Board.fade } else if bounds.height > 0, y + Board.row + Board.fade > offset + bounds.height { offset = y + Board.row + Board.fade - bounds.height }
            }
            changed()
        }
        private func changed() { offset = Ink.snap(max(0, min(most, offset))); parts = []; needsDisplay = true }
        private var most: CGFloat { max(0, CGFloat(hits.count) * Board.row + 2 * Board.edge - bounds.height) }
        private func place(_ i: Int) -> CGRect { CGRect(x: Board.edge, y: Board.edge + CGFloat(i) * Board.row - offset, width: bounds.width - 2 * Board.edge, height: Board.row) }

        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); changed() }

        // MARK: Drawing

        override func draw(_ dirty: NSRect) {
            guard let c = NSGraphicsContext.current?.cgContext else { return }
            for i in hits.indices where place(i).intersects(bounds) { draw(hits[i], i, place(i), c) }
            if offset < most - 1 { NSGradient(starting: Theme.panel.faded(0), ending: Theme.panel)?.draw(in: CGRect(x: 0, y: bounds.height - Board.fade, width: bounds.width, height: Board.fade), angle: 90) }
        }

        private func draw(_ h: CommandList.Hit, _ i: Int, _ r: CGRect, _ c: CGContext) {
            let e = h.entry, on = i == picked, able = e.needs == nil, quiet = on ? Theme.text2 : Theme.text3
            let base = Ink.snap(r.midY + (Board.plain.ascender + Board.plain.descender) / 2)
            if on {
                (able ? Theme.wash : Theme.hover.faded(0.5)).setFill()
                NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            }
            Ink.draw(Ink.symbol(e.symbol, 12, able ? (on ? Theme.accent : Theme.text2) : Theme.text3, .medium), around: CGPoint(x: r.minX + 20, y: r.midY), in: c)
            // From the right: what is missing, or else the keys, or what kind of thing it is.
            var end = r.maxX - 10
            if able, !e.keys.isEmpty { end -= Keycaps.draw(e.keys, endingAt: CGPoint(x: end, y: r.midY), in: c) } else if let words = e.needs ?? (e.kind.isEmpty ? nil : e.kind) {
                let l = Ink.line(words, Board.small, quiet)
                end -= l.width
                Ink.draw(l, at: CGPoint(x: end, y: base), in: c)
            }
            if e.on { end -= 16; Ink.draw(Ink.symbol("checkmark", 9.5, Theme.accent, .bold), around: CGPoint(x: end + 3, y: r.midY), in: c) }
            // From the left: the name and where it lies.
            let start = r.minX + 40, room = end - 18 - start
            let title = titles[i] ?? short(Board.title(h), min(400, room), Board.plain, able ? Theme.text : Theme.text3)
            titles[i] = title
            write(title, CGPoint(x: start, y: base), c)
            let used = width(title) + 10
            guard !e.detail.isEmpty, room - used > 30 else { return }
            let detail = Ink.line(e.detail, Board.side, Theme.text3)
            write(detail.width <= room - used ? detail.text : short(detail.text, room - used, Board.side, Theme.text3), CGPoint(x: start + used, y: base), c)
        }

        private static let plain = Theme.font(13, 520), marked = Theme.font(13, 700), side = Theme.font(11.5, 450), small = Theme.font(11, 500)

        private func width(_ l: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)).rounded(.up) }
        private func write(_ l: CTLine, _ p: CGPoint, _ c: CGContext) {
            c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            c.textPosition = p
            CTLineDraw(l, c)
        }
        /// Too long a line gives way in the middle.
        private func short(_ l: CTLine, _ room: CGFloat, _ f: NSFont, _ color: NSColor) -> CTLine {
            width(l) <= room ? l : CTLineCreateTruncatedLine(l, Double(room), .middle, Ink.line("…", f, color).text) ?? l
        }

        /// The name, with the letters that were found lit up.
        private static func title(_ h: CommandList.Hit) -> CTLine {
            let letters = Array(h.entry.title), marks = Set(h.entry.needs == nil ? h.marks : [])
            let out = NSMutableAttributedString()
            var i = 0
            while i < letters.count {
                let lit = marks.contains(i)
                var j = i
                while j < letters.count, marks.contains(j) == lit { j += 1 }
                out.append(NSAttributedString(string: String(letters[i..<j]), attributes: [.font: lit ? marked : plain, .foregroundColor: lit ? Theme.accentBright : (h.entry.needs == nil ? Theme.text : Theme.text3)]))
                i = j
            }
            return CTLineCreateWithAttributedString(out)
        }

        // MARK: The pointer

        private func row(_ e: NSEvent) -> Int? {
            let p = convert(e.locationInWindow, from: nil), i = Int(((p.y + offset - Board.edge) / Board.row).rounded(.down))
            return bounds.contains(p) && hits.indices.contains(i) ? i : nil
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
        }
        // Only a pointer that moves picks: one that rests while the list changes under it doesn't. Nor does the list move away from it.
        override func mouseMoved(with e: NSEvent) { if let i = row(e), i != picked { picked = i; palette.picked = i } }
        override func mouseDown(with e: NSEvent) { pressed = row(e) }
        override func mouseUp(with e: NSEvent) { if let i = row(e), i == pressed { palette.run(i) }; pressed = nil }
        override func scrollWheel(with e: NSEvent) { offset -= e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12); changed() }

        // MARK: VoiceOver

        private final class Part: NSAccessibilityElement {
            var press: () -> Void = {}
            override func accessibilityPerformPress() -> Bool { press(); return true }
        }
        static func spoken(_ e: CommandList.Entry) -> String { [e.title, e.detail, e.kind == e.detail ? "" : e.kind, e.needs ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") }

        override func accessibilityChildren() -> [Any]? {
            if parts.isEmpty {
                parts = hits.indices.map { i in
                    let p = Part(), r = place(i)
                    p.setAccessibilityRole(.button)
                    p.setAccessibilityLabel(Board.spoken(hits[i].entry))
                    p.setAccessibilitySelected(i == picked)
                    p.setAccessibilityEnabled(hits[i].entry.needs == nil)
                    p.setAccessibilityParent(self)
                    // (Counted from the bottom, whatever the view does.)
                    p.setAccessibilityFrameInParentSpace(CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
                    p.press = { [weak palette] in palette?.run(i) }
                    return p
                }
            }
            return parts
        }
    }
}

/// A shortcut, drawn as the keys to press.
@MainActor enum Keycaps {
    static let font = Theme.font(10.5, 560)
    /// What the signs are called, by VoiceOver and by who types them.
    static let called = ["⌘": "command cmd", "⇧": "shift", "⌥": "option alt", "⌃": "control ctrl", "⌫": "delete backspace", "↩": "return enter", "⇥": "tab",
                         "esc": "escape esc", "←": "left arrow", "→": "right arrow", "↑": "up arrow", "↓": "down arrow"]
    static func spoken(_ k: String) -> String { called[k]?.components(separatedBy: " ").first ?? k }

    /// How wide the cap of a key is that takes `words` to write.
    static func width(_ words: CGFloat) -> CGFloat { max(19, (words + 11).rounded(.up)) }

    /// The key itself, without what stands on it.
    static func cap(_ r: CGRect) {
        Theme.void.faded(0.55).setFill()
        NSBezierPath(roundedRect: r.offsetBy(dx: 0, dy: 1), xRadius: 5, yRadius: 5).fill()
        Theme.raised.setFill()
        NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
        Theme.edge.setStroke()
        NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5).stroke()
    }

    /// Draws keys side by side up to a point, and says how much room they took.
    static func draw(_ keys: [String], endingAt p: CGPoint, in c: CGContext) -> CGFloat {
        var x = p.x
        for k in keys.reversed() {
            let l = Ink.line(k, font, Theme.text2), r = CGRect(x: x - width(l.width), y: (p.y - 9.5).rounded(), width: width(l.width), height: 19)
            cap(r)
            Ink.draw(l, at: CGPoint(x: Ink.snap(r.midX - l.width / 2), y: Ink.snap(r.midY + (font.ascender + font.descender) / 2)), in: c)
            x = r.minX - 3
        }
        return p.x - x - 3
    }

    /// The keys of a menu item, in the order the Mac writes them.
    static func of(_ i: NSMenuItem) -> [String] {
        guard !i.keyEquivalent.isEmpty else { return [] }
        let f = i.keyEquivalentModifierMask, capital = i.keyEquivalent.count == 1 && i.keyEquivalent != i.keyEquivalent.lowercased()
        var out: [String] = []
        if f.contains(.control) { out.append("⌃") }
        if f.contains(.option) { out.append("⌥") }
        if f.contains(.shift) || capital { out.append("⇧") }
        if f.contains(.command) { out.append("⌘") }
        return out + [name(i.keyEquivalent)]
    }

    private static func name(_ k: String) -> String {
        guard let u = k.unicodeScalars.first else { return k }
        switch Int(u.value) {
        case NSUpArrowFunctionKey: return "↑"
        case NSDownArrowFunctionKey: return "↓"
        case NSLeftArrowFunctionKey: return "←"
        case NSRightArrowFunctionKey: return "→"
        case NSHomeFunctionKey: return "Home"
        case NSEndFunctionKey: return "End"
        case NSBackspaceCharacter, NSDeleteCharacter: return "⌫"
        case NSCarriageReturnCharacter, NSEnterCharacter: return "↩"
        case NSTabCharacter: return "⇥"
        case 27: return "esc"
        case 32: return "Space"
        case NSF1FunctionKey...NSF1FunctionKey + 19: return "F\(Int(u.value) - NSF1FunctionKey + 1)"
        default: return k.uppercased()
        }
    }
}
