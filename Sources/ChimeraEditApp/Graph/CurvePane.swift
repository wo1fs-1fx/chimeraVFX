import AppKit
import EditCore
import SwiftUI

/// The curve editor under the timeline: a list of the animated properties, their graph on the timeline's own time axis, and a panel with eases.
@MainActor
final class CurvePane: NSView {
    private let state: CurveState
    private let graph: CurveGraph
    private let bar: NSView, list: NSView, eases: NSView
    /// Over the graph while there is nothing to draw in it.
    private var note: NSView?
    private var watchers: [Watcher] = []

    static let bar = 28.0
    static let eases = 232.0

    init(_ model: AppModel) {
        let s = CurveState(model)
        state = s
        graph = CurveGraph(model, s)
        bar = CurvePane.hosted(CurveBar(state: s))
        list = CurvePane.hosted(CurveList(state: s))
        eases = CurvePane.hosted(EasePanel(state: s))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        for v in [graph, list, eases, bar] { addSubview(v) }
        watchers = [
            Watcher { [weak self] in if model.panels.showCurves { self?.say(nothing: !s.shown.contains { s.track($0)?.isAnimated ?? false }) } },
            Watcher { [weak self] in _ = s.showEases; self?.needsLayout = true },
            // Another clip is being worked on: chosen properties of one that isn't selected any more make room for its own.
            Watcher {
                let chosen = model.timeline.curves
                if !chosen.isEmpty, let l = model.lead, !chosen.contains(where: { $0.clip == l || model.selection.contains($0.clip) }) { model.timeline.curves = [] }
            },
        ]
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }

    private static func hosted<V: View>(_ v: V) -> NSView {
        let h = NSHostingView(rootView: v.tint(Theme.accent.ui))
        h.sizingOptions = []
        return h
    }

    /// Shows the note about an empty graph, or takes it away. (It would be worked out at every change if it were only hidden.)
    private func say(nothing: Bool) {
        guard nothing != (note != nil) else { return }
        note?.removeFromSuperview()
        note = nothing ? CurvePane.hosted(CurveNote(state: state)) : nil
        if let n = note { n.frame = graph.frame; addSubview(n, positioned: .above, relativeTo: graph) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Closed with an ease under the pointer: what was tried out ends with it.
        if window == nil { state.tryOut(nil) }
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, top = CurvePane.bar, left = TimelineState.header, right = state.showEases ? CurvePane.eases : 0
        bar.frame = NSRect(x: 0, y: 0, width: w, height: top)
        list.frame = NSRect(x: 0, y: top, width: left, height: h - top)
        graph.frame = NSRect(x: left, y: top, width: max(0, w - left - right), height: h - top)
        eases.frame = NSRect(x: w - right, y: top, width: right, height: h - top)
        eases.isHidden = !state.showEases
        note?.frame = graph.frame
    }
}
