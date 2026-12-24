import AppKit
import EditCore
import SwiftUI

/// Every setting of what is selected: a clip and its selected keyframes, a transition, a marker, or the composition when nothing is.
struct InspectorView: View {
    @State private var desk: Desk
    init(model: AppModel) { _desk = State(wrappedValue: Desk(model)) }
    var body: some View { PanelHost(desk: desk) }
}

struct PanelHost: NSViewRepresentable {
    let desk: Desk
    func makeNSView(context: Context) -> PanelBox { PanelBox(desk) }
    func updateNSView(_ v: PanelBox, context: Context) {}
    // (It takes what it is given. Left out, AppKit would work its size out anew on every step of scrolling.)
    func sizeThatFits(_ p: ProposedViewSize, nsView: PanelBox, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions() }
}

/// The panel's own view. It takes what is dropped anywhere on the panel, and tells menus and popovers where in the window they belong.
final class PanelBox: NSView {
    private let desk: Desk
    private let inside: NSHostingView<PanelRoot>
    override var isFlipped: Bool { true }

    init(_ d: Desk) {
        desk = d
        inside = Host(rootView: PanelRoot(desk: d))
        super.init(frame: .zero)
        inside.sizingOptions = []
        addSubview(inside)
        registerForDraggedTypes([Dragged.type])
        d.box = self
    }
    required init?(coder: NSCoder) { nil }

    private final class Host: NSHostingView<PanelRoot> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

    override func layout() { super.layout(); inside.frame = bounds }

    private var clicks: Any?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        desk.window.window = window
        if let clicks { NSEvent.removeMonitor(clicks); self.clicks = nil }
        guard window != nil else { return }
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self, let w = self.window, e.window === w, self.bounds.contains(self.convert(e.locationInWindow, from: nil)) else { return e }
            self.desk.hurry()
            // A click in the panel ends typing in a field elsewhere, such as a clip's name on the timeline.
            if let t = w.firstResponder as? NSTextView, t.isFieldEditor, !t.isDescendant(of: self) { w.makeFirstResponder(nil) }
            return e
        }
    }

    // MARK: Dropping

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { draggingUpdated(s) }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
        desk.landing = desk.landing(of: s, at: convert(s.draggingLocation, from: nil))
        return desk.landing == nil ? [] : .copy
    }
    override func draggingExited(_ s: NSDraggingInfo?) { desk.landing = nil }
    override func draggingEnded(_ s: NSDraggingInfo) { desk.landing = nil }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let to = desk.landing(of: s, at: convert(s.draggingLocation, from: nil))
        desk.landing = nil
        guard let to, case .items(let items)? = Dragged.load(s) else { return false }
        for i in items { desk.drop(i, to) }
        return true
    }
}

struct PanelRoot: View {
    static let space = "panel"
    let desk: Desk

    var body: some View {
        GeometryReader { g in
            let c = Columns(width: g.size.width)
            Group {
                let m = desk.model
                if let t = desk.transition { TransitionPanel(desk: desk, columns: c, ref: t).overlay { LandingGlow(desk: desk) } } else if let k = desk.clip { ClipPanel(desk: desk, columns: c, clip: k) } else if let i = m.marker { MarkerPanel(desk: desk, columns: c, id: i) } else if !m.keys.isEmpty { KeysPart(desk: desk, columns: c) } else if m.project != nil { CompPanel(desk: desk, columns: c) }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
            // (An open popover would go on changing what it was opened for.)
            .onChange(of: desk.subject) { Flyout.shared.close() }
        }
        .coordinateSpace(.named(PanelRoot.space))
        .environment(\.hostWindow, desk.window).environment(\.colorSource, desk.colors).environment(\.fieldRing, desk.ring).environment(\.tabStops, false)
        .tint(Theme.accent.ui)
    }
}

/// A clip, from its name down to its motion blur.
struct ClipPanel: View {
    let desk: Desk
    let columns: Columns
    let clip: Clip

    var body: some View {
        VStack(spacing: 0) {
            Header(desk: desk, columns: columns, clip: clip.bare, others: desk.others.map(\.bare), comp: desk.comp.bare, locked: desk.isLocked(clip)).equatable()
            Line()
            if desk.shows, !desk.model.keys.isEmpty { KeysPart(desk: desk, columns: columns); Line() }
            Later(desk: desk, height: 0, rows: 1) {
                LineList(desk: desk, columns: columns, kind: clip.kind, rows: desk.place(desk.lines(clip), of: clip), locked: desk.isLocked(clip)).equatable()
                    .overlay { LandingGlow(desk: desk) }
            }
        }
        .onChange(of: desk.model.panels.writes, initial: true) { _, on in if on { desk.beginTitle() } }
    }
}

/// All lines of a clip, below each other. They stay the same ones while a value changes: then nothing happens here, only in the line that shows it.
struct LineList: View, Equatable {
    let desk: Desk
    let columns: Columns
    let kind: ClipKind
    let rows: [PlacedLine]
    let locked: Bool

