import CoreGraphics
import Foundation
import Metal
import VFXCore

/// Shows effects on the sample scene (or on a picture of yours): for the library's thumbnails, and for people writing effects.
public final class EffectPreview: @unchecked Sendable {
    public let engine: RenderEngine
    /// Used instead of the sample scene.
    public var picture: CGImage?
    /// GPU time of the last effect, in milliseconds (only when `measures` is on: it slows drawing down).
    public private(set) var cost = 0.0
    public var measures = false
    private var pictureTexture: MTLTexture?
    private let project = Project(id: "preview", name: "Preview")

    public init(engine: RenderEngine = RenderEngine(), picture: CGImage? = nil) {
        self.engine = engine
        self.picture = picture
        if engine.sound == nil { engine.sound = SampleSound() }
    }

    /// An effect with some of its settings, at a time in seconds. Transitions run from 0 to 1 with `progress` (or by themselves over `t`).
    public func image(_ def: EffectDef, values over: [String: Value] = [:], width: Int, height: Int, at t: Double = 1, progress: Double? = nil) throws -> CGImage {
        let target = RenderEngine.target(engine.gpu.device, width, height)
        try draw(def, values: over, into: target, at: t, progress: progress)
        guard let i = RenderEngine.image(target) else { throw CommandError("The preview could not be read back.") }
        return i
    }

    public func draw(_ def: EffectDef?, values over: [String: Value] = [:], into target: MTLTexture, at t: Double, progress: Double? = nil) throws {
        let w = target.width, h = target.height
        var last: MTLCommandBuffer?
        cost = 0
        try engine.draw(project) { ctx in
            let scale = Double(min(w, h)) / 1080
            var comp = Comp(id: "preview", name: "Preview", width: Int((Double(w) / scale).rounded()), height: Int((Double(h) / scale).rounded()))
            comp.fixedDuration = 10
            comp.markers = stride(from: 0.0, to: 20, by: 0.5).map { Marker(id: "b\($0)", t: $0, kind: .beat) }
            let clip = Clip(id: "preview", kind: .video, duration: 10)
            // Trails, echoes and held frames need something that moves: a still picture sways for them.
            var sways = false
            if let def, self.picture != nil { if case .none = def.memory {} else { sways = true } }
            var result: Picture
            if let def {
                ctx.samples = (nil, nil)
                for a in def.assets {
                    if case .subject = a, self.picture == nil { ctx.samples?.subject = try SampleScene.picture(ctx, width: w, height: h, at: t, show: "matte").tex.mtl }
                    if case .media = a { ctx.samples?.media = try self.other(ctx, w, h, t).tex.mtl }
                }
                let v = def.values(over), fx = Effect(id: "preview", type: def.id)
                if def.kind == .transition {
                    let p = progress ?? ((t / 1.6).truncatingRemainder(dividingBy: 1) * 1.3 - 0.15).clamped(0, 1)
                    let m = EffectMoment(clip: clip, comp: comp, t: t, progress: p, duration: 1, zero: 0)
                    let a = try self.base(ctx, w, h, t), b = try self.other(ctx, w, h, t)
                    if self.measures { ctx.flush(wait: true) }
                    result = try ctx.apply(fx, def, v, to: a, second: b, moment: m, covers: true, source: nil, earlier: nil)
                } else {
                    let cut = def.stage == .cutout
                    let m = EffectMoment(clip: clip, comp: comp, t: t, progress: (t / 10).clamped(0, 1), duration: 10, zero: 0)
                    let input = def.kind == .generator ? self.flat(ctx, w, h, RGBA(hex: 0x17191C)) : try self.base(ctx, w, h, t, cut: cut, sways: sways)
                    if self.measures { ctx.flush(wait: true) }
                    result = try ctx.apply(fx, def, v, to: input, moment: m, covers: !cut, source: nil) { dt in
                        def.kind == .generator || self.measures ? input : try self.base(ctx, w, h, t + dt, cut: cut, sways: sways)
                    }
                }
                if self.measures { let b = ctx.flush(wait: true); self.cost = (b.gpuEndTime - b.gpuStartTime) * 1000 }
            } else {
                result = try self.base(ctx, w, h, t)
            }
            if result.margin > 0 { result = ctx.withMargin(result, 0) }
            ctx.output(result.tex, into: target, background: def?.stage == .cutout ? RGBA(hex: 0xD8D2E6) : .black, frame: 0)
            last = ctx.flush(wait: true)
        }
        if let e = last?.error { throw CommandError("\(e.localizedDescription)") }
    }

