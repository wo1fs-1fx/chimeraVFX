import CoreGraphics
import EditCore
import Foundation
import Metal

/// Shows effects on the sample scene (or on a picture of yours): for the library's thumbnails, and for people writing effects.
public final class EffectPreview: @unchecked Sendable {
    public let engine: RenderEngine
    /// Used instead of the sample scene.
    public let picture: CGImage?
    /// GPU time of the last effect, in milliseconds (only when `measures` is on: it slows drawing down).
    public private(set) var cost = 0.0
    public var measures = false
    /// Shows effects on a clip smaller than the frame, where they have room around the picture: like a title or a picture in a picture.
    public var small = false
    /// What effects are shown on, whatever they ask for.
    public var stage: EffectDef.Stage?
    /// Quick rather than exact. Looks take a second otherwise; at this size nobody sees a difference.
    public var draft = false
    private let project = Project(id: "preview", name: "Preview")
    /// `picture` as the engine takes it.
    private lazy var frame: SourceFrame? = {
        guard let i = picture, let c = Drawing.canvas(i.width, i.height) else { return nil }
        c.translateBy(x: 0, y: CGFloat(i.height)); c.scaleBy(x: 1, y: -1)
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        guard let t = Drawing.texture(c, engine.gpu.device) else { return nil }
        var f = SourceFrame(planes: .rgba(t), width: t.width, height: t.height, identity: UUID().hashValue)
        f.hasAlpha = true
        return f
    }()
    /// Where the person or main thing in `picture` is, in white. nil when there is none, or when the engine has nobody to ask (`subjects`).
    private lazy var subject: MTLTexture? = frame.flatMap { try? engine.subjects?.subject(of: $0, device: engine.gpu.device) }
    /// The faces in `picture`.
    private lazy var faces: [FacePlace] = frame.flatMap { try? engine.subjects?.faces(of: $0, film: nil, quick: false, device: engine.gpu.device).list } ?? []
    /// Where they are in what `base` draws. (The one that is drawn fills the frame.)
    private func faces(_ w: Int, _ h: Int) -> [FacePlace] {
        guard let f = frame else { return [EffectPreview.drawn(aspect: Double(w) / Double(max(1, h)))] }
        let k = max(Double(w) / Double(f.width), Double(h) / Double(f.height)), x = Double(f.width) * k / Double(w), y = Double(f.height) * k / Double(h)
        return faces.map { FacePlace(x: 0.5 + ($0.x - 0.5) * x, y: 0.5 + ($0.y - 0.5) * y, across: $0.across * x, down: $0.down * y, tilt: $0.tilt) }
    }
    /// The face of `fs_face`.
    private static func drawn(aspect: Double) -> FacePlace { FacePlace(x: 0.5, y: 0.54, across: 0.46 / aspect, down: 0.46) }
    /// Where the head of whoever is in `picture` is, or its middle: 0…1 from the upper left corner. Close-ups show it.
    private lazy var head: Vec2 = {
        guard let s = subject, s.pixelFormat == .r8Unorm, s.storageMode == .shared else { return Vec2(0.5, 0.5) }
        let w = s.width, h = s.height
        var p = [UInt8](repeating: 0, count: w * h)
        s.getBytes(&p, bytesPerRow: w, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let rows = (0..<h).filter { y in (0..<w).reduce(0) { $0 + (p[y * w + $1] > 127 ? 1 : 0) } > w / 50 }
        guard let top = rows.first, let end = rows.last, end > top else { return Vec2(0.5, 0.5) }
        var sum = 0, n = 0
        for y in top...(top + (end - top) / 3) { for x in 0..<w where p[y * w + x] > 127 { sum += x; n += 1 } }
        return Vec2(n > 0 ? Double(sum) / Double(n * w) : 0.5, (Double(top) + Double(end - top) * 0.25) / Double(h))
    }()
    /// `picture` has clear parts, so there are edges in it already.
    private lazy var clear: Bool = {
        let w = 32, h = 18
        guard let i = picture, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return (0..<w * h).filter { p[$0] < 128 }.count > w
    }()

    public init(engine: RenderEngine = RenderEngine(), picture: CGImage? = nil) {
        self.engine = engine
        self.picture = picture
        if engine.sound == nil { engine.sound = SampleSound() }
    }

    /// Whether `picture` has what an effect needs to show what it does: somebody to cut out, or edges to go around. The sample scene has it all.
    public func suits(_ def: EffectDef) -> Bool {
        guard picture != nil else { return true }
        if def.assets.contains(where: { if case .faces = $0 { return true } else { return false } }) { return !faces.isEmpty }
        switch def.stage {
        case .title, .upright: return true
        case .cutout, .dark: return clear || subject != nil
        case .greenScreen, .face: return subject != nil
        case .close, .shaky: return true
        // Nothing walks through a still, nobody wants to see their own picture made worse, and a close-up of it needn't have an edge in it.
        case .walking, .noisy, .flickering, .edge: return false
        case .picture, .moments: return subject != nil || !def.assets.contains { if case .subject = $0 { return true } else { return false } }
        }
    }

    /// The picture that stands for an effect in the library: with settings (its showcase, unless there are others) and at a moment that show what it does.
    public func poster(_ def: EffectDef, values: [String: Value]? = nil, width: Int, height: Int) throws -> CGImage {
        let v = values ?? def.showcase, turn = def.kind == .transition, corrects = !def.showcase.isEmpty && [.color, .key, .blur].contains(def.category)
        if corrects || def.stage.compares { return try halves(def, values: v, width: width, height: height, at: def.poster, moments: [.flickering, .shaky].contains(def.stage) ? 4 : 1) }
        // What flashes or goes dark can only be seen in a still when moments lie next to each other.
        if def.stage == .moments {
            return try joined(try (0..<5).map { n in try image(def, values: v, width: width, height: height, at: turn ? 1.5 : def.poster + Double(n) / 6, progress: turn ? Double(n) / 4 : nil) }, to: 1)
        }
        return try image(def, values: v, width: width, height: height, at: turn ? 1.5 : def.poster, progress: turn && def.poster < 1 ? def.poster : 0.5)
    }

    /// Before on the left (several moments of it, if wanted), after on the right.
    public func halves(_ def: EffectDef, values over: [String: Value] = [:], width: Int, height: Int, at t: Double, moments: Int = 1) throws -> CGImage {
        let after = try image(def, values: over, width: width, height: height, at: t), was = stage
        stage = def.stage
        defer { stage = was }
        return try joined(try (0..<moments).map { n in try shot(nil, [:], width, height, t + Double(n) / 10, nil) }, to: 0.5, then: after)
    }

    /// One frame out of several: strips of some pictures up to a place in it (0…1), then a line and another picture.
    private func joined(_ strips: [CGImage], to end: Double, then rest: CGImage? = nil) throws -> CGImage {
        guard let w = strips.first?.width, let h = strips.first?.height,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CommandError("The preview could not be put together.") }
        let all = CGRect(x: 0, y: 0, width: w, height: h), wide = Double(w) * end
        if let rest { c.draw(rest, in: all) }
        for (n, i) in strips.enumerated() {
            let from = (wide * Double(n) / Double(strips.count)).rounded(), to = (wide * Double(n + 1) / Double(strips.count)).rounded()
            c.saveGState()
            c.clip(to: CGRect(x: from, y: 0, width: to - from, height: Double(h)))
            c.draw(i, in: all)
            c.restoreGState()
        }
        if rest != nil {
            let line = max(1, Double(h) / 120)
            c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
            c.fill(CGRect(x: wide - line / 2, y: 0, width: line, height: Double(h)))
        }
        guard let i = c.makeImage() else { throw CommandError("The preview could not be put together.") }
        return i
    }

