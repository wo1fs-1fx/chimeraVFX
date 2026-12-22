import CoreGraphics
import CoreText
import Foundation
import Metal
import MetalPerformanceShaders
import simd
import VFXCore

extension ParamValues {
    /// A setting within its limits; `other` when it is missing or not a number.
    func within(_ id: String, _ lo: Double, _ hi: Double, _ other: Double) -> Double {
        let x = number(id, other)
        return x.isFinite ? x.clamped(lo, hi) : other
    }
}

extension CGContext {
    /// Fills a path with exact edges. Core Graphics rounds an edge up to a whole pixel when it is a hair over one and all there is to see
    /// is a rectangle, as in a tile that holds only one side of a box. A speck, far too small to show, keeps it from doing so.
    func fillExactly(_ p: CGPath) {
        addPath(p)
        fillExactly()
    }

    /// The line along a path, without the faint seams that Core Graphics leaves in long ones when it draws them itself.
    func strokeExactly(_ p: CGPath) {
        addPath(p)
        replacePathWithStrokedPath()
        fillExactly()
    }

    private func fillExactly() {
        let all = boundingBoxOfClipPath, speck = convertToUserSpace(CGSize(width: 0.01, height: 0.01))
        move(to: CGPoint(x: all.midX, y: all.midY))
        addLine(to: CGPoint(x: all.midX + speck.width, y: all.midY))
        addLine(to: CGPoint(x: all.midX, y: all.midY + speck.height))
        closePath()
        fillPath()
    }
}

/// Something that moves on its own: a letter, a word, a whole title, a box. Coordinates are composition pixels, y down.
struct InkSprite {
    struct Sign { let font: CTFont; let glyph: CGGlyph; let at: CGPoint }
    struct Outline { let path: CGPath; let box: CGRect }
    /// What to fill, in parts that can be drawn on their own. Letters of different fonts can't share one: they wind in different directions.
    var parts: [Outline] = []
    /// Emoji, drawn as they are.
    var signs: [Sign] = []
    /// Everything it covers, without the outline around it.
    var bounds = CGRect.null

    mutating func add(_ p: CGPath) {
        guard !p.isEmpty else { return }
        parts.append(Outline(path: p, box: p.boundingBox))
        bounds = bounds.union(p.boundingBox)
    }
}

/// How a sprite is drawn in one frame, as the shader reads it.
struct InkPlace {
    /// What it covers at rest, in pixels of the block: left, top, right, bottom.
    var rect = SIMD4<Float>.zero
    /// Its turn and scale, column by column.
    var turn = SIMD4<Float>(1, 0, 0, 1)
    /// How far it moved, how much it shows (0…1), and how far its blur spreads, in its own pixels.
    var move = SIMD4<Float>(0, 0, 1, 0)
    /// A sprite is mixed from up to three pictures of it: a sharp one and two soft ones. For each, where the rectangle's
    /// corner is, how many of its pixels make one of ours, and its share; then the part of the texture that belongs to it.
    var sharp = SIMD4<Float>.zero, sharpCell = SIMD4<Float>.zero
    var soft = SIMD4<Float>.zero, softCell = SIMD4<Float>.zero
    var softer = SIMD4<Float>.zero, softerCell = SIMD4<Float>.zero
    /// Its scale.
    var more = SIMD4<Float>(1, 0, 0, 0)

    /// The pixels it can touch, with its blur: left, top, right, bottom.
    var reach: SIMD4<Float> {
        let center = SIMD2((rect.x + rect.z) / 2, (rect.y + rect.w) / 2), half = SIMD2((rect.z - rect.x) / 2 + move.w, (rect.w - rect.y) / 2 + move.w)
        let x = SIMD2(turn.x, turn.y), y = SIMD2(turn.z, turn.w)
        let at: SIMD2<Float> = x * center.x + y * center.y + SIMD2(move.x, move.y)
        let far: SIMD2<Float> = simd_abs(x * half.x) + simd_abs(y * half.y)
        return SIMD4(at.x - far.x, at.y - far.y, at.x + far.x, at.y + far.y)
    }
}

