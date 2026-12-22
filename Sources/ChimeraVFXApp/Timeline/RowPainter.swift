import AppKit
import VFXCore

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
}

/// The selected keyframes, ready to be looked up while drawing.
struct PickedKeys {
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
    private func x(_ t: Double) -> CGFloat { CGFloat((t - left) * per) }

    /// `top` is where the view starts, from the top of all lanes. Opened clips show as drawers under their lane.
    func band(_ b: LaneLayout.Band, top: CGFloat, opened: Set<ID>) {
        let area = CGRect(x: view.minX, y: b.y + b.height - top, width: view.width, height: b.open)
        guard b.open > 0.5, area.intersects(dirty) else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: area)
        let y0 = b.rowsTop - top, count = max(1, b.rows.count)
        let t0 = left + Double(dirty.minX) / per, t1 = left + Double(dirty.maxX) / per
        for k in scene.lanes[b.lane] ?? [] where opened.contains(k.clip.id) && k.clip.end > t0 && k.clip.start < t1 {
            let a = Ink.snap(x(k.clip.start)), e = Ink.snap(x(k.clip.end)) - 1
            let r = CGRect(x: a, y: y0 - 2, width: max(1, e - a), height: CGFloat(count) * LaneLayout.row + 3)
            c.setFillColor(k.tint.body.withAlphaComponent(0.34).cgColor)
            c.addPath(CGPath(roundedRect: r, cornerWidth: min(4, r.width / 2), cornerHeight: 4, transform: nil))
            c.fillPath()
            if b.hint {
                Ink.draw(Ink.line("No keyframes yet. Press P, S, R or T for a property, then its diamond.", RowPainter.noteFont, Theme.text2), at: CGPoint(x: max(a, view.minX) + 8, y: y0 + 12), width: e - max(a, view.minX) - 14, ground: Theme.canvas, in: c)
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
                Ink.draw(Ink.line("ƒ  " + e.replacingOccurrences(of: "\n", with: " "), Theme.digits(9.5), Theme.accent.withAlphaComponent(0.8)), at: CGPoint(x: max(x0, view.minX) + 8, y: y + 3.4), width: x1 - max(x0, view.minX) - 12, ground: Theme.canvas, in: c)
                return
            }
            // One value all the way through.
            c.setStrokeColor(Theme.text3.withAlphaComponent(0.55).cgColor)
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
        let on = picked.of(r), m = KeyGlyph.size
        // Those that are selected lie on top.
        for pass in 0..<(on == nil ? 1 : 2) {
            var seen = -CGFloat.infinity
            for (i, q) in p.keys.enumerated() {
                let at = x0 + CGFloat(q.t * per)
                if at < dirty.minX - m { continue }
                if at > dirty.maxX + m { break }
                let sel = PickedKeys.has(on, q.t)
                if on != nil, sel != (pass == 1) { continue }
                // Hundreds in the same pixel need drawing once.
                if at - seen < 0.75 { continue }
                seen = at
                let into: Keyframe.Side = i > 0 && p.keys[i - 1].out == .hold ? .hold : q.into
                KeyGlyph.draw(.init(into: into, out: q.out, on: sel, hot: hot?.t == q.t && hot?.prop == r), at: CGPoint(x: at, y: y), in: c)
            }
        }
    }
}
