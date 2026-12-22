import SwiftUI
import VFXCore

/// Eases for people who don't think in graphs: the ease of the selected moves in a pad, the usual kinds of keyframes, and a shelf of ready-made
/// eases. Everything in it works on the selected moves, or on the one under the playhead.
struct EasePanel: View {
    let state: CurveState
    private var model: AppModel { state.model }

    var body: some View {
        let moves = state.moves, shapes = moves.prefix(200).compactMap { state.shape($0) }, first = shapes.first
        let others = shapes.dropFirst().reduce(into: [EaseShape]()) { out, s in if let f = first, !s.isNear(f), !out.contains(s), out.count < 6 { out.append(s) } }
        GeometryReader { g in
            // The pad stays where it is as long as that leaves the shelf some rows.
            let stays = g.size.height > 230, air = g.size.height < 108 ? 8.0 : 10
            let pad = Pad(state: state, shape: first, others: others, moves: moves, tall: g.size.height > 380, height: (g.size.height - 2 * air).clamped(50, 88))
            ScrollViewReader { scroll in
                VStack(spacing: 0) {
                    if stays { pad.padding(10); Line() }
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !stays { pad }
                            EaseShelf(state: state, on: others.isEmpty ? first : nil, off: moves.isEmpty || shapes.isEmpty, saved: state.saved).equatable()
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

    /// The ease of the moves, with the kinds of keyframes next to it or below.
    private struct Pad: View {
        let state: CurveState
        let shape: EaseShape?
        let others: [EaseShape]
        let moves: [CurveState.Move]
        let tall: Bool
        /// How high the pad is when it isn't tall. The lowest pane has room for little more.
        let height: CGFloat

        var body: some View {
            let pad = EasePad(state: state, shape: shape, others: others), sides = EaseSides(state: state, off: shape == nil && (state.model.keys.isEmpty || !moves.isEmpty))
            let facts = Facts(state: state, shape: shape, mixed: !others.isEmpty, moves: moves, lines: tall ? 3 : (height < 84 ? 1 : 2))
            if tall {
                VStack(spacing: 8) {
                    pad.frame(height: 144)
                    HStack(alignment: .top, spacing: 8) { facts; Spacer(minLength: 0); sides }
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    pad.frame(width: 118, height: height)
                    VStack(alignment: .leading, spacing: height < 84 ? 4 : 8) { sides; facts }
                }
            }
        }
    }

    /// What the ease is called, and how many moves it is for.
    private struct Facts: View {
        let state: CurveState
        let shape: EaseShape?
        let mixed: Bool
        let moves: [CurveState.Move]
        /// How much there is room for.
        let lines: Int

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                if let shape {
                    Text(mixed ? "Different" : state.name(shape) ?? "Custom").font(Theme.font(11.5, 620).ui).foregroundStyle(Theme.text.ui).lineLimit(1)
                    if lines > 1 { Text(moves.count == 1 ? (state.model.keys.isEmpty ? "at the playhead" : "1 move") : "\(moves.count) moves").font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui).lineLimit(1) }
                } else {
                    let locked = moves.isEmpty && (state.front.map(state.locked) ?? false)
                    let why = locked ? "Locked: its keyframes can be looked at, not changed." : (moves.isEmpty ? "Select two keyframes, or put the playhead between them." : "It jumps at the keyframe: nothing to ease.")
                    let brief = locked ? "Locked" : (moves.isEmpty ? (lines == 1 ? "No move here" : "Select two keyframes") : (lines == 1 ? "It jumps" : "Nothing to ease: it jumps"))
                    Text(lines == 3 ? why : brief).font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(why)
                }
            }
        }
    }
}

/// Copy, paste and keep the ease of the selected moves.
struct EaseActions: View {
    let state: CurveState
    var body: some View {
        let off = !state.moves.contains { state.shape($0) != nil }
        IconButton("doc.on.doc", "Copy this ease", size: 22, glyph: 10) { state.copyEase() }.disabled(off)
        IconButton("doc.on.clipboard", "Paste an ease here", size: 22, glyph: 10) { state.pasteEase() }.disabled(off)
        IconButton("plus", "Keep this ease: it joins the others at the end", size: 22, glyph: 11) { state.saveEase() }.disabled(off)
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
    /// The ease the selected moves have now.
    let on: EaseShape?
    let off: Bool
    let saved: [SavedEase]
    static func == (a: EaseShelf, b: EaseShelf) -> Bool { a.on == b.on && a.off == b.off && a.saved == b.saved }

    private let grid = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(EaseGroup.all) { g in
                Label10(g.name).padding(.top, g.id == EaseGroup.all.first?.id ? 0 : 5)
                LazyVGrid(columns: grid, spacing: 5) {
                    ForEach(g.list) { e in EaseTile(ease: e, name: EaseTile.short[e.id] ?? e.name, on: on == EaseShape(e) || (on?.isNear(EaseShape(e)) ?? false), hover: hover) { use(e) }.help(e.name + ": " + e.about) }
                }
            }
            if !saved.isEmpty {
                Label10("Yours").padding(.top, 5)
                LazyVGrid(columns: grid, spacing: 5) {
                    ForEach(saved) { s in
                        if let e = s.curve {
                            EaseTile(ease: e, name: s.name, on: on?.isNear(EaseShape(e)) ?? false, renaming: state.naming == s.id ? { rename(s, $0) } : nil, hover: hover) { use(e) }
                                .help("\(s.name): \(s.code)")
                                .contextMenu { Button("Rename") { state.naming = s.id }; Button("Delete") { state.saved.removeAll { $0.id == s.id } } }
                                .id("yours \(s.id)")
                        }
                    }
                }
            }
            if !off, on != nil, saved.isEmpty { Text("The + above keeps an ease you like.").font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui).padding(.top, 2) }
        }
        .opacity(off ? 0.4 : 1)
        .allowsHitTesting(!off)
        .onDisappear { state.tryOut(nil) }
    }

    @State private var waiting: DispatchWorkItem?
    /// After a moment over an ease, the viewer shows what it would look like.
    private func hover(_ e: EaseCurve?) {
        waiting?.cancel()
        waiting = nil
        guard let e else { state.tryOut(nil); return }
        let w = DispatchWorkItem { MainActor.assumeIsolated { state.tryOut(e) } }
        waiting = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (state.trying == nil ? 0.22 : 0.05), execute: w)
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
    let hover: (EaseCurve?) -> Void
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
        .onHover { h in over = h; if h { began = Date() }; hover(h ? ease : nil) }
        .onTapGesture(perform: action)
        .accessibilityElement().accessibilityLabel(name).accessibilityAddTraits(.isButton)
    }
}
