import EditCore
import Foundation
import Metal
import simd

/// Draws a look on one picture. The tools of a look work in linear light with straight alpha, as ChimeraFX does.
final class LookPainter {
    let ctx: FrameContext
    /// Premultiplied and gamma-encoded, like every picture of the engine.
    let pic: Picture
    /// Which picture of the clip this is: grain is different on each.
    let frame: Int
    /// Half the diagonal of the picture. ChimeraFX measures blurs and distances with it.
    let unit: Double
    /// Tools of the look that this version can't draw, left out.
    private(set) var missing: Set<String> = []

    init(_ ctx: FrameContext, _ pic: Picture, frame: Int) {
        self.ctx = ctx
        self.pic = pic
        self.frame = frame
        unit = 0.5 * Double(pic.width * pic.width + pic.height * pic.height).squareRoot()
    }

    /// The picture with the look on it. `amount` is how much of it shows, `mask` where.
    func paint(_ plan: LookPlan, amount: Double, mask: Tex?) -> Picture {
        var work: Tex?
        if !plan.layers.isEmpty {
            // Passes are stacked in display values between black and white, like layers in an image editor.
            let first = linear(nil)
            var stack = pass("look_shown", [first])
            for l in plan.layers {
                let top = run(l.steps, from: l.previous ? pass("look_seen", [stack]) : first)
                stack = pass("look_layer", [stack, top ?? first], [Float(l.blend), Float(l.opacity)])
            }
            work = pass("look_seen", [stack])
        }
        var steps = plan.steps[...]
        var last: MTLTexture?
        if case .color(let t)? = steps.last { last = t; steps = steps.dropLast() }
        work = run(steps, from: work)
        let k = Float(amount * plan.strength)
        var out = pic
        out.tex = step(work, table: last, close: true, amount: k, mask: mask)
        return out
    }

    /// Runs steps on linear light. nil stands for the picture as it came.
    private func run(_ steps: some Sequence<LookPlan.Step>, from start: Tex?) -> Tex? {
        var work = start
        for s in steps {
            switch s {
            case .color(let table): work = step(work, table: table, close: false)
            case .flatten(let k): work = pass("look_flatten", [linear(work), pic.tex], [Float(k)])
            case .tool(let name, let p, let seed):
                if let draw = LookTools.all[name] { work = draw(self, linear(work), LookNumbers(p), seed) } else { missing.insert(name) }
            }
        }
        return work
    }

    private func linear(_ work: Tex?) -> Tex { work ?? step(nil, table: nil, close: false) }

    /// Color, in as few passes as possible: opens the picture if nothing has yet, applies a table, and closes it again at the end.
    private func step(_ work: Tex?, table: MTLTexture?, close: Bool, amount: Float = 1, mask: Tex? = nil) -> Tex {
        let out = ctx.pool.take(pic.tex.width, pic.tex.height)
        var u = SIMD4<Float>(work == nil ? 1 : 0, table == nil ? 0 : 1, close ? 1 : 0, amount)
        var masked: Float = mask == nil ? 0 : 1
        ctx.draw(LookShaders.pipeline("look_step"), into: out.mtl, label: "look color") { e in
            e.setFragmentBytes(&u, length: 16, index: 0)
            e.setFragmentBytes(&masked, length: 4, index: 1)
            e.setFragmentTexture(pic.tex.mtl, index: 0)
            e.setFragmentTexture(work?.mtl ?? pic.tex.mtl, index: 1)
            e.setFragmentTexture(mask?.mtl ?? ctx.engine.clear, index: 2)
            e.setFragmentTexture(table ?? LookShaders.blank, index: 3)
        }
        return out
    }

    /// One full-picture shader. Shaders find `numbers` in p, `weights` in w and the picture's place in `at`.
    func pass(_ shader: String, _ inputs: [Tex], _ numbers: [Float] = [], weights: [SIMD2<Float>] = [], width: Int? = nil, height: Int? = nil, _ format: MTLPixelFormat = .rgba16Float) -> Tex {
        let out = ctx.pool.take(width ?? inputs.first?.width ?? pic.tex.width, height ?? inputs.first?.height ?? pic.tex.height, format)
        var at = (SIMD4<Float>(Float(pic.margin), Float(pic.margin), Float(pic.width), Float(pic.height)), SIMD4<Float>(Float(unit), Float(pic.scale), 0, 0))
        let p = numbers.isEmpty ? [0] : numbers, w = weights.isEmpty ? [.zero] : weights
        ctx.draw(LookShaders.pipeline(shader, format), into: out.mtl, label: shader) { e in
            e.setFragmentBytes(&at, length: 32, index: 0)
            e.setFragmentBytes(p, length: p.count * 4, index: 1)
            e.setFragmentBytes(w, length: w.count * 8, index: 2)
            for (i, t) in inputs.enumerated() { e.setFragmentTexture(t.mtl, index: i) }
        }
        return out
    }

    /// A shader that works along whole rows or columns: one thread for each.
    func kernel(_ shader: String, _ inputs: [Tex], outputs: Int, _ numbers: [Float], threads: Int) -> [Tex] {
        let out = (0..<outputs).map { _ in ctx.pool.take(inputs[0].width, inputs[0].height) }
        guard let e = ctx.commands.makeComputeCommandEncoder() else { ctx.pool.miss(); return out }
        let k = LookShaders.kernel(shader)
        e.label = shader
        e.setComputePipelineState(k)
        e.setBytes(numbers, length: numbers.count * 4, index: 1)
        for (i, t) in (inputs + out).enumerated() { e.setTexture(t.mtl, index: i) }
        e.dispatchThreads(MTLSize(width: threads, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(threads, k.threadExecutionWidth), height: 1, depth: 1))
        e.endEncoding()
        return out
    }
}

/// A tool's settings, as the engine wrote them.
struct LookNumbers {
    let values: [String: JSON]
    init(_ v: [String: JSON]) { values = v }
    subscript(_ key: String) -> Double { values[key]?.double ?? (values[key]?.bool == true ? 1 : 0) }
    func word(_ key: String) -> String { values[key]?.text ?? "" }
    func point(_ key: String) -> SIMD2<Double> { SIMD2(values[key]?["x"]?.double ?? 0.5, values[key]?["y"]?.double ?? 0.5) }
    /// In linear light.
    func color(_ key: String) -> SIMD3<Double> {
        let c = RGBA(word(key)) ?? .white
        func lin(_ d: Double) -> Double { d <= 0.04045 ? d / 12.92 : pow((d + 0.055) / 1.055, 2.4) }
        return SIMD3(lin(c.r), lin(c.g), lin(c.b))
    }
}
