import CoreGraphics
import EditCore
import EditRender
import Foundation
import MediaAccessibility
import Metal

/// What effects are shown on: the clip they would go on, as it looks at the playhead, or the built-in scene.
struct Backdrop: @unchecked Sendable {
    /// Goes into the names of the thumbnails, so each picture has its own.
    let key: String
    let picture: CGImage?
    static let scene = Backdrop(key: "scene", picture: nil)
}

/// How a card explains itself while the pointer is over it.
enum CardManner {
    /// It moves by itself.
    case plays
    /// Without it to the left of the pointer, with it to the right.
    case compares
    /// The pointer turns its main setting up and down.
    case sweeps(ParamSpec)
    /// Its still, for as long as the pointer is there.
    case stands

    /// `calm`: the person has asked their Mac to dim flashing lights.
    static func of(_ item: LibraryItem, calm: Bool = MADimFlashingLightsEnabled()) -> CardManner {
        switch item {
        case .transition, .title, .motion, .generator: return .plays
        case .stack(let id): return PresetRegistry.shared.stacks.first { $0.id == id }?.effects.contains { EffectRegistry.shared[$0.type]?.plays ?? false } ?? false ? .plays : .compares
        case .effect(let id, _):
            guard let def = EffectRegistry.shared[id], def.kind != .audio else { return .compares }
            if calm, def.stage == .moments { return .stands }
            if calm, def.stage == .flickering { return .compares }
            if def.plays || def.stage == .shaky { return .plays }
            if def.stage.compares { return .compares }
            // Where the picture itself is moved around, half and half would only look broken.
            if [.distort, .blur, .trippy, .frame].contains(def.category), let main = def.main { return .sweeps(main) }
            return .compares
        case .look, .element, .media: return .compares
        }
    }
}

extension EffectDef {
    /// Its result changes with time.
    var plays: Bool {
        if animated { return true }
        if case .none = memory { return assets.contains { if case .sound = $0 { return true }; return false } }
        return true
    }

    /// Needs a picture that moves to show what it does (trails, echoes). Not what is printed picture by picture: that shows on any.
    var needsMovement: Bool { switch memory { case .none, .held: false; default: true } }

    /// The setting that says most about it: the one named like a main setting, or the first number.
    var main: ParamSpec? {
        let numbers = params.filter { ($0.kind == .number || $0.kind == .angle) && $0.slider != nil && $0.id != "seed" }
        for id in ["amount", "radius", "length", "turn", "angle", "strength", "bend", "size", "zoom", "sides"] { if let p = numbers.first(where: { $0.id == id }) { return p } }
        return numbers.first
    }

    /// The value of its main setting with the pointer at `x`, 0…1 across the picture: from nothing to twice what it starts with.
    func swept(_ p: ParamSpec, _ x: Double, from now: Double) -> Double {
        let s = p.slider ?? 0...100, reach = abs(now) > 1e-6 ? abs(now) * 2 : (s.upperBound - s.lowerBound) * 0.6
        let low = s.lowerBound < 0 ? max(s.lowerBound, -reach) : s.lowerBound
        let span = min(s.upperBound, max(reach, low + 1)) - low, v = low + span * x.clamped(0, 1)
        // Round enough to be read while it moves.
        let steps: Double = p.integer || span > 20 ? 1 : (span > 2 ? 10 : 100)
        return (v * steps).rounded() / steps
    }
}

/// Draws the library's pictures with a render engine of its own, so the viewer never waits for it. Each painter is used on one background queue.
final class CardPainter: @unchecked Sendable {
    /// Pixels of a thumbnail: sharp on the widest cards.
    static let width = 352, height = 198
    /// Where the scene and moving effects are when they stand still.
    private static let moment = 1.0

    /// Hands our own pictures to the engine as if they were files, and real files too.
    private final class Easel: MediaSource {
        nonisolated(unsafe) var pictures: [ID: SourceFrame] = [:]
        let files = MediaPool()
        func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? {
            pictures[item.id] ?? files.frame(item, project: project, at: time, viewer: viewer, longSide: longSide)
        }
    }

