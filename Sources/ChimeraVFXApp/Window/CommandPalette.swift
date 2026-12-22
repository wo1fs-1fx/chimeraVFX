import AppKit
import Observation
import SwiftUI
import VFXCore
import VFXRender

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
        /// The system's own, like Close Window or Hide Others: hardly what somebody means here.
        var system = false
        let run: @MainActor () -> Void
    }
    struct Hit: Identifiable { let entry: Entry; let marks: [Int]; var id: String { entry.id } }

    @ObservationIgnored weak var model: AppModel?
    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var hits: [Hit] = []
    var picked = 0

    @ObservationIgnored private var entries: [Entry] = []
    @ObservationIgnored private var texts: [Matcher.Text] = []
    /// The library doesn't change while the app runs, or only by a look or an effect now and then.
    @ObservationIgnored private var library: (count: Int, entries: [Entry], texts: [Matcher.Text]) = (-1, [], [])
    @ObservationIgnored private var recent = Saved.list("paletteRecent")

    /// Reads what there is to find. Called when the palette opens.
    func open() {
        let own = commands() + clips() + projects()
        let lib = things()
        entries = own + lib.entries
        texts = own.map { Matcher.Text($0.title, $0.detail) } + lib.texts
        query = ""
        search()
    }

    // MARK: What there is

    /// Every menu command. (Effects, titles and the like come from the library, with their kind.)
    private func commands() -> [Entry] {
        var out: [Entry] = []
        let none = model?.selection.isEmpty ?? true
        // By the item, or else by its menu.
        let missing = ["Clip": none ? "Select a clip first" : "Not possible with this clip", "Animate": none ? "Select a clip or keyframes first" : "Select keyframes first",
                       "Edit": none ? "Select a clip first" : "Not possible with this clip", "Undo": "Nothing to undo", "Redo": "Nothing to redo", "Paste Effects": "Copy a clip first", "Paste Effects and Motion": "Copy a clip first",
                       "Open Nested Clip": "Select a nested clip first", "Leave Nested Clip": "This isn’t a nested clip", "Recent Exports": "Nothing was exported yet"]
        let skip: Set<String> = ["Effects", "Title", "Generator", "Transition", "Services", "Bring In", "Send Out"]
        let groups = Set(MotionPreset.Group.allCases.map(\.name))
        func walk(_ m: NSMenu, _ path: [String]) {
            for i in m.items where !i.isSeparatorItem && !i.isHidden && !i.isAlternate {
                if let s = i.submenu { if !skip.contains(s.title), !(path == ["Animate"] && groups.contains(s.title)) { walk(s, path + [s.title]) }; continue }
                guard let a = i.action else { continue }
                var title = i.title, on = false, needs: String?
                if let mine = i as? ActionItem {
                    title = mine.words
                    on = mine.isOn
                    if !mine.ready { needs = missing[i.title] ?? missing[path[0]] ?? "Not possible right now" }
                } else if NSApp.target(forAction: a, to: i.target, from: i) == nil { continue }
                guard title != "Command Palette…" else { continue }
                let item = i
                out.append(Entry(id: "menu:" + (path + [i.title]).joined(separator: "/"), title: title, detail: path.joined(separator: " ▸ "), kind: "", symbol: CommandList.symbols[path[0]] ?? "command", keys: Keycaps.of(i), on: on, needs: needs, system: !(i is ActionItem)) { [weak self] in
                    if let needs { self?.model?.say(needs + ".") } else if let mine = item as? ActionItem { mine.fire() } else { NSApp.sendAction(a, to: item.target, from: item) }
                })
            }
        }
        for top in NSApp.mainMenu?.items ?? [] { if let s = top.submenu, !skip.contains(s.title) { walk(s, [s.title]) } }
        return out + tools()
    }

    /// The tools of the timeline and of the viewer have keys and buttons, but no menu.
    private func tools() -> [Entry] {
        guard let m = model, m.project != nil else { return [] }
        func tool(_ name: String, _ place: String, _ key: String, _ symbol: String, _ on: Bool, _ run: @escaping (AppModel) -> Void) -> Entry {
            Entry(id: "tool:\(name)", title: "\(name) Tool", detail: place, kind: "", symbol: symbol, keys: key.isEmpty ? [] : [key], on: on) { [weak m] in if let m { run(m) } }
        }
        let line: [(TimelineState.Tool, String, String)] = [(.select, "Select", "V"), (.blade, "Blade", "B"), (.slip, "Slip", "Y"), (.hand, "Pan", "H"), (.zoom, "Zoom", "Z")]
        let picture: [(ViewerState.Tool, String, String, String)] = [(.rectangle, "Rectangle", "Q", "rectangle"), (.ellipse, "Ellipse", "", "circle"), (.pen, "Pen", "W", "scribble.variable"), (.text, "Text", "", "character.cursor.ibeam"), (.crop, "Crop", "C", "crop")]
        return line.map { t, name, key in tool(name, "Timeline", key, t.symbol, m.timeline.tool == t && (t != .select || m.viewer.tool == .select)) { $0.timeline.tool = t; if t == .select { $0.viewer.tool = .select } } }
            + picture.map { t, name, key, symbol in tool(name, "On the Picture", key, symbol, m.viewer.tool == t) { $0.viewer.tool = t; $0.timeline.tool = .select } }
    }
    private static let symbols = ["chimeraVFX": "gearshape", "File": "doc", "Edit": "pencil", "Clip": "film", "Animate": "diamond", "Insert": "plus", "Mark": "bookmark", "View": "eye", "Window": "macwindow", "Help": "questionmark.circle"]

    private func things() -> (entries: [Entry], texts: [Matcher.Text]) {
        guard let m = model, m.project != nil else { return ([], []) }
        let r = PresetRegistry.shared, looks = LookStore.shared.all, effects = EffectRegistry.shared.all, count = effects.count + r.motions.count + r.titles.count + r.stacks.count + looks.count
        if library.count == count { return (library.entries, library.texts) }
        var out: [(Entry, [String])] = []
        func add(_ item: LibraryItem, _ id: String, _ title: String, _ detail: String, _ kind: String, _ symbol: String, _ tags: [String] = []) { out.append((Entry(id: "\(kind):\(id)", title: title, detail: detail, kind: kind, symbol: symbol) { [weak m] in m?.use(item) }, tags)) }
        for d in effects {
            switch d.kind {
            case .filter, .audio: add(.effect(d.id, preset: nil), d.id, d.name, d.category.name, "Effect", d.category.symbol, d.tags)
            case .transition: add(.transition(d.id, preset: nil), d.id, d.name, "", "Transition", d.category.symbol, d.tags)
            case .generator: add(.generator(d.id, preset: nil), d.id, d.name, "", "Generator", d.category.symbol, d.tags)
            }
        }
        for x in r.titles { add(.title(x.id), x.id, x.name, x.group.name, "Title", "textformat", x.tags) }
        // ("Blur In" needn't say that it is one of the ways in.)
        for x in r.motions { add(.motion(x.id), x.id, x.name, x.name.hasSuffix(" " + x.group.name) ? "" : x.group.name, "Motion", PanelState.Library.motion.symbol, x.tags) }
        for x in r.stacks { add(.stack(x.id), x.id, x.name, "Several effects", "Stack", "square.stack.3d.down.right", x.tags) }
        for x in looks { add(.look(x.id), x.id, x.name, x.category, "Look", "camera.filters") }
        library = (count, out.map(\.0), out.map { Matcher.Text($0.0.title, ([$0.0.kind, $0.0.detail] + $0.1).joined(separator: " ")) })
        return (library.entries, library.texts)
    }

    private func clips() -> [Entry] {
        guard let m = model, let p = m.project else { return [] }
        var out: [Entry] = []
        for c in p.comps {
            let here = c.id == m.compID
            for k in c.clips {
                out.append(Entry(id: "clip:\(c.id)/\(k.id)", title: k.name, detail: here ? TimeText.clock(k.start) : "\(TimeText.clock(k.start)) in “\(c.name)”", kind: "Clip", symbol: Theme.symbol(k.kind)) { [weak m] in
                    guard let m else { return }
                    m.go(to: c.id)
                    m.select(k.id)
                    m.player.seek(m.comp.clip(k.id)?.start ?? k.start)
                    m.timeline.reveal(m.player.time)
                })
            }
            for x in c.markers where !x.name.isEmpty {
                out.append(Entry(id: "marker:\(c.id)/\(x.id)", title: x.name, detail: TimeText.clock(x.t), kind: "Marker", symbol: "bookmark.fill") { [weak m] in m?.go(to: c.id); m?.player.seek(x.t); m?.timeline.reveal(x.t) })
            }
            if !here, c.id != p.main || !m.trail.isEmpty { out.append(Entry(id: "comp:\(c.id)", title: c.name, detail: "\(c.clips.count) clips", kind: "Composition", symbol: Theme.symbol(.comp)) { [weak m] in m?.go(to: c.id) }) }
        }
        return out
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
        var found: [(score: Double, i: Int)] = []
        let words = Matcher.words(q), chosen = !(model?.selection.isEmpty ?? true), used = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        for i in texts.indices {
            guard var s = Matcher.score(words, texts[i]) else { continue }
            // Used before: a little ahead of its neighbors.
            if let n = used[entries[i].id] { s += 14 - Double(n) * 0.5 }
            let e = entries[i]
            if e.kind.isEmpty { s += e.system ? 0 : 3 }
            // What can't be done now comes after what can, unless that only fits by a word on the side.
            if e.needs != nil { s -= 40 }
            // With something selected, what changes it is likelier than what adds something new.
            if (chosen ? ["Effect", "Stack", "Motion", "Look"] : ["Title", "Generator"]).contains(e.kind) { s += 4 }
            found.append((s, i))
        }
        found.sort { $0.score > $1.score || ($0.score == $1.score && entries[$0.i].title.count < entries[$1.i].title.count) }
        hits = moments(q).map { Hit(entry: $0, marks: []) } + found.prefix(60).map { Hit(entry: entries[$0.i], marks: Matcher.marks(words, entries[$0.i].title)) }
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
        let usual = ["Edit/Undo", "Clip/Split at Playhead", "File/Import Media…", "Insert/Text", "Animate/Easy Ease", "Animate/Curve Editor", "Mark/Add Marker", "File/Export…", "File/New Project", "File/New Project from Files…", "chimeraVFX/Settings…", "Help/Keyboard Shortcuts"].map { "menu:" + $0 }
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
    struct Text {
        let title: [UInt8]
        let more: [UInt8]
        /// Which letters occur at all: rules most names out at once.
        let letters: UInt64
        init(_ t: String, _ m: String) { title = Matcher.bytes(t); more = Matcher.bytes(m); letters = Matcher.mask(title) | Matcher.mask(more) }
    }

    static func bytes(_ s: String) -> [UInt8] { Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8) }
    static func words(_ q: String) -> [[UInt8]] { bytes(q).split(separator: 32).map(Array.init) }

    private static func mask(_ b: [UInt8]) -> UInt64 { b.reduce(0) { $0 | bit($1) } }
    private static func bit(_ b: UInt8) -> UInt64 { b >= 97 && b <= 122 ? 1 << UInt64(b - 97) : (b >= 48 && b <= 57 ? 1 << UInt64(b - 48 + 26) : 0) }
    private static func isWord(_ b: UInt8) -> Bool { b >= 97 && b <= 122 || b >= 48 && b <= 57 || b > 127 }

    /// How well every word fits; nil when one doesn't. Names count more than what is known besides.
    static func score(_ q: [[UInt8]], _ t: Text) -> Double? {
        var sum = 0.0
        for w in q {
            let need = mask(w)
            guard need & t.letters == need else { return nil }
            if let s = fit(w, t.title) { sum += s } else if let s = fit(w, t.more, loose: false) { sum += s * 0.45 } else { return nil }
        }
        // Of two that fit alike, the shorter name is the better guess.
        return sum / Double(max(1, q.count)) - Double(t.title.count) * 0.12
    }

    /// The start of a word is best, then the first letters of several words, then a part of a word, then letters in the right order.
    private static func fit(_ q: [UInt8], _ t: [UInt8], loose: Bool = true) -> Double? {
        guard !q.isEmpty, q.count <= t.count else { return nil }
        var best: Double?, word = 0
        for i in 0...(t.count - q.count) {
            let start = i == 0 || !isWord(t[i - 1])
            if start, isWord(t[i]) { word += 1 }
            guard t[i] == q[0], start || best == nil else { continue }
            var k = 1
            while k < q.count, t[i + k] == q[k] { k += 1 }
            guard k == q.count else { continue }
            let whole = i + k == t.count || !isWord(t[i + k])
            if start { return 100 - Double(word) * 3 + (whole ? 12 : 0) }
            best = 52
        }
        // (Of what is known besides the name only the starts of words count: "ease" isn't about creased paper.)
        guard loose else { return nil }
        return best ?? letters(q, t)?.score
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
    static func marks(_ q: [[UInt8]], _ title: String) -> [Int] {
        var t = bytes(title), letter = Array(t.indices)
        if t.count != title.count {
            // Letters of several bytes, like “…”: the letter each byte belongs to.
            let parts = title.map { bytes(String($0)) }
            t = parts.flatMap { $0 }
            letter = parts.indices.flatMap { i in parts[i].map { _ in i } }
        }
        var out: Set<Int> = []
        for w in q where w.count <= t.count {
            let places = (0...(t.count - w.count)).filter { i in t[i..<(i + w.count)].elementsEqual(w) }
            if let i = places.first(where: { $0 == 0 || !isWord(t[$0 - 1]) }) ?? places.first { out.formUnion(i..<(i + w.count)) } else if let l = letters(w, t) { out.formUnion(l.at) }
        }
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
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text3.ui)
                TextField("", text: $palette.query, prompt: Text("Search commands, effects, clips and projects").foregroundStyle(Theme.text3.ui))
                    .textFieldStyle(.plain).font(Theme.font(16, 480).ui).foregroundStyle(Theme.text.ui).tint(Theme.accent.ui).focused($typing)
            }
            .padding(.horizontal, 17).frame(height: 52)
            Line()
            if palette.hits.isEmpty {
                Text("Nothing is called “\(palette.query)”.").font(Theme.font(12.5, 460).ui).foregroundStyle(Theme.text2.ui).lineLimit(1).truncationMode(.middle).padding(.horizontal, 20)
                    .frame(maxWidth: .infinity).frame(height: 84)
            } else { list }
        }
        .frame(width: 620)
        .panelShape(14)
        .onAppear { DispatchQueue.main.async { typing = true } }
        .transition(.scale(scale: 0.985, anchor: .top).combined(with: .opacity))
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                // (Rows are known by their place, so another letter only changes what is written in them.)
                LazyVStack(spacing: 0) {
                    ForEach(palette.hits.indices, id: \.self) { i in
                        if i < palette.hits.count { PaletteRow(hit: palette.hits[i], picked: i == palette.picked) { palette.run(i) } over: { palette.picked = i } }
                    }
                }
                .padding(.horizontal, 6)
            }
            .contentMargins(.vertical, 6, for: .scrollContent).scrollIndicators(.never)
            .mask(VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(palette.hits.count > 9 ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 26) })
            .frame(height: min(CGFloat(palette.hits.count), 9.5) * 36 + 12)
            .onChange(of: palette.picked) { scroll.scrollTo(palette.picked) }
            .onChange(of: palette.now?.id) { if let e = palette.now { Aloud.say([e.title, e.kind, e.needs].compactMap { $0 }.joined(separator: ", ")) } }
            .onChange(of: palette.query) { scroll.scrollTo(0, anchor: .top) }
        }
    }
}

