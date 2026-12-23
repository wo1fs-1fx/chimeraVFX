import AppKit
import SwiftUI
import VFXCore
import VFXRender

// The effects of a clip, each on a card of its own. A card is made of lines like the rest of the panel, so the piece of card behind each of them is drawn by itself.

/// A piece of a card, behind one line.
struct CardPiece: View {
    enum Place { case top, middle, bottom, whole }
    let place: Place
    /// The one that is worked on.
    var on = false

    var body: some View {
        ZStack {
            Piece(place: place, edge: false).fill(Theme.raised.faded(0.62).ui)
            Piece(place: place, edge: true).stroke((on ? Theme.accent.faded(0.6) : Theme.edge).ui, lineWidth: 1)
        }
        .padding(.horizontal, Columns.card).contentShape(Rectangle())
    }

    private struct Piece: Shape {
        let place: Place
        /// Only the outer edge, without lines between the pieces.
        let edge: Bool
        func path(in r: CGRect) -> Path {
            let b = edge ? r.insetBy(dx: 0.5, dy: 0) : r, k: CGFloat = 7
            let up = edge ? r.minY + 0.5 : r.minY, down = edge ? r.maxY - 0.5 : r.maxY
            return Path { p in
                switch place {
                case .whole: p.addRoundedRect(in: CGRect(x: b.minX, y: up, width: b.width, height: down - up), cornerSize: CGSize(width: k, height: k))
                case .middle:
                    if edge { p.move(to: CGPoint(x: b.minX, y: r.minY)); p.addLine(to: CGPoint(x: b.minX, y: r.maxY)); p.move(to: CGPoint(x: b.maxX, y: r.minY)); p.addLine(to: CGPoint(x: b.maxX, y: r.maxY)) } else { p.addRect(b) }
                case .top:
                    p.move(to: CGPoint(x: b.minX, y: r.maxY)); p.addLine(to: CGPoint(x: b.minX, y: up + k))
                    p.addArc(tangent1End: CGPoint(x: b.minX, y: up), tangent2End: CGPoint(x: b.minX + k, y: up), radius: k)
                    p.addLine(to: CGPoint(x: b.maxX - k, y: up)); p.addArc(tangent1End: CGPoint(x: b.maxX, y: up), tangent2End: CGPoint(x: b.maxX, y: up + k), radius: k)
                    p.addLine(to: CGPoint(x: b.maxX, y: r.maxY))
                case .bottom:
                    p.move(to: CGPoint(x: b.minX, y: r.minY)); p.addLine(to: CGPoint(x: b.minX, y: down - k))
                    p.addArc(tangent1End: CGPoint(x: b.minX, y: down), tangent2End: CGPoint(x: b.minX + k, y: down), radius: k)
                    p.addLine(to: CGPoint(x: b.maxX - k, y: down)); p.addArc(tangent1End: CGPoint(x: b.maxX, y: down), tangent2End: CGPoint(x: b.maxX, y: down - k), radius: k)
                    p.addLine(to: CGPoint(x: b.maxX, y: r.minY))
                }
            }
        }
    }
}

/// A small tick box.
struct Tick: View {
    let on: Bool
    var help = ""
    let change: (Bool) -> Void
    @State private var over = false
    @Environment(\.controlName) private var name
    var body: some View {
        Button { change(!on) } label: {
            RoundedRectangle(cornerRadius: 4).fill((on ? Theme.accentDeep : Theme.well).ui)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder((on ? Theme.accent.faded(over ? 1 : 0.6) : (over ? Theme.edgeHover : Theme.edge)).ui))
                .overlay { if on { Image(systemName: "checkmark").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(Theme.accentBright.ui) } }
                .frame(width: 13, height: 13).frame(width: 19, height: 22).contentShape(Rectangle())
        }
        .ownButton().onHover { over = $0 }.help(help)
        .accessibilityAddTraits(.isToggle).accessibilityLabel(name.isEmpty ? help : name).accessibilityValue(on ? "On" : "Off")
    }
}

