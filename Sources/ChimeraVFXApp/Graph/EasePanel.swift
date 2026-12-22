import SwiftUI
import VFXCore

/// What the panel with the eases shows about the moves it works on.
struct EaseFacts: Equatable {
    /// How many there are, and whether selected keyframes say which, not the playhead.
    var count = 0, selected = false
    /// The ease of the first one, and the ones of others that are different.
    var shape: EaseShape?, others: [EaseShape] = []
    /// The ready-made or saved ease that it is, if they all have it.
    var tile: String?, name: String?
    /// There are none because what is in front is locked.
    var locked = false
}

extension CurveState {
    func readEase() -> EaseFacts {
        let moves = moves
        var f = EaseFacts(count: moves.count, selected: !model.keys.isEmpty)
        for m in moves.prefix(200) {
            guard let s = shape(m) else { continue }
            guard let first = f.shape else { f.shape = s; continue }
            if f.others.count < 6, !s.isNear(first), !f.others.contains(s) { f.others.append(s) }
        }
        if let s = f.shape, f.others.isEmpty, let k = known(s) { f.tile = k.tile; f.name = k.name }
        if moves.isEmpty { f.locked = front.map(locked) ?? false }
        return f
    }
}

/// Eases for people who don't think in graphs: the ease of the selected moves in a pad, the usual kinds of keyframes, and a shelf of ready-made
/// eases. Everything in it works on the selected moves, or on the one under the playhead.
struct EasePanel: View {
    let state: CurveState

    var body: some View {
        GeometryReader { g in
            // The pad stays where it is as long as that leaves the shelf some rows.
            let stays = g.size.height > 230, air = g.size.height < 108 ? 8.0 : 10
            let pad = Pad(state: state, tall: g.size.height > 380, height: (g.size.height - 2 * air).clamped(50, 88))
            ScrollViewReader { scroll in
                VStack(spacing: 0) {
                    if stays { pad.padding(10); Line() }
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !stays { pad }
                            Shelf(state: state)
                        }
                        .padding(.horizontal, 10).padding(.vertical, air)
                    }
                    .scrollIndicators(.automatic)
                }
                // An ease that was just saved shows, ready to get its name.
                .onChange(of: state.naming) { if let n = state.naming { withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo("yours \(n)", anchor: UnitPoint(x: 0.5, y: 0.92)) } } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel.ui)
        .overlay(alignment: .leading) { Line(vertical: true) }
    }

    private struct Shelf: View {
        let state: CurveState
        var body: some View { EaseShelf(state: state, on: state.easing.tile, off: state.easing.shape == nil, saved: state.saved).equatable() }
    }

    /// The ease of the moves, with the kinds of keyframes next to it or below.
    private struct Pad: View {
        let state: CurveState
        let tall: Bool
        /// How high the pad is when it isn't tall. The lowest pane has room for little more.
        let height: CGFloat

        var body: some View {
            let f = state.easing, pad = EasePad(state: state, shape: f.shape, others: f.others), sides = EaseSides(state: state, off: f.shape == nil && (!f.selected || f.count > 0))
            if tall {
                VStack(spacing: 8) {
                    pad.frame(height: 144)
                    HStack(alignment: .top, spacing: 8) { about(f, 3); Spacer(minLength: 0); sides }
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    pad.frame(width: 118, height: height)
                    VStack(alignment: .leading, spacing: height < 84 ? 4 : 8) { sides; about(f, height < 84 ? 1 : 2) }
                }
            }
        }

        /// What the ease is called and how many moves it is for, in as many lines as there is room for.
        private func about(_ f: EaseFacts, _ lines: Int) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                if f.shape != nil {
                    Text(f.others.isEmpty ? f.name ?? "Custom" : "Different").font(Theme.font(11.5, 620).ui).foregroundStyle(Theme.text.ui).lineLimit(1)
                    if lines > 1 { quiet(f.count > 1 ? "\(f.count) moves" : (f.selected ? "1 move" : "at the playhead")).lineLimit(1) }
                } else {
                    let why = f.locked ? "Locked: its keyframes can be looked at, not changed." : (f.count == 0 ? "Select two keyframes, or put the playhead between them." : "It jumps at the keyframe: nothing to ease.")
                    let brief = f.locked ? "Locked" : (f.count == 0 ? (lines == 1 ? "No move here" : "Select two keyframes") : (lines == 1 ? "It jumps" : "Nothing to ease: it jumps"))
                    quiet(lines == 3 ? why : brief).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(why)
                }
            }
        }
        private func quiet(_ s: String) -> Text { Text(s).font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui) }
    }
}

/// Copy, paste and keep the ease of the selected moves.
struct EaseActions: View {
    let state: CurveState
    var body: some View { Buttons(state: state, off: state.easing.shape == nil) }

