import AppKit
import EditCore
import SwiftUI

/// The picture, its tools above and the transport below. With the picture only, the transport floats over it and fades away until
/// the pointer moves.
@MainActor
final class ViewerPane: NSView {
    private let model: AppModel
    private let picture: ViewerView
    private let head: NSView
    private let bar: NSView
    private var watchers: [Watcher] = []
    private var rest: DispatchWorkItem?
    private var alone = false

    init(_ model: AppModel) {
        self.model = model
        picture = ViewerView(model)
        let h = NSHostingView(rootView: ViewerHead(view: picture, model: model).tint(Theme.accent.ui)), b = NSHostingView(rootView: TransportBar(view: picture, model: model).tint(Theme.accent.ui))
        h.sizingOptions = []; b.sizingOptions = []
        head = h; bar = b
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.void.cgColor
        for v in [picture, head, bar] { addSubview(v) }
        bar.wantsLayer = true
        watchers = [Watcher { [weak self] in self?.show(alone: self?.model.viewer.fullScreen ?? false) }]
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }

    static let headHeight: CGFloat = 34, barHeight: CGFloat = 40

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, b = ViewerPane.barHeight
        head.isHidden = alone
        if alone {
            picture.frame = bounds
            let wide = min(780, w - 24)
            bar.frame = NSRect(x: ((w - wide) / 2).rounded(), y: h - b - 14, width: wide, height: b)
        } else {
            head.frame = NSRect(x: 0, y: 0, width: w, height: ViewerPane.headHeight)
            picture.frame = NSRect(x: 0, y: ViewerPane.headHeight, width: w, height: max(0, h - ViewerPane.headHeight - b))
            bar.frame = NSRect(x: 0, y: h - b, width: w, height: b)
        }
    }

    // MARK: Picture only

    private func show(alone on: Bool) {
        guard on != alone else { return }
        alone = on
        bar.layer?.cornerRadius = on ? 12 : 0
        bar.layer?.masksToBounds = on
        bar.layer?.borderWidth = on ? 1 : 0
        bar.layer?.borderColor = Theme.edge.cgColor
        needsLayout = true
        if on { wake() } else { rest?.cancel(); rest = nil; bar.alphaValue = 1 }
    }

    /// The pointer moved: the transport is there again for a while.
    private func wake() {
        guard alone else { return }
        if bar.alphaValue < 1 { fade(1, 0.12) }
        rest?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.settle() } }
        rest = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    private func settle() {
        guard alone, let w = window else { return }
        // Not while it is being used. (In a test run the real pointer has nothing to do with it.)
        let p = convert(w.mouseLocationOutsideOfEventStream, from: nil)
        if !Saved.testing, bar.frame.insetBy(dx: -8, dy: -8).contains(p) { wake(); return }
        fade(0, 0.35)
        if picture.frame.contains(p) { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    private func fade(_ a: CGFloat, _ s: Double) { NSAnimationContext.runAnimationGroup { c in c.duration = s; bar.animator().alphaValue = a } }

    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        area.map(removeTrackingArea)
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self)
        area = a
        addTrackingArea(a)
    }
    override func mouseMoved(with e: NSEvent) { wake(); super.mouseMoved(with: e) }
}