/// A button that does something only while it is held.
struct CompareButton: View {
    let symbol: String
    let help: String
    let hold: (Bool) -> Void
    /// Goes back by itself, also when the press is broken off (another app comes to the front).
    @GestureState private var down = false
    @State private var over = false
    /// Who can't hold it switches it.
    @State private var kept = false
    var body: some View {
        Image(systemName: symbol).font(.system(size: 10.5, weight: .medium)).foregroundStyle((down ? Theme.accentBright : (over ? Theme.text : Theme.text3)).ui)
            .frame(width: 20, height: 20).background(RoundedRectangle(cornerRadius: 6).fill((down ? Theme.wash : (over ? Theme.hover.faded(0.7) : .clear)).ui)).contentShape(Rectangle())
            .onHover { over = $0 }
            .gesture(DragGesture(minimumDistance: 0).updating($down) { _, d, _ in d = true })
            .onChange(of: down) { hold(down) }
            .onDisappear { if down || kept { hold(false) } }
            .help(help).accessibilityElement().accessibilityLabel(help).accessibilityAddTraits(.isToggle).accessibilityValue(kept ? "On" : "Off").accessibilityAction { kept.toggle(); hold(kept) }
    }
}

/// The top of an effect's card.
struct EffectHead: View {
    let desk: Desk
    let columns: Columns
    let id: ID
    var body: some View {
        if let k = desk.clip, let i = k.effects.firstIndex(where: { $0.id == id }) {
            let e = k.effects[i], limit = e.mask.map { m in k.mask(m).map { "Only inside the mask “\($0.name)”. Click to select it" } ?? "Its mask is gone" }
            let all = desk.others.count + 1, own = all - desk.others.filter { $0.twin(of: e) == nil }.count
            HeadBody(desk: desk, columns: columns, effect: e, name: k.called(e), place: i, limit: limit, share: own < all && desk.title == nil ? "\(own) of \(all) clips" : "", open: !desk.folded.contains(id)).equatable()
        }
    }
}

/// It can be dragged to another place among the effects. A value that changes in another card leaves it alone.
struct HeadBody: View, Equatable {
    let desk: Desk
    let columns: Columns
    let effect: Effect
    let name: String
    let place: Int
    /// What is said about the mask it is limited to.
    let limit: String?
    /// How many of the selected clips have it, when not all do.
    let share: String
    let open: Bool
    @State private var over = false
    /// Goes back by itself when the press ends, whatever ended it.
    @GestureState private var held = false
    private var id: ID { effect.id }

    nonisolated static func == (a: HeadBody, b: HeadBody) -> Bool { a.effect == b.effect && a.name == b.name && a.place == b.place && a.limit == b.limit && a.share == b.share && a.open == b.open && a.columns == b.columns }

