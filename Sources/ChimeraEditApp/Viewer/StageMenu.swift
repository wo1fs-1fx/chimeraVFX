import AppKit
import EditCore
import EditRender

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
        if let k = lead, k.kind == .comp, let c = k.comp { menu.addItem(ActionItem("Open Nested Clip", "]") { m.enter(c) }); menu.addItem(.separator()) }
        if let k = lead, k.kind == .shape, k.prop("shape").value.text == "path" { menu.addItem(ActionItem(k.isBlankShape ? "Draw with the Pen" : "Edit Points", if: can) { [weak self] in self?.openPoints(k) }); menu.addItem(.separator()) }
        // (The same as in the menu bar, with its shortcuts.)
        func bar(_ name: String, _ title: String? = nil) -> NSMenuItem { MainMenu.item("Clip/Transform/\(name)", title) }
        for i in [bar("Fit to Frame"), bar("Fill Frame"), bar("Picture in Picture"), bar("Split Screen"),
                  sub("Center", [bar("Center in Frame", "Both Ways"), bar("Center Horizontally", "Horizontally"), bar("Center Vertically", "Vertically"), .separator(), bar("Center Anchor", "Anchor in the Picture")]),
                  s.movable.count > 1 ? bar("Line Up") : nil,
                  sub("Flip", [bar("Flip Horizontally", "Horizontally"), bar("Flip Vertically", "Vertically")]),
                  sub("Rotate", [bar("Rotate 90° Right", "90° Right"), bar("Rotate 90° Left", "90° Left"), bar("Rotate 180°", "180°")]),
                  bar("Reset Transform"), .separator(), bar("Bring Forward"), bar("Send Backward"), .separator()].compactMap({ $0 }) { menu.addItem(i) }
        if let k = lead, s.rigs.count == 1, k.kind != .null {
            menu.addItem(sub("Add Mask", [
                ActionItem("Rectangle", if: can) { m.addMask(.rectangle, on: k.id) },
                ActionItem("Ellipse", if: can) { m.addMask(.ellipse, on: k.id) },
                ActionItem("Draw with the Pen", if: can) { m.viewer.arm(.pen, cutting: true) },
            ]))
            if k.spec("cropLeft") != nil { menu.addItem(ActionItem("Crop", if: can) { m.viewer.tool = .crop }) }
            if m.canFollowInVideo { menu.addItem(MainMenu.item("Clip/Follow Something in the Video…")) }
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
        menu.addItem(MainMenu.item("View/Fit Picture"))
        menu.addItem(MainMenu.item("View/Actual Size"))
        menu.addItem(.separator())
        menu.addItem(ActionItem("Safe Areas", "'", on: { v.guides }) { v.guides.toggle() })
        menu.addItem(ActionItem("Grid", "'", [.command, .option], on: { v.grid }) { v.grid.toggle() })
        menu.addItem(ActionItem("Snapping on the Picture", on: { v.snapping }) { v.snapping.toggle() })
        menu.addItem(ActionItem("Handles on the Picture", "h", .shift, on: { v.handles }) { v.handles.toggle() })
        return menu
    }
}

// MARK: Arranging

extension AppModel {
    /// The selected clips that lie on the picture now and can be moved there by themselves.
    var arrangeable: [Clip] {
        let t = StageScene.shown(self), c = comp, chosen = selection
        return clips.filter { $0.kind != .audio && $0.kind != .adjustment && $0.contains(t) && !isLocked($0) && !c.follows($0, chosen) }
    }
    /// (Where it lies in the view doesn't matter here.)
    var stage: StageScene { StageScene(self, StageMap()) }

    /// Brings each selected clip into another state, all in one step. The closure also gets the frame's size.
    func arrange(_ name: String, _ change: (Rig, Vec2) -> Rig?) {
        let s = stage, list = s.movable.compactMap { r in change(r, s.comp.size).map { (from: r, to: $0) } }
        place(list, name, "arrange", time: s.time)
        endGesture()
    }

