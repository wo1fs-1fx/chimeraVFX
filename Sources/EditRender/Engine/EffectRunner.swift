import EditCore
import Foundation
import Metal
import simd

/// What an effect is applied to, and when.
struct EffectMoment {
    let clip: Clip
    let comp: Comp
    /// Seconds into the clip.
    let t: Double
    /// 0…1 through the clip or transition.
    let progress: Double
    /// Transitions: how much of that passes while the shutter is open.
    var shutter = 0.0
    /// Transitions: which of the two pictures there are (a clip can come out of nothing, or go away to nothing), and whether other clips show behind them.
    var sides = (from: true, to: true, behind: false)
    let duration: Double
    /// Where `t` counts from, in the composition: the clip's start, or the transition's.
    let zero: Double
    /// For generators on a clip without a picture of its own: where the clip shows (nil is everywhere), and whether this one starts from nothing.
    var ground: (shape: Picture?, empty: Bool)?
    /// For what fills the room around a clip: the frame's middle and size, seen from the clip's picture. nil is a clip in the middle at its own size.
    var view: (middle: Vec2, size: Vec2)?
    var frame: (middle: Vec2, size: Vec2) { view ?? (.zero, comp.size) }
    /// What the clip's crop leaves of its picture: left, top, right, bottom, from 0 to 1.
    var part = SIMD4<Float>(0, 0, 1, 1)
    /// The box around what its masks leave of that.
    var shown = SIMD4<Float>(0, 0, 1, 1)
    /// Seconds in the composition.
    var time: Double { zero + t }
}

/// An effect drawn by Swift code: ChimeraFX looks, cutouts.
public struct CustomCall {
    public let ctx: FrameContext
    public let def: EffectDef
    public let effect: Effect
    public let values: ParamValues
    public let input: Picture
    public let clip: Clip
    public let comp: Comp
    /// Seconds into the clip.
    public let t: Double
    /// The decoded picture the clip started from, when it is a video or an image.
    public let frame: SourceFrame?
}
public typealias CustomEffect = @Sendable (CustomCall) throws -> Picture

struct EngineUniforms {
    var size = SIMD4<Float>.zero, pad = SIMD4<Float>.zero, clock = SIMD4<Float>.zero, state = SIMD4<Float>.zero
    var end = SIMD4<Float>.zero, extra = SIMD4<Float>.zero, room = SIMD4<Float>.zero, beat = SIMD4<Float>.zero, frame = SIMD4<Float>.zero, part = SIMD4<Float>.zero, shown = SIMD4<Float>.zero
}

