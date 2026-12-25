import EditCore
import Foundation
import Metal
import MetalPerformanceShaders
import simd

/// The work of drawing one frame: a command buffer and what the steps share.
public final class FrameContext {
    public let engine: RenderEngine
    public let project: Project
    /// Pixels drawn per composition pixel: 1 is full size, 0.5 a half-size preview.
    public let scale: Double
    /// Fewer samples where it hardly shows, for playback.
    public let draft: Bool
    /// Somebody waits for this frame: what isn't ready yet can be a little less exact. Then it is `unfinished`.
    let hurry: Bool
    var unfinished = false
    public private(set) var commands: MTLCommandBuffer
    /// What went wrong, by clip or effect id, in words.
    public var problems: [ID: String] = [:]
    /// What isn't wrong and still surprises, by effect id: nobody is in the picture that a portrait effect looks at.
    public var notes: [ID: String] = [:]
    /// How many pictures within pictures are being drawn: clips, and what they looked like at other times.
    var depth = 0
    /// The clips that play the compositions we are in, from the outside in, and the compositions they are in.
    var nest: [(clip: ID, comp: ID)] = []
    /// How far the composition we are in gets from one frame to the next, where it is played slowly. Else that is its own frame.
    var stride: Double?
    /// What its videos show between their pictures then, those that have nothing of their own.
    var filling = SlowMotion.repeatFrames
    /// An effect that slows the clip down (`EffectDef.slows`) asks for a moment between two frames: what plays at its own pace is between its pictures there.
    var aside = false
    /// How many seconds before the moment that is being drawn effects further up will ask for, too.
    var past = 0.0
    /// How often something had to do that isn't quite right: a frame near the one asked for, a file that can't be read now. What was
    /// made with it isn't kept.
    var guesses = 0
    /// Alpha pictures of matte clips, drawn once for each moment.
    var mattes: [String: Picture] = [:]
    /// Mattes being drawn right now, and the clips they are for.
    var matting: Set<String> = []
    var fingerprintCache: Int?
    /// Clips whose subject was already looked for in the frames to come.
    var lookedAhead: Set<String> = []
    /// Stand-ins for previews, where there is no project to take media and subjects from.
    var samples: (media: Tex?, subject: Tex?, faces: [FacePlace])?
    /// Kept alive until the GPU is done with this frame: decoder memory, pictures that are not from the pool.
    private var held: [Any] = []
    /// How many clips and effects were drawn for it, and since when.
    private var steps = 0
    private let began = DispatchTime.now().uptimeNanoseconds
    private(set) var sent: [MTLCommandBuffer] = []
    /// Effects in this frame that the app doesn't come with.
    var foreign: [EffectDef] = []
    private var evaluators: [ID: Evaluator] = [:]
    private var sound: [String: (bands: [Float], wave: [Float])] = [:]
    var pool: TexturePool { engine.pool }

    init(_ engine: RenderEngine, project: Project, scale: Double, draft: Bool, hurry: Bool = false) {
        self.engine = engine
        self.project = project
        self.scale = scale
        self.draft = draft
        self.hurry = hurry
        commands = engine.queue.makeCommandBuffer()!
    }

    /// Sends what was recorded to the GPU. With `wait` it is done when this returns, so the CPU can read the results.
    @discardableResult
    public func flush(wait: Bool) -> MTLCommandBuffer {
        let c = commands
        if !held.isEmpty {
            let keep = Keep(held)
            c.addCompletedHandler { _ in withExtendedLifetime(keep) {} }
            held = []
        }
        c.addCompletedHandler { [weak engine, foreign] b in
            guard let l = LostFrame([b]) else { return }
            engine?.failed.withLock { $0 = true }
            if l.isFault { FrameStore.shared.renew() }
            if !l.isElsewhere, !l.isShort { GPU.shared.blame(foreign) }
        }
        c.commit()
        sent.append(c)
        if wait { c.waitUntilCompleted() }
        commands = engine.queue.makeCommandBuffer()!
        return c
    }

    /// Compositions that show ten others each, ten levels deep, or a row of effects that all look at other times: more than a computer can draw
    /// in a lifetime. Such a frame is given up.
    struct TooMuch: Error, CustomStringConvertible {
        let description = "This moment takes too long to draw: compositions that show each other many times over, or a lot of effects that each need other moments."
    }

    /// Counts one more clip or effect. The graphics processor gets many of them in parts: what is finished makes room for the rest.
    func step() throws {
        steps += 1
        guard steps % 128 == 0 else { return }
        flush(wait: true)
        if steps > 6000 || DispatchTime.now().uptimeNanoseconds - began > 60_000_000_000 { throw TooMuch() }
    }

    /// What was sent and the graphics processor gave up on, once it is done with it.
    var lost: LostFrame? { LostFrame(sent) }

    private final class Keep: @unchecked Sendable { let list: [Any]; init(_ l: [Any]) { list = l } }
    func hold(_ x: Any) { held.append(x) }

    func evaluator(_ comp: Comp) -> Evaluator {
        if let e = evaluators[comp.id] { return e }
        let e: Evaluator
        if let s = engine.sound {
            let p = project
            e = Evaluator(project: p, comp: comp, sound: { s.loudness(p, comp: $0, at: $1) })
        } else {
            e = Evaluator(project: project, comp: comp)
        }
        evaluators[comp.id] = e
        return e
    }

    var expressionErrors: [String: String] { evaluators.values.reduce(into: [:]) { $0.merge($1.errors) { a, _ in a } } }

