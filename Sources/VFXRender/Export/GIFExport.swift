import Accelerate
import Foundation
@preconcurrency import Metal
import VFXCore

/// Animated GIFs: a palette for each scene, a still blue-noise dither (nothing crawls or flickers), and only what changes from
/// frame to frame is stored.
enum GIFExport {
    static func run(_ frames: FrameMaker, to url: URL, _ tick: (Double) throws -> Void) throws {
        let plan = frames.plan, engine = frames.engine, area = plan.width * plan.height
        // Works on as many frames at once as fit into a reasonable amount of memory.
        let batch = max(2, min(24, 160_000_000 / (area * 4), plan.frames))
        let converter = try FrameConverter(.plain8, plan, engine), mapper = try PaletteMapper(engine, plan)
        let pictures = try (0..<batch).map { _ in try PNGExport.texture(plan, engine.gpu.device, .rgba8Unorm) }
        let file = try GIFFile(url, plan.width, plan.height), canvas = GIFCanvas(plan)
        // More colors than this don't fit into the format, together with a clear one.
        let most = plan.quality.pick(64, 128, 255, 255)
        var palette: Palette?, pending: GIFCanvas.Frame?

        for start in stride(from: 0, to: plan.frames, by: batch) {
            let count = min(batch, plan.frames - start), far = Double(start) / Double(plan.frames), share = Double(count) / Double(plan.frames)
            let drawn = DispatchGroup(), gate = Gate()
            func wait(_ to: Double) throws { while drawn.wait(timeout: .now() + 0.1) == .timedOut { try tick(to) }; try gate.wait({}) { () } }
            defer { drawn.wait() }
            for i in 0..<count {
                try tick(far + share * 0.6 * Double(i) / Double(count))
                drawn.enter()
                do {
                    try frames.draw(start + i, {
                        try converter.encode($0, [pictures[i]], $1)
                        try mapper.count(pictures[i], i, $1)
                    }) { if let e = $0 { gate.fail(e) }; drawn.leave() }
                } catch { drawn.leave(); throw error }
            }
            try wait(far + share * 0.6)

            // A palette stays as long as it does the pictures justice.
            var palettes: [Palette] = []
            for scene in Palette.scenes((0..<count).map { mapper.colors(of: $0) }) {
                let own = Palette(scene.colors, most: most)
                if let p = palette, p.error(scene.colors) <= own.error(scene.colors) * 1.35 + 2 { palettes += Array(repeating: p, count: scene.frames) } else {
                    palette = own
                    palettes += Array(repeating: own, count: scene.frames)
                }
            }
            drawn.enter()
            try mapper.map(Array(pictures.prefix(count)), palettes) { if let e = $0 { gate.fail(e) }; drawn.leave() }
            try wait(far + share * 0.7)

            // What changed, one after the other; then all of them are packed at the same time.
            var changed: [GIFCanvas.Frame] = []
            for i in 0..<count {
                let until = GIFExport.clock(start + i + 1, plan.rate), length = until - GIFExport.clock(start + i, plan.rate)
                if let f = canvas.add(mapper.indexes(of: i), palettes[i], delay: length) { changed.append(f) } else if changed.isEmpty { pending?.delay += length } else { changed[changed.count - 1].delay += length }
            }
            try tick(far + share * 0.8)
            let list = changed
            var packed = [Data](repeating: Data(), count: list.count)
            packed.withUnsafeMutableBufferPointer { out in
                nonisolated(unsafe) let out = out
                DispatchQueue.concurrentPerform(iterations: list.count) { out[$0] = LZW.pack(list[$0].indexes, bits: list[$0].palette.bits) }
            }
            // The last frame waits: if the next ones are the same it just stays longer.
            for (f, data) in zip(list, packed) {
                if let p = pending { try file.add(p) }
                pending = f
                pending?.data = data
            }
        }
        if let p = pending { try file.add(p) }
        try file.close()
    }

    /// When a frame starts, in hundredths of a second. Rounding each start instead of each length keeps the speed right on average.
    private static func clock(_ n: Int, _ r: FrameRate) -> Int { Int((r.time(ofFrame: n) * 100).rounded()) }
}

