import CoreGraphics
import CoreText
import Foundation
import Metal
import simd
import VFXCore

/// Something that moves on its own: a letter, a word, a whole title, a box. Coordinates are composition pixels, y down.
struct InkSprite {
    struct Sign { let font: CTFont; let glyph: CGGlyph; let at: CGPoint }
    /// Outlines to fill, one for each font: fonts wind their letters in different directions, so they can't share a path.
    var paths: [CGPath] = []
    /// Emoji, drawn as they are.
    var signs: [Sign] = []
    /// Everything it covers, without the outline around it.
    var bounds = CGRect.null
}

/// How a sprite is drawn in one frame, as the shader reads it.
struct InkPlace {
    /// What it covers at rest, in pixels of the block: left, top, right, bottom.
    var rect = SIMD4<Float>.zero
    /// Its turn and scale, column by column.
    var turn = SIMD4<Float>(1, 0, 0, 1)
    /// How far it moved, how much it shows (0…1), and its blur (sigma) in pixels.
    var move = SIMD4<Float>(0, 0, 1, 0)
    /// Where the rectangle's corner is in the sheet, how many of the sheet's pixels make one of ours, and what it is: 0 letters, 1 a box.
    var sheet = SIMD4<Float>.zero
    /// Its part of the sheet.
    var cell = SIMD4<Float>.zero
    /// Its scale, and the smallest version of the sheet it may use.
    var more = SIMD4<Float>(1, 0, 0, 0)

    /// The pixels it can touch, with its blur.
    var reach: (SIMD2<Float>, SIMD2<Float>) {
        let grow = 3 * move.w / max(more.x, 1e-4)
        let a = SIMD2(rect.x - grow, rect.y - grow), b = SIMD2(rect.z + grow, rect.w + grow)
        let m = simd_float2x2(SIMD2(turn.x, turn.y), SIMD2(turn.z, turn.w)), t = SIMD2(move.x, move.y)
        let p = [m * a + t, m * SIMD2(b.x, a.y) + t, m * SIMD2(a.x, b.y) + t, m * b + t]
        return (p.dropFirst().reduce(p[0], simd_min), p.dropFirst().reduce(p[0], simd_max))
    }
}

/// Colors and measures of a whole text or shape, as the shaders read them. Colors are premultiplied.
struct InkColors {
    /// Width and height of the picture, its margin, and 1 when there is an outline.
    var frame = SIMD4<Float>.zero
    var a = SIMD4<Float>.zero, b = SIMD4<Float>.zero
    /// The gradient at a point p is dot(p, xy) + z. The last number is how much emoji show.
    var ramp = SIMD4<Float>(0, 0, 0, 1)
    var line = SIMD4<Float>.zero, box = SIMD4<Float>.zero

    static func color(_ c: RGBA) -> SIMD4<Float> {
        let a = c.a.clamped(0, 1)
        return SIMD4(Float(c.r.clamped(0, 1) * a), Float(c.g.clamped(0, 1) * a), Float(c.b.clamped(0, 1) * a), Float(a))
    }

    /// Sets the fill: one color, or two that fade into each other across `r` (composition pixels). At any angle the corners get the pure colors.
    mutating func fill(_ from: RGBA, _ to: RGBA, angle: Double, across r: CGRect, density: Vec2) {
        a = InkColors.color(from)
        b = a
        guard to.a > 0.001 else { return }
        b = InkColors.color(to)
        let t = angle * .pi / 180, dx = cos(t), dy = sin(t)
        let length = max(1e-6, abs(dx) * Double(r.width) + abs(dy) * Double(r.height))
        let middle = dx * Double(r.midX) + dy * Double(r.midY)
        ramp = SIMD4(Float(dx / length / density.x), Float(dy / length / density.y), Float(0.5 - middle / length), ramp.w)
    }
}

/// Coverage drawn by the CPU (Core Graphics' edges are the best there are), ready for the GPU: many sprites side by side in one texture.
final class InkSheet: @unchecked Sendable {
    private struct Cell { var rect = SIMD4<Int>.zero; var origin = SIMD2<Int>.zero; var size = SIMD2<Int>.zero }
    private(set) var fill: MTLTexture?
    private(set) var line: MTLTexture?
    private(set) var signs: MTLTexture?
    /// The sheet's pixels per pixel of the block.
    private(set) var detail = 1.0
    private var levels = 0
    private var cells: [Cell] = [], signCells: [Cell] = []
    private(set) var bytes = 0