extension FrameContext {
    /// Runs an effect on a picture. `earlier` draws the effect's input at another time (seconds relative to now).
    func apply(_ effect: Effect, _ def: EffectDef, _ values: ParamValues, to input: Picture, second: Picture? = nil, moment: EffectMoment, covers: Bool, source: SourceFrame?,
               earlier: ((Double) throws -> Picture?)?) throws -> Picture {
        let mix = def.kind == .filter || def.kind == .generator ? (values["mix"] / 100).clamped(0, 1) : 1
        if mix <= 0 && moment.ground?.empty != true { return input }
        // Reference pixels are for a 1080-line frame.
        let px = input.scale * moment.comp.unit
        var pic = input, fade = 0
        if let m = def.margin, !covers {
            let room = m(values), f = moment.frame
            /// As far as the frame's edges.
            func far(_ middle: Double, _ size: Double, _ own: Int) -> Double { (abs(middle) + size / 2) * input.scale - Double(own) / 2 }
            // (Where the picture is as large as the frame, a crop or a mask leaves some of it free all the same.)
            let need = Int(min(2048, room.isInfinite ? max(1, far(f.middle.x, f.size.x, pic.width), far(f.middle.y, f.size.y, pic.height)) : room * px).rounded(.up))
            if need > 0 {
                // A little more than it asks for: there, what is left of its light fades out. Rounded up, so that a glow that grows
                // doesn't need a new size of texture for every frame.
                fade = max(4, need / 7)
                let all = pic.margin - pic.slack + need + fade, step = all > 256 ? 128 : 32
                pic = withMargin(pic, (all + step - 1) / step * step)
                pic.slack = pic.margin - all
            }
        }
        if def.custom {
            guard let run = RenderEngine.custom(def.id) else { throw CommandError("\(def.name) is not available in this build.") }
            return try run(CustomCall(ctx: self, def: def, effect: effect, values: values, input: pic, clip: moment.clip, comp: moment.comp, t: moment.t, frame: source))
        }
        let program = try engine.gpu.program(def)
        if def.foreign { foreign.append(def) }

        // Pictures from other moments.
        let frame = 1 / moment.comp.rate.value
        let was = aside
        defer { aside = was }
        var before: Picture?, last: Picture?, echoes: [Picture] = []
        switch def.memory {
        case .none: break
        case .held(let rate):
            let r = rate(values), dt = r > 0 ? EffectMemory.hold(r, moment.t + effect.ahead) : 0
            guard dt < -.sameTime, let old = try earlier?(dt).map({ resized($0, like: pic) }) else { break }
            guard effect.mask != nil else { pic = old; break }
            // Where a mask keeps the effect away, the picture goes on.
            let made = try run(effect, def, program, values, old, second: nil, moment, mix: mix, before: nil, last: nil, echoes: [], source: source, masked: false)
            return try blend(made, over: pic, mix: 1, mask: coverage(of: effect, moment, pic))
        case .previousFrame:
            before = try earlier?(-frame).map { resized($0, like: pic) } ?? pic
        case .frames(let f):
            // (The same moment is drawn only once.)
            var made: [Double: Picture] = [:]
            for dt in f(values, moment.comp.rate.value, moment.t + effect.ahead).prefix(8) {
                aside = was || def.slows && abs(dt / frame - (dt / frame).rounded()) > 0.01
                let p = try made[dt] ?? earlier?(dt).map { resized($0, like: pic) } ?? pic
                made[dt] = p; echoes.append(p)
            }
        case .feedback(let warmup):
            if let earlier {
                return try feedback(effect, def, program, values, pic, moment, covers: covers, mix: mix, warmup: max(1, min(EffectMemory.longest, warmup(values))), earlier: earlier)
            }
            last = pic
            before = pic
        }
        if def.kind == .generator {
            let made = try run(effect, def, program, values, pic, second: nil, moment, mix: 1, before: before, last: last, echoes: echoes, source: source, masked: false)
            return try lay(made, on: pic, moment, mix: mix, mask: coverage(of: effect, moment, pic))
        }
        return try run(effect, def, program, values, pic, second: second, moment, mix: mix, before: before, last: last, echoes: echoes, source: source, fade: fade)
    }

    /// Lays what a generator made over the clip's picture, inside its shape: rain over footage, a gradient in letters. A solid
    /// is only there to carry generators, so they take its place.
    private func lay(_ made: Picture, on pic: Picture, _ moment: EffectMoment, mix: Double, mask: Tex?) throws -> Picture {
        let empty = moment.ground?.empty ?? false, shape: Picture?
        if let g = moment.ground { shape = g.shape.map { resized($0, like: pic) } } else { shape = moment.clip.kind == .adjustment ? nil : pic }
        if empty, shape == nil, mask == nil, mix >= 1 { return made }
        var out = pic
        out.tex = pool.take(pic.tex.width, pic.tex.height)
        var u = SIMD4<Float>(Float(mix), empty ? 0 : 1, shape == nil ? 0 : 1, mask == nil ? 0 : 1)
        draw(engine.gpu.pipeline("fs_lay"), into: out.tex.mtl, label: "lay") { e in
            e.setFragmentBytes(&u, length: 16, index: 0)
            e.setFragmentTexture(made.tex.mtl, index: 0)
            e.setFragmentTexture(pic.tex.mtl, index: 1)
            e.setFragmentTexture(shape?.tex.mtl ?? engine.clear, index: 2)
            e.setFragmentTexture(mask?.mtl ?? engine.clear, index: 3)
        }
        return out
    }

    /// Where a feedback effect's results are kept, and what has to be the same for one of them to be of use.
    func own(_ effect: Effect, _ def: EffectDef, _ clip: Clip, _ comp: Comp) -> (key: String, mark: Int) {
        var h = Hasher()
        h.combine(fingerprint); h.combine(def.version)
        return ("\(path)\(comp.id)/\(clip.id)/\(effect.id)", h.finalize())
    }

