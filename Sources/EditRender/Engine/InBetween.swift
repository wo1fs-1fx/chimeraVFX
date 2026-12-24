import EditCore
import Metal
import simd

/// How everything gets from one picture of a video to the next, for new pictures between them (`Clip.SlowMotion.opticalFlow`).
///
/// It is found once for each pair, there and back, in small pictures from coarse to fine: 3 to 6 ms on an M4 Max. Every moment between the two
/// then takes 1.5 ms in 1080p: all spots go their part of the way, and each pixel of the new picture is fetched from both pictures along the way
/// that fits it best, or from the one that shows it where something was covered.
final class Ways {
    fileprivate let key: Int
    /// What they are measured in: the size of the pictures they were found in.
    fileprivate let size: SIMD2<Float>
    fileprivate let there: Tex, back: Tex
    /// How the camera moves, there and back, and whether there is a cut between the two.
    fileprivate let plan: MTLBuffer
    /// The frame that needed them last (`WayMemory.frame`).
    fileprivate var frame = 0
    fileprivate init(key: Int, size: SIMD2<Float>, there: Tex, back: Tex, plan: MTLBuffer) { self.key = key; self.size = size; self.there = there; self.back = back; self.plan = plan }

    /// The longest side of the small pictures. Smaller ones miss thin things, larger ones cost more and find no more.
    fileprivate static let longest = 960.0
}

/// The ways found last. Played at 40 % each pair is needed two or three times, and effects that look at other moments need several at once.
final class WayMemory {
    fileprivate var list: [Ways] = []
    /// Counts the frames that are drawn.
    fileprivate var frame = 0
    /// Where spots arrive. Frames are drawn one after the other, so one is enough.
    fileprivate var arrivals: MTLBuffer?
    /// Called for every frame. Ways that weren't needed for a few of them go: they take 8 MB each.
    func tick() { frame += 1; list.removeAll { frame - $0.frame > 2 } }
    func clear() { list = []; arrivals = nil }
    /// For tests.
    var count: Int { list.count }
}

/// The compiled shaders. On a new Mac the first who needs them waits about a third of a second; `GPU.prepare` does that ahead.
final class WayTools: @unchecked Sendable {
    static let shared = WayTools(GPU.shared.device)
    private let steps: [String: MTLComputePipelineState]
    private init(_ d: MTLDevice) {
        do {
            let l = try d.makeLibrary(source: InBetweenShaders.source, options: GPU.options)
            steps = try Dictionary(uniqueKeysWithValues: l.functionNames.map { ($0, try d.makeComputePipelineState(function: l.makeFunction(name: $0)!)) })
        } catch { fatalError("The shaders for slow motion did not compile: \(error)") }
    }
    fileprivate subscript(_ name: String) -> MTLComputePipelineState { steps[name]! }
}

private struct WayUniforms { var size: SIMD2<Float>, level: Float = 0, round: Float = 0, part: Float = 0, jump: Float = 0, step: Float = 0 }

/// Records the steps, one after the other.
private struct WaySteps {
    let encoder: MTLComputeCommandEncoder, tools = WayTools.shared
    func callAsFunction(_ name: String, _ textures: [MTLTexture], _ u: WayUniforms, _ size: (w: Int, h: Int), _ buffer: MTLBuffer? = nil, _ offset: Int = 0) {
        let p = tools[name]
        var u = u
        encoder.setComputePipelineState(p)
        for (i, t) in textures.enumerated() { encoder.setTexture(t, index: i) }
        encoder.setBytes(&u, length: MemoryLayout<WayUniforms>.stride, index: 0)
        if let buffer { encoder.setBuffer(buffer, offset: offset, index: 1) }
        // In small groups: some spots take much longer than others, and a group is done when its last one is.
        encoder.dispatchThreads(MTLSizeMake(size.w, size.h, 1), threadsPerThreadgroup: size.h == 1 ? MTLSizeMake(p.threadExecutionWidth, 1, 1) : MTLSizeMake(8, 8, 1))
    }
}

/// What comes after a picture of a video when a moment between the two is shown.
final class Between {
    let next: SourceFrame, part: Double
    /// How everything gets there, and the two pictures that was found in. Without it they are blended.
    var found: (ways: Ways, pictures: (Tex, Tex))?
    init(_ next: SourceFrame, _ part: Double) { self.next = next; self.part = part }
}

extension FrameContext {
    /// What a video clip shows at a moment: the time of its picture, and where it doesn't repeat pictures and is between two of them, the time of
    /// the next one and how far on the way to it the moment is.
    func moment(of clip: Clip, _ item: MediaItem, _ comp: Comp, at t: Double) -> (now: Double, next: Double?, part: Double) {
        evaluator(comp).moment(of: clip, at: t, frame: stride ?? comp.frame, filling: filling, aside: aside) { engine.media?.way(item, project: project.id, at: $0) }
    }
    func strides(of clip: Clip, _ comp: Comp, at t: Double) -> [Double] { evaluator(comp).strides(of: clip, at: t, frame: stride ?? comp.frame) }