/// Colors and measures of a whole text or shape, as the shaders read them. Colors are premultiplied.
struct InkColors {
    /// Width and height of the picture, its margin, and 1 when there is an outline, 2 when there is nothing else: it gets the fill then.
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
/// Blurred and shrunk sprites come from soft versions, each half as detailed as the one two steps before. All of them have
/// the same blur when measured in their own pixels, so one Gaussian over the whole texture makes them all.
final class InkSheet: @unchecked Sendable {
    /// A sprite's place in a texture: the pixels of the block it covers, where it begins, its size, and the texture's pixels per pixel of the block.
    private struct Cell { var rect = SIMD4<Int>.zero; var origin = SIMD2<Int>.zero; var size = SIMD2<Int>.zero; var detail = 1.0; var pad = 1; var sprite = 0 }
    enum Plane: Int { case fill, line, signs }
    private(set) var sharp: [MTLTexture?] = [nil, nil, nil], soft: [MTLTexture?] = [nil, nil, nil]
    /// For letters and for emoji: the sharp cells, then those of each soft version, sprite by sprite.
    private var cells: [[Cell]] = [[], []], softCells: [[Cell]] = [[], []]
    private let count: Int
    private var levels = [0, 0]
    private(set) var bytes = 0

    /// A soft version's blur in its own pixels, and the part of it that drawing and reading pixels adds anyway.
    private static let blur = 1.5, reading = 1.0 / 12 + 1.0 / 3

    /// How a sprite moves in one frame. Without anything it rests.
    struct Motion {
        var turn = SIMD4<Float>(1, 0, 0, 1)
        var scale = 1.0
        var by = Vec2.zero
        /// How much of it shows, 0…1.
        var show = 1.0
        /// Sigma, in pixels of the frame.
        var blur = 0.0
    }

    /// The blur (sigma, in its own pixels) a sprite needs at this scale: what was asked for, and what stands in for reading too many
    /// pixels of a sharp picture when it is small.
    static func softness(_ blur: Double, scale: Double) -> Double {
        let asked = blur / scale, small = 0.25 * max(0, 1 / (scale * scale) - 1 / (0.8 * 0.8))
        return (asked * asked + small).squareRoot()
    }

