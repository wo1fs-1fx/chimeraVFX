import AppKit
@testable import ChimeraEditApp
import EditCore
import SwiftUI
import Testing

/// Typing into fields: the real ones, in a window that is never shown.
@MainActor @Suite(.serialized)
struct FieldTests {
    /// A window with one field, and what was changed there.
    @MainActor private final class Desk<V> {
        let ring = FieldRing()
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 160, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        private(set) var changes: [V] = []

        init<F: View>(_ field: (@escaping (V, Bool) -> Void) -> F) {
            _ = NSApplication.shared
            window.isReleasedWhenClosed = false
            let view = field { [weak self] v, _ in self?.changes.append(v) }
            window.contentView = NSHostingView(rootView: view.environment(\.fieldRing, ring))
            window.contentView?.layoutSubtreeIfNeeded()
        }

        var editor: NSTextView? { window.firstResponder as? NSTextView }
        /// Starts typing, and gives back what is there. (Saving ends typing in every window. When another suite does that right now, it is started again.)
        func begin() async -> String? {
            for _ in 0..<20 where editor == nil { ring.wanted = "a"; await ModelBench.until(1) { editor != nil } }
            return editor?.string
        }
        func type(_ s: String) { editor?.insertText(s, replacementRange: NSRange(location: 0, length: editor?.string.utf16.count ?? 0)) }
        func press(_ s: Selector) { editor?.doCommand(by: s) }
        func leave() async { window.makeFirstResponder(nil); await gone() }
        /// (The field goes with the next picture of the window.)
        func gone() async { await ModelBench.until(8) { editor == nil && !hasField(window.contentView) } }
        private func hasField(_ v: NSView?) -> Bool { v is NSTextField || v is NSTextView || v?.subviews.contains(where: hasField) ?? false }
    }
    private func number(_ v: Double, words: NumberField.Words? = nil, mixed: Bool = false) -> Desk<Double> {
        Desk { NumberField(v, mixed: mixed, words: words, place: "a", change: $0) }
    }

