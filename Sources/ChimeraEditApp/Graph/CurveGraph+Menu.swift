import AppKit
import EditCore

// The right-click menu: everything that can be done with what is under the pointer.

extension CurveGraph {
    override func menu(for e: NSEvent) -> NSMenu? {
        let p = convert(e.locationInWindow, from: nil)
        return p.y < CurveGraph.ruler ? nil : menu(hit(p))
    }

    func menu(_ h: Hit) -> NSMenu {
        let m = model
        window?.makeFirstResponder(self)
        // Like a click, it takes what is under it, unless that is selected already.
        var here: (line: Line, t: Double)?
        switch h {
        case .key(let id, let i, _):
            guard let l = line(id) else { break }
            if !isChosen(l, i) { choose(l, i) }
            state.active = l.ref
        case .curve(let id, let i, let t):
            guard let l = line(id) else { break }
            here = (l, t)
            let dims = l.own(speed), k = l.track.prop.keys
            if !(isChosen(l, i) && isChosen(l, i + 1)) { state.pick([KeyRef(l.ref, k[i].t): dims, KeyRef(l.ref, k[i + 1].t): dims]) }
            state.active = l.ref
        case .nothing: if box == nil || !m.keys.isEmpty { state.pick([:]) }
        default: break
        }
        note = nil
        needsDisplay = true

        let menu = NSMenu()
        menu.autoenablesItems = true
        func add(_ list: NSMenuItem...) { for i in list where !i.isSeparatorItem || !(menu.items.last?.isSeparatorItem ?? true) { menu.addItem(i) } }
        func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), s = NSMenu(title: title)
            items.forEach(s.addItem)
            i.submenu = s
            return i
        }
        let f9 = String(UnicodeScalar(NSF9FunctionKey) ?? " "), state = state, front = here?.line.ref ?? state.front

        if !m.keys.isEmpty {
            let moves = state.moves, eases = here?.line.track.nature != .switching
            add(ActionItem("Easy Ease", f9, []) { state.ease(into: true, out: true) }, ActionItem("Easy Ease In", f9, .shift) { state.ease(into: true, out: false) }, ActionItem("Easy Ease Out", f9, [.command, .shift]) { state.ease(into: false, out: true) },
                ActionItem("Linear") { state.side(.linear) }, ActionItem("Smooth") { state.side(.auto) }, ActionItem("Hold", "h", .option) { state.side(.hold) })
            var curves: [NSMenuItem] = []
            for g in EaseGroup.all {
                if !curves.isEmpty { curves.append(.separator()) }
                curves += g.list.map { c in ActionItem(c.name, if: { eases }) { m.setEase(c, moves) } }
            }
            add(sub("Curve", curves), .separator(),
                ActionItem("Copy Ease", if: { !moves.isEmpty }) { state.copyEase() },
                ActionItem("Paste Ease", if: { !moves.isEmpty && m.copiedEase != nil }) { if let c = m.copiedEase { m.setEase(c, moves, pasting: true) } },
                ActionItem("Flatten Speed") { state.flatten() },
                ActionItem("Reverse Keyframes") { m.reverseKeys() }, ActionItem("Rove Across Time", if: { m.canRove }) { m.rove() }, .separator())
        }
        if let here { add(ActionItem("Add Keyframe Here") { [weak self] in self?.add(here.line, here.t) }) }
        if m.keys.isEmpty {
            add(ActionItem("Select All Keyframes", "a", if: { [weak self] in self?.lines.isEmpty == false }) { [weak self] in self?.chooseAll() },
                ActionItem("Show All Keyframes") { state.frameKeys() }, .separator(),
                ActionItem("Value Graph", on: { !state.speed }) { state.speed = false }, ActionItem("Speed Graph", on: { state.speed }) { state.speed = true },
                ActionItem(state.speed ? "Show the Value Behind It" : "Show the Speed Behind It", on: { state.both }) { state.both.toggle() }, .separator(),
                ActionItem("Fit the Scale", on: { state.fitting }) { state.fitting.toggle() }, ActionItem("Normalize", on: { state.normalized }) { state.normalized.toggle() })
        }
        if let r = front, let t = state.track(r), t.spec?.isPosition ?? false, !state.locked(r) {
            add(.separator(), ActionItem(t.prop.split ? "Join X and Y" : "Separate X and Y") { m.separate(r, !t.prop.split) })
        }
        if !m.keys.isEmpty { add(.separator(), ActionItem(m.keys.count == 1 ? "Delete Keyframe" : "Delete Keyframes", String(UnicodeScalar(NSBackspaceCharacter) ?? " "), []) { m.deleteKeys() }) }
        return menu
    }
}
