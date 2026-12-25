import EditCore
import Foundation
import Metal
import simd

struct SourceUniforms {
    var uvA = SIMD4<Float>(1, 0, 0, 1), uvB = SIMD4<Float>(0, 0, 1, 0)
    var yuv0 = SIMD4<Float>.zero, yuv1 = SIMD4<Float>.zero, yuv2 = SIMD4<Float>.zero
    var color = SIMD4<Float>(0, 0, 1, 1), crop = SIMD4<Float>(0, 0, 1, 1), cropMore = SIMD4<Float>.zero, size = SIMD4<Float>.zero, chroma = SIMD4<Float>.zero
    var pad = SIMD4<Float>(0, 0, 1, 1)

    /// Reads each point where it is in the picture that was filmed.
    mutating func move(_ m: Moved) {
        let (a, b) = m.back, k = SIMD4<Double>(uvA)
        uvA = SIMD4<Float>(SIMD4(k.x * a.x + k.y * a.z, k.x * a.y + k.y * a.w, k.z * a.x + k.w * a.z, k.z * a.y + k.w * a.w))
        uvB.x += Float(k.x * b.x + k.y * b.y); uvB.y += Float(k.z * b.x + k.w * b.y)
    }
}

struct LayerUniforms {
    var m = matrix_identity_float4x4
    var size = SIMD4<Float>.zero, frame = SIMD4<Float>.zero, look = SIMD4<Float>.zero, pad = SIMD4<Float>.zero
}

/// Builds frames: clips with their effects, stacked by lane, with transitions, mattes and adjustment clips.
extension FrameContext {
    /// A clip's finished picture and where it goes.
    struct Layer {
        var picture: Picture
        var placement: Placement3D
        /// Its size in composition pixels at 100 %.
        var size: Vec2
    }

    private enum Item {
        case clip(Clip)
        /// Two clips (or one and nothing) mixed by a transition; more when a short clip still arrives while it leaves.
        case changing([Change])

        var clips: [Clip] {
            switch self {
            case .clip(let c): [c]
            case .changing(let chain): chain.flatMap { [$0.from, $0.to].compactMap { $0 } }
            }
        }
    }
    /// A transition that runs now, and those of its clips that show.
    private typealias Change = (window: TransitionWindow, from: Clip?, to: Clip?)

    // MARK: A whole frame

    /// Draws a composition at a time, over nothing. `until` stops below that clip.
    func compose(_ comp: Comp, at time: Double, scale: Double, until stop: ID? = nil) throws -> Picture {
        depth += 1
        let known = mattes
        defer { depth -= 1; mattes = known }
        let w = max(1, Int((Double(comp.width) * scale).rounded())), h = max(1, Int((Double(comp.height) * scale).rounded()))
        var canvas = Picture(tex: pool.take(w, h), width: w, height: h, margin: 0, scale: scale)
        clear(canvas.tex.mtl)

        let mattes = Set(comp.clips.compactMap { $0.matte?.clip })
        let solo = comp.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
        func shows(_ c: Clip) -> Bool { c.enabled && c.kind.isVisual && !mattes.contains(c.id) && !comp.lane(c.lane).hidden && (!solo || c.solo) }

        // A short clip can still be arriving when it starts to leave: such transitions go together.
        var chains: [[Change]] = []
        for win in running(comp, at: time) {
            let a = comp.clip(win.from).flatMap { shows($0) ? $0 : nil }, b = comp.clip(win.to).flatMap { shows($0) ? $0 : nil }
            guard a != nil || b != nil else { continue }
            let i = chains.firstIndex { $0.contains { c in [c.from?.id, c.to?.id].contains { $0 != nil && ($0 == a?.id || $0 == b?.id) } } }
            if let i { chains[i].append((win, a, b)) } else { chains.append([(win, a, b)]) }
        }
        // From the lowest to the highest: by lane, then by start, then as they are in the list.
        typealias Place = (lane: Int, start: Double, n: Int)
        func place(_ id: ID?) -> Place? { comp.index(id).map { (comp.clips[$0].lane, comp.clips[$0].start, $0) } }
        var items: [(place: Place, item: Item, clips: [ID])] = []
        for chain in chains {
            guard let last = chain.last, let lead = place(last.to?.id ?? last.from?.id) else { continue }
            items.append((lead, .changing(chain), chain.flatMap { [$0.from?.id, $0.to?.id].compactMap { $0 } }))
        }
        let taken = Set(items.flatMap(\.clips))
        for (n, c) in comp.clips.enumerated() where c.contains(time) && !taken.contains(c.id) && shows(c) { items.append(((c.lane, c.start, n), .clip(c), [c.id])) }
        items.sort { $0.place < $1.place }

        /// One clip over what is there so far.
        func add(_ c: Clip, onto p: Picture) throws {
            if let l = try layer(c, comp, at: time, scale: scale) { try self.place(l, c, comp, at: time, scale: scale, onto: p, blend: c.blend, matte: true) }
            // A stencil that doesn't show at all keeps nothing.
            else if c.blend == .stencil { clear(p.tex.mtl) }
        }
        let end = place(stop), outside = past
        defer { past = outside }
        // Effects on adjustment clips ask for earlier moments of everything below them.
        let above = items.map { $0.item.clips.filter { $0.kind == .adjustment }.reduce(0) { max($0, past(of: $1, comp, at: time)) } }
        for (n, i) in items.enumerated() {
            // By place, because at other times the clip to stop at may not be there.
            if let end, let stop, i.clips.contains(stop) || i.place >= end { break }
            past = above[(n + 1)...].reduce(outside, +)
            // What effects were given and what they made may be kept for the next frame, so neither is drawn on: it goes on with a copy.
            switch i.item {
            case .clip(let c):
                if c.kind != .adjustment { try add(c, onto: canvas) } else if let p = try adjusted(c, canvas, comp, at: time, scale: scale) { canvas = duplicate(p) }
            case .changing(let chain):
                let clips = i.item.clips
                if clips.allSatisfy({ $0.kind != .adjustment && $0.blend == clips[0].blend }) {
                    // Mixed on their own, then blended like each of them.
                    let p = try run(chain, comp, at: time, scale: scale, nothing: nil, behind: n > 0) { try flatten($0, comp, at: time, scale: scale) }
                    placeFlat(p, like: clips[0], onto: canvas, comp, scale: scale)
                } else {
                    // Adjustment clips, and clips that are blended differently: from the frame with the one to the frame with the other.
                    let below = canvas
                    canvas = duplicate(try run(chain, comp, at: time, scale: scale, nothing: below) { c in
                        if c.kind == .adjustment { return try adjusted(c, below, comp, at: time, scale: scale) ?? below }
                        let p = duplicate(below)
                        try add(c, onto: p)
                        return p
                    })
                }
            }
        }
        return canvas
    }