/// The colors of a scene: at most 255.
final class Palette: Sendable {
    /// How often colors are used: averages of small groups of them, weighted for how different they look.
    struct Colors {
        /// Red, green, blue (scaled by `Palette.look`), 1, for each group.
        var points: [Float] = []
        var weights: [Float] = []
        var count: Int { weights.count }
    }

    /// How much a difference in red, green and blue stands out. Distances are measured in these units.
    static let look = SIMD3<Float>(0.8, 1.15, 0.65)

    let colors: [SIMD3<UInt8>]
    /// Bits for an index, with one more color for "clear".
    let bits: Int

    /// Splits the colors where they vary most, then moves each palette color to the middle of what it stands for.
    init(_ c: Colors, most: Int) {
        var boxes = [Box(Array(0..<c.count), c)]
        while boxes.count < min(most, c.count) {
            guard let i = boxes.indices.max(by: { boxes[$0].spread < boxes[$1].spread }), boxes[i].spread > 0, let (a, b) = boxes[i].split(c) else { break }
            boxes[i] = a
            boxes.append(b)
        }
        var centers = boxes.map(\.center)
        for _ in 0..<4 {
            var sum = [SIMD4<Float>](repeating: .zero, count: centers.count)
            for (i, n) in Palette.nearest(c, centers).enumerated() {
                let w = c.weights[i]
                sum[n.index] += SIMD4(c.points[i * 4] * w, c.points[i * 4 + 1] * w, c.points[i * 4 + 2] * w, w)
            }
            for (k, s) in sum.enumerated() where s.w > 0 { centers[k] = SIMD3(s.x, s.y, s.z) / s.w }
        }
        colors = centers.map { v in
            let x = (v / Palette.look).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255)).rounded(.toNearestOrAwayFromZero)
            return SIMD3(UInt8(x.x), UInt8(x.y), UInt8(x.z))
        }
        var b = 2
        while 1 << b < colors.count + 1 { b += 1 }
        bits = b
    }

    /// The average squared distance between colors and the nearest one in the palette.
    func error(_ c: Colors) -> Float {
        let near = Palette.nearest(c, colors.map { SIMD3<Float>($0) * Palette.look })
        var sum: Float = 0
        for i in 0..<c.count { sum += near[i].distance * c.weights[i] }
        return sum / max(1e-6, vDSP.sum(c.weights))
    }

    /// The nearest of `centers` for each color, all at once as a product of two matrices.
    private static func nearest(_ c: Colors, _ centers: [SIMD3<Float>]) -> [(index: Int, distance: Float)] {
        let n = c.count, k = centers.count
        guard n > 0, k > 0 else { return [] }
        // |p - c|² without its |p|² part, which is the same for every center.
        var side = [Float](repeating: 0, count: 4 * k)
        for (i, v) in centers.enumerated() { side[i] = -2 * v.x; side[k + i] = -2 * v.y; side[2 * k + i] = -2 * v.z; side[3 * k + i] = (v * v).sum() }
        var all = [Float](repeating: 0, count: n * k)
        vDSP_mmul(c.points, 1, side, 1, &all, 1, vDSP_Length(n), vDSP_Length(k), 4)
        return all.withUnsafeBufferPointer { a in
            (0..<n).map { i in
                var least: Float = 0, at: vDSP_Length = 0
                if let p = a.baseAddress { vDSP_minvi(p + i * k, 1, &least, &at, vDSP_Length(k)) }
                let x = c.points[i * 4], y = c.points[i * 4 + 1], z = c.points[i * 4 + 2]
                return (Int(at), max(0, least + x * x + y * y + z * z))
            }
        }
    }

    /// Some of the colors, and how much they vary.
    private struct Box {
        let members: [Int]
        let center: SIMD3<Float>
        let spread: Float
        private let axis: Int

        init(_ m: [Int], _ c: Colors) {
            members = m
            var sum = SIMD3<Float>.zero, square = SIMD3<Float>.zero, total: Float = 0
            for i in m {
                let v = SIMD3(c.points[i * 4], c.points[i * 4 + 1], c.points[i * 4 + 2]), w = c.weights[i]
                sum += v * w; square += v * v * w; total += w
            }
            center = sum / max(total, 1e-9)
            let vary = square - center * center * total
            axis = vary.x > vary.y ? (vary.x > vary.z ? 0 : 2) : (vary.y > vary.z ? 1 : 2)
            spread = m.count > 1 ? max(0, vary.sum()) : 0
        }

        func split(_ c: Colors) -> (Box, Box)? {
            let low = members.filter { c.points[$0 * 4 + axis] <= center[axis] }, high = members.filter { c.points[$0 * 4 + axis] > center[axis] }
            return low.isEmpty || high.isEmpty ? nil : (Box(low, c), Box(high, c))
        }
    }

    /// Neighboring frames that use the same colors, put together.
    static func scenes(_ frames: [Colors]) -> [(colors: Colors, frames: Int)] {
        var out: [(colors: Colors, frames: Int)] = []
        for f in frames {
            if let last = out.last, likeness(last.colors, f) > 0.6 { out[out.count - 1] = (merged(last.colors, f), last.frames + 1) } else { out.append((f, 1)) }
        }
        return out
    }

    private static func cells(_ c: Colors) -> [Int: Float] {
        var out: [Int: Float] = [:], total: Float = 0
        for i in 0..<c.count {
            let v = SIMD3(c.points[i * 4], c.points[i * 4 + 1], c.points[i * 4 + 2]) / look
            out[Int(v.x) / 32 * 64 + Int(v.y) / 32 * 8 + Int(v.z) / 32, default: 0] += c.weights[i]
            total += c.weights[i]
        }
        return out.mapValues { $0 / max(total, 1e-9) }
    }

    /// How much of the colors two frames share, 0…1.
    private static func likeness(_ a: Colors, _ b: Colors) -> Float {
        let y = cells(b)
        return cells(a).reduce(0) { $0 + min($1.value, y[$1.key] ?? 0) }
    }

    private static func merged(_ a: Colors, _ b: Colors) -> Colors { Colors(points: a.points + b.points, weights: a.weights + b.weights) }
}