    /// - Parameters:
    ///   - density: pixels per composition pixel.
    ///   - outline: how far the outline reaches out, in composition pixels; 0 for none.
    ///   - detail: how many times finer than the block's pixels, for sprites that move or grow.
    ///   - softness: the strongest blur (sigma) that will be asked for, in pixels of the block.
    init(_ sprites: [InkSprite], density: Vec2, outline: Double = 0, detail: Double = 1, softness: Double = 0, painter: InkPainter) throws {
        count = sprites.count
        func measure(_ i: Int, _ k: Double, pad: Int, grow: Double) -> Cell {
            let s = sprites[i]
            guard !s.bounds.isNull, s.bounds.width.isFinite, s.bounds.height.isFinite else { return Cell() }
            let b = s.bounds.insetBy(dx: -grow, dy: -grow)
            // A clear pixel all around keeps edges soft when they turn.
            let x0 = Int((b.minX * density.x).rounded(.down)) - 1, y0 = Int((b.minY * density.y).rounded(.down)) - 1
            let x1 = Int((b.maxX * density.x).rounded(.up)) + 1, y1 = Int((b.maxY * density.y).rounded(.up)) + 1
            func side(_ n: Int) -> Int { Int((Double(n) * k - 1e-6).rounded(.up)) + 2 * pad }
            return Cell(rect: SIMD4(x0, y0, x1, y1), size: SIMD2(side(x1 - x0), side(y1 - y0)), detail: k, pad: pad, sprite: i)
        }
        var jobs: [Job] = [], area = 0, buffers: [(texture: Int, soft: Bool, plane: Memory)] = []
        for signs in [false, true] {
            let used = sprites.map { signs ? !$0.signs.isEmpty : !$0.parts.isEmpty }, which = signs ? 1 : 0, grow = signs ? 0 : outline
            guard used.contains(true) else { cells[which] = sprites.map { _ in Cell() }; continue }
            // Emoji are pictures with little detail of their own, and Core Text puts them on whole pixels: half ones are fine enough to
            // rest and to move with.
            var k = signs ? 2 : detail
            while true {
                cells[which] = sprites.indices.map { used[$0] ? measure($0, k, pad: 1, grow: grow) : Cell() }
                let s = InkSheet.pack(&cells[which])
                if max(s.x, s.y) <= 16384, k <= 1 || s.x * s.y <= 64 << 20 { break }
                guard k > 0.01 else { throw CommandError("The text is too large to draw. Use a smaller size or less text in one clip.") }
                k /= 2
            }
            var size = InkSheet.pack(&cells[which])
            try plane(size, cells[which], signs, soft: false)
            guard softness > 0 else { continue }
            let first = InkSheet.blur / (k / 2)
            levels[which] = Int((2 * log2(max(1, softness / first))).rounded(.up)).clamped(0, 24) + 1
            var list: [Cell] = []
            for l in 0..<levels[which] { list += sprites.indices.map { used[$0] ? measure($0, k / 2 / pow(2, Double(l) / 2), pad: 7, grow: grow) : Cell() } }
            size = InkSheet.pack(&list)
            guard max(size.x, size.y) <= 16384 else { throw CommandError("The text is too large to blur. Use a smaller size or less text in one clip.") }
            softCells[which] = list
            try plane(size, list, signs, soft: true)
        }

        func plane(_ size: SIMD2<Int>, _ list: [Cell], _ signs: Bool, soft: Bool) throws {
            for p in signs ? [Plane.signs] : (outline > 0 ? [.fill, .line] : [.fill]) {
                let format: MTLPixelFormat = signs ? .bgra8Unorm : .r8Unorm, pixel = signs ? 4 : 1, step = painter.device.minimumLinearTextureAlignment(for: format)
                let row = (size.x * pixel + step - 1) / step * step
                guard let b = painter.device.makeBuffer(length: row * size.y, options: .storageModeShared) else { throw InkPainter.full }
                bytes += row * size.y * (soft ? 2 : 1)
                area += size.x * size.y
                buffers.append((p.rawValue, soft, Memory(buffer: b, row: row, size: size, format: format)))
                for c in list where c.size.x > 0 {
                    // Large pictures are drawn in tiles, all at once.
                    let w = c.size.x, h = c.size.y, n = min(8, 1 + w * h / 60_000)
                    let across = Int((Double(n * w) / Double(h)).squareRoot().rounded()).clamped(1, n), down = n / across
                    for i in 0..<across * down {
                        let x = i % across, y = i / across
                        jobs.append(Job(plane: p, cell: c, columns: w * x / across..<w * (x + 1) / across, rows: h * y / down..<h * (y + 1) / down, memory: b.contents(), row: row, pixel: pixel))
                    }
                }
            }
        }
        let all = jobs
        func run(_ i: Int) { InkSheet.draw(all[i], sprites[all[i].cell.sprite], density, outline) }
        if area < 100_000 { all.indices.forEach(run) } else { DispatchQueue.concurrentPerform(iterations: all.count, execute: run) }
        for b in buffers where !b.soft { sharp[b.texture] = try painter.texture(b.plane) }
        let made = try painter.blurred(buffers.filter(\.soft).map(\.plane), sigma: (InkSheet.blur * InkSheet.blur - InkSheet.reading).squareRoot())
        for (b, t) in zip(buffers.filter(\.soft), made) { soft[b.texture] = t }
    }

