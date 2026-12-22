import CoreGraphics
import Foundation
import VFXCore

/// The box behind a text: one around everything, or one for each line that grows together with its neighbors, as in captions.
enum TextBox {
    /// One line's own box.
    private static func rect(_ l: TextLayout.Line, _ t: TextLayout) -> CGRect {
        let pad = t.style.pad ?? 0
        return CGRect(x: l.x - pad, y: l.baseline - t.cap - t.boxRoom, width: l.width + 2 * pad, height: t.cap + 2 * t.boxRoom)
    }

    /// The box behind these lines (all of them when nil). Lines without letters have none.
    static func path(_ t: TextLayout, lines chosen: Set<Int>? = nil, perLine: Bool, round: Double) -> CGPath {
        let list = t.lines.indices.filter { t.lines[$0].inked && chosen?.contains($0) != false }
        let out = CGMutablePath()
        guard perLine else {
            let r = list.reduce(CGRect.null) { $0.union(rect(t.lines[$1], t)) }
            if !r.isNull { out.addPath(RoundedPath.rectangle(r, round)) }
            return out
        }
        var group: [CGRect] = [], last = -2
        // Boxes that touch or nearly touch become one shape.
        let near = 0.3 * t.style.size
        for i in list {
            let r = rect(t.lines[i], t)
            if i != last + 1 || r.minY - (group.last?.maxY ?? r.minY) > near { out.addPath(joined(group, round)); group = [] }
            group.append(r)
            last = i
        }
        out.addPath(joined(group, round))
        return out
    }

    /// The outline around boxes below each other, with rounded corners on the outside and in the steps between them.
    private static func joined(_ boxes: [CGRect], _ round: Double) -> CGPath {
        guard let top = boxes.first, let bottom = boxes.last else { return CGMutablePath() }
        if boxes.count == 1 { return RoundedPath.rectangle(top, round) }
        var left = boxes.map { Double($0.minX) }, right = boxes.map { Double($0.maxX) }
        // Steps too small for their round corners look like mistakes: such lines get the same width.
        let snap = max(1, round)
        for _ in boxes {
            for i in 1..<boxes.count {
                if abs(left[i] - left[i - 1]) < snap { let x = min(left[i], left[i - 1]); left[i] = x; left[i - 1] = x }
                if abs(right[i] - right[i - 1]) < snap { let x = max(right[i], right[i - 1]); right[i] = x; right[i - 1] = x }
            }
        }
        /// Where one line's side becomes the next one's: the wider box keeps its full height.
        func step(_ i: Int, widens: Bool) -> Double {
            let a = Double(boxes[i].maxY), b = Double(boxes[i + 1].minY)
            return b > a ? (a + b) / 2 : (widens ? b : a)
        }
        var down: [Vec2] = [Vec2(right[0], Double(top.minY))], up: [Vec2] = [Vec2(left[0], Double(top.minY))]
        for i in 0..<boxes.count - 1 {
            if right[i + 1] != right[i] { let y = step(i, widens: right[i + 1] > right[i]); down += [Vec2(right[i], y), Vec2(right[i + 1], y)] }
            if left[i + 1] != left[i] { let y = step(i, widens: left[i + 1] < left[i]); up += [Vec2(left[i], y), Vec2(left[i + 1], y)] }
        }
        down.append(Vec2(right[right.count - 1], Double(bottom.maxY)))
        up.append(Vec2(left[left.count - 1], Double(bottom.maxY)))
        return RoundedPath.rounded(down + up.reversed(), round)
    }
}