    /// Feedback effects build on their own last frame. When that one isn't at hand (after a jump, or when frames are left out), the
    /// frames in between are made up for first.
    private func feedback(_ effect: Effect, _ def: EffectDef, _ program: EffectProgram, _ values: ParamValues, _ pic: Picture, _ moment: EffectMoment, covers: Bool, mix: Double, warmup: Int,
                          earlier: (Double) throws -> Picture?) throws -> Picture {
        let rate = moment.comp.rate, now = rate.frame(at: moment.t), t = moment.t
        // Right after a cut it goes on from what was before the cut.
        let first = max(-rate.frame(at: effect.ahead), now - warmup)
        let (key, mark) = own(effect, def, moment.clip, moment.comp)
        /// The time a frame before this one was drawn for, when frames are drawn at an even pace.
        func time(_ n: Int) -> Double { t + Double(n - now) / rate.value }
        // While playing, a state of nearly the same size (playback changes its resolution) or from between two frames will do.
        func fits(_ s: FeedbackMemory.State) -> Bool {
            guard s.mark == mark else { return false }
            if draft { return (0.6...1.7).contains(Double(s.picture.width) / Double(max(1, pic.width))) }
            return !s.rough && abs(s.t - time(s.frame)) < .sameTime && s.picture.width == pic.width && s.picture.height == pic.height
        }
        let full: Picture
        if let s = engine.memory.find(key, near: t, { $0.frame == now && abs($0.t - t) < .sameTime && fits($0) }) { full = resized(s.picture, like: pic) } else {
            let old = engine.memory.find(key, near: time(now - 1)) { (first..<max(first + 1, now)).contains($0.frame) && $0.frame < now && fits($0) }
            var state = old.map { resized($0.picture, like: pic) }
            /// What it was made from one frame before.
            var prior = old.flatMap { abs($0.t - time($0.frame)) < .sameTime ? resized($0.input, like: pic) : nil }
            func before(_ dt: Double) throws -> Picture? { try prior ?? earlier(dt - 1 / rate.value).map { resized($0, like: pic) } }
            let e = evaluator(moment.comp)
            var n = old.map { $0.frame + 1 } ?? first
            while n < now {
                let dt = Double(n - now) / rate.value
                let at = EffectMoment(clip: moment.clip, comp: moment.comp, t: t + dt, progress: ((t + dt) / max(moment.duration, 1e-6)).clamped(0, 1), duration: moment.duration, zero: moment.zero)
                let input = try earlier(dt).map { resized($0, like: pic) } ?? pic
                state = try run(effect, def, program, e.values(effect, def, clip: moment.clip, at: at.t), input, moment: at, before: before(dt) ?? input, last: state)
                prior = input
                n += 1
                // Keeps the command buffer from growing without end on long warm-ups.
                if (now - n) % 8 == 0 { flush(wait: false) }
            }
            // The state is kept without the mix, so trails don't fade with it.
            full = try run(effect, def, program, values, pic, moment: moment, before: before(0) ?? pic, last: state)
            engine.memory.put(key, FeedbackMemory.State(frame: now, t: t, picture: full, input: pic, from: old?.t, mark: mark, rough: draft || guesses > 0))
        }
        guard mix < 1 || effect.mask != nil else { return full }
        return try blend(full, over: pic, mix: mix, mask: coverage(of: effect, moment, pic))
    }

    private func run(_ effect: Effect, _ def: EffectDef, _ program: EffectProgram, _ values: ParamValues, _ pic: Picture, moment: EffectMoment, before: Picture?, last: Picture?) throws -> Picture {
        try run(effect, def, program, values, pic, second: nil, moment, mix: 1, before: before, last: last ?? pic, echoes: [], source: nil, masked: false)
    }