    private let easel = Easel()
    private let engine: RenderEngine
    private let scene: EffectPreview
    private lazy var sounds = SoundPicture()
    private var own: (key: String, preview: EffectPreview, texture: MTLTexture?, suits: [Int: Bool], plain: [UInt8]?)?
    /// Settings that show what an effect does, by its version.
    private var told: [Int: [String: Value]] = [:]
    /// The little project behind the title or motion that is playing.
    private var staged: (key: String, project: Project, view: CGRect)?

    /// Finds who is in the person's own pictures. (Not the viewer's: that one would have to wait for it.)
    private static let subjects = SubjectFinder()

    init() {
        engine = RenderEngine(media: easel, subjects: CardPainter.subjects)
        engine.patience = 0
        scene = EffectPreview(engine: engine)
        scene.draft = true
    }

    private func preview(_ b: Backdrop) -> EffectPreview {
        guard let p = b.picture else { return scene }
        if let o = own, o.key == b.key { return o.preview }
        let made = EffectPreview(engine: engine, picture: p)
        made.draft = true
        own = (b.key, made, nil, [:], nil)
        return made
    }

    /// Where an effect shows what it does: on the person's own picture, or on the scene when theirs has nobody to cut out, no edge to go
    /// around, or nothing the effect would change.
    private func preview(_ b: Backdrop, for def: EffectDef) -> EffectPreview {
        let mine = preview(b)
        guard mine !== scene else { return scene }
        if let known = own?.suits[def.version] { return known ? mine : scene }
        var good = mine.suits(def)
        if good, def.stage != .title, def.stage != .moments, !def.needsMovement {
            // As large as a thumbnail: what works on fine detail does nothing to a smaller one.
            let whole = def.stage == .picture, values = def.showcase.isEmpty ? telling(def) : def.showcase
            var plain = whole ? own?.plain : nil
            if plain == nil {
                mine.stage = def.stage
                plain = pixels(nil, [:], on: mine, at: def.poster, fine: true)
                mine.stage = nil
                if whole { own?.plain = plain }
            }
            if let plain, let shown = pixels(def, values, on: mine, at: def.poster, fine: true) { good = CardPainter.difference(plain, shown) >= 1 }
        }
        own?.suits[def.version] = good
        return good ? mine : scene
    }

    // MARK: Stills

    /// An item as a picture, at the moment that says most about it.
    func still(_ item: LibraryItem, on b: Backdrop) throws -> CGImage {
        switch item {
        case .effect, .generator, .transition, .look:
            let (def, values) = try settings(item)
            if def.kind == .audio { return try sounds.draw(def, values, width: CardPainter.width, height: CardPainter.height) }
            if def.onlyHolds { return try controls() }
            return try preview(b, for: def).poster(def, values: values, width: CardPainter.width, height: CardPainter.height)
        case .stack(let id): return try stack(id, on: b, at: CardPainter.moment)
        case .title(let id):
            guard let t = PresetRegistry.shared.titles.first(where: { $0.id == id }) else { throw CommandError("There is no title “\(id)”.") }
            let s = try stage(t)
            return try draw(s.project, at: t.duration * 0.5, view: s.view)
        case .motion(let id):
            guard let m = PresetRegistry.shared.motions.first(where: { $0.id == id }) else { throw CommandError("There is no motion “\(id)”.") }
            return try trace(m, on: b)
        case .element, .media: throw CommandError("This has no picture to draw.")
        }
    }

    /// The picture without anything on it.
    func plain(_ b: Backdrop) throws -> CGImage {
        guard let i = RenderEngine.image(try texture(b, at: CardPainter.moment, scale: 1)) else { throw CommandError("The picture could not be read back.") }
        return i
    }

    /// The picture an item changes, for comparing.
    func without(_ item: LibraryItem, on b: Backdrop) throws -> CGImage {
        guard let def = try? settings(item).0, def.kind != .transition, def.kind != .generator else { return try plain(b) }
        if def.kind == .audio { return try sounds.draw(def, [:], without: true, width: CardPainter.width, height: CardPainter.height) }
        if def.onlyHolds { return try controls() }
        // The same way through the engine with nothing of the effect: cut out where the effect works on cutouts.
        return try preview(b, for: def).image(def, values: ["mix": .number(0)], width: CardPainter.width, height: CardPainter.height, at: def.poster)
    }

