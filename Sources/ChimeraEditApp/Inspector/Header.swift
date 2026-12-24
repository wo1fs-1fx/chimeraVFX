import AppKit
import EditCore
import SwiftUI

/// What is selected: its kind, its name, when it plays, and its switches. It gets the clips and the composition without what doesn't show here:
/// while a setting is dragged, nothing in it is drawn again.
struct Header: View, Equatable {
    let desk: Desk
    let columns: Columns
    let clip: Clip
    let others: [Clip]
    let comp: Comp
    let locked: Bool

    nonisolated static func == (a: Header, b: Header) -> Bool { a.clip == b.clip && a.others == b.others && a.comp == b.comp && a.locked == b.locked && a.columns == b.columns }

    var body: some View {
        let all = [clip] + others, m = desk.model
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                KindTile(desk: desk, clip: clip, many: !others.isEmpty)
                if others.isEmpty {
                    NameField(clip.name, prompt: Theme.word(clip.kind)) { n in m.editClip(clip.id, "Rename Clip") { $0.name = n } }.disabled(locked)
                } else {
                    Text(desk.title?.preset.name ?? "\(all.count) Clips").font(Theme.font(13, 600).ui).foregroundStyle(Theme.text.ui).padding(.leading, 5).frame(maxWidth: .infinity, alignment: .leading).help(all.map(\.name).prefix(12).joined(separator: "\n"))
                }
                HStack(spacing: 0) {
                    // (For a sound that would be the same as muting it.)
                    if all.contains(where: { $0.kind != .audio || !$0.enabled }) { flag(\.enabled, all, "eye", "eye.slash", ("Switch Off", "Switch On"), "Switch it off: not shown and not heard (⇧⌘E)", "Switched off. Click to switch it on (⇧⌘E)", rest: true) }
                    if all.contains(where: { desk.hasSound($0) || $0.muted }) { flag(\.muted, all, "speaker.wave.2", "speaker.slash", ("Mute", "Unmute"), "Mute (⇧⌘M)", "Muted. Click to hear it (⇧⌘M)", rest: false) }
                    flag(\.solo, all, "headphones", "headphones", ("Solo", "End Solo"), "Solo: only this one plays (⌥S)", "Only solo clips play. Click to end it (⌥S)", rest: false)
                    flag(\.locked, all, "lock.open", "lock.fill", ("Lock", "Unlock"), "Lock it, so nothing changes it by accident (⌥⌘L)", "Locked. Click to unlock it (⌥⌘L)", rest: false)
                }
            }
            .frame(height: 28)
            HStack(spacing: 6) { times(all); Spacer(minLength: 0); Outside(desk: desk, clip: clip) }.frame(height: 24).padding(.leading, 1)
            if !others.isEmpty { stagger(all) }
            LockNote(desk: desk, clip: clip)
            if let p = m.problems[clip.id] { Note(symbol: "exclamationmark.triangle.fill", text: p, tint: Theme.warn) }
        }
        .padding(.leading, 9).padding(.trailing, 7).padding(.vertical, 8)
        .frame(width: columns.width)
    }

    /// `rest` is how a flag usually is. It is lit when one of the clips has it the other way; a click then puts all of them back.
    private func flag(_ path: WritableKeyPath<Clip, Bool>, _ all: [Clip], _ usual: String, _ other: String, _ names: (String, String), _ help: String, _ helpOther: String, rest: Bool) -> some View {
        let lit = all.contains { $0[keyPath: path] != rest }
        return IconButton(lit ? other : usual, lit ? helpOther : help, on: lit, size: 22, glyph: 11, tint: Theme.text3) {
            desk.model.set(path, lit ? rest : !rest, lit ? names.1 : names.0)
        }
    }

    @ViewBuilder private func times(_ all: [Clip]) -> some View {
        let c = comp, words = Times.words(c.rate), first = all.map(\.start).min() ?? clip.start
        let fixed = all.allSatisfy { $0.lane == 0 && c.magnetic }, title = desk.title != nil, length = title ? (all.map(\.end).max() ?? clip.end) - first : clip.duration
        let mixed = !title && all.contains { abs($0.duration - clip.duration) > c.frame / 2 }
        Text("Start").font(Theme.font(11, 480).ui).foregroundStyle(Theme.text2.ui)
        NumberField(first, range: 0...86400, step: c.frame, width: Times.width(c.duration), words: words, place: "start") { v, done in desk.move("start", done) { desk.model.setStart(v, gesture: $0) } }
            .disabled(fixed || locked).environment(\.controlName, "Start").help(fixed ? "Clips on the magnetic lane sit end to end: their start follows from the clips before them" : "When it starts: minutes, seconds, frames. “+10f” moves it by ten frames")
        Text("Length").font(Theme.font(11, 480).ui).foregroundStyle(Theme.text2.ui).padding(.leading, 6)
        NumberField(length, range: c.frame...86400, step: c.frame, width: Times.width(length), mixed: mixed, words: words, place: "length") { v, done in desk.move("length", done) { title ? desk.model.setTitleLength(v, gesture: $0) : desk.model.setLength(v, gesture: $0) } }
            .disabled(locked).environment(\.controlName, "Length").help("How long it plays: minutes, seconds, frames")
    }

    /// Several clips can start one after another.
    @ViewBuilder private func stagger(_ all: [Clip]) -> some View {
        let turns = AppModel.turns(all, in: comp).map(\.at)
        if turns.count > 1 {
            HStack(spacing: 6) {
                Text("Stagger").font(Theme.font(11, 480).ui).foregroundStyle(Theme.text2.ui)
                StaggerField(desk: desk, starts: turns, comp: comp)
                Spacer(minLength: 0)
            }
            .frame(height: 24).padding(.leading, 1)
        }
    }
}

