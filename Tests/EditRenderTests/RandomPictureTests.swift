import CoreGraphics
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Metal
import Testing

/// Random projects, the same ones every time: a frame has to look the same however it is reached. `RV_FUZZ=50` tries fifty times as many,
/// with all effects instead of some.
@Suite(.serialized) struct RandomPictureTests {
    static let more = ProcessInfo.processInfo.environment["RV_FUZZ"].flatMap { Int($0) } ?? 0
    /// One of each kind there is: still, moving by themselves, with room around them, looking back in time, with steps, generators.
    static let some = ["gaussianBlur", "glow", "dropShadow", "trails", "echo", "ghostFrames", "filmGrain", "gradient", "duotone", "tileMosaic", "wave", "outline", "videoFeedback", "rgbSplit", "camcorder", "beatPulse"]

    init() { EffectLibrary.install() }

    // MARK: Chance

    struct Dice {
        private var s: UInt64
        init(_ seed: Int) { s = UInt64(truncatingIfNeeded: seed + 1) &* 0x9E37_79B9_7F4A_7C15 | 1; for _ in 0..<8 { _ = next() } }
        mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
        mutating func upTo(_ n: Int) -> Int { Int(next() >> 1) % max(1, n) }
        mutating func pick<T>(_ a: [T]) -> T { a[upTo(a.count)] }
        mutating func chance(_ p: Double) -> Bool { Double(upTo(10_000)) < p * 10_000 }
        mutating func number(_ a: Double, _ b: Double) -> Double { ((a + (b - a) * Double(upTo(1001)) / 1000) * 100).rounded() / 100 }
    }

