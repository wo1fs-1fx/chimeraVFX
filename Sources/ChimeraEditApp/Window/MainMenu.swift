import AppKit
import EditCore
import EditRender

/// A menu item that runs a closure, and asks another whether it can.
@MainActor
final class ActionItem: NSMenuItem, NSMenuItemValidation {
    /// The key that the menu bar is asked about just now.
    static var pressed: NSEvent?
    private let run: @MainActor () -> Void
    private let can: @MainActor () -> Bool
    private let mark: (@MainActor () -> Bool)?
    private let label: (@MainActor () -> String)?

    /// True while something over the window has the keyboard: a sheet, a question, the command palette.
    static var resting: @MainActor () -> Bool = { false }
    /// True while text is written somewhere.
    static var typing: @MainActor () -> Bool = { NSApp.keyWindow?.firstResponder is NSText }
    /// True while the words of a title are written, and not only a number or a name in a field.
    static var writing: @MainActor () -> Bool = { (NSApp.keyWindow?.firstResponder as? NSTextView).map { !$0.isFieldEditor } ?? false }
    /// Whether it works all the same.
    private let awake: @MainActor () -> Bool

    init(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, if can: @escaping @MainActor () -> Bool = { true }, on mark: (@MainActor () -> Bool)? = nil,
         label: (@MainActor () -> String)? = nil, awake: @escaping @MainActor () -> Bool = { false }, _ run: @escaping @MainActor () -> Void) {
        self.run = run; self.can = can; self.mark = mark; self.label = label; self.awake = awake; plain = title
        super.init(title: title, action: #selector(go), keyEquivalent: key)
        keyEquivalentModifierMask = key.isEmpty ? [] : mods
        target = self
    }
    required init(coder: NSCoder) { fatalError("menus are built in code") }

    @objc private func go() { ActionItem.pressed = nil; run() }

    // For the command palette and the shortcut sheet.
    /// Whether it could be used now, whatever has the keyboard.
    var ready: Bool { can() }
    var isOn: Bool { mark?() ?? false }
    /// What it is called now ("Undo Split").
    var words: String { label?() ?? title }
    /// What it is called in general ("Undo").
    let plain: String
    func fire() { run() }
    /// The same command for another menu.
    func again(_ title: String? = nil) -> ActionItem { ActionItem(title ?? self.title, keyEquivalent, keyEquivalentModifierMask, if: can, on: mark, label: title == nil ? label : nil, run) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let e = ActionItem.pressed, hasOtherKey(than: e) { return isEnabled }
        if let label { title = label() }
        if let mark { state = mark() ? .on : .off }
        // Menus get keys before text fields do: while something is typed, plain letters (M, I, O, U, G, K) belong to the text, and so does what
        // deletes: ⌘⌫ takes the line away up to the cursor.
        if !keyEquivalent.isEmpty, keyEquivalentModifierMask.isDisjoint(with: [.command, .control]) || keyEquivalent == MainMenu.key(NSBackspaceCharacter), ActionItem.typing() { return false }
        // ⌘B is meant to make the words bold then, not to cut their clip in two.
        if ActionItem.pressed != nil, ActionItem.writing(), !awake(), ["Edit", "Clip", "Animate", "Insert", "Effects", "Mark"].contains(area) { return false }
        return (!ActionItem.resting() || awake()) && can()
    }

    /// The menu of the menu bar it is in, also when it is in one that opens from that.
    private var area: String? {
        var m = menu
        while let up = m?.supermenu, up.supermenu != nil { m = up }
        return m?.title
    }

    /// Whether this key can't be meant for it. When in doubt it is: on some keyboards macOS puts signs like [ on other keys.
    private func hasOtherKey(than e: NSEvent) -> Bool {
        guard let own = keyEquivalent.lowercased().unicodeScalars.first else { return true }
        let typed = [e.charactersIgnoringModifiers, e.characters].compactMap { $0?.lowercased().unicodeScalars.first }
        func isPlain(_ c: UnicodeScalar) -> Bool { ("a"..."z").contains(c) || ("0"..."9").contains(c) || (0xF700...0xF8FF).contains(c.value) }
        guard isPlain(own), typed.contains(where: isPlain) else { return false }
        let held: NSEvent.ModifierFlags = [.command, .option, .control]
        return !typed.contains(own) || e.modifierFlags.intersection(held) != keyEquivalentModifierMask.intersection(held)
    }
}

/// The menu bar. It is asked about every key that is pressed, letters of a text included, and first asks all of its items whether they could be
/// used now. Most of them have another key and needn't work that out.
final class MenuBar: NSMenu {
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        MainActor.assumeIsolated { ActionItem.pressed = e }
        defer { MainActor.assumeIsolated { ActionItem.pressed = nil } }
        return super.performKeyEquivalent(with: e)
    }
}