    /// What a clip shows between its pictures: what was chosen for it, or for the composition it is in where that is played slowly.
    func slowMotion(of clip: Clip) -> SlowMotion { clip.slowMotion == .repeatFrames ? filling : clip.slowMotion }
}

extension Evaluator {
    /// The same for whoever knows the times of the pictures: `way` tells where a time is between two of them. `filling` is what is shown there when
    /// nothing was chosen for the clip. `aside`: the moment is not a frame of the composition but one between two.
    func moment(of clip: Clip, at t: Double, frame: Double, filling: SlowMotion = .repeatFrames, aside: Bool = false, way: (Double) -> (next: Double, part: Double, rate: Double)?) -> (now: Double, next: Double?, part: Double) {
        let now = pictureTime(clip, at: t)
        guard clip.slowMotion != .repeatFrames || filling != .repeatFrames, let way = way(now) else { return (now, nil, 0) }
        let steps = strides(of: clip, at: t, frame: frame)
        // Where it stands still it is one picture as it was taken.
        if !steps.contains(where: { $0 > 1e-6 }) || steps.contains(where: { $0 < 1e-6 }) { return (way.part > 0.499 ? way.next : now, nil, 0) }
        // At the pace of its pictures each of them shows once, also when they never fall exactly on a frame.
        if !aside, way.rate > 0, steps.allSatisfy({ let n = $0 * way.rate; return n > 0.5 && abs(n - n.rounded()) < 0.01 }) { return (now, nil, 0) }
        if way.part < 0.02 || way.part > 0.98 { return (way.part > 0.5 ? way.next : now, nil, 0) }
        return (now, way.next, way.part)
    }

    /// How far a clip gets in what it plays from frame to frame: with the one before and the one after.
    func strides(of clip: Clip, at t: Double, frame: Double) -> [Double] {
        let now = pictureTime(clip, at: t)
        return [t - frame, t + frame].filter { $0 > -.sameTime && $0 < clip.duration - .sameTime }.map { abs(pictureTime(clip, at: $0) - now) }
    }
}

extension FrameContext {
    /// The ways between two pictures of the same size. `pair` stands for the two.
    func ways(_ a: Tex, _ b: Tex, pair: Int) -> Ways? {
        var h = Hasher()
        // (Quickly drawn pictures are a little other ones.)
        h.combine(pair); h.combine(a.width); h.combine(a.height); h.combine(draft)
        let key = h.finalize(), memory = engine.ways
        if let w = memory.list.first(where: { $0.key == key }) { w.frame = memory.frame; return w }
        let k = min(1, Ways.longest / Double(max(a.width, a.height))), w = Int((Double(a.width) * k).rounded()), h2 = Int((Double(a.height) * k).rounded())
        // A few pixels hold nothing to go by, and coarse pictures of them can't be made.
        guard min(w, h2) >= 32, let plan = pool.numbers(80, .storageModeShared), let e = commands.makeComputeCommandEncoder() else { return nil }
        e.label = "ways"
        defer { e.endEncoding() }
        let step = WaySteps(encoder: e)
        var u = WayUniforms(size: SIMD2(Float(w), Float(h2)))
        func size(_ level: Int) -> (w: Int, h: Int) { (max(1, w >> level), max(1, h2 >> level)) }
        func small(_ t: Tex) -> Tex? {
            let s = pool.take(w, h2, .rgba8Unorm, mips: true)
            // (Without memory it is a single pixel. The frame is given up at its end, and Metal ends the app over a level that isn't there.)
            guard s.mtl.mipmapLevelCount > 4 else { return nil }
            func level(_ l: Int) -> MTLTexture { s.mtl.makeTextureView(pixelFormat: .rgba8Unorm, textureType: .type2D, levels: l..<(l + 1), slices: 0..<1) ?? s.mtl }
            step("reduce", [t.mtl, level(0)], u, size(0))
            for l in 1...4 { step("halve", [level(l - 1), level(l)], u, size(l)) }
            return s
        }
        func find(_ a: Tex, _ b: Tex, _ camera: Int) -> Tex {
            var s = size(4), v = pool.take(s.w, s.h)
            u.level = 4
            step("seek", [a.mtl, b.mtl, v.mtl], u, s)
            for (level, rounds) in [(3, [(4, 1), (2, 1)]), (2, [(8, 1), (4, 1), (2, 0.5)]), (1, [(12, 0.5), (6, 0.5), (3, 0.25)]), (0, [(6, 0.5)])] as [(Int, [(Float, Float)])] {
                s = size(level); u.level = Float(level)
                for (i, r) in rounds.enumerated() {
                    let finer = pool.take(s.w, s.h)
                    u.round = Float(i); u.jump = r.0; u.step = r.1
                    step("follow", [a.mtl, b.mtl, finer.mtl, v.mtl], u, s, plan, camera)
                    v = finer
                }
                if level == 3 { step("camera", [v.mtl], u, (1, 1), plan, camera) }
            }
            return v
        }
        guard let sa = small(a), let sb = small(b) else { return nil }
        let f = find(sa, sb, 0), g = find(sb, sa, 32), s = size(0)
        func sure(_ way: Tex, _ other: Tex) -> Tex { let o = pool.take(s.w, s.h); step("agree", [way.mtl, other.mtl, o.mtl], u, s); return o }
        func filled(_ way: Tex, _ picture: Tex) -> Tex { let o = pool.take(s.w, s.h); step("fill", [way.mtl, picture.mtl, o.mtl], u, s); return o }
        let there = sure(f, g), back = sure(g, f)
        step("judge", [there.mtl, back.mtl, sa.mtl, sb.mtl], u, (1, 1), plan, 64)
        let found = Ways(key: key, size: u.size, there: filled(there, sa), back: filled(back, sb), plan: plan)
        found.frame = memory.frame
        if memory.list.count >= 12 { memory.list.removeFirst() }
        memory.list.append(found)
        return found
    }