    /// In front of the next clip that shows at the same time, or behind it: the two change lanes.
    func bring(forward: Bool) {
        let c = comp, id = compID
        guard selection.count == 1, let k = clip else { moveLanes(forward ? 1 : -1); return }
        let title = k.name.count > 34 ? k.name.prefix(33) + "…" : k.name
        let beside = c.clips.filter { $0.id != k.id && $0.enabled && ![.audio, .null].contains($0.kind) && $0.start < k.end - 1e-6 && $0.end > k.start + 1e-6 && (forward ? $0.lane > k.lane : $0.lane < k.lane) }
        guard let n = beside.min(by: { abs($0.lane - k.lane) < abs($1.lane - k.lane) }) else { say(forward ? "“\(title)” is in front already." : "“\(title)” is at the back already."); return }
        // The main lane keeps its order: what lies there is the ground for everything else.
        guard k.lane != 0 else { say("The main lane stays at the back. Move the clip up on the timeline first."); return }
        guard n.lane != 0 else { say("Only the main lane is behind “\(title)”."); return }
        guard !unlocked([k]).isEmpty else { return }
        edit(forward ? "Bring Forward" : "Send Backward") { Timeline.move([k.id], by: 0, lanes: n.lane - k.lane, trading: true, comp: id, in: &$0) }
    }

    /// A mirrored picture is one with a scale below zero, for shapes too.
    func flip(_ k: Vec2) {
        let s = stage, id = compID, list = s.movable
        edit(k.x < 0 ? "Flip Horizontally" : "Flip Vertically") { p in _ = p.edit(id) { c in
            for r in list {
                let middle = (r.low + r.high) * 0.5, new = Vec2(r.scale.x * k.x, r.scale.y * k.y), t = s.local(r.clip)
                c.put(PropRef(r.id, "scale"), .point(new * 100), was: .point(r.scale * 100), at: t)
                // In place, also when the anchor isn't in the middle.
                if let n = r.resized(new, still: middle), (n.position - r.position).length > 1e-6 { c.put(PropRef(r.id, "position"), .point(n.position), was: .point(r.position), at: t) }
            }
        } }
    }

    /// The anchor back in the middle of the picture, which stays where it is, with all of its keyframes.
    func centerAnchor() {
        let s = stage, id = compID, list = s.movable
        edit("Center Anchor") { p in _ = p.edit(id) { c in
            for r in list { c.place(r, r.anchored(at: (r.low + r.high) * 0.5), at: s.time, everywhere: !(r.clip.props["anchor"]?.isAnimated ?? false)) }
        } }
    }

    func resetTransform() {
        let ids = ["position", "scale", "rotation", "anchor", "rotationX", "rotationY", "depth", "skew"]
        reset(stage.movable.flatMap { r in ids.filter { r.clip.props[$0] != nil }.map { PropRef(r.id, $0) } }, "Reset Transform")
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

    /// Small, in the corner at the bottom right. It takes the same share of the frame whatever its shape: a wide picture in an upright frame
    /// is more than a third as wide.
    func inCorner(_ size: Vec2) -> Rig? {
        guard var r = centered(), let b = r.frameBox, b.size.x > 1e-6, b.size.y > 1e-6 else { return nil }
        r.scale = r.scale * (0.34 * (size.x * size.y / (b.size.x * b.size.y)).squareRoot())
        let gap = min(size.x, size.y) * 0.045
        guard let small = r.frameBox, let a = r.picture.seen(r.anchor) else { return nil }
        return r.moved(r.anchor, to: a + size * 0.5 - Vec2(gap, gap) - small.high)
    }

    /// Turned around its middle.
    func turned(_ by: Double) -> Rig? {
        guard let still = picture.seen((low + high) * 0.5) else { return nil }
        var r = self
        r.rotation += isMirrored ? -by : by
        return r.moved((low + high) * 0.5, to: still)
    }
}
