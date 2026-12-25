import Accelerate
import CCFX
import CoreGraphics
@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Metal
import MetalPerformanceShaders
import simd
import Testing

/// Pictures as numbers: red, green, blue, alpha, premultiplied and gamma-encoded, straight from and to the GPU.
private struct Pixels {
    let w: Int, h: Int
    var data: [Float]

    init(_ w: Int, _ h: Int, _ f: (Double, Double, Int, Int) -> SIMD4<Double>) {
        self.w = w; self.h = h
        data = []
        data.reserveCapacity(w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let c = f((Double(x) + 0.5) / Double(w), (Double(y) + 0.5) / Double(h), x, y)
                for i in 0..<4 { data.append(Float(c[i])) }
            }
        }
    }

    init(_ t: Tex) {
        w = t.width; h = t.height
        var half = [Float16](repeating: 0, count: w * h * 4)
        half.withUnsafeMutableBytes { t.mtl.getBytes($0.baseAddress!, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0) }
        data = [Float](repeating: 0, count: w * h * 4)
        Pixels.convert(&half, 2, &data, 4, w * 4, h, vImageConvert_Planar16FtoPlanarF)
    }

    func texture(_ ctx: FrameContext) -> Tex {
        let t = ctx.pool.take(w, h)
        var from = data, half = [Float16](repeating: 0, count: data.count)
        Pixels.convert(&from, 4, &half, 2, w * 4, h, vImageConvert_PlanarFtoPlanar16F)
        half.withUnsafeBytes { t.mtl.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 8) }
        return t
    }

    private static func convert(_ a: UnsafeMutableRawPointer, _ sizeA: Int, _ b: UnsafeMutableRawPointer, _ sizeB: Int, _ w: Int, _ h: Int, _ f: (UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>, vImage_Flags) -> vImage_Error) {
        var from = vImage_Buffer(data: a, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * sizeA), to = vImage_Buffer(data: b, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * sizeB)
        _ = f(&from, &to, vImage_Flags(kvImageNoFlags))
    }

    private static func converter(_ from: CGColorSpace, _ to: CGColorSpace) -> vImageConverter {
        func format(_ s: CGColorSpace) -> vImage_CGImageFormat {
            let info = CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            return vImage_CGImageFormat(bitsPerComponent: 32, bitsPerPixel: 128, colorSpace: s, bitmapInfo: CGBitmapInfo(rawValue: info))!
        }
        return try! vImageConverter.make(sourceFormat: format(from), destinationFormat: format(to))
    }
    nonisolated(unsafe) private static let opening = converter(RenderEngine.colorSpace, CGColorSpace(name: CGColorSpace.extendedSRGB)!)
    nonisolated(unsafe) private static let closing = converter(CGColorSpace(name: CGColorSpace.extendedSRGB)!, RenderEngine.colorSpace)
    private func converted(_ c: vImageConverter) -> Pixels {
        var from = data, out = self
        from.withUnsafeMutableBytes { a in out.data.withUnsafeMutableBytes { b in
            let source = vImage_Buffer(data: a.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 16)
            var to = vImage_Buffer(data: b.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 16)
            #expect(throws: Never.self) { try c.convert(source: source, destination: &to) }
        } }
        return out
    }
    /// The same picture in the values ChimeraFX works with, as macOS converts it, and back in those of the engine.
    var srgb: Pixels { converted(Pixels.opening) }
    var video: Pixels { converted(Pixels.closing) }

    func at(_ x: Int, _ y: Int) -> SIMD4<Float> { let i = (y * w + x) * 4; return SIMD4(data[i], data[i + 1], data[i + 2], data[i + 3]) }
    var alpha: [Float] { stride(from: 3, to: data.count, by: 4).map { data[$0] } }
    var peak: Float { vDSP.maximum(data) }

    /// The largest and the average difference in display values. The average is no number when either picture has something that isn't one.
    func off(_ o: Pixels) -> (max: Float, mean: Float) {
        let d = vDSP.subtract(data, o.data)
        return (vDSP.maximumMagnitude(d), vDSP.meanMagnitude(d))
    }

    /// What looks react to: dark to bright, strong and soft colors, skin, small lights, fine texture and, if asked for, see-through parts.
    static func scene(_ w: Int, _ h: Int, alpha: Bool = false, lights: Double = 1) -> Pixels {
        Pixels(w, h) { u, v, x, y in
            var c = SIMD3<Double>(u, 0.55 * u + 0.2 * v, 1 - 0.8 * u) * (0.25 + 0.75 * v)
            if v > 0.75 { c = SIMD3(repeating: u) }
            if u > 0.1, u < 0.3, v > 0.2, v < 0.5 { c = SIMD3(0.85, 0.64, 0.52) * (0.8 + 2 * u * v) }
            if u > 0.62, u < 0.8, v > 0.15, v < 0.4 { c = SIMD3(0.97, 0.97, 0.95) }
            let texture = 0.04 * sin(Double(x) * 1.9) * sin(Double(y) * 2.3) + 0.03 * sin(Double(x * 7 + y * 13))
            c += SIMD3(repeating: texture * (u > 0.4 ? 1 : 0.2))
            for (lx, ly, r) in [(0.42, 0.3, 0.012), (0.9, 0.6, 0.02), (0.05, 0.08, 0.008), (0.55, 0.62, 0.004)] {
                let dx = (u - lx) * Double(w) / Double(h), dy = v - ly
                if dx * dx + dy * dy < r * r { c = SIMD3(1, 0.95, 0.85) * lights }
            }
            c = simd_max(c, .zero)
            let far = ((u - 0.5) * (u - 0.5) + (v - 0.5) * (v - 0.5)).squareRoot()
            let a = alpha ? (1.6 - 2.4 * far).clamped(0, 1) : 1
            return SIMD4(c * a, a)
        }
    }
    static let opaque = scene(480, 270, lights: 2), seeThrough = scene(480, 270, alpha: true, lights: 2)
}

/// ChimeraFX's own renderer, which runs on the CPU: what our shaders are held against. It gets the picture as the Studio does.
private enum Reference {
    nonisolated(unsafe) static let engine: OpaquePointer? = {
        let bridge = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../CCFX/bridge.js").standardized
        return ccfx_engine_load(Places.resources.appendingPathComponent("chimerafx/chimerafx-engine.js").path, bridge.path, nil, 0)
    }()

    static func draw(_ look: String, on p: Pixels, strength: Double = 1, scale: Double = 1, size: Int = LookPlan.small) throws -> Pixels {
        var why = [CChar](repeating: 0, count: 1024), out = p.srgb
        let w = Int32(p.w), h = Int32(p.h), full = (Int32((Double(p.w) / scale).rounded()), Int32((Double(p.h) / scale).rounded()))
        guard let plan = ccfx_plan_make(engine, look, w, h, full.0, full.1, false, Int32(size), &why, 1024) else { throw CommandError(String(cString: why)) }
        defer { ccfx_plan_free(plan) }
        let ok = out.data.withUnsafeMutableBytes { ccfx_render(plan, $0.baseAddress, $0.baseAddress, w, h, p.w * 16, 32, true, false, strength, &why, 1024) }
        guard ok else { throw CommandError(String(cString: why)) }
        return out.video
    }
}

private func start() {
    _ = home
    EffectLibrary.install()
    EffectRegistry.shared.register(LookEffects.all)
    ChimeraFX.install()
}

/// The tables of looks are kept on the disk: not among those of the person who runs this.
private let home: Void = {
    guard getenv("CHIMERAEDIT_HOME") == nil else { return }
    setenv("CHIMERAEDIT_HOME", ours.path, 1)
    // (By its own name. Whatever home may be then, it isn't for a test to take away.)
    atexit { try? FileManager.default.removeItem(at: ours) }
}()
private let ours = FileManager.default.temporaryDirectory.appendingPathComponent("chimeraedit-look-tests-\(getpid())")

/// A look from lists of tools: (type, settings). One list for each pass.
private func layered(_ passes: [(tools: [(String, JSON)], more: [String: JSON])], top: [(String, JSON)] = [], strength: Double = 1) -> String {
    func list(_ l: [(String, JSON)], _ p: String) -> JSON { .array(l.enumerated().map { ["id": .string("\(p)\($0.offset)"), "type": .string($0.element.0), "params": $0.element.1] }) }
    let made = passes.enumerated().map { i, p in JSON.object(p.more.merging(["id": .string("p\(i)"), "tools": list(p.tools, "a\(i)")]) { $1 }) }
    return (["format": "chimerafx.look", "version": 2, "name": "Test", "strength": .number(strength), "passes": .array(made), "top": ["tools": list(top, "b")]] as JSON).string()
}
private func look(_ tools: [(String, JSON)], top: [(String, JSON)] = [], strength: Double = 1) -> String { layered([(tools, [:])], top: top, strength: strength) }