    /// An effect with some of its settings, at a time in seconds. Transitions run from 0 to 1 with `progress` (or by themselves over `t`).
    public func image(_ def: EffectDef, values over: [String: Value] = [:], width: Int, height: Int, at t: Double = 1, progress: Double? = nil) throws -> CGImage { try shot(def, over, width, height, t, progress) }

    private func shot(_ def: EffectDef?, _ over: [String: Value], _ width: Int, _ height: Int, _ t: Double, _ progress: Double?) throws -> CGImage {
        let target = RenderEngine.target(engine.gpu.device, width, height)
        try draw(def, values: over, into: target, at: t, progress: progress)
        guard let i = RenderEngine.image(target) else { throw CommandError("The preview could not be read back.") }
        return i
    }

    public func draw(_ def: EffectDef?, values over: [String: Value] = [:], into target: MTLTexture, at t: Double, progress: Double? = nil) throws {
        // A close-up is a part of a picture that is larger.
        let on = stage ?? def?.stage ?? .picture, near = frame == nil ? ([.close, .noisy, .edge].contains(on) ? 3 : 1) : ([.close, .face].contains(on) ? 2 : 1)
        let w = target.width * near, h = target.height * near
        cost = 0
        try engine.draw(project, draft: draft) { ctx in
            let scale = Double(min(w, h)) / 1080
            var comp = Comp(id: "preview", name: "Preview", width: Int((Double(w) / scale).rounded()), height: Int((Double(h) / scale).rounded()))
            comp.fixedDuration = 10
            comp.markers = stride(from: 0.0, to: 20, by: 0.5).map { Marker(id: "b\($0)", t: $0, kind: .beat) }
            var clip = Clip(id: "preview", kind: .video, duration: 10)
            // Trails and echoes need something that moves: a picture sways for them, fastest at the moment of the poster,
            // and in the scene someone walks. What is only held for a moment looks the same standing still.
            var sways: Double?
            if let def {
                switch def.memory {
                case .none, .held: break
                default: sways = def.poster
                }
                // Effects that build on their last frame remember it by clip, so every one of them needs its own, on every picture.
                var h = Hasher()
                h.combine(def.id); h.combine(over); h.combine(self.small); h.combine(self.stage); h.combine(self.frame?.identity)
                clip = Clip(id: "preview\(h.finalize())", kind: .video, duration: 10)
            }
            var result: Picture
            if let def {
                ctx.samples = (nil, nil, [])
                for a in def.assets {
                    var a = a
                    while case .when(_, let b) = a { a = b }
                    if case .subject = a { ctx.samples?.subject = try self.matte(ctx, w, h, t, sways) }
                    if case .faces = a { ctx.samples?.faces = self.faces(w, h) }
                    if case .media = a { ctx.samples?.media = try self.other(ctx, w, h, t).tex }
                }
                if on == .shaky { ctx.samples?.media = try self.handHeld(ctx, w, h, t, 0).tex }
                let v = def.values(over), fx = Effect(id: "preview", type: def.id, params: over.mapValues { Prop($0) })
                if def.kind == .transition {
                    let p = progress ?? ((t / 1.6).truncatingRemainder(dividingBy: 1) * 1.3 - 0.15).clamped(0, 1)
                    // (As with an easy ease.)
                    let m = EffectMoment(clip: clip, comp: comp, t: t, progress: p, shutter: 3 * p * (1 - p) / comp.fps, duration: 1, zero: 0)
                    let a = try self.base(ctx, w, h, t), b = try self.other(ctx, w, h, t)
                    if self.measures { ctx.flush(wait: true) }
                    result = try ctx.apply(fx, def, v, to: a, second: b, moment: m, covers: true, source: nil, earlier: nil)
                } else {
                    let slim = on == .upright ? h * 9 / 16 : w, edge = self.small && slim == w ? h / 5 : 0
                    let m = EffectMoment(clip: clip, comp: comp, t: t, progress: (t / 10).clamped(0, 1), duration: 10, zero: 0)
                    /// The clip, with clear room around it when it is smaller than the frame.
                    func input(_ t: Double) throws -> Picture {
                        var p = try self.base(ctx, slim - 2 * edge, h - 2 * edge, t, on: on, sways: sways)
                        if slim < w { p.scale = scale }
                        return ctx.withMargin(p, edge)
                    }
                    let now = try input(t)
                    if self.measures { ctx.flush(wait: true) }
                    result = try ctx.apply(fx, def, v, to: now, moment: m, covers: ![.cutout, .edge, .dark, .title, .upright].contains(on) && !self.small, source: nil) { dt in self.measures ? now : try input(t + dt) }
                    result = slim < w ? self.framed(ctx, result, w, h) : ctx.withMargin(result, edge)
                }
                if self.measures { let b = ctx.flush(wait: true); self.cost = (b.gpuEndTime - b.gpuStartTime) * 1000 }
            } else {
                result = on == .upright ? self.framed(ctx, try self.base(ctx, h * 9 / 16, h, t, on: on), w, h) : try self.base(ctx, w, h, t, on: on)
            }
            if result.margin > 0, !self.small { result = ctx.withMargin(result, 0) }
            if near > 1 { result = self.part(ctx, of: result, target.width, target.height, around: self.frame == nil ? Vec2(0.635, 0.53) : self.head) }
            // Shadows and outlines are easiest to see on something light; where a picture is clear otherwise, squares show it.
            let light = [.cutout, .edge, .title].contains(on) && def?.category != .light
            result.tex = self.squares(ctx, below: result.tex, size: Double(min(target.width, target.height)) / 24, light: light)
            ctx.output(result.tex, into: target, background: .black, frame: 0)
        }
    }

