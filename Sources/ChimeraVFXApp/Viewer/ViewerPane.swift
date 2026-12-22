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
