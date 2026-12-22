import Accelerate
import AppKit
import VFXCore
import VFXRender

/// Draws clips and what belongs to them. Made anew for each drawing of the lanes.
@MainActor
struct ClipPainter {
    let c: CGContext
    let scene: LaneScene
    let strips: Strips
    let size: TimelineState.Rows
    /// The time at the left edge, and points per second.
    let left: Double
    let per: Double
    /// The part that is drawn now, and all that is visible: names stay in view while their clip is.
    let dirty: CGRect
    let view: CGRect

    struct Look: OptionSet {
        let rawValue: Int
        static let selected = Look(rawValue: 1), lead = Look(rawValue: 2), off = Look(rawValue: 4), silent = Look(rawValue: 8), hovered = Look(rawValue: 16), held = Look(rawValue: 32), open = Look(rawValue: 64)
    }

    /// Narrower than this a clip doesn't show its volume line, and that can't be grabbed.
    static let slit: CGFloat = 20
    static let nameFont = Theme.font(10.5, 560)
    private static let badgeFont = Theme.font(9, 640)
    static let brightest = Theme.hex(0xF1E8FF)
    private static let shade = Theme.hex(0x0F0E13, 0.55)

    func x(_ t: Double) -> CGFloat { CGFloat((t - left) * per) }

    /// The part of a clip under its name.
    static func content(_ r: CGRect, _ size: TimelineState.Rows) -> CGRect {
        size == .small ? r : CGRect(x: r.minX, y: r.minY + size.bar, width: r.width, height: r.height - size.bar)
    }

    /// The part that shows its sound: all of it, or a band under the pictures when there is room.
    static func sound(_ b: Block, _ r: CGRect, _ size: TimelineState.Rows) -> CGRect? {
        let inner = content(r, size)
        if b.clip.kind == .audio { return inner }
        guard b.clip.kind == .video, b.hasSound, inner.height >= 56 else { return nil }
        let h = (inner.height * 0.36).rounded()
        return CGRect(x: inner.minX, y: inner.maxY - h, width: inner.width, height: h)
    }

    // MARK: A clip

