import AppKit
import EditCore

/// The menus under the right mouse button. What the menu bar has too is taken from there, with its shortcut.
@MainActor
struct TimelineMenus {
    private let pane: TimelinePane
    private var m: AppModel { pane.model }
    init(_ pane: TimelinePane) { self.pane = pane }

    private var line: NSMenuItem { .separator() }
    private func bar(_ path: String, _ title: String? = nil) -> NSMenuItem { MainMenu.item(path, title) }
    private func menu(_ items: [NSMenuItem]) -> NSMenu { let n = NSMenu(); for i in items { n.addItem(i) }; return n }
    private func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), s = NSMenu(title: title)
        for x in items { s.addItem(x) }
        i.submenu = s
        return i
    }

    // MARK: Clips and lanes

    func clip(_ id: ID) -> NSMenu {
        let m = m
        guard let k = m.comp.clip(id) else { return NSMenu() }
        if Timeline.isGap(k), m.selection.count < 2 { return menu([bar("Edit/Paste"), bar("Clip/Split at Playhead"), line, bar("Edit/Delete")]) }
        var list = [bar("Edit/Cut"), bar("Edit/Copy"), bar("Edit/Paste"), bar("Edit/Paste Effects"), bar("Edit/Duplicate"), line,
                    bar("Clip/Split at Playhead"), bar("Edit/Delete"), k.lane == 0 && m.comp.magnetic ? bar("Edit/Delete and Leave Gap") : bar("Edit/Delete and Close Gap"), line]
        if m.clips.contains(where: { $0.kind.hasSourceTime }) { list.append(bar("Clip/Speed")) }
        let heard = m.hasSound(k)
        if heard { list.append(bar("Clip/Sound")) }
        if heard { list.append(bar("Mark/Find Beats")) }
        if k.kind.isVisual, m.canFollowInVideo { list.append(bar("Clip/Follow Something in the Video…")) }
        if k.kind.isVisual { list.append(sub("Add Transition", [bar("Insert/Cross Dissolve"), line] + transitions { c in ActionItem(c.name) { m.use(c.item) } })) }
        if k.kind == .audio, [true, false].contains(where: { Timeline.neighbor(k, after: $0, in: m.comp) != nil }) { list.append(bar("Insert/Cross Dissolve", "Crossfade")) }
        if m.selection.count > 1 { list += [bar("Clip/Stagger"), bar("Clip/Link Clips")] }
        if m.clips.contains(where: { $0.link != nil }) { list.append(bar("Clip/Unlink Clips")) }
        list.append(bar("Clip/Nest Clips"))
        if k.kind == .comp, let c = k.comp { list += [bar("Clip/Unnest Clips"), ActionItem("Open Nested Clip", "]") { m.enter(c) }] }
        list += [line, bar("Animate/Show Keyframes"), bar("Clip/Rename…"), bar("Clip/Label Color"), line, bar("Clip/Enabled")]
        if heard { list.append(bar("Clip/Muted")) }
        list += [bar("Clip/Solo"), bar("Clip/Locked")]
        if let p = m.project, let i = p.item(k.media), let u = Places.file(i, project: p.id) {
            list += [line, ActionItem("Show in Finder") { Finder.show([u]) }]
        }
        return menu(list)
    }

    /// For a lane between others that nothing lies on.
    private func remove(_ l: Int) -> [NSMenuItem] {
        let m = m, all = m.emptyLanes
        guard all.contains(l) else { return [] }
        return [ActionItem("Remove Empty Lane") { m.removeLanes([l]) }] + (all.count > 1 ? [ActionItem("Remove All Empty Lanes") { m.removeLanes(all) }] : [])
    }

    /// An empty place on a lane.
    func space(_ lane: Int, _ t: Double) -> NSMenu {
        let m = m, gap = m.gap(lane, at: t), empty = remove(lane)
        func add(_ title: String, _ kind: String) -> NSMenuItem {
            ActionItem(title) {
                m.use(.element(kind), at: .lane(max(lane, 0), t, .free))
                if m.clip?.kind == .text { m.viewer.typing = m.clip?.id }
            }
        }
        var list = [
            ActionItem("Paste Here", "v", if: { m.canPaste }) { m.player.seek(t); m.paste() },
            sub("Add", [add("Text", "text"), sub("Shape", ClipProps.shapes.filter { $0.id != "path" }.map { add($0.name, $0.id) }), add("Solid", "solid"), add("Adjustment Clip", "adjustment"), add("Null", "null")]),
            bar("File/Import Media…"),
            line,
        ]
        list += empty.isEmpty ? [ActionItem("Close Gap", if: { gap != nil && !m.comp.lane(lane).locked }) { m.closeGap(lane, at: t) }] : empty
        list += [ActionItem("Select Everything After This", if: { !m.clips(after: t).isEmpty }) { m.select(after: t) }, line,
                 ActionItem("Add Marker Here") { m.player.seek(t); m.addMarker() }, bar("View/Zoom to Fit")]
        return menu(list)
    }

    /// The name of a lane, at the left.
    func lane(_ l: Int) -> NSMenu {
        let m = m, pane = pane, clips = m.comp.clips.filter { $0.lane == l }, now = m.comp.lane(l)
        func flag(_ title: String, _ words: String, _ f: WritableKeyPath<Lane, Bool>) -> NSMenuItem { ActionItem(title, on: { m.comp.lane(l)[keyPath: f] }) { pane.heads.change(l, words) { $0[keyPath: f].toggle() } } }
        var list: [NSMenuItem] = [ActionItem("Rename…") { pane.heads.rename(l) }]
        if now.name != nil { list.append(ActionItem("Usual Name") { pane.heads.change(l, "Rename Lane") { $0.name = nil } }) }
        list.append(line)
        if l >= 0 { list.append(flag("Hidden", now.hidden ? "Show Lane" : "Hide Lane", \.hidden)) }
        list += [flag("Muted", now.muted ? "Unmute Lane" : "Mute Lane", \.muted), flag("Locked", now.locked ? "Unlock Lane" : "Lock Lane", \.locked), line]
        guard !clips.isEmpty || l == 0 else { return menu(list + remove(l)) }
        list += [ActionItem("Select Clips", if: { !clips.isEmpty && !now.locked }) { pane.selectLane(l, adding: false) }]
        let ids = Set(clips.map(\.id).filter { !(pane.scene.blocks[$0]?.keys.isEmpty ?? true) }), open = !ids.isEmpty && ids.isSubset(of: m.timeline.opened)
        list.append(ActionItem("Show Keyframes", if: { !ids.isEmpty }, on: { open }) { m.showRows(ids, !open) })
        if l != 0 || !m.comp.magnetic || m.hasGaps(l) { list.append(ActionItem("Close Gaps", if: { !now.locked && m.hasGaps(l) }) { m.closeGaps([l]) }) } else { list.append(bar("View/Magnetic Lane")) }
        return menu(list)
    }

    // MARK: Keyframes

    func keys(_ r: PropRef) -> NSMenu {
        var list = [
            bar("Animate/Easy Ease"), bar("Animate/Easy Ease In"), bar("Animate/Easy Ease Out"), bar("Animate/Linear"), bar("Animate/Hold"), bar("Animate/Smooth"), bar("Animate/Curve"), line,
            bar("Edit/Copy"), bar("Edit/Paste"), bar("Animate/Reverse Keyframes"),
        ]
        if m.canRove { list.append(bar("Animate/Rove Across Time")) }
        if m.canStagger { list.append(bar("Clip/Stagger")) }
        return menu(list + [bar("Edit/Delete"), line] + rows(r))
    }

    /// A row of keyframes, away from them.
    func row(_ r: PropRef) -> NSMenu {
        let m = m
        guard let k = m.comp.clip(r.clip) else { return NSMenu() }
        let title = k.title(r), on = { m.key(r) != nil }, inside = { k.contains(m.player.time) }
        return menu([ActionItem("Keyframe at the Playhead", if: inside, on: on) { m.toggleKey(r) }, ActionItem("Paste Keyframes", if: { m.canPasteKeys(on: r) }) { m.pasteKeys(on: r) }, line] + rows(r) + [
            ActionItem("Expression…") { m.showExpression(r) },
            line, ActionItem("Stop Animating \(title)", if: { !(m.comp.clip(r.clip)?.stored(r)?.keys.isEmpty ?? true) }) { m.toggleAnimation(r) },
        ])
    }

    private func rows(_ r: PropRef) -> [NSMenuItem] {
        let m = m, pane = pane, keys = m.comp.clip(r.clip)?.stored(r)?.keys ?? []
        var list: [NSMenuItem] = []
        if let k = m.keys.first(where: { $0.prop == r }), m.keys.count == 1, let c = m.comp.clip(r.clip) { list.append(ActionItem("Go to Keyframe") { m.player.seek(c.start + k.t) }) }
        list += [ActionItem("Select Its Keyframes", if: { !keys.isEmpty && !(m.comp.clip(r.clip).map(m.isLocked) ?? true) }) { m.keys = Set(keys.map { KeyRef(r, $0.t) }) },
                 ActionItem("Show in Curve Editor") { pane.heads.showCurve(r) }]
        return list
    }

    // MARK: Transitions, markers, the ruler

    /// All transitions there are, on the shelves of the library.
    private func transitions(_ item: (Card) -> NSMenuItem) -> [NSMenuItem] { Catalog.shelves(.transitions).map { s in sub(s.title, s.cards.map(item)) } }

    func transition(_ r: TransitionRef) -> NSMenu {
        let m = m
        func now() -> Transition? { m.comp.clip(r.clip).flatMap { r.atStart ? $0.transitionIn : $0.transitionOut } }
        let w = pane.lanes.window(r), cut = w?.from != nil && w?.to != nil
        let lengths = [0.25, 0.5, 1, 1.5, 2].map { d in ActionItem("\(Calc.text(d, digits: 2)) s", on: { now().map { abs($0.duration - d) < 1e-3 } ?? false }) { m.editTransition(r, "Transition Length") { $0.duration = d } } }
        let sides = [("Before the Cut", Transition.Align.end), ("In the Middle", .center), ("After the Cut", .start)].map { name, a in ActionItem(name, if: { cut }, on: { cut && now()?.align == a }) { m.editTransition(r, "Transition Place") { $0.align = a } } }
        let others = transitions { c in
            let type = c.item.def?.id ?? ""
            return ActionItem(c.name, on: { now()?.type == type }) { m.addTransition(type, at: [r]) }
        }
        // The shelf of the present one is marked too.
        for i in others where i.submenu?.items.contains(where: { ($0 as? ActionItem)?.isOn ?? false }) ?? false { i.state = .on }
        return menu((m.isCrossfade(r) ? [] : [sub("Change To", others)]) + [
            sub("Length", lengths), sub("Place", sides), ActionItem("Use on All Cuts", if: { !m.cutsBeside(r).isEmpty }) { m.useOnAllCuts(r) }, line,
            ActionItem("Remove Transition") { m.removeTransition(r) },
        ])
    }

    func marker(_ id: ID) -> NSMenu {
        let m = m, pane = pane
        func now() -> Marker? { m.comp.markers.first { $0.id == id } }
        func edit(_ words: String, _ f: @escaping (inout Marker) -> Void) { m.editComp(words) { c in if let i = c.markers.firstIndex(where: { $0.id == id }) { f(&c.markers[i]) } } }
        let kinds = [("Marker", Marker.Kind.marker), ("Beat", .beat), ("Chapter", .chapter), ("To Do", .todo)]
        return menu([
            ActionItem("Edit…") { pane.showCard(id) },
            sub("Kind", kinds.map { name, k in ActionItem(name, on: { now()?.kind == k }) { edit("Marker Kind") { $0.kind = k } } }),
            ActionItem("Go to Marker") { if let t = now()?.t { m.player.seek(t) } },
            line,
            ActionItem(now()?.kind == .beat ? "Remove Beat" : "Remove Marker") { m.deleteMarker(id) },
        ] + clearing)
    }

    /// Away from markers, at a time.
    func ruler(_ t: Double) -> NSMenu {
        let m = m
        var list: [NSMenuItem] = [
            ActionItem("Add Marker Here") { m.player.seek(t); m.addMarker() },
            ActionItem("Add Beat Here") { m.player.seek(t); m.addMarker(.beat) },
            line,
            ActionItem("Range Start Here") { m.setRange(start: .some(t)) },
            ActionItem("Range End Here") { m.setRange(end: .some(t)) },
        ]
        if !m.selection.isEmpty { list.append(bar("Mark/Range Around Clips")) }
        list += [bar("Mark/Clear Range"), line]
        return menu(list + clearing + [bar("View/Zoom to Fit")])
    }

    private var clearing: [NSMenuItem] {
        let beats = m.comp.markers.filter { $0.kind == .beat }.count, others = m.comp.markers.count - beats
        return (others > 1 ? [bar("Mark/Remove All Markers")] : []) + (beats > 1 ? [bar("Mark/Fit Cuts to Beats"), bar("Mark/Remove All Beats")] : [])
    }
}