    var body: some View {
        let d = EffectRegistry.shared[effect.type]
        line(effect, d)
            .accessibilityElement(children: .contain).accessibilityLabel(name)
            .frame(width: columns.width, height: 30)
            .background { CardPiece(place: open ? .top : .whole, on: desk.model.effect == id) }
            .contentShape(Rectangle())
            .onHover { over = $0 }
            .overlay(alignment: .top) { if desk.landing == .effect(place) { DropLine().offset(y: -3.5) } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PanelRoot.space)) } action: { desk.heads[id] = $0 }
            .onDisappear { desk.heads[id] = nil }
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(PanelRoot.space)).updating($held) { _, h, _ in h = true }.onChanged { drag($0.location) }.onEnded { _ in drop() })
            .onChange(of: held) { if held { lift() } else { letGo() } }
            .simultaneousGesture(TapGesture().onEnded { desk.pick(effect: id) })
            .contextMenu { MenuItems { desk.menu(effect: id) } }
            .padding(.bottom, open ? 0 : 5)
    }

    private func line(_ e: Effect, _ d: EffectDef?) -> some View {
        HStack(spacing: 0) {
            Button {
                let all = Held.keys.contains(.option), ids = all ? Set((desk.clip?.effects ?? []).map(\.id)) : [id]
                withAnimation(Desk.glide) { if open { desk.folded.formUnion(ids) } else { desk.folded.subtract(ids) } }
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle((over ? Theme.text2 : Theme.text3).ui).rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: 17, height: 24).contentShape(Rectangle())
            }
            .ownButton().padding(.leading, 7).help("\(open ? "Fold" : "Open"). ⌥-click for all effects").accessibilityLabel("\(open ? "Fold" : "Open") \(name)")
            Tick(on: e.enabled, help: e.enabled ? "Switch it off" : "Switch it on") { on in desk.model.editEffects(id, on ? "Switch On Effect" : "Switch Off Effect") { $0.enabled = on } }
                .environment(\.controlName, name)
            if desk.naming == id {
                NameLine(name, Theme.font(12, 600), prompt: d?.name ?? e.type) { desk.name(e, $0) }.padding(.horizontal, 3).frame(maxWidth: .infinity, alignment: .leading).frame(height: 21)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.well.ui)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.accent.ui, lineWidth: 1))
                    .padding(.leading, 2).onDisappear { desk.name(e, nil) }
            } else {
                Text(name).font(Theme.font(12, 600).ui).foregroundStyle((d == nil ? Theme.warn : (e.enabled ? Theme.text : Theme.text3)).ui).lineLimit(1).padding(.leading, 5).layoutPriority(1)
                    .help((d?.about.typeset ?? "This version doesn’t know this effect") + ". Double-click to rename it").onTapGesture(count: 2) { desk.naming = id }
                about(e, d)
            }
            Spacer(minLength: 4)
            if let m = e.mask, let limit {
                IconButton("circle.dashed.inset.filled", limit, size: 20, glyph: 10.5, tint: Theme.rose) { desk.pick(mask: m); desk.fold(Part.masks.rawValue, true) }
            }
            if d != nil {
                CompareButton(symbol: "circle.lefthalf.filled", help: "Hold to \(d?.kind == .audio ? "hear" : "see") the clip without it") { down in desk.model.compare(down, effect: id) }
                // Looks are chosen in the card itself.
                if e.type != ChimeraFX.effect { MenuButton("swatchpalette", "Presets", size: 20, glyph: 10.5, tint: Theme.text3, left: { desk.model.player.tryOut(nil) }) { desk.presets(effect: id) } }
            }
            MenuButton("ellipsis", "More", size: 20, glyph: 11, tint: Theme.text3) { desk.menu(effect: id) }
        }
        .padding(.trailing, 10)
    }

    /// Behind the name: what it is, when that doesn't say so, its preset, and how many clips have it.
    @ViewBuilder private func about(_ e: Effect, _ d: EffectDef?) -> some View {
        Group {
            if let d, e.name != nil, !name.hasPrefix(d.name) { Text(d.name).font(Theme.font(11, 480).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).padding(.leading, 6) }
            if let p = d.flatMap({ desk.preset(of: e, $0) }) { Text(p).font(Theme.font(11, 480).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).padding(.leading, 6) }
            if !share.isEmpty { Text(share).font(Theme.digits(10, .medium).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).padding(.leading, 6).layoutPriority(0.5) }
        }
    }

    // MARK: Moving it

    private func lift() {
        desk.lifted = id
        desk.model.giveUp = { desk.lifted = nil; desk.landing = nil }
    }
    private func letGo() {
        guard desk.lifted == id else { return }
        desk.lifted = nil; desk.landing = nil
        desk.model.giveUp = nil
    }
    private func drag(_ p: CGPoint) {
        guard desk.lifted == id else { return }
        let n = desk.gap(at: p.y), was = desk.landing
        desk.landing = .effect(n)
        if was != desk.landing { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }
    private func drop() {
        guard let k = desk.clip, desk.lifted == id, case .effect(let n)? = desk.landing, let i = k.effects.firstIndex(where: { $0.id == id }), n != i, n != i + 1 else { return }
        desk.model.moveEffect(id, on: k.id, to: n)
    }
}

/// Where what is dragged will land.
struct DropLine: View {
    var body: some View {
        Capsule().fill(Theme.accentBright.ui).frame(height: 2).overlay(alignment: .leading) { Circle().strokeBorder(Theme.accentBright.ui, lineWidth: 2).frame(width: 7, height: 7).offset(x: -4) }
            .padding(.horizontal, 10).allowsHitTesting(false)
    }
}

/// The bottom of a card.
struct EffectEnd: View {
    let desk: Desk
    let id: ID
    var body: some View {
        CardPiece(place: .bottom, on: desk.model.effect == id).frame(height: 7).padding(.bottom, 5)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PanelRoot.space)) } action: { desk.heads["end " + id] = $0 }
            .onDisappear { desk.heads["end " + id] = nil }
    }
}

