import AppKit
@testable import ChimeraEditApp
import Testing

/// The menu bar.
@MainActor @Suite(.serialized)
struct MenuTests {
    @Test func everyKeyIsThereOnce() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open()
        var seen: [String: String] = [:]
        func walk(_ menu: NSMenu) {
            for i in menu.items {
                if let s = i.submenu { walk(s) }
                guard !i.keyEquivalent.isEmpty else { continue }
                let k = "\(i.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask).rawValue) \(i.keyEquivalent)"
                if let other = seen[k] { Issue.record("“\(i.title)” and “\(other)” have the same key") }
                seen[k] = i.title
            }
        }
        walk(MainMenu.build(m, AppDelegate()))
        #expect(seen.count > 60)
    }

    /// Among the projects nothing of the editor is offered: a key would change unseen what the next project looks like.
    @Test func theEditorsCommandsWaitForAProject() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open(), view = try #require(MainMenu.build(m, AppDelegate()).items.first { $0.submenu?.title == "View" }?.submenu)
        func ready(_ menu: NSMenu) -> [String] { menu.items.flatMap { i in i.submenu.map(ready) ?? ((i as? ActionItem)?.ready ?? false ? [i.title] : []) } }
        #expect(ready(view).count > 20)
        m.close()
        #expect(ready(view) == ["Command Palette…", "Agent Activity"])
    }

    /// Presses a key of the keyboard. True when a menu item used it.
    private func press(_ bar: NSMenu, _ code: CGKeyCode, _ f: CGEventFlags = []) throws -> Bool {
        let k = try #require(CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: code, keyDown: true))
        k.flags = f
        return bar.performKeyEquivalent(with: try #require(NSEvent(cgEvent: k)))
    }

    /// ⇧⌘Z with nothing to redo is no ⌘Z.
    @Test func redoingNothingUndoesNothing() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open(), bar = MainMenu.build(m, AppDelegate())
        m.edit("One") { $0.name = "One" }
        #expect(try !press(bar, 6, [.maskCommand, .maskShift]) && m.done.count == 1)
        #expect(try press(bar, 6, .maskCommand) && m.done.isEmpty && m.undone.count == 1)
        #expect(try press(bar, 6, [.maskCommand, .maskShift]) && m.done.count == 1)
    }

    /// While text is written its keys belong to it: letters with Option, arrows, and everything that deletes.
    @Test func keysBelongToTheText() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8)]; p.mainComp.rangeIn = 1; p.mainComp.rangeOut = 2 }, bar = MainMenu.build(m, AppDelegate()), before = ActionItem.typing
        defer { ActionItem.typing = before }
        let letters: [CGKeyCode] = Array(0...9) + Array(11...17) + [30, 31, 32, 33, 34, 35, 37, 38, 40, 45, 46, 49], others: [CGKeyCode] = [36, 51, 115, 119, 123, 124, 125, 126]
        m.select("a")
        ActionItem.typing = { true }
        for code in letters + others { for f in [[], .maskShift, .maskAlternate] as [CGEventFlags] { #expect(try !press(bar, code, f), "key \(code) with \(f.rawValue)") } }
        #expect(try !press(bar, 51, .maskCommand) && m.done.isEmpty && m.comp.markers.isEmpty)
        // Else they are the menus'.
        ActionItem.typing = { false }
        #expect(try press(bar, 35, .maskAlternate) && m.comp.clip("a")?.props["position"]?.keys.count == 1)
        #expect(try press(bar, 51, .maskCommand) && m.comp.duration == 7)
        #expect(try press(bar, 51) && m.comp.duration == 6)
    }

    /// ⌘B and ⌘D while a title is written are about its words, in a small field they are the timeline's. Saving and undoing work everywhere.
    @Test func wordsAreNoClips() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4)] }, bar = MainMenu.build(m, AppDelegate()), before = (ActionItem.typing, ActionItem.writing)
        defer { (ActionItem.typing, ActionItem.writing) = before }
        m.select("a"); m.player.seek(1)
        (ActionItem.typing, ActionItem.writing) = ({ true }, { true })
        for (code, f) in [(11, []), (11, .maskShift), (2, []), (17, []), (17, .maskAlternate), (15, .maskShift), (16, [])] as [(CGKeyCode, CGEventFlags)] { #expect(try !press(bar, code, [.maskCommand, f]), "key \(code)") }
        #expect(m.done.isEmpty)
        #expect(try press(bar, 1, .maskCommand))
        ActionItem.writing = { false }
        #expect(try press(bar, 11, .maskCommand) && m.comp.clips.count == 2)
    }

    /// Undo says what was done: what was cut wasn't deleted.
    @Test func whatIsCutIsCut() throws {
        let m = try ModelBench.open { p in p.mainComp.clips = [.plain("a", 0, 4), .plain("b", 4, 8)] }
        m.select("a"); m.cut()
        #expect(m.done.last?.name == "Cut Clip" && m.comp.clips.count == 1)
        m.undo(); m.select(["a", "b"]); m.cut()
        #expect(m.done.last?.name == "Cut Clips" && m.comp.clips.isEmpty)
    }
}
