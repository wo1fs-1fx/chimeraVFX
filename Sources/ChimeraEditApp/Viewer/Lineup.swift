import EditCore
import SwiftUI

/// The ways to line up several clips on the picture: an edge or the middle of each on one line, or the same gaps between them.
enum Lineup: CaseIterable {
    case left, center, right, top, middle, bottom, across, down

    var name: String {
        switch self {
        case .left: return "Left Edges"
        case .center: return "Centers"
        case .right: return "Right Edges"
        case .top: return "Top Edges"
        case .middle: return "Middles"
        case .bottom: return "Bottom Edges"
        case .across: return "Equal Gaps Across"
        case .down: return "Equal Gaps Down"
        }
    }
    var symbol: String {
        switch self {
        case .left: return "align.horizontal.left"
        case .center: return "align.horizontal.center"
        case .right: return "align.horizontal.right"
        case .top: return "align.vertical.top"
        case .middle: return "align.vertical.center"
        case .bottom: return "align.vertical.bottom"
        case .across: return "distribute.horizontal"
        case .down: return "distribute.vertical"
        }
    }
    private var isWide: Bool { [.left, .center, .right, .across].contains(self) }
    /// The first of a group in menus and rows.
    var begins: Bool { self == .top || self == .across }
    /// How many clips it takes: between two there is only one gap.
    var least: Int { self == .across || self == .down ? 3 : 2 }

    /// How far each of these boxes has to go. The outermost ones stay where they are.
    func moves(_ list: [StageBox]) -> [Vec2] {
        let parts = list.map { isWide ? ($0.low.x, $0.high.x) : ($0.low.y, $0.high.y) }, lo = parts.map(\.0).min() ?? 0, hi = parts.map(\.1).max() ?? 0
        var out: [Double]
        switch self {
        case .left, .top: out = parts.map { lo - $0.0 }
        case .center, .middle: out = parts.map { (lo + hi - $0.0 - $0.1) / 2 }
        case .right, .bottom: out = parts.map { hi - $0.1 }
        case .across, .down:
            out = parts.map { _ in 0 }
            let gap = (hi - lo - parts.reduce(0) { $0 + $1.1 - $1.0 }) / Double(max(1, parts.count - 1))
            var at = lo
            for i in parts.indices.sorted(by: { parts[$0].0 + parts[$0].1 < parts[$1].0 + parts[$1].1 }) { out[i] = at - parts[i].0; at += parts[i].1 - parts[i].0 + gap }
        }
        return out.map { isWide ? Vec2($0, 0) : Vec2(0, $0) }
    }
}

extension AppModel {
    /// Lines up what is selected and lies on the picture now, by what can be seen of it.
    func lineUp(_ way: Lineup) {
        let s = stage, rigs = s.movable
        guard rigs.count >= way.least else { return }
        var now = rigs
        // In perspective a clip looks different once it has moved: a few rounds settle it.
        for _ in 0..<(rigs.contains(where: \.isTilted) ? 6 : 1) {
            let boxes = now.compactMap { $0.visible(s.e, s.time) }
            guard boxes.count == now.count else { return }
            now = zip(now, way.moves(boxes)).map { r, d in r.picture.seen(r.anchor).flatMap { r.moved(r.anchor, to: $0 + d) } ?? r }
        }
        place(zip(rigs, now).map { ($0, $1) }, "Line Up", "arrange", time: s.time)
        endGesture()
    }
}

/// The row for it under several clips' places.
struct LineupRow: View {
    let desk: Desk
    let columns: Columns

    var body: some View {
        let n = desk.model.arrangeable.count, air: CGFloat = columns.wide < 178 ? 4 : 9, size = min(20, ((columns.wide - 2 * air) / 8).rounded(.down))
        Row("Line Up", columns, help: "The selected clips on the picture, by what can be seen of them") {
            HStack(spacing: 0) {
                ForEach(Lineup.allCases, id: \.self) { w in
                    IconButton(w.symbol, w.name, size: size, glyph: 11) { desk.model.lineUp(w) }.disabled(n < w.least).padding(.leading, w.begins ? air : 0)
                }
            }
        }
    }
}
