#if DEBUG
import AppKit

/// Menus and popovers in scripted runs. A menu never comes up on the display: it is printed, and the item the step names in
/// "choose" ("Reset", or "Limit to Mask/New Ellipse") is chosen at once.
@MainActor
enum DriverMenus {
    static var choice: String?

    static func install() {
        let here: @convention(block) (NSMenu, NSMenuItem?, NSPoint, NSView?) -> Bool = { m, _, _, _ in MainActor.assumeIsolated { open(m) }; return true }
        if let m = class_getInstanceMethod(NSMenu.self, #selector(NSMenu.popUp(positioning:at:in:))) { method_setImplementation(m, imp_implementationWithBlock(here)) }
        let context: @convention(block) (AnyClass, NSMenu, NSEvent, NSView) -> Void = { _, m, _, _ in MainActor.assumeIsolated { open(m) } }
        if let m = class_getClassMethod(NSMenu.self, #selector(NSMenu.popUpContextMenu(_:with:for:))) { method_setImplementation(m, imp_implementationWithBlock(context)) }
    }

    private static func title(_ i: NSMenuItem) -> String {
        if i.isSeparatorItem { return "–" }
        return (i.state == .on ? "✓" : "") + i.title + (i.hasSubmenu ? " ▸" : "") + (i.isEnabled ? "" : " (off)")
    }

    private static func open(_ menu: NSMenu) {
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        print("driver: menu: " + menu.items.map(title).joined(separator: " | "))
        guard let c = choice else { return }
        choice = nil
        var m = menu
        let parts = c.split(separator: "/").map(String.init)
        for (n, p) in parts.enumerated() {
            guard let i = m.items.firstIndex(where: { $0.title == p }) ?? m.items.firstIndex(where: { $0.title.hasPrefix(p) }) else { print("driver: no menu item \(p)"); return }
            if n == parts.count - 1 {
                if m.items[i].isEnabled { m.performActionForItem(at: i) } else { print("driver: \(c) is disabled") }
            } else if let s = m.items[i].submenu {
                s.delegate?.menuNeedsUpdate?(s)
                s.update()
                print("driver: submenu: " + s.items.map(title).joined(separator: " | "))
                m = s
            }
        }
    }
}
#endif
