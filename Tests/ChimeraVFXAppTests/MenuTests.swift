import AppKit
import Testing
@testable import ChimeraVFXApp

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

    /// ⇧⌘Z with nothing to redo is no ⌘Z.
    @Test func redoingNothingUndoesNothing() throws {
        _ = NSApplication.shared
        let m = try ModelBench.open(), bar = MainMenu.build(m, AppDelegate())
        func press(_ f: CGEventFlags) throws -> Bool {
            let k = try #require(CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: 6, keyDown: true))
            k.flags = f
            let e = try #require(NSEvent(cgEvent: k))
            return bar.performKeyEquivalent(with: e)
        }
        m.edit("One") { $0.name = "One" }
        #expect(try !press([.maskCommand, .maskShift]) && m.done.count == 1)
        #expect(try press(.maskCommand) && m.done.isEmpty && m.undone.count == 1)
        #expect(try press([.maskCommand, .maskShift]) && m.done.count == 1)
    }
}
