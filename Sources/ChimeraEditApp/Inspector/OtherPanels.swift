import AppKit
import EditCore
import SwiftUI

// What the panel shows when no clip is selected: a transition, a marker, or the composition.

/// The top of a panel: a symbol, a name, and what it belongs to.
private struct Top<Name: View>: View {
    let symbol: String
    let tint: NSColor
    let below: String
    @ViewBuilder let name: () -> Name

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).accessibilityHidden(true).font(.system(size: 12, weight: .medium)).foregroundStyle(tint.ui).frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7).fill(tint.faded(0.16).ui)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(tint.faded(0.4).ui))
                VStack(alignment: .leading, spacing: 1) {
                    name().frame(maxWidth: .infinity, alignment: .leading)
                    Text(below).font(Theme.font(11, 460).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).truncationMode(.middle).padding(.leading, 5)
                }
            }
            .padding(.leading, 9).padding(.trailing, Columns.edge).padding(.vertical, 9)
            Line()
        }
    }
}

private struct Words: View {
    let text: String
    var body: some View { Text(text).font(Theme.font(13, 600).ui).foregroundStyle(Theme.text.ui).lineLimit(1).padding(.leading, 5) }
}

/// A title inside a panel.
private struct SmallTitle: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Label10(text).padding(.leading, Columns.start).frame(height: 28) }
}

// MARK: - Transition

struct TransitionPanel: View {
    let desk: Desk
    let columns: Columns
    let ref: TransitionRef