    private struct Buttons: View {
        let state: CurveState
        let off: Bool
        var body: some View {
            IconButton("doc.on.doc", "Copy this ease", size: 22, glyph: 10) { state.copyEase() }.disabled(off)
            IconButton("doc.on.clipboard", "Paste an ease here", size: 22, glyph: 10) { state.pasteEase() }.disabled(off)
            IconButton("plus", "Keep this ease: it is at the top of the list then", size: 22, glyph: 11) { state.saveEase() }.disabled(off)
        }
    }
}

/// The kinds of keyframes, with their shortcuts.
private struct EaseSides: View {
    let state: CurveState
    let off: Bool

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 3) {
                button(.easy, "Easy Ease: slow into and out of the keyframe (F9)") { state.ease(into: true, out: true) }
                button(.into, "Easy Ease In: slow into the keyframe (⇧F9)") { state.ease(into: true, out: false) }
                button(.out, "Easy Ease Out: slow out of the keyframe (⌘⇧F9)") { state.ease(into: false, out: true) }
            }
            HStack(spacing: 3) {
                button(.linear, "Linear: the same speed all the way") { state.side(.linear) }
                button(.hold, "Hold: stays, then jumps (⌥H)") { state.side(.hold) }
                button(.smooth, "Smooth: passes the keyframe without slowing down") { state.side(.auto) }
            }
        }
        .frame(width: 86)
        .disabled(off)
    }

    private func button(_ kind: Glyph.Kind, _ help: String, action: @escaping () -> Void) -> some View { Key(kind: kind, help: help, action: action) }

    private struct Key: View {
        let kind: Glyph.Kind, help: String
        let action: () -> Void
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            Button(action: action) {
                Glyph(kind: kind).frame(width: 19, height: 12)
                    .foregroundStyle((over ? Theme.accentBright : Theme.text2).ui)
                    .frame(maxWidth: .infinity).frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill((over ? Theme.hover : Theme.raised).ui))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder((over ? Theme.edgeHover : Theme.edge).ui, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }.opacity(enabled ? 1 : 0.4).help(help).accessibilityLabel(help)
        }
    }

    /// A keyframe with the curve that leads to it and away from it.
    private struct Glyph: View {
        enum Kind { case easy, into, out, linear, hold, smooth }
        let kind: Kind
        var body: some View {
            Canvas { c, s in
                let w = s.width, h = s.height, m = CGPoint(x: w / 2, y: h / 2), a = CGPoint(x: 0.5, y: h - 1), b = CGPoint(x: w - 0.5, y: 1)
                var p = Path()
                p.move(to: a)
                switch kind {
                case .easy, .into: p.addCurve(to: m, control1: CGPoint(x: w * 0.2, y: h * 0.75), control2: CGPoint(x: w * 0.22, y: m.y))
                case .hold: p.addLine(to: CGPoint(x: m.x, y: a.y)); p.addLine(to: m)
                case .smooth: p.addCurve(to: m, control1: CGPoint(x: w * 0.3, y: a.y), control2: CGPoint(x: w * 0.4, y: h * 0.72))
                default: p.addLine(to: m)
                }
                switch kind {
                case .easy, .out: p.addCurve(to: b, control1: CGPoint(x: w * 0.78, y: m.y), control2: CGPoint(x: w * 0.8, y: h * 0.25))
                case .hold: p.addLine(to: CGPoint(x: b.x, y: m.y))
                case .smooth: p.addCurve(to: b, control1: CGPoint(x: w * 0.6, y: h * 0.28), control2: CGPoint(x: w * 0.7, y: b.y))
                default: p.addLine(to: b)
                }
                c.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                c.fill(Path(CGRect(x: m.x - 2.5, y: m.y - 2.5, width: 5, height: 5)), with: .foreground)
            }
        }
    }
}

/// The ready-made eases and the person's own.
private struct EaseShelf: View, Equatable {
    let state: CurveState
    /// The tile of the ease the selected moves have now.
    let on: String?
    let off: Bool
    let saved: [SavedEase]
    static func == (a: EaseShelf, b: EaseShelf) -> Bool { a.on == b.on && a.off == b.off && a.saved == b.saved }

