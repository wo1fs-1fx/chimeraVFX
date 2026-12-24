import AppKit
import EditAgent
import EditCore
import EditRender
import SwiftUI

/// What is about to be followed in a video: the box around it, and what goes along with it.
struct Following: Equatable {
    let clip: ID
    /// The clips that go along with it from now on.
    var hung: [ID] = []
    /// Or a place in the video's own picture does: the center of an effect or a mask.
    var spot: Spot?
    struct Spot: Equatable { let ref: PropRef, name: String }
    /// It was lost, and this goes on from here: the null, or the keyframes of the spot.
    var null: ID?, goesOn = false
    var box: StageBox
    /// They also get larger and turn with it.
    var grows = false, turns = false
}

/// The box around what is to be followed: dragged inside it moves, at its sides and corners it changes its size, and beside it a new one is drawn.
@MainActor
final class FollowHandles: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        guard let b = model.viewer.following?.box else { return }
        let a = s.comp.size * -0.5, z = s.comp.size * 0.5, c = b.corners.map(s.map.view), m = (c[0] + c[2]) * 0.5
        for (p, q) in [(a, Vec2(z.x, b.low.y)), (Vec2(a.x, b.high.y), z), (Vec2(a.x, b.low.y), Vec2(b.low.x, b.high.y)), (Vec2(b.high.x, b.low.y), Vec2(z.x, b.high.y))] where q.x > p.x && q.y > p.y {
            ink.area(StageBox(p, q).corners.map(s.map.view), StageInk.color(Theme.void, 0.4))
        }
        ink.path(c, closed: true, StageInk.bright, width: 1.5, ends: .square)
        ink.line(m - ViewPoint(6, 0), m + ViewPoint(6, 0), StageInk.white)
        ink.line(m - ViewPoint(0, 6), m + ViewPoint(0, 6), StageInk.white)
        BoxHandles.knobs(&ink, c, sides: true, lit: view.grip?.id, prefix: "follow ")
        // What to do stands on the picture, at the side where the box isn't.
        guard !view.isDragging, let t = view.followHint else { return }
        let under = b.middle.y > 0, y = s.map.view(Vec2(0, under ? a.y : z.y)).y
        ink.raise()
        ink.word(t, .action, at: ViewPoint(s.map.view(.zero).x, under ? max(0, y) + 10 : min(view.bounds.height, y) - 10), hang: (0.5, under ? 0 : 1))
    }

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        guard let b = model.viewer.following?.box else { return nil }
        let c = b.corners.map(s.map.view), m = (c[0] + c[2]) * 0.5
        for i in 0..<4 where (p - c[i]).length < 11 { return StageGrip(id: "follow corner \(i)", cursor: StageCursor.resize((c[i] - m).angle), drag: { [weak self] in self?.resize(b, BoxHandles.corners[i], $0, s) }) }
        for i in 0..<4 where p.distance(c[i], c[(i + 1) % 4]) < 7 { return StageGrip(id: "follow side \(i)", cursor: StageCursor.resize((c[(i + 1) % 4] - c[i]).across.angle), drag: { [weak self] in self?.resize(b, BoxHandles.sides[i], $0, s) }) }
        if BoxHandles.inside(p, c) { return StageGrip(id: "follow", cursor: .openHand, drag: { [weak self] in self?.move(b, $0, s) }, click: { [weak self] in if $0.count == 2 { _ = self?.model.finishTool() } }) }
        return StageGrip(id: "follow new", cursor: .crosshair, drag: { [weak self] q in
            StageDrag(move: { [weak self] to, _ in if let n = StageBox([q.at, to]) { self?.set(n, s) } }, cancel: { [weak self] in self?.set(b, s) })
        }, click: { [weak self] in self?.set(b.moved($0.at - b.middle), s) })
    }

    /// Within the frame, and never too small to be taken hold of.
    private func set(_ b: StageBox, _ s: StageScene) {
        let edge = s.comp.size * 0.5, least = max(12, 16 / max(s.map.zoom, 1e-6)), size = Vec2(b.size.x.clamped(least, edge.x * 2), b.size.y.clamped(least, edge.y * 2)), m = b.middle
        let at = Vec2(m.x.clamped(size.x / 2 - edge.x, edge.x - size.x / 2), m.y.clamped(size.y / 2 - edge.y, edge.y - size.y / 2))
        model.viewer.following?.box = StageBox(at - size * 0.5, at + size * 0.5)
        view.note = "\(BoxHandles.round(size.x.rounded())) × \(BoxHandles.round(size.y.rounded()))"
        view.changed()
    }

    private func move(_ b: StageBox, _ q: StagePress, _ s: StageScene) -> StageDrag? {
        StageDrag(move: { [weak self] to, _ in self?.set(b.moved(to - q.at), s) }, cancel: { [weak self] in self?.set(b, s) }, cursor: .closedHand)
    }

    /// Option changes both sides.
    private func resize(_ b: StageBox, _ sign: Vec2, _ press: StagePress, _ s: StageScene) -> StageDrag? {
        let off = Vec2(sign.x < 0 ? b.low.x : b.high.x, sign.y < 0 ? b.low.y : b.high.y) - press.at, edge = s.comp.size * 0.5
        return StageDrag(move: { [weak self] to, flags in
            let q = Vec2((to.x + off.x).clamped(-edge.x, edge.x), (to.y + off.y).clamped(-edge.y, edge.y)), both = flags.contains(.option), m = b.middle
            var l = b.low, h = b.high
            if sign.x < 0 { l.x = q.x; if both { h.x = 2 * m.x - q.x } }
            if sign.x > 0 { h.x = q.x; if both { l.x = 2 * m.x - q.x } }
            if sign.y < 0 { l.y = q.y; if both { h.y = 2 * m.y - q.y } }
            if sign.y > 0 { h.y = q.y; if both { l.y = 2 * m.y - q.y } }
            if let n = StageBox([l, h]) { self?.set(n, s) }
        }, cancel: { [weak self] in self?.set(b, s) })
    }

    func key(_ e: NSEvent) -> Bool { [36, 76].contains(e.keyCode) && model.finishTool() }
}