/// What an effect has to say below its name: what it does, what is wrong with it, or the picture of its look.
struct EffectNote: View {
    let desk: Desk
    let columns: Columns
    let id: ID

    var body: some View {
        if let k = desk.clip, let e = k.effect(id) {
            let d = EffectRegistry.shared[e.type]
            VStack(alignment: .leading, spacing: 0) {
                if d == nil { Note(symbol: "questionmark.circle.fill", text: "This version doesn’t know this effect. It is skipped, and stays in the project.", tint: Theme.warn, action: "Remove") { desk.model.removeEffects(id) } }
                // (The renderer says the same of an effect it doesn't know.)
                if d != nil, let p = desk.model.problems[id] { Note(symbol: "exclamationmark.triangle.fill", text: p, tint: Theme.warn) }
                if let n = desk.model.notes[id] { Note(symbol: e.type == Steadying.effect ? "video.fill" : "person.fill.questionmark", text: n) }
                if desk.hasNoRoom(e, k) { Note(symbol: "rectangle.dashed", text: "This clip fills the frame, so there is no room around it for this. Make it smaller, or cut something out of it first.") }
                let lacks = desk.lacks(e), song = lacks.contains(.beats) ? desk.model.music : nil, listens = song.map { desk.model.searching[$0] != nil } ?? false
                if !lacks.isEmpty { Note(symbol: lacks.contains(.beats) ? "metronome" : "waveform", text: EffectNeed.tell(lacks), action: song == nil ? "" : listens ? "Listening…" : "Find Beats") { desk.model.findBeats(selected: false) } }
                if e.type == "reverb", let s = Timeline.slowedSpeed(k) { Note(symbol: "tortoise.fill", text: "It is deeper, but as fast as before.", action: "Slow to \(Int((s * 100).rounded())) %") { desk.model.setSpeed(s) } }
                if desk.repeats(e, k) { Note(symbol: "tortoise.fill", text: "Where it slows down, the video shows its frames several times.", action: "Make It Smooth") { desk.model.setSlowMotion(.opticalFlow) } }
                if desk.explained.contains(id), let d { Note(symbol: "info.circle", text: d.about.typeset, action: "OK") { desk.explained.remove(id) } }
                if e.type == ChimeraFX.effect { LookCard(desk: desk, columns: columns, clip: k, effect: e) }
            }
            .padding(.horizontal, 14).padding(.bottom, 6)
            .frame(width: columns.width)
            .background { CardPiece(place: .middle, on: desk.model.effect == id) }
        }
    }
}

/// The end of the effects: adding one, and color grading.
struct AddEffectRow: View {
    let desk: Desk
    let columns: Columns

    var body: some View {
        if let k = desk.clip {
            let sound = k.kind == .audio
            VStack(alignment: .leading, spacing: 7) {
                let grade = !sound && !k.effects.contains { $0.type == ChimeraFX.effect }
                // Side by side while the words fit.
                let layout = columns.width >= 318 || !grade ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
                layout {
                    AddEffectButton(desk: desk, words: true)
                    if grade { WideButton(title: "Grade in ChimeraFX…", symbol: "camera.filters", busy: desk.grading == k.id) { desk.openStudio(k, nil) }.frame(width: columns.width >= 318 ? 196 : nil).help("Grade the clip’s colors in ChimeraFX Studio") }
                }
            }
            .padding(.horizontal, Columns.card).padding(.top, k.effects.isEmpty ? 0 : 1)
            .frame(width: columns.width, alignment: .leading)
            .overlay(alignment: .top) { if desk.landing == .effect(k.effects.count) { DropLine().offset(y: -4.5) } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PanelRoot.space)) } action: { desk.heads["add"] = $0 }
            .onDisappear { desk.heads["add"] = nil }
        }
    }
}

/// A quiet button that fills the width it gets.
struct WideButton: View {
    let title: String
    let symbol: String
    var busy = false
    /// As low as the fields beside it.
    var low = false
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 12, height: 12) } else { Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle((over ? Theme.accentBright : Theme.accent).ui) }
                Text(title).font(Theme.font(11, 560).ui).foregroundStyle(Theme.text.ui).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: low ? 21 : 26)
            .background(RoundedRectangle(cornerRadius: low ? 5 : 7).fill((over ? Theme.hover : Theme.raised).ui)).overlay(RoundedRectangle(cornerRadius: low ? 5 : 7).strokeBorder((over ? Theme.edgeHover : Theme.edge).ui))
            .contentShape(Rectangle())
        }
        .ownButton().disabled(busy).onHover { over = $0 }
    }
}