    /// The picture `part` of the way from a to b. For masks of two pictures `guide` are those: by them every pixel chooses its way.
    func between(_ a: Tex, _ b: Tex, part: Double, along ways: Ways, guide: (Tex, Tex)? = nil) -> Tex {
        let w = ways.there.width, h = ways.there.height, count = w * h
        // (Without memory one of the two is a single pixel, and the spots of the other would be written behind the end. The frame is given up then.)
        guard ways.back.width == w, ways.back.height == h else { return part < 0.5 ? a : b }
        let out = pool.take(max(a.width, b.width), max(a.height, b.height), guide == nil ? .rgba16Float : .r8Unorm)
        if (engine.ways.arrivals?.length ?? 0) < count * 4 { engine.ways.arrivals = pool.numbers(count * 4, .storageModePrivate) }
        guard let arrivals = engine.ways.arrivals, let e = commands.makeComputeCommandEncoder() else { return part < 0.5 ? a : b }
        e.label = "in between"
        defer { e.endEncoding() }
        let step = WaySteps(encoder: e)
        var u = WayUniforms(size: ways.size)
        func arrived(_ way: Tex, _ part: Double) -> Tex {
            let raw = pool.take(w, h), whole = pool.take(w, h)
            u.part = Float(part)
            step("wipe", [], u, (count, 1), arrivals)
            step("send", [way.mtl], u, (w, h), arrivals)
            step("land", [way.mtl, raw.mtl], u, (w, h), arrivals)
            step("close", [raw.mtl, whole.mtl], u, (w, h))
            return whole
        }
        let fromA = arrived(ways.there, part), fromB = arrived(ways.back, part - 1), guide = guide ?? (a, b)
        u.part = Float(part)
        step("show", [guide.0.mtl, guide.1.mtl, fromA.mtl, fromB.mtl, ways.there.mtl, ways.back.mtl, a.mtl, b.mtl, out.mtl], u, (out.width, out.height), ways.plan, 64)
        return out
    }

    /// The mask that belongs to the picture between two, from their masks. nil where the nearer one has none.
    func between(_ a: Tex?, _ b: Tex?, _ way: Between) throws -> Tex? {
        guard let near = way.part < 0.5 ? a : b else { return nil }
        /// Where nobody is. (As large as the other one: what is blended gets its size from the first.)
        func nobody() -> Tex { let t = pool.take(near.width, near.height, .r8Unorm); clear(t.mtl); return t }
        let a = a ?? nobody(), b = b ?? nobody()
        if let f = way.found { return between(a, b, part: way.part, along: f.ways, guide: f.pictures) }
        func picture(_ t: Tex) -> Picture { Picture(tex: t, width: t.width, height: t.height) }
        return try blend(picture(b), over: picture(a), mix: way.part, mask: nil).tex
    }

    /// The faces of the picture between two. One that is only in one of them stays where it is there.
    static func between(_ a: [FacePlace], _ b: [FacePlace], part: Double, aspect: Double) -> [FacePlace] {
        var left = b
        let both = a.map { f in
            guard let i = left.indices.min(by: { f.distance(left[$0], aspect: aspect) < f.distance(left[$1], aspect: aspect) }), f.distance(left[i], aspect: aspect) < 1.5 else { return f }
            let g = left.remove(at: i)
            func on(_ k: KeyPath<FacePlace, Double>) -> Double { f[keyPath: k] + (g[keyPath: k] - f[keyPath: k]) * part }
            var turn = g.tilt - f.tilt
            turn -= (turn / (2 * .pi)).rounded() * 2 * .pi
            return FacePlace(x: on(\.x), y: on(\.y), across: on(\.across), down: on(\.down), tilt: f.tilt + turn * part)
        }
        return both + left
    }
}