    /// Videos and images made of blocks, with something that moves in the videos. Counts what is asked for.
    final class Reel: MediaSource, @unchecked Sendable {
        private let lock = NSLock()
        private var made: [Int: MTLTexture] = [:]
        func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? {
            let n = item.kind == .image ? 0 : Int((time * 30 + 1e-3).rounded(.down)), w = item.width, h = item.height
            var key = Hasher()
            key.combine(item.path); key.combine(n)
            let id = key.finalize()
            lock.lock(); defer { lock.unlock() }
            var t = made[id]
            if t == nil {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
                d.usage = .shaderRead
                d.storageMode = .shared
                var bytes = [UInt8](repeating: 255, count: w * h * 4)
                let base = item.path.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFF }, clear = item.path.hasSuffix(".png")
                for y in 0..<h { for x in 0..<w {
                    let i = (y * w + x) * 4, block = (x / 9 + y / 7 * 13 + base) &* 2_654_435, on = abs(x - (n * 3) % w) < 6 && abs(y - h / 2) < 8
                    for c in 0..<3 { bytes[i + c] = on ? 250 : UInt8((block >> (c * 5)) & 255) }
                    if clear, (x / 9 + y / 7) % 3 == 0 { for c in 0..<4 { bytes[i + c] = 0 } }
                } }
                t = GPU.shared.device.makeTexture(descriptor: d)
                t?.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
                if made.count > 400 { made = [:] }
                made[id] = t
            }
            guard let t else { return nil }
            var f = SourceFrame(planes: .rgba(t), width: w, height: h, identity: id)
            f.hasAlpha = item.path.hasSuffix(".png")
            return f
        }
        func way(_ item: MediaItem, project: ID, at time: Double) -> (next: Double, part: Double, rate: Double)? {
            let x = time * 30 + 1e-3, n = x.rounded(.down)
            return ((n + 1) / 30, x - n, 30)
        }
    }

    // MARK: Projects

    static let kinds: [ClipKind] = [.solid, .video, .video, .image, .text, .shape, .adjustment, .comp]
    static let transitions = ["crossfade", "dipToColor", "whipPan", "slide", "zoomThrough", "lightLeakCut"]

    static func effects(_ all: Bool) -> [EffectDef] {
        let list = EffectRegistry.shared.all.filter { ($0.kind == .filter || $0.kind == .generator) && !$0.custom }
        return all ? list : list.filter { some.contains($0.id) }
    }

    static func value(_ s: ParamSpec, _ d: inout Dice) -> Value? {
        switch s.kind {
        case .number, .angle:
            let r = s.slider ?? s.range ?? 0...100
            var x = d.number(r.lowerBound, r.upperBound)
            if s.integer { x = x.rounded() }
            return .number(x)
        case .point: let r = s.slider ?? 0...100; return .point(Vec2(d.number(r.lowerBound, r.upperBound), d.number(r.lowerBound, r.upperBound)))
        case .color: return .color(RGBA(d.number(0, 1), d.number(0, 1), d.number(0, 1), d.chance(0.8) ? 1 : d.number(0, 1)))
        case .toggle: return .bool(d.chance(0.5))
        case .choice: return .text(d.pick(s.options).id)
        case .text: return .text(d.pick(["A", "Hey", "Two\nlines"]))
        case .curve: return .curve([Vec2(0, d.number(0, 0.4)), Vec2(0.5, d.number(0.2, 0.8)), Vec2(1, d.number(0.6, 1))])
        case .font, .lut, .media, .look, .outline: return nil
        }
    }

    static func prop(_ s: ParamSpec, _ d: inout Dice, frames: Int) -> Prop? {
        guard let v = value(s, &d) else { return nil }
        var p = Prop(v)
        if s.animatable, d.chance(0.3) {
            for t in Set((0..<(1 + d.upTo(3))).map { _ in d.upTo(frames + 1) }).sorted() { if let v = value(s, &d) { p.keys.append(Keyframe(Double(t) / 30, v)) } }
        }
        return p
    }

    static func effect(_ id: ID, _ d: inout Dice, all: Bool, frames: Int) -> Effect {
        let def = d.pick(effects(all))
        var e = Effect(id: id, type: def.id)
        for _ in 0..<d.upTo(4) { let s = d.pick(def.allParams); e.params[s.id] = prop(s, &d, frames: frames) }
        return e
    }

    /// - Parameter rich: always with effects, and more often with masks.
    static func clip(_ id: ID, _ d: inout Dice, comps: [ID], all: Bool, frames: Int, rich: Bool = false) -> Clip {
        var kind = d.pick(kinds)
        if kind == .comp, comps.isEmpty { kind = .solid }
        var c = Clip(id: id, kind: kind, lane: d.upTo(5) - 1, start: d.pick([0, 0, 0, 6, 11]) / 30, duration: Double(d.pick([frames, frames, frames / 2, 7])) / 30)
        switch kind {
        case .video: c.media = d.pick(["v1", "v2"]); c.sourceIn = d.pick([0, 0.4]); c.speed = d.pick([1, 1, 1, 2, 0.5]); c.fit = d.pick(FitMode.allCases); c.reversed = d.chance(0.1)
        case .image: c.media = d.pick(["i1", "i2"]); c.fit = d.pick(FitMode.allCases)
        case .comp: c.comp = d.pick(comps)
        case .text: c.props["text"] = Prop("Hey"); c.props["size"] = 300
        default: break
        }
        // Small moves, so that something stays in the picture.
        let near: [String: ClosedRange<Double>] = ["position": -40...40, "anchor": -20...20, "scale": 20...160, "rotationX": -50...50, "rotationY": -50...50, "depth": -100...40, "size": 60...500, "opacity": 0...140]
        let specs = c.specs.filter { !["volume", "pan", "fadeIn", "fadeOut", "timeRemap", "text"].contains($0.id) }
        for _ in 0..<d.upTo(5) {
            let s = d.pick(specs), r = near[s.id]
            c.props[s.id] = prop(r.map { ParamSpec(id: s.id, name: s.name, kind: s.kind, def: s.def, range: s.range, slider: $0) } ?? s, &d, frames: frames)
        }
        if d.chance(rich ? 0.5 : 0.25) {
            for i in 0...d.upTo(2) {
                var m = Mask(id: "\(id)m\(i)", shape: d.pick([.rectangle, .ellipse]), mode: d.pick(Mask.Mode.allCases), inverted: d.chance(0.3))
                for _ in 0..<d.upTo(4) { let s = d.pick(ClipProps.mask); m.props[s.id] = prop(s, &d, frames: frames) }
                c.masks.append(m)
            }
        }
        for i in 0..<d.pick(kind == .adjustment || rich ? [1, 1, 2] : [0, 0, 1, 1, 2]) {
            var e = effect("\(id)e\(i)", &d, all: all, frames: frames)
            if let m = c.masks.first, d.chance(0.3) { e.mask = m.id }
            c.effects.append(e)
        }
        if d.chance(0.3) { c.blend = d.pick(BlendMode.allCases) }
        c.motionBlur = d.chance(0.25)
        if d.chance(0.2) { c.transitionIn = transition(&d) }
        if d.chance(0.2) { c.transitionOut = transition(&d) }
        return c
    }

    static func transition(_ d: inout Dice) -> Transition {
        Transition(type: d.pick(transitions), duration: Double(d.pick([4, 9, 14])) / 30, align: d.pick(Transition.Align.allCases))
    }

    static func comp(_ id: ID, _ d: inout Dice, inner: [ID], all: Bool, size: (Int, Int), few: Bool, frames: Int = 20) -> Comp {
        var c = Comp(id: id, name: id, width: size.0, height: size.1, fps: d.pick([30, 30, 30, 24, 60]))
        c.background = d.pick([.black, .white, RGBA(0.2, 0.4, 0.6)])
        for i in 0..<(few ? 1 + d.upTo(2) : 2 + d.upTo(4)) { c.clips.append(clip("\(id)\(i)", &d, comps: inner, all: all, frames: frames, rich: few)) }
        for i in c.clips.indices {
            if d.chance(0.15) { let other = d.pick(c.clips).id; if other != c.clips[i].id { c.clips[i].matte = Matte(clip: other, kind: d.pick([.alpha, .luma]), inverted: d.chance(0.4)) } }
            if d.chance(0.15) { let other = d.pick(c.clips).id; if other != c.clips[i].id { c.clips[i].parent = other } }
        }
        for i in 0..<d.upTo(3) { c.markers.append(Marker(id: "b\(i)", t: Double(d.upTo(frames)) / 30, kind: .beat)) }
        return c
    }

    static func project(_ d: inout Dice, all: Bool, few: Bool = false, size: (Int, Int) = (96, 54)) -> Project {
        var p = Project(id: "f", name: "F", width: size.0, height: size.1, fps: 30)
        p.media = [MediaItem(id: "v1", name: "V1", kind: .video, path: "/v1.mov", duration: 20, width: 96, height: 54), MediaItem(id: "v2", name: "V2", kind: .video, path: "/v2.mov", duration: 20, width: 40, height: 60),
                   MediaItem(id: "i1", name: "I1", kind: .image, path: "/i1.jpg", width: 120, height: 50), MediaItem(id: "i2", name: "I2", kind: .image, path: "/i2.png", width: 60, height: 60)]
        let inner = comp("n", &d, inner: [], all: all, size: d.pick([size, (size.0 / 2, size.1), (size.1, size.1)]), few: few)
        let main = comp("main", &d, inner: ["n"], all: all, size: size, few: few)
        p.comps = [main, inner]
        p.main = "main"
        // (With chance of its own: the projects that went wrong once stay as they were in everything else.)
        var other = d
        for c in p.comps.indices { for k in p.comps[c].clips.indices where [.video, .comp].contains(p.comps[c].clips[k].kind) { p.comps[c].clips[k].slowMotion = other.pick(SlowMotion.allCases) } }
        return p
    }

    /// Changes something somewhere, as people and agents do.
    static func edit(_ p: inout Project, _ d: inout Dice, all: Bool, n: Int) {
        let c = d.chance(0.75) ? 0 : 1
        guard !p.comps[c].clips.isEmpty else { return }
        let i = d.upTo(p.comps[c].clips.count)
        var comp = p.comps[c], k = comp.clips[i]
        switch d.upTo(20) {
        case 0, 1, 2: let s = d.pick(k.specs.filter { !["volume", "pan", "fadeIn", "fadeOut", "timeRemap", "text", "position", "anchor"].contains($0.id) }); k.props[s.id] = prop(s, &d, frames: 20)
        case 3: k.props.removeAll()
        case 4: if !k.effects.isEmpty { let e = d.upTo(k.effects.count); k.effects[e].enabled.toggle() }
        case 5: if !k.effects.isEmpty { k.effects.remove(at: d.upTo(k.effects.count)) }
        case 6: k.effects.append(effect("x\(n)", &d, all: all, frames: 20))
        case 7, 8: if !k.effects.isEmpty { let e = d.upTo(k.effects.count); if let def = EffectRegistry.shared[k.effects[e].type] { let s = d.pick(def.allParams); k.effects[e].params[s.id] = prop(s, &d, frames: 20) } }
        case 9: if !k.masks.isEmpty { let m = d.upTo(k.masks.count); k.masks[m].enabled.toggle() }
        case 10: if !k.masks.isEmpty { let m = d.upTo(k.masks.count); k.masks[m].inverted.toggle(); k.masks[m].mode = d.pick(Mask.Mode.allCases) }
        case 11: if !k.masks.isEmpty { let m = d.upTo(k.masks.count), s = d.pick(ClipProps.mask); k.masks[m].props[s.id] = prop(s, &d, frames: 20) }
        case 12: k.blend = d.pick(BlendMode.allCases)
        case 13: k.start = max(0, k.start + Double(d.upTo(7) - 3) / 30)
        case 14: k.enabled.toggle()
        case 15: k.effects.reverse()
        case 16: comp.markers.append(Marker(id: "k\(n)", t: Double(d.upTo(20)) / 30, kind: .beat))
        case 17: let m = d.upTo(p.media.count); p.media[m].path = "/\(n)" + p.media[m].path.suffix(4)
        case 18: k.masks.append(Mask(id: "z\(n)", shape: .ellipse)); if !k.effects.isEmpty, d.chance(0.5) { k.effects[0].mask = "z\(n)" }
        default: comp.clips.swapAt(i, d.upTo(comp.clips.count)); p.comps[c] = comp; return
        }
        comp.clips[i] = k
        p.comps[c] = comp
    }

    // MARK: Comparing

    static func apart(_ a: Shot, _ b: Shot) -> Int { zip(a.data, b.data).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) } }

    struct Step { var p: Project, t: Double, scale: Double, draft: Bool }

    /// Draws all steps with one engine, and the last also with a new one. Returns how far they are apart.
    static func difference(_ steps: [Step], _ reel: Reel) throws -> Int {
        let used = RenderEngine(media: reel)
        for s in steps.dropLast() { _ = try used.render(s.p, at: s.t, scale: s.scale, draft: s.draft) }
        let s = steps.last!
        return apart(Shot(try used.render(s.p, at: s.t, scale: s.scale).texture), Shot(try RenderEngine(media: reel).render(s.p, at: s.t, scale: s.scale).texture))
    }

    /// The same project with one thing less, in every way there is.
    static func smaller(_ p: Project) -> [(inout Project) -> Void] {
        var out: [(inout Project) -> Void] = []
        for (c, comp) in p.comps.enumerated() {
            for k in comp.clips {
                func on(_ f: @escaping (inout Clip) -> Void) { out.append { q in if let i = q.comps[c].clips.firstIndex(where: { $0.id == k.id }) { f(&q.comps[c].clips[i]) } } }
                out.append { q in q.comps[c].clips.removeAll { $0.id == k.id } }
                for e in k.effects { on { $0.effects.removeAll { $0.id == e.id } }; for x in e.params.keys { on { q in if let i = q.effects.firstIndex(where: { $0.id == e.id }) { q.effects[i].params[x] = nil } } } }
                for m in k.masks { on { $0.masks.removeAll { $0.id == m.id } } }
                for x in k.props.keys { on { $0.props[x] = nil } }
                on { $0.transitionIn = nil }; on { $0.transitionOut = nil }; on { $0.matte = nil }; on { $0.parent = nil }; on { $0.blend = .normal }; on { $0.motionBlur = false }; on { $0.start = 0 }; on { $0.fit = .fit }
            }
            out.append { $0.comps[c].markers = [] }
        }
        return out
    }

    /// Leaves out whatever can be left out while it still goes wrong, to see what matters.
    static func shrink(_ steps: [Step], _ wrong: ([Step]) -> Bool) -> [Step] {
        var s = steps, i = 0
        while i < s.count - 1 { var q = s; q.remove(at: i); if wrong(q) { s = q } else { i += 1 } }
        var again = true
        while again {
            again = false
            for f in smaller(s.last!.p) + s.dropLast().flatMap({ smaller($0.p) }) {
                var q = s
                for i in q.indices { f(&q[i].p) }
                if q.map(\.p) != s.map(\.p), wrong(q) { s = q; again = true }
            }
        }
        return s
    }

    static func words(_ s: [Step]) -> String {
        s.map { x in
            let clips = x.p.comps.map { c in "\(c.id) \(c.fps): " + c.clips.map { (try? String(decoding: JSONEncoder().encode($0), as: UTF8.self)) ?? "?" }.joined(separator: "\n    ") }.joined(separator: "\n  ")
            return "t \(x.t) scale \(x.scale) draft \(x.draft)\n  \(clips)"
        }.joined(separator: "\n")
    }

    // MARK: Tests

    @Test func anEngineInUseDrawsLikeANewOne() throws {
        let reel = Reel(), rounds = RandomPictureTests.more
        // Of the first five hundred projects, those that an earlier engine drew wrong, with things it had kept.
        for seed in rounds > 0 ? Array(0..<rounds * 8) : [25, 44, 166, 233, 265, 416] {
            // Every other one is a small project where one thing after the other is changed while the playhead mostly stays: what is
            // kept is used most then.
            let few = seed % 2 == 0
            var d = Dice(seed), p = RandomPictureTests.project(&d, all: rounds > 0, few: few), steps: [Step] = []
            let used = RenderEngine(media: reel)
            for n in 0..<10 {
                if d.chance(few ? 0.9 : 0.6) { RandomPictureTests.edit(&p, &d, all: rounds > 0, n: n) }
                let before = steps.last?.t ?? 0
                let t = few && n > 0 && d.chance(0.7) ? before : d.chance(0.5) ? before + d.pick([0, 1, 1, 1, 2, -1]) / 30 : d.chance(0.7) ? Double(d.upTo(22)) / 30 : d.number(0, 0.7)
                steps.append(Step(p: p, t: max(0, t), scale: d.pick([1, 1, 1, 0.5]), draft: d.chance(0.3)))
                let s = steps[n], a = try used.render(s.p, at: s.t, scale: s.scale, draft: s.draft)
                guard !s.draft else { continue }
                let b = try RenderEngine(media: reel).render(s.p, at: s.t, scale: s.scale)
                let far = RandomPictureTests.apart(Shot(a.texture), Shot(b.texture))
                guard far > 3 else { continue }
                let least = rounds > 0 ? RandomPictureTests.shrink(steps) { ((try? RandomPictureTests.difference($0, reel)) ?? 0) > 3 } : steps
                Issue.record("seed \(seed), step \(n): \(far) apart\n\(RandomPictureTests.words(least))")
                break
            }
        }
    }

    /// The graphics processor can run out of memory at any point of a frame. That one is given up with words, and as soon as there is some again
    /// everything is as it was.
    @Test func withoutMemoryAFrameIsGivenUp() throws {
        let reel = Reel(), rounds = RandomPictureTests.more
        var failed = 0
        for seed in 0..<max(12, rounds * 8) {
            var d = Dice(seed + 9000)
            let p = RandomPictureTests.project(&d, all: rounds > 0), t = Double(d.upTo(20)) / 30, engine = RenderEngine(media: reel)
            // Counts the pictures it asks for. Some of them can't be had.
            var asked = 0, gone = 0..<0
            engine.pool.isFull = { w, h in asked += 1; return w * h > 1 && gone.contains(asked) }
            let right = Shot(try engine.render(p, at: t).texture), all = asked
            for _ in 0..<6 {
                engine.forget()
                let n = 1 + d.upTo(all)
                asked = 0; gone = n..<(d.chance(0.3) ? .max : n + 2)
                do { #expect(try RandomPictureTests.apart(Shot(engine.render(p, at: t).texture), right) <= 3, "\(seed): wrong without \(gone) of \(all)") } catch {
                    failed += 1
                    #expect("\(error)".contains("not enough memory"), "\(seed): \(error)")
                }
                gone = 0..<0
                #expect(try RandomPictureTests.apart(Shot(engine.render(p, at: t).texture), right) <= 3, "\(seed): wrong after \(n) of \(all)")
            }
        }
        #expect(failed > 20)
    }

    /// Writes the same number everywhere.
    static func fill(_ t: MTLTexture, _ x: Float) {
        func bytes<T>(_ v: T, _ n: Int) -> [UInt8] { withUnsafeBytes(of: v) { b in (0..<n).flatMap { _ in Array(b) } } }
        let part = UInt8(max(0, min(1, x)) * 255), fine = UInt16(max(0, min(1, x)) * 65535), one: [UInt8]
        switch t.pixelFormat {
        case .rgba16Float: one = bytes(Float16(x), 4)
        case .rg16Float: one = bytes(Float16(x), 2)
        case .r16Float: one = bytes(Float16(x), 1)
        case .rgba32Float: one = bytes(x, 4)
        case .rg32Float: one = bytes(x, 2)
        case .r32Float: one = bytes(x, 1)
        case .r8Unorm: one = bytes(part, 1)
        case .rg8Unorm: one = bytes(part, 2)
        case .rgba8Unorm, .bgra8Unorm, .rgba8Unorm_srgb, .bgra8Unorm_srgb: one = bytes(part, 4)
        case .r16Unorm: one = bytes(fine, 1)
        case .rg16Unorm: one = bytes(fine, 2)
        case .rgba16Unorm: one = bytes(fine, 4)
        default: Issue.record("Nobody has said how to fill a picture of the format \(t.pixelFormat.rawValue)."); return
        }
        for level in 0..<t.mipmapLevelCount {
            let w = max(1, t.width >> level), h = max(1, t.height >> level), size = w * h * one.count
            let all = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
            defer { all.deallocate() }
            memset_pattern16(all, (0..<16).map { one[$0 % one.count] }, size)
            t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: level, withBytes: all, bytesPerRow: w * one.count)
        }
    }

    /// Pictures are used again with what was in them before. Whatever is read has to be drawn first, or else a frame is wrong once in a while and
    /// nobody can say why. And nobody may give one back that is still needed.
    @Test(arguments: 0..<4) func nothingShowsWhatNobodyDrew(_ part: Int) throws {
        ChimeraFX.install()
        let reel = Reel(), rounds = RandomPictureTests.more, sizes = [(96, 54), (64, 36), (41, 73)]
        let clean = RenderEngine(media: reel), dirty = RenderEngine(media: reel), used = RenderEngine(media: reel)
        var wrong: [String] = [], filled = 0
        clean.pool.dirt = { RandomPictureTests.fill($0, 0) }
        func look(_ what: String, _ p: Project, _ t: Double) throws {
            let name = "\(what), \(p.mainComp.width)×\(p.mainComp.height)"
            let right = Shot(try clean.render(p, at: t).texture)
            for x: Float in [6, -3] {
                dirty.pool.dirt = { RandomPictureTests.fill($0, x); filled += 1 }
                let far = RandomPictureTests.apart(Shot(try dirty.render(p, at: t).texture), right)
                if far > 0 { wrong.append("\(name), full of \(x): \(far)") }
            }
            let far = RandomPictureTests.apart(Shot(try used.render(p, at: t).texture), right)
            if far > 0 { wrong.append("\(name), used again: \(far)") }
        }
        var d = Dice(400 + part)
        func project(_ size: (Int, Int), _ change: (inout Comp) -> Void) -> Project {
            var p = RandomPictureTests.project(&d, all: true, size: size)
            p.comps[0].clips = []; p.comps[0].markers = []
            change(&p.comps[0])
            return p
        }
        /// One that fills the frame, or one with holes that leaves room around it.
        func clip(_ id: ID, _ hole: Bool) -> Clip {
            var k = Clip(id: id, kind: hole ? .image : .video, duration: 2)
            k.media = hole ? "i2" : "v1"
            if hole { k.props["scale"] = 70 } else { k.fit = .fill }
            return k
        }
        func mine<T>(_ all: [T]) -> [T] { all.enumerated().filter { $0.offset % 4 == part }.map(\.element) }
        for def in mine(RandomPictureTests.effects(true)) {
            for n in 0..<2 + rounds {
                var e = Effect(id: "e", type: def.id, params: (n == 0 ? def.showcase : [:]).mapValues { Prop($0) })
                for s in def.allParams where n > 0 && d.chance(0.6) { if let v = RandomPictureTests.value(s, &d) { e.params[s.id] = Prop(v) } }
                try look("\(def.id) \(e.params.mapValues(\.value.text))", project(sizes[(n + def.id.count) % 3]) { var k = clip("k", n % 2 == 0); k.effects = [e]; $0.clips = [k] }, 0.5)
            }
        }
        for l in mine(LookStore.shared.all.filter { $0.origin == .builtIn }) {
            for (n, size) in sizes.enumerated() {
                let e = Effect(id: "e", type: ChimeraFX.effect, params: ["look": Prop(.text(l.json)), "strength": Prop(.number(n == 1 ? 60 : 100))])
                let p = project(size) { var k = clip("k", n == 1); k.effects = [e, Effect(id: "g", type: "filmGrain")]; $0.clips = [k] }
                try look(l.name, p, 0.5)
                var plain = p
                plain.comps[0].clips[0].effects.removeFirst()
                #expect(try RandomPictureTests.apart(Shot(clean.render(p, at: 0.5).texture), Shot(clean.render(plain, at: 0.5).texture)) > 3, "\(l.name) isn't drawn")
            }
        }
        for def in mine(EffectRegistry.shared.all.filter { $0.kind == .transition }) {
            for n in 0..<2 {
                try look(def.id, project(sizes[n]) {
                    var a = clip("a", n == 1), b = clip("b", false)
                    a.duration = 1; b.start = 1; b.sourceIn = 1
                    b.transitionIn = Transition(type: def.id, duration: 0.8, align: .center)
                    $0.clips = [a, b]
                }, n == 0 ? 0.9 : 1.2)
            }
        }
        for seed in 0..<10 + rounds * 10 {
            var d = Dice(70_000 + part * 10_000 + seed)
            let p = RandomPictureTests.project(&d, all: true, size: d.pick(sizes)), t = Double(d.upTo(20)) / 30
            try look("project \(part * 10_000 + seed)", p, t)
        }
        #expect(wrong.isEmpty, "\(wrong.joined(separator: "\n"))")
        // What is filled stays so until it is drawn on.
        var a = [Float16](repeating: 0, count: 7 * 5 * 4)
        dirty.pool.take(7, 5).mtl.getBytes(&a, bytesPerRow: 7 * 8, from: MTLRegionMake2D(0, 0, 7, 5), mipmapLevel: 0)
        #expect(a.allSatisfy { $0 == -3 } && filled > 1000, "\(filled)")
    }

    /// Looks for a random project that a change should not matter for, but does.
    private func compare(_ name: String, seeds: Int = 8, within: Int = 3, all: Bool? = nil, _ prepare: (inout Project, inout Dice) -> Void = { _, _ in }, _ pair: (Project, Double, Reel) throws -> (Shot, Shot)) throws {
        let reel = Reel(), rounds = RandomPictureTests.more
        for seed in 0..<max(seeds, rounds * 8) {
            var d = Dice(seed + 5000), p = RandomPictureTests.project(&d, all: all ?? (rounds > 0))
            prepare(&p, &d)
            for _ in 0..<3 {
                let t = Double(d.upTo(22)) / 30
                func far(_ p: Project) -> Int { (try? pair(p, t, reel)).map { RandomPictureTests.apart($0.0, $0.1) } ?? 0 }
                let n = far(p)
                guard n > within else { continue }
                let least = rounds > 0 ? RandomPictureTests.shrink([Step(p: p, t: t, scale: 1, draft: false)]) { far($0[0].p) > within } : [Step(p: p, t: t, scale: 1, draft: false)]
                Issue.record("\(name), seed \(seed): \(n) apart, \(far(least[0].p)) in what is left\n\(RandomPictureTests.words(least))")
                break
            }
        }
    }
    private func draw(_ p: Project, _ t: Double, _ reel: Reel) throws -> Shot { Shot(try RenderEngine(media: reel).render(p, at: t).texture) }

    /// The numbers a frame is made of, before they are rounded for the screen: red, green, blue and alpha, times how much there is.
    private func numbers(_ p: Project, _ t: Double, _ engine: RenderEngine) throws -> [Float16] {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: p.mainComp.width, height: p.mainComp.height, mipmapped: false)
        d.storageMode = .shared
        let out = try #require(engine.gpu.device.makeTexture(descriptor: d))
        try engine.draw(p) { ctx in
            let c = try ctx.compose(p.mainComp, at: t, scale: 1), b = try #require(ctx.commands.makeBlitCommandEncoder())
            b.copy(from: c.tex.mtl, to: out)
            b.endEncoding()
        }
        var a = [Float16](repeating: 0, count: d.width * d.height * 4)
        out.getBytes(&a, bytesPerRow: d.width * 8, from: MTLRegionMake2D(0, 0, d.width, d.height), mipmapLevel: 0)
        return a
    }

    @Test func numbersStaySane() throws {
        let engine = RenderEngine(media: Reel()), rounds = RandomPictureTests.more
        var d = Dice(77)
        for def in RandomPictureTests.effects(rounds > 0) {
            for n in 0..<max(3, rounds) {
                // One with holes that leaves room around it, one that fills the frame.
                var p = RandomPictureTests.project(&d, all: true), k = Clip(id: "k", kind: n % 2 == 0 ? .image : .video, duration: 2), e = Effect(id: "e", type: def.id)
                k.media = n % 2 == 0 ? "i2" : "v1"
                if n % 2 == 0 { k.props["scale"] = 70 }
                for s in def.allParams where n > 0 && d.chance(0.6) {
                    // Also what sliders don't reach.
                    let far = ParamSpec(id: s.id, name: s.name, kind: s.kind, def: s.def, range: s.range, slider: d.chance(0.5) ? nil : s.slider, unit: s.unit, options: s.options, integer: s.integer)
                    if let v = RandomPictureTests.value(far, &d) { e.params[s.id] = Prop(v) }
                }
                k.effects = [e]
                p.comps[0].clips = [k]
                let a = try numbers(p, 0.5, engine), alpha = stride(from: 3, to: a.count, by: 4).map { a[$0] }
                #expect(a.allSatisfy { $0.isFinite && $0 > -0.5 && $0 < 16 } && alpha.allSatisfy { $0 > -0.01 && $0 < 1.1 }, "\(def.id) \(e.params.mapValues(\.value.text)): \(a.min()!)…\(a.max()!), alpha up to \(alpha.max()!)")
            }
        }
    }

    /// A preview at half the resolution has to look like the export: the same things in the same places, only less sharp.
    @Test func halfTheSizeLooksTheSame() throws {
        /// Average colors, 32 across and 18 down. Halved step by step, so that every pixel counts.
        func tiles(_ full: CGImage) throws -> [Double] {
            var i = full
            for (w, h) in [(960, 540), (480, 270), (240, 135), (32, 18)] where i.width > w {
                let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
                c.interpolationQuality = .high
                c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
                i = try #require(c.makeImage())
            }
            let d = try #require(i.dataProvider?.data as Data?)
            return (0..<32 * 18 * 4).filter { $0 % 4 != 3 }.map { Double(d[$0]) }
        }
        let engine = RenderEngine(), rounds = RandomPictureTests.more
        var d = Dice(3)
        for def in RandomPictureTests.effects(rounds > 0) {
            for n in 0..<max(2, rounds) {
                var p = Project(id: "h", name: "H", width: 1920, height: 1080, fps: 30), a = Clip(id: "a", kind: .shape, duration: 4), b = Clip(id: "b", kind: .text, lane: 1, duration: 4), x = Clip(id: "x", kind: .adjustment, lane: 2, duration: 4)
                a.props = ["shapeSize": Prop(.point(Vec2(1500, 700))), "fill": "#E08040", "rotation": 12]
                b.props = ["text": "Hey you", "size": 400, "color": "#F0F0FF"]
                var e = Effect(id: "e", type: def.id, params: (n == 0 ? def.showcase : [:]).mapValues { Prop($0) })
                for s in def.allParams where n > 0 && d.chance(0.6) { if let v = RandomPictureTests.value(s, &d) { e.params[s.id] = Prop(v) } }
                x.effects = [e]
                p.edit("main") { $0.clips = [a, b, x]; $0.background = RGBA(0.1, 0.2, 0.35) }
                let far = try zip(tiles(engine.image(p, at: 1.5).image), tiles(engine.image(p, at: 1.5, scale: 0.5).image)).map { abs($0 - $1) }
                #expect(far.reduce(0, +) / Double(far.count) < 4, "\(def.id) \(e.params.mapValues(\.value.text)): \(far.max()!) at most")
            }
        }
    }

    @Test func nestedOnceMoreItIsTheSame() throws {
        try compare("nested", { p, _ in p.comps[0].fps = 30; p.comps[0].fixedDuration = 2 }) { p, t, reel in
            var q = p, outer = Comp(id: "outer", name: "O", width: 96, height: 54, fps: 30), k = Clip(id: "k", kind: .comp, duration: 2)
            k.comp = "main"
            outer.clips = [k]; outer.background = p.comps[0].background
            q.comps.append(outer)
            q.main = "outer"
            return (try draw(p, t, reel), try draw(q, t, reel))
        }
    }

    /// Where an effect was cut (it runs on from there) and where its random numbers come from show at once, in still pictures too.
    @Test func effectsThatWereCutAreDrawnAnew() throws {
        let reel = Reel()
        var d = Dice(5)
        let some = RandomPictureTests.more > 0 ? RandomPictureTests.effects(true) : ["tapedPhoto", "tileMosaic", "filmGrain", "trails"].compactMap { EffectRegistry.shared[$0] }
        for def in some {
            var p = RandomPictureTests.project(&d, all: true), k = Clip(id: "k", kind: .image, duration: 2)
            k.media = "i2"; k.effects = [Effect(id: "e", type: def.id)]
            p.comps[0].clips = [k]
            for n in 0..<2 {
                var q = p
                if n == 0 { q.comps[0].clips[0].effects[0].ahead = 0.7 } else { q.comps[0].clips[0].effects[0].seed = "other" }
                let far = try RandomPictureTests.difference([p, q].map { Step(p: $0, t: 0.5, scale: 1, draft: false) }, reel)
                #expect(far <= 2, "\(def.id), \(n == 0 ? "ahead" : "seed")")
            }
        }
    }

    @Test func whatIsOffIsNotThere() throws {
        try compare("off", { p, d in
            for c in p.comps.indices { p.comps[c].fixedDuration = p.comps[c].duration; for i in p.comps[c].clips.indices {
                for e in p.comps[c].clips[i].effects.indices where d.chance(0.5) { p.comps[c].clips[i].effects[e].enabled = false }
                for m in p.comps[c].clips[i].masks.indices where d.chance(0.5) { p.comps[c].clips[i].masks[m].enabled = false }
                if d.chance(0.3) { p.comps[c].clips[i].enabled = false }
            } }
        }) { p, t, reel in
            var q = p
            for c in q.comps.indices {
                let hold = Set(q.comps[c].clips.flatMap { [$0.parent, $0.matte?.clip].compactMap { $0 } })
                // Others may hang on a clip that is off, or use it to cut themselves out. Its own matte would show, and so would the cut of
                // a mask that an effect has.
                q.comps[c].clips.removeAll { !$0.enabled && $0.matte == nil && !hold.contains($0.id) }
                for i in q.comps[c].clips.indices {
                    q.comps[c].clips[i].effects.removeAll { !$0.enabled && $0.mask == nil }
                    let used = Set(q.comps[c].clips[i].effects.compactMap(\.mask))
                    q.comps[c].clips[i].masks.removeAll { !$0.enabled && !used.contains($0.id) }
                }
            }
            return (try draw(p, t, reel), try draw(q, t, reel))
        }
    }

    @Test func everythingLaterIsTheSame() throws {
        // By 64 frames: then the noise that keeps gradients smooth is the same again. (Not from 0 on: there is no time before that.)
        func later(_ p: Project, _ by: Double) -> Project {
            var q = p
            for i in q.comps[0].clips.indices { q.comps[0].clips[i].start += by }
            for i in q.comps[0].markers.indices { q.comps[0].markers[i].t += by }
            return q
        }
        try compare("later", { p, _ in p.comps[0].fps = 30 }) { p, t, reel in
            let a = 128.0 / 30, b = 192.0 / 30
            return (try draw(later(p, a), t + a, reel), try draw(later(p, b), t + b, reel))
        }
    }

    @Test func theOrderInTheListIsNothing() throws {
        try compare("order", { p, _ in for c in p.comps.indices { for i in p.comps[c].clips.indices { p.comps[c].clips[i].lane = i } } }) { p, t, reel in
            var q = p
            for c in q.comps.indices { q.comps[c].clips.reverse() }
            return (try draw(p, t, reel), try draw(q, t, reel))
        }
    }
}