    /// - Parameters:
    ///   - density: pixels per composition pixel.
    ///   - outline: how far the outline reaches out, in composition pixels; 0 for none.
    ///   - detail: how many times finer than the block's pixels, for sprites that move or grow.
    ///   - levels: how many smaller versions are needed, for shrinking and blurring.
    init(_ sprites: [InkSprite], density: Vec2, outline: Double = 0, detail wanted: Double = 1, levels: Int = 0, painter: InkPainter) throws {
        self.levels = levels
        let round = 1 << levels
        func measure(_ s: InkSprite, _ k: Double, grow: Double) -> Cell {
            guard !s.bounds.isNull, s.bounds.width.isFinite, s.bounds.height.isFinite else { return Cell() }
            let b = s.bounds.insetBy(dx: -grow, dy: -grow)
            // A clear pixel all around keeps edges soft when they turn.
            let x0 = Int((b.minX * density.x).rounded(.down)) - 1, y0 = Int((b.minY * density.y).rounded(.down)) - 1
            let x1 = Int((b.maxX * density.x).rounded(.up)) + 1, y1 = Int((b.maxY * density.y).rounded(.up)) + 1
            func side(_ n: Int) -> Int { (Int((Double(n) * k).rounded(.up)) + 2 * round + round - 1) / round * round }
            return Cell(rect: SIMD4(x0, y0, x1, y1), size: SIMD2(side(x1 - x0), side(y1 - y0)))
        }
        var k = wanted, size = SIMD2(0, 0), signSize = SIMD2(0, 0)
        while true {
            cells = sprites.map { $0.paths.isEmpty ? Cell() : measure($0, k, grow: outline) }
            signCells = sprites.map { $0.signs.isEmpty ? Cell() : measure($0, k, grow: 0) }
            size = InkSheet.pack(&cells)
            signSize = InkSheet.pack(&signCells)
            let area = size.x * size.y * (outline > 0 ? 2 : 1) + signSize.x * signSize.y * 4
            if max(size.x, size.y, signSize.x, signSize.y) <= 16384, k <= 1 || area <= 96 << 20 { break }
            guard k > 0.01 else { throw CommandError("The text is too large to draw. Use a smaller size or less text in one clip.") }
            k /= 2
        }
        detail = k

        var jobs: [Job] = []
        func plane(_ size: SIMD2<Int>, _ format: MTLPixelFormat, _ kind: Job.Kind) throws -> Plane? {
            guard size.x > 0, size.y > 0 else { return nil }
            let pixel = format == .r8Unorm ? 1 : 4, step = painter.device.minimumLinearTextureAlignment(for: format)
            let row = (size.x * pixel + step - 1) / step * step
            guard let b = painter.device.makeBuffer(length: row * size.y, options: .storageModeShared) else { throw CommandError("There is not enough memory to draw this text. Use a smaller size.") }
            bytes += row * size.y
            let list = kind == .signs ? signCells : cells
            for (i, c) in list.enumerated() where c.size.x > 0 {
                // Large pictures are drawn in strips, all at once.
                let strips = max(1, min(8, c.size.x * c.size.y / 200_000))
                for s in 0..<strips { jobs.append(Job(kind: kind, sprite: i, rows: c.size.y * s / strips..<c.size.y * (s + 1) / strips, memory: b.contents(), row: row, pixel: pixel)) }
            }
            return Plane(buffer: b, row: row, size: size, format: format)
        }
        let planes = try [plane(size, .r8Unorm, .fill), outline > 0 ? plane(size, .r8Unorm, .line) : nil, plane(signSize, .bgra8Unorm, .signs)]
        let all = jobs, area = size.x * size.y + signSize.x * signSize.y
        func run(_ i: Int) { draw(all[i], sprites[all[i].sprite], density, outline) }
        if area < 100_000 { all.indices.forEach(run) } else { DispatchQueue.concurrentPerform(iterations: all.count, execute: run) }
        let made = try painter.textures(planes, levels: levels)
        fill = made[0]; line = made[1]; signs = made[2]
        if levels > 0 { bytes = bytes * 4 / 3 }
    }

    struct Plane { let buffer: MTLBuffer; let row: Int; let size: SIMD2<Int>; let format: MTLPixelFormat }
    private struct Job: @unchecked Sendable {
        enum Kind { case fill, line, signs }
        let kind: Kind, sprite: Int, rows: Range<Int>, memory: UnsafeMutableRawPointer, row: Int, pixel: Int
    }

