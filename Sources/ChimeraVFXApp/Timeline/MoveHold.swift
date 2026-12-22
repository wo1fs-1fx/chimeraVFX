import AppKit
import VFXCore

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
        moving = base.clips.filter { ids.contains($0.id) && !$0.locked && !base.lane($0.lane).locked }
        scene.frozen = true
        NSCursor.closedHand.set()
    }

    /// The lane a clip of the hand is over.
    private func lane(_ k: Clip, _ dl: Int) -> Int { Timeline.landing(k, dl, with: moving) }

    private func snapper(leavingMain: Bool) -> Snapper {
        if let s = snappers[leavingMain] { return s }
        var c = base
        if leavingMain {
            c.clips.removeAll { k in moving.contains { $0.id == k.id } }
            Timeline.pack(&c)
        }
        let s = Snapper(Timeline.snapTargets(c, playhead: model.player.time, moving: ids))
        snappers[leavingMain] = s
        return s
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
        if sticks(p), !intoMain, dt != 0 {
            // The edges of the clip in the hand first; many more would only stick by chance.
            var edges = [held.start + dt, held.end + dt]
            for k in moving.prefix(24) where k.id != held.id { edges += [k.start + dt, k.end + dt] }
            let leaves = base.magnetic && !copying && moving.contains { $0.lane == 0 }
            if let s = snapper(leavingMain: leaves).snap(edges, reach), first + dt + s.shift > -1e-9 { dt += s.shift; hit = s.target }
        }
        dt = max(-first, hit == nil ? base.snapToFrame(first + dt) - first : dt)
        stick(hit)

        copies = [:]
        let list = Set(moving.map(\.id)), comp = base.id
        let went: Void? = model.drag(copying ? (list.count == 1 ? "Copy Clip" : "Copy Clips") : (list.count == 1 ? "Move Clip" : "Move Clips"), MoveHold.gesture) { [moving] q in
            guard copying else { Timeline.move(list, by: dt, lanes: dl, comp: comp, in: &q); return }
            for k in moving { copies[k.id] = q.copy(k, in: comp) }
            // Movements by chance: another one for each copy, but the same through cuts between them.
            let made = Set(copies.values)
            var seeds = copies
            q.edit(comp) { c in for i in c.clips.indices where made.contains(c.clips[i].id) { c.clips[i].reseed(&seeds) } }
            Timeline.move(made, by: dt, lanes: dl, comp: comp, in: &q)
        }
        guard went != nil else { return }
        let now = copying ? Set(moving.compactMap { copies[$0.id] }) : list
        if model.selection != now { model.select(now, lead: copying ? copies[held.id] : held.id) }
        pane.sync()

        // In the hand, and where they would land when that is somewhere else.
        var hand: [ID: LaneScene.Place] = [:], ghosts: [LanesView.Ghost] = []
        for k in moving {
            let id = copying ? copies[k.id] ?? k.id : k.id, l = lane(k, dl), at = k.start + dt
            hand[id] = LaneScene.Place(start: at, top: scene.layout.top(l))
            if let there = scene.blocks[id]?.clip, there.lane != l || abs(there.start - at) * state.perSecond > 1.5 { ghosts.append(.init(lane: there.lane, start: there.start, duration: there.duration)) }
        }
        scene.held = hand
        pane.lanes.ghosts = ghosts
        pane.lanes.needsDisplay = true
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

extension Project {
    /// A copy of a clip in the same place, with ids of its own for it and everything on it. Returns the new clip's id.
    mutating func copy(_ k: Clip, in comp: ID) -> ID {
        var n = k
        n.id = newID("c")
        n.link = nil
        n.transitionIn = nil
        n.transitionOut = nil
        for i in n.effects.indices { n.effects[i].id = newID("e") }
        for i in n.masks.indices {
            let old = n.masks[i].id, fresh = newID("k")
            n.masks[i].id = fresh
            for j in n.effects.indices where n.effects[j].mask == old { n.effects[j].mask = fresh }
        }
        edit(comp) { $0.clips.append(n) }
        return n.id
    }
}
