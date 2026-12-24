import AppKit
import EditCore

/// A view with keys of its own. While it has the focus it is asked before the window's shortcuts: arrow keys in a grid, Space in a list of files.
@MainActor
protocol KeyTaker: AnyObject {
    /// True when the key was used.
    func take(_ e: NSEvent) -> Bool
    /// What Select All means while it has the keys. False when that is the clips, as everywhere else.
    func selectEverything() -> Bool
}
extension KeyTaker { func selectEverything() -> Bool { false } }

/// Single keys: tools, playing, the properties of a clip. They work wherever the focus is, except while typing.
/// (Shortcuts with ⌘ and the ones shown in menus are the menus' own.)
@MainActor
enum Shortcuts {
    /// Over a file in the library the keys do something else than what the menus say.
    static let overFiles = "A file in the library, pointed at or chosen"
    /// For the shortcut sheet.
    static let list: [(group: String, items: [(String, String)])] = [
        ("Playing", [("Space", "Play or pause"), ("J  K  L", "Backwards, stop, forwards"), ("←  →", "One frame"), ("⇧←  ⇧→", "Ten frames"), ("↑  ↓", "Previous and next cut"), ("⇧↑  ⇧↓", "Previous and next marker or beat")]),
        (overFiles, [("I  O", "Mark the part to use"), ("X", "Clear the marks"), ("Space", "Play it"), ("E", "Append at the end"), ("W", "Insert at the playhead"), ("Q", "Connect over the playhead"), ("D", "Overwrite at the playhead"), ("R", "Replace the selected clip")]),
        ("Tools", [("V  or  A", "Select"), ("B", "Blade"), ("Y", "Slip, with ⌥ slide"), ("H", "Pan"), ("Z", "Zoom"), ("N", "Snapping on or off")]),
        ("On the picture", [("Q", "Draw a rectangle, Q again an ellipse"), ("W", "Pen"), ("C", "Crop"), ("⌘ arrows", "Move by a pixel, with ⇧ by ten"), ("⌥ drag", "Move a copy; on the cross, the anchor"), ("⌘ held", "Without snapping"), ("⇧⌘F", "Only the picture")]),
        ("Properties", [("P", "Position"), ("S", "Scale"), ("R", "Rotation"), ("T", "Opacity"), ("U", "Everything animated"), ("E", "The effects, one after the other"), ("G", "Curve editor"), ("F9", "Easy ease"), ("⌥ click", "On a diamond: write an expression")]),
        ("Clip", [(",  .", "Move by a frame, or trim the edge clicked last"), ("⇧,  ⇧.", "The same by ten frames"), ("⌥ drag", "Copy a clip; on an edge, move the cut"), ("⌘ held", "Without snapping")]),
        ("Marking", [("M", "Marker"), ("I  O", "Range start and end"), ("⌥X", "Clear the range")]),
    ]

    /// True when the key was used.
    static func handle(_ e: NSEvent, _ m: AppModel) -> Bool {
        guard m.project != nil, !(e.window?.firstResponder is NSText), e.modifierFlags.intersection([.command, .control]).isEmpty else { return false }
        if m.looked?(e) ?? false { return true }
        // Return is for the tool that asks for it over the picture, also when the timeline was clicked last (where it would rename the clip).
        // (Held a little too long it would do both.)
        if [36, 76].contains(e.keyCode), e.isARepeat || m.finishTool() { return true }
        if let v = e.window?.firstResponder as? KeyTaker, v.take(e) { return true }
        let shift = e.modifierFlags.contains(.shift), option = e.modifierFlags.contains(.option)
        switch Int(e.keyCode) {
        case 123: if option { return false }; m.player.step(shift ? -10 : -1); return true
        case 124: if option { return false }; m.player.step(shift ? 10 : 1); return true
        case 125: if option { return false }; if shift { m.player.jumpMarker(1) } else { m.player.jump(1) }; return true
        case 126: if option { return false }; if shift { m.player.jumpMarker(-1) } else { m.player.jump(-1) }; return true
        case 49: if e.isARepeat { return true }; if option || shift { return false }; m.player.toggle(); return true
        case 53: return escape(m)
        case 51, 117: if option { return false }; m.deleteSelection(ripple: shift); return true
        default: break
        }
        guard !option, let k = e.charactersIgnoringModifiers?.lowercased() else { return false }
        switch k {
        case "v", "a": m.timeline.tool = .select; m.viewer.tool = .select
        case "q": m.viewer.tool = m.viewer.tool == .rectangle ? .ellipse : .rectangle
        case "w": m.viewer.tool = .pen
        case "c": m.viewer.tool = .crop
        case "b": m.timeline.tool = .blade
        case "y": m.timeline.tool = .slip
        case "h": if shift { return false }; m.timeline.tool = .hand
        case "z": if shift { return false }; m.timeline.tool = .zoom
        case "j": m.player.shuttle(-1)
        case "k": if m.player.playing { m.player.pause() } else if m.player.stopped.timeIntervalSinceNow < -1 { m.jumpKey(nil, shift ? -1 : 1) }
        case "l": m.player.shuttle(1)
        case "?": m.playAround()
        case ",", "<": m.nudge(shift ? -10 : -1)
        case ".", ">": m.nudge(shift ? 10 : 1)
        case "p": show("position", m, adding: shift)
        case "s": show("scale", m, adding: shift)
        case "r": show("rotation", m, adding: shift)
        case "t": show("opacity", m, adding: shift)
        case "e": m.showEffects()
        default: return false
        }
        return true
    }

    /// Shows a property's row under the selected clips; with Shift next to the ones that are there.
    static func show(_ id: String, _ m: AppModel, adding: Bool = false) {
        let all = m.clips, ids = Set(all.filter { $0.spec(id) != nil }.map(\.id))
        guard !ids.isEmpty else { if all.isEmpty { m.say("Select a clip first.") } else { m.sayMissing(id, all) }; return }
        if adding, var s = m.timeline.shown { if s.contains(id) { s.remove(id) } else { s.insert(id) }; m.timeline.shown = s } else if m.timeline.shown == [id], ids.isSubset(of: m.timeline.opened) {
            m.timeline.opened.subtract(ids); m.timeline.shown = nil
            return
        } else { m.timeline.shown = [id] }
        m.timeline.opened.formUnion(ids)
    }

    /// Escape gives up what is going on, one thing at a time.
    private static func escape(_ m: AppModel) -> Bool {
        if let stop = m.giveUp { m.giveUp = nil; stop() } else if m.viewer.picking { m.viewer.endPick(nil) } else if m.gesture != nil { m.cancelGesture() } else if m.viewer.fullScreen { m.viewer.fullScreen = false } else if m.timeline.tool != .select || m.viewer.tool != .select { m.timeline.tool = .select; m.viewer.tool = .select } else if let stop = m.ongoing?.stop { stop() } else if !m.keys.isEmpty { m.keys = [] } else if m.edge != nil { m.edge = nil } else { m.clearSelection() }
        return true
    }
}