    /// Puts something behind the clear parts of a picture.
    private func squares(_ ctx: FrameContext, below t: Tex, size: Double, light: Bool) -> Tex {
        let out = ctx.pool.take(t.width, t.height)
        let a = light ? RGBA(hex: 0xD8D2E6) : RGBA(hex: 0x2B2834), b = light ? a : RGBA(hex: 0x35313F)
        var u = (SIMD4<Float>(Float(a.r), Float(a.g), Float(a.b), Float(size)), SIMD4<Float>(Float(b.r), Float(b.g), Float(b.b), 0))
        ctx.draw(engine.gpu.pipeline("fs_squares"), into: out.mtl) { e in
            e.setFragmentBytes(&u, length: 32, index: 0)
            e.setFragmentTexture(t.mtl, index: 0)
        }
        return out
    }

    /// - Parameter sways: moves the picture from side to side, passing the middle at this time.
    private func base(_ ctx: FrameContext, _ w: Int, _ h: Int, _ t: Double, on stage: EffectDef.Stage = .picture, sways: Double? = nil) throws -> Picture {
        if stage == .title {
            let scale = Double(min(w, h)) / 1080, wide = Double(w) / scale
            let word = EffectAsset.Line("Wow!", at: Vec2(50, 50), anchor: Vec2(0.5, 0.5), size: min(560, wide * 0.3), color: RGBA(hex: 0x8F5BFF), weight: 900, tracking: -2)
            if let t = ctx.linesPicture([word], width: w, height: h, px: scale) { return Picture(tex: t, width: w, height: h, margin: 0, scale: scale) }
        }
        if stage == .face, frame == nil {
            var out = Picture(tex: ctx.pool.take(w, h), width: w, height: h, scale: Double(min(w, h)) / 1080), u = SIMD4<Float>(Float(w) / Float(h), 0, 0, 0)
            out.margin = 0
            ctx.draw(engine.gpu.pipeline("fs_face"), into: out.tex.mtl) { $0.setFragmentBytes(&u, length: 16, index: 0) }
            return out
        }
        if stage == .shaky { return try handHeld(ctx, w, h, t, 1) }
        let all = try frame.map { try fitted(ctx, $0, w, h, t, sways) } ?? SampleScene.picture(ctx, width: w, height: h, at: t, moves: sways != nil)
        switch stage {
        case .picture, .moments, .walking, .face, .upright, .shaky: return all
        // The scene is drawn sharp at any size; footage that needs sharpening isn't.
        case .close: return frame == nil ? part(ctx, of: try SampleScene.picture(ctx, width: w / 3, height: h / 3, at: t), w, h, around: nil) : all
        case .noisy: return trouble(ctx, all, specks: 0.2, light: 0.85, t)
        case .flickering: return trouble(ctx, all, specks: 0, light: EffectPreview.jumps[Int((t * 10).rounded()) & 15], t)
        default: break
        }
        // Somebody is cut out of it, unless there are edges in it already.
        guard stage == .greenScreen || !clear, let man = try matte(ctx, w, h, t, sways) else { return all }
        var out = all
        out.tex = ctx.pool.take(w, h)
        ctx.draw(engine.gpu.pipeline(stage == .greenScreen ? "fs_greenScreen" : "fs_times"), into: out.tex.mtl) { e in
            e.setFragmentTexture(all.tex.mtl, index: 0)
            e.setFragmentTexture(man.mtl, index: 1)
        }
        return out
    }