    struct Memory { let buffer: MTLBuffer; let row: Int; let size: SIMD2<Int>; let format: MTLPixelFormat }
    private struct Job: @unchecked Sendable { let plane: Plane, cell: Cell, columns: Range<Int>, rows: Range<Int>, memory: UnsafeMutableRawPointer, row: Int, pixel: Int }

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

    private static func draw(_ j: Job, _ s: InkSprite, _ density: Vec2, _ outline: Double) {
        let c = j.cell, gray = j.plane != .signs
        let at = j.memory + (c.origin.y + j.rows.lowerBound) * j.row + (c.origin.x + j.columns.lowerBound) * j.pixel
        guard let g = CGContext(data: at, width: j.columns.count, height: j.rows.count, bitsPerComponent: 8, bytesPerRow: j.row, space: gray ? CGColorSpaceCreateDeviceGray() : RenderEngine.colorSpace,
                                bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        g.translateBy(x: CGFloat(-j.columns.lowerBound), y: CGFloat(j.rows.count + j.rows.lowerBound))
        g.scaleBy(x: 1, y: -1)
        g.translateBy(x: Double(c.pad) - Double(c.rect.x) * c.detail, y: Double(c.pad) - Double(c.rect.y) * c.detail)
        g.scaleBy(x: density.x * c.detail, y: density.y * c.detail)
        if j.plane == .signs {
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
        g.setLineWidth(outline * 2)
        g.setLineJoin(.round)
        g.setLineCap(.round)
        let here = g.boundingBoxOfClipPath
        for p in s.parts where p.box.insetBy(dx: -outline, dy: -outline).intersects(here) {
            g.fillExactly(p.path)
            if j.plane == .line { g.strokeExactly(p.path) }
        }
    }

    /// A sprite as it moves, or its emoji; nil when there is nothing to draw.
    func place(_ i: Int, signs: Bool = false, _ m: Motion = Motion()) -> InkPlace? {
        let which = signs ? 1 : 0, c = cells[which][i]
        guard c.size.x > 0, m.show > 0.0005, m.scale > 0.0005 else { return nil }
        func texture(_ c: Cell, _ share: Double, inset: Float) -> (SIMD4<Float>, SIMD4<Float>) {
            let o = SIMD2<Float>(c.origin), s = SIMD2<Float>(c.size)
            return (SIMD4(o.x + Float(c.pad), o.y + Float(c.pad), Float(c.detail), Float(share)), SIMD4(o.x + inset, o.y + inset, o.x + s.x - inset, o.y + s.y - inset))
        }
        var p = InkPlace()
        p.rect = SIMD4<Float>(c.rect)
        p.turn = m.turn
        p.more.x = Float(m.scale)
        let sigma = InkSheet.softness(m.blur, scale: m.scale), first = InkSheet.blur / (c.detail / 2), levels = levels[which]
        p.move = SIMD4(Float(m.by.x), Float(m.by.y), Float(m.show), Float(sigma * 3))
        guard sigma > 0.001, levels > 0 else { (p.sharp, p.sharpCell) = texture(c, 1, inset: 0.5); return p }
        // Between two versions the squares of the blurs are what mixes evenly.
        let step = 2 * log2(sigma / first), l = Int(step.rounded(.down)).clamped(-1, levels - 1)
        let low = l < 0 ? 0 : first * first * pow(2, Double(l)), high = first * first * pow(2, Double(l + 1))
        let part = l == levels - 1 ? 0 : ((sigma * sigma - low) / (high - low)).clamped(0, 1)
        if l < 0 { (p.sharp, p.sharpCell) = texture(c, 1 - part, inset: 0.5) } else { (p.soft, p.softCell) = texture(softCells[which][l * count + i], 1 - part, inset: 0.5) }
        if part > 0 { (p.softer, p.softerCell) = texture(softCells[which][(l + 1) * count + i], part, inset: 0.5) }
        return p
    }
}

/// The GPU's side of text and shapes: colors coverage pictures and puts them where they belong.
final class InkPainter: @unchecked Sendable {
    static let shared = Result { try InkPainter(GPU.shared.device) }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let letters: [MTLRenderPipelineState], signs: [MTLRenderPipelineState]
    private let boxes: MTLRenderPipelineState, under: MTLRenderPipelineState, shape: MTLRenderPipelineState
    static let full = CommandError("There is not enough memory to draw this text or shape. Make it smaller.")

    private init(_ d: MTLDevice) throws {
        device = d
        guard let q = d.makeCommandQueue() else { throw InkPainter.full }
        queue = q
        let library = try d.makeLibrary(source: InkPainter.source, options: GPU.options)
        /// `layered` pipelines also note what fills, outlines and boxes cover, for `fs_under`.
        func pipeline(_ vertex: String, _ fragment: String, layered: Bool = false, over: MTLBlendFactor?, joined: Bool = false) throws -> MTLRenderPipelineState {
            let p = MTLRenderPipelineDescriptor(), set = MTLFunctionConstantValues()
            var on = layered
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
                // Where two of them lie over each other there is no more than the stronger one.
                if joined, i == 1 { a.rgbBlendOperation = .max }
            }
            return try d.makeRenderPipelineState(descriptor: p)
        }
        letters = try [false, true].map { try pipeline("vs_place", "fs_letters", layered: $0, over: .oneMinusSourceAlpha) }
        signs = try [false, true].map { try pipeline("vs_place", "fs_signs", layered: $0, over: .oneMinusSourceAlpha) }
        boxes = try pipeline("vs_place", "fs_box", layered: true, over: .oneMinusSourceAlpha, joined: true)
        under = try pipeline("vs_whole", "fs_under", over: .one)
        shape = try pipeline("vs_whole", "fs_shape", over: nil)
    }

    /// A texture that reads what the CPU drew right where it is, without a copy.
    func texture(_ m: InkSheet.Memory) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: m.format, width: m.size.x, height: m.size.y, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = m.buffer.makeTexture(descriptor: d, offset: 0, bytesPerRow: m.row) else { throw InkPainter.full }
        return t
    }

