import CoreVideo
import EditCore
import Foundation
import Metal
import simd

/// How the camera moved from one frame to the next: what was at `p` is at `grow · turned(p) + shift` now. Counted from the middle of the
/// upright picture, in parts of its width.
struct CameraMove: Sendable, Hashable {
    var x = 0.0, y = 0.0
    /// Radians clockwise, and the logarithm of how much larger everything is.
    var turn = 0.0, grow = 0.0
    /// How much of the picture agrees, 0…1. Close to 0 where nothing could be found, and at a cut.
    var trust = 0.0

    /// Found in a picture as it is stored; the same for the picture as people see it, which can be turned and mirrored.
    /// - Parameter wide: how wide the stored picture is, in widths of the upright one.
    func upright(turns: Int, mirrored: Bool, wide: Double) -> CameraMove {
        var m = self
        for _ in 0..<((turns % 4) + 4) % 4 { (m.x, m.y) = (-m.y, m.x) }
        if mirrored { m.x = -m.x; m.turn = -m.turn }
        m.x *= wide; m.y *= wide
        return m
    }
}

/// Finds how the camera moved between the frames of a video, which it gets one after the other.
///
/// A few hundred small fields of a small picture are looked for in the next one, first roughly, then to a fiftieth of a point. Then the movement
/// is found that most of them agree on, so people walking through don't count. The graphics processor needs one to two milliseconds for it.
final class ShakeFinder {
    /// The longest side of the picture that is looked at, and how many fields there are.
    private static let longest = 640.0, across = 20, down = 12
    /// How far the smallest pictures are laid against each other to begin with, in their points: a fifth of the picture to each side.
    private static let reach = 8

    /// What was sent for a frame.
    struct Sent { fileprivate let fields: MTLBuffer, commands: MTLCommandBuffer, size: SIMD2<Double> }

    /// What the graphics processor reads, until it is done with it. The view goes before the cache that it came from: a finder is gone with its last answer, and a
    /// view that went after that took the whole program with it.
    private final class Used: @unchecked Sendable {
        private var view: CVMetalTexture?, picture: CVPixelBuffer?
        private let cache: CVMetalTextureCache
        init(_ view: CVMetalTexture, _ picture: CVPixelBuffer, _ cache: CVMetalTextureCache) { (self.view, self.picture, self.cache) = (view, picture, cache) }
        func letGo() { view = nil; picture = nil }
    }

    private let tools: Tools, queue = GPUQueue()
    private var cache: CVMetalTextureCache?
    /// The frame before, at several sizes.
    private var before: [MTLTexture] = []
    /// How much each field counts: those that went their own way lately count less. And the movement found last.
    private var habits = [Double](repeating: 1, count: across * down), last = SIMD4(1.0, 0, 0, 0)

    init() throws {
        tools = try ShakeFinder.made.get()
        CVMetalTextureCacheCreate(nil, nil, GPU.shared.device, nil, &cache)
    }

    private struct Tools: @unchecked Sendable { let shrink, soften, halve, search, settle, follow: MTLComputePipelineState }
    private static let made = Result { () throws -> Tools in
        let d = GPU.shared.device, l = try d.makeLibrary(source: source, options: nil)
        func tool(_ n: String) throws -> MTLComputePipelineState {
            guard let f = l.makeFunction(name: n) else { throw CommandError("The camera's movement can't be looked for on this Mac.") }
            return try d.makeComputePipelineState(function: f)
        }
        return Tools(shrink: try tool("shrink"), soften: try tool("soften"), halve: try tool("halve"), search: try tool("search"), settle: try tool("settle"), follow: try tool("follow"))
    }

    // MARK: On the graphics processor

