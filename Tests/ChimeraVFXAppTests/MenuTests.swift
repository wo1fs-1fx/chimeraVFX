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
}
