import CoreGraphics
import EditCore
import Foundation
import simd

/// The animator: splits a text into pieces that take turns, and says how far each of them has come.
struct TextMotion {
    /// Letters, a word, a line or everything: what moves as one.
    struct Piece {
        /// Places in the layout's list of clusters, in reading order.
        var clusters: [Int]
        /// The point it turns and grows around: its middle on the baseline.
        var pivot: Vec2
        var line: Int
    }

    /// How far a piece is on its way in.
    struct State {
        /// 0 where it comes from, 1 at rest. Curves that overshoot go past 1.
        var place = 1.0
        /// The same for opacity and blur, which only ever go one way.
        var show = 1.0
        static let rest = State()
    }

    let offset: Vec2, scale: Double, rotation: Double, opacity: Double, blur: Double, tracking: Double
    let order: String
    private let ease: EaseCurve, highest: [Double]
    /// The smallest scale on the way, with curves that swing back or go too far.
    private let smallest: Double
    private let reveal: Double, conceal: Double, overlap: Double

    init(_ v: ParamValues) {
        let by = v.point("animOffset")
        offset = by.x.isFinite && by.y.isFinite ? by : .zero
        scale = v.within("animScale", 0, 10_000, 100) / 100
        rotation = v.within("animRotation", -36_000, 36_000, 0) * .pi / 180
        opacity = v.within("animOpacity", 0, 100, 0) / 100
        blur = v.within("animBlur", 0, 1000, 0) * 0.5
        tracking = v.within("animTracking", -100, 1000, 0) / 100 * v.within("size", 1, 4000, 96)
        order = v.text("revealOrder")
        reveal = v.within("reveal", 0, 100, 100) / 100
        conceal = v.within("conceal", 0, 100, 0) / 100
        overlap = v.within("revealSoft", 0, 100, 40) / 100
        let curve = Easing.named(v.text("revealEase")) ?? Easing.all[0]
        ease = curve
        let values = (0...128).map { curve(Double($0) / 128) }, from = scale
        var top = 0.0
        highest = values.map { top = max(top, $0.clamped(0, 1)); return top }
        smallest = values.map { TextMotion.size(from, $0) }.min() ?? from
    }

    /// Everything has arrived and nothing has left.
    var isResting: Bool { reveal >= 1 && conceal <= 0 }
    /// Everything has left again.
    var isGone: Bool { conceal >= 1 }
    var leaves: Bool { conceal > 0 }

    /// How far the piece with this turn is. All pieces take equally long and start at even distances; `overlap` says how much of the time they share.
    func state(turn: Int, last: Int) -> State {
        let arriving = TextMotion.progress(reveal, turn, last, overlap), leaving = 1 - TextMotion.progress(conceal, turn, last, overlap)
        return State(place: place(arriving) * place(leaving), show: show(arriving) * show(leaving))
    }

    static func progress(_ x: Double, _ turn: Int, _ last: Int, _ overlap: Double) -> Double {
        if x >= 1 { return 1 }
        if x <= 0 { return 0 }
        guard last > 0 else { return x }
        let one = 1 / Double(last + 1), long = one + max(0, 0.92 - one) * overlap
        let start = Double(turn) / Double(last) * (1 - long)
        return ((x - start) / long).clamped(0, 1)
    }

    private func place(_ p: Double) -> Double { p >= 1 ? 1 : (p <= 0 ? 0 : ease(p)) }
    private func show(_ p: Double) -> Double { p >= 1 ? 1 : (p <= 0 ? 0 : max(highest[Int(p * 128)], ease(p).clamped(0, 1))) }

    // MARK: Pieces

    static func pieces(_ t: TextLayout, by: String) -> [Piece] {
        let reading = t.clusters.indices.filter { !t.clusters[$0].space }.sorted { t.clusters[$0].range.location < t.clusters[$1].range.location }
        var out: [Piece] = []
        for i in reading {
            let c = t.clusters[i]
            if let last = out.last?.clusters.last.map({ t.clusters[$0] }) {
                let same: Bool
                switch by {
                case "all": same = true
                case "line": same = last.line == c.line
                case "word": same = last.line == c.line && last.word == c.word
                default: same = last.line == c.line && last.word == c.word && last.joined && c.joined
                }
                if same { out[out.count - 1].clusters.append(i); continue }
            }
            out.append(Piece(clusters: [i], pivot: .zero, line: c.line))
        }
        for k in out.indices {
            let list = out[k].clusters.map { t.clusters[$0] }
            let x0 = list.map(\.x).min() ?? 0, x1 = list.map(\.right).max() ?? 0
            out[k].pivot = by == "all" ? Vec2(Double(t.extent.midX), Double(t.extent.midY)) : Vec2((x0 + x1) / 2, t.lines[out[k].line].baseline)
        }
        return out
    }