    private func run(_ effect: Effect, _ def: EffectDef, _ program: EffectProgram, _ values: ParamValues, _ pic: Picture, second: Picture?, _ moment: EffectMoment, mix: Double,
                     before: Picture?, last: Picture?, echoes: [Picture], source: SourceFrame?, masked: Bool = true, fade: Int = 0) throws -> Picture {
        let px = pic.scale * moment.comp.unit
        let mask = masked ? coverage(of: effect, moment, pic) : nil
        let time = moment.time, rate = moment.comp.rate
        let empty = engine.clear
        var u = EngineUniforms()
        u.size = SIMD4(Float(pic.width), Float(pic.height), Float(px), Float(pic.width) / Float(max(1, pic.height)))
        u.pad = pic.pad
        // Its own clock: where the clip was cut, it runs on.
        let on = moment.t + effect.ahead
        u.clock = SIMD4(Float(on), Float(rate.frame(at: max(0, on))), Float(rate.value), Float(moment.duration + effect.ahead))
        let number = Double((effect.seed ?? effect.id).unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 9973 }) + values["seed"] * 17.13
        var beat = 1000.0, beats = 0
        for m in moment.comp.markers where m.kind == .beat && m.t <= time + 1e-6 { beat = min(beat, time - m.t); beats += 1 }
        let loud = def.hears ? evaluator(moment.comp).loudness?(time) ?? 0 : 0
        let curves = try curveTexture(values, def)
        let lut = def.params.first { $0.kind == .lut }.flatMap { engine.luts.texture(values.text($0.id), problems: &problems, id: effect.id) }
        u.extra = SIMD4(Float(curves?.mtl.height ?? 1), Float(lut?.width ?? 2), Float(echoes.count), Float(loud))
        u.beat = SIMD4(Float(beat), Float(pic.slack), Float(moment.shutter), Float(beats))
        let f = moment.frame
        u.frame = SIMD4(Float(f.size.x * pic.scale), Float(f.size.y * pic.scale), Float(0.5 + f.middle.x * pic.scale / Double(max(1, pic.width))), Float(0.5 + f.middle.y * pic.scale / Double(max(1, pic.height))))
        u.part = moment.part
        u.shown = moment.shown
        var raw = EffectProgram.pack(values, def.allParams, px: px)
        let assets = try def.assets.map { try asset($0, values, pic, moment, at: on, source, px: px) }
        let aux = zip(assets, def.assets).map { t, a -> MTLTexture in
            // Silence is a flat line in the middle, not one at the bottom.
            if t == nil, case .sound = a { return engine.silence }
            return t?.mtl ?? empty
        }
        let there = assets.enumerated().reduce(0) { $1.element == nil ? $0 : $0 | 1 << $1.offset }
        if engine.subjects != nil, zip(assets, def.assets).contains(where: { $0 == nil && $1.isSubject(values) }) {
            notes[effect.id] = source == nil ? "It looks for a person or a thing in a video or photo, and this is neither." : "Nobody and nothing stands out in this picture, so all of it counts as background."
        }
        if engine.subjects != nil, zip(assets, def.assets).contains(where: { a, d in if case .faces = d { return a == nil } else { return false } }) {
            notes[effect.id] = source == nil ? "It looks for faces in a video or photo, and this is neither." : "No face was found in this picture, so nothing is hidden here."
        }
        u.room = SIMD4(Float(pic.tex.width), Float(pic.tex.height), Float(fade), Float(there | (moment.sides.from ? 256 : 0) | (moment.sides.to ? 512 : 0) | (moment.sides.behind ? 1024 : 0)))

