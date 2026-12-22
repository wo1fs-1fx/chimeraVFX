import AppKit
import SwiftUI
import VFXCore

/// The picture with the transport under it.
@MainActor
final class ViewerPane: NSView {
    private let picture: ViewerView
    private let bar: NSHostingView<TransportBar>

    init(_ model: AppModel) {
        picture = ViewerView(model)
        bar = NSHostingView(rootView: TransportBar(model: model))
        bar.sizingOptions = []
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        addSubview(picture)
        addSubview(bar)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        let h: CGFloat = 40
        picture.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - h))
        bar.frame = NSRect(x: 0, y: bounds.height - h, width: bounds.width, height: h)
    }
}

struct TransportBar: View {
    let model: AppModel
    var body: some View {
        let p = model.player
        HStack(spacing: 6) {
            Text(TimeText.timecode(p.time, model.comp.rate)).font(Theme.digits(12, .medium).ui).foregroundStyle(Theme.text.ui).frame(width: 92, alignment: .leading)
            Spacer()
            IconButton("backward.end.fill", "Go to start (Home)") { p.seek(0) }
            IconButton("backward.frame.fill", "Back one frame (←)") { p.step(-1) }
            IconButton(p.playing ? "pause.fill" : "play.fill", "Play or pause (Space)", size: 30, glyph: 15, tint: Theme.text) { p.toggle() }
            IconButton("forward.frame.fill", "Forward one frame (→)") { p.step(1) }
            IconButton("repeat", "Loop (⌘L)", on: p.loop) { p.loop.toggle() }
            Spacer()
            Text(TimeText.timecode(p.duration, model.comp.rate)).font(Theme.digits(12).ui).foregroundStyle(Theme.text3.ui).frame(width: 92, alignment: .trailing)
        }
        .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.panel.ui)
    }
}

/// Shows the picture.
@MainActor
final class ViewerView: NSView {
    private let model: AppModel
    private var watchers: [Watcher] = []
    /// Where the picture lies, in this view's points.
    private(set) var frameRect = NSRect.zero

    init(_ model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.void.cgColor
        layer?.addSublayer(model.player.screen.layer)
        watchers = [Watcher { [weak self] in
            guard let self else { return }
            _ = (self.model.viewer.zoom, self.model.viewer.pan, self.model.comp.width, self.model.comp.height)
            self.place()
        }]
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); place() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); place() }

    private func place() {
        let c = model.comp, k = window?.backingScaleFactor ?? 2, screen = model.player.screen
        guard bounds.width > 20, bounds.height > 20, c.width > 0 else { return }
        let fit = min((bounds.width - 32) / Double(c.width), (bounds.height - 28) / Double(c.height)), z = model.viewer.zoom ?? fit
        let w = Double(c.width) * z, h = Double(c.height) * z
        frameRect = NSRect(x: (bounds.midX + model.viewer.pan.x - w / 2).rounded(), y: (bounds.midY + model.viewer.pan.y - h / 2).rounded(), width: w.rounded(), height: h.rounded())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        screen.layer.frame = bounds
        screen.layer.contentsScale = k
        CATransaction.commit()
        screen.place(CGRect(x: frameRect.minX * k, y: frameRect.minY * k, width: frameRect.width * k, height: frameRect.height * k), in: CGSize(width: bounds.width * k, height: bounds.height * k), pixelated: z * k >= 3)
        model.player.density = z * k
    }
}