    /// Puts the cells in rows, tallest first.
    private static func pack(_ cells: inout [Cell]) -> SIMD2<Int> {
        let order = cells.indices.filter { cells[$0].size.x > 0 }.sorted { cells[$0].size.y > cells[$1].size.y }
        guard let first = order.first else { return SIMD2(0, 0) }
        let area = order.reduce(0) { $0 + cells[$1].size.x * cells[$1].size.y }
        let widest = order.map { cells[$0].size.x }.max() ?? 0
        let width = order.count == 1 ? widest : max(widest, Int(Double(area).squareRoot() * 1.1))
        var x = 0, y = 0, tall = cells[first].size.y, used = 0
        for i in order {
            if x > 0, x + cells[i].size.x > width { x = 0; y += tall; tall = cells[i].size.y }
            cells[i].origin = SIMD2(x, y)
            x += cells[i].size.x
            used = max(used, x)
        }
        return SIMD2(used, y + tall)
    }

    private func draw(_ j: Job, _ s: InkSprite, _ density: Vec2, _ outline: Double) {
        let c = j.kind == .signs ? signCells[j.sprite] : cells[j.sprite], room = Double(1 << levels)
        let at = j.memory + (c.origin.y + j.rows.lowerBound) * j.row + c.origin.x * j.pixel
        let gray = j.kind != .signs
        guard let g = CGContext(data: at, width: c.size.x, height: j.rows.count, bitsPerComponent: 8, bytesPerRow: j.row, space: gray ? CGColorSpaceCreateDeviceGray() : RenderEngine.colorSpace,
                                bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        g.translateBy(x: 0, y: CGFloat(j.rows.count + j.rows.lowerBound))
        g.scaleBy(x: 1, y: -1)
        g.translateBy(x: room - Double(c.rect.x) * detail, y: room - Double(c.rect.y) * detail)
        g.scaleBy(x: density.x * detail, y: density.y * detail)
        if j.kind == .signs {
            g.interpolationQuality = .high
            g.setShouldSubpixelPositionFonts(true)
            g.setShouldSubpixelQuantizeFonts(false)
            g.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            for i in s.signs {
                var glyph = i.glyph, p = CGPoint(x: i.at.x, y: -i.at.y)
                CTFontDrawGlyphs(i.font, &glyph, &p, 1, g)
            }
            return
        }
        g.setFillColor(gray: 1, alpha: 1)
        g.setStrokeColor(gray: 1, alpha: 1)
        g.setLineWidth(outline * 2)
        g.setLineJoin(.round)
        g.setLineCap(.round)
        for p in s.paths {
            g.addPath(p)
            if j.kind == .line { g.drawPath(using: .fillStroke) } else { g.fillPath() }
        }
    }

    /// A sprite at rest; nil when it has nothing to draw. `sign` is for its emoji.
    func placed(_ i: Int, sign: Bool = false) -> InkPlace? {
        let c = sign ? signCells[i] : cells[i], room = Float(1 << levels)
        guard c.size.x > 0 else { return nil }
        var p = InkPlace()
        p.rect = SIMD4<Float>(c.rect)
        let o = SIMD2<Float>(c.origin), s = SIMD2<Float>(c.size)
        p.sheet = SIMD4(o.x + room, o.y + room, Float(detail), 0)
        p.cell = SIMD4(o.x, o.y, o.x + s.x, o.y + s.y)
        p.more.y = Float(levels)
        return p
    }
}

/// The GPU's side of text and shapes: colors coverage pictures and puts them where they belong.
final class InkPainter: @unchecked Sendable {
    static let shared = Result { try InkPainter(GPU.shared.device) }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let letters: [MTLRenderPipelineState], signs: [MTLRenderPipelineState]
    private let under: MTLRenderPipelineState, shape: MTLRenderPipelineState