    private func controls() throws -> CGImage {
        guard let i = ControlsPicture.draw(width: CardPainter.width, height: CardPainter.height) else { throw CommandError("The picture could not be made.") }
        return i
    }

    // MARK: Moving

    /// How an item looks `t` seconds after the pointer came to it. `over` replaces settings.
    func frame(_ item: LibraryItem, on b: Backdrop, at t: Double, over: [String: Value] = [:]) throws -> CGImage {
        switch item {
        case .effect, .generator, .transition, .look:
            let (def, values) = try settings(item)
            if def.kind == .audio { return try sounds.draw(def, values, width: CardPainter.width, height: CardPainter.height) }
            if def.onlyHolds { return try controls() }
            var progress: Double?
            if def.kind == .transition {
                // One picture, the change as fast as it usually is, the other picture, and again.
                let run = def.length, rest = 0.45, u = t.truncatingRemainder(dividingBy: run + rest * 2), x = ((u - rest * 0.6) / run).clamped(0, 1)
                progress = Easing.named(def.curve)?(x) ?? x
            }
            // Light that jumps is only seen next to light that doesn't.
            if def.stage == .flickering { return try scene.halves(def, values: values, width: CardPainter.width, height: CardPainter.height, at: def.poster + t) }
            // So is a camera that trembles.
            if def.stage == .shaky { return try preview(b, for: def).halves(def, values: values, width: CardPainter.width, height: CardPainter.height, at: def.poster + t) }
            return try preview(b, for: def).image(def, values: values.merging(over) { $1 }, width: CardPainter.width, height: CardPainter.height, at: def.poster + t, progress: progress)
        case .stack(let id): return try stack(id, on: b, at: CardPainter.moment + t)
        case .title(let id):
            guard let t2 = PresetRegistry.shared.titles.first(where: { $0.id == id }) else { throw CommandError("There is no title “\(id)”.") }
            let s = try stage(t2)
            return try draw(s.project, at: t.truncatingRemainder(dividingBy: t2.duration + 0.4), view: s.view)
        case .motion(let id):
            guard let m = PresetRegistry.shared.motions.first(where: { $0.id == id }) else { throw CommandError("There is no motion “\(id)”.") }
            let p = try project(m, on: b), long = p.mainComp.clip("sample")?.duration ?? 1
            return try draw(p, at: (t * (m.group == .camera ? 1.6 : 1)).truncatingRemainder(dividingBy: long + 0.5))
        case .element, .media: throw CommandError("This doesn’t move.")
        }
    }

    // MARK: Effects

    /// The definition behind an item, and the settings to show it with.
    func settings(_ item: LibraryItem) throws -> (EffectDef, [String: Value]) {
        if case .look(let id) = item {
            guard let look = LookStore.shared.find(id), let def = EffectRegistry.shared[ChimeraFX.effect] else { throw CommandError("There is no look “\(id)”.") }
            return (def, ["look": .text(look.json)])
        }
        guard let def = item.def else { throw CommandError("There is no effect “\(item.name)”.") }
        if let p = item.preset, let preset = def.presets.first(where: { $0.id == p || $0.name == p }) { return (def, preset.values) }
        if def.kind == .audio { return (def, sounds.settings(def)) }
        return (def, def.showcase.isEmpty ? telling(def) : def.showcase)
    }

    /// Many effects start out changing nothing (levels, curves). The first preset that changes something stands for those.
    private func telling(_ def: EffectDef) -> [String: Value] {
        if let t = told[def.version] { return t }
        var out: [String: Value] = [:]
        if def.kind == .filter, !def.needsMovement, !def.presets.isEmpty,
           let plain = pixels(nil, [:], on: scene, at: def.poster), let start = pixels(def, [:], on: scene, at: def.poster), CardPainter.difference(plain, start) < 2 {
            out = def.presets.first { p in pixels(def, p.values, on: scene, at: def.poster).map { CardPainter.difference(plain, $0) >= 2 } ?? false }?.values ?? [:]
        }
        told[def.version] = out
        return out
    }