/// A folder that is gone after the test.
private func temporary<R>(_ body: (URL) async throws -> R) async throws -> R {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("looks-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: u) }
    return try await body(u)
}

// MARK: - Drawing

@Suite(.serialized) struct LookTests {
    let engine: RenderEngine
    /// Only the looks that come with the app, whatever this Mac's user has made.
    let looks = LookStore(folder: URL(fileURLWithPath: "/nowhere"), hosts: URL(fileURLWithPath: "/nowhere")).all
    init() { start(); engine = RenderEngine() }

    private func draw(_ look: String, on p: Pixels, amount: Double = 1, frame: Int = 0, scale: Double = 1, margin: Int = 0, size: Int = LookPlan.small) throws -> Pixels {
        let plan = try LookPlan.of(look, size: size)
        return try engine.draw(Project(id: "x", name: "x", width: 64, height: 64, fps: 30)) { ctx in
            var pic = Picture(tex: p.texture(ctx), width: p.w - 2 * margin, height: p.h - 2 * margin, scale: scale)
            pic.margin = margin
            let painter = LookPainter(ctx, pic, frame: frame), out = painter.paint(plan, amount: amount, mask: nil)
            #expect(painter.missing.isEmpty)
            ctx.flush(wait: true)
            return Pixels(out.tex)
        }
    }

    @Test func colorsMatchChimeraFX() throws {
        let look = look([("exposure", ["stops": 0.4]), ("contrast", ["amount": 0.3]), ("tealOrange", ["amount": 0.6]), ("fade", ["lift": 0.1]), ("filmPrint", [:])])
        for p in [Pixels.opaque, .seeThrough] {
            let d = try draw(look, on: p).off(Reference.draw(look, on: p))
            #expect(d.max < 0.0015 && d.mean < 0.0002, "\(d)")
        }
    }

    /// Every tool that isn't only color, with the settings that take different paths through its shaders.
    static let spatial: [(String, JSON)] = [
        ("vignette", ["amount": -1.5]), ("vignette", ["amount": 1.2, "color": "#ff8030", "roundness": 1, "center": ["x": 0.3, "y": 0.6]]), ("vignette", ["amount": -2, "color": "#203060"]),
        ("spotExposure", ["stops": 1]), ("spotExposure", ["stops": -1.5, "outside": true, "roundness": 0.3]),
        ("gradient", ["mode": "tint", "amount": 0.8, "angle": 30]), ("gradient", ["mode": "nd", "stops": -2]), ("gradient", ["mode": "screen", "color": "#3060ff", "amount": 0.6, "angle": -90, "position": 0.3]),
        ("lightLeak", [:]), ("lightLeak", ["angle": 100, "position": 0.5, "size": 1.2, "intensity": 1.5]),
        ("letterbox", [:]), ("letterbox", ["aspect": "custom", "custom": 1.33, "color": "#304050", "opacity": 0.6, "offset": 0.1]),
        ("chromaticAberration", ["amount": 1]), ("chromaticAberration", ["amount": 1, "red": 1, "green": 0.4, "blue": -1, "falloff": 0.5]),
        ("lensDistortion", ["amount": 0.8]), ("lensDistortion", ["amount": -0.9]), ("lensDistortion", ["amount": 0.5, "autoScale": false, "zoom": 0.8]), ("lensDistortion", ["amount": 0, "zoom": 1.4]),
        ("halation", [:]), ("halation", ["size": 0.06, "threshold": 0.6, "intensity": 2]),
        ("glow", [:]), ("glow", ["size": 0.2, "intensity": 1.5, "threshold": 0.5]), ("glow", ["size": 0.006, "knee": 0]),
        ("diffusion", ["strength": 0.8]), ("diffusion", ["mode": "black", "strength": 1, "size": 0.1]), ("diffusion", ["mode": "soft", "strength": 0.6, "size": 0.01, "tint": "#ffd0a0"]), ("diffusion", ["strength": 1, "highlights": 0]),
        ("starFilter", [:]), ("starFilter", ["points": "6", "length": 0.4, "intensity": 1.5]), ("starFilter", ["points": "8", "angle": 0]),
        ("shutterStreak", ["intensity": 1.5]), ("shutterStreak", ["intensity": 1, "angle": 35, "length": 0.8]),
        ("grain", ["amount": 1]), ("grain", ["amount": 0.8, "size": 6, "color": 0, "response": "flat"]), ("grain", ["amount": 0.6, "size": 3, "color": 1, "response": "shadows"]), ("grain", ["amount": 0.6, "size": 0.5, "response": "highlights"]),
        ("edgeSoftness", ["amount": 0.03]), ("edgeSoftness", ["amount": 0.01, "size": 0.2, "roundness": 1]),
        ("swingTilt", ["blur": 0.03, "angle": 20]), ("swingTilt", ["blur": 0.004, "focus": 0, "center": ["x": 0.5, "y": 0.7]]),
        ("clarity", ["amount": 0.8]), ("clarity", ["amount": -0.8, "radius": 0.05]), ("clarity", ["amount": 0.5, "radius": 0.004, "midtones": 0]),
        ("skinSmooth", ["amount": 1]), ("skinSmooth", ["amount": 0.7, "detail": 0.012, "range": 1.6]),
        ("sharpen", ["amount": 1]), ("sharpen", ["amount": 2, "radius": 3, "threshold": 0]),
    ]

    @Test(arguments: ["whole", "see-through", "half size"]) func toolsMatchChimeraFX(_ kind: String) throws {
        let small = Pixels.scene(192, 108, alpha: kind == "see-through", lights: 2), scale = kind == "half size" ? 0.5 : 1
        for (type, params) in Self.spatial {
            // The original does these in JavaScript, which takes a second on a larger picture.
            let p = kind == "whole" && !["starFilter", "shutterStreak", "lensDistortion", "chromaticAberration"].contains(type) ? Pixels.opaque : small
            let look = look([(type, params)]), right = try Reference.draw(look, on: p, scale: scale)
            let d = try draw(look, on: p, scale: scale).off(right), change = right.off(p)
            // Half floats, and one percent of what the tool does. Light can add up to several times white.
            #expect(d.max < 0.013 * max(1, right.peak) && d.mean < 0.00015 + 0.01 * change.mean, "\(type) \(params.string()): \(d), peak \(right.peak), change \(change)")
            // On a small picture the finest grain evens out.
            #expect(change.max > (kind == "whole" ? 0.015 : 0.005), "\(type) \(params.string()) should show")
        }
    }

    @Test func everyToolCanBeDrawn() throws {
        let tools = try ChimeraFX.tools().array ?? [], spatial = Set(tools.filter { $0["kind"]?.text != "color" }.compactMap { $0["type"]?.text })
        #expect(tools.count >= 40)
        #expect(spatial == Set(LookTools.all.keys) && spatial == Set(Self.spatial.map(\.0)))
    }

    /// Passes on top of each other, the Top tools and the strength of a look, which is mixed in before those.
    @Test func layersMatchChimeraFX() throws {
        let warm: [(String, JSON)] = [("exposure", ["stops": 0.5]), ("warmCool", ["temperature": 40])], soft: [(String, JSON)] = [("diffusion", ["strength": 0.7]), ("saturation", ["saturation": 0.4])]
        for (i, blend) in LookPlan.blends.enumerated() {
            let one = layered([(warm, [:]), (soft, ["blend": .string(blend), "opacity": 0.7, "source": i % 2 == 0 ? "previous" : "original"])], strength: i % 3 == 0 ? 0.6 : 1)
            for p in [Pixels.opaque, .seeThrough] {
                let d = try draw(one, on: p).off(Reference.draw(one, on: p))
                #expect(d.max < 0.008 && d.mean < 0.0002, "\(blend): \(d)")
            }
        }
        let three = layered([(warm, ["opacity": 0.5]), ([("grain", ["amount": 0.5])], ["enabled": false]), (soft, ["blend": "screen", "opacity": 0.3])], top: [("vignette", ["amount": -1]), ("letterbox", [:])], strength: 0.5)
        let topped = look(warm, top: [("contrast", ["amount": 0.4]), ("grain", ["amount": 0.5])], strength: 0.4)
        for l in [three, topped] {
            let d = try draw(l, on: .opaque).off(Reference.draw(l, on: .opaque))
            #expect(d.max < 0.004 && d.mean < 0.0002, "\(d)")
        }
    }

    @Test func builtInLooksMatchChimeraFX() throws {
        // Small tables on both sides: the original bakes them on one thread. How exact ours are is tested elsewhere.
        let p = Pixels.scene(240, 135), size = 16
        for l in looks {
            let d = try draw(l.json, on: p, size: size).off(Reference.draw(l.json, on: p, size: size))
            #expect(d.max < 0.012 && d.mean < 0.0003, "\(l.name): \(d)")
        }
    }

    @Test func strengthMixesWithTheOriginal() throws {
        let l = look([("exposure", ["stops": -1]), ("glow", [:]), ("fade", ["lift": 0.2])]), p = Pixels.seeThrough
        let all = try draw(l, on: p), half = try draw(l, on: p, amount: 0.5)
        #expect(try draw(l, on: p, amount: 0).off(p).max < 0.0005)
        // Halfway in the values ChimeraFX shows, as with its own Strength.
        let a = all.srgb, b = p.srgb, middle = Pixels(p.w, p.h) { _, _, x, y in SIMD4<Double>((a.at(x, y) + b.at(x, y)) / 2) }.video
        #expect(half.off(middle).max < 0.0015)
        #expect(try half.off(Reference.draw(l, on: p, strength: 0.5)).max < 0.004)
    }

    @Test func alphaStays() throws {
        let p = Pixels.seeThrough
        for l in looks {
            let out = try draw(l.json, on: p)
            #expect(vDSP.maximumMagnitude(vDSP.subtract(out.alpha, p.alpha)) < 0.0005, "\(l.name)")
            // Where nothing is, nothing appears: light on empty pixels would show as soon as something is laid under them.
            #expect(simd_reduce_max(simd_abs(out.at(0, 0))) == 0, "\(l.name)")
        }
    }

    /// Effects before this one can have given the picture room around it. The look must not see that as part of the picture.
    @Test func roomAroundThePictureIsNotGraded() throws {
        let l = look([("contrast", ["amount": 0.4]), ("vignette", ["amount": -2]), ("lightLeak", [:])]), m = 40, p = Pixels.opaque
        let wide = Pixels(p.w + 2 * m, p.h + 2 * m) { _, _, x, y in x >= m && y >= m && x < p.w + m && y < p.h + m ? SIMD4<Double>(p.at(x - m, y - m)) : .zero }
        let out = try draw(l, on: wide, margin: m), alone = try draw(l, on: p)
        let inside = Pixels(p.w, p.h) { _, _, x, y in SIMD4<Double>(out.at(x + m, y + m)) }
        #expect(inside.off(alone).max < 0.002)
        #expect(out.at(3, 3) == .zero && out.at(m + 100, 5) == .zero)
    }

    @Test func grainMovesAndIsTheSameEveryTime() throws {
        let l = look([("grain", ["amount": 0.6])]), p = Pixels.opaque
        let a = try draw(l, on: p, frame: 7), b = try draw(l, on: p, frame: 8)
        #expect(try draw(l, on: p, frame: 7).data == a.data)
        // Different grain, and not the same grain moved a little: as unlike as two pictures of it can be.
        let grainA = vDSP.subtract(a.data, p.data), grainB = vDSP.subtract(b.data, p.data)
        let alike = vDSP.dot(grainA, grainB) / (vDSP.sumOfSquares(grainA) * vDSP.sumOfSquares(grainB)).squareRoot()
        #expect(abs(alike) < 0.03, "\(alike)")
        #expect(vDSP.rootMeanSquare(grainA) > 0.008)
    }

    /// The milliseconds the graphics chip needs just now for work that is always the same, about as much as a look is.
    private func knownWork(_ ctx: FrameContext, _ pic: Tex) -> Double {
        let out = ctx.pool.take(pic.width, pic.height)
        for _ in 0..<40 { MPSImageGaussianBlur(device: engine.gpu.device, sigma: 12).encode(commandBuffer: ctx.commands, sourceTexture: pic.mtl, destinationTexture: out.mtl) }
        let c = ctx.flush(wait: true)
        return (c.gpuEndTime - c.gpuStartTime) * 1000
    }

    @Test func builtInLooksPlayInRealTime() throws {
        // (“usual” is what the known work takes on the Mac these limits are from, when nothing else is going on.)
        for (width, height, most, usual) in [(1920, 1080, 12.0, 4.1), (3840, 2160, 30.0, 19.0)] {
            try engine.draw(Project(id: "x", name: "x", width: width, height: height, fps: 30)) { ctx in
                let pic = try SampleScene.picture(ctx, width: width, height: height, at: 1)
                ctx.flush(wait: true)
                for l in looks {
                    let plan = try LookPlan.of(l.json, size: LookPlan.small)
                    var best = Double.infinity
                    // Other tests draw at the same time: what counts is how fast it can be. And somebody else at work on the chip, like a local model,
                    // makes everything slower, the known work too.
                    for i in 0..<20 where i < 3 || best > most {
                        _ = LookPainter(ctx, pic, frame: i).paint(plan, amount: 1, mask: nil)
                        let c = ctx.flush(wait: true), ms = (c.gpuEndTime - c.gpuStartTime) * 1000
                        best = min(best, ms < most ? ms : ms / max(1, knownWork(ctx, pic.tex) / usual))
                    }
                    #expect(best < most, "\(l.name) at \(width)×\(height): \(best) ms")
                }
            }
        }
    }

    // MARK: On clips

    private func shot(_ p: Project, _ t: Double = 0) throws -> (shot: Shot, problems: [ID: String]) {
        let o = try engine.render(p, at: t)
        return (Shot(o.texture), o.problems)
    }
    private func project(_ clips: [Clip]) -> Project {
        var p = Project(id: "t", name: "T", width: 200, height: 100, fps: 30)
        p.edit("main") { $0.clips = clips }
        return p
    }
    private func effect(_ look: String, _ params: [String: Prop] = [:], mask: ID? = nil) -> Effect { Effect(id: "fx", type: ChimeraFX.effect, params: params.merging(["look": Prop(.text(look))]) { $1 }, mask: mask) }
    private func solid(_ effects: [Effect]) -> Clip {
        var c = Clip(id: "a", kind: .solid, duration: 4)
        c.props["color"] = "#408080"
        c.effects = effects
        return c
    }

    @Test func effectOnAClip() throws {
        // One stop up doubles the light. In video values, which are light to the power of 1 / 1.961, that is 1.424 times as much.
        let brighter = look([("exposure", ["stops": 1])]), on = [91, 182, 182, 255], off = [64, 128, 128, 255], half = [77, 155, 155, 255]
        #expect(try shot(project([solid([effect(brighter)])])).shot.near(100, 50, on, 2))
        #expect(try shot(project([solid([effect(brighter, ["strength": 0])])])).shot.near(100, 50, off, 1))
        #expect(try shot(project([solid([effect(brighter, ["strength": 50])])])).shot.near(100, 50, half, 2))
        #expect(try shot(project([solid([effect(brighter, ["mix": 50])])])).shot.near(100, 50, half, 2))
        #expect(try shot(project([solid([effect("")])])).shot.near(100, 50, off, 1))
        // Strength can be keyframed.
        let moving = project([solid([effect(brighter, ["strength": Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 100)])])])])
        #expect(try shot(moving, 0).shot.near(100, 50, off, 1) && shot(moving, 2).shot.near(100, 50, on, 2))
        // Only inside a mask.
        var masked = solid([effect(brighter, mask: "m")])
        masked.masks = [Mask(id: "m", shape: .rectangle, props: ["center": Prop(.point(Vec2(25, 50))), "size": Prop(.point(Vec2(50, 100)))])]
        let m = try shot(project([masked])).shot
        #expect(m.near(20, 50, on, 2) && m.near(180, 50, off, 1))
    }

    @Test func effectByNameAndOnAdjustmentClips() throws {
        let named = try shot(project([solid([effect("Honey Hour")])]))
        #expect(named.problems.isEmpty && !named.shot.near(100, 50, [64, 128, 128, 255], 8))
        let wrong = try shot(project([solid([effect("No Such Look At All")])]))
        #expect(wrong.shot.near(100, 50, [64, 128, 128, 255], 1) && wrong.problems["fx"]?.contains("Honey Hour") == true, "\(wrong.problems)")
        var adjust = Clip(id: "x", kind: .adjustment, lane: 1, duration: 4)
        adjust.effects = [effect(look([("exposure", ["stops": 1])]))]
        #expect(try shot(project([solid([]), adjust])).shot.near(100, 50, [91, 182, 182, 255], 2))
    }

    @Test func looksFromManyThreads() throws {
        let failed = NSLock(), looks = looks
        nonisolated(unsafe) var errors: [String] = []
        DispatchQueue.concurrentPerform(iterations: 24) { i in
            do {
                let l = looks[i % 6]
                if i % 4 == 0 { _ = try ChimeraFX.thumbnail(l, width: 64) } else { _ = try LookPlan.of(l.json, size: LookPlan.small) }
            } catch { failed.lock(); errors.append("\(error)"); failed.unlock() }
        }
        #expect(errors.isEmpty, "\(errors)")
    }

    /// A LUT gets the values in the video and gives such values back, as in every editor, whatever ChimeraFX works with inside.
    @Test func lutsWorkOnVideoValues() async throws {
        let given = SIMD3<Double>(0.125, 0.25, 0.5), pixel = Pixels(1, 1) { _, _, _, _ in SIMD4(given, 1) }
        try await temporary { (root: URL) async throws in
            /// How far a LUT is from what it should make of the pixel. Its colors come from `f`, at `n` points from 0 to 1 along each side.
            func off(_ head: String, _ n: Int, _ right: SIMD3<Double>, _ f: (SIMD3<Double>) -> SIMD3<Double> = { $0 }) throws -> Float {
                let end = Double(n - 1), flat = !head.contains("3D"), file = root.appendingPathComponent("a.cube")
                let rows = (0..<(flat ? n : n * n * n)).map { i in
                    let v = f(flat ? SIMD3(repeating: Double(i) / end) : SIMD3(Double(i % n), Double(i / n % n), Double(i / n / n)) / end)
                    return "\(v.x) \(v.y) \(v.z)"
                }
                try ([head] + rows).joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
                return try draw(ChimeraFX.importCube(file), on: pixel).off(Pixels(1, 1) { _, _, _, _ in SIMD4(right, 1) }).max
            }
            for n in [2, 9, 16, 17, 33] { #expect(try off("LUT_3D_SIZE \(n)", n, given) < 0.003, "\(n)") }
            #expect(try off("LUT_3D_SIZE 2", 2, 1 - given) { 1 - $0 } < 0.003)
            #expect(try off("LUT_3D_SIZE 17", 17, SIMD3(0.0625, 0.5, 0.125)) { SIMD3($0.y * $0.y, $0.z, $0.x) } < 0.003)
            #expect(try off("LUT_1D_SIZE 256", 256, given * given) { $0 * $0 } < 0.003)
            #expect(try off("LUT_3D_SIZE 17\nDOMAIN_MAX 2 2 2", 17, given / 2) < 0.003)
            // With a table for each channel in front: square roots there, squares behind.
            let roots = (0..<1024).map { let r = (Double($0) / 1023).squareRoot(); return "\(r) \(r) \(r)" }.joined(separator: "\n"), both = "LUT_1D_SIZE 1024\nLUT_3D_SIZE 17\n\(roots)"
            #expect(try off(both, 17, given.squareRoot()) < 0.003)
            #expect(try off(both, 17, given) { $0 * $0 } < 0.003)
            // What ChimeraFX writes itself is for sRGB values.
            let s = pixel.srgb.at(0, 0), turned = Pixels(1, 1) { _, _, _, _ in SIMD4(1 - SIMD3(Double(s.x), Double(s.y), Double(s.z)), 1) }.video.at(0, 0)
            #expect(try off("# Created with ChimeraFX 0.2.12\nLUT_3D_SIZE 2", 2, SIMD3(Double(turned.x), Double(turned.y), Double(turned.z))) { 1 - $0 } < 0.003)
        }
    }

    /// White is the most common color of all, and the tables have a bend there: one of their points has to be exactly on it.
    @Test func whiteIsExact() throws {
        let white = Pixels(1, 1) { _, _, _, _ in SIMD4(1, 1, 1, 1) }
        for tool in [("fade", ["lift": 0.2]), ("splitTone", ["highlightHue": 40, "highlightAmount": 0.6]), ("filmPrint", ["print": "warm"]), ("bleachBypass", ["amount": 0.6])] as [(String, JSON)] {
            let l = look([tool])
            // Of six points a side, one is on white too: what ChimeraFX itself makes of it.
            let light = try LookScript.bake(l, tables: 1, size: 6)[4 * 36 + 4 * 6 + 4]
            let exact = Pixels(1, 1) { _, _, _, _ in SIMD4(gamma(Double(light.x)), gamma(Double(light.y)), gamma(Double(light.z)), 1) }.video
            for size in [LookPlan.small, LookPlan.full] {
                let drawn = try draw(l, on: white, size: size)
                #expect(drawn.off(exact).max < 0.001, "\(tool.0) \(size): \(drawn.at(0, 0))")
            }
        }
    }
    private func gamma(_ x: Double) -> Double { x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055 }

    /// A preview starts with small tables and goes on with the full ones as soon as they are there.
    @Test func previewsGetBetter() throws {
        let l = look([("exposure", ["stops": 0.123]), ("contrast", ["amount": 0.234])]), first = try LookPlan.quick(l)
        #expect(try first === LookPlan.of(l, size: LookPlan.small))
        LookPlan.background.sync {}
        let then = try LookPlan.quick(l)
        #expect(try then !== first && then === LookPlan.of(l))
        #expect(throws: CommandError.self) { try LookPlan.quick("{}") }
        // A long list of small pictures doesn't push it out.
        for i in 1...LookPlan.most + 5 { _ = try LookPlan.of(look([("exposure", ["stops": .number(Double(i) / 50)])]), size: 2) }
        #expect(try LookPlan.of(l) === then)
    }

    /// The full tables of a look are on the disk the next time, exactly as they were; a file that isn't whole is as good as none.
    @Test func tablesAreKept() throws {
        let l = look([("exposure", ["stops": 0.321]), ("vignette", ["amount": 0.4]), ("contrast", ["amount": 0.1])]), made = try LookPlan.of(l), file = try #require(LookPlan.file(l))
        func all(_ p: LookPlan) -> [Data] {
            p.tables.map { t in
                var d = Data(count: t.width * t.height * t.depth * 8)
                d.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: t.width * 8, bytesPerImage: t.width * t.height * 8, from: MTLRegionMake3D(0, 0, 0, t.width, t.height, t.depth), mipmapLevel: 0, slice: 0) }
                return d
            }
        }
        let read = try #require(LookPlan.read(l))
        #expect(all(read) == all(made) && read.name == made.name && read.strength == made.strength && read.size == LookPlan.full && "\(read.steps.count) \(read.layers.count)" == "\(made.steps.count) \(made.layers.count)")
        // Steps of a slider aren't kept.
        let step = look([("exposure", ["stops": 0.322])])
        _ = try LookPlan.quick(step)
        LookPlan.background.sync {}
        #expect(LookPlan.read(step) == nil)
        try Data(contentsOf: file).prefix(100_000).write(to: file)
        #expect(LookPlan.read(l) == nil)
    }

    /// A still frame that somebody waits for comes with small tables, and says so until the full ones are there: then it is exactly what an export gets.
    @Test func stillFramesDontWaitForALook() throws {
        let engine = RenderEngine(), p = project([solid([effect(look([("exposure", ["stops": 0.4321]), ("contrast", ["amount": 0.21])]))])])
        let told = DispatchSemaphore(value: 0), watch = NotificationCenter.default.addObserver(forName: ChimeraFX.ready, object: nil, queue: nil) { _ in told.signal() }
        defer { NotificationCenter.default.removeObserver(watch) }
        #expect(try engine.render(p, at: 1, hurry: true).unfinished)
        #expect(told.wait(timeout: .now() + 60) == .success)
        let now = try engine.render(p, at: 1, hurry: true), exact = try engine.render(p, at: 1)
        #expect(!now.unfinished && !exact.unfinished)
        func bytes(_ t: MTLTexture) -> [UInt8] { var b = [UInt8](repeating: 0, count: t.width * t.height * 4); t.getBytes(&b, bytesPerRow: t.width * 4, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0); return b }
        #expect(bytes(now.texture) == bytes(exact.texture))
    }

    /// The looks whose full tables are ready.
    private func ready(_ looks: [String]) throws -> [Int] {
        LookPlan.background.suspend(); defer { LookPlan.background.resume() }
        return try looks.indices.filter { try LookPlan.quick(looks[$0]) !== LookPlan.of(looks[$0], size: LookPlan.small) }
    }

    @Test func slidersDontPileUpWork() throws {
        // Every step of a slider makes another look. Only the last few are baked in full, however fast it moves.
        let looks = (0..<20).map { look([("exposure", ["stops": .number(Double($0) / 1000 + 0.5)])]) }
        LookPlan.background.suspend()
        for l in looks { _ = try LookPlan.quick(l) }
        LookPlan.background.resume()
        LookPlan.background.sync {}
        #expect(try ready(looks) == [15, 16, 17, 18, 19])
    }

    @Test func looksOfAProjectAreMadeReady() throws {
        let looks = (0..<4).map { look([("exposure", ["stops": .number(Double($0) / 1000 + 0.7)])]) }
        ChimeraFX.background.suspend()
        ChimeraFX.prepare(project([solid([effect(looks[0])])]))
        // It changed right away: only what is in it now counts.
        ChimeraFX.prepare(project([solid([effect(looks[1]), effect(" "), effect("No Such Look")]), solid([effect(looks[2])])]))
        ChimeraFX.background.resume()
        ChimeraFX.background.sync {}
        #expect(try ready(looks) == [1, 2])
    }
}