    /// A number shows fewer digits than it has. Clicking it and leaving again isn't a change.
    @Test func readingANumberDoesntChangeIt() async {
        let d = number(100.0 / 3)
        #expect(await d.begin() == "33.3333")
        await d.leave()
        #expect(await d.begin() == "33.3333")
        d.press(#selector(NSResponder.insertNewline(_:)))
        await d.gone()
        #expect(d.changes == [])
        let t = number(1.2345, words: .init(show: { String(format: "%.1fs", $0) }, read: { s, _ in Double(s.dropLast()) }))
        #expect(await t.begin() == "1.2s")
        await t.leave()
        #expect(t.changes == [])
        let m = number(5, mixed: true)
        #expect(await m.begin() == "")
        await m.leave()
        #expect(m.changes == [])
    }

    /// Typing that ends and begins again in the same moment goes on in the same field. It once stayed there, and nothing could be typed or ended in it.
    @Test func beginningAgainAtOnce() async {
        let d = number(5)
        _ = await d.begin()
        d.window.makeFirstResponder(nil)
        #expect(await d.begin() == "5")
        d.type("7")
        await d.leave()
        #expect(d.changes == [7] && d.editor == nil)
    }

    @Test func typingANumber() async {
        let v = 100.0 / 3, d = number(v)
        _ = await d.begin()
        d.type("12")
        await d.leave()
        _ = await d.begin()
        d.type("+1")
        d.press(#selector(NSResponder.insertNewline(_:)))
        await d.gone()
        #expect(d.changes == [12, v + 1])
        _ = await d.begin()
        d.type("99")
        d.press(#selector(NSResponder.cancelOperation(_:)))
        await d.gone()
        _ = await d.begin()
        d.type("seven")
        await d.leave()
        #expect(d.changes.count == 2)
        // Several values that differ: also when it is the one of the first.
        let m = number(5, mixed: true)
        _ = await m.begin()
        m.type("5")
        await m.leave()
        #expect(m.changes == [5])
    }

    /// A volume can be typed in decibels. "-6 dB" once was −6 %, which is silence.
    @Test func decibelsInAFieldOfPercents() async {
        for (text, now, v) in [("-6 dB", 100.0, 50.12), ("\u{2212}6dB", 80, 50.12), ("0 dB", 40, 100), ("+6 dB", 50, 99.76), ("-=6 dB", 50, 25.06), ("50%", 80, 50), ("+10", 50, 60)] {
            let d = Desk<Double> { NumberField(now, range: 0...400, unit: "%", place: "a", change: $0) }
            _ = await d.begin()
            d.type(text)
            await d.leave()
            #expect(d.changes.count == 1 && abs((d.changes.first ?? 0) - v) < 0.01, "\(text): \(d.changes)")
        }
    }

    /// The arrow keys change it at once. Leaving isn't another change.
    @Test func arrowKeysInANumber() async {
        let v = 100.0 / 3, d = number(v)
        _ = await d.begin()
        d.press(#selector(NSResponder.moveUp(_:)))
        d.press(#selector(NSResponder.moveUp(_:)))
        await d.leave()
        #expect(d.changes == [v + 1, v + 2])
        _ = await d.begin()
        d.type("7")
        d.press(#selector(NSResponder.moveDown(_:)))
        await d.leave()
        #expect(d.changes.last == 6 && d.changes.count == 3)
    }

    /// Tab goes on to the next field. When there is no other, it ends typing: starting again at once would leave a field that keeps nothing.
    @Test func tabInTheOnlyField() async {
        let d = number(5)
        d.ring.order = { ["a"] }
        _ = await d.begin()
        d.type("6")
        d.press(#selector(NSResponder.insertTab(_:)))
        await d.gone()
        #expect(d.changes == [6] && d.editor == nil)
        #expect(await d.begin() == "5")
        d.type("7")
        await d.leave()
        #expect(d.changes == [6, 7])
    }

    /// Undo takes back letters in the text someone types in. The window keeps none of them: they would outlive the text's view, and Undo would crash.
    @Test func undoInTextAfterOtherText() async {
        let h = TextBox.Handle(), d = Desk<String> { TextBox(text: "", handle: h, change: $0) }
        for t in ["one", "two"] { h.focus(); await ModelBench.until(8) { d.editor != nil }; d.type(t); await d.leave() }
        #expect(d.changes.last == "two" && d.window.undoManager?.canUndo != true)
        h.focus()
        #expect(d.editor?.undoManager?.canUndo == false)
        d.type("three")
        d.editor?.undoManager?.undo()
        #expect(d.editor?.string == "" && d.changes.last == "")
        // Also when typing begins again in the same moment.
        d.type("four")
        d.window.makeFirstResponder(nil)
        h.focus()
        #expect(d.editor?.string == "four" && d.editor?.undoManager?.canUndo == false)
        await d.leave()
    }

    /// A page of credits leaves the settings below it within reach: a dozen lines show, the others move in the field. It once grew with all of them, and a very long text stopped the app.
    @Test func textOfManyLines() async {
        func lines(_ n: Int) -> String { (1...n).map { "Line \($0)" }.joined(separator: "\n") }
        func tall(_ s: String) -> CGFloat { NSHostingView(rootView: TextBox(text: s) { _, _ in }.frame(width: 160)).fittingSize.height }
        #expect(tall(lines(3)) < tall(lines(TextBox.most)) && tall(lines(TextBox.most)) == tall(lines(3000)))
        let h = TextBox.Handle(), d = Desk<String> { TextBox(text: lines(300), handle: h, change: $0) }
        h.focus()
        await ModelBench.until(8) { d.editor != nil }
        let v = d.editor
        v?.moveToEndOfDocument(nil)
        v?.insertText("!", replacementRange: v?.selectedRange() ?? NSRange())
        // The end is in sight, where something is typed.
        let shown = v?.enclosingScrollView?.documentVisibleRect ?? .zero, all = v?.bounds ?? .zero
        #expect(shown.maxY >= all.maxY - 1 && shown.height < all.height / 4, "\(shown) of \(all)")
        await d.leave()
        #expect(d.changes.last == lines(300) + "!")
    }

    @Test func readingAColorDoesntChangeIt() async {
        let d = Desk<RGBA> { ColorWell(color: RGBA(0.1234, 0.5, 0.777), id: "a", place: "a", change: $0) }
        #expect(await d.begin() != nil)
        await d.leave()
        #expect(d.changes == [])
        _ = await d.begin()
        d.type("ff0000")
        await d.leave()
        #expect(d.changes == [RGBA(1, 0, 0)])
    }

    @Test func fieldsOnTheTimeline() {
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 160, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var got: [String?] = []
        func show() -> InlineField { InlineField.show(in: window.contentView!, NSRect(x: 0, y: 0, width: 80, height: 20), "33.333", font: .systemFont(ofSize: 11)) { got.append($0) } }
        _ = show()
        window.makeFirstResponder(nil)
        let f = show()
        f.stringValue = "12"
        window.makeFirstResponder(nil)
        #expect(got == [nil, "12"])
    }
}
