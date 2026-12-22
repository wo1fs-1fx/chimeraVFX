import AppKit
import VFXCore
import VFXRender

/// A clip as the lanes show it. What takes time to work out is kept until the clip changes; moving it changes nothing.
@MainActor
final class Block {
    fileprivate(set) var clip: Clip
    let item: MediaItem?
    /// The composition it plays, for the little picture of what is inside.
    let inner: Comp?
    let tint: Theme.Tint
    /// When any of its properties has a keyframe, in seconds of the clip.
    let keys: [Double]
    let badges: [Badge]
    let hasSound: Bool

    enum Badge: Hashable {
        case symbol(String, String)
        case text(String, String)
        var help: String { switch self { case .symbol(_, let h), .text(_, let h): return h } }
    }

    init(_ k: Clip, _ p: Project) {
        clip = k
        item = p.item(k.media)
        inner = k.kind == .comp ? p.comp(k.comp) : nil
        tint = Theme.tint(k)
        hasSound = k.kind == .audio || (k.kind == .video && item?.hasAudio ?? false) || k.kind == .comp
        var t: [Double] = []
        for q in k.props.values { for x in q.keys { t.append(x.t) } }
        for e in k.effects { for q in e.params.values { for x in q.keys { t.append(x.t) } } }
        for m in k.masks { for q in m.props.values { for x in q.keys { t.append(x.t) } } }
        t.sort()
        var one: [Double] = []
        for x in t where x > (one.last ?? -.infinity) + 1e-4 { one.append(x) }
        keys = one
        badges = Block.badges(k)
    }

    private static func badges(_ k: Clip) -> [Badge] {
        var b: [Badge] = []
        if k.locked { b.append(.symbol("lock.fill", "Locked")) }
        if k.solo { b.append(.symbol("headphones", "Solo: only this plays")) }
        if k.muted && k.kind.hasAudio { b.append(.symbol("speaker.slash.fill", "Muted")) }
        if !(k.props["timeRemap"]?.keys.isEmpty ?? true) { b.append(.symbol("timelapse", "Time remap: its speed is keyframed")) } else if abs(k.speed - 1) > 1e-4, k.kind.hasSourceTime {
            b.append(.text("\(Int((k.speed * 100).rounded())) %", "Plays at \(Calc.text(k.speed * 100)) % speed"))
        }
        if k.reversed { b.append(.symbol("backward.fill", "Plays backwards")) }
        let on = k.effects.filter(\.enabled).count
        if !k.effects.isEmpty { b.append(.text("fx\u{2009}\(k.effects.count)", on == k.effects.count ? "\(on) effect\(on == 1 ? "" : "s")" : "\(k.effects.count) effects, \(on) switched on")) }
        if !k.masks.isEmpty { b.append(.symbol("circle.dashed", "\(k.masks.count) mask\(k.masks.count == 1 ? "" : "s")")) }
        if k.matte != nil { b.append(.symbol("circle.lefthalf.filled", "Shows only where another clip is (matte)")) }
        if k.parent != nil { b.append(.symbol("arrow.turn.left.up", "Follows another clip (parent)")) }
        if k.motionBlur { b.append(.symbol("wind", "Motion blur")) }
        if k.link != nil { b.append(.symbol("link", "Linked: moves together with another clip")) }
        return b
    }

    /// True when only its place on the timeline is another one.
    fileprivate func matches(_ k: Clip, _ p: Project) -> Bool {
        var old = clip
        old.start = k.start
        old.lane = k.lane
        guard old == k, item == (k.media == nil ? nil : p.item(k.media)) else { return false }
        return k.kind != .comp || inner == p.comp(k.comp)
    }

    /// Its animated properties, each with the row it belongs to. Two glows on one clip get a row each.
    private(set) lazy var animated: [(key: String, ref: PropRef)] = clip.animated.map { (Block.rowKey($0, clip), $0) }

