import AppKit
import VFXAgent
import VFXCore
import VFXRender

// What clicks, keys, drags and the right-click menu do in the grid.

extension CardSheet {
    // MARK: Clicks

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), f = e.modifierFlags
        window?.makeFirstResponder(self)
        pressed = nil
        guard let s = slot(at: p) else { state.pick([]); return }
        if let star = face(s.card.id)?.starFrame, star.offsetBy(dx: s.frame.minX, dy: s.frame.minY).contains(p) { state.favor(s.card.item); return }
        // The first click may have made room for the strip below and moved the cards: the second one still means the same card.
        if e.clickCount == 2 { files.stop(); if let c = state.lead { use(c) }; return }
        let id = s.card.id, now = state.picked
        if s.card.isFile, f.contains(.command) {
            state.pick(now.contains(id) ? now.filter { $0 != id } : now + [id])
        } else if s.card.isFile, f.contains(.shift), let from = now.last, let a = index(from), let b = index(id) {
            let range = slots[min(a, b)...max(a, b)].filter(\.card.isFile).map(\.card.id)
            state.pick(now.filter { !range.contains($0) } + range.filter { $0 != id } + [id])
        } else if !(now.contains(id) && now.count > 1) { state.pick([id]) }
        pressed = (p, id)
    }

    override func mouseDragged(with e: NSEvent) {
        guard let from = pressed, !dragging else { return }
        let p = convert(e.locationInWindow, from: nil)
        guard hypot(p.x - from.at.x, p.y - from.at.y) > 4, let s = slot(from.card) else { return }
        drag(s, from: from.at, e)
    }

    override func mouseUp(with e: NSEvent) {
        // A click on one of several selected files leaves only that one.
        if let id = pressed?.card, state.picked.count > 1, e.modifierFlags.intersection([.command, .shift]).isEmpty { state.pick([id]) }
        pressed = nil
    }

    /// Puts a card where it belongs. Several selected files go in one after another.
    func use(_ c: Card) {
        if c.isFile { state.place(.append) } else { state.use(c) }
    }

    // MARK: Keys

    func index(_ id: String?) -> Int? { slots.firstIndex { $0.card.id == id } }

    func take(_ e: NSEvent) -> Bool {
        let shift = e.modifierFlags.contains(.shift)
        guard !e.modifierFlags.contains(.option), !slots.isEmpty else { return false }
        switch Int(e.keyCode) {
        case 123: step(-1, 0, shift)
        case 124: step(1, 0, shift)
        case 125: step(0, 1, shift)
        case 126: step(0, -1, shift)
        case 115: go(to: 0, shift)
        case 119: go(to: slots.count - 1, shift)
        case 36, 76: if let c = state.lead { use(c) } else { return false }
        case 49:
            guard let c = state.lead, case .media(let id) = c.item, let f = face(c.id) else { return false }
            if files.playing { files.stop() } else { files.toggle(id, f) }
        case 53:
            // One thing at a time: what plays here, what is selected here, and only then what is selected on the timeline.
            if files.playing { files.stop() } else if !state.picked.isEmpty { rest(); state.pick([]) } else { window?.makeFirstResponder(nil); return false }
        case 51, 117: if state.lead?.isFile ?? false { state.model.remove(files: Set(state.pickedFiles)); return true } else { return false }
        default: return put(e.charactersIgnoringModifiers?.lowercased())
        }
        return true
    }

    /// The keys that put the selected files on the timeline.
    private func put(_ key: String?) -> Bool {
        guard state.lead?.isFile ?? false else { return false }
        switch key {
        case "e": state.place(.append)
        case "q": state.place(.free)
        case "w": state.place(.insert)
        case "d": state.place(.overwrite)
        case "r": state.replace()
        default: return false
        }
        return true
    }

    /// Keys for the file people look at, wherever the focus is and without a click: the viewer shows it large. And the four ways to put the
    /// chosen files on the timeline: the strip below the cards names their keys, so they do that also after a click into the timeline.
    func look(_ e: NSEvent) -> Bool {
        let m = state.model, key = e.charactersIgnoringModifiers?.lowercased()
        guard e.modifierFlags.isDisjoint(with: [.shift, .option, .command, .control]) else { return false }
        guard !m.player.playing, let now = files.now, let c = slots.first(where: { $0.card.item == .media(now.id) })?.card else { return m.panels.showLibrary && key != "r" && put(key) }
        switch key {
        case " ": if let f = face(c.id) { files.toggle(now.id, f) }
        case "i", "o": m.mark(now.id, start: key == "i", at: now.time)
        case "x": if m.parts[now.id] == nil { return false }; m.parts[now.id] = nil
        case "e", "q", "w", "d", "r":
            if !state.picked.contains(c.id) { state.pick([c.id]) }
            return put(key)
        default: return false
        }
        return true
    }

    /// Moves the selection to the next card in a direction; from shelf to shelf up and down.
    private func step(_ dx: Int, _ dy: Int, _ extending: Bool) {
        guard let i = index(state.picked.last) else { go(to: slots.firstIndex { $0.frame.minY >= visibleRect.minY } ?? 0, false); return }
        if dx != 0 { go(to: min(max(i + dx, 0), slots.count - 1), extending); return }
        let from = slots[i].frame
        // The nearest card in the next row that isn't empty.
        let rows = slots.indices.filter { dy > 0 ? slots[$0].frame.minY > from.midY : slots[$0].frame.maxY < from.midY }
        guard let y = dy > 0 ? rows.map({ slots[$0].frame.minY }).min() : rows.map({ slots[$0].frame.minY }).max() else { return }
        let row = rows.filter { slots[$0].frame.minY == y }
        if let to = row.min(by: { abs(slots[$0].frame.midX - from.midX) < abs(slots[$1].frame.midX - from.midX) }) { go(to: to, extending) }
    }

    private func go(to i: Int, _ extending: Bool) {
        guard slots.indices.contains(i) else { return }
        let c = slots[i].card
        files.stop()
        if extending, c.isFile, state.lead?.isFile ?? false { state.pick(state.picked.filter { $0 != c.id } + [c.id]) } else { state.pick([c.id]) }
        reveal(c.id)
    }

    /// Select All means the files, while they have the keys. Among effects it stays with the clips, for something to be put on all of them.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .shift, .option, .control]), files = slots.filter(\.card.isFile).map(\.card.id)
        guard window?.firstResponder === self, f == .command, e.charactersIgnoringModifiers == "a", !files.isEmpty else { return super.performKeyEquivalent(with: e) }
        state.pick(files)
        return true
    }

    // MARK: Dragging out

    private func drag(_ s: Slot, from p: NSPoint, _ e: NSEvent) {
        let cards = state.picked.contains(s.card.id) ? state.pickedCards : [s.card]
        dragging = true
        rest()
        files.stop()
        // Not the system's drag in test runs: it would follow the person's pointer.
        guard !Saved.testing else { print("driver: dragging \(cards.map(\.item.key))"); dragging = false; pressed = nil; return }
        let item = NSDraggingItem(pasteboardWriter: Dragged.writer(cards.map { state.item($0) }))
        let image = stack(cards) ?? NSImage(size: NSSize(width: 80, height: 45))
        item.setDraggingFrame(NSRect(x: p.x - image.size.width / 2, y: p.y - image.size.height / 2, width: image.size.width, height: image.size.height), contents: image)
        let session = beginDraggingSession(with: [item], event: e, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        for c in cards where !c.isFile { state.note(c.item) }
    }

    /// Up to three pictures on top of each other, with the number of files.
    private func stack(_ cards: [Card]) -> NSImage? {
        let pictures = cards.prefix(3).compactMap { face($0.id)?.dragImage() }
        guard let first = pictures.first else { return nil }
        guard cards.count > 1 else { return first }
        let size = NSSize(width: first.size.width + 16, height: first.size.height + 16)
        return NSImage(size: size, flipped: false) { _ in
            for (i, p) in pictures.enumerated().reversed() { p.draw(in: NSRect(x: CGFloat(i) * 6, y: size.height - first.size.height - CGFloat(i) * 6, width: p.size.width, height: p.size.height)) }
            let n = NSAttributedString(string: "\(cards.count)", attributes: [.font: Theme.digits(11, .semibold), .foregroundColor: Theme.accentInk]), w = max(18, n.size().width + 10)
            let r = NSRect(x: size.width - w, y: 0, width: w, height: 18)
            Theme.accent.setFill()
            NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
            n.draw(at: NSPoint(x: r.midX - n.size().width / 2, y: r.midY - n.size().height / 2))
            return true
        }
    }

    // MARK: The right-click menu

    override func menu(for e: NSEvent) -> NSMenu? {
        guard let s = slot(at: convert(e.locationInWindow, from: nil)) else { return nil }
        window?.makeFirstResponder(self)
        if !state.picked.contains(s.card.id) { state.pick([s.card.id]) }
        rest()
        let m = NSMenu()
        for i in s.card.isFile ? fileItems(s.card) : items(s.card) { m.addItem(i) }
        return m
    }

    private func items(_ c: Card) -> [NSMenuItem] {
        let m = state.model, state = state
        var out: [NSMenuItem] = []
        let word: String
        switch c.item {
        case .effect, .stack, .look, .motion: word = m.selection.count > 1 ? "Apply to \(m.selection.count) Clips" : "Apply"
        case .transition: word = "Add at the Cut"
        default: word = "Add at the Playhead"
        }
        out.append(ActionItem(word) { state.use(c) })
        if case .look(let id) = c.item, let look = LookStore.shared.find(id) {
            let mine = LookStore.shared.canDelete(id)
            out += [.separator(), ActionItem(mine ? "Edit in ChimeraFX Studio…" : "Edit a Copy in ChimeraFX Studio…") { state.openStudio(look) }]
            if mine { out.append(ActionItem("Rename") { [weak self] in self?.rename(c) }) }
            if let u = LookStore.shared.file(id) { out.append(ActionItem("Show in Finder") { Finder.show([u]) }) }
            if mine { out.append(ActionItem("Delete Look…") { state.delete(look) }) }
        }
        if !c.item.presets.isEmpty {
            let i = NSMenuItem(title: "Preset", action: nil, keyEquivalent: ""), sub = NSMenu(title: "Preset")
            sub.addItem(ActionItem("Default", on: { state.presets[c.item.key] == nil }) { state.use(c, preset: nil) })
            for p in c.item.presets { sub.addItem(ActionItem(p.name, on: { state.presets[c.item.key] == p.id }) { state.use(c, preset: p) }) }
            i.submenu = sub
            out.append(i)
        }
        out += [.separator(), ActionItem(state.isFavorite(c.item) ? "Remove from Favorites" : "Add to Favorites") { state.favor(c.item) }, ActionItem("Copy for Agents") { state.copyForAgents(state.item(c)) }]
        if let def = c.item.def, CustomEffects.isMine(def.id) {
            out += [.separator(), ActionItem("Show in Finder") { Finder.show([CustomEffects.file(def.id)]) }, ActionItem("Delete…") { state.delete(def) }]
        }
        if case .stack(let id) = c.item, CustomStacks.isMine(id) {
            out += [.separator(), ActionItem("Rename") { [weak self] in self?.rename(c) }, ActionItem("Show in Finder") { Finder.show([CustomStacks.file(id)]) }, ActionItem("Delete…") { state.delete(stack: c) }]
        }
        return out
    }

    private func fileItems(_ c: Card) -> [NSMenuItem] {
        let m = state.model, state = state, ids = state.pickedFiles, one = ids.count == 1 ? m.project?.item(ids[0]) : nil
        var out: [NSMenuItem] = [
            ActionItem("Append to the End", "e", []) { state.place(.append) },
            ActionItem("Connect at the Playhead", "q", []) { state.place(.free) },
            ActionItem("Insert at the Playhead", "w", []) { state.place(.insert) },
            ActionItem("Overwrite at the Playhead", "d", []) { state.place(.overwrite) },
            ActionItem("Replace the Selected Clip", "r", [], if: { ids.count == 1 && !m.aimed.isEmpty }) { state.replace() },
            .separator(),
        ]
        if ids.contains(where: { m.parts[$0] != nil }) { out += [ActionItem("Clear Marked Part", "x", []) { for i in ids { m.parts[i] = nil } }, .separator()] }
        if let one {
            let gone = state.missing.contains(one.id)
            if gone { out += [ActionItem("Locate…") { m.locate(one.id) }, .separator()] } else {
                if one.kind != .image { out.append(ActionItem("Preview", " ", []) { [weak self] in if let f = self?.face(c.id) { self?.files.toggle(one.id, f) } }) }
                out.append(ActionItem("Show in Finder") { if let p = m.project, let u = Places.file(one, project: p.id) { Finder.show([u]) } })
            }
            out.append(ActionItem("Rename") { [weak self] in self?.rename(c) })
            out.append(ActionItem("Replace File…") { m.replace(one.id) })
            if one.kind != .image, !gone {
                out.append(.separator())
                if one.hasAudio || one.kind == .audio { out.append(ActionItem("Find Beats", if: { m.searching[one.id] == nil }) { m.findBeats(one.id) }) }
                if one.kind == .video { out.append(ActionItem("Find Scene Cuts", if: { m.searching[one.id] == nil }) { m.findScenes(one.id) }) }
            }
            out += [.separator(), ActionItem("Copy for Agents") { state.copyForAgents(c.item) }]
        }
        out.append(.separator())
        out.append(ActionItem(ids.count > 1 ? "Remove \(ids.count) Files" : "Remove from Project", "\u{8}", []) { m.remove(files: Set(ids)) })
        return out
    }

    // MARK: Renaming

    func rename(_ c: Card) {
        guard let s = slot(c.id), let f = face(c.id) else { return }
        reveal(c.id)
        field?.finish(false)
        let r = f.nameFrame.offsetBy(dx: s.frame.minX, dy: s.frame.minY).insetBy(dx: -4, dy: -2)
        let n = RenameField(c.name, r, size: f.shape == .rows ? 12 : 11) { [weak self] text in
            self?.field = nil
            if let text { self?.state.rename(c, text) }
            if let self { self.window?.makeFirstResponder(self) }
        }
        addSubview(n)
        field = n
        window?.makeFirstResponder(n)
        n.currentEditor()?.selectAll(nil)
        DispatchQueue.main.async { (n.currentEditor() as? NSTextView)?.inOurColors() }
    }
}