    /// Coverage over a whole picture, one texture for each of these; nil where there is nothing to draw. Contexts have
    /// (0, 0) at the top left, y down, and fill with white. Every one of them is one strip of the picture, and strips are drawn at the same time.
    func masks(_ w: Int, _ h: Int, _ draw: [((CGContext) -> Void)?]) throws -> [MTLTexture?] {
        let step = device.minimumLinearTextureAlignment(for: .r8Unorm), row = (w + step - 1) / step * step
        let memory = try draw.map { d -> InkSheet.Memory? in
            guard d != nil else { return nil }
            guard let b = device.makeBuffer(length: row * h, options: .storageModeShared) else { throw InkPainter.full }
            return InkSheet.Memory(buffer: b, row: row, size: SIMD2(w, h), format: .r8Unorm)
        }
        let strips = max(1, min(8, min(h / 16, w * h / 100_000)))
        func run(_ i: Int) {
            guard let d = draw[i % draw.count], let m = memory[i % draw.count] else { return }
            let top = h * (i / draw.count) / strips, bottom = h * (i / draw.count + 1) / strips
            guard let g = CGContext(data: m.buffer.contents() + top * row, width: w, height: bottom - top, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            g.translateBy(x: 0, y: CGFloat(bottom))
            g.scaleBy(x: 1, y: -1)
            g.setFillColor(gray: 1, alpha: 1)
            d(g)
        }
        let jobs = strips * draw.count
        if strips == 1 { (0..<jobs).forEach(run) } else { DispatchQueue.concurrentPerform(iterations: jobs, execute: run) }
        return try memory.map { try $0.map(texture) }
    }

    /// Blurred copies. They are finished when this returns, so any queue can use them.
    func blurred(_ list: [InkSheet.Memory], sigma: Double) throws -> [MTLTexture] {
        guard !list.isEmpty else { return [] }
        let g = MPSImageGaussianBlur(device: device, sigma: Float(sigma))
        g.edgeMode = .zero
        return try LostFrame.again {
            guard let c = queue.makeCommandBuffer() else { throw InkPainter.full }
            let out = try list.map { m -> MTLTexture in
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: m.format == .r8Unorm ? .r16Float : .rgba16Float, width: m.size.x, height: m.size.y, mipmapped: false)
                d.usage = [.shaderRead, .shaderWrite]
                d.storageMode = .private
                guard let t = device.makeTexture(descriptor: d) else { throw InkPainter.full }
                g.encode(commandBuffer: c, sourceTexture: try texture(m), destinationTexture: t)
                return t
            }
            c.commit()
            c.waitUntilCompleted()
            if let e = c.error { throw LostFrame.reason(e) }
            return out
        }
    }

