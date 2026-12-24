import AppKit
import EditCore
import EditRender

/// The outline of the selected clips with everything that moves, scales and turns them.
@MainActor
final class BoxHandles: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }

    /// Where the signs of the corners and sides lie: -1 is left or top, 1 right or bottom, 0 the middle.
    static let corners = [Vec2(-1, -1), Vec2(1, -1), Vec2(1, 1), Vec2(-1, 1)]
    static let sides = [Vec2(0, -1), Vec2(1, 0), Vec2(0, 1), Vec2(-1, 0)]

    // MARK: Drawing

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        let movable = s.movable, quiet = isQuiet
        // Several clips: thin outlines, and one box around all of them.
        let group = movable.count > 1
        for r in s.rigs {
            guard !group || !s.mattes.contains(r.id), let c = r.corners?.map(s.map.view) else { continue }
            let locked = r.fixed || s.isLocked(r.clip)
            ink.path(c, closed: true, r.fixed ? StageInk.faint : (locked ? StageInk.gray : (group ? StageInk.faint : StageInk.accent)), width: 1, dash: r.fixed || locked ? (4, 3) : nil, ends: .square)
        }
        if group, let b = s.frame(around: movable) {
            let c = b.corners.map(s.map.view)
            ink.path(c, closed: true, StageInk.accent, ends: .square)
            if !quiet { BoxHandles.knobs(&ink, c, sides: false, lit: view.grip?.id) }
        } else if let r = movable.first, !quiet {
            if let e = ends(r) {
                for (i, p) in e.enumerated() { if let f = r.picture.seen(p) { ink.dot(s.map.view(f), 10, view.grip?.id == "end \(i)" ? StageInk.bright : StageInk.white, edge: StageInk.deep, border: 1) } }
            } else if let c = r.corners?.map(s.map.view) { BoxHandles.knobs(&ink, c, sides: true, lit: view.grip?.id) }
            if let a = r.picture.seen(r.anchor), let c = r.corners?.map(s.map.view) { anchor(&ink, s.map.view(a), lit: view.grip?.id == "anchor", small: min((c[1] - c[0]).length, (c[3] - c[0]).length) < 44) }
        }
        if !quiet, let l = lost(s) { ink.raise(); ink.word(l.text, .action, at: l.at, hang: l.hang) }
    }

    /// When all that is selected lies beside what the view shows, a sign at the edge says where. A click goes there.
    private func lost(_ s: StageScene) -> (text: String, at: ViewPoint, hang: (Double, Double), box: StageBox)? {
        let list = s.rigs.filter { !$0.fixed }, w = Double(view.bounds.width), h = Double(view.bounds.height)
        guard let first = list.first, let b = s.frame(around: list) else { return nil }
        let low = s.map.view(b.low), high = s.map.view(b.high), left = high.x < 0, right = low.x > w, above = high.y < 0, below = low.y > h
        guard left || right || above || below else { return nil }
        let name = list.count == 1 ? view.short(first.clip.name) : "\(list.count) Clips", middle = (low + high) * 0.5
        return (right ? "\(name) →" : "\(left ? "←" : (above ? "↑" : "↓")) \(name)", ViewPoint(middle.x.clamped(0, w), middle.y.clamped(0, h)), (left ? 0 : (right ? 1 : 0.5), above ? 0 : (below ? 1 : 0.5)), b)
    }

    /// While the clip moves, or something else on it is dragged, its outline is enough.
    private var isQuiet: Bool { view.isMoving || (view.isDragging && !["corner", "side", "turn", "anchor", "end"].contains { view.grip?.id.hasPrefix($0) ?? false }) }

    /// Handles on the corners and sides of a frame. The mask's have other colors and names of their own.
    static func knobs(_ ink: inout StageInk, _ c: [ViewPoint], sides: Bool, lit: String?, prefix: String = "", edge: StageInk.Color = StageInk.deep, bright: StageInk.Color = StageInk.bright) {
        guard c.count == 4 else { return }
        let short = min((c[1] - c[0]).length, (c[3] - c[0]).length)
        if sides {
            for i in 0..<4 {
                let a = c[i], b = c[(i + 1) % 4]
                guard (b - a).length > 44, short > 14 else { continue }
                ink.handle((a + b) * 0.5, 14, 5, round: 2.5, angle: straight((b - a).angle), fill: lit == "\(prefix)side \(i)" ? bright : StageInk.white, edge: edge, border: 1)
            }
        }
        guard short > 6 else { return }
        for (i, p) in c.enumerated() { ink.handle(p, 8, 8, round: 2, angle: straight((c[1] - c[0]).angle), fill: lit == "\(prefix)corner \(i)" ? bright : StageInk.white, edge: edge, border: 1) }
    }

    /// Exactly 0 when it is as good as level, so handles stay on whole pixels.
    private static func straight(_ a: Double) -> Double {
        let q = a.remainder(dividingBy: .pi / 2)
        return abs(q) < 1e-4 ? (abs(a.remainder(dividingBy: .pi)) < 1e-3 ? 0 : .pi / 2) : a
    }

    private func anchor(_ ink: inout StageInk, _ p: ViewPoint, lit: Bool, small: Bool) {
        let c = lit ? StageInk.bright : StageInk.white
        // On a small clip the target would cover the picture.
        if small, !lit { ink.dot(p, 4, c); return }
        for d in [ViewPoint(1, 0), ViewPoint(-1, 0), ViewPoint(0, 1), ViewPoint(0, -1)] { ink.line(p + d * 4.5, p + d * 8, c) }
        ink.dot(p, 9, StageInk.none, edge: c, border: 1)
        ink.dot(p, 2.5, c)
    }

    // MARK: What is under the pointer

    /// The pointer is on the anchor.
    var onAnchor = false

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        if let l = lost(s) {
            guard StageInk.plate(l.text, .action, at: l.at, hang: l.hang, in: view.bounds.size).insetBy(dx: -4, dy: -4).contains(p.cg) else { return nil }
            return StageGrip(id: "lost", cursor: .pointingHand, click: { [weak self] _ in self?.view.show(l.box) }, menu: { [weak self] in self?.view.clipMenu([]) ?? NSMenu() })
        }
        let list = s.movable
        guard let first = list.first else { return nil }
        let single = list.count == 1, box = single ? nil : s.frame(around: list)
        guard let c = (single ? first.corners : box?.corners)?.map(s.map.view) else { return nil }

        if single, let a = first.picture.seen(first.anchor), (s.map.view(a) - p).length < 9 {
            onAnchor = true
            // (Many take a clip by its middle: that goes on moving the clip.)
            if !flags.isDisjoint(with: [.option, .command]) { return StageGrip(id: "anchor", cursor: StageCursor.anchor, drag: { [weak self] in self?.moveAnchor(first, $0, s) }) }
        }
        if single, let e = ends(first) {
            let at = e.compactMap { first.picture.seen($0).map(s.map.view) }
            guard at.count == 2, let i = [0, 1].min(by: { (at[$0] - p).length < (at[$1] - p).length }), (at[i] - p).length < min(12, max(5, (at[1] - at[0]).length / 3)) else { return nil }
            return StageGrip(id: "end \(i)", cursor: StageCursor.resize((at[1] - at[0]).angle), drag: { [weak self] in self?.span(first, e, i, $0, s) })
        }
        let middle = c.reduce(ViewPoint.zero, +) * 0.25, inside = BoxHandles.inside(p, c)
        let short = min((c[1] - c[0]).length, (c[3] - c[0]).length)
        // On a small clip the handles only take what is outside, so there is something left to move it by.
        let near = short < 34 && inside ? 3.0 : 8.0
        for i in 0..<4 where short > 6 && (p - c[i]).length < near {
            return StageGrip(id: "corner \(i)", cursor: StageCursor.resize((c[i] - middle).angle), drag: { [weak self] in single ? self?.scale(first, BoxHandles.corners[i], $0, s) : self?.scaleAll(list, i, $0, s) })
        }
        if single, short > 14 {
            for i in 0..<4 {
                let a = c[i], b = c[(i + 1) % 4]
                guard (b - a).length > 44, (p - (a + b) * 0.5).length < 12, p.distance(a, b) < near else { continue }
                return StageGrip(id: "side \(i)", cursor: StageCursor.resize((b - a).across.angle), drag: { [weak self] in self?.scale(first, BoxHandles.sides[i], $0, s) })
            }
        }
        if !inside, let i = (0..<4).min(by: { (p - c[$0]).length < (p - c[$1]).length }), (p - c[i]).length < 26 {
            let away = (c[i] - middle).angle
            return StageGrip(id: "turn \(i)", cursor: StageCursor.turning(away), drag: { [weak self] in self?.turn(list, $0, s, away) })
        }
        return nil
    }

    static func inside(_ p: ViewPoint, _ c: [ViewPoint]) -> Bool {
        var odd = false
        for i in c.indices {
            let a = c[i], b = c[(i + 1) % c.count]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { odd.toggle() }
        }
        return odd
    }

    // MARK: Moving

    /// Moves the selected clips. `making` is the step that has just made them, for copies: moving belongs to it.
    func move(_ press: StagePress, _ s: StageScene, making: String? = nil) -> StageDrag? {
        let list = s.movable
        guard !list.isEmpty else { sayLocked(s); return nil }
        let g = making ?? view.gesture("move"), snap = StageSnap(s, moving: Set(s.rigs.map(\.id)), stops: list.count == 1 ? list[0].stops(around: s.local(list[0].clip)) : [])
        let starts = list.compactMap { r in r.picture.seen(r.anchor).map { (rig: r, at: $0) } }
        let around = list.count == 1 ? list[0].corners.flatMap { StageBox($0) } : s.frame(around: list), one = starts.count == 1 ? starts[0] : nil
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var d = to - press.at, axes: Set<Int> = [0, 1]
            if flags.contains(.shift) { if abs(d.x) >= abs(d.y) { d.y = 0; axes = [0] } else { d.x = 0; axes = [1] } }
            // Whole pixels, unless one looks closer.
            let grain = s.map.zoom > 4 ? 0.1 : 1.0
            d = Vec2((d.x / grain).rounded() * grain, (d.y / grain).rounded() * grain)
            if self.view.snaps(flags), let around { d = d + snap.pull(around.moved(d), anchor: one.map { $0.at + d }, axes: axes) } else { snap.clear() }
            let free = snap.guides.isEmpty
            let moved = starts.compactMap { x in x.rig.moved(x.rig.anchor, to: x.at + d).map { (from: x.rig, to: free ? $0.rounded(by: grain, from: x.rig) : $0) } }
            if making == nil { self.model.place(moved, list.count == 1 ? "Move" : "Move Clips", g, time: s.time) } else { self.model.place(moved, again: "Duplicate", g, time: s.time) }
            self.view.guides = snap.guides
            if let m = moved.first(where: { $0.from.id == self.model.lead }) ?? moved.first { self.view.note = "\(BoxHandles.round(m.to.position.x)), \(BoxHandles.round(m.to.position.y))" }
        })
    }

    /// Why nothing moves, with a way out.
    private func sayLocked(_ s: StageScene) { let list = s.rigs.filter { !$0.fixed }.map(\.clip); if !list.isEmpty { _ = model.unlocked(list) } }

    /// Moves by whole pixels, from the keyboard. Presses that follow each other are one step.
    func nudge(_ by: Vec2, _ s: StageScene) {
        let list = s.movable
        guard !list.isEmpty else { sayLocked(s); return }
        if model.gesture != stroke { stroke = view.gesture("nudge") }
        rest?.cancel()
        let end = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self, self.model.gesture == self.stroke { self.model.endGesture() } } }
        rest = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: end)
        let moved = list.compactMap { r in r.picture.seen(r.anchor).flatMap { r.moved(r.anchor, to: $0 + by) }.map { (from: r, to: $0) } }
        model.place(moved, again: "Nudge", stroke, time: s.time)
    }
    private var stroke = "", rest: DispatchWorkItem?

    static func round(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return (r < 0 ? "−" : "") + (r == r.rounded() ? "\(Int(abs(r)))" : String(format: "%.1f", abs(r)))
    }

    private func moveAnchor(_ r: Rig, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        guard let from = r.picture.seen(r.anchor) else { return nil }
        let g = view.gesture("anchor"), snap = StageSnap(s, moving: [r.id]), spots = [-0.5, 0, 0.5].flatMap { y in [-0.5, 0, 0.5].map { Vec2($0 * r.size.x, y * r.size.y) } }
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var f = from + (to - press.at)
            snap.clear()
            if !flags.contains(.command), self.view.snaps([]) {
                // The picture's own corners, sides and middle come before everything around it.
                let own = spots.compactMap { r.picture.seen($0) }.min { ($0 - f).length < ($1 - f).length }
                if let own, (own - f).length * s.map.zoom < 8 { f = own; snap.show([StageGuide(a: own, b: own)]) } else { f = f + snap.pull(point: f) }
            }
            guard let q = r.picture.under(f) else { return }
            let grain = s.map.zoom > 4 || !snap.guides.isEmpty ? 0.001 : 1.0
            let at = Vec2((q.x / grain).rounded() * grain, (q.y / grain).rounded() * grain)
            self.model.place([(r, r.anchored(at: at))], "Move Anchor", g, time: s.time, everywhere: !(r.clip.props["anchor"]?.isAnimated ?? false))
            self.view.guides = snap.guides
            self.view.note = "Anchor \(BoxHandles.round(at.x)), \(BoxHandles.round(at.y))"
        }, cursor: StageCursor.anchor)
    }

    // MARK: Scaling

    /// Drags a corner or a side. Around the anchor, or with Option around the opposite one. Corners keep the proportions, except with Shift.
    private func scale(_ r: Rig, _ sign: Vec2, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let mid = (r.low + r.high) * 0.5, half = (r.high - r.low) * 0.5
        let q = Vec2(mid.x + half.x * sign.x, mid.y + half.y * sign.y), far = Vec2(mid.x - half.x * sign.x, mid.y - half.y * sign.y)
        guard let start = r.picture.seen(q) else { return nil }
        let corner = sign.x != 0 && sign.y != 0, g = view.gesture("scale"), snap = StageSnap(s, moving: [r.id]), off = start - press.at
        // An anchor on the very side that is dragged can't be what stays: then the opposite side does.
        let arm = q - r.anchor, stuck = (sign.x != 0 && abs(arm.x) < half.x * 0.05) || (sign.y != 0 && abs(arm.y) < half.y * 0.05)
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            let still = flags.contains(.option) || stuck ? far : nil
            let how: Rig.Stretch = corner ? (flags.contains(.shift) ? .free : .even) : (sign.x != 0 ? .wide : .high)
            guard var n = r.scaled(q, to: to + off, still: still, how) else { return }
            if self.view.snaps(flags) { n = self.stick(r, n, still: still, how, snap, s) } else { snap.clear() }
            if snap.guides.isEmpty { n = self.tidy(r, n, still: still, how) }
            self.model.place([(r, n)], r.resizes ? "Resize" : "Scale", g, time: s.time)
            self.view.guides = snap.guides
            self.view.note = self.words(r, n, how)
        })
    }

    /// Round numbers where nothing says otherwise: tenths of a percent, whole pixels for shapes.
    private func tidy(_ r: Rig, _ n: Rig, still: Vec2?, _ how: Rig.Stretch) -> Rig {
        func round(_ new: Double, _ old: Double, _ size: Double) -> Double {
            guard new != old, old != 0 else { return new }
            return r.resizes && size > 0 ? old * max(1, (size * new / old).rounded()) / size : (new * 1000).rounded() / 1000
        }
        var x = round(n.scale.x, r.scale.x, r.size.x), y = round(n.scale.y, r.scale.y, r.size.y)
        if how == .even { if abs(r.scale.x) >= abs(r.scale.y) { y = r.scale.y * x / (r.scale.x == 0 ? 1 : r.scale.x) } else { x = r.scale.x * y / (r.scale.y == 0 ? 1 : r.scale.y) } }
        return r.resized(Vec2(x, y), still: still) ?? n
    }

    private func words(_ r: Rig, _ n: Rig, _ how: Rig.Stretch) -> String {
        if r.resizes, r.scale.x != 0, r.scale.y != 0 { return "\(BoxHandles.round(r.size.x * n.scale.x / r.scale.x)) × \(BoxHandles.round(r.size.y * n.scale.y / r.scale.y))" }
        let x = BoxHandles.round(n.scale.x * 100), y = BoxHandles.round(n.scale.y * 100)
        return x == y ? "\(x) %" : "\(x) × \(y) %"
    }

    /// Sizes at which an edge lies on something, and 100 %.
    private func stick(_ r: Rig, _ n: Rig, still: Vec2?, _ how: Rig.Stretch, _ snap: StageSnap, _ s: StageScene) -> Rig {
        func box(_ v: Vec2) -> StageBox? { r.resized(v, still: still)?.corners.flatMap { StageBox($0) } }
        let reach = 6 / max(s.map.zoom, 1e-6)
        if how == .even {
            guard r.scale.x != 0 else { return n }
            let k = n.scale.x / r.scale.x, full = 1 / abs(r.scale.x)
            if !r.resizes, abs(k - full) * max(r.size.x, r.size.y) * abs(r.scale.x) / 2 < reach { snap.show([]); return r.resized(r.scale * full, still: still) ?? n }
            let found = snap.pull(size: k) { box(r.scale * $0) }
            return found == k ? n : r.resized(r.scale * found, still: still) ?? n
        }
        // Each direction by itself, as long as the picture isn't turned: then its width isn't the frame's width.
        guard abs(r.rotation.remainder(dividingBy: 90)) < 0.01, !r.isTilted, r.clip.parent == nil else { snap.clear(); return n }
        var v = n.scale, all: [StageGuide] = []
        let turned = abs(r.rotation.remainder(dividingBy: 180)) > 45
        if how != .high {
            v.x = snap.pull(size: v.x, axes: [turned ? 1 : 0]) { box(Vec2($0, v.y)) }
            all += snap.guides
        }
        if how != .wide {
            v.y = snap.pull(size: v.y, axes: [turned ? 0 : 1]) { box(Vec2(v.x, $0)) }
            all += snap.guides
        }
        snap.show(all)
        return r.resized(v, still: still) ?? n
    }

    /// Several clips grow together around the middle of their box, or with Option around the opposite corner.
    private func scaleAll(_ list: [Rig], _ i: Int, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        guard let b = s.frame(around: list) else { return nil }
        let g = view.gesture("scale"), snap = StageSnap(s, moving: Set(list.map(\.id))), corner = b.corners[i], off = corner - press.at
        let starts = list.compactMap { r in r.picture.seen(r.anchor).map { (rig: r, at: $0) } }
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            let still = flags.contains(.option) ? b.corners[(i + 2) % 4] : b.middle, was = corner - still, d = to + off - still
            let square = was.x * was.x + was.y * was.y
            guard square > 1e-6 else { return }
            var k = max(0.01, (d.x * was.x + d.y * was.y) / square)
            func box(_ k: Double) -> StageBox { StageBox(still + (b.low - still) * k, still + (b.high - still) * k) }
            if self.view.snaps(flags) { k = snap.pull(size: k) { box($0) } } else { snap.clear() }
            if snap.guides.isEmpty { k = (k * 1000).rounded() / 1000 }
            let new = starts.compactMap { x -> (from: Rig, to: Rig)? in
                var r = x.rig
                r.scale = r.scale * k
                return r.moved(r.anchor, to: still + (x.at - still) * k).map { (from: x.rig, to: $0) }
            }
            self.model.place(new, "Scale Clips", g, time: s.time)
            self.view.guides = snap.guides
            self.view.note = "\(BoxHandles.round(k * 100)) %"
        })
    }

    // MARK: The ends of a line

    /// Lines and arrows are held by their two ends: that is all there is to say about them.
    private func ends(_ r: Rig) -> [Vec2]? {
        guard r.resizes, r.canSpan, ["line", "arrow"].contains(r.clip.prop("shape").value.text) else { return nil }
        let y = (r.low.y + r.high.y) / 2
        return [Vec2(r.low.x, y), Vec2(r.high.x, y)]
    }

    /// Takes one end somewhere else while the other one stays. With Shift the line lies level, upright or halfway between.
    private func span(_ r: Rig, _ ends: [Vec2], _ i: Int, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        guard let start = r.picture.seen(ends[i]), let still = r.picture.seen(ends[1 - i]) else { return nil }
        let g = view.gesture("end"), snap = StageSnap(s, moving: [r.id]), off = start - press.at
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var p = to + off
            snap.clear()
            if flags.contains(.shift) { p = still + (p - still).stepped } else if self.view.snaps(flags) { p = p + snap.pull(point: p) }
            guard let n = r.spanned(ends[i], to: p, still: ends[1 - i], at: still, exact: !snap.guides.isEmpty) else { return }
            self.model.place([(r, n)], "Move End", g, time: s.time)
            self.view.guides = snap.guides
            self.view.note = "\(BoxHandles.round(r.size.x * n.scale.x / r.scale.x)) px, \(BoxHandles.round(n.rotation))°"
        })
    }

    // MARK: Turning

    /// Turns around the anchor; several clips around the middle of their box. Shift goes in steps of 15°.
    private func turn(_ list: [Rig], _ press: StagePress, _ s: StageScene, _ away: Double) -> StageDrag? {
        let g = view.gesture("turn"), starts = list.compactMap { r in r.picture.seen(r.anchor).map { (rig: r, at: $0) } }
        guard let b = s.frame(around: list) else { return nil }
        if list.count == 1, let r = list.first {
            guard var last = r.angle(to: press.at) else { return nil }
            var turned = 0.0
            return StageDrag(move: { [weak self] to, flags in
                guard let self, let a = r.angle(to: to) else { return }
                // Around and around: each small step the short way.
                turned += (a - last).remainder(dividingBy: 360)
                last = a
                var n = r
                n.rotation = self.round(r.rotation + turned, flags)
                self.model.place([(r, n)], "Turn", g, time: s.time)
                self.view.note = "\(BoxHandles.round(n.rotation))°"
                self.view.dragCursor = StageCursor.turning(away + (n.rotation - r.rotation) * .pi / 180)
            })
        }
        func angle(_ p: Vec2) -> Double { atan2(p.y - b.middle.y, p.x - b.middle.x) * 180 / .pi }
        var last = angle(press.at), turned = 0.0
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            let a = angle(to)
            turned += (a - last).remainder(dividingBy: 360)
            last = a
            let by = self.round(turned, flags), c = cos(by * .pi / 180), n = sin(by * .pi / 180)
            let new = starts.compactMap { x -> (from: Rig, to: Rig)? in
                let v = x.at - b.middle
                var r = x.rig
                r.rotation += r.isMirrored ? -by : by
                return r.moved(r.anchor, to: b.middle + Vec2(v.x * c - v.y * n, v.x * n + v.y * c)).map { (from: x.rig, to: $0) }
            }
            self.model.place(new, "Turn Clips", g, time: s.time)
            self.view.note = "\(BoxHandles.round(by))°"
            self.view.dragCursor = StageCursor.turning(away + by * .pi / 180)
        })
    }

    /// Steps of 15° with Shift; upright and level pull a little.
    private func round(_ a: Double, _ flags: NSEvent.ModifierFlags) -> Double {
        if flags.contains(.shift) { return (a / 15).rounded() * 15 }
        let level = (a / 90).rounded() * 90
        if view.snaps(flags), abs(a - level) < 1.6 { return level }
        return (a * 10).rounded() / 10
    }
}