extension CardSheet: NSDraggingSource {
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { c == .withinApplication ? [.copy, .move, .generic] : [] }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { dragging = false; pressed = nil }
    /// Command and Option have meanings of their own over the timeline and the picture. Left to the system, a drop with Command held is refused.
    func ignoreModifierKeys(for s: NSDraggingSession) -> Bool { true }
}

/// The name of a card while it is being typed.
@MainActor
final class RenameField: NSTextField, NSTextFieldDelegate {
    private var done: ((String?) -> Void)?

    /// Puts what is typed where the name stood.
    private final class Middle: NSTextFieldCell {
        private func inner(_ r: NSRect) -> NSRect {
            let h = cellSize(forBounds: r).height
            return NSRect(x: r.minX + 2, y: r.minY + ((r.height - h) / 2).rounded(), width: r.width - 4, height: h)
        }
        override func drawingRect(forBounds r: NSRect) -> NSRect { super.drawingRect(forBounds: inner(r)) }
        override func edit(withFrame r: NSRect, in v: NSView, editor t: NSText, delegate d: Any?, event e: NSEvent?) { super.edit(withFrame: inner(r), in: v, editor: t, delegate: d, event: e) }
        override func select(withFrame r: NSRect, in v: NSView, editor t: NSText, delegate d: Any?, start: Int, length: Int) { super.select(withFrame: inner(r), in: v, editor: t, delegate: d, start: start, length: length) }
    }

    init(_ text: String, _ r: NSRect, size: CGFloat, _ done: @escaping (String?) -> Void) {
        self.done = done
        super.init(frame: r)
        cell = Middle(textCell: text)
        isEditable = true
        isSelectable = true
        font = Theme.font(size, 520)
        textColor = Theme.text
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        cell?.isScrollable = true
        cell?.lineBreakMode = .byTruncatingTail
        wantsLayer = true
        layer?.backgroundColor = Theme.well.cgColor
        layer?.borderColor = Theme.accent.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 4
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    /// Ends typing, once.
    func finish(_ keep: Bool) {
        guard let d = done else { return }
        done = nil
        let text = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        removeFromSuperview()
        d(keep && !text.isEmpty ? text : nil)
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(cancelOperation(_:)) { finish(false); return true }
        if s == #selector(insertNewline(_:)) || s == #selector(insertTab(_:)) { finish(true); return true }
        return false
    }
    func controlTextDidEndEditing(_ n: Notification) { finish(true) }
}