extension AppModel {
    /// What Return does with a tool over the picture: the crop stays as it is, and what is in the box is followed.
    func finishTool() -> Bool {
        switch viewer.tool {
        case .crop: viewer.tool = .select
        case .follow: if let f = viewer.following { follow(f) }
        case .select, .rectangle, .ellipse, .pen, .text: return false
        }
        return true
    }
}

/// While the box lies over the picture: what goes along, and the button that starts.
struct FollowChoice: View {
    let model: AppModel
    let words: Bool
    var body: some View {
        if let f = model.viewer.following {
            HStack(spacing: 4) {
                if f.spot == nil {
                    if words { Text("Also").font(Theme.font(11, 480).ui).foregroundStyle(Theme.text2.ui) }
                    Chip("Size", on: f.grows) { model.viewer.following?.grows.toggle() }.help("What sticks to it also gets larger and smaller with it").accessibilityLabel("Follow its size too")
                    Chip("Turn", on: f.turns) { model.viewer.following?.turns.toggle() }.help("What sticks to it also turns with it").accessibilityLabel("Follow how it turns too")
                }
                TextButton("Follow", style: .accent, height: 22) { model.follow(f) }
            }
            .fixedSize().padding(.trailing, 8)
        }
    }
}

/// Following something that moves in a video: a null goes along with it, and other clips follow that.
extension AppModel {
    /// The selected video, else the front one under what is selected or at the playhead.
    private var filmed: Clip? {
        let c = comp, t = StageScene.shown(self), mine = clips
        if let k = mine.first(where: { $0.id == lead && $0.kind == .video }) ?? mine.first(where: { $0.kind == .video }) { return k }
        let all = c.clips.filter { $0.kind == .video && $0.enabled && !c.lane($0.lane).hidden }, near = mine.isEmpty ? all.filter { $0.contains(t) } : all.filter { v in mine.contains { $0.start < v.end && $0.end > v.start } }
        return near.max { ($0.contains(t) ? 1 : 0, $0.lane) < ($1.contains(t) ? 1 : 0, $1.lane) }
    }
    /// A nested clip in its place: the videos are inside.
    private var nested: Clip? { let t = StageScene.shown(self); return (clips.isEmpty ? comp.clips.filter { $0.contains(t) } : clips).first { k in k.kind == .comp && project.map { k.playsVideo(in: $0) } ?? false } }
    var canFollowInVideo: Bool { filmed != nil || nested != nil }

    /// Nobody can put a box around something in a video that doesn't show.
    private func isSeen(_ k: Clip) -> Bool {
        guard !k.enabled || comp.lane(k.lane).hidden else { return true }
        say("“\(k.title)” can't be seen: \(k.enabled ? "its lane is hidden" : "it is switched off").")
        return false
    }