        // The assets' textures go back to the pool when nobody holds them, so they are held until the last step is encoded.
        defer { withExtendedLifetime(assets) {} }
        var outputs: [Tex?] = Array(repeating: nil, count: def.passes.count)
        var previous = pic.tex
        for (i, p) in def.passes.enumerated() {
            let w = max(1, Int((Double(pic.tex.width) * p.scale).rounded())), h = max(1, Int((Double(pic.tex.height) * p.scale).rounded()))
            var input = previous
            if let n = p.input { input = n < 0 ? pic.tex : (n < i ? outputs[n] ?? pic.tex : previous) }
            switch p.work {
            case .blur(let radius, let linear):
                previous = blur(input, radius: radius(values) * px * Double(input.width) / Double(pic.tex.width), linear: linear, clampEdges: pic.margin == 0, scale: Double(w) / Double(input.width))
            case .shader:
                guard let step = program.steps[i] else { continue }
                let times = max(1, min(256, p.times(values)))
                for n in 0..<times {
                    let final = i == def.passes.count - 1 && n == times - 1
                    let out = pool.take(w, h)
                    u.state = SIMD4(Float(moment.progress), Float(number.truncatingRemainder(dividingBy: 9973)), Float(n), Float(times))
                    u.end = SIMD4(final ? 1 : 0, Float(mix), pic.margin > 0 ? 1 : 0, mask != nil ? 1 : 0)
                    draw(step, into: out.mtl, label: "\(def.id) \(i)") { e in
                        e.setFragmentBytes(&u, length: MemoryLayout<EngineUniforms>.stride, index: 0)
                        e.setFragmentBytes(&raw, length: raw.count * 16, index: 1)
                        typealias S = Prelude.Slot
                        e.setFragmentTexture(pic.tex.mtl, index: S.src)
                        e.setFragmentTexture(input.mtl, index: S.prev)
                        e.setFragmentTexture(last?.tex.mtl ?? empty, index: S.last)
                        e.setFragmentTexture(before?.tex.mtl ?? empty, index: S.before)
                        e.setFragmentTexture(second?.tex.mtl ?? empty, index: S.to)
                        e.setFragmentTexture(curves?.mtl ?? empty, index: S.curves)
                        e.setFragmentTexture(lut ?? engine.noLUT, index: S.lut)
                        e.setFragmentTexture(mask?.mtl ?? empty, index: S.mask)
                        for k in 0..<8 {
                            e.setFragmentTexture(k < i ? outputs[k]?.mtl ?? empty : empty, index: S.pass + k)
                            e.setFragmentTexture(k < aux.count ? aux[k] : empty, index: S.aux + k)
                            e.setFragmentTexture(k < echoes.count ? echoes[k].tex.mtl : empty, index: S.echo + k)
                        }
                    }
                    input = out
                }
                previous = input
            }
            outputs[i] = previous
        }
        var result = pic
        result.tex = previous
        // A last step drawn small, or done by the engine, still ends up at the picture's size with the mix applied.
        let endsInShader: Bool
        if case .shader = def.passes.last?.work { endsInShader = true } else { endsInShader = false }
        if !endsInShader && (mix < 1 || mask != nil) { return try blend(result, over: pic, mix: mix, mask: mask) }
        if previous.width != pic.tex.width || previous.height != pic.tex.height {
            let full = pool.take(pic.tex.width, pic.tex.height)
            draw(engine.gpu.pipeline("fs_scale"), into: full.mtl, label: "full size") { $0.setFragmentTexture(previous.mtl, index: 0) }
            result.tex = full
        }
        return result
    }

    /// Shows `top` over `below` by an amount and inside a mask.
    func blend(_ top: Picture, over below: Picture, mix: Double, mask: Tex?) throws -> Picture {
        var r = below
        r.tex = pool.take(below.tex.width, below.tex.height)
        var id = (below.pad, below.pad)
        draw(engine.gpu.pipeline("fs_copy"), into: r.tex.mtl, label: "copy") { e in
            e.setFragmentBytes(&id, length: MemoryLayout.size(ofValue: id), index: 0)
            e.setFragmentTexture(below.tex.mtl, index: 0)
        }
        var u = SIMD4<Float>(Float(mix), 0, mask == nil ? 0 : 1, 0)
        draw(engine.gpu.pipeline("fs_adjust"), into: r.tex.mtl, load: .load, label: "mix") { e in
            e.setFragmentBytes(&u, length: 16, index: 0)
            e.setFragmentTexture(top.tex.mtl, index: 0)
            e.setFragmentTexture(mask?.mtl ?? engine.clear, index: 1)
            e.setFragmentTexture(engine.clear, index: 2)
        }
        return r
    }

    /// Where an effect limited to a mask shows, laid out like the picture (margin included).
    private func coverage(of effect: Effect, _ moment: EffectMoment, _ pic: Picture) -> Tex? {
        guard let id = effect.mask, let m = moment.clip.masks.first(where: { $0.id == id }), m.enabled else { return nil }
        let v = evaluator(moment.comp).values(m, clip: moment.clip, at: moment.t)
        return maskCoverage([(m, v)], width: pic.width, height: pic.height, scale: pic.scale, margin: pic.margin)
    }

    private func curveTexture(_ v: ParamValues, _ def: EffectDef) throws -> Tex? {
        let rows = def.params.filter { $0.kind == .curve }.map { v.curve($0.id) }
        guard !rows.isEmpty else { return nil }
        var h = Hasher()
        h.combine(rows)
        let key = h.finalize()
        if let t = engine.curveCache[key] { return t }
        var data = [Float](repeating: 0, count: 256 * rows.count)
        for (r, c) in rows.enumerated() { for x in 0..<256 { data[r * 256 + x] = Float(ToneCurve.value(c, Double(x) / 255)) } }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 256, height: rows.count, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = engine.gpu.device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, 256, rows.count), mipmapLevel: 0, withBytes: data, bytesPerRow: 1024)
        let tex = Tex(t)
        // Curves that are animated or dragged are new ones all the time.
        if engine.curveCache.count > 64 { engine.curveCache = [:] }
        engine.curveCache[key] = tex
        return tex
    }

    /// Finding somebody takes longer than there is time for a frame. When frames are drawn in a row, the next three are looked at meanwhile.
    private func expectSubjects(_ m: EffectMoment, _ finder: SubjectSource) {
        let key = "\(m.comp.id).\(m.clip.id)"
        guard m.clip.kind == .video, lookedAhead.insert(key).inserted, let media = engine.media, let item = project.item(m.clip.media) else { return }
        let step = m.t - (engine.subjectTimes.updateValue(m.t, forKey: key) ?? m.t)
        guard step != 0, abs(step) < 0.2 else { return }
        for k in 1...3 {
            let t = m.t + Double(k) * step
            guard t >= 0, t < m.clip.duration else { return }
            let shown = moment(of: m.clip, item, m.comp, at: t)
            for at in [shown.now, shown.next].compactMap({ $0 }) {
                guard let f = media.ready(item, project: project.id, at: at) else { return }
                finder.expect(f, device: engine.gpu.device)
            }
        }
    }

    /// What has to be looked for in a picture. When that fails it is said, and what is made without it isn't kept: the next time it may work.
    private func seen<R>(_ look: () throws -> R) throws -> R {
        do { return try look() } catch { guesses += 1; throw CommandError("macOS couldn't look for people in this picture, so it stays as it is here: \(error.localizedDescription)") }
    }

    /// The faces of a frame. While it plays or is scrubbed through nobody waits for the frames around it: those ahead are looked at meanwhile.
    private func faces(_ frame: SourceFrame, _ m: EffectMoment) throws -> [FacePlace] {
        guard let finder = engine.subjects else { return [] }
        var film: FilmPictures?
        // (With a decoder of its own, which runs ahead of the one that shows the clip.)
        if let media = engine.media, let item = project.item(m.clip.media) { film = { [id = project.id, viewer = "\(m.comp.id).\(m.clip.id).faces"] in media.frame(item, project: id, number: $0, viewer: viewer) } }
        let r = try seen { try finder.faces(of: frame, film: film, quick: draft, device: engine.gpu.device) }
        if !r.isSure { guesses += 1 }
        return frame.moved.map { m in r.list.map { m($0) } } ?? r.list
    }

    private func asset(_ a: EffectAsset, _ v: ParamValues, _ pic: Picture, _ moment: EffectMoment, at t: Double, _ source: SourceFrame?, px: Double) throws -> Tex? {
        switch a {
        case .blueNoise: return Tex(engine.blueNoise)
        case .when(let needed, let a): return needed(v) ? try asset(a, v, pic, moment, at: t, source, px: px) : nil
        case .lines(let f): return linesPicture(f(v, t), width: pic.width, height: pic.height, px: px)
        case .linesAt(let f):
            let now = EffectAsset.Moment(time: t, duration: moment.duration + t - moment.t, progress: moment.progress, aspect: Double(pic.width) / Double(max(1, pic.height)))
            return linesPicture(f(v, now), width: pic.width, height: pic.height, px: px)
        case .glyphs(let f): let g = f(v); return engine.glyphs(g.letters, font: g.font).map { Tex($0) }
        case .media(let id):
            if let s = samples?.media { return s }
            guard let item = project.item(v.text(id)) else { return nil }
            guard let f = engine.media?.frame(item, project: project.id, at: t, viewer: "\(moment.clip.id).\(id)", longSide: max(pic.width, pic.height)) else { guesses += 1; return nil }
            if f.isStandIn { guesses += 1 }
            return try sourcePicture(f, width: pic.width, height: pic.height, scale: pic.scale, crop: nil, mask: nil).tex
        case .subject:
            if let s = samples?.subject { return s }
            guard let source, let finder = engine.subjects else { return nil }
            expectSubjects(moment, finder)
            func mask(_ f: SourceFrame) throws -> Tex? { try seen { try finder.subject(of: f, device: engine.gpu.device) }.map { moved($0, with: f) } }
            guard let b = source.between else { return try mask(source) }
            return try between(mask(source), mask(b.next), b)
        case .faces:
            var list = try samples?.faces ?? source.map { try faces($0, moment) } ?? []
            if samples == nil, let f = source, let b = f.between { list = try FrameContext.between(list, faces(b.next, moment), part: b.part, aspect: Double(f.uprightWidth) / Double(max(1, f.uprightHeight))) }
            guard !list.isEmpty else { return nil }
            var data = [Float16](repeating: 0, count: FaceFinder.most * 8)
            for (i, f) in list.prefix(FaceFinder.most).enumerated() {
                for (k, x) in [f.x, f.y, f.across, f.down].enumerated() { data[i * 4 + k] = Float16(x) }
                data[(FaceFinder.most + i) * 4] = Float16(f.tilt)
            }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: FaceFinder.most, height: 2, mipmapped: false)
            d.usage = .shaderRead
            d.storageMode = .shared
            let t = engine.gpu.device.makeTexture(descriptor: d)
            t?.replace(region: MTLRegionMake2D(0, 0, FaceFinder.most, 2), mipmapLevel: 0, withBytes: data, bytesPerRow: FaceFinder.most * 8)
            return t.map { Tex($0) }
        case .sound:
            guard let s = spectrum(moment.comp.id, at: moment.time) else { return nil }
            var data = [Float](repeating: 0, count: 128)
            for i in 0..<64 {
                if i < s.bands.count { data[i] = s.bands[i] }
                data[64 + i] = i < s.wave.count ? s.wave[i] * 0.5 + 0.5 : 0.5
            }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 64, height: 2, mipmapped: false)
            d.usage = .shaderRead
            d.storageMode = .shared
            let t = engine.gpu.device.makeTexture(descriptor: d)
            t?.replace(region: MTLRegionMake2D(0, 0, 64, 2), mipmapLevel: 0, withBytes: data, bytesPerRow: 256)
            return t.map { Tex($0) }
        }
    }
}