private struct PaletteRow: View {
    let hit: CommandList.Hit
    let picked: Bool
    let run: () -> Void
    let over: () -> Void

    var body: some View {
        let e = hit.entry
        HStack(spacing: 10) {
            Image(systemName: e.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle((e.needs != nil ? Theme.text3 : (picked ? Theme.accent : Theme.text2)).ui).frame(width: 20)
            title.frame(maxWidth: 400, alignment: .leading).fixedSize(horizontal: e.title.count < 44, vertical: false)
            if !e.detail.isEmpty { Text(e.detail).font(Theme.font(11.5, 450).ui).foregroundStyle(Theme.text3.ui) }
            Spacer(minLength: 8)
            if e.on { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.accent.ui) }
            if let n = e.needs { Text(n).font(Theme.font(11, 500).ui).foregroundStyle((picked ? Theme.text2 : Theme.text3).ui).fixedSize() } else if !e.keys.isEmpty { Keycaps(e.keys) } else if !e.kind.isEmpty { Text(e.kind).font(Theme.font(11, 500).ui).foregroundStyle((picked ? Theme.text2 : Theme.text3).ui).fixedSize() }
        }
        .lineLimit(1).truncationMode(.middle).padding(.horizontal, 10).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8).fill((picked ? (e.needs == nil ? Theme.wash : Theme.hover.faded(0.5)) : .clear).ui))
        .contentShape(Rectangle())
        // Only a pointer that moves picks: one that rests while the list changes under it doesn't.
        .onContinuousHover { p in if case .active = p, NSApp.currentEvent?.type == .mouseMoved, !picked { over() } }
        .onTapGesture(perform: run)
        .accessibilityElement(children: .combine).accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    private var title: Text {
        let marks = Set(hit.marks), letters = Array(hit.entry.title)
        guard hit.entry.needs == nil else { return Text(hit.entry.title).font(Theme.font(13, 520).ui).foregroundStyle(Theme.text3.ui) }
        guard !marks.isEmpty else { return Text(hit.entry.title).font(Theme.font(13, 520).ui).foregroundStyle(Theme.text.ui) }
        // Runs of matched and other letters.
        var t = Text(""), i = 0
        while i < letters.count {
            var j = i
            while j < letters.count, marks.contains(j) == marks.contains(i) { j += 1 }
            t = t + Text(String(letters[i..<j])).font(Theme.font(13, marks.contains(i) ? 700 : 520).ui).foregroundStyle((marks.contains(i) ? Theme.accentBright : Theme.text).ui)
            i = j
        }
        return t
    }
}

/// A shortcut, drawn as the keys to press.
struct Keycaps: View {
    let keys: [String]
    init(_ keys: [String]) { self.keys = keys }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys.indices, id: \.self) { i in
                Text(keys[i]).font(Theme.font(10.5, 560).ui).foregroundStyle(Theme.text2.ui).fixedSize()
                    .padding(.horizontal, keys[i].count > 1 ? 6 : 0).frame(minWidth: 19).frame(height: 19)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.raised.ui).shadow(color: .black.opacity(0.35), radius: 0, y: 1))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.edge.ui, lineWidth: 1))
            }
        }
        .accessibilityElement().accessibilityLabel(keys.joined(separator: " "))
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
