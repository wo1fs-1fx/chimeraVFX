import AppKit
import EditCore

/// A line on the picture that says what something lines up with.
struct StageGuide: Equatable {
    var a: Vec2, b: Vec2
    /// What it is, written at its beginning; a distance, written in its middle.
    var name: String?
    var distance: Double?
    /// The space between two things: short bars at both ends.
    var isGap = false
}

private extension Vec2 {
    /// 0 is x, 1 is y: the same work is done for both.
    subscript(_ i: Int) -> Double { get { i == 0 ? x : y } set { if i == 0 { x = newValue } else { y = newValue } } }
    init(_ axis: Int, _ along: Double, _ other: Double) { self = axis == 0 ? Vec2(along, other) : Vec2(other, along) }
}

/// Smart snapping: finds what a moving thing nearly lines up with, says how far it has to go, and draws the lines.
/// It looks at the frame (edges, middle, thirds, safe areas, grid), at the other clips, and for equal gaps between three things.
@MainActor
final class StageSnap {
    private enum Role { case edge, middle, any }
    private struct Rail { let at: Double; let name: String; let role: Role; let other: StageBox? }

    private var rails: [[Rail]] = [[], []]
    private let others: [(name: String, box: StageBox)]
    private let frame: StageBox
    /// How close something has to come, in composition pixels.
    private let reach: Double
    private(set) var guides: [StageGuide] = []
    /// A tick under the finger for every new line. Not while nothing is held.
    var ticks = true

    /// `stops` are other places of the same thing: a keyframe wants to be level with the ones before and after it.
    init(_ s: StageScene, moving ids: Set<ID>, stops: [Vec2] = [], points: Double = 6) {
        let w = s.comp.size.x, h = s.comp.size.y
        frame = StageBox(s.comp.size * -0.5, s.comp.size * 0.5)
        reach = points / max(s.map.zoom, 1e-6)
        // A clip as large as the frame has nothing to say that the frame doesn't.
        let full = s.comp.size
        others = Array(s.neighbors(ids).filter { abs($0.box.size.x - full.x) > 2 || abs($0.box.size.y - full.y) > 2 || $0.box.middle.length > 2 }.prefix(60))
        let v = s.model.viewer
        for (i, size) in [w, h].enumerated() {
            var list = [Rail(at: 0, name: "Center", role: .any, other: nil),
                        Rail(at: -size / 2, name: i == 0 ? "Left Edge" : "Top Edge", role: .edge, other: nil), Rail(at: size / 2, name: i == 0 ? "Right Edge" : "Bottom Edge", role: .edge, other: nil),
                        Rail(at: -size / 6, name: "Third", role: .any, other: nil), Rail(at: size / 6, name: "Third", role: .any, other: nil)]
            for k in [-1.0, 1] {
                list.append(Rail(at: k * size / 2 * StageSnap.title, name: "Title Safe", role: .edge, other: nil))
                if v.guides { list.append(Rail(at: k * size / 2 * StageSnap.action, name: "Action Safe", role: .edge, other: nil)) }
            }
            if v.grid { list += StageSnap.grid(s.comp.size, i).map { Rail(at: $0, name: "Grid", role: .any, other: nil) } }
            list += stops.map { Rail(at: $0[i], name: "Keyframe", role: .middle, other: StageBox($0, $0)) }
            for o in others {
                list += [Rail(at: o.box.low[i], name: o.name, role: .edge, other: o.box), Rail(at: o.box.high[i], name: o.name, role: .edge, other: o.box), Rail(at: o.box.middle[i], name: o.name, role: .middle, other: o.box)]
            }
            rails[i] = list
        }
    }

