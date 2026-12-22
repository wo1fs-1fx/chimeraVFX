import SwiftUI
import VFXCore
import VFXRender

/// Below the grid: what the selected card does, its presets, and the way to use it.
struct DetailStrip: View {
    let state: LibraryState
    let card: Card
    /// The tools in a look, and what they are set to, by its card: what shows when nobody wrote a word about it. ChimeraFX needs a moment to say so.
    @State private var told: (card: Card, tools: String, detail: String)?

    var body: some View {
        let files = several, name = files.isEmpty ? card.name : "\(files.count) Files", about = about(files)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text(name).font(Theme.font(13, 650).ui).foregroundStyle(Theme.text.ui).lineLimit(1).truncationMode(.middle).help(name)
                if !card.isFile {
                    let on = state.isFavorite(card.item)
                    IconButton(on ? "star.fill" : "star", on ? "Remove from favorites" : "Add to favorites", size: 22, glyph: 11, tint: on ? Theme.warn : Theme.text3) { state.favor(card.item) }
                }
                Spacer(minLength: 8)
                if card.item.isHeard {
                    TextButton(state.model.player.playing ? "Stop" : "Listen", height: 23) { state.listen() }.onHover { glance(state.preset(card), $0) }.padding(.trailing, 5)
                        .help("Plays your clip. While the pointer is here, or on a card or preset, it has the effect.")
                }
                if !card.isFile { TextButton(card.item.verb, style: .accent, height: 23) { state.use(card) }.help("\(card.item.verb) (Return, or double-click the card)") }
                if files.isEmpty, let m = state.file(card.item), case let n = state.uses(m.id), n > 0 {
                    TextButton(n == 1 ? "Used Once" : "Used \(n) Times", height: 21) { state.model.showUse(of: m.id) }.help(n == 1 ? "Go to where it is on the timeline" : "Go to where it is on the timeline. Click again for the next place.")
                }
            }
            .frame(height: 24)
            HStack(spacing: 8) {
                Text(about).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui).lineSpacing(1.5).lineLimit(card.isFile ? 1...1 : 2...3).help(told?.card == card ? told?.detail ?? about : about)
                if let f = film, state.model.parts[f.id] != nil { Spacer(minLength: 0); LinkButton("Use All of It", size: 11) { state.model.parts[f.id] = nil }.fixedSize().help("Takes the marks away (X)") }
            }
            // (As high with the button as without: nothing jumps while an end of the strip is pulled.)
            .frame(height: film == nil ? nil : 16)
            .padding(.top, 4)
            if let f = film { FileStrip(state: state, file: f).id(f.id).padding(.top, 8) }
            Waiting(state: state, item: state.item(card))
            extras(files).frame(height: 22).padding(.top, 7)
        }
        .padding(.top, 9).padding(.bottom, 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The grid gives way, never the words.
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.panel.ui)
        .task(id: card) {
            guard case .look(let id) = card.item, let l = LookStore.shared.find(id) else { return }
            let all = await Task.detached { ChimeraFX.describe(l) }.value
            told = (card, all.replacingOccurrences(of: " \\([^)]*\\)", with: "", options: .regularExpression).replacingOccurrences(of: ", ", with: " · "), all)
        }
    }

    private func about(_ files: [MediaItem]) -> String {
        if case .look = card.item, card.about.isEmpty { return told?.card == card ? told?.tools ?? "" : " \n " }
        if !files.isEmpty { return MediaWords.about(files) }
        guard let m = state.file(card.item) else { return card.about }
        if state.missing.contains(m.id) { return "This file isn't where it was: \((m.path as NSString).abbreviatingWithTildeInPath)" }
        guard state.model.parts[m.id] != nil, case let p = state.model.part(of: m) else { return card.about }
        return "\(MediaWords.exact(p.upperBound - p.lowerBound)) marked, from \(MediaWords.exact(p.lowerBound)) to \(MediaWords.exact(p.upperBound))"
    }

    /// The one file that is selected, when it has a length.
    private var film: MediaItem? { state.picked.count == 1 ? state.file(card.item).flatMap { $0.duration > 0 && !state.missing.contains($0.id) ? $0 : nil } : nil }

    /// The selected files, when there is more than one.
    private var several: [MediaItem] {
        guard card.isFile, state.picked.count > 1 else { return [] }
        let ids = Set(state.pickedFiles), list = state.model.gist.media.filter { ids.contains($0.id) }
        return list.count > 1 ? list : []
    }

    @ViewBuilder private func extras(_ files: [MediaItem]) -> some View {
        switch card.item {
        case .media where !files.isEmpty: ways
        case .media(let id):
            if let word = state.model.searching[id] {
                HStack(spacing: 7) { ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14); Text(word + "…").font(Theme.font(11, 520).ui).foregroundStyle(Theme.text2.ui) }
            } else if state.missing.contains(id) { TextButton("Locate…", style: .accent, height: 22) { state.takeKeys(); state.model.locate(id) } } else { ways }
        case .motion(let id): if let m = PresetRegistry.shared.motion(id) { pace(m) }
        case .title(let id): if let t = PresetRegistry.shared.title(id) { note("\(t.fields.count == 1 ? "One line" : "\(t.fields.count) lines") to type: \(t.fields.map(\.name).joined(separator: ", ")) · \(Calc.text(t.duration)) s") }
        case .stack(let id): if let s = PresetRegistry.shared.stack(id) { note(s.effects.compactMap { EffectRegistry.shared[$0.type]?.name }.joined(separator: " · ")) }
        case .look(let id): if let l = LookStore.shared.find(id) { TextButton(LookStore.shared.canDelete(id) ? "Edit in ChimeraFX Studio" : "Edit a Copy in ChimeraFX Studio", height: 22) { state.openStudio(l) } }
        case .effect, .transition, .generator: if !card.item.presets.isEmpty { presets }
        case .element: Color.clear
        }
    }

    /// The ways to put files on the timeline, with their keys where there is room for them.
    private var ways: some View { ViewThatFits(in: .horizontal) { ways(keys: true); ways(keys: false) } }
    private func ways(keys: Bool) -> some View {
        HStack(spacing: keys ? 5 : 4) {
            KeyButton("Append", "E", "Puts it at the end of the timeline, like a double-click", keys, main: true) { state.place(.append) }
            KeyButton("Insert", "W", "Puts it in at the playhead. What comes after moves on.", keys) { state.place(.insert) }
            KeyButton("Connect", "Q", "Lays it over the picture at the playhead, or a sound under it", keys) { state.place(.free) }
            KeyButton("Overwrite", "D", "Puts it in at the playhead, in place of what is there", keys) { state.place(.overwrite) }
        }
    }

    private func note(_ s: String) -> some View { Text(s).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).truncationMode(.tail).help(s) }

    /// Clicking a preset shows it and puts it on the clip; pointing at it tries it.
    private var presets: some View {
        let picked = state.preset(card)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                Chip("Default", on: picked == nil) { state.use(card, preset: nil) }.onHover { glance(nil, $0) }
                ForEach(card.item.presets) { p in Chip(p.name, on: picked == p.id) { state.use(card, preset: p) }.onHover { glance(p.id, $0) } }
            }
            .padding(.horizontal, 12)
        }
        .padding(.horizontal, -12)
    }

    private func glance(_ p: String?, _ over: Bool) {
        let g = LibraryState.Glance(card: card.id, preset: p)
        if over { state.glance = g } else if state.glance == g { state.glance = nil }
    }

    private func pace(_ m: MotionPreset) -> some View {
        let p = state.pace(m)
        return HStack(spacing: 6) {
            if m.timed {
                Text(m.whole ? "Pace" : "Takes").font(Theme.font(11, 480).ui).foregroundStyle(Theme.text2.ui)
                NumberField(p.duration, range: 0.05...30, step: 0.01, unit: "s", digits: 2, width: 60) { v, _ in state.paces[m.id] = .init(duration: v, amount: p.amount) }.padding(.trailing, 6)
            }
            Text("Strength").font(Theme.font(11, 480).ui).foregroundStyle(Theme.text2.ui)
            NumberField(p.amount * 100, range: 0...400, step: 1, unit: "%", digits: 0, width: 60) { v, _ in state.paces[m.id] = .init(duration: p.duration, amount: v / 100) }
            if state.paces[m.id] != nil { IconButton("arrow.counterclockwise", "Back to the defaults", size: 21, glyph: 10) { state.paces[m.id] = nil } }
        }
    }
}

