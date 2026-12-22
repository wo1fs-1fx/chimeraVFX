import AppKit
import VFXCore
import VFXRender

/// Everything the handles are about at one moment. Made once after each change, then used for drawing and for finding what is
/// under the pointer.
@MainActor
final class StageScene {
    let model: AppModel
    let map: StageMap
    let comp: Comp
    let e: Evaluator
    /// The moment that shows, in the composition.
    let time: Double
    /// The selected clips that show now, and the one the inspector is about.
    let rigs: [Rig]
    let lead: Rig?

    init(_ model: AppModel, _ map: StageMap) {
        self.model = model; self.map = map
        let c = model.comp, e = model.evaluator, t = StageScene.shown(model)
        comp = c; self.e = e; time = t
        rigs = model.clips.filter { $0.contains(t) && !Timeline.isGap($0) }.compactMap { Rig($0, e, time: t) }
        lead = rigs.first { $0.id == model.lead }
    }

    /// The time the picture shows: the playhead, or the frame being skimmed. At the very end it is the last frame.
    static func shown(_ m: AppModel) -> Double {
        let c = m.comp, at = m.player.peeking ?? m.player.calm, end = c.duration
        return end > 0 && abs(at - end) < c.frame * 0.5 ? max(0, end - c.frame) : at
    }

    func isLocked(_ k: Clip) -> Bool { k.locked || comp.lane(k.lane).locked }
    func local(_ k: Clip) -> Double { (time - k.start).clamped(0, max(0, k.duration)) }

    /// Clips that only give another one its shape.
    private(set) lazy var mattes = Set(comp.clips.compactMap { $0.matte?.clip })
    /// Clips whose picture can be seen now: not hidden, not cut out by a solo, not only there to give another clip its shape.
    private(set) lazy var shown: [Clip] = {
        let mattes = mattes, solo = comp.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
        return comp.clips.filter { $0.contains(time) && $0.enabled && $0.kind.isVisual && $0.kind != .adjustment && !comp.lane($0.lane).hidden && !mattes.contains($0.id) && (!solo || $0.solo) }
    }()

    /// The clips under a point, front to back.
    func hits(_ p: Vec2) -> [ID] {
        let seen = Set(shown.map(\.id))
        return Stage.hits(p, e, time: time, slack: 2 / max(map.zoom, 1e-6)).filter { seen.contains($0) }
    }

    /// Whether a point of the view lies on one of the selected clips. (Locked ones and helpers count, other than in `hits`.)
    func onSelected(_ p: ViewPoint) -> Bool { rigs.contains { $0.corners.map { BoxHandles.inside(p, $0.map(map.view)) } ?? false } }

    /// Clips that show now and could be lined up with, without these.
    func neighbors(_ but: Set<ID>) -> [(name: String, box: StageBox)] {
        shown.filter { !but.contains($0.id) }.compactMap { k in Rig(k, e, time: time)?.visible(e, time).map { (k.name, $0) } }
    }

    /// The frame around several clips. What only gives others their shape doesn't count, as long as there is something to see.
    func frame(around list: [Rig]) -> StageBox? {
        let seen = list.filter { !mattes.contains($0.id) }
        return StageBox((seen.isEmpty ? list : seen).compactMap { $0.visible(e, time) })
    }

    /// Selected clips a movement applies to: not locked ones, and not those that follow a selected parent anyway.
    var movable: [Rig] {
        let chosen = Set(rigs.map(\.id))
        return rigs.filter { !$0.fixed && !isLocked($0.clip) && !comp.follows($0.clip, chosen) }
    }
}

/// Where the button went down.
struct StagePress {
    /// In the frame, and in the view.
    let at: Vec2, point: ViewPoint
    let flags: NSEvent.ModifierFlags
    let count: Int
}

/// Something that can be taken hold of.
struct StageGrip {
    /// Which one it is, to notice when the pointer goes on to another.
    let id: String
    var cursor: NSCursor
    /// Starts at once, not after the pointer has moved a little.
    var quick = false
    /// It shows something at the pointer, which has to be drawn again with every movement.
    var follows = false
    var drag: (@MainActor (StagePress) -> StageDrag?)?
    /// The button went up where it went down.
    var click: (@MainActor (StagePress) -> Void)?
    var menu: (@MainActor () -> NSMenu)?
}

/// A movement with the button down. Everything is worked out from where it began, so it can be repeated when a key changes.
struct StageDrag {
    let move: @MainActor (Vec2, NSEvent.ModifierFlags) -> Void
    var end: @MainActor () -> Void = {}
    /// Escape.
    var cancel: @MainActor () -> Void = {}
    var cursor: NSCursor?
}

/// A kind of handles: what they look like, and what is under a point.
@MainActor
protocol StageHandles: AnyObject {
    func draw(_ ink: inout StageInk, _ s: StageScene)
    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip?
    /// A key while the picture has the focus. True when it was used.
    func key(_ e: NSEvent) -> Bool
}
extension StageHandles { func key(_ e: NSEvent) -> Bool { false } }

extension Comp {
    /// Whether a clip follows one of these, or one that does.
    func follows(_ k: Clip, _ others: Set<ID>) -> Bool {
        var up = k.parent, seen: Set<ID> = []
        while let id = up, !seen.contains(id) { if others.contains(id) { return true }; seen.insert(id); up = clip(id)?.parent }
        return false
    }