// MARK: - Choosing, keeping and making

@Suite struct LookStoreTests {
    init() { start() }

    private func store(_ root: URL) -> LookStore {
        let s = LookStore(folder: root.appendingPathComponent("Looks"), hosts: root.appendingPathComponent("ChimeraFX"))
        s.discard = { try FileManager.default.removeItem(at: $0) }
        s.rest = 0
        return s
    }
    private func write(_ text: String, _ path: String, in root: URL) throws {
        let u = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }
    private let dark = look([("exposure", ["stops": -1])]), bright = look([("exposure", ["stops": 1])])

    @Test func builtInLooks() async throws {
        try await temporary { root in
            let s = store(root), looks = s.all
            #expect((24...30).contains(looks.count))
            #expect(Set(looks.map(\.id)).count == looks.count && Set(looks.map(\.name)).count == looks.count)
            #expect(s.categories.map(\.name) == ["Clean", "Warm", "Cool", "Film", "Night", "Vintage", "Black & White", "Bold", "Dreamy", "2000s"])
            for l in looks {
                let c = try ChimeraFX.check(l.json)
                #expect(c.warnings.isEmpty && c.about != "no change" && c.name == l.name && l.origin == .builtIn, "\(l.name): \(c)")
            }
            let effect = try #require(EffectRegistry.shared.find(ChimeraFX.effect))
            #expect(Lab.problems(effect).isEmpty, "\(Lab.problems(effect))")
            #expect(effect.presets.count >= 6)
            for p in effect.presets { #expect(looks.contains { $0.name == p.values["look"]?.text }, "\(p.name)") }
        }
    }

    @Test func findIsLenient() async throws {
        try await temporary { root in
            let s = store(root)
            for q in ["Honey Hour", "honey-hour", " HONEYHOUR ", "hony hour", "honey"] { #expect(s.find(q)?.name == "Honey Hour", "\(q)") }
            #expect(s.find("black and white")?.category == "Black & White" && s.find("film")?.category == "Film")
            for q in ["", "  ", "?", "zzzzzz"] { #expect(s.find(q) == nil, "\(q)") }
            #expect { try s.get("zzzzzz") } throws: { "\($0)".contains("zzzzzz") && "\($0)".contains("Honey Hour") }
            // The user's own look goes before a built-in one of the same name.
            let mine = try s.save(dark, name: "Honey Hour")
            #expect(s.find("honey hour")?.id == mine.id && mine.id != "honey-hour" && s.find("honey-hour")?.origin == .builtIn)
        }
    }

    @Test func saveReplaceDelete() async throws {
        try await temporary { root in
            let s = store(root), builtIn = s.all.count
            let a = try s.save(dark, name: " Evening Walk ")
            #expect(a.name == "Evening Walk" && a.origin == .mine && a.category == LookStore.own && ChimeraFX.describe(a).contains("-1"), "\(ChimeraFX.describe(a))")
            let b = try s.save(bright, name: "Evening Walk")
            #expect(b.id == a.id && s.all.count == builtIn + 1 && s.find(a.id)?.json == b.json && b.json != a.json)
            let others = try ["Evening Walk!", "夜", "☾", "../../x"].map { try s.save(dark, name: $0) }
            #expect(Set(others.map(\.id) + [a.id]).count == 5 && s.all.count == builtIn + 5 && others.map(\.name) == ["Evening Walk!", "夜", "☾", "../../x"])
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["ChimeraFX"])
            // Another copy of the app, or the next start, finds them.
            #expect(Set(store(root).all.map(\.name)) == Set(s.all.map(\.name)))
            try s.delete(a.id)
            #expect(!s.all.contains { $0.id == a.id } && s.all.count == builtIn + 4)
            #expect { try s.delete("silver") } throws: { "\($0)".contains("can't be deleted") }
            #expect { try s.delete("nothing") } throws: { "\($0)".contains("nothing") }
            #expect { try s.save("{\"passes\": 3}", name: "x") } throws: { "\($0)".contains("not a ChimeraFX look") }
        }
    }

    /// What the app saves is in the list the Studio shows, and what the Studio saved is changed there.
    @Test func myLooksAreOneList() async throws {
        try await temporary { root in
            let s = store(root), path = "ChimeraFX/chimeraEDIT/gfxr.userLooks.json"
            func list() throws -> [JSON] { try JSON.parse(String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)).array ?? [] }
            func entry(_ id: String, _ name: String) -> String { "{\"userLookId\": \"\(id)\", \"createdAt\": 5, \"name\": \"\(name)\", \(dark.dropFirst().replacingOccurrences(of: "\"name\":\"Test\",", with: ""))" }
            try write("[\(entry("u1", "Harbor")), \(entry("u2", "Meadow"))]", path, in: root)
            let harbor = try #require(s.find("Harbor")), again = try s.save(bright, name: "harbor")
            #expect(again.id == harbor.id && again.json != harbor.json)
            #expect(try list().map { $0["name"]?.text } == ["harbor", "Meadow"] && list()[0]["userLookId"]?.text == "u1" && list()[0]["createdAt"]?.int == 5)
            // One made from a built-in look is not what that one was any more.
            let honey = try #require(s.find("honey-hour")), mine = try s.save(honey.json, name: "Beach")
            #expect(!honey.about.isEmpty && mine.about.isEmpty && mine.category == LookStore.own)
            #expect(try list().map { $0["name"]?.text } == ["Beach", "harbor", "Meadow"] && Set(list().compactMap { $0["userLookId"]?.text }).count == 3)

            #expect(try s.rename(mine.id, to: "Beach Evening").id == mine.id && s.find("beach evening")?.id == mine.id && list().count == 3)
            #expect { try s.rename(mine.id, to: "meadow") } throws: { "\($0)".contains("Meadow") }
            // A LUT has no name in it: with one, it is a look in the list.
            try write("LUT_3D_SIZE 2\n" + (0..<8).map { "\(1 - $0 & 1) \(1 - $0 >> 1 & 1) \(1 - $0 >> 2)" }.joined(separator: "\n"), "Looks/Negative.cube", in: root)
            #expect(try s.rename(#require(s.find("Negative")).id, to: "Inside Out").name == "Inside Out" && !s.all.contains { $0.name == "Negative" } && list().count == 4)

            // A deleted one can be brought back from the Trash.
            var thrown: [String] = []
            s.discard = { thrown.append($0.lastPathComponent + " " + (try ChimeraFX.check(String(contentsOf: $0, encoding: .utf8))).name); try FileManager.default.removeItem(at: $0) }
            try s.delete(mine.id)
            #expect(try thrown == ["Beach Evening.cfxlook Beach Evening"] && list().count == 3)
            // A list that can't be read is not written over.
            try write("[{\"userLookId\": ", path, in: root)
            #expect { try s.save(dark, name: "New") } throws: { "\($0)".contains("My Looks") }
            #expect(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) == "[{\"userLookId\": ")
        }
    }