    /// The picture as from a hand that trembles, or with an amount of 0 as from one that doesn't.
    private func handHeld(_ ctx: FrameContext, _ w: Int, _ h: Int, _ t: Double, _ amount: Double) throws -> Picture {
        let wide = w * 9 / 8, high = h * 9 / 8, full = try frame.map { try fitted(ctx, $0, wide, high, t, nil) } ?? SampleScene.picture(ctx, width: wide, height: high, at: t, moves: false)
        // From one place to the next in a tenth of a second.
        let n = Int((t * 10 + 1e-6).rounded(.down)), k = t * 10 - Double(n), ease = k.clamped(0, 1), a = EffectPreview.trembles[n & 7], b = EffectPreview.trembles[(n + 1) & 7]
        return part(ctx, of: full, w, h, around: Vec2(0.5, 0.5) + (a + (b - a) * (ease * ease * (3 - 2 * ease))) * (0.05 * amount))
    }
    private static let trembles = [Vec2(-0.5, 0.9), Vec2(0.4, -0.8), Vec2(-0.2, 0.3), Vec2(0.6, -0.4), Vec2(-0.7, 0.7), Vec2(0.1, -0.9), Vec2(0.5, 0.6), Vec2(-0.4, -0.3)]

    /// How bright light that jumps is, for each tenth of a second.
    private static let jumps = [1.22, 0.8, 1.3, 0.7, 1.05, 0.6, 1.25, 0.9, 1.15, 1.28, 0.66, 1.25, 0.75, 1.3, 1.0, 0.62]

