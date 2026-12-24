import AppKit
import EditCore

extension TimelineState.Rows {
    /// Height of a clip on most lanes, and on the main one.
    var lane: CGFloat { switch self { case .small: return 22; case .medium: return 42; case .large: return 68 } }
    var main: CGFloat { switch self { case .small: return 26; case .medium: return 56; case .large: return 96 } }
    /// The part of a clip that carries its name: all of it in small rows.
    var bar: CGFloat { switch self { case .small: return 22; case .medium: return 15; case .large: return 16 } }
}

/// Where the lanes and the keyframe rows under them lie, from the top of everything down.
/// Lanes that aren't there yet have a place too: that is where a clip dragged past the outermost one goes.
struct LaneLayout: Equatable {
    /// One property of the opened clips of a lane. Clips that have the same one share its row.
    struct Row: Equatable {
        let key: String
        let refs: [PropRef]
    }
    struct Band: Equatable {
        let lane: Int
        var y: CGFloat
        var height: CGFloat
        var rows: [Row] = []
        /// How much of the rows shows, while they open and close.
        var open: CGFloat = 0
        /// A clip is open but nothing moves in it: a line says how to start.
        var hint = false
        var rowsTop: CGFloat { y + height + 2 }
        var bottom: CGFloat { y + height + open }
    }

    static let gap: CGFloat = 3
    static let row: CGFloat = 18

    private(set) var bands: [Band] = []
    private(set) var height: CGFloat = 0
    /// From one lane to the next.
    private(set) var step: CGFloat = 45

    init() {}

    /// `rows` are the keyframe rows of each lane; `room` is the height to fill. `keep` is a lane that should lie at a certain height
    /// when there is room to choose; without it everything is in the middle.
    init(lanes: [Int], rows: [Int: [Row]], hints: Set<Int>, size: TimelineState.Rows, room: CGFloat, keep: (lane: Int, y: CGFloat)? = nil) {
        step = size.lane + LaneLayout.gap
        var y: CGFloat = 0
        for l in lanes {
            var b = Band(lane: l, y: y, height: l == 0 ? size.main : size.lane, rows: rows[l] ?? [])
            b.hint = b.rows.isEmpty && hints.contains(l)
            let n = b.hint ? 1 : b.rows.count
            b.open = n == 0 ? 0 : CGFloat(n) * LaneLayout.row + 6
            bands.append(b)
            y = b.bottom + LaneLayout.gap
        }
        let used = y - LaneLayout.gap, middle = (room - used) / 2
        // Room for one more lane at both ends: a whole one when there is space, at least enough to aim at.
        let pad = middle.clamped(20, step + 8).rounded(.down)
        height = max(room, used + 2 * pad)
        var top = middle
        if let keep, let b = bands.first(where: { $0.lane == keep.lane }) { top = keep.y - b.y }
        top = top.clamped(pad, max(pad, height - used - pad)).rounded()
        for i in bands.indices { bands[i].y += top }
    }

    func band(_ lane: Int) -> Band? { bands.first { $0.lane == lane } }

    /// The top of a lane's clips, also for lanes past the outermost ones.
    func top(_ lane: Int) -> CGFloat {
        guard let first = bands.first, let last = bands.last else { return 0 }
        if lane > first.lane { return first.y - LaneLayout.gap - height(first.lane + 1) - CGFloat(lane - first.lane - 1) * step }
        if lane < last.lane { return last.bottom + LaneLayout.gap + CGFloat(last.lane - lane - 1) * step }
        return band(lane)?.y ?? first.y
    }

    /// The next lane up or down is as high as the room that is kept for it, so that a clip held there can be seen whole.
    func height(_ lane: Int) -> CGFloat {
        guard let first = bands.first, let last = bands.last else { return step - LaneLayout.gap }
        if let b = band(lane) { return b.height }
        let room = lane == first.lane + 1 ? first.y : (lane == last.lane - 1 ? height - last.bottom : step)
        return min(step - LaneLayout.gap, max(14, room - LaneLayout.gap - 2))
    }

    /// The lane at a height: one of those there are, or the next one past them.
    func lane(at y: CGFloat) -> Int {
        guard let first = bands.first, let last = bands.last else { return 0 }
        if y < first.y - LaneLayout.gap / 2 { return first.lane + 1 }
        return bands.first { y < $0.bottom + LaneLayout.gap / 2 }?.lane ?? last.lane - 1
    }

    /// The keyframe row at a height.
    func row(at y: CGFloat) -> (band: Band, index: Int)? {
        guard let b = bands.first(where: { y >= $0.rowsTop && y < $0.bottom }), !b.rows.isEmpty else { return nil }
        let i = Int((y - b.rowsTop) / LaneLayout.row)
        return b.rows.indices.contains(i) ? (b, i) : nil
    }

    /// Everything further down (or up): what is on screen stays where it is while the lanes around it change.
    mutating func shift(_ d: CGFloat) { for i in bands.indices { bands[i].y += d } }

    /// On the way from one arrangement to another.
    static func between(_ a: LaneLayout, _ b: LaneLayout, _ u: CGFloat) -> LaneLayout {
        if u >= 1 || a.bands.isEmpty { return b }
        var m = b
        for i in m.bands.indices {
            let l = m.bands[i].lane, old = a.band(l), y = a.top(l), h = a.height(l)
            m.bands[i].y = y + (b.bands[i].y - y) * u
            m.bands[i].height = h + (b.bands[i].height - h) * u
            let from = old?.open ?? 0
            m.bands[i].open = from + (b.bands[i].open - from) * u
            // Rows that are closing stay visible until they are gone.
            if b.bands[i].rows.isEmpty, !b.bands[i].hint, let old {
                m.bands[i].rows = old.rows
                m.bands[i].hint = old.hint
            }
        }
        return m
    }
}
