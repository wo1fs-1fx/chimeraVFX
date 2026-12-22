import AppKit
import VFXCore

/// Where the pointer is, in the timeline's terms. The same place on the screen is another time after scrolling.
@MainActor
struct Pointer {
    /// In the lanes' view.
    let p: CGPoint
    let flags: NSEvent.ModifierFlags
    let time: Double
    /// From the top of all lanes.
    let y: CGFloat

    init(_ p: CGPoint, _ flags: NSEvent.ModifierFlags, _ t: Sight) {
        self.p = p
        self.flags = flags
        time = t.time(Double(p.x))
        y = p.y + CGFloat(t.top)
    }
    var shift: Bool { flags.contains(.shift) }
    var option: Bool { flags.contains(.option) }
    /// Held to keep a drag from sticking.
    var command: Bool { flags.contains(.command) }
}

/// Something being done with the mouse button down, from the press until letting go.
@MainActor
class Hold {
    struct Ways: OptionSet { let rawValue: Int; static let across = Ways(rawValue: 1), down = Ways(rawValue: 2) }

    unowned let pane: TimelinePane
    let from: Pointer
    var model: AppModel { pane.model }
    var state: TimelineState { pane.model.timeline }
    var scene: LaneScene { pane.scene }
    var overlay: TimelineOverlay { pane.overlay }

    /// The composition as it was when the drag began.
    private(set) var base = AppModel.nothing
    private var stuck: SnapTarget?

    init(_ pane: TimelinePane, _ from: Pointer) { self.pane = pane; self.from = from }

    /// Which ways the timeline scrolls by itself when the pointer gets to its edges.
    var scrolls: Ways { [] }
    /// Points the pointer has to move before it is a drag.
    var threshold: CGFloat { 3 }
    /// Dragged clips float over the others.
    var lifts: Bool { false }
    /// Clips that changed places glide there. Not while they follow an edge that is being dragged.
    var softens: Bool { true }
    /// Where the first picture of a clip's filmstrip begins, when that isn't its edge.
    func filmStart(_ id: ID) -> Double? { nil }

    /// The button went down.
    func down() {}
    /// Past the threshold. `move` follows at once.
    func begin() { base = model.comp }
    func move(_ p: Pointer) {}
    /// Everything is where it was: there is nothing to undo.
    var isStill: Bool { model.comp == base }
    /// Let go after a drag.
    func end(_ p: Pointer) { if isStill { model.cancelGesture() } else { model.endGesture() } }
    /// Let go without one.
    func click(_ p: Pointer) {}
    /// Escape. The project is already as it was before.
    func cancel() {}

    // MARK: What drags share

    /// How far edges reach for something to stick to.
    var reach: Double { 8 / state.perSecond }
    func sticks(_ p: Pointer) -> Bool { state.snapping && !p.command }

    /// Shows what the drag is lined up with, and lets the trackpad click when that is something new.
    func stick(_ t: SnapTarget?) {
        if let t, t.t != stuck?.t || t.label != stuck?.label { Haptics.tick() }
        stuck = t
        let g = t.map { TimelineState.Guide(t: $0.t, label: $0.title) }
        if state.guide != g { state.guide = g }
    }

    /// Numbers next to the pointer.
    func tag(_ parts: [TagLayer.Part], _ p: Pointer) { overlay.show(tag: parts, at: overlay.convert(p.p, from: pane.lanes)) }
}

/// What dragged edges stick to: sorted, so that thousands of keyframes cost nothing while dragging.
struct Snapper {
    private let targets: [SnapTarget]
    init(_ t: [SnapTarget]) { targets = t.sorted { $0.t < $1.t } }

    /// The nearest target within `tolerance` seconds of any of the edges. Beats and keyframes that lie closer together than one can aim are left
    /// out: one of them would always be nearer than the cut beside them.
    func snap(_ edges: [Double], _ tolerance: Double) -> (shift: Double, target: SnapTarget)? {
        var near: [SnapTarget] = []
        for e in edges {
            var lo = 0, hi = targets.count
            while lo < hi { let m = (lo + hi) / 2; if targets[m].t < e - tolerance { lo = m + 1 } else { hi = m } }
            let first = lo
            while lo < targets.count, targets[lo].t <= e + tolerance { lo += 1 }
            let here = targets[first..<lo], dense = [.beat, .keyframe].filter { kind in Snapper.isDense(here.lazy.filter { $0.kind == kind }) }
            near += dense.isEmpty ? Array(here) : here.filter { !dense.contains($0.kind) }
        }
        return Timeline.snap(edges, to: near, tolerance: tolerance)
    }

    /// More than three moments within reach.
    static func isDense(_ all: some Sequence<SnapTarget>) -> Bool {
        var n = 0, last = -Double.infinity
        for t in all where t.t - last > 1e-3 { n += 1; last = t.t; if n > 3 { return true } }
        return false
    }
}

extension SnapTarget {
    /// "End of Ferry", "Beat 12".
    var title: String { label.prefix(1).uppercased() + label.dropFirst() }
}

/// The soft click in the trackpad when something sticks.
@MainActor
enum Haptics {
    static func tick() { if !Saved.testing { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
}