    /// A picture with something wrong with it.
    private func trouble(_ ctx: FrameContext, _ p: Picture, specks: Double, light: Double, _ t: Double) -> Picture {
        var out = p, u = SIMD4<Float>(Float(specks), Float(light), Float(Int(t * 24) & 255), Float(max(1, 2.5 * p.scale)))
        out.tex = ctx.pool.take(p.width, p.height)
        ctx.draw(engine.gpu.pipeline("fs_trouble"), into: out.tex.mtl) { e in
            e.setFragmentBytes(&u, length: 16, index: 0)
            e.setFragmentTexture(p.tex.mtl, index: 0)
        }
        return out
    }

    /// White where the person or main thing is in what `base` draws.
    private func matte(_ ctx: FrameContext, _ w: Int, _ h: Int, _ t: Double, _ sways: Double?) throws -> Tex? {
        guard var f = frame else { return try SampleScene.picture(ctx, width: w, height: h, at: t, show: "matte", moves: sways != nil).tex }
        guard let s = subject else { return nil }
        f.planes = .rgba(s)
        return try fitted(ctx, f, w, h, t, sways).tex
    }

    /// A picture that fills the preview; what doesn't fit is cut off.
    private func fitted(_ ctx: FrameContext, _ f: SourceFrame, _ w: Int, _ h: Int, _ t: Double, _ sways: Double?) throws -> Picture {
        let k = max(Double(w) / Double(f.width), Double(h) / Double(f.height)) * (sways == nil ? 1 : 1.35)
        let full = try ctx.sourcePicture(f, width: Int((Double(f.width) * k).rounded(.up)), height: Int((Double(f.height) * k).rounded(.up)), scale: 1, crop: nil, mask: nil)
        let room = 1 - Double(w) / Double(full.width), side = sways.map { sin((t - $0) * 2.8) * 0.9 } ?? 0
        return part(ctx, of: full, w, h, around: Vec2(0.5 + side * room / 2, 0.5))
    }