    /// A pack that is being added while another look is saved or deleted: all of it happens.
    @Test func changesAtTheSameTime() async throws {
        try await temporary { root in
            let s = store(root), old = try (0..<8).map { try s.save(dark, name: "Old \($0)") }
            DispatchQueue.concurrentPerform(iterations: 24) { i in
                if i % 3 == 0 { try? s.delete(old[i / 3].id) } else { _ = try? s.save(i % 2 == 0 ? dark : bright, name: "New \(i)") }
            }
            #expect(Set(s.all.filter { $0.origin == .mine }.map(\.name)) == Set((0..<24).filter { $0 % 3 > 0 }.map { "New \($0)" }))
        }
    }

    @Test func droppedFiles() async throws {
        try await temporary { root in
            let s = store(root), builtIn = s.all.count
            #expect(s.problems.isEmpty)
            try write(dark, "Looks/One.json", in: root)
            try write(bright, "Looks/From a Friend/Two.cfxlook", in: root)
            try write("{\"format\": \"chimerafx.lookpack\", \"looks\": [\(dark), \(bright)]}", "Looks/Pack.cfxlooks", in: root)
            try write("LUT_3D_SIZE 2\n" + (0..<8).map { "\(1 - $0 & 1) \(1 - $0 >> 1 & 1) \(1 - $0 >> 2)" }.joined(separator: "\n"), "Looks/Negative.cube", in: root)
            try write("hello", "Looks/broken.json", in: root)
            try write("hello", "Looks/notes.txt", in: root)
            let mine = s.all.filter { $0.origin == .mine }
            #expect(mine.count == 5 && s.all.count == builtIn + 5 && Set(mine.map(\.id)).count == 5, "\(mine.map(\.id))")
            #expect(s.find("Negative")?.json.contains("\"lut\"") == true)
            #expect(s.problems.count == 1 && s.problems[0].contains("broken.json"), "\(s.problems)")
            #expect { try s.delete(mine.first { $0.id.contains("pack") }?.id ?? "") } throws: { "\($0)".contains("Pack.cfxlooks") }
            // Changed, added and removed files are noticed.
            try write(look([("exposure", ["stops": 2])], strength: 0.5), "Looks/One.json", in: root)
            try FileManager.default.removeItem(at: root.appendingPathComponent("Looks/broken.json"))
            #expect(s.all.contains { ChimeraFX.describe($0).contains("50%") } && s.problems.isEmpty)
            // Copied in from somewhere else.
            try write(dark, "Elsewhere.cfxlook", in: root)
            #expect(try s.add(root.appendingPathComponent("Elsewhere.cfxlook")).map(\.name) == ["Test 2"] && s.all.count == builtIn + 6)
            #expect(try s.add(root.appendingPathComponent("Elsewhere.cfxlook")).map(\.name) == ["Test 2"] && s.all.count == builtIn + 6)
            #expect { try s.add(root.appendingPathComponent("gone.json")) } throws: { "\($0)".contains("gone.json") }
        }
    }

