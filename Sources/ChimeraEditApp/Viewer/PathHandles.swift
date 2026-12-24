import AppKit
import EditCore
import EditRender

/// The motion path of the selected clips: a line through the keyframes of their position, with a dot where they are at each frame.
/// Dots close together mean slow, far apart fast. Keyframes and their curve handles can be dragged. What the selected effect or mask
/// moves over the picture leaves a path too.
@MainActor
final class PathHandles: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }

    private struct Run { let index: Int; let line: [ViewPoint] }
    private struct Track {
        let rig: Rig, ref: PropRef, prop: Prop
        /// Positions ↔ the frame.
        let ground: SeenPlane
        /// One speed along a curve. Otherwise x and y run by themselves, and there are no handles.
        let path: Bool
        let locked: Bool
        /// A place on the picture that an effect or a mask uses. Percents count in tenths, pixels are whole.
        var spot = false, grain = 1.0
        var runs: [Run] = [], dots: [ViewPoint] = [], keys: [(index: Int, at: ViewPoint)] = []
    }
    /// Worked out once for each scene: the pointer moves far more often than the path changes.
    private var made: (scene: StageScene, tracks: [Track])?

    private func tracks(_ s: StageScene) -> [Track] {
        if let m = made, m.scene === s { return m.tracks }
        let list = spots(s) + (s.rigs.count > 6 || view.masks.isActive(s) ? [] : s.rigs).compactMap { r -> Track? in
            let ref = PropRef(r.id, "position")
            guard !r.fixed, let p = r.clip.stored(ref), !p.keys.isEmpty else { return nil }
            return trace(Track(rig: r, ref: ref, prop: p, ground: r.ground, path: r.clip.followsPath(ref), locked: s.isLocked(r.clip)), s)
        }
        made = (s, list)
        return list
    }

    /// The settings of the selected effect that are places on the picture, and the middle of the selected mask.
    private func spots(_ s: StageScene) -> [Track] {
        guard let r = s.lead, model.effect != nil || model.mask != nil else { return [] }
        return r.clip.animated.compactMap { ref in
            switch ref.owner {
            case .effect(let e): guard e == model.effect else { return nil }
            case .mask(let m): guard m == model.mask, ref.id == "center" else { return nil }
            default: return nil
            }
            guard let d = r.clip.spec(ref), d.kind == .point, !d.isLinked, let p = r.clip.stored(ref), p.keys.count > 1 else { return nil }
            return trace(Track(rig: r, ref: ref, prop: p, ground: r.picture(in: d, unit: s.comp.unit), path: r.clip.followsPath(ref), locked: s.isLocked(r.clip), spot: true, grain: d.unit == .percent ? 0.1 : 1), s)
        }
    }

    private func trace(_ from: Track, _ s: StageScene) -> Track {
        var t = from
        let keys = t.prop.keys, now = s.local(t.rig.clip), here = keys.lastIndex { $0.t <= now } ?? 0, frame = s.comp.frame
        func at(_ v: Vec2) -> ViewPoint? { t.ground.seen(v).map(s.map.view) }
        // Only what lies around the playhead: tracked motion has a keyframe on every frame.
        let near = max(0, here - 60)...min(keys.count - 1, here + 60), span = (now - 6)...(now + 6)
        for i in near { if let p = at(keys[i].v.point) { t.keys.append((i, p)) } }
        for i in near.dropLast() where keys[i].out != .hold {
            let b = MotionPath(keys[i], keys[i + 1]), curve = t.path ? t.prop.curve(i, 0, path: true) : nil
            guard let p0 = at(b.a), let p1 = at(b.d) else { continue }
            var line = [p0]
            if t.path {
                if !b.isStraight { let n = min(40, max(6, Int(b.length * s.map.zoom / 9))); line += (1..<n).compactMap { at(b.at(b.length * Double($0) / Double(n))) } }
            } else { line += (1..<24).compactMap { at(t.prop.keyed(at: keys[i].t + (keys[i + 1].t - keys[i].t) * Double($0) / 24, path: false).point) } }
            t.runs.append(Run(index: i, line: line + [p1]))
            // One dot for each frame of the composition.
            var f = ((t.rig.clip.start + max(keys[i].t, span.lowerBound)) / frame).rounded(.up)
            while true {
                let x = f * frame - t.rig.clip.start
                guard x < min(keys[i + 1].t, span.upperBound) else { break }
                f += 1
                guard let p = at(curve.map { b.at($0.value(at: x)) } ?? t.prop.keyed(at: x, path: false).point), (p - (t.dots.last ?? ViewPoint(-1e6, 0))).length > 1.8 else { continue }
                t.dots.append(p)
            }
        }
        return t
    }

    private func isPicked(_ t: Track, _ i: Int) -> Bool { model.keys.contains { $0.prop == t.ref && abs($0.t - t.prop.keys[i].t) < 1e-6 } }

    // MARK: Drawing

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        let list = tracks(s)
        for t in list {
            // Of several clips only the one the inspector is about shows its path in full: the parts of a title would become a tangle.
            guard list.count == 1 || t.rig.id == model.lead || t.keys.contains(where: { isPicked(t, $0.index) }) else {
                for r in t.runs { ink.path(r.line, StageInk.faint, width: 1, rim: 0.3) }
                for k in t.keys { ink.handle(k.at, 5, 5, fill: StageInk.deep, edge: StageInk.faint, border: 1) }
                continue
            }
            let (line, light, deep) = t.spot ? (StageInk.amber, StageInk.amber, StageInk.amberDeep) : (StageInk.accent, StageInk.bright, StageInk.deep)
            for r in t.runs { ink.path(r.line, line, width: 1, rim: 0.4) }
            // Where frames lie close together the dots are smaller, so they can still be told apart.
            for (n, d) in t.dots.enumerated() { ink.dot(d, n > 0 && (d - t.dots[n - 1]).length < 4.5 ? 2 : 3, light, rim: 0.6) }
            guard !view.isMoving else { continue }
            for h in handles(t, s) {
                ink.line(h.key, h.at, light, width: 0.5)
                ink.dot(h.at, 7, view.grip?.id == h.id ? StageInk.white : light, edge: deep, border: 1)
            }
            for (n, k) in t.keys.enumerated() {
                let on = isPicked(t, k.index), lit = view.grip?.id == "key \(t.ref) \(k.index)"
                // Tracked motion has a keyframe on every frame: smaller squares, so they don't become a band.
                let room = min(n > 0 ? (k.at - t.keys[n - 1].at).length : 9, n + 1 < t.keys.count ? (k.at - t.keys[n + 1].at).length : 9), size = on || lit ? 8 : (room < 9 ? max(3, (room * 0.7).rounded(.down)) : 7)
                ink.handle(k.at, size, size, fill: on ? StageInk.white : (lit ? light : deep), edge: on ? line : light, border: 1)
            }
            // Where a click would add a keyframe.
            if let g = view.grip, g.id == "path \(t.ref)", let p = view.pointer, let spot = place(t, p, s) { ink.handle(spot.at, 7, 7, fill: StageInk.none, edge: StageInk.white, border: 1) }
        }
    }

    // MARK: What is under the pointer

    private struct Hand { let id: String; let index: Int; let out: Bool; let key: ViewPoint; let at: ViewPoint }
    /// The curve handles next to selected keyframes.
    private func handles(_ t: Track, _ s: StageScene) -> [Hand] {
        guard t.path, !model.keys.isEmpty else { return [] }
        let picked = Set(t.keys.filter { isPicked(t, $0.index) }.map(\.index))
        return t.keys.flatMap { k -> [Hand] in
            let key = t.prop.keys[k.index]
            return [false, true].compactMap { out in
                let other = k.index + (out ? 1 : -1)
                guard picked.contains(k.index) || picked.contains(other), t.prop.keys.indices.contains(other), let h = out ? key.pathOut : key.pathIn, h != .zero, let f = t.ground.seen(key.v.point + h) else { return nil }
                return Hand(id: "hand \(t.ref) \(k.index) \(out)", index: k.index, out: out, key: k.at, at: s.map.view(f))
            }
        }
    }

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        for t in tracks(s) where !t.locked {
            for h in handles(t, s) where (h.at - p).length < 8 {
                return StageGrip(id: h.id, cursor: .arrow, drag: { [weak self] in self?.bend(t, h.index, out: h.out, $0, s) }, menu: { [weak self] in self?.menu(t, h.index) ?? NSMenu() })
            }
            if let k = t.keys.filter({ ($0.at - p).length < 8 }).min(by: { ($0.at - p).length < ($1.at - p).length }) {
                let i = k.index, bends = flags.contains(.option) && t.path
                // What moves is there itself: a drag means it, now, and not the keyframe below it, which may be of another time.
                if !bends, !(isPicked(t, i) && model.keys.count > 1), let now = t.ground.seen(t.prop.keyed(at: s.local(t.rig.clip), path: t.path).point), (s.map.view(now) - k.at).length < 4 {
                    if t.spot { continue }
                    if s.movable.count == 1 { return keyHere(t, i, s) }
                }
                return StageGrip(id: "key \(t.ref) \(i)", cursor: bends ? StageCursor.pen(.bend) : .arrow, drag: { [weak self] in bends ? self?.pull(t, i, $0, s) : self?.move(t, i, $0, s) },
                                 click: { [weak self] in if bends { self?.convert(t, [i]) } else { self?.pick(t, i, adding: $0.flags.adds) } }, menu: { [weak self] in self?.menu(t, i) ?? NSMenu() })
            }
            if t.path, flags.isDisjoint(with: [.shift, .command]), place(t, p, s) != nil {
                // Where the path crosses a selected clip, a drag means the clip.
                let onClip = s.onSelected(p)
                return StageGrip(id: "path \(t.ref)", cursor: StageCursor.pen(.add), follows: true, drag: { [weak self] q in
                    guard let self else { return nil }
                    if onClip { return self.view.moveSelected(q) }
                    return self.insert(t, q.point, s).flatMap { self.moveFresh(t.ref, $0, q) }
                }, click: { [weak self] q in _ = self?.insert(t, q.point, s); self?.model.endGesture() })
            }
        }
        return nil
    }

    /// The keyframe under the middle of the clip: a click selects it, a drag moves the clip.
    private func keyHere(_ t: Track, _ i: Int, _ s: StageScene) -> StageGrip {
        StageGrip(id: "key \(t.ref) \(i)", cursor: .arrow, drag: { [weak self] in self?.view.box.move($0, s) }, click: { [weak self] in self?.pick(t, i, adding: $0.flags.adds) }, menu: { [weak self] in self?.menu(t, i) ?? NSMenu() })
    }

    private func pick(_ t: Track, _ i: Int, adding: Bool) {
        let k = KeyRef(t.ref, t.prop.keys[i].t)
        if adding { if model.keys.contains(k) { model.keys.remove(k) } else { model.keys.insert(k) } } else { model.keys = [k] }
    }

    // MARK: Moving keyframes

    private func move(_ t: Track, _ i: Int, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        if !isPicked(t, i) { pick(t, i, adding: press.flags.contains(.shift)) }
        let list = t.prop.keys.indices.filter { isPicked(t, $0) }, v = t.prop.keys[i].v.point, g = view.gesture("key"), snap = StageSnap(s, moving: [t.rig.id], stops: t.spot ? [] : t.rig.stops(around: t.prop.keys[i].t, but: Set(list)))
        guard let from = t.ground.seen(v) else { return nil }
        return StageDrag(move: { [weak self] to, flags in
            guard let self else { return }
            var d = to - press.at, axes: Set<Int> = [0, 1]
            if flags.contains(.shift) { if abs(d.x) >= abs(d.y) { d.y = 0; axes = [0] } else { d.x = 0; axes = [1] } }
            var f = from + d
            if self.view.snaps(flags) { f = f + snap.pull(point: f, axes: axes) } else { snap.clear() }
            guard var n = t.ground.under(f) else { return }
            if snap.guides.isEmpty || t.spot { n = Vec2((n.x / t.grain).rounded() * t.grain, (n.y / t.grain).rounded() * t.grain) }
            self.change(t.ref, list.count == 1 ? "Move Keyframe" : "Move Keyframes", g) { p in for k in list { p.setValue(k, .point(t.prop.keys[k].v.point + (n - v)), path: t.path) } }
            self.view.guides = snap.guides
            self.view.note = "\(BoxHandles.round(n.x)), \(BoxHandles.round(n.y))\(t.grain < 1 ? " %" : "")"
        })
    }

    private func change(_ r: PropRef, _ name: String, _ gesture: String?, _ f: (inout Prop) -> Void) {
        let id = model.compID
        func apply(_ p: inout Project) { _ = p.edit(id) { c in if let i = c.index(r.clip) { var q = c.clips[i].prop(r); f(&q); c.clips[i].store(r, q) } } }
        if let gesture { model.drag(name, gesture) { apply(&$0) } } else { model.edit(name) { apply(&$0) } }
    }

    // MARK: Curves

    /// Drags a curve handle. The other one turns along, unless Option is held or they weren't in line before.
    private func bend(_ t: Track, _ i: Int, out: Bool, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let k = t.prop.keys[i], v = k.v.point, own = (out ? k.pathOut : k.pathIn) ?? .zero, other = (out ? k.pathIn : k.pathOut) ?? .zero
        let joined = other != .zero && own.length > 0 && abs(own.x * other.y - own.y * other.x) < 0.02 * own.length * other.length && own.x * other.x + own.y * other.y < 0
        guard let start = t.ground.seen(v + own) else { return nil }
        let off = start - press.at, g = view.gesture("bend")
        return StageDrag(move: { [weak self] to, flags in
            guard let self, let q = t.ground.under(to + off) else { return }
            var h = q - v
            if flags.contains(.shift) { h = h.stepped }
            self.change(t.ref, "Curve Path", g) { p in p.bend(i) { k in
                if out { k.pathOut = h } else { k.pathIn = h }
                guard joined, !flags.contains(.option), h.length > 1e-6 else { return }
                let far = h * (-other.length / h.length)
                if out { k.pathIn = far } else { k.pathOut = far }
            } }
        })
    }

    /// Option-drag on a keyframe pulls new handles out of it.
    private func pull(_ t: Track, _ i: Int, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let v = t.prop.keys[i].v.point, g = view.gesture("bend")
        pick(t, i, adding: false)
        return StageDrag(move: { [weak self] to, _ in
            guard let self, let q = t.ground.under(to) else { return }
            self.change(t.ref, "Curve Path", g) { p in p.bend(i) { $0.pathOut = q - v; $0.pathIn = (q - v) * -1 } }
        }, cursor: StageCursor.pen(.bend))
    }

    /// Straight ↔ smooth.
    private func convert(_ t: Track, _ list: [Int], smooth: Bool? = nil) {
        let make = smooth ?? !list.contains { (t.prop.keys[$0].pathIn ?? .zero) != .zero || (t.prop.keys[$0].pathOut ?? .zero) != .zero }
        change(t.ref, make ? "Smooth Path" : "Straight Path", nil) { p in for i in list { p.smooth(i, make) } }
        model.keys = Set(list.map { KeyRef(t.ref, t.prop.keys[$0].t) })
    }

    // MARK: Adding

    /// The frame whose place on the path is closest to the pointer, if the pointer is on the path.
    private func place(_ t: Track, _ p: ViewPoint, _ s: StageScene) -> (index: Int, t: Double, at: ViewPoint)? {
        guard let run = t.runs.filter({ r in zip(r.line, r.line.dropFirst()).contains { p.distance($0, $1) < 4 } }).first else { return nil }
        let i = run.index, a = t.prop.keys[i].t, b = t.prop.keys[i + 1].t, frame = s.comp.frame, start = t.rig.clip.start
        var best: (t: Double, at: ViewPoint, far: Double)?
        var f = Int(((start + a) / frame).rounded(.down)) + 1
        while true {
            let x = Double(f) * frame - start
            guard x < b - frame * 0.5 else { break }
            f += 1
            guard x > a + frame * 0.5, let q = t.ground.seen(t.prop.keyed(at: x, path: t.path).point).map(s.map.view) else { continue }
            if (q - p).length < best?.far ?? .infinity { best = (x, q, (q - p).length) }
        }
        return best.map { (i, $0.t, $0.at) }
    }

    /// Adds a keyframe on the path without changing the path, and selects it.
    private func insert(_ t: Track, _ p: ViewPoint, _ s: StageScene) -> Int? {
        guard let spot = place(t, p, s) else { return nil }
        change(t.ref, "Add Keyframe", view.gesture("insert")) { $0.insert(at: spot.t, in: spot.index) }
        model.keys = [KeyRef(t.ref, spot.t)]
        return spot.index + 1
    }

    /// The keyframe that was just added goes on moving with the pointer, in the same undo step.
    private func moveFresh(_ r: PropRef, _ i: Int, _ press: StagePress) -> StageDrag? {
        let s = view.freshScene, g = model.gesture ?? view.gesture("insert")
        guard let t = tracks(s).first(where: { $0.ref == r }), t.prop.keys.indices.contains(i) else { return nil }
        let id = model.compID
        return StageDrag(move: { [weak self] to, _ in
            guard let self, let q = t.ground.under(to) else { return }
            self.model.edit("Add Keyframe", gesture: g) { p in _ = p.edit(id) { c in
                if let n = c.index(r.clip) { var x = t.prop; x.setValue(i, .point(Vec2(q.x.rounded(), q.y.rounded())), path: true); c.clips[n].store(t.ref, x) }
            } }
            self.view.note = "\(BoxHandles.round(q.x)), \(BoxHandles.round(q.y))"
        })
    }

    // MARK: Menu

    private func menu(_ t: Track, _ i: Int) -> NSMenu {
        if !isPicked(t, i) { pick(t, i, adding: false) }
        let m = model, list = t.prop.keys.indices.filter { isPicked(t, $0) }, menu = NSMenu()
        let curves = NSMenuItem(title: "Curve", action: nil, keyEquivalent: ""), sub = NSMenu()
        for c in Easing.all { sub.addItem(ActionItem(c.name) { m.setCurve(c) }) }
        curves.submenu = sub
        let bent = list.contains { (t.prop.keys[$0].pathIn ?? .zero) != .zero || (t.prop.keys[$0].pathOut ?? .zero) != .zero }
        for x in [ActionItem("Easy Ease") { m.easyEase() }, ActionItem("Ease In") { m.easyEase(out: false) }, ActionItem("Ease Out") { m.easyEase(into: false) }, ActionItem("Linear") { m.setSides(.linear) }, ActionItem("Hold") { m.setSides(.hold) }, curves] as [NSMenuItem] { menu.addItem(x) }
        menu.addItem(.separator())
        if t.path {
            menu.addItem(ActionItem("Smooth Path") { [weak self] in self?.convert(t, list, smooth: true) })
            menu.addItem(ActionItem("Straight Path", if: { bent }) { [weak self] in self?.convert(t, list, smooth: false) })
            if t.ref.id == "position" { menu.addItem(ActionItem("Turn Along Its Path", if: { m.canTurnAlongPath }, on: { m.turnsAlongPath }) { m.turnAlongPath() }) }
            menu.addItem(.separator())
        }
        menu.addItem(ActionItem("Go to Keyframe") { m.player.seek(t.rig.clip.start + t.prop.keys[i].t) })
        menu.addItem(ActionItem(list.count == 1 ? "Delete Keyframe" : "Delete Keyframes") { m.deleteKeys() })
        return menu
    }
}