/// How much later each one starts than the one before, and a button that puts each on a beat.
struct StaggerField: View {
    let desk: Desk
    let starts: [Double]
    let comp: Comp
    /// The keyframes as they were when a drag began.
    @State private var from: Set<KeyRef>?

    var body: some View {
        let gap = AppModel.gap(starts, comp.frame), rate = comp.rate
        HStack(spacing: 4) {
            NumberField(gap ?? 0, range: -60...60, step: 0.005, width: 62, mixed: gap == nil, words: .init(show: { Calc.text($0, digits: 2) + " s" }, read: { Times.read($0, now: $1, rate) })) { v, done in
                let keys = from ?? desk.model.keys
                from = done ? nil : keys
                desk.move("stagger", done) { desk.model.stagger(by: (v * 100).rounded() / 100, from: keys, gesture: $0) }
            }
            .environment(\.controlName, "Stagger").help("Each starts this much later than the one before, from the lowest lane up. Below zero from the top down. “3f” is three frames")
            IconButton("metronome", "Start each on a beat of its own", size: 22, glyph: 10.5, tint: Theme.text3) { desk.model.staggerOnBeats() }
        }
    }
}

/// Says why nothing can be changed, with the button that ends it.
struct LockNote: View {
    let desk: Desk
    let clip: Clip
    var body: some View {
        let m = desk.model
        if clip.locked {
            Note(symbol: "lock.fill", text: "Locked, so nothing here changes.", action: "Unlock") {
                if m.selection.contains(clip.id) { m.set(\.locked, false, "Unlock") } else { m.editClip(clip.id, "Unlock") { $0.locked = false } }
            }
        } else if desk.comp.lane(clip.lane).locked {
            Note(symbol: "lock.fill", text: "Its lane is locked.", action: "Unlock Lane") { m.editComp("Unlock Lane") { c in var l = c.lane(clip.lane); l.locked = false; c.lanes[clip.lane] = l } }
        }
    }
}

/// A line that tells something about the clip, with a button when something can be done about it.
struct Note: View {
    let symbol: String
    let text: String
    var tint = Theme.text2
    var action = ""
    var run: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(tint.ui)
            Text(text.typeset).font(Theme.font(11, 480).ui).foregroundStyle((tint == Theme.text2 ? Theme.text2 : Theme.text).ui).lineLimit(5).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 4)
            if !action.isEmpty { Button(action, action: run).ownButton().font(Theme.font(11, 600).ui).foregroundStyle(Theme.accentBright.ui).fixedSize() }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(tint.faded(0.1).ui))
        .padding(.top, 6)
    }
}

