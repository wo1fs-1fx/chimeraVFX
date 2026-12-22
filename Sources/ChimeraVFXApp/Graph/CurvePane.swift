import AppKit
import VFXCore

/// The curve editor: value and speed graphs of the animated properties, on the timeline's time axis. (Placeholder.)
@MainActor
final class CurvePane: NSView {
    private let model: AppModel
    init(_ model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.canvas.cgColor
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
}