/// Opens the list of effects.
struct AddEffectButton: View {
    let desk: Desk
    var words = false
    @Environment(\.hostWindow) private var window
    var body: some View {
        GeometryReader { g in
            let open = { EffectFinder.open(desk, at: g.frame(in: .global), of: window.window) }
            if words { WideButton(title: "Add Effect", symbol: "plus", action: open) } else { IconButton("plus", "Add an effect", size: 22, glyph: 11) { open() } }
        }
        .frame(width: words ? nil : 22, height: words ? 26 : 22).frame(maxWidth: words ? .infinity : nil)
    }
}

// MARK: - What cards do

extension Desk {
    // MARK: Order

    /// The gap between two effects that is nearest to a height in the panel: the number of the effect after it.
    func gap(at y: CGFloat) -> Int {
        guard let k = clip else { return 0 }
        var best = (n: k.effects.count, far: CGFloat.infinity)
        for (i, e) in k.effects.enumerated() {
            guard let r = heads[e.id] else { continue }
            if abs(r.minY - y) < best.far { best = (i, abs(r.minY - y)) }
            let end = heads["end " + e.id] ?? r
            if abs(end.maxY - y) < best.far { best = (i + 1, abs(end.maxY - y)) }
        }
        if let r = heads["add"], abs(r.minY - y) < best.far { best = (k.effects.count, abs(r.minY - y)) }
        return best.n
    }

    /// What a thing from the library would do here. nil when it has no business with the clip.
    func landing(of s: NSDraggingInfo, at p: CGPoint) -> Landing? {
        guard let k = clip, !isLocked(k), case .items(let items)? = Dragged.load(s), let first = items.first else { return nil }
        // Over a transition's settings only another transition makes sense: it takes its place.
        if transition != nil { if case .transition = first { return .clip } else { return nil } }
        switch first {
        case .effect(let type, _):
            guard let d = EffectRegistry.shared[type], d.kind == .audio ? k.kind.hasAudio : k.kind.isVisual else { return nil }
            return isOpen(.effects, k) && !heads.isEmpty ? .effect(gap(at: p.y)) : .clip
        case .stack, .look, .motion: return k.kind.isVisual ? .clip : nil
        case .transition: return .clip
        default: return nil
        }
    }

    func drop(_ i: LibraryItem, _ to: Landing) {
        guard let k = clip else { return }
        if let t = transition, case .transition(let type, let preset) = i, let d = EffectRegistry.shared[type] {
            let values = d.presets.first { $0.id == preset || $0.name == preset }?.values ?? [:]
            model.editTransition(t, "\(d.name) Transition") { $0.type = d.id; $0.params = values.mapValues { Prop($0) } }
            return
        }
        if case .effect(let type, let preset) = i, case .effect(let n) = to, model.selection.count < 2 { model.addEffect(type, preset: preset, at: n, on: k.id) } else { model.use(i, at: .clip(k.id)) }
    }

    // MARK: Presets

    /// The name of the preset whose settings an effect has.
    func preset(of e: Effect, _ d: EffectDef) -> String? {
        _ = presets
        guard !e.params.isEmpty, !e.params.values.contains(where: \.isAnimated) else { return nil }
        func same(_ p: EffectPreset) -> Bool {
            let ids = Set(p.values.keys).union(e.params.keys)
            return ids.allSatisfy { id in
                guard let s = d.param(id) else { return true }
                return (p.values[id].flatMap { s.coerce($0) } ?? s.def) == (e.params[id].flatMap { s.coerce($0.value) } ?? s.def)
            }
        }
        return (d.presets + OwnPresets.of(d.id)).first(where: same)?.name
    }