extension LanesView {
    override func menu(for e: NSEvent) -> NSMenu? {
        guard scene.project != nil else { return nil }
        window?.makeFirstResponder(self)
        pane.closeCard()
        let p = pane.pointer(e), menus = TimelineMenus(pane)
        switch spot(at: p.p) {
        case .clip(let id), .edge(let id, _), .volume(let id), .volumeKey(let id, _), .fade(let id, _):
            if !model.selection.contains(id) { pick(id, p.flags.subtracting(.control)) } else if model.lead != id { model.select(model.selection, lead: id) }
            return menus.clip(id)
        case .transition(let t), .transitionEnd(let t, _):
            model.select(transition: t)
            return menus.transition(t)
        case .key(let k):
            if !model.keys.contains(where: { $0.prop == k.prop && abs($0.t - k.t) < 1e-4 }) { pick(k, []) }
            return menus.keys(k.prop)
        case .row(let l, let i): return pane.heads.ref(l, i).map { menus.row($0) }
        case .none: return menus.space(scene.layout.lane(at: p.y), scene.comp.snapToFrame(max(0, p.time)))
        }
    }

    /// Types another name right where the clip's name is.
    func rename(_ id: ID) {
        guard let b = scene.blocks[id] else { return }
        model.timeline.reveal(b.clip.start + min(b.clip.duration / 2, 0.5))
        // The words stay where they are, the field comes around them.
        let r = rect(b), x = max(2, ClipPainter.nameLeft(b, r, view: bounds) - 4), w = max(130, min(r.maxX, bounds.maxX - 4) - x - 2)
        InlineField.show(in: self, CGRect(x: x, y: r.minY - 2, width: min(w, 260), height: 20), b.clip.name, font: ClipPainter.nameFont) { [weak self] s in
            if let s, s != b.clip.name { self?.model.rename(id, s) }
        }
    }
}