    static func rowKey(_ r: PropRef, _ k: Clip) -> String {
        switch r.owner {
        case .clip, .transitionIn, .transitionOut: return r.id
        case .effect(let e):
            guard let i = k.effects.firstIndex(where: { $0.id == e }) else { return "fx \(e) \(r.id)" }
            let type = k.effects[i].type, n = k.effects[..<i].filter { $0.type == type }.count
            return "fx \(type) \(n) \(r.id)"
        case .mask(let m): return "mask \(k.masks.firstIndex { $0.id == m } ?? 0) \(r.id)"
        }
    }

    var symbol: String { Theme.symbol(clip.kind) }
    /// The name, or what it is when it has none.
    var name: String { clip.name.isEmpty ? Theme.word(clip.kind) : clip.name }
}

/// What is on the lanes and where it shows right now. Worked out once for each change; everything that draws or is clicked reads it.
/// When clips or lanes change places, they glide there.
@MainActor
final class LaneScene {
    private(set) var project: Project?
    private(set) var comp = AppModel.nothing
    private(set) var lanes: [Int: [Block]] = [:]
    private(set) var blocks: [ID: Block] = [:]
    private(set) var transitions: [TransitionWindow] = []
    private(set) var beats: [Double] = []

    /// The layout as it shows now, on its way to `goal`.
    private(set) var layout = LaneLayout()
    private(set) var goal = LaneLayout()
    private var origin = LaneLayout()
    private var began = 0.0
    /// While clips are dragged the lanes stay where they are.
    var frozen = false

    struct Place { var start: Double; var top: CGFloat }
    /// Clips that show somewhere else than where they are: in the hand, or waiting for the end of a trim.
    var held: [ID: Place] = [:]
    private struct Glide { let time: Double; let y: CGFloat; let began: Double }
    private var glides: [ID: Glide] = [:]
    static let pace = 0.18

    private static func eased(_ since: Double) -> CGFloat {
        let u = ((CACurrentMediaTime() - since) / pace).clamped(0, 1), v = 1 - u
        return CGFloat(1 - v * v * v)
    }

    // MARK: Where things show

    /// Where a clip is drawn: its start in seconds, and its top.
    func place(_ b: Block) -> Place {
        if let h = held[b.clip.id] { return h }
        let y = layout.top(b.clip.lane)
        guard let g = glides[b.clip.id] else { return Place(start: b.clip.start, top: y) }
        let u = 1 - LaneScene.eased(g.began)
        return Place(start: b.clip.start + g.time * Double(u), top: y + g.y * u)
    }

    /// The clips of a lane that touch a span of time, left to right.
    func blocks(_ lane: Int, _ a: Double, _ b: Double) -> ArraySlice<Block> {
        guard let all = lanes[lane] else { return [] }
        // Clips on a lane don't overlap, so their ends are sorted like their starts.
        var lo = 0, hi = all.count
        while lo < hi { let m = (lo + hi) / 2; if all[m].clip.end <= a { lo = m + 1 } else { hi = m } }
        var n = lo
        while n < all.count, all[n].clip.start < b { n += 1 }
        return all[lo..<n]
    }

    /// Clips that aren't drawn where they are, apart from held ones.
    var gliding: [Block] { glides.keys.compactMap { held[$0] == nil ? blocks[$0] : nil } }
    func isAway(_ b: Block) -> Bool { held[b.clip.id] != nil || glides[b.clip.id] != nil }
    var isMoving: Bool { !glides.isEmpty || layout != goal }

    /// Goes on with what is moving. False when everything has arrived.
    func advance() -> Bool {
        if layout != goal { layout = LaneLayout.between(origin, goal, LaneScene.eased(began)) }
        let now = CACurrentMediaTime()
        if !glides.isEmpty { glides = glides.filter { now - $0.value.began < LaneScene.pace } }
        return isMoving
    }