    nonisolated static func == (a: LineList, b: LineList) -> Bool { a.kind == b.kind && a.locked == b.locked && a.columns == b.columns && a.rows == b.rows }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // (Each line is one view for certain: otherwise SwiftUI looks into all of them to count what they hold.)
                    ForEach(rows) { r in Pile(width: columns.width) { LineView(desk: desk, columns: columns, line: r.line, locked: locked) } }
                }
                .padding(.bottom, 28)
                .background(QuietScroller { [weak desk] in desk?.scroller = $0 })
            }
            .id(desk.sheet(for: kind))
            // What was added or chosen elsewhere comes into view; what was clicked here is in view already.
            .onChange(of: desk.model.effect) { _, e in if let e, !desk.quiet { desk.fold(Part.effects.rawValue, true); desk.folded.remove(e); reveal(.effect(e), to: .effectEnd(e), scroll) } }
            .onChange(of: desk.model.mask) { _, m in if let m, !desk.quiet { desk.fold(Part.masks.rawValue, true); reveal(.mask(m), to: .maskEnd(m), scroll) } }
            .onChange(of: desk.model.panels.expression, initial: true) { _, r in
                guard let r else { return }
                desk.open(expression: r)
                // (Its part may only just have opened.)
                DispatchQueue.main.async { go(.setting(r.owner, r.id), scroll) }
            }
            .onChange(of: desk.ring.wanted) { _, w in
                let all = rows.map(\.line)
                guard let w, let l = desk.line(of: w, in: all), let i = all.firstIndex(of: l) else { return }
                // (The first setting comes with the title above it.)
                if i == 1 { go(all[0], scroll, .top) } else { go(l, scroll) }
            }
        }
    }

    /// Brings a card into view down to its last setting, or its head to the top when it is higher than the panel.
    private func reveal(_ head: PanelLine, to end: PanelLine, _ scroll: ScrollViewProxy) {
        // The lines may only just have come: they are laid out by the next turn.
        DispatchQueue.main.async {
            let all = desk.placed.lines.map(\.line), room = Double(desk.scroller?.contentView.bounds.height ?? 400)
            guard let a = all.firstIndex(of: head), let b = all.firstIndex(of: end), Double(b - a) * 24 + 24 < room else { go(head, scroll, .top, Desk.glide); return }
            // One step does it, mostly. A card above what shows is there with its end only, and where one far away lies is a guess until its lines are made.
            for (n, l) in [end, head, end].enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 0.2) { go(l, scroll, nil, Desk.glide) } }
        }
    }

    /// (A row's number has to be a plain one: SwiftUI doesn't find an optional one, and says nothing.)
    private func go(_ l: PanelLine, _ scroll: ScrollViewProxy, _ anchor: UnitPoint? = nil, _ how: Animation? = nil) {
        if let r = desk.row(of: l) { withAnimation(how) { scroll.scrollTo(r, anchor: anchor) } }
    }
}

/// What is dragged will land on all that shows.
struct LandingGlow: View {
    let desk: Desk
    var body: some View {
        if desk.landing == .clip { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent.ui, lineWidth: 1.5).background(RoundedRectangle(cornerRadius: 8).fill(Theme.wash.ui)).padding(3).allowsHitTesting(false) }
    }
}

/// Thin scrollers that lie over the content, whatever the Mac's setting is: the panel's columns end where they should.
struct QuietScroller: NSViewRepresentable {
    /// Wants to know what it is in.
    var found: @MainActor (NSScrollView) -> Void = { _ in }
    final class Finder: NSView {
        var found: @MainActor (NSScrollView) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let s = enclosingScrollView else { return }
            s.scrollerStyle = .overlay
            s.verticalScroller?.knobStyle = .light
            s.hasHorizontalScroller = false
            found(s)
        }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Finder { let f = Finder(); f.found = found; return f }
    func updateNSView(_ v: Finder, context: Context) {}
}

struct LineView: View {
    let desk: Desk
    let columns: Columns
    let line: PanelLine
    let locked: Bool