    /// How much of the frame's width and height is safe on every screen: for titles, and for what matters in the picture.
    static let title = 0.9, action = 0.93
    /// Lines of a grid of squares, nine for the shorter side, evenly around the middle.
    static func grid(_ size: Vec2, _ axis: Int) -> [Double] {
        let cell = min(size.x, size.y) / 9, half = size[axis] / 2, odd = Int((2 * half / cell).rounded()) % 2 == 1
        var out: [Double] = [], x = odd ? cell / 2 : 0
        while x < half - 0.5 { out.append(x); if x > 0 { out.append(-x) }; x += cell }
        return out.sorted()
    }

    func clear() { guides = [] }

    // MARK: Moving

    /// How far to go, for each axis, so that the box or the anchor lines up with something close by. Zero where nothing is.
    func pull(_ b: StageBox, anchor: Vec2? = nil, axes: Set<Int> = [0, 1]) -> Vec2 {
        var way = Vec2.zero, gaps: [Int: [StageGuide]] = [:]
        func marks(_ b: StageBox, _ i: Int) -> [(at: Double, role: Role)] {
            var m: [(at: Double, role: Role)] = [(b.low[i], .edge), (b.high[i], .edge), (b.middle[i], .middle)]
            if let a = anchor, abs(a[i] - b.middle[i]) > 0.5 { m.append((a[i] + way[i], .any)) }
            return m
        }
        for i in axes {
            let best = nearest(marks(b, i), i), even = equalGap(b, i)
            if let g = even, abs(g.way) < abs(best ?? .infinity) - 1e-6 { way[i] = g.way } else if let best { way[i] = best }
        }
        let there = b.moved(way)
        for i in axes { if let g = equalGap(there, i), abs(g.way) < 0.01 { gaps[i] = g.guides } }
        show(axes.flatMap { i in lines(marks(there, i), i, there) + (gaps[i] ?? []) })
        return way
    }

    /// The same for a single point.
    func pull(point p: Vec2, axes: Set<Int> = [0, 1]) -> Vec2 {
        var way = Vec2.zero
        for i in axes { way[i] = nearest([(p[i], .any)], i) ?? 0 }
        let there = p + way
        show(axes.flatMap { lines([(there[$0], .any)], $0, StageBox(there, there)) })
        return way
    }

    private func nearest(_ marks: [(at: Double, role: Role)], _ i: Int) -> Double? {
        var best: (way: Double, score: Double)?
        for m in marks { for r in rails[i] where m.role == .any || r.role == .any || m.role == r.role {
            let d = r.at - m.at
            guard abs(d) <= reach else { continue }
            // Middles belong on middles and edges on edges: other pairs only win when they are clearly closer. The frame comes first.
            let score = abs(d) + (m.role == .edge && r.name == "Center" ? reach * 0.4 : 0) + (r.other == nil ? 0 : reach * 0.05)
            if score < best?.score ?? .infinity { best = (d, score) }
        } }
        return best?.way
    }

    private func lines(_ marks: [(at: Double, role: Role)], _ i: Int, _ b: StageBox) -> [StageGuide] {
        let j = 1 - i
        var out: [StageGuide] = [], seen: [Double] = []
        for frameFirst in [true, false] { for r in rails[i] where (r.other == nil) == frameFirst {
            guard marks.contains(where: { abs($0.at - r.at) < 0.02 && ($0.role == .any || r.role == .any || $0.role == r.role) }), !seen.contains(where: { abs($0 - r.at) < 0.02 }) else { continue }
            seen.append(r.at)
            guard let o = r.other else {
                out.append(StageGuide(a: Vec2(i, r.at, frame.low[j]), b: Vec2(i, r.at, frame.high[j]), name: r.name))
                continue
            }
            let from = min(b.low[j], o.low[j]), to = max(b.high[j], o.high[j]), below = o.middle[j] > b.middle[j]
            // It begins, with its name, at the other thing: the pointer has words of its own.
            out.append(StageGuide(a: Vec2(i, r.at, below ? to : from), b: Vec2(i, r.at, below ? from : to), name: r.name))
            let space = max(o.low[j] - b.high[j], b.low[j] - o.high[j])
            if space > 0.5 {
                let start = o.low[j] > b.high[j] ? b.high[j] : o.high[j]
                out.append(StageGuide(a: Vec2(i, r.at, start), b: Vec2(i, r.at, start + space), distance: space, isGap: true))
            }
        } }
        return Array(out.prefix(4))
    }