    var body: some View {
        let m = desk.model
        let c = desk.comp
        if let k = c.clip(ref.clip), let t = ref.atStart ? k.transitionIn : k.transitionOut {
            let d = EffectRegistry.shared[t.type], before = ref.atStart ? Timeline.neighbor(k, after: false, in: c) : nil, sound = m.isCrossfade(ref)
            VStack(spacing: 0) {
                Top(symbol: "rectangle.righthalf.inset.filled.arrow.right", tint: Theme.accent, below: before.map { "\($0.title) → \(k.title)" } ?? (ref.atStart ? "Start of \(k.title)" : "End of \(k.title)")) { Words(text: sound ? "Crossfade" : d?.name ?? t.type) }
                LockNote(desk: desk, clip: k).padding(.horizontal, 9).padding(.top, 2)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if d == nil { Note(symbol: "questionmark.circle.fill", text: "This version doesn’t know this transition. It plays as a cut, and stays in the project.", tint: Theme.warn).padding(.horizontal, 10).padding(.bottom, 4) }
                        rows(k, t, d, cut: before != nil, sound: sound)
                        if let d, !d.params.isEmpty, !sound { settings(k, t, d) }
                        HStack(spacing: 6) {
                            if !m.cutsBeside(ref).isEmpty { TextButton("Use on All Cuts", height: 24) { m.useOnAllCuts(ref) }.help("The other cuts of this lane get the same transition, with these settings") }
                            TextButton("Remove", symbol: "trash", height: 24) { m.removeTransition(ref) }.help("Remove the transition (⌫)")
                        }
                        .padding(.leading, Columns.start).padding(.top, 14)
                    }
                    .padding(.top, 8).padding(.bottom, 24).background(QuietScroller()).disabled(desk.isLocked(k))
                }
            }
        }
    }

    private func edit(_ name: String, _ g: String? = nil, _ f: (inout EditCore.Transition) -> Void) { desk.model.editTransition(ref, name, gesture: g, f) }

    @ViewBuilder private func rows(_ k: Clip, _ t: EditCore.Transition, _ d: EffectDef?, cut: Bool, sound: Bool) -> some View {
        let m = desk.model
        if !sound {
            Row("Type", columns, help: d?.about ?? "") {
                HStack(spacing: 4) {
                    MenuField(d?.name ?? t.type, left: { m.player.tryOut(nil) }) { types(t) }
                    if let d, !d.presets.isEmpty { MenuButton("swatchpalette", "Presets", size: 20, glyph: 10.5, left: { m.player.tryOut(nil) }) { presets(t, d) } }
                }
            }
        }
        Row("Length", columns, help: "How long it takes, in seconds", changed: abs(t.duration - 0.5) > 1e-6, reset: { edit("Transition Length") { $0.duration = min(0.5, k.duration) } }) {
            let set = { (v: Double, done: Bool) in desk.move("transition length", done) { g in edit("Transition Length", g) { $0.duration = max(m.comp.frame, min(v, k.duration)) } } }
            HStack(spacing: Columns.gap) {
                SlideBar(t.duration, in: 0...3, origin: 0.5, lit: abs(t.duration - 0.5) > 1e-6) { v, done in set((v * 20).rounded() / 20, done) }.padding(.horizontal, -1)
                NumberField(t.duration, range: m.comp.frame...k.duration, step: 0.01, unit: "s", digits: 2, width: Columns.value, change: set)
            }
        }
        if cut {
            Row("Place", columns, help: "Around the cut, or all of it before or after") {
                Segments(Binding<EditCore.Transition.Align> { t.align } set: { v in edit("Transition Place") { $0.align = v } }, [(.end, "Before"), (.center, "Middle"), (.start, "After")], height: 22)
            }
        }
        // (Sounds take turns so that together they stay equally loud.)
        if !sound {
            Row("Ease", columns, help: "How it speeds up and slows down", changed: t.ease != "easyEase", reset: { edit("Transition Ease") { $0.ease = "easyEase" } }) {
                MenuField(Easing.named(t.ease)?.name ?? t.ease, left: { m.player.tryOut(nil) }) {
                    Easing.all.filter { $0.id != "hold" }.map { c in
                        var i = Menus.Item.act(c.name, on: Easing.named(t.ease)?.id == c.id) { edit("\(c.name) Transition") { $0.ease = c.id } }
                        i.over = { tryOut { $0.ease = c.id } }
                        return i
                    }
                }
            }
        }
    }

    @ViewBuilder private func settings(_ k: Clip, _ t: EditCore.Transition, _ d: EffectDef) -> some View {
        HStack { SmallTitle(d.name); Spacer(); if !t.params.isEmpty { IconButton("arrow.uturn.backward", "Reset its settings", size: 22, glyph: 10) { edit("Reset Transition") { $0.params = [:] } }.padding(.trailing, 7) } }.padding(.top, 6)
        ForEach(desk.settings(ref, k), id: \.id) { s in
            // They don't move: the transition itself does.
            let r = PropRef(k.id, s.id, ref.owner), p = k.stored(r)
            SettingBody(desk: desk, columns: columns, spec: s, r: Reading(ref: r, value: p?.value ?? s.def, mark: .fixed, changed: p != nil)).equatable()
        }
    }

    private func tryOut(_ f: @escaping (inout EditCore.Transition) -> Void) {
        let r = ref
        desk.model.player.tryOut { c in
            guard let i = c.index(r.clip) else { return }
            if r.atStart { if var t = c.clips[i].transitionIn { f(&t); c.clips[i].transitionIn = t } } else if var t = c.clips[i].transitionOut { f(&t); c.clips[i].transitionOut = t }
        }
    }

    /// All transitions, filed as in the library.
    private func types(_ t: EditCore.Transition) -> [Menus.Item] {
        Catalog.shelves(.transitions).map { shelf in
            let list = shelf.cards.compactMap(\.item.def)
            return .more(shelf.title, on: list.contains { $0.id == t.type }, image: Menus.symbol(shelf.symbol), list.map { d in
                var i = Menus.Item.act(d.name, on: d.id == t.type) { edit("\(d.name) Transition") { $0.type = d.id; $0.params = [:] } }
                i.over = { tryOut { $0.type = d.id; $0.params = [:] } }
                return i
            })
        } + [.line, .act("Show All in the Library") { desk.model.browse(.transitions) }]
    }
    private func presets(_ t: EditCore.Transition, _ d: EffectDef) -> [Menus.Item] {
        let now = t.params.mapValues(\.value)
        func item(_ n: String, _ v: [String: Value]) -> Menus.Item {
            let props = v.mapValues { Prop($0) }
            var i = Menus.Item.act(n, on: v == now) { edit("\(n) Preset") { $0.params = props } }
            i.over = { tryOut { $0.params = props } }
            return i
        }
        return [item("Default", [:]), .line] + d.presets.map { item($0.name, $0.values) }
    }
}

extension TransitionRef { var owner: PropRef.Owner { atStart ? .transitionIn : .transitionOut } }

extension Desk {
    /// The settings a transition shows.
    func settings(_ t: TransitionRef, _ k: Clip) -> [ParamSpec] {
        let d = (t.atStart ? k.transitionIn : k.transitionOut).flatMap { EffectRegistry.shared[$0.type] }
        return d?.params.filter { holds($0.condition, t.owner, k) } ?? []
    }
}

// MARK: - Marker