    /// Looks made in the Studio, here and in other programs.
    @Test func looksOfOtherPrograms() async throws {
        func entry(_ id: String, _ name: String) -> String { "{\"userLookId\": \"\(id)\", \"name\": \"\(name)\", \(dark.dropFirst().replacingOccurrences(of: "\"name\":\"Test\",", with: ""))" }
        try await temporary { root in
            let s = store(root), builtIn = s.all.count
            try write("[\(entry("u1", "Harbor")), \(entry("u2", "Meadow"))]", "ChimeraFX/chimeraEDIT/gfxr.userLooks.json", in: root)
            try write("{\"look\": \(dark)}", "ChimeraFX/chimeraEDIT/gfxr.session.json", in: root)
            try write("[\(entry("u1", "Render"))]", "ChimeraFX/Blender/gfxr.userLooks.json", in: root)
            try write("{\"look\": \(bright)}", "ChimeraFX/Craft/gfxr.session.json", in: root)
            try write("not a look, and none of our business", "ChimeraFX/Craft/other.token", in: root)
            let mine = s.all.filter { $0.origin == .mine }
            #expect(mine.map(\.name) == ["Harbor", "Meadow", "Render", "Test"], "\(mine.map(\.name))")
            #expect(mine.map(\.category) == [LookStore.own, LookStore.own, "ChimeraFX · Blender", "ChimeraFX · Craft"] && s.problems.isEmpty)
            #expect { try s.delete(mine[2].id) } throws: { "\($0)".contains("Blender") }
            try s.delete(mine[0].id)
            #expect(s.all.count == builtIn + 3 && s.find("Harbor") == nil && s.find("Meadow")?.id == mine[1].id)
        }
    }

    @Test func brokenCubeFiles() async throws {
        try await temporary { root in
            for bad in ["LUT_3D_SIZE 3\n0 0 0\n", "hello", ""] {
                try write(bad, "b.cube", in: root)
                #expect { try ChimeraFX.importCube(root.appendingPathComponent("b.cube")) } throws: { "\($0)".contains("b.cube") }
            }
        }
    }

    /// Nonsense and masses of it, from a stranger: drawn, or refused in words, and never for ever.
    @Test(.timeLimit(.minutes(2))) func hostileLooks() throws {
        func tools(_ n: Int, _ t: String) -> String { #"{"format":"chimerafx.look","version":2,"name":"x","passes":[{"name":"p","tools":["# + Array(repeating: t, count: n).joined(separator: ",") + "]}]}" }
        let points = (0..<200_000).map { "[\(Double($0) / 200_000),\($0 % 2)]" }.joined(separator: ",")
        let looks = [tools(20_000, #"{"type":"exposure","params":{"stops":0.001}}"#), tools(1, #"{"type":"curves","params":{"master":[\#(points)],"rgb":[\#(points)]}}"#),
                     tools(1, #"{"type":"exposure","params":{"stops":1e999}}"#), tools(1, #"{"type":"exposure","params":{"stops":"NaN","__proto__":{"a":1}}}"#),
                     tools(1, #"{"type":"lut","params":{"lut":{"size":100000,"data":"AAAA"},"strength":1}}"#), tools(1, #"{"type":"lut","params":{"lut":{"size":-3,"data":"\#(String(repeating: "A", count: 3_000_000))"}}}"#),
                     String(repeating: "[", count: 100_000), String(repeating: #"{"passes":["#, count: 5_000), "null", "[]", "{}", tools(0, "")]
        #expect { try ChimeraFX.check(looks[0]) } throws: { "\($0)".contains("500 is the most") }
        let engine = RenderEngine()
        for (i, l) in looks.enumerated() {
            let from = Date()
            _ = try? ChimeraFX.check(l)
            var k = Clip(id: "s", kind: .solid, duration: 2)
            k.effects = [Effect(id: "e", type: ChimeraFX.effect, params: ["look": Prop(.text(l))])]
            var p = Project(id: "p", name: "P", width: 64, height: 36, fps: 30)
            p.edit(p.main) { $0.clips = [k] }
            _ = try engine.render(p, at: 1)
            #expect(Date().timeIntervalSince(from) < 60, "look \(i)")
        }
    }

    /// Each tool is quick, and five hundred of the slowest take eight minutes of the processor for one table. They are stopped by what they take all together.
    @Test(.timeLimit(.minutes(1))) func manySlowTools() throws {
        func look(_ n: Int) -> String { #"{"format":"chimerafx.look","version":2,"name":"x","passes":[{"name":"p","tools":["# + Array(repeating: #"{"type":"tealOrange","params":{"strength":50}}"#, count: n).joined(separator: ",") + "]}]}" }
        #expect { try LookScript.bake(look(500), tables: 1, size: 17, most: 100) } throws: { "\($0)".contains("takes too long") }
        #expect(try LookScript.bake(look(3), tables: 1, size: 17, most: 100).count == 17 * 17 * 17)
    }

    /// What a project names as a LUT can be a device or a pipe: that would be read until the memory is full.
    @Test(.timeLimit(.minutes(1))) func filesWithoutAnEnd() async throws {
        try await temporary { root in
            let pipe = root.appendingPathComponent("p.cube")
            #expect(mkfifo(pipe.path, 0o600) == 0)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("z.cube"), withDestinationURL: URL(fileURLWithPath: "/dev/zero"))
            for u in [pipe, root.appendingPathComponent("z.cube"), URL(fileURLWithPath: "/dev/zero"), root] {
                #expect { try CubeFile(contentsOf: u) } throws: { "\($0)".contains("no file") }
                #expect { try ChimeraFX.importCube(u) } throws: { "\($0)".contains("no file") }
                #expect { try Captions(contentsOf: u) } throws: { "\($0)".contains("no file") }
                #expect((Places.file(MediaItem(id: "m", name: "x", kind: .video, path: u.path), project: "p") == nil) == (u != pipe))
            }
            try write("LUT_3D_SIZE 4000\n0 0 0\n", "b.cube", in: root)
            #expect { try CubeFile(contentsOf: root.appendingPathComponent("b.cube")) } throws: { "\($0)".contains("129 is the most") }
        }
    }

    @Test func looksFromWords() throws {
        let j = try ChimeraFX.build(from: ["name": "Evening", "exposure": -10, "temperature": 25, "contrast": "20%", "shadowColor": "teal", "shadowAmount": 30, "highlights": ["color": "#FFC080", "level": 15], "Grain": 20, "vignette": 30, "letterbox": "2.35:1"])
        let c = try ChimeraFX.check(j), types = try JSON.parse(j)["passes"]?.array?.first?["tools"]?.array?.compactMap { $0["type"]?.text } ?? []
        #expect(c.name == "Evening" && c.warnings.isEmpty)
        #expect(Set(types) == ["exposure", "warmCool", "contrast", "threeWay", "curves", "grain", "vignette", "letterbox"], "\(types)")

        for i in ChimeraFX.ingredients {
            guard let r = i.range, !i.key.hasSuffix("Amount"), i.key != "strength" else { continue }
            #expect(try ChimeraFX.describe(ChimeraFX.build(from: .object([i.key: 0]))) == "no change" || i.key == "grainSize", "\(i.key)")
            let end = try ChimeraFX.build(from: .object([i.key: .number(r.upperBound)])), more = try ChimeraFX.build(from: .object([i.key: .number(r.upperBound * 5)]))
            #expect(ChimeraFX.describe(end) != "no change" && end == more, "\(i.key)")
        }
        // Mistakes say what to write instead.
        for (wrong, says) in [(["exposre": 5], "exposure"), (["grain": "lots"], "number"), (["shadowColor": "blurple"], "#1D4A5A"), (["shadowAmount": 5], "shadowColor"), (["film": "Kodak"], "portrait400"), (["letterbox": "wide"], "16:9"), (["base": "no such"], "Honey Hour"), ("warm", "object")] as [(JSON, String)] {
            #expect { try ChimeraFX.build(from: wrong) } throws: { "\($0)".contains(says) }
        }
        let on = try ChimeraFX.build(from: ["base": "Silver", "grain": 0, "strength": 50])
        #expect(try JSON.parse(on)["strength"]?.double == 0.5 && !ChimeraFX.describe(on).contains("Grain") && ChimeraFX.check(on).category == "Black & White")
        for (given, about) in [(true, "Neutral"), (100, "Neutral"), ("40%", "40%"), ("red", "Red filter"), (false, "no change")] as [(JSON, String)] {
            #expect(try ChimeraFX.describe(ChimeraFX.build(from: ["blackAndWhite": given])).contains(about), "\(given.string())")
        }
        #expect(try !ChimeraFX.describe(ChimeraFX.build(from: ["base": "Silver", "blackAndWhite": false])).contains("Black & White"))
        // Shadows and highlights are one curve, which is found again. One that was drawn stays under it.
        let low = try ChimeraFX.build(from: ["shadows": -30, "highlights": 12.5]), base = try JSON.parse(low), drawn = try JSON.parse(look([("curves", ["curve": ["master": [[0, 0], [0.5, 0.6], [1, 1]]]])]))
        #expect(ChimeraFX.amount(of: "shadows", in: base) == -30 && ChimeraFX.amount(of: "highlights", in: base) == 12.5 && ChimeraFX.amount(of: "shadows", in: drawn) == 0)
        #expect(try ChimeraFX.build(from: ["base": base, "shadows": -30]) == low && ChimeraFX.describe(ChimeraFX.build(from: ["base": base, "shadows": 0, "highlights": 0])) == "no change")
        #expect(try ChimeraFX.describe(ChimeraFX.build(from: ["base": drawn, "shadows": 10])) == "Curves (RGB), Curves (RGB)")
        // What the line about a look says can be sent as it is.
        for (key, type, setting) in [("film", "filmStock", "stock"), ("print", "filmPrint", "print")] {
            let tool = try #require(ChimeraFX.tools().array?.first { $0["type"]?.text == type }), names = tool["settings"]?.array?.first { $0["key"]?.text == setting }?["names"]?.array?.compactMap(\.text) ?? []
            #expect(names.count > 5)
            for s in names.flatMap({ [$0, $0 + " 60%"] }) { #expect(try ChimeraFX.describe(ChimeraFX.build(from: .object([key: .string(s)]))).contains("(\(s))"), "\(s)") }
        }
    }

    @Test func descriptionsAndChecks() throws {
        #expect(ChimeraFX.describe(look([("exposure", ["stops": 0.3]), ("grain", ["amount": 0.25])])) == "Exposure (+0.30 stops), Film Grain (25%, 1.5 px)")
        #expect(ChimeraFX.describe(look([])) == "no change")
        #expect(ChimeraFX.describe("nonsense").contains("not a ChimeraFX look"))
        let c = try ChimeraFX.check(look([("exposure", ["stops": 1, "stopz": 2]), ("nothing", [:])]))
        #expect(c.warnings.count == 2, "\(c.warnings)")
        // Written the same way every time, so a look that did not change is not drawn anew.
        #expect(try ChimeraFX.validate(c.json) == c.json)
    }

    @Test func thumbnails() throws {
        let l = look([("blackWhite", [:])])
        let a = try ChimeraFX.thumbnail(l, width: 160)
        #expect(a.width == 160 && a.height == 90)
        let c = try #require(Drawing.canvas(300, 200))
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 150, height: 200))
        let b = try ChimeraFX.thumbnail(l, picture: #require(c.makeImage()), width: 60), p = try #require(b.dataProvider?.data as Data?)
        #expect(b.width == 60 && b.height == 40)
        let left = p[20 * b.bytesPerRow + 10 * 4..<20 * b.bytesPerRow + 10 * 4 + 4], right = p[20 * b.bytesPerRow + 50 * 4..<20 * b.bytesPerRow + 50 * 4 + 4]
        // Red became gray, and what was empty still is.
        #expect(left.max()! == 255 && Set(left).count == 2 && Set(right) == [0], "\(Array(left)) \(Array(right))")
    }
}

// MARK: - ChimeraFX Studio

@Suite struct StudioTests {
    init() { start() }

    private struct Answer {
        let status: Int, headers: [String: String], body: Data
        var json: JSON { (try? JSON.parse(String(decoding: body, as: UTF8.self))) ?? .null }
    }

    /// A request sent byte by byte, so what a browser would never send can be tried too.
    private func ask(_ s: StudioSession, _ what: String, token: String? = nil, host: String? = nil, body: String = "") throws -> Answer {
        let url = s.url, port = url.port ?? 0
        var headers = ["Host": host ?? "127.0.0.1:\(port)", "Content-Length": "\(body.utf8.count)"]
        headers["X-ChimeraFX-Session"] = token ?? self.token(s)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var yes: Int32 = 1, patience = timeval(tv_sec: 10, tv_usec: 0), to = sockaddr_in()
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        to.sin_family = sa_family_t(AF_INET); to.sin_port = in_port_t(port).bigEndian; to.sin_addr.s_addr = inet_addr("127.0.0.1")
        let open = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard open == 0 else { throw CommandError("Nobody answers on port \(port).") }
        let out = Data("\(what) HTTP/1.1\r\n\(headers.map { "\($0.key): \($0.value)\r\n" }.joined())\r\n\(body)".utf8)
        _ = out.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
        var got = Data(), part = [UInt8](repeating: 0, count: 1 << 16)
        while case let n = recv(fd, &part, part.count, 0), n > 0 { got.append(contentsOf: part[..<n]) }
        guard let end = got.range(of: Data("\r\n\r\n".utf8)) else { throw CommandError("No answer to \(what).") }
        let lines = String(decoding: got[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let named = lines.dropFirst().map { $0.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) } }.filter { $0.count == 2 }
        return Answer(status: Int(lines[0].split(separator: " ").dropFirst().first ?? "") ?? 0, headers: Dictionary(named.map { ($0[0].lowercased(), $0[1]) }) { $1 }, body: Data(got[end.upperBound...]))
    }
    private func token(_ s: StudioSession) -> String { URLComponents(url: s.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "session" }?.value ?? "" }

    /// What the session told us, on the main thread.
    @MainActor private final class Heard { var looks: [String] = [], closed = 0; nonisolated init() {} }

    private func picture(_ w: Int, _ h: Int) throws -> CGImage {
        let c = try #require(Drawing.canvas(w, h))
        c.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return try #require(c.makeImage())
    }
    private func session(_ root: URL, look: String? = nil, _ heard: Heard = Heard()) throws -> StudioSession {
        try StudioSession(picture: picture(3200, 1800), look: look, name: "Café “1”", storage: root.appendingPathComponent("Studio"), apply: { heard.looks.append($0) }, closed: { heard.closed += 1 })
    }

    @Test func strangersAreRefused() async throws {
        try await temporary { root in
            let s = try session(root), right = token(s), port = s.url.port ?? 0
            defer { s.stop() }
            #expect(right.count == 48 && s.url.host == "127.0.0.1" && s.url.query?.hasPrefix("host=craft&app=chimeraedit&session=") == true)
            for path in ["init", "ping", "image", "storage?key=a"] {
                for wrong in ["", "x", String(right.dropLast()), right + "0", String(right.reversed())] { #expect(try ask(s, "GET /api/\(path)", token: wrong).status == 403, "\(path) \(wrong)") }
                for host in ["evil.example", "evil.example:\(port)", "127.0.0.1", "127.0.0.1:1", ""] { #expect(try ask(s, "GET /api/\(path)", host: host).status == 403, "\(path) \(host)") }
            }
            #expect(try ask(s, "PUT /api/storage?key=a", token: "x", body: "{\"value\": 1}").status == 403)
            #expect(try ask(s, "POST /api/apply", token: "x", body: "{\"look\": {}}").status == 403)
            #expect(try ask(s, "GET /studio/index.html", host: "evil.example").status == 403)
            for path in ["/api/init", "/studio/index.html"] {
                let o = try ask(s, "OPTIONS \(path)")
                #expect(o.status == 403 && !o.headers.keys.contains { $0.hasPrefix("access-control") })
            }
            let ok = try ask(s, "GET /api/ping")
            #expect(ok.status == 204 && !ok.headers.keys.contains { $0.hasPrefix("access-control") })
            #expect(try ask(s, "GET /api/ping", host: "localhost:\(port)").status == 204)
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Studio").path))
        }
    }

    @Test func pages() async throws {
        try await temporary { root in
            let s = try session(root)
            defer { s.stop() }
            for (path, type, starts) in [("index.html", "text/html", "<!"), ("chimerafx-ui.js", "text/javascript", ""), ("chimerafx-engine.js", "text/javascript", ""), ("styles.css", "text/css", "")] {
                let a = try ask(s, "GET /studio/\(path)", token: "")
                #expect(a.status == 200 && a.headers["content-type"]?.hasPrefix(type) == true && a.body.count > 1000 && String(decoding: a.body.prefix(2), as: UTF8.self).lowercased().hasPrefix(starts), "\(path)")
                #expect(a.headers["content-length"] == "\(a.body.count)" && a.headers["cache-control"] == "no-store" && a.headers["x-content-type-options"] == "nosniff")
            }
            // The page reads LUT files as the app does.
            let video = try String(contentsOf: LookScript.folder.appendingPathComponent("video.js"), encoding: .utf8)
            #expect(try String(decoding: ask(s, "GET /studio/chimerafx-engine.js", token: "").body, as: UTF8.self).hasSuffix(video))
            #expect(try ask(s, "GET /", token: "").headers["location"] == "/studio/index.html")
            #expect(try ask(s, "HEAD /studio/index.html", token: "").body.isEmpty)
            for path in ["/studio/../edit.js", "/studio/%2e%2e/edit.js", "/studio/..%2fedit.js", "/studio/fonts", "/studio/nothing.js", "/studio//etc/hosts", "/etc/hosts", "/api/nothing"] { #expect(try ask(s, "GET \(path)").status == 404, "\(path)") }
            #expect(try ask(s, "nonsense").status == 400)
        }
    }

    @Test func startAndPicture() async throws {
        try await temporary { root in
            let mine = look([("exposure", ["stops": 1])]), s = try session(root, look: mine)
            defer { s.stop() }
            #expect(try ask(s, "GET /api/image").status == 404)
            let a = try ask(s, "GET /api/init").json
            #expect(a["info"]?["appName"]?.text == "chimeraEDIT" && a["info"]?["docName"]?.text == "Café “1”" && a["info"]?["width"]?.int == 3200)
            #expect(try a["look"] == JSON.parse(mine) && a["settings"]?.object?.isEmpty == true)
            #expect(a["image"]?["width"]?.int == 1600 && a["image"]?["height"]?.int == 900)
            let p = try ask(s, "GET \(a["image"]?["url"]?.text ?? "")")
            #expect(p.body.count == 1600 * 900 * 4 && Array(p.body.suffix(4)) == [51, 102, 153, 255], "\(Array(p.body.suffix(4)))")
            // Reload asks for the frame the playhead is at now.
            let next = try picture(400, 300)
            s.onReload { next }
            let b = try ask(s, "POST /api/render").json
            #expect(b["image"]?["width"]?.int == 400 && b["image"]?["url"] != a["image"]?["url"])
        }
    }

    @Test func storage() async throws {
        try await temporary { root in
            let s = try session(root), file = root.appendingPathComponent("Studio/gfxr.userLooks.json")
            defer { s.stop() }
            #expect(try ask(s, "GET /api/storage?key=gfxr.userLooks").json == ["value": .null])
            let value: JSON = [["name": "Größe “ü” 夜", "n": 1.5, "on": true, "none": .null, "list": [1, [2]]]]
            // The library hears of it.
            let news = OSAllocatedUnfairLock(initialState: 0), ear = NotificationCenter.default.addObserver(forName: LookStore.changed, object: s, queue: nil) { _ in news.withLock { $0 += 1 } }
            defer { NotificationCenter.default.removeObserver(ear) }
            #expect(try ask(s, "PUT /api/storage?key=gfxr.userLooks", body: (["value": value] as JSON).string()).status == 200)
            #expect(news.withLock { $0 } == 1)
            #expect(try ask(s, "GET /api/storage?key=gfxr.userLooks").json["value"] == value && JSON.parse(String(contentsOf: file, encoding: .utf8)) == value)
            for key in ["", "../x", "a/b", "a%2Fb", "ü", String(repeating: "a", count: 81)] {
                #expect(try ask(s, "PUT /api/storage?key=\(key)", body: "{\"value\": 1}").status == 400, "\(key)")
                #expect(try ask(s, "GET /api/storage?key=\(key)").status == 400, "\(key)")
            }
            #expect(try ask(s, "PUT /api/storage?key=a", body: "hello").status == 400)
            #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["gfxr.userLooks.json"])
            // A clip without a look goes on with what was made last.
            let last: JSON = ["look": ["format": "chimerafx.look", "name": "Last"]]
            #expect(try ask(s, "PUT /api/storage?key=gfxr.session", body: (["value": last] as JSON).string()).status == 200)
            let t = try session(root)
            defer { t.stop() }
            #expect(try ask(t, "GET /api/init").json["look"]?["name"]?.text == "Last")
        }
    }

    @Test func applyAndGoodbye() async throws {
        try await temporary { root in
            let heard = Heard(), s = try session(root, heard)
            defer { s.stop() }
            let mine = look([("exposure", ["stops": 1])])
            let a = try ask(s, "POST /api/apply", body: "{\"look\": \(mine)}")
            #expect(a.status == 200 && a.json["ok"]?.bool == true && a.json["message"]?.text?.contains("Test") == true)
            #expect(try await heard.looks == [ChimeraFX.validate(mine)])
            for bad in ["", "{}", "hello", "{\"look\": 3}", "{\"look\": {\"passes\": 1}}"] {
                let r = try ask(s, "POST /api/apply", body: bad)
                #expect(r.status == 400 && r.json["error"]?.text?.isEmpty == false, "\(bad)")
            }
            #expect(await heard.looks.count == 1)
            // The app can say why a look can't be applied, and the Studio shows that.
            let gone = try StudioSession(picture: picture(40, 20), look: nil, name: "Gone", storage: root, apply: { _ in throw CommandError("“Gone” was deleted.") }, closed: {})
            defer { gone.stop() }
            for _ in 0..<2 {
                let no = try ask(gone, "POST /api/apply", body: "{\"look\": \(mine)}")
                #expect(no.status == 409 && no.json["ok"]?.bool == false && no.json["error"]?.text == "“Gone” was deleted.")
            }
            // A page that loads again says goodbye too, but is back at once.
            #expect(try ask(s, "POST /api/bye?session=wrong", token: "").status == 204)
            #expect(try ask(s, "POST /api/bye?session=\(token(s))", token: "").status == 204)
            #expect(try ask(s, "GET /api/init").status == 200)
            try await Task.sleep(for: .seconds(1.3))
            #expect(await heard.closed == 0)
            #expect(try ask(s, "POST /api/bye?session=\(token(s))", token: "").status == 204)
            for _ in 0..<60 where await heard.closed == 0 { try await Task.sleep(for: .seconds(0.05)) }
            #expect(await heard.closed == 1)
            s.stop()
            for _ in 0..<40 where (try? ask(s, "GET /api/ping")) != nil { try await Task.sleep(for: .seconds(0.05)) }
            #expect(throws: CommandError.self) { try ask(s, "GET /api/ping") }
        }
    }
}
