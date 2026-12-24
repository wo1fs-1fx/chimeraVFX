import AppKit
import EditCore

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
    var adds: Bool { flags.adds }
}

extension NSEvent.ModifierFlags {
    /// With Shift or Command a click adds to the selection, or takes away from it.
    var adds: Bool { !isDisjoint(with: [.shift, .command]) }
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
    /// What it holds on to now, and with which of the edges.
    private var held: (edge: Int, target: SnapTarget)?
    init(_ t: [SnapTarget]) { targets = t.sorted { $0.t < $1.t } }

    /// The nearest target within `reach` seconds of any of the edges. Cuts, markers and the playhead win over beats, keyframes and the ends of
    /// transitions that are hardly nearer. What it holds on to it lets go a little later than it caught it, and not for another one that is just
    /// as near: nothing trembles between two of them.
    mutating func snap(_ edges: [Double], _ reach: Double) -> (shift: Double, target: SnapTarget)? {
        var best: (far: Double, edge: Int, target: SnapTarget)?
        for (n, e) in edges.enumerated() {
            for t in near(e, reach) {
                let d = abs(t.t - e), mine = held.map { $0.edge == n && $0.target == t } ?? false
                guard d <= (mine ? reach * 1.3 : reach) else { continue }
                let far = d + reach * ((t.kind >= .bar ? 0.35 : 0) - (mine ? 0.2 : 0))
                if let b = best, far > b.far + 1e-9 || far > b.far - 1e-9 && t.kind >= b.target.kind { continue }
                best = (far, n, t)
            }
        }
        held = best.map { ($0.edge, $0.target) }
        return best.map { ($0.target.t - edges[$0.edge], $0.target) }
    }

    /// The targets around an edge. Beats and keyframes that lie closer together than one can aim are left out: one of them would always be
    /// nearer than the cut beside them. Of the beats those that begin a bar stay as long as they can be told apart, as in the ruler.
    private func near(_ e: Double, _ reach: Double) -> [SnapTarget] {
        var lo = 0, hi = targets.count
        while lo < hi { let m = (lo + hi) / 2; if targets[m].t < e - reach * 1.3 { lo = m + 1 } else { hi = m } }
        let first = lo
        while lo < targets.count, targets[lo].t <= e + reach * 1.3 { lo += 1 }
        let here = targets[first..<lo]
        func dense(_ kinds: SnapTarget.Kind...) -> Bool { Snapper.isDense(here.lazy.filter { kinds.contains($0.kind) && abs($0.t - e) <= reach }) }
        let out = [(SnapTarget.Kind.beat, dense(.bar, .beat)), (.bar, dense(.bar)), (.keyframe, dense(.keyframe))].filter(\.1).map(\.0)
        return out.isEmpty ? Array(here) : here.filter { !out.contains($0.kind) }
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
