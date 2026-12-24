import AppKit
import EditCore

/// Moves clips in time and across lanes, or copies of them while Option is held.
/// The clips stay in the hand where the pointer is; the project already has them where they would land.
@MainActor
final class MoveHold: Hold {
    private let ids: Set<ID>
    private let lead: ID
    /// What a click without a drag does.
    private let onClick: () -> Void
    private var moving: [Clip] = []
    /// Targets change when main clips are taken out: the others close up.
    private var snappers: [Bool: Snapper] = [:]
    private var copies: [ID: ID] = [:]
    private static let gesture = "move clips"

    init(_ pane: TimelinePane, _ from: Pointer, _ ids: Set<ID>, lead: ID, onClick: @escaping () -> Void) {
        self.ids = ids
        self.lead = lead
        self.onClick = onClick
        super.init(pane, from)
    }

    override var scrolls: Ways { [.across, .down] }
    override var lifts: Bool { true }
    override func click(_ p: Pointer) { onClick() }

    override func begin() {
        super.begin()
        if model.selection != ids || model.edge != nil { model.select(ids, lead: lead) }
        moving = base.clips.filter { ids.contains($0.id) && !$0.locked && !base.lane($0.lane).locked }
        scene.frozen = true
        NSCursor.closedHand.set()
    }

    /// The lane a clip of the hand is over.
    private func lane(_ k: Clip, _ dl: Int) -> Int { Timeline.landing(k, dl, with: moving) }

    private func prepare(leavingMain: Bool) {
        guard snappers[leavingMain] == nil else { return }
        var c = base
        // (A song takes its beats along.)
        if let p = model.project { let own = Timeline.beats(with: ids, comp: c.id, in: p); c.markers.removeAll { own.contains($0.id) } }
        if leavingMain {
            c.clips.removeAll { k in moving.contains { $0.id == k.id } }
            Timeline.pack(&c)
        }
        snappers[leavingMain] = Snapper(Timeline.snapTargets(c, playhead: model.player.time, moving: ids))
    }

    override func move(_ p: Pointer) {
        guard let held = moving.first(where: { $0.id == lead }) ?? moving.first, let first = moving.map(\.start).min() else { return }
        var dt = p.time - from.time, dl = scene.layout.lane(at: p.y) - scene.layout.lane(at: from.y)
        if p.shift {
            // One direction: the one it has gone further in.
            if abs(p.p.x - from.p.x) >= abs(p.p.y - from.p.y) { dl = 0 } else { dt = 0 }
        }
        let copying = p.option, intoMain = base.magnetic && moving.contains { lane($0, dl) == 0 }
        var hit: SnapTarget?
        if sticks(p), !intoMain, dl != 0, abs(dt) <= reach {
            // Straight up or down it keeps its time, whatever else is near.
            dt = 0
            hit = SnapTarget(held.start, .clipEdge, "where it was", clip: held.id)
        } else if sticks(p), !intoMain, dt != 0 {
            // The edges of the clip in the hand, and the ends of all that move: the others would only stick by chance.
            var edges = [held.start + dt, held.end + dt]
            if moving.count > 1 { edges += [first + dt, (moving.map(\.end).max() ?? held.end) + dt] }
            let leaves = base.magnetic && !copying && moving.contains { $0.lane == 0 }
            prepare(leavingMain: leaves)
            if let s = snappers[leaves]?.snap(edges, reach), first + dt + s.shift > -1e-9 { dt += s.shift; hit = s.target }
        }
        dt = max(-first, hit == nil ? base.snapToFrame(first + dt) - first : dt)
        stick(hit)

        copies = [:]
        let list = Set(moving.map(\.id)), comp = base.id
        let went: Void? = model.drag(copying ? (list.count == 1 ? "Copy Clip" : "Copy Clips") : (list.count == 1 ? "Move Clip" : "Move Clips"), MoveHold.gesture) { [moving] q in
            guard copying else { Timeline.move(list, by: dt, lanes: dl, trading: true, comp: comp, in: &q); return }
            // The copies are linked to each other like the originals; the transitions stay at the cuts of those.
            let new = q.renewed(moving, beside: q.comp(comp)?.clips ?? [])
            for (k, n) in zip(moving, new) { copies[k.id] = n.id }
            _ = q.edit(comp) { c in
                Timeline.place(zip(moving, new).map { k, n in
                    var n = n
                    n.start += dt; n.lane = Timeline.landing(k, dl, with: moving)
                    n.transitionIn = nil; n.transitionOut = nil
                    return n
                }, in: &c)
            }
        }
        guard went != nil else { return }
        let now = copying ? Set(moving.compactMap { copies[$0.id] }) : list
        if model.selection != now { model.select(now, lead: copying ? copies[held.id] : held.id) }
        pane.sync()

        // In the hand, and where they would land when that is somewhere else.
        var hand: [ID: LaneScene.Place] = [:], ghosts: [LanesView.Ghost] = []
        for k in moving {
            let id = copying ? copies[k.id] ?? k.id : k.id, l = lane(k, dl), at = k.start + dt
            hand[id] = scene.place(l, at)
            if let there = scene.blocks[id]?.clip, there.lane != l || abs(there.start - at) * state.perSecond > 1.5 { ghosts.append(.init(lane: there.lane, start: there.start, duration: there.duration)) }
        }
        pane.lanes.hold(hand)
        pane.lanes.ghosts = ghosts
        let real = intoMain ? (scene.blocks[copying ? copies[held.id] ?? held.id : held.id]?.clip.start ?? held.start) : held.start + dt
        var parts = [TagLayer.Part(text: base.clock(real)), .init(text: base.change(real - held.start), color: Theme.text2)]
        if copying { parts.insert(.init(text: "Copy", color: Theme.accentBright, small: true), at: 0) }
        tag(parts, p)
    }

    override func cancel() { model.select(ids, lead: lead) }
}

/// Pulling at a locked clip: it stays, and says why.
@MainActor
final class LockedHold: Hold {
    private let clip: Clip
    init(_ pane: TimelinePane, _ from: Pointer, _ k: Clip) { clip = k; super.init(pane, from) }
    override func begin() { super.begin(); _ = model.unlocked([clip]) }
}