    private init(_ d: MTLDevice) throws {
        device = d
        guard let q = d.makeCommandQueue() else { throw CommandError("The graphics processor has no room for drawing text. Quit other programs that use it.") }
        queue = q
        let library = try d.makeLibrary(source: InkPainter.source, options: GPU.options)
        /// `layered` pipelines also note what fills, outlines and boxes cover, for `fs_under`.
        func pipeline(_ vertex: String, _ fragment: String, layered: Bool? = nil, over: MTLBlendFactor?) throws -> MTLRenderPipelineState {
            let p = MTLRenderPipelineDescriptor(), set = MTLFunctionConstantValues()
            var on = layered ?? false
            set.setConstantValue(&on, type: .bool, index: 0)
            p.label = fragment
            p.vertexFunction = library.makeFunction(name: vertex)
            p.fragmentFunction = try library.makeFunction(name: fragment, constantValues: set)
            for i in 0..<(on ? 2 : 1) {
                guard let a = p.colorAttachments[i] else { continue }
                a.pixelFormat = .rgba16Float
                guard let over else { continue }
                a.isBlendingEnabled = true
                a.sourceRGBBlendFactor = .one
                a.sourceAlphaBlendFactor = .one
                a.destinationRGBBlendFactor = i == 1 ? .oneMinusSourceColor : over
                a.destinationAlphaBlendFactor = over
            }
            return try d.makeRenderPipelineState(descriptor: p)
        }
        letters = try [false, true].map { try pipeline("vs_placed", "fs_letters", layered: $0, over: .oneMinusSourceAlpha) }
        signs = try [false, true].map { try pipeline("vs_placed", "fs_signs", layered: $0, over: .oneMinusSourceAlpha) }
        under = try pipeline("vs_whole", "fs_under", over: .one)
        shape = try pipeline("vs_whole", "fs_shape", over: nil)
    }

    /// Hands drawn memory to the GPU. With smaller versions it is copied; this returns when they are done, so any queue can use them.
    func textures(_ planes: [InkSheet.Plane?], levels: Int) throws -> [MTLTexture?] {
        let none = CommandError("There is not enough graphics memory to draw this text. Use a smaller size.")
        let commands = levels > 0 ? queue.makeCommandBuffer() : nil, blit = commands?.makeBlitCommandEncoder()
        let out = try planes.map { plane -> MTLTexture? in
            guard let p = plane else { return nil }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: p.format, width: p.size.x, height: p.size.y, mipmapped: false)
            d.usage = .shaderRead
            guard levels > 0 else {
                d.storageMode = .shared
                guard let t = p.buffer.makeTexture(descriptor: d, offset: 0, bytesPerRow: p.row) else { throw none }
                return t
            }
            d.storageMode = .private
            d.mipmapLevelCount = min(levels + 1, Int(log2(Double(max(p.size.x, p.size.y)))) + 1)
            guard let t = device.makeTexture(descriptor: d), let b = blit else { throw none }
            b.copy(from: p.buffer, sourceOffset: 0, sourceBytesPerRow: p.row, sourceBytesPerImage: p.row * p.size.y, sourceSize: MTLSize(width: p.size.x, height: p.size.y, depth: 1),
                   to: t, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            if d.mipmapLevelCount > 1 { b.generateMipmaps(for: t) }
            return t
        }
        blit?.endEncoding()
        commands?.commit()
        commands?.waitUntilCompleted()
        return out
    }

    /// Sprites that are drawn from one sheet.
    struct Group { let sheet: InkSheet; var letters: [InkPlace] = []; var signs: [InkPlace] = [] }