    func presets(effect id: ID) -> [Menus.Item] {
        guard let k = clip, let e = k.effect(id), let d = EffectRegistry.shared[e.type] else { return [] }
        let now = preset(of: e, d), own = OwnPresets.of(d.id)
        func item(_ p: EffectPreset) -> Menus.Item {
            var i = Menus.Item.act(p.name, on: p.name == now) { self.model.apply(preset: p, to: e.id) }
            i.over = { self.tryOut { k in if let j = k.twin(of: e) { k.effects[j].params = p.values.mapValues { Prop($0) } } } }
            return i
        }
        var out: [Menus.Item] = [.act("Default", on: e.params.isEmpty) { self.model.apply(preset: nil, to: e.id) }]
        out[0].over = { self.tryOut { k in if let j = k.twin(of: e) { k.effects[j].params = [:] } } }
        if !d.presets.isEmpty { out += [.line] + d.presets.map(item) }
        if !own.isEmpty { out += [.title("Yours")] + own.map(item) }
        out += [.line, .act("Save as Preset…", enabled: !e.params.isEmpty) { self.askName(e, d) }]
        if !own.isEmpty { out.append(.more("Delete Preset", own.map { p in .act(p.name) { OwnPresets.remove(p.name, of: d.id); self.presets += 1 } })) }
        return out
    }

    private func askName(_ e: Effect, _ d: EffectDef) {
        let r = heads[e.id].flatMap { h in box.map { b in CGRect(x: frame.minX, y: frame.minY + h.minY, width: b.bounds.width, height: h.height) } } ?? frame
        Flyout.shared.show("name \(e.id)", beside: frame, at: r, of: window.window, size: NamePanel.size, typing: true) {
            NamePanel(title: "Save “\(d.name)” as a Preset", used: OwnPresets.of(d.id).map(\.name)) { n in
                // Keyframes stay out: a preset is a state, not a movement.
                OwnPresets.save(EffectPreset(n, e.params.filter { !$0.value.isAnimated }.mapValues(\.value)), of: d.id)
                self.presets += 1
                self.model.say("Saved. You find it under Presets on every \(d.name).")
            }
        }
    }

    /// Whether an effect slows down a video that has no frames of its own for that.
    func repeats(_ e: Effect, _ k: Clip) -> Bool { e.enabled && k.slowMotion == .repeatFrames && EffectRegistry.shared[e.type]?.slows == true && model.playsVideo(k) }

    // MARK: The menu of a card

    func menu(effect id: ID) -> [Menus.Item] {
        guard let k = clip, let i = k.effects.firstIndex(where: { $0.id == id }) else { return [] }
        let e = k.effects[i], d = EffectRegistry.shared[e.type], last = k.effects.count - 1, m = model
        var out: [Menus.Item] = []
        if let d {
            var limits: [Menus.Item] = [.act("The Whole Picture", on: e.mask == nil) { m.limit(e.id, to: nil) }]
            if !k.masks.isEmpty { limits += [.line] + k.masks.map { x in .act(x.name, on: e.mask == x.id, image: Menus.symbol(x.shape.symbol)) { m.limit(e.id, to: x.id) } } }
            limits += [.line] + [(Mask.Shape.rectangle, "New Rectangle"), (.ellipse, "New Ellipse")].map { s, n in .act(n, image: Menus.symbol(s.symbol)) { m.limit(e.id, toNew: s) } }
            out += [.act("Duplicate") { m.duplicate(effect: e.id, on: k.id) }, .act("Copy") { m.copyEffect(e.id) }]
            if d.kind == .filter { out.append(.more("Limit To", limits)) }
        }
        out.append(.act("Rename") { self.naming = e.id })
        if e.name != nil { out.append(.act("Usual Name") { self.naming = e.id; self.name(e, "") }) }
        out += [.act("Move Up", enabled: i > 0) { m.moveEffect(e.id, on: k.id, to: i - 1) }, .act("Move Down", enabled: i < last) { m.moveEffect(e.id, on: k.id, to: i + 2) }, .line]
        if let d, d.id != ChimeraFX.effect {
            out += [.act("Reset", enabled: !e.params.isEmpty) { m.apply(preset: nil, to: e.id) }, .act("Save as Preset…", enabled: !e.params.isEmpty) { self.askName(e, d) }]
            if m.stackable != nil { out.append(.act("Save All as Stack…") { m.saveStack() }) }
            out += [.line,
                    .act("What It Does") { self.folded.remove(e.id); self.explained.insert(e.id) }, .act("Show in Library") { m.browse(to: .effect(e.type, preset: nil), in: .effects) }]
        }
        return out + [.act("Copy for Agents") { self.copyForAgents(e, d, k) }, .line, .act("Remove") { m.removeEffects(e.id) }]
    }