    func spectrum(_ comp: ID, at t: Double) -> (bands: [Float], wave: [Float])? {
        guard let s = engine.sound else { return nil }
        let k = "\(comp)|\(t)"
        if let v = sound[k] { return v }
        let v = s.spectrum(project, comp: comp, at: t)
        sound[k] = v
        return v
    }

    // MARK: Drawing

    /// Runs a full-picture shader into a texture.
    func draw(_ pipeline: MTLRenderPipelineState, into target: MTLTexture, load: MTLLoadAction = .dontCare, clear: MTLClearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0),
              label: String = "", _ set: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = target
        d.colorAttachments[0].loadAction = load
        d.colorAttachments[0].clearColor = clear
        d.colorAttachments[0].storeAction = .store
        guard let e = commands.makeRenderCommandEncoder(descriptor: d) else { return pool.miss() }
        e.label = label
        e.setRenderPipelineState(pipeline)
        set(e)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    func clear(_ target: MTLTexture, _ c: MTLClearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = target
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].clearColor = c
        d.colorAttachments[0].storeAction = .store
        guard let e = commands.makeRenderCommandEncoder(descriptor: d) else { return pool.miss() }
        e.endEncoding()
    }

    /// The same picture with another margin (and, if given, the same texture size as `like`).
    func withMargin(_ p: Picture, _ margin: Int) -> Picture {
        if p.margin == margin { return p }
        var q = p
        q.margin = margin
        q.slack = max(0, margin - (p.margin - p.slack))
        q.tex = pool.take(p.width + 2 * margin, p.height + 2 * margin)
        var u = (p.pad, q.pad)
        draw(engine.gpu.pipeline("fs_copy"), into: q.tex.mtl, label: "margin") { e in
            e.setFragmentBytes(&u, length: MemoryLayout.size(ofValue: u), index: 0)
            e.setFragmentTexture(p.tex.mtl, index: 0)
        }
        return q
    }

    /// Resizes a texture (for pictures from another moment that must match).
    func resized(_ p: Picture, like q: Picture) -> Picture {
        if p.width == q.width, p.height == q.height { return withMargin(p, q.margin) }
        var r = q
        r.tex = pool.take(q.tex.width, q.tex.height)
        var u = (p.pad, q.pad)
        draw(engine.gpu.pipeline("fs_copy"), into: r.tex.mtl, label: "fit") { e in
            e.setFragmentBytes(&u, length: MemoryLayout.size(ofValue: u), index: 0)
            e.setFragmentTexture(p.tex.mtl, index: 0)
        }
        return r
    }

    /// A Gaussian blur. `radius` is in pixels of `source`; about two thirds of the light stays within half of it.
    func blur(_ source: Tex, radius: Double, linear: Bool = false, clampEdges: Bool, scale: Double = 1) -> Tex {
        let w = max(1, Int((Double(source.width) * scale).rounded())), h = max(1, Int((Double(source.height) * scale).rounded()))
        var input = source
        if linear {
            input = pool.take(source.width, source.height)
            draw(engine.gpu.pipeline("fs_toLinear"), into: input.mtl, label: "linear") { $0.setFragmentTexture(source.mtl, index: 0) }
        }
        func half(_ t: Tex) -> Tex {
            let small = pool.take(max(1, (t.width + 1) / 2), max(1, (t.height + 1) / 2))
            draw(engine.gpu.pipeline("fs_scale"), into: small.mtl, label: "shrink") { $0.setFragmentTexture(t.mtl, index: 0) }
            return small
        }
        // Wide blurs, and blurs with a small result, run on a smaller picture: same look, a fraction of the work.
        var sigma = max(0, radius) * 0.5
        while min(input.width, input.height) > 96, sigma > 24 || (sigma > 5 && Double(input.width) > Double(w) * 1.9) {
            let small = half(input)
            sigma *= Double(small.width) / Double(input.width)
            input = small
        }
        var out = input
        if sigma > 0.25 {
            out = pool.take(input.width, input.height)
            let g = MPSImageGaussianBlur(device: engine.gpu.device, sigma: Float(sigma))
            g.edgeMode = clampEdges ? .clamp : .zero
            g.encode(commandBuffer: commands, sourceTexture: input.mtl, destinationTexture: out.mtl)
        }
        // Down to the wanted size in halves, so no pixel is skipped.
        while Double(out.width) > Double(w) * 1.9, min(out.width, out.height) > 1 { out = half(out) }
        if linear {
            let gamma = pool.take(out.width, out.height)
            draw(engine.gpu.pipeline("fs_toGamma"), into: gamma.mtl, label: "gamma") { $0.setFragmentTexture(out.mtl, index: 0) }
            out = gamma
        }
        if out.width != w || out.height != h {
            let big = pool.take(w, h)
            draw(engine.gpu.pipeline("fs_scale"), into: big.mtl, label: "grow") { $0.setFragmentTexture(out.mtl, index: 0) }
            out = big
        }
        return out
    }

    /// Makes a texture from bytes the CPU drew (BGRA or RGBA, premultiplied).
    func upload(_ bytes: UnsafeRawPointer, width: Int, height: Int, rowBytes: Int, format: MTLPixelFormat, mips: Bool = false) -> Tex? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mips)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .shared
        guard let t = engine.gpu.device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: rowBytes)
        if mips, let b = commands.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding() }
        return Tex(t)
    }
}