    /// Draws sprites: fills over outlines over boxes, whatever order they come in.
    /// - Parameter most: sprites farther out than this many pixels are cut off.
    func paint(_ groups: [Group], _ look: InkColors, width: Int, height: Int, density: Double, layered: Bool, most: Double = .infinity, _ ctx: FrameContext) -> Picture {
        var out: Float = 2
        for g in groups { for p in g.letters + g.signs { let r = p.reach; out = max(out, -r.0.x, -r.0.y, r.1.x - Float(width), r.1.y - Float(height)) } }
        let margin = InkPainter.margin(min(Double(out), most), width, height)
        let w = width + 2 * margin, h = height + 2 * margin
        let picture = Picture(tex: ctx.pool.take(w, h), width: width, height: height, margin: margin, scale: density)
        var k = look
        k.frame = SIMD4(Float(w), Float(h), Float(margin), look.frame.w)

        let cover = layered ? ctx.pool.take(w, h) : nil
        let pass = MTLRenderPassDescriptor()
        for (i, t) in [picture.tex, cover].enumerated() {
            guard let t else { continue }
            pass.colorAttachments[i].texture = t.mtl
            pass.colorAttachments[i].loadAction = .clear
            pass.colorAttachments[i].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[i].storeAction = .store
        }
        guard let e = ctx.commands.makeRenderCommandEncoder(descriptor: pass) else { return picture }
        e.label = "text"
        e.setVertexBytes(&k, length: MemoryLayout<InkColors>.stride, index: 1)
        e.setFragmentBytes(&k, length: MemoryLayout<InkColors>.stride, index: 1)
        // Emoji come last, so letters never cover them.
        let draws = groups.map { ($0.letters, letters, $0.sheet.fill, $0.sheet.line) } + groups.map { ($0.signs, signs, $0.sheet.signs, nil) }
        for (sprites, states, texture, line) in draws {
            guard !sprites.isEmpty, let texture, let b = device.makeBuffer(bytes: sprites, length: MemoryLayout<InkPlace>.stride * sprites.count, options: .storageModeShared) else { continue }
            e.setRenderPipelineState(states[layered ? 1 : 0])
            e.setVertexBuffer(b, offset: 0, index: 0)
            e.setFragmentBuffer(b, offset: 0, index: 0)
            e.setFragmentTexture(texture, index: 0)
            e.setFragmentTexture(line ?? texture, index: 1)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sprites.count)
        }
        e.endEncoding()
        for g in groups { ctx.hold(g.sheet) }
        if let cover {
            ctx.draw(under, into: picture.tex.mtl, load: .load, label: "outlines and boxes") { e in
                e.setFragmentBytes(&k, length: MemoryLayout<InkColors>.stride, index: 1)
                e.setFragmentTexture(cover.mtl, index: 0)
            }
        }
        return picture
    }

    /// Colors a shape: `fill` and `line` lie over the whole picture with its margin.
    func paint(fill: MTLTexture?, line: MTLTexture?, _ look: InkColors, into picture: Picture, _ ctx: FrameContext) {
        var k = look
        k.frame = SIMD4(fill == nil ? 0 : 1, line == nil ? 0 : 1, Float(picture.margin), 0)
        ctx.draw(shape, into: picture.tex.mtl, label: "shape") { e in
            e.setFragmentBytes(&k, length: MemoryLayout<InkColors>.stride, index: 1)
            e.setFragmentTexture(fill ?? ctx.engine.clear, index: 0)
            e.setFragmentTexture(line ?? ctx.engine.clear, index: 1)
        }
    }

    /// A margin with room for `reach`. It grows in steps, so moving letters don't need a new size of texture for every frame.
    static func margin(_ reach: Double, _ w: Int, _ h: Int) -> Int {
        var m = 8.0
        while m < reach { m = (m * 1.4 / 8).rounded(.up) * 8 }
        let most = (16384 - max(w, h)) / 2
        return max(1, min(Int(min(reach < 5 ? reach.rounded(.up) : m, 16384)), most))
    }

    // MARK: Shaders

    /// Where the samples of a blur lie: a sunflower pattern as dense as a Gaussian, for sigma 1.
    private static let taps: String = {
        let n = 32
        var p = (0..<n).map { i -> SIMD2<Double> in
            let inside: Double = (Double(i) + 0.5) / Double(n)
            let r: Double = (-2 * log(1 - inside)).squareRoot(), a: Double = Double(i) * 2.399963
            return SIMD2(r * cos(a), r * sin(a))
        }
        let middle = p.reduce(SIMD2(0, 0), +) / Double(n)
        p = p.map { $0 - middle }
        // The smaller versions they read from are soft already; that part is taken off.
        let k = (0.94 * 2 * Double(n) / p.reduce(0) { $0 + simd_length_squared($1) }).squareRoot()
        return p.map { "float2(\($0.x * k), \($0.y * k))" }.joined(separator: ", ")
    }()

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constant bool layered [[function_constant(0)]];
    constant float2 taps[32] = { \(taps) };

    struct InkPlace { float4 rect, turn, move, sheet, cell, more; };
    struct InkColors { float4 frame, a, b, ramp, line, box; };
    struct Whole { float4 at [[position]]; };
    struct Moved { float4 at [[position]]; float2 p; float4 how [[flat]]; uint i [[flat]]; };
    struct Paint { float4 color [[color(0)]]; float4 cover [[color(1), function_constant(layered)]]; };

    vertex Whole vs_whole(uint v [[vertex_id]]) {
      return { float4(float2((v << 1) & 2, v & 2) * 2.0 - 1.0, 0.0, 1.0) };
    }