@MainActor
enum MainMenu {
    /// A command or a whole submenu of the menu bar ("Clip/Speed") for a menu under the right mouse button: the same words, the same shortcut.
    static func item(_ path: String, _ title: String? = nil) -> NSMenuItem {
        func again(_ i: NSMenuItem, _ title: String?) -> NSMenuItem {
            if let a = i as? ActionItem { return a.again(title) }
            guard let sub = i.submenu else { return .separator() }
            let n = NSMenuItem(title: title ?? i.title, action: nil, keyEquivalent: ""), m = NSMenu(title: title ?? i.title)
            for x in sub.items { m.addItem(again(x, nil)) }
            n.submenu = m
            return n
        }
        var menu = NSApp.mainMenu, found: NSMenuItem?
        for part in path.split(separator: "/").map(String.init) {
            found = menu?.items.first { $0.submenu?.title == part || $0.title == part }
            menu = found?.submenu
        }
        if found == nil { NSLog("%@", "no menu item \(path)") }
        return found.map { again($0, title) } ?? .separator()
    }

    fileprivate static func key(_ code: Int) -> String { String(UnicodeScalar(code)!) }

    static func build(_ m: AppModel, _ app: AppDelegate) -> NSMenu {
        let bar = MenuBar()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(), sub = NSMenu(title: title)
            for i in items { sub.addItem(i) }
            top.submenu = sub
            bar.addItem(top)
            if title == "Window" { NSApp.windowsMenu = sub }
            if title == "Help" { NSApp.helpMenu = sub }
        }
        func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), s = NSMenu(title: title)
            for x in items { s.addItem(x) }
            i.submenu = s
            return i
        }
        func system(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        var line: NSMenuItem { .separator() }
        let open = { m.project != nil }, some = { !m.selection.isEmpty }, keyed = { !m.keys.isEmpty }, eased = { !m.easable.isEmpty }, clips = { !m.comp.clips.isEmpty }, thrown = { m.project == nil ? m.start.thrown.last : nil }
        // Pictures and titles have no speed.
        let timed = { m.clips.contains { $0.kind.hasSourceTime } }
        // While text is being edited, Cut, Copy, Paste and Undo belong to the text (Undo only as long as there is typing to take back).
        let typing = { ActionItem.typing() }, always = { true }
        func text(_ s: Selector) -> Bool { if typing() { NSApp.sendAction(s, to: nil, from: nil); return true }; return false }
        func typed(redo: Bool) -> Bool {
            guard typing() else { return false }
            guard let u = NSApp.keyWindow?.firstResponder?.undoManager, redo ? u.canRedo : u.canUndo else { return ActionItem.resting() }
            if redo { u.redo() } else { u.undo() }
            return true
        }
        let f = { (n: Int) in key(NSF1FunctionKey + n - 1) }

        menu("chimeraEDIT", [
            ActionItem("About chimeraEDIT", awake: always) { m.panels.settings = .about; m.panels.showSettings = true }, line,
            ActionItem("Settings…", ",", awake: always) { m.panels.showSettings = true },
            line,
            system("Hide chimeraEDIT", #selector(NSApplication.hide(_:)), "h"),
            system("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            system("Show All", #selector(NSApplication.unhideAllApplications(_:))), line,
            system("Quit chimeraEDIT", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("File", [
            ActionItem("New Project", "n") { m.start.create() },
            ActionItem("New Project from Files…", "n", [.command, .option]) { m.start.chooseFiles() },
            ActionItem("Projects…", "o") { m.close() },
            line,
            ActionItem("Import Media…", "i", if: open) { m.chooseFiles() },
            ActionItem("Export…", "e", if: { open() && clips() }) { m.panels.showExport = true },
            ActionItem("Recent Exports", if: { open() && !m.exports.jobs.isEmpty }) { m.panels.over = .exports },
            ActionItem("Save Picture…", "s", [.command, .option], if: { open() && clips() }) { m.savePicture() },
            ActionItem("Copy Picture", if: { open() && clips() }) { m.copyPicture() },
            ActionItem("Save Captions…", if: { open() && m.hasCaptions }) { m.saveCaptions() },
            line,
            ActionItem("Save", "s", if: open) { m.saveByHand() },
            ActionItem("Rename Project…", if: open) { m.panels.renaming = true },
            ActionItem("Project Format", "j", if: open) { m.showFormat() },
            ActionItem("Duplicate Project", if: open) { m.duplicateProject() },
            ActionItem("Earlier Versions…", if: open) { m.panels.toVersions = true; m.panels.over = .history },
            ActionItem("Show Project in Finder", if: open) { m.revealProject() },
            ActionItem("Close Project", "w", [.command, .shift], if: open) { m.close() },
            system("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ])
        menu("Edit", [
            // (Among the projects it brings back what was thrown away.)
            ActionItem("Undo", "z", if: { !m.done.isEmpty || typing() || thrown() != nil }, label: { m.done.last.map { "Undo \($0.name.gist.typeset)" } ?? (thrown() == nil ? "Undo" : "Undo Move to Trash") }, awake: typing) {
                if !typed(redo: false) { if let r = thrown() { m.start.bringBack(r) } else { m.undo() } }
            },
            ActionItem("Redo", "z", [.command, .shift], if: { !m.undone.isEmpty || typing() }, label: { m.undone.last.map { "Redo \($0.name.gist.typeset)" } ?? "Redo" }, awake: typing) { if !typed(redo: true) { m.redo() } },
            ActionItem("History", if: open) { m.panels.over = .history },
            line,
            ActionItem("Cut", "x", awake: typing) { if !text(#selector(NSText.cut(_:))) { m.cut() } },
            ActionItem("Copy", "c", awake: typing) { if !text(#selector(NSText.copy(_:))) { m.copy() } },
            ActionItem("Paste", "v", awake: typing) { if !text(#selector(NSText.paste(_:))) { m.paste() } },
            ActionItem("Paste Effects", "v", [.command, .shift], if: { m.canPasteEffects }) { m.pasteAttributes() },
            ActionItem("Paste Effects and Motion", "v", [.command, .option], if: { m.canPasteEffects }) { m.pasteAttributes(motion: true) },
            ActionItem("Save Effects as Stack…", if: { m.stackable != nil }) { m.saveStack() },
            ActionItem("Duplicate", "d", if: some) { m.duplicate() },
            line,
            ActionItem("Delete", key(NSBackspaceCharacter), [], if: { some() || keyed() || m.transition != nil || m.marker != nil }) { m.deleteSelection() },
            ActionItem("Delete and Close Gap", key(NSBackspaceCharacter), .shift, if: some) { m.deleteSelection(ripple: true) },
            ActionItem("Delete and Leave Gap", key(NSBackspaceCharacter), .option, if: some) { m.deleteLeavingGap() },
            line,
            ActionItem("Select All", "a", awake: typing) {
                if text(#selector(NSText.selectAll(_:))) || (NSApp.keyWindow?.firstResponder as? KeyTaker)?.selectEverything() ?? false { return }
                m.select(Set(m.comp.clips.filter { !$0.locked && !m.comp.lane($0.lane).locked }.map(\.id)))
            },
            ActionItem("Deselect All", "a", [.command, .shift]) { m.clearSelection() },
            ActionItem("Select Everything After Playhead", "a", [.command, .option], if: { let t = m.now; return m.comp.clips.contains { $0.start >= t - 1e-6 } }) { m.select(after: m.now) },
            line,
            ActionItem("Find in Library", "f", if: open) { m.panels.find() },
        ])
        // (Lists that mix kinds of items are put together step by step: as one expression they take the compiler forever.)
        var speeds: [NSMenuItem] = []
        for s in [25.0, 50, 75, 100, 125, 150, 200, 400] {
            speeds.append(ActionItem("\(Int(s)) %", if: timed, on: { m.clip.map { abs($0.speed * 100 - s) < 0.01 } ?? false }) { m.setSpeed(s / 100) })
        }
        speeds += [line,
            ActionItem("Reverse", "r", [.command, .shift], if: timed, on: { m.clip?.playsBackwards ?? false }) { m.reverse() },
            ActionItem("Freeze Frame", "f", .option, if: clips) { m.freeze() },
            ActionItem("Time Remap", "t", [.command, .option], if: { m.clip?.kind.hasSourceTime ?? false }, on: { !(m.clip?.props["timeRemap"]?.keys.isEmpty ?? true) }) { if let k = m.lead { m.remapTime(k) } },
        ]
        speeds.append(line)
        for w in SlowMotion.allCases { speeds.append(ActionItem(w.name, if: { m.clips.contains(where: m.playsVideo) }, on: { m.clips.first(where: m.playsVideo)?.slowMotion == w }) { m.setSlowMotion(w) }) }
        // One pixel of the screen, in points.
        let pixel = { 1 / Double(NSApp.mainWindow?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) }
        // What the picture's own menu does, too.
        let there = { !m.arrangeable.isEmpty }
        var arranging: [NSMenuItem] = [
            ActionItem("Fit to Frame", "f", [.command, .option], if: there) { m.arrange("Fit to Frame") { $0.filling($1, whole: true) } },
            ActionItem("Fill Frame", if: there) { m.arrange("Fill Frame") { $0.filling($1, whole: false) } },
            ActionItem("Picture in Picture", if: there) { m.pictureInPicture() },
            ActionItem("Split Screen", if: there) { m.splitScreen() },
            line,
            ActionItem("Center in Frame", if: there) { m.arrange("Center") { r, _ in r.centered() } },
            ActionItem("Center Horizontally", if: there) { m.arrange("Center Horizontally") { r, _ in r.centered(y: false) } },
            ActionItem("Center Vertically", if: there) { m.arrange("Center Vertically") { r, _ in r.centered(x: false) } },
            ActionItem("Center Anchor", key(NSHomeFunctionKey), [.command, .option], if: there) { m.centerAnchor() },
            sub("Line Up", Lineup.allCases.flatMap { w in (w.begins ? [line] : []) + [ActionItem(w.name, if: { m.arrangeable.count >= w.least }) { m.lineUp(w) }] }),
            line,
            ActionItem("Flip Horizontally", if: there) { m.flip(Vec2(-1, 1)) },
            ActionItem("Flip Vertically", if: there) { m.flip(Vec2(1, -1)) },
        ]
        for (name, by) in [("90° Right", 90.0), ("90° Left", -90), ("180°", 180)] { arranging.append(ActionItem("Rotate \(name)", if: there) { m.arrange("Rotate") { r, _ in r.turned(by) } }) }
        arranging += [line,
            ActionItem("Bring Forward", if: there) { m.bring(forward: true) },
            ActionItem("Send Backward", if: there) { m.bring(forward: false) },
            line,
            ActionItem("Reset Transform", if: there) { m.resetTransform() },
        ]
        let sounds = { m.sounds }
        let hearing: [NSMenuItem] = [
            ActionItem("Duck Under Voice", if: sounds, on: { m.ducks }) { m.duckUnderVoice() },
            ActionItem("Match Loudness", if: sounds) { m.matchLoudness() },
            ActionItem("End with the Picture", if: { m.outlasts }) { m.endWithPicture() },
            line,
            ActionItem("Cut Out Pauses", if: sounds) { m.cutPauses() },
            ActionItem("Captions from Speech…", if: sounds) { m.askForCaptions() },
            line,
            ActionItem("Detach Audio", "s", [.control, .shift], if: { m.clips.contains { $0.kind == .video } }) { m.detachAudio() },
        ]
        let blends = BlendMode.allCases.map { b in ActionItem(b.name, if: some, on: { m.clip?.blend == b }) { setBlend(m, b) } }
        var colors: [NSMenuItem] = [ActionItem("By Kind", if: some, on: { m.clip?.color == nil }) { m.setColor(nil) }, line]
        for n in Palette.names { colors.append(ActionItem(n.prefix(1).uppercased() + n.dropFirst(), if: some, on: { m.clip?.color == n }) { m.setColor(n) }) }
        let several = { m.canStagger }
        var turns: [NSMenuItem] = []
        for (name, t) in [("2 Frames", nil), ("0.1 Seconds", 0.1), ("0.25 Seconds", 0.25), ("0.5 Seconds", 0.5), ("1 Second", 1)] as [(String, Double?)] {
            turns.append(ActionItem(name, if: several) { m.stagger(by: t ?? 2 * m.comp.frame) })
        }
        turns += [line, ActionItem("On the Beats", if: { m.canStagger || m.clips.count == 1 && AppModel.words(m.clips[0]) > 1 }) { m.staggerOnBeats() }, ActionItem("All at Once", if: several) { m.stagger(by: 0) }]
        menu("Clip", [
            ActionItem("Split at Playhead", "b", if: clips) { m.split() },
            ActionItem("Split All Lanes", "b", [.command, .shift], if: clips) { m.split(all: true) },
            ActionItem("Trim Start to Playhead", "[", .option, if: clips) { m.trimToPlayhead(atStart: true) },
            ActionItem("Trim End to Playhead", "]", .option, if: clips) { m.trimToPlayhead(atStart: false) },
            ActionItem("Trim Edge to Playhead", "x", .shift, if: { m.chosenEdge != nil }) { m.trimEdgeToPlayhead() },
            ActionItem("Move Start to Playhead", "[", [], if: some) { m.moveToPlayhead(atStart: true) },
            ActionItem("Move End to Playhead", "]", [], if: some) { m.moveToPlayhead(atStart: false) },
            line,
            sub("Speed", speeds),
            sub("Sound", hearing),
            sub("Transform", arranging),
            sub("Blend Mode", blends),
            sub("Label Color", colors),
            ActionItem("Motion Blur", if: some, on: { m.clip?.motionBlur ?? false }) { m.toggle(\.motionBlur, "Motion Blur") },
            sub("Stagger", turns),
            line,
            ActionItem("Enabled", "e", [.command, .shift], if: some, on: { m.clip?.enabled ?? false }) { m.toggle(\.enabled, "Switch On", "Switch Off") },
            ActionItem("Muted", "m", [.command, .shift], if: some, on: { m.clip?.muted ?? false }) { m.toggle(\.muted, "Mute", "Unmute") },
            ActionItem("Solo", "s", .option, if: some, on: { m.clip?.solo ?? false }) { m.toggle(\.solo, "Solo", "End Solo") },
            ActionItem("Locked", "l", [.command, .option], if: some, on: { m.clip?.locked ?? false }) { m.toggle(\.locked, "Lock", "Unlock") },
            line,
            ActionItem("Move to Lane Above", key(NSUpArrowFunctionKey), .option, if: some) { m.moveLanes(1) },
            ActionItem("Move to Lane Below", key(NSDownArrowFunctionKey), .option, if: some) { m.moveLanes(-1) },
            ActionItem("Close Gaps", if: { !m.gappyLanes.isEmpty }) { m.closeGaps(m.gappyLanes) },
            ActionItem("Link Clips", if: { m.selection.count > 1 }) { m.setLinked(true) },
            ActionItem("Unlink Clips", if: { m.clips.contains { $0.link != nil } }) { m.setLinked(false) },
            ActionItem("Follow a New Null", if: { m.canFollow }) { m.followNull() },
            ActionItem("Follow Something in the Video…", if: { m.canFollowInVideo }) { m.openFollowing() },
            ActionItem("Nest Clips", "g", .option, if: some) { m.nest() },
            ActionItem("Unnest Clips", "g", [.option, .shift], if: { !m.unnestable.isEmpty }) { m.unnest() },
            ActionItem("Open Nested Clip", "]", if: { m.clip?.kind == .comp }) { if let c = m.clip?.comp { m.enter(c) } },
            ActionItem("Leave Nested Clip", "[", if: { !m.trail.isEmpty }) { m.leave(to: m.trail.count - 1) },
            line,
            ActionItem("Rename…", "\r", [], if: some) { m.timeline.renaming = m.lead },
        ])
        menu("Animate", [
            ActionItem("Show Keyframes", "u", [], if: some, on: { m.timeline.shown == nil && m.lead.map { m.timeline.opened.contains($0) } ?? false }) { toggleRows(m) },
            ActionItem("Curve Editor", "g", [], if: open, on: { m.panels.showCurves }) { m.panels.showCurves.toggle() },
            line,
            ActionItem("Add Keyframe", "k", .option, if: some) { m.addKeys() },
            // (⌥S is Solo, on the sound's side of the Clip menu.)
            sub("Set Keyframe", [("Position", "position", "p"), ("Scale", "scale", ""), ("Rotation", "rotation", "r"), ("Opacity", "opacity", "t"), ("Anchor", "anchor", "a")].map { name, id, key in
                ActionItem("\(name) Keyframe", key, .option, if: some, on: { m.hasKeys(id) }) { m.toggleKeys(id) }
            }),
            ActionItem("Easy Ease", f(9), [], if: eased) { m.easyEase() },
            ActionItem("Easy Ease In", f(9), .shift, if: eased) { m.easyEase(out: false) },
            ActionItem("Easy Ease Out", f(9), [.command, .shift], if: eased) { m.easyEase(into: false) },
            ActionItem("Linear", if: eased) { m.setSides(.linear) },
            ActionItem("Smooth", if: eased) { m.setSides(.auto) },
            // (With ⌘ it is the system's: Hide Others.)
            ActionItem("Hold", "h", .option, if: eased) { m.setSides(.hold) },
            sub("Curve", Easing.all.map { c in ActionItem(c.name, if: eased) { m.setCurve(c) } }),
            ActionItem("Reverse Keyframes", if: keyed) { m.reverseKeys() },
            ActionItem("Rove Across Time", if: { m.canRove }) { m.rove() },
            ActionItem("Turn Along Its Path", if: { m.canTurnAlongPath }, on: { m.turnsAlongPath }) { m.turnAlongPath() },
            line,
            ActionItem("Next Keyframe", "k", [], if: clips) { m.jumpKey(nil, 1) },
            ActionItem("Previous Keyframe", "k", .shift, if: clips) { m.jumpKey(nil, -1) },
            line,
        ] + MotionPreset.Group.allCases.map { g in
            sub(g == .enter ? "Bring In" : (g == .leave ? "Send Out" : g.name), PresetRegistry.shared.motions.filter { $0.group == g }.map { p in ActionItem(p.name, if: clips) { m.use(.motion(p.id)) } })
        })
        menu("Insert", [
            ActionItem("Text", "t", .control, if: open) { m.use(.element("text")) },
            sub("Shape", ClipProps.shapes.filter { $0.id != "path" }.map { o in ActionItem(o.name, if: open) { m.use(.element(o.id)) } }),
            ActionItem("Solid", "y", if: open) { m.use(.element("solid")) },
            ActionItem("Adjustment Clip", "y", [.command, .option], if: open) { m.use(.element("adjustment")) },
            ActionItem("Null", "y", [.command, .option, .shift], if: open) { m.use(.element("null")) },
            ActionItem("Gap", "w", .option, if: clips) { m.addGap() },
            line,
            sub("Title", TitlePreset.Group.allCases.map { g in sub(g.name, PresetRegistry.shared.titles.filter { $0.group == g }.map { t in ActionItem(t.name, if: open) { m.use(.title(t.id)) } }) }),
            sub("Background", Catalog.pictures(filling: true).sorted { $0.name < $1.name }.map { d in ActionItem(d.name, if: open) { m.use(.generator(d.id, preset: nil)) } }),
            sub("Overlay", Catalog.pictures(filling: false).sorted { $0.name < $1.name }.map { d in ActionItem(d.name, if: open) { m.use(.generator(d.id, preset: nil)) } }),
            line,
            ActionItem("Cross Dissolve", "t", if: clips) { m.use(.transition("crossfade", preset: nil)) },
            // On the shelves of the library: in one list they'd be longer than the screen is high.
            sub("Transition", Catalog.shelves(.transitions).map { s in sub(s.title, s.cards.map { c in ActionItem(c.name, if: clips) { m.use(c.item) } }) }),
        ])
        menu("Effects", EffectCategory.allCases.filter { $0 != .transition && $0 != .generate }.compactMap { c in
            let list = EffectRegistry.shared.all.filter { $0.category == c }.sorted { $0.name < $1.name }
            return list.isEmpty ? nil : sub(c.name, list.map { d in ActionItem(d.name, if: clips) { m.use(.effect(d.id, preset: nil)) } })
        })
        menu("Mark", [
            ActionItem("Add Marker", "m", [], if: open) { m.addMarker() },
            ActionItem("Add Beat", "m", .option, if: open) { m.addMarker(.beat) },
            ActionItem("Find Beats", if: { m.music != nil }) { m.findBeats() },
            ActionItem("Fit Cuts to Beats", if: { m.canFitCuts }) { m.fitCuts() },
            ActionItem("Find Scene Cuts", if: { m.clip?.kind == .video }) { if let id = m.clip?.media { m.findScenes(id) } },
            ActionItem("Remove All Markers", if: { m.comp.markers.contains { $0.kind != .beat } }) { m.clearMarkers(beats: false) },
            ActionItem("Remove All Beats", if: { m.comp.markers.contains { $0.kind == .beat } }) { m.clearMarkers(beats: true) },
            line,
            ActionItem("Range Start", "i", [], if: open) { m.setRange(start: .some(m.now)) },
            ActionItem("Range End", "o", [], if: open) { m.setRange(end: .some(m.now)) },
            ActionItem("Range Around Clips", "x", [], if: clips) { m.rangeAroundClips() },
            ActionItem("Clear Range", "x", .option, if: { m.comp.rangeIn != nil || m.comp.rangeOut != nil }) { m.setRange(start: .some(nil), end: .some(nil)) },
            ActionItem("Delete Range", key(NSBackspaceCharacter), .command, if: { m.comp.rangeIn != nil || m.comp.rangeOut != nil }) { m.deleteRange() },
            line,
            ActionItem("Next Cut", key(NSDownArrowFunctionKey), [], if: clips) { m.player.jump(1) },
            ActionItem("Previous Cut", key(NSUpArrowFunctionKey), [], if: clips) { m.player.jump(-1) },
            ActionItem("Next Marker", key(NSDownArrowFunctionKey), .shift, if: { !m.comp.markers.isEmpty }) { m.player.jumpMarker(1) },
            ActionItem("Previous Marker", key(NSUpArrowFunctionKey), .shift, if: { !m.comp.markers.isEmpty }) { m.player.jumpMarker(-1) },
            ActionItem("Go to Start", key(NSHomeFunctionKey), [], if: open) { m.player.seek(0); m.timeline.reveal(0) },
            ActionItem("Go to End", key(NSEndFunctionKey), [], if: open) { m.player.seek(m.comp.duration); m.timeline.reveal(m.comp.duration) },
        ])
        menu("View", [
            ActionItem("Command Palette…", "k", if: { m.panels.question == nil && !m.panels.showExport }, awake: always) { if m.panels.over != .palette { m.palette.open() }; m.panels.toggle(.palette) },
            line,
            ActionItem("Play", " ", [], if: { clips() || !(m.library?.pickedFiles.isEmpty ?? true) }, label: { m.player.busy ? "Pause" : "Play" }) { m.player.toggle() },
            ActionItem("Play Around Playhead", "/", [], if: clips) { m.playAround() },
            ActionItem("Loop", "l", if: open, on: { m.player.loop }) { m.player.loop.toggle() },
            sub("Playback Quality", Player.Quality.allCases.map { q in ActionItem(q.name, if: open, on: { m.player.quality == q }) { m.player.quality = q } }),
            line,
            ActionItem("Zoom In", "=", if: open) { m.zoom(by: 1.5) },
            ActionItem("Zoom Out", "-", if: open) { m.zoom(by: 1 / 1.5) },
            ActionItem("Zoom to Fit", "z", .shift, if: open) { m.zoomToFit() },
            ActionItem("Zoom to Selection", "z", .option, if: clips) { m.zoomToSelection() },
            ActionItem("Snapping", "n", [], if: open, on: { m.timeline.snapping }) { m.timeline.snapping.toggle() },
            ActionItem("Skimming", "s", .control, if: open, on: { m.timeline.skimming }) { m.timeline.skimming.toggle() },
            ActionItem("Magnetic Lane", "n", .option, if: open, on: { m.comp.magnetic }) { m.editComp("Magnetic Lane") { $0.magnetic.toggle(); Timeline.pack(&$0) } },
            line,
            ActionItem("Library", "1", [.command, .option], if: open, on: { m.panels.showLibrary }) { m.panels.showLibrary.toggle() },
            sub("Browse", PanelState.Library.allCases.map { t in ActionItem(t.name, t.key, if: open, on: { m.panels.showLibrary && m.panels.library == t }) { m.browse(t) } }),
            ActionItem("Inspector", "2", [.command, .option], if: open, on: { m.panels.showInspector }) { m.panels.showInspector.toggle() },
            ActionItem("Agent Activity", "3", [.command, .option], on: { m.panels.showAgents }) { m.panels.showAgents.toggle() },
            line,
            ActionItem("Handles on the Picture", "h", .shift, if: open, on: { m.viewer.handles }) { m.viewer.handles.toggle() },
            ActionItem("Snapping on the Picture", if: open, on: { m.viewer.snapping }) { m.viewer.snapping.toggle() },
            ActionItem("Safe Areas", "'", if: open, on: { m.viewer.guides }) { m.viewer.guides.toggle() },
            ActionItem("Grid", "'", [.command, .option], if: open, on: { m.viewer.grid }) { m.viewer.grid.toggle() },
            ActionItem("Checkerboard", if: open, on: { m.viewer.checker }) { m.viewer.checker.toggle() },
            line,
            ActionItem("Fit Picture", if: open, on: { m.viewer.zoom == nil }) { m.viewer.show(zoom: nil) },
            ActionItem("Actual Size", if: open, on: { m.viewer.zoom.map { abs($0 - pixel()) < 0.002 } ?? false }) { m.viewer.show(zoom: pixel()) },
            ActionItem("Picture Only", "f", [.command, .shift], if: open, on: { m.viewer.fullScreen }) { m.viewer.fullScreen.toggle() },
            line,
            system("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        menu("Window", [system("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), system("Zoom", #selector(NSWindow.performZoom(_:)))])
        menu("Help", [
            ActionItem("Keyboard Shortcuts", "/", if: { m.panels.question == nil && !m.panels.showExport }, awake: always) { m.panels.toggle(.shortcuts) },
            ActionItem("Show Me Around", if: open) { m.tour.start() },
            ActionItem("Connect an Agent…") { m.panels.connecting = true; m.panels.over = .agents },
        ])
        return bar
    }

    private static func setBlend(_ m: AppModel, _ b: BlendMode) {
        let ids = m.selection
        m.editComp("\(b.name) Blend") { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i].blend = b } }
    }

    /// U, as in After Effects: the animated properties of the selected clips, or away with them.
    static func toggleRows(_ m: AppModel) {
        // (After P, S, R or T, which show one row, it shows all that move.)
        let ids = m.selection, some = m.timeline.shown != nil
        m.timeline.shown = nil
        if !some, ids.isSubset(of: m.timeline.opened) { m.timeline.opened.subtract(ids) } else { m.timeline.opened.formUnion(ids) }
    }
}
