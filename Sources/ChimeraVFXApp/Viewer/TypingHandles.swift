import AppKit
import VFXCore
import VFXRender

/// Writing on the picture. A text view nobody sees takes the keys, so everything that belongs to typing works as everywhere on the
/// Mac: accents, input methods, moving by words, undo. The cursor and the selection are drawn here, between the real letters, also
/// when the text is turned, scaled or tilted.
@MainActor
final class TypingHandles: NSObject, StageHandles, NSTextViewDelegate {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }

    /// The text being written.
    private(set) var clip: ID?
    private var field: TypingField?
    /// It was made for this: when nothing is written, it goes again.
    private var fresh = false
    /// Everything until the end is one undo step.
    private var gesture = ""
    private var blink: Timer?
    private var lit = true
    /// Where the next click by `write(in:at:)` put the cursor.
    private var start: Vec2?
    /// The point that stays where it is while a text grows, and where in the text it lies: -1 is its left or upper edge, 0 the middle, 1 the right
    /// edge. nil: it grows around its middle.
    private struct Hold { var at: Vec2, x: Double, y: Double }
    private var hold: Hold?

    // MARK: Beginning and ending

    /// Makes a new text at a point of the frame and starts writing. Left of the middle its lines begin there, right of it they end there: it
    /// stays in the frame as long as it can.
    func write(at p: Vec2) {
        let part = Double(model.comp.width) / 6
        write(Hold(at: p, x: p.x < -part ? -1 : (p.x > part ? 1 : 0), y: 0), wrap: nil)
    }

    /// Makes a new text that fills a box from the top. It breaks into lines at the width of the box.
    func write(in b: StageBox) { write(Hold(at: Vec2(b.middle.x, b.low.y), x: 0, y: -1), wrap: b.size.x) }

    private func write(_ h: Hold, wrap: Double?) {
        hold = h
        var k = model.element("text"), made: ID?
        let id = model.compID
        k.props["text"] = Prop(.text(""))
        if h.x != 0 { k.props["align"] = Prop(.text(h.x < 0 ? "left" : "right")) }
        if let wrap { k.props["wrap"] = Prop(.number(wrap.rounded())) }
        k.start = model.comp.snapToFrame(StageScene.shown(model))
        gesture = view.gesture("typing")
        fresh = true
        model.edit("Add Text", gesture: gesture) { p in
            k.id = p.newID("c")
            let whole = p
            made = p.edit(id) { c in
                let put = Timeline.place(k, .free, in: &c), size = self.hang(put.id, 0, in: &c, of: whole)
                // More lines go below the first one, but around the middle of the frame.
                if h.y == 0, abs(h.at.y) >= 1, let size { self.hold = Hold(at: h.at - Vec2(0, size.y / 2), x: h.x, y: -1) }
                return put.id
            }
        }
        model.viewer.tool = .select
        guard let made else { return }
        model.select(made)
        model.viewer.typing = made
        follow()
    }

    /// Puts a text where its held point is again. Returns its size.
    @discardableResult private func hang(_ id: ID, _ t: Double, in c: inout Comp, of p: Project) -> Vec2? {
        guard let hold, let i = c.index(id) else { return nil }
        var k = c.clips[i]
        if k.prop("text").keyed(at: t, path: false).text.isEmpty { k.props["text"] = Prop(.text("|")) }
        let v = Evaluator(project: p, comp: c).values(k, at: t), size = TextDrawing.size(v), q = hold.at - TypingHandles.arm(Vec2(hold.x * size.x, hold.y * size.y) * 0.5, v)
        c.clips[i].props["position"] = Prop(.point(Vec2(q.x.rounded(), q.y.rounded())))
        return size
    }

    /// From where a text is put to a point of its picture, turned and scaled as it is.
    private static func arm(_ q: Vec2, _ v: ParamValues) -> Vec2 {
        let s = v.point("scale"), d = q - v.point("anchor"), x = d.x * s.x / 100, y = d.y * s.y / 100, a = v["rotation"] * .pi / 180
        return Vec2(x * cos(a) - y * sin(a), x * sin(a) + y * cos(a))
    }

    /// Lines that begin or end at a side still do when a text that is there already gets longer.
    private func held(_ k: Clip) -> Hold? {
        let s = view.scene, v = s.e.values(k, at: s.local(k)), size = TextDrawing.size(v)
        guard let x = ["left": -1.0, "right": 1][v.text("align")], v["wrap"] == 0, !k.prop("position").isAnimated, v["rotationX"] == 0, v["rotationY"] == 0, v["skew"] == 0 else { return nil }
        return Hold(at: v.point("position") + TypingHandles.arm(Vec2(x * size.x, -size.y) * 0.5, v), x: x, y: -1)
    }

    /// Goes on writing in a text, at the letter under a point.
    func write(in id: ID, at p: Vec2?) {
        model.viewer.tool = .select
        start = p
        model.viewer.typing = id
        follow()
    }

    /// Does what `viewer.typing` says: others set it too.
    func follow() {
        let want = model.viewer.typing
        if want != clip {
            if clip != nil { end() }
            if let want { begin(want) }
        } else if let id = clip, let f = field {
            // Undone, or changed by someone else.
            guard let k = model.comp.clip(id) else { end(); return }
            let t = model.value(PropRef(id, "text"), at: view.scene.local(k)).text
            if t != f.string, !f.hasMarkedText() { f.string = t }
        }
    }

    private func begin(_ id: ID) {
        guard let k = model.comp.clip(id), k.kind == .text, let w = view.window else { model.viewer.typing = nil; return }
        guard !model.unlocked([k]).isEmpty else { model.viewer.typing = nil; return }
        model.player.pause()
        // Nobody can write what can't be seen.
        if !isSeen(k, at: StageScene.shown(model)) { model.player.seek(k.showing) }
        if model.selection != [id] { model.select(id) }
        clip = id
        if !fresh { gesture = view.gesture("typing"); hold = held(k) }
        let f = TypingField(self)
        f.string = model.value(PropRef(id, "text"), at: view.scene.local(k)).text
        field = f
        view.addSubview(f)
        f.delegate = self
        w.makeFirstResponder(f)
        if let p = start, let i = index(at: p) { f.setSelectedRange(NSRange(location: i, length: 0)) } else { f.selectAll(nil) }
        start = nil
        rest()
        view.changed()
    }

    /// Whether a text can be read at that moment: it isn't on its way in or out, and hasn't rolled out of the frame.
    private func isSeen(_ k: Clip, at t: Double) -> Bool {
        let f = model.comp.frame, stands = k.settled(frame: f), half = model.comp.size * 0.5
        guard k.contains(t), t - k.start > stands.lowerBound - f / 2, t - k.start < stands.upperBound + f / 2 else { return false }
        guard let b = Rig(k, model.evaluator, time: t)?.corners.flatMap({ StageBox($0) }) else { return true }
        return b.low.x < half.x && b.high.x > -half.x && b.low.y < half.y && b.high.y > -half.y
    }

    /// Stops writing. An empty text that was made for it goes away without a trace.
    func end() {
        guard let id = clip else { return }
        let f = field
        if model.gesture == gesture, let s = f?.string, case let t = s.withoutEmptyEnd, t != s, !t.isEmpty { put(t) }
        clip = nil; field = nil
        blink?.invalidate(); blink = nil
        f?.delegate = nil
        let empty = f?.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true, c = model.compID
        if fresh, empty {
            if model.gesture == gesture { model.cancelGesture() } else { model.edit("Delete Text") { Timeline.remove([id], comp: c, in: &$0) } }
        } else {
            // Without letters nobody would find it again on the picture. (On the main lane it holds a place, and one that says other things at other times is still needed.)
            if empty, let k = model.comp.clip(id), k.lane != 0, k.props["text"]?.keys.isEmpty ?? true { model.edit("Delete Text", gesture: gesture) { Timeline.remove([id], comp: c, in: &$0) } }
            if model.gesture == gesture { model.endGesture() }
        }
        fresh = false; hold = nil
        if model.viewer.typing == id { model.viewer.typing = nil }
        if let f { if view.window?.firstResponder === f { view.window?.makeFirstResponder(view) }; f.removeFromSuperview() }
        view.changed()
    }

    // MARK: What is typed

    func textDidChange(_ n: Notification) {
        if let f = field { put(f.string) }
        rest()
    }

    private func put(_ t: String) {
        guard let id = clip, let k = model.comp.clip(id) else { return }
        let at = view.scene.local(k), c = model.compID, whole = view.scene.e.project
        model.edit(fresh ? "Add Text" : "Edit Text", gesture: gesture) { p in _ = p.edit(c) { c in
            guard let i = c.index(id) else { return }
            // The clip is called what it says, until someone gives it a name.
            let was = c.clips[i].prop("text").keyed(at: at, path: false).text
            if c.clips[i].name == "Text" || c.clips[i].name == TypingHandles.name(was) { c.clips[i].name = TypingHandles.name(t) }
            // Where it says different things one after the other, the one that shows is written, not another one put in.
            if let keys = c.clips[i].props["text"]?.keys, !keys.isEmpty {
                c.clips[i].props["text"]?.keys[keys.lastIndex { $0.t <= at + .sameTime } ?? 0].v = .text(t)
            } else { c.put(PropRef(id, "text"), .text(t), at: at) }
            self.hang(id, at, in: &c, of: whole)
        } }
    }

    static func name(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return line.isEmpty ? "Text" : (line.count > 40 ? line.prefix(39) + "…" : line)
    }

    func textViewDidChangeSelection(_ n: Notification) {
        if !steering { column = nil; anchor = nil }
        rest()
        view.redraw()
    }

    /// The focus went somewhere else.
    func textDidEndEditing(_ n: Notification) { end() }

    /// The cursor shows at once after each key, then blinks.
    private func rest() {
        lit = true
        blink?.invalidate()
        blink = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.lit.toggle(); self?.view.redraw() } }
    }

    // MARK: Moving the cursor between lines

    private var steering = false
    /// Where up and down started, and the fixed end of a selection they extend.
    private var column: Double?, anchor: Int?

    func textView(_ f: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): end()
        case #selector(NSResponder.moveUp(_:)): step(-1, false)
        case #selector(NSResponder.moveDown(_:)): step(1, false)
        case #selector(NSResponder.moveUpAndModifySelection(_:)): step(-1, true)
        case #selector(NSResponder.moveDownAndModifySelection(_:)): step(1, true)
        case #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)): side(false, false)
        case #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)): side(true, false)
        case #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)): side(false, true)
        case #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)): side(true, true)
        default: return false
        }
        return true
    }

    /// The end of the selection that moves.
    private func moving(_ r: NSRange, _ forward: Bool, _ extend: Bool) -> Int {
        if extend, let a = anchor { return a == r.location ? NSMaxRange(r) : r.location }
        return forward ? NSMaxRange(r) : r.location
    }

    private func go(to i: Int, _ r: NSRange, _ forward: Bool, _ extend: Bool) {
        steering = true
        defer { steering = false }
        guard extend else { anchor = nil; field?.setSelectedRange(NSRange(location: i, length: 0)); return }
        let a = anchor ?? (forward ? r.location : NSMaxRange(r))
        anchor = a
        field?.setSelectedRange(NSRange(location: min(a, i), length: abs(a - i)))
    }

    private func step(_ by: Int, _ extend: Bool) {
        guard let f = field, let v = letters(view.scene)?.values else { return }
        let r = f.selectedRange(), i = moving(r, by > 0, extend), c = TextDrawing.caret(v, at: i), x = column ?? Double(c.midX)
        let line = max(1, v["size"] * v.number("leading", 110) / 100)
        let n = TextDrawing.index(v, at: CGPoint(x: x, y: Double(c.midY) + Double(by) * line)), same = abs(TextDrawing.caret(v, at: n).midY - c.midY) < line * 0.3
        go(to: same ? (by < 0 ? 0 : (f.string as NSString).length) : n, r, by > 0, extend)
        column = x
    }

    private func side(_ end: Bool, _ extend: Bool) {
        guard let f = field, let v = letters(view.scene)?.values else { return }
        let r = f.selectedRange(), i = moving(r, end, extend), y = TextDrawing.caret(v, at: i).midY
        let row = TextDrawing.layout(v).filter { abs($0.rect.midY - y) < 1 }
        guard let a = row.map(\.range.location).min(), let last = row.max(by: { $0.range.location < $1.range.location }) else { return }
        // The new line itself, and the space a line was broken at, stay behind the cursor.
        let text = f.string as NSString, tail = NSMaxRange(last.range), z = tail > 0 && (text.substring(with: NSRange(location: tail - 1, length: 1)).first?.isWhitespace ?? false) && (last.rect.width == 0 || tail < text.length) ? tail - 1 : tail
        go(to: end ? z : a, r, end, extend)
        column = nil
    }

    // MARK: Between the letters and the picture

    private func letters(_ s: StageScene) -> (rig: Rig, values: ParamValues, size: Vec2)? {
        guard let id = clip, var k = s.comp.clip(id) else { return nil }
        // A text without letters has no size: something stands in for it, so the cursor has a place.
        if s.e.value(k, "text", at: s.local(k)).text.isEmpty { k.props["text"] = Prop(.text("|")) }
        guard let r = Rig(k, s.e, time: s.time) else { return nil }
        let v = s.e.values(k, at: s.local(k))
        return (r, v, TextDrawing.size(v))
    }

    private func index(at f: Vec2) -> Int? {
        guard let l = letters(view.scene), let q = l.rig.picture.under(f), let t = field?.string, !t.isEmpty else { return nil }
        return min((t as NSString).length, TextDrawing.index(l.values, at: CGPoint(x: q.x + l.size.x / 2, y: q.y + l.size.y / 2)))
    }

    /// The cursor's line on the view.
    private func cursor(_ i: Int, _ s: StageScene) -> (ViewPoint, ViewPoint)? {
        guard let l = letters(s) else { return nil }
        let c = TextDrawing.caret(l.values, at: i), plane = l.rig.picture
        // Without letters it stands where the first one will: in the middle, or in a box of a certain width at its side.
        let sides: [String: Double] = ["left": -0.5, "justify": -0.5, "right": 0.5], side = l.values["wrap"] > 0 ? sides[l.values.text("align")] ?? 0 : 0
        let x = field?.string.isEmpty ?? true ? side * l.size.x : Double(c.midX) - l.size.x / 2
        guard let a = plane.seen(Vec2(x, Double(c.minY) - l.size.y / 2)), let b = plane.seen(Vec2(x, Double(c.maxY) - l.size.y / 2)) else { return nil }
        return (s.map.view(a), s.map.view(b))
    }

    /// Where input methods put their list of characters.
    func place(of r: NSRange) -> NSRect {
        guard let (a, b) = cursor(r.location, view.scene), let w = view.window else { return .zero }
        let box = NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: max(1, abs(a.x - b.x)), height: max(1, abs(a.y - b.y)))
        return w.convertToScreen(view.convert(box, to: nil))
    }

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        guard let f = field, let l = letters(s) else { return }
        let plane = l.rig.picture
        if !f.string.isEmpty, let c = l.rig.corners { ink.path(c.map(s.map.view), closed: true, StageInk.color(Theme.accent, 0.55), ends: .square) }
        func quad(_ r: CGRect) -> [ViewPoint] {
            let low = Vec2(Double(r.minX) - l.size.x / 2, Double(r.minY) - l.size.y / 2)
            return StageBox(low, low + Vec2(Double(r.width), Double(r.height))).corners.compactMap { plane.seen($0).map(s.map.view) }
        }
        let r = f.selectedRange(), marked = f.markedRange()
        if r.length > 0 || marked.length > 0, !f.string.isEmpty {
            for x in TextDrawing.layout(l.values) {
                if NSIntersectionRange(x.range, r).length > 0 { ink.area(quad(x.rect.width > 0 ? x.rect : CGRect(x: x.rect.minX, y: x.rect.minY, width: x.rect.height * 0.2, height: x.rect.height)), StageInk.color(Theme.accent, 0.42)) }
                // What an input method is still putting together is underlined.
                if marked.length > 0, NSIntersectionRange(x.range, marked).length > 0 { let q = quad(x.rect); if q.count == 4 { ink.line(q[3], q[2], StageInk.bright, width: 1) } }
            }
        }
        if r.length == 0, lit, let (a, b) = cursor(r.location, s) { ink.line(a, b, StageInk.bright, width: 2, rim: 0.5) }
    }

    // MARK: The pointer

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        // A little around the text still belongs to it.
        if let c = letters(s)?.rig.corners?.map(s.map.view), BoxHandles.inside(p, c) || c.indices.contains(where: { p.distance(c[$0], c[($0 + 1) % 4]) < 12 }) {
            return StageGrip(id: "typing", cursor: .iBeam, quick: true, drag: { [weak self] in self?.pick($0) })
        }
        return StageGrip(id: "elsewhere", cursor: .arrow, quick: true, drag: { [weak self] _ in self?.end(); return nil })
    }

    /// Clicks put the cursor, drags select; twice for words, three times for all of it.
    private func pick(_ press: StagePress) -> StageDrag? {
        guard let f = field, let i = index(at: press.at) else { return nil }
        let by: NSSelectionGranularity = press.count == 1 ? .selectByCharacter : (press.count == 2 ? .selectByWord : .selectByParagraph), from = press.flags.contains(.shift) ? f.selectedRange().location : i
        func select(_ to: Int) { f.setSelectedRange(f.selectionRange(forProposedRange: NSRange(location: min(from, to), length: abs(to - from)), granularity: by)) }
        select(i)
        return StageDrag(move: { [weak self] to, _ in if let n = self?.index(at: to) { select(n) } }, cursor: .iBeam)
    }
}