    /// How many seconds before a time the effects of a clip ask for, when somebody wants to know. One that builds on its own last result needs what lies between that and now.
    private func past(of clip: Clip, _ comp: Comp, at time: Double) -> Double {
        let use = engine.media?.expecting ?? .nothing
        guard use != .nothing else { return 0 }
        return evaluator(comp).past(of: clip, at: time) { fx, def, all in
            let now = comp.rate.frame(at: time - clip.start), (key, mark) = own(fx, def, clip, comp)
            if let last = engine.memory.find(key, near: time - clip.start, { (now - all + 1..<now).contains($0.frame) && $0.mark == mark && !$0.rough }) { return now - last.frame - 1 }
            // In a film it goes through what was before picture by picture then, as if that was played: nothing has to be kept for it.
            return use == .single ? all : 1
        }
    }

    /// Transitions that run at a time, in the order they began.
    private func running(_ comp: Comp, at time: Double) -> [TransitionWindow] {
        Timeline.transitions(comp, near: time).filter { $0.contains(time) }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// Transitions that share clips, one after the other: each works on what the one before made of the clip they share.
    /// - Parameters:
    ///   - nothing: what shows where a clip appears from nothing or goes away to nothing.
    ///   - behind: other clips show behind them.
    ///   - picture: draws a clip on its own.
    private func run(_ chain: [Change], _ comp: Comp, at time: Double, scale: Double, nothing: Picture?, behind: Bool = false, _ picture: (Clip) throws -> Picture) throws -> Picture {
        var made: [ID: Picture] = [:], out: Picture?
        for c in chain {
            guard let lead = c.to ?? c.from else { continue }
            func side(_ k: Clip?) throws -> Picture? { try k.map { try made[$0.id] ?? picture($0) } ?? nothing }
            let p = try transition(c.window, from: side(c.from), to: side(c.to), behind: behind, lead, comp, at: time, scale: scale)
            for k in [c.from, c.to] { if let k { made[k.id] = p } }
            out = p
        }
        return out!
    }

    /// One clip alone in a clear frame.
    private func flatten(_ c: Clip, _ comp: Comp, at time: Double, scale: Double, matte: Bool = true) throws -> Picture {
        let w = max(1, Int((Double(comp.width) * scale).rounded())), h = max(1, Int((Double(comp.height) * scale).rounded()))
        let p = Picture(tex: pool.take(w, h), width: w, height: h, margin: 0, scale: scale)
        clear(p.tex.mtl)
        if let l = try layer(c, comp, at: time, scale: scale) { try place(l, c, comp, at: time, scale: scale, onto: p, blend: .normal, matte: matte) }
        return p
    }

    private func transition(_ win: TransitionWindow, from: Picture?, to: Picture?, behind: Bool, _ lead: Clip, _ comp: Comp, at time: Double, scale: Double) throws -> Picture {
        let like = (to ?? from)!
        func empty() -> Picture { var p = like; p.tex = Tex(engine.clear); return p }
        let a = from ?? empty(), b = to ?? empty()
        let progress = win.progress(at: time)
        guard let def = EffectRegistry.shared[win.transition.type], def.kind == .transition else {
            problems[win.owner] = "There is no transition “\(win.transition.type)”."
            return Float(progress) < 0.5 ? a : b
        }
        let fx = Effect(id: "\(win.owner).\(win.atStart ? "in" : "out")", type: def.id, params: win.transition.params)
        let e = evaluator(comp)
        let v = e.values(fx, def, clip: lead, at: time - lead.start)
        var a2 = a
        // The outgoing picture sets the size the transition works at, so it can't be the empty one.
        if from == nil { a2 = like; a2.tex = pool.take(like.tex.width, like.tex.height); clear(a2.tex.mtl) }
        let m = EffectMoment(clip: lead, comp: comp, t: time - win.start, progress: progress, shutter: win.shutter(at: time, frame: comp.frame), sides: (from != nil, to != nil, behind), duration: win.end - win.start, zero: win.start)
        do { return try apply(fx, def, v, to: a2, second: b, moment: m, covers: true, source: nil, earlier: nil) } catch {
            problems[win.owner] = "\(error)"
            return Float(progress) < 0.5 ? a : b
        }
    }

    // MARK: Clips

    /// A clip's picture with its effects, and where it goes. nil when there is nothing to see.
    func layer(_ clip: Clip, _ comp: Comp, at time: Double, scale: Double) throws -> Layer? {
        let e = evaluator(comp), t = time - clip.start
        guard e.value(clip, "opacity", at: t).number > 0.001 else { return nil }
        guard let r = try processed(clip, comp, at: t, scale: scale, upTo: nil) else { return nil }
        return Layer(picture: r.picture, placement: Geometry.placement(clip, size: r.size, e, time: time), size: r.size)
    }

    /// Draws what a clip shows and runs its effects (or only the first few). Finished pictures are kept, so still ones cost nothing.
    private func processed(_ clip: Clip, _ comp: Comp, at t: Double, scale: Double, upTo limit: Int?) throws -> (picture: Picture, size: Vec2)? {
        depth += 1
        defer { depth -= 1 }
        // Effects that look at other times ask for effects that look at other times, and so on.
        guard depth <= 12 else { guesses += 1; return nil }
        return try Stack.roomy { [self] in try painted(clip, comp, at: t, scale: scale, upTo: limit) }
    }
    private func painted(_ clip: Clip, _ comp: Comp, at t: Double, scale: Double, upTo limit: Int?) throws -> (picture: Picture, size: Vec2)? {
        let e = evaluator(comp)
        let effects = clip.effects.prefix(limit ?? clip.effects.count).filter(\.enabled).compactMap { fx -> (Effect, EffectDef, ParamValues)? in
            guard let def = EffectRegistry.shared[fx.type], def.kind == .filter || def.kind == .generator else {
                if EffectRegistry.shared[fx.type] == nil { problems[fx.id] = "There is no effect “\(fx.type)” in this version." }
                return nil
            }
            return def.onlyHolds ? nil : (fx, def, e.values(fx, def, clip: clip, at: t))
        }
        guard let content = try content(of: clip, comp, at: t, scale: scale, hasEffects: !effects.isEmpty) else { return nil }

        // Masks an effect uses to limit itself don't cut the clip.
        let borrowed = Set(clip.effects.compactMap(\.mask))
        let masks = clip.masks.filter { $0.enabled && !borrowed.contains($0.id) }.map { (mask: $0, values: e.values($0, clip: clip, at: t)) }

        var h = Hasher()
        h.combine(clip.id); h.combine(content.identity); h.combine(content.width); h.combine(content.height); h.combine(content.density); h.combine(comp.width); h.combine(comp.height)
        for m in masks { h.combine(m.mask.shape); h.combine(m.mask.mode); h.combine(m.mask.inverted); h.combine(m.values) }
        var moves = false, hears = false
        // Effects can ask how long the clip is without moving by themselves.
        if !effects.isEmpty { h.combine(clip.duration); h.combine(comp.fps) }
        for (fx, def, v) in effects {
            h.combine(fx.id); h.combine(fx.ahead); h.combine(fx.seed); h.combine(def.id); h.combine(def.version); h.combine(v)
            if let k = fx.mask, let m = clip.masks.first(where: { $0.id == k }) { h.combine(m.enabled); h.combine(m.shape); h.combine(m.mode); h.combine(m.inverted); h.combine(e.values(m, clip: clip, at: t)) }
            for p in def.params where p.kind == .lut { h.combine(engine.luts.mark(v.text(p.id))) }
            if def.moves(v) { moves = true; hears = hears || def.hears }
        }
        // A solid carries generators: they take its place, and its color only shows behind them when someone chose one.
        let carrier = clip.kind == .solid && effects.contains { $0.1.kind == .generator }
        let colored = carrier && clip.props["color"] != nil && e.value(clip, "color", at: t).color.a > 0
        // Effects have no room around a clip that fills the frame: nobody sees its edges.
        let covers = masks.isEmpty && effects.contains { $0.1.margin != nil } && alwaysCovers(clip, content.size, comp, e)
        h.combine(colored); h.combine(covers)
        let view = !covers && effects.contains { $0.1.margin?($0.2) == .infinity } ? Geometry.placement(clip, size: content.size, e, time: clip.start + t).view(of: comp.size) : nil
        if let view { h.combine(view.middle); h.combine(view.size) }
        let part = cropValues(clip, e, t).map(FrameContext.part) ?? SIMD4(0, 0, 1, 1), shown = FrameContext.shown(masks, content.size, in: part)
        if moves { h.combine(t); h.combine(fingerprint) }
        if hears { h.combine(e.loudness?(clip.start + t)) }
        // Sound that is still being worked out looks silent at first.
        if effects.contains(where: { $0.1.showsSound($0.2) }), let s = spectrum(comp.id, at: clip.start + t) { h.combine(s.bands); h.combine(s.wave) }
        let key = h.finalize(), slot = "\(path)\(comp.id)/\(clip.id)/\(depth)"
        if limit == nil, let hit = engine.pictures.get(slot, key, draft: draft) {
            problems.merge(hit.problems) { $1 }
            notes.merge(hit.notes) { $1 }
            return (hit.picture, content.size)
        }

        try step()
        // What goes wrong from here on is kept with the picture, to be told again when that is used again.
        let others = (problems, notes), sure = guesses
        problems = [:]; notes = [:]
        defer { problems = others.0.merging(problems) { $1 }; notes = others.1.merging(notes) { $1 } }
        func mask(_ margin: Int) -> Tex? { maskCoverage(masks, width: content.width, height: content.height, scale: content.density, margin: margin) }
        var pic: Picture
        do { pic = try content.draw(mask) } catch let e as TooMuch { throw e } catch {
            // Something else in its place: the rest of the frame can still be seen.
            problems[clip.id] = "\(error)"
            guesses += 1
            pic = try missing(comp, clip, (content.width, content.height, content.density), content.size).draw(mask)
        }
        let list = clip.effects
        var shape: Picture?, started = false
        for (fx, def, v) in effects {
            var m = EffectMoment(clip: clip, comp: comp, t: t, progress: (t / max(clip.duration, 1e-6)).clamped(0, 1), duration: clip.duration, zero: clip.start, view: view)
            m.part = part
            m.shown = shown
            if carrier, def.kind == .generator {
                // What its crop and masks leave of the solid is where they show, whatever color it has.
                if !started { shape = try content.shape?(mask) }
                m.ground = (shape, !started && !colored)
                started = true
            }
            let i = list.firstIndex { $0.id == fx.id } ?? 0
            try step()
            do {
                pic = try apply(fx, def, v, to: pic, moment: m, covers: covers, source: content.frame) { dt in
                    try self.processed(clip, comp, at: t + dt, scale: scale, upTo: i)?.picture
                }
            } catch let e as TooMuch { throw e } catch { problems[fx.id] = "\(error)" }
        }
        if limit == nil, guesses == sure { engine.pictures.put(slot, PictureCache.Entry(key: key, picture: pic, problems: problems, notes: notes, draft: draft)) }
        return (pic, content.size)
    }

    /// Where we are, for things that are kept by clip: a composition can be in use in several places.
    var path: String { nest.reduce("") { $0 + $1.clip + ">" } }

    /// Everything the project is made of, and what changed outside of it, as a number that changes with it.
    var fingerprint: Int {
        if let f = fingerprintCache { return f }
        let own: Int
        // Comparing is quick as long as nothing changes: copies of a project share their lists.
        if let k = engine.known, k.project.id == project.id, k.project.comps == project.comps, k.project.media == project.media { own = k.number } else {
            var h = Hasher()
            h.combine(project.id); h.combine(project.comps); h.combine(project.media)
            own = h.finalize()
            engine.known = (project, own)
        }
        var h = Hasher()
        h.combine(own); h.combine(Outside.changes); h.combine(EffectRegistry.shared.changes)
        let f = h.finalize()
        fingerprintCache = f
        return f
    }

    /// True when the clip fills the frame at all times, so its edges never show and effects needn't care about them.
    private func alwaysCovers(_ clip: Clip, _ size: Vec2, _ comp: Comp, _ e: Evaluator) -> Bool {
        let crop = ["cropLeft", "cropRight", "cropTop", "cropBottom", "cropRound", "cropFeather"]
        if crop.contains(where: { id in clip.props[id].map { !$0.keys.isEmpty || $0.expression != nil || $0.value.number > 0 } ?? false }) { return false }
        let n = Geometry.isStill(clip, e) ? 1 : 13
        for i in 0..<n {
            let t = clip.start + (n == 1 ? 0 : clip.duration * Double(i) / Double(n - 1))
            if !Geometry.placement(clip, size: size, e, time: t).covers(comp.size) { return false }
        }
        return true
    }

    /// What a clip is made of before its effects: how large, how to draw it, and a number that is the same for the same picture.
    private struct Content {
        var size: Vec2
        var width: Int
        var height: Int
        var density: Double
        var identity: Int
        var frame: SourceFrame?
        /// Draws it. The masks are drawn as they are needed: for a picture with this much room around it, nil when there are none.
        var draw: ((_ margin: Int) -> Tex?) throws -> Picture
        /// The part a solid covers, in white; nil when that is everything.
        var shape: (((_ margin: Int) -> Tex?) throws -> Picture?)?
    }

    private func content(of clip: Clip, _ comp: Comp, at t: Double, scale: Double, hasEffects: Bool) throws -> Content? {
        let e = evaluator(comp)
        // Drawn as large as it ever gets, so it stays sharp and effects don't change size while it moves.
        let grow = Geometry.drawnScale(clip, e, rest: Geometry.rest(clip, e))
        let need = scale * (hasEffects ? max(1, grow) : max(0.05, grow))
        /// Pixels for a picture of this size, and how many of them there are per composition pixel.
        func pixels(_ s: Vec2, native: Double = .infinity) -> (Int, Int, Double) {
            var d = min(need, max(native, scale))
            // As large as textures get, with room left for effects. What only gets that large by growing is never seen whole.
            d = min(d, (hasEffects || grow > 1 ? 8192 : 16384) / max(s.x, s.y, 1), (45e6 / max(s.x * s.y, 1)).squareRoot())
            return (max(1, Int((s.x * d).rounded())), max(1, Int((s.y * d).rounded())), d)
        }
        var h = Hasher()
        h.combine(clip.kind)

        switch clip.kind {
        case .video, .image:
            guard let item = project.item(clip.media) else { problems[clip.id] = "Its media is gone from the project."; return missing(comp, clip, pixels(comp.size)) }
            func layout(_ w: Double, _ h: Double) -> (size: Vec2, px: (Int, Int, Double)) {
                let s = Geometry.fitted(w, h, clip.fit, in: comp.size)
                return (s, pixels(s, native: w / max(s.x, 1)))
            }
            // Sizes come from the project, so a smaller stand-in for the file changes nothing. Images are read as large as they are drawn.
            let known = item.width > 0 && item.height > 0 ? layout(Double(item.width), Double(item.height)) : nil
            let wanted = known.map { max($0.px.0, $0.px.1) } ?? Int(Double(max(comp.width, comp.height)) * need) + 1
            let shown = clip.kind == .image ? (now: 0, next: nil, part: 0) : moment(of: clip, item, comp, at: t), at = shown.now, way = slowMotion(of: clip)
            let viewer = "\(path)\(comp.id).\(clip.id)", back = clip.kind == .video ? past + past(of: clip, comp, at: clip.start + t) : 0
            if back > 0 { engine.media?.expect(item, project: project.id, from: e.pictureTime(clip, at: t - back), to: at, viewer: viewer) }
            func frame(_ at: Double) -> SourceFrame? { engine.media?.frame(item, project: project.id, at: at, viewer: viewer, longSide: wanted) }
            guard var f = frame(at) else {
                problems[clip.id] = "“\(item.name)” can't be read: \(item.place)"
                guesses += 1
                let l = known ?? layout(Double(max(1, item.width)), Double(max(1, item.height)))
                return missing(comp, clip, l.px, l.size)
            }
            if f.isStandIn { guesses += 1 }
            hold(f)
            let (s, (w, h2, d)) = known ?? layout(Double(f.uprightWidth), Double(f.uprightHeight))
            let crop = cropValues(clip, e, t)
            f.moved = steadied(clip, comp, item, f, at: t)
            h.combine(f.identity); h.combine(crop); h.combine(f.moved)
            let first = f
            /// Another picture of it, put where it belongs like the first one.
            func other(_ at: Double) -> SourceFrame? {
                guard var g = frame(at), g.identity != first.identity else { return nil }
                g.moved = steadied(clip, comp, item, g, at: t)
                return g
            }
            // Between two pictures. (While scrubbing there is only one near by, which is drawn again when the right one has come.)
            var next: (frame: SourceFrame, part: Double)?, before = f
            if let later = shown.next, !f.isStandIn, let g = other(later) {
                if g.isStandIn { guesses += 1 } else { next = (g, shown.part); before.between = Between(g, shown.part); h.combine(way) }
            }
            // Where it slows down in a transition it is drawn in between its pictures: each of them several times would stutter.
            if way == .repeatFrames, item.fps > 0, e.spread(clip, at: t) != nil {
                let x = at * item.fps + 1e-3, part = x - x.rounded(.down)
                if part > 0.02, let g = other((x.rounded(.down) + 1.5) / item.fps) { next = (g, part) }
            }
            if let next { hold(next.frame); h.combine(next.frame.identity); h.combine(next.part); h.combine(next.frame.moved) }
            return Content(size: s, width: w, height: h2, density: d, identity: h.finalize(), frame: before, draw: { mask in
                let m = mask(0)
                if way == .opticalFlow, let next {
                    let a = try self.sourcePicture(first, width: w, height: h2, scale: d, crop: nil, mask: nil).tex, b = try self.sourcePicture(next.frame, width: w, height: h2, scale: d, crop: nil, mask: nil).tex
                    // (Where a steadied picture is put belongs to it: the same two can lie otherwise the next time.)
                    var pair = Hasher()
                    pair.combine(first.identity); pair.combine(first.moved); pair.combine(next.frame.identity); pair.combine(next.frame.moved)
                    if let ways = self.ways(a, b, pair: pair.finalize()) {
                        before.between?.found = (ways, (a, b))
                        return try self.finished(self.between(a, b, part: next.part, along: ways), width: w, height: h2, scale: d, crop: crop, mask: m)
                    }
                }
                let p = try self.sourcePicture(first, width: w, height: h2, scale: d, crop: crop, mask: m)
                guard let next else { return p }
                return try self.blend(self.sourcePicture(next.frame, width: w, height: h2, scale: d, crop: crop, mask: m), over: p, mix: next.part, mask: nil)
            })
        case .comp:
            guard let inner = project.comp(clip.comp) else { problems[clip.id] = "The composition it plays is gone."; return missing(comp, clip, pixels(comp.size)) }
            // Seven deep is more than anybody can follow.
            let loops = inner.id == comp.id || nest.contains { $0.comp == inner.id }
            if loops || nest.count >= 7 { problems[clip.id] = loops ? "“\(inner.name)” contains itself." : "The compositions are nested too deep."; return missing(comp, clip, pixels(comp.size)) }
            let s = Geometry.fitted(Double(inner.width), Double(inner.height), clip.fit, in: comp.size)
            let (w, h2, d) = pixels(s)
            let crop = cropValues(clip, e, t)
            let now = e.pictureTime(clip, at: t), last = max(0, inner.duration - inner.frame), own = inner.rate.frame(at: now.clamped(0, last))
            // It shows its own frames. Slowed down it is drawn in between them: each of them several times would stutter.
            // (Also when that is because the composition it is in plays slowly, or an effect slows it down.)
            let between = aside && (slowMotion(of: clip) != .repeatFrames || abs(inner.fps - comp.fps) < 0.01)
            let slow = between || abs(e.pictureTime(clip, at: t + (stride ?? comp.frame)) - now) < comp.frame * 0.999
            let time = slow && abs(inner.rate.time(ofFrame: own) - now) > .sameTime ? now.clamped(0, last) : inner.rate.time(ofFrame: own)
            // Then the videos in it are between their pictures, too.
            let step = slow ? strides(of: clip, comp, at: t).min() : nil, way = slow ? slowMotion(of: clip) : .repeatFrames
            h.combine(time); h.combine(crop); h.combine(fingerprint); h.combine(step); h.combine(way); h.combine(aside)
            return Content(size: s, width: w, height: h2, density: d, identity: h.finalize(), draw: { mask in
                let outside = (self.depth, self.stride, self.filling, self.past), back = self.past + self.past(of: clip, comp, at: clip.start + t)
                self.nest.append((clip.id, comp.id)); self.depth = 0; self.stride = step; self.filling = way; self.past = back > 0 ? max(0, now - e.pictureTime(clip, at: t - back)) : 0
                defer { self.nest.removeLast(); (self.depth, self.stride, self.filling, self.past) = outside }
                let p = try self.compose(inner, at: time, scale: Double(w) / Double(inner.width))
                for (k, m) in self.evaluator(inner).errors { self.problems[k] = "expression: \(m)" }
                return try self.finished(p.tex, width: w, height: h2, scale: d, crop: crop, mask: mask(0))
            })
        case .solid:
            let s = comp.size, (w, h2, d) = pixels(s)
            let c = e.value(clip, "color", at: t).color, crop = cropValues(clip, e, t)
            h.combine(c); h.combine(crop)
            func paint(_ c: RGBA, _ mask: Tex?) throws -> Picture {
                let one = self.pool.take(w, h2)
                self.clear(one.mtl, MTLClearColor(red: c.r * c.a, green: c.g * c.a, blue: c.b * c.a, alpha: c.a))
                return try self.finished(one, width: w, height: h2, scale: d, crop: crop, mask: mask)
            }
            return Content(size: s, width: w, height: h2, density: d, identity: h.finalize(), draw: { try paint(c, $0(0)) }, shape: { mask in
                let m = mask(0)
                return crop == nil && m == nil ? nil : try paint(.white, m)
            })
        case .text, .shape:
            var v = e.values(clip, at: t)
            // Where it is doesn't change what it looks like.
            for p in ClipProps.transform { v.values[p.id] = nil }
            if clip.kind == .text {
                if !v.text("cursor").isEmpty, !TextDrawing.showsCursor(clip, e, at: t) { v.values["cursorOff"] = .bool(true) }
                if let m = TextDrawing.problem(v) { problems[clip.id] = m; h.combine(m) }
            }
            let s = clip.kind == .text ? TextDrawing.size(v) : ShapeDrawing.size(v)
            guard s.x > 0.01, s.y > 0.01 else { return nil }
            let (w, h2, d) = pixels(s)
            h.combine(v)
            return Content(size: s, width: w, height: h2, density: d, identity: h.finalize(), draw: { mask in
                let p = clip.kind == .text ? try self.shadowed(TextDrawing.picture(v, size: s, density: d, self), v, clip, comp, at: t) : try ShapeDrawing.picture(v, size: s, density: d, self)
                return mask(p.margin).map { self.masked(p, $0) } ?? p
            })
        case .adjustment, .audio, .null:
            return nil
        }
    }

    /// The soft shadow of a text. The thinner and smaller its letters are, the fuller it has to be.
    private func shadowed(_ p: Picture, _ v: ParamValues, _ clip: Clip, _ comp: Comp, at t: Double) throws -> Picture {
        let dark = v.within("shadow", 0, 100, 0)
        guard dark > 0, let def = EffectRegistry.shared["dropShadow"] else { return p }
        let size = v.within("size", 1, 4000, 96) / comp.unit, thin = max((800 - v.within("weight", 1, 1000, 700)) / 500, 1 - size / 120).clamped(0, 1)
        let own: [String: Value] = ["distance": .number(size * 0.025), "angle": 90, "soft": .number((size * 0.26).clamped(12, 36)), "spread": .number(20 + 40 * thin), "opacity": .number(dark), "color": .color(RGBA(hex: 0x000000))]
        let all = Dictionary(def.allParams.map { ($0.id, $0.def) }) { $1 }.merging(own) { $1 }
        return try apply(Effect(id: clip.id + ".shadow", type: def.id), def, ParamValues(all), to: p, moment: EffectMoment(clip: clip, comp: comp, t: t, progress: 0, duration: clip.duration, zero: clip.start), covers: false, source: nil, earlier: nil)
    }

    private func cropValues(_ clip: Clip, _ e: Evaluator, _ t: Double) -> ParamValues? {
        guard ClipProps.crop.contains(where: { clip.props[$0.id] != nil }) else { return nil }
        var v = ParamValues(Dictionary(uniqueKeysWithValues: ClipProps.crop.map { ($0.id, e.value(clip, $0.id, at: t)) }))
        // A soft edge is for the sides that are cut (now or at another time, so that it doesn't jump); for all of them when none is.
        let sides = ["cropLeft", "cropTop", "cropRight", "cropBottom"].enumerated().reduce(0) { n, s in clip.props[s.element].map { $0.isAnimated || $0.value.number > 0 } == true ? n | 1 << s.offset : n }
        v.values["softSides"] = .number(Double(sides == 0 ? 15 : sides))
        return v
    }

    /// What a crop leaves of a picture: left, top, right, bottom, from 0 to 1.
    private static func part(_ crop: ParamValues) -> SIMD4<Float> {
        let l = crop["cropLeft"] / 100, r = 1 - crop["cropRight"] / 100, t = crop["cropTop"] / 100, b = 1 - crop["cropBottom"] / 100
        return SIMD4(Float(l), Float(t), Float(max(l, r)), Float(max(t, b)))
    }

    /// The box around what masks leave of that. Those that only take something away count as nothing.
    private static func shown(_ masks: [(mask: Mask, values: ParamValues)], _ size: Vec2, in part: SIMD4<Float>) -> SIMD4<Float> {
        guard let first = masks.first, size.x > 0, size.y > 0 else { return part }
        let all = CGRect(x: Double(part.x), y: Double(part.y), width: Double(part.z - part.x), height: Double(part.w - part.y))
        var r = [.subtract, .intersect].contains(first.mask.mode) ? all : CGRect.null
        for m in masks where m.mask.mode != .subtract {
            let b = m.mask.inverted ? all : Drawing.path(m.mask, m.values, size.x, size.y).boundingBoxOfPath.applying(CGAffineTransform(scaleX: 1 / size.x, y: 1 / size.y))
            r = m.mask.mode == .intersect ? r.intersection(b) : r.union(b)
        }
        r = r.intersection(all)
        return r.isEmpty ? part : SIMD4(Float(r.minX), Float(r.minY), Float(r.maxX), Float(r.maxY))
    }

    /// Stands in for a file that isn't there.
    private func missing(_ comp: Comp, _ clip: Clip, _ px: (Int, Int, Double), _ size: Vec2? = nil) -> Content {
        Content(size: size ?? comp.size, width: px.0, height: px.1, density: px.2, identity: 404, draw: { _ in
            let p = Picture(tex: self.pool.take(px.0, px.1), width: px.0, height: px.1, scale: px.2)
            var u = SIMD4<Float>(Float(px.2 * comp.unit), 0, 0, 0)
            self.draw(self.engine.gpu.pipeline("fs_missing"), into: p.tex.mtl, label: "missing") { $0.setFragmentBytes(&u, length: 16, index: 0) }
            return p
        })
    }

    // MARK: Sources

    /// A decoded picture turned upright, converted to our colors, cropped and masked.
    func sourcePicture(_ f: SourceFrame, width: Int, height: Int, scale: Double, crop: ParamValues?, mask: Tex?) throws -> Picture {
        var u = SourceUniforms()
        switch ((f.turns % 4) + 4) % 4 {
        case 1: u.uvA = SIMD4(0, 1, -1, 0); u.uvB.x = 0; u.uvB.y = 1
        case 2: u.uvA = SIMD4(-1, 0, 0, -1); u.uvB.x = 1; u.uvB.y = 1
        case 3: u.uvA = SIMD4(0, -1, 1, 0); u.uvB.x = 1; u.uvB.y = 0
        default: break
        }
        if f.mirrored { u.uvB.x += u.uvA.x; u.uvB.y += u.uvA.z; u.uvA.x = -u.uvA.x; u.uvA.z = -u.uvA.z }
        if let m = f.moved { u.move(m) }
        let shrink = max(Double(f.uprightWidth) / Double(width), Double(f.uprightHeight) / Double(height)) / (f.moved?.place.size ?? 1)
        // (A picture that is moved is never read right on its pixels. Read any more simply it would be sharp in one frame and soft in the next.)
        u.uvB.z = Float(min(6, max(f.moved == nil ? 1 : 2, (shrink / 1.6).rounded(.up))))
        u.uvB.w = shrink < (f.moved == nil ? 0.97 : 1.25) && (!draft || f.moved != nil) ? 1 : 0
        u.color.x = Float(f.transfer.rawValue)
        u.color.y = Float(f.primaries.rawValue)
        let first: MTLTexture, second: MTLTexture
        let name: String
        switch f.planes {
        case .rgba(let t): first = t; second = engine.clear; name = "fs_sourceRGB"
        case .yuv(let y, let c):
            first = y; second = c; name = "fs_sourceYUV"
            // 10-bit samples sit in the upper bits of 16.
            let k: Float = f.tenBit ? 65535.0 / 65472.0 : 1
            let top: Float = f.tenBit ? 1023 : 255, step: Float = f.tenBit ? 4 : 1
            u.color.z = k; u.color.w = k
            u.chroma.x = Float(-f.colorOffset.x / Double(max(1, f.width))); u.chroma.y = Float(-f.colorOffset.y / Double(max(1, f.height)))
            u.chroma.z = f.isInterlaced ? 1 : 0
            let a: Float = f.fullRange ? 1 : top / (219 * step), b: Float = f.fullRange ? 0 : -16 * step / top * a
            let ca: Float = f.fullRange ? 1 : top / (224 * step), cb: Float = -128 * step / top * ca
            let m: (Float, Float, Float, Float)
            switch f.matrix {
            case .bt601: m = (1.402, -0.344136, -0.714136, 1.772)
            case .bt709: m = (1.5748, -0.187324, -0.468124, 1.8556)
            case .bt2020: m = (1.4746, -0.164553, -0.571353, 1.8814)
            }
            u.yuv0 = SIMD4(a, 0, m.0 * ca, b + m.0 * cb)
            u.yuv1 = SIMD4(a, m.1 * ca, m.2 * ca, b + (m.1 + m.2) * cb)
            u.yuv2 = SIMD4(a, m.3 * ca, 0, b + m.3 * cb)
        }
        return render(name, first, second, u, width: width, height: height, scale: scale, crop: crop, mask: mask, stored: (f.width, f.height))
    }

    /// What was found in a frame, laid out like its picture, moved along with that.
    func moved(_ t: MTLTexture, with f: SourceFrame) -> Tex {
        guard let m = f.moved else { return Tex(t) }
        var u = SourceUniforms()
        u.move(m)
        return render("fs_sourceRGB", t, engine.clear, u, width: t.width, height: t.height, scale: 1, crop: nil, mask: nil, stored: (t.width, t.height)).tex
    }

    /// Crops and masks a picture that is already in our colors.
    private func finished(_ t: Tex, width: Int, height: Int, scale: Double, crop: ParamValues?, mask: Tex?) throws -> Picture {
        if crop == nil, mask == nil, t.width == width, t.height == height { return Picture(tex: t, width: width, height: height, scale: scale) }
        return render("fs_sourceRGB", t.mtl, engine.clear, SourceUniforms(), width: width, height: height, scale: scale, crop: crop, mask: mask, stored: (t.width, t.height))
    }

    private func render(_ name: String, _ a: MTLTexture, _ b: MTLTexture, _ base: SourceUniforms, width: Int, height: Int, scale: Double, crop: ParamValues?, mask: Tex?, stored: (Int, Int)) -> Picture {
        var u = base
        u.size = SIMD4(Float(width), Float(height), Float(stored.0), Float(stored.1))
        if let c = crop {
            u.crop = FrameContext.part(c)
            let side = min(Double(u.crop.z - u.crop.x) * Double(width), Double(u.crop.w - u.crop.y) * Double(height))
            u.cropMore.x = Float(c["cropRound"] / 100 * side / 2)
            u.cropMore.y = Float(c["cropFeather"] * scale)
            u.cropMore.w = Float(c["softSides"])
        }
        u.cropMore.z = mask == nil ? 0 : 1
        let p = Picture(tex: pool.take(width, height), width: width, height: height, margin: 0, scale: scale)
        draw(engine.gpu.pipeline(name), into: p.tex.mtl, label: "source") { e in
            e.setFragmentBytes(&u, length: MemoryLayout<SourceUniforms>.stride, index: 0)
            e.setFragmentTexture(a, index: 0)
            e.setFragmentTexture(b, index: 1)
            e.setFragmentTexture(mask?.mtl ?? engine.clear, index: 2)
        }
        return p
    }

    /// The mask is laid out like the picture, margin included.
    private func masked(_ p: Picture, _ mask: Tex) -> Picture {
        var q = p
        q.tex = pool.take(p.tex.width, p.tex.height)
        draw(engine.gpu.pipeline("fs_times"), into: q.tex.mtl, label: "mask") { e in
            e.setFragmentTexture(p.tex.mtl, index: 0)
            e.setFragmentTexture(mask.mtl, index: 1)
        }
        return q
    }

    // MARK: Placing

    private func place(_ l: Layer, _ clip: Clip, _ comp: Comp, at time: Double, scale: Double, onto canvas: Picture, blend: BlendMode, matte useMatte: Bool) throws {
        let e = evaluator(comp)
        var u = LayerUniforms()
        u.look.x = Float(e.value(clip, "opacity", at: time - clip.start).number / 100)
        u.look.y = Float(BlendMode.allCases.firstIndex(of: blend) ?? 0)
        let matte = useMatte ? try self.matte(of: clip, comp, at: time, scale: scale) : nil
        u.look.z = matte?.kind ?? 0
        u.frame.w = grain(clip)
        // Its pixels on those of the frame where it rests.
        let seat = Geometry.rest(clip, e).flatMap { at in
            Geometry.seat(Geometry.placement(clip, size: l.size, e, time: at), picture: (l.picture.width, l.picture.height), frame: comp.size, pixels: (canvas.width, canvas.height))
        }
        func seated(_ p: Placement3D) -> Placement3D {
            guard let seat else { return p }
            return Placement3D(matrix: Geometry.translate(seat.shift.x, seat.shift.y) * p.matrix * simd_double4x4(diagonal: SIMD4(seat.grow.x, seat.grow.y, 1, 1)), size: p.size)
        }
        // Motion blur: where it is at several moments while the shutter is open.
        var inverse: [simd_float3x3] = []
        if clip.motionBlur, comp.shutter > 0, !Geometry.isStill(clip, e) {
            let open = comp.shutter / 360 * comp.frame, n = draft ? 8 : 20
            let places = (0..<n).map { seated(Geometry.placement(clip, size: l.size, e, time: time + (Double($0) / Double(n - 1) - 0.5) * open)) }
            if moved(places) * scale > 0.75 { inverse = places.map { Geometry.float($0.inverse) } }
        }
        let place = seated(l.placement)
        // A stencil works on the whole frame, not only where the clip is.
        if blend == .stencil, inverse.isEmpty { inverse = [place, place].map { Geometry.float($0.inverse) } }
        try stamp(l.picture, size: l.size, place, &u, inverse, matte: matte?.picture.tex.mtl, onto: canvas, comp, scale: scale)
    }

    /// How far any corner travels between the moments, in composition pixels.
    private func moved(_ p: [Placement3D]) -> Double {
        guard let a = p.first?.corners else { return 0 }
        var far = 0.0
        for q in p.dropFirst() { if let c = q.corners { for i in 0..<4 { far = max(far, (c[i] - a[i]).length) } } else { return .infinity } }
        return far
    }

    /// Which of its points a clip loses first when it dissolves. Not the same ones as others: a clip below would never show.
    private func grain(_ c: Clip) -> Float { Float(c.id.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 997 }) }