/// The parts of GIF making that run on the GPU: counting colors, and finding the palette color for each pixel.
final class PaletteMapper {
    private struct Uniforms { var count: UInt32 = 0, width: UInt32 = 0, tries: UInt32 = 12, close: Float = 1.5; var look = SIMD4<Float>.zero }

    private let engine: RenderEngine
    private let area: Int
    private let width: Int
    private let counting: MTLComputePipelineState, mapping: MTLComputePipelineState
    private var tables: [MTLBuffer] = [], maps: [MTLBuffer] = []
    /// Colors that share the upper five bits of each channel are counted together.
    private static let cells = 32 * 32 * 32

    init(_ engine: RenderEngine, _ plan: ExportPlan) throws {
        self.engine = engine
        area = plan.width * plan.height
        width = plan.width
        let d = engine.gpu.device, lib = try PaletteMapper.library.get()
        guard let a = lib.makeFunction(name: "countColors"), let b = lib.makeFunction(name: "toPalette") else { throw CommandError("The GIF shaders are incomplete.") }
        counting = try d.makeComputePipelineState(function: a)
        mapping = try d.makeComputePipelineState(function: b)
    }

    private static let library = Result { try GPU.shared.device.makeLibrary(source: source, options: nil) }

    private func buffer(_ i: Int, _ list: inout [MTLBuffer], _ bytes: Int) throws -> MTLBuffer {
        while list.count <= i {
            guard let b = engine.gpu.device.makeBuffer(length: bytes, options: .storageModeShared) else { throw CommandError("The export ran out of video memory. Export smaller.") }
            list.append(b)
        }
        return list[i]
    }

