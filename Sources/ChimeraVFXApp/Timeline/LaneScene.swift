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
    let tones: Tones
    let badges: [Badge]
    let hasSound: Bool

    enum Badge: Hashable {
        case symbol(String, String)
        case text(String, String)
        var help: String { switch self { case .symbol(_, let h), .text(_, let h): return h } }
        static let lost = Badge.symbol("exclamationmark.triangle.fill", "Its file can’t be found")
    }

    /// Seconds at its start and end that lie under a transition.
    fileprivate(set) var head = 0.0, tail = 0.0
    /// The clip it is the matte of. Then it isn't shown itself.
    fileprivate(set) var serves: String?

    /// Where it was drawn last, in the view.
    var drawn: CGRect?

    /// A tint, ready to draw with. (Asked for a color, AppKit makes a new one each time, and that takes longer than filling with it.)
    struct Tones {
        let bar, body, ink: CGColor
        /// The outline, as it is and under the pointer; the peaks of a sound, its wave in the smallest lanes, and what is behind it over pictures.
        let line, lit, peaks, quiet, shade: CGColor
        /// For a clip too narrow for a shape: with the light in them that the outline would add.
        let slimBar, slimBody: CGColor

        init(_ t: Theme.Tint) {
            func edge(_ a: CGFloat) -> CGColor { t.edge.withAlphaComponent(a).cgColor }
            func slim(_ c: NSColor) -> CGColor { (c.blended(withFraction: 0.32, of: t.edge) ?? c).cgColor }
            bar = t.bar.cgColor; body = t.body.cgColor; ink = t.ink.cgColor
            line = edge(0.32); lit = edge(0.95); peaks = edge(0.5); quiet = edge(0.35); shade = t.body.withAlphaComponent(0.8).cgColor
            slimBar = slim(t.bar); slimBody = slim(t.body)
        }
    }
    private static var tones: [String: Tones] = [:]
    private static func tones(_ k: Clip, _ t: Theme.Tint) -> Tones {
        let key = k.color.flatMap { Theme.palette[$0] == nil ? nil : $0 } ?? k.kind.rawValue
        if let n = tones[key] { return n }
        let n = Tones(t)
        tones[key] = n
        return n
    }

    init(_ k: Clip, _ p: Project) {
        clip = k
        item = p.item(k.media)
        inner = k.kind == .comp ? p.comp(k.comp) : nil
        tint = Theme.tint(k)
        tones = Block.tones(k, tint)
        hasSound = k.kind == .audio || (k.kind == .video && item?.hasAudio ?? false) || k.kind == .comp
        badges = Block.badges(k)
    }

    private var animations: [Prop] { Array(clip.props.values) + clip.effects.flatMap { Array($0.params.values) } + clip.masks.flatMap { Array($0.props.values) } }
    /// Whether it has keyframes at all: that is quicker to say than when.
    private(set) lazy var hasKeys = animations.contains { !$0.keys.isEmpty }
    /// When any of its properties has a keyframe, in seconds of the clip.
    private(set) lazy var keys: [Double] = {
        let loud = clip.kind == .audio ? clip.props["volume"]?.keys ?? [] : []
        return loud.isEmpty ? plainKeys : Block.once(plainKeys + loud.map(\.t))
    }()
    /// The same without those that show on a sound's volume line.
    private(set) lazy var plainKeys: [Double] = {
        var t: [Double] = []
        for (id, q) in clip.props where clip.kind != .audio || id != "volume" { t += q.keys.map(\.t) }
        for e in clip.effects { for q in e.params.values { t += q.keys.map(\.t) } }
        for m in clip.masks { for q in m.props.values { t += q.keys.map(\.t) } }
        return Block.once(t)
    }()

    /// In order, each time once.
    private static func once(_ t: [Double]) -> [Double] {
        var one: [Double] = []
        for x in t.sorted() where x > (one.last ?? -.infinity) + 1e-4 { one.append(x) }
        return one
    }

    /// How slow and how fast a clip gets whose speed is keyframed: "25–200 %".
    private static func ramp(_ k: Clip) -> Badge {
        let help = "Time remap: its speed is keyframed", q = k.prop("timeRemap"), n = 60, d = k.duration / Double(n)
        guard q.keys.count > 1, q.expression == nil else { return .symbol("timelapse", help) }
        let at: [Double] = (0...n).map { q.keyed(at: Double($0) * d, path: false).number }
        // In steps of 5 %.
        let all: [Int] = (0..<n).map { i in let v = (at[i + 1] - at[i]) / d; return Int((v * 20).rounded()) * 5 }
        guard let lo = all.min(), let hi = all.max() else { return .symbol("timelapse", help) }
        let words = lo == hi ? "\(lo) %" : "\(lo) – \(hi) %"
        return .text(words.replacingOccurrences(of: "-", with: "\u{2212}"), "\(help), from \(lo) to \(hi) %")
    }

    private static func badges(_ k: Clip) -> [Badge] {
        var b: [Badge] = []
        if k.locked { b.append(.symbol("lock.fill", "Locked")) }
        if k.solo { b.append(.symbol("headphones", "Solo: only this plays")) }
        if k.muted && k.kind.hasAudio { b.append(.symbol("speaker.slash.fill", "Muted")) }
        if isHeld(k) { /* Its symbol says so. */ } else if k.hasTimeCurve { b.append(ramp(k)) } else if abs(k.speed - 1) > 1e-4, k.kind.hasSourceTime {
            b.append(.text("\(Int((k.speed * 100).rounded())) %", "Plays at \(Calc.text(k.speed * 100)) % speed"))
        }
        if k.playsBackwards { b.append(.symbol("backward.fill", "Plays backwards")) }
        let on = k.effects.filter(\.enabled).count
        if !k.effects.isEmpty { b.append(.text("fx\u{2009}\(k.effects.count)", on == k.effects.count ? "\(on) effect\(on == 1 ? "" : "s")" : "\(k.effects.count) effects, \(on) switched on")) }
        if !k.masks.isEmpty { b.append(.symbol("circle.dashed", "\(k.masks.count) mask\(k.masks.count == 1 ? "" : "s")")) }
        if k.matte != nil { b.append(.symbol("circle.lefthalf.filled", "Shows only where another clip is (matte)")) }
        if k.parent != nil { b.append(.symbol("arrow.turn.left.up", "Follows another clip (parent)")) }
        if k.motionBlur { b.append(.symbol("wind", "Motion blur")) }
        if k.link != nil { b.append(.symbol("link", "Linked: moves together with another clip")) }
        return b
    }

    private(set) lazy var isGap = Timeline.isGap(clip)
    /// It makes its own picture: a gradient, noise, fire.
    private(set) lazy var makes = clip.kind == .solid && clip.effects.contains { $0.enabled && EffectRegistry.shared[$0.type]?.kind == .generator }
    /// Another number for every other look.
    private(set) lazy var look: Int = { var h = Hasher(); h.combine(clip.effects); h.combine(clip.props["color"]); return h.finalize() }()
    /// That picture is the same all the time.
    private(set) lazy var stands = clip.effects.allSatisfy { e in !(EffectRegistry.shared[e.type]?.animated ?? false) && e.params.values.allSatisfy { !$0.isAnimated } } && !(clip.props["color"]?.isAnimated ?? false)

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

    /// Says what it is, where that can't be seen: a video shows its pictures, a sound its waveform.
    private(set) lazy var symbol: String? = Block.isHeld(clip) ? "snowflake" : clip.kind == .video || clip.kind == .audio ? nil : Theme.symbol(clip.kind)
    /// It shows one picture, held.
    private static func isHeld(_ k: Clip) -> Bool { let q = k.props["timeRemap"]; return q?.keys.isEmpty == false && q?.expression == nil && q?.keys.allSatisfy { $0.v == q?.keys[0].v } ?? false }
    /// The name, or what it is when it has none.
    var name: String { clip.name.isEmpty ? Theme.word(clip.kind) : clip.name }
    private(set) lazy var title = Ink.line(name, ClipPainter.nameFont, tint.ink)

    private var said: (high: CGFloat, line: Ink.Line, up: CGFloat)?
    /// The words of a text in their own font, `high` points large, and how high its capitals are. nil when there are none.
    func words(_ high: CGFloat) -> (line: Ink.Line, up: CGFloat)? {
        if let s = said, s.high == high { return (s.line, s.up) }
        let k = clip
        func text(_ id: String) -> String { k.prop(id).keyed(at: 0, path: false).text }
        func number(_ id: String) -> Double { k.prop(id).keyed(at: 0, path: false).number }
        var s = text("text").replacingOccurrences(of: "\n", with: " ")
        guard !s.isEmpty else { return nil }
        if text("case") == "upper" { s = s.uppercased() } else if text("case") == "lower" { s = s.lowercased() }
        let f = Fonts.font(text("font"), size: Double(high), weight: number("weight"), width: number("width"), italic: k.prop("italic").value.bool) as NSFont
        let l = Ink.line(String(s.prefix(200)), f, tint.ink.withAlphaComponent(0.92))
        said = (high, l, f.capHeight)
        return (l, f.capHeight)
    }

    private var figured: (high: CGFloat, scale: CGFloat, sign: Ink.Symbol?)?
    /// The symbol of a shape in its color.
    func figure(_ high: CGFloat) -> Ink.Symbol? {
        if let f = figured, f.high == high, f.scale == Ink.scale { return f.sign }
        let k = clip, id = k.prop("shape").value.text
        let fill = k.prop("fill").keyed(at: 0, path: false).color, line = k.prop("stroke").keyed(at: 0, path: false).color
        let color = (id == "line" || id == "arrow" || fill.a < 0.05 ? line : fill).ns.withAlphaComponent(1)
        let s = Ink.symbol(ClipPainter.figures[id] ?? "square.fill", high, color)
        figured = (high, Ink.scale, s)
        return s
    }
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
    /// Files that aren't where they were. Clips of them have a sign.
    var gone: Set<ID> = []
    func isLost(_ k: Clip) -> Bool { k.media.map(gone.contains) ?? false }
    /// Nothing lay in the composition the last time, apart from what was held over it.
    private var wasEmpty = false
    struct Beat { let t: Double, strong: Bool }
    /// The beats in three densities, each in order: all of them, where those stand out that begin a bar; only these, where every fourth stands
    /// out; and only every fourth.
    private var beats: [[Beat]] = []
    /// The other markers, in order.
    private(set) var flags: [Marker] = []
    /// The beats between two times, as many of them as lie at least so many points apart at a zoom, and how far apart these are.
    func beats(from t0: Double, to t1: Double, per: Double, apart: Double = 5) -> (list: ArraySlice<Beat>, room: Double) {
        for all in beats where !all.isEmpty {
            let room = all.count < 2 ? Double.infinity : (all[all.count - 1].t - all[0].t) / Double(all.count - 1) * per
            guard room >= apart else { continue }
            var lo = 0, hi = all.count
            while lo < hi { let m = (lo + hi) / 2; if all[m].t < t0 { lo = m + 1 } else { hi = m } }
            return (all[lo...].prefix { $0.t <= t1 }, room)
        }
        return ([], 0)
    }

    /// The layout as it shows now, on its way to `goal`.
    private(set) var layout = LaneLayout()
    private(set) var goal = LaneLayout()
    private var origin = LaneLayout()
    private var began = 0.0
    /// While clips are dragged the lanes stay where they are.
    var frozen = false

    struct Place: Equatable { var start: Double; var top: CGFloat; var height: CGFloat }
    /// Clips that show somewhere else than where they are: in the hand, or waiting for the end of a trim.
    var held: [ID: Place] = [:]
    private struct Glide { let time: Double; let y: CGFloat; let height: CGFloat; let began: Double }
    private var glides: [ID: Glide] = [:]
    /// Seconds on the way to another place: next to none for people who have asked the system for less movement.
    static var pace: Double { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.001 : 0.18 }
    /// The moment that shows: the same for all that moves, from one step to the next.
    private var moment = 0.0

    private func eased(_ since: Double) -> CGFloat {
        let u = ((moment - since) / LaneScene.pace).clamped(0, 1), v = 1 - u
        return CGFloat(1 - v * v * v)
    }

    // MARK: Where things show

    /// Where a clip is drawn: its start in seconds, and its top.
    func place(_ b: Block) -> Place {
        if let h = held[b.clip.id] { return h }
        let p = place(b.clip.lane, b.clip.start)
        guard let g = glides[b.clip.id] else { return p }
        let u = 1 - eased(g.began)
        return Place(start: p.start + g.time * Double(u), top: p.top + g.y * u, height: p.height + g.height * u)
    }
    func place(_ lane: Int, _ start: Double) -> Place { Place(start: start, top: layout.top(lane), height: layout.height(lane)) }
    /// The way from somewhere else to where a clip is.
    private func glide(_ k: Clip, from p: Place) -> Glide? {
        let dt = p.start - k.start, dy = p.top - layout.top(k.lane), dh = p.height - layout.height(k.lane)
        return abs(dt) < 1e-6 && abs(dy) < 0.5 && abs(dh) < 0.5 ? nil : Glide(time: dt, y: dy, height: dh, began: CACurrentMediaTime())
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
    /// A transition stays away while one of its clips is carried around.
    func inHand(_ w: TransitionWindow) -> Bool { !held.isEmpty && [w.from, w.to].contains { $0.map { held[$0] != nil } ?? false } }
    var isMoving: Bool { !glides.isEmpty || layout != goal }

    /// Goes on with what is moving. False when everything has arrived.
    func advance() -> Bool {
        moment = CACurrentMediaTime()
        if layout != goal { layout = LaneLayout.between(origin, goal, eased(began)) }
        if !glides.isEmpty { glides = glides.filter { moment - $0.value.began < LaneScene.pace } }
        return isMoving
    }

    /// Lets go of held clips: they glide to where they are.
    func release() {
        let from = held
        held = [:]
        for (id, p) in from { if let b = blocks[id] { glides[id] = glide(b.clip, from: p) } }
    }

    /// What a transition is called. Between two sounds all are the same.
    func name(_ w: TransitionWindow) -> String {
        let sides = [w.from, w.to].compactMap { $0.flatMap { blocks[$0]?.clip.kind } }
        return sides.contains { $0 != .audio } ? EffectRegistry.shared[w.transition.type]?.name ?? w.transition.type : "Crossfade"
    }

    /// Seconds of a transition for which its clips have no source left: they slow down there.
    func missing(_ w: TransitionWindow) -> Double {
        guard let p = project, let a = blocks[w.from ?? ""]?.clip, let b = blocks[w.to ?? ""]?.clip else { return 0 }
        return max(0, w.end - a.end - Timeline.handles(a, in: p).after) + max(0, b.start - w.start - Timeline.handles(b, in: p).before)
    }

    // MARK: Taking in changes

    /// With `soft`, clips that changed places glide there. Clips in the hand don't. `next` is shown instead of what is there now: how it
    /// would be after a drop, with `media` that the project doesn't have yet. Returns where the view has to be scrolled to.
    func update(_ m: AppModel, _ s: Sight, showing next: Comp? = nil, _ media: [MediaItem] = [], room: CGFloat, soft: Bool) -> Double {
        let was = goal
        if next == nil, let p = m.project, let some = replace(p, m.comp) {
            let top = arrange(s, room: room, soft: soft)
            altered = goal == was ? (some, false) : nil
            return top
        }
        altered = nil
        var p = m.project
        p?.media += media
        let c = next ?? m.comp, same = project?.id == p?.id && comp.id == c.id, soft = soft && same
        // What was just put in, and is selected now, comes into view.
        let new = soft ? c.clips.filter { blocks[$0.id] == nil && m.selection.contains($0.id) } : [], first = new.min { abs($0.lane) < abs($1.lane) }
        let marked = c.markers != comp.markers, mark = soft ? c.markers.first { $0.id == m.marker }.flatMap { k in comp.markers.contains { $0.id == k.id } ? nil : k } : nil
        var fresh: [ID: Block] = [:], rows: [Int: [Block]] = [:], moved: [ID: Glide] = [:]
        // The clips that are new, gone, different or elsewhere, as long as nothing but clips is different: the end is where it was, too.
        var changed: [Block]? = next == nil && same && c.duration == comp.duration && LaneScene.bare(c) == LaneScene.bare(comp) ? [] : nil
        fresh.reserveCapacity(c.clips.count)
        if let p {
            for k in c.clips {
                let old = blocks[k.id], stays = old.map { $0.clip.start == k.start && $0.clip.lane == k.lane } ?? false, b: Block
                if soft, held[k.id] == nil, let old { moved[k.id] = stays ? glides[k.id] : glide(k, from: place(old)) }
                if let old, old.matches(k, p) {
                    b = old
                    b.clip.start = k.start
                    b.clip.lane = k.lane
                    if !stays { changed?.append(b) }
                } else {
                    b = Block(k, p)
                    b.drawn = old?.drawn
                    changed?.append(b)
                }
                fresh[k.id] = b
                rows[k.lane, default: []].append(b)
            }
        }
        for l in rows.keys { rows[l]?.sort { $0.clip.start < $1.clip.start } }
        // (Also those that were on their way and are there at once now.)
        if changed != nil { changed? += blocks.values.filter { fresh[$0.clip.id] == nil } + glides.keys.compactMap { moved[$0] == nil ? fresh[$0] : nil } }
        project = p
        comp = c
        blocks = fresh
        lanes = rows
        glides = moved
        if !held.isEmpty { held = held.filter { fresh[$0.key] != nil } }
        transitions = Timeline.transitions(c)
        let served = Dictionary(c.clips.compactMap { k in k.matte.map { ($0.clip, k.name.isEmpty ? Theme.word(k.kind) : k.name) } }, uniquingKeysWith: { a, _ in a })
        var heads: [ID: Double] = [:], tails: [ID: Double] = [:]
        for w in transitions {
            if let k = fresh[w.to ?? ""]?.clip { heads[k.id] = max(0, w.end - k.start) }
            if let k = fresh[w.from ?? ""]?.clip { tails[k.id] = max(0, k.end - w.start) }
        }
        for b in fresh.values {
            let now = (heads[b.clip.id] ?? 0, tails[b.clip.id] ?? 0, served[b.clip.id])
            guard now != (b.head, b.tail, b.serves) else { continue }
            (b.head, b.tail, b.serves) = now
            changed?.append(b)
        }
        if marked {
            let all = c.markers.sorted { $0.t < $1.t }, some = all.filter { $0.kind == .beat }, bars = Timeline.bars(some), ones = Set(bars)
            let few = bars.enumerated().map { Beat(t: $0.element, strong: $0.offset % 4 == 0) }
            beats = [some.map { Beat(t: $0.t, strong: ones.contains($0.t)) }, few, few.filter(\.strong).map { Beat(t: $0.t, strong: false) }]
            flags = all.filter { $0.kind != .beat }
        }
        // The first ones of all come into view as a whole.
        if next == nil {
            if m.timeline.length != c.duration { m.timeline.length = c.duration }
            if soft, wasEmpty, c.duration > 0, s.x(c.duration) > s.width { m.timeline.fit(0, c.duration) }
            wasEmpty = c.clips.isEmpty
        }
        if let k = first, s.x(k.end) < 0 || s.x(k.start) > s.width { m.timeline.reveal(k.start, margin: 60) }
        if let k = mark, s.x(k.t) < 0 || s.x(k.t) > s.width { m.timeline.reveal(k.t, margin: 60) }
        let top = arrange(s, room: room, soft: soft, fresh: !same, seeing: LaneScene.span(new.map(\.lane)))
        if let changed, goal == was { altered = (changed, true) }
        return top
    }

    /// The clips that the last update changed, also those that are gone; `moved` when they may lie elsewhere now, not just look different.
    /// nil when there was more to it, and everything has to be drawn again.
    private(set) var altered: (clips: [Block], moved: Bool)?

    /// A composition without its clips: lanes, markers, range, length.
    private static func bare(_ c: Comp) -> Comp { var c = c; c.clips = []; return c }

    /// The short way for what changes only something inside of clips, like each step of a drag on the picture or of a slider: all others stay
    /// as they are. nil when anything is in another place.
    private func replace(_ p: Project, _ c: Comp) -> [Block]? {
        guard let old = project, old.id == p.id, comp.id == c.id, held.isEmpty, glides.isEmpty, c.clips.count == comp.clips.count, p.media == old.media,
              p.comps.count == old.comps.count, zip(p.comps, old.comps).allSatisfy({ $0.id == c.id || $0 == $1 }) else { return nil }
        guard LaneScene.bare(comp) == LaneScene.bare(c) else { return nil }
        var new: [(Block, lane: Int, at: Int)] = []
        for i in c.clips.indices where c.clips[i] != comp.clips[i] {
            let k = c.clips[i]
            var still = comp.clips[i]
            still.props = k.props; still.effects = k.effects; still.masks = k.masks
            guard still == k, comp.clips[i].props["timeRemap"] == k.props["timeRemap"], let was = blocks[k.id], let at = lanes[k.lane]?.firstIndex(where: { $0 === was }) else { return nil }
            let b = Block(k, p)
            b.head = was.head; b.tail = was.tail; b.serves = was.serves; b.drawn = was.drawn
            new.append((b, k.lane, at))
        }
        for (b, lane, at) in new { blocks[b.clip.id] = b; lanes[lane]?[at] = b }
        project = p
        comp = c
        return new.map(\.0)
    }

    /// From the lowest to the highest.
    static func span(_ lanes: [Int]) -> ClosedRange<Int>? { lanes.min().flatMap { a in lanes.max().map { a...$0 } } }

    private var room: CGFloat = 0
    /// How the view was scrolled before it got another height, and how after that: as long as nobody scrolls in between, it finds its way back.
    private var former: (room: CGFloat, top: CGFloat, now: CGFloat)?

    /// Works out the lanes and the keyframe rows under them. What someone looks at stays where it is: a lane whose rows open or close,
    /// else the main lane, or whatever is in the middle; and `wanted` lanes come into view. Returns where the view has to be scrolled to for that.
    func arrange(_ t: Sight, room: CGFloat, soft: Bool, fresh: Bool = false, seeing wanted: ClosedRange<Int>? = nil) -> Double {
        guard !frozen else { return t.top }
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
        let all = Timeline.lanes(comp), was = self.room
        func made(_ keep: (Int, CGFloat)?) -> LaneLayout { LaneLayout(lanes: all, rows: rows, hints: hints, size: t.rows, room: room, keep: keep) }
        let before = CGFloat(t.top)
        guard !fresh, was > 0, let main = goal.band(0) else {
            self.room = room
            goal = made(nil)
            layout = goal
            return Double(before.clamped(0, max(0, goal.height - room)))
        }
        let plain = made(nil), turned = plain.bands.first { b in goal.band(b.lane).map { $0.open != b.open } ?? false }
        let there = goal.bands.filter { $0.bottom > before && $0.y < before + was && plain.band($0.lane) != nil }
        let eye: LaneLayout.Band
        if let b = turned.flatMap({ goal.band($0.lane) }) { eye = b }
        // When the view gets another height, what is being worked on stays in it.
        else if room != was, let l = blocks[t.lead ?? ""]?.clip.lane, let b = there.first(where: { $0.lane == l }) { eye = b }
        else { eye = there.first { $0.lane == 0 } ?? there.min { abs($0.y + $0.height / 2 - before - was / 2) < abs($1.y + $1.height / 2 - before - was / 2) } ?? main }
        var y = eye.y - before
        // Lanes grow and shrink around their middle, and keep their share of the view.
        if turned == nil { y = (y + eye.height / 2) * (room == was ? 1 : room / was) - (plain.band(eye.lane)?.height ?? 0) / 2 }
        let new = made((eye.lane, y))
        self.room = room
        guard new != goal || room != was || wanted != nil, let band = new.band(eye.lane) else { return t.top }
        // All of it in view, or at least its top.
        var after = min(max(band.y - y, band.bottom + 6 - room), band.y - 6)
        if let wanted, let top = new.band(wanted.upperBound), let low = new.band(wanted.lowerBound), let near = new.band(0.clamped(wanted.lowerBound, wanted.upperBound)) {
            // All of them when there is room, and in any case the one next to the main lane.
            for (y, bottom) in [(top.y, low.bottom), (near.y, near.bottom)] { after = min(max(after, bottom + 6 - room), y - 6) }
        }
        if room != was {
            if let f = former, f.room == room, abs(f.now - before) < 0.5 { after = f.top; former = nil } else { former = (was, before, after) }
        }
        after = after.clamped(0, max(0, new.height - room))
        former?.now = after
        origin = layout
        goal = new
        began = CACurrentMediaTime()
        if soft { origin.shift(after - before); layout = origin } else { layout = new }
        return Double(after)
    }
}