    private func flat(_ ctx: FrameContext, _ w: Int, _ h: Int, _ c: RGBA) -> Picture {
        let p = Picture(tex: ctx.pool.take(w, h), width: w, height: h, scale: Double(min(w, h)) / 1080)
        ctx.clear(p.tex.mtl, MTLClearColor(red: c.r, green: c.g, blue: c.b, alpha: c.a))
        return p
    }

    private func base(_ ctx: FrameContext, _ w: Int, _ h: Int, _ t: Double, cut: Bool = false, sways: Bool = false) throws -> Picture {
        if let i = picture {
            if pictureTexture == nil, let c = Drawing.canvas(i.width, i.height) {
                c.saveGState()
                c.translateBy(x: 0, y: CGFloat(i.height)); c.scaleBy(x: 1, y: -1)
                c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
                c.restoreGState()
                pictureTexture = Drawing.texture(c, engine.gpu.device)
            }
            if let p = pictureTexture {
                var f = SourceFrame(planes: .rgba(p), width: p.width, height: p.height, identity: 1)
                f.hasAlpha = true
                // Fills the preview, cutting what doesn't fit.
                let k = max(Double(w) / Double(p.width), Double(h) / Double(p.height)) * (sways ? 1.25 : 1), sway = sways ? sin((t - 1) * 2.2) * 0.8 : 0
                let full = try ctx.sourcePicture(f, width: Int((Double(p.width) * k).rounded(.up)), height: Int((Double(p.height) * k).rounded(.up)), scale: 1, crop: nil, mask: nil)
                var out = Picture(tex: ctx.pool.take(w, h), width: w, height: h, scale: Double(min(w, h)) / 1080)
                let ox = Float(full.width - w) / 2 / Float(full.width) * Float(1 + sway), oy = Float(full.height - h) / 2 / Float(full.height)
                var u = (SIMD4<Float>(ox, oy, Float(w) / Float(full.width), Float(h) / Float(full.height)), SIMD4<Float>(0, 0, 1, 1))
                ctx.draw(engine.gpu.pipeline("fs_copy"), into: out.tex.mtl) { e in
                    e.setFragmentBytes(&u, length: 32, index: 0)
                    e.setFragmentTexture(full.tex.mtl, index: 0)
                }
                out.margin = 0
                return out
            }
        }
        let all = try SampleScene.picture(ctx, width: w, height: h, at: t)
        guard cut else { return all }
        let man = try SampleScene.picture(ctx, width: w, height: h, at: t, show: "matte")
        var out = all
        out.tex = ctx.pool.take(w, h)
        ctx.draw(engine.gpu.pipeline("fs_times"), into: out.tex.mtl) { e in
            e.setFragmentTexture(all.tex.mtl, index: 0)
            e.setFragmentTexture(man.tex.mtl, index: 1)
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
        let hit: Double = exp(-(t * 2).truncatingRemainder(dividingBy: 1) * 6)
        let hat: Double = exp(-(t * 4 + 0.5).truncatingRemainder(dividingBy: 1) * 9)
        func hump(_ x: Double, _ center: Double, _ width: Double) -> Double { let d = (x - center) * width; return exp(-d * d) }
        var bands: [Float] = [], wave: [Float] = []
        for i in 0..<64 {
            let n = Double(i), x = n / 63
            let low: Double = hit * exp(-x * 9)
            let sway: Double = 0.7 + 0.3 * sin(n * 1.7 + t * 5)
            let mid: Double = 0.55 * hump(x, 0.3 + 0.06 * sin(t * 1.3), 7) * sway
            let high: Double = 0.4 * hat * hump(x, 0.78, 6)
            let floor: Double = 0.05 + 0.04 * sin(n * 5.1 + t * 9)
            bands.append(Float((low + mid + high + floor).clamped(0, 1)))
            let bass: Double = hit * 0.7 * sin(x * 19 + t * 40)
            let chord: Double = 0.25 * sin(x * 47 + t * 70), air: Double = 0.12 * sin(x * 101 + t * 31)
            wave.append(Float((bass + chord + air).clamped(-1, 1)))
        }
        return (bands, wave)
    }
}
