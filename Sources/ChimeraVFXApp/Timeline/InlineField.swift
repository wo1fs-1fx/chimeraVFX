import AppKit

/// A field that appears where words or numbers are, to type others. Return and a click elsewhere keep what was typed, Escape doesn't:
/// then `done` gets nil, and also when nothing was changed. (A number shows fewer digits than it has. Reading it back would round it.)
@MainActor
final class InlineField: NSTextField, NSTextFieldDelegate {
    private var done: ((String?) -> Void)?
    private var first = ""

    @discardableResult
    static func show(in view: NSView, _ frame: NSRect, _ text: String, font: NSFont, align: NSTextAlignment = .left, done: @escaping (String?) -> Void) -> InlineField {
        view.subviews.compactMap { $0 as? InlineField }.forEach { $0.finish(nil) }
        let f = InlineField(frame: frame)
        f.done = done
        f.stringValue = text
        f.first = text
        f.font = font
        f.alignment = align
        f.textColor = Theme.text
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.delegate = f
        f.wantsLayer = true
        f.layer?.backgroundColor = Theme.well.cgColor
        f.layer?.borderColor = Theme.accent.cgColor
        f.layer?.borderWidth = 1.2
        f.layer?.cornerRadius = 5
        view.addSubview(f)
        view.window?.makeFirstResponder(f)
        if let e = f.currentEditor() as? NSTextView { e.insertionPointColor = Theme.accent; e.selectAll(nil) }
        return f
    }

    private func finish(_ text: String?) {
        guard let d = done else { return }
        done = nil
        let w = window
        removeFromSuperview()
        if w?.firstResponder is NSText || w?.firstResponder === w { w?.makeFirstResponder(nil) }
        d(text == first ? nil : text)
    }

    func controlTextDidEndEditing(_ n: Notification) { finish(stringValue) }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(cancelOperation(_:)) { finish(nil); return true }
        if s == #selector(insertNewline(_:)) || s == #selector(insertTab(_:)) { finish(stringValue); return true }
        return false
    }

    /// The text sits in the middle of the field, with a little room at the sides.
    override class var cellClass: AnyClass? { get { Cell.self } set {} }
    private final class Cell: NSTextFieldCell {
        private func inner(_ r: NSRect) -> NSRect {
            let h = min(r.height, cellSize(forBounds: r).height)
            return NSRect(x: r.minX + 3, y: r.minY + ((r.height - h) / 2).rounded(), width: r.width - 6, height: h)
        }
        override func drawingRect(forBounds r: NSRect) -> NSRect { super.drawingRect(forBounds: inner(r)) }
        override func edit(withFrame r: NSRect, in v: NSView, editor: NSText, delegate: Any?, event: NSEvent?) { super.edit(withFrame: inner(r), in: v, editor: editor, delegate: delegate, event: event) }
        override func select(withFrame r: NSRect, in v: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) { super.select(withFrame: inner(r), in: v, editor: editor, delegate: delegate, start: start, length: length) }
    }
}
