import AppKit
import VFXCore
import VFXRender

// The menu on the picture, and what it does: fitting, centering, flipping, turning.

extension ViewerView {
    override func menu(for e: NSEvent) -> NSMenu? {
        guard model.project != nil, !model.player.playing, !isDragging, !model.viewer.picking else { return nil }
        window?.makeFirstResponder(self)
        let p = ViewPoint(convert(e.locationInWindow, from: nil)), s = freshScene
        for h in active(s) { if let g = h.grip(at: p, e.modifierFlags, s), let m = g.menu { return m() } }
        guard model.viewer.tool == .select else { return pictureMenu() }
        // What is selected already keeps being meant, also when something lies in front of it or when it is locked.
        let hits = s.hits(map.stage(p)), stays = s.onSelected(p)
        if !stays { if let id = hits.first { model.select(id) } else { model.clearSelection() } }
        changed()
        return hits.isEmpty && !stays ? pictureMenu() : clipMenu(hits)
    }

    private func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), m = NSMenu(title: title)
        for x in items { m.addItem(x) }
        i.submenu = m
        return i
    }

    /// `hits` are the clips under the pointer; the menu is about the selected ones.
    func clipMenu(_ hits: [ID]) -> NSMenu {
        let m = model, s = scene, menu = NSMenu(), free = !s.movable.isEmpty, lead = s.lead?.clip
        let can: @MainActor () -> Bool = { free }
        // Several clips lie here: each can be taken from this list.
        if hits.count > 1 {
            menu.addItem(sub("Select", hits.compactMap { m.comp.clip($0) }.map { k in ActionItem(k.name.count > 40 ? k.name.prefix(39) + "…" : k.name, on: { m.selection == [k.id] }) { m.select(k.id) } }))
            menu.addItem(.separator())
        }
        if let k = lead, k.kind == .text { menu.addItem(ActionItem("Edit Text", if: can) { [weak self] in self?.typing.write(in: k.id, at: nil) }); menu.addItem(.separator()) }
        if let k = lead, k.kind == .comp, let c = k.comp { menu.addItem(ActionItem("Open") { m.enter(c) }); menu.addItem(.separator()) }
        if let k = lead, k.kind == .shape, k.prop("shape").value.text == "path" { menu.addItem(ActionItem(k.isBlankShape ? "Draw with the Pen" : "Edit Points", if: can) { [weak self] in self?.openPoints(k) }); menu.addItem(.separator()) }
        menu.addItem(ActionItem("Fit to Frame", if: can) { [weak self] in self?.arrange("Fit to Frame") { $0.filling(s.comp.size, whole: true) } })
        menu.addItem(ActionItem("Fill Frame", if: can) { [weak self] in self?.arrange("Fill Frame") { $0.filling(s.comp.size, whole: false) } })
        menu.addItem(sub("Center", [
            ActionItem("Both Ways", if: can) { [weak self] in self?.arrange("Center") { $0.centered() } },
            ActionItem("Horizontally", if: can) { [weak self] in self?.arrange("Center Horizontally") { $0.centered(y: false) } },
            ActionItem("Vertically", if: can) { [weak self] in self?.arrange("Center Vertically") { $0.centered(x: false) } },
        ]))
        menu.addItem(sub("Flip", [
            ActionItem("Horizontally", if: can) { [weak self] in self?.flip(Vec2(-1, 1)) },
            ActionItem("Vertically", if: can) { [weak self] in self?.flip(Vec2(1, -1)) },
        ]))
        menu.addItem(sub("Rotate", [
            ActionItem("90° Right", if: can) { [weak self] in self?.arrange("Rotate") { $0.turned(90) } },
            ActionItem("90° Left", if: can) { [weak self] in self?.arrange("Rotate") { $0.turned(-90) } },
            ActionItem("180°", if: can) { [weak self] in self?.arrange("Rotate") { $0.turned(180) } },
        ]))
        menu.addItem(ActionItem("Reset Transform", if: can) { [weak self] in self?.resetTransform() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Bring Forward", if: can) { [weak self] in self?.bring(forward: true) })
        menu.addItem(ActionItem("Send Backward", if: can) { [weak self] in self?.bring(forward: false) })
        menu.addItem(.separator())
        if let k = lead, s.rigs.count == 1, k.kind != .null {
            menu.addItem(sub("Add Mask", [
                ActionItem("Rectangle", if: can) { m.addMask(.rectangle, on: k.id) },
                ActionItem("Ellipse", if: can) { m.addMask(.ellipse, on: k.id) },
                ActionItem("Draw with the Pen", if: can) { m.viewer.tool = .pen },
            ]))
            if k.spec("cropLeft") != nil { menu.addItem(ActionItem("Crop", if: can) { m.viewer.tool = .crop }) }
            menu.addItem(.separator())
        }
        if s.rigs.contains(where: { $0.clip.locked }) {
            menu.addItem(ActionItem("Unlock") { let ids = m.selection; m.editComp("Unlock") { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i].locked = false } } })
            menu.addItem(.separator())
        }
        if let k = lead, s.comp.lane(k.lane).locked { menu.addItem(ActionItem("Unlock Lane") { m.editComp("Unlock Lane") { $0.lanes[k.lane]?.locked = false } }); menu.addItem(.separator()) }
        menu.addItem(ActionItem("Copy", "c") { m.copy() })
        menu.addItem(ActionItem("Paste", "v", if: { m.canPaste }) { m.paste() })
        menu.addItem(ActionItem("Duplicate", "d") { m.duplicate() })
        menu.addItem(ActionItem("Delete", String(UnicodeScalar(NSBackspaceCharacter) ?? " "), []) { m.deleteSelection() })
        menu.addItem(.separator())
        menu.addItem(ActionItem(m.viewer.handles ? "Hide Handles" : "Show Handles", "h", .shift) { m.viewer.handles.toggle() })
        return menu
    }

    /// On empty space it is about the view.
    private func pictureMenu() -> NSMenu {
        let v = model.viewer, m = model, menu = NSMenu()
        menu.addItem(ActionItem("Paste", "v", if: { m.canPaste }) { m.paste() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Fit Picture", on: { v.zoom == nil }) { [weak self] in self?.fitView() })
        menu.addItem(ActionItem("Actual Size", on: { [weak self] in self.map { v.zoom != nil && abs($0.percent - 100) < 0.5 } ?? false }) { [weak self] in self?.show(percent: 100) })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Safe Areas", "'", on: { v.guides }) { v.guides.toggle() })
        menu.addItem(ActionItem("Grid", "'", [.command, .option], on: { v.grid }) { v.grid.toggle() })
        menu.addItem(ActionItem("Snapping on the Picture", on: { v.snapping }) { v.snapping.toggle() })
        menu.addItem(ActionItem("Handles on the Picture", "h", .shift, on: { v.handles }) { v.handles.toggle() })
        return menu
    }

    // MARK: Arranging

    /// Brings each selected clip into another state, all in one step.
    private func arrange(_ name: String, _ change: (Rig) -> Rig?) {
        let s = freshScene, list = s.movable.compactMap { r in change(r).map { (from: r, to: $0) } }
        model.place(list, name, gesture("arrange"), time: s.time)
        model.endGesture()
        changed()
    }

    /// In front of the next clip that shows at the same time, or behind it: the two change lanes.
    private func bring(forward: Bool) {
        let c = model.comp, id = model.compID
        guard model.selection.count == 1, let k = model.clip else { model.moveLanes(forward ? 1 : -1); return }
        let beside = c.clips.filter { $0.id != k.id && $0.enabled && ![.audio, .null].contains($0.kind) && $0.start < k.end - 1e-6 && $0.end > k.start + 1e-6 && (forward ? $0.lane > k.lane : $0.lane < k.lane) }
        guard let n = beside.min(by: { abs($0.lane - k.lane) < abs($1.lane - k.lane) }) else { model.say(forward ? "“\(short(k.name))” is in front already." : "“\(short(k.name))” is at the back already."); return }
        // The main lane keeps its order: what lies there is the ground for everything else.
        guard k.lane != 0 else { model.say("The main lane stays at the back. Move the clip up on the timeline first."); return }
        guard n.lane != 0 else { model.say("Only the main lane is behind “\(short(k.name))”."); return }
        let both: Set<ID> = [k.id, n.id], name = forward ? "Bring Forward" : "Send Backward"
        guard Timeline.isFree(n.lane, k.start, k.end, in: c, except: both), Timeline.isFree(k.lane, n.start, n.end, in: c, except: both) else { model.moveLanes(forward ? 1 : -1); return }
        model.edit(name) { p in _ = p.edit(id) { c in
            if let i = c.index(k.id), let j = c.index(n.id) { c.clips[i].lane = n.lane; c.clips[j].lane = k.lane }
        } }
        changed()
    }

    /// A mirrored picture is one with a scale below zero, for shapes too.
    private func flip(_ k: Vec2) {
        let s = freshScene, id = model.compID, list = s.movable
        model.edit(k.x < 0 ? "Flip Horizontally" : "Flip Vertically") { p in _ = p.edit(id) { c in
            for r in list {
                let middle = (r.low + r.high) * 0.5, new = Vec2(r.scale.x * k.x, r.scale.y * k.y), t = s.local(r.clip)
                c.put(PropRef(r.id, "scale"), .point(new * 100), was: .point(r.scale * 100), at: t)
                // In place, also when the anchor isn't in the middle.
                if let n = r.resized(new, still: middle), (n.position - r.position).length > 1e-6 { c.put(PropRef(r.id, "position"), .point(n.position), was: .point(r.position), at: t) }
            }
        } }
        changed()
    }

    private func resetTransform() {
        let ids = ["position", "scale", "rotation", "anchor", "rotationX", "rotationY", "depth", "skew"]
        model.reset(freshScene.movable.flatMap { r in ids.filter { r.clip.props[$0] != nil }.map { PropRef(r.id, $0) } }, "Reset Transform")
        changed()
    }
}

extension Rig {
    private var frameBox: StageBox? { corners.flatMap { StageBox($0) } }

    /// Moved so that its middle lies in the frame's middle.
    func centered(x: Bool = true, y: Bool = true) -> Rig? {
        var r = self
        // In perspective what is centered looks different from what it was: a second time settles it.
        for _ in 0..<(isTilted ? 6 : 1) {
            guard let b = r.frameBox, let a = r.picture.seen(r.anchor), let n = r.moved(r.anchor, to: a - Vec2(x ? b.middle.x : 0, y ? b.middle.y : 0)) else { return nil }
            r = n
        }
        return r
    }

    /// As large as fits into the frame, or as it takes to cover it, in the middle.
    func filling(_ size: Vec2, whole: Bool) -> Rig? {
        var r = self
        for _ in 0..<(isTilted ? 8 : 2) {
            guard let b = r.frameBox, b.size.x > 1e-6, b.size.y > 1e-6 else { return nil }
            let k = whole ? min(size.x / b.size.x, size.y / b.size.y) : max(size.x / b.size.x, size.y / b.size.y)
            r.scale = r.scale * k
            guard let n = r.centered() else { return nil }
            r = n
        }
        return r
    }

    /// Turned around its middle.
    func turned(_ by: Double) -> Rig? {
        guard let still = picture.seen((low + high) * 0.5) else { return nil }
        var r = self
        r.rotation += isMirrored ? -by : by
        return r.moved((low + high) * 0.5, to: still)
    }
}