    /// Lays a box over the picture for what is to be followed. What else is selected goes along with it.
    func openFollowing() {
        guard let k = filmed else {
            guard let n = nested, let inside = n.comp else { say("Select a video, or a title that lies over one."); return }
            say("The video is inside “\(n.title)”. It can be followed in there, and what sticks to it has to be in there, too.", [.init(title: "Open It", fits: { [weak self] in self?.comp.clip(n.id) != nil }) { [weak self] in self?.enter(inside) }])
            return
        }
        guard isSeen(k) else { return }
        let rest = clips.filter { $0.id != k.id && $0.kind != .audio && $0.spec("position") != nil }, hung = rest.isEmpty ? [] : unlocked(rest)
        guard rest.isEmpty || !hung.isEmpty else { return }
        // An effect or a mask of the video that is picked is what should go along.
        if rest.isEmpty, let c = center(in: k, picked: true) { openFollowing(c.ref, c.spec); return }
        let from = max(k.start, hung.map(\.start).min() ?? k.start), to = min(k.end, hung.map(\.end).max() ?? k.end), t = StageScene.shown(self)
        guard to - from > comp.frame / 2 || hung.isEmpty else { say("“\(hung[0].title)” and “\(k.title)” are never there at the same time."); return }
        if t < from - 1e-6 || t > to - comp.frame / 2 { player.seek(t < from ? from : to - comp.frame) }
        let m = Rig(k, evaluator, time: StageScene.shown(self))?.corners.flatMap { StageBox($0) }?.middle ?? .zero, half = comp.size.y * 0.09
        viewer.follow(Following(clip: k.id, hung: hung.map(\.id), box: box(m, Vec2(half, half))))
    }
    /// Around a point, and all of it in the frame.
    private func box(_ m: Vec2, _ half: Vec2) -> StageBox {
        let edge = comp.size * 0.5
        return StageBox(-half, half).moved(Vec2(m.x.clamped(half.x - edge.x, edge.x - half.x), m.y.clamped(half.y - edge.y, edge.y - half.y)))
    }

    /// Whether a setting is a place in the picture of a video, which can go along with something in it.
    func canFollow(_ r: PropRef, _ s: ParamSpec) -> Bool {
        guard s.kind == .point, s.unit == .percent, !s.isLinked, !PointRow.sizes.contains(s.id), comp.clip(r.clip)?.kind == .video else { return false }
        switch r.owner {
        case .effect, .mask: return true
        case .clip, .transitionIn, .transitionOut: return false
        }
    }
    /// The center of a mask or an effect of a video that can go along with something: of the one that is picked, or of the first.
    private func center(in k: Clip, picked: Bool) -> (ref: PropRef, spec: ParamSpec)? {
        let t = StageScene.shown(self) - k.start
        func first(_ o: PropRef.Owner, _ all: [ParamSpec]) -> (ref: PropRef, spec: ParamSpec)? {
            // (Only of settings that count now: a censor that finds the person by itself has no center.)
            let l = all.filter { s in canFollow(PropRef(k.id, s.id, o), s) && s.condition.map { $0.holds(value(PropRef(k.id, $0.param, o), at: t)) } ?? true }
            return (l.first { ["center", "position", "source"].contains($0.id) } ?? l.first).map { (PropRef(k.id, $0.id, o), $0) }
        }
        for m in k.masks where !picked || m.id == mask { if let c = first(.mask(m.id), ClipProps.mask) { return c } }
        for e in k.effects where e.enabled && (!picked || e.id == effect) { if let c = first(.effect(e.id), EffectRegistry.shared[e.type]?.params ?? []) { return c } }
        return nil
    }
    /// The same box for the center of an effect or a mask. It begins where that is now.
    func openFollowing(_ r: PropRef, _ s: ParamSpec) {
        guard canFollow(r, s), let k = comp.clip(r.clip), !unlocked([k]).isEmpty, isSeen(k) else { return }
        if !k.contains(StageScene.shown(self)) { player.seek(k.start) }
        let t = StageScene.shown(self), v = value(r, at: t - k.start).point, half = comp.size.y * 0.09
        let m = Rig(k, evaluator, time: t).flatMap { $0.picture.seen($0.point(percent: v)) } ?? .zero, owner = title(of: r.owner, in: k)
        viewer.follow(Following(clip: k.id, spot: .init(ref: r, name: owner), box: box(m, Vec2(half, half))))
    }
    private func title(of o: PropRef.Owner, in k: Clip) -> String {
        switch o {
        case .effect(let id): return k.effect(id).map(k.called) ?? "The effect"
        case .mask(let id): return k.mask(id)?.name ?? "The mask"
        case .clip, .transitionIn, .transitionOut: return k.title
        }
    }

