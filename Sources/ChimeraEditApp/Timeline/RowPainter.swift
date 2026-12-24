import AppKit
import EditCore

/// The sign of a keyframe: each half says how the value moves on its side.
@MainActor
enum KeyGlyph {
    struct Kind: Hashable {
        var into = Keyframe.Side.linear, out = Keyframe.Side.linear
        var on = false, hot = false
    }
    static let size: CGFloat = 13
    private static var pictures: [Kind: CGImage] = [:]
    private static var scale: CGFloat = 0

    /// The outline of one half, from the top of the middle line to its bottom. `side` is -1 for the left one.
    private static func half(_ p: CGMutablePath, _ k: Keyframe.Side, _ side: CGFloat, _ m: CGPoint) {
        let r: CGFloat = 4.5
        switch k {
        case .linear:
            p.move(to: CGPoint(x: m.x, y: m.y - r)); p.addLine(to: CGPoint(x: m.x + side * r, y: m.y)); p.addLine(to: CGPoint(x: m.x, y: m.y + r))
        case .bezier:
            // Half an hourglass.
            p.move(to: CGPoint(x: m.x, y: m.y - r)); p.addLine(to: CGPoint(x: m.x + side * 4, y: m.y - r)); p.addLine(to: CGPoint(x: m.x + side * 1.3, y: m.y))
            p.addLine(to: CGPoint(x: m.x + side * 4, y: m.y + r)); p.addLine(to: CGPoint(x: m.x, y: m.y + r))
        case .auto:
            p.move(to: CGPoint(x: m.x, y: m.y - 4.2)); p.addArc(center: m, radius: 4.2, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: side < 0)
        case .hold:
            p.addRect(CGRect(x: side < 0 ? m.x - 3.8 : m.x, y: m.y - 3.8, width: 3.8, height: 7.6)); return
        }
        p.closeSubpath()
    }

    static func picture(_ k: Kind) -> CGImage? {
        if scale != Ink.scale { pictures = [:]; scale = Ink.scale }
        if let i = pictures[k] { return i }
        let i = Ink.picture(size, size) { c in
            let p = CGMutablePath(), m = CGPoint(x: size / 2, y: size / 2)
            half(p, k.into, -1, m)
            half(p, k.out, 1, m)
            // A dark rim keeps it readable on lines and on other keyframes.
            c.setStrokeColor(Theme.void.cgColor)
            c.setLineWidth(2)
            c.setLineJoin(.round)
            c.addPath(p)
            c.strokePath()
            c.setFillColor((k.on ? Theme.accentBright : (k.hot ? Theme.text : Theme.hex(0x9A93AC))).cgColor)
            c.addPath(p)
            c.fillPath()
        }
        pictures[k] = i
        return i
    }

    static func draw(_ k: Kind, at p: CGPoint, in c: CGContext) {
        guard let i = picture(k) else { return }
        c.draw(i, in: CGRect(x: Ink.snap(p.x - size / 2), y: Ink.snap(p.y - size / 2), width: size, height: size))
    }

    /// Many keyframes that stand too close to tell them apart: one long diamond.
    static func draw(from a: CGFloat, to b: CGFloat, y: CGFloat, on: Bool, in c: CGContext) {
        let p = CGMutablePath(), r: CGFloat = 4
        p.addLines(between: [CGPoint(x: a - r, y: y), CGPoint(x: a, y: y - r), CGPoint(x: b, y: y - r), CGPoint(x: b + r, y: y), CGPoint(x: b, y: y + r), CGPoint(x: a, y: y + r)])
        p.closeSubpath()
        c.setStrokeColor(Theme.void.cgColor)
        c.setLineWidth(2)
        c.setLineJoin(.round)
        c.addPath(p)
        c.strokePath()
        c.setFillColor((on ? Theme.accentBright.withAlphaComponent(0.85) : Theme.hex(0x6B657C)).cgColor)
        c.addPath(p)
        c.fillPath()
    }
}

/// The selected keyframes, ready to be looked up while drawing.
struct PickedKeys: Equatable {
    private var times: [PropRef: Set<Int>] = [:]
    init(_ keys: Set<KeyRef> = []) { for k in keys { times[k.prop, default: []].insert(PickedKeys.slot(k.t)) } }
    private static func slot(_ t: Double) -> Int { Int((t * 10000).rounded()) }
    func of(_ r: PropRef) -> Set<Int>? { times[r] }
    static func has(_ s: Set<Int>?, _ t: Double) -> Bool { s?.contains(slot(t)) ?? false }
}

/// Draws the keyframe rows under a lane.
@MainActor
struct RowPainter {
    let c: CGContext
    let scene: LaneScene
    let left: Double
    let per: Double
    let dirty: CGRect
    let view: CGRect
    let picked: PickedKeys
    let hot: KeyRef?

    private static let noteFont = Theme.font(10, 460)
    /// What an opened clip without keyframes says: the longest that fits.
    private static let notes = ["No keyframes yet. Press P, S, R or T for a property, then its diamond.", "No keyframes yet. Press P, S, R or T.", "No keyframes yet"]
    private func x(_ t: Double) -> CGFloat { CGFloat((t - left) * per) }