    /// Sprites that are drawn from one sheet.
    struct Group { let sheet: InkSheet; var letters: [InkPlace] = []; var signs: [InkPlace] = []; var boxes: [InkPlace] = [] }

    /// Draws sprites: fills over outlines over boxes, whatever order they come in.
    /// - Parameters:
    ///   - layered: there are outlines or boxes.
    ///   - most: sprites farther out than this many pixels are cut off.
    func paint(_ groups: [Group], _ colors: InkColors, width: Int, height: Int, density: Double, layered: Bool, most: Double = .infinity, _ ctx: FrameContext) -> Picture {
        var out: Float = 2
        for g in groups { for p in g.letters + g.signs + g.boxes { let r = p.reach; out = max(out, -r.x, -r.y, r.z - Float(width), r.w - Float(height)) } }
        let margin = InkPainter.margin(min(Double(out), most), width, height)
        let w = width + 2 * margin, h = height + 2 * margin
        let picture = Picture(tex: ctx.pool.take(w, h), width: width, height: height, margin: margin, scale: density)
        var k = colors
        k.frame = SIMD4(Float(w), Float(h), Float(margin), colors.frame.w)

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
        let kind = layered ? 1 : 0
        let draws = groups.map { ($0.boxes, boxes, InkSheet.Plane.fill, $0.sheet) } + groups.map { ($0.letters, letters[kind], .fill, $0.sheet) } + groups.map { ($0.signs, signs[kind], .signs, $0.sheet) }
        for (sprites, state, plane, sheet) in draws {
            guard !sprites.isEmpty, let sharp = sheet.sharp[plane.rawValue], let b = device.makeBuffer(bytes: sprites, length: MemoryLayout<InkPlace>.stride * sprites.count, options: .storageModeShared) else { continue }
            let soft = sheet.soft[plane.rawValue] ?? sharp, line = plane == .fill ? 1 : plane.rawValue
            e.setRenderPipelineState(state)
            e.setVertexBuffer(b, offset: 0, index: 0)
            e.setFragmentBuffer(b, offset: 0, index: 0)
            e.setFragmentTexture(sharp, index: 0)
            e.setFragmentTexture(soft, index: 1)
            e.setFragmentTexture(sheet.sharp[line] ?? sharp, index: 2)
            e.setFragmentTexture(sheet.soft[line] ?? soft, index: 3)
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
    func paint(fill: MTLTexture?, line: MTLTexture?, _ colors: InkColors, into picture: Picture, _ ctx: FrameContext) {
        var k = colors
        k.frame = SIMD4(fill == nil ? 0 : 1, line == nil ? 0 : 1, Float(picture.margin), 0)
        ctx.draw(shape, into: picture.tex.mtl, label: "shape") { e in
            e.setFragmentBytes(&k, length: MemoryLayout<InkColors>.stride, index: 1)
            e.setFragmentTexture(fill ?? ctx.engine.clear, index: 0)
            e.setFragmentTexture(line ?? ctx.engine.clear, index: 1)
        }
    }

    /// A margin with room for `reach`. It grows in steps, so moving letters don't need a new size of texture for every frame. A multiple of 4:
    /// drawn half or a quarter as large, whole pixels stay whole.
    static func margin(_ reach: Double, _ w: Int, _ h: Int) -> Int {
        var m = 8.0
        while m < reach { m = (m * 1.4 / 8).rounded(.up) * 8 }
        let most = (16384 - max(w, h)) / 2
        return max(1, min(Int(min(reach < 5 ? 4 : m, 16384)), most))
    }

    // MARK: Shaders

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constant bool layered [[function_constant(0)]];

    struct Place { float4 rect, turn, move, sharp, sharpCell, soft, softCell, softer, softerCell, more; };
    struct Colors { float4 frame, a, b, ramp, line, box; };
    struct Whole { float4 at [[position]]; };
    struct Moved { float4 at [[position]]; float2 p; uint i [[flat]]; };
    struct Paint { float4 color [[color(0)]]; float4 cover [[color(1), function_constant(layered)]]; };

    vertex Whole vs_whole(uint v [[vertex_id]]) {
      return { float4(float2((v << 1) & 2, v & 2) * 2.0 - 1.0, 0.0, 1.0) };
    }

    vertex Moved vs_place(uint v [[vertex_id]], uint i [[instance_id]], constant Place* list [[buffer(0)]], constant Colors& k [[buffer(1)]]) {
      constant Place& s = list[i];
      float2 p = mix(s.rect.xy - s.move.w, s.rect.zw + s.move.w, float2(v & 1, v >> 1));
      float2 q = float2x2(s.turn.xy, s.turn.zw) * p + s.move.xy + k.frame.z;
      Moved o;
      o.at = float4(q.x / k.frame.x * 2.0 - 1.0, 1.0 - q.y / k.frame.y * 2.0, 0.0, 1.0);
      o.p = p;
      o.i = i;
      return o;
    }

    constexpr sampler linear_(filter::linear, address::clamp_to_edge);

    /// The sharp picture under one pixel: the exact mean of what the pixel covers, so letters glide without steps and rest without blur.
    /// Its pixels are read in pairs; between two of them the sampler mixes them by their shares. Tiny letters skip some.
    static float4 sharply(texture2d<float> t, float2 p, float4 at, float4 cell, float scale) {
      float2 one = 1.0 / float2(t.get_width(), t.get_height()), u = p * at.z + at.xy;
      float foot = clamp(at.z / scale, 1.0, 15.0);
      float2 lo = u - foot * 0.5, hi = u + foot * 0.5, first = floor(lo);
      int n = int(ceil(foot * 0.5 + 0.5));
      float4 sum = 0.0;
      for (int i = 0; i < n * n; i++) {
        float2 a = first + 2.0 * float2(i % n, i / n);
        float2 l = saturate(min(a + 1.0, hi) - max(a, lo)), r = saturate(min(a + 2.0, hi) - max(a + 1.0, lo)), both = l + r;
        sum += both.x * both.y * t.sample(linear_, clamp(a + 0.5 + r / max(both, 1e-6), cell.xy, cell.zw) * one, level(0));
      }
      return sum / (foot * foot);
    }

    /// A soft picture between its pixels, without corners in the slopes (a cubic B-spline from four samples).
    static float4 softly(texture2d<float> t, float2 p, float4 at, float4 cell) {
      float2 one = 1.0 / float2(t.get_width(), t.get_height()), u = p * at.z + at.xy - 0.5, i = floor(u), f = u - i, g = 1.0 - f;
      float2 a = g * g * g / 6.0, b = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0, d = f * f * f / 6.0, c = 1.0 - a - b - d;
      float2 lo = clamp(i - 0.5 + b / (a + b), cell.xy, cell.zw) * one, hi = clamp(i + 1.5 + d / (c + d), cell.xy, cell.zw) * one;
      float2 m = c + d;
      return mix(mix(t.sample(linear_, lo, level(0)), t.sample(linear_, float2(hi.x, lo.y), level(0)), m.x),
                 mix(t.sample(linear_, float2(lo.x, hi.y), level(0)), t.sample(linear_, hi, level(0)), m.x), m.y);
    }

    static float4 spread(texture2d<float> sharp, texture2d<float> soft, float2 at, constant Place& s) {
      float2 p = at - s.rect.xy;
      float4 c = 0.0;
      if (s.sharp.w > 0.0) c += s.sharp.w * sharply(sharp, p, s.sharp, s.sharpCell, s.more.x);
      if (s.soft.w > 0.0) c += s.soft.w * softly(soft, p, s.soft, s.softCell);
      if (s.softer.w > 0.0) c += s.softer.w * softly(soft, p, s.softer, s.softerCell);
      return c * s.move.z;
    }

    static float4 ink(constant Colors& k, float2 p) { return mix(k.a, k.b, saturate(dot(p, k.ramp.xy) + k.ramp.z)); }

    fragment Paint fs_letters(Moved in [[stage_in]], constant Place* list [[buffer(0)]], constant Colors& k [[buffer(1)]],
                              texture2d<float> sharp [[texture(0)]], texture2d<float> soft [[texture(1)]], texture2d<float> lineSharp [[texture(2)]], texture2d<float> lineSoft [[texture(3)]]) {
      constant Place& s = list[in.i];
      float f = spread(sharp, soft, in.p, s).r;
      Paint o;
      o.color = k.frame.w > 1.5 ? float4(0.0) : ink(k, in.p) * f;
      if (layered) o.cover = float4(f, k.frame.w > 0.5 ? spread(lineSharp, lineSoft, in.p, s).r : f, 0.0, o.color.a);
      return o;
    }

    fragment Paint fs_box(Moved in [[stage_in]], constant Place* list [[buffer(0)]], texture2d<float> sharp [[texture(0)]], texture2d<float> soft [[texture(1)]]) {
      Paint o;
      o.color = 0.0;
      if (layered) o.cover = float4(0.0, 0.0, spread(sharp, soft, in.p, list[in.i]).r, 0.0);
      return o;
    }

    fragment Paint fs_signs(Moved in [[stage_in]], constant Place* list [[buffer(0)]], constant Colors& k [[buffer(1)]], texture2d<float> sharp [[texture(0)]], texture2d<float> soft [[texture(1)]]) {
      float4 c = spread(sharp, soft, in.p, list[in.i]);
      Paint o;
      o.color = c * k.ramp.w;
      if (layered) o.cover = float4(c.a, c.a, 0.0, o.color.a);
      return o;
    }

    /// What lies below the letters: outlines where no letter is, and boxes. Added to the picture, so it leaves out what is hidden.
    fragment float4 fs_under(Whole in [[stage_in]], constant Colors& k [[buffer(1)]], texture2d<float> cover [[texture(0)]]) {
      float4 c = cover.read(uint2(in.at.xy));
      float4 line = (k.frame.w > 1.5 ? ink(k, in.at.xy - k.frame.z) : k.line) * max(0.0, c.y - c.x);
      return line + k.box * c.z * max(0.0, 1.0 - c.a - line.a);
    }

    fragment float4 fs_shape(Whole in [[stage_in]], constant Colors& k [[buffer(1)]], texture2d<float> fill [[texture(0)]], texture2d<float> line [[texture(1)]]) {
      uint2 at = uint2(in.at.xy);
      float4 c = k.frame.x > 0.5 ? ink(k, in.at.xy - k.frame.z) * fill.read(at).r : float4(0.0);
      float4 l = k.frame.y > 0.5 ? k.line * line.read(at).r : float4(0.0);
      return l + c * (1.0 - l.a);
    }
    """
}

private extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), hi) }
}