/// Takes the keys while text is written on the picture. Nothing of it can be seen.
final class TypingField: NSTextView {
    private weak var owner: TypingHandles?
    // Made by hand: a text view keeps its storage only when something holds on to it.
    private let words = NSTextStorage()
    /// Undo takes back letters while writing; afterwards all of it is one step of the project.
    private let steps = UndoManager()
    override var undoManager: UndoManager? { steps }

    init(_ owner: TypingHandles) {
        let c = NSTextContainer(size: NSSize(width: 1e6, height: 1e6)), l = NSLayoutManager()
        words.addLayoutManager(l)
        l.addTextContainer(c)
        self.owner = owner
        super.init(frame: NSRect(x: 0, y: 0, width: 4, height: 4), textContainer: c)
        isRichText = false; importsGraphics = false; allowsUndo = true; drawsBackground = false
        isHorizontallyResizable = false; isVerticallyResizable = false
        isContinuousSpellCheckingEnabled = false; isAutomaticSpellingCorrectionEnabled = false; isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false; isAutomaticTextCompletionEnabled = false; isAutomaticLinkDetectionEnabled = false; isGrammarCheckingEnabled = false
        alphaValue = 0
        setAccessibilityLabel("Text on the picture")
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func firstRect(forCharacterRange r: NSRange, actualRange: NSRangePointer?) -> NSRect { owner?.place(of: r) ?? .zero }
    /// ⌘Return ends it.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard [36, 76].contains(e.keyCode), e.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: e) }
        owner?.end()
        return true
    }
}