    /// Two others beside the box with a gap between them that this one could repeat, or the middle between the two.
    private func equalGap(_ b: StageBox, _ i: Int) -> (way: Double, guides: [StageGuide])? {
        let j = 1 - i
        let row = others.map(\.box).filter { $0.low[j] < b.high[j] && $0.high[j] > b.low[j] }.sorted { $0.low[i] < $1.low[i] }
        guard row.count > 1 else { return nil }
        var best: (way: Double, guides: [StageGuide])?
        func offer(_ way: Double, _ gaps: [(Double, Double)]) {
            guard abs(way) <= reach, abs(way) < abs(best?.way ?? .infinity) else { return }
            let y = (b.middle[j]).clamped(frame.low[j], frame.high[j])
            best = (way, gaps.map { StageGuide(a: Vec2(i, $0.0, y), b: Vec2(i, $0.1, y), distance: $0.1 - $0.0, isGap: true) })
        }
        for m in row.indices { for n in row.indices where n > m {
            let p = row[m], q = row[n], gap = q.low[i] - p.high[i], wide = b.size[i]
            guard gap > 0.5 else { continue }
            if gap >= wide {
                let free = (gap - wide) / 2
                offer(p.high[i] + free - b.low[i], [(p.high[i], p.high[i] + free), (q.low[i] - free, q.low[i])])
            }
            offer(q.high[i] + gap - b.low[i], [(p.high[i], q.low[i]), (q.high[i], q.high[i] + gap)])
            offer(p.low[i] - gap - b.high[i], [(p.low[i] - gap, p.low[i]), (p.high[i], q.low[i])])
        } }
        return best
    }

    // MARK: Growing

    /// The size closest to `k` at which an edge of the box lies on something. `box` is what the box would be at a size.
    func pull(size k: Double, axes: Set<Int> = [0, 1], _ box: (Double) -> StageBox?) -> Double {
        guard let now = box(k), let next = box(k * 1.001 + 1e-6) else { clear(); return k }
        let step = k * 0.001 + 1e-6
        var best: (k: Double, way: Double)?
        for i in axes { for m in [(now.low[i], next.low[i]), (now.high[i], next.high[i])] {
            let speed = (m.1 - m.0) / step
            // An edge that stays where it is can't be brought anywhere.
            guard abs(speed) > 1 else { continue }
            for r in rails[i] where r.role != .middle {
                let d = r.at - m.0
                guard abs(d) <= reach, abs(d) < abs(best?.way ?? .infinity) else { continue }
                best = (k + d / speed, d)
            }
        } }
        guard var found = best?.k else { clear(); return k }
        // In perspective an edge doesn't move evenly: one more step gets it there.
        if let b = box(found), let c = box(found + step) {
            for i in axes { for m in [(b.low[i], c.low[i]), (b.high[i], c.high[i])] {
                let speed = (m.1 - m.0) / step
                if abs(speed) > 1, let r = rails[i].filter({ $0.role != .middle }).min(by: { abs($0.at - m.0) < abs($1.at - m.0) }), abs(r.at - m.0) < reach * 0.2, abs(r.at - m.0) > 1e-6 { found += (r.at - m.0) / speed; break }
            } }
        }
        if let b = box(found) { show(axes.flatMap { lines([(b.low[$0], .edge), (b.high[$0], .edge)], $0, b) }) }
        return found
    }

    /// Shows other lines than its own: an angle, a round number.
    func show(_ list: [StageGuide]) {
        let news = list != guides && !list.isEmpty && list.count >= guides.count
        guides = list
        if news, ticks { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }
}