    private func run(_ c: MTLCommandBuffer, _ p: MTLComputePipelineState, _ t: MTLTexture, _ set: (MTLComputeCommandEncoder) -> Void) {
        guard let e = c.makeComputeCommandEncoder() else { return }
        e.setComputePipelineState(p)
        e.setTexture(t, index: 0)
        set(e)
        let side = p.threadExecutionWidth
        e.dispatchThreads(MTLSize(width: t.width, height: t.height, depth: 1), threadsPerThreadgroup: MTLSize(width: side, height: max(1, p.maxTotalThreadsPerThreadgroup / side), depth: 1))
        e.endEncoding()
    }

    /// Adds the counting of a picture's colors to a command buffer.
    func count(_ t: MTLTexture, _ i: Int, _ c: MTLCommandBuffer) throws {
        let table = try buffer(i, &tables, PaletteMapper.cells * 16)
        if let b = c.makeBlitCommandEncoder() { b.fill(buffer: table, range: 0..<table.length, value: 0); b.endEncoding() }
        run(c, counting, t) { $0.setBuffer(table, offset: 0, index: 0) }
    }

    /// What was counted.
    func colors(of i: Int) -> Palette.Colors {
        let p = tables[i].contents().bindMemory(to: SIMD4<UInt32>.self, capacity: PaletteMapper.cells)
        var out = Palette.Colors()
        for k in 0..<PaletteMapper.cells where p[k].w > 0 {
            let n = Float(p[k].w), v = SIMD3(Float(p[k].x), Float(p[k].y), Float(p[k].z)) / n * Palette.look
            out.points += [v.x, v.y, v.z, 1]
            // Small things matter more than their area, or a plain background would take all the colors.
            out.weights.append(pow(n, 0.7))
        }
        return out
    }

    /// Finds the palette index of every pixel of some pictures.
    func map(_ pictures: [MTLTexture], _ palettes: [Palette], done: @escaping @Sendable (Error?) -> Void) throws {
        guard let c = engine.queue.makeCommandBuffer() else { throw CommandError("The graphics processor is not available.") }
        for (i, t) in pictures.enumerated() {
            let out = try buffer(i, &maps, area), p = palettes[i]
            var u = Uniforms(count: UInt32(p.colors.count), width: UInt32(width), look: SIMD4(Palette.look, 0))
            // The colors as distances are measured, and how light each one is.
            var list = p.colors.map { x in SIMD4(SIMD3<Float>(x) * Palette.look, Float(x.x) * 0.2126 + Float(x.y) * 0.7152 + Float(x.z) * 0.0722) }
            run(c, mapping, t) { e in
                e.setTexture(engine.blueNoise, index: 1)
                e.setBuffer(out, offset: 0, index: 0)
                e.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
                e.setBytes(&list, length: list.count * 16, index: 2)
            }
        }
        c.addCompletedHandler { done($0.error.map { LostFrame.reason($0, "a frame") }) }
        c.commit()
    }

