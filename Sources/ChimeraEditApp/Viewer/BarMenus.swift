import AppKit
import SwiftUI

/// Lies over a label and makes it the button of a menu. It opens the moment the mouse button goes down, so an item can be taken in one movement.
struct MenuPad: NSViewRepresentable {
    let name: String
    var help: String?
    /// What is chosen now, for VoiceOver: it reads this instead of the label.
    var value: String?
    @Binding var over: Bool
    let items: @MainActor () -> [NSMenuItem]

    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ v: Pad, context: Context) {
        v.items = items
        v.hover = { if over != $0 { over = $0 } }
        v.isOn = context.environment.isEnabled
        v.toolTip = help ?? name
        v.setAccessibilityLabel(name)
        v.setAccessibilityValue(value)
        v.setAccessibilityEnabled(v.isOn)
    }

    final class Pad: NSView {
        var items: @MainActor () -> [NSMenuItem] = { [] }
        var hover: (Bool) -> Void = { _ in }
        var isOn = true

        init() {
            super.init(frame: .zero)
            setAccessibilityElement(true)
            setAccessibilityRole(.popUpButton)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { fatalError("made in code") }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseEntered(with e: NSEvent) { hover(isOn && bounds.contains(convert(e.locationInWindow, from: nil))) }
        override func mouseExited(with e: NSEvent) { hover(false) }
        override func mouseDown(with e: NSEvent) { open() }
        override func accessibilityPerformPress() -> Bool { open(); return true }

        private func open() {
            guard isOn else { return }
            let menu = NSMenu()
            for i in items() { menu.addItem(i) }
            menu.appearance = window?.effectiveAppearance
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
            // The menu kept the pointer to itself: it may be anywhere by now.
            if let w = window { hover(bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil))) }
        }
    }
}

/// A symbol that opens a menu, in the look of `IconButton`.
struct GlyphMenu: View {
    let symbol: String
    let name: String
    var on = false
    let items: @MainActor () -> [NSMenuItem]
    @State private var over = false

    var body: some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle((on ? Theme.accent : (over ? Theme.text : Theme.text2)).ui).accessibilityHidden(true)
            .frame(width: 24, height: 24).background(RoundedRectangle(cornerRadius: 6).fill((on ? Theme.wash : (over ? Theme.hover.faded(0.7) : .clear)).ui))
            .overlay(MenuPad(name: name, over: $over, items: items))
    }
}