    var body: some View {
        let e = line.card
        Later(desk: desk, height: line.height, rows: line.rows, locked: locked) { content.simultaneousGesture(TapGesture().onEnded { desk.touched(line) }) }
            .background(alignment: .top) { surface }
            .opacity(e != nil && desk.lifted == e ? 0.4 : 1)
    }

    @ViewBuilder private var content: some View {
        switch line {
        case .title(let p): TitleRow(desk: desk, columns: columns, part: p)
        case .end(let p): PartEnd(open: desk.clip.map { desk.isOpen(p, $0) } ?? false)
        case .heading(_, let t): heading(t)
        case .setting(let o, let id): SettingRow(desk: desk, columns: columns, owner: o, id: id)
        case .words(let n): TitleWordsRow(desk: desk, columns: columns, field: n)
        case .text(let id): TextOfRow(desk: desk, columns: columns, id: id)
        case .extra(let e): ExtraRow(desk: desk, columns: columns, what: e)
        case .lineUp: LineupRow(desk: desk, columns: columns)
        case .effect(let id): EffectHead(desk: desk, columns: columns, id: id)
        case .effectNote(let id): EffectNote(desk: desk, columns: columns, id: id)
        case .effectEnd(let id): EffectEnd(desk: desk, id: id)
        case .addEffect: AddEffectRow(desk: desk, columns: columns)
        case .mask(let id): MaskHead(desk: desk, columns: columns, id: id)
        case .maskEnd(let id): CardPiece(place: .bottom, on: desk.model.mask == id).frame(height: 7).padding(.bottom, 5)
        case .noMasks: Sentence("Masks show only a part of the clip, or limit an effect to it. Draw one with the tools above.", columns)
        }
    }

    /// The card of an effect or a mask that a setting is on.
    @ViewBuilder private var surface: some View {
        switch line {
        case .setting(.effect(let e), _), .heading(.effect(let e), _): CardPiece(place: .middle, on: desk.model.effect == e)
        case .setting(.mask, _), .heading(.mask, _): CardPiece(place: .middle, on: true)
        default: EmptyView()
        }
    }

    private func heading(_ t: String) -> some View {
        HStack(spacing: 8) {
            if !t.isEmpty { Text(t).font(Theme.font(11, 600).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).fixedSize() }
            Rectangle().fill(Theme.edge.faded(0.7).ui).frame(height: 1)
        }
        .padding(.leading, Columns.start).padding(.trailing, Columns.edge)
        .frame(width: columns.width, height: t.isEmpty ? 11 : 26).contentShape(Rectangle())
    }
}

/// What a part is for, while nothing is in it.
struct Sentence: View {
    let text: String
    let columns: Columns
    init(_ t: String, _ c: Columns) { text = t; columns = c }
    var body: some View {
        Text(text).font(Theme.font(11, 460).ui).foregroundStyle(Theme.text3.ui).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
            .frame(width: columns.full, alignment: .leading).padding(.leading, Columns.start).padding(.bottom, 1)
    }
}

/// The air after a part, and the line before the next one.
struct PartEnd: View {
    let open: Bool
    var body: some View { VStack(spacing: 0) { Color.clear.frame(height: open ? 9 : 0); Line() } }
}

/// A part's title.
struct TitleRow: View {
    let desk: Desk
    let columns: Columns
    let part: Part
    var body: some View {
        if let k = desk.clip {
            let all = desk.others.count + 1, own = part == .texts ? all : all - desk.others.filter { !Part.of($0.kind).contains(part) }.count
            TitleBody(desk: desk, columns: columns, part: part, kind: k.kind, open: desk.isOpen(part, k), used: desk.used(part, k),
                      count: part == .effects ? k.effects.count : (part == .masks ? k.masks.count : (part == .texts ? desk.texts.count : 0)), share: own < all && desk.title == nil ? "\(own) of \(all) clips" : "", blurs: k.motionBlur, locked: desk.isLocked(k)).equatable()
        }
    }
}

/// Clicking it folds the part, with Option all of them.
struct TitleBody: View, Equatable {
    let desk: Desk
    let columns: Columns
    let part: Part
    let kind: ClipKind
    let open: Bool
    /// Something in it isn't as it comes.
    let used: Bool
    let count: Int
    /// How many of the selected clips have it, when not all do.
    let share: String
    let blurs: Bool
    let locked: Bool
    @State private var over = false