    /// `top` is where the view starts, from the top of all lanes. Opened clips show as drawers under their lane.
    func band(_ b: LaneLayout.Band, top: CGFloat, opened: Set<ID>) {
        let area = CGRect(x: view.minX, y: b.y + b.height - top, width: view.width, height: b.open)
        guard b.open > 0.5, area.intersects(dirty) else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: area)
        let y0 = b.rowsTop - top, count = max(1, b.rows.count)
        // Keyframes at a clip's ends reach over them.
        let t0 = left + Double(dirty.minX - KeyGlyph.size) / per, t1 = left + Double(dirty.maxX + KeyGlyph.size) / per
        for k in scene.lanes[b.lane] ?? [] where opened.contains(k.clip.id) && k.clip.end > t0 && k.clip.start < t1 {
            let a = Ink.snap(x(k.clip.start)), e = Ink.snap(x(k.clip.end)) - 1
            let r = CGRect(x: a, y: y0 - 2, width: max(1, e - a), height: CGFloat(count) * LaneLayout.row + 3)
            c.setFillColor(k.tint.body.withAlphaComponent(0.34).cgColor)
            c.addPath(CGPath(roundedRect: r, cornerWidth: min(4, r.width / 2), cornerHeight: 4, transform: nil))
            c.fillPath()
            if b.hint {
                let start = max(a, view.minX) + 8, room = min(e, view.maxX) - start - 6
                let lines = RowPainter.notes.map { Ink.line($0, RowPainter.noteFont, Theme.text2) }
                if room > 22, let l = lines.first(where: { $0.width <= room }) ?? lines.last { Ink.draw(l, at: CGPoint(x: start, y: y0 + 12), width: room, in: c) }
            }
        }
        for (i, row) in b.rows.enumerated() {
            let y = y0 + CGFloat(i) * LaneLayout.row, mid = y + LaneLayout.row / 2
            if i > 0 {
                c.setFillColor(Theme.void.withAlphaComponent(0.35).cgColor)
                c.fill(CGRect(x: dirty.minX, y: y - 0.5, width: dirty.width, height: 1 / Ink.scale))
            }
            for r in row.refs { if let k = scene.blocks[r.clip], k.clip.end > t0, k.clip.start < t1 { keys(r, k, mid) } }
        }
    }

    private func keys(_ r: PropRef, _ b: Block, _ y: CGFloat) {
        let k = b.clip, x0 = x(k.start), x1 = x(k.end)
        guard let p = k.stored(r), !p.keys.isEmpty else {
            if let e = k.stored(r)?.expression {
                Ink.draw(Ink.line("ƒ  " + e.replacingOccurrences(of: "\n", with: " "), Theme.digits(9.5), Theme.accent.withAlphaComponent(0.8)), at: CGPoint(x: max(x0, view.minX) + 8, y: y + 3.4), width: x1 - max(x0, view.minX) - 12, in: c)
                return
            }
            // One value all the way through.
            c.setStrokeColor(Theme.faint.withAlphaComponent(0.55).cgColor)
            c.setLineWidth(1)
            c.setLineDash(phase: 0, lengths: [2, 4])
            c.move(to: CGPoint(x: x0 + 6, y: Ink.snap(y) + 0.25))
            c.addLine(to: CGPoint(x: x1 - 6, y: Ink.snap(y) + 0.25))
            c.strokePath()
            c.setLineDash(phase: 0, lengths: [])
            return
        }
        let first = x0 + CGFloat(p.keys[0].t * per), last = x0 + CGFloat(p.keys[p.keys.count - 1].t * per)
        if last > first {
            c.setFillColor(Theme.edgeHover.cgColor)
            c.fill(CGRect(x: max(first, dirty.minX), y: Ink.snap(y - 0.5), width: max(0, min(last, dirty.maxX) - max(first, dirty.minX)), height: 1))
        }
        // From far enough outside: whether many are drawn as one must not depend on the part that is drawn.
        let on = picked.of(r), m = KeyGlyph.size * 2, list = p.keys
        func at(_ i: Int) -> CGFloat { x0 + CGFloat(list[i].t * per) }
        func one(_ i: Int, _ on: Bool, _ hot: Bool) {
            let into: Keyframe.Side = i > 0 && list[i - 1].out == .hold ? .hold : list[i].into
            KeyGlyph.draw(.init(into: into, out: list[i].out, on: on, hot: hot), at: CGPoint(x: at(i), y: y), in: c)
        }
        var lo = 0, hi = list.count
        while lo < hi { let n = (lo + hi) / 2; if at(n) < dirty.minX - m { lo = n + 1 } else { hi = n } }
        var seen = lo
        while seen < list.count, at(seen) <= dirty.maxX + m { seen += 1 }
        // Those that are selected lie on top, and the one under the pointer above all.
        for pass in 0..<(on == nil ? 1 : 2) {
            var i = lo
            while i < seen {
                if pass == 1, !PickedKeys.has(on, list[i].t) { i += 1; continue }
                var n = i
                while n + 1 < seen, at(n + 1) - at(n) < 2.4, pass == 0 || PickedKeys.has(on, list[n + 1].t) { n += 1 }
                if n - i > 3 { KeyGlyph.draw(from: at(i), to: at(n), y: y, on: pass == 1, in: c) } else {
                    for q in i...n where pass == 1 || !PickedKeys.has(on, list[q].t) { one(q, pass == 1, false) }
                }
                i = n + 1
            }
        }
        if let h = hot, h.prop == r, let i = p.keyIndex(at: h.t), i >= lo, i < seen { one(i, PickedKeys.has(on, list[i].t), true) }
    }
}