    func indexes(of i: Int) -> UnsafeBufferPointer<UInt8> { UnsafeBufferPointer(start: maps[i].contents().bindMemory(to: UInt8.self, capacity: area), count: area) }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    kernel void countColors(texture2d<float, access::read> t [[texture(0)]], device atomic_uint* table [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
      float4 c = t.read(id);
      if (c.a < 0.5) return;
      uint3 v = uint3(c.rgb * 255.0 + 0.5);
      uint k = ((v.r >> 3) * 1024 + (v.g >> 3) * 32 + (v.b >> 3)) * 4;
      for (int i = 0; i < 3; i++) atomic_fetch_add_explicit(&table[k + i], v[i], memory_order_relaxed);
      atomic_fetch_add_explicit(&table[k + 3], 1, memory_order_relaxed);
    }

    struct U { uint count, width, tries; float close; float4 look; };

    static uint nearest(float3 c, constant float4* colors, uint n) {
      float best = 1e20; uint at = 0;
      for (uint i = 0; i < n; i++) { float3 d = colors[i].xyz - c; float e = dot(d, d); if (e < best) { best = e; at = i; } }
      return at;
    }

    // Pattern dithering: finds a dozen palette colors whose average is the wanted color, sorts them from dark to light and takes
    // the one the noise points at. Every pixel stands for itself, so a still picture stays still.
    kernel void toPalette(texture2d<float, access::read> t [[texture(0)]], texture2d<float, access::read> noise [[texture(1)]], device uchar* out [[buffer(0)]],
                          constant U& u [[buffer(1)]], constant float4* colors [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
      float4 c = t.read(id);
      device uchar& result = out[id.y * u.width + id.x];
      if (c.a < 0.5) { result = uchar(u.count); return; }
      float3 want = c.rgb * 255.0 * u.look.xyz, miss = 0.0;
      uint list[16];
      for (uint i = 0; i < u.tries; i++) {
        uint k = nearest(want + miss, colors, u.count);
        float3 off = want - colors[k].xyz;
        if (i == 0 && length(off) < u.close) { result = uchar(k); return; }
        miss += off;
        uint j = i;
        while (j > 0 && colors[list[j - 1]].w > colors[k].w) { list[j] = list[j - 1]; j--; }
        list[j] = k;
      }
      result = uchar(list[min(u.tries - 1, uint(noise.read(id & 127).r * float(u.tries)))]);
    }
    """
}

/// What a viewer of the GIF sees so far, to store only what changes.
final class GIFCanvas {
    struct Frame {
        var x = 0, y = 0, width = 0, height = 0
        var indexes: [UInt8]
        var palette: Palette
        /// Hundredths of a second.
        var delay: Int
        var clear: Bool
        var data = Data()
    }

    private let width: Int, height: Int
    private let transparent: Bool
    /// How far a color may be from the one already there to leave it: small files at the lower qualities.
    private let slack: Int
    private var shown: [SIMD4<UInt8>]
    private var isFirst = true

    init(_ p: ExportPlan) {
        width = p.width; height = p.height
        transparent = p.transparent
        slack = p.quality.pick(14, 9, 5, 0)
        shown = [SIMD4<UInt8>](repeating: .zero, count: p.width * p.height)
    }

    /// The part of a picture that differs from what is there; nil when nothing does.
    func add(_ indexes: UnsafeBufferPointer<UInt8>, _ palette: Palette, delay: Int) -> Frame? {
        let clear = UInt8(palette.colors.count), colors = palette.colors.map { SIMD4($0, 255) } + [.zero]
        let w = width, h = height
        var out = [UInt8](repeating: clear, count: w * h)
        var left = w, right = -1, top = h, bottom = -1
        // A see-through GIF starts each frame from nothing, because a pixel can't be made clear again.
        if transparent {
            var same = !isFirst
            for y in 0..<h { for x in 0..<w {
                let i = y * w + x, k = indexes[i], c = colors[Int(k)]
                if shown[i] != c { same = false; shown[i] = c }
                guard k != clear else { continue }
                out[i] = k
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = y
            } }
            if same { return nil }
            if right < 0 { left = 0; right = 0; top = 0; bottom = 0 }
        } else {
            let slack = isFirst ? -1 : self.slack
            shown.withUnsafeMutableBufferPointer { shown in
                for y in 0..<h { for x in 0..<w {
                    let i = y * w + x, k = indexes[i], c = colors[Int(k)], s = shown[i]
                    if slack >= 0 {
                        if s == c { continue }
                        let r = abs(Int(s.x) - Int(c.x)), g = abs(Int(s.y) - Int(c.y)), b = abs(Int(s.z) - Int(c.z))
                        if r + 2 * g + b <= slack { continue }
                    }
                    shown[i] = c
                    out[i] = k
                    left = min(left, x); right = max(right, x); top = min(top, y); bottom = y
                } }
            }
            if right < 0 { return nil }
        }
        isFirst = false
        let fw = right - left + 1, fh = bottom - top + 1
        if fw < w || fh < h {
            var part: [UInt8] = []
            part.reserveCapacity(fw * fh)
            for y in top...bottom { part += out[(y * w + left)...(y * w + right)] }
            out = part
        }
        return Frame(x: left, y: top, width: fw, height: fh, indexes: out, palette: palette, delay: delay, clear: transparent)
    }
}

/// The compression GIFs use.
enum LZW {
    static func pack(_ x: [UInt8], bits: Int) -> Data {
        var out = Data(), block: [UInt8] = []
        out.reserveCapacity(x.count / 2)
        block.reserveCapacity(255)
        out.append(UInt8(bits))
        var buffer: UInt32 = 0, held = 0
        func put(_ code: Int, _ size: Int) {
            buffer |= UInt32(code) << UInt32(held)
            held += size
            while held >= 8 {
                block.append(UInt8(truncatingIfNeeded: buffer))
                buffer >>= 8
                held -= 8
                if block.count == 255 { out.append(255); out.append(contentsOf: block); block.removeAll(keepingCapacity: true) }
            }
        }
        // A hash table from (what came before, the next pixel) to a code.
        let start = 1 << bits, slots = 8192
        var keys = [Int32](repeating: -1, count: slots), codes = [Int32](repeating: 0, count: slots)
        var size = bits + 1, next = start + 2
        put(start, size)
        guard var before = x.first.map({ Int($0) }) else { put(start + 1, size); return out }
        keys.withUnsafeMutableBufferPointer { keys in codes.withUnsafeMutableBufferPointer { codes in x.withUnsafeBufferPointer { x in
            for i in 1..<max(1, x.count) {
                let c = Int(x[i]), key = Int32(before << 8 | c)
                var s = (before &* 31 ^ c &* 419) & (slots - 1)
                while keys[s] != -1, keys[s] != key { s = (s + 1) & (slots - 1) }
                if keys[s] == key { before = Int(codes[s]); continue }
                put(before, size)
                before = c
                if next < 4096 {
                    keys[s] = key
                    codes[s] = Int32(next)
                    if next == 1 << size { size += 1 }
                    next += 1
                } else {
                    put(start, size)
                    keys.update(repeating: -1)
                    size = bits + 1
                    next = start + 2
                }
            }
        } } }
        put(before, size)
        put(start + 1, size)
        if held > 0 { put(0, 8 - held) }
        if !block.isEmpty { out.append(UInt8(block.count)); out.append(contentsOf: block) }
        out.append(0)
        return out
    }
}

/// Writes the parts of a GIF in order.
final class GIFFile {
    private let handle: FileHandle
    private var global: Palette?
    private let width: Int, height: Int

    init(_ url: URL, _ width: Int, _ height: Int) throws {
        self.width = width; self.height = height
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteNoPermission) }
        handle = try FileHandle(forWritingTo: url)
    }

    deinit { try? handle.close() }

    func add(_ f: GIFCanvas.Frame) throws {
        var d = Data()
        func bytes(_ b: UInt8...) { d.append(contentsOf: b) }
        func words(_ v: Int...) { for x in v { bytes(UInt8(x & 255), UInt8(x >> 8 & 255)) } }
        func table(_ p: Palette) {
            for c in p.colors { bytes(c.x, c.y, c.z) }
            d.append(Data(count: 3 * ((1 << p.bits) - p.colors.count)))
        }
        if global == nil {
            // The first palette is for the whole file; the word NETSCAPE makes it repeat forever.
            global = f.palette
            d.append(contentsOf: "GIF89a".utf8)
            words(width, height)
            bytes(0xF0 | UInt8(f.palette.bits - 1), 0, 0)
            table(f.palette)
            bytes(0x21, 0xFF, 11)
            d.append(contentsOf: "NETSCAPE2.0".utf8)
            bytes(3, 1, 0, 0, 0)
        }
        // A see-through picture is cleared after each frame, a solid one stays.
        bytes(0x21, 0xF9, 4, f.clear ? 0b1001 : 0b0101)
        words(min(65535, max(2, f.delay)))
        bytes(UInt8(f.palette.colors.count), 0, 0x2C)
        words(f.x, f.y, f.width, f.height)
        if f.palette === global { bytes(0) } else {
            bytes(0x80 | UInt8(f.palette.bits - 1))
            table(f.palette)
        }
        d.append(f.data)
        try handle.write(contentsOf: d)
    }

    func close() throws {
        try handle.write(contentsOf: [0x3B])
        try handle.close()
    }
}