    private let grid = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Those that somebody kept are the ones they use.
            if !saved.isEmpty {
                Label10("Yours")
                LazyVGrid(columns: grid, spacing: 5) {
                    ForEach(saved) { s in
                        if let e = s.curve {
                            EaseTile(ease: e, name: s.name, on: on == s.tile, renaming: state.naming == s.id ? { rename(s, $0) } : nil, hover: hover) { use(e) }
                                .help("\(s.name): \(s.code)")
                                .contextMenu { Button("Rename") { state.naming = s.id }; Button("Delete") { state.saved.removeAll { $0.id == s.id } } }
                                .id(s.tile)
                        }
                    }
                }
            }
            ForEach(EaseGroup.all) { g in
                Label10(g.name).padding(.top, saved.isEmpty && g.id == EaseGroup.all.first?.id ? 0 : 5)
                LazyVGrid(columns: grid, spacing: 5) {
                    ForEach(g.list) { e in EaseTile(ease: e, name: EaseTile.short[e.id] ?? e.name, on: on == e.id, hover: hover) { use(e) }.help(e.name + ": " + e.about) }
                }
            }
            if !off, saved.isEmpty { Text("The + above keeps an ease you like.").font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui).padding(.top, 2) }
        }
        .opacity(off ? 0.4 : 1)
        .allowsHitTesting(!off).disabled(off)
        .onDisappear { waiting?.cancel(); state.tryOut(nil) }
    }

    /// The ease under the pointer, and what begins or ends in a moment.
    @State private var under: String?
    @State private var waiting: DispatchWorkItem?
    /// After a moment over an ease, the viewer shows what it would look like. It goes straight on from one to the next: the picture at
    /// the playhead doesn't flash up in between.
    private func hover(_ e: EaseCurve, _ inside: Bool) {
        // (The next one can hear of the pointer before the last one does.)
        guard inside || under == e.id else { return }
        under = inside ? e.id : nil
        waiting?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated { state.tryOut(inside ? e : nil) } }
        waiting = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (!inside ? 0.12 : state.trying == nil ? 0.22 : 0.05), execute: w)
    }

    private func use(_ e: EaseCurve) { state.model.setEase(e, state.moves) }
    private func rename(_ s: SavedEase, _ name: String?) {
        if state.naming == s.id { state.naming = nil }
        let n = name?.trimmingCharacters(in: .whitespaces) ?? ""
        if !n.isEmpty, let i = state.saved.firstIndex(where: { $0.id == s.id }) { state.saved[i].name = n }
    }
}

/// One ease: a tiny drawing with its name. Under the pointer a dot runs along it.
private struct EaseTile: View {
    let ease: EaseCurve
    let name: String
    let on: Bool
    var renaming: ((String?) -> Void)?
    let hover: (EaseCurve, Bool) -> Void
    let action: () -> Void
    @State private var over = false
    @State private var began = Date()
    @State private var text = ""
    @FocusState private var focused: Bool

    static let short = ["backInOut": "Pull and Over", "easyEase": "Easy Ease"]

    var body: some View {
        VStack(spacing: 1) {
            TimelineView(.animation(paused: !over)) { t in
                Canvas { c, s in
                    // Room for what goes past the start or the end.
                    let box = CGRect(x: 7, y: 7, width: s.width - 14, height: s.height - 12), f = EaseShape(ease), ys = (0...72).map { ease(Double($0) / 72) }
                    let lo = min(0, ys.min() ?? 0), hi = max(1, ys.max() ?? 1)
                    func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: box.minX + box.width * x, y: box.maxY - box.height * (y - lo) / (hi - lo)) }
                    var p = Path()
                    p.move(to: at(0, 0))
                    switch f {
                    case .hold: p.addLine(to: at(1, 0)); p.addLine(to: at(1, 1))
                    case .handles(let b): p.addCurve(to: at(1, 1), control1: at(b.x1, b.y1), control2: at(b.x2, b.y2))
                    case .function: for (n, y) in ys.enumerated() { p.addLine(to: at(Double(n) / 72, y)) }
                    }
                    c.stroke(p, with: .color((on ? Theme.accentBright : (over ? Theme.text : Theme.text2)).ui), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    if over {
                        let x = min(1, (t.date.timeIntervalSince(began)).truncatingRemainder(dividingBy: 1.35) / 0.95), q = at(x, ease(x))
                        c.fill(Path(ellipseIn: CGRect(x: q.x - 3, y: q.y - 3, width: 6, height: 6)), with: .color(Theme.accentBright.ui))
                    }
                }
            }
            .frame(height: 34)
            if let renaming {
                TextField("", text: $text).textFieldStyle(.plain).font(Theme.font(10, 520).ui).multilineTextAlignment(.center).focused($focused).padding(.horizontal, 4).frame(height: 13)
                    .onAppear { text = name; focused = true }
                    .onSubmit { renaming(text) }.onExitCommand { renaming(nil) }.onChange(of: focused) { if !focused { renaming(text) } }
            } else { Text(name).font(Theme.font(10, on ? 620 : 500).ui).foregroundStyle((on ? Theme.accentBright : (over ? Theme.text : Theme.text2)).ui).lineLimit(1).minimumScaleFactor(0.85).padding(.horizontal, 3).frame(height: 13) }
        }
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill((on ? Theme.wash : (over ? Theme.hover.faded(0.8) : Theme.well.faded(0.6))).ui))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder((on ? Theme.accent.faded(0.6) : (over ? Theme.edgeHover : Theme.edgeSoft)).ui, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { h in over = h; if h { began = Date() }; hover(ease, h) }
        .onTapGesture(perform: action)
        .accessibilityElement(children: renaming == nil ? .ignore : .contain).accessibilityLabel(name).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default, action)
    }
}