    /// `grid` is where the first picture of a filmstrip starts, when that isn't the clip's edge (while it is being trimmed).
    func block(_ b: Block, _ r: CGRect, _ look: Look, grid: CGFloat? = nil) {
        guard !b.isGap else { hole(b, r, look); return }
        guard r.width >= 3 else { sliver(b, r, look); return }
        let round = min(5, r.width / 2)
        let shape = CGPath(roundedRect: r, cornerWidth: round, cornerHeight: round, transform: nil)
        let inner = ClipPainter.content(r, size)
        c.saveGState()
        c.addPath(shape)
        c.clip()
        c.setFillColor((size == .small ? b.tint.bar : b.tint.body).cgColor)
        c.fill(r)
        if r.width >= 6 { content(b, inner, r, look, grid: grid ?? r.minX) }
        if size != .small {
            c.setFillColor(b.tint.bar.cgColor)
            c.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: size.bar))
        }
        if r.width >= 8, !look.contains(.open), b.hasKeys { diamonds(b, r) }
        if look.contains(.off) {
            c.setFillColor(Theme.canvas.withAlphaComponent(0.62).cgColor)
            c.fill(r)
            Ink.stripes(ClipPainter.shade, step: 7, line: 2, in: r, dirty: dirty, c)
        } else if look.contains(.silent) {
            c.setFillColor(Theme.canvas.withAlphaComponent(0.5).cgColor)
            c.fill(inner)
        }
        title(b, r, look)
        c.restoreGState()
        outline(r, round, b.tint, look)
    }

    /// A gap that somebody wants: nothing, with a dashed line around it.
    private func hole(_ b: Block, _ r: CGRect, _ look: Look) {
        guard r.width >= 4 else { return }
        let selected = look.contains(.selected), round = min(4, r.width / 2)
        c.setStrokeColor((selected ? Theme.accentBright : Theme.text2.withAlphaComponent(look.contains(.hovered) ? 0.7 : 0.35)).cgColor)
        c.setLineWidth(selected ? 2 : 1)
        c.setLineDash(phase: 0, lengths: selected ? [] : [3, 3])
        c.addPath(CGPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerWidth: round, cornerHeight: round, transform: nil))
        c.strokePath()
        c.setLineDash(phase: 0, lengths: [])
        let name = Ink.line(b.name, ClipPainter.nameFont, Theme.text2), x = ClipPainter.nameStart(r, view)
        if r.maxX - x - 6 >= name.width { Ink.draw(name, at: CGPoint(x: x, y: Ink.snap((size == .small ? r.midY : r.minY + size.bar / 2) + 3.6)), in: c) }
    }

    /// Too narrow for a shape: the same two tones without one. Hundreds side by side look like one long, calm clip, and the cuts in it come out
    /// little by little when there is more room between them.
    private func sliver(_ b: Block, _ r: CGRect, _ look: Look) {
        let r = CGRect(x: r.minX, y: r.minY, width: max(1 / Ink.scale, r.width), height: r.height)
        guard !look.contains(.selected) else {
            c.setFillColor(Theme.accentBright.cgColor)
            c.fill(r)
            return
        }
        let bar = size == .small ? r.height : size.bar, tones = b.narrow
        if look.contains(.off) { c.setAlpha(0.45) }
        c.setFillColor(tones.bar)
        c.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: bar))
        c.setFillColor(tones.body)
        c.fill(CGRect(x: r.minX, y: r.minY + bar, width: r.width, height: r.height - bar))
        if r.width > 1 {
            c.setFillColor(Theme.canvas.withAlphaComponent((r.width - 1) * 0.3).cgColor)
            c.fill(CGRect(x: r.minX, y: r.minY, width: 1 / Ink.scale, height: r.height))
        }
        if look.contains(.off) { c.setAlpha(1) }
    }

    private func outline(_ r: CGRect, _ round: CGFloat, _ tint: Theme.Tint, _ look: Look) {
        let selected = look.contains(.selected)
        let line: CGFloat = selected ? 2 : 1
        let color = selected ? (look.contains(.lead) ? ClipPainter.brightest : Theme.accentBright) : tint.edge.withAlphaComponent(look.contains(.hovered) ? 0.95 : 0.32)
        let i = line / 2
        guard r.width > line * 2 else { return }
        c.setStrokeColor(color.cgColor)
        c.setLineWidth(line)
        c.addPath(CGPath(roundedRect: r.insetBy(dx: i, dy: i), cornerWidth: max(0, min(round - i, (r.width - line) / 2)), cornerHeight: max(0, round - i), transform: nil))
        c.strokePath()
    }

    /// The strip with the name. In the smallest lanes that is all of the clip but what lies under transitions.
    static func bar(_ b: Block, _ r: CGRect, _ size: TimelineState.Rows, _ per: Double) -> CGRect {
        guard size == .small else { return CGRect(x: r.minX, y: r.minY, width: r.width, height: size.bar) }
        let head = CGFloat(b.head * per), tail = CGFloat(b.tail * per)
        return CGRect(x: r.minX + head, y: r.minY, width: max(0, r.width - head - tail), height: r.height)
    }

    /// Where the symbol before the name begins: at the clip's edge, or at the view's when the clip begins further left.
    private static func nameStart(_ r: CGRect, _ view: CGRect) -> CGFloat { max(r.minX, min(view.minX, r.maxX - 60)) + 6 }

    /// Where a clip's name is, for a field that takes its place.
    static func nameLeft(_ b: Block, _ r: CGRect, view: CGRect) -> CGFloat { nameStart(r, view) + (b.symbol != nil && r.width > 60 ? 15 : 0) }

    struct Sign { let badge: Block.Badge; let x: CGFloat; let width: CGFloat }
    /// The small signs at the right end of a clip's name, as many as leave the name enough room, and whether its kind's symbol has a place
    /// before the name: that gives way to them. `r` is the clip's `bar`; `lane` is what it lies on.
    static func badges(_ b: Block, _ r: CGRect, on lane: Lane, view: CGRect) -> (signs: [Sign], symbol: Bool) {
        let badges = (lane.locked && !b.clip.locked ? [.symbol("lock.fill", "Its lane is locked")] : []) + (b.serves.map { [.text("matte", "Not shown itself: “\($0)” shows only where this is")] } ?? []) + b.badges
        let end = min(r.maxX, max(view.maxX, r.minX + 60)) - 6, start = nameStart(r, view), symbol = b.symbol != nil && end - start > 40
        guard !badges.isEmpty else { return ([], symbol) }
        let name = Ink.line(b.name, nameFont, b.tint.ink).width
        func fit(after start: CGFloat) -> [Sign] {
            var x = end, out: [Sign] = []
            for g in badges {
                let w: CGFloat
                switch g {
                case .symbol: w = 11
                case .text(let s, _): w = Ink.line(s, badgeFont, b.tint.ink).width
                }
                guard x - w >= start + 6 else { break }
                out.append(Sign(badge: g, x: x - w, width: w))
                x -= w + 5
            }
            return out
        }
        let both = fit(after: start + (b.symbol == nil ? 0 : 15) + min(name, 44)), more = both.count < badges.count ? fit(after: start + min(name, 28)) : []
        return more.count > both.count ? (more, false) : (both, symbol)
    }

    /// The kind's symbol, the name, and the signs: over everything else, so that clips that are off can be read too.
    private func title(_ b: Block, _ whole: CGRect, _ look: Look) {
        let r = ClipPainter.bar(b, whole, size, per), ink = b.tint.ink, mid = r.midY
        let off = look.contains(.off), light: CGFloat = off ? 0.6 : 1
        guard r.width >= 16 else { return }
        var x = ClipPainter.nameStart(r, view), right = min(r.maxX, max(view.maxX, r.minX + 60)) - 6
        let extra = ClipPainter.badges(b, r, on: scene.comp.lane(b.clip.lane), view: view)
        if extra.symbol, let s = b.symbol {
            Ink.draw(Ink.symbol(s, 8.5, ink.withAlphaComponent(0.75)), around: CGPoint(x: x + 5.5, y: mid), alpha: light, in: c)
            x += 15
        }
        for g in extra.signs {
            switch g.badge {
            case .symbol(let s, _): Ink.draw(Ink.symbol(s, 8, ink), around: CGPoint(x: g.x + g.width / 2, y: mid), alpha: 0.8 * light, in: c)
            case .text(let s, _):
                c.setAlpha(0.8 * light)
                Ink.draw(Ink.line(s, ClipPainter.badgeFont, ink), at: CGPoint(x: g.x, y: mid + 3.2), in: c)
                c.setAlpha(1)
            }
            right = g.x - 6
        }
        // A single letter, cut off, says nothing.
        let name = Ink.line(b.name, ClipPainter.nameFont, ink)
        guard right - x >= min(name.width, 22) else { return }
        c.setAlpha(light)
        let plain = !off && !(size == .small && look.contains(.silent))
        Ink.draw(name, at: CGPoint(x: x, y: Ink.snap(mid + 3.6)), width: right - x, ground: plain ? b.tint.bar : nil, in: c)
        c.setAlpha(1)
    }

    /// Where the keyframes of a clip are, while its rows are closed.
    private func diamonds(_ b: Block, _ r: CGRect) {
        let y = r.maxY - (size == .small ? 3.5 : 5.5), h: CGFloat = size == .small ? 2 : 2.5
        var last = -CGFloat.infinity
        let origin = r.minX
        c.beginPath()
        // Those of the volume are on its line already.
        for t in size == .small ? b.keys : b.plainKeys {
            guard t >= -1e-4, t <= b.clip.duration + 1e-4 else { continue }
            let x = (origin + CGFloat(t * per)).clamped(r.minX + h + 1, r.maxX - h - 1)
            // Closer than this they would only smear. (Which ones are left out must not depend on the part that is drawn.)
            if x - last < h * 2 + 1 { continue }
            last = x
            if x < dirty.minX - 4 { continue }
            if x > dirty.maxX + 4 { break }
            c.move(to: CGPoint(x: x, y: y - h))
            c.addLine(to: CGPoint(x: x + h, y: y))
            c.addLine(to: CGPoint(x: x, y: y + h))
            c.addLine(to: CGPoint(x: x - h, y: y))
            c.closePath()
        }
        c.setFillColor(b.tint.ink.cgColor)
        c.setStrokeColor(ClipPainter.shade.cgColor)
        c.setLineWidth(1)
        c.drawPath(using: .fillStroke)
    }

    // MARK: Transitions

    private static let violet = Theme.hex(0x7C58C9), violetEdge = Theme.hex(0xC9AEFF)

    /// The block over a cut.
    func transition(_ w: TransitionWindow, _ r: CGRect, _ look: Look) {
        guard r.width >= 2 else { return }
        let selected = look.contains(.selected)
        let round = min(3.5, r.width / 2), i: CGFloat = selected ? 1 : 0.5
        let shape = CGPath(roundedRect: r.insetBy(dx: i, dy: i), cornerWidth: round, cornerHeight: round, transform: nil)
        c.setFillColor(ClipPainter.violet.withAlphaComponent(look.contains(.hovered) || selected ? 0.92 : 0.8).cgColor)
        c.addPath(shape)
        c.fillPath()
        c.setStrokeColor((selected ? ClipPainter.brightest : ClipPainter.violetEdge.withAlphaComponent(0.65)).cgColor)
        c.setLineWidth(selected ? 2 : 1)
        c.addPath(shape)
        c.strokePath()
        guard r.width >= 14 else { return }
        let def = EffectRegistry.shared[w.transition.type]
        let sign = Ink.symbol("circle.lefthalf.filled", 9, ClipPainter.brightest)
        let name = Ink.line(def?.name ?? w.transition.type, Theme.font(9.5, 600), ClipPainter.brightest)
        let whole = 13 + name.width
        guard r.width >= whole + 14 else { Ink.draw(sign, around: CGPoint(x: r.midX, y: r.midY), in: c); return }
        let x = r.midX - whole / 2
        Ink.draw(sign, around: CGPoint(x: x + 4.5, y: r.midY), in: c)
        Ink.draw(name, at: CGPoint(x: x + 13, y: Ink.snap(r.midY + 3.3)), in: c)
    }

    // MARK: What is in it

    private func content(_ b: Block, _ r: CGRect, _ whole: CGRect, _ look: Look, grid: CGFloat) {
        let k = b.clip, sound = ClipPainter.sound(b, whole, size)
        switch k.kind {
        case .video, .image:
            guard size != .small else { return }
            footage(b, CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - (sound?.height ?? 0)), grid: grid)
            if let sound { wave(b, sound); mix(b, sound, look) } else if b.hasSound, !k.muted, r.height >= 36, r.width >= ClipPainter.slit {
                // With less room over the foot of the pictures: enough to see where somebody speaks.
                wave(b, CGRect(x: r.minX, y: r.maxY - 17, width: r.width, height: 17), over: true)
            }
        case .audio:
            wave(b, r)
            if size != .small { mix(b, r, look) }
        case .text: if size != .small { words(b, r) }
        case .shape: if size != .small { figure(b, r) }
        case .solid:
            if b.makes { made(b, r, grid: grid); return }
            let color = k.prop("color").keyed(at: 0, path: false).color
            guard size != .small, color.a > 0.02 else { return }
            c.setFillColor(color.ns.cgColor)
            c.fill(r)
        case .adjustment: Ink.stripes(b.tint.edge.withAlphaComponent(0.2), step: 8, line: 1.5, in: r, dirty: dirty, c)
        case .comp: stack(b, r)
        case .null:
            guard size != .small else { return }
            c.setStrokeColor(b.tint.edge.withAlphaComponent(0.6).cgColor)
            c.setLineWidth(1)
            c.setLineDash(phase: 0, lengths: [2, 3])
            c.move(to: CGPoint(x: r.minX, y: r.midY))
            c.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            c.strokePath()
            c.setLineDash(phase: 0, lengths: [])
        }
    }

    /// Which second of its source a clip shows at a time, also when an expression says it.
    private func source(_ k: Clip) -> (Double) -> Double {
        guard k.props["timeRemap"]?.expression != nil, let p = scene.project else { return k.sourceTime }
        let e = Evaluator(project: p, comp: scene.comp)
        return { e.sourceTime(k, at: $0) }
    }

    private func footage(_ b: Block, _ r: CGRect, grid: CGFloat) {
        guard let m = b.item, let p = scene.project, m.width > 0, m.height > 0, r.height > 8 else { return }
        let still = b.clip.kind == .image, source = source(b.clip)
        film(b, r, grid: grid, wide: Double(m.width) / Double(m.height)) { strips.picture(m, p.id, at: still ? 0 : source($0), spacing: $1 * b.clip.speed, height: r.height) }
    }

    /// A clip without a file that makes its own pictures.
    private func made(_ b: Block, _ r: CGRect, grid: CGFloat) {
        guard size != .small, let p = scene.project, r.height > 8 else { return }
        film(b, r, grid: grid, wide: Double(scene.comp.width) / Double(max(1, scene.comp.height))) { strips.made.picture(b, p, scene.comp, at: $0, spacing: $1, height: r.height) }
    }

    /// Pictures side by side. `picture` gets a moment of the clip, and how many seconds lie between two of them.
    private func film(_ b: Block, _ r: CGRect, grid: CGFloat, wide: Double, _ picture: (Double, Double) -> CGImage?) {
        let w = max(12, Ink.snap(r.height * CGFloat(wide.clamped(0.5, 2.4)))), from = max(r.minX, dirty.minX), to = min(r.maxX, dirty.maxX)
        guard to > from else { return }
        // Where there is no room for a whole one: the middle of the picture in the middle of the clip.
        let grid = r.width < w ? r.midX - w / 2 : grid, step = Double(min(w, r.width)) / per
        // Seconds of the clip at the grid's start: not 0 while its start is being trimmed.
        let zero = Double(grid - r.minX) / per
        var n = ((from - grid) / w).rounded(.down)
        while grid + n * w < to {
            let x = grid + n * w
            let t = (zero + (Double(n) + 0.5) * Double(w) / per).clamped(0, b.clip.duration)
            if let i = picture(t, step) {
                c.draw(i, in: CGRect(x: Ink.snap(x), y: r.minY, width: w, height: r.height))
                c.setFillColor(ClipPainter.shade.cgColor)
                c.fill(CGRect(x: Ink.snap(x), y: r.minY, width: 1 / Ink.scale, height: r.height))
            }
            n += 1
        }
    }

    private func words(_ b: Block, _ r: CGRect) {
        let k = b.clip
        func text(_ id: String) -> String { k.prop(id).keyed(at: 0, path: false).text }
        func number(_ id: String) -> Double { k.prop(id).keyed(at: 0, path: false).number }
        var s = text("text").replacingOccurrences(of: "\n", with: " ")
        guard !s.isEmpty else { return }
        if text("case") == "upper" { s = s.uppercased() } else if text("case") == "lower" { s = s.lowercased() }
        let high = (r.height * 0.56).clamped(9, 30)
        let f = Fonts.font(text("font"), size: Double(high), weight: number("weight"), width: number("width"), italic: k.prop("italic").value.bool) as NSFont
        let l = Ink.line(String(s.prefix(200)), f, b.tint.ink.withAlphaComponent(0.92))
        let x = max(r.minX, min(view.minX, r.maxX - 40)) + 7
        guard r.maxX - x - 3 >= min(l.width, high * 1.3) else { return }
        // Centered between the name and the keyframes at the bottom.
        let y = r.midY + f.capHeight / 2 - (b.hasKeys ? 2 : 0.5)
        Ink.draw(l, at: CGPoint(x: x, y: Ink.snap(y)), width: r.maxX - x - 3, ground: b.tint.body, in: c)
    }

    static let figures: [String: String] = [
        "rectangle": "rectangle.fill", "ellipse": "circle.fill", "polygon": "hexagon.fill", "star": "star.fill", "line": "line.diagonal", "arrow": "arrow.right", "heart": "heart.fill",
        "ring": "circle", "arc": "circle.bottomhalf.filled", "burst": "seal.fill", "bubble": "bubble.left.fill", "path": "scribble",
    ]

    private func figure(_ b: Block, _ r: CGRect) {
        guard r.width > 22 else { return }
        let k = b.clip, id = k.prop("shape").value.text
        let fill = k.prop("fill").keyed(at: 0, path: false).color, line = k.prop("stroke").keyed(at: 0, path: false).color
        let color = (id == "line" || id == "arrow" || fill.a < 0.05 ? line : fill).ns.withAlphaComponent(1)
        let s = Ink.symbol(ClipPainter.figures[id] ?? "square.fill", (r.height * 0.5).clamped(9, 24), color)
        let x = max(r.minX, min(view.minX, r.maxX - 24)) + 7 + (s?.size.width ?? 12) / 2
        Ink.draw(s, around: CGPoint(x: x, y: r.midY - (b.hasKeys ? 1 : 0)), in: c)
    }

    /// A nested composition: the clips inside, as lines.
    private func stack(_ b: Block, _ r: CGRect) {
        guard size != .small, let i = b.inner, r.width > 10 else { return }
        let used = Array(Set(i.clips.map(\.lane))).sorted(by: >)
        guard !used.isEmpty else { return }
        let area = r.insetBy(dx: 0, dy: 5), n = CGFloat(used.count)
        let pitch = min(6, area.height / n), high = max(1, min(4, pitch - 1.5))
        let top = area.midY - pitch * n / 2 + (pitch - high) / 2
        for k in i.clips {
            guard let row = used.firstIndex(of: k.lane) else { continue }
            let a = (k.start - b.clip.sourceIn) / b.clip.speed, e = (k.end - b.clip.sourceIn) / b.clip.speed
            let x0 = max(r.minX, r.minX + CGFloat(a * per)), x1 = min(r.maxX, r.minX + CGFloat(e * per))
            guard x1 > x0, x1 > dirty.minX, x0 < dirty.maxX else { continue }
            c.setFillColor(Theme.tint(k).edge.withAlphaComponent(k.enabled ? 0.85 : 0.3).cgColor)
            c.fill(CGRect(x: x0, y: Ink.snap(top + CGFloat(row) * pitch), width: max(1, x1 - x0 - 1), height: high))
        }
    }

    // MARK: Sound

    /// Where a volume lies in the sound's part of a clip. 100 % is at two thirds, so there is room to go louder. More than 200 % is above it:
    /// the line is drawn at the top then, and dragging goes on from where it would be.
    static func height(ofVolume v: Double, in r: CGRect, most: Double = 200) -> CGFloat { r.maxY - 2 - (r.height - 5) * CGFloat((v.clamped(0, most) / 200).squareRoot()) }
    static func volume(atHeight y: CGFloat, in r: CGRect) -> Double {
        let u = max(0, Double((r.maxY - 2 - y) / max(1, r.height - 5)))
        return min(400, 200 * u * u)
    }

    /// How loud the volume setting makes a clip at a time, with its fades. 1 is as recorded.
    private func gain(_ k: Clip, _ volume: Prop?, _ t: Double) -> Double {
        var g = (volume?.keyed(at: t, path: false).number ?? 100) / 100
        let a = k.prop("fadeIn").value.number, b = k.prop("fadeOut").value.number
        if a > 0, t < a { g *= sin((t / a).clamped(0, 1) * .pi / 2) }
        if b > 0, t > k.duration - b { g *= sin(((k.duration - t) / b).clamped(0, 1) * .pi / 2) }
        return g
    }

    /// Where the handle of a fade sits: at its end, in a sound's upper corners, but never so far out that it is in the way of the edge.
    static func fadeHandle(_ k: Clip, _ r: CGRect, _ per: Double, atStart: Bool) -> CGPoint {
        let w = CGFloat(k.prop(atStart ? "fadeIn" : "fadeOut").value.number * per), out: CGFloat = 11
        let x = atStart ? min(r.maxX - out, max(r.minX + out, r.minX + w)) : max(r.minX + out, min(r.maxX - out, r.maxX - w))
        return CGPoint(x: x, y: r.minY + 4.5)
    }

    /// The volume line with its keyframes, and the fades: shades with the curve the sound follows.
    private func mix(_ b: Block, _ r: CGRect, _ look: Look) {
        let k = b.clip, active = !look.isDisjoint(with: [.hovered, .selected]), ink = b.tint.ink
        for start in [true, false] {
            let t = k.prop(start ? "fadeIn" : "fadeOut").value.number, w = min(r.width, CGFloat(t * per))
            guard w > 1 else { continue }
            let x0 = start ? r.minX : r.maxX, x1 = start ? r.minX + w : r.maxX - w
            guard max(x0, x1) > dirty.minX, min(x0, x1) < dirty.maxX else { continue }
            let p = CGMutablePath(), line = CGMutablePath()
            for i in 0...16 {
                let u = CGFloat(i) / 16, at = CGPoint(x: x0 + (x1 - x0) * u, y: r.maxY - r.height * sin(u * .pi / 2))
                if i == 0 { p.move(to: at); line.move(to: at) } else { p.addLine(to: at); line.addLine(to: at) }
            }
            p.addLine(to: CGPoint(x: x0, y: r.minY))
            p.closeSubpath()
            c.setFillColor(ClipPainter.shade.cgColor)
            c.addPath(p)
            c.fillPath()
            c.setStrokeColor(ink.withAlphaComponent(0.7).cgColor)
            c.setLineWidth(1)
            c.addPath(line)
            c.strokePath()
        }
        guard r.width >= ClipPainter.slit, r.height > 14 else { return }
        let q = k.prop("volume"), from = max(r.minX, dirty.minX - 2), to = min(r.maxX, dirty.maxX + 2)
        guard to > from else { return }
        c.setStrokeColor((active ? ClipPainter.brightest : ink).withAlphaComponent(active ? 0.95 : 0.55).cgColor)
        c.setLineWidth(active ? 1.5 : 1)
        c.beginPath()
        if q.keys.isEmpty {
            let y = Ink.snap(ClipPainter.height(ofVolume: q.value.number, in: r))
            c.move(to: CGPoint(x: from, y: y))
            c.addLine(to: CGPoint(x: to, y: y))
        } else {
            for (i, x) in stride(from: from, through: to, by: 3).enumerated() {
                let p = CGPoint(x: x, y: ClipPainter.height(ofVolume: q.keyed(at: Double(x - r.minX) / per, path: false).number, in: r))
                if i == 0 { c.move(to: p) } else { c.addLine(to: p) }
            }
        }
        c.strokePath()
        c.setFillColor(ClipPainter.brightest.cgColor)
        c.setStrokeColor(ClipPainter.shade.cgColor)
        c.setLineWidth(1)
        for key in q.keys {
            let at = CGPoint(x: r.minX + CGFloat(key.t * per), y: ClipPainter.height(ofVolume: key.v.number, in: r))
            if at.x > from - 4, at.x < to + 4 { c.addEllipse(in: CGRect(x: at.x - 3, y: at.y - 3, width: 6, height: 6)); c.drawPath(using: .fillStroke) }
        }
        guard active, r.width > 40 else { return }
        for start in [true, false] {
            let h = ClipPainter.fadeHandle(k, r, per, atStart: start)
            c.addEllipse(in: CGRect(x: h.x - 3.5, y: h.y - 3.5, width: 7, height: 7))
            c.drawPath(using: .fillStroke)
        }
    }

    /// How high a level is drawn: about as loud as it sounds, so that quiet voices show too.
    private static func loudness(_ v: Double) -> CGFloat { CGFloat(pow(min(1, v), 0.6)) }

    private func wave(_ b: Block, _ r: CGRect, over pictures: Bool = false) {
        let k = b.clip
        let from = max(r.minX, dirty.minX - 2).rounded(.down), to = min(r.maxX, dirty.maxX + 2)
        guard to > from else { return }
        if k.kind == .video, !pictures {
            c.setFillColor(b.tint.body.cgColor)
            c.fill(r)
        }
        guard let m = b.item, let p = scene.project, let w = strips.wave(m, p.id), !w.peaks.isEmpty else {
            c.setFillColor(b.tint.edge.withAlphaComponent(0.35).cgColor)
            c.fill(CGRect(x: from, y: r.maxY - 3, width: to - from, height: 1))
            return
        }
        let volume = k.props["volume"], remapped = k.props["timeRemap"]?.isAnimated ?? false, source = source(k)
        let plain = (volume?.keys.isEmpty ?? true) && k.props["fadeIn"] == nil && k.props["fadeOut"] == nil
        let still = gain(k, volume, k.duration / 2)
        let high = r.height - 3, base = r.maxY
        let peaks = CGMutablePath(), body = CGMutablePath(), clipped = CGMutablePath()
        peaks.move(to: CGPoint(x: from, y: base))
        body.move(to: CGPoint(x: from, y: base))
        let count = w.peaks.count
        w.peaks.withUnsafeBufferPointer { top in w.levels.withUnsafeBufferPointer { mean in
            var x = from, next = remapped ? source(Double(from - r.minX) / per) : 0
            while x < to {
                let t = Double(x - r.minX) / per, u = t + 1 / per
                let s0: Double, s1: Double
                if remapped { s0 = next; s1 = source(u); next = s1 } else if k.reversed { s0 = k.sourceIn + (k.duration - u) * k.speed; s1 = s0 + k.speed / per } else { s0 = k.sourceIn + t * k.speed; s1 = s0 + k.speed / per }
                let span = abs(s1 - s0) * Waveform.rate
                var hi: Float = 0, avg: Float = 0
                if span < 1 {
                    // Closer than the values are apart: a line from one to the next instead of steps.
                    let at = max(0, (s0 + s1) / 2 * Waveform.rate - 0.5), a = min(Int(at), count - 1), n = min(a + 1, count - 1), f = Float(min(1, at - Double(a)))
                    hi = top[a] + (top[n] - top[a]) * f
                    if n < mean.count { avg = mean[a] + (mean[n] - mean[a]) * f }
                } else {
                    let a = Int(min(s0, s1) * Waveform.rate).clamped(0, count - 1), n = max(1, min(count - a, Int(span.rounded(.up))))
                    if let q = top.baseAddress { vDSP_maxv(q + a, 1, &hi, vDSP_Length(n)) }
                    if let q = mean.baseAddress, a + n <= mean.count { vDSP_meanv(q + a, 1, &avg, vDSP_Length(n)) }
                }
                let g = plain ? still : gain(k, volume, t), h = Double(hi) * g
                peaks.addLine(to: CGPoint(x: x, y: base - max(0.5, ClipPainter.loudness(h) * high)))
                body.addLine(to: CGPoint(x: x, y: base - max(0.5, ClipPainter.loudness(Double(avg) * g) * high)))
                if h > 1.001 { clipped.addRect(CGRect(x: x, y: base - high, width: 1, height: 2)) }
                x += 1
            }
            peaks.addLine(to: CGPoint(x: to, y: base))
            body.addLine(to: CGPoint(x: to, y: base))
        } }
        c.setFillColor((pictures ? b.tint.body.withAlphaComponent(0.8) : b.tint.edge.withAlphaComponent(size == .small ? 0.35 : 0.5)).cgColor)
        c.addPath(peaks)
        c.fillPath()
        c.setFillColor(b.tint.edge.withAlphaComponent(size == .small ? 0.35 : 0.95).cgColor)
        c.addPath(body)
        c.fillPath()
        if !clipped.isEmpty {
            c.setFillColor(Theme.bad.cgColor)
            c.addPath(clipped)
            c.fillPath()
        }
    }
}

extension CGFloat {
    func clamped(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { Swift.min(Swift.max(self, lo), hi) }
}
extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), hi) }
}