/// An effect that follows beats or sound does nothing without any, and looks broken. This says so before it's used, and marks the beats where
/// there is music.
private struct Waiting: View {
    let state: LibraryState
    let item: LibraryItem

    var body: some View {
        let lacks = state.lacks(item)
        if !lacks.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: lacks.contains(.beats) ? "metronome" : "waveform").accessibilityHidden(true).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.warn.ui)
                Text(EffectNeed.tell(lacks)).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui).lineSpacing(1.5).frame(maxWidth: .infinity, alignment: .leading)
                if lacks.contains(.beats), let song = state.model.music {
                    if state.model.searching[song] == nil { TextButton("Find Beats", height: 21) { state.takeKeys(); state.model.findBeats(selected: false) }.help("Listens to the music on the timeline and marks its beats") } else { ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 40, height: 21) }
                }
            }
            .padding(.top, 7)
        }
    }
}

/// A small button that shows its key.
private struct KeyButton: View {
    let title: String, key: String, help: String
    let keyed: Bool
    /// What most people want.
    let main: Bool
    let action: () -> Void
    @State private var over = false
    init(_ t: String, _ k: String, _ h: String, _ keyed: Bool, main: Bool = false, action: @escaping () -> Void) { title = t; key = k; help = h; self.keyed = keyed; self.main = main; self.action = action }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(Theme.font(keyed ? 11 : 10.5, main ? 620 : 540).ui).foregroundStyle((main ? Theme.accentInk : (over ? Theme.text : Theme.text2)).ui)
                if keyed { Text(key).font(Theme.font(9.5, 640).ui).foregroundStyle((main ? Theme.accentInk.faded(0.65) : (over ? Theme.accentBright : Theme.text3)).ui) }
            }
            .fixedSize()
            .padding(.horizontal, keyed ? 6 : 3).frame(maxWidth: .infinity).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6).fill((main ? (over ? Theme.accentBright : Theme.accent) : (over ? Theme.hover : Theme.raised)).ui))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder((main ? .clear : (over ? Theme.edgeHover : Theme.edge)).ui, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help("\(help) (\(key))").accessibilityLabel(title)
    }
}