    /// A picture the size of the frame, put straight onto it, blended like a clip.
    private func placeFlat(_ p: Picture, like clip: Clip, onto canvas: Picture, _ comp: Comp, scale: Double) {
        var u = LayerUniforms()
        u.look.x = 1
        u.look.y = Float(BlendMode.allCases.firstIndex(of: clip.blend) ?? 0)
        u.frame.w = grain(clip)
        try? stamp(p, size: comp.size, Placement3D(matrix: matrix_identity_double4x4, size: comp.size), &u, [], matte: nil, onto: canvas, comp, scale: scale)
    }

    private func stamp(_ picture: Picture, size: Vec2, _ where_: Placement3D, _ u: inout LayerUniforms, _ inverse: [simd_float3x3], matte: MTLTexture?, onto canvas: Picture, _ comp: Comp, scale: Double) throws {
        var pic = picture
        // Much smaller than it is, also if only its height is or the end that is far away: average instead of skipping pixels.
        let shown = where_.corners.map { c in min(min((c[1] - c[0]).length, (c[2] - c[3]).length) / max(size.x, 1), min((c[3] - c[0]).length, (c[2] - c[1]).length) / max(size.y, 1)) } ?? 0
        if shown * scale < pic.scale * 0.6 { pic = withMips(pic) }
        let seat = Geometry.seat(where_, picture: (pic.width, pic.height), frame: comp.size, pixels: (canvas.width, canvas.height))
        let exact = seat.map { max(abs($0.shift.x), abs($0.shift.y)) * scale < 0.01 && abs($0.grow.x - 1) * size.x * scale < 0.02 && abs($0.grow.y - 1) * size.y * scale < 0.02 } ?? false
        u.look.w = !draft && inverse.isEmpty && !exact && shown * scale > pic.scale * 0.75 ? 1 : 0
        u.m = Geometry.float(where_.matrix)
        u.size = SIMD4(Float(size.x), Float(size.y), Float(Double(pic.margin) / pic.scale), Float(max(1, inverse.count)))
        u.frame = SIMD4(Float(comp.width), Float(comp.height), Float(scale), u.frame.w)
        u.pad = pic.pad
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = canvas.tex.mtl
        d.colorAttachments[0].loadAction = .load
        d.colorAttachments[0].storeAction = .store
        guard let r = commands.makeRenderCommandEncoder(descriptor: d) else { return pool.miss() }
        r.label = "layer"
        r.setRenderPipelineState(engine.gpu.pipeline("fs_layer", vertex: "vs_layer"))
        r.setVertexBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
        r.setFragmentBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
        var inv = inverse.isEmpty ? [matrix_identity_float3x3] : inverse
        r.setFragmentBytes(&inv, length: MemoryLayout<simd_float3x3>.stride * inv.count, index: 1)
        r.setFragmentTexture(pic.tex.mtl, index: 0)
        r.setFragmentTexture(matte ?? engine.clear, index: 1)
        // With motion blur one triangle covers the frame; otherwise the picture's own four corners are enough.
        if inverse.isEmpty { r.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4) } else { r.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) }
        r.endEncoding()
    }

    private func withMips(_ p: Picture) -> Picture {
        var q = p
        q.tex = pool.take(p.tex.width, p.tex.height, p.tex.mtl.pixelFormat, mips: true)
        guard q.tex.width == p.tex.width, q.tex.height == p.tex.height, let b = commands.makeBlitCommandEncoder() else { return p }
        b.copy(from: p.tex.mtl, sourceSlice: 0, sourceLevel: 0, to: q.tex.mtl, destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: 1)
        b.generateMipmaps(for: q.tex.mtl)
        b.endEncoding()
        return q
    }

    /// The picture of a clip's matte, and how shaders read it: 1 alpha, 2 alpha inverted, 3 brightness, 4 brightness inverted.
    private func matte(of clip: Clip, _ comp: Comp, at time: Double, scale: Double) throws -> (picture: Picture, kind: Float)? {
        // (A matte can have one of its own. Clips that are each other's have none.)
        guard let m = clip.matte, let c = comp.clip(m.clip), c.id != clip.id, !matting.contains("\(comp.id)/\(c.id)") else { return nil }
        // In a transition a clip is drawn past its ends. A matte that is there at that end goes on with it.
        let own = clip.contains(time) ? time : (time < clip.start ? clip.start : clip.end - comp.frame / 2)
        let shows = c.enabled && c.contains(own), kind = Float((m.kind == .alpha ? 1 : 3) + (m.inverted ? 1 : 0))
        let key = "\(comp.id)/\(c.id)/\(time)/\(scale)/\(shows)"
        if let p = mattes[key] { return (p, kind) }
        // It comes and goes with its own transitions, but without the clips beside it.
        let changes = c.enabled ? running(comp, at: time).filter { $0.from == c.id || $0.to == c.id }.map { ($0, $0.from == c.id ? c : nil, $0.to == c.id ? c : nil) as Change } : []
        let p: Picture
        let before = matting
        matting.formUnion(["\(comp.id)/\(c.id)", "\(comp.id)/\(clip.id)"])
        defer { matting = before }
        if !changes.isEmpty { p = try Stack.roomy { [self] in try run(changes, comp, at: time, scale: scale, nothing: nil) { try flatten($0, comp, at: time, scale: scale) } } }
        else if shows { p = try Stack.roomy { [self] in try flatten(c, comp, at: time, scale: scale) } }
        else { p = Picture(tex: Tex(engine.clear), width: 1, height: 1, margin: 0, scale: scale) }
        mattes[key] = p
        return (p, kind)
    }

    // MARK: Adjustment clips

    /// What is below, with the clip's effects. nil when it changes nothing.
    private func adjusted(_ clip: Clip, _ below: Picture, _ comp: Comp, at time: Double, scale: Double) throws -> Picture? {
        let e = evaluator(comp), t = time - clip.start
        let k = e.value(clip, "opacity", at: t).number / 100
        let list = clip.effects.enumerated().filter { $0.element.enabled && EffectRegistry.shared[$0.element.type]?.onlyHolds != true }
        guard k > 0.001, !list.isEmpty else { return nil }
        func run(_ input: Picture, at t: Double, upTo n: Int) throws -> Picture {
            var p = input
            for (i, fx) in list where i < n {
                guard let def = EffectRegistry.shared[fx.type], def.kind == .filter || def.kind == .generator else {
                    if EffectRegistry.shared[fx.type] == nil { problems[fx.id] = "There is no effect “\(fx.type)” in this version." }
                    continue
                }
                let v = e.values(fx, def, clip: clip, at: t)
                let m = EffectMoment(clip: clip, comp: comp, t: t, progress: (t / max(clip.duration, 1e-6)).clamped(0, 1), duration: clip.duration, zero: clip.start)
                try step()
                do {
                    p = try apply(fx, def, v, to: p, moment: m, covers: true, source: nil) { dt in
                        guard self.depth < 8 else { self.guesses += 1; return nil }
                        let before = try self.compose(comp, at: max(0, clip.start + t + dt), scale: scale, until: clip.id)
                        return try run(before, at: t + dt, upTo: i)
                    }
                } catch let e as TooMuch { throw e } catch { problems[fx.id] = "\(error)" }
            }
            return p
        }
        let changed = try run(below, at: t, upTo: .max)
        let borrowed = Set(clip.effects.compactMap(\.mask))
        let masks = clip.masks.filter { $0.enabled && !borrowed.contains($0.id) }.map { (mask: $0, values: e.values($0, clip: clip, at: t)) }
        let mask = maskCoverage(masks, width: below.width, height: below.height, scale: scale), matte = try matte(of: clip, comp, at: time, scale: scale)
        if k >= 1 && mask == nil && matte == nil && (clip.blend == .normal || clip.blend == .dissolve) { return changed }
        let out = duplicate(below)
        var u = SIMD4<Float>(Float(k), Float(BlendMode.allCases.firstIndex(of: clip.blend) ?? 0), mask == nil ? 0 : 1, matte?.kind ?? 0)
        draw(engine.gpu.pipeline("fs_adjust"), into: out.tex.mtl, load: .load, label: "adjust") { r in
            r.setFragmentBytes(&u, length: 16, index: 0)
            r.setFragmentTexture(changed.tex.mtl, index: 0)
            r.setFragmentTexture(mask?.mtl ?? engine.clear, index: 1)
            r.setFragmentTexture(matte?.picture.tex.mtl ?? engine.clear, index: 2)
        }
        return out
    }

    private func duplicate(_ p: Picture) -> Picture {
        var q = p
        q.tex = pool.take(p.tex.width, p.tex.height)
        copy(p, onto: q)
        return q
    }

    private func copy(_ p: Picture, onto q: Picture) {
        guard p.tex.mtl !== q.tex.mtl else { return }
        draw(engine.gpu.pipeline("fs_scale"), into: q.tex.mtl, label: "copy") { $0.setFragmentTexture(p.tex.mtl, index: 0) }
    }

    // MARK: Output

    func output(_ t: Tex, into target: MTLTexture, background: RGBA, frame: Int) {
        // A hair of noise, less than one step of the format, keeps gradients from banding.
        let eight = [MTLPixelFormat.bgra8Unorm, .rgba8Unorm, .bgra8Unorm_srgb].contains(target.pixelFormat)
        var u = (SIMD4<Float>(Float(background.r), Float(background.g), Float(background.b), Float(background.a)), SIMD4<Float>(eight ? 0.5 / 255 : 0, Float(frame % 64) * 3.7, 0, 0))
        draw(engine.gpu.pipeline("fs_output", format: target.pixelFormat), into: target, label: "output") { e in
            e.setFragmentBytes(&u, length: 32, index: 0)
            e.setFragmentTexture(t.mtl, index: 0)
        }
    }
}

extension EffectDef {
    /// It draws the bands and the wave of the sound.
    func showsSound(_ v: ParamValues) -> Bool {
        func shows(_ a: EffectAsset) -> Bool {
            switch a {
            case .sound: return true
            case .when(let needed, let b): return needed(v) && shows(b)
            default: return false
            }
        }
        return assets.contains(where: shows)
    }

    /// The result depends on when it is drawn, not only on its settings and the picture it gets.
    func moves(_ v: ParamValues) -> Bool {
        let rests = still?(v) ?? false
        if animated, !rests { return true }
        switch memory {
        case .none: break
        case .held(let rate): if rate(v) > 0 { return true }
        default: return true
        }
        func moving(_ a: EffectAsset) -> Bool {
            switch a {
            case .lines, .linesAt: return !rests
            case .sound, .media, .subject, .faces: return true
            case .glyphs, .blueNoise: return false
            case .when(let needed, let b): return needed(v) && moving(b)
            }
        }
        return assets.contains(where: moving)
    }
}