    /// Sends the next frame. Its size is the one people see, before it is turned upright: pixels needn't be square.
    func send(_ b: CVPixelBuffer, width: Int, height: Int) throws -> Sent {
        let device = GPU.shared.device, k = min(1, ShakeFinder.longest / Double(max(width, height, 1)))
        let w = max(48, Int((Double(width) * k).rounded())), h = max(48, Int((Double(height) * k).rounded())), wide = CVPixelBufferGetWidthOfPlane(b, 0)
        func picture(_ w: Int, _ h: Int) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: w, height: h, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
            guard let t = device.makeTexture(descriptor: d) else { throw none }
            return t
        }
        func buffer(_ n: Int, _ o: MTLResourceOptions) throws -> MTLBuffer { guard let b = device.makeBuffer(length: n, options: o) else { throw none }; return b }
        var view: CVMetalTexture?
        guard let cache, CVMetalTextureCacheCreateTextureFromImage(nil, cache, b, nil, .r8Unorm, wide, CVPixelBufferGetHeightOfPlane(b, 0), 0, &view) == kCVReturnSuccess, let v = view, let luma = CVMetalTextureGetTexture(v),
              let c = queue.commands(), let e = c.makeComputeCommandEncoder() else { throw none }
        defer { c.commit() }
        do {
            defer { e.endEncoding() }
            func run(_ p: MTLComputePipelineState, _ w: Int, _ h: Int, _ t: [MTLTexture] = [], _ b: [MTLBuffer] = []) {
                e.setComputePipelineState(p)
                for (i, t) in t.enumerated() { e.setTexture(t, index: i) }
                for (i, b) in b.enumerated() { e.setBuffer(b, offset: 0, index: i) }
                let tw = min(p.threadExecutionWidth, w)
                e.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: tw, height: max(1, min(h, p.maxTotalThreadsPerThreadgroup / p.threadExecutionWidth)), depth: 1))
            }
            var sizes = [try picture(w, h)], n = Int32(max(1, (Double(wide) / Double(w) / 2).rounded(.up)))
            let small = try picture(w, h), fields = try buffer(ShakeFinder.across * ShakeFinder.down * 32, .storageModeShared)
            e.setBytes(&n, length: 4, index: 0)
            run(tools.shrink, w, h, [luma, small])
            run(tools.soften, w, h, [small, sizes[0]])
            while sizes.count < 5 {
                let l = sizes[sizes.count - 1], s = try picture((l.width + 1) / 2, (l.height + 1) / 2)
                run(tools.halve, s.width, s.height, [l, s])
                sizes.append(s)
            }
            if before.count == 5, before[0].width == w, before[0].height == h {
                let side = ShakeFinder.reach * 2 + 1, scores = try buffer(side * side * 4, .storageModePrivate), lead = try buffer(16, .storageModePrivate)
                run(tools.search, side, side, [before[4], sizes[4]], [scores])
                run(tools.settle, 1, 1, [], [scores, lead])
                run(tools.follow, ShakeFinder.across, ShakeFinder.down, Array(before[..<4]) + sizes[..<4], [lead, fields])
            }
            before = sizes
            let used = Used(v, b, cache)
            c.addCompletedHandler { _ in used.letGo() }
            return Sent(fields: fields, commands: c, size: SIMD2(Double(w), Double(h)))
        }
    }

    private var none: CommandError { CommandError("There is no video memory left to find out how the camera moved.") }

    // MARK: What most fields agree on

    /// A field that was looked for: where it was, where it is now, how sure that is in each direction, and how much it counts.
    private struct Field { var from, to: SIMD2<Double>, xx, xy, yy, counts: Double, number: Int }

    /// How the camera moved into this frame. Waits for the graphics processor. Ask for the frames in the order they were sent.
    func result(_ s: Sent) throws -> CameraMove {
        s.commands.waitUntilCompleted()
        if let l = LostFrame([s.commands], "finding out how the camera moved") { throw l }
        let nx = ShakeFinder.across, ny = ShakeFinder.down, found = s.fields.contents().bindMemory(to: SIMD4<Float>.self, capacity: nx * ny * 2)
        // Never surer than an eighth of a point: no scene is flat.
        let most = 1 / (0.12 * 0.12)
        var list: [Field] = []
        for n in 0..<nx * ny where found[n * 2].w > 0.6 {
            let a = found[n * 2], b = found[n * 2 + 1], rest = max(Double(a.z), 1e-7)
            let x = (Double(n % nx) + 0.5) / Double(nx) - 0.5, y = (Double(n / nx) + 0.5) / Double(ny) - 0.5, from = SIMD2(x * (s.size.x - 24), y * (s.size.y - 24))
            let xx = Double(b.x) / rest, xy = Double(b.y) / rest, yy = Double(b.z) / rest
            let det: Double = (xx + most) * (yy + most) - xy * xy, k: Double = most * most / det
            // Who fills half of the picture mostly stands in the middle. The camera's movement shows at the sides.
            let side = pow(x * 2.2, 4), counts = (1 - 0.75 * exp(-4 * side)) * habits[n]
            list.append(Field(from: from, to: from + SIMD2(Double(a.x), Double(a.y)), xx: most - k * (yy + most), xy: k * xy, yy: most - k * (xx + most), counts: counts, number: n))
        }
        guard list.count >= 8 else { habits = habits.map { _ in 1 }; last = SIMD4(1, 0, 0, 0); return CameraMove() }

        // Going on as before, standing still, and what half of the fields do: from there it looks for the movement most agree on.
        var best = attempt(list, last, 6)
        if best.score < 0.85 {
            let x = list.map { $0.to.x - $0.from.x }.sorted()[list.count / 2], y = list.map { $0.to.y - $0.from.y }.sorted()[list.count / 2]
            for a in [attempt(list, SIMD4(1, 0, 0, 0), 24), attempt(list, SIMD4(1, 0, x, y), 6)] where a.score > best.score { best = a }
        }
        for i in habits.indices { habits[i] = min(1, habits[i] + 0.1) }
        for (f, a) in zip(list, best.agree) { habits[f.number] = habits[f.number] * 0.6 + (a > 0.3 ? 0.4 : 0.06) }
        let m = best.move
        last = m
        return CameraMove(x: m.z / s.size.x, y: m.w / s.size.x, turn: atan2(m.y, m.x), grow: log((m.x * m.x + m.y * m.y).squareRoot()), trust: best.score * Double(list.count) / Double(nx * ny))
    }

    /// Gets stricter round by round about who agrees. A movement (a, b, x, y) takes p to (a·p.x − b·p.y + x, b·p.x + a·p.y + y).
    private func attempt(_ l: [Field], _ start: SIMD4<Double>, _ wide: Double) -> (move: SIMD4<Double>, score: Double, agree: [Double]) {
        var m = start, agree = [Double](repeating: 0, count: l.count), size = 0.35 * wide
        func judge() { for i in l.indices { let q = size * size; agree[i] = q / (simd_length_squared(ShakeFinder.moved(l[i].from, m) - l[i].to) + q) } }
        for _ in 0..<14 {
            judge()
            guard let n = ShakeFinder.least(l, agree) else { return (start, 0, agree) }
            let change = n - m
            m = n
            if size <= 0.35, abs(change.z) + abs(change.w) < 1e-4 { break }
            size = max(0.35, size / 1.4142)
        }
        size = 0.35
        judge()
        var score = 0.0, all = 0.0
        for i in l.indices { score += agree[i] * l[i].counts; all += l[i].counts }
        return (m, score / max(all, 1e-9), agree)
    }

    private static func moved(_ p: SIMD2<Double>, _ m: SIMD4<Double>) -> SIMD2<Double> { SIMD2(m.x * p.x - m.y * p.y + m.z, m.y * p.x + m.x * p.y + m.w) }

    /// The movement with the least error.
    private static func least(_ l: [Field], _ agree: [Double]) -> SIMD4<Double>? {
        var n = simd_double4x4(), r = SIMD4<Double>.zero
        for i in l.indices {
            let f = l[i], k = agree[i] * agree[i] * f.counts
            // What x and y change by with each of the four numbers.
            let x = SIMD4<Double>(f.from.x, -f.from.y, 1, 0), y = SIMD4<Double>(f.from.y, f.from.x, 0, 1)
            var u = simd_muladd(x, .init(repeating: f.xx), y * f.xy), v = simd_muladd(x, .init(repeating: f.xy), y * f.yy)
            u *= k; v *= k
            for j in 0..<4 { n[j] += u * x[j]; n[j] += v * y[j] }
            r += u * f.to.x; r += v * f.to.y
        }
        let m = n.inverse * r
        return m.x.isFinite && m.y.isFinite && m.z.isFinite && m.w.isFinite && m.x > 0.2 ? m : nil
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    constexpr sampler soft(filter::linear, address::clamp_to_edge);

    kernel void shrink(texture2d<float> a [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant int& n [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
        float2 size = float2(out.get_width(), out.get_height()); float s = 0;
        for (int j = 0; j < n; j++) for (int i = 0; i < n; i++) s += a.sample(soft, (float2(at) + (float2(i, j) + 0.5) / n) / size).r;
        out.write(s / (n * n), at);
    }
    static float four(texture2d<float> a, float2 p, float2 d) {
        return 0.25 * (a.sample(soft, p + d).r + a.sample(soft, p - d).r + a.sample(soft, p + float2(d.x, -d.y)).r + a.sample(soft, p + float2(-d.x, d.y)).r);
    }
    kernel void soften(texture2d<float> a [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
        float2 size = float2(a.get_width(), a.get_height());
        out.write(four(a, (float2(at) + 0.5) / size, 0.5 / size), at);
    }
    kernel void halve(texture2d<float> a [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
        float2 size = float2(a.get_width(), a.get_height());
        out.write(four(a, (float2(at) * 2 + 1) / size, 0.75 / size), at);
    }

    // How badly the smallest pictures lie on each other with every shift, and the shift where they do it best.
    kernel void search(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], device float* out [[buffer(0)]], uint2 at [[thread_position_in_grid]], uint2 grid [[threads_per_grid]]) {
        int2 size = int2(a.get_width(), a.get_height()), d = int2(at) - int2(grid / 2);
        float2 s = float2(size), r = 3 / s; float sum = 0, n = 0;
        for (int y = max(0, -d.y); y < min(size.y, size.y - d.y); y++) for (int x = max(0, -d.x); x < min(size.x, size.x - d.x); x++) {
            float2 p = (float2(x, y) + 0.5) / s, q = (float2(x + d.x, y + d.y) + 0.5) / s;
            float u = a.sample(soft, p).r - four(a, p, r), v = b.sample(soft, q).r - four(b, q, r), e = (p.x - 0.5) * 2.2, w = 1 - 0.75 * exp(-4 * e * e * e * e);
            sum += w * min(abs(u - v), 0.08f); n += w;
        }
        out[at.y * grid.x + at.x] = sum / max(n, 1.0f) + 0.00002 * length(float2(d));
    }
    kernel void settle(device float* scores [[buffer(0)]], device float4* out [[buffer(1)]], uint at [[thread_position_in_grid]]) {
        const int side = 17; int best = 0;
        for (int i = 1; i < side * side; i++) if (scores[i] < scores[best]) best = i;
        out[0] = float4(best % side - side / 2, best / side - side / 2, scores[best], 0);
    }

    // Looks for a field of the picture before (a) in this one (b), from the smallest size to the largest: where its slopes say that it went, again and
    // again, until it stays. Light that changed doesn't matter.
    constant int R = 8, wide = 2 * R + 1;
    static float weight(int x, int y) { float g = 1 - float(x * x + y * y) / float(2 * (R + 1) * (R + 1)); return g * g; }
    kernel void follow(array<texture2d<float>, 4> a [[texture(0)]], array<texture2d<float>, 4> b [[texture(4)]], device float4* lead [[buffer(0)]], device float4* out [[buffer(1)]], uint2 at [[thread_position_in_grid]], uint2 grid [[threads_per_grid]]) {
        float2 full = float2(a[0].get_width(), a[0].get_height()), middle = (float2(at) + 0.5) / float2(grid) * (full - 24) + 12, d = lead[0].xy * 16;
        float3 t[wide * wide], h = 0; float rest = 1, alike = 0, own = 0;
        for (int l = 3; l >= 0; l--) {
            float k = 1.0 / (1 << l), w = 0, square = 0; float2 c = middle * k, one = 1 / float2(a[l].get_width(), a[l].get_height()); float3 mean = 0;
            d *= l == 3 ? k : 2;
            for (int y = -R; y <= R; y++) for (int x = -R; x <= R; x++) {
                float2 p = (c + float2(x, y)) * one, i = float2(one.x, 0), j = float2(0, one.y); float g = weight(x, y);
                float3 v = float3(a[l].sample(soft, p).r, 0.5 * (a[l].sample(soft, p + i).r - a[l].sample(soft, p - i).r), 0.5 * (a[l].sample(soft, p + j).r - a[l].sample(soft, p - j).r));
                t[(y + R) * wide + x + R] = v; mean += v * g; w += g; square += v.x * v.x * g;
            }
            mean /= w; own = max(square / w - mean.x * mean.x, 0.0f); h = 0;
            for (int y = -R; y <= R; y++) for (int x = -R; x <= R; x++) { float2 e = t[(y + R) * wide + x + R].yz - mean.yz; h += weight(x, y) * float3(e.x * e.x, e.x * e.y, e.y * e.y); }
            float easy = 1e-5 * w, det = (h.x + easy) * (h.z + easy) - h.y * h.y;
            for (int n = 0; n < (l == 0 ? 8 : 5); n++) {
                float sum = 0, squares = 0, both = 0; float2 was = 0, is = 0;
                for (int y = -R; y <= R; y++) for (int x = -R; x <= R; x++) {
                    float g = weight(x, y), o = b[l].sample(soft, (c + d + float2(x, y)) * one).r; float3 v = t[(y + R) * wide + x + R];
                    sum += g * o; squares += g * o * o; both += g * o * (v.x - mean.x); was += g * (v.yz - mean.yz) * v.x; is += g * (v.yz - mean.yz) * o;
                }
                sum /= w; float other = max(squares / w - sum * sum, 0.0f), gain = clamp(sqrt((own + 1e-7) / (other + 1e-7)), 0.6f, 1.6f);
                rest = max(own + gain * gain * other - 2 * gain * both / w, 0.0f); alike = both / w / sqrt(max(own * other, 1e-12f));
                float2 r = was - gain * is, go = float2((h.z + easy) * r.x - h.y * r.y, (h.x + easy) * r.y - h.y * r.x) / det; float far = length(go);
                d += far > 3 ? go * 3 / far : go;
                if (far < 0.001) break;
            }
        }
        // Outside of the picture there is nothing to be found, and nothing in a field without a mark on it.
        float2 to = middle + d; bool there = all(to > 4) && all(to < full - 4) && own > 1e-5;
        out[(at.y * grid.x + at.x) * 2] = float4(d, rest, there ? alike : 0);
        out[(at.y * grid.x + at.x) * 2 + 1] = float4(h, own);
    }
    """
}
