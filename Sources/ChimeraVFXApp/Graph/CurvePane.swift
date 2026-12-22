import AppKit
import SwiftUI
import VFXCore

/// The curve editor under the timeline: a list of the animated properties, their graph on the timeline's own time axis, and a panel with eases.
@MainActor
final class CurvePane: NSView {
    private let state: CurveState
    private let graph: CurveGraph
    private let bar: NSView, list: NSView, eases: NSView, note: NSView
    private var watchers: [Watcher] = []

    static let bar = 28.0
    static let eases = 232.0

    init(_ model: AppModel) {
        let s = CurveState(model)
        state = s
        graph = CurveGraph(model, s)
        func hosted<V: View>(_ v: V) -> NSView {
            let h = NSHostingView(rootView: v.tint(Theme.accent.ui))
            h.sizingOptions = []
            return h
        }
        bar = hosted(CurveBar(state: s))
        list = hosted(CurveList(state: s))
        eases = hosted(EasePanel(state: s))
        note = hosted(CurveNote(state: s))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        for v in [graph, list, eases, note, bar] { addSubview(v) }
        watchers = [
            Watcher { [weak self] in
                guard let self else { return }
                let empty = s.shown.isEmpty || !(s.shown.contains { s.track($0)?.isAnimated ?? false })
                _ = s.showEases
                self.note.isHidden = !empty
                self.needsLayout = true
            },
            // Another clip is being worked on: chosen properties of one that isn't selected any more make room for its own.
            Watcher {
                let chosen = model.timeline.curves
                if !chosen.isEmpty, let l = model.lead, !chosen.contains(where: { $0.clip == l || model.selection.contains($0.clip) }) { model.timeline.curves = [] }
            },
        ]
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, top = CurvePane.bar, left = TimelineState.header, right = state.showEases ? CurvePane.eases : 0
        bar.frame = NSRect(x: 0, y: 0, width: w, height: top)
        list.frame = NSRect(x: 0, y: top, width: left, height: h - top)
        graph.frame = NSRect(x: left, y: top, width: max(0, w - left - right), height: h - top)
        eases.frame = NSRect(x: w - right, y: top, width: right, height: h - top)
        eases.isHidden = !state.showEases
        note.frame = graph.frame
    }
}
