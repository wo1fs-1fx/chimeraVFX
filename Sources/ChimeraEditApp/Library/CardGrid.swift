import AppKit
import EditCore
import EditRender
import SwiftUI

/// The grid in SwiftUI.
struct CardGridHost: NSViewRepresentable {
    let state: LibraryState
    func makeNSView(context: Context) -> CardGrid {
        #if DEBUG
        if Saved.testing { return DrivenGrid(state) }
        #endif
        return CardGrid(state)
    }
    func updateNSView(_ v: CardGrid, context: Context) {}
    static func dismantleNSView(_ v: CardGrid, coordinator: ()) { v.sheet.close() }
}

/// Shelves of cards that scroll. Only what is on screen exists as layers, and only that gets pictures.
@MainActor
class CardGrid: NSScrollView {
    let sheet: CardSheet

    init(_ s: LibraryState) {
        sheet = CardSheet(s)
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        scrollerKnobStyle = .light
        autohidesScrollers = true
        verticalScrollElasticity = .allowed
        horizontalScrollElasticity = .none
        automaticallyAdjustsContentInsets = false
        documentView = sheet
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(sheet, selector: #selector(CardSheet.scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
        NotificationCenter.default.addObserver(sheet, selector: #selector(CardSheet.endGlide), name: NSScrollView.willStartLiveScrollNotification, object: self)
        NotificationCenter.default.addObserver(sheet, selector: #selector(CardSheet.scrolledByHand), name: NSScrollView.didLiveScrollNotification, object: self)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    override func tile() {
        super.tile()
        sheet.widthChanged()
    }
    override func setFrameSize(_ s: NSSize) {
        let more = s.height - frame.height
        super.setFrameSize(s)
        sheet.grew(by: more)
    }
    /// The person's setting for scroll bars that always show would take room from the cards.
    override var scrollerStyle: NSScroller.Style { get { .overlay } set { super.scrollerStyle = .overlay } }
}

#if DEBUG
/// The system scrolls in time with the display, and test runs have none: here every event scrolls at once.
@MainActor
private final class DrivenGrid: CardGrid {
    override func scrollWheel(with e: NSEvent) {
        let most = max(0, sheet.frame.height - contentView.bounds.height)
        sheet.scroll(NSPoint(x: 0, y: min(most, max(0, contentView.bounds.minY - e.scrollingDeltaY))))
        sheet.scrolledByHand()
    }
}
#endif

/// What the grid scrolls: titles and cards.
@MainActor
final class CardSheet: NSView, KeyTaker {
    struct Slot { let card: Card; let shelf: Int; let frame: CGRect }
    private struct Head { let shelf: Int; let layer: CALayer; let y: CGFloat }
    nonisolated static let edge: CGFloat = 10, gap: CGFloat = 8, head: CGFloat = 28

    let state: LibraryState
    let own: OwnPicture
    let live: LivePreview
    let files: FilePictures
    private var watchers: [Watcher] = []
    private var shown: LibraryState.Page
    var shelves: [CardShelf] { shown.shelves }
    private(set) var slots: [Slot] = []
    private var starts: [(id: String, y: CGFloat)] = []
    private var places: [String: Int] = [:]
    private(set) var columns = 2
    private var faces: [String: CardFace] = [:]
    private var spare: [CardFace] = []
    private var heads: [Head] = []
    /// Where each tab was scrolled to.
    private var spots: [LibraryState.Tab: CGFloat] = [:]
    private var width: CGFloat = 0
    /// The card under the pointer.
    private(set) var over: String?
    var field: RenameField?
    /// What VoiceOver found, until something changes. (CardGrid+Spoken.swift)
    var spoken: [NSAccessibilityElement]?

    init(_ s: LibraryState) {
        state = s
        own = OwnPicture(s)
        live = LivePreview(s, own)
        files = FilePictures(s)
        shown = .init(tab: s.tab)
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        s.thumbs.arrived = { [weak self] key, i in self?.arrived(key, i) }
        own.changed = { [weak self] in self?.redraw() }
        files.arrived = { [weak self] id in self?.fileArrived(id) }
        watchers = [
            Watcher { [weak self] in guard let self else { return }; self.show(self.state.page) },
            Watcher { [weak self] in guard let self else { return }; _ = self.state.picked; self.dressAll(); NSAccessibility.post(element: self, notification: .selectedChildrenChanged) },
            Watcher { [weak self] in guard let self else { return }; _ = (self.state.favorites, self.state.model.parts); self.dressAll() },
            Watcher { [weak self] in guard let self else { return }; _ = self.state.missing; _ = self.state.model.searching; self.dressAll() },
            // Files that are other ones now get new pictures.
            Watcher { [weak self] in guard let self, self.state.model.files.changes > 0 else { return }; self.files.askAgain(); self.wish() },
            Watcher { [weak self] in guard let self else { return }; _ = (self.state.own, self.state.presets, self.state.meant); self.redraw() },
            Watcher { [weak self] in guard let self, let j = self.state.jump else { return }; self.go(to: j.shelf) },
            Watcher { [weak self] in guard let self else { return }; let on = self.state.model.player.playing || !self.state.model.seen; self.state.thumbs.resting = on },
            // Later, so it isn't told about every other change of the selection too.
            Watcher { [weak self] in guard let self, self.state.used > 0 else { return }; DispatchQueue.main.async { [weak self] in self?.wasUsed() } },
            Watcher { [weak self] in guard let self else { return }; self.look(at: self.state.glance) },
        ]
        s.reveal = { [weak self] in self?.reveal($0) }
        s.look = { [weak self] id, t in
            guard let self else { return }
            if let t { self.files.point(id, self.face(of: id), at: t) } else { self.files.leave() }
        }
        s.play = { [weak self] id in if let self { if let id { self.files.toggle(id, self.face(of: id)) } else { self.files.stop() } } }
        s.model.looked = { [weak self] e in self?.look(e) ?? false }
        s.takeKeys = { [weak self] in if let self { self.window?.makeFirstResponder(self) } }
        s.focusGrid = { [weak self] in
            guard let self else { return }
            self.state.takeKeys()
            if let c = self.state.lead { self.reveal(c.id) } else if let first = self.slots.first(where: { $0.frame.minY >= self.view.minY }) { self.state.pick([first.card.id]) }
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    func close() {
        watchers.forEach { $0.stop() }
        live.leave()
        files.stop()
        files.leave()
        state.model.looked = nil
        endGlide()
        NotificationCenter.default.removeObserver(self)
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    private var clip: NSClipView? { enclosingScrollView?.contentView }
    private var view: CGRect { clip?.documentVisibleRect ?? .zero }
    private var density: CGFloat { window?.backingScaleFactor ?? 2 }

    // MARK: Layout

    func widthChanged() {
        let w = clip?.bounds.width ?? 0
        guard w > 40, abs(w - width) > 0.5 else { return }
        width = w
        keepingPlace(hand: true) { arrange() }
    }

    private func show(_ p: LibraryState.Page) {
        guard p != shown || starts.isEmpty else { return }
        let same = p.tab == shown.tab && p.searching == shown.searching && !starts.isEmpty
        if same, !p.searching {
            let others = p.shelves.map(\.id) != shown.shelves.map(\.id)
            if others { room = state.chipRoom }
            keepingPlace(hand: others) { shown = p; arrange() }
            return noteShelf()
        }
        if !shown.searching { spots[shown.tab] = view.minY }
        rest()
        if !same { for (_, f) in faces { put(away: f) }; faces = [:] }
        shown = p
        folded = false
        state.foldedChips = false
        room = nil
        arrange()
        // Where it was left, or at the shelf it was left at the last time the app was open. A search starts at the top with every letter.
        let saved = Saved.text("shelf." + p.tab.rawValue, ""), y = p.searching ? 0 : (spots[p.tab] ?? starts.first { $0.id == saved }?.y ?? 0)
        scroll(NSPoint(x: 0, y: min(y, max(0, frame.height - (clip?.bounds.height ?? 0)))))
        tile()
        noteShelf()
        // The rest of the tab comes when nothing else is to do. (Test runs share the Mac with others.)
        if !Saved.testing, !p.searching { state.thumbs.stock(slots.compactMap { s in wish(for: s.card).map { _ in Thumbs.Wish(item: s.card.item, backdrop: .scene, stamp: s.card.stamp) } }) }
    }

    /// Works out where everything goes.
    private func arrange() {
        guard width > 40 else { return }
        let room = width - CardSheet.edge * 2
        columns = min(max(Int((room / 150).rounded()), 2), 4)
        slots = []; starts = []; places = [:]; spoken = nil
        for h in heads { h.layer.removeFromSuperlayer() }
        heads = []
        // A title brings its own air.
        var y: CGFloat = shelves.first?.title.isEmpty ?? false ? 10 : 2
        for (n, s) in shelves.enumerated() {
            starts.append((s.id, n == 0 ? 0 : y))
            if !s.title.isEmpty {
                heads.append(Head(shelf: n, layer: title(s, y), y: y))
                y += CardSheet.head
            }
            let across: Int, size: CGSize, gap: CGFloat, down: CGFloat
            switch s.shape {
            case .cards:
                // Grades are compared with each other: more of them at once, and a mood of three is one row.
                across = shown.tab == .looks ? columns + 1 : columns; gap = CardSheet.gap; down = 6
                let w = ((room - gap * CGFloat(across - 1)) / CGFloat(across)).rounded(.down)
                size = CGSize(width: w, height: (w * 9 / 16).rounded() + CardFace.caption)
            case .tiles:
                gap = 6; down = 6
                across = max(3, Int((room + gap) / 66))
                size = CGSize(width: ((room - gap * CGFloat(across - 1)) / CGFloat(across)).rounded(.down), height: 48)
            case .rows: across = 1; gap = 0; down = 1; size = CGSize(width: room + 8, height: 34)
            }
            // Only a glance at what was used lately.
            let cards = s.id == "recent" ? Array(s.cards.prefix(columns == 2 ? 4 : columns)) : s.cards
            let left = s.shape == .rows ? CardSheet.edge - 4 : CardSheet.edge
            for (i, c) in cards.enumerated() {
                let row = CGFloat(i / across), column = CGFloat(i % across)
                places[c.id] = slots.count
                slots.append(Slot(card: c, shelf: n, frame: CGRect(x: left + column * (size.width + gap), y: y + row * (size.height + down), width: size.width, height: size.height)))
            }
            y += CGFloat((cards.count + across - 1) / across) * (size.height + down) + 8
        }
        let height = max(y, 1)
        if frame.size != NSSize(width: width, height: height) { setFrameSize(NSSize(width: width, height: height)) }
    }

    private func title(_ s: CardShelf, _ y: CGFloat) -> CALayer {
        let row = QuietLayer(), icon = QuietLayer(), words = Words()
        row.frame = CGRect(x: CardSheet.edge, y: y, width: width - CardSheet.edge * 2, height: CardSheet.head)
        icon.contentsScale = density
        icon.contentsGravity = .left
        icon.contents = Glyphs.image(s.symbol, 10, Theme.text3, weight: .semibold, scale: density)
        icon.frame = CGRect(x: 0, y: 7, width: 16, height: 12)
        words.contentsScale = density
        let t = NSMutableAttributedString(string: s.title, attributes: [.font: Theme.font(12, 640), .foregroundColor: Theme.text])
        if s.id != "recent", s.cards.count > 1 { t.append(NSAttributedString(string: "  \(s.cards.count)", attributes: [.font: Theme.digits(10.5), .foregroundColor: Theme.text3])) }
        if !s.note.isEmpty { t.append(NSAttributedString(string: "   \(s.note)", attributes: [.font: Theme.font(11, 450), .foregroundColor: Theme.text3])) }
        words.string = t
        words.frame = CGRect(x: 18, y: 6, width: row.frame.width - 18, height: 17)
        row.addSublayer(icon)
        row.addSublayer(words)
        layer?.insertSublayer(row, at: 0)
        return row
    }
    private final class Words: CATextLayer { override func action(forKey event: String) -> CAAction? { nil } }

    /// Changes the layout without moving what people are looking at: the first card in view, or with `hand` the one they point at or work with.
    /// (The first thing that is used brings the shelf "Recent" to the top: the card that was clicked mustn't jump away from the pointer.)
    private func keepingPlace(hand: Bool = false, _ change: () -> Void) {
        let v = view, lead = holdsFocus ? slot(state.picked.last) : nil
        var marks = hand ? [slotUnderPointer, lead].compactMap { $0 }.filter { v.intersects($0.frame) } : []
        // At the very top new things may push the others down: they are there to be seen.
        if v.minY > 4 || !marks.isEmpty { marks += slots[slots(from: v.minY + 4, to: v.maxY)] }
        change()
        if let m = marks.first(where: { places[$0.card.id] != nil }), let i = places[m.card.id] { scroll(NSPoint(x: 0, y: max(0, slots[i].frame.minY - (m.frame.minY - v.minY)))) }
        rest()
        tile()
    }

    // MARK: Faces

    /// The slots that touch a stretch of the sheet.
    private func slots(from a: CGFloat, to b: CGFloat) -> Range<Int> {
        var lo = 0, hi = slots.count
        while lo < hi { let m = (lo + hi) / 2; if slots[m].frame.maxY < a { lo = m + 1 } else { hi = m } }
        var end = lo
        while end < slots.count, slots[end].frame.minY <= b { end += 1 }
        return lo..<end
    }

    /// Gives a face to every card near the screen, and takes it from the others.
    private func tile() {
        let v = view
        guard v.height > 1, width > 40 else { return }
        let near = slots(from: v.minY - 260, to: v.maxY + 260), ids = Set(near.map { slots[$0].card.id })
        for (id, f) in faces where !ids.contains(id) { put(away: f); faces[id] = nil }
        let scale = density
        for i in near {
            let s = slots[i], shape = shelves[s.shelf].shape
            let f = faces[s.card.id] ?? take()
            faces[s.card.id] = f
            f.show(s.card, shape, in: s.frame, scale: scale)
            dress(f, s.card)
            fill(f, s.card)
        }
        wish()
    }

    private func take() -> CardFace {
        if let f = spare.popLast() { f.root.isHidden = false; return f }
        let f = CardFace()
        layer?.addSublayer(f.root)
        return f
    }
    private func put(away f: CardFace) {
        f.rest()
        f.show(nil)
        f.root.isHidden = true
        spare.append(f)
    }

    func face(_ id: String?) -> CardFace? { id.flatMap { faces[$0] } }
    /// The card of a file, while it is near the screen.
    private func face(of file: ID) -> CardFace? { faces.values.first { $0.card?.item == .media(file) } }
    func slot(_ id: String?) -> Slot? { id.flatMap { places[$0] }.map { slots[$0] } }

    private func dress(_ f: CardFace, _ c: Card) {
        f.chosen = state.picked.contains(c.id)
        f.focused = holdsFocus
        f.favorite = state.isFavorite(c.item)
        if case .media(let id) = c.item { f.missing = state.missing.contains(id); f.marks = shelves.isEmpty ? [] : files.used(id); f.part = files.part(id) } else { f.missing = false; f.marks = []; f.part = nil }
    }
    func dressAll() { for f in faces.values { if let c = f.card { dress(f, c) } } }

    private func wish(for c: Card) -> Thumbs.Wish? {
        switch c.item {
        case .media, .element: return nil
        // (Transitions need two pictures that are easy to tell apart.)
        case .title, .generator, .transition: return .init(item: state.item(c), backdrop: .scene, stamp: c.stamp)
        default: return .init(item: state.item(c), backdrop: state.own ? own.backdrop : .scene, stamp: c.stamp)
        }
    }

    /// The picture a card has at hand.
    private func fill(_ f: CardFace, _ c: Card) {
        if case .media(let id) = c.item { f.show(files.poster(id), fading: false) } else if let w = wish(for: c), let i = state.thumbs.picture(w) { f.show(i, fading: f.picture != nil) }
    }

    /// Asks for the pictures that are missing on screen, from the top; then for a screen below and one above, so they are there on arrival.
    private func wish() {
        let v = view, h = v.height
        var list: [Thumbs.Wish] = [], media: [ID] = []
        for (from, to) in [(v.minY, v.maxY), (v.maxY, v.maxY + h), (v.minY - h, v.minY)] {
            for i in slots(from: from, to: to) {
                let c = slots[i].card
                if case .media(let id) = c.item { media.append(id) } else if let w = wish(for: c), state.thumbs.picture(w) == nil, !list.contains(w) { list.append(w) }
            }
        }
        state.thumbs.want(list)
        files.want(media)
    }

    private func arrived(_ key: String, _ i: CGImage) {
        for f in faces.values { if let c = f.card, wish(for: c)?.key == key { f.show(i, fading: true) } }
    }
    private func fileArrived(_ id: ID) {
        for f in faces.values { if let c = f.card, c.item == .media(id) { f.show(files.poster(id), fading: true); f.marks = files.used(id) } }
    }

    /// Other pictures for the same cards: another clip, another preset. The old ones stay until the new ones are there.
    private func redraw() {
        for f in faces.values { if let c = f.card { fill(f, c) } }
        wish()
    }

    /// A preset in the strip below has the pointer.
    private func look(at g: LibraryState.Glance?) {
        guard let g, let s = slot(g.card), let f = face(g.card) else { live.leave(); return }
        live.show(s.card, s.card.item.with(preset: g.preset), f)
    }

    private func wasUsed() {
        live.spend()
        face(state.picked.last)?.flash()
        // Type, Return, Space: what a search found can be played and taken back right away. The field would keep Space and ⌘Z for itself.
        if state.typing { state.takeKeys() }
    }

    // MARK: Scrolling

    private var settling: DispatchWorkItem?

    @objc func scrolled() {
        rest()
        tile()
        noteShelf()
        // The pointer hasn't moved, but another card lies under it now.
        settling?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.foldChips(); self?.lookUnderPointer() } }
        settling = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: w)
    }

    // The chips above rest in one row while people scroll through the cards of a low library.
    private var byHand = false, folded = false
    @objc func scrolledByHand() { byHand = true }

    /// When it is quiet again, so nothing moves while the fingers do.
    private func foldChips() {
        guard byHand else { return }
        byHand = false
        guard state.allChips, !shown.searching, state.chipRoom > 21 else { return }
        if state.foldedChips ? view.minY < 2 : view.height < 420 && view.minY > state.chipRoom + 8 { state.foldedChips.toggle() }
    }

    /// How much room the chips had before there were others. (The one for “Recent” may begin another row.)
    private var room: CGFloat?

    /// The grid grew or shrank at its upper edge because the chips did: the cards stay where they are.
    fileprivate func grew(by d: CGFloat) {
        guard d != 0, folded != state.foldedChips || room ?? state.chipRoom != state.chipRoom else { return }
        folded = state.foldedChips
        room = nil
        if view.minY > 2 { scroll(NSPoint(x: 0, y: max(0, view.minY - d))) }
    }

    /// Which shelf is at the top: its chip is lit.
    private func noteShelf() {
        guard !gliding else { return }
        let y = view.minY + 30, atEnd = view.maxY >= frame.height - 2 && view.minY > 2
        var now = starts.last { $0.y <= y }?.id ?? starts.first?.id
        // The last shelves can't reach the top: at the end the one that was clicked stays lit.
        if atEnd, let c = state.current, let s = starts.first(where: { $0.id == c }), s.y >= view.minY { now = c }
        guard now != state.current else { return }
        state.current = now
        if !shown.searching { Saved.set("shelf." + shown.tab.rawValue, now) }
    }

    /// Scrolling by itself, after a click on a chip.
    private var glide: Timer?
    private var gliding: Bool { glide != nil }

    private func go(to shelf: String) {
        guard let s = starts.first(where: { $0.id == shelf }), let clip else { return }
        let from = Double(view.minY), to = Double(min(s.y, max(0, frame.height - clip.bounds.height)))
        endGlide()
        if !shown.searching { Saved.set("shelf." + shown.tab.rawValue, shelf) }
        let began = CACurrentMediaTime(), length = min(0.42, 0.18 + abs(to - from) / 9000)
        guard abs(to - from) > 1 else { return }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] t in MainActor.assumeIsolated {
            guard let self else { t.invalidate(); return }
            let u = min(1, (CACurrentMediaTime() - began) / length), k = 1 - pow(1 - u, 3)
            self.scroll(NSPoint(x: 0, y: (from + (to - from) * k).rounded()))
            if u >= 1 { self.endGlide() }
        } }
        glide = t
        RunLoop.main.add(t, forMode: .common)
    }
    @objc func endGlide() { glide?.invalidate(); glide = nil }

    /// Scrolls just enough to show a card.
    func reveal(_ id: String) {
        guard let s = slot(id), let start = starts.first(where: { $0.id == shelves[s.shelf].id })?.y else { return }
        // The first row brings the title of its shelf along, and the first shelf everything above it.
        let top = s.frame.minY < start + CardSheet.head + 14 ? (s.shelf == 0 ? 0 : start) : s.frame.minY - 8
        scrollToVisible(NSRect(x: 0, y: top, width: 1, height: s.frame.maxY + 8 - top))
    }

    // MARK: The pointer

    /// Lets go of what the pointer was doing.
    func rest() {
        if let f = face(over) { f.over = false; f.rest() }
        over = nil
        live.leave()
        files.leave()
    }

    func slot(at p: NSPoint) -> Slot? { slots[slots(from: p.y, to: p.y)].first { $0.frame.contains(p) } }

    func point(at p: NSPoint) {
        guard visibleRect.contains(p), let s = slot(at: p), let f = faces[s.card.id] else { rest(); return }
        let along: CGFloat = p.x - s.frame.minX - f.frame.minX, x = min(max(along / max(1, f.frame.width), 0), 1)
        if over != s.card.id {
            rest()
            over = s.card.id
            f.over = true
            toolTip = [s.card.name, s.card.about.typeset].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        if case .media(let id) = s.card.item { files.point(id, f, at: Double(x) * (state.file(s.card.item)?.duration ?? 0)) } else if case .element = s.card.item {} else { live.enter(s.card, f, at: x) }
    }

    private func lookUnderPointer() { if let p = pointer { point(at: p) } }

    /// Where the pointer is, when it is over the cards.
    private var pointer: NSPoint? {
        guard let w = window, w.isKeyWindow else { return nil }
        let p = convert(w.mouseLocationOutsideOfEventStream, from: nil)
        return view.contains(p) ? p : nil
    }
    private var slotUnderPointer: Slot? { pointer.flatMap { slot(at: $0) } }

    override func mouseMoved(with e: NSEvent) { point(at: convert(e.locationInWindow, from: nil)) }
    override func mouseExited(with e: NSEvent) { rest() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); if window != nil { arrange(); tile() } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { tile() } }

    // MARK: Focus

    var holdsFocus = false
    private var outside: Any?
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool {
        holdsFocus = true
        dressAll()
        // A click anywhere else takes the keys back, also where nothing accepts the focus.
        outside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            if let self, e.window === self.window, let c = self.panel, !c.bounds.contains(c.convert(e.locationInWindow, from: nil)) { self.window?.makeFirstResponder(nil) }
            return e
        }
        return true
    }
    override func resignFirstResponder() -> Bool {
        holdsFocus = false
        if let o = outside { NSEvent.removeMonitor(o); outside = nil }
        dressAll()
        return true
    }

    /// The whole library.
    private var panel: NSView? {
        var v: NSView? = self
        while let up = v?.superview, !(up is NSSplitView) { v = up }
        return v
    }

    // What clicks, keys and drags do is in CardGrid+Input.swift.
    var pressed: (at: NSPoint, card: String)?
    var dragging = false
}