    /// The pixels of a tiny picture, to measure them (of one as large as a thumbnail when it's about `fine` detail).
    private func pixels(_ def: EffectDef?, _ values: [String: Value], on p: EffectPreview, at time: Double, fine: Bool = false) -> [UInt8]? {
        let w = fine ? CardPainter.width : 64, h = fine ? CardPainter.height : 36, t = CardPainter.target(w, h)
        guard (try? p.draw(def, values: values, into: t, at: time)) != nil else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return bytes
    }

    /// How far two pictures are apart on average, 0…255.
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        var sum = 0
        for i in a.indices { sum += abs(Int(a[i]) - Int(b[i])) }
        return Double(sum) / Double(a.count)
    }

    /// Black, or one color all over: nothing to see. (Four bytes for each pixel, the last one is alpha.)
    static func plain(_ t: [UInt8]) -> Bool {
        guard t.count > 3 else { return true }
        var lo = [255, 255, 255], hi = [0, 0, 0]
        for i in stride(from: 0, to: t.count - 3, by: 4) { for k in 0..<3 { let v = Int(t[i + k]); lo[k] = min(lo[k], v); hi[k] = max(hi[k], v) } }
        return (0..<3).allSatisfy { hi[$0] - lo[$0] < 28 }
    }

    // MARK: Little projects

    private static func target(_ w: Int, _ h: Int) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        return GPU.shared.device.makeTexture(descriptor: d)!
    }

    /// The backdrop as a texture, `scale` times as large as a thumbnail.
    private func texture(_ b: Backdrop, at t: Double, scale: Int) throws -> MTLTexture {
        if scale > 1, b.picture != nil, let o = own, o.key == b.key, let kept = o.texture { return kept }
        let out = CardPainter.target(CardPainter.width * scale, CardPainter.height * scale), p = preview(b)
        try p.draw(nil, into: out, at: t)
        if scale > 1, own?.key == b.key { own?.texture = out }
        return out
    }

    /// Makes the backdrop available as the media item "sample".
    private func pose(_ b: Backdrop, at t: Double) throws -> MediaItem {
        let step = b.picture == nil ? Int((t * 24).rounded()) : 0
        var h = Hasher()
        h.combine(b.key); h.combine(step)
        let texture = try texture(b, at: Double(step) / 24, scale: 2)
        easel.pictures["sample"] = SourceFrame(planes: .rgba(texture), width: texture.width, height: texture.height, identity: h.finalize())
        return MediaItem(id: "sample", name: "Sample", kind: .image, path: "", width: 1920, height: 1080)
    }

    /// A frame of a little project, or only the part of it inside `view` (0…1 from the upper left corner).
    private func draw(_ p: Project, at t: Double, transparent: Bool = false, view: CGRect = CardPainter.whole) throws -> CGImage {
        let zoom = 1 / Double(view.width), w = Double(CardPainter.width) * zoom, h = Double(CardPainter.height) * zoom
        let i = try engine.image(p, at: t, scale: w / Double(p.mainComp.width), transparent: transparent).image
        guard zoom > 1 else { return i }
        let g = try CardPainter.canvas()
        g.interpolationQuality = .high
        g.draw(i, in: CGRect(x: -view.minX * w, y: -(1 - view.maxY) * h, width: w, height: h))
        return try CardPainter.finished(g)
    }
    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    private func stack(_ id: String, on b: Backdrop, at t: Double) throws -> CGImage {
        guard let s = PresetRegistry.shared.stacks.first(where: { $0.id == id }) else { throw CommandError("There is no stack “\(id)”.") }
        var p = Project(id: "stack", name: "Stack"), c = p.mainComp, k = Clip(id: "sample", kind: .image, duration: 600)
        p.media = [try pose(b, at: t)]
        k.media = "sample"
        k.effects = s.effects.enumerated().map { Effect(id: "e\($0)", type: $1.type, params: $1.params.mapValues { Prop($0) }) }
        c.clips = [k]
        p.mainComp = c
        return try draw(p, at: t)
    }

    /// Titles and motions stand on something dark and quiet.
    private static let ground = RGBA(hex: 0x3A3549)

    private func stage(_ t: TitlePreset) throws -> (project: Project, view: CGRect) {
        if let s = staged, s.key == "title:" + t.id { return (s.project, s.view) }
        var p = Project(id: "title", name: "Title"), c = p.mainComp
        c.background = CardPainter.ground
        c.clips = t.build(t.fields.map(\.example), .init(comp: c, start: 0, duration: t.duration))
        p.mainComp = c
        let v = try view(p, at: t.duration * 0.5)
        staged = ("title:" + t.id, p, v)
        return (p, v)
    }

    /// The part of the frame a title is in, with some air around it: a name in the corner of the whole frame would be too small to read.
    private func view(_ p: Project, at t: Double) throws -> CGRect {
        let w = 128, h = 72, i = try engine.image(p, at: t, scale: Double(w) / Double(p.mainComp.width), transparent: true).image, seen = CardPainter.sample(i, w, h)
        var box = CGRect.null
        for n in 0..<(seen.count / 4) where seen[n * 4 + 3] > 24 { box = box.union(CGRect(x: n % w, y: n / w, width: 1, height: 1)) }
        guard !box.isNull else { return CardPainter.whole }
        let wide = Double(box.width) / Double(w), tall = Double(box.height) / Double(h), size = max(wide, tall, 0.28) * 1.3
        guard size < 0.9 else { return CardPainter.whole }
        let x = Double(box.midX) / Double(w) - size / 2, y = Double(box.midY) / Double(h) - size / 2
        return CGRect(x: x.clamped(0, 1 - size), y: y.clamped(0, 1 - size), width: size, height: size)
    }

    private func project(_ m: MotionPreset, on b: Backdrop, amount: Double = 1) throws -> Project {
        let key = "motion:\(m.id):\(b.key):\(amount)"
        if let s = staged, s.key == key { return s.project }
        var p = Project(id: "motion", name: "Motion"), c = p.mainComp, k: Clip
        c.background = CardPainter.ground
        if m.kinds.contains(.image) {
            p.media = [try pose(b, at: CardPainter.moment)]
            k = Clip(id: "sample", kind: .image)
            k.media = "sample"
            // A card in the frame; camera moves work on the whole frame.
            if m.group != .camera { k.props = ["scale": Prop(.point(Vec2(56, 56))), "cropRound": Prop(.number(10))] }
        } else if m.kinds.contains(.text) {
            k = Clip(id: "sample", kind: .text)
            k.props = ["text": Prop(.text("Make It\nMove")), "size": Prop(.number(300)), "weight": Prop(.number(800)), "leading": Prop(.number(90))]
        } else {
            k = Clip(id: "sample", kind: .shape)
            k.props = ["shape": Prop(.text("star")), "shapeSize": Prop(.point(Vec2(620, 620))), "stroke": Prop(.color(RGBA(hex: 0xC9A8FF))), "strokeWidth": Prop(.number(34)), "fill": Prop(.color(.clear))]
        }
        k.duration = m.duration
        switch m.group {
        case .enter: k.duration += 0.9
        case .leave: k.duration += 0.5
        case .emphasis: k.duration += 0.6
        case .camera: k.duration = max(4, m.duration)
        case .loop: k.duration = max(3, m.duration * 2)
        }
        c.clips = [k]
        p.mainComp = c
        let e = Evaluator(project: p, comp: c), size = Stage.size(k, e, at: 0) ?? c.size
        m.apply(&c.clips[0], .init(comp: c, size: size, duration: m.duration, amount: amount, at: m.group == .emphasis ? 0.3 : 0))
        p.mainComp = c
        staged = (key, p, CardPainter.whole)
        return p
    }

    // MARK: Motion as a still

    /// A movement in one picture: where the card was before, fainter the longer ago, with its outlines over it. Camera moves show how the view travels.
    private func trace(_ m: MotionPreset, on b: Backdrop) throws -> CGImage {
        var p = try project(m, on: b)
        guard var k = p.mainComp.clip("sample") else { throw CommandError("Nothing to move.") }
        let d = m.duration, last = k.duration - 0.02
        let begin = m.group == .leave ? last - d : (m.group == .emphasis ? 0.3 : 0), length = m.group == .loop || m.group == .camera ? k.duration : d
        // What only moves a little would look like nothing in a picture that stands still: here it moves more.
        let little = travelled(p, k, from: begin, to: begin + length), enough = 0.05
        if little > 0.002, little < enough {
            p = try project(m, on: b, amount: min(5, enough / little))
            k = p.mainComp.clip("sample") ?? k
        }
        if m.group == .camera { return try travel(p, k) }
        // Letters that arrive one after the other, and lines that draw themselves, show it halfway.
        if !m.kinds.contains(.image) { return try draw(p, at: middle(p, from: begin, to: begin + length)) }
        // Where the card hardly moves (fades, blurs), time runs across it: the start at its left edge, the end at its right. (Of a turn in space strips tell nothing.)
        let turns = ["rotationX", "rotationY"].contains { k.props[$0]?.isAnimated ?? false }
        if !turns, travelled(p, k, from: begin, to: begin + length) < 0.09 { return try sweep(p, k, from: begin, to: begin + length, rest: m.group == .leave ? 0 : last) }
        let steps: [(t: Double, alpha: Double)]
        switch m.group {
        case .leave: steps = [(last, 0.1), (last - d * 0.2, 0.16), (last - d * 0.4, 0.26), (last - d * 0.6, 0.42), (0, 1)]
        case .emphasis: steps = [(0.3 + d * 0.15, 0.2), (0.3 + d * 0.35, 0.3), (0.3 + d * 0.6, 0.4), (0, 1)]
        case .loop: steps = [(k.duration * 0.62, 0.18), (k.duration * 0.44, 0.24), (k.duration * 0.26, 0.34), (k.duration * 0.1, 1)]
        default: steps = [(0.001, 0.1), (d * 0.1, 0.16), (d * 0.2, 0.26), (d * 0.32, 0.42), (last, 1)]
        }
        let g = try CardPainter.canvas(), frame = CGRect(x: 0, y: 0, width: CardPainter.width, height: CardPainter.height), e = Evaluator(project: p, comp: p.mainComp)
        for s in steps {
            g.setAlpha(s.alpha)
            g.draw(try draw(p, at: s.t, transparent: true), in: frame)
        }
        g.setAlpha(1)
        for s in steps.dropLast() { outline(Stage.placement(k, e, time: s.t)?.corners ?? [], in: g, alpha: 0.12 + s.alpha * 1.4, width: 1.5) }
        return try CardPainter.finished(g)
    }

    /// Lines around a clip. Corners at the very edge of the picture stay visible.
    private func outline(_ corners: [Vec2], in g: CGContext, alpha: Double, width: Double, inset: Double = -40) {
        guard corners.count > 2 else { return }
        let s = Double(CardPainter.width) / 1920, w = Double(CardPainter.width), h = Double(CardPainter.height)
        let points = corners.map { c -> CGPoint in
            let x: Double = w / 2 + c.x * s, y: Double = h / 2 - c.y * s
            return CGPoint(x: x.clamped(inset, w - inset), y: y.clamped(inset, h - inset))
        }
        g.addLines(between: points)
        g.closePath()
        g.setLineJoin(.round)
        g.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha))
        g.setLineWidth(width)
        g.strokePath()
    }

    /// The moment in the middle of a change: as far from how it starts as from how it ends.
    private func middle(_ p: Project, from a: Double, to b: Double) -> Double {
        let times = (0...12).map { a + (b - a) * Double($0) / 12 }
        let looks = times.map { t in (try? engine.image(p, at: t, scale: 48 / Double(p.mainComp.width)).image).map { CardPainter.sample($0) } ?? [] }
        guard let first = looks.first, let last = looks.last else { return (a + b) / 2 }
        let apart = looks.map { min(CardPainter.difference($0, first), CardPainter.difference($0, last)) }
        return apart.indices.max { apart[$0] < apart[$1] }.map { times[$0] } ?? (a + b) / 2
    }

    /// How far the corners of a clip get from where they are at the end, in parts of the frame's width.
    private func travelled(_ p: Project, _ k: Clip, from a: Double, to b: Double) -> Double {
        let e = Evaluator(project: p, comp: p.mainComp)
        guard let home = Stage.placement(k, e, time: b)?.corners else { return 0 }
        var far = 0.0
        for i in 0..<8 {
            guard let c = Stage.placement(k, e, time: a + (b - a) * Double(i) / 8)?.corners else { continue }
            for (x, y) in zip(c, home) { far = max(far, hypot(x.x - y.x, x.y - y.y)) }
        }
        return far / Double(p.mainComp.width)
    }

    private func sweep(_ p: Project, _ k: Clip, from a: Double, to b: Double, rest: Double) throws -> CGImage {
        let g = try CardPainter.canvas(), frame = CGRect(x: 0, y: 0, width: CardPainter.width, height: CardPainter.height), e = Evaluator(project: p, comp: p.mainComp)
        let half = Double(CardPainter.width) / 2, s = Double(CardPainter.width) / Double(p.mainComp.width), n = 12
        let xs: [Double] = (Stage.placement(k, e, time: rest)?.corners ?? []).map { half + $0.x * s }
        let left = (xs.min() ?? 0).clamped(0, frame.width), right = (xs.max() ?? 0).clamped(left + 1, frame.width)
        for i in 0..<n {
            let step: Double = (right - left) / Double(n), from: Double = left + step * Double(i)
            let x0: Double = i == 0 ? 0 : from.rounded(), x1: Double = i == n - 1 ? frame.width : (from + step).rounded()
            let t: Double = a + (b - a) * (Double(i) + 0.5) / Double(n)
            g.saveGState()
            g.clip(to: CGRect(x: x0, y: 0, width: x1 - x0, height: frame.height))
            g.draw(try draw(p, at: t, transparent: true), in: frame)
            g.restoreGState()
        }
        return try CardPainter.finished(g)
    }

    /// The picture as the camera sees it when it sees the most, with frames for the way it takes: the last one is the brightest.
    private func travel(_ p: Project, _ k: Clip) throws -> CGImage {
        let g = try CardPainter.canvas(), e = Evaluator(project: p, comp: p.mainComp), frame = CGRect(x: 0, y: 0, width: CardPainter.width, height: CardPainter.height)
        let times = [0.0, 0.33, 0.66, 0.99].map { $0 * k.duration }, edges = [Vec2(-960, -540), Vec2(960, -540), Vec2(960, 540), Vec2(-960, 540)]
        func spot(_ t: Double) -> Placement3D? { Stage.placement(k, e, time: t) }
        // Shown from the moment that sees the most, so every other view fits inside.
        func reach(_ t: Double) -> Double {
            guard let q = spot(t), let a = q.unproject(edges[0]), let z = q.unproject(edges[2]) else { return 0 }
            return abs((z.x - a.x) * (z.y - a.y))
        }
        let widest = times.max { reach($0) < reach($1) } ?? 0
        g.draw(try draw(p, at: widest), in: frame)
        guard let home = spot(widest) else { return try CardPainter.finished(g) }
        for (i, t) in times.enumerated() {
            guard let q = spot(t) else { continue }
            let seen = edges.compactMap { q.unproject($0).flatMap { home.project($0) } }
            if seen.count == 4 { outline(seen, in: g, alpha: 0.25 + 0.25 * Double(i), width: i == times.count - 1 ? 3.5 : 2, inset: 3) }
        }
        return try CardPainter.finished(g)
    }

    private static func canvas() throws -> CGContext {
        guard let g = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { throw CommandError("No room for a picture.") }
        g.setFillColor(CGColor(colorSpace: RenderEngine.colorSpace, components: [ground.r, ground.g, ground.b, 1]) ?? CGColor(gray: 0, alpha: 1))
        g.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return g
    }
    private static func finished(_ g: CGContext) throws -> CGImage {
        guard let i = g.makeImage() else { throw CommandError("No room for a picture.") }
        return i
    }

    /// A few pixels of a picture, for comparing.
    static func sample(_ i: CGImage, _ w: Int = 32, _ h: Int = 18) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h * 4)
        guard let c = CGContext(data: &out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        c.interpolationQuality = .medium
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return out
    }

    // MARK: The clip's own picture

    /// The clip a `OwnShot` was made of, as large as thumbnails need it.
    func picture(_ shot: OwnShot) throws -> CGImage {
        try engine.image(shot.project, comp: shot.comp, at: shot.time, scale: min(1, Double(CardPainter.width * 2) / Double(max(1, shot.width))), transparent: shot.clear).image
    }

    func forget() { engine.forget(); own = nil; staged = nil; easel.pictures = [:] }
}