    nonisolated static func == (a: TitleBody, b: TitleBody) -> Bool {
        a.part == b.part && a.kind == b.kind && a.open == b.open && a.used == b.used && a.count == b.count && a.share == b.share && a.blurs == b.blurs && a.locked == b.locked && a.columns == b.columns
    }

    private func turn() {
        let all = Held.keys.contains(.option)
        withAnimation(Desk.glide) { for p in all ? Part.of(kind) : [part] { desk.fold(p.rawValue, !open) } }
    }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle((over ? Theme.text2 : Theme.text3).ui)
                .rotationEffect(.degrees(open ? 90 : 0)).offset(x: 1.5).frame(width: Columns.start).accessibilityHidden(true)
            Label10(part.title, color: over ? Theme.text : Theme.text2)
                .accessibilityLabel(part.title).accessibilityValue(open ? "Open" : "Folded").accessibilityAddTraits([.isHeader, .isButton]).accessibilityAction { turn() }
            if count > 0 { note("\(count)") } else if used { Circle().fill(Theme.accent.ui).frame(width: 5, height: 5).padding(.leading, 7).help("Something here was changed").accessibilityElement().accessibilityLabel("Changed") }
            if !share.isEmpty { note(share) }
            Spacer(minLength: 4)
            tools.disabled(locked)
        }
        .padding(.trailing, 7)
        .frame(width: columns.width, height: 28)
        .contentShape(Rectangle())
        .onTapGesture { turn() }
        .onHover { over = $0 }
        .contextMenu { MenuItems { desk.clip.map { menu($0) } ?? [] } }
        .help("⌥-click to \(open ? "fold" : "open") all")
    }

    private func note(_ t: String) -> some View { Text(t).font(Theme.digits(10, .medium).ui).foregroundStyle(Theme.text3.ui).padding(.leading, 6) }

    @ViewBuilder private var tools: some View {
        switch part {
        case .effects: AddEffectButton(desk: desk)
        case .masks:
            HStack(spacing: 0) {
                tool("rectangle", .rectangle, .rectangle, "Draw a rectangular mask on the picture. ⌥-click puts one in the middle")
                tool("circle", .ellipse, .ellipse, "Draw a round mask on the picture. ⌥-click puts one in the middle")
                IconButton("scribble.variable", "Draw a mask of any shape, point by point", on: desk.arms(.pen), size: 22, glyph: 11) { if let k = desk.clip { desk.arm(.pen, k) } }
            }
        case .blur: Switch(blurs) { on in desk.model.editClips("Motion Blur") { $0.motionBlur = on } }.environment(\.controlName, part.title).padding(.trailing, Columns.edge - 7)
            .help("Blurs the clip where it moves across the frame. For what moves inside a video, as in a speed ramp, there is the effect Real Motion Blur")
        default: if used, over { IconButton("arrow.uturn.backward", "Reset \(part.title)", size: 22, glyph: 10) { if let k = desk.clip { desk.reset(part, k) } } }
        }
    }

    private func tool(_ symbol: String, _ t: ViewerState.Tool, _ shape: Mask.Shape, _ help: String) -> some View {
        IconButton(symbol, help, on: desk.arms(t), size: 22, glyph: 11) {
            guard let k = desk.clip else { return }
            if Held.keys.contains(.option) { desk.model.addMask(shape, on: k.id) } else { desk.arm(t, k) }
        }
    }

    private func menu(_ k: Clip) -> [Menus.Item] {
        var out: [Menus.Item] = []
        if ![.texts, .effects, .masks].contains(part) { out += [.act("Reset \(part.title)", enabled: used) { desk.reset(part, k) }, .line] }
        if part == .effects, !k.effects.isEmpty {
            out += [.act("Turn All Off", on: false) { desk.model.editClips("Turn Effects Off") { for i in $0.effects.indices { $0.effects[i].enabled = false } } },
                    .act("Turn All On") { desk.model.editClips("Turn Effects On") { for i in $0.effects.indices { $0.effects[i].enabled = true } } },
                    .act("Save as Stack…", enabled: desk.model.stackable != nil) { desk.model.saveStack() },
                    .act("Remove All Effects") { desk.model.editClips("Remove Effects") { $0.effects = [] } }, .line]
        }
        return out + [.act(open ? "Fold" : "Open") { desk.fold(part.rawValue, !open) }, .act("Open All") { for p in Part.of(k.kind) { desk.fold(p.rawValue, true) } }, .act("Fold All") { for p in Part.of(k.kind) { desk.fold(p.rawValue, false) } }]
    }
}
