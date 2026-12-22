import Foundation
import Metal
import simd
import VFXCore

struct SourceUniforms {
    var uvA = SIMD4<Float>(1, 0, 0, 1), uvB = SIMD4<Float>(0, 0, 1, 0)
    var yuv0 = SIMD4<Float>.zero, yuv1 = SIMD4<Float>.zero, yuv2 = SIMD4<Float>.zero
    var color = SIMD4<Float>(0, 0, 1, 1), crop = SIMD4<Float>(0, 0, 1, 1), cropMore = SIMD4<Float>.zero, size = SIMD4<Float>.zero, pad = SIMD4<Float>(0, 0, 1, 1)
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
        /// Two clips (or one and nothing) mixed by a transition, already flat.
        case mixed(Picture, BlendMode)
        /// A transition that involves an adjustment clip works on everything below.
        case adjusting(TransitionWindow, Clip?, Clip?)
    }

    // MARK: A whole frame

    /// Draws a composition at a time, over nothing. `until` stops below that clip.
    func compose(_ comp: Comp, at time: Double, scale: Double, until stop: ID? = nil) throws -> Picture {
        depth += 1
        defer { depth -= 1 }
        guard depth <= 12 else { throw CommandError("The compositions are nested too deep.") }
        let w = max(1, Int((Double(comp.width) * scale).rounded())), h = max(1, Int((Double(comp.height) * scale).rounded()))
        let canvas = Picture(tex: pool.take(w, h), width: w, height: h, margin: 0, scale: scale)
        clear(canvas.tex.mtl)

        let mattes = Set(comp.clips.compactMap { $0.matte?.clip })
        let solo = comp.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
        func shows(_ c: Clip) -> Bool { c.enabled && c.kind.isVisual && !mattes.contains(c.id) && !comp.lane(c.lane).hidden && (!solo || c.solo) }

        var items: [(lane: Int, start: Double, item: Item, clips: [ID])] = []
        var flat: [ID: Picture] = [:]
        for win in Timeline.transitions(comp).sorted(by: { $0.start < $1.start }) where time >= win.start - .sameTime && time < win.end - .sameTime {
            let a = comp.clip(win.from).flatMap { shows($0) ? $0 : nil }, b = comp.clip(win.to).flatMap { shows($0) ? $0 : nil }
            guard let lead = b ?? a else { continue }
            let ids = [a?.id, b?.id].compactMap { $0 }
            if a?.kind == .adjustment || b?.kind == .adjustment {
                items.append((lead.lane, lead.start, .adjusting(win, a, b), ids))
                continue
            }
            // A short clip can still be arriving when it starts to leave: the second transition works on the result of the first.
            let from = try a.map { try flat[$0.id] ?? flatten($0, comp, at: time, scale: scale) }
            let to = try b.map { try flat[$0.id] ?? flatten($0, comp, at: time, scale: scale) }
            let mixed = try transition(win, from: from, to: to, lead, comp, at: time, scale: scale)
            items.removeAll { !Set($0.clips).isDisjoint(with: ids) }
            for i in ids { flat[i] = mixed }
            let blend = a != nil && b != nil && a!.blend != b!.blend ? BlendMode.normal : lead.blend
            items.append((lead.lane, lead.start, .mixed(mixed, blend), ids))
        }
        let taken = Set(items.flatMap(\.clips))
        for c in comp.clips where c.contains(time) && !taken.contains(c.id) && shows(c) { items.append((c.lane, c.start, .clip(c), [c.id])) }
        items.sort { $0.lane == $1.lane ? $0.start < $1.start : $0.lane < $1.lane }

        for i in items {
            if let stop, i.clips.contains(stop) { break }
            switch i.item {
            case .clip(let c):
                if c.kind == .adjustment {
                    if let p = try adjusted(c, canvas, comp, at: time, scale: scale) { copy(p, onto: canvas) }
                } else if let l = try layer(c, comp, at: time, scale: scale) {
                    try place(l, c, comp, at: time, scale: scale, onto: canvas, blend: c.blend, matte: true)
                }
            case .mixed(let p, let blend):
                placeFlat(p, onto: canvas, comp, scale: scale, blend: blend)
            case .adjusting(let win, let a, let b):
                func with(_ c: Clip?) throws -> Picture {
                    guard let c else { return canvas }
                    if c.kind == .adjustment { return try adjusted(c, canvas, comp, at: time, scale: scale) ?? canvas }
                    let p = duplicate(canvas)
                    if let l = try layer(c, comp, at: time, scale: scale) { try place(l, c, comp, at: time, scale: scale, onto: p, blend: c.blend, matte: true) }
                    return p
                }
                copy(try transition(win, from: try with(a), to: try with(b), (b ?? a)!, comp, at: time, scale: scale), onto: canvas)
            }
        }
        return canvas
    }

    /// One clip alone in a clear frame.
    private func flatten(_ c: Clip, _ comp: Comp, at time: Double, scale: Double) throws -> Picture {
        let w = max(1, Int((Double(comp.width) * scale).rounded())), h = max(1, Int((Double(comp.height) * scale).rounded()))
        let p = Picture(tex: pool.take(w, h), width: w, height: h, margin: 0, scale: scale)
        clear(p.tex.mtl)
        if let l = try layer(c, comp, at: time, scale: scale) { try place(l, c, comp, at: time, scale: scale, onto: p, blend: .normal, matte: true) }
        return p
    }

    private func transition(_ win: TransitionWindow, from: Picture?, to: Picture?, _ lead: Clip, _ comp: Comp, at time: Double, scale: Double) throws -> Picture {
        let like = (to ?? from)!
        func empty() -> Picture { var p = like; p.tex = Tex(engine.clear); return p }
        let a = from ?? empty(), b = to ?? empty()
        let progress = win.progress(at: time)
        guard let def = EffectRegistry.shared[win.transition.type], def.kind == .transition else {
            problems[win.owner] = "There is no transition “\(win.transition.type)”."
            return progress < 0.5 ? a : b
        }
        let fx = Effect(id: "\(win.owner).\(win.atStart ? "in" : "out")", type: def.id, params: win.transition.params)
        let e = evaluator(comp)
        let v = e.values(fx, def, clip: lead, at: time - lead.start)
        var a2 = a
        // The outgoing picture sets the size the transition works at, so it can't be the empty one.
        if from == nil { a2 = like; a2.tex = pool.take(like.tex.width, like.tex.height); clear(a2.tex.mtl) }
        let m = EffectMoment(clip: lead, comp: comp, t: time - win.start, progress: progress, duration: win.end - win.start, zero: win.start)
        do { return try apply(fx, def, v, to: a2, second: b, moment: m, covers: true, source: nil, earlier: nil) } catch {
            problems[win.owner] = "\(error)"
            return progress < 0.5 ? a : b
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
        guard depth <= 12 else { return nil }
        let e = evaluator(comp)
        let effects = clip.effects.prefix(limit ?? clip.effects.count).filter(\.enabled).compactMap { fx -> (Effect, EffectDef, ParamValues)? in
            guard let def = EffectRegistry.shared[fx.type], def.kind == .filter || def.kind == .generator else {
                if EffectRegistry.shared[fx.type] == nil { problems[fx.id] = "There is no effect “\(fx.type)” in this version." }
                return nil
            }
            return (fx, def, e.values(fx, def, clip: clip, at: t))
        }
        guard let content = try content(of: clip, comp, at: t, scale: scale, hasEffects: !effects.isEmpty) else { return nil }

        // Masks an effect uses to limit itself don't cut the clip.
        let borrowed = Set(clip.effects.compactMap(\.mask))
        let masks = clip.masks.filter { $0.enabled && !borrowed.contains($0.id) }.map { (mask: $0, values: e.values($0, clip: clip, at: t)) }

        var h = Hasher()
        h.combine(clip.id); h.combine(content.identity); h.combine(content.width); h.combine(content.height)
        for m in masks { h.combine(m.mask.shape); h.combine(m.mask.mode); h.combine(m.mask.inverted); h.combine(m.values) }
        var moves = false
        for (fx, def, v) in effects {
            h.combine(fx.id); h.combine(fx.type); h.combine(v)
            if let k = fx.mask, let m = clip.masks.first(where: { $0.id == k }) { h.combine(m.shape); h.combine(m.inverted); h.combine(e.values(m, clip: clip, at: t)) }
            if def.moves(v) { moves = true }
        }
        // A solid carries generators: they take its place, and its color only shows behind them when someone chose one.
        let carrier = clip.kind == .solid && effects.contains { $0.1.kind == .generator }, colored = clip.props["color"] != nil
        if carrier { h.combine(colored) }
        if moves { h.combine(t); h.combine(fingerprint) }
        let key = h.finalize(), slot = "\(comp.id)/\(clip.id)/\(depth)"
        if limit == nil, let hit = engine.pictures.get(slot, key) { return (hit.picture, content.size) }

        var pic = try content.draw(masks.isEmpty ? nil : maskCoverage(masks, width: content.width, height: content.height, scale: content.density))
        let covers = content.opaque && masks.isEmpty && alwaysCovers(clip, content.size, comp, e)
        let list = clip.effects
        var shape: Picture?, started = false
        for (fx, def, v) in effects {
            var m = EffectMoment(clip: clip, comp: comp, t: t, progress: (t / max(clip.duration, 1e-6)).clamped(0, 1), duration: clip.duration, zero: clip.start)
            if carrier, def.kind == .generator {
                if !started, !content.opaque || !masks.isEmpty { shape = pic }
                m.ground = (shape, !started && !colored)
                started = true
            }
            let i = list.firstIndex { $0.id == fx.id } ?? 0
            do {
                pic = try apply(fx, def, v, to: pic, moment: m, covers: covers, source: content.frame) { dt in
                    try self.processed(clip, comp, at: t + dt, scale: scale, upTo: i)?.picture
                }
            } catch { problems[fx.id] = "\(error)" }
        }
        if limit == nil { engine.pictures.put(slot, key, pic, content.frame) }
        return (pic, content.size)
    }

    /// Everything the project is made of, as a number that changes with it.
    var fingerprint: Int {
        if let f = fingerprintCache { return f }
        var h = Hasher()
        h.combine(project.comps); h.combine(project.media)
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
        var opaque: Bool
        var frame: SourceFrame?
        var draw: (Tex?) throws -> Picture
    }

    private func content(of clip: Clip, _ comp: Comp, at t: Double, scale: Double, hasEffects: Bool) throws -> Content? {
        let e = evaluator(comp)
        // Drawn as large as it ever gets, so it stays sharp and effects don't change size while it moves.
        let grow = Geometry.largestScale(clip, e)
        let need = scale * (hasEffects ? max(1, grow) : max(0.05, grow))
        /// Pixels for a picture of this size, and how many of them there are per composition pixel.
        func pixels(_ s: Vec2, native: Double = .infinity) -> (Int, Int, Double) {
            var d = min(need, max(native, scale))
            d = min(d, 8192 / max(s.x, s.y, 1))
            return (max(1, Int((s.x * d).rounded())), max(1, Int((s.y * d).rounded())), d)
        }
        var h = Hasher()
        h.combine(clip.kind)

        switch clip.kind {
        case .video, .image:
            guard let item = project.item(clip.media) else { problems[clip.id] = "Its media is gone from the project."; return missing(comp, clip, pixels(comp.size)) }
            let source = clip.kind == .image ? 0 : clip.pictureTime(at: t, frame: comp.frame)
            let wanted = Int(Double(max(comp.width, comp.height)) * need) + 1
            guard let f = engine.media?.frame(item, project: project.id, at: source, viewer: "\(comp.id).\(clip.id)", longSide: wanted) else {
                problems[clip.id] = "“\(item.name)” can't be read: \(item.path)"
                let s = Geometry.fitted(Double(max(1, item.width)), Double(max(1, item.height)), clip.fit, in: comp.size)
                return missing(comp, clip, pixels(s), s)
            }
            hold(f)
            // Sizes come from the project, so a smaller stand-in for the file changes nothing.
            let iw = Double(item.width > 0 ? item.width : f.uprightWidth), ih = Double(item.height > 0 ? item.height : f.uprightHeight)
            let s = Geometry.fitted(iw, ih, clip.fit, in: comp.size)
            let (w, h2, d) = pixels(s, native: iw / max(s.x, 1))
            let crop = cropValues(clip, e, t)
            h.combine(f.identity); h.combine(crop)
            return Content(size: s, width: w, height: h2, density: d, identity: h.finalize(), opaque: !f.hasAlpha, frame: f) { mask in
                try self.sourcePicture(f, width: w, height: h2, scale: d, crop: crop, mask: mask)
            }
        case .comp:
            guard let inner = project.comp(clip.comp) else { problems[clip.id] = "The composition it plays is gone."; return missing(comp, clip, pixels(comp.size)) }
            let s = Geometry.fitted(Double(inner.width), Double(inner.height), clip.fit, in: comp.size)
            let (w, h2, d) = pixels(s)
            let crop = cropValues(clip, e, t)
            let time = inner.rate.time(ofFrame: inner.rate.frame(at: clip.pictureTime(at: t, frame: comp.frame).clamped(0, max(0, inner.duration - inner.frame))))
            h.combine(time); h.combine(crop); h.combine(fingerprint)
            return Content(size: s, width: w, height: h2, density: d, identity: h.finalize(), opaque: false, frame: nil) { mask in
                let p = try self.compose(inner, at: time, scale: Double(w) / Double(inner.width))
                return try self.finished(p.tex, width: w, height: h2, scale: d, crop: crop, mask: mask)
            }
        case .solid:
            let s = comp.size, (w, h2, d) = pixels(s)
            let c = e.value(clip, "color", at: t).color, crop = cropValues(clip, e, t)
            h.combine(c); h.combine(crop)
            return Content(size: s, width: w, height: h2, density: d, identity: h.finalize(), opaque: c.a >= 1, frame: nil) { mask in
                let one = self.pool.take(w, h2)
                self.clear(one.mtl, MTLClearColor(red: c.r * c.a, green: c.g * c.a, blue: c.b * c.a, alpha: c.a))
                if crop == nil && mask == nil { return Picture(tex: one, width: w, height: h2, scale: d) }
                return try self.finished(one, width: w, height: h2, scale: d, crop: crop, mask: mask)
            }
        case .text, .shape:
            var v = e.values(clip, at: t)
            // Where it is doesn't change what it looks like.
            for p in ClipProps.transform { v.values[p.id] = nil }
            let s = clip.kind == .text ? TextDrawing.size(v) : ShapeDrawing.size(v)
            guard s.x > 0.01, s.y > 0.01 else { return nil }
            let (w, h2, d) = pixels(s)
            h.combine(v)
            return Content(size: s, width: w, height: h2, density: d, identity: h.finalize(), opaque: false, frame: nil) { mask in
                let p = clip.kind == .text ? try TextDrawing.picture(v, size: s, density: d, self) : try ShapeDrawing.picture(v, size: s, density: d, self)
                guard let mask else { return p }
                return self.masked(p, mask)
            }
        case .adjustment, .audio, .null:
            return nil
        }
    }

    private func cropValues(_ clip: Clip, _ e: Evaluator, _ t: Double) -> ParamValues? {
        guard ClipProps.crop.contains(where: { clip.props[$0.id] != nil }) else { return nil }
        return ParamValues(Dictionary(uniqueKeysWithValues: ClipProps.crop.map { ($0.id, e.value(clip, $0.id, at: t)) }))
    }

    /// Stands in for a file that isn't there.
    private func missing(_ comp: Comp, _ clip: Clip, _ px: (Int, Int, Double), _ size: Vec2? = nil) -> Content {
        Content(size: size ?? comp.size, width: px.0, height: px.1, density: px.2, identity: 404, opaque: true, frame: nil) { _ in
            let p = Picture(tex: self.pool.take(px.0, px.1), width: px.0, height: px.1, scale: px.2)
            var u = SIMD4<Float>(Float(px.2 * comp.unit), 0, 0, 0)
            self.draw(self.engine.gpu.pipeline("fs_missing"), into: p.tex.mtl, label: "missing") { $0.setFragmentBytes(&u, length: 16, index: 0) }
            return p
        }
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
        let shrink = max(Double(f.uprightWidth) / Double(width), Double(f.uprightHeight) / Double(height))
        u.uvB.z = Float(min(6, max(1, (shrink / 1.6).rounded(.up))))
        u.uvB.w = shrink < 0.97 && !draft ? 1 : 0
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

    /// Crops and masks a picture that is already in our colors.
    private func finished(_ t: Tex, width: Int, height: Int, scale: Double, crop: ParamValues?, mask: Tex?) throws -> Picture {
        if crop == nil, mask == nil, t.width == width, t.height == height { return Picture(tex: t, width: width, height: height, scale: scale) }
        return render("fs_sourceRGB", t.mtl, engine.clear, SourceUniforms(), width: width, height: height, scale: scale, crop: crop, mask: mask, stored: (t.width, t.height))
    }

    private func render(_ name: String, _ a: MTLTexture, _ b: MTLTexture, _ base: SourceUniforms, width: Int, height: Int, scale: Double, crop: ParamValues?, mask: Tex?, stored: (Int, Int)) -> Picture {
        var u = base
        u.size = SIMD4(Float(width), Float(height), Float(stored.0), Float(stored.1))
        if let c = crop {
            let l = c["cropLeft"] / 100, r = 1 - c["cropRight"] / 100, t = c["cropTop"] / 100, b = 1 - c["cropBottom"] / 100
            u.crop = SIMD4(Float(l), Float(t), Float(max(l, r)), Float(max(t, b)))
            let side = min(max(0, r - l) * Double(width), max(0, b - t) * Double(height))
            u.cropMore.x = Float(c["cropRound"] / 100 * side / 2)
            u.cropMore.y = Float(c["cropFeather"] * scale)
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

    private func masked(_ p: Picture, _ mask: Tex) -> Picture {
        // The mask is laid out like the picture without its margin.
        let m = p.margin == 0 ? mask : withMargin(Picture(tex: mask, width: p.width, height: p.height, margin: 0, scale: p.scale), p.margin).tex
        var q = p
        q.tex = pool.take(p.tex.width, p.tex.height)
        draw(engine.gpu.pipeline("fs_times"), into: q.tex.mtl, label: "mask") { e in
            e.setFragmentTexture(p.tex.mtl, index: 0)
            e.setFragmentTexture(m.mtl, index: 1)
        }
        return q
    }

    // MARK: Placing

    private func place(_ l: Layer, _ clip: Clip, _ comp: Comp, at time: Double, scale: Double, onto canvas: Picture, blend: BlendMode, matte useMatte: Bool) throws {
        let e = evaluator(comp)
        var u = LayerUniforms()
        u.look.x = Float(e.value(clip, "opacity", at: time - clip.start).number / 100)
        u.look.y = Float(BlendMode.allCases.firstIndex(of: blend) ?? 0)
        var matte: MTLTexture?
        if useMatte, let m = clip.matte, let c = comp.clip(m.clip), c.id != clip.id {
            matte = try self.matte(c, comp, at: time, scale: scale).tex.mtl
            u.look.z = Float((m.kind == .alpha ? 1 : 3) + (m.inverted ? 1 : 0))
        }
        // Motion blur: where it is at several moments while the shutter is open.
        var inverse: [simd_float3x3] = []
        if clip.motionBlur, comp.shutter > 0, !Geometry.isStill(clip, e) {
            let open = comp.shutter / 360 * comp.frame, n = draft ? 8 : 20
            let places = (0..<n).map { Geometry.placement(clip, size: l.size, e, time: time + (Double($0) / Double(n - 1) - 0.5) * open) }
            if moved(places) * scale > 0.75 { inverse = places.map { Geometry.float($0.inverse) } }
        }
        try stamp(l.picture, size: l.size, l.placement, &u, inverse, matte: matte, onto: canvas, comp, scale: scale)
    }

    /// How far any corner travels between the moments, in composition pixels.
    private func moved(_ p: [Placement3D]) -> Double {
        guard let a = p.first?.corners else { return 0 }
        var far = 0.0
        for q in p.dropFirst() { if let c = q.corners { for i in 0..<4 { far = max(far, (c[i] - a[i]).length) } } else { return .infinity } }
        return far
    }

    /// A picture the size of the frame, put straight onto it.
    private func placeFlat(_ p: Picture, onto canvas: Picture, _ comp: Comp, scale: Double, blend: BlendMode) {
        var u = LayerUniforms()
        u.look.x = 1
        u.look.y = Float(BlendMode.allCases.firstIndex(of: blend) ?? 0)
        try? stamp(p, size: comp.size, Placement3D(matrix: matrix_identity_double4x4, size: comp.size), &u, [], matte: nil, onto: canvas, comp, scale: scale)
    }

    private func stamp(_ picture: Picture, size: Vec2, _ where_: Placement3D, _ u: inout LayerUniforms, _ inverse: [simd_float3x3], matte: MTLTexture?, onto canvas: Picture, _ comp: Comp, scale: Double) throws {
        var pic = picture
        // Drawn much smaller than it is: average instead of skipping pixels.
        if let c = where_.corners {
            let shown = max((c[1] - c[0]).length / max(size.x, 1), (c[3] - c[0]).length / max(size.y, 1)) * scale
            if shown < pic.scale * 0.6 { pic = withMips(pic) }
        }
        u.m = Geometry.float(where_.matrix)
        u.size = SIMD4(Float(size.x), Float(size.y), Float(Double(pic.margin) / pic.scale), Float(max(1, inverse.count)))
        u.frame = SIMD4(Float(comp.width), Float(comp.height), Float(scale), 0)
        u.pad = pic.pad
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = canvas.tex.mtl
        d.colorAttachments[0].loadAction = .load
        d.colorAttachments[0].storeAction = .store
        guard let r = commands.makeRenderCommandEncoder(descriptor: d) else { return }
        r.label = "layer"
        r.setRenderPipelineState(engine.gpu.pipeline("fs_layer", vertex: "vs_layer"))
        r.setVertexBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
        r.setFragmentBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
        var inv = inverse.isEmpty ? [matrix_identity_float3x3] : inverse
        r.setFragmentBytes(&inv, length: MemoryLayout<simd_float3x3>.stride * inv.count, index: 1)
        r.setFragmentTexture(pic.tex.mtl, index: 0)
        r.setFragmentTexture(matte ?? engine.clear, index: 1)
        // With motion blur one triangle covers the frame; otherwise the picture's own four corners do.
        if inverse.isEmpty { r.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4) } else { r.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) }
        r.endEncoding()
    }

    private func withMips(_ p: Picture) -> Picture {
        var q = p
        q.tex = pool.take(p.tex.width, p.tex.height, .rgba16Float, mips: true)
        guard let b = commands.makeBlitCommandEncoder() else { return p }
        b.copy(from: p.tex.mtl, sourceSlice: 0, sourceLevel: 0, to: q.tex.mtl, destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: 1)
        b.generateMipmaps(for: q.tex.mtl)
        b.endEncoding()
        return q
    }

    private func matte(_ c: Clip, _ comp: Comp, at time: Double, scale: Double) throws -> Picture {
        let key = "\(comp.id)/\(c.id)/\(time)/\(scale)"
        if let p = mattes[key] { return p }
        let w = max(1, Int((Double(comp.width) * scale).rounded())), h = max(1, Int((Double(comp.height) * scale).rounded()))
        let p = Picture(tex: pool.take(w, h), width: w, height: h, margin: 0, scale: scale)
        clear(p.tex.mtl)
        if c.enabled, c.contains(time), let l = try layer(c, comp, at: time, scale: scale) { try place(l, c, comp, at: time, scale: scale, onto: p, blend: .normal, matte: false) }
        mattes[key] = p
        return p
    }

    // MARK: Adjustment clips

    /// What is below, with the clip's effects. nil when it changes nothing.
    private func adjusted(_ clip: Clip, _ below: Picture, _ comp: Comp, at time: Double, scale: Double) throws -> Picture? {
        let e = evaluator(comp), t = time - clip.start
        let k = e.value(clip, "opacity", at: t).number / 100
        let list = clip.effects.enumerated().filter { $0.element.enabled }
        guard k > 0.001, !list.isEmpty else { return nil }
        func run(_ input: Picture, at t: Double, upTo n: Int) throws -> Picture {
            var p = input
            for (i, fx) in list where i < n {
                guard let def = EffectRegistry.shared[fx.type], def.kind == .filter || def.kind == .generator else { problems[fx.id] = "There is no effect “\(fx.type)” in this version."; continue }
                let v = e.values(fx, def, clip: clip, at: t)
                let m = EffectMoment(clip: clip, comp: comp, t: t, progress: (t / max(clip.duration, 1e-6)).clamped(0, 1), duration: clip.duration, zero: clip.start)
                do {
                    p = try apply(fx, def, v, to: p, moment: m, covers: true, source: nil) { dt in
                        guard self.depth < 8 else { return nil }
                        let before = try self.compose(comp, at: max(0, clip.start + t + dt), scale: scale, until: clip.id)
                        return try run(before, at: t + dt, upTo: i)
                    }
                } catch { problems[fx.id] = "\(error)" }
            }
            return p
        }
        let changed = try run(below, at: t, upTo: .max)
        let borrowed = Set(clip.effects.compactMap(\.mask))
        let masks = clip.masks.filter { $0.enabled && !borrowed.contains($0.id) }.map { (mask: $0, values: e.values($0, clip: clip, at: t)) }
        let mask = maskCoverage(masks, width: below.width, height: below.height, scale: scale)
        if k >= 1 && mask == nil && (clip.blend == .normal || clip.blend == .dissolve) { return changed }
        let out = duplicate(below)
        var u = SIMD4<Float>(Float(k), Float(BlendMode.allCases.firstIndex(of: clip.blend) ?? 0), mask == nil ? 0 : 1, 0)
        draw(engine.gpu.pipeline("fs_adjust"), into: out.tex.mtl, load: .load, label: "adjust") { r in
            r.setFragmentBytes(&u, length: 16, index: 0)
            r.setFragmentTexture(changed.tex.mtl, index: 0)
            r.setFragmentTexture(mask?.mtl ?? engine.clear, index: 1)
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
    /// The result depends on when it is drawn, not only on its settings and the picture it gets.
    func moves(_ v: ParamValues) -> Bool {
        let rests = still?(v) ?? false
        if animated, !rests { return true }
        if case .none = memory {} else { return true }
        func moving(_ a: EffectAsset) -> Bool {
            switch a {
            case .lines, .linesAt: return !rests
            case .sound, .media, .subject: return true
            case .glyphs, .blueNoise: return false
            case .when(let needed, let b): return needed(v) && moving(b)
            }
        }
        return assets.contains(where: moving)
    }
}