    /// Ends typing. Without a name it is called what it is.
    func name(_ e: Effect, _ s: String?) {
        guard naming == e.id else { return }
        naming = nil
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), let k = clip, k.effects.contains(where: { $0.id == e.id }), s != k.called(e) else { return }
        let new = s.isEmpty || s == EffectRegistry.shared[e.type]?.name ? nil : s
        if new != e.name { model.editEffects(e.id, "Rename Effect") { $0.name = new } }
    }

    private func copyForAgents(_ e: Effect, _ d: EffectDef?, _ k: Clip) {
        guard let p = model.project else { return }
        var t = "In chimeraVFX project \"\(p.id)\""
        if model.compID != p.main { t += ", composition \"\(model.compID)\"" }
        t += ": clip \"\(k.id)\"\(k.name.isEmpty ? "" : " (\(k.name))"), effect \"\(e.id)\" (\(e.name.map { "called “\($0)”, " } ?? "")type \"\(e.type)\", \(d?.name ?? "unknown")\(e.enabled ? "" : ", switched off"))"
        let changed = (d?.allParams ?? []).filter { e.params[$0.id] != nil && $0.kind != .look }
        t += changed.isEmpty ? " with its default settings" : " with " + changed.map { s in "\(s.id) \(e.params[s.id]?.isAnimated ?? false ? "animated" : s.describe(e.params[s.id]?.value ?? s.def))" }.joined(separator: ", ")
        let b = AppModel.clipboard
        b.clearContents()
        b.setString(t, forType: .string)
        model.say("Copied. Paste it to an agent and say what to change.")
    }
}

/// The person's own presets, in a small file of their own.
@MainActor
enum OwnPresets {
    private struct Entry: Codable { var name: String; var values: [String: Value] }
    private static var file: URL { Places.home.appendingPathComponent("Presets.json") }
    private static var known: [String: [Entry]]?

    private static func all() -> [String: [Entry]] {
        if let k = known { return k }
        let k = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: [Entry]].self, from: $0) } ?? [:]
        known = k
        return k
    }
    static func of(_ type: String) -> [EffectPreset] { (all()[type] ?? []).map { EffectPreset($0.name, $0.values) } }

    /// One with the same name is replaced.
    static func save(_ p: EffectPreset, of type: String) { change(type) { $0.removeAll { $0.name == p.name }; $0.append(Entry(name: p.name, values: p.values)) } }
    static func remove(_ name: String, of type: String) { change(type) { $0.removeAll { $0.name == name } } }

    private static func change(_ type: String, _ f: (inout [Entry]) -> Void) {
        var k = all(), list = k[type] ?? []
        f(&list)
        k[type] = list.isEmpty ? nil : list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        known = k
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: Places.home, withIntermediateDirectories: true)
        try? e.encode(k).write(to: file, options: .atomic)
    }
}

/// Asks for a name.
struct NamePanel: View {
    static let size = CGSize(width: 260, height: 107)
    let title: String
    let used: [String]
    let save: (String) -> Void
    @State private var name: String

    init(title: String, name: String = "", used: [String], save: @escaping (String) -> Void) { self.title = title; self.used = used; self.save = save; _name = State(wrappedValue: name) }

    var body: some View {
        let n = name.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(Theme.font(12, 600).ui).foregroundStyle(Theme.text.ui).lineLimit(1)
            FindField(prompt: "Name", text: $name, symbol: "", move: { _ in }, enter: { if !n.isEmpty { done(n) } }, escape: { Flyout.shared.close() })
            HStack(spacing: 7) {
                if used.contains(n) { Text("Replaces yours").font(Theme.font(11, 480).ui).foregroundStyle(Theme.warn.ui) }
                Spacer(minLength: 0)
                TextButton("Cancel", height: 24) { Flyout.shared.close() }
                TextButton("Save", style: .accent, height: 24) { done(n) }.disabled(n.isEmpty)
            }
        }
        .padding(12)
    }
    private func done(_ n: String) { save(n); Flyout.shared.close() }
}

extension Mask.Shape {
    var symbol: String { self == .rectangle ? "rectangle" : (self == .ellipse ? "circle" : "scribble.variable") }
}