    /// When each piece has its turn, from 0; pieces with the same number go together.
    func turns(_ pieces: [Piece], _ t: TextLayout, by: String) -> (list: [Int], last: Int) {
        let n = pieces.count
        guard n > 1 else { return ([Int](repeating: 0, count: n), 0) }
        var turn = Array(0..<n)
        switch order {
        case "backward": turn.reverse()
        case "center", "edges":
            // Every line opens from its own middle, or closes toward it, in pairs.
            let rows = by == "line" ? [Array(0..<n)] : Dictionary(grouping: 0..<n) { pieces[$0].line }.values.map { $0.sorted { pieces[$0].pivot.x < pieces[$1].pivot.x } }
            for r in rows {
                for (i, k) in r.enumerated() {
                    let fromEdge = min(i, r.count - 1 - i)
                    turn[k] = order == "edges" ? fromEdge : (r.count - 1) / 2 - fromEdge
                }
            }
        case "random":
            // The same text always gets the same order.
            var seed = t.style.text.utf8.reduce(UInt64(0xCBF2_9CE4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
            func next() -> UInt64 {
                seed &+= 0x9E37_79B9_7F4A_7C15
                var z = seed
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                return z ^ (z >> 31)
            }
            for i in stride(from: n - 1, to: 0, by: -1) { turn.swapAt(i, Int(next() % UInt64(i + 1))) }
        default: break
        }
        return (turn, turn.max() ?? 0)
    }

    // MARK: Moving

    /// A piece's scale on its way from `from` to 1. Coming from large it shrinks by the same factor in every moment: that looks even,
    /// and curves that go too far don't make it tiny.
    private static func size(_ from: Double, _ place: Double) -> Double { from > 1 ? pow(from, 1 - place) : max(0, from + (1 - from) * place) }

    /// Where a piece is in this state. `slide` is what extra letter spacing adds.
    func motion(_ s: State, pivot: Vec2, slide: Double = 0, density: Vec2) -> InkSheet.Motion {
        let away = 1 - s.place, size = TextMotion.size(scale, s.place), angle = rotation * away
        let c = cos(angle) * size, n = sin(angle) * size
        let at = Vec2(pivot.x * density.x, pivot.y * density.y)
        let x = at.x + (offset.x * away + slide) * density.x - (c * at.x - n * at.y)
        let y = at.y + offset.y * away * density.y - (n * at.x + c * at.y)
        return InkSheet.Motion(turn: SIMD4(Float(c), Float(n), Float(-n), Float(c)), scale: size, by: Vec2(x, y), show: fade(s), blur: blur * (1 - s.show) * density.x)
    }

    func fade(_ s: State) -> Double { opacity + (1 - opacity) * s.show }

    /// How far any part of a piece is from where it will rest, at most. `half` is half the piece's width.
    func distance(_ s: State, _ half: Double) -> Double {
        abs(1 - s.place) * (offset.length + abs(rotation) * half) + abs(1 - TextMotion.size(scale, s.place)) * half
    }

    /// The strongest blur a sprite can get on its way, in its own pixels.
    func softness(_ density: Vec2) -> Double {
        blur > 0 || smallest < 0.8 ? InkSheet.softness(blur * density.x, scale: max(smallest, 0.02)) : 0
    }

    /// How far each cluster is pushed aside by extra letter spacing that closes up as its piece arrives. The aligned edge of a line stays where it is.
    func slides(_ t: TextLayout, _ pieces: [Piece], _ states: [State]) -> [Double] {
        var gap = [Double](repeating: 0, count: t.clusters.count), out = gap
        guard tracking != 0 else { return out }
        for (p, s) in zip(pieces, states) { for i in p.clusters { gap[i] = tracking * (1 - s.place) } }
        for l in t.lines where l.inked {
            let row = l.clusters.filter { t.clusters[$0].x > l.x - 0.01 && t.clusters[$0].x < l.x + l.width - 0.01 }
            // A space opens as wide as the letter before it.
            for (a, b) in zip(row, row.dropFirst()) where t.clusters[b].space { gap[b] = gap[a] }
            var sum = 0.0
            for (j, i) in row.enumerated() {
                out[i] = sum
                // Letters written together stay together.
                let a = t.clusters[i], b = j + 1 < row.count ? t.clusters[row[j + 1]] : a
                if !(a.joined && b.joined && a.word == b.word) { sum += gap[i] }
            }
            let total = sum - (row.last.map { gap[$0] } ?? 0)
            let anchor = t.style.align == "left" || (t.style.align == "justify" && !l.rtl) ? 0.0 : (t.style.align == "center" ? 0.5 : 1)
            for i in row { out[i] -= total * anchor }
        }
        return out
    }
}