struct MarkerPanel: View {
    let desk: Desk
    let columns: Columns
    let id: ID

    var body: some View {
        let m = desk.model, c = desk.comp
        if let k = c.markers.first(where: { $0.id == id }) {
            let list = c.markers, at = list.firstIndex { $0.id == id } ?? 0, usual = RulerView.color(Marker(id: "", t: 0, kind: k.kind)), now = RulerView.color(k)
            VStack(alignment: .leading, spacing: 0) {
                Top(symbol: k.kind.symbol, tint: now, below: "Marker \(at + 1) of \(list.count)") {
                    NameField(k.name, prompt: "Name this marker") { n in m.editMarker(id, "Rename Marker") { $0.name = n } }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Row("Kind", columns, help: "Clips snap to every kind. Beats drive “beat()” in expressions, chapters are written into exported videos") {
                        MenuField(k.kind.name, symbol: k.kind.symbol) { Marker.Kind.allCases.map { x in .act(x.name, on: x == k.kind, image: Menus.symbol(x.symbol)) { m.editMarker(id, "Marker Kind") { $0.kind = x } } } }
                    }
                    Row("Time", columns, help: "Minutes, seconds, frames") {
                        NumberField(k.t, range: 0...86400, step: c.frame, width: Times.width(k.t), words: Times.words(c.rate)) { v, done in desk.move("marker", done) { g in m.editMarker(id, "Move Marker", gesture: g) { $0.t = c.snapToFrame(v) } } }
                    }
                    Row("Color", columns) {
                        HStack(spacing: 5) {
                            Spacer(minLength: 0)
                            ForEach([String?.none] + Palette.names.filter { Theme.color(named: $0) != usual }, id: \.self) { n in
                                let color = Theme.color(named: n) ?? usual
                                Button { m.editMarker(id, "Marker Color") { $0.color = n } } label: {
                                    Circle().fill(color.ui).frame(width: 12, height: 12).padding(2.5).overlay(Circle().strokeBorder(Theme.text.ui, lineWidth: color == now ? 1.5 : 0)).contentShape(Rectangle())
                                }
                                .ownButton().help(n.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "The usual color")
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        IconButton("chevron.left", "Previous marker", size: 26, glyph: 11) { step(-1, list, at) }.disabled(at == 0)
                        WideButton(title: "Go to It", symbol: "arrow.right.to.line") { m.player.seek(k.t); m.timeline.reveal(k.t) }
                        IconButton("chevron.right", "Next marker", size: 26, glyph: 11) { step(1, list, at) }.disabled(at == list.count - 1)
                        IconButton("trash", "Delete it (⌫)", size: 26, glyph: 11) { m.deleteSelection() }
                    }
                    .padding(.horizontal, Columns.edge).padding(.top, 12)
                }
                .padding(.top, 8)
            }
        }
    }

    private func step(_ by: Int, _ list: [Marker], _ at: Int) {
        guard list.indices.contains(at + by) else { return }
        let n = list[at + by]
        desk.model.select(marker: n.id)
        desk.model.player.seek(n.t)
        desk.model.timeline.reveal(n.t)
    }
}

extension Marker.Kind {
    var name: String { self == .todo ? "To Do" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var symbol: String {
        switch self {
        case .marker: return "bookmark.fill"
        case .beat: return "metronome"
        case .chapter: return "list.bullet"
        case .todo: return "checklist"
        }
    }
}

// MARK: - Composition

/// Nothing is selected: the frame, the rate, and what the project holds.
struct CompPanel: View {
    let desk: Desk
    let columns: Columns
    /// Keeps what is in the frame in proportion when the frame changes.
    @State private var keeps = Saved.bool("keepProportions", true)

    struct Format: Identifiable { let id: String; let w: Double; let h: Double; let help: String }
    static let formats = [Format(id: "16:9", w: 16, h: 9, help: "Wide: for television, computers and video sites"), Format(id: "9:16", w: 9, h: 16, help: "Tall: for phones, stories and short videos"), Format(id: "1:1", w: 1, h: 1, help: "Square: for posts and album covers"), Format(id: "4:5", w: 4, h: 5, help: "For posts that fill more of a phone"),
                          Format(id: "21:9", w: 64, h: 27, help: "Very wide: for films and music videos")]
    static let rates = [23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60, 120.0]

    var body: some View {
        let m = desk.model, c = desk.comp, main = m.trail.isEmpty
        VStack(spacing: 0) {
            Top(symbol: "rectangle.on.rectangle.angled", tint: Theme.accent, below: "\(c.width) × \(c.height), \(c.rate.name) fps") {
                NameField(main ? (desk.project?.name ?? "") : c.name, prompt: "Untitled") { n in
                    if main { m.edit("Rename Project") { $0.name = n.isEmpty ? $0.name : n } } else { m.editComp("Rename Nested Clip") { $0.name = n } }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SmallTitle("Format")
                    Later(desk: desk, height: 53, rows: 3) {
                        HStack(spacing: 6) { ForEach(CompPanel.formats) { f in FormatTile(format: f, on: fits(f, c)) { use(f, c) } } }.padding(.horizontal, Columns.edge).padding(.bottom, 7)
                    }
                    Later(desk: desk, height: 72, rows: 3) { Pile(width: columns.width) { size(c) } }
                    PartEnd(open: true)
                    SmallTitle("Picture")
                    Later(desk: desk, height: 48, rows: 2) { Pile(width: columns.width) { picture(c) } }
                    PartEnd(open: true)
                    SmallTitle("Timeline")
                    Later(desk: desk, height: 96, rows: 4) { Pile(width: columns.width) { timeline(c) } }
                    PartEnd(open: true)
                    SmallTitle("In This Project")
                    Later(desk: desk, height: 0, rows: 3) { holds() }
                }
                .padding(.bottom, 24).background(QuietScroller())
            }
        }
    }

    private func fits(_ f: Format, _ c: Comp) -> Bool { abs(Double(c.width) / Double(max(1, c.height)) - f.w / f.h) < 0.02 }

    /// The same number of lines on the short side, in another shape.
    private func use(_ f: Format, _ c: Comp) {
        let short = Double(min(c.width, c.height)), k = short / min(f.w, f.h)
        func even(_ v: Double) -> Int { Int((v / 2).rounded()) * 2 }
        desk.model.resize(even(f.w * k), even(f.h * k), scaleContents: keeps)
    }

    @ViewBuilder private func size(_ c: Comp) -> some View {
        let m = desk.model
        Row("Size", columns, help: "Pixels: width and height") {
            HStack(spacing: 6) {
                SizeField(value: c.width, mark: "W") { m.resize($0, c.height, scaleContents: keeps) }
                SizeField(value: c.height, mark: "H") { m.resize(c.width, $0, scaleContents: keeps) }
            }
        }
        Row("Quality", columns, help: "How many lines the short side has, in the same shape") {
            let short = min(c.width, c.height), known = [720: "720p", 1080: "1080p", 1440: "1440p", 2160: "4K"]
            MenuField(known[short] ?? "\(short) Lines") {
                known.sorted { $0.key < $1.key }.map { n, name in
                    .act(name, on: n == short) {
                        let k = Double(n) / Double(max(1, short))
                        m.resize(Int((Double(c.width) * k / 2).rounded()) * 2, Int((Double(c.height) * k / 2).rounded()) * 2, scaleContents: true)
                    }
                }
            }
        }
        Row("Keep Layout", columns, help: "Text and pictures keep their size relative to the frame when it changes") { Switch(keeps) { keeps = $0; Saved.set("keepProportions", $0) } }
    }

    @ViewBuilder private func picture(_ c: Comp) -> some View {
        let m = desk.model
        Row("Background", columns, help: "What shows where no clip is. A nested clip is always clear there, and clear is black in the finished video", changed: c.background != .black, reset: { m.editComp("Background") { $0.background = .black } }) {
            ColorWell(color: c.background, id: "background \(c.id)", clear: true) { v, done in desk.move("background", done) { g in m.editComp("Background", gesture: g) { $0.background = v } } }
        }
        Row("Shutter", columns, help: "How long the shutter is open, for clips with motion blur. 180° looks like film", changed: c.shutter != 180, reset: { m.editComp("Shutter Angle") { $0.shutter = 180 } }) {
            let set = { (v: Double, done: Bool) in desk.move("shutter", done) { g in m.editComp("Shutter Angle", gesture: g) { $0.shutter = v } } }
            HStack(spacing: Columns.gap) {
                SlideBar(c.shutter, in: 0...720, origin: 180, lit: c.shutter != 180) { v, done in set(v.rounded(), done) }.padding(.horizontal, -1)
                NumberField(c.shutter, range: 0...720, step: 1, unit: "°", digits: 0, width: Columns.value, change: set)
            }
        }
    }

    @ViewBuilder private func timeline(_ c: Comp) -> some View {
        let m = desk.model
        Row("Frame Rate", columns, help: "Frames in every second") {
            MenuField("\(c.rate.name) fps") {
                CompPanel.rates.map { r in .act("\(FrameRate(r).name) fps", on: FrameRate(r) == c.rate) { m.resize(c.width, c.height, fps: r) } }
            }
        }
        Row("Magnetic Lane", columns, help: "The main lane closes its gaps by itself, and clips above it follow (⌥N)", changed: !c.magnetic, small: Switch.width, reset: { m.editComp("Magnetic Lane") { $0.magnetic = true; Timeline.pack(&$0) } }) {
            Switch(c.magnetic) { on in m.editComp("Magnetic Lane") { $0.magnetic = on; Timeline.pack(&$0) } }
        }
        Row("Fixed Length", columns, help: "Ends at a set time instead of with the last clip", changed: c.fixedDuration != nil, reset: { m.editComp("Length") { $0.fixedDuration = nil } }) {
            Switch(c.fixedDuration != nil) { on in m.editComp("Fixed Length") { $0.fixedDuration = on ? max($0.frame, $0.duration) : nil } }
        }
        Row("Length", columns, help: c.fixedDuration == nil ? "Where the last clip ends" : "Minutes, seconds, frames") {
            NumberField(c.duration, range: c.frame...86400, step: c.frame, width: Times.width(c.duration), words: Times.words(c.rate)) { v, done in desk.move("fixed", done) { g in m.editComp("Length", gesture: g) { $0.fixedDuration = $0.snapToFrame(v) } } }.disabled(c.fixedDuration == nil)
        }
    }

    @ViewBuilder private func holds() -> some View {
        if let p = desk.project {
            let clips = p.comps.flatMap(\.clips), n = { (k: MediaKind) in p.media.filter { $0.kind == k }.count }
            let facts: [(String, Int, String)] = [("film", n(.video), "video"), ("photo", n(.image), "picture"), ("waveform", n(.audio), "sound"), ("rectangle.stack", clips.count, "clip"), ("wand.and.stars", clips.reduce(0) { $0 + $1.effects.count }, "effect"),
                                                  ("square.stack.3d.up", p.comps.count - 1, "nested clip")]
            VStack(alignment: .leading, spacing: 0) {
                ForEach(facts.filter { $0.1 > 0 }, id: \.0) { f in
                    HStack(spacing: 8) {
                        Image(systemName: f.0).accessibilityHidden(true).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text3.ui).frame(width: 16)
                        Text("\(f.1) \(f.2)\(f.1 == 1 ? "" : "s")").font(Theme.font(11, 480).ui).foregroundStyle(Theme.text2.ui)
                    }
                    .frame(height: 22)
                }
                if clips.isEmpty, p.media.isEmpty { Text("Nothing yet. Drop videos, pictures or music on the timeline.").font(Theme.font(11, 460).ui).foregroundStyle(Theme.text3.ui).fixedSize(horizontal: false, vertical: true).padding(.leading, 3) }
            }
            .padding(.leading, Columns.start - 3).padding(.trailing, Columns.edge)
        }
    }
}

/// A shape of frame, drawn.
private struct FormatTile: View {
    let format: CompPanel.Format
    let on: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        let k = 17 / max(format.w, format.h)
        Button(action: action) {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2).strokeBorder((on ? Theme.accentBright : (over ? Theme.text : Theme.text2)).ui, lineWidth: 1.3).frame(width: format.w * k + 2, height: format.h * k + 2).frame(height: 20)
                Text(format.id).font(Theme.digits(10, .medium).ui).foregroundStyle((on ? Theme.accentBright : Theme.text2).ui)
            }
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 7).fill((on ? Theme.accentDeep.faded(0.35) : (over ? Theme.hover.faded(0.6) : Theme.well)).ui)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder((on ? Theme.accent.faded(0.6) : Theme.edgeSoft).ui))
            .contentShape(Rectangle())
        }
        .ownButton().onHover { over = $0 }.help(format.help).accessibilityLabel(format.id).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A side of the frame. It is only changed when a number is finished: every change lays the whole project out anew.
private struct SizeField: View {
    let value: Int
    let mark: String
    let change: (Int) -> Void
    var body: some View { NumberField(Double(value), range: 16...8192, step: 2, unit: "px", digits: 0, integer: true, width: nil, mark: mark) { v, done in if done { change(Int(v / 2) * 2) } } }
}
