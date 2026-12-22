import AppKit
import SwiftUI
import VFXCore

/// The timeline: tools, lanes, clips. (First version: shows and selects.)
@MainActor
final class TimelinePane: NSView {
    private let model: AppModel
    private var watchers: [Watcher] = []
    init(_ model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        watchers = [Watcher { [weak self] in
            guard let self else { return }
            _ = (self.model.revision, self.model.selection, self.model.player.time, self.model.timeline.left, self.model.timeline.perSecond)
            self.needsDisplay = true
        }]
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); model.timeline.width = bounds.width - 120 }

    private func rect(_ k: Clip, _ lanes: [Int]) -> NSRect {
        let row = lanes.firstIndex(of: k.lane) ?? 0
        return NSRect(x: 120 + model.timeline.x(k.start), y: 30 + Double(row) * 52, width: k.duration * model.timeline.perSecond, height: 48)
    }

    override func draw(_ dirty: NSRect) {
        Theme.canvas.setFill(); bounds.fill()
        let c = model.comp, lanes = Timeline.lanes(c)
        for k in c.clips {
            let r = rect(k, lanes), t = Theme.tint(k)
            t.body.setFill()
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            if model.selection.contains(k.id) { Theme.accentBright.setStroke(); let b = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5); b.lineWidth = 2; b.stroke() }
            (k.name as NSString).draw(at: NSPoint(x: r.minX + 6, y: r.minY + 4), withAttributes: [.font: Theme.font(11, 550), .foregroundColor: t.ink])
        }
        Theme.accentBright.setFill()
        NSRect(x: 120 + model.timeline.x(model.player.time), y: 0, width: 1, height: bounds.height).fill()
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if p.y < 28 { model.player.seek(model.timeline.time(p.x - 120)); return }
        let lanes = Timeline.lanes(model.comp)
        model.select(model.comp.clips.first { rect($0, lanes).contains(p) }?.id, extending: e.modifierFlags.contains(.shift))
    }
}