    /// Lets go of held clips: they glide to where they are.
    func release() {
        let now = CACurrentMediaTime(), from = held
        held = [:]
        for (id, h) in from {
            guard let b = blocks[id] else { continue }
            let dt = h.start - b.clip.start, dy = h.top - layout.top(b.clip.lane)
            glides[id] = abs(dt) < 1e-6 && abs(dy) < 0.5 ? nil : Glide(time: dt, y: dy, began: now)
        }
    }

    /// Seconds of a transition for which its clips have no source left: their last picture stands still there.
    func missing(_ w: TransitionWindow) -> Double {
        guard let p = project, let a = blocks[w.from ?? ""]?.clip, let b = blocks[w.to ?? ""]?.clip else { return 0 }
        return max(0, w.end - a.end - Timeline.handles(a, in: p).after) + max(0, b.start - w.start - Timeline.handles(b, in: p).before)
    }

    // MARK: Taking in changes

    /// With `soft`, clips that changed places glide there. Clips in the hand don't.
    func update(_ m: AppModel, room: CGFloat, soft: Bool) {
        let p = m.project, c = m.comp, soft = soft && project?.id == p?.id && comp.id == c.id
        var fresh: [ID: Block] = [:], rows: [Int: [Block]] = [:], moved: [ID: Glide] = [:]
        fresh.reserveCapacity(c.clips.count)
        let now = CACurrentMediaTime()
        if let p {
            for k in c.clips {
                let old = blocks[k.id], b: Block
                if soft, held[k.id] == nil, let old {
                    if old.clip.start != k.start || old.clip.lane != k.lane {
                        let from = place(old)
                        moved[k.id] = Glide(time: from.start - k.start, y: from.top - layout.top(k.lane), began: now)
                    } else { moved[k.id] = glides[k.id] }
                }
                if let old, old.matches(k, p) {
                    b = old
                    b.clip.start = k.start
                    b.clip.lane = k.lane
                } else { b = Block(k, p) }
                fresh[k.id] = b
                rows[k.lane, default: []].append(b)
            }
        }
        for l in rows.keys { rows[l]?.sort { $0.clip.start < $1.clip.start } }
        project = p
        comp = c
        blocks = fresh
        lanes = rows
        glides = moved
        if !held.isEmpty { held = held.filter { fresh[$0.key] != nil } }
        transitions = Timeline.transitions(c)
        beats = c.markers.filter { $0.kind == .beat }.map(\.t).sorted()
        arrange(m.timeline, room: room, soft: soft)
    }

    /// Works out the lanes and the keyframe rows under them. The main lane keeps its place on the screen when it can.
    func arrange(_ t: TimelineState, room: CGFloat, soft: Bool) {
        guard !frozen else { return }
        var rows: [Int: [LaneLayout.Row]] = [:], hints: Set<Int> = []
        for id in t.opened { if let b = blocks[id] { hints.insert(b.clip.lane) } }
        for l in hints {
            var order: [String] = [], refs: [String: [PropRef]] = [:]
            for b in lanes[l] ?? [] where t.opened.contains(b.clip.id) {
                var list = b.animated
                if let only = t.shown { list = b.clip.specs.filter { only.contains($0.id) }.map { ($0.id, PropRef(b.clip.id, $0.id)) } }
                for (key, r) in list {
                    if refs[key] == nil { order.append(key) }
                    refs[key, default: []].append(r)
                }
            }
            rows[l] = order.map { LaneLayout.Row(key: $0, refs: refs[$0] ?? []) }
        }
        let new = LaneLayout(lanes: Timeline.lanes(comp), rows: rows, hints: hints, size: t.rows, room: room)
        guard new != goal else { return }
        origin = layout
        goal = new
        began = CACurrentMediaTime()
        guard soft, !origin.bands.isEmpty else {
            layout = new
            t.top = Double(CGFloat(t.top).clamped(0, max(0, new.height - room)))
            return
        }
        let before = CGFloat(t.top), after = (before + new.top(0) - origin.top(0)).clamped(0, max(0, new.height - room))
        origin.shift(after - before)
        layout = origin
        t.top = Double(after)
    }
}