extension Vec2 {
    /// Turned to the nearest 45°.
    var stepped: Vec2 {
        let a = (atan2(y, x) / (.pi / 4)).rounded() * .pi / 4, l = x * cos(a) + y * sin(a)
        return Vec2(cos(a) * l, sin(a) * l)
    }
}

extension Prop {
    /// Changes the path next to a keyframe. Speeds follow the new lengths, so the eases keep their shape.
    mutating func bend(_ i: Int, _ change: (inout Keyframe) -> Void) {
        guard keys.indices.contains(i) else { return }
        let before = [i - 1, i].map { travel($0, path: true).first ?? 0 }
        change(&keys[i])
        for (n, s) in [i - 1, i].enumerated() where s >= 0 && s + 1 < keys.count {
            let k = before[n] > 1e-9 ? (travel(s, path: true).first ?? 0) / before[n] : 1
            keys[s].outEase = keys[s].outEase.map { Ease(speed: $0.speed * k, influence: $0.influence) }
            keys[s + 1].intoEase = keys[s + 1].intoEase.map { Ease(speed: $0.speed * k, influence: $0.influence) }
        }
    }

    /// Lets the path run smoothly through a keyframe, or straight to its neighbours.
    mutating func smooth(_ i: Int, _ on: Bool) {
        guard on else { bend(i) { $0.pathIn = nil; $0.pathOut = nil }; return }
        let p = keys[i].v.point, a = i > 0 ? keys[i - 1].v.point : nil, b = i + 1 < keys.count ? keys[i + 1].v.point : nil
        let way = (b ?? p) - (a ?? p), l = way.length
        guard l > 1e-9 else { return }
        let u = way * (1 / l)
        bend(i) { k in
            k.pathIn = a.map { u * (-(p - $0).length / 3) }
            k.pathOut = b.map { u * (($0 - p).length / 3) }
        }
    }

    /// Adds a keyframe between `i` and the next one, on the path as it is.
    mutating func insert(at t: Double, in i: Int) {
        let v = keyed(at: t, path: true).point, b = MotionPath(keys[i], keys[i + 1])
        guard !b.isStraight else { setKey(t, .point(v), path: true); return }
        let whole = StageBend(a: b.a, b: b.b, c: b.c, d: b.d), (l, r) = whole.cut(whole.nearest(v))
        setKey(t, .point(l.d), path: true)
        keys[i].pathOut = l.b - l.a
        keys[i + 1].pathIn = l.c - l.d
        keys[i + 1].pathOut = r.b - r.a
        keys[i + 2].pathIn = r.c - r.d
    }
}