    vertex Moved vs_placed(uint v [[vertex_id]], uint i [[instance_id]], constant InkPlace* list [[buffer(0)]], constant InkColors& k [[buffer(1)]]) {
      constant InkPlace& s = list[i];
      float scale = max(s.more.x, 1e-4), grow = 3.0 * s.move.w / scale;
      float2 p = mix(s.rect.xy - grow, s.rect.zw + grow, float2(v & 1, v >> 1));
      float2 q = float2x2(s.turn.xy, s.turn.zw) * p + s.move.xy + k.frame.z;
      // One of our pixels is `foot` pixels of the sheet wide. It is averaged from four soft samples, which is exact at rest.
      float foot = s.sheet.z / scale, blur = s.move.w * foot;
      float level = clamp(log2(max(foot * 0.25, blur * 0.5)), 0.0, s.more.y);
      Moved o;
      o.at = float4(q.x / k.frame.x * 2.0 - 1.0, 1.0 - q.y / k.frame.y * 2.0, 0.0, 1.0);
      o.p = p;
      o.how = float4(foot >= 2.0 ? foot * 0.25 : max(0.0, foot - 1.0) * 0.5, blur, level, exp2(ceil(level)) * 0.5);
      o.i = i;
      return o;
    }

    /// A sprite's coverage or color under one pixel, blurred.
    static float4 spread(texture2d<float> t, Moved in, constant InkPlace& s) {
      constexpr sampler soft(filter::linear, mip_filter::linear, address::clamp_to_edge);
      float2 one = 1.0 / float2(t.get_width(), t.get_height());
      float2 c = (in.p - s.rect.xy) * s.sheet.z + s.sheet.xy, lo = s.cell.xy + in.how.w, hi = s.cell.zw - in.how.w;
      float4 sum = 0.0;
      int n = in.how.y > 0.01 ? 32 : 4;
      for (int i = 0; i < n; i++) {
        float2 u = c + (float2(i & 1, (i >> 1) & 1) * 2.0 - 1.0) * in.how.x + taps[i] * in.how.y;
        sum += t.sample(soft, clamp(u, lo, hi) * one, level(in.how.z));
      }
      return sum / float(n);
    }

    static float4 ink(constant InkColors& k, float2 p) { return mix(k.a, k.b, saturate(dot(p, k.ramp.xy) + k.ramp.z)); }

    fragment Paint fs_letters(Moved in [[stage_in]], constant InkPlace* list [[buffer(0)]], constant InkColors& k [[buffer(1)]], texture2d<float> fill [[texture(0)]], texture2d<float> line [[texture(1)]]) {
      constant InkPlace& s = list[in.i];
      float f = spread(fill, in, s).r * s.move.z;
      Paint o;
      if (s.sheet.w > 0.5) {
        o.color = 0.0;
        if (layered) o.cover = float4(0.0, 0.0, f, 0.0);
        return o;
      }
      o.color = ink(k, in.p) * f;
      if (layered) o.cover = float4(f, k.frame.w > 0.5 ? spread(line, in, s).r * s.move.z : f, 0.0, o.color.a);
      return o;
    }

    fragment Paint fs_signs(Moved in [[stage_in]], constant InkPlace* list [[buffer(0)]], constant InkColors& k [[buffer(1)]], texture2d<float> signs [[texture(0)]]) {
      constant InkPlace& s = list[in.i];
      float4 c = spread(signs, in, s) * s.move.z;
      Paint o;
      o.color = c * k.ramp.w;
      if (layered) o.cover = float4(c.a, c.a, 0.0, o.color.a);
      return o;
    }

    /// What lies below the letters: outlines where no letter is, and boxes. Added to the picture, so it leaves out what is hidden.
    fragment float4 fs_under(Whole in [[stage_in]], constant InkColors& k [[buffer(1)]], texture2d<float> cover [[texture(0)]]) {
      float4 c = cover.read(uint2(in.at.xy));
      float4 line = k.line * max(0.0, c.y - c.x);
      return line + k.box * c.z * max(0.0, 1.0 - c.a - line.a);
    }

    fragment float4 fs_shape(Whole in [[stage_in]], constant InkColors& k [[buffer(1)]], texture2d<float> fill [[texture(0)]], texture2d<float> line [[texture(1)]]) {
      uint2 at = uint2(in.at.xy);
      float4 c = k.frame.x > 0.5 ? ink(k, in.at.xy - k.frame.z) * fill.read(at).r : float4(0.0);
      float4 l = k.frame.y > 0.5 ? k.line * line.read(at).r : float4(0.0);
      return l + c * (1.0 - l.a);
    }
    """
}
