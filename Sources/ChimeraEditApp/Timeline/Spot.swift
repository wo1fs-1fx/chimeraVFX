import AppKit
import EditCore

/// What is under the pointer on the lanes.
enum Spot: Equatable {
    case none
    case clip(ID)
    case edge(ID, atStart: Bool)
    /// The volume line, a keyframe on it, and the fades in a sound's upper corners.
    case volume(ID), volumeKey(ID, Double), fade(ID, atStart: Bool)
    case transition(TransitionRef), transitionEnd(TransitionRef, atStart: Bool)
    case key(KeyRef)
    /// A keyframe row, away from its keyframes: the lane and which one.
    case row(Int, Int)

    /// The clip it belongs to.
    var clip: ID? {
        switch self {
        case .clip(let i), .edge(let i, _), .volume(let i), .volumeKey(let i, _), .fade(let i, _): return i
        default: return nil
        }
    }
    var key: KeyRef? { if case .key(let k) = self { return k }; return nil }
    var transition: TransitionRef? { switch self { case .transition(let t), .transitionEnd(let t, _): return t; default: return nil } }
}

extension LanesView {
    /// The part of a clip that shows its sound, when that can be worked on: not in the smallest lanes.
    func soundRect(_ b: Block, _ r: CGRect) -> CGRect? { pane.sight.rows == .small ? nil : ClipPainter.sound(b, r, pane.sight.rows) }

    func isLocked(_ k: Clip) -> Bool { model.isLocked(k) }

    func spot(at p: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> Spot {
        let t = pane.sight, y = p.y + CGFloat(t.top), layout = scene.layout
        if let (band, i) = layout.row(at: y) { return row(p, band, i) }
        let time = t.time(Double(p.x)), pt = 1 / t.perSecond
        guard let band = layout.bands.first(where: { y >= $0.y - 1 && y <= $0.y + $0.height + 1 }) else { return .none }
        let near = scene.blocks(band.lane, time - 5 * pt, time + 5 * pt)

        if !flags.contains(.option) {
            for w in scene.transitions where w.end > time - 5 * pt && w.start < time + 5 * pt {
                guard let b = scene.blocks[w.owner], b.clip.lane == band.lane, let r = rect(w), r.insetBy(dx: -2, dy: 0).contains(p) else { continue }
                let ref = TransitionRef(w.owner, atStart: w.atStart), end = min(6, r.width / 4)
                if !isLocked(b.clip) {
                    if p.x < r.minX + end { return .transitionEnd(ref, atStart: true) }
                    if p.x > r.maxX - end { return .transitionEnd(ref, atStart: false) }
                }
                // (That of a locked clip is just a part of it.)
                if r.contains(p) { return isLocked(b.clip) ? .clip(w.owner) : .transition(ref) }
            }
        }
        var best: (Spot, CGFloat)?
        for b in near {
            let r = rect(b), locked = isLocked(b.clip)
            if r.insetBy(dx: 5, dy: 0).contains(p), !locked, let s = soundRect(b, r), r.width > 40 {
                for start in [true, false] { let h = ClipPainter.fadeHandle(b.clip, s, t.perSecond, atStart: start); if hypot(p.x - h.x, p.y - h.y) < 6.5 { return .fade(b.clip.id, atStart: start) } }
            }
            // Inside the edge there is always room to take hold; outside a little too, unless a neighbor is there.
            let inside = min(6, r.width / 4)
            if !locked {
                for (x, start) in [(r.minX, true), (r.maxX, false)] {
                    let d = start ? p.x - x : x - p.x
                    guard d <= inside, d > -5 else { continue }
                    let score = d >= 0 ? d : 6 - d
                    if best.map({ score < $0.1 }) ?? true { best = (.edge(b.clip.id, atStart: start), score) }
                }
            }
        }
        if let best { return best.0 }
        guard let b = near.first(where: { rect($0).insetBy(dx: -0.5, dy: 0).contains(p) }) else { return .none }
        if !isLocked(b.clip), let s = soundRect(b, rect(b)), let v = volumeSpot(b, s, p) { return v }
        return .clip(b.clip.id)
    }

    private func volumeSpot(_ b: Block, _ s: CGRect, _ p: CGPoint) -> Spot? {
        guard s.contains(p), s.width >= ClipPainter.slit else { return nil }
        let q = b.clip.prop("volume"), per = CGFloat(pane.sight.perSecond)
        for k in q.keys {
            let at = CGPoint(x: s.minX + CGFloat(k.t) * per, y: ClipPainter.height(ofVolume: k.v.number, in: s))
            if hypot(at.x - p.x, at.y - p.y) < 6 { return .volumeKey(b.clip.id, k.t) }
        }
        let y = ClipPainter.height(ofVolume: q.keyed(at: Double((p.x - s.minX) / per), path: false).number, in: s)
        return abs(p.y - y) < 4 ? .volume(b.clip.id) : nil
    }

    /// The keyframe under the pointer; where several are close, a selected one or else the nearest.
    private func row(_ p: CGPoint, _ band: LaneLayout.Band, _ i: Int) -> Spot {
        let t = pane.sight, time = t.time(Double(p.x)), reach = 6.5 / t.perSecond
        var best: (KeyRef, Double)?
        for r in band.rows[i].refs {
            guard let k = scene.blocks[r.clip]?.clip, let q = k.stored(r), !isLocked(k) else { continue }
            let on = picked.of(r)
            for x in q.keys {
                let d = abs(k.start + x.t - time)
                guard d < reach else { continue }
                let score = d - (PickedKeys.has(on, x.t) ? reach / 2 : 0)
                if best.map({ score < $0.1 }) ?? true { best = (KeyRef(r, x.t), score) }
            }
        }
        return best.map { .key($0.0) } ?? .row(band.lane, i)
    }
}