    /// Whether what the box was laid for is on this timeline: the video with the effect or the mask, and the null that goes on.
    func isThere(_ f: Following) -> Bool {
        guard let k = comp.clip(f.clip) else { return false }
        return (f.spot.map { k.spec($0.ref) != nil } ?? true) && (f.null.map { comp.clip($0) != nil } ?? true)
    }

    /// Goes after what is in the box.
    func follow(_ given: Following) {
        let at = StageScene.shown(self), s = comp.size
        guard isThere(given), let k = comp.clip(given.clip) else { viewer.tool = .select; return }
        var f = given
        f.hung.removeAll { comp.clip($0) == nil }
        guard k.contains(at) else { say("“\(k.title)” isn’t there at this moment. Go to one at which it can be seen."); return }
        let sides = [f.box.low.x / s.x, f.box.low.y / s.y, f.box.high.x / s.x, f.box.high.y / s.y].map { JSON.number(($0 + 0.5) * 100) }
        var c: [String: JSON] = ["op": "track", "clip": .string(k.id), "at": .number(at), "box": .array(sides), "scale": .bool(f.grows), "rotation": .bool(f.turns)]
        if !f.hung.isEmpty { c["attach"] = .list(f.hung) }
        if let n = f.null { c["null"] = .string(n) }
        if let r = f.spot?.ref {
            switch r.owner {
            case .effect(let id), .mask(let id): c["effect"] = .string("\(id).\(r.id)")
            case .clip, .transitionIn, .transitionOut: break
            }
            if f.goesOn { c["from"] = .number(at) }
        }
        // (While something else is going on, the box stays for when that is over.)
        if helper.run("Follow Something in the Video", "Following it through “\(k.title)”", .object(c), stops: true, then: { [weak self] in self?.followed($0, f, from: at) }) { viewer.tool = .select }
    }

    /// - Parameter moment: the one at which the box was laid.
    private func followed(_ r: CommandResult, _ f: Following, from moment: Double) {
        guard r.ok else {
            say(r.message, bad: true)
            // The box again where it was, to be put right: unless something else is in hand by now.
            if isThere(f), viewer.tool == .select, viewer.typing == nil, gesture == nil, !player.playing { player.seek(moment); viewer.follow(f) }
            return
        }
        // (Another timeline of the project may be open by now.)
        let id = r.data["null"]?.text, at = project?.comps.first { $0.clip(f.clip) != nil } ?? comp, null = at.clip(id)
        if f.hung.isEmpty, !f.goesOn, let id, at.id == compID { select([id]) }
        var what: String
        if f.hung.count > 1 { what = "\(f.hung.count) clips stick to it now." } else if let k = at.clip(f.hung.first) { what = "“\(k.title)” sticks to it now." } else {
            what = "“\(f.spot?.name ?? null?.title ?? "")” " + (f.goesOn ? "goes on with it." : f.spot != nil ? "goes along with it now." : "goes along with it. What should stick to it: choose that under Follows.")
            // An effect can't be chosen there.
            if f.spot == nil, !f.goesOn, let k = comp.clip(f.clip), let c = center(in: k, picked: false) { what += " For “\(title(of: c.ref.owner, in: k))” right-click its \(c.spec.name)." }
        }
        func time(_ name: String) -> String? { r.data[name]?.double.map { Times.show($0, at.rate) } }
        let ends = ["left": "it leaves the picture", "cut": "another shot begins", "hidden": "it is covered or looks different"][r.data["why"]?.text ?? ""]
        guard let ends, let last = r.data["lost_after"]?.double, let lost = time("lost_after") else {
            say(what + (r.data["why"]?.text == "stopped" ? " It was followed up to where you stopped." : time("lost_before").map { " Before \($0) it isn’t there." } ?? ""))
            return
        }
        let still: @MainActor () -> Bool = { [weak self] in self?.comp.clip(f.clip) != nil && id.map { self?.comp.clip($0) != nil } ?? true }
        say("\(what) At \(lost) it was lost: \(ends).", still() ? [.init(title: "Go On from There", fits: still) { [weak self] in self?.goOn(f, id, after: last, r.data["last_place"]) }] : [])
    }

    /// The box again, right after it was lost and where it was then, to be put right.
    private func goOn(_ f: Following, _ null: ID?, after t: Double, _ place: JSON?) {
        guard let k = comp.clip(f.clip) else { return }
        player.seek(min(k.end - comp.frame, t + comp.frame))
        var n = f
        n.hung = []; n.null = null; n.goesOn = true
        if let x = place?["x"]?.double, let y = place?["y"]?.double { n.box = box(Vec2((x / 100 - 0.5) * comp.size.x, (y / 100 - 0.5) * comp.size.y), f.box.size * 0.5) }
        viewer.follow(n)
    }
}