    /// Gives a property a value the way `AppModel.set` does: in a keyframe when it has some, else for the whole clip. `t` is seconds
    /// into the clip. `was` is what showed before: under an expression, only the difference is stored.
    mutating func put(_ r: PropRef, _ v: Value, was: Value? = nil, at t: Double) {
        guard let i = index(r.clip), let s = clips[i].spec(r) else { return }
        var p = clips[i].prop(r), v = v
        let path = p.followsPath(s)
        if p.expression != nil, let new = v.components, let old = was?.components, let under = p.keyed(at: t, path: path).components, new.count == old.count, new.count == under.count {
            v = v.with(components: new.indices.map { under[$0] + new[$0] - old[$0] })
        }
        v = s.coerce(v) ?? v
        if case .outline(let o) = v { v = .outline(o.mapped({ $0.tidied }, { $0.tidied })) }
        if p.keys.isEmpty { p.value = v } else { p.setKey(t, v, path: path, tolerance: frame * 0.51) }
        clips[i].store(r, p)
    }

    /// Writes what is different between two states of a clip into its properties. `everywhere` moves all keyframes of the position
    /// along: when the anchor moves, the whole animation has to.
    mutating func place(_ a: Rig, _ b: Rig, at time: Double, everywhere: Bool = false) {
        guard let i = index(a.id) else { return }
        let id = a.id, t = (time - a.clip.start).clamped(0, max(0, a.clip.duration))
        if a.scale != b.scale {
            if a.resizes {
                // Shapes really get larger, so their outlines and round corners keep their size.
                let k = Vec2(a.scale.x == 0 ? 1 : b.scale.x / a.scale.x, a.scale.y == 0 ? 1 : b.scale.y / a.scale.y), was = clips[i].prop("shapeSize").keyed(at: t, path: false).point
                put(PropRef(id, "shapeSize"), .point(Vec2((was.x * k.x).tidy, (was.y * k.y).tidy)), at: t)
                if a.anchor != .zero { put(PropRef(id, "anchor"), .point(Vec2(a.anchor.x * k.x, a.anchor.y * k.y)), at: t) }
            } else { put(PropRef(id, "scale"), .point((b.scale * 100).tidied), was: .point(a.scale * 100), at: t) }
        }
        if a.rotation != b.rotation { put(PropRef(id, "rotation"), .number((b.rotation * 1000).rounded() / 1000), was: .number(a.rotation), at: t) }
        if a.anchor != b.anchor { put(PropRef(id, "anchor"), .point(b.anchor.tidied), was: .point(a.anchor), at: t) }
        if a.depth != b.depth { put(PropRef(id, "depth"), .number(b.depth), was: .number(a.depth), at: t) }
        guard a.position != b.position else { return }
        if everywhere, var p = clips[i].props["position"], !p.keys.isEmpty {
            let way = b.position - a.position
            for n in p.keys.indices { p.keys[n].v = .point(p.keys[n].v.point + way) }
            p.value = .point(p.value.point + way)
            clips[i].props["position"] = p
        } else { put(PropRef(id, "position"), .point(b.position.tidied), was: .point(a.position), at: t) }
    }
}

extension AppModel {
    /// Shows clips in another state, as part of a gesture.
    func place(_ list: [(from: Rig, to: Rig)], _ name: String, _ gesture: String, time: Double, everywhere: Bool = false) {
        let id = compID
        drag(name, gesture) { p in _ = p.edit(id) { c in for (a, b) in list { c.place(a, b, at: time, everywhere: everywhere) } } }
    }
    /// The same on top of what the gesture has done already.
    func place(_ list: [(from: Rig, to: Rig)], again name: String, _ gesture: String, time: Double) {
        let id = compID
        edit(name, gesture: gesture) { p in _ = p.edit(id) { c in for (a, b) in list { c.place(a, b, at: time) } } }
    }
}

extension Rig {
    /// The frame around what can be seen of the clip: the words of a text are often much shorter than the box they are set in.
    func visible(_ e: Evaluator, _ time: Double) -> StageBox? {
        guard clip.kind == .text else { return corners.flatMap { StageBox($0) } }
        let v = e.values(clip, at: (time - clip.start).clamped(0, max(0, clip.duration)))
        guard let w = StageBox(TextDrawing.layout(v).filter { $0.rect.width > 0 }.map { StageBox($0.rect) }) else { return corners.flatMap { StageBox($0) } }
        let plane = picture
        return StageBox(w.moved(size * -0.5).corners.compactMap { plane.seen($0) })
    }

    /// Lands on whole pixels where it has moved, also when it began between two.
    func rounded(by grain: Double, from r: Rig) -> Rig {
        // Inside a parent the numbers aren't pixels of the frame.
        guard clip.parent == nil, !isTilted else { return self }
        var n = self
        if position.x != r.position.x { n.position.x = (position.x / grain).rounded() * grain }
        if position.y != r.position.y { n.position.y = (position.y / grain).rounded() * grain }
        return n
    }

    /// Where the clip is at the keyframes next to a time, two on each side.
    func stops(around t: Double, but list: Set<Int> = []) -> [Vec2] {
        guard let keys = clip.props["position"]?.keys, !keys.isEmpty else { return [] }
        let free = keys.indices.filter { !list.contains($0) && abs(keys[$0].t - t) > 1e-3 }, after = free.firstIndex { keys[$0].t > t } ?? free.count
        return free[max(0, after - 2)..<min(free.count, after + 2)].compactMap { ground.seen(keys[$0].v.point) }
    }

    /// Dragging the handles changes the shape's own size instead of its scale, unless the scale is what is animated.
    var resizes: Bool { clip.kind == .shape && !(clip.props["scale"]?.isAnimated ?? false) && !(clip.props["anchor"]?.isAnimated ?? false) }
}