/// Tone curves: a smooth line through the points that never overshoots between them.
public enum ToneCurve {
    public static func value(_ p: [Vec2], _ x: Double) -> Double {
        guard let a = p.first, let b = p.last else { return x }
        if p.count == 1 { return a.y }
        if x <= a.x { return a.y }
        if x >= b.x { return b.y }
        var i = 0
        while i < p.count - 2, x > p[i + 1].x { i += 1 }
        func slope(_ i: Int) -> Double { (p[i + 1].y - p[i].y) / max(1e-6, p[i + 1].x - p[i].x) }
        func tangent(_ k: Int) -> Double {
            if k == 0 { return slope(0) }
            if k == p.count - 1 { return slope(p.count - 2) }
            let l = slope(k - 1), r = slope(k)
            return l * r <= 0 ? 0 : 2 * l * r / (l + r)
        }
        let h = max(1e-6, p[i + 1].x - p[i].x), t = (x - p[i].x) / h, m0 = tangent(i) * h, m1 = tangent(i + 1) * h
        let t2 = t * t, t3 = t2 * t
        let y = (2 * t3 - 3 * t2 + 1) * p[i].y + (t3 - 2 * t2 + t) * m0 + (3 * t2 - 2 * t3) * p[i + 1].y + (t3 - t2) * m1
        return y.clamped(0, 1)
    }
}