    /// The part of a larger picture around a point (0…1), as far as there is something on all sides. Without one all of it, stretched.
    private func part(_ ctx: FrameContext, of full: Picture, _ w: Int, _ h: Int, around p: Vec2?) -> Picture {
        var out = Picture(tex: ctx.pool.take(w, h), width: w, height: h, scale: Double(min(w, h)) / 1080), from = SIMD4<Float>(0, 0, 1, 1)
        if let p {
            let sx = Double(w) / Double(full.width), sy = Double(h) / Double(full.height)
            from = SIMD4<Float>(Float((p.x - sx / 2).clamped(0, max(0, 1 - sx))), Float((p.y - sy / 2).clamped(0, max(0, 1 - sy))), Float(sx), Float(sy))
        }
        var u = (from, SIMD4<Float>(0, 0, 1, 1))
        ctx.draw(engine.gpu.pipeline("fs_copy"), into: out.tex.mtl) { e in
            e.setFragmentBytes(&u, length: 32, index: 0)
            e.setFragmentTexture(full.tex.mtl, index: 0)
        }
        out.margin = 0
        return out
    }

    /// The middle of a picture and of the room it has around it, as large as the frame.
    private func framed(_ ctx: FrameContext, _ p: Picture, _ w: Int, _ h: Int) -> Picture {
        let out = Picture(tex: ctx.pool.take(w, h), width: w, height: h, margin: 0, scale: p.scale), x = Float(w) / Float(p.tex.width), y = Float(h) / Float(p.tex.height)
        var u = (SIMD4<Float>((1 - x) / 2, (1 - y) / 2, x, y), SIMD4<Float>(0, 0, 1, 1))
        ctx.draw(engine.gpu.pipeline("fs_copy"), into: out.tex.mtl) { e in
            e.setFragmentBytes(&u, length: 32, index: 0)
            e.setFragmentTexture(p.tex.mtl, index: 0)
        }
        return out
    }

    /// The incoming picture of a transition: the scene mirrored, in cool colors.
    private func other(_ ctx: FrameContext, _ w: Int, _ h: Int, _ t: Double) throws -> Picture {
        let a = try SampleScene.picture(ctx, width: w, height: h, at: t + 30)
        var out = a
        out.tex = ctx.pool.take(w, h)
        ctx.draw(engine.gpu.pipeline("fs_otherSample"), into: out.tex.mtl) { $0.setFragmentTexture(a.tex.mtl, index: 0) }
        return out
    }
}

/// Something to listen to in previews: a beat every half second over a moving chord.
final class SampleSound: SoundSource, @unchecked Sendable {
    func loudness(_ project: Project, comp: ID, at t: Double) -> Double {
        let b = (t * 2).truncatingRemainder(dividingBy: 1)
        return (0.25 + 0.7 * exp(-b * 5)).clamped(0, 1)
    }

    func spectrum(_ project: Project, comp: ID, at t: Double) -> (bands: [Float], wave: [Float]) {
        let hit: Double = exp(-(t * 2).truncatingRemainder(dividingBy: 1) * 4)
        let hat: Double = exp(-(t * 4 + 0.5).truncatingRemainder(dividingBy: 1) * 5)
        func hump(_ x: Double, _ center: Double, _ width: Double) -> Double { let d = (x - center) * width; return exp(-d * d) }
        var bands: [Float] = [], wave: [Float] = []
        for i in 0..<64 {
            let n = Double(i), x = n / 63
            let low: Double = hit * exp(-x * 9)
            let sway: Double = 0.7 + 0.3 * sin(n * 1.7 + t * 5)
            let mid: Double = 0.8 * hump(x, 0.3 + 0.06 * sin(t * 1.3), 7) * sway
            let high: Double = 0.7 * hat * hump(x, 0.78, 6)
            let floor: Double = 0.05 + 0.04 * sin(n * 5.1 + t * 9)
            bands.append(Float((low + mid + high + floor).clamped(0, 1)))
            let bass: Double = hit * 0.7 * sin(x * 19 + t * 40)
            let chord: Double = 0.25 * sin(x * 47 + t * 70), air: Double = 0.12 * sin(x * 101 + t * 31)
            wave.append(Float((bass + chord + air).clamped(-1, 1)))
        }
        return (bands, wave)
    }
}