/// Goes to the clip while the playhead is somewhere else: what is set then, is set at the clip's nearer end.
private struct Outside: View {
    let desk: Desk
    let clip: Clip
    var body: some View {
        let t = desk.shows ? desk.model.player.calm : clip.start, before = t < clip.start - 1e-6
        if before || t > clip.end - 1e-6 {
            IconButton(before ? "arrow.right.to.line" : "arrow.left.to.line", "The playhead is outside this clip. Click to go to it", size: 22, glyph: 10.5, tint: Theme.text3) {
                desk.model.player.seek(before ? clip.start : max(clip.start, clip.end - desk.model.comp.frame))
            }
        }
    }
}

/// The kind of clip as a symbol in its color. Click it to give the clip another color.
struct KindTile: View {
    let desk: Desk
    let clip: Clip
    var many = false
    @Environment(\.hostWindow) private var window
    @State private var over = false

    var body: some View {
        let t = Theme.tint(clip)
        GeometryReader { g in
            Button { Menus.open(colors, under: g.frame(in: .global), of: window.window) } label: {
                Image(systemName: many ? "square.on.square" : Theme.symbol(clip.kind)).font(.system(size: 12, weight: .medium)).foregroundStyle(t.ink.ui)
                    .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7).fill(t.bar.ui)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(t.edge.faded(over ? 1 : 0.45).ui))
            }
            .ownButton().onHover { over = $0 }.accessibilityLabel("Clip color")
        }
        .frame(width: 26, height: 26).help(about)
    }

    private var about: String {
        var s = Theme.word(clip.kind)
        if let i = desk.model.project?.item(clip.media) {
            s += ": \(i.name)"
            if i.width > 0 { s += "\n\(i.width) × \(i.height)" }
            if i.fps > 0 { s += ", \(FrameRate(i.fps).name) fps" }
            if let c = i.codec, !c.isEmpty { s += ", \(c)" }
        }
        return s + "\nClick for another color"
    }
    private var colors: [Menus.Item] {
        let now = clip.color, m = desk.model
        return [.act("The Kind’s Color", on: now == nil) { m.editClips("Clip Color") { $0.color = nil } }, .line]
            + Palette.names.map { n in .act(n.prefix(1).uppercased() + n.dropFirst(), on: now == n, image: Menus.dot(Theme.color(named: n) ?? .gray)) { m.editClips("Clip Color") { $0.color = n } } }
    }
}

/// A name. Click it to change it.
struct NameField: View {
    let name: String
    var prompt = ""
    var size: CGFloat = 13
    var weight = 600.0
    /// False while a click is for something else, such as selecting what has the name.
    var ready = true
    let change: (String) -> Void
    @State private var typing = false
    @State private var text = ""
    @State private var over = false
    /// Whose name it is when typing begins.
    @State private var began: ((String) -> Void)?
    @Environment(\.isEnabled) private var enabled

    init(_ name: String, prompt: String = "", size: CGFloat = 13, weight: Double = 600, ready: Bool = true, change: @escaping (String) -> Void) { self.name = name; self.prompt = prompt; self.size = size; self.weight = weight; self.ready = ready; self.change = change }

    var body: some View {
        let can = enabled && ready
        ZStack(alignment: .leading) {
            if typing {
                TypeLine(text: $text, font: Theme.font(size, weight), align: .left) { how in
                    typing = false
                    let n = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if how != .escape, n != name { began?(n) }
                    began = nil
                }
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 3)
            } else {
                Text(Theme.spaced(name.isEmpty ? prompt : name, Theme.font(size, weight))).font(Theme.font(size, weight).ui).foregroundStyle((name.isEmpty ? Theme.text3 : Theme.text).ui).lineLimit(1).truncationMode(.middle).padding(.horizontal, 5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: size + 10)
        .background(RoundedRectangle(cornerRadius: 5).fill((typing ? Theme.well : (over && can ? Theme.hover.faded(0.5) : .clear)).ui))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder((typing ? Theme.accent : .clear).ui, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .onTapGesture { if !typing { text = name; began = change; typing = true } }
        .help(name.isEmpty ? "Click to name it" : name)
        .allowsHitTesting(can)
    }
}
